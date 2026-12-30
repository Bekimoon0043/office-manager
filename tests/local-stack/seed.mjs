// Seed for the local stand-in only: the two seeded managers and four employees, each with a
// login, plus sample projects in several stages so every screen has something to show. These
// are throw-away records that exist in memory while `npm run dev:local` runs. Every step uses
// the real commands; only past dates and accepted quantities are written directly.
// Sign in with <key>@example.test (burook, samuel, pm, eng, rev, emp, proc, proc2, doc, acc, keep, buy, sign, ops, lead, dev) and LOCAL_PASSWORD.
import * as flows from '../helpers/flows.mjs';
import { sampleFile, sha256 } from './samples.mjs';
import { growth } from './seed-growth.mjs';

export const LOCAL_PASSWORD = 'local-stack-only-1';

/** Every seeded file gets real bytes: they go to the stand-in storage, and the record states their size. */
function withFiles(db, blobs) {
  const store = async (person, file, sha) => {
    const up = await db.as(person).ok('document.begin_upload', { filename: file.filename, size_bytes: file.body.length, mime_type: file.mime_type, ...(sha ? { sha256: sha } : {}) });
    await db.as(person).q('insert into storage.objects (bucket_id, name) values ($1, $2)', [up.bucket, up.path]);
    blobs.set(`${up.bucket}/${up.path}`, { body: file.body, type: file.mime_type });
    return up.file_id;
  };
  db.storeSample = store;
  // same steps as the helper of the tests, with a page or picture that belongs to the title
  db.addDocument = async (person, { title, class_code, project_id = null, process_id = null, kind = 'incoming', submit = false, facts }) => {
    const file = sampleFile(`${title}.${/photo$/i.test(title) ? 'png' : 'pdf'}`, facts);
    const r = await db.as(person).ok('document.register', { title, filing_class: class_code, project_id, process_id, kind, file_ids: [await store(person, file)] });
    if (submit) await db.as(person).ok('document.submit', { revision_id: r.revision_id, ...submit });
    return r;
  };
}

/** blobs: "bucket/path" -> { body, type }, the storage of the stand-in */
export async function seed(db, users, blobs = new Map()) {
  withFiles(db, blobs);
  await flows.cast(db);
  await db.addPerson('proc', 'Sample processor', { roles: [{ role: 'PROC' }] });
  await db.addPerson('proc2', 'Sample backup processor', { roles: [{ role: 'PROC' }] });
  await db.addPerson('doc', 'Sample document controller', { roles: [{ role: 'DOC' }] });
  await db.addPerson('keep', 'Sample custodian', { roles: [{ role: 'STORE' }] });
  await db.addPerson('keep2', 'Sample backup custodian', { roles: [{ role: 'STORE' }] });
  await db.addPerson('acc', 'Sample accountant', { roles: [{ role: 'ACC' }] });
  await db.addPerson('sign', 'Sample signatory', {});
  await db.decideAll((await db.as('burook').ok('role.request_grant', { person_id: db.people.sign.id, role_code: 'SIGN', scope_type: 'company', reason: 'Sample mandate', mandate_ref: 'SAMPLE-BR-1' })).request_id, 'samuel');
  await db.addPerson('buy', 'Sample buyer', { roles: [{ role: 'BUY' }] });
  await db.addPerson('ops', 'Sample operator', { roles: [{ role: 'IT' }] });
  await db.addPerson('lead', 'Sample division lead', { roles: [{ role: 'LEAD', division: 'EMH' }] });
  await db.addPerson('dev', 'Sample developer', { roles: [{ role: 'DEV' }] });
  await db.addPerson('gone', 'Sample leaving employee', { roles: [{ role: 'PROC' }] });
  for (const [key, p] of Object.entries(db.people)) {
    users.set(p.auth, { id: p.auth, email: `${key}@example.test`, password: LOCAL_PASSWORD, created_at: new Date().toISOString() });
  }
  const step = async (label, fn) => { try { return await fn(); } catch (e) { console.error(`local seed: ${label} skipped: ${e.message}`); return null; } };
  const day = (n) => db.val(`select (app.business_date() + $1::int)::text`, [n]);
  const wp = async (list) => Promise.all(list.map(async ([code, name, weight, unit, qty, from, to]) => ({
    code, name, weight, measurement: 'quantity', unit, baseline_quantity: qty, planned_start: await day(from), planned_finish: await day(to),
  })));

  const a = await step('sample project A', async () => flows.executingProject(db, {
    name: 'Sample fountain (local test data)', client: 'Sample client A',
    packages: await wp([['WP1', 'Civil basin', 40, 'm3', 100, -20, 5], ['WP2', 'Pumps and nozzles', 60, 'set', 10, -5, 30]]),
  }));
  const b = await step('sample project B', async () => flows.executingProject(db, {
    name: 'Sample aquarium (local test data)', client: 'Sample client B',
    packages: await wp([['WP1', 'Tank structure', 50, 'm2', 80, -20, 20], ['WP2', 'Life support', 50, 'set', 4, 0, 40]]),
  }));
  await step('sample opportunity', async () => { const p = await flows.proposePotential(db, { name: 'Sample sculpture bid (local test data)', client: 'Sample client C' }); await flows.toPursuit(db, p.id); });
  await step('sample intake', () => flows.proposePotential(db, { name: 'Sample park enquiry (local test data)', client: 'Sample client D' }));

  // renewals in each stage: not verified, far off, in preparation, filed, with the verifier, renewed
  const id = (k) => db.people[k].id;
  const paper = async (title, facts) => (await db.addDocument('proc', { title, class_code: 'FILE.C02', facts })).document_id;
  const renewal = async (n, title, kind, days, verify = true) => {
    const r = await db.as('proc').ok('renewal.save', {
      kind, title, issuing_office: 'Sample issuing office', processor_id: id('proc'), backup_id: id('proc2'), verifier_id: id('rev'), lead_days: 30,
      document_id: await paper(`${title} current copy`, [['Issued by', 'Sample issuing office'], ['Issued to', 'Luxurycon'], ['Number', `SAMPLE-${n}`], ['Covers', 'Construction'], ['Valid until', await day(days)]]), entity_name: 'Luxurycon', instrument_no: `SAMPLE-${n}`, scope: 'Construction',
      date_text: await day(days), expiry_date: await day(days), checklist: 'Current original\nTax clearance',
    });
    if (!verify) return null;
    await db.as('rev').ok('renewal.verify', { source_id: r.source_id, outcome: 'verify', source_checked: true, note: 'Compared with the original' });
    const c = await db.one('select * from public.renewal_cases where renewal_id = $1', [r.renewal_id]);
    if (c) await db.as('proc').ok('task.acknowledge', { task_id: c.task_id });
    return c;
  };
  const filed = async (c) => db.as('proc').ok('renewal.file', { case_id: c.id, application_ref: 'SAMPLE-APP', document_id: await paper('Filing receipt', [['Received by', 'Sample issuing office'], ['Application', 'SAMPLE-APP'], ['Applicant', 'Luxurycon']]), next_check_at: flows.inDays(3), required_response: 'Collect the new copy' });
  const replaced = async (c, n) => db.as('proc').ok('renewal.submit', {
    case_id: c.id, document_id: await paper('Replacement copy', [['Issued by', 'Sample issuing office'], ['Issued to', 'Luxurycon'], ['Number', `SAMPLE-${n}`], ['Covers', 'Construction'], ['Valid until', await day(380)]]), original_custody: 'returned_and_replaced', entity_name: 'Luxurycon', instrument_no: `SAMPLE-${n}`,
    scope: 'Construction', date_text: await day(380), expiry_date: await day(380),
  });
  await step('renewal to verify', () => renewal(1, 'Sample vehicle insurance (local test data)', 'insurance', 200, false));
  await step('renewal far off', () => renewal(2, 'Sample storage permit (local test data)', 'permit', 200));
  await step('renewal in preparation', () => renewal(3, 'Sample trade license (local test data)', 'license', 20));
  await step('renewal filed', async () => {
    const c = await renewal(4, 'Sample contractor grade certificate (local test data)', 'license', 12);
    await filed(c);
    await db.as('proc').ok('renewal.link_fee', { case_id: c.id, fee_reference: 'Sample fee record' });
    await db.as('proc').ok('renewal.plan_visit', { case_id: c.id, purpose: 'Collect the new copy', scheduled_at: flows.inDays(2) });
    const src = await db.val('select document_id from public.renewal_revisions where id = $1', [c.basis_revision_id]);
    const item = await db.as('proc').ok('custody.deposit', { document_id: src, storage_location: 'Cabinet 1', condition: 'Good', page_count: 2 });
    await db.as('proc').ok('custody.move', { item_id: item.item_id, action: 'check_out', to_holder_id: id('proc'), purpose: 'Renewal', expected_return: flows.inDays(5) });
  });
  await step('renewal in review', async () => { const c = await renewal(5, 'Sample site guard permit (local test data)', 'permit', 15); await filed(c); await replaced(c, 5); });
  await step('renewal finished', async () => {
    const c = await renewal(6, 'Sample office lease registration (local test data)', 'other', 10);
    await filed(c);
    const s = await replaced(c, 6);
    await db.decide((await db.gates(s.request_id))[0].id, 'rev', 'approve', { correct_holder: true });
  });
  await step('technical file', () => technicalFile(db, { id, day, wp }));
  await step('stock', () => stockRoom(db, { id, day }));
  await step('purchasing', () => buying(db, { id, day }));
  await step('contracts', () => contracts(db, { id, day }));
  await step('office', () => office(db, { id, day }));
  if (!a || !b) return;

  // delivered work of the last two weeks, for the reviews below
  await step('delivered work', () => deliveredWork(db, { project: a.id }));

  // twelve days of reports with accepted quantities growing between them. One day has no run at all.
  await step('report history', async () => {
    await db.q(`update public.companies set created_at = now() - interval '13 days'`);
    // both projects are older than their first report, with their packages, plans and events
    const past = async (sql, p) => { await db.q('set session_replication_role = replica'); try { await db.q(sql, p); } finally { await db.q('set session_replication_role = origin'); } };
    const both = [a.id, b.id], shift = "- interval '14 days'";
    await past(`update public.projects set created_at = created_at ${shift}, intake_at = intake_at ${shift}, activated_at = activated_at ${shift} where id = any($1)`, [both]);
    await past(`update public.project_baselines set created_at = created_at ${shift} where project_id = any($1)`, [both]);
    await past(`update public.events set occurred_at = occurred_at ${shift} where subject_type = 'project' and subject_id = any($1)`, [both]);
    await past(`update public.package_history set at = at ${shift} where package_id in (select id from public.work_packages where project_id = any($1))`, [both]);
    for (let i = 12; i >= 1; i -= 1) {
      await db.q('update public.work_packages set accepted_quantity = $2 where id = $1', [a.packages[0], Math.min(70, (13 - i) * 5)]);
      await db.q('update public.work_packages set accepted_quantity = $2 where id = $1', [b.packages[0], Math.min(48, (13 - i) * 4)]);
      await past(`update public.package_history h set at = app.report_cutoff($2::date) - interval '2 hours' where h.package_id = any($1) and h.id = (select max(id) from public.package_history where package_id = h.package_id)`, [[a.packages[0], b.packages[0]], await day(-i)]);
      if (i !== 8) await db.val('select app.generate_daily_reports($1::date)', [await day(-i)]);
      await db.val('select app.check_daily_run($1::date)', [await day(-i)]);
      if (i !== 8) await db.val('select app.publish_day_papers($1::date)', [await day(-i)]);
    }
    await db.val(`select app.publish_paper('R05M', null, $1::date, $2::date)`, [await day(-1), await day(-12)]);
  });
  await step('reviews and corrections', () => reviews(db, { id, day, project: a.id }));
  await step('task', () => flows.activeTask(db, { project_id: a.id, package_id: a.packages[0], title: 'Pour basin slab bay 1' }));
  await step('late task', async () => { const t = await flows.activeTask(db, { project_id: b.id, package_id: b.packages[0], title: 'Weld tank frame' }); await db.q(`update public.tasks set due_at = now() - interval '2 days' where id = $1`, [t]); });
  await step('held task', async () => {
    const t = await flows.activeTask(db, { project_id: a.id, package_id: a.packages[0], title: 'Set pump foundation bolts' });
    await db.as('eng').ok('task.block', { task_id: t, reason_code: 'information', impact: 'Pump base drawing missing', explanation: 'Supplier has not sent the drawing', follow_up_owner_id: db.people.pm.id, next_check_at: flows.inDays(1) });
  });
  await step('daily log', async () => db.as('eng').ok('log.submit', {
    project_id: a.id, report_date: await day(0), work_done: 'Formwork for bay 1', issues: 'None', tomorrow: 'Pour bay 1', crew_total: 6,
    quantities: [{ package_id: a.packages[0], quantity: 12 }],
  }));
  await step('assistance', () => assistance(db, { id, day, a, b }));
  await step('rollout', () => rollout(db, { id }));
  await step('optional functions', () => growth(db, { id, day, step, project: a }));
  await step('form draft', async () => {
    const def = await db.one(`select id from public.form_definitions where entry_mode = 'generic' and not needs_project and (cardinality(initiator_roles) = 0 or 'EMP' = any (initiator_roles)) order by id limit 1`);
    return def ? db.as('emp').ok('form.save', { form_id: def.id, data: {} }) : null;
  });
  await step('baseline change request', () => db.as('pm').ok('project.request_baseline_change', {
    project_id: a.id, change_reason: 'Client added a second nozzle ring', schedule_effect: 'Two weeks later', cost_effect: 'To be valued', technical_change: true,
    packages: [
      { package_id: a.packages[0], code: 'WP1', name: 'Civil basin', weight: 35 },
      { package_id: a.packages[1], code: 'WP2', name: 'Pumps and nozzles', weight: 50 },
      { code: 'WP3', name: 'Second nozzle ring', measurement: 'quantity', unit: 'set', baseline_quantity: 4, weight: 15 },
    ],
  }));
}

