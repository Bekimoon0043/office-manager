// Administrators change roles, details, sign-in email and status, inside limits that the database keeps.
import test, { after, before } from 'node:test';
import assert from 'node:assert/strict';
import { createDb } from './helpers/db.mjs';
import { cast, divisionId } from './helpers/flows.mjs';

let db;
before(async () => {
  db = await createDb(); await cast(db);
  await db.addPerson('ops', 'Operator', { division: 'AIT', roles: [{ role: 'IT' }] });
  await db.addPerson('ops2', 'Second Operator', { division: 'AIT', roles: [{ role: 'IT' }] });
  await db.addPerson('worker', 'Worker', { division: 'EMH' });
});
after(() => db.close());
const id = (who) => db.people[who].id;
const roles = async (who) => (await db.q(`select role_code, scope_type from public.role_assignments where person_id = $1 and revoked_at is null order by role_code`, [id(who)])).map((r) => `${r.role_code}/${r.scope_type}`);
const change = (by, who, role_code, extra = {}) => db.as(by).cmd('person.change_role', { person_id: id(who), role_code, reason: 'New duties', ...extra });

test('the operator and a manager change a working role at once, and it replaces the old one', async () => {
  let r = await change('ops', 'worker', 'STORE');
  assert.equal(r.ok, true, r.message); assert.deepEqual(await roles('worker'), ['STORE/company']);
  r = await change('burook', 'worker', 'BUY', { scope_type: 'division' });
  assert.equal(r.ok, true, r.message); assert.deepEqual(await roles('worker'), ['BUY/division']);
  const g = await db.one(`select division_id from public.role_assignments where person_id = $1 and revoked_at is null`, [id('worker')]);
  assert.equal(g.division_id, await divisionId(db, 'EMH'));
  r = await change('ops', 'worker', 'EMP');
  assert.equal(r.ok, true, r.message); assert.deepEqual(await roles('worker'), []);
  assert.equal((await db.q(`select 1 from public.events where action = 'PERSON.ROLE_CHANGED' and subject_id = $1`, [id('worker')])).length, 3);
  const told = (await db.q(`select distinct recipient_id from public.inbox_items where hint = 'account' and subject_id = $1`, [id('worker')])).map((x) => x.recipient_id);
  for (const who of ['worker', 'burook', 'samuel']) assert.ok(told.includes(id(who)), `${who} is told`);
});

test('a controlling role still needs another manager, and the present role stays until then', async () => {
  await change('ops', 'worker', 'STORE');
  for (const role of ['MGT', 'IT', 'SIGN', 'AUD', 'TEC', 'FIN', 'BOT', 'NOPE']) assert.equal((await change('ops', 'worker', role)).ok, false, role);
  const r = await change('burook', 'worker', 'AUD');
  assert.equal(r.ok, true, r.message); assert.equal(r.not_done, true);
  assert.deepEqual(await roles('worker'), ['STORE/company']);
  const [gate] = await db.gates(r.request_id);
  assert.equal((await db.decide(gate.id, 'burook')).ok, false, 'not by the manager who asked');
  await db.decideAll(r.request_id, 'samuel');
  assert.ok((await roles('worker')).includes('AUD/company'));
});

test('the operator cannot reach a manager, another operator, an auditor or themself', async () => {
  for (const who of ['burook', 'samuel', 'ops2', 'worker', 'ops']) {
    const p = await db.one('select full_name, email, phone from public.people where id = $1', [id(who)]);
    const grant = await db.one('select id from public.role_assignments where person_id = $1 and revoked_at is null limit 1', [id(who)]);
    assert.equal((await change('ops', who, 'EMP')).ok, false, `${who} role`);
    assert.equal((await db.as('ops').cmd('person.change_email', { person_id: id(who), email: 'mine@example.test' })).ok, false, `${who} email`);
    assert.equal((await db.as('ops').cmd('person.set_status', { person_id: id(who), status: 'suspended', reason: 'x' })).ok, false, `${who} status`);
    assert.equal((await db.as('ops').cmd('person.save', { person_id: id(who), ...p, full_name: 'Changed' })).ok, false, `${who} details`);
    assert.equal((await db.as('ops').cmd('role.revoke', { role_assignment_id: grant.id, reason: 'x' })).ok, false, `${who} revoke`);
  }
  assert.equal((await change('burook', 'burook', 'EMP')).ok, false, 'a manager not themself either');
});

test('ordinary employees change nobody', async () => {
  for (const who of ['emp', 'pm', 'eng']) {
    assert.equal((await change(who, 'worker', 'EMP')).code, 'forbidden');
    assert.equal((await db.as(who).cmd('person.change_email', { person_id: id('emp'), email: 'z@example.test' })).ok, false);
    assert.equal((await db.as(who).cmd('person.set_status', { person_id: id('worker'), status: 'suspended', reason: 'x' })).ok, false);
  }
});

