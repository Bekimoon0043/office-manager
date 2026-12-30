// Authority model (Vol 02): resolved TEC/FIN routing, reversal with both managers, independent
// decisions, scoped roles. Test IDs refer to the Vol 02 acceptance list.
import { test, before, after } from 'node:test';
import assert from 'node:assert/strict';
import { createDb } from './helpers/db.mjs';
import * as f from './helpers/flows.mjs';

let db;
before(async () => { db = await createDb(); await f.cast(db); });
after(async () => { await db?.close(); });

const pendingGate = async (requestId, requirement) =>
  db.one(`select * from public.approval_gates where request_id = $1 and requirement = $2 and state in ('pending', 'held')`, [requestId, requirement]);

async function pursuitWithOffer(name) {
  const p = await f.proposePotential(db, { name, client: `${name} client` });
  await f.toPursuit(db, p.id);
  const revs = [];
  for (const [cls, title] of [['FILE.P05', 'Technical offer'], ['FILE.P11', 'Financial offer']]) {
    revs.push((await db.addDocument('pm', { title, class_code: cls, project_id: p.id })).revision_id);
  }
  const r = await db.as('pm').ok('project.request_offer_approval', { project_id: p.id, revision_ids: revs });
  return { ...p, request_id: r.request_id };
}

test('maker-checker: the requester cannot decide their own request, and one person gives one decision', async () => {
  const p = await f.proposePotential(db, { name: 'Maker checker', client: 'MC client' });
  // a manager requests pursuit: the other manager must decide
  const r = await db.as('burook').ok('project.request_pursuit', { project_id: p.id, pm_id: db.people.pm.id, bid_deadline: f.inDays(9), effort_limit: '10 h', deliverables: 'Offer' });
  const [gate] = await db.gates(r.request_id);
  const own = await db.decide(gate.id, 'burook');
  assert.equal(own.ok, false);
  assert.match(own.message, /independent decision/i);
  assert.equal((await db.decide(gate.id, 'samuel')).ok, true);

  // E05: technical and commercial parts need two different people
  const o = await pursuitWithOffer('Dual control');
  const tec = await pendingGate(o.request_id, 'TEC');
  const fin = await pendingGate(o.request_id, 'FIN');
  assert.equal((await db.decide(fin.id, 'burook')).ok, false, 'Burook is not the financial authority');
  assert.equal((await db.decide(tec.id, 'burook')).ok, true);
  assert.equal((await db.request(o.request_id)).state, 'open');
  assert.equal((await db.decide(fin.id, 'samuel')).ok, true);
  assert.equal((await db.request(o.request_id)).state, 'approved');
});

test('A06/FT03: a routing change needs two different managers and does nothing until confirmed', async () => {
  const byEmployee = await db.as('pm').cmd('routing.propose', { mode: 'company_pair', tec_holder_id: db.people.pm.id, fin_holder_id: db.people.samuel.id, reason: 'Self promotion' });
  assert.equal(byEmployee.ok, false);
  assert.equal(byEmployee.code, 'forbidden');

  const r = await db.as('burook').ok('routing.propose', {
    mode: 'company_pair', tec_holder_id: db.people.samuel.id, fin_holder_id: db.people.burook.id, reason: 'Test swap', ends_at: f.inDays(1),
  });
  // proposer is recorded as the first confirmation and cannot give the second
  const second = await db.one(`select * from public.approval_gates where request_id = $1 and state = 'pending'`, [r.request_id]);
  assert.equal((await db.decide(second.id, 'burook')).ok, false);
  assert.equal((await db.one(`select * from app.resolve_authority('TEC', null, null, now())`)).holder_id, db.people.burook.id, 'unchanged until both confirm');
  assert.equal((await db.decide(second.id, 'samuel')).ok, true);
  assert.equal((await db.one(`select * from app.resolve_authority('TEC', null, null, now())`)).holder_id, db.people.samuel.id);
  assert.equal((await db.one(`select * from app.resolve_authority('FIN', null, null, now())`)).holder_id, db.people.burook.id);

  // revoke it again (also a two-manager action) so later tests run on the default pair
  const rv = await db.as('samuel').ok('routing.propose', { mode: 'revoke', target_change_id: r.routing_change_id, reason: 'End of test swap' });
  await db.decideAll(rv.request_id, 'burook');
  assert.equal((await db.one(`select * from app.resolve_authority('TEC', null, null, now())`)).holder_id, db.people.burook.id);
  assert.equal((await db.one(`select * from app.resolve_authority('FIN', null, null, now())`)).holder_id, db.people.samuel.id);
});

