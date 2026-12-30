// Volume 10: engineering, operations and quality. The EQ numbers are the acceptance cases of page 20.
// EQ12 (a missing daily report is not inactivity) is proved by T15 in 06-reports-forms-commands.
import { test, before, after } from 'node:test';
import assert from 'node:assert/strict';
import { createDb } from './helpers/db.mjs';
import * as f from './helpers/flows.mjs';

let db, ex, wpNozzles, wpBasin, P;
const day = f.dayIn;
before(async () => {
  db = await createDb();
  await f.cast(db);
  await db.addPerson('rev2', 'Liya Bekele', { division: 'AIT', roles: [{ role: 'REV' }] });
  ex = await f.executingProject(db, { name: 'Lakeside fountain', packages: [
    { code: 'WP1', name: 'Nozzles', weight: 45, measurement: 'quantity', unit: 'nozzle', baseline_quantity: 60 },
    { code: 'WP2', name: 'Civil basin', weight: 55, measurement: 'milestone' },
  ] });
  [wpNozzles, wpBasin] = ex.packages;
  await db.as('pm').ok('package.release', { package_id: wpBasin, readiness_note: 'Basin access given' });
  P = Object.fromEntries(Object.entries(db.people).map(([k, v]) => [k, v.id]));
});
after(async () => { await db?.close(); });

async function refused(who, op, payload, code, re) {
  const r = await db.as(who).cmd(op, payload);
  assert.equal(r.ok, false, `${op} should be refused for ${who}`);
  if (code) assert.equal(r.code, code, `${op}: ${r.code} ${r.message}`);
  if (re) assert.match(r.message, re);
  return r;
}
const evidence = async (who, title, cls = 'FILE.A39', project = ex.id) => (await db.addDocument(who, { title, class_code: cls, project_id: project })).document_id;
async function decideOne(requestId, who, outcome = 'approve', extra = {}) {
  const [g] = (await db.gates(requestId)).filter((x) => x.state === 'pending');
  return db.decide(g.id, who, outcome, extra);
}
/** A technical document released by an independent checker for one use. */
async function released(title, cls, use, { links = [], author = 'eng', project = ex.id } = {}) {
  const d = await db.addDocument(author, { title, class_code: cls, project_id: project, kind: 'authored' });
  for (const [target_kind, target_id] of links) await db.as(author).ok('design.link', { document_id: d.document_id, target_kind, target_id });
  const s = await db.as(author).ok('document.submit', { revision_id: d.revision_id, route: 'check', reviewer_id: P.rev, approved_use: use });
  const r = await decideOne(s.request_id, 'rev');
  assert.equal(r.ok, true, r.message);
  return d;
}
const issue = (revision_id, purpose, extra = {}) => db.as('pm').cmd('document.issue', { revision_id, purpose, channel: 'Site handover', recipients: [{ person_id: P.eng, ack_required: true }], ...extra });
async function issued(doc, purpose, extra) {
  const r = await issue(doc.revision_id, purpose, extra);
  assert.equal(r.ok, true, r.message);
  const rc = await db.one('select id from public.document_issue_recipients where issue_id = $1', [r.issue_id]);
  await db.as('eng').ok('document.acknowledge', { recipient_id: rc.id });
  return r.issue_id;
}
async function newRevision(who, document_id, why) {
  const up = await db.as(who).ok('document.begin_upload', { filename: 'next.pdf', size_bytes: 10, mime_type: 'application/pdf' });
  await db.as(who).q('insert into storage.objects (bucket_id, name) values ($1, $2)', [up.bucket, up.path]);
  return db.as(who).ok('document.new_revision', { document_id, change_reason: why, file_ids: [up.file_id] });
}
async function check(o) {
  const q = await db.as('eng').ok('quality.save', { package_id: wpBasin, kind: 'hold', criterion: 'As stated in the method', reviewer_id: P.rev, ...o });
  await db.as('burook').ok('quality.decide', { quality_point_id: q.quality_point_id, outcome: 'confirm' });
  return q.quality_point_id;
}
const soon = () => new Date(Date.now() + 3600000).toISOString();
async function inspect(quality_point_id, result, { request = {}, record = {}, decide = {}, project = ex.id } = {}) {
  const r = await db.as('eng').ok('inspection.request', { quality_point_id, planned_at: soon(), ...request });
  const doc = await evidence('eng', `Record ${r.ref}`, 'FILE.A55', project);
  await db.as('eng').ok('inspection.record', { inspection_id: r.inspection_id, observations: 'Checked on site', environment: 'field', document_id: doc, ...record });
  const d = await db.as('rev').ok('inspection.decide', { inspection_id: r.inspection_id, result, note: result === 'accepted' ? null : 'Criterion not met', ...decide });
  return { ...r, ...d };
}
/** Assign, do, and accept the corrective task. The defect is then ready for reinspection. */
async function correct(defect_id, disposition = 'correction') {
  const d = await db.one('select state from public.defects where id = $1', [defect_id]);
  if (d.state === 'reported') await db.as('eng').ok('defect.contain', { defect_id, containment: 'Only the listed scope is on hold', cause_class: 'internal_error' });
  const a = await db.as('pm').ok('defect.assign', { defect_id, disposition, owner_id: P.eng, verifier_id: P.rev, due_at: f.inDays(3), instructions: 'Correct and photograph' });
  await db.as('eng').ok('task.acknowledge', { task_id: a.task_id });
  await db.as('eng').ok('task.start', { task_id: a.task_id });
  const ev = await db.addDocument('eng', { title: 'Correction photos', class_code: 'FILE.A39', project_id: ex.id });
  const s = await db.as('eng').ok('task.submit', { task_id: a.task_id, summary: 'Corrected', evidence: [{ document_id: ev.document_id, revision_id: ev.revision_id }] });
  const r = await decideOne(s.request_id, 'pm', 'approve', {});
  assert.equal(r.ok, true, r.message);
  return a.task_id;
}
const defectState = (id) => db.val('select state from public.defects where id = $1', [id]);

