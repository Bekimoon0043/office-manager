// Adding a new user with a role in one step: who may do it, and what still needs another manager.
import test, { after, before } from 'node:test';
import assert from 'node:assert/strict';
import { createDb } from './helpers/db.mjs';
import { cast, divisionId } from './helpers/flows.mjs';

let db;
before(async () => { db = await createDb(); await cast(db); await db.addPerson('ops', 'Operator', { division: 'AIT', roles: [{ role: 'IT' }] }); });
after(() => db.close());
const roles = (id) => db.q('select role_code, scope_type, division_id from public.role_assignments where person_id = $1 and revoked_at is null', [id]);
const add = (who, email, extra = {}) => db.as(who).cmd('person.add', { full_name: 'New Person', email, ...extra });

test('a manager and the platform operator add an active user with a role at once', async () => {
  const emh = await divisionId(db, 'EMH');
  for (const who of ['burook', 'samuel', 'ops']) {
    const r = await add(who, `${who}-new@example.test`, { role_code: 'LEAD', scope_type: 'division', primary_division_id: emh });
    assert.equal(r.ok, true, r.message);
    assert.equal((await db.one('select status from public.people where id = $1', [r.person_id])).status, 'active');
    assert.deepEqual(await roles(r.person_id), [{ role_code: 'LEAD', scope_type: 'division', division_id: emh }]);
    assert.deepEqual((await db.q(`select action from public.events where subject_id = $1 order by action`, [r.person_id])).map((e) => e.action), ['A05.GRANT', 'VA01.REGISTER']);
    assert.equal((await db.q(`select 1 from public.inbox_items where subject_id = $1`, [r.person_id])).length, who === 'ops' ? 2 : 1, 'the other managers are told');
  }
  const plain = await add('ops', 'plain@example.test');
  assert.equal(plain.ok, true, plain.message); assert.deepEqual(await roles(plain.person_id), []);
});

test('nobody else can add a user', async () => {
  for (const who of ['emp', 'pm', 'eng']) assert.equal((await add(who, 'x@example.test')).code, 'forbidden');
});

test('the operator cannot create a manager, operator, signatory or auditor', async () => {
  for (const role_code of ['MGT', 'IT', 'SIGN', 'AUD', 'TEC', 'FIN', 'BOT', 'NOPE']) assert.equal((await add('ops', 'up@example.test', { role_code })).ok, false, role_code);
  assert.equal((await db.q(`select 1 from public.people where email = 'up@example.test'`)).length, 0, 'nothing stays of a refused request');
});

test('a manager asks for a controlling role and only the other manager gives it', async () => {
  const r = await add('burook', 'third@example.test', { role_code: 'MGT' });
  assert.equal(r.ok, true, r.message); assert.deepEqual(await roles(r.person_id), []);
  const [gate] = await db.gates(r.request_id);
  assert.equal((await db.decide(gate.id, 'burook')).ok, false);
  await db.decideAll(r.request_id, 'samuel');
  assert.equal((await roles(r.person_id))[0].role_code, 'MGT');
});

test('missing, wrong and repeated details are refused in plain words', async () => {
  assert.match((await add('burook', '')).message, /email/i);
  assert.match((await add('burook', 'not-an-address')).message, /valid email/);
  assert.match((await add('burook', 'EMP@example.test')).message, /already uses/);
  assert.match((await add('burook', 'd@example.test', { role_code: 'ENG', scope_type: 'division' })).message, /division/);
  assert.equal((await add('burook', 's@example.test', { role_code: 'SIGN' })).ok, false);
});
