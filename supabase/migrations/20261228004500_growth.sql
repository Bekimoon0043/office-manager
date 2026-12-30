-- Volume 17: optional functions. EX01 to EX12 are registered here and are all switched off.
-- A function works only inside the scope management approved (people, places, products, dates) and
-- only while its own fresh Volume 16 release is in use. EX12: places, work centers and cost centers.

create table public.ex_catalogue (
  code     text primary key check (code ~ '^EX(0[1-9]|1[0-2])$'),
  title    text not null,
  purpose  text not null,
  handoff  text not null,                                   -- the module that stays authoritative
  trial    text not null,                                   -- the smallest useful exercise
  decision text not null                                    -- the question management settles first
);
insert into public.ex_catalogue values
  ('EX01', 'Product definition', 'The material list, operations, tools and checks of something the workshop makes, by revision.', 'Drawings, items and checks stay with documents, stock and quality.', 'P1: one repeat assembly.', 'ED01 and ED02: the first product family, its production lead, tracking and allowances.'),
  ('EX02', 'Production planning', 'Production orders, dated material needs, work centers and bookings.', 'Work packages and tasks stay with the project.', 'P1: ten outputs with mixed material lengths.', 'ED01: a proven repeat demand.'),
  ('EX03', 'Material tracking', 'What went into each output, what came back and what was lost.', 'The stock ledger posts every movement.', 'P1: reconcile one order to zero.', 'ED02: allowances and disposal authority.'),
  ('EX04', 'Production quality', 'First results, holds, rework, retests and dispatch by serial number.', 'Quality verifies. Stock controls what may be used.', 'P1: one rework and a partial dispatch.', 'ED02: who inspects and who decides on held units.'),
  ('EX05', 'Production cost', 'The cost of one order and its split over projects.', 'Finance verifies values and any accounting entry.', 'P1: two cost destinations.', 'ED03: rates, offcuts, unfinished work and the split.'),
  ('EX06', 'Software products', 'Products, builds, releases, installations and recovery.', 'A10 decides each release. IT installs.', 'P2: one build, one failed installation and one recovery.', 'ED04: support cover, release groups and who restores an earlier build.'),
  ('EX07', 'Product customers', 'Customer organizations, seats, renewals and support.', 'Agreements stay with contracts. Money stays with Finance.', 'P2: two people ask for the last seat.', 'ED04: access terms and support cover.'),
  ('EX08', 'Event operations', 'Events, sessions, places held and entry.', 'The office sees totals and incidents only.', 'P3: one private test event.', 'ED05: organizer access, capacity, cancellation and payment exceptions.'),
  ('EX09', 'Bidding', 'Lots, fixed rules, bids and reviewed results.', 'Company purchases keep their own approval.', 'P4: one fictional lot.', 'ED06: direction, time and tie rules, disputes, fees and settlement.'),
  ('EX10', 'Development units', 'Buildings, floors and units, with reservations and handover.', 'The project and its agreement stay authoritative.', 'P5: one test unit with competing reservations.', 'ED07: reservation rules, purchaser changes and release authority.'),
  ('EX11', 'Smart Spaces', 'Handoffs between teams and what is installed in each place.', 'Quality accepts. Stock knows the equipment. Documents hold the revisions.', 'P5: one change that crosses divisions.', 'ED08: shared product data.'),
  ('EX12', 'Places and business units', 'New workshops, work centers, cost centers and business units.', 'Authority stays with management. Reporting stays shared.', 'One workshop with its opening checklist.', 'ED08: a new company or wider approval rights need a separate decision.');

-- One decision record per function. Every earlier version stays.
create table public.ex_records (
  id          uuid primary key default gen_random_uuid(),
  ref         text not null unique,
  code        text not null unique references public.ex_catalogue(code),
  state       text not null default 'proposed' check (state in ('proposed', 'trial', 'use', 'deferred', 'rejected')),
  revision_id uuid,                                         -- the revision in force
  created_at  timestamptz not null default now(),
  updated_at  timestamptz not null default now()
);
create trigger ex_records_touch before update on public.ex_records for each row execute function app.touch_updated_at();

create table public.ex_revisions (
  id             uuid primary key default gen_random_uuid(),
  record_id      uuid not null references public.ex_records(id),
  no             int not null,
  kind           text not null check (kind in ('trial', 'use')),
  problem        text not null,
  cases          text[] not null check (cardinality(cases) > 0),
  effort         text not null,
  gain           text not null,
  cost_owner_id  uuid not null references public.people(id),
  evidence       text not null,
  workflows      text not null,
  stop_rule      text not null,
  pilot_owner_id uuid not null references public.people(id),
  alternate_id   uuid references public.people(id),
  people         uuid[] not null check (cardinality(people) > 0),
  location_ids   uuid[] not null default '{}',
  products       text[] not null default '{}',
  starts_on      date not null,
  ends_on        date,
  funding_amount numeric(18, 2) check (funding_amount > 0),
  currency       text,
  funding_ref    text,
  state          text not null default 'open' check (state in ('open', 'returned', 'approved', 'rejected', 'deferred', 'replaced')),
  reason         text,
  review_on      date,
  proposed_by    uuid not null references public.people(id),
  proposed_at    timestamptz not null default now(),
  decided_by     uuid references public.people(id),
  decided_at     timestamptz,
  unique (record_id, no),
  constraint ex_revisions_period_ck check (ends_on >= starts_on),
  constraint ex_revisions_trial_ck check (kind = 'use' or ends_on is not null),
  constraint ex_revisions_alternate_ck check (alternate_id is distinct from pilot_owner_id),
  constraint ex_revisions_funding_ck check ((funding_amount is null) = (currency is null))
);
create unique index ex_revisions_one_open on public.ex_revisions (record_id) where state in ('open', 'returned');
alter table public.ex_records add constraint ex_records_revision_fk foreign key (revision_id) references public.ex_revisions(id);

-- Switched on under one release. A release is never used twice.
create table public.ex_activations (
  id           uuid primary key default gen_random_uuid(),
  record_id    uuid not null references public.ex_records(id),
  revision_id  uuid not null references public.ex_revisions(id),
  release_id   uuid not null unique references public.ro_releases(id),
  started_by   uuid not null references public.people(id),
  started_at   timestamptz not null default now(),
  stopped_by   uuid references public.people(id),
  stopped_at   timestamptz,
  stop_reason  text,
  ended_at     timestamptz                                  -- replaced by a later activation
);
create unique index ex_activations_one on public.ex_activations (record_id) where ended_at is null;
create table public.ex_restarts (
  id            bigint generated always as identity primary key,
  activation_id uuid not null references public.ex_activations(id),
  stopped_at    timestamptz not null,
  stop_reason   text not null,
  settled       text not null,
  restarted_by  uuid not null references public.people(id),
  restarted_at  timestamptz not null default now()
);

