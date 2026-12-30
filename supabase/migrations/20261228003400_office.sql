-- 0034 Volume 09, part 1: the office case register, access, coverage and leave
--
-- Rules carried here
--   * One case for one business outcome. A receipt, a reminder or an attachment never closes it.
--   * A case always has a named owner. Without one it is a visible coverage exception, never an "Admin" queue.
--   * Colleagues see that somebody is away and who stands in. They never see why.
--   * A stand-in takes over work, never a decision right, a bank right or a key.
--   * The leave balance is a ledger. The rules of each leave type come from management, not from this file.
--   * Tables are closed. People read through functions that check the case each time.

insert into public.processes (code, name, description) values ('SERVICES', 'Travel, errands and IT support', 'Trips, visits to outside offices, IT requests and regular duties.') on conflict (code) do nothing;

insert into public.policy_settings (key, value, description, status, source_ref) values
  ('office.cover_notice_days', '2', 'Working days before an absence when open cover becomes a management exception.', 'proposed', 'Vol 09 p.7, AD03'),
  ('office.notice_days', '5', 'Working days to confirm receipt of a notice when its issuer states no date.', 'proposed', 'Vol 09 VA13'),
  ('office.probation_notice_days', '14', 'Days before a verified review date when the supervisor is asked for the evidence.', 'proposed', 'Vol 09 VA04') on conflict (key) do nothing;

-- Access ends at the confirmed moment even when the background worker stands still.
alter table public.people add column access_ends_at timestamptz;
create or replace function app.current_person_id()
returns uuid language sql stable security definer set search_path = '' as $$
  select p.id from public.people p
  where p.auth_user_id = (select auth.uid()) and p.status = 'active' and not p.is_service_account and (p.access_ends_at is null or p.access_ends_at > now())
    and (coalesce((select auth.jwt()) ->> 'aal', 'aal1') = 'aal2'
         or not exists (select 1 from auth.mfa_factors f where f.user_id = p.auth_user_id and f.status::text = 'verified'))
$$;
create or replace function app.person_is_active(p_person uuid)
returns boolean language sql stable security definer set search_path = '' as $$
  select exists (select 1 from public.people where id = p_person and status = 'active' and not is_service_account and (access_ends_at is null or access_ends_at > now()))
$$;

create table public.office_staff (
  person_id     uuid primary key references public.people(id),
  supervisor_id uuid references public.people(id),
  location      text,
  starts_on     date,
  started_on    date,
  ended_at      timestamptz,
  updated_by    uuid references public.people(id),
  updated_at    timestamptz not null default now(),
  check (supervisor_id is distinct from person_id)
);
create index office_staff_supervisor_idx on public.office_staff (supervisor_id);

create table public.office_cases (
  id           uuid primary key default gen_random_uuid(),
  company_id   uuid not null default app.company_id() references public.companies(id),
  ref          text not null unique,
  kind         text not null check (kind in ('leave', 'hiring', 'onboarding', 'probation', 'transfer', 'departure', 'correction', 'letter_in', 'letter_out', 'meeting', 'notice', 'travel', 'supplies', 'support', 'errand', 'duty')),
  duty         text not null,
  title        text not null,                    -- safe to show in a list or an alert
  process_id   uuid not null references public.processes(id),
  project_id   uuid references public.projects(id),
  person_id    uuid references public.people(id),  -- the employee it is about
  requester_id uuid references public.people(id),
  owner_id     uuid references public.people(id),
  backup_id    uuid references public.people(id),
  division_id  uuid references public.divisions(id),
  parent_id    uuid references public.office_cases(id),
  state        text not null default 'open' check (state in ('draft', 'asked', 'returned', 'open', 'outside', 'check', 'done', 'refused', 'cancelled')),
  details      jsonb not null default '{}'::jsonb,
  private      jsonb not null default '{}'::jsonb,  -- reasons and personal papers: the employee, the decider and management
  due_at       timestamptz,
  next_check_at timestamptz,
  occurrence   text unique,                      -- one case for one authorised occurrence
  outcome      text,
  opened_at    timestamptz not null default now(),
  closed_at    timestamptz,
  version      int not null default 1,
  created_at   timestamptz not null default now(),
  updated_at   timestamptz not null default now(),
  check ((state in ('done', 'refused', 'cancelled')) = (closed_at is not null))
);
create index office_cases_open_idx on public.office_cases (kind, state) where closed_at is null;
create index office_cases_process_idx on public.office_cases (process_id, opened_at);
create index office_cases_owner_idx on public.office_cases (owner_id) where closed_at is null;
create index office_cases_person_idx on public.office_cases (person_id);
create index office_cases_requester_idx on public.office_cases (requester_id);
create index office_cases_project_idx on public.office_cases (project_id) where project_id is not null;
create index office_cases_parent_idx on public.office_cases (parent_id) where parent_id is not null;
create trigger office_cases_touch before update on public.office_cases for each row execute function app.touch_updated_at();

