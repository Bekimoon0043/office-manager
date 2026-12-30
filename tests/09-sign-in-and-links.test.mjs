// Two-step sign-in is enforced by the database, login administration cannot be hidden from the
// other manager, and linking a record cannot be used to reach records or people out of scope.
import { test, before, after } from 'node:test';
import assert from 'node:assert/strict';
import { randomUUID } from 'node:crypto';
import { createDb } from './helpers/db.mjs';
import * as f from './helpers/flows.mjs';

let db, ex;
const rpc = (who, aal, sql, params = []) => db.session('authenticated', db.people[who].auth, async (tx) => (await tx.query(sql, params)).rows[0].r, { aal });
before(async () => { db = await createDb(); await f.cast(db); ex = await f.executingProject(db, { name: 'Link project', client: 'Link client' }); });
after(async () => { await db?.close(); });

test('once an authenticator is set up, a password-only session reads and writes nothing', async () => {
  const who = `select public.whoami() as r`;
  const [factor] = await db.q(`insert into auth.mfa_factors (user_id) values ($1) returning id`, [db.people.samuel.auth]);
  assert.ok((await rpc('samuel', 'aal1', who)).person, 'an unfinished setup must not lock anyone out');
  await db.q(`update auth.mfa_factors set status = 'verified' where id = $1`, [factor.id]);

  assert.equal((await rpc('samuel', 'aal1', who)).person, null);
  assert.equal(Number(await rpc('samuel', 'aal1', 'select count(*) as r from public.projects')), 0);
  const refused = await rpc('samuel', 'aal1', 'select public.command($1, $2, $3::jsonb) as r', [randomUUID(), 'log.add', JSON.stringify({ project_id: ex.id, body: 'x' })]).catch((e) => ({ ok: false, message: e.message }));
  assert.equal(refused.ok, false);

  assert.ok((await rpc('samuel', 'aal2', who)).person);
  assert.ok(Number(await rpc('samuel', 'aal2', 'select count(*) as r from public.projects')) > 0);
  assert.ok((await rpc('burook', 'aal1', who)).person, 'people without an authenticator are unaffected');
  await db.q('delete from auth.mfa_factors');
});

test('a login action by one manager is recorded and reaches the other manager and the person', async () => {
  await db.q(`select public.admin_note_login_action($1, $2, 'link')`, [db.people.eng.id, db.people.burook.id]);
  const told = (await db.q(`select recipient_id from public.inbox_items where hint = 'login'`)).map((x) => x.recipient_id);
  assert.deepEqual(told.sort(), [db.people.eng.id, db.people.samuel.id].sort());
  assert.equal(Number(await db.val(`select count(*) from public.events where action = 'PERSON.LOGIN_LINK_ISSUED' and subject_id = $1`, [db.people.eng.id])), 1);
  await assert.rejects(db.q(`select public.admin_note_login_action($1, $2, 'link')`, [db.people.samuel.id, db.people.eng.id]), /manager/);
  await assert.rejects(db.as('burook').q(`select public.admin_note_login_action($1, $2, 'link')`, [db.people.eng.id, db.people.burook.id]), /permission denied/);
});

test('a record is linked only by someone answerable for it, only to work they can open', async () => {
  const task = await f.activeTask(db, { project_id: ex.id, title: 'Linked work' });
  const doc = await db.one(`select id from public.documents where project_id = $1 and access_class = 'TEAM' and status = 'active' limit 1`, [ex.id]);
  const link = { document_id: doc.id, entity_type: 'task', entity_id: task, purpose: 'Basis for the work' };
  assert.equal((await db.as('pm').cmd('document.link', link)).ok, true);
  assert.equal((await db.as('pm').cmd('document.link', { ...link, entity_type: 'person', entity_id: db.people.eng.id })).ok, false);
  assert.equal((await db.as('pm').cmd('document.link', { ...link, entity_id: randomUUID() })).ok, false);
  await db.addPerson('stranger', 'Liya Bekele', { division: 'FIN' });
  assert.equal((await db.as('stranger').cmd('document.link', link)).ok, false);
  assert.equal(Number(await db.val(`select count(*) from public.document_links where document_id = $1 and entity_id = $2 and purpose = 'Basis for the work'`, [doc.id, task])), 1);
  assert.equal(Number(await db.val(`select count(*) from public.events where action = 'D.LINK'`)), 1);
});

test('a dependency cannot be circular', async () => {
  const a = await f.activeTask(db, { project_id: ex.id, title: 'First' });
  const b = await f.activeTask(db, { project_id: ex.id, title: 'Second' });
  assert.equal((await db.as('eng').cmd('task.add_dependency', { task_id: b, depends_on_task_id: a, kind: 'hard_finish' })).ok, true);
  assert.equal((await db.as('eng').cmd('task.add_dependency', { task_id: a, depends_on_task_id: b, kind: 'hard_finish' })).ok, false);
});

test('intake and ownership notices close when the project moves on, not before', async () => {
  const open = async (id, hint) => Number(await db.val(`select count(*) from public.inbox_items where subject_id = $1 and hint = $2 and state in ('open', 'read')`, [id, hint]));
  const p = await f.proposePotential(db, { name: 'Notice project', client: 'Notice client' });
  assert.equal(await open(p.id, 'intake'), 2, 'both managers are asked');
  await f.toPursuit(db, p.id);
  assert.equal(await open(p.id, 'intake'), 0);
  assert.equal(await open(p.id, 'owner'), 1, 'the notice made by the same step stays');
  await f.toSubmitted(db, p.id);
  assert.equal(await open(p.id, 'owner'), 0);
});
