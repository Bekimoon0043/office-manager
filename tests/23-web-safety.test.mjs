import { test, after } from 'node:test';
import assert from 'node:assert/strict';
import { readFileSync, readdirSync } from 'node:fs';
import { createDb } from './helpers/db.mjs';
import { safePath } from '../lib/safe-path.ts';
import { contentPolicy } from '../lib/content-policy.ts';

const opened = [];
const open = async () => { const db = await createDb(); opened.push(db); return db; };
after(async () => { for (const db of opened) await db.close(); });

test('after sign-in a person stays on the platform, whatever the address says', () => {
  for (const bad of ['//evil.example', '/\\evil.example', '/\t/evil.example', '/\n//evil.example', 'https://evil.example', 'javascript:alert(1)', '/..//evil.example', '/login', '/login/verify', '/auth/callback', '', null, undefined, 5]) assert.equal(safePath(bad), '/', String(bad));
  for (const good of ['/', '/tasks', '/tasks?view=mine#top', '/reports/log?day=2026-12-30', '/loginhelp']) assert.equal(safePath(good), good);
});

test('scripts run only with the mark of the answer, and no other site may frame the platform', () => {
  const p = contentPolicy('abc', 'https://ref.supabase.co', false);
  assert.match(p, /script-src 'self' 'nonce-abc' 'strict-dynamic';/);
  assert.doesNotMatch(p.split(';').find((x) => x.includes('script-src')), /unsafe/);
  for (const part of ["frame-ancestors 'none'", "object-src 'none'", "base-uri 'none'", 'wss://ref.supabase.co', 'upgrade-insecure-requests']) assert.ok(p.includes(part), part);
});

test('the setup files for the SQL editor hold exactly the migrations, in order', () => {
  const dir = new URL('../supabase/', import.meta.url), read = (f) => readFileSync(new URL(f, dir), 'utf8');
  const all = readdirSync(new URL('setup/', dir)).sort().map((f) => read(`setup/${f}`)).join('\n');
  let at = 0;
  for (const f of readdirSync(new URL('migrations/', dir)).sort()) {
    const i = all.indexOf(read(`migrations/${f}`).trimEnd(), at);
    assert.ok(i >= at, `${f} is missing or changed. Run npm run db:setup-sql`); at = i;
    if (f > '20261228005201') assert.ok(read(`updates/${f}`).includes(read(`migrations/${f}`).trimEnd()), `The update file for ${f} is missing or changed`);
  }
});

test('the platform operator cannot open the login of a manager; another manager can', async () => {
  const db = await open();
  const person = async (ref) => (await db.q(`select id from public.people where employee_ref = $1`, [ref]))[0].id;
  const [a, b] = [await person('LC-E-0001'), await person('LC-E-0002')];
  const it = (await db.q(`insert into public.people (employee_ref, full_name, status) values ('LC-E-0900', 'Operator', 'active') returning id`))[0].id;
  await db.q(`insert into public.role_assignments (person_id, role_code, scope_type) values ($1, 'IT', 'company')`, [it]);
  for (const kind of ['link', 'two_step_removed']) await assert.rejects(db.q('select public.admin_note_login_action($1, $2, $3)', [a, it, kind]), /Only another manager/);
  await db.q(`select public.admin_note_login_action($1, $2, 'link')`, [a, b]);
});

test('a person with a second step but no code yet is told so, and sees nothing', async () => {
  const db = await open();
  const uid = (await db.q(`insert into auth.users (email) values ('x@example.test') returning id`))[0].id;
  await db.q(`update public.people set auth_user_id = $1 where employee_ref = 'LC-E-0001'`, [uid]);
  const who = (aal) => db.session('authenticated', uid, async (tx) => (await tx.query('select public.whoami() w')).rows[0].w, { aal });
  assert.equal((await who('aal1')).two_step, false);
  await db.q(`insert into auth.mfa_factors (user_id, status) values ($1, 'verified')`, [uid]);
  const half = await who('aal1'); assert.equal(half.person, null); assert.equal(half.needs_code, true);
  const full = await who('aal2'); assert.equal(full.two_step, true); assert.ok(full.person.id);
});