-- The present method and the trial are measured the same way.
create table public.ex_measures (
  id               uuid primary key default gen_random_uuid(),
  record_id        uuid not null references public.ex_records(id),
  basis            text not null check (basis in ('before', 'trial')),
  from_on          date not null,
  to_on            date not null,
  cases            int not null check (cases >= 0),
  handling_minutes int not null check (handling_minutes >= 0),
  checking_minutes int not null check (checking_minutes >= 0),
  corrections      int not null check (corrections >= 0),
  unresolved       int not null check (unresolved >= 0),
  support_minutes  int not null check (support_minutes >= 0),
  operating_cost   numeric(18, 2) check (operating_cost >= 0),
  currency         text,
  note             text,
  document_id      uuid references public.documents(id),
  recorded_by      uuid not null references public.people(id),
  recorded_at      timestamptz not null default now(),
  constraint ex_measures_period_ck check (to_on >= from_on),
  constraint ex_measures_cost_ck check (operating_cost is null or currency is not null)
);
create index ex_measures_record_idx on public.ex_measures (record_id);

-- EX12
create table public.ex_units (
  id             uuid primary key default gen_random_uuid(),
  ref            text not null unique,
  kind           text not null check (kind in ('location', 'work_center', 'cost_center', 'business_unit', 'company')),
  name           text not null,
  parent_id      uuid references public.ex_units(id),
  location_id    uuid references public.stock_locations(id),
  lead_id        uuid not null references public.people(id),
  alternate_id   uuid references public.people(id),
  purpose        text not null,
  capability     text,
  shift_starts   time,
  shift_minutes  int check (shift_minutes between 1 and 1440),
  finance_map    text,
  reporting      text,
  limits         text,
  state          text not null default 'setup' check (state in ('setup', 'deciding', 'open', 'closed')),
  created_by     uuid not null references public.people(id),
  created_at     timestamptz not null default now(),
  opened_by      uuid references public.people(id),
  opened_at      timestamptz,
  close_reason   text,
  updated_at     timestamptz not null default now(),
  constraint ex_units_place_ck check (kind <> 'location' or location_id is not null),
  constraint ex_units_center_ck check (kind <> 'work_center' or (parent_id is not null and capability is not null and shift_starts is not null and shift_minutes is not null)),
  constraint ex_units_alternate_ck check (alternate_id is distinct from lead_id)
);
create unique index ex_units_name_key on public.ex_units (kind, lower(name)) where state <> 'closed';
create unique index ex_units_location_key on public.ex_units (location_id) where kind = 'location' and state <> 'closed';
create index ex_units_parent_idx on public.ex_units (parent_id) where parent_id is not null;
create trigger ex_units_touch before update on public.ex_units for each row execute function app.touch_updated_at();

create table public.ex_steps (
  id          uuid primary key default gen_random_uuid(),
  unit_id     uuid not null references public.ex_units(id),
  code        text not null,
  title       text not null,
  by_finance  boolean not null default false,
  owner_id    uuid references public.people(id),
  due_on      date,
  state       text not null default 'open' check (state in ('open', 'done', 'checked', 'returned')),
  note        text,
  document_id uuid references public.documents(id),
  done_by     uuid references public.people(id),
  done_at     timestamptz,
  checked_by  uuid references public.people(id),
  checked_at  timestamptz,
  check_note  text,
  unique (unit_id, code)
);

-- ---------------------------------------------------------------------------------------------
-- The switch
-- ---------------------------------------------------------------------------------------------
create or replace function app.ex_live(p_code text)
returns public.ex_revisions language sql stable security definer set search_path = '' as $$
  select v from public.ex_records r join public.ex_activations a on a.record_id = r.id and a.ended_at is null and a.stopped_at is null
    join public.ro_releases z on z.id = a.release_id and z.state in ('live', 'closed') join public.ex_revisions v on v.id = a.revision_id
   where r.code = p_code and r.state in ('trial', 'use') and app.business_date() between v.starts_on and coalesce(v.ends_on, 'infinity'::date)
$$;
create or replace function app.ex_in(p_person uuid, p_code text)
returns boolean language sql stable security definer set search_path = '' as $$
  select coalesce((select p_person = any (v.people) or p_person in (v.pilot_owner_id, v.alternate_id) from app.ex_live(p_code) v where v.id is not null), false)
$$;
-- Every action that starts something new passes here. Finishing what was started is always possible.
create or replace function app.ex_need(p_actor uuid, p_code text, p_product text default null, p_location uuid default null)
returns void language plpgsql stable security definer set search_path = '' as $$
declare v public.ex_revisions := app.ex_live(p_code); v_title text := (select title from public.ex_catalogue where code = p_code);
begin
  if v.id is null then perform app.fail('policy_hold', v_title || ' is switched off. It works only during an approved trial or use, under its own release.'); end if;
  if not (p_actor = any (v.people) or p_actor in (v.pilot_owner_id, v.alternate_id)) then perform app.fail('forbidden', 'You are not part of the approved group for ' || lower(v_title) || '.'); end if;
  if p_product is not null and cardinality(v.products) > 0 and not exists (select 1 from unnest(v.products) x where app.normalize(x) = app.normalize(p_product)) then
    perform app.fail('policy_hold', p_product || ' is outside the approved scope of ' || lower(v_title) || '.'); end if;
  if p_location is not null and not (p_location = any (v.location_ids)) then perform app.fail('policy_hold', 'This place is outside the approved scope of ' || lower(v_title) || '.'); end if;
end $$;
-- Management and audit see everything of a function. Others see it while they belong to it.
create or replace function app.ex_sees(p_person uuid, p_code text)
returns boolean language sql stable security definer set search_path = '' as $$
  select app.person_is_active(p_person) and (app.person_has_role(p_person, 'MGT') or app.person_has_role(p_person, 'AUD') or app.ex_in(p_person, p_code)
    or exists (select 1 from public.ex_records r join public.ex_activations a on a.record_id = r.id and a.ended_at is null join public.ex_revisions v on v.id = a.revision_id where r.code = p_code and (p_person = any (v.people) or p_person in (v.pilot_owner_id, v.alternate_id))))
$$;
create or replace function app.ex_halt(p_code text, p_actor uuid, p_reason text, p_type text, p_id uuid, p_ref text, p_project uuid default null)
returns void language plpgsql security definer set search_path = '' as $$
declare r public.ex_records; a public.ex_activations; v public.ex_revisions; v_who uuid;
begin
  select * into r from public.ex_records where code = p_code;
  update public.ex_activations set stopped_at = now(), stopped_by = p_actor, stop_reason = p_reason where record_id = r.id and ended_at is null and stopped_at is null returning * into a;
  if a.id is null then return; end if;
  select * into v from public.ex_revisions where id = a.revision_id;
  perform app.raise_exception_case('trial_stopped', 'ex_record', r.id, r.ref, p_project, (select title from public.ex_catalogue where code = p_code) || ' was stopped: ' || p_reason, 'Go back to the previous way of working. Settle what was started, then restart it.', 'ex-stop:' || a.id::text || ':' || extract(epoch from a.stopped_at)::text, v.pilot_owner_id);
  foreach v_who in array v.people || v.pilot_owner_id loop perform app.notify(v_who, 'alert', 'A function was stopped', p_reason, 'ex_record', r.id, r.ref, 'stopped', 'ex-stop:' || a.id::text || ':' || extract(epoch from a.stopped_at)::text || ':' || v_who::text); end loop;
  perform app.log_event(p_actor, 'EX.STOP', 'ex_record', r.id, r.ref, p_project, 'on', 'stopped', null, p_reason, jsonb_build_object('cause', p_type, 'cause_id', p_id, 'cause_ref', p_ref));