test('EQ01: an unresolved critical assumption holds the drawing and names the input and its owner', async () => {
  const i = await db.as('eng').ok('input.save', { project_id: ex.id, name: 'Water supply pressure', value: '3', unit: 'bar', is_critical: true, owner_id: P.pm, need_by: day(5) });
  const d = await db.addDocument('eng', { title: 'Hydraulic drawing', class_code: 'FILE.A22', project_id: ex.id, kind: 'authored' });
  await db.as('eng').ok('design.link', { document_id: d.document_id, target_kind: 'input', target_id: i.input_id });
  const s = await db.as('eng').ok('document.submit', { revision_id: d.revision_id, route: 'check', reviewer_id: P.rev, approved_use: 'installation' });
  const held = await decideOne(s.request_id, 'rev');
  assert.equal(held.ok, false);
  assert.match(held.message, /Water supply pressure.*Hana Tesfaye/);
  await refused('eng', 'input.verify', { input_id: i.input_id, value: '3', unit: 'bar', origin: 'Gauge' }, 'forbidden');
  await db.as('pm').ok('input.verify', { input_id: i.input_id, value: '3', unit: 'bar', origin: 'Gauge reading' });
  assert.equal((await decideOne(s.request_id, 'rev')).ok, true);

  // the value changes later: the released drawing is flagged and cannot be issued until it is assessed
  await db.as('eng').ok('input.save', { input_id: i.input_id, name: 'Water supply pressure', value: '2', unit: 'bar', is_critical: true, owner_id: P.pm });
  await db.as('pm').ok('input.verify', { input_id: i.input_id, value: '2', unit: 'bar', origin: 'Second reading' });
  const r = await issue(d.revision_id, 'installation');
  assert.equal(r.code, 'blocked_dependency');
  const m = await db.one(`select id from public.impact_items where target_id = $1 and state = 'awaiting'`, [d.document_id]);
  await db.as('eng').ok('impact.assess', { impact_id: m.id, outcome: 'unaffected', reason: 'Pump curve covers 2 bar' });
  await refused('eng', 'impact.assess', { impact_id: m.id, outcome: 'affected', reason: 'x' }, 'forbidden');
  assert.equal((await issue(d.revision_id, 'installation')).ok, true);
});

test('EQ02: a designer cannot verify their own calculation, and the checker must be qualified', async () => {
  const d = await db.addDocument('eng', { title: 'Pump calculation', class_code: 'FILE.A21', project_id: ex.id, kind: 'authored' });
  await refused('eng', 'document.submit', { revision_id: d.revision_id, route: 'check', reviewer_id: P.eng }, 'authority_conflict');
  await refused('eng', 'document.submit', { revision_id: d.revision_id, route: 'check', reviewer_id: P.emp }, 'forbidden', /qualified checker/);
  await db.as('eng').ok('document.submit', { revision_id: d.revision_id, route: 'check', reviewer_id: P.rev });
});

test('EQ03: a decision on an old revision is refused and the earlier evidence is kept', async () => {
  const d = await db.addDocument('eng', { title: 'Pipe routing', class_code: 'FILE.A22', project_id: ex.id, kind: 'authored' });
  const s1 = await db.as('eng').ok('document.submit', { revision_id: d.revision_id, route: 'check', reviewer_id: P.rev });
  const [g1] = await db.gates(s1.request_id);
  assert.equal((await db.decide(g1.id, 'rev', 'return')).ok, true);
  const r2 = await newRevision('eng', d.document_id, 'Comments answered');
  await db.as('eng').ok('document.submit', { revision_id: r2.revision_id, route: 'check', reviewer_id: P.rev });
  assert.equal((await db.decide(g1.id, 'rev')).ok, false, 'the first review cannot be decided again');
  assert.equal(await db.val('select count(*)::int from public.document_revisions where document_id = $1', [d.document_id]), 2);
  assert.equal(await db.val('select state from public.approval_gates where id = $1', [g1.id]), 'returned');
});

test('EQ04: a visualization, or a drawing released for another use, never becomes an installation issue', async () => {
  const v = await db.addDocument('eng', { title: 'Night show visualization', class_code: 'FILE.A23', project_id: ex.id });
  assert.match((await issue(v.revision_id, 'installation')).message, /visualization/);
  const d = await released('Nozzle shop drawing', 'FILE.A22', 'fabrication');
  assert.equal((await issue(d.revision_id, 'Installation')).code, 'policy_hold');
  assert.equal((await issue(d.revision_id, 'fabrication')).ok, true);
});

test('EQ05: a drawing withdrawn for one place stays valid for the others', async () => {
  const d = await released('Basin wall detail', 'FILE.A22', 'installation');
  const north = await issued(d, 'installation', { zone: 'North basin' });
  await issued(d, 'installation', { zone: 'South basin' });
  await db.as('pm').ok('document.withdraw_issue', { issue_id: north, reason: 'Wall moved' });
  const valid = (z) => db.val(`select app.valid_issue($1, 'installation', $2, null)`, [d.document_id, z]);
  assert.equal(await valid('North basin'), null);
  assert.ok(await valid('south basin'));
});

