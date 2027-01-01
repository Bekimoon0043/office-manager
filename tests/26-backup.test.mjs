// A backup leaves a trace, and only management may take one.
import test, { after, before } from 'node:test';
import assert from 'node:assert/strict';
import { createDb } from './helpers/db.mjs';
import { cast } from './helpers/flows.mjs';

let db;
before(async () => { db = await createDb(); await cast(db); await db.addPerson('ops', 'Operator', { division: 'AIT', roles: [{ role: 'IT' }] }); });
after(() => db.close());
const note = (who) => db.q('select public.admin_note_backup($1)', [db.people[who].id]);
const last = (who) => db.session('authenticated', db.people[who].auth, async (tx) => (await tx.query('select public.last_backup() as r')).rows[0].r);

test('only management takes a backup, and the other managers are told', async () => {
  for (const who of ['ops', 'pm']) await assert.rejects(note(who), /Only management/);
  assert.equal(await last('burook'), null);
  await note('burook');
  assert.equal((await last('samuel')).by, 'Burook Mesfin');
  for (const who of ['ops', 'pm']) assert.equal(await last(who), null);
  const told = await db.q(`select recipient_id from public.inbox_items where title = 'A backup was downloaded'`);
  assert.deepEqual(told.map((x) => x.recipient_id), [db.people.samuel.id]);
  await assert.rejects(db.session('authenticated', db.people.burook.auth, (tx) => tx.query('select public.admin_note_backup($1)', [db.people.burook.id])), /permission denied/);
});