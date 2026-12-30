// Volume 13: reports, figures and reviews. The RT numbers are its acceptance tests of page 19.
// RT13 and RT14 are checked on their real flows in 14-contracts and 12-stock.
import { test, before, after } from 'node:test';
import assert from 'node:assert/strict';
import { randomUUID } from 'node:crypto';
import { createDb } from './helpers/db.mjs';
import * as f from './helpers/flows.mjs';
import { toCsv } from '../lib/csv.ts';

let db, P, A, B;
const day = (n) => db.val('select (app.business_date() + $1::int)::text', [n]);
const at = (d, t) => `${d}T${t}:00+03:00`;
const val = (sql, ...a) => db.val(sql, a);
const check = async () => (await db.service().q('select public.worker_check() as r'))[0].r;
const tick = async () => (await db.service().q('select public.worker_tick() as r'))[0].r;
const generate = (d) => val('select app.generate_daily_reports($1::date)', d);
const content = (id, edition = null) => val('select content from public.report_editions e join public.reports r on r.id = e.report_id where r.id = $1 and e.edition = coalesce($2::int, r.current_edition)', id, edition);
const reportOf = (project, d) => db.one('select * from public.reports where project_id = $1 and business_date = $2::date', [project, d]);
const inbox = (who, title) => val('select count(*)::int from public.inbox_items where recipient_id = $1 and title = $2', P[who], title);

async function refused(who, op, payload, code, re) {
  const r = await db.as(who).cmd(op, payload);
  assert.equal(r.ok, false, `${op} should be refused for ${who}`);
  if (code) assert.equal(r.code, code, `${op}: ${r.code} ${r.message}`);
  if (re) assert.match(r.message, re);
  return r;
}
/** History that lies in the past. The records themselves cannot be back-dated through the platform. */
async function past(fn) { await db.q(`set session_replication_role = replica`); try { return await fn(); } finally { await db.q(`set session_replication_role = origin`); } }
async function event(o) {
  await db.q(`insert into public.events (occurred_at, actor_id, action, subject_type, subject_id, subject_ref, project_id, from_state, to_state, reason, details) values ($1, $2, $3, 'task', $4, $5, $6, $7, $8, $9, $10::jsonb)`,
    [o.at, o.by ?? P.pm, o.action, o.id, o.ref, o.project ?? null, o.from ?? null, o.to ?? null, o.reason ?? null, JSON.stringify(o.details ?? {})]);
}
let serial = 0;
async function deliverable(o) {
  serial += 1; const id = randomUUID(), ref = `LC-T-9${String(serial).padStart(5, '0')}`, state = o.state ?? 'active', owner = P[o.owner ?? 'eng'];
  await past(async () => {
    await db.q(`insert into public.tasks (id, ref, kind, title, project_id, process_id, chain_id, creator_id, owner_id, assigner_id, reviewer_id, due_at, original_due_at, calendar_id, evidence_required, state, intake_at, assigned_at, created_at, dispute_reason, dispute_at)
      values ($1, $2, 'controlled', $3, $4, $5, $1, $6, $7, $6, $8, $9, $10, app.default_calendar_id(), false, $11, $12, $12, $12, $13, $14)`,
      [id, ref, o.title ?? `Deliverable ${serial}`, o.project === undefined ? A.id : o.project, o.process ?? null, P.pm, owner, P.rev, o.due, o.originalDue ?? o.due, state, o.assigned, o.dispute ?? null, o.dispute ? o.due : null]);
    await event({ at: o.assigned, action: 'W05', id, ref, project: A.id, from: 'draft', to: 'assigned', details: { owner_id: P[o.firstOwner ?? o.owner ?? 'eng'], reviewer_id: P.rev, due_at: o.originalDue ?? o.due } });
    if (o.submitted) await db.q(`insert into public.task_submissions (task_id, revision_no, cycle, summary, state, submitted_by, submitted_at, decided_by, decided_at, decision_reason) values ($1, 1, 1, 'Result', $2, $3, $4, $5, $6, $7)`,
      [id, o.review ?? 'submitted', owner, o.submitted, o.decided ? P.rev : null, o.decided ?? null, o.review === 'returned' ? 'Gasket missing' : null]);
    if (o.cancelled) await event({ at: o.cancelled, action: 'W19', id, ref, project: A.id, from: 'active', to: 'cancelled' });
  });
  return { id, ref };
}

before(async () => {
  db = await createDb();
  await f.cast(db);
  await db.addPerson('it', 'Kaleb Fikru', { division: 'AIT', roles: [{ role: 'IT' }] });
  await db.addPerson('aud', 'Ruth Haile', { division: 'FIN', roles: [{ role: 'AUD' }] });
  await db.addPerson('proc', 'Abel Worku', { division: 'AIT', roles: [{ role: 'PROC' }] });
  await db.addPerson('stranger', 'Yonas Desta', { division: 'FIN' });
  P = Object.fromEntries(Object.entries(db.people).map(([k, v]) => [k, v.id]));
  A = await f.executingProject(db, { name: 'Lakeside fountain', client: 'Lakeside Hotels', packages: [
    { code: 'WP1', name: 'Basin', weight: 33, measurement: 'quantity', unit: 'm3', baseline_quantity: 100 },
    { code: 'WP2', name: 'Nozzles', weight: 45, measurement: 'quantity', unit: 'position', baseline_quantity: 60 },
    { code: 'WP3', name: 'Control', weight: 22, measurement: 'quantity', unit: 'cabinet', baseline_quantity: 4 }] });
  B = await f.executingProject(db, { name: 'Airport screen', client: 'Airport Group' });
  // the company and both jobs exist for two weeks, and every day is a working day unless a test says otherwise
  await db.q(`update public.companies set created_at = now() - interval '14 days'`);
  await db.q(`update public.projects set intake_at = now() - interval '14 days'`);
  await db.q(`update public.calendars set week = (select jsonb_object_agg(d, week -> '1') from generate_series(1, 7) d)`);
});
after(async () => { await db?.close(); });