end $$;

-- A request for a decision that belongs to one workshop follows the routing of that workshop.
alter table public.approval_requests add column unit_id uuid references public.ex_units(id);
create index approval_requests_unit_idx on public.approval_requests (unit_id) where unit_id is not null;
create or replace function app.request_unit()
returns trigger language plpgsql security definer set search_path = '' as $$
begin new.unit_id := nullif(current_setting('app.unit_id', true), '')::uuid; return new; end $$;
create trigger approval_requests_unit before insert on public.approval_requests for each row execute function app.request_unit();
create or replace function app.ex_ask(p_actor uuid, p_action text, p_type text, p_id uuid, p_ref text, p_rev int, p_project uuid, p_title text, p_payload jsonb, p_gates jsonb, p_unit uuid default null, p_chain uuid default null, p_excluded uuid[] default '{}')
returns uuid language plpgsql security definer set search_path = '' as $$
declare v uuid;
begin
  perform set_config('app.unit_id', coalesce(p_unit::text, ''), true);
  v := app.open_approval(p_actor, p_action, p_type, p_id, p_ref, p_rev, p_project, p_title, p_payload, p_gates, p_chain, p_excluded);
  perform set_config('app.unit_id', '', true); return v;
end $$;

-- A06 for one workshop
alter table public.authority_assignments add column unit_id uuid references public.ex_units(id);
alter table public.authority_assignments drop constraint authority_assignments_scope_ck, drop constraint if exists authority_assignments_scope_type_check;
alter table public.authority_assignments add constraint authority_assignments_scope_type_check check (scope_type in ('company', 'project', 'transaction', 'unit')),
  add constraint authority_assignments_scope_ck check ((scope_type = 'unit') = (unit_id is not null) and case scope_type when 'company' then project_id is null and gate_id is null when 'project' then project_id is not null and gate_id is null when 'transaction' then gate_id is not null else project_id is null and gate_id is null end);
create index authority_assignments_unit_idx on public.authority_assignments (unit_id) where unit_id is not null;
alter table public.routing_changes add column unit_id uuid references public.ex_units(id);
alter table public.routing_changes drop constraint if exists routing_changes_mode_check;
alter table public.routing_changes add constraint routing_changes_mode_check check (mode in ('company_pair', 'project_pair', 'transaction', 'temporary_cover', 'revoke', 'unit_pair')), add constraint routing_changes_unit_ck check (mode <> 'unit_pair' or unit_id is not null);

alter function app.resolve_authority(text, uuid, uuid, timestamptz) rename to resolve_authority_core;
create or replace function app.resolve_authority(p_authority text, p_project uuid, p_gate uuid default null, p_at timestamptz default now(),
  out holder_id uuid, out basis text, out original_holder_id uuid, out status text)
language plpgsql stable security definer set search_path = '' as $$
declare v_unit uuid; v_ids uuid[]; v_covers uuid[];
begin
  if p_gate is not null then select r.unit_id into v_unit from public.approval_gates g join public.approval_requests r on r.id = g.request_id where g.id = p_gate; end if;
  if v_unit is not null and not exists (select 1 from public.authority_assignments a where a.scope_type = 'transaction' and a.gate_id = p_gate and a.authority = p_authority and a.valid_from <= p_at and (a.valid_until is null or a.valid_until > p_at)) then
    select array_agg(a.holder_id) into v_ids from public.authority_assignments a where a.authority = p_authority and a.scope_type = 'unit' and a.unit_id = v_unit and a.valid_from <= p_at and (a.valid_until is null or a.valid_until > p_at);
    if cardinality(v_ids) > 1 then status := 'conflict'; return; end if;
    if cardinality(v_ids) = 1 then
      holder_id := v_ids[1]; basis := 'unit';
      select array_agg(c.cover_person_id) into v_covers from public.authority_covers c where c.authority = p_authority and c.covered_person_id = v_ids[1] and c.scope_type = 'company' and c.valid_from <= p_at and c.valid_until > p_at;
      if cardinality(v_covers) > 1 then holder_id := null; status := 'conflict'; return; end if;
      if cardinality(v_covers) = 1 then original_holder_id := holder_id; holder_id := v_covers[1]; basis := 'unit+cover'; end if;
      if app.person_is_active(holder_id) then status := 'ok'; else holder_id := null; status := 'vacant'; end if; return;
    end if;
  end if;
  select x.holder_id, x.basis, x.original_holder_id, x.status into holder_id, basis, original_holder_id, status from app.resolve_authority_core(p_authority, p_project, p_gate, p_at) x;
end $$;
-- The technical or financial holder for the work of one workshop, outside any request.
create or replace function app.unit_authority(p_authority text, p_unit uuid, p_project uuid default null)
returns uuid language sql stable security definer set search_path = '' as $$
  select coalesce((select min(a.holder_id::text)::uuid from public.authority_assignments a where a.authority = p_authority and a.scope_type = 'unit' and a.unit_id = p_unit and a.valid_from <= now() and (a.valid_until is null or a.valid_until > now()) having count(*) = 1),
    (select x.holder_id from app.resolve_authority_core(p_authority, p_project, null, now()) x where x.status = 'ok'))
$$;

create or replace function app.op_growth_route(p_actor uuid, p jsonb)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare u public.ex_units; v_tec uuid := app.j_uuid(p, 'tec_holder_id'); v_fin uuid := app.j_uuid(p, 'fin_holder_id'); v_start timestamptz := coalesce(app.j_ts(p, 'starts_at'), now()); v_end timestamptz := app.j_ts(p, 'ends_at'); c public.routing_changes; v_req uuid; v_gate uuid;
begin
  if not app.person_has_role(p_actor, 'MGT') then perform app.fail('forbidden', 'Only management can propose a routing change.'); end if;
  perform app.require_fields(p, 'unit_id', 'tec_holder_id', 'fin_holder_id', 'reason'); perform app.authority_lock();
  select * into u from public.ex_units where id = app.j_uuid(p, 'unit_id') and kind = 'location' and state <> 'closed'; if not found then perform app.fail('invalid_input', 'Choose a place.'); end if;
  perform app.eng_person(v_tec, 'technical authority'); perform app.eng_person(v_fin, 'financial authority');
  if v_tec = v_fin then perform app.fail('invalid_input', 'Technical and financial authority need two different people.'); end if;
  if v_end <= v_start then perform app.fail('invalid_input', 'The end must be after the start.'); end if;
  if exists (select 1 from public.authority_assignments a where a.scope_type = 'unit' and a.unit_id = u.id and (a.valid_until is null or a.valid_until > v_start) and (v_end is null or a.valid_from < v_end))
     or exists (select 1 from public.routing_changes where unit_id = u.id and state = 'proposed') then perform app.fail('invalid_input', 'This place already has a routing instruction for that period. Revoke it first.'); end if;
  insert into public.routing_changes (ref, mode, unit_id, tec_holder_id, fin_holder_id, starts_at, ends_at, reason, proposed_by) values (app.next_ref('routing_change', 'LC-RC', 5), 'unit_pair', u.id, v_tec, v_fin, v_start, v_end, btrim(p ->> 'reason'), p_actor) returning * into c;
  perform app.log_event(p_actor, 'A06.PROPOSE', 'routing_change', c.id, c.ref, null, null, 'proposed', 1, c.reason, jsonb_build_object('mode', c.mode, 'unit', u.ref));
  v_req := app.open_approval(p_actor, 'A06', 'routing_change', c.id, c.ref, 1, null, 'Change technical and financial routing for ' || u.name, jsonb_build_object('mode', c.mode, 'reason', c.reason),
    jsonb_build_array(jsonb_build_object('requirement', 'MGT', 'slot', 1, 'label', 'First management confirmation'), jsonb_build_object('requirement', 'MGT', 'slot', 2, 'label', 'Second management confirmation')));
  select id into v_gate from public.approval_gates where request_id = v_req and slot = 1; perform app.gate_decide(p_actor, v_gate, 1, 'approve', 'Proposer confirmation');
  return jsonb_build_object('routing_change_id', c.id, 'ref', c.ref, 'request_id', v_req);
