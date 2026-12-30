// Daily reports (Vol 12), the form catalogue (Vol 18) and command safety (Vol 03 idempotency).
import { test, before, after } from 'node:test';
import assert from 'node:assert/strict';
import { randomUUID } from 'node:crypto';
import { createDb } from './helpers/db.mjs';
import * as f from './helpers/flows.mjs';

let db, ex;
before(async () => { db = await createDb(); await f.cast(db); ex = await f.executingProject(db, { name: 'Reporting project', client: 'Report client' }); });
after(async () => { await db?.close(); });

const day = (n) => db.val(`select (app.business_date() + $1::int)::text`, [n]);

test('daily log: a project member reports work and quantities; the project owner reviews it', async () => {
  const today = await day(0);
  const out = await db.addPerson('visitor', 'Liya Bekele', { division: 'FIN' });
  assert.ok(out);
  const refused = await db.as('visitor').cmd('log.submit', { project_id: ex.id, report_date: today, work_done: 'x' });
  assert.equal(refused.ok, false);
  const future = await db.as('eng').cmd('log.submit', { project_id: ex.id, report_date: await day(1), work_done: 'x' });
  assert.equal(future.code, 'invalid_input');
  const l = await db.as('eng').ok('log.submit', {
    project_id: ex.id, report_date: today, work_done: 'Poured basin slab bay 1', issues: 'Pump truck 1 h late', next_day_plan: 'Bay 2 formwork',
    workforce: 8, quantities: [{ package_id: ex.packages[0], quantity: 12 }],
  });
  assert.match(l.ref, /^LC-LOG-/);
  assert.equal(l.late, false);
  assert.equal((await db.as('eng').cmd('log.review', { log_id: l.log_id, outcome: 'accept' })).ok, false, 'never your own log');
  await db.as('pm').ok('log.review', { log_id: l.log_id, outcome: 'accept' });
  // a reported quantity is a claim: accepted progress moves only through an accepted task result
  assert.equal(Number((await db.val('select app.project_progress($1)', [ex.id])).accepted_pct), 0);
});

test('T15: a missing site log shows in the daily report; a late log adds a dated amendment and keeps the original', async () => {
  const yesterday = await day(-1);
  // the job already existed yesterday, and yesterday was a working day whatever day the test runs on
  await db.q(`update public.projects set intake_at = now() - interval '5 days' where id = $1`, [ex.id]);
  await db.q(`update public.calendars set week = (select jsonb_object_agg(d, week -> '1') from generate_series(1, 7) d)`);
  const run = await db.val('select app.generate_daily_reports($1::date)', [yesterday]);
  assert.ok(run.produced >= 1);
  assert.equal(run.produced, run.expected);
  const again = await db.val('select app.generate_daily_reports($1::date)', [yesterday]);
  assert.equal(again.skipped, true, 'a retry produces no second report');
  const rep = await db.one(`select * from public.reports where project_id = $1 and business_date = $2::date`, [ex.id, yesterday]);
  assert.equal(rep.input_status, 'update_missing');
  assert.equal(rep.current_edition, 1);
  const first = await db.one('select * from public.report_editions where report_id = $1 and edition = 1', [rep.id]);
  assert.ok(await db.val(`select count(*)::int from public.inbox_items where recipient_id = $1 and subject_id = $2`, [db.people.pm.id, rep.id]) >= 1, 'the project owner is alerted');

  const late = await db.as('eng').ok('log.submit', { project_id: ex.id, report_date: yesterday, work_done: 'Formwork bay 1 (entered next morning)' });
  assert.equal(late.late, true);
  assert.equal(late.amended_edition, 2);
  const after1 = await db.one('select * from public.report_editions where report_id = $1 and edition = 1', [rep.id]);
  assert.deepEqual(after1.content, first.content, 'the original edition is unchanged');
  assert.equal(after1.input_status, 'update_missing');
  const second = await db.one('select * from public.report_editions where report_id = $1 and edition = 2', [rep.id]);
  assert.equal(second.kind, 'amendment');
  assert.ok(second.amendment_reason?.includes(late.ref));
  await assert.rejects(db.q(`update public.report_editions set content = '{}'::jsonb where report_id = $1 and edition = 1`, [rep.id]), 'editions are immutable');

  // the reader gets the latest edition and can still open the first
  const view = await db.as('pm').rpc('get_report', { p_id: rep.id, p_edition: null });
  assert.equal(view.edition.edition, 2);
  const orig = await db.as('pm').rpc('get_report', { p_id: rep.id, p_edition: 1 });
  assert.equal(orig.edition.edition, 1);
  assert.equal(await db.as('visitor').rpc('get_report', { p_id: rep.id, p_edition: null }), null);
});