test('RT04: a day without a run is an incident for the operator and management, and it clears after recovery', async () => {
  const d = await day(-3);
  assert.equal(await val('select app.check_daily_run($1::date)', d), 'absent');
  assert.equal(await val('select app.check_daily_run($1::date)', d), 'absent');
  assert.equal(await inbox('it', 'Daily reports are missing'), 1, 'one alert, not one per check');
  assert.equal(await val(`select count(*)::int from public.exceptions where dedupe_key = $1 and state = 'open'`, `report-run:${d}`), 1);
  assert.equal((await db.as('burook').rpc('reports_home', { p_date: d })).days.find((x) => x.on === d).state, 'absent');
  await refused('pm', 'report.retry', { business_date: d }, 'forbidden');
  await db.as('it').ok('report.retry', { business_date: d });
  const c = await db.one('select * from public.report_checks where business_date = $1::date', [d]);
  assert.deepEqual([c.first_state, c.state], ['absent', 'ok'], 'the first result stays on record');
  assert.equal(await val(`select state from public.exceptions where dedupe_key = $1`, `report-run:${d}`), 'resolved');
});

test('RT06 and RT12: a day off owes no site update, and weights that do not total 100 give no progress', async () => {
  const d = await day(-4);
  await db.q(`update public.calendars set holidays = array[$1::date]`, [d]);
  await generate(d); const r = await reportOf(A.id, d);
  assert.equal(r.input_status, 'not_required'); assert.deepEqual(r.expected_inputs, []);
  assert.equal(await val(`select count(*)::int from app.metric_rows('K03', $1::date, $1::date)`, d), 0);
  await db.q(`update public.calendars set holidays = '{}'`);
  assert.equal(Number((await content(r.id)).progress.accepted_pct), 0);
  const w = await val('select id from public.work_packages where project_id = $1 and weight = 60', B.id);
  await past(() => db.q('insert into public.package_history (package_id, at, accepted_quantity, baseline_quantity, weight, state) select id, $2, 0, baseline_quantity, 55, state from public.work_packages where id = $1', [w, at(d, '10:00')]));
  const p = await val('select app.project_progress_at($1, $2::timestamptz)', B.id, at(d, '18:00'));
  assert.equal(p.status, 'basis_missing'); assert.match(p.reason, /95%/); assert.equal(p.accepted_pct, undefined);
  await past(() => db.q('delete from public.package_history where weight = 55'));
});

test('RT11: position 17 accepted tomorrow leaves 60.25% today and gives 61% tomorrow', async () => {
  const w = await db.q('select id, code from public.work_packages where project_id = $1 order by code', [A.id]); const d1 = await day(-2), d2 = await day(-1);
  const track = (i, t, q, base, weight) => db.q(`insert into public.package_history (package_id, at, accepted_quantity, baseline_quantity, weight, state) values ($1, $2, $3, $4, $5, 'active')`, [w[i].id, t, q, base, weight]);
  await track(0, at(d1, '09:00'), 100, 100, 33); await track(1, at(d1, '16:00'), 35, 60, 45); await track(2, at(d1, '10:00'), 0.1818181818, 4, 22);
  await track(1, at(d2, '10:00'), 36, 60, 45);
  await generate(d1); await generate(d2);
  const one = (await content((await reportOf(A.id, d1)).id)).progress, two = (await content((await reportOf(A.id, d2)).id)).progress;
  assert.equal(Number(one.accepted_pct), 60.25); assert.equal(Number(two.accepted_pct), 61);
  // rebuilt later, the first day still shows its own figure
  assert.equal(Number((await val('select app.project_progress_at($1, $2::timestamptz)', A.id, at(d1, '18:00'))).accepted_pct), 60.25);
  // the weekly review compares the two days without adding percentages of other projects
  await db.q(`select app.publish_paper('R05', $1, $2::date, $2::date)`, [A.id, d2]);
  const week = (await db.as('pm').rpc('get_paper', { p_id: await val(`select id from public.report_papers where family = 'R05'`) })).content;
  assert.deepEqual([Number(week.start.accepted), Number(week.end.accepted), Number(week.gain)], [60.25, 61, 0.75]);
});