create table public.office_files (
  id          uuid primary key default gen_random_uuid(),
  case_id     uuid not null references public.office_cases(id),
  document_id uuid not null references public.documents(id),
  revision_id uuid references public.document_revisions(id),
  purpose     text not null,
  is_private  boolean not null default false,
  candidate_id uuid,
  added_by    uuid references public.people(id),
  added_at    timestamptz not null default now()
);
create index office_files_case_idx on public.office_files (case_id);
create index office_files_document_idx on public.office_files (document_id);

-- What happened, in order: visits, answers, findings. Never edited.
create table public.office_notes (
  id          uuid primary key default gen_random_uuid(),
  case_id     uuid not null references public.office_cases(id),
  kind        text not null,
  happened_at timestamptz not null default now(),
  text        text not null,
  data        jsonb not null default '{}'::jsonb,
  document_id uuid references public.documents(id),
  author_id   uuid references public.people(id),
  recorded_at timestamptz not null default now()
);
create index office_notes_case_idx on public.office_notes (case_id, recorded_at);
create trigger office_notes_fixed before update or delete on public.office_notes for each row execute function app.block_mutation();

-- Parallel checks of a start or a departure. Each is confirmed by the function it belongs to.
create table public.office_tracks (
  id          uuid primary key default gen_random_uuid(),
  case_id     uuid not null references public.office_cases(id),
  code        text not null,
  title       text not null,
  role_code   text not null,          -- MGT, LEAD, STORE, DOC, ACC, IT
  state       text not null default 'open' check (state in ('open', 'done', 'not_needed')),
  note        text,
  document_id uuid references public.documents(id),
  decided_by  uuid references public.people(id),
  decided_at  timestamptz,
  sort        int not null,
  unique (case_id, code)
);

create table public.office_covers (
  id          uuid primary key default gen_random_uuid(),
  case_id     uuid not null references public.office_cases(id),
  kind        text not null,
  subject_id  uuid not null,
  ref         text,
  title       text not null,
  plan        text not null check (plan in ('stand_in', 'moved', 'waits')),
  person_id   uuid references public.people(id),
  note        text not null,
  accepted_at timestamptz,
  declined_note text,
  planned_by  uuid references public.people(id),
  planned_at  timestamptz not null default now(),
  unique (case_id, kind, subject_id),
  check (plan = 'waits' or person_id is not null)
);
create index office_covers_person_idx on public.office_covers (person_id);

-- ---------------------------------------------------------------------------------------------
-- Leave: types set by management, a ledger for the balance
-- ---------------------------------------------------------------------------------------------
create table public.leave_types (
  id            uuid primary key default gen_random_uuid(),
  code          text not null,
  version       int not null default 1,
  name          text not null,
  unit          text not null check (unit in ('day', 'hour')),
  count_basis   text not null check (count_basis in ('working', 'calendar')),
  half_days     boolean not null default false,
  day_hours     numeric(5, 2) check (day_hours > 0),     -- the approved conversion. Empty: hours and days never mix
  needs_balance boolean not null,
  needs_paper   boolean not null default false,
  source        text not null,
  document_id   uuid references public.documents(id),
  state         text not null default 'proposed' check (state in ('proposed', 'active', 'replaced', 'refused')),
  proposed_by   uuid references public.people(id),
  decided_by    uuid references public.people(id),
  decided_at    timestamptz,
  created_at    timestamptz not null default now(),
  unique (code, version)
);
create unique index leave_types_active_key on public.leave_types (code) where state = 'active';