end $$;
alter function app.routing_apply(public.approval_requests, uuid) rename to routing_apply_core;
create or replace function app.routing_apply(r public.approval_requests, p_actor uuid)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare c public.routing_changes; v_start timestamptz; v_who uuid;
begin
  select * into c from public.routing_changes where id = r.subject_id for update; if c.mode <> 'unit_pair' then return app.routing_apply_core(r, p_actor); end if;
  v_start := greatest(c.starts_at, now());
  insert into public.authority_assignments (authority, scope_type, unit_id, holder_id, valid_from, valid_until, routing_change_id) values ('TEC', 'unit', c.unit_id, c.tec_holder_id, v_start, c.ends_at, c.id), ('FIN', 'unit', c.unit_id, c.fin_holder_id, v_start, c.ends_at, c.id);
  update public.routing_changes set state = case when v_start <= now() then 'active' else 'confirmed' end, confirmed_at = now() where id = c.id;
  perform app.log_event(p_actor, 'A06.CONFIRMED', 'routing_change', c.id, c.ref, null, 'proposed', case when v_start <= now() then 'active' else 'confirmed' end, c.revision, c.reason, jsonb_build_object('mode', c.mode, 'starts_at', v_start, 'ends_at', c.ends_at));
  if v_start <= now() then perform app.refresh_authority_gates(); end if;
  foreach v_who in array array[c.tec_holder_id, c.fin_holder_id] loop perform app.notify(v_who, 'info', 'Approval routing changed', 'A routing change that involves you was confirmed.', 'routing_change', c.id, c.ref, 'routing', 'routing:' || c.id::text || ':confirmed:' || v_who::text); end loop;
  return jsonb_build_object('routing_change_id', c.id, 'effective_from', v_start);
end $$;

-- ---------------------------------------------------------------------------------------------
-- X01: the request
-- ---------------------------------------------------------------------------------------------
create or replace function app.ex_uuids(p jsonb, p_key text)
returns uuid[] language sql immutable set search_path = '' as $$
  select coalesce(array_agg(distinct x::uuid), '{}') from jsonb_array_elements_text(case when jsonb_typeof(p -> p_key) = 'array' then p -> p_key else '[]'::jsonb end) x where btrim(x) <> ''
$$;
create or replace function app.op_growth_propose(p_actor uuid, p jsonb)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare r public.ex_records; v public.ex_revisions; o public.ex_revisions; k public.ex_catalogue; v_kind text := coalesce(app.j_text(p, 'kind'), 'trial'); v_people uuid[] := app.ex_uuids(p, 'people'); v_places uuid[] := app.ex_uuids(p, 'location_ids'); v_cases text[] := app.stock_list(p, 'cases'); x uuid; v_gates jsonb;
begin
  perform app.require_fields(p, 'code', 'problem', 'effort', 'gain', 'cost_owner_id', 'evidence', 'workflows', 'stop_rule', 'pilot_owner_id', 'starts_on');
  select * into k from public.ex_catalogue where code = p ->> 'code'; if not found then perform app.fail('invalid_input', 'Choose one of the optional functions.'); end if;
  if v_kind not in ('trial', 'use') then perform app.fail('invalid_input', 'Ask for a trial or for continued use.'); end if;
  if cardinality(v_cases) = 0 then perform app.fail('missing_fields', 'Give at least one real case of the problem.'); end if;
  if cardinality(v_people) = 0 then perform app.fail('missing_fields', 'Name the people who take part.'); end if;
  foreach x in array v_people loop perform app.eng_person(x, 'participant'); end loop;
  foreach x in array v_places loop if not exists (select 1 from public.stock_locations where id = x and is_active) then perform app.fail('invalid_input', 'Choose places in use.'); end if; end loop;
  perform app.eng_person(app.j_uuid(p, 'cost_owner_id'), 'cost owner'); perform app.eng_person(app.j_uuid(p, 'pilot_owner_id'), 'trial owner');
  if app.j_uuid(p, 'alternate_id') is not null then perform app.eng_person(app.j_uuid(p, 'alternate_id'), 'alternate'); end if;
  if app.j_uuid(p, 'alternate_id') = app.j_uuid(p, 'pilot_owner_id') then perform app.fail('invalid_input', 'The alternate must be a different person.'); end if;
  if v_kind = 'trial' and app.j_date(p, 'ends_on') is null then perform app.fail('missing_fields', 'A trial needs an end date.'); end if;
  if app.j_date(p, 'ends_on') < greatest(app.j_date(p, 'starts_on'), app.business_date()) then perform app.fail('invalid_input', 'The end must be after the start and not in the past.'); end if;
  if app.j_num(p, 'funding_amount') is not null then perform app.require_fields(p, 'currency', 'funding_ref'); end if;
  insert into public.ex_records (ref, code) values (app.next_ref('extension', 'LC-EXT', 3), k.code) on conflict (code) do nothing;
  select * into r from public.ex_records where code = k.code for update;
  select * into o from public.ex_revisions where record_id = r.id and state in ('open', 'returned');
  if o.state = 'open' then perform app.fail('invalid_transition', 'A request for this function is already with management.'); end if;
  if v_kind = 'use' then
    if app.j_uuid(p, 'alternate_id') is null then perform app.fail('missing_fields', 'Name an owner and an alternate before continued use.'); end if;
    if r.state not in ('trial', 'use') or (select count(distinct basis) from public.ex_measures where record_id = r.id) < 2 then perform app.fail('missing_evidence', 'Continued use needs measured results: the present way of working and the trial.'); end if;
  end if;
  update public.ex_revisions set state = 'replaced' where id = o.id;
  insert into public.ex_revisions (record_id, no, kind, problem, cases, effort, gain, cost_owner_id, evidence, workflows, stop_rule, pilot_owner_id, alternate_id, people, location_ids, products, starts_on, ends_on, funding_amount, currency, funding_ref, proposed_by)
  values (r.id, coalesce((select max(no) from public.ex_revisions where record_id = r.id), 0) + 1, v_kind, btrim(p ->> 'problem'), v_cases, btrim(p ->> 'effort'), btrim(p ->> 'gain'), app.j_uuid(p, 'cost_owner_id'), btrim(p ->> 'evidence'), btrim(p ->> 'workflows'), btrim(p ->> 'stop_rule'), app.j_uuid(p, 'pilot_owner_id'), app.j_uuid(p, 'alternate_id'),
    v_people, v_places, app.stock_list(p, 'products'), app.j_date(p, 'starts_on'), app.j_date(p, 'ends_on'), app.j_num(p, 'funding_amount'), case when app.j_num(p, 'funding_amount') is not null then app.j_text(p, 'currency') end, app.j_text(p, 'funding_ref'), p_actor) returning * into v;
  if r.state in ('deferred', 'rejected') then update public.ex_records set state = 'proposed' where id = r.id; end if;
  v_gates := jsonb_build_array(jsonb_build_object('requirement', 'MGT', 'label', 'Scope and way to stop')); if v.funding_amount is not null then v_gates := v_gates || jsonb_build_object('requirement', 'FIN', 'label', 'Funding'); end if;
  perform app.ex_ask(p_actor, 'EXT', 'ex_record', r.id, r.ref, v.no, null, case v_kind when 'use' then 'Continued use: ' else 'Trial: ' end || k.title, jsonb_build_object('revision_id', v.id, 'reason', v.problem, 'amount', v.funding_amount, 'currency', v.currency), v_gates);
  perform app.log_event(p_actor, 'EX.PROPOSE', 'ex_record', r.id, r.ref, null, null, 'proposed', v.no, v.problem, jsonb_build_object('kind', v_kind));
  return jsonb_build_object('record_id', r.id, 'ref', r.ref, 'code', k.code, 'revision', v.no);