let modelA;
const compliance = [{ requirement: 'Flow at 20 m', offered: '60 m3/h', result: 'complies' }];
test('EQ06: a substitute needs its own technical decision and an assessment of everything that used the first model', async () => {
  const data = await evidence('eng', 'Data sheet A', 'FILE.A24');
  const a = await db.as('eng').ok('submittal.save', { project_id: ex.id, package_id: wpNozzles, title: 'Jet nozzle', specification: 'DN25 brass jet', manufacturer: 'Oase', model: 'J25', data_document_id: data, compliance });
  const sa = await db.as('eng').ok('submittal.submit', { submittal_id: a.submittal_id });
  assert.equal((await decideOne(sa.request_id, 'eng')).ok, false);
  assert.equal((await decideOne(sa.request_id, 'burook')).ok, true);
  modelA = a.submittal_id;
  const d = await released('Nozzle calculation', 'FILE.A21', null, { links: [['submittal', modelA]] });

  const bare = await db.as('eng').ok('submittal.save', { project_id: ex.id, title: 'Cheaper nozzle', specification: 'DN25', manufacturer: 'Other', model: 'X25', replaces_id: modelA, compliance: [] });
  assert.equal(bare.to_assess, 1);
  await refused('eng', 'submittal.submit', { submittal_id: bare.submittal_id }, 'missing_evidence');
  await db.as('eng').ok('submittal.save', { submittal_id: bare.submittal_id, title: 'Cheaper nozzle', specification: 'DN25', manufacturer: 'Other', model: 'X25', data_document_id: data, compliance });
  await refused('eng', 'submittal.submit', { submittal_id: bare.submittal_id }, 'policy_hold', /Nozzle calculation/);
  const m = await db.one('select id from public.impact_items where cause_id = $1', [bare.submittal_id]);
  await db.as('eng').ok('impact.assess', { impact_id: m.id, outcome: 'affected', reason: 'Head loss differs' });
  const s = await db.as('eng').ok('submittal.submit', { submittal_id: bare.submittal_id });
  assert.equal((await decideOne(s.request_id, 'burook', 'refuse')).ok, true);
  assert.equal(await db.val('select state from public.submittals where id = $1', [modelA]), 'approved', 'the first model stays approved');
  assert.deepEqual(await db.val('select app.design_blockers($1)', [d.document_id]), []);
});

test('EQ07: stated life hours are kept as stated; without a starting reading no expiry is guessed', async () => {
  const src = await evidence('eng', 'Life data sheet', 'FILE.A24');
  const base = { submittal_id: modelA, rating_text: '20,000 to 30,000 hours', life_low: 20000, life_high: 30000, life_unit: 'hours', responsible_id: P.eng, source_document_id: src };
  const l = await db.as('eng').ok('life.save', base);
  assert.match(l.missing, /starting reading/);
  await refused('eng', 'life.reading', { life_id: l.life_id, reading: 100, read_on: day(0) }, 'missing_fields');
  let v = (await db.as('eng').rpc('get_engineering', [ex.id, 'materials'])).life[0];
  assert.equal(v.rating_text, '20,000 to 30,000 hours');
  assert.equal(v.remaining_low, null);
  await db.as('eng').ok('life.save', { ...base, life_id: l.life_id, commissioned_on: day(-10), meter_id: 'HM-1', initial_reading: 50 });
  await db.as('eng').ok('life.reading', { life_id: l.life_id, reading: 150, read_on: day(-2) });
  await db.as('eng').ok('life.reading', { life_id: l.life_id, reading: 5, read_on: day(-1), meter_reset: true, meter_id: 'HM-2', note: 'Meter replaced' });
  await db.as('eng').ok('life.reading', { life_id: l.life_id, reading: 25, read_on: day(-1) });
  v = (await db.as('eng').rpc('get_engineering', [ex.id, 'materials'])).life[0];
  assert.equal(Number(v.used), 120, '100 on the old meter and 20 on the new one');
  assert.equal(Number(v.remaining_low), 19880);
});

let lot, factoryCheck, siteCheck;
test('EQ08: factory reports of 25 then 40 in total give 40, an increase of 15', async () => {
  const d = await released('Nozzle fabrication drawing', 'FILE.A22', 'fabrication');
  const o = await db.as('eng').ok('lot.save', { package_id: wpNozzles, name: 'Jet nozzles', maker: 'Factory A', workshop: 'overseas', quantity: 60, unit: 'nozzle', responsible_id: P.eng, submittal_id: modelA, drawing_document_id: d.document_id });
  lot = o.lot_id;
  await refused('pm', 'lot.release', { lot_id: lot }, 'blocked_dependency', /No current fabrication issue/);
  await issued(d, 'fabrication');
  await db.as('pm').ok('lot.release', { lot_id: lot });
  await db.as('eng').ok('lot.report', { lot_id: lot, quantity: 25, basis: 'cumulative', reported_on: day(0) });
  const r = await db.as('eng').ok('lot.report', { lot_id: lot, quantity: 40, basis: 'cumulative', reported_on: day(0) });
  assert.deepEqual([Number(r.cumulative), Number(r.increase)], [40, 15]);
  const bad = await db.as('eng').ok('lot.report', { lot_id: lot, quantity: 30, basis: 'cumulative', reported_on: day(0) });
  assert.equal(bad.in_question, true);
  assert.equal(Number(bad.cumulative), 40, 'a lower total is questioned, not applied');
});

