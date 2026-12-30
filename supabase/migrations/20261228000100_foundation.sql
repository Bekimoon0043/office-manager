-- Luxurycon Enterprise Management Platform
-- 0001 Foundation: identity (M01), shared infrastructure (M12)
--
-- Conventions used by every migration:
--   * Business tables live in `public`. Internal helpers live in `app`, which is not exposed by the API.
--   * Signed-in users may only SELECT (filtered by RLS). Every change goes through public.command(),
--     which resolves the acting person on the server (Vol 03 p.10, Vol 15 p.7).
--   * Rows are never hard-deleted. History is appended to public.events.
--   * Text + CHECK is used instead of enums so that later volumes can extend value sets with a migration
--     that does not rewrite tables.

create schema if not exists app;
revoke all on schema app from public;
-- A new Supabase project opens every new object in public to its API roles. Closed from the first table on;
-- the security migration grants exactly what is needed.
alter default privileges in schema public revoke all on tables from anon, authenticated;
alter default privileges in schema public revoke all on sequences from anon, authenticated;
alter default privileges in schema public revoke execute on functions from public, anon, authenticated;
grant usage on schema app to authenticated, service_role;

-- ---------------------------------------------------------------------------------------------
-- Errors. A business refusal is SQLSTATE P0001 with a stable reason code in DETAIL (Vol 03 p.10).
-- ---------------------------------------------------------------------------------------------
-- A number as people write it: 60, 2.5. Never 60.0000.
create or replace function app.num_text(p numeric)
returns text language sql immutable set search_path = '' as $$ select trim_scale(p)::text $$;

create or replace function app.fail(p_code text, p_message text)
returns void language plpgsql set search_path = '' as $$
begin
  raise exception '%', p_message using errcode = 'P0001', detail = p_code;
end $$;

create or replace function app.touch_updated_at()
returns trigger language plpgsql set search_path = '' as $$
begin
  new.updated_at := now();
  return new;
end $$;

create or replace function app.block_mutation()
returns trigger language plpgsql set search_path = '' as $$
begin
  raise exception 'History rows are append-only (%).', tg_table_name using errcode = 'P0001', detail = 'immutable';
end $$;

-- ---------------------------------------------------------------------------------------------
-- Company and organisation (Vol 01 p.2)
-- ---------------------------------------------------------------------------------------------
create table public.companies (
  id          uuid primary key default gen_random_uuid(),
  code        text not null unique,
  name        text not null,
  timezone    text not null default 'Africa/Addis_Ababa',
  created_at  timestamptz not null default now()
);

create or replace function app.company_id()
returns uuid language sql stable security definer set search_path = '' as $$
  select id from public.companies order by created_at limit 1
$$;

create table public.divisions (
  id          uuid primary key default gen_random_uuid(),
  company_id  uuid not null default app.company_id() references public.companies(id),
  code        text not null unique,
  name        text not null,
  kind        text not null check (kind in ('division', 'shared_function', 'management')),
  work_owned  text,
  is_active   boolean not null default true,
  created_at  timestamptz not null default now()
);

-- A person is a permanent identity. The login (auth.users) and role assignments are separate
-- records so that ending a role removes access while earlier decisions stay under the person.
create table public.people (
  id                  uuid primary key default gen_random_uuid(),
  company_id          uuid not null default app.company_id() references public.companies(id),
  auth_user_id        uuid unique references auth.users(id) on delete set null,
  employee_ref        text not null unique,
  full_name           text not null,
  email               text,
  phone               text,
  job_title           text,
  primary_division_id uuid references public.divisions(id),
  status              text not null default 'pending'
                        check (status in ('pending', 'active', 'suspended', 'departed')),
  is_service_account  boolean not null default false,
  created_by          uuid references public.people(id),
  created_at          timestamptz not null default now(),
  updated_at          timestamptz not null default now(),
  deactivated_at      timestamptz
);
create unique index people_email_key on public.people (lower(email)) where email is not null;
create index people_division_idx on public.people (primary_division_id);
create index people_status_idx on public.people (status);
create trigger people_touch before update on public.people
  for each row execute function app.touch_updated_at();

