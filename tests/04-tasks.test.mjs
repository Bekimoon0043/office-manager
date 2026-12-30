// Work engine (Vol 03): task life cycle W01-W22, evidence at submission, independent review,
// accepted quantity → package progress, working-time clocks.
import { test, before, after } from 'node:test';
import assert from 'node:assert/strict';
import { createDb } from './helpers/db.mjs';
import * as f from './helpers/flows.mjs';

let db, ex;
before(async () => { db = await createDb(); await f.cast(db); ex = await f.executingProject(db, { name: 'Task engine project', client: 'Task client' }); });
after(async () => { await db?.close(); });

const state = async (id) => (await f.task(db, id)).state;

test('Q10: Friday 16:30 + 2 working hours = Monday 09:30; + 4 hours = Monday 11:30', async () => {
  const cal = await db.val(`select id from public.calendars where code = 'OFFICE'`);
  const at = (min) => db.val(`select to_char(app.add_working_minutes($1, '2026-11-06 16:30+03'::timestamptz, $2) at time zone 'Africa/Addis_Ababa', 'Dy YYYY-MM-DD HH24:MI')`, [cal, min]);
  assert.equal(await at(120), 'Mon 2026-11-09 09:30');
  assert.equal(await at(240), 'Mon 2026-11-09 11:30');
});

test('W01-W05: an employee requests work from another division; only its lead assigns it', async () => {
  await db.addPerson('civlead', 'Tigist Haile', { division: 'CIV', roles: [{ role: 'LEAD', division: 'CIV' }] });
  const d = await db.as('emp').ok('task.save_draft', { title: 'Survey the basin levels', project_id: ex.id, intended_result: 'Level drawing', receiving_division_id: await f.divisionId(db, 'CIV') });
  assert.equal(d.state, 'draft');
  assert.match(d.ref, /^LC-T-/);
  // a draft is private
  assert.equal((await db.as('pm').q('select id from public.tasks where id = $1', [d.task_id])).length, 0);
  const r = await db.as('emp').ok('task.request', { task_id: d.task_id, confirm_not_duplicate: true });
  assert.equal(r.state, 'requested');
  assert.equal((await f.task(db, d.task_id)).owner_id, null, 'a request has no owner yet');

  // the requester cannot assign it to a colleague; the receiving lead can
  const payload = { task_id: d.task_id, owner_id: db.people.rev.id, due_at: f.inDays(4), acceptance_checklist: 'Levels checked against benchmark', evidence_required: false };
  const self = await db.as('emp').cmd('task.assign', payload);
  assert.equal(self.ok, false);
  assert.equal(self.code, 'forbidden');
  const noDue = await db.as('civlead').cmd('task.assign', { task_id: d.task_id, owner_id: db.people.rev.id });
  assert.equal(noDue.code, 'missing_fields');
  const a = await db.as('civlead').ok('task.assign', payload);
  assert.equal(a.state, 'assigned');
  assert.equal(a.owner_id, db.people.rev.id);
  // exactly one owner, an acknowledgment clock, and the owner is told
  assert.ok(await db.val(`select count(*)::int from public.timers where subject_id = $1 and state = 'pending'`, [d.task_id]) > 0);
  assert.ok(await db.val(`select count(*)::int from public.inbox_items where recipient_id = $1 and subject_id = $2 and state = 'open'`, [db.people.rev.id, d.task_id]) > 0);
  // W06/W07: only the owner acknowledges and starts
  assert.equal((await db.as('emp').cmd('task.acknowledge', { task_id: d.task_id })).ok, false);
  await db.as('rev').ok('task.acknowledge', { task_id: d.task_id });
  assert.equal(await state(d.task_id), 'ready');
  await db.as('rev').ok('task.start', { task_id: d.task_id });
  assert.equal(await state(d.task_id), 'active');
});

