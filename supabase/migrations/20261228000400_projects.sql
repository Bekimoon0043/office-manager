-- 0004 Project lifecycle (Vol 05, module M04)
--
-- One project ID from opportunity to closure. Potential and Ongoing are the two working views.
-- Stage changes are named gates G01-G15. Any unlisted change is refused. There is no "force stage".

create table public.projects (
  id                    uuid primary key default gen_random_uuid(),
  company_id            uuid not null default app.company_id() references public.companies(id),
  ref                   text unique,                           -- LC-P-000127, allocated at G01
  name                  text not null,
  entry_route           text not null check (entry_route in ('potential', 'direct', 'internal')),
  purpose               text,
  intended_result       text,
  lead_division_id      uuid references public.divisions(id),
  contributing_division_ids uuid[] not null default '{}',
  scope_classes         text[] not null default '{}',          -- fountain, sculpture, aquarium, aquasphere, civil, real_estate, smart_spaces, software, other
  delivery_profile      text[] not null default '{}',          -- site_works, supply, software
  client_party_id       uuid references public.parties(id),
  client_name           text,
  sponsor_id            uuid references public.people(id),     -- internal initiatives
  site_location         text,
  source                text,
  external_contract_ref text,
  client_normalized     text,
  site_normalized       text,
  name_normalized       text,
  contract_normalized   text,
  next_required_date    timestamptz,
  urgency               text,
  stage                 text not null default 'draft' check (stage in (
                          'draft', 'intake', 'pursuit', 'submitted', 'awarded',
                          'mobilizing', 'executing', 'testing', 'aftercare',
                          'closed', 'unsuccessful', 'terminated')),
  is_paused             boolean not null default false,
  pause_reason          text,
  paused_at             timestamptz,
  pause_review_date     date,
  pm_id                 uuid references public.people(id),
  creator_id            uuid not null references public.people(id),
  bid_deadline          timestamptz,
  effort_limit          text,
  deliverables          text,
  submission_no         int not null default 0,
  duplicate_state       text not null default 'none' check (duplicate_state in ('none', 'review', 'resolved')),
  duplicate_resolution  text,
  related_project_id    uuid references public.projects(id),
  outcome               text check (outcome in ('lost', 'declined', 'withdrawn', 'cancelled', 'consolidated')),
  outcome_reason        text,
  residual_obligations  text,
  residual_owner_id     uuid references public.people(id),
  intake_at             timestamptz,
  activated_at          timestamptz,
  started_at            timestamptz,
  handover_at           timestamptz,
  closed_at             timestamptz,
  last_verified_update_at timestamptz,
  business_unit         text,                                  -- reserved for the Akaki factory (Vol 01 p.2)
  version               int not null default 1,
  created_at            timestamptz not null default now(),
  updated_at            timestamptz not null default now()
);
create index projects_stage_idx on public.projects (stage, updated_at desc);
create index projects_pm_idx on public.projects (pm_id) where pm_id is not null;
create index projects_creator_idx on public.projects (creator_id);
create index projects_division_idx on public.projects (lead_division_id);
create index projects_client_norm_idx on public.projects (client_normalized);
create index projects_contract_norm_idx on public.projects (contract_normalized) where contract_normalized is not null;
create trigger projects_touch before update on public.projects
  for each row execute function app.touch_updated_at();

alter table public.role_assignments
  add constraint role_assignments_project_fk foreign key (project_id) references public.projects(id);
alter table public.authority_assignments
  add constraint authority_assignments_project_fk foreign key (project_id) references public.projects(id);
alter table public.authority_covers
  add constraint authority_covers_project_fk foreign key (project_id) references public.projects(id);
alter table public.routing_changes
  add constraint routing_changes_project_fk foreign key (project_id) references public.projects(id);
alter table public.approval_requests
  add constraint approval_requests_project_fk foreign key (project_id) references public.projects(id);
alter table public.documents
  add constraint documents_project_fk foreign key (project_id) references public.projects(id);
alter table public.document_issues
  add constraint document_issues_project_fk foreign key (project_id) references public.projects(id);
alter table public.access_grants
  add constraint access_grants_project_fk foreign key (project_id) references public.projects(id);
alter table public.exceptions
  add constraint exceptions_project_fk foreign key (project_id) references public.projects(id);

-- Commercial figures are kept apart from the project header so that a project assignment
-- does not expose them (Vol 02 p.6, Vol 05 p.5 "Restrict sensitive fields").
create table public.project_commercials (
  project_id        uuid primary key references public.projects(id),
  currency          text check (currency ~ '^[A-Z]{3}$'),
  preliminary_value numeric(18, 2),          -- an opportunity value is not signed work or revenue
  likely_expenses   numeric(18, 2),
  funding_needed    boolean not null default false,
  pursuit_allowance numeric(18, 2),
  pursuit_spend     numeric(18, 2),          -- unknown stays null, never zero
  pursuit_spend_confirmed boolean not null default false,
  contract_value    numeric(18, 2),
  updated_by        uuid references public.people(id),
  updated_at        timestamptz not null default now()
);

-- Signed agreement and its verification (Vol 05 p.7). Mandatory for both external routes.
create table public.project_agreements (
  id             uuid primary key default gen_random_uuid(),
  project_id     uuid not null references public.projects(id),
  document_id    uuid not null references public.documents(id),
  revision_id    uuid not null references public.document_revisions(id),
  agreement_ref  text not null,
  agreement_date date,
  counterparty   text not null,
  effective_date date,
  state          text not null default 'uploaded' check (state in ('uploaded', 'verified', 'superseded')),
  created_by     uuid not null references public.people(id),
  created_at     timestamptz not null default now(),
  verified_at    timestamptz
);
create index project_agreements_project_idx on public.project_agreements (project_id, state);
create unique index project_agreements_current_key on public.project_agreements (project_id) where state <> 'superseded';

create table public.agreement_checks (
  id           uuid primary key default gen_random_uuid(),
  agreement_id uuid not null references public.project_agreements(id),
  check_code   text not null check (check_code in ('identity', 'technical', 'commercial', 'time_duties')),
  requirement  text not null check (requirement in ('PM', 'TEC', 'FIN')),
  result       text not null default 'pending' check (result in ('pending', 'ok', 'deviation')),
  notes        text,
  verified_by  uuid references public.people(id),
  verified_at  timestamptz,
  unique (agreement_id, check_code)
);
create index agreement_checks_pending_idx on public.agreement_checks (requirement) where result <> 'ok';

-- Work packages (Vol 05 p.8). Progress = sum(weight x accepted fraction). Weights total 100.
create table public.work_packages (
  id                uuid primary key default gen_random_uuid(),
  project_id        uuid not null references public.projects(id),
  code              text not null,
  name              text not null,
  division_id       uuid references public.divisions(id),
  owner_id          uuid references public.people(id),
  reviewer_id       uuid references public.people(id),
  location          text,
  deliverable       text,
  acceptance_checklist text,
  measurement       text not null default 'quantity' check (measurement in ('quantity', 'milestone')),
  unit              text,
  baseline_quantity numeric(18, 4),
  weight            numeric(7, 4) not null default 0 check (weight >= 0 and weight <= 100),
  planned_start     date,
  planned_finish    date,
  accepted_quantity numeric(18, 4) not null default 0,
  accepted_fraction numeric(7, 6),            -- milestone method: verified completion 0..1
  state             text not null default 'planned' check (state in ('planned', 'released', 'complete', 'cancelled')),
  released_at       timestamptz,
  released_by       uuid references public.people(id),
  baseline_revision int not null default 0,
  created_by        uuid not null references public.people(id),
  created_at        timestamptz not null default now(),
  updated_at        timestamptz not null default now(),
  unique (project_id, code)
);
create index work_packages_project_idx on public.work_packages (project_id);
create index work_packages_owner_idx on public.work_packages (owner_id) where owner_id is not null;
create trigger work_packages_touch before update on public.work_packages
  for each row execute function app.touch_updated_at();

alter table public.document_issues
  add constraint document_issues_package_fk foreign key (work_package_id) references public.work_packages(id);

-- Every approved plan is kept. A new baseline never erases an earlier one (Vol 05 p.8 "Change").
create table public.project_baselines (
  id                  uuid primary key default gen_random_uuid(),
  project_id          uuid not null references public.projects(id),
  revision            int not null,
  snapshot            jsonb not null,
  reason              text,
  approval_request_id uuid references public.approval_requests(id),
  created_by          uuid references public.people(id),
  created_at          timestamptz not null default now(),
  unique (project_id, revision)
);

-- Evidence rules B01-B12 (Vol 05 p.4). 'system' rows are satisfied by platform records.
create table public.stage_evidence_rules (
  id              int generated always as identity primary key,
  rule_code       text not null,
  gate            text not null,
  class_code      text not null references public.filing_classes(code),
  kind            text not null check (kind in ('required', 'conditional')),
  satisfied_by    text not null default 'document' check (satisfied_by in ('document', 'system')),
  applies_route   text,          -- potential | direct | internal | external (potential or direct)
  applies_profile text,          -- site_works | supply | software
  note            text
);
create index stage_evidence_rules_gate_idx on public.stage_evidence_rules (gate);

-- ---------------------------------------------------------------------------------------------
-- Access helpers
-- ---------------------------------------------------------------------------------------------
create or replace function app.person_manages_project(p_person uuid, p_project uuid)
returns boolean language sql stable security definer set search_path = '' as $$
  select exists (select 1 from public.projects p where p.id = p_project and p.pm_id = p_person)
      or exists (select 1 from public.role_assignments ra
                  where ra.person_id = p_person and ra.role_code = 'PM' and ra.scope_type = 'project'
                    and ra.project_id = p_project and ra.revoked_at is null
                    and ra.valid_from <= now() and (ra.valid_until is null or ra.valid_until > now()))
$$;

-- Project team: the named working group for TEAM-class records.
create or replace function app.person_is_project_member(p_person uuid, p_project uuid)
returns boolean language sql stable security definer set search_path = '' as $$
  select p_project is not null and (
         exists (select 1 from public.projects p
                  where p.id = p_project and (p.pm_id = p_person or p.sponsor_id = p_person))
      or exists (select 1 from public.role_assignments ra
                  where ra.person_id = p_person and ra.scope_type = 'project' and ra.project_id = p_project
                    and ra.revoked_at is null
                    and ra.valid_from <= now() and (ra.valid_until is null or ra.valid_until > now()))
      or exists (select 1 from public.work_packages w
                  where w.project_id = p_project and (w.owner_id = p_person or w.reviewer_id = p_person)))
$$;