/** Past deliveries of three people: on time, late, returned, waiting, not delivered. Written directly because they lie in the past. */
async function deliveredWork(db, { project }) {
  const at = (d, h) => db.val(`select ((app.business_date() + $1::int) + make_interval(hours => $2)) at time zone 'Africa/Addis_Ababa'`, [d, h]);
  const rows = [
    ['eng', 'Survey of the basin edge', -12, -10, -10, 'accepted'], ['eng', 'Pipe route drawing', -11, -8, -8, 'returned'], ['eng', 'Nozzle spacing check', -10, -6, -5, 'accepted'], ['eng', 'Pump test sheet', -9, -4, null, null],
    ['eng', 'Anchor bolt list', -7, -3, -3, 'submitted'], ['emp', 'Photo record of the site', -11, -9, -9, 'accepted'], ['emp', 'Tool list for the store', -10, -5, -5, 'accepted'], ['proc', 'Tax clearance copy', -9, -6, -4, 'accepted'],
  ];
  let n = 0;
  for (const [who, title, from, due, sent, result] of rows) {
    n += 1; const ref = `LC-T-8${String(n).padStart(5, '0')}`, id = crypto.randomUUID(), owner = db.people[who].id, rev = db.people.rev.id, pm = db.people.pm.id, start = await at(from, 9), end = await at(due, 17), out = sent === null ? null : await at(sent, sent > due ? 11 : 15);
    await db.q('set session_replication_role = replica');
    try {
      await db.q(`insert into public.tasks (id, ref, kind, title, project_id, chain_id, creator_id, owner_id, assigner_id, reviewer_id, due_at, original_due_at, calendar_id, evidence_required, state, intake_at, assigned_at, created_at)
        values ($1, $2, 'controlled', $3, $4, $1, $5, $6, $5, $7, $8, $8, app.default_calendar_id(), false, $9, $10, $10, $10)`, [id, ref, title, project, pm, owner, rev, end, result === 'accepted' ? 'closed' : result === 'returned' ? 'correction' : result ? 'review' : 'active', start]);
      await db.q(`insert into public.events (occurred_at, actor_id, action, subject_type, subject_id, subject_ref, project_id, from_state, to_state, details) values ($1, $2, 'W05', 'task', $3, $4, $5, 'draft', 'assigned', $6::jsonb)`, [start, pm, id, ref, project, JSON.stringify({ owner_id: owner, reviewer_id: rev, due_at: end })]);
      if (out) await db.q(`insert into public.task_submissions (task_id, revision_no, cycle, summary, state, submitted_by, submitted_at, decided_by, decided_at, decision_reason) values ($1, 1, 1, 'Sample result', $2, $3, $4, $5, $6, $7)`,
        [id, result, owner, out, result === 'submitted' ? null : rev, result === 'submitted' ? null : await at(sent + 1, 10), result === 'returned' ? 'Two levels are missing' : null]);
    } finally { await db.q('set session_replication_role = origin'); }
  }
}

/** One review in each stage, and report facts that somebody disputes. */
async function reviews(db, { id, day, project }) {
  const as = (k, op, p) => db.as(k).ok(op, p), from = await day(-12), to = await day(-2), until = await day(20);
  const standard = (who, role) => as('burook', 'review.standard', { person_id: id(who), period_from: from, period_to: until, role_label: role, expectations: 'Agreed work delivered by its due time and accepted at the first review', evidence: 'Submitted results and review decisions', context: 'Two projects at the same time' });
  await as('eng', 'review.accept_standard', { standard_id: (await standard('eng', 'Site engineer')).standard_id }); await standard('emp', 'Site support');
  const prepare = async (who) => (await as('burook', 'review.prepare', { person_id: id(who), period_from: from, period_to: to })).review_id;
  const one = await prepare('eng'); await as('burook', 'review.share', { review_id: one });
  await as('eng', 'review.respond', { review_id: one, stance: 'partly', response: 'The pump test sheet waited for the test water.' });
  const late = await db.val(`select id from public.tasks where owner_id = $1 and title = 'Pump test sheet'`, [id('eng')]);
  const c = await as('eng', 'review.challenge', { review_id: one, task_id: late, explanation: 'The test needed water that was connected one day after the due time.' });
  const who = await db.val('select reviewer_id from public.review_challenges where id = $1', [c.challenge_id]);
  if (who !== id('samuel')) await as('samuel', 'review.assign_reviewer', { challenge_id: c.challenge_id, reviewer_id: id('doc'), reason: 'Not part of this work' });
  const two = await prepare('emp'); await as('burook', 'review.share', { review_id: two });
  await as('emp', 'review.respond', { review_id: two, stance: 'agree', response: 'The records are right.' });
  await as('burook', 'review.discuss', { review_id: two, discussion: 'We went through both results together.', employee_present: true });
  await as('burook', 'review.finalize', { review_id: two, achieved: 'Both results on time and accepted', gaps: 'None', dependencies: 'None', support: 'A camera for the site', next_objective: 'Lead the photo record of a second site', next_review_on: await day(60),
    commitments: [{ person_id: id('emp'), what: 'Set up the folder for the second site', due_on: await day(14) }, { person_id: id('burook'), what: 'Provide the camera', due_on: await day(7) }] });
  await prepare('proc');

  const report = await db.one(`select id, current_edition from public.reports where project_id = $1 and business_date = $2::date`, [project, await day(-2)]);
  for (const [fact, was, now, settle] of [['Crew on site', '6', '8', true], ['Finish of the basin', 'This week', 'Next week', false]]) {
    const edition = await db.val('select current_edition from public.reports where id = $1', [report.id]);
    const k = await as('eng', 'report.dispute', { report_id: report.id, edition, fact, published_value: was, corrected_value: now, reason: 'Counted on site' });
    const checker = await db.val('select reviewer_id from public.report_corrections where id = $1', [k.correction_id]), reviewer = Object.keys(db.people).find((x) => db.people[x].id === checker);
    if (settle && reviewer) await as(reviewer, 'report.dispute_decide', { correction_id: k.correction_id, outcome: 'accept', note: 'The attendance sheet shows eight people', source_ref: 'Sample attendance sheet 4' });
  }
}

