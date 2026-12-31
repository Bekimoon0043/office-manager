// Test database: an in-process PostgreSQL (PGlite) with the minimal Supabase surface the
// migrations rely on (roles, auth.uid(), storage tables), then every migration in order.
//
// Calls made through `as(person)` run as the `authenticated` role with that person's JWT
// subject, exactly like a browser session through PostgREST, so RLS and grants are exercised.
import { PGlite } from '@electric-sql/pglite';
import { existsSync, readFileSync, readdirSync, renameSync, writeFileSync } from 'node:fs';
import { tmpdir } from 'node:os';
import { resolve, dirname } from 'node:path';
import { fileURLToPath } from 'node:url';
import { createHash, randomUUID } from 'node:crypto';

const root = resolve(dirname(fileURLToPath(import.meta.url)), '..', '..');
const migrationsDir = resolve(root, 'supabase', 'migrations');

const SHIM = `
create role anon nologin;
create role authenticated nologin;
create role service_role nologin bypassrls;
create schema auth;
create table auth.users (id uuid primary key default gen_random_uuid(), email text unique, created_at timestamptz default now());
create function auth.uid() returns uuid language sql stable as $$
  select nullif(nullif(current_setting('request.jwt.claims', true), '')::jsonb ->> 'sub', '')::uuid
$$;
create function auth.jwt() returns jsonb language sql stable as $$
  select coalesce(nullif(current_setting('request.jwt.claims', true), '')::jsonb, '{}'::jsonb)
$$;
create table auth.mfa_factors (id uuid primary key default gen_random_uuid(), user_id uuid not null references auth.users(id), status text not null default 'unverified');
grant usage on schema auth to anon, authenticated, service_role;
grant execute on function auth.uid(), auth.jwt() to anon, authenticated, service_role;
create schema storage;
create table storage.buckets (id text primary key, name text not null, public boolean default false, file_size_limit bigint);
create table storage.objects (id uuid primary key default gen_random_uuid(), bucket_id text references storage.buckets(id),
  name text, owner uuid, created_at timestamptz default now(), unique (bucket_id, name));
alter table storage.objects enable row level security;
grant usage on schema storage to authenticated, service_role;
grant select, insert, update, delete on storage.objects to authenticated, service_role;
grant usage on schema public to anon, authenticated, service_role;
-- A Supabase project hands every new object in public to these roles. The migrations must take that back.
alter default privileges in schema public grant all on tables to anon, authenticated, service_role;
alter default privileges in schema public grant all on sequences to anon, authenticated, service_role;
alter default privileges in schema public grant all on functions to anon, authenticated, service_role;
create publication supabase_realtime;
`;

export function migrationFiles() {
  return readdirSync(migrationsDir).filter((f) => f.endsWith('.sql')).sort();
}

/**
 * A fresh database with every migration applied. The migrated state is kept in the temporary
 * folder under a hash of the migration files, so any change to a migration builds it again.
 */
export async function createDb() {
  const hash = createHash('sha256').update(SHIM);
  for (const file of migrationFiles()) hash.update(file).update(readFileSync(resolve(migrationsDir, file)));
  const saved = resolve(tmpdir(), `office-test-db-${hash.digest('hex').slice(0, 24)}.tar`);
  if (existsSync(saved)) {
    const pg = new PGlite({ loadDataDir: new Blob([readFileSync(saved)]) });
    await pg.waitReady;
    return new Db(pg);
  }
  const pg = new PGlite();
  await pg.exec(SHIM);
  for (const file of migrationFiles()) {
    try {
      await pg.exec(readFileSync(resolve(migrationsDir, file), 'utf8'));
    } catch (e) {
      e.message = `${file}: ${e.message}`;
      throw e;
    }
  }
  const part = `${saved}.${randomUUID()}`;
  writeFileSync(part, Buffer.from(await (await pg.dumpDataDir('none')).arrayBuffer()));
  renameSync(part, saved);
  return new Db(pg);
}

