-- Volume 10, part 1: design basis, clarifications, submittals, operating life, programme, factory lots.
-- Every record belongs to one project and reuses its work packages. Documents stay in Volume 04:
-- this module only stores which exact revision was used, and what depends on it.

-- ---------------------------------------------------------------------------------------------
-- Tables
-- ---------------------------------------------------------------------------------------------
-- How accepted progress reaches a package. One route only, so nothing is counted twice.
alter table public.work_packages add column progress_source text not null default 'tasks'
  check (progress_source in ('tasks', 'points', 'activities'));

-- EN01/EN02: what must be achieved, from which clause, and who can accept it (A20).
create table public.requirements (
  id                 uuid primary key default gen_random_uuid(),
  ref                text not null unique,
  project_id         uuid not null references public.projects(id),
  package_id         uuid references public.work_packages(id),
  source_kind        text not null check (source_kind in ('agreement', 'offer', 'instruction', 'standard')),
  source_document_id uuid references public.documents(id),
  source_revision_id uuid references public.document_revisions(id),
  clause             text,
  wording            text not null,
  location           text,
  criterion          text,
  unit               text,
  method             text,
  acceptance_by      text,
  state              text not null default 'draft' check (state in ('draft', 'confirmed', 'withdrawn')),
  decision_note      text,
  decided_by         uuid references public.people(id),
  decided_at         timestamptz,
  created_by         uuid not null references public.people(id),
  created_at         timestamptz not null default now(),
  updated_at         timestamptz not null default now()
);
create index requirements_project_idx on public.requirements (project_id, state);
create index requirements_package_idx on public.requirements (package_id) where package_id is not null;
create trigger requirements_touch before update on public.requirements for each row execute function app.touch_updated_at();

-- EN02: named inputs. An assumed value is labelled and has a person who must verify it.
create table public.design_inputs (
  id                 uuid primary key default gen_random_uuid(),
  ref                text not null unique,
  project_id         uuid not null references public.projects(id),
  package_id         uuid references public.work_packages(id),
  name               text not null,
  value              text,
  unit               text,
  origin             text,
  intended_use       text,
  observed_on        date,
  source_document_id uuid references public.documents(id),
  source_revision_id uuid references public.document_revisions(id),
  is_critical        boolean not null default false,
  state              text not null check (state in ('missing', 'assumed', 'verified', 'retired')),
  revision           int not null default 1,
  owner_id           uuid not null references public.people(id),     -- who must supply or verify it
  need_by            date,
  engineer_id        uuid not null references public.people(id),     -- who entered it
  verified_by        uuid references public.people(id),
  verified_at        timestamptz,
  note               text,
  created_at         timestamptz not null default now(),
  updated_at         timestamptz not null default now()
);
create index design_inputs_project_idx on public.design_inputs (project_id, state);
create index design_inputs_owner_idx on public.design_inputs (owner_id) where state in ('missing', 'assumed');
create trigger design_inputs_touch before update on public.design_inputs for each row execute function app.touch_updated_at();

-- A25: requests for information. The first required date is kept for ever.
create table public.rfis (
  id                   uuid primary key default gen_random_uuid(),
  ref                  text not null unique,
  project_id           uuid not null references public.projects(id),
  package_ids          uuid[] not null default '{}',
  question             text not null,
  proposed_option      text,
  respondent           text not null,
  document_id          uuid references public.documents(id),
  original_required_by date not null,
  required_by          date not null,
  sent_on              date,
  sent_reference       text,
  owner_id             uuid not null references public.people(id),
  state                text not null default 'open' check (state in ('open', 'answered', 'settled', 'withdrawn')),
  response             text,
  response_document_id uuid references public.documents(id),
  answered_at          timestamptz,
  disposition          text check (disposition in ('clarified', 'redesign', 'potential_change')),
  disposition_note     text,
  settled_by           uuid references public.people(id),
  settled_at           timestamptz,
  created_by           uuid not null references public.people(id),
  created_at           timestamptz not null default now(),
  updated_at           timestamptz not null default now()
);
create index rfis_project_idx on public.rfis (project_id, state);
create index rfis_owner_idx on public.rfis (owner_id) where state in ('open', 'answered');
create trigger rfis_touch before update on public.rfis for each row execute function app.touch_updated_at();

-- Q03 / F05: one manufacturer and model per submittal. No prices are stored here.
create table public.submittals (
  id                  uuid primary key default gen_random_uuid(),
  ref                 text not null unique,
  project_id          uuid not null references public.projects(id),
  package_id          uuid references public.work_packages(id),
  requirement_id      uuid references public.requirements(id),
  title               text not null,
  specification       text not null,
  manufacturer        text not null,
  model               text not null,
  quantity            numeric(18, 4) check (quantity is null or quantity > 0),
  unit                text,
  data_document_id    uuid references public.documents(id),
  data_revision_id    uuid references public.document_revisions(id),
  compliance          jsonb not null default '[]'::jsonb,       -- [{requirement, offered, evidence_page, result, exception}]
  sample_ref          text,
  sample_holder       text,
  sample_result       text,
  replaces_id         uuid references public.submittals(id),
  state               text not null default 'draft' check (state in ('draft', 'review', 'approved', 'returned', 'refused', 'replaced')),
  revision            int not null default 0,
  conditions          text,
  decision_note       text,
  decided_by          uuid references public.people(id),
  decided_at          timestamptz,
  created_by          uuid not null references public.people(id),
  created_at          timestamptz not null default now(),
  updated_at          timestamptz not null default now(),
  constraint submittals_replaces_ck check (replaces_id is null or replaces_id <> id)
);
create index submittals_project_idx on public.submittals (project_id, state);
create index submittals_replaces_idx on public.submittals (replaces_id) where replaces_id is not null;
create trigger submittals_touch before update on public.submittals for each row execute function app.touch_updated_at();

-- What a technical document relies on, with the exact version used.
create table public.design_links (
  id                 uuid primary key default gen_random_uuid(),
  project_id         uuid not null references public.projects(id),
  document_id        uuid not null references public.documents(id),      -- the calculation, drawing or method
  target_kind        text not null check (target_kind in ('input', 'rfi', 'submittal', 'document', 'requirement')),
  target_id          uuid not null,
  target_revision_id uuid references public.document_revisions(id),
  created_by         uuid not null references public.people(id),
  created_at         timestamptz not null default now(),
  unique (document_id, target_kind, target_id)
);
create index design_links_target_idx on public.design_links (target_kind, target_id);
create index design_links_project_idx on public.design_links (project_id);

-- A change exposes every dependency. Each is assessed as affected, or unaffected with a reason.
create table public.impact_items (
  id           uuid primary key default gen_random_uuid(),
  project_id   uuid not null references public.projects(id),
  cause_kind   text not null check (cause_kind in ('submittal', 'document', 'requirement', 'input', 'rfi', 'build')),
  cause_id     uuid not null,
  cause_text   text not null,
  target_kind  text not null check (target_kind in ('document', 'lot', 'quality_point', 'inspection', 'work')),
  target_id    uuid,                                       -- null for work described in words
  label        text not null,
  state        text not null default 'awaiting' check (state in ('awaiting', 'affected', 'unaffected')),
  reason       text,
  assessed_by  uuid references public.people(id),
  assessed_at  timestamptz,
  settled_at   timestamptz,                                -- the affected item was corrected
  settled_by   uuid references public.people(id),
  settled_note text,
  created_at   timestamptz not null default now()
);
create index impact_items_project_idx on public.impact_items (project_id, state);
create index impact_items_cause_idx on public.impact_items (cause_kind, cause_id);
create index impact_items_target_idx on public.impact_items (target_kind, target_id) where target_id is not null;
create unique index impact_items_open_key on public.impact_items (cause_id, target_kind, target_id)
  where target_id is not null and (state = 'awaiting' or (state = 'affected' and settled_at is null));

-- A54: the maker's life figure as written. Never a guessed expiry.
create table public.life_records (
  id                   uuid primary key default gen_random_uuid(),
  ref                  text not null unique,
  project_id           uuid not null references public.projects(id),
  submittal_id         uuid not null references public.submittals(id),
  serial               text,
  coverage             text not null default 'component' check (coverage in ('component', 'system')),
  rating_text          text not null,
  life_low             numeric(18, 2) check (life_low is null or life_low > 0),
  life_high            numeric(18, 2),
  life_unit            text not null check (life_unit in ('hours', 'cycles', 'years')),
  conditions           text,
  source_document_id   uuid references public.documents(id),
  source_revision_id   uuid references public.document_revisions(id),
  source_page          text,
  commissioned_on      date,
  meter_id             text,
  initial_reading      numeric(18, 2) check (initial_reading is null or initial_reading >= 0),
  baseline_document_id uuid references public.documents(id),
  next_review_on       date,
  responsible_id       uuid not null references public.people(id),
  state                text not null default 'draft' check (state in ('draft', 'verified')),
  verified_by          uuid references public.people(id),
  verified_at          timestamptz,
  created_by           uuid not null references public.people(id),
  created_at           timestamptz not null default now(),
  updated_at           timestamptz not null default now(),
  constraint life_records_range_ck check (life_high is null or (life_low is not null and life_high >= life_low))
);
create index life_records_project_idx on public.life_records (project_id);
create index life_records_submittal_idx on public.life_records (submittal_id);
create trigger life_records_touch before update on public.life_records for each row execute function app.touch_updated_at();

create table public.life_readings (
  id          uuid primary key default gen_random_uuid(),
  life_id     uuid not null references public.life_records(id),
  read_on     date not null,
  reading     numeric(18, 2) not null check (reading >= 0),
  cumulative  numeric(18, 2) not null,                 -- validated use since the starting reading
  meter_id    text,
  meter_reset boolean not null default false,
  note        text,
  recorded_by uuid not null references public.people(id),
  recorded_at timestamptz not null default now()
);
create index life_readings_life_idx on public.life_readings (life_id, read_on);
create trigger life_readings_immutable before update or delete on public.life_readings for each row execute function app.block_mutation();

-- A49: detailed activities. Planned, forecast and actual dates never overwrite one another.
create table public.activities (
  id                uuid primary key default gen_random_uuid(),
  project_id        uuid not null references public.projects(id),
  package_id        uuid not null references public.work_packages(id),
  code              text not null,
  name              text not null,
  location          text,
  owner_id          uuid not null references public.people(id),
  quantity          numeric(18, 4) not null check (quantity > 0),
  unit              text not null,
  weight            numeric(7, 4) check (weight is null or (weight >= 0 and weight <= 100)),   -- share of its package
  duration_days     int not null check (duration_days between 1 and 2000),
  planned_start     date not null,
  planned_finish    date not null,
  forecast_floor    date,                                 -- earliest start stated by the owner
  forecast_start    date not null,
  forecast_finish   date not null,
  actual_start      date,
  actual_finish     date,
  accepted_quantity numeric(18, 4) not null default 0,
  resources         text,
  evidence_needed   text,
  state             text not null default 'planned' check (state in ('planned', 'active', 'complete', 'cancelled')),
  cancel_reason     text,
  created_by        uuid not null references public.people(id),
  created_at        timestamptz not null default now(),
  updated_at        timestamptz not null default now(),
  unique (project_id, code)
);
create index activities_package_idx on public.activities (package_id);
create index activities_owner_idx on public.activities (owner_id) where state in ('planned', 'active');
create trigger activities_touch before update on public.activities for each row execute function app.touch_updated_at();

create table public.activity_links (
  id             uuid primary key default gen_random_uuid(),
  activity_id    uuid not null references public.activities(id),
  predecessor_id uuid not null references public.activities(id),
  relation       text not null default 'FS' check (relation in ('FS', 'SS', 'FF')),
  lag_days       int not null default 0 check (lag_days between 0 and 365),
  kind           text not null default 'hard' check (kind in ('hard', 'advisory')),
  created_by     uuid not null references public.people(id),
  created_at     timestamptz not null default now(),
  unique (activity_id, predecessor_id),
  check (activity_id <> predecessor_id)
);
create index activity_links_predecessor_idx on public.activity_links (predecessor_id);

-- A51 / A52: one row per reported delay. A record of effect, never an entitlement.
create table public.activity_delays (
  id                uuid primary key default gen_random_uuid(),
  ref               text not null unique,
  project_id        uuid not null references public.projects(id),
  activity_id       uuid not null references public.activities(id),
  first_impact_on   date not null,
  reason            text not null,
  document_id       uuid references public.documents(id),
  prior_finish      date not null,
  forecast_finish   date not null,
  owner_id          uuid not null references public.people(id),
  notice_possible   boolean not null default false,
  recovery_action   text,
  recovery_cost     boolean not null default false,        -- a cost effect exists. The amount belongs to Finance.
  recorded_by       uuid not null references public.people(id),
  recorded_at       timestamptz not null default now()
);
create index activity_delays_activity_idx on public.activity_delays (activity_id);
create index activity_delays_project_idx on public.activity_delays (project_id);

-- E09: measured work on an activity, reported first and accepted separately.
create table public.progress_entries (
  id                uuid primary key default gen_random_uuid(),
  project_id        uuid not null references public.projects(id),
  activity_id       uuid not null references public.activities(id),
  work_date         date not null,
  location          text,
  quantity_reported numeric(18, 4) not null check (quantity_reported > 0),
  quantity_accepted numeric(18, 4),
  document_id       uuid references public.documents(id),
  note              text,
  state             text not null default 'reported' check (state in ('reported', 'accepted', 'returned')),
  reported_by       uuid not null references public.people(id),
  reported_at       timestamptz not null default now(),
  decided_by        uuid references public.people(id),
  decided_at        timestamptz,
  decision_note     text
);
create index progress_entries_activity_idx on public.progress_entries (activity_id);
create index progress_entries_open_idx on public.progress_entries (project_id) where state = 'reported';