/** One project with its design basis, models, lots, programme, work fronts, checks, defects and handover in several states. */
async function technicalFile(db, { id, day, wp }) {
  const as = (k, op, p) => db.as(k).ok(op, p);
  const { inDays } = flows;
  const soon = () => new Date(Date.now() + 3600000).toISOString();
  const x = await flows.executingProject(db, { name: 'Sample plaza fountain (local test data)', client: 'Sample client E', packages: await wp([['WP1', 'Nozzle ring', 60, 'nozzle', 12, -15, 30], ['WP2', 'Pump room', 40, 'set', 4, -10, 45]]) });
  const [ring, pumps] = x.packages;
  await as('pm', 'package.release', { package_id: pumps, readiness_note: 'Pump room handed over' }).catch(() => null);
  const file = async (who, title, cls, kind) => db.addDocument(who, { title, class_code: cls, project_id: x.id, ...(kind ? { kind } : {}) });
  const doc = async (title, cls = 'FILE.A24') => (await file('eng', title, cls)).document_id;
  const gate = async (request, who, extra) => { const g = (await db.gates(request)).find((y) => y.state === 'pending'); const r = await db.decide(g.id, who, 'approve', extra); if (!r.ok) throw new Error(r.message); };

  // design basis
  const agreement = await doc('Signed scope extract', 'FILE.A20');
  const req = await as('eng', 'requirement.save', { project_id: x.id, package_id: ring, wording: 'Each nozzle shall reach a jet height of 2.5 m in still air', source_kind: 'agreement', source_document_id: agreement, clause: 'Clause 4.2', location: 'Nozzle ring', criterion: 'At least 2.5 m', unit: 'm', method: 'measurement on site', acceptance_by: 'the client' });
  await as('burook', 'requirement.decide', { requirement_id: req.requirement_id, outcome: 'confirm' });
  await as('eng', 'requirement.save', { project_id: x.id, wording: 'Night lighting shall be adjustable', source_kind: 'offer' });
  const head = await as('eng', 'input.save', { project_id: x.id, package_id: ring, name: 'Water supply pressure', value: '3', unit: 'bar', is_critical: true, owner_id: id('pm'), need_by: await day(4), intended_use: 'Pump selection' });
  await as('pm', 'input.verify', { input_id: head.input_id, value: '3', unit: 'bar', origin: 'Gauge reading at the site connection' });
  const wind = await as('eng', 'input.save', { project_id: x.id, name: 'Design wind speed', is_critical: true, owner_id: id('pm'), need_by: await day(6) });
  await as('eng', 'rfi.save', { project_id: x.id, question: 'Which basin finish applies next to the nozzle ring?', respondent: 'Sample client E', required_by: await day(3), package_ids: [ring], proposed_option: 'Same granite as the plaza' });
  const rfi = await as('eng', 'rfi.save', { project_id: x.id, question: 'Is a second power feed available at the pump room?', respondent: 'Sample consultant', required_by: await day(2), package_ids: [pumps] });
  await as('eng', 'rfi.answer', { rfi_id: rfi.rfi_id, response: 'Yes, from panel DB-2', document_id: await doc('Consultant reply', 'FILE.A25') });

  // models
  const compliance = [{ requirement: 'Jet height 2.5 m', offered: '3.0 m at 1.2 bar', result: 'complies' }, { requirement: 'Stainless steel 316', offered: 'Stainless steel 304', result: 'exception', exception: 'Lower corrosion resistance' }];
  const model = async (o) => as('eng', 'submittal.save', { project_id: x.id, package_id: ring, title: 'Jet nozzle', specification: 'Jet height 2.5 m, stainless steel', manufacturer: 'Sample maker', unit: 'nozzle', quantity: 12, compliance, data_document_id: await doc(`${o.model} data sheet`), ...o });
  const nozzle = await model({ model: 'SN-25', compliance: [compliance[0]], requirement_id: req.requirement_id });
  await gate((await as('eng', 'submittal.submit', { submittal_id: nozzle.submittal_id })).request_id, 'burook');
  const pump = await model({ model: 'SP-4', title: 'Circulation pump', specification: '12 m3/h at 8 m', package_id: pumps, unit: 'set', quantity: 4 });
  await as('eng', 'submittal.submit', { submittal_id: pump.submittal_id });
  const life = await as('eng', 'life.save', { submittal_id: nozzle.submittal_id, rating_text: '20,000 h at 25 C', life_low: 20000, life_unit: 'hours', coverage: 'component', responsible_id: id('eng'), source_document_id: await doc('Nozzle life sheet'), source_page: '3', commissioned_on: await day(-10), meter_id: 'M-1', initial_reading: 0 });
  await as('burook', 'life.verify', { life_id: life.life_id });
  await as('eng', 'life.reading', { life_id: life.life_id, reading: 96, read_on: await day(-1) });

  // released drawing, and one held by the missing wind speed
  const drawing = await file('eng', 'Nozzle ring layout', 'FILE.A22', 'authored');
  await as('eng', 'design.link', { document_id: drawing.document_id, target_kind: 'input', target_id: head.input_id });
  await gate((await as('eng', 'document.submit', { revision_id: drawing.revision_id, route: 'check', reviewer_id: id('rev'), approved_use: 'fabrication_installation' })).request_id, 'rev');
  for (const purpose of ['fabrication', 'installation']) {
    const i = await as('pm', 'document.issue', { revision_id: drawing.revision_id, purpose, channel: 'platform', recipients: [{ person_id: id('eng'), ack_required: true }] });
    await as('eng', 'document.acknowledge', { recipient_id: await db.val('select id from public.document_issue_recipients where issue_id = $1', [i.issue_id]) });
  }
  const held = await file('eng', 'Splash zone study', 'FILE.A21', 'authored');
  await as('eng', 'design.link', { document_id: held.document_id, target_kind: 'input', target_id: wind.input_id });

  // programme
  const act = async (code, name, o) => (await as('pm', 'activity.save', { package_id: ring, code, name, owner_id: id('eng'), quantity: 12, unit: 'nozzle', duration_days: 6, ...o })).activity_id;
  const fit = await act('A-10', 'Fit nozzles', { planned_start: await day(-4), location: 'Nozzle ring' });
  const flow = await act('A-20', 'Balance the flow', { planned_start: await day(4) });
  const align = await act('A-30', 'Align pumps', { package_id: pumps, quantity: 4, unit: 'set', planned_start: await day(1) });
  await as('pm', 'activity.link', { activity_id: flow, predecessor_id: fit });
  await as('eng', 'activity.start', { activity_id: fit });
  await as('eng', 'activity.forecast', { activity_id: align, new_date: await day(5), reason: 'Pump delivery moved', first_impact_on: await day(0), notice_possible: true, recovery_action: 'Work two shifts' });
  await as('eng', 'progress.report', { activity_id: fit, quantity: 3, work_date: await day(0), location: 'Nozzle ring', note: 'Three nozzles set' });

  // quality plan
  const plan = async (o, confirm = true) => { const q = await as('eng', 'quality.save', { reviewer_id: id('rev'), kind: 'hold', package_id: ring, criterion: 'As stated in the approved method', ...o }); if (confirm) await as('burook', 'quality.decide', { quality_point_id: q.quality_point_id, outcome: 'confirm' }); return q.quality_point_id; };
  const receiving = await plan({ code: 'Q-01', title: 'Nozzles received undamaged', stage: 'receiving' });
  const factory = await plan({ code: 'Q-02', title: 'Factory check of nozzle threads', stage: 'factory', environment: 'workshop' });
  const seat = await plan({ code: 'Q-03', title: 'Nozzle seated and level', stage: 'installation', activity_id: fit, successor_id: flow });
  const jet = await plan({ code: 'Q-04', title: 'Jet height test', stage: 'test', kind: 'witness', unit: 'm', witness_party: 'Sample client E', needs_instrument: true, requirement_id: req.requirement_id });
  await plan({ code: 'Q-05', title: 'Cable insulation test', stage: 'test', package_id: pumps }, false);
  const visit = async (o, result, decide = {}, record = {}) => {
    const r = await as('eng', 'inspection.request', { planned_at: soon(), ...o });
    if (!result) return r;
    await as('eng', 'inspection.record', { inspection_id: r.inspection_id, observations: 'Checked every unit presented', environment: 'field', personnel: 'Sample crew', document_id: await doc(`Record ${r.ref}`, 'FILE.A55'), ...record });
    return result === 'pending' ? r : as('rev', 'inspection.decide', { inspection_id: r.inspection_id, result, note: 'See the record', ...decide });
  };

  // lots
  const lot = await as('eng', 'lot.save', { package_id: ring, name: 'Nozzle batch 1', maker: 'Sample maker', workshop: 'local', quantity: 12, unit: 'nozzle', responsible_id: id('eng'), submittal_id: nozzle.submittal_id, drawing_document_id: drawing.document_id, promised_on: await day(2) });
  await as('pm', 'lot.release', { lot_id: lot.lot_id });
  await as('eng', 'lot.report', { lot_id: lot.lot_id, quantity: 12, basis: 'cumulative', reported_on: await day(0), operation: 'Packed' });
  await visit({ quality_point_id: factory, lot_id: lot.lot_id, quantity: 12 }, 'accepted', { accepted_quantity: 12 }, { environment: 'workshop' });
  await visit({ quality_point_id: receiving, lot_id: lot.lot_id, quantity: 12 }, 'partial', { accepted_quantity: 10, held_quantity: 2, rejected_quantity: 0 });
  await as('eng', 'lot.save', { package_id: pumps, name: 'Circulation pumps', maker: 'Sample overseas maker', workshop: 'overseas', quantity: 4, unit: 'set', responsible_id: id('eng'), submittal_id: pump.submittal_id, promised_on: await day(20) });

  // work fronts
  const front = (await as('pm', 'front.save', { package_id: ring, activity_id: fit, name: 'Fit nozzles', location: 'Nozzle ring', lead_id: id('eng'), crew: 'Crew 1', document_ids: [drawing.document_id] })).front_id;
  await as('pm', 'front.add_points', { front_id: front, prefix: 'N-', count: 12, item: 'Jet nozzle', submittal_id: nozzle.submittal_id });
  const n = (await db.q('select id from public.install_points where front_id = $1 order by length(code), code', [front])).map((r) => r.id);
  await as('eng', 'install.record', { front_id: front, point_ids: n.slice(0, 5), lot_id: lot.lot_id, serials: ['S-101', 'S-102', 'S-103', 'S-104', 'S-105'], installed_on: await day(0), crew: 'Crew 1' });
  await visit({ quality_point_id: seat, point_ids: n.slice(0, 4) }, 'partial', { failed_point_ids: [n[3]] });
  await as('pm', 'install.verify', { front_id: front, point_ids: n.slice(0, 3), outcome: 'accept' });
  await visit({ quality_point_id: jet, location: 'Nozzle ring', notice_evidence: 'Letter of today' }, 'pending', {}, { measured: '2.6', witness_attended: true, witness_name: 'Client engineer', instrument_ref: 'Height gauge 3', calibration_until: await day(90), calibration_document_id: await doc('Gauge calibration', 'FILE.A55') });
  const room = (await as('pm', 'front.save', { package_id: pumps, activity_id: align, name: 'Set pumps', location: 'Pump room', lead_id: id('eng'), document_ids: [drawing.document_id] })).front_id;
  await as('pm', 'front.add_check', { front_id: room, title: 'Lifting plan agreed', owner_id: id('emp'), need_by: await day(1) });

  // a substitute with effects to assess
  const sub = await model({ model: 'SN-30', replaces_id: nozzle.submittal_id });
  await as('eng', 'impact.add', { cause_kind: 'submittal', cause_id: sub.submittal_id, label: 'Spare nozzles already ordered' });

  // defects beyond those the inspections opened
  await as('emp', 'defect.report', { project_id: x.id, title: 'Loose cover over cable trench', observation: 'The cover moves when stepped on', location: 'Plaza, east side', urgent: true });
  const crack = (await as('eng', 'defect.report', { project_id: x.id, package_id: pumps, title: 'Hairline crack in pump base', observation: 'Crack of 20 cm at the corner', location: 'Pump room', successor_id: align })).defect_id;
  await as('pm', 'defect.contain', { defect_id: crack, containment: 'No pump is set on this base', cause: 'Early loading', cause_class: 'internal_error' });
  await as('pm', 'defect.assign', { defect_id: crack, disposition: 'repair', owner_id: id('eng'), verifier_id: id('rev'), due_at: inDays(4), instructions: 'Inject and photograph the crack' });
  const paint = (await as('eng', 'defect.report', { project_id: x.id, package_id: pumps, title: 'Paint shade differs on two pipes', observation: 'Two pipes are darker', location: 'Pump room' })).defect_id;
  await as('pm', 'defect.contain', { defect_id: paint, containment: 'Pipes marked' });
  await as('pm', 'defect.request_concession', { defect_id: paint, note: 'The shade has no effect on service', document_id: await doc('Paint note', 'FILE.A56') });

  // handover
  const section = (await as('pm', 'handover.section', { project_id: x.id, name: 'Nozzle ring', package_ids: [ring], required: true, planned_visit: await day(25) })).section_id;
  const [manual] = (await db.q(`select id from public.handover_items where section_id = $1 and kind = 'manuals'`, [section]));
  await as('eng', 'handover.provide', { item_id: manual.id, document_id: await doc('Operating manual', 'FILE.A59') });
  await as('pm', 'handover.obligation', { project_id: x.id, section_id: section, kind: 'warranty', title: 'Keep the nozzle warranty file', owner_id: id('eng'), due_at: inDays(60), evidence: 'Warranty certificate' });
}

/** Places, items, deliveries, reservations, issues, transfers, service, counts and corrections in several states. */
async function stockRoom(db, { id, day }) {
  const as = (k, op, p) => db.as(k).ok(op, p);
  const x = await db.one(`select id, (select id from public.work_packages w where w.project_id = p.id order by code limit 1) as pkg from public.projects p where name like 'Sample plaza fountain%' limit 1`);
  const file = async (who, title) => (await db.addDocument(who, { title, class_code: 'FILE.C06' })).document_id;
  const decide = (request, ...who) => db.decideAll(request, ...who);
  const place = async (name, kind, project_id, custodian = 'keep', backup = 'keep2') => (await as('burook', 'stock.place', { name, kind, project_id, custodian_id: id(custodian), backup_id: id(backup), address: 'Sample address' })).location_id;
  const store = await place('Sample main store', 'store', null);
  const site = await place('Sample plaza site store', 'site', x.id, 'keep2', 'keep');
  const item = async (name, o = {}, approve = true) => {
    const r = await as('keep', 'item.save', { name, category: 'component', tracking: 'quantity', unit: 'piece', manufacturer: 'Sample maker', model: `M-${name.length}${name.charCodeAt(0)}`, specification: 'As in the data sheet', technical: true, aliases: [], parts: [], ...o });
    if (!approve) return r.item_id;
    const s = await as('keep', 'item.submit', { item_id: r.item_id });
    if (approve !== 'wait') await decide(s.request_id, 'rev');
    return r.item_id;
  };
  const light = await item('Pool light', { aliases: ['Underwater light'] });
  const cable = await item('Power cable 3 x 2.5', { tracking: 'reel', category: 'reel', unit: 'm', whole_units: false });
  const drill = await item('Hammer drill', { tracking: 'serial', category: 'tool', parts: ['Case', 'Side handle', 'Charger'] });
  const meter = await item('Insulation tester', { tracking: 'serial', category: 'tool', needs_calibration: true });
  const tape = await item('Sealing tape', { category: 'consumable', technical: false });
  const pump = await item('Drain pump', { tracking: 'serial', category: 'equipment' });
  await item('Sample brass fitting', {}, 'wait');
  await item('Sample nylon rope', {}, false);
  await as('burook', 'item.levels', { item_id: tape, reorder_at: 30, target: 100, pack_size: 25, lead_days: 7 });

  const bring = async (item_id, quantity, o = {}, r = {}) => {
    const s = await as('keep', 'supply.save', { item_id, quantity, supplier: 'Sample supplier', order_reference: 'Sample order', buyer_id: id('pm'), location_id: store, expected_on: await day(2), ...o });
    return { supply_id: s.supply_id, batches: (await as('keep', 'supply.receive', { supply_id: s.supply_id, quantity, serials: [], document_id: await file('keep', 'Delivery note'), ...r })).batch_ids };
  };
  const check = async (batch_id, accepted, held = 0) => as('eng', 'stock.assess', { batch_id, location_id: store, accepted, held, rejected: 0, note: held ? 'Glass chipped' : undefined, document_id: await file('eng', 'Inspection record') });
  const lights = await bring(light, 40);
  await check(lights.batches[0], 36, 4);
  const reel = await bring(cable, 100, {}, { lot_no: 'R-7' });
  await check(reel.batches[0], 100);
  const drills = await bring(drill, 4, {}, { serials: ['HD-1', 'HD-2', 'HD-3', 'HD-4'] });
  for (const b of drills.batches) await check(b, 1);
  const tester = await bring(meter, 1, {}, { serials: ['IT-1'] });
  await check(tester.batches[0], 1);
  const tapes = await bring(tape, 20);
  await as('keep2', 'stock.assess', { batch_id: tapes.batches[0], location_id: store, accepted: 20 });
  await bring(pump, 1, { project_id: x.id }, { serials: ['DP-1'], owner_kind: 'lessor', owner_name: 'Sample hire company', owner_due_on: await day(20) });   // waits for inspection
  await as('keep', 'supply.save', { item_id: light, quantity: 12, supplier: 'Sample supplier', order_reference: 'Sample order 2', buyer_id: id('pm'), location_id: store, expected_on: await day(6), project_id: x.id });

  // a project need, partly reserved, issued and used
  const need = await as('pm', 'demand.save', { project_id: x.id, item_id: light, quantity: 50, package_id: x.pkg, intended_use: 'Basin lighting', needed_on: await day(6) });
  const held = await as('keep', 'demand.reserve', { demand_id: need.demand_id, location_id: store, quantity: 30 });
  const give = async (batch_id, quantity, o, take = true) => { const k = await as('keep', 'issue.send', { location_id: store, batch_id, quantity, holder_id: id('eng'), ...o }); if (take) await as('eng', 'issue.receive', { issue_id: k.issue_id, quantity }); return k.issue_id; };
  await give(lights.batches[0], 10, { purpose: 'installation', project_id: x.id, reservation_id: held.reservation_id });
  const run = await give(reel.batches[0], 100, { purpose: 'installation', project_id: x.id });
  const photo = (await db.addDocument('eng', { title: 'Cable run photo', class_code: 'FILE.A42', project_id: x.id })).document_id;
  const used = await as('eng', 'issue.use', { issue_id: run, quantity: 32, kind: 'use', activity: 'Run to the pump room', document_id: photo });
  await as('pm', 'issue.confirm', { closing_id: used.closing_id, outcome: 'accept' });
  await as('eng', 'issue.use', { issue_id: run, quantity: 41, kind: 'use', activity: 'Run to the ring', document_id: photo });
  await give(drills.batches[0], 1, { purpose: 'loan', due_on: await day(3) });
  await give(drills.batches[1], 1, { purpose: 'loan', due_on: await day(1) }, false);
  const late = await give(drills.batches[2], 1, { purpose: 'loan', due_on: await day(1) });
  await db.q(`update public.stock_issues set due_on = $2 where id = $1`, [late, await day(-3)]);
  const back = await give(tapes.batches[0], 5, { purpose: 'loan', due_on: await day(2) });
  await as('eng', 'issue.return', { issue_id: back, quantity: 5, note: 'Not needed' });

  // one transfer waiting for its decision and one on the way with a unit missing
  await as('keep', 'transfer.request', { from_location_id: store, to_location_id: site, reservation_id: held.reservation_id, reason: 'Second lighting phase', expected_on: await day(2), lines: [{ batch_id: lights.batches[0], quantity: '10' }] });
  const t = await as('keep', 'transfer.request', { from_location_id: store, to_location_id: site, reason: 'Leak repairs', expected_on: await day(0), lines: [{ batch_id: tapes.batches[0], quantity: '6' }] });
  await decide(t.request_id, 'pm');
  await as('keep', 'transfer.send', { transfer_id: t.transfer_id, contact: 'Sample driver', condition: 'Good' });
  const line = await db.val('select id from public.stock_transfer_lines where transfer_id = $1', [t.transfer_id]);
  await as('keep2', 'transfer.receive', { transfer_id: t.transfer_id, lines: [{ line_id: line, good: '5', damaged: '' }], note: 'One roll was not in the box' });

  // service, calibration, label, reading and cost
  const fix = await as('keep', 'service.request', { batch_id: drills.batches[3], symptom: 'Chuck slips' });
  await as('eng', 'service.review', { service_id: fix.service_id, review: 'repair', warranty: 'Not covered' });
  await as('keep', 'service.send', { service_id: fix.service_id, vendor: 'Sample tool workshop', expected_on: await day(5) });
  await as('keep', 'service.request', { batch_id: tester.batches[0], kind: 'calibration', symptom: 'Yearly calibration' });
  await as('eng', 'schedule.save', { batch_id: tester.batches[0], kind: 'calibration', title: 'Yearly calibration', every_days: 365, next_on: await day(30), document_id: await file('eng', 'Tester manual'), source_page: '12', owner_id: id('keep') });
  await as('eng', 'reading.record', { batch_id: tester.batches[0], reading: 120, unit: 'h' });
  await as('keep', 'stock.label', { batch_id: drills.batches[0] });
  await as('acc', 'stock.value', { batch_id: drills.batches[0], status: 'provisional', amount: 9000, currency: 'ETB', basis: 'Price of a new one today', valued_on: await day(0) });

  // an opening count with a question, and a stocktake with a difference waiting for its decision
  const opening = await as('burook', 'count.create', { kind: 'opening', name: 'Sample opening count', cutoff_at: new Date(Date.now() - 5 * 3600000).toISOString(), due_on: await day(3), owner_id: id('keep'), reviewer_id: id('rev') });
  const shelf = await as('keep', 'count.zone', { count_id: opening.count_id, location_id: store, name: 'Shelf B', counter_id: id('keep2') });
  await as('keep', 'count.zone', { count_id: opening.count_id, location_id: site, name: 'Container', counter_id: id('eng') });
  await as('keep2', 'count.line', { zone_id: shelf.zone_id, item_id: pump, quantity: 1, serial: 'DP-90', condition: 'serviceable', owner_kind: 'unknown' });
  await as('keep2', 'count.line', { zone_id: shelf.zone_id, description: 'Unmarked steel plate', quantity: 2, condition: 'unknown', owner_kind: 'company' });
  const cycle = await as('keep', 'count.create', { kind: 'cycle', name: 'Sample monthly stocktake', cutoff_at: new Date().toISOString(), due_on: await day(1), owner_id: id('keep'), reviewer_id: id('rev') });
  const z = await as('keep', 'count.zone', { count_id: cycle.count_id, location_id: store, name: 'Shelf A', counter_id: id('keep2') });
  const n = await as('keep2', 'count.line', { zone_id: z.zone_id, batch_id: lights.batches[0], quantity: 29, condition: 'serviceable' });
  await as('keep2', 'count.declare', { zone_id: z.zone_id, state: 'counted' });
  await as('rev', 'count.recount', { line_id: n.line_id, quantity: 29, note: 'Neighbouring shelves checked' });
  await as('keep', 'adjust.submit', { line_id: n.line_id, bucket: 'accepted', cause: 'One light not found', corrective: 'Lock the cage', document_id: await file('keep', 'Count sheet') });

  // a disposal waiting for management and finance
  const old = await bring(pump, 1, { order_reference: 'Sample order 3' }, { serials: ['DP-2'] });
  await as('eng', 'stock.assess', { batch_id: old.batches[0], location_id: store, accepted: 0, held: 0, rejected: 1, note: 'Casing cracked', document_id: await file('eng', 'Inspection record') });
  await as('keep', 'disposal.submit', { batch_id: old.batches[0], location_id: store, bucket: 'rejected', quantity: 1, method: 'scrap', reason: 'Casing cracked', condition: 'Not repairable', document_id: await file('keep', 'Condition photo') });
}

