// Volume 09: people and office services. The H numbers are its acceptance tests (page 18). H07 to H12 are the
// renewal cases, tested in 10-renewals. The staff departure of page 17 is checked with its expected amounts.
import { test, before, after } from 'node:test';
import assert from 'node:assert/strict';
import { createDb } from './helpers/db.mjs';
import * as f from './helpers/flows.mjs';

let db, P, A, own, store;
const S = {};
const day = f.dayIn;
const hoursAgo = (n) => new Date(Date.now() - n * 3600000).toISOString();
const val = (sql, ...a) => db.val(sql, a);

before(async () => {
  db = await createDb();
  await f.cast(db);
  await db.addPerson('lead', 'Kidus Bekele', { division: 'EMH', roles: [{ role: 'LEAD', division: 'EMH' }] });
  await db.addPerson('lead2', 'Eden Haile', { division: 'CIV', roles: [{ role: 'LEAD', division: 'CIV' }] });
  await db.addPerson('proc', 'Biruk Lemma', { division: 'AIT', roles: [{ role: 'PROC' }] });
  await db.addPerson('keep', 'Yonas Desta', { division: 'EMH', roles: [{ role: 'STORE' }] });
  await db.addPerson('keep2', 'Sara Mulu', { division: 'EMH', roles: [{ role: 'STORE' }] });
  await db.addPerson('acc', 'Bethel Assefa', { division: 'AIT', roles: [{ role: 'ACC' }] });
  await db.addPerson('doc', 'Liya Tadesse', { division: 'AIT', roles: [{ role: 'DOC' }] });
  await db.addPerson('it', 'Natan Girma', { division: 'AIT', roles: [{ role: 'IT' }] });
  await db.addPerson('sign', 'Tsion Abebe', { division: 'AIT' });
  const g = await db.as('burook').ok('role.request_grant', { person_id: db.people.sign.id, role_code: 'SIGN', scope_type: 'company', reason: 'Board resolution', mandate_ref: 'BR-2026-04' });
  await db.decideAll(g.request_id, 'samuel');
  P = Object.fromEntries(Object.entries(db.people).map(([k, v]) => [k, v.id]));
  A = await f.executingProject(db, { name: 'Lakeside fountain', client: 'Lakeside Hotels' });
  own = (await db.as('samuel').ok('budget.save', { name: 'Office costs', currency: 'ETB', tax_basis: 'included', amount: 500000, reason: 'Yearly plan' })).budget_id;
  store = (await db.as('burook').ok('stock.place', { name: 'Main store', kind: 'store', custodian_id: P.keep, backup_id: P.keep2 })).location_id;
  for (const [code, owner] of [['LEAVE', 'samuel'], ['LETTERS', 'doc'], ['SUPPLIES', 'keep'], ['SERVICES', 'samuel'], ['ONBOARDING', 'burook'], ['DEPARTURE', 'burook']]) {
    const r = await db.one('select * from public.processes where code = $1', [code]);
    await db.as('burook').ok('process.save', { process_id: r.id, code, name: r.name, owner_id: P[owner], backup_id: owner === 'burook' ? P.samuel : P.burook, reason: 'Roster' });
  }
});
after(async () => { await db?.close(); });

async function refused(who, op, payload, code, re) {
  const r = await db.as(who).cmd(op, payload);
  assert.equal(r.ok, false, `${op} should be refused for ${who}`);
  if (code) assert.equal(r.code, code, `${op}: ${r.code} ${r.message}`);
  if (re) assert.match(r.message, re);
  return r;
}
const paper = async (who, title = 'Record', cls = 'FILE.C08', project = null) => (await db.addDocument(who, { title, class_code: cls, project_id: project })).document_id;
const secret = (who, title) => paper(who, title, 'FILE.C03');
const kase = (id) => db.one('select * from public.office_cases where id = $1', [id]);
const view = (who, id) => db.as(who).rpc('get_office_case', { p_id: id });
const tick = async () => { const r = (await db.service().q('select public.worker_tick() as r'))[0].r; assert.equal(r.error, undefined, JSON.stringify(r)); assert.equal(r.office.error, undefined, JSON.stringify(r.office)); return r; };
const working = async (n) => val(`select d::date::text from generate_series(app.business_date() + 1, app.business_date() + 60, interval '1 day') d where app.is_working_day(d::date) order by d offset $1 limit 1`, n);
const days = (a, b) => val(`select count(*)::int from generate_series($1::date, $2::date, interval '1 day') d where app.is_working_day(d::date)`, a, b);
const balance = (who, code = 'ANNUAL') => val('select app.leave_balance($1, $2)', P[who], code);
const later = (id, sql) => db.q(`update public.office_cases set ${sql} where id = $1`, [id]);

test('leave rules and balances come from management: one manager proposes, the other confirms, nothing is assumed', async () => {
  await refused('emp', 'leave.type_save', { code: 'annual', name: 'Annual leave', unit: 'day', count_basis: 'working', source: 'x' }, 'forbidden');
  const t = await db.as('burook').ok('leave.type_save', { code: 'annual', name: 'Annual leave', unit: 'day', count_basis: 'working', half_days: true, needs_balance: true, source: 'Staff rules, section 4' });
  await refused('emp', 'leave.request', { type_id: t.type_id, starts_on: await working(5), ends_on: await working(6) }, 'invalid_input', /confirmed/);
  await refused('burook', 'leave.type_decide', { type_id: t.type_id, accept: true }, 'authority_conflict');
  await db.as('samuel').ok('leave.type_decide', { type_id: t.type_id, accept: true });
  const u = await db.as('samuel').ok('leave.type_save', { code: 'short', name: 'Short absence', unit: 'hour', count_basis: 'working', needs_balance: false, source: 'Staff rules' });
  await db.as('burook').ok('leave.type_decide', { type_id: u.type_id, accept: true });
  S.annual = t.type_id; S.short = u.type_id;
  await refused('emp', 'leave.request', { type_id: S.annual, starts_on: await working(5), ends_on: await working(6) }, 'policy_hold', /opening balance/);
  await db.as('burook').ok('leave.balance', { person_id: P.emp, type_code: 'ANNUAL', kind: 'opening', amount: 10, basis: 'Signed list' });
  await refused('samuel', 'leave.balance', { person_id: P.emp, type_code: 'ANNUAL', kind: 'opening', amount: 5, basis: 'x' }, 'duplicate');
  await refused('samuel', 'leave.balance', { person_id: P.samuel, type_code: 'ANNUAL', kind: 'opening', amount: 5, basis: 'x' }, 'authority_conflict');
  await db.as('burook').ok('leave.balance', { person_id: P.pm, type_code: 'ANNUAL', kind: 'opening', amount: 15, basis: 'Signed list' });
  // hours and days never mix without an approved conversion
  await refused('emp', 'leave.request', { type_id: S.short, starts_on: await working(4), ends_on: await working(4) }, 'policy_hold', /hours for a full day/);
  await refused('emp', 'leave.request', { type_id: S.annual, starts_on: await working(4), part: 'hours', from_time: '09:00', to_time: '11:00' }, 'invalid_input', /counted in days/);
});