test('scheduler: the worker tick is idempotent, callable only by the service role, and records each run', async () => {
  await assert.rejects(db.as('burook').q('select public.worker_tick()'));
  const t1 = await db.service().q('select public.worker_tick() as r');
  assert.ok(t1[0].r);
  await db.service().q('select public.worker_tick() as r');
  assert.ok(await db.val(`select count(*)::int from public.job_runs where job = 'tick'`) >= 2);
  assert.equal(await db.val(`select count(*)::int from public.report_runs where business_date = app.business_date() - 1`), 1);
});

test('overdue acknowledgment: the clock reminds the owner, then alerts the assigning lead (no automatic acceptance)', async () => {
  const d = await db.as('pm').ok('task.save_draft', { title: 'Unacknowledged work', project_id: ex.id, kind: 'controlled' });
  await db.as('pm').ok('task.assign', { task_id: d.task_id, owner_id: db.people.eng.id, due_at: f.inDays(6), acceptance_checklist: 'Done', evidence_required: false });
  const timers = await db.q(`select * from public.timers where subject_id = $1 and state = 'pending' order by fire_at`, [d.task_id]);
  assert.ok(timers.length >= 2, 'reminder and escalation are scheduled');
  await db.q(`update public.timers set fire_at = now() - interval '1 minute' where subject_id = $1 and state = 'pending'`, [d.task_id]);
  await db.service().q('select public.worker_tick()');
  assert.equal((await f.task(db, d.task_id)).state, 'assigned', 'still waiting for a real acknowledgment');
  assert.ok(await db.val(`select count(*)::int from public.inbox_items where recipient_id = $1 and subject_id = $2 and kind = 'escalation'`, [db.people.pm.id, d.task_id]) >= 1, 'the assigning lead is alerted');
  // acknowledging stops the clock
  await db.as('eng').ok('task.acknowledge', { task_id: d.task_id });
  assert.equal(await db.val(`select count(*)::int from public.timers where subject_id = $1 and state = 'pending' and clock = 'acknowledgment'`, [d.task_id]), 0);
});

function sample(field) {
  switch (field.type) {
    case 'choice': return field.choices?.[0] ?? 'Yes';
    case 'currency': return 'ETB';
    case 'date': return '2026-12-20';
    case 'timestamp': return '2026-12-20T09:00:00+03:00';
    case 'amount': case 'nonnegative': case 'positive': case 'percent': case 'signed_amount': return 10;
    case 'integer': case 'positive_integer': return 2;
    default: return `Sample ${field.label}`;
  }
}

test('form catalogue: a generic form validates its fields, routes to the catalogued reviewers and lands in its register', async () => {
  const defs = await db.q(`select * from public.form_definitions where entry_mode = 'generic' order by id`);
  assert.equal(defs.length, 26);
  const d = defs.find((x) => x.id === 'B03');
  assert.ok(d, 'B03 subcontractor offer is a generic form');
  const data = Object.fromEntries(d.fields.map((fl) => [fl.key, sample(fl)]));

  const missing = await db.as('pm').cmd('form.save', { form_id: 'B03', project_id: ex.id, data: {} });
  // drafts may be incomplete, but submission may not
  if (missing.ok) {
    const sub = await db.as('pm').cmd('form.submit', { record_id: missing.record_id });
    assert.equal(sub.code, 'missing_fields');
    await db.as('pm').ok('form.void', { record_id: missing.record_id, reason: 'Started by mistake' });
  }
  const bad = await db.as('pm').cmd('form.save', { form_id: 'B03', project_id: ex.id, data: { ...data, [d.fields.find((x) => x.type === 'currency').key]: 'birr' } });
  assert.equal(bad.code, 'invalid_input');
  assert.equal((await db.as('emp').cmd('form.save', { form_id: 'B03', project_id: ex.id, data })).ok, false, 'only the catalogued initiator starts this form');

  const rec = await db.as('pm').ok('form.save', { form_id: 'B03', project_id: ex.id, data });
  assert.match(rec.ref, /^LC-F-B03-/);
  const sub = await db.as('pm').ok('form.submit', { record_id: rec.record_id });
  const gates = await db.gates(sub.request_id);
  assert.deepEqual(gates.map((g) => g.requirement).sort(), ['FIN', 'TEC'], 'the catalogue review "TEC + FIN" becomes two gates');
  await db.decideAll(sub.request_id, 'burook', 'samuel');
  const done = await db.one('select * from public.form_records where id = $1', [rec.record_id]);
  assert.equal(done.state, 'approved');
  const edit = await db.as('pm').cmd('form.save', { record_id: rec.record_id, form_id: 'B03', project_id: ex.id, data });
  assert.equal(edit.ok, false, 'an approved record is not edited');
  const view = await db.as('pm').rpc('get_form_record', { p_id: rec.record_id });
  assert.equal(view.record.ref, rec.ref);

  // forms that have their own screen or are produced by the platform cannot be typed in by hand
  assert.equal((await db.as('pm').cmd('form.save', { form_id: 'P01', data: {} })).code, 'invalid_input');
  const system = defs.length && (await db.one(`select id from public.form_definitions where entry_mode = 'system' limit 1`)).id;
  assert.equal((await db.as('burook').cmd('form.save', { form_id: system, data: {} })).code, 'forbidden');
  // no form of the catalogue is switched off any more, but the switch still works
  await db.q(`update public.form_definitions set entry_mode = 'disabled', native_path = null where id = 'X14'`);
  const off = (await db.one(`select id from public.form_definitions where entry_mode = 'disabled' limit 1`)).id;
  assert.equal((await db.as('burook').cmd('form.save', { form_id: off, data: {} })).code, 'policy_hold');
});