/** Purchases in every stage: asked, offers, decided, sent, on the way, received, paid, disputed. */
async function buying(db, { id, day }) {
  const as = (who, op, p) => db.as(who).ok(op, p);
  const x = await db.one(`select p.id, (select id from public.work_packages where project_id = p.id and code = 'WP2') pkg from public.projects p where p.name like 'Sample aquarium%'`);
  const file = async (who, title, cls = 'FILE.A32', project = x.id, facts) => (await db.addDocument(who, { title, class_code: cls, project_id: project, facts })).document_id;
  const store = await db.val(`select id from public.stock_locations where project_id is null and is_active order by name limit 1`);
  let made = 0;
  const supplier = async (legal_name, o = {}, decided = true) => {
    const account = `SAMPLE-1000-${2041 + 137 * made++}`;
    const s = await as('acc', 'supplier.save', { legal_name, kind: 'trader', country: 'Ethiopia', contact: 'Sales desk of the sample supplier', products: 'Pumps and fittings', ...o });
    const r = await as('acc', 'payee.submit', { supplier_id: s.supplier_id, beneficiary: legal_name, bank: 'Sample bank', account, currency: o.country ? 'USD' : 'ETB', confirmed_with: 'Sales desk, on the number in the file', document_id: await file('acc', 'Bank confirmation', 'FILE.C05', null, [['Bank', 'Sample bank'], ['Account holder', legal_name], ['Account', account], ['Currency', o.country ? 'USD' : 'ETB']]) });
    if (decided) await db.decideAll(r.request_id, 'samuel', 'rev');
    return s.supplier_id;
  };
  const [near, far] = [await supplier('Sample Aqua Trade'), await supplier('Sample Overseas Pumps', { country: 'China', kind: 'manufacturer' }), await supplier('Sample Pipe House', {}, false)];
  const budget = (await as('samuel', 'budget.save', { project_id: x.id, package_id: x.pkg, name: 'Life support equipment', currency: 'ETB', tax_basis: 'included', amount: 900000, reason: 'Approved cost plan' })).budget_id;
  await as('samuel', 'budget.save', { name: 'Office and tools', currency: 'ETB', tax_basis: 'included', amount: 120000, reason: 'Yearly budget' });
  const item = async (name, o = {}) => {
    const r = await as('keep', 'item.save', { name, category: 'component', tracking: 'quantity', unit: 'piece', model: 'S-1', specification: `${name}, seawater proof`, technical: true, aliases: [], parts: [], ...o });
    await db.decideAll((await as('keep', 'item.submit', { item_id: r.item_id, difference: 'Another kind of part' })).request_id, 'rev');
    return r.item_id;
  };
  const need = async (item_id, quantity, title, { clear = true, ...o } = {}) => {
    const r = await as('eng', 'request.save', { title, purpose: 'Life support of the main tank', project_id: x.id, receiver_id: id('keep'), item_id, quantity: String(quantity), needed_on: await day(25), budget_id: budget, ...o });
    await as('eng', 'request.submit', { request_id: r.request_id });
    if (clear) await db.decideAll(await db.val(`select id from public.approval_requests where subject_type = 'buy_need' and subject_id = $1 and state = 'open'`, [r.need_id]), 'burook');
    return r.need_id;
  };
  const round = async (needs, title, o = {}) => {
    const r = await as('acc', 'round.save', { title, need_ids: needs, min_offers: '1', exception_kind: 'other', exception_reason: 'Sample: the other suppliers have no stock', currency: 'ETB', tax_basis: 'included', delivery_point: 'Company store', budget_basis: 'Approved cost plan', respond_by: await day(4), accountant_id: id('acc'), suppliers: [], rates: [{ currency: 'USD', rate: '150', on: await day(0), source: 'Sample rate' }], ...o });
    if (!o.wait) await db.decideAll(r.request_id, 'samuel');
    return r.round_id;
  };
  let quotes = 0;
  const offer = async (round_id, supplier_id, unit_price, { check = true, model = 'S-1 as asked', ...o } = {}) => {
    const lines = (await db.q('select l.id, l.quantity from public.buy_round_lines l where round_id = $1', [round_id])).map((l) => ({ line: l.id, model, units: String(l.quantity), unit_price: String(unit_price) }));
    const r = await as('acc', 'offer.save', { round_id, supplier_id, quote_no: `SAMPLE-Q${(quotes += 1)}`, issued_on: await day(0), expires_on: await day(20), currency: 'ETB', tax_basis: 'included', lines, costs: [{ kind: 'delivery', status: 'included' }], arrives_on: await day(12), date_basis: 'estimate', document_id: await file('acc', 'Sample offer', 'FILE.A30'), extract_id: await file('acc', 'Technical pages', 'FILE.A29'), ...o });
    if (check) { const rows = await db.q('select id from public.buy_offer_lines where offer_id = $1', [r.offer_id]); await db.decideAll((await as('eng', 'offer.assess', { offer_id: r.offer_id, lines: rows.map((l) => ({ line: l.id, result: 'compliant', note: 'Data sheet compared' })) })).request_id, 'burook'); }
    return r.offer_id;
  };
  const propose = async (offer_id, o = {}) => as('acc', 'order.propose', { offer_id, rationale: 'Lowest valid offer', buyer_id: id('buy'), promised_on: await day(12), location_id: store, lines: (await db.q('select y.id, r.quantity from public.buy_offer_lines y join public.buy_round_lines r on r.id = y.round_line_id where y.offer_id = $1', [offer_id])).map((l) => ({ line: l.id, quantity: String(l.quantity) })), ...o });
  const place = async (order_id, answer = {}) => {
    await as('buy', 'order.place', { order_id, channel: 'Email', recipient: 'Sales desk', total: await db.val('select total from public.buy_orders where id = $1', [order_id]) });
    if (answer) await as('buy', 'order.confirm', { order_id, reference: 'SAMPLE-OC', differences: [], document_id: await file('buy', 'Supplier confirmation'), ...answer });
  };
  const line = async (order_id) => db.one(`select id, supply_id, quantity from public.buy_order_lines where order_id = $1 and kind <> 'charge'`, [order_id]);

  // asked and waiting; cleared and to buy; offers waiting for finance; offers being compared
  const [skimmer, uv, heater, valve, probe] = [await item('Protein skimmer'), await item('UV steriliser'), await item('Tank heater'), await item('Titanium valve'), await item('Temperature probe')];
  await need(skimmer, 2, 'Skimmers for the main tank', { clear: false });
  await need(probe, 6, 'Probes for the main tank');
  await round([await need(uv, 2, 'UV for the return line')], 'UV steriliser', { wait: true });
  const compare = await round([await need(heater, 4, 'Heaters for the main tank')], 'Tank heaters', { min_offers: '2', exception_kind: undefined, exception_reason: undefined, alternatives_ok: true });
  await offer(compare, near, 14500);
  await offer(compare, far, 90, { currency: 'USD', costs: [{ kind: 'delivery', status: 'unknown' }], check: false });

  // an order waiting for finance, one to send, and one the supplier answered differently
  await propose(await offer(await round([await need(valve, 8, 'Valves for the filter room')], 'Titanium valves'), near, 6200));
  const o2 = await propose(await offer(await round([await need(await item('Check valve'), 5, 'Check valves')], 'Check valves'), near, 1800));
  await db.decideAll(o2.request_id, 'samuel');
  const o3 = await propose(await offer(await round([await need(await item('Dosing pump'), 2, 'Dosing pumps')], 'Dosing pumps'), near, 21000));
  await db.decideAll(o3.request_id, 'samuel'); await place(o3.order_id, { differences: ['delivery date'], note: 'They offer ten days later' });

  // an order from abroad: deposit paid, factory check, shipment on the way with charges and papers
  const o4 = await propose(await offer(await round([await need(await item('Circulation pump'), 4, 'Circulation pumps', { needed_on: await day(60) })], 'Circulation pumps'), far, 400, { currency: 'USD' }), { international: true, coordinator_id: id('proc'), backup_id: id('proc2'), delivery_term: 'FOB Ningbo, Incoterms 2020', factory_check: true, promised_on: await day(40), terms: [{ name: 'Deposit', kind: 'deposit', percent: '30' }, { name: 'After acceptance', kind: 'receipt', percent: '70' }] });
  await db.decideAll(o4.request_id, 'samuel'); await place(o4.order_id);
  const abroad = await line(o4.order_id);
  await as('proc', 'step.plan', { order_id: o4.order_id, steps: [{ name: 'Production', kind: 'production', days: '15', planned_on: await day(15) }, { name: 'Sea transport', kind: 'transport', days: '20', planned_on: await day(35) }] });
  const dep = await as('acc', 'payment.submit', { order_id: o4.order_id, term_id: await db.val('select id from public.buy_terms where order_id = $1 and no = 1', [o4.order_id]), amount: 480, reason: 'Deposit of 30 percent' });
  await db.decideAll(dep.request_id, 'samuel');
  await as('acc', 'payment.record', { payment_id: dep.payment_id, paid_on: await day(0), bank_ref: 'SAMPLE-FT-1', amount: 480, document_id: await file('acc', 'Bank advice') });
  await db.decideAll((await as('eng', 'factory.submit', { line_id: abroad.id, lot: 'Pumps 1 to 4', passed: '4', failed: '0', test_note: 'Pressure and noise tested', reviewer_id: id('rev'), document_id: await file('eng', 'Factory test report', 'FILE.A33') })).request_id, 'rev');
  const h = await as('buy', 'shipment.save', { title: 'Circulation pumps by sea', mode: 'sea', origin: 'Ningbo', destination: 'Addis Ababa', coordinator_id: id('proc'), backup_id: id('proc2'), processor_id: id('proc2'), planned_on: await day(38), lots: [{ line: abroad.id, quantity: '4', marks: 'LC 1 to 4', packages: '4', gross_kg: '120' }] });
  await as('proc', 'shipment.release', { shipment_id: h.shipment_id, note: 'Quantities and test report compared' });
  await as('proc', 'shipment.dispatch', { shipment_id: h.shipment_id, dispatched_on: await day(0), forecast_on: await day(45), carrier_ref: 'SAMPLE-BL-1', document_id: await file('proc', 'Bill of lading', 'FILE.C08', null) });
  await as('acc', 'charge.submit', { shipment_id: h.shipment_id, kind: 'freight', description: 'Sea freight', stage: 'estimate', amount: 600, currency: 'USD', rate: 150, rate_on: await day(0), rate_source: 'Sample rate', basis: 'weight' });

  // a local purchase from an advance: goods received, one receipt to check, one problem open
  const o5 = await propose(await offer(await round([await need(await item('Hose clamp', { technical: false }), 40, 'Clamps', { routine_reason: 'Standard part', clear: false })], 'Hose clamps'), near, 45, { check: false }));
  await db.decideAll(o5.request_id, 'samuel'); await place(o5.order_id);
  const clamps = await line(o5.order_id);
  const adv = await as('acc', 'advance.request', { order_id: o5.order_id, amount: 1800, purpose: 'Buy the clamps', settle_by: await day(3) });
  await db.decideAll(adv.request_id, 'samuel');
  await db.decideAll((await as('acc', 'payment.record', { payment_id: adv.payment_id, paid_on: await day(0), bank_ref: 'SAMPLE-FT-2', amount: 1800, document_id: await file('acc', 'Cash voucher') })).request_id, 'rev');
  const got = await as('keep', 'supply.receive', { supply_id: clamps.supply_id, quantity: 36, serials: [], document_id: await file('keep', 'Delivery note', 'FILE.A35') });
  await as('keep2', 'stock.assess', { batch_id: got.batch_ids[0], location_id: store, accepted: 36, held: 0, rejected: 0 });
  await as('buy', 'advance.spend', { advance_id: adv.advance_id, amount: 1620, spent_on: await day(0), supplier: 'Sample Aqua Trade', receipt_no: 'SAMPLE-R-1', method: 'cash', original: true, category: 'goods', line_id: clamps.id, quantity: 36, document_id: await file('buy', 'Receipt') });
  await as('buy', 'claim.open', { order_id: o5.order_id, kind: 'shortage', title: 'Four clamps are missing', line_id: clamps.id, quantity: 4, due_on: await day(2) });
}