create table public.leave_moves (
  id         bigint generated always as identity primary key,
  person_id  uuid not null references public.people(id),
  type_code  text not null,
  unit       text not null,
  kind       text not null check (kind in ('opening', 'addition', 'adjustment', 'reserve', 'release', 'use')),
  amount     numeric(8, 2) not null check (amount <> 0 and (kind = 'adjustment' or amount > 0)),
  case_id    uuid references public.office_cases(id),
  basis      text not null,
  effective_on date not null,
  document_id uuid references public.documents(id),
  actor_id   uuid references public.people(id),
  posted_at  timestamptz not null default now()
);
create index leave_moves_person_idx on public.leave_moves (person_id, type_code);
create index leave_moves_case_idx on public.leave_moves (case_id);
create unique index leave_moves_opening_key on public.leave_moves (person_id, type_code) where kind = 'opening';
create trigger leave_moves_fixed before update or delete on public.leave_moves for each row execute function app.block_mutation();

create table public.leave_records (
  case_id     uuid primary key references public.office_cases(id),
  person_id   uuid not null references public.people(id),
  type_id     uuid references public.leave_types(id),
  starts_on   date not null,
  ends_on     date,                    -- unknown only for an urgent report
  part        text not null default 'full' check (part in ('full', 'morning', 'afternoon', 'hours')),
  from_time   time,
  to_time     time,
  amount      numeric(8, 2),
  place       text,
  substitute_id uuid references public.people(id),  -- a suggestion. It gives no right
  urgent      boolean not null default false,
  approved_at timestamptz,
  posted_at   timestamptz,
  check (ends_on is null or ends_on >= starts_on)
);
create index leave_records_person_idx on public.leave_records (person_id, starts_on);

-- ---------------------------------------------------------------------------------------------
-- People and roles
-- ---------------------------------------------------------------------------------------------
create or replace function app.division_of(p_person uuid)
returns uuid language sql stable security definer set search_path = '' as $$ select primary_division_id from public.people where id = p_person $$;

-- Away now or on a given day: approved leave, a reported urgent absence, or an approved trip.
create or replace function app.is_away(p_person uuid, p_day date default null)
returns boolean language sql stable security definer set search_path = '' as $$
  select exists (select 1 from public.leave_records l join public.office_cases c on c.id = l.case_id where l.person_id = p_person and l.part = 'full' and (l.approved_at is not null or l.urgent) and c.state not in ('refused', 'cancelled', 'draft')
     and coalesce(p_day, app.business_date()) between l.starts_on and coalesce(l.ends_on, 'infinity'::date))
$$;

create or replace function app.supervisor_of(p_person uuid)
returns uuid language sql stable security definer set search_path = '' as $$
  select coalesce((select s.supervisor_id from public.office_staff s where s.person_id = p_person and app.person_is_active(s.supervisor_id)),
                  (select x from app.people_with_role('LEAD', null, app.division_of(p_person)) x where x <> p_person and exists (select 1 from public.role_assignments r where r.person_id = x and r.role_code = 'LEAD' and r.scope_type = 'division' and r.revoked_at is null) order by x limit 1))
$$;
create or replace function app.supervises(p_actor uuid, p_person uuid)
returns boolean language sql stable security definer set search_path = '' as $$
  select p_actor <> p_person and app.person_is_active(p_actor) and (p_actor is not distinct from app.supervisor_of(p_person) or app.person_has_role(p_actor, 'LEAD', null, app.division_of(p_person)) or app.person_has_role(p_actor, 'MGT'))
$$;
-- Nobody decides about themself. An absent or missing supervisor routes to another manager.
create or replace function app.supervisor_gate(p_actor uuid, p_person uuid)
returns jsonb language sql stable security definer set search_path = '' as $$
  select case when s is not null and s <> p_actor and not app.is_away(s) then jsonb_build_object('requirement', 'LEAD', 'label', 'Supervisor', 'designated', s, 'seq', 1) else jsonb_build_object('requirement', 'MGT', 'label', 'Management', 'seq', 1) end from (select app.supervisor_of(p_person) s) x