end $$;
create or replace function app.decide_ex_record(r public.approval_requests, p_actor uuid, p_outcome text, p_reason text)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare v public.ex_revisions; z public.ex_records;
begin
  select * into v from public.ex_revisions where id = (r.payload ->> 'revision_id')::uuid for update; select * into z from public.ex_records where id = r.subject_id for update;
  update public.ex_revisions set state = case p_outcome when 'approve' then 'approved' when 'return' then 'returned' else 'rejected' end, reason = p_reason, decided_by = p_actor, decided_at = now() where id = v.id;
  if p_outcome = 'approve' then
    update public.ex_revisions set state = 'replaced' where id = z.revision_id; update public.ex_records set state = v.kind, revision_id = v.id where id = z.id;
    perform app.notify(v.pilot_owner_id, 'action', 'A function is approved. Prepare its release', (select title from public.ex_catalogue where code = z.code), 'ex_record', z.id, z.ref, 'activate', 'ex-ok:' || v.id::text);
  elsif p_outcome = 'refuse' and z.revision_id is null then update public.ex_records set state = 'rejected' where id = z.id; end if;
  perform app.log_event(p_actor, 'EX.DECIDE', 'ex_record', z.id, z.ref, null, z.state, (select state from public.ex_records where id = z.id), v.no, p_reason, jsonb_build_object('outcome', p_outcome, 'kind', v.kind));
  return jsonb_build_object('record_id', z.id);
end $$;
create or replace function app.op_growth_defer(p_actor uuid, p jsonb)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare r public.ex_records; v public.ex_revisions;
begin
  if not app.person_has_role(p_actor, 'MGT') then perform app.fail('forbidden', 'Management puts a request off.'); end if; perform app.require_fields(p, 'record_id', 'reason', 'review_on');
  select * into r from public.ex_records where id = app.j_uuid(p, 'record_id') for update; select * into v from public.ex_revisions where record_id = r.id and state in ('open', 'returned');
  if v.id is null then perform app.fail('invalid_transition', 'No request is waiting.'); end if; if app.j_date(p, 'review_on') <= app.business_date() then perform app.fail('invalid_input', 'The review date must be in the future.'); end if;
  perform app.close_approvals('ex_record', r.id, null, 'cancelled', p ->> 'reason');
  update public.ex_revisions set state = 'deferred', reason = btrim(p ->> 'reason'), review_on = app.j_date(p, 'review_on'), decided_by = p_actor, decided_at = now() where id = v.id;
  if r.revision_id is null then update public.ex_records set state = 'deferred' where id = r.id; end if;
  perform app.notify(v.proposed_by, 'info', 'Your request was put off', p ->> 'reason', 'ex_record', r.id, r.ref, 'deferred', 'ex-later:' || v.id::text);
  perform app.log_event(p_actor, 'EX.DECIDE', 'ex_record', r.id, r.ref, null, r.state, 'deferred', v.no, p ->> 'reason', jsonb_build_object('review_on', p ->> 'review_on')); return jsonb_build_object('record_id', r.id);
end $$;
create or replace function app.op_growth_activate(p_actor uuid, p jsonb)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare r public.ex_records; v public.ex_revisions; z public.ro_releases;
begin
  perform app.require_fields(p, 'record_id', 'release_id'); if not app.person_has_role(p_actor, 'MGT') then perform app.fail('forbidden', 'Management switches a function on.'); end if;
  select * into r from public.ex_records where id = app.j_uuid(p, 'record_id') for update; if r.state is null or r.state not in ('trial', 'use') then perform app.fail('policy_hold', 'This function is not approved for a trial or for use.'); end if;
  select * into v from public.ex_revisions where id = r.revision_id; select * into z from public.ro_releases where id = app.j_uuid(p, 'release_id');
  if z.id is null then perform app.fail('invalid_input', 'Choose a release.'); end if; if z.state <> 'live' then perform app.fail('policy_hold', 'The release must pass its own go decision and be in use first.'); end if;
  if z.created_at < v.decided_at or exists (select 1 from public.ex_activations where release_id = z.id) then perform app.fail('policy_hold', 'Each function needs a fresh release, prepared after its approval.'); end if;
  if v.ends_on < app.business_date() then perform app.fail('policy_hold', 'The approved period is over.'); end if;
  if exists (select 1 from public.ex_activations where record_id = r.id and ended_at is null and stopped_at is not null) then perform app.fail('policy_hold', 'The function was stopped. Settle that stop first.'); end if;
  update public.ex_activations set ended_at = now() where record_id = r.id and ended_at is null;
  insert into public.ex_activations (record_id, revision_id, release_id, started_by) values (r.id, v.id, z.id, p_actor);
  perform app.close_inbox('ex_record', r.id, 'activate');
  perform app.log_event(p_actor, 'EX.START', 'ex_record', r.id, r.ref, null, 'off', 'on', v.no, null, jsonb_build_object('release', z.ref)); return jsonb_build_object('record_id', r.id);