-- EN08: production by lot, local or overseas.
create table public.production_lots (
  id                  uuid primary key default gen_random_uuid(),
  ref                 text not null unique,
  project_id          uuid not null references public.projects(id),
  package_id          uuid not null references public.work_packages(id),
  submittal_id        uuid references public.submittals(id),
  name                text not null,
  maker               text not null,
  workshop            text not null check (workshop in ('local', 'overseas')),
  order_reference     text,
  quantity            numeric(18, 4) not null check (quantity > 0),
  unit                text not null,
  drawing_document_id uuid references public.documents(id),
  sample_ref          text,
  promised_on         date,
  forecast_on         date,
  responsible_id      uuid not null references public.people(id),
  state               text not null default 'planned' check (state in ('planned', 'producing', 'complete', 'cancelled')),
  released_by         uuid references public.people(id),
  released_at         timestamptz,
  created_by          uuid not null references public.people(id),
  created_at          timestamptz not null default now(),
  updated_at          timestamptz not null default now()
);
create index production_lots_project_idx on public.production_lots (project_id);
create index production_lots_submittal_idx on public.production_lots (submittal_id) where submittal_id is not null;
create trigger production_lots_touch before update on public.production_lots for each row execute function app.touch_updated_at();

create table public.lot_reports (
  id            uuid primary key default gen_random_uuid(),
  lot_id        uuid not null references public.production_lots(id),
  seq           int not null,
  reported_on   date not null,
  operation     text,
  basis         text not null check (basis in ('cumulative', 'increase')),
  quantity      numeric(18, 4) not null check (quantity >= 0),     -- as the maker wrote it
  cumulative    numeric(18, 4),                                    -- null while the figure is in question
  increase      numeric(18, 4),
  expected_on   date,
  document_id   uuid references public.documents(id),
  note          text,
  in_question   boolean not null default false,
  recorded_by   uuid not null references public.people(id),
  recorded_at   timestamptz not null default now(),
  unique (lot_id, seq)
);
create trigger lot_reports_immutable before update or delete on public.lot_reports for each row execute function app.block_mutation();

-- ---------------------------------------------------------------------------------------------
-- Shared helpers
-- ---------------------------------------------------------------------------------------------
create or replace function app.person_works_on(p_person uuid, p_project uuid)
returns boolean language sql stable security definer set search_path = '' as $$
  select app.person_is_active(p_person) and (
         app.person_is_project_member(p_person, p_project)
      or exists (select 1 from public.tasks t where t.project_id = p_project and t.owner_id = p_person
                  and t.state in ('assigned', 'ready', 'active', 'blocked', 'review', 'correction'))
      or exists (select 1 from public.activities a where a.project_id = p_project and a.owner_id = p_person and a.state in ('planned', 'active'))
      or (app.person_has_role(p_person, 'ENG', p_project, (select lead_division_id from public.projects where id = p_project))
          and app.person_can_read_project(p_person, p_project)))
$$;

-- An independent technical checker: the REV role, or the current technical authority.
create or replace function app.person_checks_work(p_person uuid, p_project uuid)
returns boolean language sql stable security definer set search_path = '' as $$
  select app.person_is_active(p_person) and (
         app.person_has_role(p_person, 'REV', p_project, (select lead_division_id from public.projects where id = p_project))
      or app.is_authority_holder(p_person, 'TEC', p_project))
$$;

-- Technical records may be prepared from pursuit. Physical work needs an executing or testing project.
create or replace function app.eng_project(p_project uuid, p_physical boolean default false)
returns public.projects language plpgsql stable security definer set search_path = '' as $$
declare pr public.projects;
begin
  select * into pr from public.projects where id = p_project;
  if not found then perform app.fail('not_found', 'This item is unavailable.'); end if;
  if pr.is_paused then perform app.fail('policy_hold', 'This project is paused. Work waits until management resumes it.'); end if;
  if p_physical and pr.stage not in ('executing', 'testing', 'aftercare') then
    perform app.fail('invalid_transition', 'Physical work is recorded once the project is executing.');
  elsif pr.stage not in ('pursuit', 'submitted', 'awarded', 'mobilizing', 'executing', 'testing', 'aftercare') then
    perform app.fail('invalid_transition', 'This project is not active.');
  end if;
  return pr;
end $$;

create or replace function app.eng_member(p_actor uuid, p_project uuid)
returns void language plpgsql stable security definer set search_path = '' as $$
begin
  if not app.person_works_on(p_actor, p_project) then
    perform app.fail('forbidden', 'Only people working on this project can record this.');
  end if;
end $$;

create or replace function app.eng_manager(p_actor uuid, p_project uuid)
returns void language plpgsql stable security definer set search_path = '' as $$
begin
  if not app.person_manages_project(p_actor, p_project) then perform app.fail('forbidden', 'Only the project owner can do this.'); end if;
end $$;

create or replace function app.eng_package(p_package uuid, p_project uuid)
returns uuid language plpgsql stable security definer set search_path = '' as $$
begin
  if p_package is not null and not exists (select 1 from public.work_packages where id = p_package and project_id = p_project and state <> 'cancelled') then
    perform app.fail('invalid_input', 'Choose a work package of this project.');
  end if;
  return p_package;
end $$;

create or replace function app.eng_person(p_person uuid, p_what text)
returns uuid language plpgsql stable security definer set search_path = '' as $$
begin
  if p_person is null then perform app.fail('missing_fields', 'Missing required information: ' || p_what || '.'); end if;
  if not app.person_is_active(p_person) then perform app.fail('invalid_input', 'Choose an active employee as ' || p_what || '.'); end if;
  return p_person;
end $$;

-- A fixed revision of a readable record with a file. Returns null when no record was given.
create or replace function app.eng_evidence(p_actor uuid, p_document uuid, p_project uuid)
returns uuid language plpgsql stable security definer set search_path = '' as $$
declare d public.documents;
begin
  if p_document is null then return null; end if;
  select * into d from public.documents where id = p_document;
  if not found or not app.person_can_read_document(p_actor, p_document) then perform app.fail('not_found', 'This record is unavailable.'); end if;
  if d.project_id is distinct from p_project then perform app.fail('invalid_input', 'File the record in this project first.'); end if;
  if d.current_revision_id is null or not app.revision_is_evidence(d.current_revision_id) then
    perform app.fail('missing_evidence', 'The record needs a registered or approved revision with a readable file.');
  end if;
  return d.current_revision_id;
end $$;

create or replace function app.eng_link(p_actor uuid, p_document uuid, p_revision uuid, p_type text, p_id uuid)
returns void language sql security definer set search_path = '' as $$
  insert into public.document_links (document_id, revision_id, entity_type, entity_id, purpose, created_by)
  select p_document, p_revision, p_type, p_id, 'evidence', p_actor where p_document is not null on conflict do nothing
$$;

-- One accountable task through the ordinary engine: acknowledged, reviewed and escalated like any other.
create or replace function app.eng_task(p_project uuid, p_package uuid, p_actor uuid, p_owner uuid, p_reviewer uuid,
  p_title text, p_result text, p_checklist text, p_due timestamptz, p_key text)
returns uuid language plpgsql security definer set search_path = '' as $$
declare v_id uuid := gen_random_uuid(); v_ref text; t public.tasks;
begin
  if p_due is null or p_due <= now() then perform app.fail('invalid_input', 'The due time must be in the future.'); end if;
  v_ref := app.next_ref('task', 'LC-T', 6);
  insert into public.tasks (id, ref, kind, title, intended_result, project_id, work_package_id, receiving_division_id, creator_id, chain_id,
    acceptance_checklist, recurrence_key)
  select v_id, v_ref, 'controlled', p_title, p_result, p_project, p_package, pr.lead_division_id, p_actor, v_id, p_checklist, p_key
    from public.projects pr where pr.id = p_project;
  perform app.log_event(p_actor, 'W01', 'task', v_id, v_ref, p_project, null, 'draft');
  select * into t from public.tasks where id = v_id;
  perform app.task_do_assign(t, p_actor, p_owner, p_reviewer, null, null, p_due, null, null, 'W05', null);
  return v_id;
end $$;

-- Working days from the approved calendar. Day 1 is the start day itself.
create or replace function app.is_working_day(p_date date)
returns boolean language sql stable security definer set search_path = '' as $$
  select coalesce(jsonb_array_length((select c.week from public.calendars c where c.id = app.default_calendar_id()) -> extract(isodow from p_date)::int::text), 0) > 0
$$;

create or replace function app.add_working_days(p_date date, p_days int)
returns date language plpgsql stable security definer set search_path = '' as $$
declare v date := p_date; n int := p_days; guard int := 0;
begin
  while not app.is_working_day(v) and guard < 14 loop v := v + 1; guard := guard + 1; end loop;
  if guard = 14 then return p_date + p_days; end if;                    -- a calendar without working days
  while n > 0 loop v := v + 1; if app.is_working_day(v) then n := n - 1; end if; end loop;
  return v;
end $$;

-- ---------------------------------------------------------------------------------------------
-- What still holds a technical document, with the person who can supply it
-- ---------------------------------------------------------------------------------------------
create or replace function app.design_blockers(p_document uuid, p_revising boolean default false)
returns jsonb language sql stable security definer set search_path = '' as $$
  select coalesce(jsonb_agg(x), '[]'::jsonb) from (
    select jsonb_build_object('kind', 'input', 'id', i.id, 'who', app.person_name(i.owner_id), 'due', i.need_by,
             'text', case i.state when 'missing' then 'Input missing: ' || i.name || ' (' || i.ref || ')'
                                  else 'Assumption not verified: ' || i.name || ' (' || i.ref || ')' end) as x
      from public.design_links l join public.design_inputs i on i.id = l.target_id
     where l.document_id = p_document and l.target_kind = 'input' and (i.state = 'missing' or (i.state = 'assumed' and i.is_critical))
    union all
    select jsonb_build_object('kind', 'rfi', 'id', q.id, 'who', app.person_name(q.owner_id), 'due', q.required_by,
             'text', 'Question not settled: ' || q.ref || case q.state when 'answered' then ' (answered, effect not assessed)' else '' end)
      from public.design_links l join public.rfis q on q.id = l.target_id
     where l.document_id = p_document and l.target_kind = 'rfi' and q.state in ('open', 'answered')
    union all
    select jsonb_build_object('kind', 'submittal', 'id', s.id, 'who', app.person_name(s.created_by), 'due', null,
             'text', 'Material not approved: ' || s.model || ' (' || s.ref || ')')
      from public.design_links l join public.submittals s on s.id = l.target_id
     where l.document_id = p_document and l.target_kind = 'submittal' and s.state not in ('approved', 'replaced')
    union all
    select jsonb_build_object('kind', 'document', 'id', d.id, 'who', app.person_name(d.owner_id), 'due', null,
             'text', 'Source has no released revision: ' || d.ref || ' ' || d.title)
      from public.design_links l join public.documents d on d.id = l.target_id
     where l.document_id = p_document and l.target_kind = 'document'
       and not exists (select 1 from public.document_revisions v where v.id = d.current_revision_id and v.state in ('approved', 'registered'))
    union all
    select jsonb_build_object('kind', 'requirement', 'id', r.id, 'who', app.person_name(r.created_by), 'due', null, 'text', 'Requirement not confirmed: ' || r.ref)
      from public.design_links l join public.requirements r on r.id = l.target_id
     where l.document_id = p_document and l.target_kind = 'requirement' and r.state = 'draft'
    union all
    select jsonb_build_object('kind', 'impact', 'id', m.id, 'who', app.person_name((select pm_id from public.projects where id = m.project_id)), 'due', null,
             'text', case m.state when 'awaiting' then 'Effect not assessed: ' else 'Needs revision: ' end || m.cause_text)
      from public.impact_items m
     where m.target_kind = 'document' and m.target_id = p_document
       and (m.state = 'awaiting' or (m.state = 'affected' and m.settled_at is null and not p_revising))) z
$$;

create or replace function app.blocker_text(p jsonb)
returns text language sql immutable set search_path = '' as $$
  select string_agg((x ->> 'text') || coalesce(' — ' || (x ->> 'who'), ''), '; ') from jsonb_array_elements(p) x
$$;

-- Flag everything that relied on something that changed.
create or replace function app.raise_impacts(p_project uuid, p_cause_kind text, p_cause uuid, p_target_kind text, p_target uuid, p_text text)
returns int language plpgsql security definer set search_path = '' as $$
declare v_count int; v_pm uuid; v_ref text;
begin
  with ins as (
    insert into public.impact_items (project_id, cause_kind, cause_id, cause_text, target_kind, target_id, label)
    select p_project, p_cause_kind, p_cause, p_text, 'document', d.id, d.ref || ' ' || d.title
      from public.design_links l join public.documents d on d.id = l.document_id
     where l.target_kind = p_target_kind and l.target_id = p_target and d.status = 'active'
    union all
    select p_project, p_cause_kind, p_cause, p_text, 'lot', o.id, o.ref || ' ' || o.name
      from public.production_lots o
     where o.state <> 'cancelled' and ((p_target_kind = 'submittal' and o.submittal_id = p_target) or (p_target_kind = 'document' and o.drawing_document_id = p_target))
    union all
    select p_project, p_cause_kind, p_cause, p_text, 'quality_point', q.id, q.code || ' ' || q.title
      from public.quality_points q
     where q.state = 'active' and ((p_target_kind = 'document' and q.method_document_id = p_target) or (p_target_kind = 'requirement' and q.requirement_id = p_target))
    on conflict do nothing returning 1)
  select count(*) into v_count from ins;
  if v_count > 0 then
    select pm_id, ref into v_pm, v_ref from public.projects where id = p_project;
    perform app.notify(v_pm, 'action', 'A change may affect released work', p_text, 'project', p_project, v_ref, 'impact',
      'impact:' || p_cause::text || ':' || (select max(created_at)::text from public.impact_items where cause_id = p_cause));
  end if;
  return v_count;
end $$;

-- EQ01: a technical document cannot be released or issued for work while its basis is open.
create or replace function app.guard_design_release()
returns trigger language plpgsql security definer set search_path = '' as $$
declare v jsonb; d public.documents; v_old text;
begin
  if new.state = 'approved' and old.state is distinct from 'approved' then
    v := app.design_blockers(new.document_id, true);
    if jsonb_array_length(v) > 0 then
      perform app.fail('blocked_dependency', 'This document cannot be released yet. ' || app.blocker_text(v) || '.');
    end if;
  end if;
  return new;
end $$;
create trigger document_revisions_design_guard before update of state on public.document_revisions
  for each row execute function app.guard_design_release();