$$;
create or replace function app.office_must_have(p_actor uuid, p_role text, p_message text)
returns void language plpgsql stable security definer set search_path = '' as $$ begin if not (app.stock_role(p_actor, p_role) or app.person_has_role(p_actor, 'MGT')) then perform app.fail('forbidden', p_message); end if; end $$;

-- ---------------------------------------------------------------------------------------------
-- The case
-- ---------------------------------------------------------------------------------------------
create or replace function app.office_kind(p_kind text, out prefix text, out duty text, out process text)
language sql immutable set search_path = '' as $$
  select x.p, x.d, x.c from (values ('leave', 'LC-LV', 'VA06', 'LEAVE'), ('hiring', 'LC-HR', 'VA28', 'ONBOARDING'), ('onboarding', 'LC-ON', 'VA01', 'ONBOARDING'), ('probation', 'LC-PB', 'VA04', 'ONBOARDING'), ('transfer', 'LC-MV', 'VA07', 'ONBOARDING'), ('departure', 'LC-DP', 'VA26', 'DEPARTURE'),
    ('correction', 'LC-SC', 'VA02', 'ONBOARDING'), ('letter_in', 'LC-LI', 'VA15', 'LETTERS'), ('letter_out', 'LC-LO', 'VA14', 'LETTERS'), ('meeting', 'LC-MT', 'VA11', 'LETTERS'), ('notice', 'LC-MN', 'VA13', 'LETTERS'), ('travel', 'LC-TR', 'VA23', 'SERVICES'), ('supplies', 'LC-OS', 'VA20', 'SUPPLIES'),
    ('support', 'LC-IT', 'VA08', 'SERVICES'), ('errand', 'LC-ER', 'VA17', 'SERVICES'), ('duty', 'LC-RD', 'VA30', 'SERVICES')) x(k, p, d, c) where x.k = p_kind
$$;

create or replace function app.office_state(p_actor uuid, p_case uuid, p_state text, p_action text, p_reason text default null, p_outcome text default null, p_details jsonb default '{}'::jsonb)
returns public.office_cases language plpgsql security definer set search_path = '' as $$
declare c public.office_cases; v_from text; v_end boolean := p_state in ('done', 'refused', 'cancelled');
begin
  select state into v_from from public.office_cases where id = p_case for update;
  update public.office_cases set state = p_state, closed_at = case when v_end then coalesce(closed_at, now()) end, outcome = coalesce(p_outcome, outcome), version = version + 1 where id = p_case returning * into c;
  perform app.log_event(p_actor, p_action, 'office_case', c.id, c.ref, c.project_id, v_from, p_state, c.version, p_reason, p_details);
  if v_end then
    perform app.close_inbox('office_case', c.id); perform app.cancel_timers('office_case', c.id);
    update public.exceptions set state = 'resolved', resolved_at = now(), resolved_by = p_actor, resolution = 'The case ended.' where subject_type = 'office_case' and subject_id = c.id and state = 'open';
  end if;
  return c;
end $$;