/** One client contract with a change, a delay, a claim, notices, deadlines and payments in several states. */
async function contracts(db, { id, day }) {
  const as = (who, op, p) => db.as(who).ok(op, p);
  const val = (sql, ...a) => db.val(sql, a);
  const now = () => new Date().toISOString();
  const x = await db.one(`select id, (select id from public.work_packages where project_id = p.id and code = 'WP2') pkg, (select id from public.work_packages where project_id = p.id and code = 'WP1') basin from public.projects p where p.name like 'Sample fountain%'`);
  const file = async (who, title, cls) => (await db.addDocument(who, { title, class_code: cls, project_id: x.id })).document_id;
  const both = (r) => db.decideAll(r.request_id, 'burook', 'samuel');
  const save = (kind, o) => as('pm', 'contract.save', { project_id: x.id, kind, counterparty: 'Sample client A', signed_on: '2026-12-01', effective_on: '2026-12-01', currency: 'ETB', tax_basis: 'excluded', completion_on: '2027-06-30', ...o });
  const c = (await save('client', { title: 'Sample fountain works', number: 'SAMPLE-AGR-1', original_value: 11500000, precedence: 'Agreement, then specification, then drawings', lines: [{ code: 'L1', description: 'Nozzles', location: 'North basin', package_id: x.pkg, unit: 'piece', quantity: 40, rate: 100000 }, { code: 'L2', description: 'Pumps', package_id: x.pkg, unit: 'set', quantity: 10, rate: 90000 }, { code: 'L3', description: 'Civil works', unit: 'sum', quantity: 1, rate: 6600000 }] })).contract_id;
  await both(await as('pm', 'contract.submit', { contract_id: c }));
  await save('subcontract', { title: 'Sample stone cladding', counterparty: 'Sample stone company', number: 'SAMPLE-SUB-1', original_value: 700000, document_id: await file('pm', 'Signed subcontract', 'FILE.A03'), lines: [{ code: 'S1', description: 'Cladding', unit: 'm2', quantity: 350, rate: 2000 }] });
  const L = Object.fromEntries((await db.q('select code, id from public.com_lines where contract_id = $1', [c])).map((l) => [l.code, l.id]));
  const mandate = async (name, may, check = true) => { const m = await as('pm', 'mandate.save', { contract_id: c, organization: 'Sample client A', name, may, valid_from: '2026-12-01', document_id: await file('pm', `Authority of ${name}`, 'FILE.A06') }); if (check) await as('rev', 'mandate.check', { mandate_id: m.mandate_id, result: 'verified' }); return m.mandate_id; };
  const director = await mandate('Sample client director', ['instruct', 'price', 'time', 'certify', 'sign']);
  await mandate('Sample client engineer', ['measure'], false);

  const term = async (o, ok = true) => { const t = await as('pm', 'term.save', { contract_id: c, kind: 'notice', party: 'us', language: 'English', domain: 'technical', owner_id: id('pm'), backup_id: id('doc'), include_first: false, cutoff: '17:00', time_zone: 'Africa/Addis_Ababa', adjustment: 'none', lead_days: 3, channel: 'Courier', address: 'Sample client office', proof: 'delivery', ...o }); if (ok) await db.decideAll(t.request_id, 'burook'); return t.term_id; };
  const notice28 = await term({ title: 'Notice of a claim', clause: '20.1', page: '44', source_text: 'The Contractor shall give notice within 28 days after he became aware of the event.', meaning: 'We must write within 28 days after we knew.', trigger_event: 'We became aware', interval_value: 28, interval_unit: 'calendar_days', required_content: 'Event, date and clause' });
  await term({ title: 'Answer to our price', party: 'them', kind: 'review', clause: '12.3', source_text: 'The Engineer shall respond within 7 days.', meaning: 'The client answers a price within seven days.', trigger_event: 'They received our price', interval_value: 7, interval_unit: 'calendar_days' }, false);

  const event = async (o, review = {}) => {
    const e = await as('eng', 'event.log', { project_id: x.id, person: 'Sample client engineer', organization: 'Sample client A', channel: 'letter', location: 'North basin', happened_at: flows.inDays(-2), tags: ['change'], ...o });
    if (review) await as('pm', 'event.review', { event_id: e.event_id, contract_id: c, tags: o.tags ?? ['change'], instruction: 'requested', owner_id: id('pm'), time_effect: 'yes', cost_effect: 'yes', ...review });
    return e.event_id;
  };
  const part = async (event_id, kind, next_step) => (await as('pm', 'event.branch', { event_id, kind, owner_id: id('pm'), next_step, next_check_on: await day(4) })).id;
  await event({ title: 'Move the control room', request: 'Put the control room on the left side.', channel: 'spoken', offline: true, device_at: flows.inDays(-1), fallback: 'Called the project owner' }, null);
  await event({ title: 'Stop beside the crane', request: 'Nobody may work below the crane.', channel: 'spoken', urgent: 'Danger below the crane', tags: ['disruption'] }, null);

  // a change of the price: measured, valued with a concession, partly accepted, partly allowed
  const change = await event({ title: 'Twelve more nozzles', request: 'Please add twelve nozzles on the north side.' });
  const v = await part(change, 'variation', 'Get the answer of the client');
  const m = await as('eng', 'variation.measure', { variation_id: v, method: 'Counted together on site', measured_on: await day(0), participants: 'Sample engineer and the client engineer', document_id: await file('eng', 'Measurement sheet', 'FILE.A36'), lines: [{ line_id: L.L1, quantity: 52, joint_quantity: 52 }, { line_id: L.L2, quantity: 9 }, { code: 'V01', description: 'Control panel', unit: 'set', quantity: 1 }] });
  await db.decideAll(m.request_id, 'rev');
  const ml = Object.fromEntries((await db.q('select code, id from public.com_measure_lines where measure_id = $1', [m.measure_id])).map((l) => [l.code, l.id]));
  const w = await as('pm', 'variation.value', { variation_id: v, effective_on: await day(0), lines: [{ measure_line_id: ml.L1, basis: 'existing', source: 'Contract rate' }, { measure_line_id: ml.L2, basis: 'existing', source: 'Contract rate' }, { measure_line_id: ml.V01, basis: 'resource', source: 'Supplier quote and labour rates' }], parts: [{ measure_line_id: ml.V01, group: 'materials', what: 'Panel and switches', quantity: 1, unit_cost: 180000 }, { measure_line_id: ml.V01, group: 'labor', what: 'Electrician days', quantity: 6, unit_cost: 2500 }] });
  await both(w);
  await as('acc', 'variation.estimate', { value_id: w.value_id, amount: 960000, note: 'Supplier quotes and labour' });
  const vl = (await db.q('select l.id from public.com_value_lines l where l.value_id = $1 and l.amount > 0', [w.value_id])).map((l) => l.id);
  await db.decideAll((await as('samuel', 'concession.save', { value_id: w.value_id, kind: 'percent', percent: 5, line_ids: vl, rationale: 'Long relationship', expires_on: await day(20), partial_ok: true })).request_id, 'burook');
  const submit = async (o, cls, send = true) => {
    const r = await as('pm', 'submission.save', { respond_by: await day(7), valid_until: await day(20), owner_id: id('pm'), contents: 'Letter with its annexes', document_id: await file('pm', 'Letter to the client', cls), recipients: [{ name: 'Sample client office', address: 'Sample client office', channel: 'Courier' }], ...o });
    if (!send) return r.offer_id;
    await both(r);
    await db.decideAll(await val(`select id from public.approval_requests where subject_type = 'com_offer' and subject_id = $1 and action_code = 'A09' and state = 'open'`, r.offer_id), 'sign');
    const to = await val('select id from public.com_recipients where offer_id = $1', r.offer_id);
    const d = await as('doc', 'proof.send', { recipient_id: to, channel: 'Courier', reference: 'SAMPLE-DHL-1', sent_at: now(), result: 'sent' });
    await as('doc', 'proof.record', { dispatch_id: d.dispatch_id, delivered_at: now(), document_id: await file('doc', 'Courier receipt', 'FILE.A06') });
    await as('rev', 'proof.check', { recipient_id: to, note: 'Signed receipt seen' });
    return r.offer_id;
  };
  const offer = await submit({ variation_id: v }, 'FILE.A17');
  const ol = await db.q('select id, key, offered from public.com_offer_lines where offer_id = $1', [offer]);
  await both(await as('pm', 'reply.save', { offer_id: offer, kind: 'decision', reference: 'SAMPLE-CL-1', received_at: now(), mandate_id: director, summary: 'Nozzles and pumps accepted, the panel later', document_id: await file('pm', 'Client letter', 'FILE.A17'), lines: ol.filter((l) => l.key !== 'v01').map((l) => ({ offer_line_id: l.id, accepted: Number(l.offered) })) }));
  const budget = (await as('samuel', 'budget.save', { project_id: x.id, name: 'Changed work', currency: 'ETB', tax_basis: 'included', amount: 1200000, reason: 'Sample cost plan' })).budget_id;
  const permit = { variation_id: v, package_id: x.basin, location: 'North basin', budget_id: budget, expires_on: await day(25), owner_id: id('eng') };
  await as('pm', 'work.permit', { ...permit, route: 'agreed', scope: 'Fit twelve more nozzles', ceiling: 900000, keys: ['l1'], document_id: await file('pm', 'Client acceptance', 'FILE.A17') });
  // a second change waits for its approvals
  const other = await event({ title: 'Larger pump room', request: 'Make the pump room one metre longer.' });
  const v2 = await part(other, 'variation', 'Value it');
  const m2 = await as('eng', 'variation.measure', { variation_id: v2, method: 'From the marked drawing', measured_on: await day(0), participants: 'Sample engineer', document_id: await file('eng', 'Marked drawing', 'FILE.A36'), lines: [{ code: 'W1', description: 'Longer pump room', unit: 'm2', quantity: 12 }] });
  await db.decideAll(m2.request_id, 'rev');
  await as('pm', 'variation.value', { variation_id: v2, effective_on: await day(0), lines: [{ measure_line_id: await val('select id from public.com_measure_lines where measure_id = $1', m2.measure_id), basis: 'new', rate: 18000, source: 'Two quotes' }] });

  // a delay: deadline with two possible starts, notice on its way, time and cost asked for
  const delay = await event({ title: 'North basin closed by the client', request: 'The basin stays closed until the inspection.', tags: ['delay', 'access'], happened_at: flows.inDays(-9) });
  const k = await as('pm', 'clock.start', { term_id: notice28, event_id: delay, at: flows.inDays(-9), basis: 'Site diary', second_at: flows.inDays(-12), second_basis: 'First email' });
  const letter = async (clock, event_id, title) => as('doc', 'notice.save', { clock_id: clock, event_id, kind: 'first', title, facts: 'The client closed the north basin.', unknown: 'The days and the cost are being checked.', document_id: await file('doc', 'Notice letter', 'FILE.A06'), recipients: [{ name: 'Sample client office', address: 'Sample client office', channel: 'Courier', proof: 'delivery' }, { name: 'Sample client engineer', address: 'Site office', channel: 'Hand delivery', proof: 'delivery' }] });
  const n = await letter(k.clock_id, delay, 'North basin closed');
  await db.decideAll((await as('doc', 'notice.submit', { notice_id: n.notice_id })).request_id, 'sign');
  const sent = await as('doc', 'proof.send', { recipient_id: await val(`select id from public.com_recipients where notice_id = $1 and name = 'Sample client office'`, n.notice_id), channel: 'Courier', reference: 'SAMPLE-DHL-2', sent_at: now(), result: 'sent' });
  await as('doc', 'proof.record', { dispatch_id: sent.dispatch_id, delivered_at: now(), document_id: await file('doc', 'Courier receipt', 'FILE.A06') });
  await as('doc', 'proof.send', { recipient_id: await val(`select id from public.com_recipients where notice_id = $1 and name = 'Sample client engineer'`, n.notice_id), channel: 'Hand delivery', reference: '1', sent_at: now(), result: 'failed', note: 'Office closed' });
  const k2 = await as('pm', 'clock.start', { term_id: notice28, event_id: change, at: flows.inDays(-2), basis: 'Date of the letter' });
  await as('rev', 'clock.verify', { clock_id: k2.clock_id, trigger_id: await val('select id from public.com_triggers where clock_id = $1', k2.clock_id), basis: 'The letter carries this date' });
  await as('doc', 'notice.submit', { notice_id: (await letter(k2.clock_id, change, 'Added nozzles')).notice_id });
  const t = await part(delay, 'time', 'Wait for the answer');
  await as('eng', 'claim.time', { claim_id: t, cutoff_on: await day(0), schedule: 'Sample programme, revision 1', milestone: 'Handover', from_on: await day(-9), to_on: await day(-2), cause: 'Basin closed by the client', local_days: 8, allowance_days: 3, recovered_days: 2, requested_days: 3, day_unit: 'calendar', method: 'Programme before and after compared', document_id: await file('eng', 'Schedule comparison', 'FILE.A18') });
  await submit({ claim_id: t }, 'FILE.A18');
  const cost = await part(delay, 'cost', 'Collect the invoices');
  const source = async (what, amount, record_no) => (await as('acc', 'source.save', { project_id: x.id, cost_group: 'equipment', what, record_no, from_on: await day(-9), to_on: await day(-2), stage: 'actual', amount, currency: 'ETB', document_id: await file('acc', what, 'FILE.A17') })).source_id;
  const [crane, crew] = [await source('Crane waiting', 90000, 'SAMPLE-INV-7'), await source('Crew waiting', 40000, 'SAMPLE-TS-3')];
  await as('acc', 'source.use', { source_id: crew, variation_id: v, amount: 15000, note: 'In the panel price' });
  await as('acc', 'claim.cost', { claim_id: cost, lines: [{ source_id: crane, amount: 90000, basis: 'Invoice' }, { source_id: crew, amount: 40000, basis: 'Time sheets' }] });
  await submit({ claim_id: cost }, 'FILE.A18', false);
  await as('pm', 'claim.against', { event_id: delay, title: 'Damage to the client pavement', clause: '8.7', demanded: 60000, document_id: await file('pm', 'Client demand', 'FILE.A18') });

  // payments: one part paid, one with the client, one being checked; guarantees and retention
  const ask = async (kind, period, applied_total, o = {}) => {
    const a = await as('acc', 'certificate.prepare', { contract_id: c, kind, period, basis: 'Measured work', applied_total, document_id: await file('acc', 'Application', 'FILE.A11') });
    if (o.wait) return null;
    await db.decideAll(a.request_id, 'pm', 'samuel');
    await as('acc', 'certificate.sent', { cert_id: a.cert_id, applied_on: await day(0), reference: `SAMPLE-APP-${period}`, expected_on: await day(14) });
    if (o.sent) return null;
    await db.decideAll((await as('acc', 'certificate.record', { cert_id: a.cert_id, certificate_no: `SAMPLE-C-${kind}`, certified_on: await day(0), certified_total: applied_total, mandate_id: director, document_id: await file('acc', 'Certificate', 'FILE.A11'), ...o.certificate })).request_id, 'samuel');
    await as('acc', 'certificate.invoice', { cert_id: a.cert_id, invoice_no: `SAMPLE-LX-${kind}`, invoiced_on: await day(0), due_on: await day(20), due_basis: 'Clause 14.7', document_id: await file('acc', 'Invoice', 'FILE.A11') });
    return a.cert_id;
  };
  const pay = async (cert_id, amount, n1, check = true) => { const r = await as('acc', 'receipt.record', { contract_id: c, amount, received_on: await day(0), bank_ref: `SAMPLE-BANK-${n1}`, payer: 'Sample client A', document_id: await file('acc', 'Bank record', 'FILE.A11'), shares: [{ cert_id, amount }] }); if (check) await db.decideAll(r.request_id, 'samuel'); };
  const first = await ask('advance', 'Advance', 1150000); await pay(first, 1150000, 1);
  const month = await ask('interim', 'Month 1', 1200000, { certificate: { recovery: 200000, retention: 60000 } }); await pay(month, 700000, 2); await pay(month, 100000, 3, false);
  await ask('interim', 'Month 2', 1900000, { wait: true });
  const keep = async (o, ok = true) => { const s = await as('acc', 'security.save', { contract_id: c, owner_id: id('acc'), ...o }); if (ok) await db.decideAll(s.request_id, 'samuel'); };
  await keep({ kind: 'performance_guarantee', title: 'Performance guarantee', number: 'SAMPLE-G-1', issuer: 'Sample bank', beneficiary: 'Sample client A', amount: 1150000, expires_on: '2027-07-05', condition: 'Returned after acceptance', document_id: await file('acc', 'Guarantee', 'FILE.A04') });
  await keep({ kind: 'retention', title: 'Retention, first half', amount: 60000, condition: 'Handover accepted', due_on: await day(200) }, false);
  await as('pm', 'contract.amend', { contract_id: c, number: 'SAMPLE-AM-1', signed_on: await day(0), effective_on: await day(0), changes: 'New site address for letters', document_id: await file('pm', 'Signed amendment', 'FILE.A03') });
}

