// Document control (Vol 15) and what each person can see (Vol 02 scopes, Vol 12 privacy).
import { test, before, after } from 'node:test';
import assert from 'node:assert/strict';
import { createDb } from './helpers/db.mjs';
import * as f from './helpers/flows.mjs';

let db, ex;
before(async () => {
  db = await createDb(); await f.cast(db);
  await db.addPerson('outsider', 'Abel Worku', { division: 'AIT' });
  ex = await f.executingProject(db, { name: 'Document project', client: 'Doc client' });
});
after(async () => { await db?.close(); });

const sees = async (who, table, id) => (await db.as(who).q(`select id from public.${table} where id = $1`, [id])).length === 1;

test('an authored record is a draft until an independent checker approves that exact revision', async () => {
  const doc = await db.addDocument('eng', { title: 'Pump room layout', class_code: 'FILE.A22', project_id: ex.id, kind: 'authored' });
  let d = await db.one('select * from public.documents where id = $1', [doc.document_id]);
  assert.match(d.ref, /^LC-D-/);
  assert.equal(d.current_revision_id, null, 'no current revision before approval');
  assert.equal(await db.val('select app.revision_is_evidence($1)', [doc.revision_id]), false, 'a draft is not evidence');

  const self = await db.as('eng').cmd('document.submit', { revision_id: doc.revision_id, route: 'check', reviewer_id: db.people.eng.id });
  assert.equal(self.code, 'authority_conflict');
  const s = await db.as('eng').ok('document.submit', { revision_id: doc.revision_id, route: 'check', reviewer_id: db.people.rev.id, approved_use: 'For construction' });
  // the file set is frozen once submitted
  const up = await db.as('eng').ok('document.begin_upload', { filename: 'late.pdf', size_bytes: 10, mime_type: 'application/pdf' });
  await db.as('eng').q(`insert into storage.objects (bucket_id, name) values ($1, $2)`, [up.bucket, up.path]);
  assert.equal((await db.as('eng').cmd('document.add_files', { revision_id: doc.revision_id, file_ids: [up.file_id] })).ok, false);
  const [gate] = await db.gates(s.request_id);
  assert.equal((await db.decide(gate.id, 'eng')).ok, false);
  assert.equal((await db.decide(gate.id, 'rev')).ok, true);
  d = await db.one('select * from public.documents where id = $1', [doc.document_id]);
  assert.equal(d.current_revision_id, doc.revision_id);
  assert.equal((await db.one('select state, label from public.document_revisions where id = $1', [doc.revision_id])).state, 'approved');

  // a new revision does not replace the approved one until it is itself approved
  const up2 = await db.as('eng').ok('document.begin_upload', { filename: 'layout-r1.pdf', size_bytes: 10, mime_type: 'application/pdf' });
  await db.as('eng').q(`insert into storage.objects (bucket_id, name) values ($1, $2)`, [up2.bucket, up2.path]);
  const r2 = await db.as('eng').ok('document.new_revision', { document_id: doc.document_id, change_reason: 'Pump P3 moved 400 mm', file_ids: [up2.file_id] });
  d = await db.one('select * from public.documents where id = $1', [doc.document_id]);
  assert.equal(d.current_revision_id, doc.revision_id, 'the approved revision stays current');
  assert.notEqual(r2.revision_id, doc.revision_id);
  assert.equal(await db.val('select count(*)::int from public.document_revisions where document_id = $1', [doc.document_id]), 2, 'both revisions are kept');
});

test('files are immutable and never deleted through the API', async () => {
  const doc = await db.addDocument('pm', { title: 'Client letter', class_code: 'FILE.A04', project_id: ex.id });
  const file = await db.one('select * from public.document_files where revision_id = $1', [doc.revision_id]);
  for (const sql of [
    `update public.document_files set storage_path = 'x' where id = '${file.id}'`,
    `delete from public.document_files where id = '${file.id}'`,
    `delete from public.documents where id = '${doc.document_id}'`,
    `update storage.objects set name = 'x' where name = '${file.storage_path}'`,
    `delete from storage.objects where name = '${file.storage_path}'`,
  ]) {
    let refused = false;
    try { const r = await db.as('pm').q(sql); refused = false; if (Array.isArray(r)) refused = (await db.val('select count(*)::int from public.document_files where id = $1 and storage_path = $2', [file.id, file.storage_path])) === 1 && (await db.val('select count(*)::int from storage.objects where name = $1', [file.storage_path])) === 1; }
    catch { refused = true; }
    assert.equal(refused, true, sql);
  }
  // the database owner cannot delete a registered file either
  await assert.rejects(db.q('delete from public.document_files where id = $1', [file.id]));
});