create or replace function app.office_new(p_actor uuid, p_kind text, p_title text, p_owner uuid, p_state text, p_more jsonb default '{}'::jsonb)
returns public.office_cases language plpgsql security definer set search_path = '' as $$
declare c public.office_cases; k record; r public.processes; v_owner uuid := p_owner;
begin
  select * into k from app.office_kind(p_kind);
  select * into r from public.processes where case when p_more ? 'process_id' then id = (p_more ->> 'process_id')::uuid else code = k.process end;
  if v_owner is null and app.person_is_active(r.owner_id) then v_owner := r.owner_id; end if;
  if v_owner is null and app.person_is_active(r.backup_id) then v_owner := r.backup_id; end if;
  if app.j_uuid(p_more, 'project_id') is not null and p_actor is not null and p_actor is distinct from app.bot_id() and not app.person_can_read_project(p_actor, app.j_uuid(p_more, 'project_id')) then perform app.fail('invalid_input', 'Choose a project you can access.'); end if;
  insert into public.office_cases (ref, kind, duty, title, process_id, project_id, person_id, requester_id, owner_id, backup_id, division_id, parent_id, state, details, private, due_at, next_check_at, occurrence)
  values (app.next_ref('office_' || p_kind, k.prefix, 5), p_kind, k.duty, btrim(p_title), r.id, app.j_uuid(p_more, 'project_id'), app.j_uuid(p_more, 'person_id'), p_actor, v_owner, case when app.j_uuid(p_more, 'backup_id') is distinct from v_owner then app.j_uuid(p_more, 'backup_id') end,
    coalesce(app.j_uuid(p_more, 'division_id'), app.division_of(coalesce(app.j_uuid(p_more, 'person_id'), p_actor))), app.j_uuid(p_more, 'parent_id'), p_state, coalesce(p_more -> 'details', '{}'::jsonb), coalesce(p_more -> 'private', '{}'::jsonb), app.j_ts(p_more, 'due_at'), app.j_ts(p_more, 'next_check_at'), app.j_text(p_more, 'occurrence'))
  returning * into c;
  perform app.log_event(p_actor, 'OFFICE.NEW', 'office_case', c.id, c.ref, c.project_id, null, p_state, 1, null, jsonb_build_object('kind', p_kind));
  if v_owner is null and p_kind <> 'leave' then perform app.raise_exception_case('office_owner', 'office_case', c.id, c.ref, c.project_id, 'An office case has no owner: ' || app.office_public(c) || '.', 'Name an owner. The due date stays as it is.', 'office-owner:' || c.id::text); end if;
  if c.due_at is not null then perform app.set_timer('office_case', c.id, 'due', 'overdue', c.due_at); end if;
  return c;
end $$;

-- What alerts, decision lists and company reports may show. No name for personnel matters.
create or replace function app.office_public(c public.office_cases)
returns text language sql immutable set search_path = '' as $$
  select case c.kind when 'leave' then 'Leave request' when 'hiring' then 'Open position' when 'onboarding' then 'Start of an employee' when 'probation' then 'First review of an employee' when 'transfer' then 'Move to another division' when 'departure' then 'Departure of an employee' when 'correction' then 'Correction of a staff record' else c.title end
$$;

create or replace function app.office_tell(p_person uuid, c public.office_cases, p_kind text, p_title text, p_hint text, p_due timestamptz default null)
returns void language sql security definer set search_path = '' as $$
  select app.notify(p_person, p_kind, p_title, app.office_public(c), 'office_case', c.id, c.ref, p_hint, 'office:' || c.id::text || ':' || p_hint || ':' || c.version::text || ':' || p_person::text, p_due)
$$;

create or replace function app.office_file(p_actor uuid, p_case uuid, p_document uuid, p_purpose text, p_private boolean default false, p_candidate uuid default null)
returns uuid language plpgsql security definer set search_path = '' as $$
declare v_rev uuid;
begin
  if p_document is null then return null; end if;
  if not app.person_can_read_document(p_actor, p_document) then perform app.fail('missing_evidence', 'This record is unavailable. Upload it first.'); end if;
  if p_private and not exists (select 1 from public.documents where id = p_document and access_class = 'LIMITED') then perform app.fail('policy_hold', 'This paper is personal. File it under Staff records, so that colleagues cannot open it.'); end if;
  select current_revision_id into v_rev from public.documents where id = p_document;
  insert into public.office_files (case_id, document_id, revision_id, purpose, is_private, candidate_id, added_by) values (p_case, p_document, v_rev, p_purpose, p_private, p_candidate, p_actor);
  return p_document;
end $$;

create or replace function app.office_note(p_actor uuid, p_case uuid, p_kind text, p_text text, p_data jsonb default '{}'::jsonb, p_document uuid default null, p_at timestamptz default null)
returns uuid language plpgsql security definer set search_path = '' as $$
declare v uuid;
begin
  if p_at > now() + interval '5 minutes' then perform app.fail('invalid_input', 'The time cannot be in the future.'); end if;
  insert into public.office_notes (case_id, kind, happened_at, text, data, document_id, author_id) values (p_case, p_kind, coalesce(p_at, now()), btrim(p_text), coalesce(p_data, '{}'::jsonb), p_document, p_actor) returning id into v;
  return v;