-- Role catalogue (Vol 02 p.2-3). Codes describe duties. They do not create posts.
create table public.roles (
  code           text primary key,
  name           text not null,
  responsibility text not null,
  boundary       text not null,
  is_service     boolean not null default false,
  sort_order     int not null default 100
);

-- Company processes: the "company function" a non-project task or report belongs to (Vol 01 p.5, Vol 15 p.5).
create table public.processes (
  id          uuid primary key default gen_random_uuid(),
  company_id  uuid not null default app.company_id() references public.companies(id),
  code        text not null unique,
  name        text not null,
  description text,
  owner_id    uuid references public.people(id),
  backup_id   uuid references public.people(id),
  division_id uuid references public.divisions(id),
  is_active   boolean not null default true,
  created_at  timestamptz not null default now(),
  updated_at  timestamptz not null default now()
);
create index processes_owner_idx on public.processes (owner_id);
create trigger processes_touch before update on public.processes
  for each row execute function app.touch_updated_at();

-- Scoped, time-limited role assignment (Vol 02 appointment form, p.15).
-- project_id gets its foreign key in the projects migration.
create table public.role_assignments (
  id               uuid primary key default gen_random_uuid(),
  company_id       uuid not null default app.company_id() references public.companies(id),
  person_id        uuid not null references public.people(id),
  role_code        text not null references public.roles(code),
  scope_type       text not null check (scope_type in ('company', 'division', 'project', 'process')),
  division_id      uuid references public.divisions(id),
  project_id       uuid,
  process_id       uuid references public.processes(id),
  duties           text,
  exclusions       text,
  mandate_ref      text,
  backup_person_id uuid references public.people(id),
  valid_from       timestamptz not null default now(),
  valid_until      timestamptz,                      -- exclusive end
  granted_by       uuid references public.people(id),
  approval_request_id uuid,
  revoked_at       timestamptz,
  revoked_by       uuid references public.people(id),
  revoke_reason    text,
  created_at       timestamptz not null default now(),
  constraint role_assignments_scope_ck check (
    (scope_type = 'company'  and division_id is null and project_id is null and process_id is null) or
    (scope_type = 'division' and division_id is not null and project_id is null and process_id is null) or
    (scope_type = 'project'  and project_id is not null and division_id is null and process_id is null) or
    (scope_type = 'process'  and process_id is not null and division_id is null and project_id is null)
  ),
  constraint role_assignments_period_ck check (valid_until is null or valid_until > valid_from)
);
create index role_assignments_person_idx on public.role_assignments (person_id, role_code);
create index role_assignments_project_idx on public.role_assignments (project_id) where project_id is not null;
create index role_assignments_division_idx on public.role_assignments (division_id) where division_id is not null;
create index role_assignments_role_idx on public.role_assignments (role_code, scope_type);

-- ---------------------------------------------------------------------------------------------
-- Identity helpers. All are STABLE SECURITY DEFINER with an explicit caller check so that they
-- can be used inside RLS policies without recursion.
-- ---------------------------------------------------------------------------------------------
create or replace function app.current_person_id()
returns uuid language sql stable security definer set search_path = '' as $$
  select p.id from public.people p
  where p.auth_user_id = (select auth.uid()) and p.status = 'active' and not p.is_service_account
$$;

create or replace function app.require_person()
returns uuid language plpgsql stable security definer set search_path = '' as $$
declare v uuid;
begin
  v := app.current_person_id();
  if v is null then
    perform app.fail('unauthenticated', 'Sign in with an active Luxurycon account.');
  end if;
  return v;
end $$;

-- A role counts only inside the scope it was granted for. A project role never combines with a
-- role on another project to create authority (Vol 02 p.4 rule 3, test T05).
create or replace function app.person_has_role(
  p_person uuid, p_role text, p_project uuid default null, p_division uuid default null,
  p_at timestamptz default now())