test('RT07 and RT08: a late log adds an edition and amends the week; a second run adds nothing', async () => {
  const d = await day(-1), r = await reportOf(A.id, d), before_ = await content(r.id, 1), items = await val('select count(*)::int from public.inbox_items');
  assert.equal((await generate(d)).skipped, true); assert.equal(await val('select app.publish_report($1)', r.id), true);
  assert.equal(await val('select count(*)::int from public.report_editions where report_id = $1', r.id), 1); assert.equal(await val('select count(*)::int from public.inbox_items'), items, 'no duplicate alert');
  const l = await db.as('eng').ok('log.submit', { project_id: A.id, report_date: d, work_done: '36 positions fitted', captured_at: at(d, '17:20') }); assert.equal(l.amended_edition, 2);
  const e = await db.one('select * from public.report_editions where report_id = $1 and edition = 2', [r.id]);
  assert.equal(e.amends_edition, 1); assert.ok(e.changed_fields.some((x) => x.field === 'Input' && x.was === 'update_missing' && x.now === 'pending_review'));
  assert.deepEqual(await content(r.id, 1), before_); assert.equal(Number((await content(r.id)).progress.accepted_pct), 61, 'receipt alone accepts nothing');
  const log = (await content(r.id)).logs[0]; assert.ok(Date.parse(log.captured_at) < Date.parse(log.received_at), 'both times stay');
  const papers = await db.q(`select edition, kind, amendment_reason from public.report_papers where family = 'R05' order by edition`); assert.deepEqual(papers.map((x) => x.kind), ['original', 'amendment']); assert.match(papers[1].amendment_reason, /was amended/);
  await db.as('pm').ok('log.review', { log_id: await val('select id from public.daily_logs where ref = $1', l.ref), outcome: 'accept' });
  const now_ = await reportOf(A.id, d); assert.equal(now_.current_edition, 3); assert.equal(now_.input_status, 'complete');
  await assert.rejects(db.q(`update public.report_papers set content = '{}'`)); await assert.rejects(db.q('delete from public.package_history'));
});

test('RT01, RT02 and RT03: one final report for a case of one day, both phases in one report, and a quiet renewal still shows its next date', async () => {
  const d = await day(-5), prev = await day(-6);
  // a request opened and closed inside the interval
  const t = await deliverable({ project: null, assigned: at(d, '09:00'), due: at(d, '12:00'), title: 'Collect parcel', state: 'closed' }); await past(() => event({ at: at(d, '15:00'), action: 'W16', id: t.id, ref: t.ref, from: 'approved', to: 'closed' }));
  const doc = await db.addDocument('proc', { title: 'Trade license', class_code: 'FILE.C02' });
  await db.as('burook').ok('process.save', { process_id: await val(`select id from public.processes where code = 'RENEWALS'`), code: 'RENEWALS', name: 'Renewals', owner_id: P.pm, backup_id: P.rev });
  const n = await db.as('proc').ok('renewal.save', { kind: 'license', title: 'Trade license', issuing_office: 'Trade bureau', processor_id: P.proc, verifier_id: P.rev, document_id: doc.document_id, confirm_not_duplicate: true, entity_name: 'Luxurycon', instrument_no: 'TL-1', scope: 'Construction', date_text: '30 June 2027', expiry_date: '2027-06-30', lead_days: 30, checklist: 'Tax clearance' });
  await db.as('rev').ok('renewal.verify', { source_id: n.source_id, outcome: 'verify', source_checked: true, note: 'Compared' }); await db.as('proc').ok('renewal.open', { renewal_id: n.renewal_id });
  const c = await db.one('select * from public.renewal_cases'); await db.q(`update public.renewal_cases set opened_at = $1, next_check_at = $2 where id = $3`, [at(prev, '09:00'), f.inDays(3), c.id]);
  await past(async () => { await event({ at: at(d, '11:00'), by: P.burook, action: 'P03', id: A.id, ref: A.ref, from: 'awarded', to: 'mobilizing' }); await db.q(`update public.events set subject_type = 'project' where subject_id = $1 and occurred_at = $2`, [A.id, at(d, '11:00')]); });
  await generate(prev); await generate(d); await generate(await day(-7));
  const own = await db.q(`select r.*, r.business_date::text d from public.reports r where case_id = $1`, [t.id]); assert.deepEqual(own.map((x) => [x.d, x.inclusion]), [[d, 'opened_closed']]); assert.equal((await content(own[0].id)).closed, true);
  const phases = (await content((await reportOf(A.id, d)).id)).phases; assert.deepEqual(phases.map((x) => [x.from, x.to]), [['awarded', 'mobilizing']]); assert.equal(await val('select count(*)::int from public.reports where project_id = $1 and business_date = $2::date', A.id, d), 1);
  const quiet = await db.one('select * from public.reports where case_id = $1 and business_date = $2::date', [c.id, d]); const q = await content(quiet.id); assert.equal(quiet.inclusion, 'open'); assert.deepEqual(q.activity, []); assert.ok(q.next.due_at && q.next.holder === 'Abel Worku' && q.dates.some((x) => x.label === 'Verified expiry' && x.on === '2027-06-30'));
  await db.q('update public.renewal_cases set next_check_at = null where id = $1', [c.id]); const gap = await val(`select app.build_case_report('renewal_case', $1, $2, $3)`, c.id, at(prev, '18:00'), at(d, '18:00')); assert.deepEqual([gap.input_status, gap.missing], ['update_missing', ['Next follow-up date']]);
  assert.equal(await db.as('stranger').rpc('get_report', { p_id: quiet.id }), null); assert.ok(await db.as('proc').rpc('get_report', { p_id: quiet.id }));
});