test('T03: swapping only Project A reroutes its pending decision; the old approver is refused; Project B is unchanged', async () => {
  const a = await pursuitWithOffer('Project A');
  const b = await pursuitWithOffer('Project B');
  const tecA = await pendingGate(a.request_id, 'TEC');
  const tecB = await pendingGate(b.request_id, 'TEC');

  const r = await db.as('burook').ok('routing.propose', {
    mode: 'project_pair', project_id: a.id, tec_holder_id: db.people.samuel.id, fin_holder_id: db.people.burook.id, reason: 'Burook designed this offer',
  });
  assert.ok(r.preview, 'the resulting routing is shown before confirmation');
  await db.decideAll(r.request_id, 'samuel');

  // Burook still has the old approval screen open on a phone: the action is denied
  const stale = await db.decide(tecA.id, 'burook');
  assert.equal(stale.ok, false);
  // the new holder sees the pending work and both holders were told
  const mine = await db.as('samuel').rpc('my_work');
  assert.ok(mine.next.some((n) => n.kind === 'decision' && n.id === a.request_id));
  assert.ok(await db.val(`select count(*)::int from public.inbox_items where recipient_id = $1 and subject_id = $2`, [db.people.samuel.id, a.request_id]) > 0);
  assert.equal((await db.decide(tecA.id, 'samuel')).ok, true);
  const finA = await pendingGate(a.request_id, 'FIN');
  assert.equal((await db.decide(finA.id, 'burook')).ok, true, 'Burook now holds FIN on Project A');

  // Project B keeps the company default
  assert.equal((await db.decide(tecB.id, 'samuel')).ok, false);
  assert.equal((await db.decide(tecB.id, 'burook')).ok, true);
});

test('T04: temporary cover acts for the holder, and stops when it expires during a review', async () => {
  const o = await pursuitWithOffer('Cover case');
  const tec = await pendingGate(o.request_id, 'TEC');
  assert.equal((await db.decide(tec.id, 'rev')).ok, false, 'no authority before the cover');

  const r = await db.as('burook').ok('routing.propose', {
    mode: 'temporary_cover', authority: 'TEC', covered_person_id: db.people.burook.id, holder_id: db.people.rev.id, ends_at: f.inDays(2), reason: 'Burook on leave',
  });
  await db.decideAll(r.request_id, 'samuel');
  const during = await db.one(`select * from app.resolve_authority('TEC', $1, null, now())`, [o.id]);
  assert.equal(during.holder_id, db.people.rev.id);
  assert.equal(during.original_holder_id, db.people.burook.id);

  // the cover ends while the review is still open
  await db.q(`update public.authority_covers set valid_from = now() - interval '2 hours', valid_until = now() - interval '1 minute' where routing_change_id = $1`, [r.routing_change_id]);
  await db.q(`update public.routing_changes set starts_at = now() - interval '2 hours', ends_at = now() - interval '1 minute' where id = $1`, [r.routing_change_id]);
  await db.q(`select app.routing_tick()`);
  const late = await db.decide(tec.id, 'rev');
  assert.equal(late.ok, false, 'identity is rechecked when the decision is submitted');
  assert.equal((await db.one(`select * from app.resolve_authority('TEC', $1, null, now())`, [o.id])).holder_id, db.people.burook.id);
  assert.ok(await db.val(`select count(*)::int from public.inbox_items where recipient_id = $1 and subject_id = $2 and state = 'open'`, [db.people.burook.id, o.request_id]) > 0, 'the underlying holder is told');
  assert.equal((await db.decide(tec.id, 'burook')).ok, true);
});