test('EQ09: 36 of 40 accepted releases 36 and holds 4; only a retest frees the held units', async () => {
  factoryCheck = await check({ package_id: wpNozzles, code: 'F-01', title: 'Factory check of nozzles', stage: 'factory' });
  siteCheck = await check({ package_id: wpNozzles, code: 'R-01', title: 'Receiving check of nozzles', stage: 'receiving' });
  await refused('eng', 'inspection.request', { quality_point_id: factoryCheck, lot_id: lot, quantity: 41, planned_at: soon() }, 'policy_hold', /Only 40/);
  const r = await db.as('eng').ok('inspection.request', { quality_point_id: factoryCheck, lot_id: lot, quantity: 40, planned_at: soon() });
  await db.as('eng').ok('inspection.record', { inspection_id: r.inspection_id, observations: '4 with rough threads', environment: 'workshop', document_id: await evidence('eng', 'Factory record', 'FILE.A55') });
  await refused('rev', 'inspection.decide', { inspection_id: r.inspection_id, result: 'partial', accepted_quantity: 36, held_quantity: 3, note: 'x' }, 'missing_fields', /add up/);
  const d = await db.as('rev').ok('inspection.decide', { inspection_id: r.inspection_id, result: 'partial', accepted_quantity: 36, held_quantity: 4, note: 'Rough threads' });
  assert.equal(d.defects.length, 1);
  let q = await db.val(`select app.lot_quantities($1, 'factory')`, [lot]);
  assert.deepEqual([Number(q.accepted), Number(q.held)], [36, 4]);
  await refused('eng', 'inspection.request', { quality_point_id: siteCheck, lot_id: lot, quantity: 40, planned_at: soon() }, 'policy_hold', /Only 36/);

  const def = await db.val('select id from public.defects where ref = $1', [d.defects[0]]);
  await refused('eng', 'inspection.request', { retest_of_id: r.inspection_id, quantity: 4, planned_at: soon() }, 'blocked_dependency');
  await correct(def, 'rework');
  // a retest of two units accepts two and does not close the case
  await inspect(null, 'accepted', { request: { retest_of_id: r.inspection_id, quantity: 2 }, record: { environment: 'workshop' } });
  await refused('rev', 'defect.verify', { defect_id: def, outcome: 'accept', note: 'ok' }, 'policy_hold', /held units/);
  await inspect(null, 'accepted', { request: { retest_of_id: r.inspection_id, quantity: 2 }, record: { environment: 'workshop' } });
  await db.as('rev').ok('defect.verify', { defect_id: def, outcome: 'accept', note: 'Threads recut' });
  q = await db.val(`select app.lot_quantities($1, 'factory')`, [lot]);
  assert.deepEqual([Number(q.accepted), Number(q.held)], [40, 0]);
});

test('a concession needs both authorities and a rejection keeps the units out', async () => {
  await db.as('eng').ok('lot.report', { lot_id: lot, quantity: 60, basis: 'cumulative', reported_on: day(0) });
  const i = await inspect(factoryCheck, 'partial', { request: { lot_id: lot, quantity: 20 }, record: { environment: 'workshop' }, decide: { accepted_quantity: 18, held_quantity: 2 } });
  const def = await db.val('select id from public.defects where ref = $1', [i.defects[0]]);
  await db.as('eng').ok('defect.contain', { defect_id: def, containment: 'Two units set aside' });
  const c = await db.as('eng').ok('defect.request_concession', { defect_id: def, document_id: await evidence('eng', 'Client letter on finish', 'FILE.A04'), note: 'Finish only' });
  await decideOne(c.request_id, 'burook');
  assert.equal(await defectState(def), 'concession', 'one decision is not enough');
  await db.decideAll(c.request_id, 'burook', 'samuel');
  assert.equal(await defectState(def), 'closed');
  const q = await db.val(`select app.lot_quantities($1, 'factory')`, [lot]);
  assert.deepEqual([Number(q.accepted), Number(q.held)], [60, 0]);
});

const act = {};
test('EQ10: a circular dependency is refused and the dates stay', async () => {
  for (const [code, name, start] of [['B1', 'Excavate', 1], ['B2', 'Pour base', 8], ['B3', 'Waterproof', 15]]) {
    act[code] = (await db.as('pm').ok('activity.save', { package_id: wpBasin, code, name, owner_id: P.eng, quantity: 10, unit: 'm3', duration_days: 3, planned_start: day(start) })).activity_id;
  }
  await db.as('pm').ok('activity.link', { activity_id: act.B2, predecessor_id: act.B1 });
  await db.as('pm').ok('activity.link', { activity_id: act.B3, predecessor_id: act.B2 });
  const snap = () => db.q('select code, planned_start, planned_finish, forecast_start, forecast_finish from public.activities where project_id = $1 order by code', [ex.id]);
  const beforeRows = await snap();
  await refused('pm', 'activity.link', { activity_id: act.B1, predecessor_id: act.B3 }, 'invalid_input', /circular/);
  assert.deepEqual(await snap(), beforeRows);
});

test('a forecast moves later work; agreed dates stay and the delay keeps its reason', async () => {
  const b = await db.one('select * from public.activities where id = $1', [act.B3]);
  const r = await db.as('eng').ok('activity.forecast', { activity_id: act.B1, new_date: day(20), reason: 'Rain', first_impact_on: day(0), notice_possible: true });
  assert.equal(r.end_moved, true);
  const n = await db.one('select * from public.activities where id = $1', [act.B3]);
  assert.deepEqual(n.planned_finish, b.planned_finish);
  assert.ok(n.forecast_start > b.forecast_start);
  await refused('eng', 'activity.start', { activity_id: act.B2 }, 'blocked_dependency', /Excavate/);
});

test('EQ11: delayed work given to someone else keeps its original due date and history', async () => {
  const id = await f.activeTask(db, { project_id: ex.id, title: 'Prepare cable route' });
  const due = (await f.task(db, id)).original_due_at ?? (await f.task(db, id)).due_at;
  const r = await db.as('pm').cmd('task.transfer', { task_id: id, new_owner_id: P.emp, owner_id: P.emp, reason: 'Leave', handover: 'Route marked to pit 3', handover_note: 'Route marked to pit 3' });
  assert.equal(r.ok, true, r.message);
  const t = await f.task(db, id);
  assert.deepEqual(t.original_due_at ?? t.due_at, due);
  const hist = await db.val(`select app.history('task', $1)`, [id]);
  assert.ok(JSON.stringify(hist).includes('Dawit Alemu'), 'the first owner stays in the history');
});