test('RT05: twelve of thirteen published and eleven complete; one failed report does not stop the others', async () => {
  const d = await day(-8); await generate(d); const run = await val('select id from public.report_runs where business_date = $1::date', d);
  // thirteen expected: the list is completed with standing processes
  const have = await val('select count(*)::int from public.reports where run_id = $1', run); assert.ok(have < 13, `${have}`);
  for (let i = have; i < 13; i++) { const p = await val(`insert into public.processes (code, name) values ($1, $1) returning id`, `X${i}`); await db.q(`insert into public.reports (run_id, scope_type, process_id, reviewer_id, business_date) values ($1, 'process', $2, $3, $4::date)`, [run, p, P.pm, d]); await db.q('select app.publish_report(id) from public.reports where process_id = $1', [p]); await db.q('update public.processes set is_active = false where id = $1', [p]); }
  await past(() => db.q(`update public.reports set input_status = 'complete' where run_id = $1`, [run])); await db.q(`update public.reports set input_status = 'update_missing' where id = $1`, [(await reportOf(A.id, d)).id]);
  const failed = await val(`select id from public.reports where run_id = $1 and scope_type = 'process' limit 1`, run); await db.q(`update public.reports set produced = false, input_status = null, failure = 'Test failure' where id = $1`, [failed]);
  assert.equal(await val('select app.check_daily_run($1::date)', d), 'gaps');
  const c = await db.one('select * from public.report_checks where business_date = $1::date', [d]); assert.deepEqual([c.expected, c.published, c.complete], [13, 12, 11]);
  const s = await db.as('it').rpc('report_service'); assert.deepEqual(s.failed.map((x) => x.error), ['Test failure']); assert.ok(!JSON.stringify(s).includes('Lakeside'), 'the operator sees no business content'); assert.equal(await db.as('eng').rpc('report_service'), null);
});

test('RT22: a source that fails is named and does not become zero; the other parts stay', async () => {
  await db.q('alter function app.money_out(uuid, timestamptz, timestamptz) rename to money_out_hidden');
  try {
    const m = await val(`select app.money_report(null, now() - interval '1 day', now())`); assert.deepEqual(m.out, { unavailable: true, last_good: null }); assert.ok(Array.isArray(m.in) && Array.isArray(m.weeks.currencies)); assert.equal(m.cash.unavailable, true);
  } finally { await db.q('alter function app.money_out_hidden(uuid, timestamptz, timestamptz) rename to money_out'); }
  await db.q('alter function app.stock_report(uuid, timestamptz, timestamptz) rename to stock_report_hidden');
  try { const d = await day(-9); await generate(d); const r = await db.one(`select r.* from public.reports r where scope_type = 'project' and business_date = $1::date limit 1`, [d]); assert.ok(r.produced); assert.deepEqual((await content(r.id)).stock, { unavailable: true }); assert.ok(['unavailable', 'update_missing'].includes(r.input_status)); } finally { await db.q('alter function app.stock_report_hidden(uuid, timestamptz, timestamptz) rename to stock_report'); }
  const k10 = await db.as('samuel').rpc('get_figure', { p_metric: 'K10' }); assert.equal(k10.figure.state, 'unavailable'); assert.deepEqual(k10.figure.values, []);
});

test('RT09: a case that moves between processes leaves one and arrives in the other; the company total stays', async () => {
  const letters = await val(`select id from public.processes where code = 'LETTERS'`), leave = await val(`select id from public.processes where code = 'LEAVE'`);
  await db.q('update public.processes set owner_id = $1 where id in ($2, $3)', [P.pm, letters, leave]);
  const from = at(await day(-1), '18:00'), queue = (id) => val('select app.process_queue($1, $2, now())', id, from);
  const t = await deliverable({ project: null, process: letters, assigned: at(await day(-2), '10:00'), due: f.inDays(3) });
  const seen = await db.as('pm').rpc('get_task', { p_id: t.id }); assert.ok(seen.move_to.some((x) => x.value === leave)); assert.ok(!(await db.as('emp').rpc('get_task', { p_id: t.id }))?.move_to);
  const b = [await queue(letters), await queue(leave)]; const total = b[0].closing + b[1].closing;
  await refused('emp', 'case.transfer', { task_id: t.id, process_id: leave, reason: 'x' });
  const m = await db.as('pm').ok('case.transfer', { task_id: t.id, process_id: leave, reason: 'Belongs to leave' }); const c = [await queue(letters), await queue(leave)];
  assert.deepEqual([c[0].opening, c[0].outbound, c[0].closing, c[0].reconciled], [b[0].opening, 1, b[0].closing - 1, true]); assert.deepEqual([c[1].inbound, c[1].closing, c[1].reconciled], [1, b[1].closing + 1, true]); assert.equal(c[0].closing + c[1].closing, total);
  assert.equal(c[0].movements.find((x) => x.what === 'outbound').transfer_id, m.transfer_id); assert.equal(c[1].movements.find((x) => x.what === 'inbound').transfer_id, m.transfer_id);
});

test('RT10 and RT23: rates add their parts, and nothing eligible gives no rate', async () => {
  const rows = (n, d) => ({ num: n, den: d, unit: '%', state: 'counted' }); const t = await val(`select app.metric_total('rate', $1::jsonb)`, JSON.stringify([rows(1, 2), rows(9, 10)]));
  assert.deepEqual([Number(t[0].numerator), Number(t[0].denominator), Math.round(t[0].value * 100) / 100], [10, 12, 83.33]);
  const none = await db.as('burook').rpc('get_figure', { p_metric: 'K08', p_from: await day(-3), p_to: await day(0) }); assert.equal(none.figure.state, 'none'); assert.deepEqual(none.figure.rows, []); assert.ok(none.definition.guard);
  const mixed = await val(`select app.metric_total('sum', $1::jsonb)`, JSON.stringify([{ num: 5, unit: 'ETB', state: 'counted' }, { num: 3, unit: 'USD', state: 'counted' }])); assert.equal(mixed.length, 2, 'currencies stay apart');
  const all = await db.as('burook').rpc('figures', {}); assert.equal(all.figures.length, 18); assert.deepEqual(all.figures.filter((x) => x.state === 'unavailable').map((x) => x.id), ['K10'], JSON.stringify(all.figures.filter((x) => x.note)));
});