end $$;

-- ---------------------------------------------------------------------------------------------
-- Who may open a case. "whole" sees every section, otherwise only the part that concerns the reader.
-- ---------------------------------------------------------------------------------------------
create or replace function app.office_reach(m uuid, c public.office_cases)
returns text language plpgsql stable security definer set search_path = '' as $$
begin
  if m is null or c.id is null or not app.person_is_active(m) then return null; end if;
  if app.person_has_role(m, 'MGT') then return 'whole'; end if;
  -- a review of the first months belongs to its supervisor, the employee and management
  if c.kind in ('hiring', 'onboarding', 'departure', 'probation', 'transfer', 'correction', 'leave') then
    if m = c.owner_id or (m = c.backup_id and c.kind <> 'leave') then return 'whole'; end if;
    if m = c.person_id then return case when c.kind in ('hiring', 'departure', 'probation') then 'own' else 'whole' end; end if;
    if m = c.requester_id then return 'whole'; end if;
    if c.kind <> 'hiring' and c.kind <> 'correction' and c.person_id is not null and app.supervises(m, c.person_id) then return 'whole'; end if;
    if exists (select 1 from public.approval_requests r join public.approval_gates g on g.request_id = r.id where r.subject_type = 'office_case' and r.subject_id = c.id and (g.designated_person_id = m or g.decided_by = m)) then return 'whole'; end if;
    if c.kind = 'hiring' and exists (select 1 from public.office_interviews i join public.office_candidates k on k.id = i.candidate_id where k.case_id = c.id and i.interviewer_id = m) then return 'part'; end if;
    if c.kind in ('onboarding', 'departure') and exists (select 1 from public.office_tracks t where t.case_id = c.id and t.role_code not in ('MGT', 'LEAD') and (app.stock_role(m, t.role_code) or (t.role_code = 'ACC' and app.stock_role(m, 'REV')))) then return 'part'; end if;
    if exists (select 1 from public.office_covers v where v.case_id = c.id and v.person_id = m and v.declined_note is null) then return 'cover'; end if;
    return null;
  end if;
  if m in (c.owner_id, c.backup_id, c.requester_id, c.person_id) then return 'whole'; end if;
  if exists (select 1 from public.processes p where p.id = c.process_id and m in (p.owner_id, p.backup_id)) then return 'whole'; end if;
  if exists (select 1 from public.approval_requests r join public.approval_gates g on g.request_id = r.id where r.subject_type = 'office_case' and r.subject_id = c.id and (g.decided_by = m or g.designated_person_id = m or (g.state in ('pending', 'held') and (select x.ok from app.gate_check(g.id, m) x)))) then return 'whole'; end if;
  if c.kind in ('letter_in', 'letter_out') and (app.stock_role(m, 'DOC') or (c.project_id is not null and app.person_is_project_member(m, c.project_id))) then return 'whole'; end if;
  if c.kind = 'notice' and (app.stock_role(m, 'DOC') or exists (select 1 from public.office_receipts r where r.case_id = c.id and r.person_id = m)) then return case when app.stock_role(m, 'DOC') then 'whole' else 'part' end; end if;
  if c.kind = 'meeting' and exists (select 1 from public.office_attendees a where a.case_id = c.id and a.person_id = m) then return 'whole'; end if;
  if c.kind = 'supplies' and app.stock_role(m, 'STORE') then return 'whole'; end if;
  if c.kind = 'support' and app.person_has_role(m, 'IT') then return 'whole'; end if;
  if c.kind = 'travel' and (app.stock_role(m, 'ACC') or (c.person_id is not null and app.supervises(m, c.person_id))) then return 'whole'; end if;
  if c.kind = 'errand' and app.stock_role(m, 'ACC') then return 'whole'; end if;
  if exists (select 1 from public.office_covers v where v.case_id = c.id and v.person_id = m and v.declined_note is null) then return 'cover'; end if;
  return null;