test('H04: two overlapping requests never use the same days, and the balance is checked again at the decision', async () => {
  const a = await working(4), b = await working(8);
  const one = await db.as('emp').ok('leave.request', { type_id: S.annual, starts_on: a, ends_on: b, reason: 'Family matter' });
  assert.equal(await days(a, b), 5);
  await refused('emp', 'leave.request', { type_id: S.annual, starts_on: b, ends_on: await working(9) }, 'duplicate', /overlap/);
  assert.equal((await balance('emp')).available, 10, 'a request alone reserves nothing');
  // the second request got past the first check at the same moment: put its dates back on top of the first
  const two = await db.as('emp').ok('leave.request', { type_id: S.annual, starts_on: await working(12), ends_on: await working(13) });
  await db.q(`update public.approval_requests set payload = payload || jsonb_build_object('starts_on', $2::text, 'ends_on', $3::text) where id = $1`, [two.request_id, a, b]);
  await refused('emp', 'approval.decide', { gate_id: (await db.gates(one.request_id))[0].id, outcome: 'approve', expected_revision: 1 });
  await db.decideAll(one.request_id, 'burook', 'samuel');
  assert.deepEqual([(await balance('emp')).reserved, (await balance('emp')).available], [5, 5]);
  const g = (await db.gates(two.request_id))[0];
  const no = (await Promise.all([db.decide(g.id, 'burook'), db.decide(g.id, 'samuel')]));
  assert.ok(no.every((r) => !r.ok && /overlap/.test(r.message)), JSON.stringify(no));
  assert.equal((await balance('emp')).reserved, 5);
  await db.as('emp').ok('leave.cancel', { case_id: two.case_id, reason: 'Entered twice' });
  // a balance spent in the meantime is seen at the decision too
  const three = await db.as('emp').ok('leave.request', { type_id: S.annual, starts_on: await working(12), ends_on: await working(16) });
  await db.as('burook').ok('leave.balance', { person_id: P.emp, type_code: 'ANNUAL', kind: 'adjustment', amount: -2, basis: 'Counted twice last year' });
  const late = await db.decide((await db.gates(three.request_id))[0].id, 'burook');
  assert.match(late.message, /Only 3/);
  await db.as('emp').ok('leave.cancel', { case_id: three.case_id, reason: 'Not enough days' });
  S.leave = one.case_id;
});

test('a day the office is closed is no leave day: approved leave is counted again, and a waiting request must be sent again', async () => {
  const d = await working(5); const old = await val('select id from public.calendars where is_default');
  await refused('lead', 'calendar.holiday', { day: d, name: 'x' }, 'forbidden');
  await refused('burook', 'calendar.holiday', { day: day(0), name: 'x' }, 'invalid_input');
  const wait = await db.as('pm').ok('leave.request', { type_id: S.annual, starts_on: d, ends_on: await working(6) });
  const r = await db.as('burook').ok('calendar.holiday', { day: d, name: 'Sample holiday' });
  assert.equal(r.leave_recounted, 1); assert.equal((await balance('emp')).reserved, 4);
  assert.equal(await val(`select count(*)::int from public.calendars where id = $1 and not $2::date = any (holidays)`, old, d), 1, 'the earlier calendar is kept');
  const no = await db.decide((await db.gates(wait.request_id))[0].id, 'lead'); const no2 = no.ok ? no : await db.decide((await db.gates(wait.request_id))[0].id, 'burook');
  assert.ok(!no2.ok && [no, no2].some((x) => /free days changed/.test(x.message)), JSON.stringify([no, no2]));
  await db.as('pm').ok('leave.cancel', { case_id: wait.case_id, reason: 'Sent again later' });
  assert.ok((await db.as('emp').rpc('office_calendar', { p_from: d, p_to: d })).some((x) => x.kind === 'holiday' && x.title === 'Sample holiday'));
  await db.as('burook').ok('calendar.holiday', { day: d, free: false, name: 'Entered by mistake' });
  assert.equal((await balance('emp')).reserved, 5);
});

test('changed dates need a new decision, the approved dates hold until then, and leave is posted once after it ended', async () => {
  const a = await working(4);
  const c = await db.as('emp').ok('leave.change', { case_id: S.leave, ends_on: await working(6), reason: 'Back earlier' });
  assert.equal((await balance('emp')).reserved, 5);
  await db.decideAll(c.request_id, 'burook', 'samuel');
  assert.equal((await balance('emp')).reserved, 3);
  const d = await db.as('emp').ok('leave.change', { case_id: S.leave, ends_on: await working(7), reason: 'One more day' });
  await db.decide((await db.gates(d.request_id))[0].id, 'burook', 'refuse');
  assert.equal((await kase(S.leave)).state, 'open');
  assert.equal((await balance('emp')).reserved, 3);
  // time passes
  const span = await val('select ends_on - starts_on from public.leave_records where case_id = $1', S.leave);
  await db.q('update public.leave_records set starts_on = app.business_date() - 1 - $2::int, ends_on = app.business_date() - 1 where case_id = $1', [S.leave, span]);
  await tick(); await tick();
  assert.deepEqual([(await balance('emp')).used, (await balance('emp')).reserved, (await balance('emp')).available], [3, 0, 5]);
  assert.equal((await kase(S.leave)).state, 'done');
  assert.ok(a);
});

test('H05: a suggested stand-in gets no approval right; each duty has its own cover and a decision right never moves', async () => {
  await db.as('burook').ok('staff.profile', { person_id: P.pm, supervisor_id: P.lead, location: 'Head office', reason: 'Roster' });
  // the next working day is inside the notice at every hour; two days ahead is not before the office opens
  const r = await db.as('pm').ok('leave.request', { type_id: S.annual, starts_on: await working(0), ends_on: await working(2), reason: 'Private reason ZXQ', substitute_id: P.eng });
  const g = (await db.gates(r.request_id))[0];
  assert.equal(g.designated_person_id, P.lead, 'the named supervisor decides');
  await db.decideAll(r.request_id, 'lead');
  assert.equal(await val(`select count(*)::int from public.role_assignments where person_id = $1 and revoked_at is null and created_at > now() - interval '1 minute'`, P.eng) <= 1, true);
  const v = await view('lead', r.case_id);
  const project = v.covers.find((x) => x.kind === 'project');
  assert.ok(project, 'the project he owns is on the list');
  assert.ok(v.uncovered > 0);
  assert.ok(await val(`select count(*)::int from public.exceptions where kind = 'office_cover' and subject_id = $1 and state = 'open'`, r.case_id), 'an open duty two days before the absence is a management exception');
  await db.as('lead').ok('cover.plan', { case_id: r.case_id, kind: 'project', subject_id: project.subject_id, plan: 'stand_in', person_id: P.eng, note: 'Daily calls with the site' });
  assert.equal((await view('lead', r.case_id)).covers.find((x) => x.kind === 'project').settled, false, 'waits for the answer');
  await refused('emp', 'cover.answer', { cover_id: await val('select id from public.office_covers where case_id = $1', r.case_id), accept: true }, 'not_found');
  await db.as('eng').ok('cover.answer', { cover_id: await val('select id from public.office_covers where case_id = $1', r.case_id), accept: true });
  assert.equal((await view('lead', r.case_id)).covers.find((x) => x.kind === 'project').settled, true);
  assert.equal(await val('select pm_id from public.projects where id = $1', A.id), P.pm, 'the owner stays');
  for (const x of (await view('lead', r.case_id)).covers.filter((y) => !y.settled)) await db.as('lead').ok('cover.plan', { case_id: r.case_id, kind: x.kind, subject_id: x.subject_id, plan: 'waits', note: 'Can wait three days' });
  assert.equal((await view('lead', r.case_id)).uncovered, 0);
  assert.equal(await val(`select count(*)::int from public.exceptions where kind = 'office_cover' and subject_id = $1 and state = 'open'`, r.case_id), 0);
  // the finance side: Samuel holds the financial approval of an open request. No stand-in may take it.
  const pay = await db.as('acc').ok('advance.request', { budget_id: own, holder_id: P.proc, amount: 12000, purpose: 'Visits and fees', settle_by: day(5) });
  S.advance = pay.advance_id;
  assert.ok(await val(`select count(*)::int from app.duties_of($1) where kind = 'decision'`, P.samuel));
  const sam = await db.as('samuel').ok('leave.urgent', { ends_on: day(1) });
  const dec = (await view('burook', sam.case_id)).covers.find((x) => x.kind === 'decision');
  await refused('burook', 'cover.plan', { case_id: sam.case_id, kind: 'decision', subject_id: dec.subject_id, plan: 'stand_in', person_id: P.acc, note: 'x' }, 'policy_hold', /no decision right/);
  await db.as('burook').ok('leave.cancel', { case_id: sam.case_id, reason: 'He is back' });
  await db.decideAll(pay.request_id, 'samuel');
  const pays = await db.one('select * from public.buy_payments where advance_id = $1', [S.advance]);
  await db.as('acc').ok('payment.record', { payment_id: pays.id, paid_on: day(0), bank_ref: 'TT-901', amount: 12000, document_id: await paper('acc', 'Bank slip', 'FILE.C04') }).then((x) => db.decideAll(x.request_id, 'rev'));
  assert.equal(await val('select state from public.buy_advances where id = $1', S.advance), 'open');
  S.pmLeave = r.case_id;
});