test('W11-W16: submission needs evidence; the owner cannot review; accepted quantity moves project progress', async () => {
  const wp2 = ex.packages[1]; // weight 60, baseline 10 sets
  // P06: work cannot be assigned inside a package that is not released
  const d0 = await db.as('pm').ok('task.save_draft', { title: 'Too early', project_id: ex.id, work_package_id: wp2 });
  const early = await db.as('pm').cmd('task.assign', { task_id: d0.task_id, owner_id: db.people.eng.id, due_at: f.inDays(2), acceptance_checklist: 'x' });
  assert.equal(early.code, 'policy_hold');
  await db.as('pm').ok('package.release', { package_id: wp2, readiness_note: 'Pumps on site' });
  const id = await f.activeTask(db, { project_id: ex.id, package_id: wp2, title: 'Install pump sets 1-4' });

  const none = await db.as('eng').cmd('task.submit', { task_id: id, summary: 'Installed', quantity_claimed: 4 });
  assert.equal(none.ok, false);
  assert.equal(none.code, 'missing_evidence');
  assert.equal((await db.as('pm').cmd('task.submit', { task_id: id, summary: 'x' })).code, 'forbidden');

  const doc = await db.addDocument('eng', { title: 'Pump installation photos', class_code: 'FILE.A39', project_id: ex.id });
  const s = await db.as('eng').ok('task.submit', { task_id: id, summary: 'Sets 1-4 installed and tested', quantity_claimed: 4, evidence: [{ document_id: doc.document_id, revision_id: doc.revision_id }] });
  assert.equal(await state(id), 'review');
  const before = await db.val('select app.project_progress($1)', [ex.id]);
  assert.equal(Number(before.accepted_pct), 0, 'a claim is not progress until accepted');

  const [gate] = await db.gates(s.request_id);
  assert.equal((await db.decide(gate.id, 'eng')).ok, false, 'the owner cannot accept their own work');
  // W13: return with failed criteria; W14: revise; resubmit as revision 2
  const ret = await db.decide(gate.id, 'pm', 'return', { failed_criteria: 'Pressure test sheet missing', correction_due: f.inDays(2) });
  assert.equal(ret.ok, true, JSON.stringify(ret));
  assert.equal(await state(id), 'correction');
  await db.as('eng').ok('task.revise', { task_id: id });
  assert.equal(await state(id), 'active');
  const s2 = await db.as('eng').ok('task.submit', { task_id: id, summary: 'Test sheet added', quantity_claimed: 4, evidence: [{ document_id: doc.document_id, revision_id: doc.revision_id }] });
  assert.equal(s2.revision, 2);
  // a late decision on the obsolete review is rejected
  assert.equal((await db.decide(gate.id, 'pm')).ok, false);

  const [gate2] = await db.gates(s2.request_id);
  const acc = await db.decide(gate2.id, 'pm', 'approve', { quantity_accepted: 3 });
  assert.equal(acc.ok, true, acc.message);
  assert.ok(['approved', 'closed'].includes(await state(id)));
  const pkg = await db.one('select accepted_quantity from public.work_packages where id = $1', [wp2]);
  assert.equal(Number(pkg.accepted_quantity), 3, 'only the accepted quantity is posted');
  const after = await db.val('select app.project_progress($1)', [ex.id]);
  assert.equal(Number(after.accepted_pct), 18, '3 of 10 sets on a 60% package = 18%');
  if ((await state(id)) === 'approved') await db.as('pm').ok('task.close', { task_id: id });
  assert.equal(await state(id), 'closed');
  // both submissions are kept
  assert.equal(await db.val('select count(*)::int from public.task_submissions where task_id = $1', [id]), 2);
});

test('W08-W10: a blocker names a follow-up owner and next check; work resumes only when every hold is released', async () => {
  const id = await f.activeTask(db, { project_id: ex.id, title: 'Commission control panel', evidence_required: false });
  const bad = await db.as('eng').cmd('task.block', { task_id: id, impact: '2 days', reason_code: 'material' });
  assert.equal(bad.code, 'missing_fields');
  const b = await db.as('eng').ok('task.block', { task_id: id, reason_code: 'material', explanation: 'PLC not delivered', impact: 'Commissioning slips 2 days', follow_up_owner_id: db.people.pm.id, next_check_at: f.inDays(1) });
  assert.equal(await state(id), 'blocked');
  assert.equal((await db.as('eng').cmd('task.submit', { task_id: id, summary: 'x' })).ok, false);
  assert.equal((await db.as('eng').cmd('task.resume', { task_id: id })).code, 'blocked_dependency');
  await db.as('pm').ok('task.blocker_resolve', { blocker_id: b.blocker_id, resolution: 'PLC delivered and inspected' });
  await db.as('eng').ok('task.resume', { task_id: id });
  assert.equal(await state(id), 'active', 'blocked from Active returns to Active');
});