create or replace function app.follow_design_release()
returns trigger language plpgsql security definer set search_path = '' as $$
declare d public.documents;
begin
  if new.state not in ('approved', 'registered') or (tg_op = 'UPDATE' and old.state = new.state) then return null; end if;
  select * into d from public.documents where id = new.document_id;
  if d.project_id is null then return null; end if;
  -- the corrected revision settles what was found affected before it was opened
  update public.impact_items set settled_at = now(), settled_by = new.author_id, settled_note = 'Released ' || new.label
   where target_kind = 'document' and target_id = d.id and state = 'affected' and settled_at is null and assessed_at <= new.created_at;
  if new.rev_no > 0 then
    perform app.raise_impacts(d.project_id, 'document', d.id, 'document', d.id, d.ref || ' ' || d.title || ' is now ' || new.label);
  end if;
  return null;
end $$;
create trigger document_revisions_follow after insert or update of state on public.document_revisions
  for each row execute function app.follow_design_release();

-- E02: the checker of a calculation or design must hold the reviewer role or the technical authority.
alter function app.op_document_submit(uuid, jsonb) rename to document_submit_core;
create or replace function app.op_document_submit(p_actor uuid, p jsonb)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare d public.documents; v_reviewer uuid := app.j_uuid(p, 'reviewer_id');
begin
  select x.* into d from public.documents x join public.document_revisions v on v.document_id = x.id where v.id = app.j_uuid(p, 'revision_id');
  if d.filing_class_code in ('FILE.A21', 'FILE.A22') and d.project_id is not null and coalesce(p ->> 'route', 'check') in ('check', 'check_release')
     and v_reviewer is not null and v_reviewer <> p_actor and not app.person_checks_work(v_reviewer, d.project_id) then
    perform app.fail('forbidden', 'Choose a qualified checker: someone with the reviewer role or the technical authority.');
  end if;
  return app.document_submit_core(p_actor, p);
end $$;

-- Each purpose is separate (p.6). A proposal picture or a workshop issue never authorises installation.
create or replace function app.use_permits(p_use text, p_purpose text)
returns boolean language sql immutable set search_path = '' as $$
  select case p_purpose
    when 'fabrication' then coalesce(p_use, '') in ('fabrication', 'fabrication_installation')
    when 'installation' then coalesce(p_use, '') in ('installation', 'fabrication_installation')
    when 'as_built' then coalesce(p_use, '') = 'as_built'
    else true end
$$;

create or replace function app.guard_issue_purpose()
returns trigger language plpgsql security definer set search_path = '' as $$
declare v public.document_revisions; d public.documents; b jsonb;
begin
  new.purpose := case lower(btrim(new.purpose)) when 'fabrication' then 'fabrication' when 'installation' then 'installation'
    when 'as-built' then 'as_built' when 'as built' then 'as_built' when 'as_built' then 'as_built' else new.purpose end;
  if new.purpose not in ('fabrication', 'installation', 'as_built') then return new; end if;
  select * into v from public.document_revisions where id = new.revision_id;
  select * into d from public.documents where id = new.document_id;
  if d.filing_class_code = 'FILE.A23' then
    perform app.fail('policy_hold', 'A visualization is a communication record. It cannot be issued for fabrication or installation.');
  end if;
  if v.state <> 'approved' or not app.use_permits(v.approved_use, new.purpose) then
    perform app.fail('policy_hold', 'Revision ' || v.label || ' was not released for ' || replace(new.purpose, '_', '-')
      || '. Release it for that use first.');
  end if;
  b := app.design_blockers(d.id);
  if jsonb_array_length(b) > 0 then
    perform app.fail('blocked_dependency', 'This document cannot be issued for work. ' || app.blocker_text(b) || '.');
  end if;
  return new;
end $$;
create trigger document_issues_purpose before insert on public.document_issues for each row execute function app.guard_issue_purpose();

-- The issue in force for a use and place. A later withdrawal for that place wins over a general issue (EQ05).
create or replace function app.valid_issue(p_document uuid, p_purpose text, p_location text, p_package uuid)
returns uuid language sql stable security definer set search_path = '' as $$
  select i.id from public.document_issues i
   where i.document_id = p_document and i.purpose = p_purpose and i.status = 'current'
     and (i.work_package_id is null or p_package is null or i.work_package_id = p_package)
     and (i.zone is null or (p_location is not null and lower(btrim(i.zone)) = lower(btrim(p_location))))
     and not exists (select 1 from public.document_issues w
                      where w.document_id = i.document_id and w.purpose = i.purpose and w.status = 'withdrawn' and w.status_changed_at > i.issued_at
                        and (w.zone is null or (p_location is not null and lower(btrim(w.zone)) = lower(btrim(p_location)))))
   order by i.zone nulls last, i.issued_at desc limit 1
$$;

-- ---------------------------------------------------------------------------------------------
-- EN01 / EN02 Requirements, inputs and what relies on them
-- ---------------------------------------------------------------------------------------------
create or replace function app.op_requirement_save(p_actor uuid, p jsonb)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare r public.requirements; pr public.projects; v_id uuid := app.j_uuid(p, 'requirement_id'); v_doc uuid := app.j_uuid(p, 'source_document_id'); v_rev uuid;
begin
  if v_id is not null then
    select * into r from public.requirements where id = v_id for update;
    if not found then perform app.fail('not_found', 'This item is unavailable.'); end if;
    if r.state <> 'draft' then perform app.fail('invalid_transition', 'A confirmed requirement is fixed. Withdraw it and register the new wording.'); end if;
  end if;
  perform app.require_fields(p, 'wording', 'source_kind');
  pr := app.eng_project(coalesce(r.project_id, app.j_uuid(p, 'project_id')));
  perform app.eng_member(p_actor, pr.id);
  v_rev := app.eng_evidence(p_actor, v_doc, pr.id);
  if v_id is null then
    insert into public.requirements (ref, project_id, package_id, source_kind, source_document_id, source_revision_id, clause, wording, location,
      criterion, unit, method, acceptance_by, created_by)
    values (app.next_ref('requirement', 'LC-RQ', 5), pr.id, app.eng_package(app.j_uuid(p, 'package_id'), pr.id), p ->> 'source_kind', v_doc, v_rev,
      app.j_text(p, 'clause'), btrim(p ->> 'wording'), app.j_text(p, 'location'), app.j_text(p, 'criterion'), app.j_text(p, 'unit'),
      app.j_text(p, 'method'), app.j_text(p, 'acceptance_by'), p_actor) returning * into r;
  else
    update public.requirements set package_id = app.eng_package(app.j_uuid(p, 'package_id'), pr.id), source_kind = p ->> 'source_kind',
      source_document_id = coalesce(v_doc, source_document_id), source_revision_id = coalesce(v_rev, source_revision_id), clause = app.j_text(p, 'clause'),
      wording = btrim(p ->> 'wording'), location = app.j_text(p, 'location'), criterion = app.j_text(p, 'criterion'), unit = app.j_text(p, 'unit'),
      method = app.j_text(p, 'method'), acceptance_by = app.j_text(p, 'acceptance_by'), created_by = p_actor, decision_note = null
     where id = r.id returning * into r;
  end if;
  perform app.log_event(p_actor, 'EN01.SAVE', 'requirement', r.id, r.ref, pr.id, null, r.state);
  return jsonb_build_object('requirement_id', r.id, 'ref', r.ref);
end $$;

-- No generic criterion is ever supplied. An incomplete requirement stays open and says why.
create or replace function app.requirement_missing(r public.requirements)
returns text language sql immutable set search_path = '' as $$
  select nullif(concat_ws(', ', case when r.source_document_id is null then 'source document' end, case when r.clause is null then 'clause or reference' end,
    case when r.criterion is null then 'acceptance criterion' end, case when r.method is null then 'verification method' end,
    case when r.acceptance_by is null then 'who can accept it' end), '')
$$;

create or replace function app.op_requirement_decide(p_actor uuid, p jsonb)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare r public.requirements; v_out text := p ->> 'outcome'; v_missing text; v_state text;
begin
  perform app.require_fields(p, 'requirement_id', 'outcome');
  select * into r from public.requirements where id = app.j_uuid(p, 'requirement_id') for update;
  if not found or not app.person_can_read_project(p_actor, r.project_id) then perform app.fail('not_found', 'This item is unavailable.'); end if;
  if v_out = 'withdraw' then
    if r.state = 'withdrawn' then perform app.fail('invalid_transition', 'This requirement was already withdrawn.'); end if;
    if not (app.person_manages_project(p_actor, r.project_id) or app.person_checks_work(p_actor, r.project_id)) then
      perform app.fail('forbidden', 'Only the project owner or a reviewer can withdraw a requirement.');
    end if;
    perform app.require_fields(p, 'note');
    v_state := 'withdrawn';
  elsif v_out in ('confirm', 'return') then
    if r.state <> 'draft' then perform app.fail('invalid_transition', 'This requirement was already decided.'); end if;
    if r.created_by = p_actor or not app.person_checks_work(p_actor, r.project_id) then
      perform app.fail('forbidden', 'An independent reviewer confirms a requirement, never the person who entered it.');
    end if;
    if v_out = 'confirm' then
      v_missing := app.requirement_missing(r);
      if v_missing is not null then perform app.fail('missing_fields', 'Not complete: ' || v_missing || '. Raise a question if the source does not say.'); end if;
      v_state := 'confirmed';
    else
      perform app.require_fields(p, 'note'); v_state := 'draft';
    end if;
  else perform app.fail('invalid_input', 'Choose confirm, return or withdraw.'); end if;
  update public.requirements set state = v_state, decision_note = app.j_text(p, 'note'), decided_by = p_actor, decided_at = now() where id = r.id;
  if v_state = 'withdrawn' then
    perform app.raise_impacts(r.project_id, 'requirement', r.id, 'requirement', r.id, 'Requirement ' || r.ref || ' was withdrawn');
  elsif v_out = 'return' then
    perform app.notify(r.created_by, 'action', 'A requirement needs completing', app.j_text(p, 'note'), 'requirement', r.id, r.ref, 'returned',
      'requirement-return:' || r.id::text || ':' || now()::text);
  end if;
  perform app.log_event(p_actor, 'EN02.' || upper(v_out), 'requirement', r.id, r.ref, r.project_id, r.state, v_state, null, app.j_text(p, 'note'));
  return jsonb_build_object('requirement_id', r.id, 'state', v_state);
end $$;

create or replace function app.op_input_save(p_actor uuid, p jsonb)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare i public.design_inputs; pr public.projects; v_id uuid := app.j_uuid(p, 'input_id'); v_owner uuid; v_doc uuid := app.j_uuid(p, 'source_document_id');
  v_rev uuid; v_value text := app.j_text(p, 'value'); v_state text; v_changed boolean := false;
begin
  if v_id is not null then
    select * into i from public.design_inputs where id = v_id for update;
    if not found or i.state = 'retired' then perform app.fail('not_found', 'This item is unavailable.'); end if;
  end if;
  perform app.require_fields(p, 'name', 'owner_id');
  pr := app.eng_project(coalesce(i.project_id, app.j_uuid(p, 'project_id')));
  perform app.eng_member(p_actor, pr.id);
  v_owner := app.eng_person(app.j_uuid(p, 'owner_id'), 'the person who must verify it');
  if v_owner = p_actor then perform app.fail('authority_conflict', 'Someone else must verify a value you enter.'); end if;
  v_rev := app.eng_evidence(p_actor, v_doc, pr.id);
  -- a value is an assumption until the named person verifies it. An unknown value stays empty.
  v_state := case when v_value is null then 'missing' else 'assumed' end;
  if v_value is not null and app.j_text(p, 'unit') is null then perform app.fail('missing_fields', 'Record the unit. Use "none" for a value without one.'); end if;
  if v_id is null then
    insert into public.design_inputs (ref, project_id, package_id, name, value, unit, origin, intended_use, observed_on, source_document_id, source_revision_id,
      is_critical, state, owner_id, need_by, engineer_id, note)
    values (app.next_ref('design_input', 'LC-IN', 5), pr.id, app.eng_package(app.j_uuid(p, 'package_id'), pr.id), btrim(p ->> 'name'), v_value, app.j_text(p, 'unit'),
      app.j_text(p, 'origin'), app.j_text(p, 'intended_use'), app.j_date(p, 'observed_on'), v_doc, v_rev, app.j_bool(p, 'is_critical', false), v_state, v_owner,
      app.j_date(p, 'need_by'), p_actor, app.j_text(p, 'note')) returning * into i;
  else
    v_changed := i.state = 'verified' and (i.value, i.unit) is distinct from (v_value, app.j_text(p, 'unit'));
    if i.state = 'verified' and not v_changed then perform app.fail('invalid_input', 'This value is already verified. Change it only when the value changes.'); end if;
    perform app.log_event(p_actor, 'EN02.INPUT_CHANGE', 'design_input', i.id, i.ref, pr.id, i.state, v_state, i.revision, app.j_text(p, 'note'),
      jsonb_build_object('previous_value', i.value, 'previous_unit', i.unit, 'value', v_value, 'unit', app.j_text(p, 'unit')));
    update public.design_inputs set package_id = app.eng_package(app.j_uuid(p, 'package_id'), pr.id), name = btrim(p ->> 'name'), value = v_value,
      unit = app.j_text(p, 'unit'), origin = app.j_text(p, 'origin'), intended_use = app.j_text(p, 'intended_use'), observed_on = app.j_date(p, 'observed_on'),
      source_document_id = coalesce(v_doc, source_document_id), source_revision_id = coalesce(v_rev, source_revision_id),
      is_critical = app.j_bool(p, 'is_critical', false), state = v_state, revision = revision + 1, owner_id = v_owner, need_by = app.j_date(p, 'need_by'),
      engineer_id = p_actor, verified_by = null, verified_at = null, note = app.j_text(p, 'note') where id = i.id returning * into i;
    if v_changed then perform app.raise_impacts(pr.id, 'input', i.id, 'input', i.id, 'Input ' || i.name || ' (' || i.ref || ') changed'); end if;
  end if;
  perform app.close_inbox('design_input', i.id);
  perform app.notify(v_owner, 'action', case v_state when 'missing' then 'A design input is needed from you' else 'Verify an assumed design value' end,
    i.name, 'design_input', i.id, i.ref, 'verify', 'input:' || i.id::text || ':' || i.revision::text, app.j_date(p, 'need_by')::timestamptz);
  if v_id is null then perform app.log_event(p_actor, 'EN02.INPUT', 'design_input', i.id, i.ref, pr.id, null, v_state); end if;
  return jsonb_build_object('input_id', i.id, 'ref', i.ref, 'state', v_state);