test('the operator edits, suspends and opens an ordinary account; leaving stays with management', async () => {
  await db.addPerson('clerk', 'Clerk', { division: 'EMH', roles: [{ role: 'DOC', scope_type: 'company' }] });
  const base = { person_id: id('clerk'), email: 'clerk@example.test' };
  const ok = async (op, payload) => { const r = await db.as('ops').cmd(op, payload); assert.equal(r.ok, true, `${op}: ${r.message}`); return r; };
  await ok('person.save', { ...base, full_name: 'Clerk Renamed', phone: '0911', job_title: 'Clerk' });
  assert.equal(await db.val('select full_name from public.people where id = $1', [id('clerk')]), 'Clerk Renamed');
  assert.equal((await db.as('ops').cmd('person.save', { ...base, full_name: 'Clerk', email: 'other@example.test' })).ok, false);
  assert.equal((await db.as('ops').cmd('person.set_status', { person_id: id('clerk'), status: 'suspended' })).ok, false, 'needs a reason');
  await ok('person.set_status', { person_id: id('clerk'), status: 'suspended', reason: 'Lost phone' });
  assert.equal((await db.as('clerk').rpc('whoami')).person, null, 'access stops at once');
  assert.equal((await change('ops', 'clerk', 'STORE')).ok, false, 'not while suspended');
  await ok('person.set_status', { person_id: id('clerk'), status: 'active' });
  assert.ok((await db.as('clerk').rpc('whoami')).person);
  assert.equal((await db.as('ops').cmd('person.set_status', { person_id: id('clerk'), status: 'departed', reason: 'x' })).ok, false);
  const grant = await db.one('select id from public.role_assignments where person_id = $1 and revoked_at is null', [id('clerk')]);
  await ok('role.revoke', { role_assignment_id: grant.id, reason: 'No longer needed' });
  assert.deepEqual(await roles('clerk'), []);
});

test('the sign-in email is unique, checked, recorded, and never changed by the ordinary edit', async () => {
  const clerk = id('clerk');
  assert.match((await db.as('burook').cmd('person.save', { person_id: clerk, full_name: 'Clerk', email: 'new@example.test' })).message, /sign-in email/);
  assert.match((await db.as('ops').cmd('person.change_email', { person_id: clerk, email: 'nope' })).message, /valid email/);
  assert.match((await db.as('ops').cmd('person.change_email', { person_id: clerk, email: 'EMP@example.test' })).message, /already uses/);
  const r = await db.as('ops').cmd('person.change_email', { person_id: clerk, email: 'Clerk.New@example.test' });
  assert.equal(r.ok, true, r.message); assert.equal(r.before, 'clerk@example.test');
  assert.equal(await db.val('select email from public.people where id = $1', [clerk]), 'clerk.new@example.test');
  assert.equal((await db.q(`select 1 from public.events where action = 'PERSON.EMAIL_CHANGED' and subject_id = $1`, [clerk])).length, 1);
});

test('changing the own password leaves a trace and tells only that person', async () => {
  const r = await db.as('emp').cmd('person.password_changed');
  assert.equal(r.ok, true, r.message);
  const told = await db.q(`select recipient_id from public.inbox_items where title = 'Your password was changed'`);
  assert.deepEqual(told.map((x) => x.recipient_id), [id('emp')]);
});

test('project roles stay when the company role changes', async () => {
  const project = await db.one('select id from public.projects limit 1');
  if (!project) return;
  await db.q(`insert into public.role_assignments (person_id, role_code, scope_type, project_id, granted_by) values ($1, 'ENG', 'project', $2, $3)`, [id('clerk'), project.id, id('burook')]);
  await change('ops', 'clerk', 'STORE');
  assert.deepEqual(await roles('clerk'), ['ENG/project', 'STORE/company']);
});

test('the operator opens the login of a worker, never of an account that only management may change', async () => {
  await db.addPerson('signer', 'Signer', { division: 'EMH', roles: [{ role: 'SIGN', mandate_ref: 'Test mandate' }] });
  await db.addPerson('auditor', 'Auditor', { division: 'EMH', roles: [{ role: 'AUD' }] });
  await db.addPerson('starter', 'Starter', { division: 'EMH' });
  const note = (by, who, kind) => db.q('select public.admin_note_login_action($1, $2, $3)', [id(who), id(by), kind]);
  for (const kind of ['link', 'two_step_removed']) {
    for (const who of ['burook', 'ops2', 'signer', 'auditor']) await assert.rejects(note('ops', who, kind), /Only another manager/, `${kind} of ${who}`);
    for (const who of ['ops2', 'signer', 'auditor']) await note('burook', who, kind);
    await note('ops', 'starter', kind);
  }
});