end $$;
create or replace function app.op_growth_stop(p_actor uuid, p jsonb)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare r public.ex_records; v public.ex_revisions;
begin
  perform app.require_fields(p, 'record_id', 'reason'); select * into r from public.ex_records where id = app.j_uuid(p, 'record_id') for update; select * into v from public.ex_revisions where id = r.revision_id;
  if r.id is null then perform app.fail('not_found', 'This item is unavailable.'); end if;
  if not (app.person_has_role(p_actor, 'MGT') or coalesce(p_actor in (v.pilot_owner_id, v.alternate_id), false)) then perform app.fail('forbidden', 'The owner, the alternate or management stops a function.'); end if;
  if not exists (select 1 from public.ex_activations where record_id = r.id and ended_at is null and stopped_at is null) then perform app.fail('invalid_transition', 'This function is not switched on.'); end if;
  perform app.ex_halt(r.code, p_actor, btrim(p ->> 'reason'), 'ex_record', r.id, r.ref); return jsonb_build_object('record_id', r.id);
end $$;
create or replace function app.op_growth_restart(p_actor uuid, p jsonb)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare r public.ex_records; a public.ex_activations;
begin
  perform app.require_fields(p, 'record_id', 'settled'); if not app.person_has_role(p_actor, 'MGT') then perform app.fail('forbidden', 'Management restarts a function.'); end if;
  select * into r from public.ex_records where id = app.j_uuid(p, 'record_id') for update; select * into a from public.ex_activations where record_id = r.id and ended_at is null and stopped_at is not null for update;
  if a.id is null then perform app.fail('invalid_transition', 'This function is not stopped.'); end if;
  insert into public.ex_restarts (activation_id, stopped_at, stop_reason, settled, restarted_by) values (a.id, a.stopped_at, a.stop_reason, btrim(p ->> 'settled'), p_actor);
  update public.ex_activations set stopped_at = null, stopped_by = null, stop_reason = null where id = a.id;
  perform app.resolve_exception_case('ex-stop:' || a.id::text || ':' || extract(epoch from a.stopped_at)::text, p_actor, p ->> 'settled');
  perform app.log_event(p_actor, 'EX.RESTART', 'ex_record', r.id, r.ref, null, 'stopped', 'on', null, p ->> 'settled'); return jsonb_build_object('record_id', r.id);
end $$;
create or replace function app.op_growth_measure(p_actor uuid, p jsonb)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare r public.ex_records; v public.ex_revisions; v_id uuid;
begin
  perform app.require_fields(p, 'record_id', 'basis', 'from_on', 'to_on', 'cases', 'handling_minutes', 'checking_minutes', 'corrections', 'unresolved', 'support_minutes');
  select * into r from public.ex_records where id = app.j_uuid(p, 'record_id'); select * into v from public.ex_revisions where id = r.revision_id; if v.id is null then perform app.fail('invalid_transition', 'Results are recorded after the trial is approved.'); end if;
  if not (p_actor = any (v.people) or p_actor in (v.pilot_owner_id, v.alternate_id)) then perform app.fail('forbidden', 'People of the approved group record results.'); end if;
  if p ->> 'basis' not in ('before', 'trial') then perform app.fail('invalid_input', 'Choose the present method or the trial.'); end if;
  if p ->> 'basis' = 'trial' and not exists (select 1 from public.ex_activations where record_id = r.id and started_at < (app.j_date(p, 'to_on') + 1)::timestamptz) then perform app.fail('policy_hold', 'The trial had not started in that period.'); end if;
  if app.j_date(p, 'to_on') > app.business_date() or app.j_date(p, 'to_on') < app.j_date(p, 'from_on') then perform app.fail('invalid_input', 'Choose a period that is over.'); end if;
  if app.j_num(p, 'operating_cost') is not null then perform app.require_fields(p, 'currency'); end if; perform app.stock_evidence(p_actor, app.j_uuid(p, 'document_id'));
  insert into public.ex_measures (record_id, basis, from_on, to_on, cases, handling_minutes, checking_minutes, corrections, unresolved, support_minutes, operating_cost, currency, note, document_id, recorded_by)
  values (r.id, p ->> 'basis', app.j_date(p, 'from_on'), app.j_date(p, 'to_on'), app.j_num(p, 'cases'), app.j_num(p, 'handling_minutes'), app.j_num(p, 'checking_minutes'), app.j_num(p, 'corrections'), app.j_num(p, 'unresolved'), app.j_num(p, 'support_minutes'), app.j_num(p, 'operating_cost'), app.j_text(p, 'currency'), app.j_text(p, 'note'), app.j_uuid(p, 'document_id'), p_actor) returning id into v_id;
  perform app.stock_link(p_actor, app.j_uuid(p, 'document_id'), 'ex_record', r.id); perform app.log_event(p_actor, 'EX.MEASURE', 'ex_record', r.id, r.ref, null, null, null, null, app.j_text(p, 'note'), jsonb_build_object('basis', p ->> 'basis')); return jsonb_build_object('measure_id', v_id);
end $$;