const mon = '2026-11-02', tue = '2026-11-03', fri = '2026-11-06';
const pack = (who, a, b) => val('select app.evidence_pack($1, $2::date, $3::date)', P[who], a, b);

test('RT15 and RT16: two overlapping holds across lunch are 3.5 hours; a review the next day does not touch the delivery', async () => {
  const t = await deliverable({ owner: 'emp', assigned: at(mon, '08:00'), due: at(mon, '16:00'), submitted: at(mon, '15:30'), review: 'accepted', decided: at(tue, '10:00') });
  const hold = (a, b) => val(`insert into public.task_blockers (task_id, reason_code, impact, follow_up_owner_id, next_check_at, state, raised_by, raised_at, resolved_by, resolved_at) values ($1, $2, 'Cannot continue', $3, $4, 'resolved', $5, $6, $3, $4) returning id`, t.id, 'other', P.pm, b, P.emp, a);
  const codes = await val(`select pg_get_constraintdef(oid) from pg_constraint where conrelid = 'public.task_blockers'::regclass and pg_get_constraintdef(oid) like '%reason_code%'`); assert.ok(codes);
  const h1 = await hold(at(mon, '09:00'), at(mon, '11:00')), h2 = await hold(at(mon, '10:30'), at(mon, '13:30'));
  let r = (await pack('emp', mon, mon)).rows[0]; assert.equal(Number(r.blocked_minutes), 0, 'an unchecked hold counts nothing'); assert.equal(r.holds_waiting, 2);
  await refused('emp', 'task.check_hold', { blocker_id: h1, outcome: 'confirm' }, 'forbidden');
  const may = async (who) => (await db.as(who).rpc('get_task', { p_id: t.id })).blockers.map((x) => x.can_check); assert.deepEqual([await may('emp'), await may('rev')], [[false, false], [true, true]]);
  for (const h of [h1, h2]) await db.as('rev').ok('task.check_hold', { blocker_id: h, outcome: 'confirm' });
  r = (await pack('emp', mon, mon)).rows[0]; assert.deepEqual([r.work_minutes, r.blocked_minutes, r.review_minutes].map(Number), [390, 210, 210]); assert.equal(r.class, 'on_time'); assert.equal(Date.parse(r.submitted_at), Date.parse(at(mon, '15:30')));
  // half an hour late stays late, whatever the holds were
  await deliverable({ owner: 'emp', assigned: at(tue, '08:00'), due: at(tue, '16:00'), submitted: at(tue, '16:30') }); const p = await pack('emp', tue, tue); assert.equal(p.rows.find((x) => !x.carried).class, 'late');
});

test('the due time of an approved extension counts, a later one does not, and each holder keeps their own interval', async () => {
  const wed = '2026-11-04'; const t = await deliverable({ owner: 'proc', firstOwner: 'stranger', assigned: at(mon, '08:00'), originalDue: at(tue, '16:00'), due: at(wed, '16:00'), submitted: at(wed, '09:00') });
  await past(async () => { await event({ at: at(tue, '09:00'), action: 'DEADLINE.APPROVE', id: t.id, ref: t.ref, details: { prior_due_at: at(tue, '16:00'), requested_due_at: at(wed, '16:00') } }); await event({ at: at(tue, '12:00'), action: 'W21', id: t.id, ref: t.ref, from: 'active', to: 'assigned', details: { from_owner: P.stranger, to_owner: P.proc } }); });
  const r = (await pack('proc', mon, fri)).rows.find((x) => x.ref === t.ref); assert.equal(r.class, 'on_time'); assert.equal(Date.parse(r.original_due_at), Date.parse(at(tue, '16:00'))); assert.equal(Date.parse(r.due_at), Date.parse(at(wed, '16:00'))); assert.equal(Date.parse(r.held_from), Date.parse(at(tue, '12:00'))); assert.equal(r.holders.length, 2);
  assert.equal((await pack('stranger', mon, fri)).rows.length, 0);
});

let R, disputed;
test('RT17 and RT18: twelve due, 8 of 10 provisional, 6 of 7 first reviews with two waiting', async () => {
  for (let i = 0; i < 8; i++) await deliverable({ assigned: at(mon, '08:00'), due: at(fri, '12:00'), submitted: at(fri, '10:00'), ...(i < 6 ? { review: 'accepted', decided: at(fri, '15:00') } : i === 6 ? { review: 'returned', decided: at(fri, '15:00') } : {}) });
  await deliverable({ assigned: at(mon, '08:00'), due: at(fri, '12:00'), submitted: at(fri, '14:00') }); await deliverable({ assigned: at(mon, '08:00'), due: at(fri, '12:00') });
  await deliverable({ assigned: at(mon, '08:00'), due: at(fri, '12:00'), state: 'cancelled', cancelled: at(tue, '09:00') }); disputed = await deliverable({ assigned: at(mon, '08:00'), due: at(fri, '12:00'), dispute: 'Two people were named' });
  const e = await pack('eng', mon, fri), t = e.totals; assert.equal(e.rows.length, 12);
  assert.deepEqual([t.due, t.excluded, t.unresolved, t.eligible, t.on_time, t.late, t.missing], [12, 1, 1, 10, 8, 1, 1]); assert.equal(Number(t.on_time_pct), 80); assert.equal(t.provisional, true);
  assert.deepEqual([t.submitted, t.reviewed, t.accepted_first, t.waiting_review], [9, 7, 6, 2]); assert.equal(Number(t.first_pass_pct), 85.71);
  assert.ok(!Object.keys(t).some((k) => /score|rank/.test(k)));
  // a rate for the company names nobody
  const k = await db.as('pm').rpc('get_figure', { p_metric: 'K16', p_from: mon, p_to: fri }); assert.ok(k.figure.rows.length >= 12); assert.ok(!JSON.stringify(k.figure.rows).includes('Dawit'));
  const s = await db.as('stranger').rpc('get_figure', { p_metric: 'K16', p_from: mon, p_to: fri }); assert.equal(s.figure.rows.length, 0); assert.ok(s.figure.hidden > 0, 'the reader is told that rows are hidden');
});

