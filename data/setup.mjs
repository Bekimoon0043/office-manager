// Prepares a PostgreSQL database for the platform: roles, the login and file tables, then the migrations.
// Safe to run at every start: finished steps are skipped.
import { createHmac } from 'node:crypto';
import { readFileSync, readdirSync } from 'node:fs';
import { resolve } from 'node:path';

const LOCK = 7201250;
/** Passwords of the two technical database roles. They follow from the secret, so nobody has to keep them. */
export const rolePassword = (secret, role) => createHmac('sha256', secret).update(`database-role:${role}`).digest('hex');

export const ROLES = (secret) => `
do $$ begin
  if not exists (select 1 from pg_roles where rolname = 'anon') then create role anon nologin noinherit; end if;
  if not exists (select 1 from pg_roles where rolname = 'authenticated') then create role authenticated nologin noinherit; end if;
  if not exists (select 1 from pg_roles where rolname = 'service_role') then create role service_role nologin noinherit bypassrls; end if;
  if not exists (select 1 from pg_roles where rolname = 'authenticator') then create role authenticator login noinherit; end if;
  if not exists (select 1 from pg_roles where rolname = 'supabase_auth_admin') then create role supabase_auth_admin login noinherit createrole; end if;
  if not exists (select 1 from pg_roles where rolname = 'postgres') then create role postgres nologin; end if;
end $$;
alter role authenticator with password '${rolePassword(secret, 'authenticator')}';
alter role supabase_auth_admin with password '${rolePassword(secret, 'supabase_auth_admin')}';
alter role supabase_auth_admin set search_path = 'auth';
alter role authenticated set statement_timeout = '30s';
alter role anon set statement_timeout = '5s';
grant anon, authenticated, service_role to authenticator;
`;

const BEFORE_LOGINS = `
create schema if not exists auth authorization supabase_auth_admin;
do $$ begin execute format('grant create on database %I to supabase_auth_admin', current_database()); end $$;
`;

const AFTER_LOGINS = `
create or replace function auth.jwt() returns jsonb language sql stable as $$
  select coalesce(nullif(current_setting('request.jwt.claims', true), '')::jsonb, '{}'::jsonb)
$$;
create or replace function auth.uid() returns uuid language sql stable as $$
  select nullif(nullif(current_setting('request.jwt.claims', true), '')::jsonb ->> 'sub', '')::uuid
$$;
grant usage on schema auth to anon, authenticated, service_role;
grant execute on function auth.uid(), auth.jwt() to anon, authenticated, service_role;

create schema if not exists storage;
create table if not exists storage.buckets (id text primary key, name text not null, public boolean default false, file_size_limit bigint);
create table if not exists storage.objects (
  id uuid primary key default gen_random_uuid(), bucket_id text not null references storage.buckets(id), name text not null,
  owner uuid, mime_type text, size_bytes bigint, created_at timestamptz not null default now(), unique (bucket_id, name));
alter table storage.objects enable row level security;
alter table storage.buckets enable row level security;
grant usage on schema storage to authenticated, service_role;
grant select, insert on storage.objects to authenticated, service_role;
grant usage on schema public to anon, authenticated, service_role;
alter default privileges in schema public grant all on tables to anon, authenticated, service_role;
alter default privileges in schema public grant all on sequences to anon, authenticated, service_role;
alter default privileges in schema public grant all on functions to anon, authenticated, service_role;
create schema if not exists supabase_migrations;
create table if not exists supabase_migrations.schema_migrations (version text not null primary key, statements text[], name text);
`;

/** `migrateLogins` runs the login server's own migrations. They must exist before ours refer to them. */
export async function setup(client, { secret, folder, migrateLogins, log }) {
  await client.query('select pg_advisory_lock($1)', [LOCK]);
  try {
    await client.query(ROLES(secret));
    await client.query(BEFORE_LOGINS);
    await migrateLogins();
    await client.query(AFTER_LOGINS);
    const done = new Set((await client.query('select version from supabase_migrations.schema_migrations')).rows.map((r) => r.version));
    for (const file of readdirSync(folder).filter((f) => f.endsWith('.sql')).sort()) {
      const version = file.split('_')[0], name = file.slice(file.indexOf('_') + 1, -4);
      if (done.has(version)) continue;
      await client.query('begin');
      try {
        await client.query(readFileSync(resolve(folder, file), 'utf8'));
        await client.query('insert into supabase_migrations.schema_migrations (version, name) values ($1, $2)', [version, name]);
        await client.query('commit');
      } catch (e) {
        await client.query('rollback');
        throw new Error(`Migration ${file}: ${e.message}`);
      }
      log(`migration ${file}`);
    }
  } finally {
    await client.query('select pg_advisory_unlock($1)', [LOCK]);
  }
}