-- ---------------------------------------------------------------------------------------------
-- EX12: places, work centers, cost centers, business units
-- ---------------------------------------------------------------------------------------------
create or replace function app.op_growth_unit(p_actor uuid, p jsonb)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare u public.ex_units; z public.ex_units; v_id uuid := app.j_uuid(p, 'unit_id'); v_kind text; v_fin boolean;
begin
  if not app.person_has_role(p_actor, 'MGT') then perform app.fail('forbidden', 'Management registers places and units.'); end if;
  if v_id is not null then select * into u from public.ex_units where id = v_id for update; if not found or u.state = 'closed' then perform app.fail('not_found', 'This item is unavailable.'); end if; end if;
  v_kind := coalesce(u.kind, p ->> 'kind'); perform app.require_fields(p, 'name', 'lead_id', 'purpose');
  if v_kind is null or v_kind not in ('location', 'work_center', 'cost_center', 'business_unit', 'company') then perform app.fail('invalid_input', 'Choose what you are adding.'); end if;
  -- the workshop trial needs its own place, work center and cost center
  if (app.ex_live('EX12')).id is null and not (v_kind in ('location', 'work_center', 'cost_center') and (app.ex_live('EX02')).id is not null) then perform app.fail('policy_hold', 'Places and business units are switched off. They work only during an approved trial or use, under their own release.'); end if;
  perform app.eng_person(app.j_uuid(p, 'lead_id'), 'lead'); if app.j_uuid(p, 'alternate_id') is not null then perform app.eng_person(app.j_uuid(p, 'alternate_id'), 'alternate'); end if;
  if app.j_uuid(p, 'alternate_id') = app.j_uuid(p, 'lead_id') then perform app.fail('invalid_input', 'The alternate must be a different person.'); end if;
  if v_kind = 'location' then
    perform app.require_fields(p, 'location_id'); if not exists (select 1 from public.stock_locations where id = app.j_uuid(p, 'location_id') and is_active and project_id is null) then perform app.fail('invalid_input', 'Register the place in the stock area first. A place of one project is not a workshop of the company.'); end if;
    if u.state = 'open' and u.location_id <> app.j_uuid(p, 'location_id') then perform app.fail('policy_hold', 'An open place keeps its stock location.'); end if;
  elsif v_kind = 'work_center' then
    perform app.require_fields(p, 'parent_id', 'capability', 'shift_starts', 'shift_minutes'); select * into z from public.ex_units where id = app.j_uuid(p, 'parent_id') and kind = 'location' and state <> 'closed'; if not found then perform app.fail('invalid_input', 'A work center belongs to a place.'); end if;
  elsif v_kind = 'cost_center' then perform app.require_fields(p, 'finance_map'); elsif v_kind = 'business_unit' then perform app.require_fields(p, 'limits', 'reporting'); end if;
  if u.id is null then
    insert into public.ex_units (ref, kind, name, parent_id, location_id, lead_id, alternate_id, purpose, capability, shift_starts, shift_minutes, finance_map, reporting, limits, created_by)
    values (app.next_ref('unit', 'LC-UNT', 4), v_kind, btrim(p ->> 'name'), app.j_uuid(p, 'parent_id'), app.j_uuid(p, 'location_id'), app.j_uuid(p, 'lead_id'), app.j_uuid(p, 'alternate_id'), btrim(p ->> 'purpose'), app.j_text(p, 'capability'), app.j_text(p, 'shift_starts')::time, app.j_num(p, 'shift_minutes'), app.j_text(p, 'finance_map'), app.j_text(p, 'reporting'), app.j_text(p, 'limits'), p_actor) returning * into u;
    insert into public.ex_steps (unit_id, code, title, by_finance, due_on)
    select u.id, s.code, s.title, s.fin, app.add_working_days(app.business_date(), 10) from (values
      ('access', 'People and access rights', false, array['location', 'business_unit', 'company']), ('equipment', 'Equipment and tools', false, array['location', 'work_center', 'business_unit', 'company']), ('licences', 'Licences', false, array['location', 'business_unit', 'company']),
      ('office', 'Office and legal obligations', false, array['location', 'business_unit', 'company']), ('cost', 'Cost center agreed with Finance', true, array['location', 'cost_center', 'business_unit', 'company']), ('support', 'Support cover and an alternate', false, array['location', 'work_center', 'business_unit', 'company']),
      ('route', 'How goods move in and out', false, array['location']), ('opening', 'Opening count verified', false, array['location', 'company']), ('isolation', 'Separate access for the new company', false, array['company']), ('between', 'Paired records between the two companies', true, array['company'])) s(code, title, fin, kinds) where v_kind = any (s.kinds);
  else
    update public.ex_units set name = btrim(p ->> 'name'), parent_id = coalesce(app.j_uuid(p, 'parent_id'), parent_id), location_id = coalesce(app.j_uuid(p, 'location_id'), location_id), lead_id = app.j_uuid(p, 'lead_id'), alternate_id = app.j_uuid(p, 'alternate_id'), purpose = btrim(p ->> 'purpose'), capability = app.j_text(p, 'capability'), shift_starts = coalesce(app.j_text(p, 'shift_starts')::time, shift_starts), shift_minutes = coalesce(app.j_num(p, 'shift_minutes'), shift_minutes), finance_map = app.j_text(p, 'finance_map'), reporting = app.j_text(p, 'reporting'), limits = app.j_text(p, 'limits') where id = u.id returning * into u;
  end if;
  perform app.unit_owners(u.id); perform app.log_event(p_actor, 'EX.UNIT', 'ex_unit', u.id, u.ref, null, null, u.state, null, u.purpose, jsonb_build_object('kind', u.kind)); return jsonb_build_object('unit_id', u.id, 'ref', u.ref);
exception when unique_violation then perform app.fail('duplicate', 'This place or name is already registered.'); return null;
end $$;
-- A step nobody owns is management's to assign.
create or replace function app.unit_owners(p_unit uuid)
returns void language plpgsql security definer set search_path = '' as $$
declare u public.ex_units; n int;
begin
  select * into u from public.ex_units where id = p_unit; select count(*) into n from public.ex_steps where unit_id = u.id and owner_id is null and state <> 'checked';
  if n > 0 and u.state = 'setup' then perform app.raise_exception_case('setup_owner', 'ex_unit', u.id, u.ref, null, 'Setup steps of ' || u.name || ' have no owner.', 'Name an employee for every step.', 'unit-owner:' || u.id::text, u.lead_id);
  else perform app.resolve_exception_case('unit-owner:' || u.id::text, null, 'Every step has an owner.'); end if;
end $$;
create or replace function app.op_growth_assign(p_actor uuid, p jsonb)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare s public.ex_steps; u public.ex_units;
begin
  perform app.require_fields(p, 'step_id', 'owner_id', 'due_on'); select * into s from public.ex_steps where id = app.j_uuid(p, 'step_id') for update; select * into u from public.ex_units where id = s.unit_id;
  if u.id is null or not (app.person_has_role(p_actor, 'MGT') or p_actor = u.lead_id) then perform app.fail('forbidden', 'The lead or management assigns the steps.'); end if; if u.state <> 'setup' or s.state = 'checked' then perform app.fail('invalid_transition', 'This step is finished.'); end if;
  perform app.eng_person(app.j_uuid(p, 'owner_id'), 'owner'); update public.ex_steps set owner_id = app.j_uuid(p, 'owner_id'), due_on = app.j_date(p, 'due_on') where id = s.id; perform app.unit_owners(u.id);
  perform app.notify(app.j_uuid(p, 'owner_id'), 'action', 'A setup step is yours', s.title || ', ' || u.name, 'ex_unit', u.id, u.ref, 'step:' || s.id::text, 'unit-step:' || s.id::text || ':' || (p ->> 'owner_id'), app.j_date(p, 'due_on')::timestamptz);
  perform app.log_event(p_actor, 'EX.STEP', 'ex_unit', u.id, u.ref, null, null, 'assigned', null, null, jsonb_build_object('step', s.code)); return jsonb_build_object('unit_id', u.id);
end $$;
create or replace function app.op_growth_step(p_actor uuid, p jsonb)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare s public.ex_steps; u public.ex_units;
begin
  perform app.require_fields(p, 'step_id', 'note'); select * into s from public.ex_steps where id = app.j_uuid(p, 'step_id') for update; select * into u from public.ex_units where id = s.unit_id;
  if s.owner_id is distinct from p_actor then perform app.fail('forbidden', 'The owner of this step records it.'); end if; if s.state in ('done', 'checked') then perform app.fail('invalid_transition', 'This step is already recorded.'); end if;
  perform app.stock_evidence(p_actor, app.j_uuid(p, 'document_id'), case when s.code in ('office', 'cost', 'between') then 'Attach the record that proves it.' end);
  if s.code = 'opening' and u.kind = 'location' and exists (select 1 from public.stock_balances where location_id = u.location_id and quantity > 0) and not exists (select 1 from public.stock_count_zones z join public.stock_counts c on c.id = z.count_id where z.location_id = u.location_id and c.state = 'closed') then
    perform app.fail('policy_hold', 'Goods are recorded there. Close a stock count of this place first.'); end if;
  update public.ex_steps set state = 'done', note = btrim(p ->> 'note'), document_id = app.j_uuid(p, 'document_id'), done_by = p_actor, done_at = now() where id = s.id; perform app.stock_link(p_actor, app.j_uuid(p, 'document_id'), 'ex_unit', u.id); perform app.close_inbox('ex_unit', u.id, 'step:' || s.id::text);
  perform app.log_event(p_actor, 'EX.STEP', 'ex_unit', u.id, u.ref, null, 'open', 'done', null, p ->> 'note', jsonb_build_object('step', s.code)); return jsonb_build_object('unit_id', u.id);