test('reviews: private to three people, no conclusion over an open dispute, silence is not consent', async () => {
  await refused('pm', 'review.prepare', { person_id: P.eng, period_from: mon, period_to: fri }, 'forbidden'); await refused('burook', 'review.prepare', { person_id: P.burook, period_from: mon, period_to: fri }, 'authority_conflict');
  await refused('burook', 'review.prepare', { person_id: P.eng, period_from: mon, period_to: await day(5) }, 'invalid_input', /over/);
  R = (await db.as('burook').ok('review.prepare', { person_id: P.eng, period_from: mon, period_to: fri })).review_id;
  assert.equal(await db.as('eng').rpc('get_review', { p_id: R }), null, 'nothing is visible before it is shared'); await db.as('burook').ok('review.share', { review_id: R });
  for (const who of ['samuel', 'pm', 'it', 'aud', 'rev']) assert.equal(await db.as(who).rpc('get_review', { p_id: R }), null, who);
  await db.as('eng').ok('review.open', { review_id: R }); let v = (await db.as('eng').rpc('get_review', { p_id: R })).review; assert.ok(v.opened_at && !v.received_at && !v.stance);
  await refused('burook', 'review.discuss', { review_id: R, discussion: 'x' }, 'policy_hold', /still has time/);
  await db.as('eng').ok('review.respond', { review_id: R, stance: 'partly', response: 'One item was not mine' });
  await refused('burook', 'review.discuss', { review_id: R, discussion: 'We met' }, 'missing_fields', /disagrees/); await db.as('burook').ok('review.discuss', { review_id: R, discussion: 'We met', disagreement: 'The employee did not own one item' });
  await refused('burook', 'review.finalize', { review_id: R, ...conclusion() }, 'policy_hold', /disputed/);
});
const conclusion = () => ({ achieved: 'Eight of ten on time', gaps: 'One late', dependencies: 'Drawings came late', support: 'Second survey set', next_objective: 'All shop drawings by 20 January', next_review_on: f.dayIn(60), commitments: [{ person_id: P.eng, what: 'Submit drawings', due_on: f.dayIn(20) }, { person_id: P.burook, what: 'Provide the survey set', due_on: f.dayIn(10) }] });

test('RT19: an independent person decides a challenge, the record is traceable and the measures are rebuilt', async () => {
  await refused('burook', 'review.challenge', { review_id: R, task_id: disputed.id, explanation: 'x' }, 'forbidden');
  const g = (await db.as('eng').ok('review.challenge', { review_id: R, task_id: disputed.id, explanation: 'Assigned to a colleague on site' })).challenge_id; const row = await db.one('select * from public.review_challenges where id = $1', [g]); assert.equal(row.reviewer_id, P.samuel, 'not the manager of the review');
  await refused('rev', 'review.decide_challenge', { challenge_id: g, outcome: 'upheld', effect: 'exclude', note: 'x' }, 'not_found'); await refused('burook', 'review.assign_reviewer', { challenge_id: g, reviewer_id: P.rev, reason: 'x' }, 'authority_conflict');
  const seen = await db.as('samuel').rpc('get_review_challenge', { p_id: g }); assert.equal(seen.record.ref, disputed.ref); assert.equal(seen.review_id, null); assert.equal(await db.as('samuel').rpc('get_review', { p_id: R }), null);
  await refused('burook', 'review.finalize', { review_id: R, ...conclusion() }, 'policy_hold');
  const e = await db.as('samuel').ok('review.decide_challenge', { challenge_id: g, outcome: 'upheld', effect: 'exclude', note: 'The site diary names the colleague', source_ref: 'Site diary 4 Nov' }); assert.equal(e.edition, 2);
  const v = await db.as('eng').rpc('get_review', { p_id: R }); assert.deepEqual([v.edition.content.totals.excluded, v.edition.content.totals.unresolved, v.edition.content.totals.provisional], [2, 0, false]); assert.equal(v.edition.content.rows.length, 12); assert.equal(v.editions[1].changes[0].ref, disputed.ref);
  await refused('burook', 'review.finalize', { review_id: R, ...conclusion(), commitments: [conclusion().commitments[0]] }, 'missing_fields', /one of management/);
  await db.as('burook').ok('review.finalize', { review_id: R, ...conclusion() }); assert.equal((await db.as('eng').rpc('get_review', { p_id: R })).conclusions.length, 1);
  await assert.rejects(db.q(`update public.review_conclusions set achieved = 'x'`));
});