/** People and office: leave, hiring, a start, a first review, a move, a departure, letters, meetings, notices, trips and requests in several states. */
async function office(db, { id, day }) {
  const as = (k, op, p) => db.as(k).ok(op, p);
  const step = async (label, fn) => { try { return await fn(); } catch (e) { console.error(`local seed: office ${label} skipped: ${e.message}`); return null; } };
  const file = async (who, title, cls = 'FILE.C08') => (await db.addDocument(who, { title, class_code: cls })).document_id;
  const secret = (who, title) => file(who, title, 'FILE.C03');
  const at = (days, hour) => db.val(`select ((app.business_date() + $1::int)::timestamp + make_interval(hours => $2::int)) at time zone 'Africa/Addis_Ababa'`, [days, hour]).then((x) => new Date(x).toISOString());
  const work = (n) => db.val(`select d::date::text from generate_series(app.business_date() + 1, app.business_date() + 90, interval '1 day') d where app.is_working_day(d::date) order by d offset $1 limit 1`, [n]);
  const view = (who, c) => db.as(who).rpc('get_office_case', { p_id: c });
  const emh = await flows.divisionId(db), civ = await flows.divisionId(db, 'CIV');

  await step('owners', async () => {
    const own = { LEAVE: 'burook', HIRING: 'burook', PEOPLE: 'burook', LETTERS: 'doc', MEETINGS: 'doc', NOTICES: 'doc', SERVICES: 'proc', SUPPLIES: 'keep' };
    for (const p of await db.q(`select id, code, name from public.processes where owner_id is null`)) await as('burook', 'process.save', { process_id: p.id, code: p.code, name: p.name, owner_id: id(own[p.code] ?? 'burook'), backup_id: id((own[p.code] ?? 'burook') === 'burook' ? 'samuel' : 'burook'), reason: 'Sample roster' });
    for (const k of ['emp', 'eng', 'pm', 'doc', 'gone']) await as('burook', 'staff.profile', { person_id: id(k), supervisor_id: id('lead'), location: 'Sample office', reason: 'Sample roster' });
  });
  const type = async (a, b, o) => { const t = await as(a, 'leave.type_save', { unit: 'day', count_basis: 'working', source: 'Sample rule for local tests, not a company rule', ...o }); if (b) await as(b, 'leave.type_decide', { type_id: t.type_id, accept: true }); return t.type_id; };
  const annual = await type('burook', 'samuel', { code: 'ANNUAL', name: 'Annual leave', half_days: true, needs_balance: true });
  await type('samuel', 'burook', { code: 'SHORT', name: 'Short absence', unit: 'hour' });
  await type('burook', null, { code: 'SICK', name: 'Sick leave', needs_paper: true });
  for (const [k, n] of [['emp', 16], ['eng', 14.5], ['pm', 12], ['doc', 10]]) await as('burook', 'leave.balance', { person_id: id(k), type_code: 'ANNUAL', kind: 'opening', amount: n, basis: 'Sample opening list' });

  await step('free day', async () => as('burook', 'calendar.holiday', { day: await work(20), name: 'Sample holiday' }));
  await step('leave', async () => {
    const a = await as('eng', 'leave.request', { type_id: annual, starts_on: await work(3), ends_on: await work(6), reason: 'Family visit', substitute_id: id('emp'), place: 'By phone' });
    await db.decideAll(a.request_id, 'lead', 'burook');
    const open = (await view('lead', a.case_id)).covers.filter((x) => !x.settled && ['project', 'task', 'case'].includes(x.kind));
    if (open[0]) await as('lead', 'cover.plan', { case_id: a.case_id, kind: open[0].kind, subject_id: open[0].subject_id, plan: 'stand_in', person_id: id('emp'), note: 'Call the site every morning' });
    await as('emp', 'leave.request', { type_id: annual, starts_on: await work(12), ends_on: await work(14), reason: 'Rest days' });
    await as('pm', 'leave.urgent', { ends_on: await day(1), reason: 'Unwell since this morning' });
  });
  await step('hiring', async () => {
    const h = await as('lead', 'hiring.request', { role: 'Sample pump technician', division_id: emh, reason: 'Two sites need service', location: 'Sample workshop', supervisor_id: id('lead'), starts_on: await day(30), resources: 'Tool set and phone', terms: 'Sample pay range' });
    await db.decideAll(h.request_id, 'samuel', 'burook');
    const k = await as('lead', 'candidate.save', { case_id: h.case_id, name: 'Sample candidate A', contact: 'Sample phone', source: 'Own application', document_id: await secret('lead', 'Application A') });
    await as('lead', 'candidate.save', { case_id: h.case_id, name: 'Sample candidate B', source: 'Recommended by an employee' });
    const i = await as('lead', 'interview.plan', { candidate_id: k.candidate_id, interviewer_id: id('eng'), at: await at(-1, 10), place: 'Sample office', criteria: 'Pump repair, safety, reading drawings' });
    await as('eng', 'interview.answer', { interview_id: i.interview_id, advice: 'yes', feedback: 'Repaired the test pump without help' });
    await as('lead', 'interview.plan', { candidate_id: k.candidate_id, interviewer_id: id('pm'), at: await at(2, 10), criteria: 'Work with clients' });
    await as('lead', 'hiring.request', { role: 'Sample site clerk', division_id: emh, reason: 'Daily records at two sites', location: 'Sample site', supervisor_id: id('lead'), starts_on: await day(45), resources: 'Laptop' });
  });
  await step('start and first review', async () => {
    const h = await as('lead', 'hiring.request', { role: 'Sample welder', division_id: emh, reason: 'Tank frames', location: 'Sample workshop', supervisor_id: id('lead'), starts_on: await day(0), resources: 'Helmet and mask' });
    await db.decideAll(h.request_id, 'samuel', 'burook');
    const k = await as('lead', 'candidate.save', { case_id: h.case_id, name: 'Sample new welder' });
    const i = await as('lead', 'interview.plan', { candidate_id: k.candidate_id, interviewer_id: id('eng'), at: await at(-2, 10), criteria: 'Test weld' });
    await as('eng', 'interview.answer', { interview_id: i.interview_id, advice: 'yes', feedback: 'Clean test weld' });
    await as('burook', 'candidate.select', { candidate_id: k.candidate_id, reason: 'Best test weld' });
    const r = await as('burook', 'candidate.appoint', { candidate_id: k.candidate_id, email: 'sample.welder@example.test', starts_on: await day(0), terms: 'As in the signed agreement', equipment: 'Helmet and mask', access: 'Tasks and daily log' });
    await as('burook', 'staff.paper', { person_id: r.person_id, kind: 'agreement', title: 'Employment agreement', document_id: await secret('burook', 'Signed agreement') });
    await as('burook', 'onboarding.review_date', { case_id: r.case_id, review_on: await day(10), document_id: await secret('burook', 'Signed terms') });
  });
  await step('staff papers', async () => {
    await as('emp', 'staff.paper', { person_id: id('emp'), kind: 'certificate', title: 'First aid certificate', expires_on: await day(20), document_id: await secret('emp', 'First aid certificate') });
    await as('burook', 'staff.paper', { person_id: id('emp'), kind: 'identity', title: 'Copy of the identity card', due_on: await day(5) });
    const p = await as('burook', 'staff.paper', { person_id: id('eng'), kind: 'agreement', title: 'Employment agreement', document_id: await secret('burook', 'Agreement') });
    await as('samuel', 'staff.check', { paper_id: p.paper_id, outcome: 'verified', basis: 'Original seen' });
    await as('emp', 'staff.correct', { field: 'phone', value: '+251 900 000 000', reason: 'New number' });
  });
  await step('move', () => work(8).then((d) => as('lead', 'move.request', { person_id: id('doc'), division_id: civ, supervisor_id: id('lead'), starts_on: d, reason: 'Records of the civil works' })));

  const money = (await as('samuel', 'budget.save', { name: 'Sample office costs', currency: 'ETB', tax_basis: 'included', amount: 300000, reason: 'Sample yearly plan' })).budget_id;
  const advance = async (holder, amount, ref) => {
    const a = await as('acc', 'advance.request', { budget_id: money, holder_id: id(holder), amount, purpose: 'Visits and fees', settle_by: await day(6) });
    await db.decideAll(a.request_id, 'samuel', 'burook');
    await db.decideAll((await as('acc', 'payment.record', { payment_id: a.payment_id, paid_on: await day(0), bank_ref: ref, amount, document_id: await file('acc', 'Bank slip', 'FILE.C04') })).request_id, 'rev');
    return a.advance_id;
  };
  await step('departure', async () => {
    const a = await advance('gone', 12000, 'SAMPLE-FT-91');
    await as('gone', 'advance.spend', { advance_id: a, amount: 11920, spent_on: await day(0), supplier: 'Sample office fee', receipt_no: 'SAMPLE-R-91', method: 'cash', original: true, category: 'fees', document_id: await file('gone', 'Fee receipt', 'FILE.C04') });
    const d = await as('burook', 'departure.open', { person_id: id('gone'), effective_at: await at(1, 17), reason: 'Sample: leaves on own wish' });
    if (d.request_id) await db.decideAll(d.request_id, 'samuel', 'burook');
  });
  await step('letters', async () => {
    const i = await as('doc', 'letter.receive', { sender: 'Sample trade office', their_ref: 'SAMPLE-TO-77', subject: 'Question about the license', received_at: await at(-1, 10), channel: 'Post', document_id: await file('doc', 'Letter of the trade office'), owner_id: id('emp'), answer_by: await at(4, 16) });
    await as('emp', 'letter.accept', { case_id: i.case_id, answer_by: await at(3, 16) });
    const o = await as('emp', 'letter.draft', { recipient: 'Sample trade office', subject: 'Answer about the license', answers_id: i.case_id, signature: true, document_id: await file('emp', 'Draft answer') });
    await as('emp', 'letter.submit', { case_id: o.case_id });
    await as('doc', 'letter.receive', { sender: 'Sample supplier', subject: 'New price list', received_at: await at(0, 0), channel: 'Email', document_id: await file('doc', 'Price list letter'), owner_id: id('pm') });
    const s = await as('pm', 'letter.draft', { recipient: 'Sample client A', subject: 'Visit on site next week', signature: true, document_id: await file('pm', 'Letter to client A') });
    await db.decideAll((await as('pm', 'letter.submit', { case_id: s.case_id })).request_id, 'sign');
    await as('doc', 'letter.send', { case_id: s.case_id, method: 'Courier', tracking: 'SAMPLE-C-1', document_id: await file('doc', 'Signed letter') });
  });
  await step('meetings', async () => {
    await as('emp', 'meeting.save', { title: 'Weekly site meeting', at: await at(1, 9), until: await at(1, 10), chair_id: id('lead'), people: [id('eng'), id('pm'), id('keep')], agenda: 'Progress, material, safety', place: 'Sample office' });
    const m = await as('emp', 'meeting.save', { title: 'Late pump delivery', at: new Date(Date.now() - 7200000).toISOString(), until: new Date(Date.now() - 3600000).toISOString(), chair_id: id('lead'), people: [id('eng'), id('keep')], agenda: 'Late pumps', place: 'Sample office' });
    await as('emp', 'minutes.save', { case_id: m.case_id, decisions: 'Ask for offers for two spare pumps', present: [id('lead'), id('eng')], actions: [{ title: 'Ask for two offers', result: 'Two written offers', person_id: id('eng'), due_on: await day(5) }] });
  });
  await step('notices', async () => {
    const n = await as('doc', 'memo.save', { type: 'memo', title: 'Office closed for repair', summary: 'The main office is closed on the first day of next month. Work from the site office.', audience: 'all', issuer_id: id('burook'), confirm_by: await day(4), document_id: await file('doc', 'Notice about the office', 'FILE.C07') });
    if (n.request_id) await db.decideAll(n.request_id, 'burook', 'samuel');
    await as('emp', 'memo.receive', { case_id: n.case_id, question: 'Is the workshop open?' });
    await as('eng', 'memo.receive', { case_id: n.case_id, received: true });
    await as('doc', 'memo.save', { type: 'policy', title: 'Sample rule for company phones', summary: 'Lock the phone with a code.', audience: 'all', issuer_id: id('burook'), document_id: await file('doc', 'Phone rule', 'FILE.C07') });
  });
  await step('trips', async () => {
    await as('eng', 'travel.request', { destination: 'Sample city', purpose: 'Survey of the new site', starts_on: await work(15), ends_on: await work(16), itinerary: 'Company car, one night', result: 'Survey sheet', cost: 6000, currency: 'ETB', cost_basis: 'Two offers', advance: true });
    const t = await as('pm', 'travel.request', { destination: 'Sample client site', purpose: 'Agree the start date', starts_on: await day(0), ends_on: await day(0), itinerary: 'Company car, back in the evening', result: 'Signed note', cost: 0 });
    if (t.request_id) await db.decideAll(t.request_id, 'lead', 'burook', 'samuel');
  });
  await step('errands', async () => {
    const a = await advance('proc', 5000, 'SAMPLE-FT-92');
    const ask = async (who, subject) => (await as(who, 'errand.ask', { office: 'Sample land office', subject, result: 'Stamped copy', due_on: await day(6), limit: 500, owner_id: id('proc') })).case_id;
    const one = await ask('emp', 'Copy of the site map'), two = await ask('pm', 'Question about the permit');
    await as('proc', 'errand.visit', { office: 'Sample land office', at: new Date(Date.now() - 60000).toISOString(), amount: 100.01, supplier: 'Sample taxi', receipt_no: 'SAMPLE-TX-1', method: 'cash', advance_id: a, document_id: await file('proc', 'Taxi receipt', 'FILE.C04'), cases: [{ case_id: one, outcome: 'Map asked for, ready in three days', next_check_at: flows.inDays(3) }, { case_id: two, outcome: 'Answer in one week', next_check_at: flows.inDays(7) }] });
  });
  await step('supplies and support', async () => {
    const tape = await db.val(`select id from public.stock_items where name = 'Sealing tape'`);
    await as('emp', 'supplies.ask', { item_id: tape, quantity: 2, purpose: 'Workshop', needed_on: await day(2) });
    await as('doc', 'supplies.ask', { description: 'Printer paper A4', unit: 'pack', quantity: 5, purpose: 'Office printer', needed_on: await day(4) });
    const s = await as('emp', 'support.ask', { subject: 'No mail on the phone', text: 'Since this morning', type: 'program', stops_work: true });
    await as('ops', 'support.step', { case_id: s.case_id, state: 'outside', text: 'Asked the provider', waiting_for: 'Mail provider', next_check_at: flows.inDays(1) });
    const d = await as('keep', 'support.ask', { subject: 'Label printer prints blank', text: 'All labels are white', type: 'device' });
    await as('ops', 'support.step', { case_id: d.case_id, state: 'check', text: 'New ribbon fitted' });
  });
  await step('regular duties', async () => {
    const pr = await db.val(`select id from public.processes where code = 'SUPPLIES'`), wd = await db.val('select extract(isodow from app.business_date())::int');
    const s = await as('keep', 'duty.plan', { title: 'Count the printer paper', process_id: pr, owner_id: id('keep2'), backup_id: id('keep'), steps: 'Count the packs and note the number', every: 'week', day: wd, starts_on: await day(-7) });
    if ((await db.val('select state from public.office_schedules where id = $1', [s.schedule_id])) === 'proposed') await as('burook', 'duty.set', { schedule_id: s.schedule_id, state: 'active', reason: 'Sample' });
    await as('keep', 'duty.plan', { title: 'Check the fire extinguishers', process_id: pr, owner_id: id('keep'), backup_id: id('keep2'), steps: 'Look at the pressure and the date of each one', every: 'quarter', day: 1, month: 1, needs_paper: true });
    await db.val('select public.worker_tick()');
  });
}

