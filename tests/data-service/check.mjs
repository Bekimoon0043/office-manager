// Checks the real data service from outside, with the same client library as the website.
//   node tests/data-service/check.mjs fill <backup file>      a new, empty service: logins, rules, files, backup
//   node tests/data-service/check.mjs restored <backup file>  a second, empty service started with ALLOW_RESTORE=yes
import assert from 'node:assert/strict';
import { createHash, randomUUID } from 'node:crypto';
import { createReadStream, createWriteStream, statSync, writeFileSync, readFileSync } from 'node:fs';
import { Readable } from 'node:stream';
import { pipeline } from 'node:stream/promises';
import { createClient } from '@supabase/supabase-js';
import { platformKeys } from '../../data/keys.mjs';
import { totp } from '../local-stack/server.mjs';

const [mode, file] = process.argv.slice(2);
const url = process.env.DATA_URL ?? 'http://127.0.0.1:8000', keys = platformKeys(process.env.JWT_SECRET);
const options = { auth: { autoRefreshToken: false, persistSession: false } };
const client = (key = keys.anon) => createClient(url, key, options);
const admin = client(keys.service);
const good = ({ data, error }, what) => { assert.ifError(error ? new Error(`${what}: ${error.message}`) : null); return data; };
const step = (text) => console.log(`ok  ${text}`);
const PASSWORD = 'check-only-password-1', NOTE = 'Backup check.txt', TEXT = 'Written before the backup. ሰላም';

async function up() {
  for (let n = 0; n < 150; n += 1) { if ((await fetch(`${url}/healthz`).catch(() => null))?.ok) return; await new Promise((r) => setTimeout(r, 1000)); }
  throw new Error('The service did not start.');
}
async function giveLogin(ref, email) {
  const person = good(await admin.from('people').select('id').eq('employee_ref', ref).single(), 'person');
  const link = good(await admin.auth.admin.generateLink({ type: 'invite', email }), 'invite');
  good(await admin.rpc('admin_link_person', { p_person: person.id, p_auth_user: link.user.id }), 'link');
  const c = client();
  good(await c.auth.verifyOtp({ type: 'invite', token_hash: link.properties.hashed_token }), 'first sign-in');
  good(await c.auth.updateUser({ password: PASSWORD }), 'choose a password');
  const again = await client().auth.verifyOtp({ type: 'invite', token_hash: link.properties.hashed_token });
  assert.ok(again.error, 'a link works once');
  return person.id;
}
const signIn = async (email) => { const c = client(); good(await c.auth.signInWithPassword({ email, password: PASSWORD }), 'sign in'); return c; };
const command = async (c, operation, payload) => { const r = good(await c.rpc('command', { p_command_id: randomUUID(), p_operation: operation, p_payload: payload }), operation); assert.equal(r.ok, true, `${operation}: ${r.message}`); return r; };
const counts = async () => Object.fromEntries(await Promise.all(['people', 'events', 'document_files', 'role_assignments', 'registers'].map(async (t) => { const r = await admin.from(t).select('*', { count: 'exact', head: true }); assert.ifError(r.error); return [t, r.count]; })));