test('RT21: exchanging the technical and financial decision makers passes no review on', async () => {
  const r = await db.as('burook').ok('routing.propose', { mode: 'company_pair', tec_holder_id: P.samuel, fin_holder_id: P.burook, reason: 'Swap', ends_at: f.inDays(1) }); await db.decideAll(r.request_id, 'samuel');
  assert.equal(await val(`select holder_id from app.resolve_authority('TEC', null, null, now())`), P.samuel); assert.equal(await db.as('samuel').rpc('get_review', { p_id: R }), null); assert.ok(await db.as('burook').rpc('get_review', { p_id: R }));
  const rv = await db.as('samuel').ok('routing.propose', { mode: 'revoke', target_change_id: r.routing_change_id, reason: 'End' }); await db.decideAll(rv.request_id, 'burook');
});

test('RT24: a corrected input after the conclusion flags the review for a person, and changes nothing by itself', async () => {
  await val('select app.review_watch()'); assert.equal(await val('select recheck_at from public.reviews where id = $1', R), null, 'nothing changed yet');
  // a first review that was simply still waiting is no correction
  const waiting = await db.one(`select s.* from public.task_submissions s join public.tasks t on t.id = s.task_id where t.owner_id = $1 and s.state = 'submitted' and s.submitted_at < $2 limit 1`, [P.eng, at(fri, '11:00')]); await past(() => db.q(`update public.task_submissions set state = 'accepted', decided_at = now(), decided_by = $2 where id = $1`, [waiting.id, P.rev]));
  await val('select app.review_watch()'); assert.equal(await val('select recheck_at from public.reviews where id = $1', R), null);
  await past(() => db.q(`update public.task_submissions set submitted_at = $2 where id = (select s.id from public.task_submissions s join public.tasks t on t.id = s.task_id where t.owner_id = $1 and s.submitted_at = $3 limit 1)`, [P.eng, at(fri, '11:00'), at(fri, '14:00')]));
  await val('select app.review_watch()'); await val('select app.review_watch()'); const v = await db.as('burook').rpc('get_review', { p_id: R }); assert.ok(v.review.recheck_at); assert.equal(v.review.state, 'finalized'); assert.equal(v.conclusions.length, 1); assert.equal(await inbox('burook', 'A finished review needs a second look'), 1);
  assert.equal((await db.as('eng').rpc('get_review', { p_id: R })).review.recheck_reason, null);
  await db.as('burook').ok('review.reopen', { review_id: R, reason: 'The late item was on time' }); const w = await db.as('burook').rpc('get_review', { p_id: R }); assert.equal(w.edition.content.totals.on_time, 9); assert.equal(w.conclusions.length, 1, 'the earlier conclusion stays'); assert.equal(w.editions.length, 3);
});

test('no independent manager: the dispute becomes a management case until somebody else is named', async () => {
  const t = await deliverable({ owner: 'aud', assigned: at(mon, '08:00'), due: at(fri, '12:00') }); await past(() => db.q('update public.tasks set assigner_id = $2, reviewer_id = $3 where id = $1', [t.id, P.samuel, P.burook]));
  const v = (await db.as('samuel').ok('review.prepare', { person_id: P.aud, period_from: mon, period_to: fri })).review_id; await db.as('samuel').ok('review.share', { review_id: v }); const g = (await db.as('aud').ok('review.challenge', { review_id: v, task_id: t.id, explanation: 'Never agreed' })).challenge_id;
  assert.equal(await val('select reviewer_id from public.review_challenges where id = $1', g), null); assert.equal(await val(`select count(*)::int from public.exceptions where kind = 'review_dispute' and state = 'open'`), 1);
  const seen = await db.as('burook').rpc('get_review_challenge', { p_id: g }); assert.equal(seen.can.assign, true); assert.equal(seen.challenge.explanation, undefined, 'only what is needed to name somebody');
  await db.as('burook').ok('review.assign_reviewer', { challenge_id: g, reviewer_id: P.rev, reason: 'Independent' }); await db.as('rev').ok('review.decide_challenge', { challenge_id: g, outcome: 'declined', note: 'The email shows the agreement' }); assert.equal(await val('select count(*)::int from public.review_editions where review_id = $1', v), 1);
});

test('R10: another person decides a disputed fact; the original keeps its figure and the new edition names both', async () => {
  const d = await day(-1), r = await reportOf(A.id, d); const p = { report_id: r.id, edition: r.current_edition, fact: 'Positions accepted', published_value: '36', corrected_value: '35', reason: 'Position 17 was counted twice' };
  await refused('stranger', 'report.dispute', p, 'not_found'); await refused('eng', 'report.dispute', { ...p, edition: 1 }, 'stale_version'); const k = (await db.as('eng').ok('report.dispute', p)).correction_id;
  await refused('eng', 'report.dispute_decide', { correction_id: k, outcome: 'accept', note: 'x', source_ref: 'x' }, 'forbidden'); await refused('pm', 'report.dispute_decide', { correction_id: k, outcome: 'accept', note: 'x' }, 'missing_fields', /record/);
  const done = await db.as('pm').ok('report.dispute_decide', { correction_id: k, outcome: 'accept', note: 'Checked', source_ref: 'Inspection LC-I-1' }); assert.equal(done.edition, r.current_edition + 1);
  const e = await db.one('select * from public.report_editions where report_id = $1 and edition = $2', [r.id, done.edition]); assert.deepEqual([e.changed_fields[0].was, e.changed_fields[0].now], ['36', '35']); assert.equal(e.content.corrections.length, 1);
  const own = (await db.as('pm').ok('report.dispute', { ...p, edition: done.edition })).correction_id; const o = await db.one('select * from public.report_corrections where id = $1', [own]); assert.notEqual(o.reviewer_id, P.pm); assert.ok([P.burook, P.samuel].includes(o.reviewer_id));
  await db.as(o.reviewer_id === P.burook ? 'burook' : 'samuel').ok('report.dispute_decide', { correction_id: own, outcome: 'decline', note: 'No proof' }); assert.equal((await reportOf(A.id, d)).current_edition, done.edition); assert.equal((await db.as('pm').rpc('report_corrections_page')).disputes.length, 2);
});