end $$;

create or replace function app.op_input_verify(p_actor uuid, p jsonb)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare i public.design_inputs; v_value text; v_unit text; v_doc uuid := app.j_uuid(p, 'source_document_id'); v_rev uuid;
begin
  perform app.require_fields(p, 'input_id', 'value', 'unit', 'origin');
  select * into i from public.design_inputs where id = app.j_uuid(p, 'input_id') for update;
  if not found then perform app.fail('not_found', 'This item is unavailable.'); end if;
  if i.state not in ('missing', 'assumed') then perform app.fail('invalid_transition', 'This value is not waiting for verification.'); end if;
  if i.owner_id is distinct from p_actor then perform app.fail('forbidden', 'This value is verified by ' || app.person_name(i.owner_id) || '.'); end if;
  if i.engineer_id = p_actor then perform app.fail('authority_conflict', 'Someone else must verify a value you entered.'); end if;
  if v_doc is not null then v_rev := app.eng_evidence(p_actor, v_doc, i.project_id); end if;
  v_value := btrim(p ->> 'value'); v_unit := btrim(p ->> 'unit');
  update public.design_inputs set value = v_value, unit = v_unit, origin = btrim(p ->> 'origin'), state = 'verified', verified_by = p_actor, verified_at = now(),
    source_document_id = coalesce(v_doc, source_document_id), source_revision_id = coalesce(v_rev, source_revision_id) where id = i.id;
  perform app.close_inbox('design_input', i.id);
  -- an assumption that proves wrong affects everything already built on it
  if i.state = 'assumed' and (i.value, i.unit) is distinct from (v_value, v_unit) then
    perform app.raise_impacts(i.project_id, 'input', i.id, 'input', i.id, 'Input ' || i.name || ' (' || i.ref || ') was verified as ' || v_value || ' ' || v_unit);
  end if;
  perform app.log_event(p_actor, 'EN02.INPUT_VERIFY', 'design_input', i.id, i.ref, i.project_id, i.state, 'verified', i.revision, null,
    jsonb_build_object('assumed', i.value, 'value', v_value, 'unit', v_unit));
  perform app.notify(i.engineer_id, 'info', 'A design value was verified', i.name, 'design_input', i.id, i.ref, 'outcome', 'input-verified:' || i.id::text || ':' || i.revision::text);
  return jsonb_build_object('input_id', i.id, 'state', 'verified');
end $$;

create or replace function app.op_design_link(p_actor uuid, p jsonb)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare d public.documents; v_target uuid := app.j_uuid(p, 'target_id'); v_kind text := p ->> 'target_kind'; v_project uuid; v_rev uuid; v_ok boolean;
begin
  perform app.require_fields(p, 'document_id', 'target_kind', 'target_id');
  select * into d from public.documents where id = app.j_uuid(p, 'document_id');
  if not found or d.project_id is null or not app.person_can_read_document(p_actor, d.id) then perform app.fail('not_found', 'This item is unavailable.'); end if;
  perform app.eng_project(d.project_id); perform app.eng_member(p_actor, d.project_id);
  case v_kind
    when 'input' then select project_id into v_project from public.design_inputs where id = v_target and state <> 'retired';
    when 'rfi' then select project_id into v_project from public.rfis where id = v_target and state <> 'withdrawn';
    when 'submittal' then select project_id into v_project from public.submittals where id = v_target and state not in ('refused', 'replaced');
    when 'requirement' then select project_id into v_project from public.requirements where id = v_target and state <> 'withdrawn';
    when 'document' then select project_id, current_revision_id into v_project, v_rev from public.documents where id = v_target and app.person_can_read_document(p_actor, id);
    else perform app.fail('invalid_input', 'Unknown dependency type.');
  end case;
  if v_project is distinct from d.project_id then perform app.fail('invalid_input', 'Choose a record of the same project.'); end if;
  if v_kind = 'document' then
    with recursive up(id) as (
      select l.target_id from public.design_links l where l.document_id = v_target and l.target_kind = 'document'
      union select l.target_id from public.design_links l join up on l.document_id = up.id where l.target_kind = 'document')
    select v_target = d.id or exists (select 1 from up where id = d.id) into v_ok;
    if v_ok then perform app.fail('invalid_input', 'This would make two documents rely on each other.'); end if;
  end if;
  insert into public.design_links (project_id, document_id, target_kind, target_id, target_revision_id, created_by)
  values (d.project_id, d.id, v_kind, v_target, v_rev, p_actor)
  on conflict (document_id, target_kind, target_id) do update set target_revision_id = excluded.target_revision_id;
  perform app.log_event(p_actor, 'EN03.LINK', 'document', d.id, d.ref, d.project_id, null, null, null, null,
    jsonb_build_object('target_kind', v_kind, 'target_id', v_target, 'revision_id', v_rev));
  return jsonb_build_object('document_id', d.id, 'blockers', app.design_blockers(d.id));
end $$;

create or replace function app.op_design_unlink(p_actor uuid, p jsonb)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare l public.design_links; d public.documents;
begin
  perform app.require_fields(p, 'link_id', 'reason');
  select * into l from public.design_links where id = app.j_uuid(p, 'link_id');
  if not found then perform app.fail('not_found', 'This item is unavailable.'); end if;
  -- the author of a held document cannot lift the hold on their own
  if not (app.person_manages_project(p_actor, l.project_id) or app.person_checks_work(p_actor, l.project_id)) then
    perform app.fail('forbidden', 'Only the project owner or a reviewer can remove a dependency.');
  end if;
  select * into d from public.documents where id = l.document_id;
  if d.owner_id = p_actor then perform app.fail('authority_conflict', 'Someone else must remove a dependency from your own document.'); end if;
  delete from public.design_links where id = l.id;
  perform app.log_event(p_actor, 'EN03.UNLINK', 'document', d.id, d.ref, l.project_id, null, null, null, p ->> 'reason',
    jsonb_build_object('target_kind', l.target_kind, 'target_id', l.target_id));
  return jsonb_build_object('document_id', d.id);
end $$;

-- ---------------------------------------------------------------------------------------------
-- Impact assessment (p.5, p.6, p.19)
-- ---------------------------------------------------------------------------------------------
create or replace function app.op_impact_add(p_actor uuid, p jsonb)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare s public.submittals; d public.documents; v_project uuid; v_text text; v_kind text := p ->> 'cause_kind'; v_id uuid;
begin
  perform app.require_fields(p, 'cause_kind', 'cause_id', 'label');
  if v_kind = 'submittal' then
    select * into s from public.submittals where id = app.j_uuid(p, 'cause_id'); v_project := s.project_id; v_text := 'Proposed ' || s.model || ' (' || s.ref || ')';
  elsif v_kind = 'document' then
    select * into d from public.documents where id = app.j_uuid(p, 'cause_id'); v_project := d.project_id; v_text := d.ref || ' ' || d.title || ' changed';
  else perform app.fail('invalid_input', 'Unknown cause.'); end if;
  if v_project is null then perform app.fail('not_found', 'This item is unavailable.'); end if;
  perform app.eng_project(v_project); perform app.eng_member(p_actor, v_project);
  insert into public.impact_items (project_id, cause_kind, cause_id, cause_text, target_kind, label)
  values (v_project, v_kind, app.j_uuid(p, 'cause_id'), v_text, 'work', btrim(p ->> 'label')) returning id into v_id;
  perform app.log_event(p_actor, 'IMPACT.ADD', 'project', v_project, null, v_project, null, 'awaiting', null, null, jsonb_build_object('impact_id', v_id, 'label', p ->> 'label'));
  return jsonb_build_object('impact_id', v_id);
end $$;

create or replace function app.op_impact_assess(p_actor uuid, p jsonb)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare m public.impact_items; v_state text := p ->> 'outcome';
begin
  perform app.require_fields(p, 'impact_id', 'outcome', 'reason');
  select * into m from public.impact_items where id = app.j_uuid(p, 'impact_id') for update;
  if not found then perform app.fail('not_found', 'This item is unavailable.'); end if;
  perform app.eng_member(p_actor, m.project_id);
  if m.settled_at is not null then perform app.fail('invalid_transition', 'This effect was already settled.'); end if;
  if v_state not in ('affected', 'unaffected') then perform app.fail('invalid_input', 'Choose affected or unaffected.'); end if;
  -- lifting a hold that was found necessary takes an independent technical person
  if m.state <> 'awaiting' and not app.person_checks_work(p_actor, m.project_id) then
    perform app.fail('forbidden', 'A recorded assessment can be changed only by a reviewer or the technical authority.');
  end if;
  update public.impact_items set state = v_state, reason = btrim(p ->> 'reason'), assessed_by = p_actor, assessed_at = now() where id = m.id;
  perform app.log_event(p_actor, 'IMPACT.ASSESS', 'project', m.project_id, null, m.project_id, m.state, v_state, null, p ->> 'reason',
    jsonb_build_object('impact_id', m.id, 'label', m.label, 'cause', m.cause_text));
  return jsonb_build_object('impact_id', m.id, 'state', v_state);
end $$;

-- A document settles itself with its next release, a test with its retest. Other work is settled here.
create or replace function app.op_impact_settle(p_actor uuid, p jsonb)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare m public.impact_items;
begin
  perform app.require_fields(p, 'impact_id', 'note');
  select * into m from public.impact_items where id = app.j_uuid(p, 'impact_id') for update;
  if not found then perform app.fail('not_found', 'This item is unavailable.'); end if;
  if not (app.person_manages_project(p_actor, m.project_id) or app.person_checks_work(p_actor, m.project_id)) then
    perform app.fail('forbidden', 'Only the project owner or a reviewer can settle an effect.');
  end if;
  if m.state <> 'affected' or m.settled_at is not null then perform app.fail('invalid_transition', 'Only an open effect can be settled.'); end if;
  if m.target_kind = 'document' then perform app.fail('policy_hold', 'Release a corrected revision of the document. That settles the effect.'); end if;
  if m.target_kind = 'inspection' then perform app.fail('policy_hold', 'Record the retest. An accepted retest settles the effect.'); end if;
  update public.impact_items set settled_at = now(), settled_by = p_actor, settled_note = btrim(p ->> 'note') where id = m.id;
  perform app.log_event(p_actor, 'IMPACT.SETTLE', 'project', m.project_id, null, m.project_id, 'affected', 'settled', null, p ->> 'note',
    jsonb_build_object('impact_id', m.id, 'label', m.label));
  return jsonb_build_object('impact_id', m.id);
end $$;

-- ---------------------------------------------------------------------------------------------
-- A25 Questions
-- ---------------------------------------------------------------------------------------------
create or replace function app.op_rfi_save(p_actor uuid, p jsonb)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare q public.rfis; pr public.projects; v_id uuid := app.j_uuid(p, 'rfi_id'); v_doc uuid := app.j_uuid(p, 'document_id'); v_owner uuid; v_due date; v_pack uuid[]; v_docs uuid[];
begin
  if v_id is not null then
    select * into q from public.rfis where id = v_id for update;
    if not found then perform app.fail('not_found', 'This item is unavailable.'); end if;
    if q.state <> 'open' then perform app.fail('invalid_transition', 'This question was already answered.'); end if;
  end if;
  perform app.require_fields(p, 'question', 'respondent', 'required_by');
  pr := app.eng_project(coalesce(q.project_id, app.j_uuid(p, 'project_id')));
  perform app.eng_member(p_actor, pr.id);
  v_owner := app.eng_person(coalesce(app.j_uuid(p, 'owner_id'), p_actor), 'follow-up owner');
  v_due := app.j_date(p, 'required_by');
  select coalesce(array_agg(x::uuid), '{}') into v_pack from jsonb_array_elements_text(case jsonb_typeof(p -> 'package_ids') when 'array' then p -> 'package_ids' else '[]'::jsonb end) x where x <> '';
  if exists (select 1 from unnest(v_pack) x where not exists (select 1 from public.work_packages w where w.id = x and w.project_id = pr.id)) then
    perform app.fail('invalid_input', 'Choose work packages of this project.');
  end if;
  perform app.eng_evidence(p_actor, v_doc, pr.id);
  if v_id is null then
    insert into public.rfis (ref, project_id, package_ids, question, proposed_option, respondent, document_id, original_required_by, required_by, sent_on, sent_reference, owner_id, created_by)
    values (app.next_ref('rfi', 'LC-RFI', 5), pr.id, v_pack, btrim(p ->> 'question'), app.j_text(p, 'proposed_option'), btrim(p ->> 'respondent'), v_doc, v_due, v_due,
      app.j_date(p, 'sent_on'), app.j_text(p, 'sent_reference'), v_owner, p_actor) returning * into q;
    -- the documents that wait for the answer are held from the start
    select coalesce(array_agg(x::uuid), '{}') into v_docs from jsonb_array_elements_text(case jsonb_typeof(p -> 'held_document_ids') when 'array' then p -> 'held_document_ids' else '[]'::jsonb end) x where x <> '';
    insert into public.design_links (project_id, document_id, target_kind, target_id, created_by)
    select pr.id, d.id, 'rfi', q.id, p_actor from public.documents d where d.id = any (v_docs) and d.project_id = pr.id;
  else
    update public.rfis set package_ids = v_pack, question = btrim(p ->> 'question'), proposed_option = app.j_text(p, 'proposed_option'), respondent = btrim(p ->> 'respondent'),
      document_id = coalesce(v_doc, document_id), required_by = v_due, sent_on = app.j_date(p, 'sent_on'), sent_reference = app.j_text(p, 'sent_reference'), owner_id = v_owner
     where id = q.id returning * into q;
    perform app.cancel_timers('rfi', q.id);
  end if;
  perform app.set_timer('rfi', q.id, 'answer', 'overdue', (v_due + 1)::timestamp at time zone 'Africa/Addis_Ababa', jsonb_build_object('required_by', v_due));
  perform app.log_event(p_actor, 'RFI.SAVE', 'rfi', q.id, q.ref, pr.id, null, 'open', null, null, jsonb_build_object('required_by', v_due));
  return jsonb_build_object('rfi_id', q.id, 'ref', q.ref);
end $$;