returns boolean language sql stable security definer set search_path = '' as $$
  select exists (
    select 1 from public.role_assignments ra
    join public.people pe on pe.id = ra.person_id and pe.status = 'active'
    where ra.person_id = p_person and ra.role_code = p_role
      and ra.revoked_at is null
      and ra.valid_from <= p_at and (ra.valid_until is null or ra.valid_until > p_at)
      and (ra.scope_type = 'company'
        or (ra.scope_type = 'project'  and p_project  is not null and ra.project_id  = p_project)
        or (ra.scope_type = 'division' and p_division is not null and ra.division_id = p_division))
  )
$$;

create or replace function app.person_has_any_role(
  p_person uuid, p_roles text[], p_project uuid default null, p_division uuid default null)
returns boolean language sql stable security definer set search_path = '' as $$
  select exists (
    select 1 from unnest(p_roles) r(code)
    where app.person_has_role(p_person, r.code, p_project, p_division)
  )
$$;

create or replace function app.i_have_role(p_role text)
returns boolean language sql stable security definer set search_path = '' as $$
  select app.person_has_role(app.current_person_id(), p_role)
$$;

create or replace function app.i_have_any_role(p_roles text[])
returns boolean language sql stable security definer set search_path = '' as $$
  select app.person_has_any_role(app.current_person_id(), p_roles)
$$;

create or replace function app.people_with_role(p_role text, p_project uuid default null, p_division uuid default null)
returns setof uuid language sql stable security definer set search_path = '' as $$
  select distinct ra.person_id from public.role_assignments ra
  join public.people pe on pe.id = ra.person_id and pe.status = 'active' and not pe.is_service_account
  where ra.role_code = p_role and ra.revoked_at is null
    and ra.valid_from <= now() and (ra.valid_until is null or ra.valid_until > now())
    and (ra.scope_type = 'company'
      or (ra.scope_type = 'project'  and p_project  is not null and ra.project_id  = p_project)
      or (ra.scope_type = 'division' and p_division is not null and ra.division_id = p_division))
$$;

create or replace function app.person_name(p_person uuid)
returns text language sql stable security definer set search_path = '' as $$
  select full_name from public.people where id = p_person
$$;

create or replace function app.bot_id()
returns uuid language sql stable security definer set search_path = '' as $$
  select id from public.people where is_service_account and employee_ref = 'BOT' limit 1
$$;

-- ---------------------------------------------------------------------------------------------
-- Policy settings. Every proposed or open rule from the specification is configurable and
-- carries its status and source decision id (Vol 01 p.1 "How to read this draft").
-- ---------------------------------------------------------------------------------------------
create table public.policy_settings (
  key         text primary key,
  value       jsonb not null,
  description text not null,
  status      text not null check (status in ('confirmed', 'proposed', 'open')),
  source_ref  text,
  version     int not null default 1,
  updated_by  uuid references public.people(id),
  updated_at  timestamptz not null default now()
);

create table public.policy_setting_history (
  id          bigint generated always as identity primary key,
  key         text not null references public.policy_settings(key),
  version     int not null,
  value       jsonb not null,
  status      text not null,
  changed_by  uuid references public.people(id),
  approval_request_id uuid,
  reason      text,
  changed_at  timestamptz not null default now()
);
create index policy_setting_history_key_idx on public.policy_setting_history (key, version);

create or replace function app.policy(p_key text)
returns jsonb language sql stable security definer set search_path = '' as $$
  select value from public.policy_settings where key = p_key
$$;