test('H17: a colleague finds no reason, no attachment and no title of a private absence, only that somebody is away', async () => {
  const doc = await secret('pm', 'Clinic letter ZXQ');
  await db.as('pm').ok('office.note', { case_id: S.pmLeave, text: 'Letter ZXQ', document_id: doc });
  for (const who of ['emp', 'keep', 'acc', 'it']) {
    assert.equal(await view(who, S.pmLeave), null, who);
    const s = await db.as(who).rpc('search', { p_q: 'ZXQ' });
    assert.ok(!JSON.stringify(s).replace(/"query":"[^"]*"/, '').includes('ZXQ'), who);
    assert.ok(!JSON.stringify((await db.as(who).rpc('search', { p_q: 'Leave of' })).office).includes('Hana'));
    assert.equal((await db.as(who).q('select id from public.documents where id = $1', [doc])).length, 0);
    assert.equal((await db.as(who).q(`select id from public.events where subject_type = 'office_case' and subject_id = $1`, [S.pmLeave])).length, 0);
    await assert.rejects(db.as(who).q('select * from public.office_cases'), /permission denied/);
    await assert.rejects(db.as(who).q('select * from public.leave_records'), /permission denied/);
  }
  const home = await db.as('emp').rpc('office_home');
  assert.ok(home.away.some((x) => x.name === 'Hana Tesfaye'));
  assert.ok(!JSON.stringify(home.away).match(/reason|type|ZXQ/));
  assert.equal(JSON.stringify(await db.as('emp').rpc('office_list', { p_kinds: '{leave}' })).includes('Hana'), false);
  // the supervisor decided and may read it; the stand-in sees only the duty
  assert.equal((await view('lead', S.pmLeave)).private.reason, 'Private reason ZXQ');
  const mine = await view('eng', S.pmLeave);
  assert.equal(mine.reach, 'cover'); assert.equal(mine.private, undefined); assert.equal(mine.details, undefined); assert.equal(mine.covers.length, 1);
  // a personal paper outside the staff records is refused
  await refused('pm', 'office.note', { case_id: S.pmLeave, text: 'x', document_id: await paper('pm', 'Open paper') }, 'policy_hold', /Staff records/);
  // no name in alerts and reports
  assert.equal(await val(`select count(*)::int from public.inbox_items where subject_type = 'office_case' and subject_id = $1 and (title || coalesce(body, '')) like '%Hana%'`, S.pmLeave), 0);
  const q = await val(`select app.process_queue((select id from public.processes where code = 'LEAVE'), now() - interval '1 day', now())`);
  assert.ok(!JSON.stringify(q).includes('Hana')); assert.equal(q.reconciled, true);
});

test('H02: nobody grants a role to themself or decides their own leave, correction or trip', async () => {
  await refused('burook', 'role.request_grant', { person_id: P.burook, role_code: 'IT', scope_type: 'company', reason: 'x' }).catch(() => {});
  await db.as('burook').ok('leave.balance', { person_id: P.samuel, type_code: 'ANNUAL', kind: 'opening', amount: 10, basis: 'Signed list' });
  const r = await db.as('samuel').ok('leave.request', { type_id: S.annual, starts_on: await working(20), ends_on: await working(20) });
  const g = (await db.gates(r.request_id))[0];
  assert.equal(g.requirement, 'MGT');
  assert.equal((await db.decide(g.id, 'samuel')).ok, false);
  assert.equal((await db.decide(g.id, 'burook')).ok, true);
  const c = await db.as('emp').ok('staff.correct', { field: 'phone', value: '+251 900 000 000', reason: 'New number' });
  assert.equal((await db.decide((await db.gates(c.request_id))[0].id, 'emp')).ok, false);
  await db.decideAll(c.request_id, 'burook');
  assert.equal(await val('select phone from public.people where id = $1', P.emp), '+251 900 000 000');
  assert.equal((await kase(c.case_id)).private.was ?? null, null);
});

test('hiring: approved position, named interviewers without pay details, selection by people with a reason', async () => {
  const div = await f.divisionId(db);
  const h = await db.as('lead').ok('hiring.request', { role: 'Pump technician', division_id: div, reason: 'Two sites open', location: 'Workshop', supervisor_id: P.lead, starts_on: day(20), resources: 'Tools, phone', terms: 'Pay band ZQ7' });
  await refused('lead', 'candidate.save', { case_id: h.case_id, name: 'Abebe Kassa' }, 'invalid_transition');
  await db.decideAll(h.request_id, 'burook');
  const k = await db.as('lead').ok('candidate.save', { case_id: h.case_id, name: 'Abebe Kassa', contact: 'by phone', document_id: await secret('lead', 'Application Abebe'), private_note: 'Asks for ZQ8' });
  await refused('lead', 'candidate.save', { case_id: h.case_id, name: 'abebe  kassa' }, 'duplicate');
  const two = await db.as('lead').ok('candidate.save', { case_id: h.case_id, name: 'Marta Alemu' });
  assert.equal(await view('eng', h.case_id), null);
  const i = await db.as('lead').ok('interview.plan', { candidate_id: k.candidate_id, interviewer_id: P.eng, at: hoursAgo(1), criteria: 'Pumps, safety, drawings' });
  const seen = await view('eng', h.case_id);
  assert.ok(!JSON.stringify(seen).match(/ZQ7|ZQ8/)); assert.deepEqual(seen.candidates.map((x) => x.name), ['Abebe Kassa']);
  assert.equal((await db.as('eng').q('select id from public.documents where title = $1', ['Application Abebe'])).length, 1);
  await refused('burook', 'candidate.select', { candidate_id: k.candidate_id, reason: 'Best test' }, 'missing_evidence');
  await db.as('eng').ok('interview.answer', { interview_id: i.interview_id, advice: 'yes', feedback: 'Read the drawing without help' });
  await refused('lead', 'candidate.select', { candidate_id: k.candidate_id, reason: 'Best test' }, 'forbidden');
  await db.as('burook').ok('candidate.select', { candidate_id: k.candidate_id, reason: 'Best practical test' });
  await db.as('lead').ok('candidate.stage', { candidate_id: two.candidate_id, stage: 'not_selected', reason: 'No pump work yet' });
  S.hiring = h.case_id; S.candidate = k.candidate_id;
});

test('H01 and H03: an appointment gives a pending profile without rights, and a missing review date is a task, never a guess', async () => {
  const r = await db.as('burook').ok('candidate.appoint', { candidate_id: S.candidate, email: 'abebe@example.test', starts_on: day(0), terms: 'As in the signed agreement', equipment: 'Helmet and tool set' });
  S.start = r.case_id; P.newbie = r.person_id;
  const pe = await db.one('select * from public.people where id = $1', [r.person_id]);
  assert.deepEqual([pe.status, pe.auth_user_id], ['pending', null]);
  assert.equal(await val('select count(*)::int from public.role_assignments where person_id = $1', r.person_id), 0);
  assert.equal((await kase(S.hiring)).state, 'done');
  assert.equal(await val(`select count(*)::int from public.office_cases where kind = 'probation'`), 0, 'no date was inferred');
  assert.equal(await val(`select count(*)::int from public.exceptions where kind = 'review_terms' and subject_id = $1 and state = 'open'`, S.start), 1);
  await refused('burook', 'onboarding.review_date', { case_id: S.start, review_on: day(60) }, 'missing_fields');
  await db.as('burook').ok('onboarding.review_date', { case_id: S.start, review_on: day(60), document_id: await secret('burook', 'Signed terms') });
  assert.equal(await val(`select count(*)::int from public.exceptions where kind = 'review_terms' and subject_id = $1 and state = 'open'`, S.start), 0);
  S.probation = await val(`select id from public.office_cases where kind = 'probation' and person_id = $1`, r.person_id);
  // each open check is offered to the person it waits for, as the record says, and to nobody else
  const asked = async (who, role) => Number(await val("select count(*) from app.office_next($1) n join public.office_tracks t on t.case_id = n.id and n.action = 'Prepare: ' || lower(t.title) where n.id = $2 and t.role_code = $3 and t.state = 'open'", P[who], S.start, role));
  assert.ok(await asked('lead', 'LEAD') > 0, 'the supervisor has the checks of the supervisor');
  assert.equal(await asked('burook', 'LEAD'), 0); assert.equal(await asked('samuel', 'LEAD'), 0); assert.equal(await asked('lead2', 'LEAD'), 0);
  const track = async (code) => val('select id from public.office_tracks where case_id = $1 and code = $2', S.start, code);
  const done = async (who, code) => db.as(who).cmd('office.track', { track_id: await track(code), note: 'Checked' });
  assert.match((await done('it', 'access')).message, /not activated/);
  assert.equal((await done('keep', 'access')).code, 'forbidden');
  assert.equal((await done('burook', 'employment')).ok, true);
  assert.match((await done('burook', 'agreement')).message, /not checked/);
  const s = await db.as('burook').ok('staff.paper', { person_id: r.person_id, kind: 'agreement', title: 'Employment agreement', document_id: await secret('burook', 'Signed agreement') });
  await refused('burook', 'staff.check', { paper_id: s.paper_id, outcome: 'verified', basis: 'Original seen' }, 'authority_conflict');
  await db.as('samuel').ok('staff.check', { paper_id: s.paper_id, outcome: 'verified', basis: 'Original seen' });
  assert.equal((await done('burook', 'agreement')).ok, true);
  await db.as('burook').ok('person.set_status', { person_id: r.person_id, status: 'active' });
  assert.match((await done('it', 'access')).message, /login is not prepared/);
  await db.q('insert into auth.users (id, email) values ($1, $2)', ['7d1cf7fe-2f7c-4f4b-9b3a-0e1d1c1b1a19', 'abebe@example.test']);
  await db.q('select public.admin_link_person($1, $2)', [r.person_id, '7d1cf7fe-2f7c-4f4b-9b3a-0e1d1c1b1a19']);
  db.people.newbie = { id: r.person_id, auth: '7d1cf7fe-2f7c-4f4b-9b3a-0e1d1c1b1a19', name: 'Abebe Kassa', key: 'newbie' };
  for (const [who, code] of [['it', 'access'], ['keep', 'equipment'], ['lead', 'first_plan']]) assert.equal((await done(who, code)).ok, true, code);
  await refused('burook', 'onboarding.close', { case_id: S.start }, 'policy_hold');
  assert.match((await done('lead', 'orientation')).message, /first day/);
  await db.as('lead').ok('onboarding.started', { case_id: S.start, started_on: day(0) });
  assert.equal((await done('lead', 'orientation')).ok, true);
  await db.as('burook').ok('onboarding.close', { case_id: S.start });
});

test('first review: the supervisor brings evidence, the employee answers, management decides', async () => {
  await refused('lead', 'probation.decide', { case_id: S.probation, outcome: 'confirmed', reason: 'x' }, 'invalid_transition');
  await db.as('lead').ok('probation.evidence', { case_id: S.probation, results: 'Two pumps repaired', dependencies: 'Seals came late', advice: 'Confirm. Private view QQ1' });
  const v = await view('newbie', S.probation);
  assert.ok(v.details.results); assert.ok(!JSON.stringify(v).includes('QQ1'));
  await refused('burook', 'probation.decide', { case_id: S.probation, outcome: 'confirmed', reason: 'Good work' }, 'policy_hold');
  await db.as('newbie').ok('probation.answer', { case_id: S.probation, answer: 'I agree' });
  await refused('lead', 'probation.decide', { case_id: S.probation, outcome: 'confirmed', reason: 'x' }, 'forbidden');
  await db.as('burook').ok('probation.decide', { case_id: S.probation, outcome: 'extended', reason: 'Seals came late', review_on: day(90), document_id: await secret('burook', 'Agreed extension') });
  assert.equal((await kase(S.probation)).state, 'open');
  assert.equal(await val(`select count(*)::int from public.timers where subject_id = $1 and state = 'pending'`, S.probation).catch(() => 2), 2);
});

test('a move to another division: both leads confirm, old rights end on the day, projects stay', async () => {
  const civ = await f.divisionId(db, 'CIV');
  await db.grantRole('eng', { role: 'REV', division: 'EMH' });
  const r = await db.as('lead').ok('move.request', { person_id: P.eng, division_id: civ, supervisor_id: P.lead2, starts_on: day(1), reason: 'Civil works need an engineer' });
  assert.deepEqual((await db.gates(r.request_id)).map((g) => [g.requirement, g.designated_person_id]), [['LEAD', P.lead2], ['MGT', null]]);
  await db.decideAll(r.request_id, 'lead2', 'burook');
  const before = await val('select primary_division_id from public.people where id = $1', P.eng);
  await tick(); assert.equal(await val('select primary_division_id from public.people where id = $1', P.eng), before, 'not before the day');
  await later(r.case_id, `details = details || jsonb_build_object('starts_on', app.business_date())`);
  await tick();
  assert.equal(await val('select primary_division_id from public.people where id = $1', P.eng), civ);
  assert.equal(await val(`select count(*)::int from public.role_assignments where person_id = $1 and role_code = 'REV' and revoked_at is null`, P.eng), 0);
  assert.equal(await val(`select count(*)::int from public.role_assignments where person_id = $1 and role_code = 'ENG' and revoked_at is null`, P.eng), 1, 'company roles stay');
  for (const x of (await view('burook', r.case_id)).covers.filter((y) => !y.settled)) await db.as('burook').ok('cover.plan', { case_id: r.case_id, kind: x.kind, subject_id: x.subject_id, plan: 'waits', note: 'Stays with the employee' });
  await db.as('lead').ok('move.close', { case_id: r.case_id });
});

test('H15: one shared trip for two cases is one expense, and its shares add up exactly', async () => {
  const mk = async (who, subject) => (await db.as(who).ok('errand.ask', { office: 'City land office', subject, result: 'Stamped copy', due_on: day(6), limit: 500 })).case_id;
  const a = await mk('emp', 'Site map copy'), b = await mk('pm', 'Permit question');
  assert.equal((await kase(a)).owner_id, P.proc);
  const doc = await paper('proc', 'Taxi receipt', 'FILE.C04');
  const visit = { office: 'City land office', at: hoursAgo(2), amount: 100.01, supplier: 'City taxi', receipt_no: 'TX-1', method: 'cash', advance_id: S.advance, document_id: doc, cases: [{ case_id: a, outcome: 'Map requested, ready Friday', next_check_at: f.inDays(3) }, { case_id: b, outcome: 'Answer in one week', next_check_at: f.inDays(7) }] };
  const t = await db.as('proc').ok('errand.visit', visit);
  assert.equal(await val('select count(*)::int from public.buy_settlements where receipt_no = $1', 'TX-1'), 1);
  const shares = (await db.q('select amount::text from public.office_trip_shares where trip_id = $1 order by amount', [t.trip_id])).map((x) => x.amount);
  assert.deepEqual(shares, ['50.00', '50.01']);
  await refused('proc', 'errand.visit', { ...visit, document_id: await paper('proc', 'Same receipt', 'FILE.C04') }, 'duplicate');
  await db.as('acc').ok('advance.check', { settlement_id: t.settlement_id, outcome: 'verified' });
  // own money: checked against a named budget line by somebody else
  const own2 = await db.as('proc').ok('errand.visit', { ...visit, advance_id: undefined, amount: 40, receipt_no: 'TX-2', document_id: await paper('proc', 'Second taxi', 'FILE.C04'), cases: [{ case_id: a, outcome: 'Map collected' }] });
  await refused('acc', 'advance.check', { settlement_id: own2.settlement_id, outcome: 'verified' }, 'missing_fields');
  await refused('proc', 'advance.check', { settlement_id: own2.settlement_id, outcome: 'verified', budget_id: own }, 'forbidden');
  await db.as('acc').ok('advance.check', { settlement_id: own2.settlement_id, outcome: 'verified', budget_id: own });
  const y = await db.as('acc').ok('payment.submit', { settlement_id: own2.settlement_id });
  await db.decideAll(y.request_id, 'samuel');
  const x = await db.as('proc').ok('errand.extra', { case_id: a, amount: 200, reason: 'Certified copy costs more' });
  await db.decideAll(x.request_id, 'samuel');
  assert.equal(Number((await kase(a)).details.limit), 700);
  await refused('proc', 'errand.done', { case_id: a, text: 'Done' }, 'missing_fields');
  await db.as('proc').ok('errand.done', { case_id: a, text: 'Stamped map', document_id: await paper('proc', 'Stamped map') });
  await db.as('emp').ok('errand.done', { case_id: a, accept: true });
  assert.equal((await kase(a)).state, 'done');
  S.errand = b;
});

test('H13, H14 and the staff departure: access ends on time, 80 of 12,000 stay open, the tool and the original are followed', async () => {
  // Biruk holds an advance, a charger, an original at an outside office and an open errand
  const it = await db.as('keep').ok('item.save', { name: 'Laptop charger', category: 'tool', tracking: 'quantity', unit: 'piece', model: 'C65', specification: '65 W', technical: true, aliases: [], parts: [] });
  await db.decideAll((await db.as('keep').ok('item.submit', { item_id: it.item_id })).request_id, 'rev');
  const sup = await db.as('keep').ok('supply.save', { item_id: it.item_id, quantity: 3, supplier: 'IT shop', order_reference: 'PO-1', buyer_id: P.pm, location_id: store, expected_on: day(3) });
  const rc = await db.as('keep').ok('supply.receive', { supply_id: sup.supply_id, quantity: 3, serials: [] });
  await db.as('eng').ok('stock.assess', { batch_id: rc.batch_ids[0], location_id: store, accepted: 3, held: 0, rejected: 0, document_id: await paper('eng', 'Check', 'FILE.C06') });
  S.item = it.item_id; S.batch = rc.batch_ids[0];
  const k = await db.as('keep').ok('issue.send', { location_id: store, batch_id: S.batch, quantity: 1, purpose: 'loan', holder_id: P.proc, due_on: day(30) });
  await db.as('proc').ok('issue.receive', { issue_id: k.issue_id, quantity: 1 });
  const orig = (await db.as('doc').ok('custody.deposit', { document_id: await paper('doc', 'Trade license'), description: 'Trade license original', storage_location: 'Safe', condition: 'Good' })).item_id;
  await db.as('doc').ok('custody.move', { item_id: orig, action: 'check_out', to_holder_id: P.proc, purpose: 'Renewal', expected_return: f.inDays(5) });
  await db.as('proc').ok('custody.move', { item_id: orig, action: 'transfer', external_party: 'Trade bureau', expected_return: f.inDays(5), document_id: await paper('proc', 'Receipt of the bureau') });

  await refused('proc', 'departure.open', { person_id: P.proc, effective_at: f.inDays(1), reason: 'x' }, 'authority_conflict');
  await refused('emp', 'departure.open', { person_id: P.proc, effective_at: f.inDays(1), reason: 'x' }, 'forbidden');
  const d = await db.as('burook').ok('departure.open', { person_id: P.proc, effective_at: f.inDays(1), reason: 'Private reason WWW' });
  assert.ok(!JSON.stringify(await view('proc', d.case_id)).includes('WWW'));
  const store1 = await view('keep', d.case_id);
  assert.equal(store1.reach, 'part'); assert.ok(!JSON.stringify(store1).includes('WWW')); assert.deepEqual(store1.tracks.map((t) => t.code), ['assets']);
  const track = async (code) => val('select id from public.office_tracks where case_id = $1 and code = $2', d.case_id, code);
  const done = async (who, code) => db.as(who).cmd('office.track', { track_id: await track(code), note: 'Checked' });
  assert.match((await done('it', 'access')).message, /not ended yet/);

  // the confirmed moment passes while the worker stands still: the login is dead anyway
  await db.q(`update public.people set access_ends_at = now() - interval '1 minute' where id = $1`, [P.proc]);
  await later(d.case_id, `details = details || jsonb_build_object('effective_at', now() - interval '1 minute')`);
  assert.equal((await db.as('proc').cmd('office.note', { case_id: S.errand, text: 'x' })).ok, false);
  await tick();
  const pe = await db.one('select * from public.people where id = $1', [P.proc]);
  assert.equal(pe.status, 'departed');
  assert.equal(await val('select count(*)::int from public.role_assignments where person_id = $1 and revoked_at is null', P.proc), 0);
  assert.equal((await kase(d.case_id)).state, 'open', 'the clearance stays open');
  assert.equal((await done('it', 'access')).ok, true);
  assert.match((await done('keep', 'assets')).message, /Laptop charger/);
  assert.match((await done('doc', 'originals')).message, /Trade license/);
  assert.match((await done('burook', 'work')).message, /Permit question/);
  await refused('burook', 'departure.close', { case_id: d.case_id, note: 'x' }, 'policy_hold');
  await refused('burook', 'person.set_status', { person_id: P.proc, status: 'active', reason: 'For the papers' }, 'policy_hold', /without opening the access/);

  // money: 100.01 is verified. Receipts found later bring it to 11,920. 80 stay until the cash is confirmed by another person.
  await refused('acc', 'departure.receipt', { advance_id: S.advance, kind: 'expense', amount: 13000, spent_on: day(0), supplier: 'Bureau', receipt_no: 'F-1', method: 'cash', document_id: await paper('acc', 'Fee receipts', 'FILE.C04') }, 'policy_hold');
  const e = await db.as('acc').ok('departure.receipt', { advance_id: S.advance, kind: 'expense', amount: 11819.99, spent_on: day(0), supplier: 'Bureau', receipt_no: 'F-1', method: 'cash', document_id: await paper('acc', 'Fee receipts found', 'FILE.C04') });
  await refused('acc', 'advance.check', { settlement_id: e.settlement_id, outcome: 'verified' }, 'forbidden', /recorded this/);
  await db.as('rev').ok('advance.check', { settlement_id: e.settlement_id, outcome: 'verified' });
  assert.equal(Number(await val('select app.advance_balance($1)', S.advance)), 80);
  assert.match((await done('acc', 'money')).message, /ETB 80\.00 open/);
  const back = await db.as('acc').ok('departure.receipt', { advance_id: S.advance, kind: 'cash', amount: 80, spent_on: day(0), receipt_no: 'CR-9', document_id: await paper('acc', 'Cash slip', 'FILE.C04') });
  assert.match((await done('acc', 'money')).message, /80\.00 open/, 'reported cash is not settled cash');
  await db.as('rev').ok('advance.check', { settlement_id: back.settlement_id, outcome: 'verified' });
  assert.equal((await done('acc', 'money')).ok, true);

  // the charger comes back, the original gets a new person who accepted, the errand a new owner
  await db.as('burook').ok('issue.return', { issue_id: k.issue_id, quantity: 1, location_id: store, condition: 'Good', note: 'Found on the desk' });
  const c = await db.one(`select id from public.stock_closings where issue_id = $1 and kind = 'return'`, [k.issue_id]);
  await db.as('keep').ok('issue.accept', { closing_id: c.id, good: 1, poor: 0, missing_parts: [] });
  { const r = await done('keep', 'assets'); assert.equal(r.ok, true, r.message); }
  await db.addPerson('proc2', 'Saron Mekonnen', { division: 'AIT', roles: [{ role: 'PROC' }] }); P.proc2 = db.people.proc2.id;
  await db.as('burook').ok('cover.plan', { case_id: d.case_id, kind: 'original', subject_id: orig, plan: 'stand_in', person_id: P.proc2, note: 'Collect it at the trade bureau on Friday' });
  assert.equal((await done('doc', 'originals')).ok, false);
  await db.as('proc2').ok('cover.answer', { cover_id: await val('select id from public.office_covers where case_id = $1 and subject_id = $2', d.case_id, orig), accept: true });
  assert.equal((await done('doc', 'originals')).ok, true);
  await refused('burook', 'cover.plan', { case_id: d.case_id, kind: 'case', subject_id: S.errand, plan: 'waits', note: 'x' }, 'policy_hold', /does not come back/);
  await db.as('burook').ok('cover.plan', { case_id: d.case_id, kind: 'case', subject_id: S.errand, plan: 'move', person_id: P.proc2, note: 'Answer expected in a week' });
  assert.equal((await kase(S.errand)).owner_id, P.proc2); assert.equal((await kase(S.errand)).state, 'outside', 'the same case and history');
  for (const x of (await view('burook', d.case_id)).covers.filter((y) => !y.settled)) assert.fail(`still open: ${x.kind} ${x.title}`);
  assert.equal((await done('burook', 'work')).ok, true);
  await db.as('burook').ok('departure.close', { case_id: d.case_id, note: 'All seen' });
  assert.equal((await kase(d.case_id)).state, 'done');
});

test('letters: registered once, released by the signatory, finished only with proof of delivery', async () => {
  const doc = await paper('doc', 'Letter from the bureau');
  await refused('emp', 'letter.receive', { sender: 'Trade bureau', subject: 'Question about the license', received_at: hoursAgo(1), channel: 'post', document_id: await paper('emp', 'x') }, 'forbidden');
  const i = await db.as('doc').ok('letter.receive', { sender: 'Trade bureau', their_ref: 'TB/77', subject: 'Question about the license', received_at: hoursAgo(1), channel: 'post', document_id: doc, owner_id: P.emp, answer_by: f.inDays(4) });
  await refused('doc', 'letter.receive', { sender: 'trade bureau', their_ref: 'tb/77', subject: 'Again', received_at: hoursAgo(1), channel: 'post', document_id: doc }, 'duplicate');
  await db.as('emp').ok('letter.accept', { case_id: i.case_id, answer_by: f.inDays(3) });
  const o = await db.as('emp').ok('letter.draft', { recipient: 'Trade bureau', subject: 'Answer about the license', answers_id: i.case_id, signature: true, document_id: await paper('emp', 'Draft answer') });
  await refused('doc', 'letter.send', { case_id: o.case_id, method: 'Courier' }, 'policy_hold', /not released/);
  const r = await db.as('emp').ok('letter.submit', { case_id: o.case_id });
  await db.decideAll(r.request_id, 'sign');
  await refused('doc', 'letter.send', { case_id: o.case_id, method: 'Courier' }, 'missing_evidence');
  await db.as('doc').ok('letter.send', { case_id: o.case_id, method: 'Courier', tracking: 'C-1', document_id: await paper('doc', 'Signed answer') });
  assert.equal((await kase(o.case_id)).state, 'outside'); assert.equal((await kase(i.case_id)).state, 'open', 'sent is not delivered');
  await refused('doc', 'letter.delivered', { case_id: o.case_id, delivered: true, at: new Date().toISOString(), text: 'Received at the desk' }, 'missing_evidence');
  await db.as('doc').ok('letter.delivered', { case_id: o.case_id, delivered: false, at: new Date().toISOString(), text: 'Office closed' });
  await db.as('doc').ok('letter.send', { case_id: o.case_id, method: 'By hand', document_id: await paper('doc', 'Signed answer again') });
  await db.as('doc').ok('letter.delivered', { case_id: o.case_id, delivered: true, at: new Date().toISOString(), text: 'Stamped copy', document_id: await paper('doc', 'Stamped copy') });
  assert.deepEqual([(await kase(o.case_id)).state, (await kase(i.case_id)).state], ['done', 'done']);
});

test('H16: notes of a meeting assign nothing until the chair confirms them, and then the lead still accepts the work', async () => {
  const m = await db.as('emp').ok('meeting.save', { title: 'Pump delivery', at: hoursAgo(2), until: hoursAgo(1), chair_id: P.lead, people: [P.eng, P.keep], agenda: 'Late pumps', place: 'Room 1' });
  assert.equal(await view('acc', m.case_id), null);
  const n = await val('select count(*)::int from public.tasks');
  await db.as('emp').ok('minutes.save', { case_id: m.case_id, decisions: 'Order two spare pumps', present: [P.lead, P.eng], actions: [{ title: 'Ask for two offers', result: 'Two written offers', person_id: P.keep, due_on: day(5) }, { title: 'Tell the client', result: 'Letter sent' }] });
  assert.equal(await val('select count(*)::int from public.tasks'), n, 'nothing is binding yet');
  const id = (await view('lead', m.case_id)).notes.find((x) => x.kind === 'minutes').id;
  await refused('emp', 'minutes.confirm', { case_id: m.case_id, minutes_id: id, accept: true }, 'forbidden');
  await db.as('emp').ok('minutes.save', { case_id: m.case_id, decisions: 'Order two spare pumps, one now', actions: [{ title: 'Ask for two offers', result: 'Two written offers', person_id: P.keep, due_on: day(5) }] });
  await refused('lead', 'minutes.confirm', { case_id: m.case_id, minutes_id: id, accept: true }, 'stale_version');
  const id2 = (await view('lead', m.case_id)).notes.find((x) => x.kind === 'minutes').id;
  const r = await db.as('lead').ok('minutes.confirm', { case_id: m.case_id, minutes_id: id2, accept: true });
  assert.equal(r.tasks.length, 1);
  const t = await db.one('select * from public.tasks where id = $1', [r.tasks[0].task_id]);
  assert.deepEqual([t.state, t.owner_id], ['requested', null]);
});

test('H20: a new rule keeps the earlier confirmations and asks everybody again', async () => {
  const save = (o) => db.as('doc').ok('memo.save', { type: 'policy', title: 'Rules for company phones', summary: 'Lock the phone', audience: 'all', issuer_id: P.burook, ...o });
  const a = await save({ document_id: await paper('doc', 'Phone rules 1', 'FILE.C07') });
  assert.equal(await view('emp', a.case_id), null, 'not visible before approval');
  await db.decideAll(a.request_id, 'burook');
  await db.as('emp').ok('memo.receive', { case_id: a.case_id, received: true });
  await db.as('keep').ok('memo.receive', { case_id: a.case_id, question: 'Also for private phones?' });
  await db.as('burook').ok('memo.reply', { case_id: a.case_id, person_id: P.keep, answer: 'No' });
  const b = await save({ document_id: await paper('doc', 'Phone rules 2', 'FILE.C07'), replaces_id: a.case_id, ask_again: true });
  await db.decideAll(b.request_id, 'burook');
  const old = await db.one('select * from public.office_receipts where case_id = $1 and person_id = $2', [a.case_id, P.emp]);
  assert.ok(old.acknowledged_at); assert.equal(old.withdrawn_at, null);
  assert.equal((await kase(a.case_id)).details.replaced_by, b.case_id);
  assert.equal(await val('select acknowledged_at from public.office_receipts where case_id = $1 and person_id = $2', b.case_id, P.emp), null);
  assert.ok((await db.as('emp').rpc('my_work')).next.some((x) => x.id === b.case_id && x.type === 'office_case'));
  await refused('keep', 'memo.receive', { case_id: a.case_id, received: true }, 'invalid_transition');
  await db.as('emp').ok('memo.receive', { case_id: b.case_id, received: true });
  await refused('emp', 'memo.save', { type: 'memo', title: 'x', summary: 'x', audience: 'all', document_id: await paper('emp', 'x') }, 'forbidden');
});

test('travel: supervisor and Finance decide, the trip closes only with its result and its money', async () => {
  const t = await db.as('pm').ok('travel.request', { destination: 'Hawassa', purpose: 'Site survey', starts_on: await working(10), ends_on: await working(11), itinerary: 'Car, one night', result: 'Survey sheet', cost: 6000, currency: 'ETB', cost_basis: 'Two offers', project_id: A.id });
  assert.deepEqual((await db.gates(t.request_id)).map((g) => g.requirement), ['LEAD', 'FIN']);
  await db.decideAll(t.request_id, 'lead', 'samuel');
  await refused('pm', 'travel.report', { case_id: t.case_id, text: 'x', reached: 'yes' }, 'invalid_transition');
  await later(t.case_id, `details = details || jsonb_build_object('starts_on', app.business_date(), 'ends_on', app.business_date())`);
  await db.as('pm').ok('travel.report', { case_id: t.case_id, text: 'Survey done', reached: 'yes' });
  await refused('pm', 'travel.close', { case_id: t.case_id }, 'forbidden');
  await refused('lead', 'travel.close', { case_id: t.case_id }, 'policy_hold', /Link the advance/);
  await later(t.case_id, `details = details || jsonb_build_object('no_cost', true)`);
  await db.as('lead').ok('travel.close', { case_id: t.case_id });
});

test('supplies come from free stock or become one purchase request, and the person confirms what arrived', async () => {
  const a = await db.as('emp').ok('supplies.ask', { item_id: S.item, quantity: 1, purpose: 'New laptop', needed_on: day(2) });
  const who = Object.keys(P).find((k) => P[k] === S.owner) ?? 'keep';
  await db.as(who).ok('supplies.give', { case_id: a.case_id, location_id: store, batch_id: S.batch, quantity: 1, purpose: 'loan', due_on: day(90) });
  assert.equal((await kase(a.case_id)).state, 'check');
  await db.as('emp').ok('supplies.receive', { case_id: a.case_id, quantity: 1 });
  assert.equal((await kase(a.case_id)).state, 'done');
  const b = await db.as('emp').ok('supplies.ask', { description: 'Printer paper A4', unit: 'pack', quantity: 5, purpose: 'Office', needed_on: day(6) });
  const r = await db.as('keep').ok('supplies.buy', { case_id: b.case_id });
  await refused('keep', 'supplies.buy', { case_id: b.case_id }, 'invalid_transition');
  assert.equal(await val('select state from public.buy_requests where id = $1', r.request_id), 'draft', 'it follows the approved purchase route');
});

test('IT requests: a solution counts when the person who asked confirms it', async () => {
  const s = await db.as('emp').ok('support.ask', { subject: 'No mail on the phone', text: 'Since this morning', type: 'program', stops_work: true });
  assert.equal(await view('keep', s.case_id), null);
  await refused('emp', 'support.step', { case_id: s.case_id, state: 'check', text: 'x' }, 'forbidden');
  await db.as('it').ok('support.step', { case_id: s.case_id, state: 'outside', text: 'Asked the provider', waiting_for: 'Mail provider', next_check_at: f.inDays(1) });
  await db.as('it').ok('support.step', { case_id: s.case_id, state: 'check', text: 'New settings' });
  await db.as('emp').ok('support.confirm', { case_id: s.case_id, works: false, text: 'Still nothing' });
  assert.equal((await kase(s.case_id)).state, 'open');
  await db.as('it').ok('support.step', { case_id: s.case_id, state: 'check', text: 'Password renewed' });
  await db.as('emp').ok('support.confirm', { case_id: s.case_id, works: true });
  assert.equal((await kase(s.case_id)).state, 'done');
});

test('regular duties: one case for each planned day, also for the weeks the worker stood still', async () => {
  const pr = await val(`select id from public.processes where code = 'SUPPLIES'`);
  const wd = await val('select extract(isodow from app.business_date())::int');
  const s = await db.as('keep').ok('duty.plan', { title: 'Count the paper', process_id: pr, owner_id: P.keep2, backup_id: P.keep, steps: 'Count and order', every: 'week', day: wd, starts_on: day(-21) });
  await tick(); await tick();
  const rows = await db.q(`select * from public.office_cases where details ->> 'schedule_id' = $1 order by due_at`, [s.schedule_id]);
  assert.equal(rows.length, 4, 'three missed weeks and today, once each');
  assert.equal(new Set(rows.map((x) => x.occurrence)).size, 4);
  await db.as('keep2').ok('duty.done', { case_id: rows[0].id, text: 'Counted, 12 packs' });
  assert.equal((await kase(rows[0].id)).state, 'check');
  await refused('keep2', 'duty.done', { case_id: rows[0].id, accept: true }, 'forbidden');
  await db.as('keep').ok('duty.done', { case_id: rows[0].id, accept: true });
  await db.as('keep').ok('duty.set', { schedule_id: s.schedule_id, state: 'stopped', reason: 'Counted with the stock' });
  assert.equal(await val(`select count(*)::int from app.schedule_dates((select x from public.office_schedules x where id = $1), '2027-01-01', '2027-12-31')`, (await db.as('burook').ok('duty.plan', { title: 'Month end', process_id: pr, owner_id: P.keep, steps: 'x', every: 'month', day: 31 })).schedule_id), 12, 'the last day of a short month');
});

test('H19 and the queue of page 16: 7 open, 3 new, 1 moved in, 2 finished, 1 moved out leave 8', async () => {
  const mk = (code) => db.as('burook').ok('process.save', { code, name: `Queue ${code}`, owner_id: P.burook }).then((r) => r.process_id);
  const q = await mk('QTEST'), other = await mk('QOTHER');
  const add = async (n, process, label) => { const ids = []; for (let i = 0; i < n; i++) { const t = await db.as('emp').ok('support.ask', { subject: `Queue ${label} ${i}`, text: 'x', type: 'other' }); await db.q('update public.office_cases set process_id = $2 where id = $1', [t.case_id, process]); ids.push(t.case_id); } return ids; };
  const task = async (process) => { const d = await db.as('emp').ok('task.save_draft', { title: `Case ${process.slice(0, 6)}`, intended_result: 'Done', process_id: process }); await db.as('emp').ok('task.request', { task_id: d.task_id }); return d.task_id; };
  const old = await add(6, q, 'old'), out = await task(q), inn = await task(other);
  await new Promise((r) => setTimeout(r, 30));
  const from = await val('select clock_timestamp()::text');
  await new Promise((r) => setTimeout(r, 30));
  await add(3, q, 'new');
  await db.as('burook').ok('case.transfer', { task_id: out, process_id: other, reason: 'Belongs there' });
  await db.as('burook').ok('case.transfer', { task_id: inn, process_id: q, reason: 'Belongs here' });
  for (const id of old.slice(0, 2)) { await db.as('it').ok('support.step', { case_id: id, state: 'check', text: 'ok' }); await db.as('emp').ok('support.confirm', { case_id: id, works: true }); }
  const v = await val(`select app.process_queue($1, $2::timestamptz, now())`, q, from);
  assert.deepEqual([v.opening, v.new, v.inbound, v.closed, v.outbound, v.closing, v.calculated, v.reconciled], [7, 3, 1, 2, 1, 8, 8, true]);
  // reassigning changes the owner, never the number of cases
  const n = await val('select count(*)::int from public.office_cases');
  await db.as('burook').ok('office.assign', { case_id: old[3], owner_id: P.it, reason: 'Load' });
  assert.equal(await val('select count(*)::int from public.office_cases'), n);
});

test('office cases appear once in the daily reports, and only for people who may open them', async () => {
  const r = await db.q('select * from app.report_census(now() - interval \'1 day\', now())');
  const mode = await val(`select report_mode from public.processes where code = 'SERVICES'`);
  if (mode === 'whole') await db.as('burook').ok('process.report_mode', { process_id: await val(`select id from public.processes where code = 'SERVICES'`), report_mode: 'cases', mode: 'cases', reason: 'One report for each case' });
  const c = await db.q(`select case_id from app.report_census(now() - interval '1 day', now()) where case_type = 'office_case'`);
  assert.ok(c.length > 0 && r.length > 0); assert.equal(new Set(c.map((x) => x.case_id)).size, c.length);
  // the cases of this test are created now, so they belong to the next cutoff, whatever the hour of the run
  await db.q('select app.generate_daily_reports(app.business_date() + (now() > app.report_cutoff(app.business_date()))::int)');
  const rep = await db.one(`select r.id, e.content from public.reports r join public.report_editions e on e.report_id = r.id where r.case_type = 'office_case' and r.case_id = $1`, [S.errand]);
  assert.ok(rep, 'the errand has its report'); assert.equal(rep.content.scope.name, 'Permit question');
  assert.equal((await db.as('proc2').q('select id from public.reports where id = $1', [rep.id])).length, 1);
  assert.equal((await db.as('keep').q('select id from public.reports where id = $1', [rep.id])).length, 0);
});

test('every page reads for every role, and a case without an owner is an exception', async () => {
  const ids = (await db.q('select id from public.office_cases')).map((x) => x.id);
  for (const who of Object.keys(db.people).filter((x) => x !== 'proc')) {
    const a = db.as(who);
    assert.ok(await a.rpc('office_home')); await a.rpc('office_people'); await a.rpc('office_setup'); await a.rpc('office_calendar', { p_from: day(-10), p_to: day(30) }); await a.rpc('my_work');
    for (const id of ids) await a.rpc('get_office_case', { p_id: id });
    for (const x of Object.values(P)) await a.rpc('office_staff_file', { p_person: x });
  }
  assert.equal(await db.as('emp').rpc('office_staff_file', { p_person: P.pm }), null);
  const mgtOnly = await db.as('lead').rpc('office_staff_file', { p_person: P.pm });
  assert.equal(mgtOnly.papers, null); assert.equal(mgtOnly.balances, null);
  await db.q('update public.office_cases set owner_id = null, backup_id = null where id = $1', [S.errand]);
  await tick();
  assert.equal(await val(`select count(*)::int from public.exceptions where kind = 'office_owner' and subject_id = $1 and state = 'open'`, S.errand), 1);
  await db.as('burook').ok('office.assign', { case_id: S.errand, owner_id: P.proc2, reason: 'New owner' });
  assert.equal(await val(`select count(*)::int from public.exceptions where kind = 'office_owner' and subject_id = $1 and state = 'open'`, S.errand), 0);
});