create or replace function app.op_rfi_answer(p_actor uuid, p jsonb)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare q public.rfis; v_doc uuid := app.j_uuid(p, 'document_id');
begin
  perform app.require_fields(p, 'rfi_id', 'response', 'document_id');
  select * into q from public.rfis where id = app.j_uuid(p, 'rfi_id') for update;
  if not found then perform app.fail('not_found', 'This item is unavailable.'); end if;
  if q.state <> 'open' then perform app.fail('invalid_transition', 'This question was already answered.'); end if;
  perform app.eng_member(p_actor, q.project_id);
  perform app.eng_evidence(p_actor, v_doc, q.project_id);
  update public.rfis set state = 'answered', response = btrim(p ->> 'response'), response_document_id = v_doc, answered_at = now() where id = q.id;
  perform app.cancel_timers('rfi', q.id); perform app.close_inbox('rfi', q.id);
  perform app.notify(q.created_by, 'action', 'An answer arrived. Assess its effect', q.question, 'rfi', q.id, q.ref, 'assess', 'rfi-answer:' || q.id::text);
  perform app.log_event(p_actor, 'RFI.ANSWER', 'rfi', q.id, q.ref, q.project_id, 'open', 'answered');
  return jsonb_build_object('rfi_id', q.id, 'state', 'answered');
end $$;

-- Receipt alone releases nothing. The engineer states what the answer means.
create or replace function app.op_rfi_settle(p_actor uuid, p jsonb)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare q public.rfis; v_d text := p ->> 'disposition'; v_note text; v_state text := 'settled'; v_pm uuid; v_ref text;
begin
  perform app.require_fields(p, 'rfi_id', 'disposition', 'note');
  v_note := btrim(p ->> 'note');
  select * into q from public.rfis where id = app.j_uuid(p, 'rfi_id') for update;
  if not found then perform app.fail('not_found', 'This item is unavailable.'); end if;
  perform app.eng_member(p_actor, q.project_id);
  if v_d = 'withdrawn' then
    if q.state not in ('open', 'answered') or not app.person_manages_project(p_actor, q.project_id) then
      perform app.fail('forbidden', 'Only the project owner can withdraw an open question.');
    end if;
    v_state := 'withdrawn';
  elsif v_d in ('clarified', 'redesign', 'potential_change') then
    if q.state <> 'answered' then perform app.fail('invalid_transition', 'Record the answer first.'); end if;
  else perform app.fail('invalid_input', 'Choose what the answer means.'); end if;
  update public.rfis set state = v_state, disposition = case when v_state = 'settled' then v_d end, disposition_note = v_note, settled_by = p_actor, settled_at = now() where id = q.id;
  perform app.cancel_timers('rfi', q.id); perform app.close_inbox('rfi', q.id);
  if v_d in ('redesign', 'potential_change') then
    perform app.raise_impacts(q.project_id, 'rfi', q.id, 'rfi', q.id, 'Answer to ' || q.ref || ' changes the design basis');
    -- the engineer has just found these affected. No second assessment is asked for.
    update public.impact_items set state = 'affected', reason = v_note, assessed_by = p_actor, assessed_at = now() where cause_id = q.id and state = 'awaiting';
  end if;
  if v_d = 'potential_change' then
    select pm_id, ref into v_pm, v_ref from public.projects where id = q.project_id;
    perform app.notify(v_pm, 'action', 'An answer may change scope, time or cost', 'Log the instruction (E06) and check the notice period. ' || v_note, 'rfi', q.id, q.ref, 'change', 'rfi-change:' || q.id::text);
  end if;
  perform app.log_event(p_actor, 'RFI.SETTLE', 'rfi', q.id, q.ref, q.project_id, q.state, v_state, null, v_note, jsonb_build_object('disposition', v_d));
  return jsonb_build_object('rfi_id', q.id, 'state', v_state);
end $$;

-- ---------------------------------------------------------------------------------------------
-- F05 Submittals and substitutions
-- ---------------------------------------------------------------------------------------------
create or replace function app.op_submittal_save(p_actor uuid, p jsonb)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare s public.submittals; o public.submittals; pr public.projects; v_id uuid := app.j_uuid(p, 'submittal_id'); v_doc uuid := app.j_uuid(p, 'data_document_id');
  v_rev uuid; v_rep uuid := app.j_uuid(p, 'replaces_id'); v_req uuid := app.j_uuid(p, 'requirement_id'); v_lines jsonb := coalesce(p -> 'compliance', '[]'::jsonb); x jsonb; v_impacts int := 0;
begin
  if v_id is not null then
    select * into s from public.submittals where id = v_id for update;
    if not found then perform app.fail('not_found', 'This item is unavailable.'); end if;
    if s.state not in ('draft', 'returned') then perform app.fail('invalid_transition', 'This submittal is fixed. Propose another model as a new submittal.'); end if;
  end if;
  perform app.require_fields(p, 'title', 'specification', 'manufacturer', 'model');
  pr := app.eng_project(coalesce(s.project_id, app.j_uuid(p, 'project_id')));
  perform app.eng_member(p_actor, pr.id);
  if v_req is not null and not exists (select 1 from public.requirements where id = v_req and project_id = pr.id) then perform app.fail('invalid_input', 'Choose a requirement of this project.'); end if;
  v_rev := app.eng_evidence(p_actor, v_doc, pr.id);
  for x in select value from jsonb_array_elements(v_lines) loop
    if coalesce(btrim(x ->> 'requirement'), '') = '' or coalesce(btrim(x ->> 'offered'), '') = '' or coalesce(x ->> 'result', '') not in ('complies', 'exception', 'unclear') then
      perform app.fail('invalid_input', 'Each comparison line needs the requirement, the offered value and the result.');
    end if;
    if x ->> 'result' = 'exception' and coalesce(btrim(x ->> 'exception'), '') = '' then perform app.fail('missing_fields', 'Describe each exception.'); end if;
  end loop;
  if v_id is null then
    if v_rep is not null then
      select * into o from public.submittals where id = v_rep and project_id = pr.id;
      if not found or o.state <> 'approved' then perform app.fail('invalid_input', 'A substitute replaces an approved submittal of this project.'); end if;
      if exists (select 1 from public.submittals z where z.replaces_id = v_rep and z.state in ('draft', 'review', 'returned')) then
        perform app.fail('duplicate', 'A substitute for this model is already being assessed.');
      end if;
    end if;
    insert into public.submittals (ref, project_id, package_id, requirement_id, title, specification, manufacturer, model, quantity, unit, data_document_id, data_revision_id,
      compliance, sample_ref, sample_holder, sample_result, replaces_id, created_by)
    values (app.next_ref('submittal', 'LC-SUB', 5), pr.id, app.eng_package(coalesce(app.j_uuid(p, 'package_id'), o.package_id), pr.id), coalesce(v_req, o.requirement_id), btrim(p ->> 'title'),
      btrim(p ->> 'specification'), btrim(p ->> 'manufacturer'), btrim(p ->> 'model'), app.j_num(p, 'quantity'), app.j_text(p, 'unit'), v_doc, v_rev, v_lines,
      app.j_text(p, 'sample_ref'), app.j_text(p, 'sample_holder'), app.j_text(p, 'sample_result'), v_rep, p_actor) returning * into s;
    -- p.5: every calculation, drawing, lot and test that used the approved model is listed for assessment
    if v_rep is not null then
      v_impacts := app.raise_impacts(pr.id, 'submittal', s.id, 'submittal', v_rep, 'Substitute ' || s.model || ' for ' || o.model || ' (' || s.ref || ')');
    end if;
  else
    update public.submittals set package_id = app.eng_package(app.j_uuid(p, 'package_id'), pr.id), requirement_id = v_req, title = btrim(p ->> 'title'),
      specification = btrim(p ->> 'specification'), manufacturer = btrim(p ->> 'manufacturer'), model = btrim(p ->> 'model'), quantity = app.j_num(p, 'quantity'), unit = app.j_text(p, 'unit'),
      data_document_id = coalesce(v_doc, data_document_id), data_revision_id = coalesce(v_rev, data_revision_id), compliance = v_lines, sample_ref = app.j_text(p, 'sample_ref'),
      sample_holder = app.j_text(p, 'sample_holder'), sample_result = app.j_text(p, 'sample_result'), created_by = p_actor where id = s.id returning * into s;
  end if;
  perform app.eng_link(p_actor, v_doc, v_rev, 'submittal', s.id);
  perform app.log_event(p_actor, 'F05.SAVE', 'submittal', s.id, s.ref, pr.id, null, s.state, null, null, jsonb_build_object('model', s.model, 'replaces', o.ref, 'to_assess', v_impacts));
  return jsonb_build_object('submittal_id', s.id, 'ref', s.ref, 'to_assess', v_impacts);
end $$;

create or replace function app.submittal_open_impacts(p_submittal uuid)
returns text language sql stable security definer set search_path = '' as $$
  select string_agg(label, ', ' order by label) from public.impact_items where cause_kind = 'submittal' and cause_id = p_submittal and state = 'awaiting'
$$;

create or replace function app.op_submittal_submit(p_actor uuid, p jsonb)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare s public.submittals; v_open text; v_request uuid;
begin
  perform app.require_fields(p, 'submittal_id');
  select * into s from public.submittals where id = app.j_uuid(p, 'submittal_id') for update;
  if not found then perform app.fail('not_found', 'This item is unavailable.'); end if;
  perform app.eng_project(s.project_id); perform app.eng_member(p_actor, s.project_id);
  if s.state not in ('draft', 'returned') then perform app.fail('invalid_transition', 'This submittal is not open for submission.'); end if;
  if s.data_revision_id is null then perform app.fail('missing_evidence', 'Attach the manufacturer data sheet.'); end if;
  if jsonb_array_length(s.compliance) = 0 then perform app.fail('missing_fields', 'Compare the offered model with each requirement. A name or a size alone does not show suitability.'); end if;
  if exists (select 1 from jsonb_array_elements(s.compliance) x where x ->> 'result' = 'unclear') then
    perform app.fail('policy_hold', 'Clear the lines marked unclear first. Raise a question to the supplier or client if needed.');
  end if;
  v_open := app.submittal_open_impacts(s.id);
  if v_open is not null then perform app.fail('policy_hold', 'Assess the effect of the substitution on: ' || v_open || '.'); end if;
  update public.submittals set state = 'review', revision = revision + 1 where id = s.id returning * into s;
  v_request := app.open_approval(p_actor, 'F05', 'submittal', s.id, s.ref, s.revision, s.project_id, 'Technical submittal: ' || s.manufacturer || ' ' || s.model,
    jsonb_build_object('submittal_id', s.id), jsonb_build_array(jsonb_build_object('requirement', 'TEC', 'seq', 1, 'label', 'F05 Technical decision')), null, array[s.created_by, p_actor]);
  perform app.log_event(p_actor, 'F05.SUBMIT', 'submittal', s.id, s.ref, s.project_id, 'draft', 'review', s.revision);
  return jsonb_build_object('submittal_id', s.id, 'state', 'review', 'request_id', v_request);
end $$;

create or replace function app.submittal_apply(r public.approval_requests, p_actor uuid, p_outcome text, p_reason text)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare s public.submittals; v_open text; v_state text; v_cond text := app.j_text(coalesce(r.payload -> 'accept', '{}'::jsonb), 'conditions');
begin
  select * into s from public.submittals where id = r.subject_id for update;
  if s.state <> 'review' or s.revision <> r.subject_revision then perform app.fail('stale_version', 'This submittal changed after it was sent for review.'); end if;
  v_state := case p_outcome when 'approve' then 'approved' when 'return' then 'returned' else 'refused' end;
  if v_state = 'approved' then
    v_open := app.submittal_open_impacts(s.id);
    if v_open is not null then perform app.fail('policy_hold', 'The effect on these is not assessed: ' || v_open || '.'); end if;
    if exists (select 1 from jsonb_array_elements(s.compliance) x where x ->> 'result' = 'exception') and v_cond is null then
      perform app.fail('missing_fields', 'This model has exceptions. State the conditions of the approval, or return it.');
    end if;
    if s.replaces_id is not null then update public.submittals set state = 'replaced' where id = s.replaces_id; end if;
  end if;
  update public.submittals set state = v_state, conditions = v_cond, decision_note = p_reason, decided_by = p_actor, decided_at = now() where id = s.id;
  -- a refused substitute changes nothing that was approved before it
  if v_state = 'refused' then
    update public.impact_items set state = 'unaffected', reason = 'The substitute was refused', assessed_by = p_actor, assessed_at = now(), settled_at = now(), settled_by = p_actor
     where cause_kind = 'submittal' and cause_id = s.id and settled_at is null;
  end if;
  perform app.log_event(p_actor, 'F05.' || upper(p_outcome), 'submittal', s.id, s.ref, s.project_id, 'review', v_state, s.revision, coalesce(p_reason, v_cond));
  if v_state <> 'approved' then
    perform app.notify(s.created_by, 'action', 'A submittal was ' || v_state, s.manufacturer || ' ' || s.model, 'submittal', s.id, s.ref, 'revise', 'submittal:' || s.id::text || ':' || s.revision::text);
  end if;
  return jsonb_build_object('submittal_id', s.id, 'state', v_state);
end $$;

-- ---------------------------------------------------------------------------------------------
-- A54 Operating life
-- ---------------------------------------------------------------------------------------------
create or replace function app.life_view(l public.life_records)
returns jsonb language plpgsql stable security definer set search_path = '' as $$
declare v_used numeric; v_missing text;
begin
  v_missing := nullif(concat_ws(', ', case when l.source_document_id is null then 'data sheet' end, case when l.life_low is null then 'life value' end,
    case when l.commissioned_on is null then 'commissioning date' end, case when l.life_unit <> 'years' and l.initial_reading is null then 'starting reading' end,
    case when l.life_unit <> 'years' and l.meter_id is null then 'meter' end), '');
  select cumulative into v_used from public.life_readings where life_id = l.id order by read_on desc, recorded_at desc limit 1;
  return to_jsonb(l) || jsonb_build_object('model', (select manufacturer || ' ' || model from public.submittals where id = l.submittal_id), 'missing', v_missing,
    'responsible_name', app.person_name(l.responsible_id), 'verified_by_name', app.person_name(l.verified_by), 'used', v_used,
    -- remaining use needs a real baseline and a real reading. Otherwise it stays unknown.
    'remaining_low', case when l.life_unit <> 'years' and l.initial_reading is not null and l.life_low is not null and v_used is not null then greatest(l.life_low - v_used, 0) end,
    'readings', (select coalesce(jsonb_agg(jsonb_build_object('read_on', r.read_on, 'reading', r.reading, 'cumulative', r.cumulative, 'meter_id', r.meter_id, 'meter_reset', r.meter_reset,
        'note', r.note, 'by', app.person_name(r.recorded_by)) order by r.read_on desc, r.recorded_at desc), '[]'::jsonb) from public.life_readings r where r.life_id = l.id));