export class Db {
  constructor(pg) {
    this.pg = pg;
    this.people = {};
  }

  /** Superuser query (test setup and assertions on stored state). */
  async q(sql, params = []) {
    return (await this.pg.query(sql, params)).rows;
  }
  async one(sql, params = []) {
    return (await this.q(sql, params))[0];
  }
  async val(sql, params = []) {
    const row = await this.one(sql, params);
    return row ? Object.values(row)[0] : undefined;
  }

  /** Run fn inside a transaction as the given database role and JWT subject. */
  async session(role, authUserId, fn, extra = {}) {
    return this.pg.transaction(async (tx) => {
      await tx.query(`select set_config('request.jwt.claims', $1, true)`, [JSON.stringify(authUserId ? { sub: authUserId, role, ...extra } : { role })]);
      await tx.exec(`set local role ${role}`);
      return fn(tx);
    });
  }

  /** A signed-in employee. */
  as(person) {
    const p = typeof person === 'string' ? this.people[person] : person;
    if (!p) throw new Error(`Unknown test person: ${person}`);
    const db = this;
    return {
      person: p,
      /** public.command(); returns the result object ({ok, ...}). */
      async cmd(operation, payload = {}, commandId = randomUUID()) {
        return db.session('authenticated', p.auth, async (tx) => {
          const r = await tx.query('select public.command($1, $2, $3::jsonb) as r', [commandId, operation, JSON.stringify(payload)]);
          return r.rows[0].r;
        });
      },
      /** Like cmd, but throws when the command is refused. */
      async ok(operation, payload = {}, commandId = randomUUID()) {
        const r = await this.cmd(operation, payload, commandId);
        if (!r.ok) throw new Error(`${operation} refused for ${p.name}: ${r.code} - ${r.message}`);
        return r;
      },
      async rpc(fn, args = []) {
        return db.session('authenticated', p.auth, async (tx) => {
          // positional array, or an object of named arguments (as supabase-js sends them)
          const names = Array.isArray(args) ? null : Object.keys(args);
          const values = names ? names.map((k) => args[k]) : args;
          const ph = values.map((_, i) => (names ? `${names[i]} => $${i + 1}` : `$${i + 1}`)).join(', ');
          const r = await tx.query(`select public.${fn}(${ph}) as r`, values.map((a) => (a !== null && typeof a === 'object' ? JSON.stringify(a) : a)));
          return r.rows[0].r;
        });
      },
      async q(sql, params = []) {
        return db.session('authenticated', p.auth, async (tx) => (await tx.query(sql, params)).rows);
      },
    };
  }

  anon() {
    const db = this;
    return {
      async q(sql, params = []) {
        return db.session('anon', null, async (tx) => (await tx.query(sql, params)).rows);
      },
    };
  }

  service() {
    const db = this;
    return {
      async q(sql, params = []) {
        return db.session('service_role', null, async (tx) => (await tx.query(sql, params)).rows);
      },
    };
  }

  /** Link the seeded managers to logins. Returns { burook, samuel }. */
  async linkManagers() {
    for (const [key, ref] of [['burook', 'LC-E-0001'], ['samuel', 'LC-E-0002']]) {
      const auth = randomUUID();
      await this.q('insert into auth.users (id, email) values ($1, $2)', [auth, `${key}@example.test`]);
      const row = await this.one('select id, full_name from public.people where employee_ref = $1', [ref]);
      await this.q('select public.admin_link_person($1, $2)', [row.id, auth]);
      this.people[key] = { id: row.id, auth, name: row.full_name, key };
    }
    return this.people;
  }