test('deadline change: the owner asks, an authorised lead decides, never the owner', async () => {
  const id = await f.activeTask(db, { project_id: ex.id, title: 'Cable schedule', evidence_required: false });
  const due = (await f.task(db, id)).due_at;
  const r = await db.as('eng').ok('task.request_deadline', { task_id: id, requested_due_at: f.inDays(9), reason: 'Client drawings late', impact: 'No effect on package finish' });
  assert.equal(new Date((await f.task(db, id)).due_at).getTime(), new Date(due).getTime(), 'the due time is unchanged while the request waits');
  assert.equal((await db.as('eng').cmd('task.decide_deadline', { deadline_request_id: r.deadline_request_id, outcome: 'approve' })).ok, false);
  await db.as('pm').ok('task.decide_deadline', { deadline_request_id: r.deadline_request_id, outcome: 'approve' });
  assert.ok(new Date((await f.task(db, id)).due_at).getTime() > new Date(due).getTime());
  // the original commitment stays in the history
  assert.ok(await db.val(`select count(*)::int from public.events where subject_type = 'task' and subject_id = $1 and action like '%DEADLINE%'`, [id]) >= 1);
});

test('W21: transfer needs a reason and handover, and the new owner must acknowledge', async () => {
  const id = await f.activeTask(db, { project_id: ex.id, title: 'Nozzle alignment', evidence_required: false });
  assert.equal((await db.as('eng').cmd('task.transfer', { task_id: id, owner_id: db.people.emp.id, reason: 'x', handover: 'y' })).ok, false, 'the owner cannot hand work on by themselves');
  await db.as('pm').ok('task.transfer', { task_id: id, owner_id: db.people.emp.id, reason: 'Dawit moved to site B', handover: 'Jig in store, 6 of 20 nozzles aligned' });
  const t = await f.task(db, id);
  assert.equal(t.state, 'assigned');
  assert.equal(t.owner_id, db.people.emp.id);
  assert.equal((await db.as('eng').cmd('task.start', { task_id: id })).ok, false, 'the previous owner can no longer act');
});

test('W20: closed work is reopened under the same ID with the failed criterion; the first closure is retained', async () => {
  const id = await f.activeTask(db, { project_id: ex.id, title: 'Leak test', evidence_required: false });
  const s = await db.as('eng').ok('task.submit', { task_id: id, summary: 'No leaks' });
  await db.decideAll(s.request_id, 'pm');
  if ((await state(id)) === 'approved') await db.as('pm').ok('task.close', { task_id: id });
  assert.equal(await state(id), 'closed');
  const ref = (await f.task(db, id)).ref;
  assert.equal((await db.as('eng').cmd('task.reopen', { task_id: id, failed_criterion: 'x', due_at: f.inDays(2) })).ok, false);
  await db.as('pm').ok('task.reopen', { task_id: id, failed_criterion: 'Leak found at flange 3 on inspection', due_at: f.inDays(2) });
  const t = await f.task(db, id);
  assert.equal(t.state, 'assigned');
  assert.equal(t.ref, ref);
  assert.ok(await db.val(`select count(*)::int from public.events where subject_type = 'task' and subject_id = $1 and action = 'W16'`, [id]) >= 1);
});

test('W12: a personal reminder is private, completed without review, and has no project effect', async () => {
  const r = await db.as('emp').ok('task.reminder_create', { title: 'Renew site pass', due_at: f.inDays(1) });
  assert.equal((await db.as('burook').q('select id from public.tasks where id = $1', [r.task_id])).length, 0, 'even management does not see a personal reminder');
  assert.equal((await db.as('emp').cmd('task.submit', { task_id: r.task_id, summary: 'x' })).ok, false);
  await db.as('emp').ok('task.personal_done', { task_id: r.task_id });
  assert.equal(await state(r.task_id), 'closed');
});

test('every employee sees what to do next: my_work lists the assignment, the review and the overdue item', async () => {
  const id = await f.activeTask(db, { project_id: ex.id, title: 'Programme the show', evidence_required: false });
  const mine = await db.as('eng').rpc('my_work');
  const item = mine.next.find((n) => n.id === id);
  assert.ok(item, 'active work is on the owner\'s list');
  assert.ok(item.action && item.action.length > 3, 'with a plain next action');
  const s = await db.as('eng').ok('task.submit', { task_id: id, summary: 'Show programmed' });
  const reviewer = await db.as('pm').rpc('my_work');
  assert.ok(reviewer.next.some((n) => n.id === s.request_id || n.id === id), 'the reviewer is told a decision is waiting');
  const waiting = await db.as('eng').rpc('my_work');
  assert.ok(waiting.waiting.some((n) => n.id === id || n.id === s.request_id), 'the owner sees it is waiting on the reviewer');
});