test('EQ13: an absent witness without an approved fallback leaves the decision pending', async () => {
  const c = await check({ code: 'T-01', title: 'Leak test', stage: 'test', kind: 'witness', witness_party: 'Client engineer', activity_id: act.B1 });
  await refused('eng', 'inspection.request', { quality_point_id: c, location: 'Basin', planned_at: soon() }, 'missing_fields', /notice/);
  const r = await db.as('eng').ok('inspection.request', { quality_point_id: c, location: 'Basin', planned_at: soon(), notice_evidence: 'Email of today' });
  await db.as('eng').ok('inspection.record', { inspection_id: r.inspection_id, observations: 'No leak seen', environment: 'field', witness_attended: false, document_id: await evidence('eng', 'Leak record', 'FILE.A55') });
  for (const result of ['accepted', 'failed']) await refused('rev', 'inspection.decide', { inspection_id: r.inspection_id, result, note: 'x' }, 'policy_hold', /Client engineer did not attend/);
  assert.equal(await db.val('select state from public.inspections where id = $1', [r.inspection_id]), 'pending');
  await db.as('rev').ok('inspection.decide', { inspection_id: r.inspection_id, result: 'not_performed', note: 'Witness absent' });
  const again = await inspect(c, 'accepted', { request: { location: 'Basin', notice_evidence: 'Letter' }, record: { witness_attended: true, witness_name: 'Client engineer' } });
  assert.equal(await db.val('select attempt from public.inspections where id = $1', [again.inspection_id]), 2);
});

test('EQ14: a result from an instrument without valid calibration cannot be accepted', async () => {
  const c = await check({ code: 'T-02', title: 'Pressure test', stage: 'test', unit: 'bar', needs_instrument: true });
  const r = await db.as('eng').ok('inspection.request', { quality_point_id: c, location: 'Pump room', planned_at: soon() });
  const doc = await evidence('eng', 'Pressure record', 'FILE.A55');
  const rec = { inspection_id: r.inspection_id, observations: 'Held 30 min', environment: 'field', measured: '6.1', document_id: doc };
  await refused('eng', 'inspection.record', { ...rec, measured: null }, 'missing_fields', /bar/);
  await db.as('eng').ok('inspection.record', rec);
  await refused('rev', 'inspection.decide', { inspection_id: r.inspection_id, result: 'accepted' }, 'policy_hold', /calibration/);
  await db.as('eng').ok('inspection.record', { ...rec, instrument_ref: 'PG-7', calibration_document_id: doc, calibration_until: day(-3) });
  await refused('rev', 'inspection.decide', { inspection_id: r.inspection_id, result: 'accepted' }, 'policy_hold', /expired/);
  await db.as('eng').ok('inspection.record', { ...rec, instrument_ref: 'PG-7', calibration_document_id: doc, calibration_until: day(90) });
  await refused('pm', 'inspection.decide', { inspection_id: r.inspection_id, result: 'accepted' }, 'forbidden');
  await db.as('rev').ok('inspection.decide', { inspection_id: r.inspection_id, result: 'accepted' });
  await assert.rejects(db.q(`update public.inspections set measured = '9' where id = $1`, [r.inspection_id]), /cannot be changed/);
});

let front, points;
test('a work front is released only with its drawing, receipt, conditions and approved model', async () => {
  const d = await released('Nozzle layout', 'FILE.A22', 'installation');
  front = (await db.as('pm').ok('front.save', { package_id: wpNozzles, name: 'Ring 1', location: 'Main basin', lead_id: P.eng, document_ids: [d.document_id] })).front_id;
  await db.as('pm').ok('front.add_points', { front_id: front, prefix: 'N-', count: 60, item: 'Jet nozzle', submittal_id: modelA });
  await refused('pm', 'front.add_points', { front_id: front, prefix: 'X-', count: 1, item: 'Jet nozzle' }, 'policy_hold', /60 approved positions/);
  points = (await db.q('select id from public.install_points where front_id = $1 order by length(code), code', [front])).map((r) => r.id);
  const c = await db.as('pm').ok('front.add_check', { front_id: front, title: 'Basin accepted from civil team', owner_id: P.emp, need_by: day(2) });
  const no = await refused('eng', 'install.record', { front_id: front, point_ids: points.slice(0, 1), lot_id: lot }, 'blocked_dependency', /Basin accepted.*Selam Girma/);
  assert.match(no.message, /Nozzle layout/);
  await issued(d, 'installation', { zone: 'Main basin' });
  await refused('eng', 'front.confirm_check', { check_id: c.check_id, note: 'ok' }, 'forbidden');
  await db.as('emp').ok('front.confirm_check', { check_id: c.check_id, note: 'Accepted this morning' });
  assert.deepEqual(await db.val('select app.front_blockers($1)', [front]), []);
  await refused('eng', 'install.record', { front_id: front, point_ids: points.slice(0, 1), lot_id: lot }, 'policy_hold', /Only 0/);
  await inspect(siteCheck, 'accepted', { request: { lot_id: lot, quantity: 60 } });
});