end $$;
create or replace function app.can_read_office(p_person uuid, p_case uuid)
returns boolean language sql stable security definer set search_path = '' as $$ select app.office_reach(p_person, (select c from public.office_cases c where c.id = p_case)) is not null $$;
-- Reasons and personal papers.
create or replace function app.office_private(m uuid, c public.office_cases)
returns boolean language sql stable security definer set search_path = '' as $$
  select app.person_has_role(m, 'MGT') or (m = c.requester_id and c.kind <> 'probation') or (m = c.person_id and c.kind not in ('departure', 'probation', 'hiring')) or (c.kind in ('leave', 'probation') and (exists (select 1 from public.approval_requests r join public.approval_gates g on g.request_id = r.id where r.subject_type = 'office_case' and r.subject_id = c.id and (g.designated_person_id = m or g.decided_by = m)) or (c.kind = 'probation' and m = c.owner_id)))
$$;

create or replace function app.office_get(p_actor uuid, p jsonb, p_kind text default null, p_states text[] default null)
returns public.office_cases language plpgsql security definer set search_path = '' as $$
declare c public.office_cases;
begin
  perform app.require_fields(p, 'case_id'); select * into c from public.office_cases where id = app.j_uuid(p, 'case_id') for update;
  if not found or app.office_reach(p_actor, c) is null or (p_kind is not null and c.kind <> p_kind) then perform app.fail('not_found', 'This item is unavailable.'); end if;
  if p_states is not null and not (c.state = any (p_states)) then perform app.fail('invalid_transition', case when c.closed_at is not null then 'This case is closed.' else 'This step is not open now.' end); end if;
  return c;
end $$;
create or replace function app.office_leads(p_actor uuid, c public.office_cases)
returns boolean language sql stable security definer set search_path = '' as $$
  select app.person_has_role(p_actor, 'MGT') or p_actor = c.owner_id or p_actor = c.backup_id or exists (select 1 from public.processes p where p.id = c.process_id and p_actor in (p.owner_id, p.backup_id) and c.kind not in ('leave', 'probation', 'departure', 'hiring', 'correction'))
$$;