test('storage: a person can read an object only when they can read its record', async () => {
  const doc = await db.addDocument('pm', { title: 'Site instruction', class_code: 'FILE.A22', project_id: ex.id });
  const file = await db.one('select * from public.document_files where revision_id = $1', [doc.revision_id]);
  const read = async (who) => (await db.as(who).q('select name from storage.objects where bucket_id = $1 and name = $2', ['documents', file.storage_path])).length;
  assert.equal(await read('pm'), 1);
  assert.equal(await read('eng'), 1, 'a project member reads team records');
  assert.equal(await read('outsider'), 0);
  assert.equal((await db.as('outsider').rpc('open_file', { p_file: file.id })).ok, false);
  assert.equal((await db.as('eng').rpc('open_file', { p_file: file.id })).ok, true);
  // nobody uploads to a path the platform did not issue to them
  await assert.rejects(db.as('outsider').q(`insert into storage.objects (bucket_id, name) values ('documents', $1)`, [`${db.people.pm.id}/stolen.pdf`]));
  await assert.rejects(db.as('outsider').q(`insert into storage.objects (bucket_id, name) values ('documents', 'free/upload.pdf')`));
});

test('cost records are hidden from the project team; restricted access is granted by name and logged', async () => {
  const cost = await db.addDocument('samuel', { title: 'Cost baseline detail', class_code: 'FILE.A09', project_id: ex.id });
  const cls = await db.val(`select access_class from public.documents where id = $1`, [cost.document_id]);
  assert.equal(cls, 'COST');
  assert.equal(await sees('samuel', 'documents', cost.document_id), true);
  assert.equal(await sees('eng', 'documents', cost.document_id), false, 'an engineer on the project does not see cost records');
  assert.equal(await sees('outsider', 'documents', cost.document_id), false);
  // an engineer cannot grant themselves access; management can grant it with a purpose
  assert.equal((await db.as('eng').cmd('access.grant', { person_id: db.people.eng.id, document_id: cost.document_id, purpose: 'x' })).ok, false);
  await db.as('samuel').ok('access.grant', { person_id: db.people.eng.id, document_id: cost.document_id, purpose: 'Quantity check for variation 2', valid_until: f.inDays(3) });
  assert.equal(await sees('eng', 'documents', cost.document_id), true);
  const file = await db.one('select * from public.document_files where revision_id = $1', [cost.revision_id]);
  await db.as('eng').rpc('open_file', { p_file: file.id });
  assert.ok(await db.val(`select count(*)::int from public.events where action = 'FILE.OPEN' and subject_id = $1 and actor_id = $2`, [cost.document_id, db.people.eng.id]) >= 1, 'opening a restricted file is logged');
  // commercial figures of the project follow the same rule
  const asEng = await db.as('eng').rpc('get_project', { p_id: ex.id });
  assert.equal(asEng.commercial_visible, false);
  assert.equal(asEng.commercial, null);
  assert.equal((await db.as('eng').q('select * from public.project_commercials where project_id = $1', [ex.id])).length, 0);
  const asFin = await db.as('samuel').rpc('get_project', { p_id: ex.id });
  assert.equal(asFin.commercial_visible, true);
});

test('visibility: a person outside the project sees neither the project, its tasks, its approvals nor its history', async () => {
  const id = await f.activeTask(db, { project_id: ex.id, title: 'Hidden from outsiders', evidence_required: false });
  const s = await db.as('eng').ok('task.submit', { task_id: id, summary: 'Done' });
  assert.equal(await sees('outsider', 'projects', ex.id), false);
  assert.equal(await sees('outsider', 'tasks', id), false);
  assert.equal(await sees('outsider', 'approval_requests', s.request_id), false);
  assert.equal((await db.as('outsider').q('select id from public.events where project_id = $1', [ex.id])).length, 0);
  assert.equal(await db.as('outsider').rpc('get_project', { p_id: ex.id }), null);
  assert.equal(await db.as('outsider').rpc('get_task', { p_id: id }), null);
  const search = await db.as('outsider').rpc('search', { p_q: 'Hidden from outsiders' });
  assert.equal(JSON.stringify(search).includes(id), false);
  // an outsider's command on the hidden task reveals nothing about it
  const probe = await db.as('outsider').cmd('task.acknowledge', { task_id: id });
  assert.equal(probe.ok, false);
  // members and management do see it
  assert.equal(await sees('eng', 'tasks', id), true);
  assert.equal(await sees('burook', 'tasks', id), true);
  // private contact details are not readable through the API
  await assert.rejects(db.as('eng').q('select email, phone from public.people limit 1'));
  assert.ok((await db.as('eng').q('select id, full_name from public.people')).length >= 6);
  // approval payloads (which can carry amounts) are not exposed as a column
  await assert.rejects(db.as('eng').q('select payload from public.approval_requests limit 1'));
});

test('dashboards are scoped by role: management sees every project, an employee only their own work', async () => {
  const mgt = await db.as('burook').rpc('dashboard');
  assert.equal(mgt.scope, 'company');
  assert.ok(mgt.projects.some((p) => p.id === ex.id));
  const pm = await db.as('pm').rpc('dashboard');
  assert.ok(pm.projects.some((p) => p.id === ex.id));
  const out = await db.as('outsider').rpc('dashboard');
  assert.equal(out.projects.some((p) => p.id === ex.id), false);
  assert.notEqual(out.scope, 'company');
  const me = await db.as('burook').rpc('whoami');
  assert.equal(me.is_mgt, true);
  assert.equal(me.is_tec, true);
  assert.equal(me.is_fin, false);
  await assert.rejects(db.as('outsider').rpc('audit_trail', { p_limit: 5, p_before: null, p_action: null }), /limited to management/, 'the audit trail is for oversight roles');
});