test('EQ16 and EQ17: one of 36 fitted nozzles is corrected; 36 count once, giving 27 of 45 points', async () => {
  const id = crypto.randomUUID();
  const body = { front_id: front, point_ids: points.slice(0, 36), lot_id: lot, serials: [] };
  const a = await db.as('eng').ok('install.record', body, id);
  const b = await db.as('eng').ok('install.record', body, id);
  assert.equal(b.recorded, a.recorded, 'the replay returns the first result');
  assert.equal(await db.val('select count(*)::int from public.installations'), 36);
  assert.equal(await db.val('select count(*)::int from public.installations where serial is not null'), 0, 'no serial number was given');
  const reuse = await db.as('eng').cmd('install.record', { ...body, point_ids: points.slice(36, 38) }, id);
  assert.equal(reuse.ok, false, 'the same command number with other content is refused');
  await refused('eng', 'install.record', { front_id: front, point_ids: [points[0]], lot_id: lot }, 'duplicate');
  await refused('eng', 'install.verify', { front_id: front, point_ids: [points[0]], outcome: 'accept' }, 'forbidden');

  await db.as('pm').ok('install.verify', { front_id: front, point_ids: points.slice(0, 35), outcome: 'accept' });
  const share = async () => { const w = await db.one('select w.*, app.package_fraction(w) f from public.work_packages w where id = $1', [wpNozzles]); return Number(w.f) * Number(w.weight); };
  assert.equal(await share(), 26.25);
  const fail = await db.as('pm').ok('install.verify', { front_id: front, point_ids: [points[35]], outcome: 'fail', note: 'Tilted' });
  assert.equal(await share(), 26.25);
  const def = await db.val('select id from public.defects where ref = $1', [fail.defects[0]]);
  await correct(def);
  await refused('rev', 'defect.verify', { defect_id: def, outcome: 'accept', note: 'Level' }, 'missing_evidence');
  await db.as('rev').ok('defect.verify', { defect_id: def, outcome: 'accept', note: 'Level', document_id: await evidence('rev', 'Reinspection photo') });
  assert.equal(await share(), 26.25, 'closing the defect alone adds nothing');
  await db.as('pm').ok('install.verify', { front_id: front, point_ids: [points[35]], outcome: 'accept' });
  assert.equal(await share(), 27);

  // a removed unit takes its progress back; its replacement counts the same position once
  await db.as('pm').ok('install.remove', { point_id: points[0], reason: 'Damaged', removed_to: 'Store', condition: 'Cracked' });
  assert.equal(await share(), 26.25);
  await db.as('eng').ok('install.record', { front_id: front, point_ids: [points[0]], lot_id: lot, serials: ['SN-001'] });
  assert.equal(await db.val('select serial from public.installations where point_id = $1 and removed_at is null', [points[0]]), 'SN-001');
  await db.as('pm').ok('install.verify', { front_id: front, point_ids: [points[0]], outcome: 'accept' });
  assert.equal(await share(), 27);
  assert.equal(await db.val('select count(*)::int from public.installations where point_id = $1', [points[0]]), 2);
  const s = await db.as('eng').rpc('search', ['SN-001']);
  assert.match(s.engineering[0].title, /N-1/);
});

let failedTest, testDefect;
test('EQ15 and EQ19: closing the corrective task does not close the defect; both attempts stay', async () => {
  const c = await check({ code: 'H-01', title: 'Rebar inspection', stage: 'installation', successor_id: act.B1 });
  failedTest = await inspect(c, 'failed', { request: { location: 'Base slab' } });
  testDefect = await db.val('select id from public.defects where ref = $1', [failedTest.defects[0]]);
  await refused('burook', 'quality.decide', { quality_point_id: c, outcome: 'exclude', reason: 'Not needed' }, 'policy_hold');
  await correct(testDefect);
  assert.equal(await defectState(testDefect), 'ready');
  await refused('eng', 'activity.start', { activity_id: act.B1 }, 'blocked_dependency', /Rebar inspection/);
  await refused('pm', 'defect.verify', { defect_id: testDefect, outcome: 'accept', note: 'x' }, 'forbidden');
  await refused('rev', 'defect.verify', { defect_id: testDefect, outcome: 'accept', note: 'x' }, 'missing_evidence', /retest/);
  const pass = await inspect(null, 'accepted', { request: { retest_of_id: failedTest.inspection_id } });
  await db.as('rev').ok('defect.verify', { defect_id: testDefect, outcome: 'accept', note: 'Cover measured', preventive: 'Use spacers' });
  const rows = await db.q('select id, attempt, result from public.inspections where quality_point_id = $1 order by attempt', [c]);
  assert.deepEqual(rows.map((r) => r.result), ['failed', 'accepted']);
  assert.equal(rows[1].id, pass.inspection_id);
  const cor = await db.one('select * from public.defect_corrections where defect_id = $1', [testDefect]);
  assert.equal(cor.inspection_id, pass.inspection_id);
  assert.equal(cor.decided_by, P.rev);
  await db.as('eng').ok('activity.start', { activity_id: act.B1 });
  // recurrence opens a linked new case; the closed one is untouched
  const again = await db.as('emp').cmd('defect.report', { project_id: ex.id, title: 'Rebar again', observation: 'Cover low', location: 'Base slab', recurrence_of: testDefect });
  assert.equal(again.ok, true, again.message);
  assert.equal(await defectState(testDefect), 'closed');
  await db.as('eng').ok('defect.contain', { defect_id: again.defect_id, containment: 'Slab bay 2' });
  await db.as('burook').ok('defect.dismiss', { defect_id: again.defect_id, note: 'Cover measured 50 mm, within the criterion' });
});

test('reported work counts only after acceptance, once per day, person and place', async () => {
  const e = await db.as('eng').ok('progress.report', { activity_id: act.B1, quantity: 6 });
  await refused('eng', 'progress.report', { activity_id: act.B1, quantity: 6 }, 'duplicate');
  await refused('eng', 'progress.decide', { entry_id: e.entry_id, outcome: 'accept', quantity_accepted: 6 }, 'forbidden');
  await db.as('pm').ok('progress.decide', { entry_id: e.entry_id, outcome: 'accept', quantity_accepted: 6 });
  assert.equal(Number(await db.val('select accepted_quantity from public.activities where id = $1', [act.B1])), 6);
});