end $$;

create or replace function app.op_life_save(p_actor uuid, p jsonb)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare l public.life_records; s public.submittals; v_id uuid := app.j_uuid(p, 'life_id'); v_doc uuid := app.j_uuid(p, 'source_document_id'); v_rev uuid; v_base uuid := app.j_uuid(p, 'baseline_document_id');
begin
  if v_id is not null then
    select * into l from public.life_records where id = v_id for update;
    if not found then perform app.fail('not_found', 'This item is unavailable.'); end if;
    if exists (select 1 from public.life_readings where life_id = l.id) and app.j_num(p, 'initial_reading') is distinct from l.initial_reading then
      perform app.fail('policy_hold', 'Readings already count from the recorded start. Record a meter change instead.');
    end if;
  end if;
  perform app.require_fields(p, 'rating_text', 'life_unit', 'responsible_id');
  select * into s from public.submittals where id = coalesce(l.submittal_id, app.j_uuid(p, 'submittal_id'));
  if not found then perform app.fail('missing_fields', 'Choose the approved model.'); end if;
  if s.state not in ('approved', 'replaced') then perform app.fail('policy_hold', 'Record operating life for an approved model, not for an unverified variant.'); end if;
  perform app.eng_member(p_actor, s.project_id);
  v_rev := app.eng_evidence(p_actor, v_doc, s.project_id); perform app.eng_evidence(p_actor, v_base, s.project_id);
  if app.j_num(p, 'life_high') is not null and (app.j_num(p, 'life_low') is null or app.j_num(p, 'life_high') < app.j_num(p, 'life_low')) then
    perform app.fail('invalid_input', 'The upper value must not be below the lower value.');
  end if;
  if v_id is null then
    insert into public.life_records (ref, project_id, submittal_id, rating_text, life_unit, responsible_id, created_by)
    values (app.next_ref('life', 'LC-LIFE', 5), s.project_id, s.id, btrim(p ->> 'rating_text'), p ->> 'life_unit', app.eng_person(app.j_uuid(p, 'responsible_id'), 'the responsible engineer'), p_actor) returning * into l;
  end if;
  update public.life_records set serial = app.j_text(p, 'serial'), coverage = coalesce(app.j_text(p, 'coverage'), 'component'), rating_text = btrim(p ->> 'rating_text'), life_low = app.j_num(p, 'life_low'),
    life_high = app.j_num(p, 'life_high'), life_unit = p ->> 'life_unit', conditions = app.j_text(p, 'conditions'), source_document_id = coalesce(v_doc, source_document_id),
    source_revision_id = coalesce(v_rev, source_revision_id), source_page = app.j_text(p, 'source_page'), commissioned_on = app.j_date(p, 'commissioned_on'), meter_id = app.j_text(p, 'meter_id'),
    initial_reading = app.j_num(p, 'initial_reading'), baseline_document_id = coalesce(v_base, baseline_document_id), next_review_on = app.j_date(p, 'next_review_on'),
    responsible_id = app.eng_person(app.j_uuid(p, 'responsible_id'), 'the responsible engineer'), state = 'draft', verified_by = null, verified_at = null, created_by = p_actor where id = l.id returning * into l;
  perform app.log_event(p_actor, 'LIFE.SAVE', 'life_record', l.id, l.ref, l.project_id, null, 'draft', null, null, jsonb_build_object('rating', l.rating_text, 'low', l.life_low, 'high', l.life_high, 'unit', l.life_unit));
  return jsonb_build_object('life_id', l.id, 'ref', l.ref, 'missing', app.life_view(l) ->> 'missing');
end $$;

create or replace function app.op_life_verify(p_actor uuid, p jsonb)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare l public.life_records;
begin
  perform app.require_fields(p, 'life_id');
  select * into l from public.life_records where id = app.j_uuid(p, 'life_id') for update;
  if not found then perform app.fail('not_found', 'This item is unavailable.'); end if;
  if l.state = 'verified' then perform app.fail('invalid_transition', 'This record is already verified.'); end if;
  if l.created_by = p_actor or not app.person_checks_work(p_actor, l.project_id) then perform app.fail('forbidden', 'An independent reviewer verifies the source of a life figure.'); end if;
  if l.source_document_id is null or l.life_low is null then perform app.fail('missing_evidence', 'The data sheet and the stated value are needed before this can be verified.'); end if;
  update public.life_records set state = 'verified', verified_by = p_actor, verified_at = now() where id = l.id;
  perform app.log_event(p_actor, 'LIFE.VERIFY', 'life_record', l.id, l.ref, l.project_id, 'draft', 'verified');
  return jsonb_build_object('life_id', l.id, 'state', 'verified');
end $$;

create or replace function app.op_life_reading(p_actor uuid, p jsonb)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare l public.life_records; o public.life_readings; v_read numeric := app.j_num(p, 'reading'); v_reset boolean := app.j_bool(p, 'meter_reset', false); v_cum numeric; v_on date := app.j_date(p, 'read_on');
begin
  perform app.require_fields(p, 'life_id', 'reading', 'read_on');
  select * into l from public.life_records where id = app.j_uuid(p, 'life_id') for update;
  if not found then perform app.fail('not_found', 'This item is unavailable.'); end if;
  perform app.eng_member(p_actor, l.project_id);
  if l.life_unit = 'years' then perform app.fail('invalid_input', 'This figure is stated in years. It is not measured by a meter.'); end if;
  if l.initial_reading is null or l.commissioned_on is null then
    perform app.fail('missing_fields', 'Record the commissioning date and starting reading first. Use cannot be worked out without them.');
  end if;
  if v_on > app.business_date() or v_on < l.commissioned_on then perform app.fail('invalid_input', 'The reading date must be between commissioning and today.'); end if;
  select * into o from public.life_readings where life_id = l.id order by read_on desc, recorded_at desc limit 1;
  if o.id is not null and v_on < o.read_on then perform app.fail('invalid_input', 'A later reading is already on record.'); end if;
  if v_reset then
    perform app.require_fields(p, 'note', 'meter_id');
    v_cum := coalesce(o.cumulative, 0);                       -- the new meter continues the old history
  else
    if v_read < coalesce(o.reading, l.initial_reading) then
      perform app.fail('invalid_input', 'This reading is lower than the last one (' || coalesce(o.reading, l.initial_reading) || '). Check it, or record a meter change.');
    end if;
    v_cum := coalesce(o.cumulative, 0) + v_read - coalesce(o.reading, l.initial_reading);
  end if;
  insert into public.life_readings (life_id, read_on, reading, cumulative, meter_id, meter_reset, note, recorded_by)
  values (l.id, v_on, v_read, v_cum, coalesce(app.j_text(p, 'meter_id'), o.meter_id, l.meter_id), v_reset, app.j_text(p, 'note'), p_actor);
  perform app.log_event(p_actor, 'LIFE.READING', 'life_record', l.id, l.ref, l.project_id, null, null, null, app.j_text(p, 'note'), jsonb_build_object('reading', v_read, 'cumulative', v_cum));
  return jsonb_build_object('life_id', l.id, 'cumulative', v_cum);
end $$;

-- ---------------------------------------------------------------------------------------------
-- EN07 Programme
-- ---------------------------------------------------------------------------------------------
create or replace function app.recompute_forecast(p_project uuid)
returns int language plpgsql security definer set search_path = '' as $$
declare a record; v_start date; v_finish date; v_changed int := 1; v_total int := 0; v_guard int := 0; v_max int;
begin
  select count(*) + 1 into v_max from public.activities where project_id = p_project;
  -- repeat until stable. Links have no cycles, so this ends within one pass per activity.
  while v_changed > 0 and v_guard <= v_max loop
    v_changed := 0; v_guard := v_guard + 1;
    for a in select * from public.activities where project_id = p_project and state in ('planned', 'active') order by planned_start, code for update loop
      if a.actual_start is not null then v_start := a.actual_start;
      else
        -- the latest single constraint governs, so overlapping delays are never added together
        select greatest(coalesce(a.forecast_floor, a.planned_start), max(case l.relation when 'FS' then app.add_working_days(coalesce(o.actual_finish, o.forecast_finish) + 1, l.lag_days)
                                               when 'SS' then app.add_working_days(coalesce(o.actual_start, o.forecast_start), l.lag_days) end))
          into v_start from public.activity_links l join public.activities o on o.id = l.predecessor_id and o.state <> 'cancelled'
         where l.activity_id = a.id and l.kind = 'hard';
        v_start := app.add_working_days(coalesce(v_start, a.forecast_floor, a.planned_start), 0);
      end if;
      select greatest(app.add_working_days(v_start, a.duration_days - 1), max(app.add_working_days(coalesce(o.actual_finish, o.forecast_finish), l.lag_days)))
        into v_finish from public.activity_links l join public.activities o on o.id = l.predecessor_id and o.state <> 'cancelled'
       where l.activity_id = a.id and l.kind = 'hard' and l.relation = 'FF';
      v_finish := coalesce(v_finish, app.add_working_days(v_start, a.duration_days - 1));
      -- an owner's stated finish on started work is kept
      if a.actual_start is not null then v_finish := greatest(v_finish, a.forecast_finish); end if;
      if (v_start, v_finish) is distinct from (a.forecast_start, a.forecast_finish) then
        update public.activities set forecast_start = v_start, forecast_finish = v_finish where id = a.id;
        v_changed := v_changed + 1; v_total := v_total + 1;
      end if;
    end loop;
  end loop;
  return v_total;
end $$;

create or replace function app.op_activity_save(p_actor uuid, p jsonb)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare a public.activities; w public.work_packages; pr public.projects; v_id uuid := app.j_uuid(p, 'activity_id'); v_start date := app.j_date(p, 'planned_start'); v_days int := app.j_num(p, 'duration_days')::int; v_finish date;
begin
  if v_id is not null then
    select * into a from public.activities where id = v_id for update;
    if not found then perform app.fail('not_found', 'This item is unavailable.'); end if;
  end if;
  perform app.require_fields(p, 'package_id', 'code', 'name', 'owner_id', 'quantity', 'unit', 'duration_days', 'planned_start');
  select * into w from public.work_packages where id = app.j_uuid(p, 'package_id') for update;
  if not found or w.state = 'cancelled' then perform app.fail('not_found', 'This item is unavailable.'); end if;
  pr := app.eng_project(w.project_id); perform app.eng_manager(p_actor, pr.id);
  if a.id is not null and a.project_id <> pr.id then perform app.fail('invalid_input', 'Choose a work package of this project.'); end if;
  -- agreed dates and quantities stay fixed. Only a forecast moves after work has started (P10).
  if a.id is not null and pr.stage not in ('pursuit', 'submitted', 'awarded', 'mobilizing') then
    perform app.fail('policy_hold', 'The plan is approved. Record a new forecast, or cancel the activity and add its replacement under an approved change.');
  end if;
  if coalesce(app.j_num(p, 'quantity'), 0) <= 0 or coalesce(v_days, 0) < 1 then perform app.fail('invalid_input', 'The quantity and the duration must be greater than zero.'); end if;
  if exists (select 1 from public.activities where project_id = pr.id and lower(code) = lower(btrim(p ->> 'code')) and id is distinct from a.id) then perform app.fail('duplicate', 'This code is already used in the project.'); end if;
  if w.progress_source = 'activities' and (a.id is null or app.j_num(p, 'weight') is distinct from a.weight) then
    perform app.fail('policy_hold', 'Progress of this package is measured by its activities and their agreed weights. Use an approved change to alter them.');
  end if;
  v_start := app.add_working_days(v_start, 0); v_finish := app.add_working_days(v_start, v_days - 1);
  if (w.planned_start is not null and v_start < w.planned_start) or (w.planned_finish is not null and v_finish > w.planned_finish) then
    perform app.fail('policy_hold', 'These dates (' || to_char(v_start, 'DD Mon YYYY') || ' to ' || to_char(v_finish, 'DD Mon YYYY') || ') fall outside the approved dates of package ' || w.code || '.');
  end if;
  if a.id is null then
    insert into public.activities (project_id, package_id, code, name, owner_id, quantity, unit, duration_days, planned_start, planned_finish, forecast_start, forecast_finish, created_by)
    values (pr.id, w.id, btrim(p ->> 'code'), btrim(p ->> 'name'), app.eng_person(app.j_uuid(p, 'owner_id'), 'activity owner'), app.j_num(p, 'quantity'), btrim(p ->> 'unit'), v_days, v_start, v_finish, v_start, v_finish, p_actor)
    returning * into a;
  end if;
  update public.activities set package_id = w.id, code = btrim(p ->> 'code'), name = btrim(p ->> 'name'), owner_id = app.eng_person(app.j_uuid(p, 'owner_id'), 'activity owner'), quantity = app.j_num(p, 'quantity'),
    unit = btrim(p ->> 'unit'), weight = app.j_num(p, 'weight'), duration_days = v_days, planned_start = v_start, planned_finish = v_finish, forecast_floor = null, location = app.j_text(p, 'location'),
    resources = app.j_text(p, 'resources'), evidence_needed = app.j_text(p, 'evidence_needed') where id = a.id returning * into a;
  perform app.recompute_forecast(pr.id);
  perform app.log_event(p_actor, 'EN07.SAVE', 'activity', a.id, a.code, pr.id, null, a.state, null, null, jsonb_build_object('planned_start', v_start, 'planned_finish', v_finish, 'quantity', a.quantity, 'weight', a.weight));
  return jsonb_build_object('activity_id', a.id);
end $$;