end $$;
create or replace function app.op_growth_check(p_actor uuid, p jsonb)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare s public.ex_steps; u public.ex_units; v_ok boolean := p ->> 'outcome' = 'accept';
begin
  perform app.require_fields(p, 'step_id', 'outcome'); select * into s from public.ex_steps where id = app.j_uuid(p, 'step_id') for update; select * into u from public.ex_units where id = s.unit_id; if s.state is distinct from 'done' then perform app.fail('invalid_transition', 'This step is not waiting for a check.'); end if;
  if p_actor = s.done_by or not (case when s.by_finance then app.is_authority_holder(p_actor, 'FIN') else p_actor = u.lead_id or app.person_has_role(p_actor, 'MGT') end) then perform app.fail('forbidden', case when s.by_finance then 'Finance checks this step.' else 'The lead or management checks it, not the person who did it.' end); end if;
  if not v_ok then perform app.require_fields(p, 'note'); end if;
  update public.ex_steps set state = case when v_ok then 'checked' else 'returned' end, checked_by = p_actor, checked_at = now(), check_note = app.j_text(p, 'note') where id = s.id;
  if not v_ok then perform app.notify(s.owner_id, 'action', 'A setup step came back', p ->> 'note', 'ex_unit', u.id, u.ref, 'step:' || s.id::text, 'unit-back:' || s.id::text || ':' || extract(epoch from now())::text); end if;
  perform app.log_event(p_actor, 'EX.STEP', 'ex_unit', u.id, u.ref, null, 'done', case when v_ok then 'checked' else 'returned' end, null, app.j_text(p, 'note'), jsonb_build_object('step', s.code)); return jsonb_build_object('unit_id', u.id);
end $$;
create or replace function app.op_growth_open(p_actor uuid, p jsonb)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare u public.ex_units; v_open text;
begin
  if not app.person_has_role(p_actor, 'MGT') then perform app.fail('forbidden', 'Management opens it.'); end if; select * into u from public.ex_units where id = app.j_uuid(p, 'unit_id') for update; if u.state is distinct from 'setup' then perform app.fail('invalid_transition', 'It is not being set up.'); end if;
  select string_agg(title, ', ' order by title) into v_open from public.ex_steps where unit_id = u.id and state <> 'checked'; if v_open is not null then perform app.fail('policy_hold', 'Still open: ' || v_open || '.'); end if;
  if u.kind = 'work_center' and (select state from public.ex_units where id = u.parent_id) <> 'open' then perform app.fail('policy_hold', 'Its place is not open yet.'); end if;
  if u.kind = 'company' then
    update public.ex_units set state = 'deciding' where id = u.id; perform app.ex_ask(p_actor, 'EXU', 'ex_unit', u.id, u.ref, 1, null, 'Open a separate company: ' || u.name, jsonb_build_object('reason', u.purpose), jsonb_build_array(jsonb_build_object('requirement', 'MGT', 'slot', 1, 'label', 'First manager'), jsonb_build_object('requirement', 'MGT', 'slot', 2, 'label', 'Second manager')));
  else update public.ex_units set state = 'open', opened_by = p_actor, opened_at = now() where id = u.id; end if;
  perform app.log_event(p_actor, 'EX.OPEN', 'ex_unit', u.id, u.ref, null, 'setup', case when u.kind = 'company' then 'deciding' else 'open' end); return jsonb_build_object('unit_id', u.id);
end $$;
create or replace function app.decide_ex_unit(r public.approval_requests, p_actor uuid, p_outcome text, p_reason text)
returns jsonb language plpgsql security definer set search_path = '' as $$
begin
  update public.ex_units set state = case p_outcome when 'approve' then 'open' else 'setup' end, opened_by = case p_outcome when 'approve' then p_actor end, opened_at = case p_outcome when 'approve' then now() end where id = r.subject_id;
  perform app.log_event(p_actor, 'EX.OPEN', 'ex_unit', r.subject_id, r.subject_ref, null, 'deciding', case p_outcome when 'approve' then 'open' else 'setup' end, null, p_reason); return jsonb_build_object('unit_id', r.subject_id);
end $$;
create or replace function app.op_growth_close(p_actor uuid, p jsonb)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare u public.ex_units;
begin
  perform app.require_fields(p, 'unit_id', 'reason'); if not app.person_has_role(p_actor, 'MGT') then perform app.fail('forbidden', 'Management closes it.'); end if; select * into u from public.ex_units where id = app.j_uuid(p, 'unit_id') for update; if u.state is null or u.state = 'closed' then perform app.fail('invalid_transition', 'It is already closed.'); end if;
  if exists (select 1 from public.ex_units where parent_id = u.id and state <> 'closed') then perform app.fail('policy_hold', 'Close its work centers first.'); end if;
  if u.kind = 'location' and exists (select 1 from public.stock_balances where location_id = u.location_id and quantity > 0) then perform app.fail('policy_hold', 'Goods are still recorded there.'); end if;
  if exists (select 1 from public.ws_orders where u.id in (workshop_id, cost_center_id) and state not in ('closed', 'cancelled')) then perform app.fail('policy_hold', 'A production order still uses it.'); end if;
  update public.ex_units set state = 'closed', close_reason = btrim(p ->> 'reason') where id = u.id; perform app.close_approvals('ex_unit', u.id, null, 'cancelled', p ->> 'reason'); perform app.resolve_exception_case('unit-owner:' || u.id::text, p_actor, 'Closed.');
  perform app.log_event(p_actor, 'EX.OPEN', 'ex_unit', u.id, u.ref, null, u.state, 'closed', null, p ->> 'reason'); return jsonb_build_object('unit_id', u.id);
end $$;
-- Nothing moves through a place before its opening position is verified. Its opening count is the exception.
create or replace function app.unit_guard()
returns trigger language plpgsql security definer set search_path = '' as $$
declare v text;
begin
  if new.from_status = 'opening' then return new; end if;
  select name into v from public.ex_units where kind = 'location' and state in ('setup', 'deciding') and location_id in (new.from_location_id, new.to_location_id) limit 1;
  if v is not null then perform app.fail('policy_hold', v || ' is not open yet. Its opening position must be verified first.'); end if; return new;
end $$;
create trigger stock_moves_unit before insert on public.stock_moves for each row execute function app.unit_guard();
create or replace function app.ex_workshop(p_unit uuid)
returns public.ex_units language plpgsql stable security definer set search_path = '' as $$
declare u public.ex_units;
begin select * into u from public.ex_units where id = p_unit and kind = 'location'; if u.id is null then perform app.fail('invalid_input', 'Choose the workshop.'); end if; if u.state <> 'open' then perform app.fail('policy_hold', u.name || ' is not open yet.'); end if; return u; end $$;