test('EQ18: a simulation does not satisfy a required field test', async () => {
  const c = await check({ code: 'T-03', title: 'Show control test', stage: 'test' });
  const r = await db.as('eng').ok('inspection.request', { quality_point_id: c, location: 'Control room', planned_at: soon() });
  const doc = await evidence('eng', 'Simulation log', 'FILE.A55');
  await db.as('eng').ok('inspection.record', { inspection_id: r.inspection_id, observations: 'Simulated run passed', environment: 'simulation', document_id: doc, build_version: 'v1' });
  await refused('rev', 'inspection.decide', { inspection_id: r.inspection_id, result: 'accepted' }, 'policy_hold', /simulation/);
  assert.equal(await db.val('select app.quality_point_ok($1)', [c]), false);
  await db.as('eng').ok('inspection.record', { inspection_id: r.inspection_id, observations: 'Run on site', environment: 'field', document_id: doc, build_version: 'v1' });
  await db.as('rev').ok('inspection.decide', { inspection_id: r.inspection_id, result: 'accepted' });
  assert.equal(await db.val('select app.quality_point_ok($1)', [c]), true);
  // a new software build puts the result in question until a retest
  assert.equal((await db.as('eng').ok('quality.build', { package_id: wpBasin, build_version: 'v2', note: 'New show file' })).results_in_question, 1);
  assert.equal(await db.val('select app.quality_point_ok($1)', [c]), false);
  await inspect(null, 'accepted', { request: { retest_of_id: r.inspection_id }, record: { build_version: 'v2' } });
  assert.equal(await db.val('select app.quality_point_ok($1)', [c]), true);
});

test('EQ21: the technical authority changes during a review; the new holder decides and the old one cannot', async () => {
  const data = await evidence('eng', 'Data sheet lamp', 'FILE.A24');
  const s = await db.as('eng').ok('submittal.save', { project_id: ex.id, title: 'Lamp', specification: 'IP68', manufacturer: 'L', model: 'L1', data_document_id: data, compliance });
  const r = await db.as('eng').ok('submittal.submit', { submittal_id: s.submittal_id });
  const c = await db.as('burook').ok('routing.propose', { mode: 'project_pair', project_id: ex.id, tec_holder_id: P.samuel, fin_holder_id: P.burook, reason: 'Reassignment' });
  await db.decideAll(c.request_id, 'samuel', 'burook');
  const [g] = await db.gates(r.request_id);
  assert.equal((await db.decide(g.id, 'burook')).ok, false);
  assert.equal((await db.decide(g.id, 'samuel')).ok, true);
  assert.equal(await db.val('select decided_by from public.submittals where id = $1', [modelA]), P.burook, 'the earlier decision keeps its name');
});

test('visibility: an uninvolved colleague sees nothing; a named reviewer sees only what they decide', async () => {
  await db.addPerson('out', 'Yonas Haile', { division: 'AIT' });
  assert.equal(await db.as('out').rpc('get_engineering', [ex.id, 'ready']), null);
  assert.equal(await db.as('out').rpc('get_defect', [testDefect]), null);
  for (const t of ['defects', 'inspections', 'submittals', 'activities', 'handover_items', 'defect_corrections', 'lot_reports']) assert.deepEqual(await db.as('out').q(`select id from public.${t}`), [], t);
  assert.equal((await db.as('out').rpc('search', ['nozzle'])).engineering.length, 0);
  await refused('out', 'defect.report', { project_id: ex.id, title: 'x', observation: 'x', location: 'x' }, 'not_found');
  assert.ok(await db.as('rev').rpc('get_inspection', [failedTest.inspection_id]));
});

test('the screens read every part of the technical file', async () => {
  for (const who of ['pm', 'eng', 'burook']) {
    for (const view of ['ready', 'basis', 'materials', 'programme', 'work', 'quality', 'handover']) assert.ok(await db.as(who).rpc('get_engineering', [ex.id, view]), `${who} ${view}`);
    assert.ok(await db.as(who).rpc('get_submittal', [modelA]));
    assert.ok(await db.as(who).rpc('get_lot', [lot]));
    assert.equal((await db.as(who).rpc('get_work_front', [front])).points.length, 60);
    assert.ok(await db.as(who).rpc('get_inspection', [failedTest.inspection_id]));
    assert.ok(await db.as(who).rpc('get_defect', [testDefect]));
    assert.ok(await db.as(who).rpc('quality_overview'));
    assert.ok(await db.as(who).rpc('my_work'));
  }
  const d = await db.val(`select document_id from public.design_links limit 1`);
  assert.ok(await db.as('pm').rpc('get_document_basis', [d]));
  assert.deepEqual(await db.as('pm').rpc('engineering_locate', ['activity', act.B1]), { project_id: ex.id, view: 'programme' });
});

test('a due visit only asks for the result; an overdue question is escalated', async () => {
  const c = await check({ code: 'S-09', title: 'Surface check', stage: 'installation', kind: 'review' });
  const i = await db.as('eng').ok('inspection.request', { quality_point_id: c, location: 'Wall', planned_at: soon() });
  const q = await db.as('eng').ok('rfi.save', { project_id: ex.id, question: 'Which stone finish?', respondent: 'Client architect', required_by: day(1) });
  await db.q(`update public.timers set fire_at = now() - interval '1 minute' where subject_id = any($1)`, [[i.inspection_id, q.rfi_id]]);
  await db.service().q('select public.worker_tick()');
  assert.equal(await db.val('select state from public.inspections where id = $1', [i.inspection_id]), 'requested');
  assert.ok(await db.val(`select count(*)::int from public.inbox_items where subject_id = $1 and kind = 'reminder'`, [i.inspection_id]) >= 1);
  assert.ok(await db.val(`select count(*)::int from public.inbox_items where subject_id = $1 and kind = 'escalation'`, [q.rfi_id]) >= 1);
  await db.as('eng').ok('inspection.cancel', { inspection_id: i.inspection_id, reason: 'Combined with the next visit' });
  await db.as('eng').ok('rfi.answer', { rfi_id: q.rfi_id, response: 'Honed', document_id: await evidence('eng', 'Architect reply', 'FILE.A25') });
  await db.as('eng').ok('rfi.settle', { rfi_id: q.rfi_id, disposition: 'clarified', note: 'No change' });
});