await up();
if (mode === 'fill') {
  await giveLogin('LC-E-0001', 'burook@example.test'); await giveLogin('LC-E-0002', 'samuel@example.test');
  step('first logins over a one-time link');

  const c = await signIn('burook@example.test');
  const me = good(await c.rpc('whoami'), 'whoami');
  assert.equal(me.is_mgt, true);
  assert.ok((await client().auth.signUp({ email: 'stranger@example.test', password: PASSWORD })).error, 'nobody signs up alone');
  assert.ok((await client().rpc('admin_people')).error, 'a visitor reads nothing');
  assert.equal((await client().from('people').select('id')).data?.length ?? 0, 0);
  assert.ok((await c.from('people').update({ full_name: 'x' }).eq('id', me.person.id).select()).error, 'tables are changed by commands only');
  assert.ok((await c.auth.admin.listUsers()).error, 'a person is no login administrator');
  step('rules of the database');

  const added = await command(c, 'person.add', { full_name: 'Check Worker', email: 'worker@example.test', role_code: 'EMP', scope_type: 'company' });
  const link = good(await admin.auth.admin.generateLink({ type: 'invite', email: 'worker@example.test' }), 'worker link');
  good(await admin.rpc('admin_link_person', { p_person: added.person_id, p_auth_user: link.user.id, p_actor: me.person.id }), 'link worker');
  const w = client();
  good(await w.auth.verifyOtp({ type: 'invite', token_hash: link.properties.hashed_token }), 'worker signs in'); good(await w.auth.updateUser({ password: PASSWORD }), 'worker password');
  assert.ok((await w.rpc('admin_note_backup', { p_actor: added.person_id })).error, 'an employee takes no backup');
  assert.ok((await admin.rpc('admin_note_backup', { p_actor: added.person_id })).error, 'not even when the server is asked');
  step('a manager adds a user');

  const bytes = Buffer.from(TEXT);
  const begun = await command(c, 'document.begin_upload', { filename: NOTE, size_bytes: bytes.length, mime_type: 'text/plain', sha256: createHash('sha256').update(bytes).digest('hex') });
  const form = new Blob([bytes], { type: 'text/plain' });
  assert.ok((await w.storage.from(begun.bucket).upload(begun.path, form)).error, 'nobody uploads in the place of another');
  good(await c.storage.from(begun.bucket).upload(begun.path, form, { upsert: false, contentType: 'text/plain' }), 'upload');
  assert.ok((await c.storage.from(begun.bucket).upload(begun.path, form)).error, 'a stored file is never replaced');
  await command(c, 'document.register', { title: 'Backup check', filing_class: 'FILE.C06', kind: 'incoming', file_ids: [begun.file_id] });
  const signed = good(await c.storage.from(begun.bucket).createSignedUrl(begun.path, 60, { download: NOTE }), 'signed link').signedUrl;
  assert.equal(await (await fetch(signed)).text(), TEXT);
  assert.equal((await fetch(signed.replace('token=', 'token=x'))).status, 400);
  assert.equal((await fetch(`${url}/storage/v1/object/${begun.bucket}/${begun.path}`, { headers: { apikey: keys.anon } })).status, 401);
  assert.equal(await good(await admin.storage.from(begun.bucket).download(begun.path), 'worker reads').text(), TEXT);
  step('files');

  const factor = good(await c.auth.mfa.enroll({ factorType: 'totp', issuer: 'Luxurycon', friendlyName: 'Check' }), 'enroll');
  good(await c.auth.mfa.challengeAndVerify({ factorId: factor.id, code: totp(factor.totp.secret) }), 'code');
  assert.equal(good(await c.rpc('whoami'), 'whoami').is_mgt, true);
  assert.equal(good(await (await signIn('burook@example.test')).rpc('whoami'), 'whoami').needs_code, true, 'the password alone is not enough any more');
  step('two-step sign-in');

  for (let n = 0; n < 10; n += 1) await client().auth.signInWithPassword({ email: 'samuel@example.test', password: 'wrong' });
  assert.equal((await client().auth.signInWithPassword({ email: 'samuel@example.test', password: PASSWORD })).error?.status, 429);
  step('guessing is stopped');
  good(await admin.rpc('worker_tick'), 'worker round'); step('worker round');

  good(await admin.rpc('admin_note_backup', { p_actor: me.person.id }), 'note the backup');
  assert.equal((await fetch(`${url}/backup`, { method: 'POST', headers: { authorization: `Bearer ${keys.anon}` } })).status, 403);
  const r = await fetch(`${url}/backup`, { method: 'POST', headers: { authorization: `Bearer ${keys.service}` } });
  assert.equal(r.status, 200, r.ok ? '' : await r.text());
  await pipeline(Readable.fromWeb(r.body), createWriteStream(file));
  writeFileSync(`${file}.json`, JSON.stringify({ counts: await counts(), path: begun.path, bucket: begun.bucket }));
  step(`backup, ${Math.round(statSync(file).size / 1024)} KB`);
  assert.equal((await fetch(`${url}/restore`, { method: 'PUT', headers: { authorization: `Bearer ${keys.service}` }, body: 'x' })).status, 403);
  step('restoring is switched off');
} else {
  const put = (content) => fetch(`${url}/restore`, { method: 'PUT', headers: { authorization: `Bearer ${keys.service}` }, body: content, duplex: 'half' });
  const whole = readFileSync(file);
  assert.equal((await put(whole.subarray(0, whole.length - 3000))).status, 400);
  assert.equal((await fetch(`${url}/healthz`)).status, 200);
  step('a broken backup is refused and changes nothing');
  const r = await put(Readable.toWeb(createReadStream(file)));
  assert.equal(r.status, 200, await r.text());
  await new Promise((x) => setTimeout(x, 3000)); await up();
  const before = JSON.parse(readFileSync(`${file}.json`, 'utf8'));
  assert.deepEqual(await counts(), before.counts); step('every record is back');
  const c = await signIn('worker@example.test');
  assert.equal(good(await c.rpc('whoami'), 'whoami').person.full_name ?? good(await c.rpc('whoami'), 'whoami').person.name, 'Check Worker');
  assert.equal(good(await (await signIn('burook@example.test')).rpc('whoami'), 'whoami').needs_code, true);
  step('logins, passwords and two-step sign-in are back');
  assert.equal(await good(await admin.storage.from(before.bucket).download(before.path), 'file').text(), TEXT); step('files are back');
}
process.exit(0);