  /**
   * Create an active employee with a login through the real commands (person.save by a manager,
   * login link by the service function) and optional role grants through ACT.A05.
   * roles: [{ role, scope_type?, project_id?, division? }]
   */
  async addPerson(key, fullName, { division = 'EMH', roles = [], by = 'burook', approver = 'samuel' } = {}) {
    const divisionId = await this.val('select id from public.divisions where code = $1', [division]);
    const r = await this.as(by).ok('person.save', { full_name: fullName, email: `${key}@example.test`, primary_division_id: divisionId });
    const id = r.person_id ?? r.id;
    await this.as(by).ok('person.set_status', { person_id: id, status: 'active' });
    const auth = randomUUID();
    await this.q('insert into auth.users (id, email) values ($1, $2)', [auth, `${key}@example.test`]);
    await this.q('select public.admin_link_person($1, $2)', [id, auth]);
    this.people[key] = { id, auth, name: fullName, key };
    for (const g of roles) await this.grantRole(key, g, { by, approver });
    return this.people[key];
  }

  /** ACT.A05: one manager requests, the other manager decides. */
  async grantRole(key, grant, { by = 'burook', approver = 'samuel' } = {}) {
    const payload = { person_id: this.people[key].id, role_code: grant.role, scope_type: grant.scope_type ?? 'company', reason: 'Test staffing' };
    if (grant.division) payload.division_id = await this.val('select id from public.divisions where code = $1', [grant.division]);
    if (grant.project_id) payload.project_id = grant.project_id;
    if (grant.process_id) payload.process_id = grant.process_id;
    if (grant.mandate_ref) payload.mandate_ref = grant.mandate_ref;
    if (payload.division_id && !grant.scope_type) payload.scope_type = 'division';
    if (payload.project_id && !grant.scope_type) payload.scope_type = 'project';
    const r = await this.as(by).ok('role.request_grant', payload);
    await this.decideAll(r.request_id, approver);
    return r;
  }

  async gates(requestId) {
    return this.q('select * from public.approval_gates where request_id = $1 order by seq, slot, requirement', [requestId]);
  }
  async request(requestId) {
    return this.one('select * from public.approval_requests where id = $1', [requestId]);
  }

  /** Decide one gate as a person. Returns the command result (not thrown). */
  async decide(gateId, person, outcome = 'approve', extra = {}) {
    const g = await this.one('select g.*, r.subject_revision from public.approval_gates g join public.approval_requests r on r.id = g.request_id where g.id = $1', [gateId]);
    return this.as(person).cmd('approval.decide', { gate_id: gateId, expected_revision: g.subject_revision, outcome, reason: extra.reason ?? (outcome === 'approve' ? null : 'Test reason'), extra });
  }

  /** Approve every pending gate of a request with the first listed person able to decide it. */
  async decideAll(requestId, ...persons) {
    for (let guard = 0; guard < 12; guard++) {
      const pending = await this.q(`select id from public.approval_gates where request_id = $1 and state = 'pending' order by seq`, [requestId]);
      if (!pending.length) break;
      let progressed = false;
      for (const g of pending) {
        for (const p of persons) {
          const r = await this.decide(g.id, p);
          if (r.ok) { progressed = true; break; }
        }
      }
      if (!progressed) {
        const why = [];
        for (const g of pending) for (const p of persons) why.push(`${p}: ${(await this.decide(g.id, p)).message}`);
        throw new Error(`No listed person could decide request ${requestId}: ${why.join(' | ')}`);
      }
    }
    return this.request(requestId);
  }

  /** Register a document with one stored file. Returns { document_id, revision_id }. */
  async addDocument(person, { title, class_code, project_id = null, process_id = null, kind = 'incoming', submit = false }) {
    const a = this.as(person);
    const up = await a.ok('document.begin_upload', { filename: `${title}.pdf`, size_bytes: 1024, mime_type: 'application/pdf' });
    // the browser uploads to storage with the same session; the insert policy is exercised here
    await a.q(`insert into storage.objects (bucket_id, name) values ($1, $2)`, [up.bucket, up.path]);
    const r = await a.ok('document.register', { title, filing_class: class_code, project_id, process_id, kind, file_ids: [up.file_id] });
    if (submit) await a.ok('document.submit', { revision_id: r.revision_id, ...submit });
    return r;
  }

  async close() {
    await this.pg.close();
  }
}