test('EQ20 and EQ22: sections are handed over one by one; the project moves only when all are; retention stays visible', async () => {
  const h = await f.executingProject(db, { name: 'Museum fountain', client: 'Museum', packages: [
    { code: 'A', name: 'Pump room', weight: 50, measurement: 'milestone' }, { code: 'B', name: 'Basin', weight: 50, measurement: 'milestone' }] });
  await db.as('pm').ok('package.release', { package_id: h.packages[1], readiness_note: 'Access given' });
  for (const w of h.packages) {
    const id = await f.activeTask(db, { project_id: h.id, package_id: w, title: 'Complete package' });
    const ev = await db.addDocument('eng', { title: 'Completion record', class_code: 'FILE.A39', project_id: h.id });
    const s = await db.as('eng').ok('task.submit', { task_id: id, summary: 'Done', fraction_claimed: 1, evidence: [{ document_id: ev.document_id, revision_id: ev.revision_id }] });
    const r = await decideOne(s.request_id, 'pm', 'approve', { fraction_accepted: 1 });
    assert.equal(r.ok, true, r.message);
  }
  for (const [cls, title] of [['FILE.A35', 'Receipt'], ['FILE.A57', 'Test plan'], ['FILE.A62', 'Snag nil return']]) await evidence('pm', title, cls, h.id);
  const begin = await db.as('pm').cmd('project.begin_testing', { project_id: h.id, test_scope: 'All' });
  assert.equal(begin.ok, true, begin.message);
  const cert = await evidence('pm', 'Signed certificate', 'FILE.A63', h.id);
  const sections = [];
  for (const [name, w] of [['Pump room', h.packages[0]], ['Basin', h.packages[1]]]) sections.push((await db.as('pm').ok('handover.section', { project_id: h.id, name, package_ids: [w] })).section_id);
  const kinds = { as_built: 'FILE.A58', manuals: 'FILE.A59', training: 'FILE.A60', spares: 'FILE.A61', snags: 'FILE.A62', aftercare: 'FILE.A64' };
  const accept = async (section) => {
    await refused('pm', 'handover.request', { section_id: section }, 'missing_evidence', /As-built/);
    for (const it of await db.q('select * from public.handover_items where section_id = $1', [section])) {
      const doc = await evidence('pm', `Record ${it.kind}`, kinds[it.kind], h.id);
      await db.as('pm').ok('handover.provide', { item_id: it.id, document_id: doc });
      await refused('pm', 'handover.check', { item_id: it.id, outcome: 'accept' }, 'forbidden');
      await db.as('rev').ok('handover.check', { item_id: it.id, outcome: 'accept' });
    }
    const r = await db.as('pm').ok('handover.request', { section_id: section });
    const d = await decideOne(r.request_id, 'burook');
    assert.equal(d.ok, true, d.message);
    await db.as('pm').ok('handover.accept', { section_id: section, acceptance: 'complete', document_id: cert, accepted_by_client: 'Museum director', effective_on: day(0), service_owner_id: P.eng });
  };
  await accept(sections[0]);
  assert.equal(await db.val('select state from public.handover_sections where id = $1', [sections[0]]), 'accepted');
  await refused('pm', 'project.request_handover', { project_id: h.id, client_evidence: 'Certificate', open_items: 'None' }, 'missing_evidence', /Basin/);
  assert.equal((await f.project(db, h.id)).stage, 'testing');
  await accept(sections[1]);
  const o = await db.as('pm').ok('handover.obligation', { project_id: h.id, kind: 'retention', title: 'Collect 5% retention', owner_id: P.eng, due_at: f.inDays(300) });
  const r = await db.as('pm').ok('project.request_handover', { project_id: h.id, client_evidence: 'Certificate', open_items: 'Retention' });
  const d = await decideOne(r.request_id, 'burook');
  assert.equal(d.ok, true, d.message);
  assert.equal((await f.project(db, h.id)).stage, 'aftercare');
  assert.ok(!['closed', 'cancelled'].includes((await f.task(db, o.task_id)).state));
  const v = await db.as('pm').rpc('get_engineering', [h.id, 'handover']);
  assert.equal(v.obligations[0].title, 'Collect 5% retention');
});

test('EN05: the project team sees its technical decisions, and the document controller can open and issue a released drawing', async () => {
  if (!db.people.doc) await db.addPerson('doc', 'Test controller', { roles: [{ role: 'DOC' }] });
  const read = (who, fn, id) => db.as(who).rpc(fn, [id]);
  const s = await db.as('eng').ok('submittal.save', { project_id: ex.id, title: 'Valve', specification: 'DN50', manufacturer: 'Maker', model: 'V-50', compliance: [{ requirement: 'DN50', offered: 'DN50', result: 'complies' }], data_document_id: await evidence('eng', 'Valve sheet', 'FILE.A24') });
  const r = await db.as('eng').ok('submittal.submit', { submittal_id: s.submittal_id });
  assert.equal((await read('pm', 'get_approval', r.request_id)).request.id, r.request_id);
  assert.equal(await read('doc', 'get_approval', r.request_id), null);
  const draft = await db.addDocument('eng', { title: 'Valve layout', class_code: 'FILE.A22', project_id: ex.id, kind: 'authored' });
  assert.equal(await read('doc', 'get_document', draft.document_id), null);
  const d = await released('Valve arrangement', 'FILE.A22', 'installation');
  assert.equal((await read('doc', 'get_document', d.document_id)).can.issue, true);
  await db.as('doc').ok('document.issue', { revision_id: d.revision_id, purpose: 'installation', channel: 'Site handover', recipients: [{ person_id: P.eng, ack_required: true }] });
});