create or replace function app.policy_bool(p_key text, p_default boolean default false)
returns boolean language sql stable security definer set search_path = '' as $$
  select coalesce((select (value #>> '{}')::boolean from public.policy_settings where key = p_key), p_default)
$$;

create or replace function app.policy_int(p_key text, p_default int)
returns int language sql stable security definer set search_path = '' as $$
  select coalesce((select (value #>> '{}')::int from public.policy_settings where key = p_key), p_default)
$$;

create or replace function app.policy_text(p_key text, p_default text)
returns text language sql stable security definer set search_path = '' as $$
  select coalesce((select value #>> '{}' from public.policy_settings where key = p_key), p_default)
$$;

-- ---------------------------------------------------------------------------------------------
-- Readable references (Vol 04 p.3). Numbers are allocated centrally, once, and never reused.
-- ---------------------------------------------------------------------------------------------
create table public.reference_sequences (
  kind       text not null,
  year       int  not null default 0,
  last_value bigint not null default 0,
  primary key (kind, year)
);

create or replace function app.next_ref(p_kind text, p_prefix text, p_width int, p_by_year boolean default false)
returns text language plpgsql security definer set search_path = '' as $$
declare
  v_year int := case when p_by_year
    then extract(year from (now() at time zone 'Africa/Addis_Ababa'))::int else 0 end;
  v_next bigint;
begin
  insert into public.reference_sequences as s (kind, year, last_value)
  values (p_kind, v_year, 1)
  on conflict (kind, year) do update set last_value = s.last_value + 1
  returning last_value into v_next;
  if p_by_year then
    return p_prefix || '-' || v_year::text || '-' || lpad(v_next::text, p_width, '0');
  end if;
  return p_prefix || '-' || lpad(v_next::text, p_width, '0');
end $$;

-- ---------------------------------------------------------------------------------------------
-- Command log: one business action is saved exactly once (Vol 15 p.7).
-- ---------------------------------------------------------------------------------------------
create table public.command_log (
  actor_id     uuid not null references public.people(id),
  command_id   uuid not null,
  operation    text not null,
  request_hash text not null,
  result       jsonb,
  created_at   timestamptz not null default now(),
  completed_at timestamptz,
  primary key (actor_id, command_id)
);

-- Refusals are logged separately from business history (Vol 03 p.10, Vol 02 T13).
create table public.refusal_log (
  id          bigint generated always as identity primary key,
  actor_id    uuid references public.people(id),
  operation   text not null,
  code        text not null,
  message     text,
  subject     jsonb,
  occurred_at timestamptz not null default now()
);
create index refusal_log_actor_idx on public.refusal_log (actor_id, occurred_at desc);
create trigger refusal_log_immutable before update or delete on public.refusal_log
  for each row execute function app.block_mutation();

-- ---------------------------------------------------------------------------------------------
-- Events: immutable history for every subject (Vol 03 p.10 "Minimum event record", Vol 15 p.17).
-- ---------------------------------------------------------------------------------------------
create table public.events (
  id             uuid primary key default gen_random_uuid(),
  seq            bigint generated always as identity,
  company_id     uuid not null default app.company_id() references public.companies(id),
  occurred_at    timestamptz not null default now(),
  actor_id       uuid references public.people(id),
  effective_role text,
  on_behalf_of   uuid references public.people(id),      -- original holder when acting as cover
  action         text not null,                           -- W05, G06, D06, ACT.P03 ...
  subject_type   text not null,
  subject_id     uuid not null,
  subject_ref    text,
  project_id     uuid,
  from_state     text,
  to_state       text,
  revision       int,
  reason         text,
  command_id     uuid,
  policy_version text,
  details        jsonb not null default '{}'::jsonb
);
create index events_subject_idx on public.events (subject_type, subject_id, seq);
create index events_project_idx on public.events (project_id, seq) where project_id is not null;
create index events_actor_idx on public.events (actor_id, seq);
create index events_action_time_idx on public.events (action, occurred_at);
create trigger events_immutable before update or delete on public.events
  for each row execute function app.block_mutation();

create or replace function app.log_event(
  p_actor uuid, p_action text, p_subject_type text, p_subject_id uuid, p_subject_ref text,
  p_project uuid default null, p_from text default null, p_to text default null,
  p_revision int default null, p_reason text default null, p_details jsonb default '{}'::jsonb,
  p_effective_role text default null, p_on_behalf_of uuid default null)
returns uuid language plpgsql security definer set search_path = '' as $$
declare v_id uuid;
begin
  insert into public.events (actor_id, effective_role, on_behalf_of, action, subject_type, subject_id,
    subject_ref, project_id, from_state, to_state, revision, reason, command_id, policy_version, details)
  values (p_actor, p_effective_role, p_on_behalf_of, p_action, p_subject_type, p_subject_id,
    p_subject_ref, p_project, p_from, p_to, p_revision, nullif(p_reason, ''),
    nullif(current_setting('app.command_id', true), '')::uuid,
    app.policy_text('platform.policy_version', 'R0.1'), coalesce(p_details, '{}'::jsonb))
  returning id into v_id;
  return v_id;
end $$;

-- ---------------------------------------------------------------------------------------------
-- Inbox: one durable entry per open action. Push is only a delivery channel (Vol 12 p.17).
-- Titles are generic so that nothing sensitive reaches a lock screen.
-- ---------------------------------------------------------------------------------------------
create table public.inbox_items (
  id           uuid primary key default gen_random_uuid(),
  recipient_id uuid not null references public.people(id),
  kind         text not null check (kind in ('action', 'decision', 'alert', 'reminder', 'escalation', 'info')),
  title        text not null,
  body         text,
  subject_type text,
  subject_id   uuid,
  subject_ref  text,
  hint         text,              -- which step the item belongs to, used to retire it when the step changes
  due_at       timestamptz,
  state        text not null default 'open' check (state in ('open', 'read', 'resolved', 'withdrawn')),
  delivery_key text not null unique,
  created_at   timestamptz not null default now(),
  read_at      timestamptz,
  closed_at    timestamptz
);
create index inbox_recipient_idx on public.inbox_items (recipient_id, state, created_at desc);
create index inbox_subject_idx on public.inbox_items (subject_type, subject_id);

create table public.push_subscriptions (
  id          uuid primary key default gen_random_uuid(),
  person_id   uuid not null references public.people(id),
  endpoint    text not null unique,
  p256dh      text not null,
  auth_secret text not null,
  user_agent  text,
  created_at  timestamptz not null default now(),
  last_seen_at timestamptz,
  revoked_at  timestamptz
);
create index push_subscriptions_person_idx on public.push_subscriptions (person_id) where revoked_at is null;

-- Delivery attempts are tracked apart from the inbox item (Vol 03 p.8, Vol 12 p.17).
create table public.notification_deliveries (
  id              uuid primary key default gen_random_uuid(),
  inbox_item_id   uuid not null references public.inbox_items(id),
  channel         text not null check (channel in ('push')),
  state           text not null default 'queued' check (state in ('queued', 'sent', 'failed', 'skipped')),
  attempts        int not null default 0,
  last_error      text,
  next_attempt_at timestamptz not null default now(),
  created_at      timestamptz not null default now(),
  sent_at         timestamptz,
  unique (inbox_item_id, channel)
);
create index notification_deliveries_ready_idx on public.notification_deliveries (next_attempt_at)
  where state = 'queued';

create or replace function app.notify(
  p_recipient uuid, p_kind text, p_title text, p_body text,
  p_subject_type text, p_subject_id uuid, p_subject_ref text,
  p_hint text, p_delivery_key text, p_due timestamptz default null)
returns void language plpgsql security definer set search_path = '' as $$
declare v_id uuid;
begin
  if p_recipient is null then return; end if;
  if not exists (select 1 from public.people where id = p_recipient and status = 'active'
                 and not is_service_account) then
    return;
  end if;
  insert into public.inbox_items (recipient_id, kind, title, body, subject_type, subject_id, subject_ref,
    hint, due_at, delivery_key)
  values (p_recipient, p_kind, p_title, p_body, p_subject_type, p_subject_id, p_subject_ref,
    p_hint, p_due, p_delivery_key)
  on conflict (delivery_key) do nothing
  returning id into v_id;
  if v_id is not null and p_kind <> 'info' then
    insert into public.notification_deliveries (inbox_item_id, channel) values (v_id, 'push')
    on conflict do nothing;
  end if;
end $$;

-- Retire inbox entries when the step they belong to changes hands or completes.
create or replace function app.close_inbox(
  p_subject_type text, p_subject_id uuid, p_hint text default null,
  p_recipient uuid default null, p_state text default 'resolved')
returns void language sql security definer set search_path = '' as $$
  update public.inbox_items
     set state = p_state, closed_at = now()
   where subject_type = p_subject_type and subject_id = p_subject_id
     and state in ('open', 'read')
     and (p_hint is null or hint = p_hint or hint like p_hint || ':%')
     and (p_recipient is null or recipient_id = p_recipient)
$$;

-- ---------------------------------------------------------------------------------------------
-- Management exception queue. An unresolved authority, owner or coverage problem is never
-- hidden and never released by timeout (Vol 02 p.5, Vol 03 p.6).
-- ---------------------------------------------------------------------------------------------
create table public.exceptions (
  id           uuid primary key default gen_random_uuid(),
  company_id   uuid not null default app.company_id() references public.companies(id),
  kind         text not null,
  subject_type text,
  subject_id   uuid,
  subject_ref  text,
  project_id   uuid,
  summary      text not null,
  action_needed text,
  owner_id     uuid references public.people(id),      -- null = management must allocate
  state        text not null default 'open' check (state in ('open', 'resolved')),
  dedupe_key   text not null,
  opened_at    timestamptz not null default now(),
  resolved_at  timestamptz,
  resolved_by  uuid references public.people(id),
  resolution   text
);
create unique index exceptions_open_key on public.exceptions (dedupe_key) where state = 'open';
create index exceptions_state_idx on public.exceptions (state, opened_at);
create index exceptions_project_idx on public.exceptions (project_id) where project_id is not null;

create or replace function app.raise_exception_case(
  p_kind text, p_subject_type text, p_subject_id uuid, p_subject_ref text, p_project uuid,
  p_summary text, p_action text, p_dedupe text, p_owner uuid default null)
returns void language plpgsql security definer set search_path = '' as $$
declare v_rows int := 0; v_mgr uuid;
begin
  insert into public.exceptions (kind, subject_type, subject_id, subject_ref, project_id, summary,
    action_needed, owner_id, dedupe_key)
  values (p_kind, p_subject_type, p_subject_id, p_subject_ref, p_project, p_summary, p_action, p_owner, p_dedupe)
  on conflict (dedupe_key) where state = 'open' do nothing;
  get diagnostics v_rows = row_count;
  if v_rows > 0 then
    for v_mgr in select app.people_with_role('MGT') loop
      perform app.notify(v_mgr, 'escalation', 'An exception needs management attention',
        p_summary, coalesce(p_subject_type, 'exception'), p_subject_id, p_subject_ref,
        'exception', 'exception:' || p_dedupe || ':' || v_mgr::text);
    end loop;
  end if;
end $$;

create or replace function app.resolve_exception_case(p_dedupe text, p_actor uuid, p_resolution text)
returns void language sql security definer set search_path = '' as $$
  update public.exceptions
     set state = 'resolved', resolved_at = now(), resolved_by = p_actor, resolution = p_resolution
   where dedupe_key = p_dedupe and state = 'open'
$$;

-- ---------------------------------------------------------------------------------------------
-- Scheduler visibility: a failed run must be visible even if no reminder was sent (Vol 02 p.7).
-- ---------------------------------------------------------------------------------------------
create table public.job_runs (
  id          bigint generated always as identity primary key,
  job         text not null,
  started_at  timestamptz not null default now(),
  finished_at timestamptz,
  ok          boolean,
  details     jsonb not null default '{}'::jsonb
);
create index job_runs_job_idx on public.job_runs (job, started_at desc);

-- ---------------------------------------------------------------------------------------------
-- Working calendars (Vol 03 p.8). Versioned so later changes do not alter past performance.
-- week: {"1":[[480,720],[780,1020]], ...} ISO day of week -> list of [startMinute, endMinute).
-- ---------------------------------------------------------------------------------------------
create table public.calendars (
  id         uuid primary key default gen_random_uuid(),
  code       text not null,
  version    int not null default 1,
  name       text not null,
  timezone   text not null default 'Africa/Addis_Ababa',
  week       jsonb not null,
  holidays   date[] not null default '{}',
  is_default boolean not null default false,
  created_at timestamptz not null default now(),
  unique (code, version)
);
create unique index calendars_default_key on public.calendars (is_default) where is_default;

create or replace function app.default_calendar_id()
returns uuid language sql stable security definer set search_path = '' as $$
  select id from public.calendars where is_default limit 1
$$;

-- Add working minutes to an instant. Example from the specification: Friday 16:30 plus two
-- working hours on a Mon-Fri 08-12 / 13-17 calendar is Monday 09:30 (Vol 03 p.8, test Q10).
create or replace function app.add_working_minutes(p_calendar uuid, p_from timestamptz, p_minutes int)
returns timestamptz language plpgsql stable security definer set search_path = '' as $$
declare
  c          public.calendars;
  v_local    timestamp;
  v_day      date;
  v_minute   int;
  v_left     int := p_minutes;
  v_slot     jsonb;
  v_start    int;
  v_end      int;
  v_guard    int := 0;
begin
  select * into c from public.calendars where id = coalesce(p_calendar, app.default_calendar_id());
  if not found or p_minutes <= 0 then
    return p_from + make_interval(mins => greatest(p_minutes, 0));
  end if;
  v_local  := p_from at time zone c.timezone;
  v_day    := v_local::date;
  v_minute := extract(hour from v_local)::int * 60 + extract(minute from v_local)::int;
  loop
    v_guard := v_guard + 1;
    if v_guard > 800 then
      return p_from + make_interval(mins => p_minutes);   -- calendar has no working time
    end if;
    if not (v_day = any (c.holidays)) then
      for v_slot in select value from jsonb_array_elements(coalesce(c.week -> extract(isodow from v_day)::int::text, '[]'::jsonb))
      loop
        v_start := (v_slot ->> 0)::int;
        v_end   := (v_slot ->> 1)::int;
        if v_minute < v_end then
          v_minute := greatest(v_minute, v_start);
          if v_end - v_minute >= v_left then
            return ((v_day::timestamp + make_interval(mins => v_minute + v_left)) at time zone c.timezone);
          end if;
          v_left := v_left - (v_end - v_minute);
          v_minute := v_end;
        end if;
      end loop;
    end if;
    v_day := v_day + 1;
    v_minute := 0;
  end loop;
end $$;

-- ---------------------------------------------------------------------------------------------
-- Timers: reminders and escalations for service clocks (Vol 03 p.8). A timer never changes a
-- task state and never approves anything. It only writes inbox entries when it fires.
-- ---------------------------------------------------------------------------------------------
create table public.timers (
  id           uuid primary key default gen_random_uuid(),
  subject_type text not null,
  subject_id   uuid not null,
  clock        text not null,      -- intake, acknowledgment, review, delivery, blocker
  stage        text not null,      -- remind, escalate, warn, overdue
  fire_at      timestamptz not null,
  state        text not null default 'pending' check (state in ('pending', 'fired', 'cancelled')),
  context      jsonb not null default '{}'::jsonb,
  created_at   timestamptz not null default now(),
  fired_at     timestamptz,
  unique (subject_type, subject_id, clock, stage, fire_at)
);
create index timers_due_idx on public.timers (fire_at) where state = 'pending';
create index timers_subject_idx on public.timers (subject_type, subject_id) where state = 'pending';

create or replace function app.set_timer(
  p_subject_type text, p_subject_id uuid, p_clock text, p_stage text, p_fire_at timestamptz,
  p_context jsonb default '{}'::jsonb)
returns void language sql security definer set search_path = '' as $$
  insert into public.timers (subject_type, subject_id, clock, stage, fire_at, context)
  values (p_subject_type, p_subject_id, p_clock, p_stage, p_fire_at, coalesce(p_context, '{}'::jsonb))
  on conflict do nothing
$$;

create or replace function app.cancel_timers(p_subject_type text, p_subject_id uuid, p_clocks text[] default null)
returns void language sql security definer set search_path = '' as $$
  update public.timers set state = 'cancelled'
   where subject_type = p_subject_type and subject_id = p_subject_id and state = 'pending'
     and (p_clocks is null or clock = any (p_clocks))
$$;

-- Trading partners and clients referenced by intake and duplicate checks (Vol 05 p.5).
create table public.parties (
  id              uuid primary key default gen_random_uuid(),
  company_id      uuid not null default app.company_id() references public.companies(id),
  kind            text not null default 'client' check (kind in ('client', 'supplier', 'subcontractor', 'authority', 'other')),
  name            text not null,
  normalized_name text not null,
  contact         text,
  notes           text,
  created_by      uuid references public.people(id),
  created_at      timestamptz not null default now()
);
create index parties_normalized_idx on public.parties (normalized_name);

create or replace function app.normalize(p_text text)
returns text language sql immutable set search_path = '' as $$
  select nullif(regexp_replace(lower(coalesce(p_text, '')), '[^a-z0-9]+', '', 'g'), '')
$$;

-- JSON payload accessors used by the command handlers.
create or replace function app.j_text(p jsonb, p_key text)
returns text language sql immutable set search_path = '' as $$
  select nullif(btrim(p ->> p_key), '')
$$;

create or replace function app.j_uuid(p jsonb, p_key text)
returns uuid language plpgsql immutable set search_path = '' as $$
begin
  return nullif(btrim(p ->> p_key), '')::uuid;
exception when others then
  raise exception 'Field % is not a valid reference.', p_key using errcode = 'P0001', detail = 'invalid_input';
end $$;

create or replace function app.j_ts(p jsonb, p_key text)
returns timestamptz language plpgsql immutable set search_path = '' as $$
begin
  return nullif(btrim(p ->> p_key), '')::timestamptz;
exception when others then
  raise exception 'Field % is not a valid date and time.', p_key using errcode = 'P0001', detail = 'invalid_input';
end $$;

create or replace function app.j_date(p jsonb, p_key text)
returns date language plpgsql immutable set search_path = '' as $$
begin
  return nullif(btrim(p ->> p_key), '')::date;
exception when others then
  raise exception 'Field % is not a valid date.', p_key using errcode = 'P0001', detail = 'invalid_input';
end $$;

create or replace function app.j_num(p jsonb, p_key text)
returns numeric language plpgsql immutable set search_path = '' as $$
begin
  return nullif(btrim(p ->> p_key), '')::numeric;
exception when others then
  raise exception 'Field % is not a valid number.', p_key using errcode = 'P0001', detail = 'invalid_input';
end $$;

create or replace function app.j_bool(p jsonb, p_key text, p_default boolean default false)
returns boolean language sql immutable set search_path = '' as $$
  select coalesce((p ->> p_key)::boolean, p_default)
$$;

create or replace function app.require_fields(p jsonb, variadic p_keys text[])
returns void language plpgsql immutable set search_path = '' as $$
declare k text; missing text[] := '{}';
begin
  foreach k in array p_keys loop
    if p -> k is null or jsonb_typeof(p -> k) = 'null'
       or (jsonb_typeof(p -> k) = 'string' and btrim(p ->> k) = '')
       or (jsonb_typeof(p -> k) = 'array' and jsonb_array_length(p -> k) = 0) then
      missing := missing || k;
    end if;
  end loop;
  if array_length(missing, 1) > 0 then
    raise exception 'Missing required information: %.', array_to_string(missing, ', ')
      using errcode = 'P0001', detail = 'missing_fields';
  end if;
end $$;