-- ---------------------------------------------------------------------------------------------
-- What a person holds. The same list serves leave, travel, a move and a departure.
-- ---------------------------------------------------------------------------------------------
create or replace function app.duties_of(p_person uuid)
returns table (kind text, subject_id uuid, ref text, title text, project_id uuid, due_at timestamptz, href_type text, route text)
language sql stable security definer set search_path = '' as $$
  select 'task', t.id, t.ref, t.title, t.project_id, t.due_at, 'task', 'transfer' from public.tasks t where t.owner_id = p_person and t.kind = 'controlled' and t.state in ('assigned', 'ready', 'active', 'blocked', 'review', 'correction', 'approved') and not exists (select 1 from public.renewal_cases c where c.task_id = t.id)
  union all select 'review', t.id, t.ref, 'Review of ' || t.title, t.project_id, t.due_at, 'task', 'reviewer' from public.tasks t where t.reviewer_id = p_person and t.kind = 'controlled' and t.state in ('assigned', 'ready', 'active', 'blocked', 'review', 'correction')
  union all select 'decision', r.id, r.ref, r.title, r.project_id, g.due_at, 'approval', 'authority' from public.approval_gates g join public.approval_requests r on r.id = g.request_id
     where g.state in ('pending', 'held') and r.state = 'open' and (g.designated_person_id = p_person
       -- the only one who can decide: first the cheap question about this person, then who else could
       or case when (select k.ok from app.gate_check(g.id, p_person) k) then g.requirement in ('TEC', 'FIN') or (select array_agg(x) from app.gate_candidates(g.id) x) = array[p_person] else false end)
  union all select 'renewal', c.id, c.ref, r.title, r.project_id, c.next_check_at, 'renewal_case', 'renewal' from public.renewal_cases c join public.renewals r on r.id = c.renewal_id where c.processor_id = p_person and c.closed_at is null
  union all select 'case', c.id, c.ref, c.title, c.project_id, coalesce(c.due_at, c.next_check_at), 'office_case', 'case' from public.office_cases c where c.owner_id = p_person and c.closed_at is null and c.person_id is distinct from p_person and c.state <> 'draft'
  union all select 'process', p.id, p.code, p.name, null, null, null, 'process' from public.processes p where p.owner_id = p_person and p.is_active
  union all select 'project', p.id, p.ref, p.name, p.id, null, 'project', 'project' from public.projects p where p.pm_id = p_person and p.stage not in ('draft', 'closed', 'unsuccessful', 'terminated')
  union all select 'order', o.id, o.po_no, coalesce(app.buy_supplier_name(o.supplier_id), 'Order'), o.project_id, o.promised_on::timestamptz, 'buy_order', 'order' from public.buy_orders o where o.buyer_id = p_person and o.state in ('placed', 'confirmed', 'approved')
  union all select 'original', i.id, i.ref, i.description, null, i.expected_return, 'custody', 'custody' from public.custody_items i where i.holder_id = p_person and i.status in ('checked_out', 'external', 'in_transfer', 'lost')
  union all select 'asset', k.id, k.ref, i.name || ', ' || app.qty_text(app.issue_out(k.id), i.unit), k.project_id, coalesce(k.extended_to, k.due_on)::timestamptz, 'stock_issue', 'store' from public.stock_issues k join public.stock_batches b on b.id = k.batch_id join public.stock_items i on i.id = b.item_id where k.holder_id = p_person and app.issue_out(k.id) > 0
  union all select 'asset_case', s.id, s.ref, s.title, s.project_id, s.check_on::timestamptz, 'stock_case', 'store' from public.stock_cases s join public.stock_issues k on k.id = s.link_id where k.holder_id = p_person and s.state = 'open'
  union all select 'place', l.id, l.ref, l.name, l.project_id, null, 'stock_place', 'store' from public.stock_locations l where l.custodian_id = p_person and l.is_active
  union all select 'advance', a.id, a.ref, a.purpose, null, a.settle_by::timestamptz, 'buy_advance', 'money' from public.buy_advances a where a.holder_id = p_person and a.state = 'open'
  union all select 'claim', s.id, s.ref, 'Expense not checked yet', null, null, 'buy_settlement', 'money' from public.buy_settlements s where s.person_id = p_person and s.advance_id is null and s.state in ('reported', 'disputed')
$$;

-- The live cover list: what is held now joined with what was arranged for it.
create or replace function app.cover_rows(p_case uuid)
returns table (kind text, subject_id uuid, ref text, title text, due_at timestamptz, href_type text, route text, held boolean, relevant boolean, settled boolean, plan text, person_id uuid, note text, accepted_at timestamptz, declined_note text)
language sql stable security definer set search_path = '' as $$
  with c as (select x.kind, x.person_id, coalesce((select l.ends_on from public.leave_records l where l.case_id = x.id), (x.details ->> 'ends_on')::date) last_day from public.office_cases x where x.id = p_case),
  d as (select y.* from c, lateral app.duties_of(c.person_id) y where not (y.kind = 'case' and y.subject_id = p_case)), v as (select * from public.office_covers where case_id = p_case)
  select coalesce(d.kind, v.kind), coalesce(d.subject_id, v.subject_id), coalesce(d.ref, v.ref), coalesce(d.title, v.title), d.due_at, d.href_type, d.route, d.subject_id is not null,
         (select c.kind in ('departure', 'transfer') or d.kind in ('decision', 'process', 'project', 'place') or d.due_at is null or c.last_day is null or app.business_date(d.due_at) <= c.last_day from c),
         d.subject_id is null or (coalesce(v.plan = 'waits', false) and (select c.kind from c) <> 'departure') or (coalesce(v.plan = 'stand_in', false) and v.accepted_at is not null and app.person_is_active(v.person_id) and ((select c.kind from c) <> 'departure' or d.kind = 'original')),
         v.plan, v.person_id, v.note, v.accepted_at, v.declined_note
    from d full join v on v.kind = d.kind and v.subject_id = d.subject_id
$$;