test('T02: the same person cannot give the commercial decision after the technical one on the same matter', async () => {
  const ex = await f.executingProject(db, { name: 'Chain case', client: 'Chain client' });
  // technical decision on the first task, by Burook
  const t1 = await f.activeTask(db, { project_id: ex.id, title: 'Pump selection', final_authority: 'TEC', evidence_required: false });
  const s1 = await db.as('eng').ok('task.submit', { task_id: t1, summary: 'Selection complete' });
  await db.decideAll(s1.request_id, 'pm', 'burook');
  assert.equal((await f.task(db, t1)).state === 'approved' || (await f.task(db, t1)).state === 'closed', true);

  // management swaps the pair for this project: Burook now holds FIN
  const sw = await db.as('samuel').ok('routing.propose', { mode: 'project_pair', project_id: ex.id, tec_holder_id: db.people.samuel.id, fin_holder_id: db.people.burook.id, reason: 'Workload' });
  await db.decideAll(sw.request_id, 'burook');

  // a linked follow-on task on the same matter needs the financial decision
  const d = await db.as('pm').ok('task.save_draft', { title: 'Pump order terms', project_id: ex.id, linked_task_id: t1, kind: 'controlled' });
  await db.as('pm').ok('task.assign', { task_id: d.task_id, owner_id: db.people.eng.id, reviewer_id: db.people.pm.id, due_at: f.inDays(3), acceptance_checklist: 'Terms agreed', final_authority: 'FIN', evidence_required: false });
  await db.as('eng').ok('task.acknowledge', { task_id: d.task_id });
  await db.as('eng').ok('task.start', { task_id: d.task_id });
  const s2 = await db.as('eng').ok('task.submit', { task_id: d.task_id, summary: 'Terms ready' });
  const review = await db.one(`select * from public.approval_gates where request_id = $1 and state = 'pending' order by seq limit 1`, [s2.request_id]);
  assert.equal((await db.decide(review.id, 'pm')).ok, true);
  const fin = await pendingGate(s2.request_id, 'FIN');
  assert.equal(fin.state, 'held', 'held for an independent decision');
  assert.equal((await db.decide(fin.id, 'burook')).ok, false);
  assert.ok(await db.val(`select count(*)::int from public.exceptions where state = 'open' and subject_id = $1`, [s2.request_id]) > 0, 'management sees the conflict');
  // the earlier technical approval stays visible
  assert.equal(await db.val(`select count(*)::int from public.approval_gates where request_id = $1 and requirement = 'TEC' and state = 'approved' and decided_by = $2`, [s1.request_id, db.people.burook.id]), 1);

  // both managers authorise a one-off alternate for this single decision
  const selfAlt = await db.as('samuel').cmd('routing.propose', { mode: 'transaction', gate_id: fin.id, holder_id: db.people.burook.id, reason: 'x' });
  assert.equal(selfAlt.ok, false, 'the conflicted person cannot be the alternate');
  const alt = await db.as('burook').ok('routing.propose', { mode: 'transaction', gate_id: fin.id, holder_id: db.people.samuel.id, reason: 'Independent commercial decision' });
  await db.decideAll(alt.request_id, 'samuel');
  assert.equal((await db.decide(fin.id, 'samuel')).ok, true);
  assert.equal((await db.request(s2.request_id)).state, 'approved');
});

test('T05/A05: roles are scoped and do not combine across projects; no one grants a role to themselves', async () => {
  const a = await f.proposePotential(db, { name: 'Scope A', client: 'Scope A client' });
  const b = await f.proposePotential(db, { name: 'Scope B', client: 'Scope B client' });
  await db.grantRole('emp', { role: 'ENG', project_id: a.id });
  await db.grantRole('emp', { role: 'BUY', project_id: b.id });
  const has = (role, project) => db.val('select app.person_has_role($1, $2, $3)', [db.people.emp.id, role, project]);
  assert.equal(await has('ENG', a.id), true);
  assert.equal(await has('BUY', b.id), true);
  assert.equal(await has('BUY', a.id), false, 'BUY on B gives nothing on A');
  assert.equal(await has('ENG', b.id), false);
  assert.equal(await has('BUY', null), false);

  // T13: an operator cannot give themselves authority
  await db.grantRole('emp', { role: 'IT' });
  const self = await db.as('emp').cmd('role.request_grant', { person_id: db.people.emp.id, role_code: 'MGT', reason: 'I need it' });
  assert.equal(self.ok, false);
  const selfFin = await db.as('emp').cmd('routing.propose', { mode: 'company_pair', tec_holder_id: db.people.burook.id, fin_holder_id: db.people.emp.id, reason: 'x' });
  assert.equal(selfFin.ok, false);
  // a manager cannot approve a grant for themselves either
  const g = await db.as('burook').cmd('role.request_grant', { person_id: db.people.burook.id, role_code: 'SIGN', reason: 'Signatory' });
  if (g.ok) {
    const [gate] = await db.gates(g.request_id);
    assert.equal((await db.decide(gate.id, 'burook')).ok, false);
  }
  // TEC and FIN are routing decisions, never role grants
  const tec = await db.as('burook').cmd('role.request_grant', { person_id: db.people.pm.id, role_code: 'TEC', reason: 'x' });
  assert.equal(tec.ok, false);
});

test('a vacant authority is never bypassed: the decision waits and management is alerted', async () => {
  const o = await pursuitWithOffer('Vacancy case');
  await db.as('burook').ok('person.set_status', { person_id: db.people.samuel.id, status: 'suspended', reason: 'Test vacancy' });
  const fin = await pendingGate(o.request_id, 'FIN');
  const vacant = await db.one(`select * from app.resolve_authority('FIN', $1, null, now())`, [o.id]);
  assert.notEqual(vacant.status, 'ok');
  assert.equal((await db.decide(fin.id, 'burook')).ok, false);
  assert.equal((await db.request(o.request_id)).state, 'open');
  assert.ok(await db.val(`select count(*)::int from public.exceptions where state = 'open' and kind like '%vacan%'`) > 0);
  await db.as('burook').ok('person.set_status', { person_id: db.people.samuel.id, status: 'active' });
});