create or replace function app.person_can_read_project(p_person uuid, p_project uuid)
returns boolean language plpgsql stable security definer set search_path = '' as $$
declare p public.projects;
begin
  if p_person is null or p_project is null then return false; end if;
  select * into p from public.projects where id = p_project;
  if not found then return false; end if;
  if p.creator_id = p_person then return true; end if;       -- the initiator can follow the outcome
  if p.stage = 'draft' then return false; end if;            -- a draft is private
  if app.person_is_project_member(p_person, p_project) then return true; end if;
  if app.person_has_role(p_person, 'MGT') or app.person_has_role(p_person, 'AUD') then return true; end if;
  if app.person_has_role(p_person, 'LEAD', null, p.lead_division_id) then return true; end if;
  if exists (select 1 from unnest(p.contributing_division_ids) d(id)
              where app.person_has_role(p_person, 'LEAD', null, d.id)) then return true; end if;
  if exists (select 1 from public.authority_assignments a
              where a.project_id = p_project and a.holder_id = p_person
                and a.valid_from <= now() and (a.valid_until is null or a.valid_until > now())) then
    return true;
  end if;
  -- cross-division support: someone delivering or reviewing work on the project sees its header
  return exists (select 1 from public.tasks t
                  where t.project_id = p_project
                    and (t.owner_id = p_person or t.reviewer_id = p_person or t.creator_id = p_person)
                    and t.state <> 'draft');
end $$;

create or replace function app.can_read_project(p_project uuid)
returns boolean language sql stable security definer set search_path = '' as $$
  select app.person_can_read_project(app.current_person_id(), p_project)
$$;

create or replace function app.person_can_read_commercial(p_person uuid, p_project uuid)
returns boolean language sql stable security definer set search_path = '' as $$
  select app.is_authority_holder(p_person, 'FIN', p_project)
      or app.person_has_role(p_person, 'ACC', p_project)
      or app.has_access_grant(p_person, 'COST', p_project, null)
$$;

create or replace function app.can_read_commercial(p_project uuid)
returns boolean language sql stable security definer set search_path = '' as $$
  select app.person_can_read_commercial(app.current_person_id(), p_project)
$$;

-- ---------------------------------------------------------------------------------------------
-- Progress (Vol 05 p.10, worked example p.15: 10 + 24 + 27 + 0 = 61%).
-- ---------------------------------------------------------------------------------------------
create or replace function app.package_fraction(w public.work_packages)
returns numeric language sql immutable set search_path = '' as $$
  select case
    when w.measurement = 'milestone' then least(greatest(coalesce(w.accepted_fraction, 0), 0), 1)
    when coalesce(w.baseline_quantity, 0) <= 0 then null           -- no valid denominator
    else least(w.accepted_quantity / w.baseline_quantity, 1)       -- capped at 100%
  end
$$;

-- Returns null when the basis is missing. Never substitutes zero (Vol 12 p.10).
create or replace function app.project_progress(p_project uuid)
returns jsonb language plpgsql stable security definer set search_path = '' as $$
declare
  v_weight numeric; v_missing int; v_count int; v_progress numeric;
begin
  select coalesce(sum(w.weight), 0), count(*) filter (where app.package_fraction(w) is null), count(*),
         sum(w.weight * app.package_fraction(w))
    into v_weight, v_missing, v_count, v_progress
    from public.work_packages w where w.project_id = p_project and w.state <> 'cancelled';
  if v_count = 0 then
    return jsonb_build_object('status', 'baseline_pending', 'reason', 'No work packages are defined.');
  elsif v_weight <> 100 then
    return jsonb_build_object('status', 'basis_missing', 'reason', 'Package weights total ' || app.num_text(v_weight) || '%, not 100%.');
  elsif v_missing > 0 then
    return jsonb_build_object('status', 'basis_missing', 'reason', v_missing || ' package(s) have no approved baseline quantity.');
  end if;
  return jsonb_build_object('status', 'ok', 'accepted_pct', round(v_progress, 2));
end $$;

-- ---------------------------------------------------------------------------------------------
-- Evidence readiness for a gate
-- ---------------------------------------------------------------------------------------------
create or replace function app.project_gate_readiness(p_project uuid, p_gate text)
returns jsonb language plpgsql stable security definer set search_path = '' as $$
declare p public.projects; v jsonb;
begin
  select * into p from public.projects where id = p_project;
  select coalesce(jsonb_agg(jsonb_build_object(
           'rule', r.rule_code, 'class_code', r.class_code, 'label', fc.label, 'kind', r.kind,
           'satisfied_by', r.satisfied_by, 'note', r.note,
           'satisfied', case when r.satisfied_by = 'system' then true
                             else app.project_has_evidence(p_project, r.class_code) end)
           order by r.rule_code, r.kind desc, r.class_code), '[]'::jsonb)
    into v
    from public.stage_evidence_rules r
    join public.filing_classes fc on fc.code = r.class_code
   where r.gate = p_gate
     and (r.applies_route is null or r.applies_route = p.entry_route
          or (r.applies_route = 'external' and p.entry_route in ('potential', 'direct')))
     and (r.applies_profile is null or r.applies_profile = any (p.delivery_profile));
  return v;
end $$;

create or replace function app.enforce_gate_evidence(p_project uuid, p_gate text)
returns void language plpgsql stable security definer set search_path = '' as $$
declare v_missing text;
begin
  if app.policy_text('projects.evidence_enforcement', 'enforce') <> 'enforce' then return; end if;
  select string_agg((x ->> 'label') || ' (' || (x ->> 'class_code') || ')', ', ')
    into v_missing
    from jsonb_array_elements(app.project_gate_readiness(p_project, p_gate)) x
   where x ->> 'kind' = 'required' and not (x ->> 'satisfied')::boolean;
  if v_missing is not null then
    perform app.fail('missing_evidence', 'Evidence is missing for this step: ' || v_missing || '.');
  end if;
end $$;

-- ---------------------------------------------------------------------------------------------
-- Shared transition writer. One event per gate, version checked, never a silent stage change.
-- ---------------------------------------------------------------------------------------------
create or replace function app.project_lock(p_project uuid, p_expected_version int default null)
returns public.projects language plpgsql security definer set search_path = '' as $$
declare p public.projects;
begin
  select * into p from public.projects where id = p_project for update;
  if not found then perform app.fail('not_found', 'This item is unavailable.'); end if;
  if p_expected_version is not null and p.version <> p_expected_version then
    perform app.fail('stale_version', 'This project changed after you opened it. Review the current record.');
  end if;
  return p;
end $$;

create or replace function app.project_transition(
  p public.projects, p_gate text, p_to text, p_actor uuid, p_reason text default null,
  p_details jsonb default '{}'::jsonb)
returns void language plpgsql security definer set search_path = '' as $$
begin
  update public.projects
     set stage = p_to, version = version + 1, last_verified_update_at = now()
   where id = p.id;
  perform app.log_event(p_actor, p_gate, 'project', p.id, p.ref, p.id, p.stage, p_to, null, p_reason, p_details);
end $$;

create or replace function app.require_not_paused(p public.projects)
returns void language plpgsql set search_path = '' as $$
begin
  if p.is_paused then
    perform app.fail('policy_hold', 'This project is paused. Resume it before releasing routine work.');
  end if;
end $$;

create or replace function app.assign_project_owner(p_project uuid, p_pm uuid, p_actor uuid, p_request uuid)
returns void language plpgsql security definer set search_path = '' as $$
begin
  if p_pm is null then return; end if;
  if not exists (select 1 from public.people where id = p_pm and status = 'active' and not is_service_account) then
    perform app.fail('invalid_input', 'The project owner must be an active employee.');
  end if;
  update public.role_assignments set revoked_at = now(), revoked_by = p_actor, revoke_reason = 'Project owner changed'
   where project_id = p_project and role_code = 'PM' and scope_type = 'project' and revoked_at is null
     and person_id <> p_pm;
  if not exists (select 1 from public.role_assignments where project_id = p_project and role_code = 'PM'
                   and scope_type = 'project' and person_id = p_pm and revoked_at is null) then
    insert into public.role_assignments (person_id, role_code, scope_type, project_id, duties, granted_by, approval_request_id)
    values (p_pm, 'PM', 'project', p_project, 'Project owner', p_actor, p_request);
  end if;
  update public.projects set pm_id = p_pm where id = p_project;
  perform app.notify(p_pm, 'action', 'You were named project owner', 'Open the project to see the next step.',
    'project', p_project, null, 'owner', 'project-owner:' || p_project::text || ':' || p_pm::text);
end $$;

-- ---------------------------------------------------------------------------------------------
-- Intake (FORM.P01, G01). A draft is private. Submitting creates the pending account only.
-- ---------------------------------------------------------------------------------------------
create or replace function app.op_project_save_draft(p_actor uuid, p jsonb)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare
  v_id uuid := app.j_uuid(p, 'project_id');
  pr public.projects;
  v_route text := coalesce(p ->> 'entry_route', 'potential');