test('a downloaded table cannot run as a formula in a spreadsheet', () => {
  const csv = toCsv({ Subject: '=1+1' }, [{ ref: '@SUM(A1)', title: 'Basin, "north"', num: -5, note: ' -2+3', at: '2026-12-17T15:00:00+00:00', id: 'x', project_id: 'y' }]).slice(1).split('\r\n');
  assert.deepEqual(csv.slice(0, 4), ["Subject,'=1+1", '', 'ref,title,value,note,time', "'@SUM(A1),\"Basin, \"\"north\"\"\",-5,' -2+3,2026-12-17 18:00"]);
});

test('RT20 and exports: access ends at once, and a download is recorded, short-lived and checked again', async () => {
  const d = await day(-1), r = await reportOf(A.id, d); await refused('eng', 'report.export', { kind: 'report', id: r.id }, 'forbidden');
  const g = await db.as('burook').ok('access.grant', { person_id: P.eng, access_class: 'EXPORT', purpose: 'Client meeting' }); const x = (await db.as('eng').ok('report.export', { kind: 'report', id: r.id })).export_id;
  const file = await db.as('eng').rpc('get_export', { p_id: x }); assert.equal(file.head['Accepted progress %'], '61.00'); assert.equal(file.rows.length, 3); assert.equal(await db.as('pm').rpc('get_export', { p_id: x }), null, 'only the person who asked');
  await db.as('burook').ok('access.revoke', { grant_id: g.grant_id }); assert.equal(await db.as('eng').rpc('get_export', { p_id: x }), null); assert.equal(await val(`select count(*)::int from public.events where action = 'REPORT.EXPORT'`), 1);
  const mine = (await db.as('eng').ok('report.export', { kind: 'evidence', id: R })).export_id; assert.ok((await db.as('eng').rpc('get_export', { p_id: mine })).rows.length); await refused('burook', 'report.export', { kind: 'evidence', id: R }, 'forbidden');
  await db.q(`update public.report_exports set expires_at = now() - interval '1 minute'`); assert.equal(await db.as('eng').rpc('get_export', { p_id: mine }), null);
  // a person who leaves reads nothing more, also not an alert that was already sent
  await db.as('burook').ok('person.set_status', { person_id: P.proc, status: 'suspended', reason: 'Left' }); await assert.rejects(db.as('proc').rpc('reports_home', {}));
});

test('the check publishes figures and papers once, each reader gets their own part, and nobody writes directly', async () => {
  const w = await tick(); assert.equal(w.error, undefined, JSON.stringify(w)); const c = await check(); assert.equal(c.error, undefined, JSON.stringify(c)); const d = await day(-1);
  const n = await db.q(`select family, count(*)::int n from public.report_papers where business_date = $1::date and family in ('R04', 'R06', 'R07') group by 1 order by 1`, [d]); assert.deepEqual(n, [{ family: 'R04', n: 1 }, { family: 'R06', n: 1 }, { family: 'R07', n: 1 }]);
  assert.equal(await val(`select count(distinct metric)::int from public.metric_observations where business_date = $1::date`, d), 18); const again = await check(); assert.equal(again.error, undefined);
  assert.equal(await val(`select count(*)::int from public.report_papers where family = 'R04' and business_date = $1::date`, d), 1);
  const paper = (fam) => val(`select id from public.report_papers where family = $1 and business_date = $2::date`, fam, d); const [r4, r6] = [await paper('R04'), await paper('R06')];
  const brief = await db.as('burook').rpc('get_paper', { p_id: r4 }); assert.ok(brief.content.rows.length); assert.ok(brief.content.rows.every((x) => x.holder && x.action), JSON.stringify(brief.content.rows.find((x) => !x.holder)));
  assert.equal(await db.as('eng').rpc('get_paper', { p_id: r4 }), null); assert.equal(await db.as('eng').rpc('get_paper', { p_id: r6 }), null); assert.ok(await db.as('samuel').rpc('get_paper', { p_id: r6 }));
  const orig = await db.as('burook').rpc('figures', { p_from: d, p_to: d, p_basis: 'original' }), late = await db.as('burook').rpc('figures', { p_from: d, p_to: d, p_basis: 'latest' }); const k2 = (x) => x.figures.find((y) => y.id === 'K02').values[0]; assert.ok(Number(k2(late).numerator) > 0 && Number(k2(late).numerator) >= Number(k2(orig).numerator));
  const month = await val(`select app.month_report(null, now() - interval '20 days', now())`); assert.equal(month.projects.length, 2); assert.ok(month.days.absent.length > 0); assert.ok(!('average' in month));
  for (const who of ['burook', 'eng', 'it', 'aud', 'stranger']) { await db.as(who).rpc('my_work'); await db.as(who).rpc('my_results', {}); await db.as(who).rpc('report_corrections_page'); await db.as(who).rpc('figures', {}); }
  await refused('eng', 'process.report_mode', { process_id: await val(`select id from public.processes where code = 'LEAVE'`), report_mode: 'cases' }, 'forbidden');
  await assert.rejects(db.as('burook').q('select * from public.reviews'), /permission denied/); await assert.rejects(db.as('burook').q('select public.worker_check()'), /permission denied/);
});