create or replace function app.op_activity_link(p_actor uuid, p jsonb)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare a public.activities; o public.activities; v_id uuid;
begin
  perform app.require_fields(p, 'activity_id', 'predecessor_id');
  select * into a from public.activities where id = app.j_uuid(p, 'activity_id') for update;
  select * into o from public.activities where id = app.j_uuid(p, 'predecessor_id');
  if a.id is null or o.id is null or a.project_id <> o.project_id or a.id = o.id then perform app.fail('invalid_input', 'Choose another activity of this project.'); end if;
  perform app.eng_project(a.project_id); perform app.eng_manager(p_actor, a.project_id);
  perform pg_advisory_xact_lock(hashtextextended('programme:' || a.project_id::text, 0));
  if a.state in ('complete', 'cancelled') then perform app.fail('invalid_transition', 'This activity is finished.'); end if;
  if exists (with recursive up(id) as (
      select predecessor_id from public.activity_links where activity_id = o.id
      union select l.predecessor_id from public.activity_links l join up on l.activity_id = up.id) select 1 from up where id = a.id) then
    perform app.fail('invalid_input', 'This link would create a circular dependency. The existing links and dates are unchanged.');
  end if;
  insert into public.activity_links (activity_id, predecessor_id, relation, lag_days, kind, created_by)
  values (a.id, o.id, coalesce(app.j_text(p, 'relation'), 'FS'), coalesce(app.j_num(p, 'lag_days'), 0)::int, coalesce(app.j_text(p, 'kind'), 'hard'), p_actor)
  on conflict (activity_id, predecessor_id) do update set relation = excluded.relation, lag_days = excluded.lag_days, kind = excluded.kind returning id into v_id;
  perform app.recompute_forecast(a.project_id);
  perform app.log_event(p_actor, 'EN07.LINK', 'activity', a.id, a.code, a.project_id, null, null, null, null, jsonb_build_object('predecessor', o.code, 'relation', coalesce(p ->> 'relation', 'FS'), 'kind', coalesce(p ->> 'kind', 'hard')));
  return jsonb_build_object('link_id', v_id);
end $$;

create or replace function app.op_activity_unlink(p_actor uuid, p jsonb)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare l public.activity_links; a public.activities;
begin
  perform app.require_fields(p, 'link_id', 'reason');
  select * into l from public.activity_links where id = app.j_uuid(p, 'link_id');
  if not found then perform app.fail('not_found', 'This item is unavailable.'); end if;
  select * into a from public.activities where id = l.activity_id;
  perform app.eng_manager(p_actor, a.project_id);
  delete from public.activity_links where id = l.id;
  perform app.recompute_forecast(a.project_id);
  perform app.log_event(p_actor, 'EN07.UNLINK', 'activity', a.id, a.code, a.project_id, null, null, null, p ->> 'reason', jsonb_build_object('predecessor_id', l.predecessor_id));
  return jsonb_build_object('activity_id', a.id);
end $$;

create or replace function app.op_activity_forecast(p_actor uuid, p jsonb)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare a public.activities; n public.activities; v_date date := app.j_date(p, 'new_date'); v_id uuid := gen_random_uuid(); v_moved int; v_doc uuid := app.j_uuid(p, 'document_id'); v_pm uuid; v_owner uuid; v_end_before date; v_end_after date;
begin
  perform app.require_fields(p, 'activity_id', 'new_date', 'reason', 'first_impact_on');
  select * into a from public.activities where id = app.j_uuid(p, 'activity_id') for update;
  if not found then perform app.fail('not_found', 'This item is unavailable.'); end if;
  perform app.eng_project(a.project_id);
  if not (a.owner_id is not distinct from p_actor or app.person_manages_project(p_actor, a.project_id)) then perform app.fail('forbidden', 'Only the activity owner or the project owner can change its forecast.'); end if;
  if a.state in ('complete', 'cancelled') then perform app.fail('invalid_transition', 'This activity is finished.'); end if;
  perform app.eng_evidence(p_actor, v_doc, a.project_id);
  v_owner := app.eng_person(coalesce(app.j_uuid(p, 'owner_id'), a.owner_id), 'follow-up owner');
  select max(forecast_finish) into v_end_before from public.activities where project_id = a.project_id and state <> 'cancelled';
  if a.actual_start is null then
    if v_date < app.business_date() then perform app.fail('invalid_input', 'The new start cannot be in the past.'); end if;
    update public.activities set forecast_floor = v_date where id = a.id;
  else
    if v_date < a.actual_start then perform app.fail('invalid_input', 'The new finish cannot be before the start.'); end if;
    update public.activities set forecast_finish = v_date where id = a.id;
  end if;
  v_moved := app.recompute_forecast(a.project_id);
  select * into n from public.activities where id = a.id;
  select max(forecast_finish) into v_end_after from public.activities where project_id = a.project_id and state <> 'cancelled';
  insert into public.activity_delays (id, ref, project_id, activity_id, first_impact_on, reason, document_id, prior_finish, forecast_finish, owner_id, notice_possible, recovery_action, recovery_cost, recorded_by)
  values (v_id, app.next_ref('delay', 'LC-DLY', 5), a.project_id, a.id, app.j_date(p, 'first_impact_on'), btrim(p ->> 'reason'), v_doc, a.forecast_finish, n.forecast_finish, v_owner,
    app.j_bool(p, 'notice_possible', false), app.j_text(p, 'recovery_action'), app.j_bool(p, 'recovery_cost', false), p_actor);
  select pm_id into v_pm from public.projects where id = a.project_id;
  if v_pm <> p_actor or app.j_bool(p, 'notice_possible', false) then
    perform app.notify(v_pm, case when app.j_bool(p, 'notice_possible', false) then 'action' else 'info' end,
      case when app.j_bool(p, 'notice_possible', false) then 'A delay may need a contract notice' else 'An activity forecast changed' end,
      a.code || ' ' || a.name || ': ' || btrim(p ->> 'reason'), 'activity', a.id, a.code, 'delay', 'delay:' || v_id::text);
  end if;
  perform app.log_event(p_actor, 'EN07.FORECAST', 'activity', a.id, a.code, a.project_id, null, null, null, p ->> 'reason',
    jsonb_build_object('planned_finish', a.planned_finish, 'prior_finish', a.forecast_finish, 'forecast_finish', n.forecast_finish, 'activities_moved', v_moved));
  return jsonb_build_object('activity_id', a.id, 'forecast_start', n.forecast_start, 'forecast_finish', n.forecast_finish, 'activities_moved', v_moved, 'end_moved', v_end_after > v_end_before);
end $$;

create or replace function app.op_activity_start(p_actor uuid, p jsonb)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare a public.activities; v jsonb;
begin
  perform app.require_fields(p, 'activity_id');
  select * into a from public.activities where id = app.j_uuid(p, 'activity_id') for update;
  if not found then perform app.fail('not_found', 'This item is unavailable.'); end if;
  perform app.eng_project(a.project_id, true);
  if not (a.owner_id is not distinct from p_actor or app.person_manages_project(p_actor, a.project_id)) then perform app.fail('forbidden', 'Only the activity owner or the project owner can start it.'); end if;
  if a.state <> 'planned' then perform app.fail('invalid_transition', 'This activity already started.'); end if;
  v := app.activity_blockers(a.id);
  if jsonb_array_length(v) > 0 then perform app.fail('blocked_dependency', 'This activity cannot start yet. ' || app.blocker_text(v) || '.'); end if;
  update public.activities set state = 'active', actual_start = app.business_date() where id = a.id;
  perform app.recompute_forecast(a.project_id);
  perform app.log_event(p_actor, 'EN07.START', 'activity', a.id, a.code, a.project_id, 'planned', 'active');
  return jsonb_build_object('activity_id', a.id, 'state', 'active');
end $$;

create or replace function app.op_activity_cancel(p_actor uuid, p jsonb)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare a public.activities;
begin
  perform app.require_fields(p, 'activity_id', 'reason');
  select * into a from public.activities where id = app.j_uuid(p, 'activity_id') for update;
  if not found then perform app.fail('not_found', 'This item is unavailable.'); end if;
  perform app.eng_manager(p_actor, a.project_id);
  if a.state not in ('planned', 'active') or a.accepted_quantity > 0 then perform app.fail('invalid_transition', 'An activity with accepted work cannot be cancelled.'); end if;
  if (select progress_source from public.work_packages where id = a.package_id) = 'activities' then
    perform app.fail('policy_hold', 'Its agreed weight counts in the package. Use an approved change.');
  end if;
  update public.activities set state = 'cancelled', cancel_reason = btrim(p ->> 'reason') where id = a.id;
  update public.progress_entries set state = 'returned', decided_by = p_actor, decided_at = now(), decision_note = 'The activity was cancelled' where activity_id = a.id and state = 'reported';
  perform app.recompute_forecast(a.project_id);
  perform app.log_event(p_actor, 'EN07.CANCEL', 'activity', a.id, a.code, a.project_id, a.state, 'cancelled', null, p ->> 'reason');
  return jsonb_build_object('activity_id', a.id, 'state', 'cancelled');
end $$;

-- One measuring route per package, chosen before anything is accepted.
create or replace function app.op_package_measure(p_actor uuid, p jsonb)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare w public.work_packages; v text := p ->> 'progress_source'; v_total numeric;
begin
  perform app.require_fields(p, 'package_id', 'progress_source');
  select * into w from public.work_packages where id = app.j_uuid(p, 'package_id') for update;
  if not found then perform app.fail('not_found', 'This item is unavailable.'); end if;
  perform app.eng_manager(p_actor, w.project_id);
  if v not in ('tasks', 'points', 'activities') then perform app.fail('invalid_input', 'Choose how this package is measured.'); end if;
  if w.accepted_quantity > 0 or coalesce(w.accepted_fraction, 0) > 0 then perform app.fail('policy_hold', 'Work was already accepted on this package. Its measuring rule is fixed.'); end if;
  if v = 'points' and w.measurement <> 'quantity' then perform app.fail('invalid_input', 'Installation positions need a package measured by quantity.'); end if;
  if v = 'activities' then
    if w.measurement <> 'milestone' then perform app.fail('invalid_input', 'Weighted activities need a package measured by milestone completion.'); end if;
    select sum(coalesce(weight, 0)) into v_total from public.activities where package_id = w.id and state <> 'cancelled';
    if coalesce(v_total, 0) <> 100 then perform app.fail('policy_hold', 'Activity weights in this package must total 100%. Current total: ' || app.num_text(coalesce(v_total, 0)) || '%.'); end if;
  end if;
  if v <> 'points' and exists (select 1 from public.install_points where package_id = w.id) then perform app.fail('policy_hold', 'This package already has installation positions.'); end if;
  update public.work_packages set progress_source = v where id = w.id;
  perform app.log_event(p_actor, 'PACKAGE.MEASURE', 'project', w.project_id, null, w.project_id, w.progress_source, v, null, null, jsonb_build_object('package_id', w.id, 'package', w.code));
  return jsonb_build_object('package_id', w.id, 'progress_source', v);
end $$;

-- A task cannot add a second measured amount to a package measured by positions or activities.
create or replace function app.guard_task_quantity()
returns trigger language plpgsql security definer set search_path = '' as $$
declare v text;
begin
  if new.quantity_claimed is null and new.fraction_claimed is null then return new; end if;
  select w.progress_source into v from public.tasks t join public.work_packages w on w.id = t.work_package_id where t.id = new.task_id;
  if v <> 'tasks' then
    perform app.fail('policy_hold', 'Progress of this package is counted from its ' || case v when 'points' then 'verified installation positions' else 'accepted activities' end || '. Submit this work without a quantity.');
  end if;
  return new;
end $$;
create trigger task_submissions_quantity_guard before insert on public.task_submissions for each row execute function app.guard_task_quantity();

create or replace function app.op_progress_report(p_actor uuid, p jsonb)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare a public.activities; v_id uuid := gen_random_uuid(); v_doc uuid := app.j_uuid(p, 'document_id'); v_pm uuid; v_date date := coalesce(app.j_date(p, 'work_date'), app.business_date());
begin
  perform app.require_fields(p, 'activity_id', 'quantity');
  select * into a from public.activities where id = app.j_uuid(p, 'activity_id') for update;
  if not found then perform app.fail('not_found', 'This item is unavailable.'); end if;
  perform app.eng_project(a.project_id, true); perform app.eng_member(p_actor, a.project_id);
  if a.state <> 'active' then perform app.fail('invalid_transition', case a.state when 'planned' then 'Start the activity first.' else 'This activity is finished.' end); end if;
  if coalesce(app.j_num(p, 'quantity'), 0) <= 0 then perform app.fail('invalid_input', 'Report the quantity done since the last report, above zero.'); end if;
  if v_date > app.business_date() then perform app.fail('invalid_input', 'Work cannot be dated in the future.'); end if;
  -- the same day, place and person on one activity is one measured observation
  if exists (select 1 from public.progress_entries e where e.activity_id = a.id and e.work_date = v_date and e.reported_by = p_actor and coalesce(lower(e.location), '') = coalesce(lower(app.j_text(p, 'location')), '') and e.state <> 'returned') then
    perform app.fail('duplicate', 'You already reported this activity for that day and place.');
  end if;
  perform app.eng_evidence(p_actor, v_doc, a.project_id);
  insert into public.progress_entries (id, project_id, activity_id, work_date, location, quantity_reported, document_id, note, reported_by)
  values (v_id, a.project_id, a.id, v_date, app.j_text(p, 'location'), app.j_num(p, 'quantity'), v_doc, app.j_text(p, 'note'), p_actor);
  select pm_id into v_pm from public.projects where id = a.project_id;
  perform app.notify(v_pm, 'action', 'Reported work is waiting for your acceptance', a.code || ' ' || a.name, 'activity', a.id, a.code, 'progress', 'progress:' || v_id::text);
  perform app.log_event(p_actor, 'E09.REPORT', 'activity', a.id, a.code, a.project_id, null, null, null, null, jsonb_build_object('entry_id', v_id, 'quantity', app.j_num(p, 'quantity'), 'work_date', v_date));
  return jsonb_build_object('entry_id', v_id);
end $$;