test('every generic form in the catalogue can be saved as a draft by management with sample values', async () => {
  const defs = await db.q(`select * from public.form_definitions where entry_mode = 'generic' order by id`);
  const failures = [];
  for (const d of defs) {
    const data = Object.fromEntries(d.fields.map((fl) => [fl.key, sample(fl)]));
    const r = await db.as('burook').cmd('form.save', { form_id: d.id, project_id: ex.id, data });
    if (!r.ok && r.code !== 'forbidden') failures.push(`${d.id}: ${r.code} ${r.message}`);
  }
  assert.deepEqual(failures, []);
});

test('commands are idempotent: a retried command returns the first result and does nothing twice', async () => {
  const id = randomUUID();
  const a = db.as('emp');
  const first = await a.cmd('task.reminder_create', { title: 'Call the supplier' }, id);
  const second = await a.cmd('task.reminder_create', { title: 'Call the supplier' }, id);
  assert.equal(first.ok, true);
  assert.equal(second.replayed, true);
  assert.equal(second.task_id, first.task_id);
  assert.equal(await db.val(`select count(*)::int from public.tasks where title = 'Call the supplier'`), 1);
  // the same key with a different request is refused, and another person cannot read the stored result
  const clash = await a.cmd('task.reminder_create', { title: 'Something else' }, id);
  assert.equal(clash.code, 'idempotency_conflict');
  const other = await db.as('eng').cmd('task.reminder_create', { title: 'Call the supplier' }, id);
  assert.notEqual(other.task_id, first.task_id);
});

test('stale screens are refused: a decision on an old revision and an edit on an old version do not apply', async () => {
  const p = await f.proposePotential(db, { name: 'Stale case', client: 'Stale client' });
  const r = await db.as('emp').ok('project.request_pursuit', { project_id: p.id, pm_id: db.people.pm.id, bid_deadline: f.inDays(9), effort_limit: '5 h', deliverables: 'Offer' });
  const [gate] = await db.gates(r.request_id);
  const stale = await db.as('burook').cmd('approval.decide', { gate_id: gate.id, expected_revision: 999, outcome: 'approve' });
  assert.equal(stale.code, 'stale_version');
  const d = await db.as('emp').ok('project.save_draft', { name: 'Version case', entry_route: 'potential' });
  await db.as('emp').ok('project.save_draft', { project_id: d.project_id, expected_version: d.version, name: 'Version case 2', entry_route: 'potential' });
  const old = await db.as('emp').cmd('project.save_draft', { project_id: d.project_id, expected_version: d.version, name: 'Version case 3', entry_route: 'potential' });
  assert.equal(old.code, 'stale_version');
});

test('refusals, returns and reversals leave a full audit trail that management can read', async () => {
  const trail = await db.as('burook').rpc('audit_trail', { p_limit: 50, p_before: null, p_action: null });
  const rows = trail.events;
  assert.ok(rows.length > 10);
  assert.ok(rows.every((e) => e.actor && e.action && e.at), 'every event names who acted, what and when');
  assert.ok(trail.refusals.length >= 1, 'refused attempts are kept too');
  // history cannot be rewritten, even by the database owner
  await assert.rejects(db.q('update public.events set reason = \'edited\' where seq = (select min(seq) from public.events)'));
  await assert.rejects(db.q('delete from public.refusal_log'));
});