const SAYS = {
  'Sample offer SQ-88.pdf': [['From', 'Sample supplier'], ['Offer number', 'SQ-88'], ['For', 'Fountain pump, one piece']],
  'Sample scan 14.pdf': [['Scan', '14'], ['Page', '1 of 2, the second page was not scanned']],
};

/** Assistance: received files and details in every state. No language model is called: prepared results are handed in like the worker does it, and the sample approval ends again. */
async function assistance(db, { id, day, a, b }) {
  const as = (k, op, p) => db.as(k).ok(op, p);
  const step = async (label, fn) => { try { return await fn(); } catch (e) { console.error(`local seed: assistance ${label} skipped: ${e.message}`); return null; } };
  // the same content under two names gives the same checksum, as a file sent twice does
  const upload = async (who, filename, content = filename) => {
    const file = { ...sampleFile(content, SAYS[content]), filename };
    return db.storeSample(who, file, sha256(file.body));
  };
  const send = async (who, name, o = {}, content = name) => (await as(who, 'assist.send', { channel: 'Email', file_ids: [await upload(who, name, content)], ...o })).intake_id;
  const doc = async (who, title, cls, project_id = null, facts) => (await db.addDocument(who, { title, class_code: cls, project_id, facts })).document_id;
  const read = async (who, d, kind_code, o = {}) => (await as(who, 'assist.read', { document_id: d, kind_code, ...o })).job_id;
  const settle = async (who, job, rows, row = 0) => {
    const all = await db.q('select * from public.ai_fields where job_id = $1', [job]);
    return as(who, 'assist.field', { job_id: job, fields: Object.entries(rows).map(([key, v]) => { const x = all.find((y) => y.key === key && y.row_no === row), [value, reason] = Array.isArray(v) ? v : [v]; return { id: x.id, version: x.version, value, ...(reason ? { reason } : {}) }; }) });
  };
  const cell = (key, original, value = original, o = {}) => ({ key, row: 0, original, value, unit: null, page: 1, doubt: null, ...o });

  await step('owners', async () => { for (const s of await db.q('select code from public.ai_services order by code')) if (s.code !== 'AI08') await as('burook', 'assist.owner', { service: s.code, owner_id: id(['AI06', 'AI07'].includes(s.code) ? 'lead' : 'ops'), backup_id: id('doc') }); });
  await step('received files', async () => {
    await send('eng', `${await db.val('select ref from public.projects where id = $1', [a.id])} and ${await db.val('select ref from public.projects where id = $1', [b.id])} pump sheet.pdf`, { project_id: a.id, note: 'Both sites use this pump' });
    const first = await send('emp', 'Sample offer SQ-88.pdf', { project_id: a.id, kind_code: 'offer', sender: 'Sample supplier' });
    await as('doc', 'assist.file', { intake_id: first, title: 'Sample offer SQ-88', filing_class: 'FILE.A30', project_id: a.id, kind_code: 'offer', owner_id: id('acc') });
    await send('proc', 'Offer from the supplier.pdf', { sender: 'Sample supplier' }, 'Sample offer SQ-88.pdf');
    const asked = await send('emp', 'Sample scan 14.pdf', { channel: 'Scan' });
    await as('doc', 'assist.ask_sender', { intake_id: asked, question: 'Page 2 is missing. Which project is it for?', due_on: await day(2) });
    await as('burook', 'assist.discard', { intake_id: await send('eng', 'Sample holiday photo.png', { channel: 'Messaging' }), reason: 'Private picture, not a company record' });
  });
  await step('checks by hand', async () => {
    const paper = await doc('proc', 'Sample permit copy for reading', 'FILE.C02', null, [['Issued to', 'Luxurycon'], ['Number', 'SAMPLE-77'], ['Covers', 'Construction']]), p = await read('proc', paper, 'licence', { owner_id: id('proc') });
    await settle('proc', p, { entity_name: 'Luxurycon', instrument_no: 'SAMPLE-77' });
    const slip = await doc('proc', 'Sample filing slip', 'FILE.C02', null, [['Office', 'Sample trade office'], ['Application', 'SAMPLE-APP-9'], ['Filed on', await day(0)]]), r = await read('proc', slip, 'receipt', { owner_id: id('proc') });
    await settle('proc', r, { office: 'Sample trade office', application_ref: 'SAMPLE-APP-9', filed_on: await day(0) }); await as('proc', 'assist.finish', { job_id: r });
    const back = await read('keep', await doc('keep', 'Sample delivery note 5', 'FILE.C06', null, [['Delivery note', '5'], ['Line 1', 'Sample brass fitting, 12 pieces'], ['Line 2', 'Sample hose, quantity cut off on this copy']]), 'delivery', { owner_id: id('keep') });
    await as('keep', 'assist.return', { job_id: back, person_id: id('keep2'), problem: 'The quantity of line 2 is cut off on the copy', due_on: await day(2) });
  });
  await step('details prepared by a model', async () => {
    const terms = { provider: 'Sample provider', model: 'claude-opus-5-6', classes: ['TEAM'], services: ['AI05', 'AI08', 'AI11'], location: 'Sample location', retention: '30 days', reuse: 'No training on our records', access_roles: 'IT administrator', deletion: 'By the provider after 30 days' };
    const p = await as('ops', 'assist.provider', terms); await as('burook', 'assist.decide', { provider_id: p.provider_id, accept: true });
    const letter = await read('pm', await doc('pm', 'Sample letter about the opening', 'FILE.A06', a.id, [['From', 'Sample client A'], ['Our reference', 'SC-A/14'], ['Date', '03/04/2026'], ['Subject', 'Opening day of the fountain'], ['', 'Please add two lights at the north side.']]), 'letter', { owner_id: id('pm') });
    const site = await read('pm', await doc('pm', 'Sample site sheet', 'FILE.A39', a.id, [['Date', await day(-1)], ['Place', 'Basin, bay 2'], ['Concrete', '12.5 m3']]), 'site', { owner_id: id('pm') });
    await db.val('select public.worker_tick()');
    for (let n = 0; n < 60; n += 1) {
      const [j] = await db.val('select public.worker_claim_ai(1)'); if (!j) break;
      const body = j.purpose === 'explain' ? { en: 'The report shows the work of the day. Read the open points first.', am: 'ሪፖርቱ የዕለቱን ሥራ ያሳያል። በመጀመሪያ ያልተጠናቀቁትን ነጥቦች ያንብቡ።' }
        : j.job_id === letter ? { fields: [cell('sender', 'Sample client A'), cell('their_ref', 'SC-A/14'), cell('letter_date', '03/04/2026', null, { doubt: 'Day and month can be read both ways.' }), cell('subject', 'Opening day of the fountain'), cell('instruction', 'Please add two lights at the north side.'), cell('answer_by', null)] }
          : j.job_id === site ? { fields: [cell('observed_on', await day(-1)), cell('location', 'Basin, bay 2'), cell('item', 'Concrete', 'Concrete', { row: 1 }), cell('quantity', '12.5', '12.5', { row: 1, unit: 'm3' }), cell('unit', 'm3', 'm3', { row: 1 })] } : { fields: [] };
      await db.val('select public.worker_ai_result($1, $2, $3::jsonb, $4::jsonb)', [j.job_id, j.lease, JSON.stringify(body), JSON.stringify({ input: 1000, output: 200 })]);
    }
    await settle('pm', site, { observed_on: await day(-1), location: 'Basin, bay 2' }); await settle('pm', site, { item: 'Concrete', quantity: '12.5', unit: 'm3' }, 1);
    await as('pm', 'assist.finish', { job_id: site }); await as('pm', 'assist.sample', { job_id: site, by_hand: 12, preparing: 1, reviewing: 4, correcting: 0 });
    await as('burook', 'assist.stop', { reason: 'Sample approval ended. No model is used here' });
    await as('ops', 'assist.provider', { ...terms, provider: 'Anthropic' });
  });
  await step('services', async () => {
    const now = await db.one(`select c.instructions from public.ai_services s join public.ai_configs c on c.id = s.config_id where s.code = 'AI05'`);
    await as('ops', 'assist.config', { service: 'AI05', instructions: `${now.instructions} Copy the reference number of the sender exactly.`, change_note: 'References were cut short' });
    await as('ops', 'assist.pause', { service: 'AI08', reason: 'Sample test of the pause' });
  });
  await step('questions', async () => {
    const ask = (who, question, o = {}) => as(who, 'assist.ask', { question, ...o });
    const x = await ask('eng', 'What is the progress?', { project_id: a.id }); await ask('eng', 'What do I do next?'); await ask('eng', 'Which drawing is current?', { project_id: a.id }); await ask('keep', 'Are 8 jet nozzles free?'); await ask('pm', 'Which deadlines are open?', { project_id: a.id }); await ask('emp', 'What is the weather?');
    await as('eng', 'assist.wrong', { answer_id: x.answer_id, reason: 'The accepted amount is older than the last inspection' });
  });
}