begin
  perform app.require_fields(p, 'name');
  if v_route not in ('potential', 'direct', 'internal') then
    perform app.fail('invalid_input', 'Choose potential client project, existing client agreement or internal initiative.');
  end if;
  if v_id is null then
    v_id := gen_random_uuid();
    insert into public.projects (id, name, entry_route, creator_id) values (v_id, btrim(p ->> 'name'), v_route, p_actor);
    insert into public.project_commercials (project_id) values (v_id);
  else
    pr := app.project_lock(v_id, (p ->> 'expected_version')::int);
    if pr.creator_id is distinct from p_actor or pr.stage <> 'draft' then
      perform app.fail('forbidden', 'Only the author can change a draft that has not been submitted.');
    end if;
  end if;
  update public.projects set
    name = btrim(p ->> 'name'),
    entry_route = v_route,
    purpose = app.j_text(p, 'purpose'),
    intended_result = app.j_text(p, 'intended_result'),
    lead_division_id = app.j_uuid(p, 'lead_division_id'),
    contributing_division_ids = coalesce((select array_agg((x #>> '{}')::uuid) from jsonb_array_elements(p -> 'contributing_division_ids') x), '{}'),
    scope_classes = coalesce((select array_agg(x #>> '{}') from jsonb_array_elements(p -> 'scope_classes') x), '{}'),
    delivery_profile = coalesce((select array_agg(x #>> '{}') from jsonb_array_elements(p -> 'delivery_profile') x), '{}'),
    client_party_id = app.j_uuid(p, 'client_party_id'),
    client_name = app.j_text(p, 'client_name'),
    sponsor_id = app.j_uuid(p, 'sponsor_id'),
    site_location = app.j_text(p, 'site_location'),
    source = app.j_text(p, 'source'),
    external_contract_ref = app.j_text(p, 'external_contract_ref'),
    next_required_date = app.j_ts(p, 'next_required_date'),
    urgency = app.j_text(p, 'urgency'),
    deliverables = app.j_text(p, 'deliverables'),
    version = version + 1
  where id = v_id;
  update public.project_commercials set
    currency = upper(app.j_text(p, 'currency')),
    preliminary_value = app.j_num(p, 'preliminary_value'),
    likely_expenses = app.j_num(p, 'likely_expenses'),
    updated_by = p_actor, updated_at = now()
  where project_id = v_id;
  return jsonb_build_object('project_id', v_id,
    'version', (select version from public.projects where id = v_id));
end $$;

-- Possible duplicates by normalised client, site, title and external reference (Vol 05 p.5).
create or replace function app.project_duplicates(p_project uuid)
returns table (project_id uuid, exact_contract boolean)
language sql stable security definer set search_path = '' as $$
  select o.id,
         (p.contract_normalized is not null and o.contract_normalized = p.contract_normalized
          and o.client_normalized is not distinct from p.client_normalized)
    from public.projects p
    join public.projects o on o.id <> p.id and o.stage <> 'draft'
   where p.id = p_project
     and (o.outcome is distinct from 'consolidated')
     and ( (p.contract_normalized is not null and o.contract_normalized = p.contract_normalized
            and o.client_normalized is not distinct from p.client_normalized)
        or (p.client_normalized is not null and o.client_normalized = p.client_normalized
            and p.site_normalized is not null and o.site_normalized = p.site_normalized)
        or (p.client_normalized is not null and o.client_normalized = p.client_normalized
            and o.name_normalized = p.name_normalized)
        or (p.client_normalized is null and o.name_normalized = p.name_normalized
            and o.site_normalized is not distinct from p.site_normalized) )
$$;

create or replace function app.op_project_submit(p_actor uuid, p jsonb)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare
  pr public.projects;
  v_ref text;
  v_visible jsonb;
  v_total int;
  v_hidden int;
  v_mgr uuid;
begin
  perform app.require_fields(p, 'project_id');
  pr := app.project_lock(app.j_uuid(p, 'project_id'), (p ->> 'expected_version')::int);
  if pr.creator_id is distinct from p_actor then perform app.fail('forbidden', 'Only the author can submit this intake.'); end if;
  if pr.stage <> 'draft' then perform app.fail('invalid_transition', 'This intake was already submitted.'); end if;

  if pr.lead_division_id is null or coalesce(pr.purpose, '') = '' then
    perform app.fail('missing_fields', 'Missing required information: lead division, purpose.');
  end if;
  if pr.entry_route in ('potential', 'direct') and coalesce(pr.client_name, '') = '' and pr.client_party_id is null then
    perform app.fail('missing_fields', 'Missing required information: client or prospect.');
  end if;
  if pr.entry_route = 'internal' and (pr.sponsor_id is null or coalesce(pr.intended_result, '') = '') then
    perform app.fail('missing_fields', 'Missing required information: sponsor, intended result.');
  end if;

  v_ref := app.next_ref('project', 'LC-P', 6);
  update public.projects
     set ref = v_ref, stage = 'intake', intake_at = now(), version = version + 1, last_verified_update_at = now(),
         client_normalized = app.normalize(coalesce(pr.client_name, (select name from public.parties where id = pr.client_party_id))),
         site_normalized = app.normalize(pr.site_location),
         name_normalized = app.normalize(pr.name),
         contract_normalized = app.normalize(pr.external_contract_ref),
         delivery_profile = case when cardinality(pr.delivery_profile) > 0 then pr.delivery_profile
                                 when 'software' = any (pr.scope_classes) and cardinality(pr.scope_classes) = 1 then array['software']
                                 when pr.entry_route = 'internal' then array[]::text[]
                                 else array['site_works', 'supply'] end
   where id = pr.id;

  select count(*), count(*) filter (where not app.person_can_read_project(p_actor, d.project_id)),
         coalesce(jsonb_agg(jsonb_build_object('project_id', o.id, 'ref', o.ref, 'name', o.name, 'stage', o.stage))
                  filter (where app.person_can_read_project(p_actor, d.project_id)), '[]'::jsonb)
    into v_total, v_hidden, v_visible
    from app.project_duplicates(pr.id) d join public.projects o on o.id = d.project_id;
  if v_total > 0 then
    update public.projects set duplicate_state = 'review' where id = pr.id;
  end if;

  perform app.log_event(p_actor, 'G01', 'project', pr.id, v_ref, pr.id, 'draft', 'intake', null, null,
    jsonb_build_object('entry_route', pr.entry_route, 'possible_duplicates', v_total));
  -- An intake alert does not authorise expenditure. Management decides activation.
  for v_mgr in select app.people_with_role('MGT') loop
    perform app.notify(v_mgr, 'action', 'A new project intake needs review',
      case when v_total > 0 then 'Possible duplicates need a decision before activation.' else 'Review the intake and decide the next step.' end,
      'project', pr.id, v_ref, 'intake', 'project-intake:' || pr.id::text || ':' || v_mgr::text);
  end loop;
  -- Matches the initiator may not see are routed to the reviewer without naming them.
  return jsonb_build_object('project_id', pr.id, 'ref', v_ref, 'stage', 'intake',
    'similar_projects', v_visible, 'restricted_matches_sent_to_reviewer', v_hidden > 0);
end $$;

create or replace function app.op_project_resolve_duplicate(p_actor uuid, p jsonb)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare pr public.projects; v_resolution text := p ->> 'resolution'; v_other uuid := app.j_uuid(p, 'related_project_id');
begin
  perform app.require_fields(p, 'project_id', 'resolution', 'reason');
  if not app.person_has_role(p_actor, 'MGT') then
    perform app.fail('forbidden', 'Only management can resolve a possible duplicate.');
  end if;
  pr := app.project_lock(app.j_uuid(p, 'project_id'), (p ->> 'expected_version')::int);
  if pr.duplicate_state <> 'review' then perform app.fail('invalid_transition', 'No duplicate review is open.'); end if;
  if v_resolution not in ('separate', 'link', 'consolidate') then
    perform app.fail('invalid_input', 'Choose separate scope, link or consolidate.');
  end if;
  if v_resolution in ('link', 'consolidate') and v_other is null then
    perform app.fail('missing_fields', 'Choose the related project.');
  end if;
  update public.projects
     set duplicate_state = 'resolved', duplicate_resolution = v_resolution || ': ' || btrim(p ->> 'reason'),
         related_project_id = v_other, version = version + 1
   where id = pr.id;
  perform app.log_event(p_actor, 'DUPLICATE.RESOLVE', 'project', pr.id, pr.ref, pr.id, null, null, null, p ->> 'reason',
    jsonb_build_object('resolution', v_resolution, 'related_project_id', v_other));
  if v_resolution = 'consolidate' then
    -- both histories are kept. This intake is closed in favour of the verified account.
    if pr.stage not in ('intake', 'pursuit', 'submitted', 'awarded') then
      perform app.fail('invalid_transition', 'Only a pending account can be consolidated into another.');
    end if;
    update public.projects set outcome = 'consolidated', outcome_reason = btrim(p ->> 'reason'), closed_at = now()
     where id = pr.id;
    perform app.project_transition(pr, 'G09', 'unsuccessful', p_actor, p ->> 'reason',
      jsonb_build_object('outcome', 'consolidated', 'into', v_other));
    perform app.close_approvals('project', pr.id, null, 'cancelled', 'Intake consolidated into another account');
  end if;
  perform app.notify(pr.creator_id, 'info', 'Your project intake was reviewed', 'Open the project to see the outcome.',
    'project', pr.id, pr.ref, 'duplicate', 'project-duplicate:' || pr.id::text);
  return jsonb_build_object('project_id', pr.id, 'resolution', v_resolution);
end $$;

create or replace function app.require_duplicates_resolved(p public.projects)
returns void language plpgsql set search_path = '' as $$
begin
  if p.duplicate_state = 'review' then
    perform app.fail('policy_hold', 'A possible duplicate must be resolved by management before this project can move forward.');
  end if;
end $$;

-- ---------------------------------------------------------------------------------------------
-- ACT.P02 Activate pursuit (G02). Any employee who can see the intake may request it.
-- ---------------------------------------------------------------------------------------------
create or replace function app.op_project_request_pursuit(p_actor uuid, p jsonb)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare pr public.projects; v_funding boolean := app.j_bool(p, 'funding_needed'); v_gates jsonb; v_request uuid;
begin
  perform app.require_fields(p, 'project_id', 'pm_id', 'bid_deadline', 'effort_limit', 'deliverables');
  pr := app.project_lock(app.j_uuid(p, 'project_id'), (p ->> 'expected_version')::int);
  if not app.person_can_read_project(p_actor, pr.id) then perform app.fail('not_found', 'This item is unavailable.'); end if;
  if pr.stage <> 'intake' or pr.entry_route <> 'potential' then
    perform app.fail('invalid_transition', 'Pursuit can be requested for a potential project in intake only.');
  end if;
  perform app.require_duplicates_resolved(pr);
  if v_funding and (app.j_num(p, 'pursuit_allowance') is null or app.j_text(p, 'currency') is null) then
    perform app.fail('missing_fields', 'Funding requires the requested pursuit allowance and currency.');
  end if;
  v_gates := jsonb_build_array(jsonb_build_object('requirement', 'MGT', 'seq', 1, 'label', 'P02 Management decision'));
  if v_funding then
    v_gates := v_gates || jsonb_build_array(jsonb_build_object('requirement', 'FIN', 'seq', 1, 'label', 'Pursuit spending allowance'));
  end if;
  v_request := app.open_approval(p_actor, 'P02', 'project', pr.id, pr.ref, pr.version, pr.id,
    'Activate pursuit — ' || pr.ref, p, v_gates);
  return jsonb_build_object('request_id', v_request);
end $$;

create or replace function app.project_apply_pursuit(r public.approval_requests, p_actor uuid)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare pr public.projects; p jsonb := r.payload;
begin
  pr := app.project_lock(r.subject_id);
  if pr.stage <> 'intake' then perform app.fail('stale_version', 'This project is no longer in intake.'); end if;
  update public.projects set bid_deadline = app.j_ts(p, 'bid_deadline'), effort_limit = app.j_text(p, 'effort_limit'),
         deliverables = coalesce(app.j_text(p, 'deliverables'), deliverables) where id = pr.id;
  update public.project_commercials
     set funding_needed = app.j_bool(p, 'funding_needed'),
         pursuit_allowance = app.j_num(p, 'pursuit_allowance'),
         currency = coalesce(upper(app.j_text(p, 'currency')), currency), updated_by = p_actor, updated_at = now()
   where project_id = pr.id;
  perform app.assign_project_owner(pr.id, app.j_uuid(p, 'pm_id'), p_actor, r.id);
  perform app.project_transition(pr, 'G02', 'pursuit', p_actor, null, jsonb_build_object('request_id', r.id));
  -- Linked technical, financial and submission work with separate owners (Vol 05 p.6).
  perform app.task_create_for_owner(pr.id, app.j_uuid(p, 'pm_id'), 'Technical proposal',
    'Design basis, scope, drawings, selected equipment, methodology, exclusions and visuals, reviewed for the technical decision.');
  perform app.task_create_for_owner(pr.id, app.j_uuid(p, 'pm_id'), 'Financial proposal',
    'Internal estimate and client price tied to the same scope revision as the technical offer.');
  perform app.task_create_for_owner(pr.id, app.j_uuid(p, 'pm_id'), 'Submission package',
    'Assemble the client package, verify recipient and deadline, obtain both E05 decisions and record dispatch.');
  return jsonb_build_object('project_id', pr.id, 'stage', 'pursuit');
end $$;

-- ---------------------------------------------------------------------------------------------
-- ACT.E05 Submit offer: TEC and FIN decide the same package, two distinct people. Then G03.
-- ---------------------------------------------------------------------------------------------
create or replace function app.op_project_request_offer_approval(p_actor uuid, p jsonb)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare pr public.projects; v_request uuid; v_rev uuid; v_ids jsonb := coalesce(p -> 'revision_ids', '[]'::jsonb);
begin
  perform app.require_fields(p, 'project_id', 'revision_ids');
  pr := app.project_lock(app.j_uuid(p, 'project_id'), (p ->> 'expected_version')::int);
  if not (app.person_manages_project(p_actor, pr.id) or app.person_has_role(p_actor, 'DOC', pr.id)) then
    perform app.fail('forbidden', 'Only the project owner or document controller can submit the offer for approval.');
  end if;
  if pr.stage <> 'pursuit' then perform app.fail('invalid_transition', 'An offer is approved while the project is in pursuit.'); end if;
  perform app.require_not_paused(pr);
  for v_rev in select (x #>> '{}')::uuid from jsonb_array_elements(v_ids) x loop
    if not exists (select 1 from public.document_revisions v join public.documents d on d.id = v.document_id
                    where v.id = v_rev and d.project_id = pr.id and app.revision_is_evidence(v.id)) then
      perform app.fail('missing_evidence', 'Every part of the offer must be a frozen revision filed in this project.');
    end if;
  end loop;
  v_request := app.open_approval(p_actor, 'E05', 'project', pr.id, pr.ref, pr.submission_no + 1, pr.id,
    'Approve offer package — ' || pr.ref,
    jsonb_build_object('revision_ids', v_ids, 'submission_no', pr.submission_no + 1, 'note', app.j_text(p, 'note')),
    jsonb_build_array(
      jsonb_build_object('requirement', 'TEC', 'seq', 1, 'label', 'E05 Technical part'),
      jsonb_build_object('requirement', 'FIN', 'seq', 1, 'label', 'E05 Commercial part')));
  return jsonb_build_object('request_id', v_request);
end $$;

create or replace function app.project_apply_offer(r public.approval_requests, p_actor uuid)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare pr public.projects;
begin
  pr := app.project_lock(r.subject_id);
  perform app.log_event(p_actor, 'E05', 'project', pr.id, pr.ref, pr.id, null, null, r.subject_revision, null,
    jsonb_build_object('request_id', r.id, 'revision_ids', r.payload -> 'revision_ids'));
  perform app.notify(pr.pm_id, 'action', 'The offer package was approved', 'Dispatch it and record the submission.',
    'project', pr.id, pr.ref, 'submit', 'project-offer:' || r.id::text);
  return jsonb_build_object('project_id', pr.id);
end $$;

-- G03 Submit: approved package, verified dispatch. Every earlier submission is kept.
create or replace function app.op_project_record_submission(p_actor uuid, p jsonb)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare pr public.projects;
begin
  perform app.require_fields(p, 'project_id');
  pr := app.project_lock(app.j_uuid(p, 'project_id'), (p ->> 'expected_version')::int);
  if not (app.person_manages_project(p_actor, pr.id) or app.person_has_role(p_actor, 'DOC', pr.id)) then
    perform app.fail('forbidden', 'Only the project owner or document controller can record the submission.');
  end if;
  if pr.stage <> 'pursuit' then perform app.fail('invalid_transition', 'A submission is recorded from pursuit.'); end if;
  perform app.require_not_paused(pr);
  if not exists (select 1 from public.approval_requests
                  where subject_type = 'project' and subject_id = pr.id and action_code = 'E05'
                    and state = 'approved' and subject_revision = pr.submission_no + 1) then
    perform app.fail('policy_hold', 'The offer package needs both the technical and the financial decision (E05) before submission.');
  end if;
  perform app.enforce_gate_evidence(pr.id, 'G03');
  update public.projects set submission_no = submission_no + 1 where id = pr.id;
  perform app.project_transition(pr, 'G03', 'submitted', p_actor, app.j_text(p, 'note'),
    jsonb_build_object('submission_no', pr.submission_no + 1));
  perform app.close_inbox('project', pr.id, 'submit');
  return jsonb_build_object('project_id', pr.id, 'stage', 'submitted', 'submission_no', pr.submission_no + 1);
end $$;

-- G04 Revise (Submitted -> Pursuit) and G05 Award (Submitted -> Awarded). Execution stays locked.
create or replace function app.op_project_revise_bid(p_actor uuid, p jsonb)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare pr public.projects;
begin
  perform app.require_fields(p, 'project_id', 'reason');
  pr := app.project_lock(app.j_uuid(p, 'project_id'), (p ->> 'expected_version')::int);
  if not app.person_manages_project(p_actor, pr.id) then perform app.fail('forbidden', 'Only the project owner can reopen the bid.'); end if;
  if pr.stage <> 'submitted' then perform app.fail('invalid_transition', 'Only a submitted bid can be revised.'); end if;
  perform app.project_transition(pr, 'G04', 'pursuit', p_actor, p ->> 'reason');
  return jsonb_build_object('project_id', pr.id, 'stage', 'pursuit');
end $$;

create or replace function app.op_project_record_award(p_actor uuid, p jsonb)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare pr public.projects;
begin
  perform app.require_fields(p, 'project_id', 'award_evidence');
  pr := app.project_lock(app.j_uuid(p, 'project_id'), (p ->> 'expected_version')::int);
  if not app.person_manages_project(p_actor, pr.id) then perform app.fail('forbidden', 'Only the project owner can record an award.'); end if;
  if pr.stage <> 'submitted' then perform app.fail('invalid_transition', 'An award is recorded on a submitted bid.'); end if;
  -- An award letter alone leaves execution locked. Activation still needs the signed agreement.
  perform app.project_transition(pr, 'G05', 'awarded', p_actor, p ->> 'award_evidence');
  return jsonb_build_object('project_id', pr.id, 'stage', 'awarded');
end $$;

-- ---------------------------------------------------------------------------------------------
-- Agreement upload and verification (Vol 05 p.7). One screen for both client routes.
-- ---------------------------------------------------------------------------------------------
create or replace function app.op_project_attach_agreement(p_actor uuid, p jsonb)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare
  pr public.projects;
  d public.documents;
  v_rev uuid;
  v_agreement uuid := gen_random_uuid();
  v_person uuid;
begin
  perform app.require_fields(p, 'project_id', 'document_id', 'agreement_ref', 'counterparty');
  pr := app.project_lock(app.j_uuid(p, 'project_id'), (p ->> 'expected_version')::int);
  if not (pr.creator_id is not distinct from p_actor or app.person_manages_project(p_actor, pr.id)
          or app.person_has_role(p_actor, 'DOC', pr.id) or app.person_has_role(p_actor, 'MGT')) then
    perform app.fail('forbidden', 'You cannot attach an agreement to this project.');
  end if;
  if pr.entry_route = 'internal' then
    perform app.fail('invalid_transition', 'An internal initiative uses a charter. No client agreement is fabricated.');
  end if;
  if pr.stage not in ('intake', 'pursuit', 'submitted', 'awarded') then
    perform app.fail('invalid_transition', 'The agreement is attached before activation.');
  end if;
  select * into d from public.documents where id = app.j_uuid(p, 'document_id');
  -- The agreement must be filed in this same project (test TA02).
  if not found or d.project_id is distinct from pr.id or d.filing_class_code <> 'FILE.A03' then
    perform app.fail('invalid_input', 'File the signed agreement in this project under FILE.A03 first.');
  end if;
  v_rev := coalesce(app.j_uuid(p, 'revision_id'), d.current_revision_id);
  if v_rev is null or not app.revision_is_evidence(v_rev)
     or not exists (select 1 from public.document_revisions where id = v_rev and document_id = d.id) then
    perform app.fail('missing_evidence', 'The agreement file is missing or unreadable. Upload the signed copy.');
  end if;

  update public.project_agreements set state = 'superseded' where project_id = pr.id and state <> 'superseded';
  insert into public.project_agreements (id, project_id, document_id, revision_id, agreement_ref, agreement_date,
    counterparty, effective_date, created_by)
  values (v_agreement, pr.id, d.id, v_rev, btrim(p ->> 'agreement_ref'), app.j_date(p, 'agreement_date'),
    btrim(p ->> 'counterparty'), app.j_date(p, 'effective_date'), p_actor);
  insert into public.agreement_checks (agreement_id, check_code, requirement) values
    (v_agreement, 'identity', 'PM'), (v_agreement, 'technical', 'TEC'),
    (v_agreement, 'commercial', 'FIN'), (v_agreement, 'time_duties', 'PM');
  update public.projects
     set external_contract_ref = coalesce(external_contract_ref, btrim(p ->> 'agreement_ref')),
         contract_normalized = coalesce(contract_normalized, app.normalize(p ->> 'agreement_ref')),
         version = version + 1
   where id = pr.id;
  update public.project_commercials
     set contract_value = coalesce(app.j_num(p, 'contract_value'), contract_value),
         currency = coalesce(upper(app.j_text(p, 'currency')), currency), updated_by = p_actor, updated_at = now()
   where project_id = pr.id;
  perform app.close_approvals('project', pr.id, 'P03', 'invalidated', 'Agreement revision changed');

  perform app.log_event(p_actor, 'AGREEMENT.ATTACH', 'project', pr.id, pr.ref, pr.id, null, null, null, null,
    jsonb_build_object('agreement_id', v_agreement, 'document_id', d.id, 'revision_id', v_rev));
  -- route the verification steps to the people who own them
  select x.holder_id into v_person from app.resolve_authority('TEC', pr.id, null, now()) x;
  perform app.notify(v_person, 'action', 'An agreement needs technical verification', pr.ref,
    'project', pr.id, pr.ref, 'agreement:technical', 'agreement:' || v_agreement::text || ':technical');
  select x.holder_id into v_person from app.resolve_authority('FIN', pr.id, null, now()) x;
  perform app.notify(v_person, 'action', 'An agreement needs commercial verification', pr.ref,
    'project', pr.id, pr.ref, 'agreement:commercial', 'agreement:' || v_agreement::text || ':commercial');
  if pr.pm_id is not null then
    perform app.notify(pr.pm_id, 'action', 'An agreement needs identity and time verification', pr.ref,
      'project', pr.id, pr.ref, 'agreement:pm', 'agreement:' || v_agreement::text || ':pm');
  end if;
  return jsonb_build_object('agreement_id', v_agreement);
end $$;

create or replace function app.person_can_verify_check(p_person uuid, p_project uuid, p_requirement text)
returns boolean language plpgsql stable security definer set search_path = '' as $$
declare v_pm uuid;
begin
  if p_requirement in ('TEC', 'FIN') then
    return coalesce((select x.status = 'ok' and x.holder_id = p_person
                       from app.resolve_authority(p_requirement, p_project, null, now()) x), false);
  end if;
  select pm_id into v_pm from public.projects where id = p_project;
  if v_pm is not null then
    return v_pm = p_person or app.person_manages_project(p_person, p_project);
  end if;
  -- before a project owner is named, management or its document controller verifies identity
  return app.person_has_role(p_person, 'MGT') or app.person_has_role(p_person, 'DOC', p_project);
end $$;

create or replace function app.op_project_verify_agreement(p_actor uuid, p jsonb)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare
  c public.agreement_checks;
  a public.project_agreements;
  pr public.projects;
  v_result text := p ->> 'result';
begin
  perform app.require_fields(p, 'check_id', 'result');
  if v_result not in ('ok', 'deviation') then perform app.fail('invalid_input', 'Record verified or deviation.'); end if;
  select * into c from public.agreement_checks where id = app.j_uuid(p, 'check_id') for update;
  if not found then perform app.fail('not_found', 'This item is unavailable.'); end if;
  select * into a from public.project_agreements where id = c.agreement_id for update;
  pr := app.project_lock(a.project_id);
  if a.state = 'superseded' then
    perform app.fail('stale_version', 'This agreement revision was replaced. Verify the current one.');
  end if;
  if not app.person_can_verify_check(p_actor, pr.id, c.requirement) then
    perform app.fail('forbidden', 'This verification step belongs to another person.');
  end if;
  if v_result = 'deviation' and coalesce(btrim(p ->> 'notes'), '') = '' then
    perform app.fail('missing_fields', 'Describe the deviation and how it should be resolved.');
  end if;
  update public.agreement_checks
     set result = v_result, notes = app.j_text(p, 'notes'), verified_by = p_actor, verified_at = now()
   where id = c.id;
  if not exists (select 1 from public.agreement_checks where agreement_id = a.id and result <> 'ok') then
    update public.project_agreements set state = 'verified', verified_at = now() where id = a.id;
  else
    update public.project_agreements set state = 'uploaded', verified_at = null where id = a.id;
  end if;
  update public.projects set version = version + 1 where id = pr.id;
  if c.requirement <> 'PM' or not exists (select 1 from public.agreement_checks x
                                          where x.agreement_id = a.id and x.requirement = 'PM' and x.result <> 'ok') then
    perform app.close_inbox('project', pr.id,
      case c.requirement when 'TEC' then 'agreement:technical' when 'FIN' then 'agreement:commercial' else 'agreement:pm' end);
  end if;
  perform app.log_event(p_actor, 'AGREEMENT.VERIFY', 'project', pr.id, pr.ref, pr.id, null, null, null, p ->> 'notes',
    jsonb_build_object('agreement_id', a.id, 'check', c.check_code, 'result', v_result), c.requirement);
  return jsonb_build_object('check_id', c.id, 'result', v_result,
    'agreement_verified', not exists (select 1 from public.agreement_checks where agreement_id = a.id and result <> 'ok'));
end $$;

-- ---------------------------------------------------------------------------------------------
-- ACT.P03 Start external job (G06 convert, G07 direct). Same check for both routes.
-- ---------------------------------------------------------------------------------------------
create or replace function app.op_project_request_activation(p_actor uuid, p jsonb)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare pr public.projects; a public.project_agreements; v_request uuid;
begin
  perform app.require_fields(p, 'project_id', 'pm_id');
  pr := app.project_lock(app.j_uuid(p, 'project_id'), (p ->> 'expected_version')::int);
  if not (pr.creator_id is not distinct from p_actor or app.person_manages_project(p_actor, pr.id) or app.person_has_role(p_actor, 'MGT')) then
    perform app.fail('forbidden', 'Only the initiator, the project owner or management can request activation.');
  end if;
  if pr.entry_route = 'internal' then
    perform app.fail('invalid_transition', 'An internal initiative is started with a charter (P04).');
  end if;
  if not ((pr.entry_route = 'potential' and pr.stage in ('pursuit', 'submitted', 'awarded'))
       or (pr.entry_route = 'direct' and pr.stage = 'intake')) then
    perform app.fail('invalid_transition', 'This project cannot be activated from its current stage.');
  end if;
  perform app.require_duplicates_resolved(pr);
  -- A signed agreement is mandatory for both external routes (B12, D07). An award letter is not enough.
  select * into a from public.project_agreements where project_id = pr.id and state <> 'superseded';
  if not found then
    perform app.fail('missing_evidence', 'Upload the signed agreement before requesting activation.');
  end if;
  if not app.revision_is_evidence(a.revision_id) then
    perform app.fail('missing_evidence', 'The agreement file is missing or unreadable.');
  end if;
  if app.policy_bool('projects.activation_requires_verification', true) and a.state <> 'verified' then
    perform app.fail('policy_hold', 'The agreement is not fully verified. Identity, technical scope, commercial terms and time must be confirmed first.');
  end if;
  v_request := app.open_approval(p_actor, 'P03', 'project', pr.id, pr.ref, pr.version, pr.id,
    'Start external job — ' || pr.ref,
    p || jsonb_build_object('agreement_id', a.id, 'from_stage', pr.stage),
    jsonb_build_array(jsonb_build_object('requirement', 'MGT', 'seq', 1, 'label', 'P03 Management activation')));
  return jsonb_build_object('request_id', v_request);
end $$;

create or replace function app.project_apply_activation(r public.approval_requests, p_actor uuid)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare
  pr public.projects; a public.project_agreements; p jsonb := r.payload;
  v_gate text; v_pm uuid := app.j_uuid(r.payload, 'pm_id'); v_title text;
begin
  pr := app.project_lock(r.subject_id);
  -- recheck everything in the same operation that records the decision
  if pr.stage <> p ->> 'from_stage' then
    perform app.fail('stale_version', 'The project stage changed after activation was requested.');
  end if;
  select * into a from public.project_agreements where id = app.j_uuid(p, 'agreement_id');
  if a.state = 'superseded' or not app.revision_is_evidence(a.revision_id)
     or (app.policy_bool('projects.activation_requires_verification', true) and a.state <> 'verified') then
    perform app.fail('missing_evidence', 'The verified agreement is no longer current. Activation stays pending.');
  end if;
  v_gate := case when pr.entry_route = 'direct' then 'G07' else 'G06' end;
  update public.projects set activated_at = now() where id = pr.id;
  perform app.assign_project_owner(pr.id, v_pm, p_actor, r.id);
  perform app.project_transition(pr, v_gate, 'mobilizing', p_actor, null,
    jsonb_build_object('request_id', r.id, 'agreement_id', a.id, 'from_stage', pr.stage,
      'skipped_tender_steps', case when pr.stage in ('pursuit', 'submitted') then pr.stage end));
  -- initial obligation and mobilisation tasks, created once with the activation
  foreach v_title in array array['Budget baseline', 'Master schedule', 'Guarantees and securities',
                                 'Advance request', 'Permits and approvals', 'Site possession'] loop
    perform app.task_create_for_owner(pr.id, v_pm, v_title,
      'Mobilisation: prepare and file the ' || lower(v_title) || ' required to start the job.');
  end loop;
  perform app.notify(pr.creator_id, 'info', 'A project you initiated was activated', pr.ref, 'project', pr.id, pr.ref,
    'activation', 'project-activated:' || pr.id::text);
  return jsonb_build_object('project_id', pr.id, 'stage', 'mobilizing', 'gate', v_gate);
end $$;

-- ---------------------------------------------------------------------------------------------
-- ACT.P04 Internal project (G08): approved charter and sponsor. FIN decides if funded.
-- ---------------------------------------------------------------------------------------------
create or replace function app.op_project_request_internal_start(p_actor uuid, p jsonb)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare pr public.projects; v_funding boolean := app.j_bool(p, 'funding_needed'); v_gates jsonb; v_request uuid;
begin
  perform app.require_fields(p, 'project_id', 'pm_id', 'outcome', 'resources', 'milestone_due');
  pr := app.project_lock(app.j_uuid(p, 'project_id'), (p ->> 'expected_version')::int);
  if not app.person_can_read_project(p_actor, pr.id) then perform app.fail('not_found', 'This item is unavailable.'); end if;
  if pr.entry_route <> 'internal' or pr.stage <> 'intake' then
    perform app.fail('invalid_transition', 'A charter is approved for an internal initiative in intake.');
  end if;
  perform app.require_duplicates_resolved(pr);
  perform app.enforce_gate_evidence(pr.id, 'G08');
  if v_funding and (app.j_num(p, 'budget_amount') is null or app.j_text(p, 'currency') is null) then
    perform app.fail('missing_fields', 'A funded initiative needs the requested amount and currency.');
  end if;
  v_gates := jsonb_build_array(jsonb_build_object('requirement', 'MGT', 'seq', 1, 'label', 'P04 Charter approval'));
  if v_funding then
    v_gates := v_gates || jsonb_build_array(jsonb_build_object('requirement', 'FIN', 'seq', 1, 'label', 'Funding approval'));
  end if;
  v_request := app.open_approval(p_actor, 'P04', 'project', pr.id, pr.ref, pr.version, pr.id,
    'Approve internal charter — ' || pr.ref, p, v_gates);
  return jsonb_build_object('request_id', v_request);
end $$;

create or replace function app.project_apply_internal(r public.approval_requests, p_actor uuid)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare pr public.projects; p jsonb := r.payload;
begin
  pr := app.project_lock(r.subject_id);
  if pr.stage <> 'intake' then perform app.fail('stale_version', 'This initiative is no longer in intake.'); end if;
  update public.projects set activated_at = now(), intended_result = coalesce(app.j_text(p, 'outcome'), intended_result),
         next_required_date = app.j_ts(p, 'milestone_due') where id = pr.id;
  update public.project_commercials
     set funding_needed = app.j_bool(p, 'funding_needed'), contract_value = app.j_num(p, 'budget_amount'),
         currency = coalesce(upper(app.j_text(p, 'currency')), currency), updated_by = p_actor, updated_at = now()
   where project_id = pr.id;
  perform app.assign_project_owner(pr.id, app.j_uuid(p, 'pm_id'), p_actor, r.id);
  perform app.project_transition(pr, 'G08', 'mobilizing', p_actor, null, jsonb_build_object('request_id', r.id));
  return jsonb_build_object('project_id', pr.id, 'stage', 'mobilizing', 'gate', 'G08');
end $$;

-- ---------------------------------------------------------------------------------------------
-- ACT.P11 Close pursuit (G09). The last submission, expenses and reason are kept, never deleted.
-- ---------------------------------------------------------------------------------------------
create or replace function app.op_project_request_stop(p_actor uuid, p jsonb)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare pr public.projects; v_request uuid;
begin
  perform app.require_fields(p, 'project_id', 'outcome', 'reason');
  pr := app.project_lock(app.j_uuid(p, 'project_id'), (p ->> 'expected_version')::int);
  if not (app.person_manages_project(p_actor, pr.id) or app.person_has_role(p_actor, 'MGT')
          or (pr.pm_id is null and pr.creator_id is not distinct from p_actor)) then
    perform app.fail('forbidden', 'Only the project owner or management can propose closing this pursuit.');
  end if;
  if pr.stage not in ('intake', 'pursuit', 'submitted', 'awarded') then
    perform app.fail('invalid_transition', 'Only a pending or potential project can be closed as unsuccessful.');
  end if;
  if p ->> 'outcome' not in ('lost', 'declined', 'withdrawn', 'cancelled') then
    perform app.fail('invalid_input', 'Choose lost, declined, withdrawn or cancelled.');
  end if;
  -- B03: reconciled pursuit expenses or a confirmed zero spend
  if app.j_num(p, 'pursuit_cost') is null and not app.j_bool(p, 'zero_spend_confirmed') then
    perform app.fail('missing_fields', 'Record the total pursuit cost, or confirm that nothing was spent.');
  end if;
  v_request := app.open_approval(p_actor, 'P11', 'project', pr.id, pr.ref, pr.version, pr.id,
    'Close pursuit — ' || pr.ref, p || jsonb_build_object('from_stage', pr.stage),
    jsonb_build_array(jsonb_build_object('requirement', 'MGT', 'seq', 1, 'label', 'P11 Management decision')));
  return jsonb_build_object('request_id', v_request);
end $$;

create or replace function app.project_apply_stop(r public.approval_requests, p_actor uuid)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare pr public.projects; p jsonb := r.payload;
begin
  pr := app.project_lock(r.subject_id);
  if pr.stage not in ('intake', 'pursuit', 'submitted', 'awarded') then
    perform app.fail('stale_version', 'This project already moved past the pursuit stages.');
  end if;
  update public.projects set outcome = p ->> 'outcome', outcome_reason = btrim(p ->> 'reason'), closed_at = now()
   where id = pr.id;
  update public.project_commercials
     set pursuit_spend = case when app.j_bool(p, 'zero_spend_confirmed') then 0 else app.j_num(p, 'pursuit_cost') end,
         pursuit_spend_confirmed = true, currency = coalesce(upper(app.j_text(p, 'currency')), currency),
         updated_by = p_actor, updated_at = now()
   where project_id = pr.id;
  perform app.project_transition(pr, 'G09', 'unsuccessful', p_actor, p ->> 'reason',
    jsonb_build_object('request_id', r.id, 'outcome', p ->> 'outcome', 'last_submission_no', pr.submission_no));
  -- close only what the decision made obsolete. Records, expenses and submissions remain.
  perform app.close_approvals('project', pr.id, null, 'cancelled', 'Pursuit closed');
  perform app.close_inbox('project', pr.id);
  return jsonb_build_object('project_id', pr.id, 'stage', 'unsuccessful');
end $$;

-- ---------------------------------------------------------------------------------------------
-- Work packages and G10 Start
-- ---------------------------------------------------------------------------------------------
create or replace function app.op_package_save(p_actor uuid, p jsonb)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare pr public.projects; w public.work_packages; v_id uuid := app.j_uuid(p, 'package_id');
begin
  perform app.require_fields(p, 'project_id', 'code', 'name');
  pr := app.project_lock(app.j_uuid(p, 'project_id'));
  if not app.person_manages_project(p_actor, pr.id) then
    perform app.fail('forbidden', 'Only the project owner can define work packages.');
  end if;
  -- The plan is open while mobilising. After start, a baseline change follows P10.
  if pr.stage <> 'mobilizing' then
    perform app.fail('policy_hold', 'The baseline is approved. Use a baseline change request (P10) to change packages.');
  end if;
  if coalesce(p ->> 'measurement', 'quantity') = 'quantity'
     and (app.j_num(p, 'baseline_quantity') is null or app.j_num(p, 'baseline_quantity') <= 0 or app.j_text(p, 'unit') is null) then
    perform app.fail('missing_fields', 'A measured package needs a unit and an approved baseline quantity greater than zero.');
  end if;
  if v_id is null then
    insert into public.work_packages (project_id, code, name, division_id, owner_id, reviewer_id, location, deliverable,
      acceptance_checklist, measurement, unit, baseline_quantity, weight, planned_start, planned_finish, created_by)
    values (pr.id, btrim(p ->> 'code'), btrim(p ->> 'name'), app.j_uuid(p, 'division_id'), app.j_uuid(p, 'owner_id'),
      app.j_uuid(p, 'reviewer_id'), app.j_text(p, 'location'), app.j_text(p, 'deliverable'),
      app.j_text(p, 'acceptance_checklist'), coalesce(p ->> 'measurement', 'quantity'), app.j_text(p, 'unit'),
      app.j_num(p, 'baseline_quantity'), coalesce(app.j_num(p, 'weight'), 0), app.j_date(p, 'planned_start'),
      app.j_date(p, 'planned_finish'), p_actor)
    returning id into v_id;
  else
    select * into w from public.work_packages where id = v_id and project_id = pr.id for update;
    if not found then perform app.fail('not_found', 'This item is unavailable.'); end if;
    update public.work_packages set
      code = btrim(p ->> 'code'), name = btrim(p ->> 'name'), division_id = app.j_uuid(p, 'division_id'),
      owner_id = app.j_uuid(p, 'owner_id'), reviewer_id = app.j_uuid(p, 'reviewer_id'),
      location = app.j_text(p, 'location'), deliverable = app.j_text(p, 'deliverable'),
      acceptance_checklist = app.j_text(p, 'acceptance_checklist'),
      measurement = coalesce(p ->> 'measurement', 'quantity'), unit = app.j_text(p, 'unit'),
      baseline_quantity = app.j_num(p, 'baseline_quantity'), weight = coalesce(app.j_num(p, 'weight'), 0),
      planned_start = app.j_date(p, 'planned_start'), planned_finish = app.j_date(p, 'planned_finish')
    where id = v_id;
  end if;
  update public.projects set version = version + 1 where id = pr.id;
  perform app.log_event(p_actor, 'PACKAGE.SAVE', 'project', pr.id, pr.ref, pr.id, null, null, null, null,
    jsonb_build_object('package_id', v_id, 'code', p ->> 'code', 'weight', app.j_num(p, 'weight')));
  return jsonb_build_object('package_id', v_id);
end $$;

-- Release work by package. A released design package does not authorise installation.
create or replace function app.op_package_release(p_actor uuid, p jsonb)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare pr public.projects; w public.work_packages;
begin
  perform app.require_fields(p, 'package_id');
  select * into w from public.work_packages where id = app.j_uuid(p, 'package_id') for update;
  if not found then perform app.fail('not_found', 'This item is unavailable.'); end if;
  pr := app.project_lock(w.project_id);
  if not app.person_manages_project(p_actor, pr.id) then
    perform app.fail('forbidden', 'Only the project owner can release a work package.');
  end if;
  if pr.stage not in ('mobilizing', 'executing') then
    perform app.fail('invalid_transition', 'Packages are released while mobilising or executing.');
  end if;
  perform app.require_not_paused(pr);
  if w.state <> 'planned' then perform app.fail('invalid_transition', 'This package is already released.'); end if;
  if w.owner_id is null or w.reviewer_id is null then
    perform app.fail('missing_fields', 'A package needs one accountable owner and a defined reviewer before release.');
  end if;
  if w.owner_id = w.reviewer_id then
    perform app.fail('authority_conflict', 'The package owner cannot be its own reviewer.');
  end if;
  update public.work_packages set state = 'released', released_at = now(), released_by = p_actor where id = w.id;
  update public.projects set version = version + 1 where id = pr.id;
  perform app.log_event(p_actor, 'PACKAGE.RELEASE', 'project', pr.id, pr.ref, pr.id, 'planned', 'released', null,
    app.j_text(p, 'readiness_note'), jsonb_build_object('package_id', w.id, 'code', w.code));
  perform app.notify(w.owner_id, 'info', 'A work package was released to you', pr.ref || ' ' || w.code,
    'project', pr.id, pr.ref, 'package', 'package-released:' || w.id::text);
  return jsonb_build_object('package_id', w.id, 'state', 'released');
end $$;

create or replace function app.snapshot_baseline(p_project uuid, p_actor uuid, p_reason text, p_request uuid)
returns int language plpgsql security definer set search_path = '' as $$
declare v_rev int;
begin
  select coalesce(max(revision), 0) + 1 into v_rev from public.project_baselines where project_id = p_project;
  insert into public.project_baselines (project_id, revision, snapshot, reason, approval_request_id, created_by)
  select p_project, v_rev, coalesce(jsonb_agg(to_jsonb(w) order by w.code), '[]'::jsonb), p_reason, p_request, p_actor
    from public.work_packages w where w.project_id = p_project and w.state <> 'cancelled';
  update public.work_packages set baseline_revision = v_rev where project_id = p_project;
  return v_rev;
end $$;

create or replace function app.op_project_start(p_actor uuid, p jsonb)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare pr public.projects; v_weight numeric; v_rev int;
begin
  perform app.require_fields(p, 'project_id');
  pr := app.project_lock(app.j_uuid(p, 'project_id'), (p ->> 'expected_version')::int);
  if not app.person_manages_project(p_actor, pr.id) then perform app.fail('forbidden', 'Only the project owner can start execution.'); end if;
  if pr.stage <> 'mobilizing' then perform app.fail('invalid_transition', 'Execution starts from mobilising.'); end if;
  perform app.require_not_paused(pr);
  select coalesce(sum(weight), 0) into v_weight from public.work_packages where project_id = pr.id and state <> 'cancelled';
  if v_weight <> 100 then
    perform app.fail('policy_hold', 'Package weights must total 100% before the plan is approved. Current total: ' || v_weight || '%.');
  end if;
  if not exists (select 1 from public.work_packages where project_id = pr.id and state = 'released') then
    perform app.fail('policy_hold', 'Release the first authorised package before starting execution.');
  end if;
  perform app.enforce_gate_evidence(pr.id, 'G10');
  v_rev := app.snapshot_baseline(pr.id, p_actor, 'Approved plan at start of execution', null);
  update public.projects set started_at = now() where id = pr.id;
  perform app.project_transition(pr, 'G10', 'executing', p_actor, app.j_text(p, 'note'),
    jsonb_build_object('baseline_revision', v_rev));
  return jsonb_build_object('project_id', pr.id, 'stage', 'executing', 'baseline_revision', v_rev);
end $$;

-- G11 Test and G12 Rework
create or replace function app.op_project_begin_testing(p_actor uuid, p jsonb)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare pr public.projects;
begin
  perform app.require_fields(p, 'project_id', 'test_scope');
  pr := app.project_lock(app.j_uuid(p, 'project_id'), (p ->> 'expected_version')::int);
  if not app.person_manages_project(p_actor, pr.id) then perform app.fail('forbidden', 'Only the project owner can open testing.'); end if;
  if pr.stage <> 'executing' then perform app.fail('invalid_transition', 'Testing starts from executing.'); end if;
  perform app.require_not_paused(pr);
  perform app.enforce_gate_evidence(pr.id, 'G11');
  perform app.project_transition(pr, 'G11', 'testing', p_actor, p ->> 'test_scope');
  return jsonb_build_object('project_id', pr.id, 'stage', 'testing');
end $$;

create or replace function app.op_project_rework(p_actor uuid, p jsonb)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare pr public.projects;
begin
  perform app.require_fields(p, 'project_id', 'reason');
  pr := app.project_lock(app.j_uuid(p, 'project_id'), (p ->> 'expected_version')::int);
  if not app.person_manages_project(p_actor, pr.id) then perform app.fail('forbidden', 'Only the project owner can return the job to execution.'); end if;
  if pr.stage <> 'testing' then perform app.fail('invalid_transition', 'Rework returns a project from testing to executing.'); end if;
  perform app.project_transition(pr, 'G12', 'executing', p_actor, p ->> 'reason');   -- earlier results stay in history
  return jsonb_build_object('project_id', pr.id, 'stage', 'executing');
end $$;

-- ---------------------------------------------------------------------------------------------
-- ACT.E12 Handover (G13): TEC verifies as-built files, testing, training, manuals, acceptance.
-- ---------------------------------------------------------------------------------------------
create or replace function app.op_project_request_handover(p_actor uuid, p jsonb)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare pr public.projects; v_request uuid; v_gates jsonb;
begin
  perform app.require_fields(p, 'project_id', 'client_evidence', 'open_items');
  pr := app.project_lock(app.j_uuid(p, 'project_id'), (p ->> 'expected_version')::int);
  if not app.person_manages_project(p_actor, pr.id) then perform app.fail('forbidden', 'Only the project owner can request handover.'); end if;
  if pr.stage <> 'testing' then perform app.fail('invalid_transition', 'Handover is requested from testing.'); end if;
  perform app.require_not_paused(pr);
  perform app.enforce_gate_evidence(pr.id, 'G13');
  -- internal work uses sponsor acceptance instead of a client certificate (Vol 05 p.14)
  v_gates := case when pr.entry_route = 'internal'
    then jsonb_build_array(jsonb_build_object('requirement', 'REV', 'seq', 1, 'designated', pr.sponsor_id, 'label', 'Sponsor acceptance'),
                           jsonb_build_object('requirement', 'TEC', 'seq', 1, 'label', 'E12 Technical handover'))
    else jsonb_build_array(jsonb_build_object('requirement', 'TEC', 'seq', 1, 'label', 'E12 Technical handover')) end;
  v_request := app.open_approval(p_actor, 'E12', 'project', pr.id, pr.ref, pr.version, pr.id,
    'Handover — ' || pr.ref, p, v_gates);
  return jsonb_build_object('request_id', v_request);
end $$;

create or replace function app.project_apply_handover(r public.approval_requests, p_actor uuid)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare pr public.projects;
begin
  pr := app.project_lock(r.subject_id);
  if pr.stage <> 'testing' then perform app.fail('stale_version', 'This project is no longer in testing.'); end if;
  update public.projects set handover_at = now(), residual_obligations = app.j_text(r.payload, 'open_items') where id = pr.id;
  -- physical completion is recorded here. Collections, retention and warranty stay open in Aftercare.
  perform app.project_transition(pr, 'G13', 'aftercare', p_actor, null,
    jsonb_build_object('request_id', r.id, 'open_items', r.payload ->> 'open_items'));
  return jsonb_build_object('project_id', pr.id, 'stage', 'aftercare');
end $$;

-- ---------------------------------------------------------------------------------------------
-- ACT.P12 Close contract (G14): TEC and FIN clear independently on the same closure revision.
-- One person cannot supply both decisions (test L18).
-- ---------------------------------------------------------------------------------------------
create or replace function app.op_project_request_close(p_actor uuid, p jsonb)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare pr public.projects; v_request uuid; v_gates jsonb; v_funded boolean;
begin
  perform app.require_fields(p, 'project_id', 'handover_ref', 'finance_reconciliation', 'unresolved_obligations');
  pr := app.project_lock(app.j_uuid(p, 'project_id'), (p ->> 'expected_version')::int);
  if not app.person_manages_project(p_actor, pr.id) then perform app.fail('forbidden', 'Only the project owner can request closure.'); end if;
  if pr.stage <> 'aftercare' then perform app.fail('invalid_transition', 'Closure is requested from aftercare.'); end if;
  -- a surviving duty needs a named owner before the account can close
  if lower(btrim(p ->> 'unresolved_obligations')) not in ('none', 'nil', 'no') and app.j_uuid(p, 'residual_owner_id') is null then
    perform app.fail('missing_fields', 'Name the owner of every surviving obligation, or record that none remain.');
  end if;
  if exists (select 1 from public.tasks t where t.project_id = pr.id
               and t.state in ('requested', 'assigned', 'ready', 'active', 'blocked', 'review', 'correction', 'approved')) then
    perform app.fail('policy_hold', 'Open work remains on this project. Close, cancel or transfer it to a named owner first.');
  end if;
  perform app.enforce_gate_evidence(pr.id, 'G14');
  if pr.entry_route = 'internal' then
    select funding_needed into v_funded from public.project_commercials where project_id = pr.id;
    v_gates := jsonb_build_array(jsonb_build_object('requirement', 'MGT', 'seq', 1, 'label', 'Management closure'));
    if coalesce(v_funded, false) then
      v_gates := v_gates || jsonb_build_array(jsonb_build_object('requirement', 'FIN', 'seq', 1, 'label', 'Reconciliation of funded resources'));
    end if;
  else
    v_gates := jsonb_build_array(
      jsonb_build_object('requirement', 'TEC', 'seq', 1, 'label', 'P12 Technical clearance'),
      jsonb_build_object('requirement', 'FIN', 'seq', 1, 'label', 'P12 Financial clearance'));
  end if;
  v_request := app.open_approval(p_actor, 'P12', 'project', pr.id, pr.ref, pr.version, pr.id,
    'Close contract — ' || pr.ref, p, v_gates);
  return jsonb_build_object('request_id', v_request);
end $$;

create or replace function app.project_apply_close(r public.approval_requests, p_actor uuid)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare pr public.projects; p jsonb := r.payload;
begin
  pr := app.project_lock(r.subject_id);
  if pr.stage <> 'aftercare' then perform app.fail('stale_version', 'This project is no longer in aftercare.'); end if;
  update public.projects
     set closed_at = now(), residual_obligations = btrim(p ->> 'unresolved_obligations'),
         residual_owner_id = app.j_uuid(p, 'residual_owner_id')
   where id = pr.id;
  perform app.project_transition(pr, 'G14', 'closed', p_actor, null,
    jsonb_build_object('request_id', r.id, 'handover_ref', p ->> 'handover_ref',
      'finance_reconciliation', p ->> 'finance_reconciliation'));
  return jsonb_build_object('project_id', pr.id, 'stage', 'closed');
end $$;

-- ---------------------------------------------------------------------------------------------
-- G15 Terminate and pause / resume. Management decides. Notices, custody and payment queues stay.
-- ---------------------------------------------------------------------------------------------
create or replace function app.op_project_request_terminate(p_actor uuid, p jsonb)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare pr public.projects; v_request uuid;
begin
  perform app.require_fields(p, 'project_id', 'basis', 'settlement_owner_id');
  pr := app.project_lock(app.j_uuid(p, 'project_id'), (p ->> 'expected_version')::int);
  if not (app.person_manages_project(p_actor, pr.id) or app.person_has_role(p_actor, 'MGT')) then
    perform app.fail('forbidden', 'Only the project owner or management can propose termination.');
  end if;
  if pr.stage not in ('mobilizing', 'executing', 'testing', 'aftercare') then
    perform app.fail('invalid_transition', 'Only an active job can be terminated.');
  end if;
  v_request := app.open_approval(p_actor, 'G15', 'project', pr.id, pr.ref, pr.version, pr.id,
    'Terminate contract — ' || pr.ref, p || jsonb_build_object('from_stage', pr.stage),
    jsonb_build_array(jsonb_build_object('requirement', 'MGT', 'seq', 1, 'label', 'G15 Management decision')));
  return jsonb_build_object('request_id', v_request);
end $$;

create or replace function app.project_apply_terminate(r public.approval_requests, p_actor uuid)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare pr public.projects; p jsonb := r.payload;
begin
  pr := app.project_lock(r.subject_id);
  if pr.stage not in ('mobilizing', 'executing', 'testing', 'aftercare') then
    perform app.fail('stale_version', 'This project is no longer active.');
  end if;
  update public.projects set closed_at = now(), residual_owner_id = app.j_uuid(p, 'settlement_owner_id'),
         residual_obligations = 'Termination settlement: final measurement, custody, claims and payments' where id = pr.id;
  perform app.project_transition(pr, 'G15', 'terminated', p_actor, p ->> 'basis',
    jsonb_build_object('request_id', r.id, 'from_stage', pr.stage));
  -- normal delivery freezes, but settlement work survives with a named owner
  perform app.task_create_for_owner(pr.id, app.j_uuid(p, 'settlement_owner_id'), 'Termination settlement',
    'Final measurement, stock and custody, demobilisation, claims, notices and open payments after termination.');
  return jsonb_build_object('project_id', pr.id, 'stage', 'terminated');
end $$;

create or replace function app.op_project_request_pause(p_actor uuid, p jsonb)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare pr public.projects; v_request uuid; v_resume boolean := app.j_bool(p, 'resume');
begin
  perform app.require_fields(p, 'project_id', 'reason');
  pr := app.project_lock(app.j_uuid(p, 'project_id'), (p ->> 'expected_version')::int);
  if not (app.person_manages_project(p_actor, pr.id) or app.person_has_role(p_actor, 'MGT')) then
    perform app.fail('forbidden', 'Only the project owner or management can propose a pause or resume.');
  end if;
  if pr.stage in ('draft', 'closed', 'unsuccessful', 'terminated') then
    perform app.fail('invalid_transition', 'This project is not active.');
  end if;
  if v_resume <> pr.is_paused then
    perform app.fail('invalid_transition', case when v_resume then 'This project is not paused.' else 'This project is already paused.' end);
  end if;
  v_request := app.open_approval(p_actor, 'PAUSE', 'project', pr.id, pr.ref, pr.version, pr.id,
    case when v_resume then 'Resume project — ' else 'Pause project — ' end || pr.ref, p,
    jsonb_build_array(jsonb_build_object('requirement', 'MGT', 'seq', 1, 'label', 'Management confirmation')));
  return jsonb_build_object('request_id', v_request);
end $$;

-- Pause keeps the stage and does not restart any clock (Vol 05 p.3 note).
create or replace function app.project_apply_pause(r public.approval_requests, p_actor uuid)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare pr public.projects; v_resume boolean := app.j_bool(r.payload, 'resume');
begin
  pr := app.project_lock(r.subject_id);
  update public.projects
     set is_paused = not v_resume, pause_reason = case when v_resume then null else btrim(r.payload ->> 'reason') end,
         paused_at = case when v_resume then null else now() end,
         pause_review_date = case when v_resume then null else app.j_date(r.payload, 'review_date') end,
         version = version + 1
   where id = pr.id;
  perform app.log_event(p_actor, case when v_resume then 'RESUME' else 'PAUSE' end, 'project', pr.id, pr.ref, pr.id,
    pr.stage, pr.stage, null, r.payload ->> 'reason', jsonb_build_object('request_id', r.id));
  return jsonb_build_object('project_id', pr.id, 'is_paused', not v_resume);
end $$;

-- ---------------------------------------------------------------------------------------------
-- ACT.P10 Change baseline: MGT decides, TEC for technical scope, FIN for cost. Prior plan kept.
-- payload.packages: [{package_id?, code, name, weight, baseline_quantity, unit, measurement, planned_start, planned_finish, cancel?}]
-- ---------------------------------------------------------------------------------------------
create or replace function app.op_project_request_baseline_change(p_actor uuid, p jsonb)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare pr public.projects; v_gates jsonb; v_request uuid; v_total numeric;
begin
  perform app.require_fields(p, 'project_id', 'change_reason', 'schedule_effect', 'cost_effect', 'packages');
  pr := app.project_lock(app.j_uuid(p, 'project_id'), (p ->> 'expected_version')::int);
  if not app.person_manages_project(p_actor, pr.id) then perform app.fail('forbidden', 'Only the project owner can propose a baseline change.'); end if;
  if pr.stage not in ('executing', 'testing') then
    perform app.fail('invalid_transition', 'A baseline change applies to a job in execution or testing.');
  end if;
  select coalesce(sum((x ->> 'weight')::numeric), 0) into v_total
    from jsonb_array_elements(p -> 'packages') x where not coalesce((x ->> 'cancel')::boolean, false);
  if v_total <> 100 then
    perform app.fail('invalid_input', 'The proposed package weights must total 100%. They total ' || v_total || '%.');
  end if;
  v_gates := jsonb_build_array(jsonb_build_object('requirement', 'MGT', 'seq', 1, 'label', 'P10 Management decision'));
  if app.j_bool(p, 'technical_change') then
    v_gates := v_gates || jsonb_build_array(jsonb_build_object('requirement', 'TEC', 'seq', 1, 'label', 'Technical scope change'));
  end if;
  if app.j_bool(p, 'cost_change') then
    v_gates := v_gates || jsonb_build_array(jsonb_build_object('requirement', 'FIN', 'seq', 1, 'label', 'Cost change'));
  end if;
  v_request := app.open_approval(p_actor, 'P10', 'project', pr.id, pr.ref, pr.version, pr.id,
    'Change baseline — ' || pr.ref, p, v_gates);
  return jsonb_build_object('request_id', v_request);
end $$;

create or replace function app.project_apply_baseline(r public.approval_requests, p_actor uuid)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare pr public.projects; x jsonb; v_id uuid; v_rev int;
begin
  pr := app.project_lock(r.subject_id);
  for x in select value from jsonb_array_elements(r.payload -> 'packages') loop
    v_id := nullif(x ->> 'package_id', '')::uuid;
    if v_id is null then
      insert into public.work_packages (project_id, code, name, measurement, unit, baseline_quantity, weight,
        planned_start, planned_finish, created_by)
      values (pr.id, btrim(x ->> 'code'), btrim(x ->> 'name'), coalesce(x ->> 'measurement', 'quantity'), x ->> 'unit',
        (x ->> 'baseline_quantity')::numeric, (x ->> 'weight')::numeric, nullif(x ->> 'planned_start', '')::date,
        nullif(x ->> 'planned_finish', '')::date, p_actor);
    elsif coalesce((x ->> 'cancel')::boolean, false) then
      update public.work_packages set state = 'cancelled', weight = 0 where id = v_id and project_id = pr.id;
    else
      update public.work_packages
         set weight = (x ->> 'weight')::numeric,
             baseline_quantity = coalesce((x ->> 'baseline_quantity')::numeric, baseline_quantity),
             unit = coalesce(x ->> 'unit', unit),
             planned_start = coalesce(nullif(x ->> 'planned_start', '')::date, planned_start),
             planned_finish = coalesce(nullif(x ->> 'planned_finish', '')::date, planned_finish)
       where id = v_id and project_id = pr.id;
    end if;
  end loop;
  v_rev := app.snapshot_baseline(pr.id, p_actor, r.payload ->> 'change_reason', r.id);
  update public.projects set version = version + 1 where id = pr.id;
  perform app.log_event(p_actor, 'P10', 'project', pr.id, pr.ref, pr.id, null, null, v_rev, r.payload ->> 'change_reason',
    jsonb_build_object('request_id', r.id, 'baseline_revision', v_rev, 'schedule_effect', r.payload ->> 'schedule_effect'));
  return jsonb_build_object('project_id', pr.id, 'baseline_revision', v_rev);
end $$;

-- A refused or returned project request changes nothing. The decision stays in history.
create or replace function app.project_apply_rejection(r public.approval_requests, p_actor uuid, p_outcome text, p_reason text)
returns void language plpgsql security definer set search_path = '' as $$
begin
  perform app.log_event(p_actor, 'ACT.' || r.action_code || '.' || upper(p_outcome), 'project', r.subject_id, r.subject_ref,
    r.subject_id, null, null, r.subject_revision, p_reason, jsonb_build_object('request_id', r.id));
end $$;

-- Management names or replaces the project owner (P02 / P03 mandate).
create or replace function app.op_project_set_owner(p_actor uuid, p jsonb)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare pr public.projects;
begin
  perform app.require_fields(p, 'project_id', 'pm_id', 'reason');
  if not app.person_has_role(p_actor, 'MGT') then
    perform app.fail('forbidden', 'Only management can name the project owner.');
  end if;
  pr := app.project_lock(app.j_uuid(p, 'project_id'), (p ->> 'expected_version')::int);
  if pr.stage in ('draft', 'closed', 'unsuccessful') then
    perform app.fail('invalid_transition', 'This project is not active.');
  end if;
  perform app.assign_project_owner(pr.id, app.j_uuid(p, 'pm_id'), p_actor, null);
  update public.projects set version = version + 1 where id = pr.id;
  perform app.log_event(p_actor, 'PROJECT.OWNER', 'project', pr.id, pr.ref, pr.id, null, null, null, p ->> 'reason',
    jsonb_build_object('previous_pm', pr.pm_id, 'new_pm', app.j_uuid(p, 'pm_id')));
  return jsonb_build_object('project_id', pr.id);
end $$;

-- Commercial figures are maintained by Finance or the assigned accountant only.
create or replace function app.op_project_update_commercials(p_actor uuid, p jsonb)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare pr public.projects;
begin
  perform app.require_fields(p, 'project_id');
  pr := app.project_lock(app.j_uuid(p, 'project_id'));
  if not (app.is_authority_holder(p_actor, 'FIN', pr.id) or app.person_has_role(p_actor, 'ACC', pr.id)) then
    perform app.fail('forbidden', 'Only Finance or the assigned accountant can change commercial figures.');
  end if;
  update public.project_commercials set
    currency = coalesce(upper(app.j_text(p, 'currency')), currency),
    preliminary_value = case when p ? 'preliminary_value' then app.j_num(p, 'preliminary_value') else preliminary_value end,
    pursuit_spend = case when p ? 'pursuit_spend' then app.j_num(p, 'pursuit_spend') else pursuit_spend end,
    contract_value = case when p ? 'contract_value' then app.j_num(p, 'contract_value') else contract_value end,
    updated_by = p_actor, updated_at = now()
  where project_id = pr.id;
  perform app.log_event(p_actor, 'COMMERCIAL.UPDATE', 'project', pr.id, pr.ref, pr.id, null, null, null, app.j_text(p, 'reason'),
    jsonb_build_object('fields', (select jsonb_agg(k) from jsonb_object_keys(p) k where k not in ('project_id', 'reason'))));
  return jsonb_build_object('project_id', pr.id);
end $$;