create or replace function app.op_progress_decide(p_actor uuid, p jsonb)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare e public.progress_entries; a public.activities; w public.work_packages; v_out text := p ->> 'outcome'; v_qty numeric := app.j_num(p, 'quantity_accepted'); v_frac numeric; v jsonb;
begin
  perform app.require_fields(p, 'entry_id', 'outcome');
  select * into e from public.progress_entries where id = app.j_uuid(p, 'entry_id') for update;
  if not found then perform app.fail('not_found', 'This item is unavailable.'); end if;
  if e.state <> 'reported' then perform app.fail('invalid_transition', 'This report was already decided.'); end if;
  perform app.eng_manager(p_actor, e.project_id);
  if e.reported_by = p_actor then perform app.fail('authority_conflict', 'You cannot accept a quantity you reported.'); end if;
  select * into a from public.activities where id = e.activity_id for update;
  if v_out = 'accept' then
    if v_qty is null or v_qty <= 0 or v_qty > e.quantity_reported then perform app.fail('missing_fields', 'Record the accepted quantity, up to the reported ' || app.num_text(e.quantity_reported) || '.'); end if;
    if v_qty < e.quantity_reported then perform app.require_fields(p, 'note'); end if;
    v := app.activity_quality_open(a.id);
    if jsonb_array_length(v) > 0 then perform app.fail('blocked_dependency', 'This work cannot be accepted yet. ' || app.blocker_text(v) || '.'); end if;
    update public.progress_entries set state = 'accepted', quantity_accepted = v_qty, decided_by = p_actor, decided_at = now(), decision_note = app.j_text(p, 'note') where id = e.id;
    update public.activities set accepted_quantity = accepted_quantity + v_qty,
      state = case when accepted_quantity + v_qty >= quantity then 'complete' else state end,
      actual_finish = case when accepted_quantity + v_qty >= quantity then e.work_date end where id = a.id returning * into a;
    if a.accepted_quantity > a.quantity then
      perform app.raise_exception_case('measurement_excess', 'project', a.project_id, null, a.project_id, 'Accepted quantity on activity ' || a.code || ' exceeds the agreed quantity.',
        'Review the measurement or raise a variation. Progress stays capped at 100%.', 'activity-excess:' || a.id::text, (select pm_id from public.projects where id = a.project_id));
    end if;
    select * into w from public.work_packages where id = a.package_id for update;
    if w.progress_source = 'activities' then
      select sum(x.weight / 100 * least(x.accepted_quantity / x.quantity, 1)) into v_frac from public.activities x where x.package_id = w.id and x.state <> 'cancelled';
      update public.work_packages set accepted_fraction = round(v_frac, 6) where id = w.id;
      perform app.log_event(p_actor, 'PROGRESS.ACCEPT', 'project', w.project_id, null, w.project_id, null, null, w.baseline_revision, null,
        jsonb_build_object('package_id', w.id, 'package', w.code, 'activity', a.code, 'entry_id', e.id, 'fraction_accepted', round(v_frac, 6)));
    end if;
    update public.projects set last_verified_update_at = now() where id = a.project_id;
    perform app.recompute_forecast(a.project_id);
  elsif v_out = 'return' then
    perform app.require_fields(p, 'note');
    update public.progress_entries set state = 'returned', decided_by = p_actor, decided_at = now(), decision_note = btrim(p ->> 'note') where id = e.id;
    perform app.notify(e.reported_by, 'action', 'Your reported quantity was returned', btrim(p ->> 'note'), 'activity', a.id, a.code, 'returned', 'progress-returned:' || e.id::text);
  else perform app.fail('invalid_input', 'Choose accept or return.'); end if;
  if not exists (select 1 from public.progress_entries where activity_id = a.id and state = 'reported') then perform app.close_inbox('activity', a.id, 'progress'); end if;
  perform app.log_event(p_actor, 'E09.' || upper(v_out), 'activity', a.id, a.code, a.project_id, 'reported', v_out, null, app.j_text(p, 'note'), jsonb_build_object('entry_id', e.id, 'reported', e.quantity_reported, 'accepted', v_qty));
  return jsonb_build_object('entry_id', e.id, 'activity_state', a.state);
end $$;

-- ---------------------------------------------------------------------------------------------
-- EN08 Production lots
-- ---------------------------------------------------------------------------------------------
create or replace function app.op_lot_save(p_actor uuid, p jsonb)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare o public.production_lots; w public.work_packages; v_id uuid := app.j_uuid(p, 'lot_id'); v_sub uuid := app.j_uuid(p, 'submittal_id'); v_doc uuid := app.j_uuid(p, 'drawing_document_id'); v_qty numeric := app.j_num(p, 'quantity');
begin
  if v_id is not null then
    select * into o from public.production_lots where id = v_id for update;
    if not found then perform app.fail('not_found', 'This item is unavailable.'); end if;
    if o.state in ('complete', 'cancelled') then perform app.fail('invalid_transition', 'This lot is closed.'); end if;
  end if;
  perform app.require_fields(p, 'package_id', 'name', 'maker', 'workshop', 'quantity', 'unit', 'responsible_id');
  select * into w from public.work_packages where id = app.j_uuid(p, 'package_id');
  if not found then perform app.fail('not_found', 'This item is unavailable.'); end if;
  perform app.eng_project(w.project_id); perform app.eng_member(p_actor, w.project_id);
  if o.id is not null and o.project_id <> w.project_id then perform app.fail('invalid_input', 'Choose a work package of this project.'); end if;
  if coalesce(v_qty, 0) <= 0 then perform app.fail('invalid_input', 'The quantity must be greater than zero.'); end if;
  if v_sub is not null and not exists (select 1 from public.submittals where id = v_sub and project_id = w.project_id) then perform app.fail('invalid_input', 'Choose a submittal of this project.'); end if;
  if v_doc is not null and not exists (select 1 from public.documents where id = v_doc and project_id = w.project_id) then perform app.fail('invalid_input', 'Choose a drawing of this project.'); end if;
  if o.state = 'producing' and (o.submittal_id is distinct from v_sub or o.drawing_document_id is distinct from v_doc or o.quantity <> v_qty) then
    perform app.fail('policy_hold', 'Production was released for this model, drawing and quantity. Open a new lot for a change.');
  end if;
  if o.id is null then
    insert into public.production_lots (ref, project_id, package_id, submittal_id, name, maker, workshop, order_reference, quantity, unit, drawing_document_id, sample_ref, promised_on, forecast_on, responsible_id, created_by)
    values (app.next_ref('lot', 'LC-LOT', 5), w.project_id, w.id, v_sub, btrim(p ->> 'name'), btrim(p ->> 'maker'), p ->> 'workshop', app.j_text(p, 'order_reference'), v_qty, btrim(p ->> 'unit'), v_doc,
      app.j_text(p, 'sample_ref'), app.j_date(p, 'promised_on'), coalesce(app.j_date(p, 'forecast_on'), app.j_date(p, 'promised_on')), app.eng_person(app.j_uuid(p, 'responsible_id'), 'responsible engineer'), p_actor) returning * into o;
  else
    -- the first promise stays. Later news changes the forecast only.
    update public.production_lots set package_id = w.id, submittal_id = v_sub, name = btrim(p ->> 'name'), maker = btrim(p ->> 'maker'), workshop = p ->> 'workshop', order_reference = app.j_text(p, 'order_reference'),
      quantity = v_qty, unit = btrim(p ->> 'unit'), drawing_document_id = v_doc, sample_ref = app.j_text(p, 'sample_ref'), promised_on = coalesce(promised_on, app.j_date(p, 'promised_on')),
      forecast_on = coalesce(app.j_date(p, 'forecast_on'), forecast_on, app.j_date(p, 'promised_on')), responsible_id = app.eng_person(app.j_uuid(p, 'responsible_id'), 'responsible engineer') where id = o.id returning * into o;
  end if;
  perform app.log_event(p_actor, 'EN08.SAVE', 'lot', o.id, o.ref, o.project_id, null, o.state);
  return jsonb_build_object('lot_id', o.id, 'ref', o.ref);
end $$;

create or replace function app.lot_blockers(o public.production_lots)
returns jsonb language plpgsql stable security definer set search_path = '' as $$
declare v jsonb := '[]'::jsonb; d public.documents; s public.submittals; b jsonb;
begin
  if o.drawing_document_id is null then
    v := v || jsonb_build_object('text', 'No fabrication drawing is linked', 'who', app.person_name(o.responsible_id));
  else
    select * into d from public.documents where id = o.drawing_document_id;
    if app.valid_issue(d.id, 'fabrication', null, o.package_id) is null then
      v := v || jsonb_build_object('text', 'No current fabrication issue: ' || d.ref || ' ' || d.title, 'who', app.person_name(d.owner_id), 'kind', 'document', 'id', d.id);
    end if;
    b := app.design_blockers(d.id); v := v || b;
  end if;
  if o.submittal_id is not null then
    select * into s from public.submittals where id = o.submittal_id;
    if s.state <> 'approved' then v := v || jsonb_build_object('text', case s.state when 'replaced' then 'Model was replaced: ' else 'Model not approved: ' end || s.model || ' (' || s.ref || ')', 'who', app.person_name(s.created_by), 'kind', 'submittal', 'id', s.id); end if;
  end if;
  select v || coalesce(jsonb_agg(jsonb_build_object('text', case m.state when 'awaiting' then 'Effect not assessed: ' else 'Affected: ' end || m.cause_text, 'who', app.person_name((select pm_id from public.projects where id = o.project_id)))), '[]'::jsonb)
    into v from public.impact_items m where m.target_kind = 'lot' and m.target_id = o.id and (m.state = 'awaiting' or (m.state = 'affected' and m.settled_at is null));
  return v;
end $$;

create or replace function app.op_lot_release(p_actor uuid, p jsonb)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare o public.production_lots; v jsonb;
begin
  perform app.require_fields(p, 'lot_id');
  select * into o from public.production_lots where id = app.j_uuid(p, 'lot_id') for update;
  if not found then perform app.fail('not_found', 'This item is unavailable.'); end if;
  perform app.eng_project(o.project_id);
  if o.state <> 'planned' then perform app.fail('invalid_transition', 'Production was already released.'); end if;
  if not (app.person_manages_project(p_actor, o.project_id) or app.person_checks_work(p_actor, o.project_id)) or o.created_by is not distinct from p_actor then
    perform app.fail('forbidden', 'The project owner or a reviewer releases production, not the person who prepared the lot.');
  end if;
  v := app.lot_blockers(o);
  if jsonb_array_length(v) > 0 then perform app.fail('blocked_dependency', 'Production cannot start yet. ' || app.blocker_text(v) || '.'); end if;
  update public.production_lots set state = 'producing', released_by = p_actor, released_at = now() where id = o.id;
  perform app.log_event(p_actor, 'EN08.RELEASE', 'lot', o.id, o.ref, o.project_id, 'planned', 'producing');
  return jsonb_build_object('lot_id', o.id, 'state', 'producing');
end $$;

create or replace function app.lot_reported(p_lot uuid)
returns numeric language sql stable security definer set search_path = '' as $$
  select coalesce((select cumulative from public.lot_reports where lot_id = p_lot and not in_question order by seq desc limit 1), 0)
$$;

-- EQ08: 25 then 40 cumulative is an increase of 15. Both reports are kept.
create or replace function app.op_lot_report(p_actor uuid, p jsonb)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare o public.production_lots; v_prev numeric; v_qty numeric := app.j_num(p, 'quantity'); v_cum numeric; v_bad boolean := false; v_doc uuid := app.j_uuid(p, 'document_id'); v_seq int; v_fix boolean := app.j_bool(p, 'correction', false);
begin
  perform app.require_fields(p, 'lot_id', 'quantity', 'basis', 'reported_on');
  select * into o from public.production_lots where id = app.j_uuid(p, 'lot_id') for update;
  if not found then perform app.fail('not_found', 'This item is unavailable.'); end if;
  perform app.eng_project(o.project_id); perform app.eng_member(p_actor, o.project_id);
  if o.state <> 'producing' then perform app.fail('invalid_transition', case o.state when 'planned' then 'Release production first.' else 'This lot is closed.' end); end if;
  if p ->> 'basis' not in ('cumulative', 'increase') or v_qty is null or v_qty < 0 then perform app.fail('invalid_input', 'State the quantity and whether it is the total so far or the increase.'); end if;
  perform app.eng_evidence(p_actor, v_doc, o.project_id);
  v_prev := app.lot_reported(o.id);
  v_cum := case p ->> 'basis' when 'cumulative' then v_qty else v_prev + v_qty end;
  if v_fix then
    perform app.require_fields(p, 'note');
    if not app.person_manages_project(p_actor, o.project_id) then perform app.fail('forbidden', 'Only the project owner can accept a corrected lower total.'); end if;
    if v_cum < app.lot_presented(o.id, 'factory') then perform app.fail('policy_hold', 'More units than this were already presented for inspection.'); end if;
  elsif v_cum < v_prev or v_cum > o.quantity then v_bad := true; end if;
  select coalesce(max(seq), 0) + 1 into v_seq from public.lot_reports where lot_id = o.id;
  insert into public.lot_reports (lot_id, seq, reported_on, operation, basis, quantity, cumulative, increase, expected_on, document_id, note, in_question, recorded_by)
  values (o.id, v_seq, app.j_date(p, 'reported_on'), app.j_text(p, 'operation'), p ->> 'basis', v_qty, case when not v_bad then v_cum end, case when not v_bad then v_cum - v_prev end,
    app.j_date(p, 'expected_on'), v_doc, app.j_text(p, 'note'), v_bad, p_actor);
  if app.j_date(p, 'expected_on') is not null then update public.production_lots set forecast_on = app.j_date(p, 'expected_on') where id = o.id; end if;
  if v_bad then
    perform app.raise_exception_case('lot_report', 'lot', o.id, o.ref, o.project_id, 'The maker''s figure for ' || o.name || ' does not fit: ' || v_cum || ' reported, ' || v_prev || ' before, ' || o.quantity || ' ordered.',
      'Ask the maker for a correction or reconcile the lot. The earlier figure still applies.', 'lot-report:' || o.id::text, o.responsible_id);
  else
    perform app.resolve_exception_case('lot-report:' || o.id::text, p_actor, 'A consistent figure was recorded.');
  end if;
  perform app.log_event(p_actor, 'EN08.REPORT', 'lot', o.id, o.ref, o.project_id, null, null, v_seq, app.j_text(p, 'note'), jsonb_build_object('basis', p ->> 'basis', 'quantity', v_qty, 'cumulative', v_cum, 'increase', v_cum - v_prev, 'in_question', v_bad));
  return jsonb_build_object('lot_id', o.id, 'cumulative', case when v_bad then v_prev else v_cum end, 'increase', case when not v_bad then v_cum - v_prev end, 'in_question', v_bad);
end $$;