/** A first release in preparation: scope, one loaded and one open import, tests, a problem, training, trial days and a recovery. */
async function rollout(db, { id }) {
  const at = flows.inDays, day = (n) => db.val('select (app.business_date() + $1::int)::text', [n]);
  const { release_id } = await db.as('ops').ok('rollout.save', { title: 'Main office, first part', scope: 'Purchase requests and leave of the main office', build: 'sample build 1', coordinator_id: id('pm'), backup_id: id('lead'), restrictions: 'No payments. Amharic papers are read by a person.', stop_conditions: 'A wrong approval, a lost record or a disclosure', database_version: 'sample 44', configuration: 'sample settings 1', dataset: 'Sample records' });
  const ok = (who, op, p = {}) => db.as(who).ok(`rollout.${op}`, { release_id, ...p }), item = async (code) => (await db.one('select id from public.ro_items where release_id = $1 and code = $2', [release_id, code])).id;
  await ok('pm', 'process', { name: 'Purchase requests', old_source: 'Paper request book', new_source: 'Purchase requests in the platform', owner_id: id('acc'), backup_id: id('buy') });
  await ok('pm', 'process', { name: 'Leave requests', old_source: 'Paper leave form', new_source: 'Leave in the platform', owner_id: id('keep'), backup_id: id('doc') });
  await ok('pm', 'process', { name: 'Payments', included: false, old_source: 'Accounting system', reason: 'Finance starts later' });
  await ok('pm', 'plan', { starts_at: at(12), meeting_at: at(11), resume_by: at(13), margin_minutes: 60, support_id: id('ops'), support_backup_id: id('eng'), stopper_id: id('lead'), continuity_id: id('acc'), monitoring: 'Support watches errors and waiting work every hour', next_review_at: at(13) });
  await ok('pm', 'assign', { codes: ['TA01', 'TA02', 'TA03', 'BA01'], owner_id: id('emp'), due_at: at(3) }); await ok('pm', 'assign', { codes: ['G05'], owner_id: id('ops'), due_at: at(-1) });
  await ok('ops', 'done', { item_id: await item('G05'), evidence: 'Access list compared with the staff list', checker_id: id('pm') });
  const run = async (code, o) => (await ok('emp', 'attempt', { item_id: await item(code), role_used: 'Employee', start_values: 'Fresh sample records', action: 'Followed the written steps', actual: 'As expected', outcome: 'pass', evidence: 'Screen copies in the test folder', reviewer_id: id('eng'), ...o })).run_id;
  await ok('eng', 'review', { run_id: await run('TA01'), accept: true }); await run('TA02');
  const bad = await run('TA03', { actual: 'The second screen showed the older amount', outcome: 'fail' }); await ok('eng', 'review', { run_id: bad, accept: true });
  await ok('emp', 'defect', { severity: 'S2', title: 'An old amount stays on the second screen', affected: 'Purchase requests', role_used: 'Employee', expected: 'Both screens show the new amount', actual: 'The second screen shows the old one until it is opened again', impact: 'Somebody could decide on an old amount', evidence: 'Attempt 1', owner_id: id('ops'), next_review_at: at(1), run_id: bad });
  await ok('pm', 'defect', { severity: 'S4', title: 'A label is cut on a small phone', affected: 'Leave requests', role_used: 'Project manager', expected: 'The whole word', actual: 'The last letters are missing', impact: 'None for the work', evidence: 'Screen copy 4', owner_id: id('ops'), next_review_at: at(6) });
  const t = (await ok('pm', 'trainee', { person_id: id('acc'), part: 'accountant', is_backup: false })).trainee_id; await ok('pm', 'trainee', { person_id: id('emp'), part: 'employee', is_backup: false }); await ok('pm', 'trainee', { person_id: id('keep'), part: 'store', is_backup: true });
  await ok('pm', 'train', { trainee_id: t, held_on: await day(-2), exercise: 'A purchase request from an empty form to its receipt', unaided: true, passed: true });
  await ok('pm', 'day', { on_date: await day(-2), compared: '6 requests, 2 decisions and 3 deadlines in both records', shows: ['without_ai'] });
  await ok('pm', 'day', { on_date: await day(-1), compared: '4 requests and 1 decision in both records', difference: 'One request is only in the paper book', source: 'Paper request book, line 214', owner_id: id('acc'), shows: ['phone'] });
  await ok('ops', 'recovery', { incident_at: at(-3), point_at: at(-3 - 10 / 1440), restored_at: at(-3 + 95 / 1440), fallback_minutes: 40, manifest: 'Database, files and settings of sample build 1', external: 'Two sample orders compared with the supplier', confirmer_id: id('acc') });
  const source = { content: 'opening', location: 'Archive disk, folder 1, read only', extracted_at: at(-2), cutoff_at: at(-2.1), custodian_id: id('doc'), key_column: 'No', reviewer_id: id('rev') };
  const staff = [{ No: 'E-101', Name: 'Sample moved employee one', Office: 'EMH' }, { No: 'E-102', Name: 'Sample moved employee two', Office: 'EMH' }];
  const bring = async (code, target, rows, mapping, o) => { const l = (await ok('ops', 'import', { item_id: await item(code), target, ...source, rows, expected_rows: rows.length, ...o })).load_id; await db.as('ops').ok('rollout.map', { load_id: l, mapping }); return l; };
  const a = await bring('MB01', 'people', staff, { full_name: 'Name', primary_division_id: 'Office' }, { source_system: 'Sample staff list', owner_id: id('acc') });
  for (const _ of [1, 2]) await db.as('burook').ok('rollout.rehearse', { load_id: a });
  await db.as('rev').ok('rollout.sign', { load_id: a, accept: true, parents: true, access: true, left_out: true, note: 'Compared with the signed staff list' }); await db.as('burook').ok('rollout.load', { load_id: a, restore_point: 'Sample backup 7' });
  await bring('MB06', 'suppliers', [{ No: 'V-1', Name: 'Sample Nile Pumps', Kind: 'trader', Registration: '100', Balance: '1,200.00' }, { No: 'V-2', Name: 'Sample Nile pumps', Kind: 'trader', Registration: '200', Balance: '800.00' }, { No: 'V-3', Name: 'Sample steel works', Kind: 'manufacturer', Registration: '300', Balance: '0.00' }, { No: 'V-4', Name: 'Sample glass house', Kind: 'factory', Registration: '', Balance: '45.50' }],
    { legal_name: 'Name', kind: 'Kind', registration: 'Registration' }, { source_system: 'Sample vendor list', owner_id: id('acc'), totals: [{ label: 'Open balances', column: 'Balance', expected: '2,045.50' }] });
}
