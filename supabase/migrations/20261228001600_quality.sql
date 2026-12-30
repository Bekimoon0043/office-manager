-- Volume 10, part 2: inspection and test plan, attempts, nonconformity, installation, handover.

-- ---------------------------------------------------------------------------------------------
-- Tables
-- ---------------------------------------------------------------------------------------------
-- One line of the inspection and test plan (A53). It binds only after the technical authority confirms it.
create table public.quality_points (
  id                   uuid primary key default gen_random_uuid(),
  project_id           uuid not null references public.projects(id),
  package_id           uuid not null references public.work_packages(id),
  activity_id          uuid references public.activities(id),        -- the work being checked
  successor_id         uuid references public.activities(id),        -- the work held until release
  code                 text not null,
  title                text not null,
  stage                text not null check (stage in ('factory', 'receiving', 'installation', 'test')),
  kind                 text not null check (kind in ('hold', 'witness', 'review', 'surveillance')),
  criterion            text not null,
  unit                 text,
  requirement_id       uuid references public.requirements(id),
  method_document_id   uuid references public.documents(id),
  method_revision_id   uuid references public.document_revisions(id),
  reviewer_id          uuid not null references public.people(id),   -- the release authority for this check
  notice_hours         int not null default 0 check (notice_hours between 0 and 2000),
  witness_party        text,
  witness_absence_rule text,                                         -- the approved fallback. Empty means none exists.
  needs_instrument     boolean not null default false,
  environment          text not null default 'field' check (environment in ('field', 'workshop', 'simulation')),
  sampling_plan        text,
  state                text not null default 'proposed' check (state in ('proposed', 'active', 'excluded')),
  exclusion_reason     text,
  decided_by           uuid references public.people(id),
  decided_at           timestamptz,
  created_by           uuid not null references public.people(id),
  created_at           timestamptz not null default now(),
  updated_at           timestamptz not null default now(),
  unique (project_id, code)
);
create index quality_points_package_idx on public.quality_points (package_id);
create index quality_points_activity_idx on public.quality_points (activity_id) where activity_id is not null;
create index quality_points_successor_idx on public.quality_points (successor_id) where successor_id is not null;
create trigger quality_points_touch before update on public.quality_points for each row execute function app.touch_updated_at();

-- A place where work is done (p.12), with its own prerequisites.
create table public.work_fronts (
  id            uuid primary key default gen_random_uuid(),
  ref           text not null unique,
  project_id    uuid not null references public.projects(id),
  package_id    uuid not null references public.work_packages(id),
  activity_id   uuid references public.activities(id),
  name          text not null,
  location      text not null,
  lead_id       uuid not null references public.people(id),
  crew          text,
  state         text not null default 'open' check (state in ('open', 'closed')),
  created_by    uuid not null references public.people(id),
  created_at    timestamptz not null default now(),
  updated_at    timestamptz not null default now()
);
create index work_fronts_project_idx on public.work_fronts (project_id);
create index work_fronts_package_idx on public.work_fronts (package_id);
create trigger work_fronts_touch before update on public.work_fronts for each row execute function app.touch_updated_at();

create table public.work_front_documents (
  front_id    uuid not null references public.work_fronts(id),
  document_id uuid not null references public.documents(id),
  added_by    uuid not null references public.people(id),
  primary key (front_id, document_id)
);
create index work_front_documents_document_idx on public.work_front_documents (document_id);

-- Site readiness, permits and incoming acceptance from another discipline.
create table public.work_front_checks (
  id           uuid primary key default gen_random_uuid(),
  front_id     uuid not null references public.work_fronts(id),
  title        text not null,
  owner_id     uuid not null references public.people(id),
  need_by      date,
  state        text not null default 'open' check (state in ('open', 'confirmed')),
  document_id  uuid references public.documents(id),
  note         text,
  confirmed_by uuid references public.people(id),
  confirmed_at timestamptz,
  created_by   uuid not null references public.people(id)
);
create index work_front_checks_front_idx on public.work_front_checks (front_id);
create index work_front_checks_owner_idx on public.work_front_checks (owner_id) where state = 'open';

-- Approved positions. Completion can never exceed them, whatever is replaced or refitted.
create table public.install_points (
  id              uuid primary key default gen_random_uuid(),
  project_id      uuid not null references public.projects(id),
  package_id      uuid not null references public.work_packages(id),
  front_id        uuid not null references public.work_fronts(id),
  code            text not null,
  item            text not null,
  submittal_id    uuid references public.submittals(id),
  state           text not null default 'open' check (state in ('open', 'reported', 'failed', 'verified', 'accepted')),
  installation_id uuid,
  created_by      uuid not null references public.people(id),
  created_at      timestamptz not null default now(),
  unique (package_id, code)
);
create index install_points_front_idx on public.install_points (front_id);

-- What was fitted where, under which issued drawing. A removed unit keeps its record.
create table public.installations (
  id             uuid primary key default gen_random_uuid(),
  project_id     uuid not null references public.projects(id),
  point_id       uuid not null references public.install_points(id),
  lot_id         uuid references public.production_lots(id),
  submittal_id   uuid references public.submittals(id),
  serial         text,
  issue_ids      uuid[] not null default '{}',                -- the drawing issues in force on that day
  installed_on   date not null,
  crew           text,
  document_id    uuid references public.documents(id),
  note           text,
  replaces_id    uuid references public.installations(id),
  recorded_by    uuid not null references public.people(id),
  recorded_at    timestamptz not null default now(),
  verified_by    uuid references public.people(id),
  verified_at    timestamptz,
  accepted_by    uuid references public.people(id),
  accepted_at    timestamptz,
  removed_at     timestamptz,
  removed_by     uuid references public.people(id),
  removal_reason text,
  removed_to     text,
  removed_condition text
);
create unique index installations_one_per_point on public.installations (point_id) where removed_at is null;
create unique index installations_serial_key on public.installations (project_id, coalesce(submittal_id, '00000000-0000-0000-0000-000000000000'::uuid), lower(serial))
  where removed_at is null and serial is not null;
create index installations_lot_idx on public.installations (lot_id) where lot_id is not null;
alter table public.install_points add constraint install_points_installation_fk foreign key (installation_id) references public.installations(id);

-- Every attempt at a check or test, including failed ones and visits where nothing was tested.
create table public.inspections (
  id                 uuid primary key default gen_random_uuid(),
  ref                text not null unique,
  project_id         uuid not null references public.projects(id),
  package_id         uuid not null references public.work_packages(id),
  quality_point_id   uuid not null references public.quality_points(id),
  attempt            int not null,
  prior_id           uuid references public.inspections(id),
  retest_of_id       uuid references public.inspections(id),         -- the failed or partial result being retested
  lot_id             uuid references public.production_lots(id),
  point_ids          uuid[] not null default '{}',                   -- installation positions covered
  location           text,
  quantity           numeric(18, 4) check (quantity is null or quantity > 0),
  unit               text,
  criterion          text not null,                                  -- frozen when requested
  reviewer_id        uuid not null references public.people(id),
  planned_at         timestamptz not null,
  requested_by       uuid not null references public.people(id),
  requested_at       timestamptz not null default now(),
  notice_evidence    text,                                           -- how the witness was told
  state              text not null default 'requested' check (state in ('requested', 'scheduled', 'pending', 'resolved', 'cancelled')),
  performed_at       timestamptz,
  performed_by       uuid references public.people(id),
  personnel          text,
  environment        text check (environment in ('field', 'workshop', 'simulation')),
  witness_attended   boolean,
  witness_name       text,
  instrument_ref     text,
  calibration_document_id uuid references public.documents(id),
  calibration_until  date,
  sample_size        numeric(18, 4),
  sample_ids         text,
  measured           text,
  build_version      text,
  conditions         text,
  observations       text,
  departures         text,
  document_id        uuid references public.documents(id),
  document_revision_id uuid references public.document_revisions(id),
  result             text check (result in ('accepted', 'partial', 'failed', 'not_performed')),
  accepted_quantity  numeric(18, 4),
  held_quantity      numeric(18, 4),
  rejected_quantity  numeric(18, 4),
  accepted_point_ids uuid[] not null default '{}',
  decision_note      text,
  decided_by         uuid references public.people(id),
  decided_at         timestamptz,
  unique (quality_point_id, attempt)
);
create index inspections_project_idx on public.inspections (project_id, state);
create index inspections_reviewer_idx on public.inspections (reviewer_id) where state in ('requested', 'scheduled', 'pending');
create index inspections_lot_idx on public.inspections (lot_id) where lot_id is not null;
create index inspections_points_idx on public.inspections using gin (point_ids);

-- A decided attempt can never be rewritten.
create or replace function app.guard_inspection()
returns trigger language plpgsql security definer set search_path = '' as $$
begin
  if tg_op = 'DELETE' or old.state in ('resolved', 'cancelled') then raise exception 'A decided inspection record cannot be changed.'; end if;
  return new;
end $$;
create trigger inspections_guard before update or delete on public.inspections for each row execute function app.guard_inspection();

create table public.defects (
  id                     uuid primary key default gen_random_uuid(),
  ref                    text not null unique,
  project_id             uuid not null references public.projects(id),
  package_id             uuid references public.work_packages(id),
  title                  text not null,
  observation            text not null,
  location               text not null,
  observed_at            timestamptz not null,
  urgent                 boolean not null default false,
  criterion              text,
  inspection_id          uuid references public.inspections(id),
  lot_id                 uuid references public.production_lots(id),
  point_id               uuid references public.install_points(id),
  quantity               numeric(18, 4),
  successor_id           uuid references public.activities(id),        -- further work held by this defect
  document_id            uuid references public.documents(id),
  recurrence_of          uuid references public.defects(id),
  reporter_id            uuid not null references public.people(id),
  reported_at            timestamptz not null default now(),
  lead_id                uuid not null references public.people(id),
  state                  text not null default 'reported' check (state in ('reported', 'contained', 'correcting', 'ready', 'concession', 'closed', 'no_defect')),
  containment            text,
  extent                 text,
  cause                  text,
  cause_class            text check (cause_class in ('internal_error', 'supplier_defect', 'client_instruction', 'design_clarification', 'changed_scope')),
  schedule_effect        text,
  commercial_event       boolean not null default false,
  disposition            text check (disposition in ('correction', 'rework', 'repair', 'replacement', 'rejection', 'concession')),
  concession_document_id uuid references public.documents(id),
  concession_note        text,
  residual_document_id   uuid references public.documents(id),       -- the client formally agreed to accept it open
  residual_note          text,
  verifier_id            uuid references public.people(id),
  closed_at              timestamptz,
  closed_by              uuid references public.people(id),
  close_note             text,
  preventive             text,
  updated_at             timestamptz not null default now()
);
create index defects_project_idx on public.defects (project_id, state);
create index defects_lead_idx on public.defects (lead_id) where state in ('reported', 'contained');
create index defects_verifier_idx on public.defects (verifier_id) where state = 'ready';
create index defects_point_idx on public.defects (point_id) where point_id is not null;
create index defects_inspection_idx on public.defects (inspection_id) where inspection_id is not null;
create index defects_successor_idx on public.defects (successor_id) where successor_id is not null;
create trigger defects_touch before update on public.defects for each row execute function app.touch_updated_at();

-- Each round of correction and reinspection is kept.
create table public.defect_corrections (
  id            uuid primary key default gen_random_uuid(),
  defect_id     uuid not null references public.defects(id),
  round         int not null,
  disposition   text not null,
  instructions  text not null,
  task_id       uuid not null references public.tasks(id),
  state         text not null default 'open' check (state in ('open', 'ready', 'accepted', 'failed', 'cancelled')),
  document_id   uuid references public.documents(id),
  inspection_id uuid references public.inspections(id),
  note          text,
  decided_by    uuid references public.people(id),
  decided_at    timestamptz,
  created_by    uuid not null references public.people(id),
  created_at    timestamptz not null default now(),
  unique (defect_id, round)
);
create index defect_corrections_task_idx on public.defect_corrections (task_id);

-- EN15: what the client receives, section by section.
create table public.handover_sections (
  id                     uuid primary key default gen_random_uuid(),
  ref                    text not null unique,
  project_id             uuid not null references public.projects(id),
  name                   text not null,
  package_ids            uuid[] not null,
  required               boolean not null default true,
  planned_visit          date,
  state                  text not null default 'preparing' check (state in ('preparing', 'review', 'approved', 'accepted')),
  revision               int not null default 0,
  manifest               jsonb,                                 -- frozen when the technical decision is made
  approved_at            timestamptz,
  acceptance             text check (acceptance in ('complete', 'conditional')),
  acceptance_document_id uuid references public.documents(id),
  acceptance_revision_id uuid references public.document_revisions(id),
  accepted_by_client     text,
  effective_on           date,
  conditions             text,
  service_owner_id       uuid references public.people(id),
  recorded_by            uuid references public.people(id),
  recorded_at            timestamptz,
  created_by             uuid not null references public.people(id),
  created_at             timestamptz not null default now(),
  updated_at             timestamptz not null default now()
);
create index handover_sections_project_idx on public.handover_sections (project_id);
create trigger handover_sections_touch before update on public.handover_sections for each row execute function app.touch_updated_at();

create table public.handover_items (
  id           uuid primary key default gen_random_uuid(),
  section_id   uuid not null references public.handover_sections(id),
  kind         text not null check (kind in ('as_built', 'manuals', 'training', 'spares', 'snags', 'aftercare')),
  title        text not null,
  owner_id     uuid references public.people(id),
  state        text not null default 'missing' check (state in ('missing', 'provided', 'verified', 'not_applicable')),
  document_id  uuid references public.documents(id),
  revision_id  uuid references public.document_revisions(id),
  note         text,
  provided_by  uuid references public.people(id),
  decided_by   uuid references public.people(id),
  decided_at   timestamptz,
  created_at   timestamptz not null default now()
);
create index handover_items_section_idx on public.handover_items (section_id);

-- Duties that outlive the handover. Each is carried by an ordinary task that stays open.
create table public.handover_obligations (
  id         uuid primary key default gen_random_uuid(),
  project_id uuid not null references public.projects(id),
  section_id uuid references public.handover_sections(id),
  kind       text not null check (kind in ('retention', 'final_payment', 'claim', 'snag', 'warranty', 'service', 'spares')),
  title      text not null,
  task_id    uuid not null references public.tasks(id),
  created_by uuid not null references public.people(id),
  created_at timestamptz not null default now()
);
create index handover_obligations_project_idx on public.handover_obligations (project_id);

-- ---------------------------------------------------------------------------------------------
-- Status functions
-- ---------------------------------------------------------------------------------------------
create or replace function app.inspection_open_impact(p_inspection uuid)
returns boolean language sql stable security definer set search_path = '' as $$
  select exists (select 1 from public.impact_items m where m.target_kind = 'inspection' and m.target_id = p_inspection and (m.state = 'awaiting' or (m.state = 'affected' and m.settled_at is null)))
$$;

create or replace function app.defect_open(p_state text)
returns boolean language sql immutable set search_path = '' as $$ select p_state not in ('closed', 'no_defect') $$;

-- Is this check satisfied for its whole scope, or for one position?
create or replace function app.quality_point_ok(p_quality uuid, p_point uuid default null)
returns boolean language plpgsql stable security definer set search_path = '' as $$
declare i public.inspections; v_since timestamptz;
begin
  if exists (select 1 from public.impact_items m where m.target_kind = 'quality_point' and m.target_id = p_quality and (m.state = 'awaiting' or (m.state = 'affected' and m.settled_at is null))) then return false; end if;
  if p_point is not null then
    -- a result on a unit that was since replaced says nothing about the new one
    select n.recorded_at into v_since from public.installations n where n.point_id = p_point and n.removed_at is null;
    select * into i from public.inspections x where x.quality_point_id = p_quality and x.state = 'resolved' and x.result <> 'not_performed'
       and (p_point = any (x.point_ids) or x.point_ids = '{}') and (v_since is null or x.requested_at >= v_since) order by x.attempt desc limit 1;
    return found and (i.result = 'accepted' or p_point = any (i.accepted_point_ids)
        or exists (select 1 from public.defects d where d.inspection_id = i.id and d.point_id = p_point and d.state = 'closed' and d.disposition = 'concession')) and not app.inspection_open_impact(i.id);
  end if;
  select * into i from public.inspections x where x.quality_point_id = p_quality and x.state = 'resolved' and x.result <> 'not_performed' order by x.attempt desc limit 1;
  if not found or app.inspection_open_impact(i.id) then return false; end if;
  -- a failure is settled by a passed retest, an approved concession or the rejection of the units
  if i.result <> 'accepted' and (not exists (select 1 from public.defects d where d.inspection_id = i.id) or exists (select 1 from public.defects d where d.inspection_id = i.id and app.defect_open(d.state))) then return false; end if;
  -- an earlier partial or failed scope must have been retested too
  return not exists (select 1 from public.inspections x where x.quality_point_id = p_quality and x.state = 'resolved' and x.result in ('partial', 'failed')
    and not exists (select 1 from public.inspections y where y.retest_of_id = x.id and y.state = 'resolved' and y.result in ('accepted', 'partial', 'failed'))
    and not exists (select 1 from public.defects d where d.inspection_id = x.id and d.state in ('closed', 'no_defect')));
end $$;

create or replace function app.quality_reason(q public.quality_points)
returns jsonb language sql stable security definer set search_path = '' as $$
  select jsonb_build_object('kind', 'quality_point', 'id', q.id, 'who', app.person_name(q.reviewer_id), 'text', case q.kind when 'hold' then 'Hold point not released: ' else 'Check not accepted: ' end || q.code || ' ' || q.title,
    'due', (select min(i.planned_at) from public.inspections i where i.quality_point_id = q.id and i.state in ('requested', 'scheduled', 'pending')))
$$;

create or replace function app.defect_reason(d public.defects)
returns jsonb language sql stable security definer set search_path = '' as $$
  select jsonb_build_object('kind', 'defect', 'id', d.id, 'who', app.person_name(case when d.state = 'ready' then d.verifier_id else d.lead_id end), 'due', null, 'text', 'Open defect: ' || d.ref || ' ' || d.title)
$$;

-- What must be cleared before work already done on an activity can count.
create or replace function app.activity_quality_open(p_activity uuid)
returns jsonb language sql stable security definer set search_path = '' as $$
  select coalesce(jsonb_agg(x), '[]'::jsonb) from (
    select app.quality_reason(q) x from public.quality_points q
     where q.activity_id = p_activity and q.state = 'active' and q.kind in ('hold', 'witness', 'review') and not app.quality_point_ok(q.id)) z
$$;

create or replace function app.activity_blockers(p_activity uuid)
returns jsonb language sql stable security definer set search_path = '' as $$
  select coalesce(jsonb_agg(x), '[]'::jsonb) from (
    select jsonb_build_object('kind', 'activity', 'id', o.id, 'who', app.person_name(o.owner_id), 'due', o.forecast_finish,
             'text', 'Waits for ' || o.code || ' ' || o.name || case l.relation when 'SS' then ' to start' else '' end) x
      from public.activity_links l join public.activities o on o.id = l.predecessor_id
     where l.activity_id = p_activity and l.kind = 'hard' and ((l.relation = 'FS' and o.state not in ('complete', 'cancelled')) or (l.relation = 'SS' and o.state = 'planned'))
    union all
    select app.quality_reason(q) from public.quality_points q where q.successor_id = p_activity and q.state = 'active' and not app.quality_point_ok(q.id) and q.kind in ('hold', 'witness', 'review')
    union all
    select app.defect_reason(d) from public.defects d where d.successor_id = p_activity and app.defect_open(d.state)
    union all
    select jsonb_build_object('kind', 'package', 'id', w.id, 'who', app.person_name(pr.pm_id), 'due', null, 'text', 'Package ' || w.code || ' is not released')
      from public.activities a join public.work_packages w on w.id = a.package_id join public.projects pr on pr.id = w.project_id where a.id = p_activity and w.state = 'planned') z
$$;

-- p.8, p.10: lot quantities follow from the decisions on record. Nothing is typed in twice.
create or replace function app.lot_presented(p_lot uuid, p_stage text)
returns numeric language sql stable security definer set search_path = '' as $$
  select coalesce(sum(i.quantity), 0) from public.inspections i join public.quality_points q on q.id = i.quality_point_id
   where i.lot_id = p_lot and q.stage = p_stage and i.retest_of_id is null and i.state <> 'cancelled' and i.result is distinct from 'not_performed'
$$;
create or replace function app.lot_quantities(p_lot uuid, p_stage text)
returns jsonb language sql stable security definer set search_path = '' as $$
  select jsonb_build_object('presented', x.presented, 'accepted', x.accepted + y.conceded, 'rejected', x.rejected + y.rejected, 'held', x.held - y.conceded - y.rejected)
    from (select coalesce(sum(i.quantity) filter (where i.retest_of_id is null), 0) presented, coalesce(sum(i.accepted_quantity), 0) accepted, coalesce(sum(i.rejected_quantity), 0) rejected,
                 coalesce(sum(i.held_quantity), 0) - coalesce(sum(i.quantity) filter (where i.retest_of_id is not null), 0) held
            from public.inspections i join public.quality_points q on q.id = i.quality_point_id where i.lot_id = p_lot and q.stage = p_stage and i.state = 'resolved' and i.result <> 'not_performed') x,
         -- held units leave the hold through an approved concession or a confirmed rejection
         (select coalesce(sum(d.quantity) filter (where d.disposition = 'concession'), 0) conceded, coalesce(sum(d.quantity) filter (where d.disposition = 'rejection'), 0) rejected
            from public.defects d join public.inspections i on i.id = d.inspection_id join public.quality_points q on q.id = i.quality_point_id
           where d.lot_id = p_lot and q.stage = p_stage and d.state = 'closed') y
$$;

-- Held units of a failed lot inspection that no accepted retest has covered yet.
create or replace function app.defect_held_left(d public.defects)
returns numeric language sql stable security definer set search_path = '' as $$
  select case when d.lot_id is null or d.inspection_id is null then 0 else greatest((app.lot_quantities(d.lot_id, q.stage) ->> 'held')::numeric
      - (select coalesce(sum(o.quantity), 0) from public.defects o join public.inspections oi on oi.id = o.inspection_id join public.quality_points oq on oq.id = oi.quality_point_id
          where o.lot_id = d.lot_id and o.id <> d.id and oq.stage = q.stage and app.defect_open(o.state)), 0) end
    from (select 1) one left join public.inspections i on i.id = d.inspection_id left join public.quality_points q on q.id = i.quality_point_id
$$;

create or replace function app.front_blockers(p_front uuid)
returns jsonb language plpgsql stable security definer set search_path = '' as $$
declare f public.work_fronts; w public.work_packages; pr public.projects; d record; s record; v jsonb := '[]'::jsonb; v_issue uuid; v_pm text; m jsonb;
begin
  select * into f from public.work_fronts where id = p_front;
  select * into w from public.work_packages where id = f.package_id;
  select * into pr from public.projects where id = f.project_id;
  v_pm := app.person_name(pr.pm_id);
  if f.state = 'closed' then v := v || jsonb_build_object('text', 'This work front is closed', 'who', v_pm); end if;
  if pr.is_paused then v := v || jsonb_build_object('text', 'The project is paused', 'who', v_pm); end if;
  if pr.stage not in ('executing', 'testing', 'aftercare') then v := v || jsonb_build_object('text', 'The project is not executing yet', 'who', v_pm); end if;
  if w.state <> 'released' then v := v || jsonb_build_object('text', 'Package ' || w.code || ' is not released', 'who', v_pm); end if;
  if not exists (select 1 from public.work_front_documents where front_id = f.id) then
    v := v || jsonb_build_object('text', 'No drawing or method is linked to this work front', 'who', v_pm);
  end if;
  for d in select x.id, x.ref, x.title, x.owner_id from public.work_front_documents fd join public.documents x on x.id = fd.document_id where fd.front_id = f.id order by x.ref loop
    v_issue := app.valid_issue(d.id, 'installation', f.location, f.package_id);
    if v_issue is null then
      v := v || jsonb_build_object('text', 'No current installation issue for this place: ' || d.ref || ' ' || d.title, 'who', app.person_name(d.owner_id), 'kind', 'document', 'id', d.id);
    elsif exists (select 1 from public.document_issue_recipients r where r.issue_id = v_issue and r.person_id = f.lead_id and r.ack_required and r.acknowledged_at is null) then
      v := v || jsonb_build_object('text', 'Receipt of the current issue not confirmed: ' || d.ref, 'who', app.person_name(f.lead_id), 'kind', 'document', 'id', d.id);
    end if;
    v := v || app.design_blockers(d.id);
  end loop;
  select v || coalesce(jsonb_agg(jsonb_build_object('text', c.title, 'who', app.person_name(c.owner_id), 'due', c.need_by, 'kind', 'front_check', 'id', c.id) order by c.need_by), '[]'::jsonb) into v
    from public.work_front_checks c where c.front_id = f.id and c.state = 'open';
  for s in select distinct x.id, x.ref, x.model, x.state, x.created_by from public.install_points n join public.submittals x on x.id = n.submittal_id where n.front_id = f.id and n.state = 'open' and x.state <> 'approved' loop
    v := v || jsonb_build_object('text', case s.state when 'replaced' then 'Model was replaced: ' else 'Model not approved: ' end || s.model || ' (' || s.ref || ')', 'who', app.person_name(s.created_by), 'kind', 'submittal', 'id', s.id);
  end loop;
  if f.activity_id is not null then
    m := app.activity_blockers(f.activity_id);
    select v || coalesce(jsonb_agg(x), '[]'::jsonb) into v from jsonb_array_elements(m) x where x ->> 'kind' <> 'package';
  end if;
  return v;
end $$;

-- What a fitted position still needs before it can count.
create or replace function app.point_blockers(p_point uuid)
returns jsonb language sql stable security definer set search_path = '' as $$
  select coalesce(jsonb_agg(x), '[]'::jsonb) from (
    select app.quality_reason(q) x from public.install_points n join public.work_fronts f on f.id = n.front_id
      join public.quality_points q on q.package_id = n.package_id and q.stage = 'installation' and q.state = 'active' and q.kind in ('hold', 'witness', 'review')
        and (q.activity_id is null or q.activity_id = f.activity_id)
     where n.id = p_point and not app.quality_point_ok(q.id, n.id)
    union all
    select app.defect_reason(d) from public.defects d where d.point_id = p_point and app.defect_open(d.state)) z
$$;

-- ---------------------------------------------------------------------------------------------
-- Access for a named reviewer or verifier who is not on the project team
-- ---------------------------------------------------------------------------------------------
create or replace function app.person_in_quality(p_person uuid, p_type text, p_id uuid)
returns boolean language sql stable security definer set search_path = '' as $$
  select case p_type
    when 'inspection' then exists (select 1 from public.inspections where id = p_id and p_person in (reviewer_id, requested_by))
    when 'defect' then exists (select 1 from public.defects d where d.id = p_id and (p_person in (d.reporter_id, d.lead_id, d.verifier_id)
      or exists (select 1 from public.defect_corrections c join public.tasks t on t.id = c.task_id where c.defect_id = d.id and t.owner_id = p_person)))
    when 'submittal' then exists (select 1 from public.submittals s where s.id = p_id and (s.created_by = p_person or app.is_authority_holder(p_person, 'TEC', s.project_id)))
    else false end
$$;
create or replace function app.can_read_quality(p_type text, p_id uuid, p_project uuid)
returns boolean language sql stable security definer set search_path = '' as $$
  select app.can_read_project(p_project) or app.person_in_quality(app.current_person_id(), p_type, p_id)
$$;

-- A named reviewer files their own evidence while the check or reinspection is waiting for them.
create or replace function app.person_may_file(p_person uuid, p_project uuid)
returns boolean language plpgsql stable security definer set search_path = '' as $$
begin
  return app.person_can_read_project(p_person, p_project)
      or exists (select 1 from public.inspections where project_id = p_project and reviewer_id = p_person and state in ('requested', 'scheduled', 'pending'))
      or exists (select 1 from public.defects where project_id = p_project and verifier_id = p_person and state = 'ready');
end $$;

create or replace function app.quality_reads_document(p_person uuid, p_document uuid)
returns boolean language sql stable security definer set search_path = '' as $$
  select exists (select 1 from public.document_links l where l.document_id = p_document and l.entity_type in ('inspection', 'defect', 'submittal') and app.person_in_quality(p_person, l.entity_type, l.entity_id))
$$;
alter function app.person_can_read_document(uuid, uuid) rename to person_can_read_document_core;
create or replace function app.person_can_read_document(p_person uuid, p_document uuid)
returns boolean language sql stable security definer set search_path = '' as $$
  select app.person_can_read_document_core(p_person, p_document)
      or (p_person is not null and exists (select 1 from public.documents d where d.id = p_document and d.access_class = 'TEAM'
            and (app.quality_reads_document(p_person, p_document)
              -- EN05, Vol 04 D06: the document controller issues approved records, so must be able to open them
              or (app.person_has_role(p_person, 'DOC', d.project_id) and exists (select 1 from public.document_revisions v where v.id = d.current_revision_id and v.state = 'approved')))))
$$;

-- ---------------------------------------------------------------------------------------------
-- EN12 Inspection and test plan
-- ---------------------------------------------------------------------------------------------
create or replace function app.op_quality_save(p_actor uuid, p jsonb)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare q public.quality_points; w public.work_packages; v_id uuid := app.j_uuid(p, 'quality_point_id'); v_doc uuid := app.j_uuid(p, 'method_document_id'); v_rev uuid; v_act uuid := app.j_uuid(p, 'activity_id'); v_suc uuid := app.j_uuid(p, 'successor_id'); v_req uuid := app.j_uuid(p, 'requirement_id'); v_tec uuid;
begin
  if v_id is not null then
    select * into q from public.quality_points where id = v_id for update;
    if not found then perform app.fail('not_found', 'This item is unavailable.'); end if;
    if exists (select 1 from public.inspections where quality_point_id = q.id) then perform app.fail('policy_hold', 'This check was already used. Exclude it with a reason and add the new one.'); end if;
  end if;
  perform app.require_fields(p, 'package_id', 'code', 'title', 'stage', 'kind', 'criterion', 'reviewer_id');
  select * into w from public.work_packages where id = app.j_uuid(p, 'package_id');
  if not found or (q.id is not null and q.project_id <> w.project_id) then perform app.fail('not_found', 'This item is unavailable.'); end if;
  perform app.eng_project(w.project_id); perform app.eng_member(p_actor, w.project_id);
  if exists (select 1 from unnest(array[v_act, v_suc]) x where x is not null and not exists (select 1 from public.activities a where a.id = x and a.project_id = w.project_id)) then perform app.fail('invalid_input', 'Choose activities of this project.'); end if;
  if v_act is not null and v_act = v_suc then perform app.fail('invalid_input', 'The held activity must be a later one.'); end if;
  if v_req is not null and not exists (select 1 from public.requirements where id = v_req and project_id = w.project_id) then perform app.fail('invalid_input', 'Choose a requirement of this project.'); end if;
  if p ->> 'kind' = 'witness' and app.j_text(p, 'witness_party') is null then perform app.fail('missing_fields', 'Name the party that must witness this check.'); end if;
  if exists (select 1 from public.quality_points where project_id = w.project_id and lower(code) = lower(btrim(p ->> 'code')) and id is distinct from q.id) then perform app.fail('duplicate', 'This code is already used in the project.'); end if;
  if not app.person_checks_work(app.eng_person(app.j_uuid(p, 'reviewer_id'), 'the reviewer'), w.project_id) then
    perform app.fail('forbidden', 'The reviewer needs the reviewer role or the technical authority.');
  end if;
  v_rev := app.eng_evidence(p_actor, v_doc, w.project_id);
  if q.id is null then
    insert into public.quality_points (project_id, package_id, code, title, stage, kind, criterion, reviewer_id, created_by)
    values (w.project_id, w.id, btrim(p ->> 'code'), btrim(p ->> 'title'), p ->> 'stage', p ->> 'kind', btrim(p ->> 'criterion'), app.j_uuid(p, 'reviewer_id'), p_actor) returning * into q;
  end if;
  update public.quality_points set package_id = w.id, activity_id = v_act, successor_id = v_suc, code = btrim(p ->> 'code'), title = btrim(p ->> 'title'), stage = p ->> 'stage', kind = p ->> 'kind',
    criterion = btrim(p ->> 'criterion'), unit = app.j_text(p, 'unit'), requirement_id = v_req, method_document_id = coalesce(v_doc, method_document_id), method_revision_id = coalesce(v_rev, method_revision_id),
    reviewer_id = app.j_uuid(p, 'reviewer_id'), notice_hours = coalesce(app.j_num(p, 'notice_hours'), 0)::int, witness_party = app.j_text(p, 'witness_party'), witness_absence_rule = app.j_text(p, 'witness_absence_rule'),
    needs_instrument = app.j_bool(p, 'needs_instrument', false), environment = coalesce(app.j_text(p, 'environment'), case p ->> 'stage' when 'factory' then 'workshop' else 'field' end), sampling_plan = app.j_text(p, 'sampling_plan'),
    state = 'proposed', decided_by = null, decided_at = null, created_by = p_actor where id = q.id returning * into q;
  select holder_id into v_tec from app.resolve_authority('TEC', w.project_id, null, now());
  perform app.close_inbox('quality_point', q.id);
  perform app.notify(v_tec, 'action', 'A quality check needs your confirmation', q.code || ' ' || q.title, 'quality_point', q.id, q.code, 'confirm', 'quality:' || q.id::text || ':' || q.updated_at::text);
  perform app.log_event(p_actor, 'EN12.PLAN', 'quality_point', q.id, q.code, q.project_id, null, 'proposed', null, null, jsonb_build_object('criterion', q.criterion, 'kind', q.kind, 'stage', q.stage));
  return jsonb_build_object('quality_point_id', q.id);
end $$;

-- TEC confirms what applies. A check that does not apply is excluded with a reason and a name (p.3).
create or replace function app.op_quality_decide(p_actor uuid, p jsonb)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare q public.quality_points; v text := p ->> 'outcome';
begin
  perform app.require_fields(p, 'quality_point_id', 'outcome');
  select * into q from public.quality_points where id = app.j_uuid(p, 'quality_point_id') for update;
  if not found then perform app.fail('not_found', 'This item is unavailable.'); end if;
  if not app.is_authority_holder(p_actor, 'TEC', q.project_id) then perform app.fail('forbidden', 'The technical authority confirms or excludes a check.'); end if;
  if q.created_by = p_actor then perform app.fail('authority_conflict', 'Someone else must propose this check.'); end if;
  if v = 'confirm' then
    if q.state <> 'proposed' then perform app.fail('invalid_transition', 'This check was already decided.'); end if;
  elsif v = 'exclude' then
    perform app.require_fields(p, 'reason');
    if q.state = 'excluded' then perform app.fail('invalid_transition', 'This check was already excluded.'); end if;
    if exists (select 1 from public.inspections i where i.quality_point_id = q.id and i.state in ('requested', 'scheduled', 'pending')) then perform app.fail('policy_hold', 'An inspection is open for this check. Decide or cancel it first.'); end if;
    if exists (select 1 from public.defects d join public.inspections i on i.id = d.inspection_id where i.quality_point_id = q.id and app.defect_open(d.state)) then perform app.fail('policy_hold', 'A failed result of this check is still open. A check cannot be excluded to clear a failure.'); end if;
  else perform app.fail('invalid_input', 'Choose confirm or exclude.'); end if;
  update public.quality_points set state = case v when 'confirm' then 'active' else 'excluded' end, exclusion_reason = case v when 'exclude' then btrim(p ->> 'reason') end, decided_by = p_actor, decided_at = now() where id = q.id;
  perform app.close_inbox('quality_point', q.id);
  perform app.log_event(p_actor, 'EN12.' || upper(v), 'quality_point', q.id, q.code, q.project_id, q.state, case v when 'confirm' then 'active' else 'excluded' end, null, app.j_text(p, 'reason'));
  return jsonb_build_object('quality_point_id', q.id);
end $$;

create or replace function app.op_inspection_request(p_actor uuid, p jsonb)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare
  q public.quality_points; pr public.projects; o public.production_lots; r public.inspections; v_id uuid := gen_random_uuid(); v_ref text; v_at timestamptz := app.j_ts(p, 'planned_at');
  v_lot uuid := app.j_uuid(p, 'lot_id'); v_qty numeric := app.j_num(p, 'quantity'); v_points uuid[]; v_retest uuid := app.j_uuid(p, 'retest_of_id'); v_have numeric; v_unit text := app.j_text(p, 'unit'); v_prior uuid; v_loc text := app.j_text(p, 'location');
begin
  perform app.require_fields(p, 'planned_at');
  if v_retest is not null then
    select * into r from public.inspections where id = v_retest for update;
    if not found or r.state <> 'resolved' or r.result not in ('failed', 'partial', 'accepted') then perform app.fail('invalid_input', 'Choose the decided result to test again.'); end if;
  end if;
  select * into q from public.quality_points where id = coalesce(r.quality_point_id, app.j_uuid(p, 'quality_point_id')) for update;
  if not found then perform app.fail('not_found', 'This item is unavailable.'); end if;
  pr := app.eng_project(q.project_id, q.stage in ('installation', 'test')); perform app.eng_member(p_actor, q.project_id);
  if q.state <> 'active' then perform app.fail('policy_hold', 'The technical authority has not confirmed this check yet.'); end if;
  if v_at <= now() then perform app.fail('invalid_input', 'The planned time must be in the future.'); end if;
  if q.notice_hours > 0 and v_at < now() + make_interval(hours => q.notice_hours) then perform app.fail('policy_hold', 'This check needs ' || q.notice_hours || ' hours of notice.'); end if;
  if q.witness_party is not null and app.j_text(p, 'notice_evidence') is null then perform app.fail('missing_fields', 'Record how ' || q.witness_party || ' was given notice.'); end if;
  select coalesce(array_agg(distinct x::uuid), '{}') into v_points from jsonb_array_elements_text(case jsonb_typeof(p -> 'point_ids') when 'array' then p -> 'point_ids' else '[]'::jsonb end) x where x <> '';
  if v_retest is not null then
    -- failed work is retested after the correction, never instead of it
    if exists (select 1 from public.defects d where d.inspection_id = r.id and d.state not in ('ready', 'closed', 'no_defect'))
       and not exists (select 1 from public.defects d where d.inspection_id = r.id and d.state = 'ready' and d.point_id is not null) then
      perform app.fail('blocked_dependency', 'The correction for this result is not finished: ' || (select string_agg(d.ref, ', ') from public.defects d where d.inspection_id = r.id and d.state not in ('ready', 'closed', 'no_defect')) || '.');
    end if;
    v_lot := r.lot_id; v_loc := coalesce(v_loc, r.location); v_unit := r.unit;
    if r.point_ids <> '{}' then
      select coalesce(array_agg(x), '{}') into v_points from unnest(r.point_ids) x where r.result = 'accepted'
         or exists (select 1 from public.defects d where d.inspection_id = r.id and d.point_id = x and d.state = 'ready');
      if v_points = '{}' then perform app.fail('invalid_transition', 'Every failed position of this inspection is already settled.'); end if;
    end if;
  end if;
  if exists (select 1 from public.inspections i where i.quality_point_id = q.id and i.state in ('requested', 'scheduled', 'pending') and i.lot_id is not distinct from v_lot and (i.point_ids && v_points or (i.point_ids = '{}' and v_points = '{}'))) then
    perform app.fail('duplicate', 'An inspection of this scope is already open.');
  end if;
  if q.stage in ('factory', 'receiving') then
    select * into o from public.production_lots where id = v_lot for update;
    if not found or o.project_id <> q.project_id then perform app.fail('missing_fields', 'Choose the lot to inspect.'); end if;
    if coalesce(v_qty, 0) <= 0 then perform app.fail('missing_fields', 'State the quantity presented.'); end if;
    v_unit := o.unit;
    if v_retest is not null then v_have := (app.lot_quantities(o.id, q.stage) ->> 'held')::numeric;
    elsif q.stage = 'factory' then v_have := app.lot_reported(o.id) - app.lot_presented(o.id, 'factory') + (app.lot_quantities(o.id, 'factory') ->> 'rejected')::numeric;
    else
      v_have := case when exists (select 1 from public.quality_points z where z.package_id = q.package_id and z.stage = 'factory' and z.state = 'active')
                     then (app.lot_quantities(o.id, 'factory') ->> 'accepted')::numeric else o.quantity end - app.lot_presented(o.id, 'receiving') + (app.lot_quantities(o.id, 'receiving') ->> 'rejected')::numeric;
    end if;
    if v_qty > v_have then perform app.fail('policy_hold', 'Only ' || app.num_text(greatest(v_have, 0)) || ' ' || o.unit || ' can be presented here.'); end if;
  else
    v_lot := null;
    if v_points <> '{}' then
      if exists (select 1 from unnest(v_points) x where not exists (select 1 from public.install_points n where n.id = x and n.package_id = q.package_id)) then perform app.fail('invalid_input', 'Choose positions of this package.'); end if;
      if q.stage = 'installation' and exists (select 1 from public.install_points n where n.id = any (v_points) and n.installation_id is null) then perform app.fail('invalid_input', 'Record the installation before asking for its inspection.'); end if;
      v_qty := cardinality(v_points); v_unit := 'positions';
    elsif q.stage = 'installation' and exists (select 1 from public.install_points where package_id = q.package_id) then perform app.fail('missing_fields', 'Choose the positions to inspect.');
    elsif v_loc is null then perform app.fail('missing_fields', 'State the place or system to inspect.'); end if;
  end if;
  if q.reviewer_id = p_actor then perform app.fail('authority_conflict', 'The reviewer cannot request their own inspection. Ask the responsible engineer.'); end if;
  select id into v_prior from public.inspections where quality_point_id = q.id order by attempt desc limit 1;
  v_ref := app.next_ref('inspection', 'LC-INS', 5);
  insert into public.inspections (id, ref, project_id, package_id, quality_point_id, attempt, prior_id, retest_of_id, lot_id, point_ids, location, quantity, unit, criterion, reviewer_id, planned_at, requested_by, notice_evidence)
  select v_id, v_ref, q.project_id, q.package_id, q.id, coalesce(max(i.attempt), 0) + 1, v_prior, v_retest, v_lot, v_points, v_loc, v_qty, v_unit, q.criterion, q.reviewer_id, v_at, p_actor, app.j_text(p, 'notice_evidence')
    from public.inspections i where i.quality_point_id = q.id;
  perform app.notify(q.reviewer_id, 'action', 'An inspection was requested', q.code || ' ' || q.title, 'inspection', v_id, v_ref, 'schedule', 'inspection:' || v_id::text, v_at);
  perform app.set_timer('inspection', v_id, 'visit', 'remind', v_at);
  perform app.log_event(p_actor, 'EN12.REQUEST', 'inspection', v_id, v_ref, q.project_id, null, 'requested', null, null, jsonb_build_object('check', q.code, 'planned_at', v_at, 'quantity', v_qty, 'retest', r.ref));
  return jsonb_build_object('inspection_id', v_id, 'ref', v_ref);
end $$;

create or replace function app.op_inspection_schedule(p_actor uuid, p jsonb)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare i public.inspections; q public.quality_points; v_at timestamptz; v_new uuid := app.j_uuid(p, 'reviewer_id');
begin
  perform app.require_fields(p, 'inspection_id');
  select * into i from public.inspections where id = app.j_uuid(p, 'inspection_id') for update;
  if not found then perform app.fail('not_found', 'This item is unavailable.'); end if;
  if i.state not in ('requested', 'scheduled') then perform app.fail('invalid_transition', 'This inspection was already carried out.'); end if;
  select * into q from public.quality_points where id = i.quality_point_id;
  if v_new is not null and v_new <> i.reviewer_id then
    if not app.person_manages_project(p_actor, i.project_id) then perform app.fail('forbidden', 'Only the project owner can name another reviewer.'); end if;
    if not app.person_checks_work(v_new, i.project_id) or v_new = i.requested_by then perform app.fail('forbidden', 'Choose an independent person with the reviewer role or the technical authority.'); end if;
  elsif i.reviewer_id is distinct from p_actor and not app.person_manages_project(p_actor, i.project_id) then perform app.fail('forbidden', 'The reviewer or the project owner confirms the visit.'); end if;
  v_at := coalesce(app.j_ts(p, 'planned_at'), i.planned_at);
  if v_at <= now() then perform app.fail('invalid_input', 'The planned time must be in the future.'); end if;
  if v_at <> i.planned_at and q.notice_hours > 0 and v_at < now() + make_interval(hours => q.notice_hours) then perform app.fail('policy_hold', 'This check needs ' || q.notice_hours || ' hours of notice.'); end if;
  update public.inspections set state = 'scheduled', planned_at = v_at, reviewer_id = coalesce(v_new, reviewer_id), notice_evidence = coalesce(app.j_text(p, 'notice_evidence'), notice_evidence) where id = i.id;
  perform app.cancel_timers('inspection', i.id); perform app.set_timer('inspection', i.id, 'visit', 'remind', v_at, jsonb_build_object('planned_at', v_at));
  perform app.close_inbox('inspection', i.id);
  perform app.notify(case when p_actor = i.requested_by then coalesce(v_new, i.reviewer_id) else i.requested_by end, 'info', 'An inspection visit is confirmed', i.ref, 'inspection', i.id, i.ref, 'scheduled', 'inspection-set:' || i.id::text || ':' || v_at::text, v_at);
  if v_new is not null and v_new <> i.reviewer_id then perform app.notify(v_new, 'action', 'An inspection was assigned to you', i.ref, 'inspection', i.id, i.ref, 'schedule', 'inspection-reviewer:' || i.id::text || ':' || v_new::text, v_at); end if;
  perform app.log_event(p_actor, 'EN12.SCHEDULE', 'inspection', i.id, i.ref, i.project_id, i.state, 'scheduled', null, null, jsonb_build_object('planned_at', v_at, 'previous_reviewer', i.reviewer_id, 'reviewer', coalesce(v_new, i.reviewer_id)));
  return jsonb_build_object('inspection_id', i.id, 'state', 'scheduled');
end $$;

-- The observation as made. It may be corrected until the decision, and never after it.
create or replace function app.op_inspection_record(p_actor uuid, p jsonb)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare i public.inspections; q public.quality_points; v_doc uuid := app.j_uuid(p, 'document_id'); v_rev uuid; v_cal uuid := app.j_uuid(p, 'calibration_document_id'); v_calrev uuid; v_at timestamptz := coalesce(app.j_ts(p, 'performed_at'), now());
begin
  perform app.require_fields(p, 'inspection_id', 'observations', 'environment');
  select * into i from public.inspections where id = app.j_uuid(p, 'inspection_id') for update;
  if not found then perform app.fail('not_found', 'This item is unavailable.'); end if;
  if i.state not in ('requested', 'scheduled', 'pending') then perform app.fail('invalid_transition', 'This inspection is closed.'); end if;
  if i.reviewer_id <> p_actor then perform app.eng_member(p_actor, i.project_id); end if;
  select * into q from public.quality_points where id = i.quality_point_id;
  if v_at > now() + interval '5 minutes' then perform app.fail('invalid_input', 'A result cannot be dated in the future.'); end if;
  if q.witness_party is not null and p ->> 'witness_attended' is null then perform app.fail('missing_fields', 'State whether ' || q.witness_party || ' attended.'); end if;
  if q.unit is not null and app.j_text(p, 'measured') is null then perform app.fail('missing_fields', 'Record the measured value in ' || q.unit || '.'); end if;
  v_rev := app.eng_evidence(p_actor, v_doc, i.project_id); v_calrev := app.eng_evidence(p_actor, v_cal, i.project_id);
  if i.state = 'pending' then
    perform app.log_event(p_actor, 'EN12.CORRECT', 'inspection', i.id, i.ref, i.project_id, null, null, null, null, jsonb_build_object('previous_measured', i.measured, 'previous_observations', i.observations, 'measured', p ->> 'measured'));
  end if;
  update public.inspections set state = 'pending', performed_at = v_at, performed_by = p_actor, personnel = app.j_text(p, 'personnel'), environment = p ->> 'environment',
    witness_attended = case when q.witness_party is not null then app.j_bool(p, 'witness_attended', false) end, witness_name = app.j_text(p, 'witness_name'), instrument_ref = coalesce(app.j_text(p, 'instrument_ref'), instrument_ref),
    calibration_document_id = coalesce(v_cal, calibration_document_id), calibration_until = coalesce(app.j_date(p, 'calibration_until'), calibration_until), sample_size = app.j_num(p, 'sample_size'), sample_ids = app.j_text(p, 'sample_ids'),
    measured = app.j_text(p, 'measured'), build_version = app.j_text(p, 'build_version'), conditions = app.j_text(p, 'conditions'), observations = btrim(p ->> 'observations'), departures = app.j_text(p, 'departures'),
    document_id = coalesce(v_doc, document_id), document_revision_id = coalesce(v_rev, document_revision_id) where id = i.id;
  perform app.eng_link(p_actor, v_doc, v_rev, 'inspection', i.id); perform app.eng_link(p_actor, v_cal, v_calrev, 'inspection', i.id);
  perform app.cancel_timers('inspection', i.id); perform app.close_inbox('inspection', i.id);
  if i.reviewer_id <> p_actor then perform app.notify(i.reviewer_id, 'action', 'An inspection result needs your decision', q.code || ' ' || q.title, 'inspection', i.id, i.ref, 'decide', 'inspection-decide:' || i.id::text || ':' || now()::text); end if;
  perform app.log_event(p_actor, 'EN12.RECORD', 'inspection', i.id, i.ref, i.project_id, i.state, 'pending', i.attempt, null, jsonb_build_object('measured', p ->> 'measured', 'environment', p ->> 'environment'));
  return jsonb_build_object('inspection_id', i.id, 'state', 'pending');
end $$;

-- What stops this attempt from being accepted. The reviewer sees the same list on screen.
create or replace function app.inspection_blockers(i public.inspections)
returns jsonb language plpgsql stable security definer set search_path = '' as $$
declare q public.quality_points; v jsonb := '[]'::jsonb; v_who text := app.person_name(i.requested_by); v_day date := app.business_date(coalesce(i.performed_at, now()));
begin
  select * into q from public.quality_points where id = i.quality_point_id;
  if i.state <> 'pending' then return v; end if;
  if q.witness_party is not null and not coalesce(i.witness_attended, false) and q.witness_absence_rule is null then
    v := v || jsonb_build_object('code', 'witness', 'text', q.witness_party || ' did not attend and no approved fallback exists', 'who', v_who);
  end if;
  if q.needs_instrument and (i.instrument_ref is null or i.calibration_document_id is null or i.calibration_until is null) then
    v := v || jsonb_build_object('code', 'calibration', 'text', 'The instrument and its calibration certificate are needed', 'who', v_who);
  elsif q.needs_instrument and i.calibration_until < v_day then
    v := v || jsonb_build_object('code', 'calibration', 'text', 'The calibration had expired on the day of the test', 'who', v_who);
  end if;
  if i.environment is distinct from q.environment and q.environment <> 'simulation' then
    v := v || jsonb_build_object('code', 'environment', 'text', case when i.environment = 'simulation' then 'A simulation does not replace the required physical test' else 'The check was not made in the required place' end, 'who', v_who);
  end if;
  if i.document_id is null then v := v || jsonb_build_object('code', 'evidence', 'text', 'Attach the test or inspection record', 'who', v_who); end if;
  if i.sample_size is not null and i.quantity is not null and i.sample_size < i.quantity and q.sampling_plan is null then
    v := v || jsonb_build_object('code', 'sample', 'text', 'Only a sample was checked and no sampling plan is approved', 'who', v_who);
  end if;
  return v;
end $$;

create or replace function app.op_inspection_decide(p_actor uuid, p jsonb)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare
  i public.inspections; q public.quality_points; v_out text := p ->> 'result'; v jsonb; v_acc numeric; v_held numeric := coalesce(app.j_num(p, 'held_quantity'), 0); v_rej numeric := coalesce(app.j_num(p, 'rejected_quantity'), 0);
  v_pts uuid[] := '{}'; v_bad uuid[] := '{}'; v_x uuid; v_defects text[] := '{}'; v_ref text; v_note text := app.j_text(p, 'note'); v_old uuid; v_n public.install_points;
begin
  perform app.require_fields(p, 'inspection_id', 'result');
  select * into i from public.inspections where id = app.j_uuid(p, 'inspection_id') for update;
  if not found then perform app.fail('not_found', 'This item is unavailable.'); end if;
  if i.state in ('resolved', 'cancelled') then perform app.fail('invalid_transition', 'This inspection was already decided.'); end if;
  select * into q from public.quality_points where id = i.quality_point_id;
  if i.reviewer_id is distinct from p_actor then perform app.fail('forbidden', 'This result is decided by ' || app.person_name(i.reviewer_id) || '.'); end if;
  if not app.person_checks_work(p_actor, i.project_id) then perform app.fail('forbidden', 'You no longer hold the reviewer role. The project owner names another reviewer.'); end if;
  if i.requested_by = p_actor or exists (select 1 from public.installations n where n.point_id = any (i.point_ids) and n.removed_at is null and n.recorded_by = p_actor) then
    perform app.fail('authority_conflict', 'You cannot decide on your own work.');
  end if;
  if v_out = 'not_performed' then
    perform app.require_fields(p, 'note');
  elsif v_out in ('accepted', 'partial', 'failed') then
    if i.state <> 'pending' then perform app.fail('invalid_transition', 'Record what was observed first. A missed visit is recorded as not performed.'); end if;
    v := app.inspection_blockers(i);
    -- a missing witness leaves the test undecided either way. Other gaps hold acceptance only.
    if v_out = 'failed' then select coalesce(jsonb_agg(x), '[]'::jsonb) into v from jsonb_array_elements(v) x where x ->> 'code' = 'witness'; end if;
    if jsonb_array_length(v) > 0 then perform app.fail('policy_hold', 'The decision stays pending. ' || app.blocker_text(v) || '.'); end if;
    if v_out <> 'accepted' then perform app.require_fields(p, 'note'); end if;
  else perform app.fail('invalid_input', 'Choose the result.'); end if;

  if v_out <> 'not_performed' and i.point_ids <> '{}' then
    select coalesce(array_agg(distinct x::uuid), '{}') into v_bad from jsonb_array_elements_text(case jsonb_typeof(p -> 'failed_point_ids') when 'array' then p -> 'failed_point_ids' else '[]'::jsonb end) x where x <> '';
    if not v_bad <@ i.point_ids then perform app.fail('invalid_input', 'Choose from the inspected positions.'); end if;
    if v_out = 'failed' then v_bad := i.point_ids; end if;
    if v_out = 'accepted' and v_bad <> '{}' then perform app.fail('invalid_input', 'Choose partly accepted when some positions fail.'); end if;
    if v_out = 'partial' and (v_bad = '{}' or v_bad @> i.point_ids) then perform app.fail('missing_fields', 'Name the exact positions that failed.'); end if;
    select coalesce(array_agg(x), '{}') into v_pts from unnest(i.point_ids) x where not x = any (v_bad);
    v_acc := cardinality(v_pts); v_held := cardinality(v_bad); v_rej := 0;
  elsif v_out <> 'not_performed' and i.quantity is not null then
    v_acc := case v_out when 'accepted' then i.quantity when 'failed' then 0 else app.j_num(p, 'accepted_quantity') end;
    if v_out = 'accepted' and v_held + v_rej > 0 then perform app.fail('invalid_input', 'Choose partly accepted when some units are held or rejected.'); end if;
    if v_out = 'failed' and v_held + v_rej = 0 then v_held := i.quantity; end if;
    if v_acc is null or v_acc < 0 or v_held < 0 or v_rej < 0 or v_acc + v_held + v_rej <> i.quantity then
      perform app.fail('missing_fields', 'Accepted, held and rejected must add up to the ' || app.num_text(i.quantity) || ' presented.');
    end if;
    if v_out = 'partial' and (v_acc = 0 or v_acc = i.quantity) then perform app.fail('invalid_input', 'A partial result accepts some units and holds or rejects others.'); end if;
  end if;

  update public.inspections set state = 'resolved', result = v_out, accepted_quantity = v_acc, held_quantity = case when v_out <> 'not_performed' and i.quantity is not null then v_held end,
    rejected_quantity = case when v_out <> 'not_performed' and i.quantity is not null then v_rej end, accepted_point_ids = v_pts, decision_note = v_note, decided_by = p_actor, decided_at = now() where id = i.id;
  perform app.cancel_timers('inspection', i.id); perform app.close_inbox('inspection', i.id);
  perform app.log_event(p_actor, 'EN12.' || upper(v_out), 'inspection', i.id, i.ref, i.project_id, i.state, v_out, i.attempt, v_note,
    jsonb_build_object('accepted', v_acc, 'held', v_held, 'rejected', v_rej, 'measured', i.measured), case when app.person_has_role(p_actor, 'REV', i.project_id) then 'REV' else 'TEC' end);
  if v_out in ('partial', 'failed') then
    -- every failure becomes a defect that holds only what failed. A failed retest returns to its own case.
    if i.retest_of_id is not null and i.point_ids = '{}' and exists (select 1 from public.defects d where d.inspection_id = i.retest_of_id and d.state = 'ready') then
      for v_x in select d.id from public.defects d where d.inspection_id = i.retest_of_id and d.state = 'ready' loop
        perform app.defect_retest_failed(v_x, i.id, p_actor, v_note);
        update public.defects set inspection_id = i.id, quantity = nullif(greatest(quantity - coalesce(v_acc, 0) - v_rej, 0), 0) where id = v_x returning ref into v_ref; v_defects := v_defects || v_ref;
      end loop;
    elsif v_bad <> '{}' then
      foreach v_x in array v_bad loop
        select * into v_n from public.install_points where id = v_x;
        update public.install_points set state = 'failed' where id = v_x and state in ('reported', 'verified', 'accepted');
        select d.id into v_old from public.defects d where d.point_id = v_x and d.state = 'ready' and i.retest_of_id is not null order by reported_at desc limit 1;
        if v_old is not null then
          perform app.defect_retest_failed(v_old, i.id, p_actor, v_note);
          update public.defects set inspection_id = i.id where id = v_old returning ref into v_ref;
        else
          v_ref := app.defect_open_case(p_actor, i.project_id, i.package_id, q.title || ' failed at ' || v_n.code, coalesce(v_note, i.observations), coalesce(i.location, v_n.code), i.performed_at, false, i.criterion, i.id, null, v_x, 1, q.successor_id, i.document_id, null);
        end if;
        v_defects := v_defects || v_ref;
      end loop;
      perform app.recount_points(i.package_id, p_actor, 'inspection ' || i.ref);
    else
      v_ref := app.defect_open_case(p_actor, i.project_id, i.package_id, q.title || case v_out when 'partial' then ': units held' else ' failed' end, coalesce(v_note, i.observations), coalesce(i.location, (select ref || ' ' || name from public.production_lots where id = i.lot_id), q.title),
        i.performed_at, false, i.criterion, i.id, i.lot_id, null, nullif(v_held, 0), q.successor_id, i.document_id, null);
      v_defects := v_defects || v_ref;
    end if;
  elsif v_out = 'accepted' then
    update public.impact_items m set settled_at = now(), settled_by = p_actor, settled_note = 'Retested in ' || i.ref from public.inspections x
     where m.target_kind = 'inspection' and m.target_id = x.id and x.quality_point_id = q.id and m.state in ('affected', 'awaiting') and m.settled_at is null
       and x.point_ids <@ i.point_ids and x.lot_id is not distinct from i.lot_id and (x.point_ids <> '{}' or i.point_ids = '{}') and i.requested_at >= m.created_at;
  end if;
  if v_out <> 'accepted' then
    perform app.notify(i.requested_by, case v_out when 'not_performed' then 'action' else 'alert' end, case v_out when 'not_performed' then 'An inspection was not carried out. Plan it again' when 'partial' then 'An inspection was partly accepted' else 'An inspection failed' end,
      q.code || ' ' || q.title, 'inspection', i.id, i.ref, 'outcome', 'inspection-out:' || i.id::text);
  else
    perform app.notify(i.requested_by, 'info', 'An inspection was accepted', q.code || ' ' || q.title, 'inspection', i.id, i.ref, 'outcome', 'inspection-out:' || i.id::text);
  end if;
  return jsonb_build_object('inspection_id', i.id, 'result', v_out, 'defects', to_jsonb(v_defects));
end $$;

create or replace function app.op_inspection_cancel(p_actor uuid, p jsonb)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare i public.inspections;
begin
  perform app.require_fields(p, 'inspection_id', 'reason');
  select * into i from public.inspections where id = app.j_uuid(p, 'inspection_id') for update;
  if not found then perform app.fail('not_found', 'This item is unavailable.'); end if;
  if i.state not in ('requested', 'scheduled') then perform app.fail('invalid_transition', 'A recorded observation is decided, never cancelled.'); end if;
  if p_actor <> i.requested_by and not app.person_manages_project(p_actor, i.project_id) then perform app.fail('forbidden', 'Only the requester or the project owner can cancel this visit.'); end if;
  update public.inspections set state = 'cancelled', decision_note = btrim(p ->> 'reason'), decided_by = p_actor, decided_at = now() where id = i.id;
  perform app.cancel_timers('inspection', i.id); perform app.close_inbox('inspection', i.id);
  perform app.notify(i.reviewer_id, 'info', 'An inspection visit was cancelled', i.ref, 'inspection', i.id, i.ref, 'cancelled', 'inspection-cancel:' || i.id::text);
  perform app.log_event(p_actor, 'EN12.CANCEL', 'inspection', i.id, i.ref, i.project_id, i.state, 'cancelled', null, p ->> 'reason');
  return jsonb_build_object('inspection_id', i.id, 'state', 'cancelled');
end $$;

-- p.15: a changed controller or software build puts earlier test results in question.
create or replace function app.op_quality_build(p_actor uuid, p jsonb)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare w public.work_packages; v_count int; v_build text := btrim(p ->> 'build_version');
begin
  perform app.require_fields(p, 'package_id', 'build_version', 'note');
  select * into w from public.work_packages where id = app.j_uuid(p, 'package_id');
  if not found then perform app.fail('not_found', 'This item is unavailable.'); end if;
  perform app.eng_project(w.project_id); perform app.eng_member(p_actor, w.project_id);
  with ins as (insert into public.impact_items (project_id, cause_kind, cause_id, cause_text, target_kind, target_id, label)
    select w.project_id, 'build', gen_random_uuid(), 'Build changed to ' || v_build, 'inspection', i.id, i.ref || ' ' || q.title || ' (tested with ' || i.build_version || ')'
      from public.inspections i join public.quality_points q on q.id = i.quality_point_id
     where i.package_id = w.id and q.stage = 'test' and i.state = 'resolved' and i.result in ('accepted', 'partial') and i.build_version is not null and lower(i.build_version) <> lower(v_build) and not app.inspection_open_impact(i.id)
    returning 1) select count(*) into v_count from ins;
  perform app.log_event(p_actor, 'EN14.BUILD', 'project', w.project_id, null, w.project_id, null, null, null, btrim(p ->> 'note'), jsonb_build_object('package', w.code, 'build_version', v_build, 'results_in_question', v_count));
  return jsonb_build_object('results_in_question', v_count);
end $$;

-- ---------------------------------------------------------------------------------------------
-- EN13 Nonconformity
-- ---------------------------------------------------------------------------------------------
create or replace function app.defect_open_case(p_actor uuid, p_project uuid, p_package uuid, p_title text, p_observation text, p_location text, p_at timestamptz, p_urgent boolean, p_criterion text,
  p_inspection uuid, p_lot uuid, p_point uuid, p_quantity numeric, p_successor uuid, p_document uuid, p_recurrence uuid)
returns text language plpgsql security definer set search_path = '' as $$
declare v_id uuid := gen_random_uuid(); v_ref text := app.next_ref('defect', 'LC-NC', 5); v_lead uuid; v_pm uuid; v_who uuid;
begin
  select pm_id into v_pm from public.projects where id = p_project;
  select owner_id into v_lead from public.work_packages where id = p_package;
  if v_lead is null or not app.person_is_active(v_lead) then v_lead := v_pm; end if;
  if v_lead is null then select min(x::text)::uuid into v_lead from app.people_with_role('MGT') x; end if;
  insert into public.defects (id, ref, project_id, package_id, title, observation, location, observed_at, urgent, criterion, inspection_id, lot_id, point_id, quantity, successor_id, document_id, recurrence_of, reporter_id, lead_id)
  values (v_id, v_ref, p_project, p_package, p_title, p_observation, p_location, coalesce(p_at, now()), p_urgent, p_criterion, p_inspection, p_lot, p_point, p_quantity, p_successor, p_document, p_recurrence, p_actor, v_lead);
  if p_document is not null then perform app.eng_link(p_actor, p_document, (select current_revision_id from public.documents where id = p_document), 'defect', v_id); end if;
  for v_who in select v_lead union select v_pm where p_urgent loop
    perform app.notify(v_who, case when p_urgent then 'alert' else 'action' end, case when p_urgent then 'Urgent site problem reported' else 'A defect needs containment' end, p_title, 'defect', v_id, v_ref, 'contain', 'defect:' || v_id::text || ':' || v_who::text);
  end loop;
  perform app.log_event(p_actor, 'E10', 'defect', v_id, v_ref, p_project, null, 'reported', null, null, jsonb_build_object('location', p_location, 'inspection_id', p_inspection, 'urgent', p_urgent));
  return v_ref;
end $$;

-- ACT.E10: any employee may report, on any active project they can see.
create or replace function app.op_defect_report(p_actor uuid, p jsonb)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare v_project uuid := app.j_uuid(p, 'project_id'); n public.install_points; o public.defects; v_ref text; v_doc uuid := app.j_uuid(p, 'document_id'); d public.defects; v_at timestamptz := coalesce(app.j_ts(p, 'observed_at'), now()); v_pack uuid := app.j_uuid(p, 'package_id');
begin
  perform app.require_fields(p, 'project_id', 'title', 'observation', 'location');
  if not app.person_can_read_project(p_actor, v_project) and not app.person_works_on(p_actor, v_project) then perform app.fail('not_found', 'This item is unavailable.'); end if;
  if v_at > now() + interval '5 minutes' then perform app.fail('invalid_input', 'The time observed cannot be in the future.'); end if;
  if app.j_uuid(p, 'point_id') is not null then
    select * into n from public.install_points where id = app.j_uuid(p, 'point_id') and project_id = v_project for update;
    if not found then perform app.fail('invalid_input', 'Choose a position of this project.'); end if;
    v_pack := n.package_id;
  end if;
  if app.j_uuid(p, 'recurrence_of') is not null then
    select * into o from public.defects where id = app.j_uuid(p, 'recurrence_of') and project_id = v_project;
    if not found or app.defect_open(o.state) then perform app.fail('invalid_input', 'A recurrence refers to a closed defect of this project.'); end if;
    v_pack := coalesce(v_pack, o.package_id);
  end if;
  if app.j_uuid(p, 'lot_id') is not null and not exists (select 1 from public.production_lots where id = app.j_uuid(p, 'lot_id') and project_id = v_project) then perform app.fail('invalid_input', 'Choose a lot of this project.'); end if;
  if app.j_uuid(p, 'successor_id') is not null and not exists (select 1 from public.activities where id = app.j_uuid(p, 'successor_id') and project_id = v_project) then perform app.fail('invalid_input', 'Choose an activity of this project.'); end if;
  perform app.eng_package(v_pack, v_project); perform app.eng_evidence(p_actor, v_doc, v_project);
  v_ref := app.defect_open_case(p_actor, v_project, v_pack, btrim(p ->> 'title'), btrim(p ->> 'observation'), btrim(p ->> 'location'), v_at, app.j_bool(p, 'urgent', false), app.j_text(p, 'criterion'), null,
    app.j_uuid(p, 'lot_id'), coalesce(n.id, o.point_id), app.j_num(p, 'quantity'), app.j_uuid(p, 'successor_id'), v_doc, o.id);
  select * into d from public.defects where ref = v_ref;
  return jsonb_build_object('defect_id', d.id, 'ref', d.ref, 'lead', app.person_name(d.lead_id));
end $$;

create or replace function app.defect_lock(p_actor uuid, p_id uuid, p_lead boolean)
returns public.defects language plpgsql security definer set search_path = '' as $$
declare d public.defects;
begin
  select * into d from public.defects where id = p_id for update;
  if not found or not (app.person_can_read_project(p_actor, d.project_id) or app.person_in_quality(p_actor, 'defect', d.id)) then perform app.fail('not_found', 'This item is unavailable.'); end if;
  if p_lead and not (d.lead_id is not distinct from p_actor or app.person_manages_project(p_actor, d.project_id) or app.is_authority_holder(p_actor, 'TEC', d.project_id)) then
    perform app.fail('forbidden', 'Only the responsible lead, the project owner or the technical authority can do this.');
  end if;
  return d;
end $$;

create or replace function app.op_defect_contain(p_actor uuid, p jsonb)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare d public.defects; v_lead uuid; v_suc uuid := app.j_uuid(p, 'successor_id'); v_class text := app.j_text(p, 'cause_class');
begin
  perform app.require_fields(p, 'defect_id', 'containment');
  d := app.defect_lock(p_actor, app.j_uuid(p, 'defect_id'), true);
  if d.state not in ('reported', 'contained', 'correcting', 'ready') then perform app.fail('invalid_transition', 'This defect is closed.'); end if;
  if v_suc is not null and not exists (select 1 from public.activities where id = v_suc and project_id = d.project_id) then perform app.fail('invalid_input', 'Choose an activity of this project.'); end if;
  if not p ? 'successor_id' then v_suc := d.successor_id; end if;
  -- a hold already in place is not lifted by editing the case
  if d.successor_id is not null and v_suc is distinct from d.successor_id and not app.person_checks_work(p_actor, d.project_id) then perform app.fail('forbidden', 'Only a reviewer or the technical authority can change which work is held.'); end if;
  v_lead := app.eng_person(coalesce(app.j_uuid(p, 'lead_id'), d.lead_id), 'responsible lead');
  if v_class is not null and v_class not in ('internal_error', 'supplier_defect', 'client_instruction', 'design_clarification', 'changed_scope') then perform app.fail('invalid_input', 'Choose the cause.'); end if;
  update public.defects set state = case when state = 'reported' then 'contained' else state end, containment = btrim(p ->> 'containment'), extent = app.j_text(p, 'extent'), cause = app.j_text(p, 'cause'), cause_class = v_class,
    schedule_effect = app.j_text(p, 'schedule_effect'), successor_id = v_suc, commercial_event = commercial_event or app.j_bool(p, 'commercial_event', false), lead_id = v_lead where id = d.id;
  perform app.close_inbox('defect', d.id, 'contain');
  if v_lead <> d.lead_id then perform app.notify(v_lead, 'action', 'You lead a defect', d.title, 'defect', d.id, d.ref, 'contain', 'defect-lead:' || d.id::text || ':' || v_lead::text); end if;
  if (app.j_bool(p, 'commercial_event', false) or v_class in ('client_instruction', 'changed_scope', 'supplier_defect')) and not d.commercial_event then
    perform app.notify((select pm_id from public.projects where id = d.project_id), 'action', 'A defect may have a commercial side', 'Check recovery from the supplier or the contract notice period. ' || d.ref || ' stays the one reference for the event.', 'defect', d.id, d.ref, 'commercial', 'defect-commercial:' || d.id::text);
    update public.defects set commercial_event = true where id = d.id;
  end if;
  perform app.log_event(p_actor, 'EN13.CONTAIN', 'defect', d.id, d.ref, d.project_id, d.state, case when d.state = 'reported' then 'contained' else d.state end, null, null, jsonb_build_object('containment', p ->> 'containment', 'cause_class', v_class, 'extent', p ->> 'extent'));
  return jsonb_build_object('defect_id', d.id);
end $$;

create or replace function app.op_defect_assign(p_actor uuid, p jsonb)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare d public.defects; v_owner uuid; v_ver uuid; v_task uuid; v_round int; v_disp text := p ->> 'disposition'; v_reviewer uuid;
begin
  perform app.require_fields(p, 'defect_id', 'disposition', 'owner_id', 'verifier_id', 'due_at', 'instructions');
  d := app.defect_lock(p_actor, app.j_uuid(p, 'defect_id'), true);
  perform app.eng_project(d.project_id);
  if d.state <> 'contained' then perform app.fail('invalid_transition', case d.state when 'reported' then 'State the affected scope first.' when 'correcting' then 'A correction is already in progress.' when 'ready' then 'The correction is waiting for reinspection.' else 'This defect is closed.' end); end if;
  if v_disp not in ('correction', 'rework', 'repair', 'replacement', 'rejection') then perform app.fail('invalid_input', 'Choose what will be done. A concession is requested separately.'); end if;
  if v_disp = 'rejection' and d.lot_id is null then perform app.fail('invalid_input', 'Only units of a lot can be rejected. Choose how this work is corrected.'); end if;
  v_owner := app.eng_person(app.j_uuid(p, 'owner_id'), 'the person who corrects it');
  v_ver := app.eng_person(app.j_uuid(p, 'verifier_id'), 'the verifier');
  if v_ver = v_owner or v_ver = p_actor or not app.person_checks_work(v_ver, d.project_id) then perform app.fail('authority_conflict', 'The verifier must hold the reviewer role or the technical authority, and be independent of the correction.'); end if;
  select coalesce(max(round), 0) + 1 into v_round from public.defect_corrections where defect_id = d.id;
  v_reviewer := case when p_actor <> v_owner then p_actor when (select pm_id from public.projects where id = d.project_id) <> v_owner then (select pm_id from public.projects where id = d.project_id) end;
  v_task := app.eng_task(d.project_id, d.package_id, p_actor, v_owner, v_reviewer, 'Correct ' || d.ref || ': ' || d.title, 'The defect is corrected and ready for independent reinspection.',
    btrim(p ->> 'instructions'), app.j_ts(p, 'due_at'), 'defect:' || d.id::text || ':' || v_round::text);
  insert into public.defect_corrections (defect_id, round, disposition, instructions, task_id, created_by) values (d.id, v_round, v_disp, btrim(p ->> 'instructions'), v_task, p_actor);
  update public.defects set state = 'correcting', disposition = v_disp, verifier_id = v_ver where id = d.id;
  perform app.log_event(p_actor, 'EN13.ASSIGN', 'defect', d.id, d.ref, d.project_id, d.state, 'correcting', v_round, null, jsonb_build_object('disposition', v_disp, 'task_id', v_task, 'owner', app.person_name(v_owner), 'verifier', app.person_name(v_ver)));
  return jsonb_build_object('defect_id', d.id, 'task_id', v_task, 'state', 'correcting');
end $$;

-- EQ15: closing the corrective task makes the defect ready for reinspection. It never closes the defect.
create or replace function app.follow_defect_task()
returns trigger language plpgsql security definer set search_path = '' as $$
declare c public.defect_corrections; d public.defects;
begin
  if new.state = old.state or new.state not in ('closed', 'cancelled') then return null; end if;
  select * into c from public.defect_corrections where task_id = new.id and state = 'open' for update;
  if not found then return null; end if;
  select * into d from public.defects where id = c.defect_id for update;
  update public.defect_corrections set state = case new.state when 'closed' then 'ready' else 'cancelled' end where id = c.id;
  if d.state <> 'correcting' then return null; end if;
  update public.defects set state = case new.state when 'closed' then 'ready' else 'contained' end where id = d.id;
  if new.state = 'closed' then
    perform app.notify(d.verifier_id, 'action', 'A corrected defect needs your reinspection', d.title, 'defect', d.id, d.ref, 'verify', 'defect-verify:' || c.id::text);
  else
    perform app.notify(d.lead_id, 'action', 'A correction was cancelled. The defect is still open', d.title, 'defect', d.id, d.ref, 'contain', 'defect-cancelled:' || c.id::text);
  end if;
  perform app.log_event(coalesce(app.current_actor(), app.bot_id()), case new.state when 'closed' then 'EN13.READY' else 'EN13.CORRECTION_CANCELLED' end, 'defect', d.id, d.ref, d.project_id, 'correcting', case new.state when 'closed' then 'ready' else 'contained' end, c.round);
  return null;
end $$;
create trigger tasks_follow_defect after update of state on public.tasks for each row execute function app.follow_defect_task();

create or replace function app.defect_retest_failed(p_defect uuid, p_inspection uuid, p_actor uuid, p_note text)
returns void language plpgsql security definer set search_path = '' as $$
declare d public.defects;
begin
  select * into d from public.defects where id = p_defect for update;
  update public.defect_corrections set state = 'failed', inspection_id = p_inspection, note = p_note, decided_by = p_actor, decided_at = now() where defect_id = d.id and state = 'ready';
  update public.defects set state = 'contained' where id = d.id;
  perform app.close_inbox('defect', d.id, 'verify');
  perform app.notify(d.lead_id, 'action', 'A correction failed reinspection', coalesce(p_note, d.title), 'defect', d.id, d.ref, 'contain', 'defect-failed:' || d.id::text || ':' || now()::text);
  perform app.log_event(p_actor, 'E11.FAIL', 'defect', d.id, d.ref, d.project_id, 'ready', 'contained', null, p_note, jsonb_build_object('inspection_id', p_inspection));
end $$;

-- ACT.E11: independent reinspection. A failed inspection closes only on a passed retest of the same check.
create or replace function app.op_defect_verify(p_actor uuid, p jsonb)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare d public.defects; v_out text := p ->> 'outcome'; r public.inspections; v_doc uuid := app.j_uuid(p, 'document_id'); v_rev uuid;
begin
  perform app.require_fields(p, 'defect_id', 'outcome', 'note');
  d := app.defect_lock(p_actor, app.j_uuid(p, 'defect_id'), false);
  if d.state <> 'ready' then perform app.fail('invalid_transition', case when d.state in ('closed', 'no_defect') then 'This defect is closed.' else 'The correction is not finished yet.' end); end if;
  if d.verifier_id is distinct from p_actor then perform app.fail('forbidden', 'This defect is verified by ' || app.person_name(d.verifier_id) || '.'); end if;
  if not app.person_checks_work(p_actor, d.project_id) then perform app.fail('forbidden', 'You no longer hold the reviewer role. The project owner names another verifier.'); end if;
  if exists (select 1 from public.defect_corrections c join public.tasks t on t.id = c.task_id where c.defect_id = d.id and (t.owner_id = p_actor or exists (select 1 from public.task_submissions s where s.task_id = t.id and s.submitted_by = p_actor))) then
    perform app.fail('authority_conflict', 'You worked on this correction. Someone else must verify it.');
  end if;
  v_rev := app.eng_evidence(p_actor, v_doc, d.project_id);
  if v_out = 'fail' then
    perform app.defect_retest_failed(d.id, null, p_actor, btrim(p ->> 'note'));
    return jsonb_build_object('defect_id', d.id, 'state', 'contained');
  elsif v_out <> 'accept' then perform app.fail('invalid_input', 'Choose accept or fail.'); end if;
  if d.inspection_id is not null and d.disposition <> 'rejection' then
    select x.* into r from public.inspections x where x.retest_of_id = d.inspection_id and x.state = 'resolved' and (x.result = 'accepted' or d.point_id = any (x.accepted_point_ids)) order by x.attempt desc limit 1;
    if not found then perform app.fail('missing_evidence', 'The failed check has not passed a retest yet. Request and decide the retest first.'); end if;
    if app.defect_held_left(d) > 0 then perform app.fail('policy_hold', 'Some held units have not been inspected again yet.'); end if;
  elsif v_doc is null then perform app.fail('missing_evidence', 'Attach the reinspection evidence.'); end if;
  update public.defect_corrections set state = 'accepted', inspection_id = r.id, document_id = v_doc, note = btrim(p ->> 'note'), decided_by = p_actor, decided_at = now() where defect_id = d.id and state = 'ready';
  perform app.eng_link(p_actor, v_doc, v_rev, 'defect', d.id);
  perform app.defect_close(d.id, p_actor, 'closed', btrim(p ->> 'note'), app.j_text(p, 'preventive'), 'E11.CLOSE');
  return jsonb_build_object('defect_id', d.id, 'state', 'closed');
end $$;

create or replace function app.defect_close(p_defect uuid, p_actor uuid, p_state text, p_note text, p_preventive text, p_action text)
returns void language plpgsql security definer set search_path = '' as $$
declare d public.defects; v_who uuid;
begin
  select * into d from public.defects where id = p_defect for update;
  update public.defects set state = p_state, closed_at = now(), closed_by = p_actor, close_note = p_note, preventive = p_preventive where id = d.id;
  -- only this restriction is lifted. The position goes back to verification with its other checks intact.
  if d.point_id is not null and not exists (select 1 from public.defects x where x.point_id = d.point_id and x.id <> d.id and app.defect_open(x.state)) then
    update public.install_points set state = 'reported' where id = d.point_id and state = 'failed' and installation_id is not null;
  end if;
  perform app.close_inbox('defect', d.id);
  for v_who in select distinct x from unnest(array[d.lead_id, d.reporter_id]) x where x <> p_actor loop
    perform app.notify(v_who, 'info', 'A defect was closed', d.title, 'defect', d.id, d.ref, 'outcome', 'defect-closed:' || d.id::text || ':' || v_who::text);
  end loop;
  perform app.log_event(p_actor, p_action, 'defect', d.id, d.ref, d.project_id, d.state, p_state, null, p_note, jsonb_build_object('preventive', p_preventive));
end $$;

create or replace function app.op_defect_dismiss(p_actor uuid, p jsonb)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare d public.defects;
begin
  perform app.require_fields(p, 'defect_id', 'note');
  d := app.defect_lock(p_actor, app.j_uuid(p, 'defect_id'), false);
  if d.state not in ('reported', 'contained') then perform app.fail('invalid_transition', 'Work on this defect has started. Close it through reinspection.'); end if;
  if d.inspection_id is not null then perform app.fail('policy_hold', 'This defect comes from a failed inspection. It closes only through a retest or an approved concession.'); end if;
  if not app.person_checks_work(p_actor, d.project_id) or p_actor in (d.reporter_id, d.lead_id) then perform app.fail('forbidden', 'An independent reviewer decides that there is no defect.'); end if;
  perform app.defect_close(d.id, p_actor, 'no_defect', btrim(p ->> 'note'), null, 'E11.NO_DEFECT');      -- the observation is kept
  return jsonb_build_object('defect_id', d.id, 'state', 'no_defect');
end $$;

create or replace function app.op_defect_set_verifier(p_actor uuid, p jsonb)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare d public.defects; v_new uuid;
begin
  perform app.require_fields(p, 'defect_id', 'verifier_id', 'reason');
  d := app.defect_lock(p_actor, app.j_uuid(p, 'defect_id'), true);
  if d.state not in ('correcting', 'ready') then perform app.fail('invalid_transition', 'No reinspection is waiting.'); end if;
  v_new := app.eng_person(app.j_uuid(p, 'verifier_id'), 'the verifier');
  if v_new = p_actor or not app.person_checks_work(v_new, d.project_id) or exists (select 1 from public.defect_corrections c join public.tasks t on t.id = c.task_id where c.defect_id = d.id and t.owner_id = v_new) then
    perform app.fail('authority_conflict', 'The verifier must hold the reviewer role or the technical authority, and be independent of the correction.');
  end if;
  update public.defects set verifier_id = v_new where id = d.id;
  perform app.close_inbox('defect', d.id, 'verify');
  if d.state = 'ready' then perform app.notify(v_new, 'action', 'A corrected defect needs your reinspection', d.title, 'defect', d.id, d.ref, 'verify', 'defect-verify:' || d.id::text || ':' || v_new::text); end if;
  perform app.log_event(p_actor, 'EN13.VERIFIER', 'defect', d.id, d.ref, d.project_id, null, null, null, p ->> 'reason', jsonb_build_object('from', app.person_name(d.verifier_id), 'to', app.person_name(v_new)));
  return jsonb_build_object('defect_id', d.id);
end $$;

-- A concession needs the technical, commercial and external approvals. The criterion itself never changes.
create or replace function app.op_defect_request_concession(p_actor uuid, p jsonb)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare d public.defects; v_doc uuid := app.j_uuid(p, 'document_id'); v_rev uuid; v_request uuid;
begin
  perform app.require_fields(p, 'defect_id', 'document_id', 'note');
  d := app.defect_lock(p_actor, app.j_uuid(p, 'defect_id'), true);
  if d.state <> 'contained' then perform app.fail('invalid_transition', 'A concession is requested once the affected scope is stated and no correction is running.'); end if;
  v_rev := app.eng_evidence(p_actor, v_doc, d.project_id);
  update public.defects set state = 'concession', disposition = 'concession', concession_document_id = v_doc, concession_note = btrim(p ->> 'note') where id = d.id;
  perform app.eng_link(p_actor, v_doc, v_rev, 'defect', d.id);
  v_request := app.open_approval(p_actor, 'E11', 'defect', d.id, d.ref, 1, d.project_id, 'Concession: ' || d.ref || ' ' || d.title, jsonb_build_object('note', btrim(p ->> 'note'), 'document_id', v_doc, 'revision_id', v_rev),
    jsonb_build_array(jsonb_build_object('requirement', 'TEC', 'seq', 1, 'label', 'Technical concession'), jsonb_build_object('requirement', 'FIN', 'seq', 1, 'label', 'Commercial concession')));
  perform app.log_event(p_actor, 'EN13.CONCESSION', 'defect', d.id, d.ref, d.project_id, 'contained', 'concession', null, p ->> 'note');
  return jsonb_build_object('defect_id', d.id, 'request_id', v_request);
end $$;

create or replace function app.defect_apply_concession(r public.approval_requests, p_actor uuid, p_outcome text, p_reason text)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare d public.defects; n public.install_points;
begin
  select * into d from public.defects where id = r.subject_id for update;
  if d.state <> 'concession' then perform app.fail('stale_version', 'This concession is no longer open.'); end if;
  if p_outcome = 'approve' then
    perform app.defect_close(d.id, p_actor, 'closed', 'Accepted under concession. ' || d.concession_note, null, 'E11.CONCESSION');
  else
    update public.defects set state = 'contained', disposition = null where id = d.id;
    perform app.notify(d.lead_id, 'action', 'A concession was not granted', coalesce(p_reason, d.title), 'defect', d.id, d.ref, 'contain', 'concession:' || r.id::text);
    perform app.log_event(p_actor, 'EN13.CONCESSION_REFUSED', 'defect', d.id, d.ref, d.project_id, 'concession', 'contained', null, p_reason);
  end if;
  return jsonb_build_object('defect_id', d.id);
end $$;

-- p.16: a residual item needs the client's formal agreement before the section can be handed over with it.
create or replace function app.op_defect_agree_residual(p_actor uuid, p jsonb)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare d public.defects; v_doc uuid := app.j_uuid(p, 'document_id'); v_rev uuid;
begin
  perform app.require_fields(p, 'defect_id', 'document_id', 'note');
  d := app.defect_lock(p_actor, app.j_uuid(p, 'defect_id'), false); perform app.eng_manager(p_actor, d.project_id);
  if not app.defect_open(d.state) then perform app.fail('invalid_transition', 'This defect is closed.'); end if;
  v_rev := app.eng_evidence(p_actor, v_doc, d.project_id);
  update public.defects set residual_document_id = v_doc, residual_note = btrim(p ->> 'note') where id = d.id;
  perform app.eng_link(p_actor, v_doc, v_rev, 'defect', d.id);
  perform app.log_event(p_actor, 'EN13.RESIDUAL', 'defect', d.id, d.ref, d.project_id, null, null, null, p ->> 'note');
  return jsonb_build_object('defect_id', d.id);
end $$;

-- ---------------------------------------------------------------------------------------------
-- EN10 Installation
-- ---------------------------------------------------------------------------------------------
create or replace function app.op_front_save(p_actor uuid, p jsonb)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare f public.work_fronts; w public.work_packages; v_id uuid := app.j_uuid(p, 'front_id'); v_act uuid := app.j_uuid(p, 'activity_id'); v_docs uuid[];
begin
  if v_id is not null then
    select * into f from public.work_fronts where id = v_id for update;
    if not found then perform app.fail('not_found', 'This item is unavailable.'); end if;
    if f.location <> btrim(p ->> 'location') and exists (select 1 from public.install_points where front_id = f.id and state <> 'open') then perform app.fail('policy_hold', 'Work was already recorded here. Open another work front for a different place.'); end if;
  end if;
  perform app.require_fields(p, 'name', 'location', 'lead_id');
  select * into w from public.work_packages where id = coalesce(f.package_id, app.j_uuid(p, 'package_id')) and state <> 'cancelled';
  if not found then perform app.fail('missing_fields', 'Choose the work package.'); end if;
  perform app.eng_project(w.project_id); perform app.eng_manager(p_actor, w.project_id);
  if v_act is not null and not exists (select 1 from public.activities where id = v_act and package_id = w.id) then perform app.fail('invalid_input', 'Choose an activity of this package.'); end if;
  select coalesce(array_agg(distinct x::uuid), '{}') into v_docs from jsonb_array_elements_text(case jsonb_typeof(p -> 'document_ids') when 'array' then p -> 'document_ids' else '[]'::jsonb end) x where x <> '';
  if exists (select 1 from unnest(v_docs) x where not exists (select 1 from public.documents d where d.id = x and d.project_id = w.project_id)) then perform app.fail('invalid_input', 'Choose documents of this project.'); end if;
  if f.id is null then
    insert into public.work_fronts (ref, project_id, package_id, activity_id, name, location, lead_id, crew, created_by)
    values (app.next_ref('work_front', 'LC-WF', 5), w.project_id, w.id, v_act, btrim(p ->> 'name'), btrim(p ->> 'location'), app.eng_person(app.j_uuid(p, 'lead_id'), 'crew lead'), app.j_text(p, 'crew'), p_actor) returning * into f;
  else
    update public.work_fronts set activity_id = v_act, name = btrim(p ->> 'name'), location = btrim(p ->> 'location'), lead_id = app.eng_person(app.j_uuid(p, 'lead_id'), 'crew lead'), crew = app.j_text(p, 'crew') where id = f.id returning * into f;
  end if;
  delete from public.work_front_documents where front_id = f.id and not document_id = any (v_docs);
  insert into public.work_front_documents (front_id, document_id, added_by) select f.id, x, p_actor from unnest(v_docs) x on conflict do nothing;
  perform app.log_event(p_actor, 'EN10.FRONT', 'work_front', f.id, f.ref, f.project_id, null, f.state, null, null, jsonb_build_object('location', f.location, 'documents', cardinality(v_docs)));
  return jsonb_build_object('front_id', f.id, 'ref', f.ref);
end $$;

create or replace function app.op_front_add_check(p_actor uuid, p jsonb)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare f public.work_fronts; v_owner uuid; v_id uuid := gen_random_uuid();
begin
  perform app.require_fields(p, 'front_id', 'title', 'owner_id');
  select * into f from public.work_fronts where id = app.j_uuid(p, 'front_id');
  if not found then perform app.fail('not_found', 'This item is unavailable.'); end if;
  if f.lead_id <> p_actor then perform app.eng_manager(p_actor, f.project_id); end if;
  v_owner := app.eng_person(app.j_uuid(p, 'owner_id'), 'the person who confirms it');
  insert into public.work_front_checks (id, front_id, title, owner_id, need_by, created_by) values (v_id, f.id, btrim(p ->> 'title'), v_owner, app.j_date(p, 'need_by'), p_actor);
  perform app.notify(v_owner, 'action', 'A work front waits for your confirmation', btrim(p ->> 'title'), 'work_front', f.id, f.ref, 'check:' || v_id::text, 'front-check:' || v_id::text, app.j_date(p, 'need_by')::timestamptz);
  perform app.log_event(p_actor, 'EN10.CHECK_ADD', 'work_front', f.id, f.ref, f.project_id, null, null, null, null, jsonb_build_object('title', p ->> 'title', 'owner', app.person_name(v_owner)));
  return jsonb_build_object('check_id', v_id);
end $$;

create or replace function app.op_front_confirm_check(p_actor uuid, p jsonb)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare c public.work_front_checks; f public.work_fronts; v_doc uuid := app.j_uuid(p, 'document_id'); v boolean := app.j_bool(p, 'withdraw', false);
begin
  perform app.require_fields(p, 'check_id', 'note');
  select * into c from public.work_front_checks where id = app.j_uuid(p, 'check_id') for update;
  if not found then perform app.fail('not_found', 'This item is unavailable.'); end if;
  select * into f from public.work_fronts where id = c.front_id;
  if c.owner_id is distinct from p_actor and not (v and app.person_manages_project(p_actor, f.project_id)) then perform app.fail('forbidden', 'This is confirmed by ' || app.person_name(c.owner_id) || '.'); end if;
  if (c.state = 'confirmed') <> v then perform app.fail('invalid_transition', 'This was already recorded.'); end if;
  perform app.eng_evidence(p_actor, v_doc, f.project_id);
  update public.work_front_checks set state = case when v then 'open' else 'confirmed' end, document_id = coalesce(v_doc, document_id), note = btrim(p ->> 'note'), confirmed_by = case when not v then p_actor end, confirmed_at = case when not v then now() end where id = c.id;
  perform app.close_inbox('work_front', f.id, 'check:' || c.id::text);
  perform app.log_event(p_actor, case when v then 'EN10.CHECK_WITHDRAWN' else 'EN10.CHECK' end, 'work_front', f.id, f.ref, f.project_id, null, null, null, p ->> 'note', jsonb_build_object('title', c.title));
  return jsonb_build_object('check_id', c.id);
end $$;

create or replace function app.op_front_close(p_actor uuid, p jsonb)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare f public.work_fronts; v boolean := app.j_bool(p, 'reopen', false);
begin
  perform app.require_fields(p, 'front_id', 'reason');
  select * into f from public.work_fronts where id = app.j_uuid(p, 'front_id') for update;
  if not found then perform app.fail('not_found', 'This item is unavailable.'); end if;
  perform app.eng_manager(p_actor, f.project_id);
  if (f.state = 'closed') <> v then perform app.fail('invalid_transition', 'This was already recorded.'); end if;
  update public.work_fronts set state = case when v then 'open' else 'closed' end where id = f.id;
  perform app.log_event(p_actor, 'EN10.FRONT_STATE', 'work_front', f.id, f.ref, f.project_id, f.state, case when v then 'open' else 'closed' end, null, p ->> 'reason');
  return jsonb_build_object('front_id', f.id);
end $$;

create or replace function app.op_front_add_points(p_actor uuid, p jsonb)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare f public.work_fronts; w public.work_packages; v_n int := app.j_num(p, 'count')::int; v_from int := coalesce(app.j_num(p, 'first_number'), 1)::int; v_have int; v_sub uuid := app.j_uuid(p, 'submittal_id'); v_pre text := btrim(p ->> 'prefix');
begin
  perform app.require_fields(p, 'front_id', 'prefix', 'count', 'item');
  select * into f from public.work_fronts where id = app.j_uuid(p, 'front_id');
  if not found then perform app.fail('not_found', 'This item is unavailable.'); end if;
  perform app.eng_project(f.project_id); perform app.eng_manager(p_actor, f.project_id);
  select * into w from public.work_packages where id = f.package_id for update;
  if v_n is null or v_n < 1 or v_n > 500 or v_from < 0 then perform app.fail('invalid_input', 'Add between 1 and 500 positions at a time.'); end if;
  if v_sub is not null and not exists (select 1 from public.submittals where id = v_sub and project_id = f.project_id) then perform app.fail('invalid_input', 'Choose a submittal of this project.'); end if;
  if w.measurement <> 'quantity' then perform app.fail('policy_hold', 'Positions need a package measured by quantity.'); end if;
  select count(*) into v_have from public.install_points where package_id = w.id;
  if v_have = 0 and w.progress_source <> 'points' then
    if w.accepted_quantity > 0 then perform app.fail('policy_hold', 'Work was already accepted on this package by quantity. Counting positions as well would count it twice.'); end if;
    update public.work_packages set progress_source = 'points' where id = w.id;
  end if;
  if v_have + v_n > w.baseline_quantity then
    perform app.fail('policy_hold', 'Package ' || w.code || ' has ' || app.num_text(w.baseline_quantity) || ' approved positions and ' || v_have || ' are already defined. More need an approved change.');
  end if;
  if exists (select 1 from public.install_points n where n.package_id = w.id and lower(n.code) in (select lower(v_pre || g) from generate_series(v_from, v_from + v_n - 1) g)) then perform app.fail('duplicate', 'Some of these position names already exist.'); end if;
  insert into public.install_points (project_id, package_id, front_id, code, item, submittal_id, created_by)
  select f.project_id, w.id, f.id, v_pre || g, btrim(p ->> 'item'), v_sub, p_actor from generate_series(v_from, v_from + v_n - 1) g;
  perform app.log_event(p_actor, 'EN10.POINTS', 'work_front', f.id, f.ref, f.project_id, null, null, null, null, jsonb_build_object('added', v_n, 'item', p ->> 'item'));
  return jsonb_build_object('front_id', f.id, 'added', v_n);
end $$;

-- Accepted progress is always the count of accepted positions, so nothing can be added twice (EQ16, EQ17).
create or replace function app.recount_points(p_package uuid, p_actor uuid, p_why text)
returns void language plpgsql security definer set search_path = '' as $$
declare w public.work_packages; v numeric;
begin
  select * into w from public.work_packages where id = p_package for update;
  if w.progress_source <> 'points' then return; end if;
  select count(*) into v from public.install_points where package_id = w.id and state = 'accepted';
  if v = w.accepted_quantity then return; end if;
  update public.work_packages set accepted_quantity = v where id = w.id;
  update public.projects set last_verified_update_at = now() where id = w.project_id;
  perform app.log_event(p_actor, case when v > w.accepted_quantity then 'PROGRESS.ACCEPT' else 'PROGRESS.REVERSE' end, 'project', w.project_id, null, w.project_id, null, null, w.baseline_revision, p_why,
    jsonb_build_object('package_id', w.id, 'package', w.code, 'quantity_accepted', v - w.accepted_quantity, 'cumulative_quantity', v));
end $$;

create or replace function app.lot_installed(p_lot uuid)
returns numeric language sql stable security definer set search_path = '' as $$ select count(*)::numeric from public.installations where lot_id = p_lot and removed_at is null $$;

create or replace function app.op_install_record(p_actor uuid, p jsonb)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare
  f public.work_fronts; o public.production_lots; n public.install_points; v jsonb; v_ids uuid[]; v_ser text[]; v_doc uuid := app.j_uuid(p, 'document_id'); v_issues uuid[]; v_free numeric; v_x uuid; v_k int := 0; v_on date := coalesce(app.j_date(p, 'installed_on'), app.business_date()); v_new uuid; v_busy text; v_pm uuid; v_old uuid;
begin
  perform app.require_fields(p, 'front_id', 'point_ids');
  select * into f from public.work_fronts where id = app.j_uuid(p, 'front_id') for update;
  if not found then perform app.fail('not_found', 'This item is unavailable.'); end if;
  perform app.eng_member(p_actor, f.project_id);
  select coalesce(array_agg(distinct x::uuid), '{}') into v_ids from jsonb_array_elements_text(case jsonb_typeof(p -> 'point_ids') when 'array' then p -> 'point_ids' else '[]'::jsonb end) x where x <> '';
  if v_ids = '{}' then perform app.fail('missing_fields', 'Choose the positions that were fitted.'); end if;
  if exists (select 1 from unnest(v_ids) x where not exists (select 1 from public.install_points z where z.id = x and z.front_id = f.id)) then perform app.fail('invalid_input', 'Choose positions of this work front.'); end if;
  select string_agg(z.code, ', ' order by z.code) into v_busy from public.install_points z where z.id = any (v_ids) and z.state <> 'open';
  if v_busy is not null then perform app.fail('duplicate', 'Already recorded as fitted: ' || v_busy || '. Nothing was added.'); end if;
  v := app.front_blockers(f.id);
  if jsonb_array_length(v) > 0 then perform app.fail('blocked_dependency', 'Work here is not released. ' || app.blocker_text(v) || '.'); end if;
  if v_on > app.business_date() then perform app.fail('invalid_input', 'Work cannot be dated in the future.'); end if;
  perform app.eng_evidence(p_actor, v_doc, f.project_id);
  -- the screen sends a list, one serial for each position in code order; pasted text is split
  if jsonb_typeof(p -> 'serials') = 'array' then
    select array_agg(btrim(s) order by ord) into v_ser from jsonb_array_elements_text(p -> 'serials') with ordinality r(s, ord) where btrim(s) <> '';
  else
    select array_agg(btrim(s) order by ord) into v_ser from regexp_split_to_table(coalesce(p ->> 'serials', ''), E'[\\n,;]+') with ordinality r(s, ord) where btrim(s) <> '';
  end if;
  if v_ser is not null and cardinality(v_ser) <> cardinality(v_ids) then perform app.fail('invalid_input', 'Enter one serial number for each position, or none.'); end if;
  if v_ser is not null and (select count(distinct lower(s)) from unnest(v_ser) s) <> cardinality(v_ser) then perform app.fail('duplicate', 'A serial number appears twice.'); end if;
  if app.j_uuid(p, 'lot_id') is not null then
    select * into o from public.production_lots where id = app.j_uuid(p, 'lot_id') and project_id = f.project_id for update;
    if not found then perform app.fail('invalid_input', 'Choose a lot of this project.'); end if;
    v_free := (app.lot_quantities(o.id, 'receiving') ->> 'accepted')::numeric - app.lot_installed(o.id);
    -- held units and units not yet accepted on site can never be fitted
    if v_free < cardinality(v_ids) then perform app.fail('policy_hold', 'Only ' || app.num_text(greatest(v_free, 0)) || ' accepted ' || o.unit || ' of this lot are available on site.'); end if;
  end if;
  select coalesce(array_agg(app.valid_issue(d.document_id, 'installation', f.location, f.package_id)), '{}') into v_issues from public.work_front_documents d where d.front_id = f.id;
  for v_x in select z.id from public.install_points z where z.id = any (v_ids) order by length(z.code), z.code loop
    v_k := v_k + 1;
    select * into n from public.install_points where id = v_x for update;
    if n.submittal_id is not null and nullif(current_setting('app.stock_issue', true), '') is null and (o.id is null or o.submittal_id is distinct from n.submittal_id) then
      perform app.fail('policy_hold', 'Position ' || n.code || ' needs the approved model. Choose an accepted lot of that model.');
    end if;
    if v_ser is not null and exists (select 1 from public.installations i where i.project_id = f.project_id and i.removed_at is null and lower(i.serial) = lower(v_ser[v_k]) and i.submittal_id is not distinct from n.submittal_id) then
      perform app.fail('duplicate', 'Serial ' || v_ser[v_k] || ' is already installed elsewhere.');
    end if;
    select id into v_old from public.installations where point_id = n.id and removed_at is not null order by removed_at desc limit 1;
    insert into public.installations (project_id, point_id, lot_id, submittal_id, serial, issue_ids, installed_on, crew, document_id, note, replaces_id, recorded_by)
    values (f.project_id, n.id, o.id, n.submittal_id, v_ser[v_k], v_issues, v_on, coalesce(app.j_text(p, 'crew'), f.crew), v_doc, app.j_text(p, 'note'), v_old, p_actor) returning id into v_new;
    update public.install_points set state = 'reported', installation_id = v_new where id = n.id;
  end loop;
  select pm_id into v_pm from public.projects where id = f.project_id;
  if v_pm <> p_actor then perform app.notify(v_pm, 'action', 'Installed work is waiting for verification', f.name || ', ' || f.location, 'work_front', f.id, f.ref, 'verify', 'install:' || v_new::text); end if;
  perform app.log_event(p_actor, 'EN10.RECORD', 'work_front', f.id, f.ref, f.project_id, null, null, null, app.j_text(p, 'note'), jsonb_build_object('positions', v_k, 'lot', o.ref, 'issues', to_jsonb(v_issues)));
  return jsonb_build_object('front_id', f.id, 'recorded', v_k);
end $$;

-- ACT.S09: the project owner or a reviewer verifies. The owner's confirmation then counts it once.
create or replace function app.op_install_verify(p_actor uuid, p jsonb)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare f public.work_fronts; n public.install_points; i public.installations; v_ids uuid[]; v_x uuid; v jsonb; v_out text := p ->> 'outcome'; v_pm boolean; v_done int := 0; v_ref text; v_refs text[] := '{}';
begin
  perform app.require_fields(p, 'front_id', 'point_ids', 'outcome');
  select * into f from public.work_fronts where id = app.j_uuid(p, 'front_id') for update;
  if not found then perform app.fail('not_found', 'This item is unavailable.'); end if;
  v_pm := app.person_manages_project(p_actor, f.project_id);
  if not v_pm and not app.person_checks_work(p_actor, f.project_id) then perform app.fail('forbidden', 'The project owner or a reviewer verifies installed work.'); end if;
  if v_out not in ('accept', 'fail') then perform app.fail('invalid_input', 'Choose accept or fail.'); end if;
  if v_out = 'fail' then perform app.require_fields(p, 'note'); end if;
  select coalesce(array_agg(distinct x::uuid), '{}') into v_ids from jsonb_array_elements_text(case jsonb_typeof(p -> 'point_ids') when 'array' then p -> 'point_ids' else '[]'::jsonb end) x where x <> '';
  if v_ids = '{}' then perform app.fail('missing_fields', 'Choose the positions.'); end if;
  foreach v_x in array v_ids loop
    select * into n from public.install_points where id = v_x and front_id = f.id for update;
    if not found then perform app.fail('invalid_input', 'Choose positions of this work front.'); end if;
    if not (n.state = 'reported' or (n.state = 'verified' and v_pm and v_out = 'accept')) then perform app.fail('invalid_transition', 'Position ' || n.code || ' is not waiting for verification.'); end if;
    select * into i from public.installations where id = n.installation_id for update;
    if i.recorded_by = p_actor then perform app.fail('authority_conflict', 'You recorded position ' || n.code || '. Someone else must verify it.'); end if;
    if v_out = 'accept' then
      v := app.point_blockers(n.id);
      if jsonb_array_length(v) > 0 then perform app.fail('blocked_dependency', 'Position ' || n.code || ' cannot be accepted yet. ' || app.blocker_text(v) || '.'); end if;
      update public.installations set verified_by = coalesce(verified_by, p_actor), verified_at = coalesce(verified_at, now()), accepted_by = case when v_pm then p_actor end, accepted_at = case when v_pm then now() end where id = i.id;
      update public.install_points set state = case when v_pm then 'accepted' else 'verified' end where id = n.id;
    else
      update public.install_points set state = 'failed' where id = n.id;
      v_ref := app.defect_open_case(p_actor, f.project_id, f.package_id, 'Installation not accepted at ' || n.code, btrim(p ->> 'note'), f.location || ', ' || n.code, now(), false, null, null, null, n.id, 1, null, null, null);
      v_refs := v_refs || v_ref;
    end if;
    v_done := v_done + 1;
  end loop;
  perform app.recount_points(f.package_id, p_actor, f.ref);
  if v_out = 'accept' and not v_pm then perform app.notify((select pm_id from public.projects where id = f.project_id), 'action', 'Verified installation is ready to count', f.name, 'work_front', f.id, f.ref, 'verify', 'install-verified:' || f.id::text || ':' || now()::text);
  elsif not exists (select 1 from public.install_points where front_id = f.id and state in ('reported', 'verified')) then perform app.close_inbox('work_front', f.id, 'verify'); end if;
  perform app.log_event(p_actor, 'S09.' || upper(v_out), 'work_front', f.id, f.ref, f.project_id, null, null, null, app.j_text(p, 'note'), jsonb_build_object('positions', v_done, 'counted', v_pm and v_out = 'accept', 'defects', to_jsonb(v_refs)));
  return jsonb_build_object('front_id', f.id, 'positions', v_done, 'counted', v_pm and v_out = 'accept', 'defects', to_jsonb(v_refs));
end $$;

create or replace function app.op_install_remove(p_actor uuid, p jsonb)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare n public.install_points; i public.installations; f public.work_fronts;
begin
  perform app.require_fields(p, 'point_id', 'reason', 'removed_to', 'condition');
  select * into n from public.install_points where id = app.j_uuid(p, 'point_id') for update;
  if not found or n.installation_id is null then perform app.fail('not_found', 'This item is unavailable.'); end if;
  select * into f from public.work_fronts where id = n.front_id;
  if not (app.person_manages_project(p_actor, n.project_id) or f.lead_id is not distinct from p_actor) then perform app.fail('forbidden', 'Only the crew lead or the project owner can record a removal.'); end if;
  select * into i from public.installations where id = n.installation_id for update;
  update public.installations set removed_at = now(), removed_by = p_actor, removal_reason = btrim(p ->> 'reason'), removed_to = btrim(p ->> 'removed_to'), removed_condition = btrim(p ->> 'condition') where id = i.id;
  update public.install_points set state = 'open', installation_id = null where id = n.id;
  perform app.recount_points(n.package_id, p_actor, 'Unit removed at ' || n.code || ': ' || btrim(p ->> 'reason'));
  perform app.log_event(p_actor, 'EN10.REMOVE', 'work_front', f.id, f.ref, f.project_id, n.state, 'open', null, p ->> 'reason', jsonb_build_object('position', n.code, 'serial', i.serial, 'removed_to', p ->> 'removed_to', 'condition', p ->> 'condition'));
  return jsonb_build_object('point_id', n.id, 'front_id', f.id);
end $$;

-- ---------------------------------------------------------------------------------------------
-- EN15 Handover
-- ---------------------------------------------------------------------------------------------
create or replace function app.op_handover_section(p_actor uuid, p jsonb)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare s public.handover_sections; v_project uuid := app.j_uuid(p, 'project_id'); v_id uuid := app.j_uuid(p, 'section_id'); v_pack uuid[];
begin
  if v_id is not null then
    select * into s from public.handover_sections where id = v_id for update;
    if not found then perform app.fail('not_found', 'This item is unavailable.'); end if;
    if s.state <> 'preparing' then perform app.fail('invalid_transition', 'This section is already with the technical authority or accepted.'); end if;
    v_project := s.project_id;
  end if;
  perform app.require_fields(p, 'name', 'package_ids');
  perform app.eng_project(v_project); perform app.eng_manager(p_actor, v_project);
  select coalesce(array_agg(distinct x::uuid), '{}') into v_pack from jsonb_array_elements_text(case jsonb_typeof(p -> 'package_ids') when 'array' then p -> 'package_ids' else '[]'::jsonb end) x where x <> '';
  if v_pack = '{}' or exists (select 1 from unnest(v_pack) x where not exists (select 1 from public.work_packages w where w.id = x and w.project_id = v_project)) then perform app.fail('invalid_input', 'Choose the work packages this section covers.'); end if;
  if s.id is null then
    insert into public.handover_sections (ref, project_id, name, package_ids, required, planned_visit, created_by)
    values (app.next_ref('handover', 'LC-HO', 5), v_project, btrim(p ->> 'name'), v_pack, app.j_bool(p, 'required', true), app.j_date(p, 'planned_visit'), p_actor) returning * into s;
    insert into public.handover_items (section_id, kind, title) values
      (s.id, 'as_built', 'As-built drawings and final configuration'), (s.id, 'manuals', 'Operating and maintenance manuals'), (s.id, 'training', 'Client training and acknowledgment'),
      (s.id, 'spares', 'Spare parts and tools delivered'), (s.id, 'snags', 'Snag list or verified nil return'), (s.id, 'aftercare', 'Warranty terms and service contact');
  else
    update public.handover_sections set name = btrim(p ->> 'name'), package_ids = v_pack, required = app.j_bool(p, 'required', true), planned_visit = app.j_date(p, 'planned_visit') where id = s.id returning * into s;
  end if;
  perform app.log_event(p_actor, 'EN15.SECTION', 'handover_section', s.id, s.ref, v_project, null, s.state, null, null, jsonb_build_object('name', s.name, 'required', s.required));
  return jsonb_build_object('section_id', s.id, 'ref', s.ref);
end $$;

create or replace function app.op_handover_provide(p_actor uuid, p jsonb)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare h public.handover_items; s public.handover_sections; v_doc uuid := app.j_uuid(p, 'document_id'); v_rev uuid; v_na boolean := app.j_bool(p, 'not_applicable', false); d public.documents;
begin
  perform app.require_fields(p, 'item_id');
  select * into h from public.handover_items where id = app.j_uuid(p, 'item_id') for update;
  if not found then perform app.fail('not_found', 'This item is unavailable.'); end if;
  select * into s from public.handover_sections where id = h.section_id;
  perform app.eng_member(p_actor, s.project_id);
  if s.state <> 'preparing' then perform app.fail('invalid_transition', 'The contents of this section are fixed.'); end if;
  if v_na then perform app.require_fields(p, 'note');
  else
    if v_doc is null then perform app.fail('missing_evidence', 'Attach the record for this item, or state why it does not apply.'); end if;
    v_rev := app.eng_evidence(p_actor, v_doc, s.project_id);
    -- the latest design is not an as-built drawing until it was verified as one (p.6)
    if h.kind = 'as_built' then
      select * into d from public.documents where id = v_doc;
      if d.filing_class_code <> 'FILE.A58' and not exists (select 1 from public.document_revisions where id = v_rev and app.use_permits(approved_use, 'as_built')) then perform app.fail('policy_hold', 'File the verified as-built record (A58), or release the drawing as as-built first.'); end if;
    end if;
  end if;
  update public.handover_items set state = 'provided', document_id = v_doc, revision_id = v_rev, note = app.j_text(p, 'note'), provided_by = p_actor, decided_by = null, decided_at = null where id = h.id;
  perform app.log_event(p_actor, 'EN15.PROVIDE', 'handover_section', s.id, s.ref, s.project_id, h.state, 'provided', null, app.j_text(p, 'note'), jsonb_build_object('item', h.title, 'document_id', v_doc, 'not_applicable', v_na));
  return jsonb_build_object('item_id', h.id);
end $$;

create or replace function app.op_handover_check(p_actor uuid, p jsonb)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare h public.handover_items; s public.handover_sections; v text := p ->> 'outcome'; v_state text;
begin
  perform app.require_fields(p, 'item_id', 'outcome');
  select * into h from public.handover_items where id = app.j_uuid(p, 'item_id') for update;
  if not found then perform app.fail('not_found', 'This item is unavailable.'); end if;
  select * into s from public.handover_sections where id = h.section_id;
  if s.state <> 'preparing' then perform app.fail('invalid_transition', 'The contents of this section are fixed.'); end if;
  if h.state <> 'provided' then perform app.fail('invalid_transition', 'Nothing is waiting for a check here.'); end if;
  if h.provided_by = p_actor or not (app.person_manages_project(p_actor, s.project_id) or app.person_checks_work(p_actor, s.project_id)) then perform app.fail('forbidden', 'The project owner or a reviewer checks this, not the person who provided it.'); end if;
  if v = 'accept' then v_state := case when h.document_id is null then 'not_applicable' else 'verified' end;
  elsif v = 'return' then perform app.require_fields(p, 'note'); v_state := 'missing';
    perform app.notify(h.provided_by, 'action', 'A handover record was returned', h.title || ': ' || btrim(p ->> 'note'), 'handover_section', s.id, s.ref, 'item', 'handover-item:' || h.id::text || ':' || now()::text);
  else perform app.fail('invalid_input', 'Choose accept or return.'); end if;
  update public.handover_items set state = v_state, decided_by = p_actor, decided_at = now(), note = coalesce(app.j_text(p, 'note'), note) where id = h.id;
  perform app.log_event(p_actor, 'EN15.CHECK', 'handover_section', s.id, s.ref, s.project_id, 'provided', v_state, null, app.j_text(p, 'note'), jsonb_build_object('item', h.title));
  return jsonb_build_object('item_id', h.id, 'state', v_state);
end $$;

create or replace function app.package_test_blockers(p_packages uuid[])
returns jsonb language sql stable security definer set search_path = '' as $$
  select coalesce(jsonb_agg(x), '[]'::jsonb) from (
    select app.quality_reason(q) x from public.quality_points q where q.package_id = any (p_packages) and q.state = 'active' and q.stage = 'test' and q.kind <> 'surveillance' and not app.quality_point_ok(q.id)
    union all
    select jsonb_build_object('kind', 'quality_point', 'id', q.id, 'who', null, 'text', 'Check not confirmed or excluded: ' || q.code || ' ' || q.title) from public.quality_points q where q.package_id = any (p_packages) and q.state = 'proposed'
    union all
    select app.defect_reason(d) from public.defects d where d.package_id = any (p_packages) and app.defect_open(d.state) and d.residual_document_id is null
    union all
    select jsonb_build_object('kind', 'installation', 'who', null, 'text', count(*) || ' installed position(s) not accepted in ' || w.code) from public.install_points n join public.work_packages w on w.id = n.package_id
     where n.package_id = any (p_packages) and n.state <> 'accepted' group by w.id, w.code) z
$$;
create or replace function app.section_blockers(s public.handover_sections)
returns jsonb language sql stable security definer set search_path = '' as $$
  select coalesce((select jsonb_agg(jsonb_build_object('kind', 'item', 'id', h.id, 'text', case h.state when 'missing' then 'Missing: ' else 'Not checked: ' end || h.title, 'who', app.person_name(h.owner_id))) from public.handover_items h where h.section_id = s.id and h.state in ('missing', 'provided')), '[]'::jsonb)
      || app.package_test_blockers(s.package_ids)
$$;

create or replace function app.op_handover_request(p_actor uuid, p jsonb)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare s public.handover_sections; v jsonb; v_request uuid;
begin
  perform app.require_fields(p, 'section_id');
  select * into s from public.handover_sections where id = app.j_uuid(p, 'section_id') for update;
  if not found then perform app.fail('not_found', 'This item is unavailable.'); end if;
  perform app.eng_project(s.project_id, true); perform app.eng_manager(p_actor, s.project_id);
  if s.state <> 'preparing' then perform app.fail('invalid_transition', 'This section was already submitted.'); end if;
  v := app.section_blockers(s);
  if jsonb_array_length(v) > 0 then perform app.fail('missing_evidence', 'This section is not ready. ' || app.blocker_text(v) || '.'); end if;
  update public.handover_sections set state = 'review', revision = revision + 1 where id = s.id returning * into s;
  v_request := app.open_approval(p_actor, 'E12', 'handover_section', s.id, s.ref, s.revision, s.project_id, 'Section handover: ' || s.name, jsonb_build_object('note', app.j_text(p, 'note')),
    jsonb_build_array(jsonb_build_object('requirement', 'TEC', 'seq', 1, 'label', 'E12 Technical handover')));
  perform app.log_event(p_actor, 'EN15.REQUEST', 'handover_section', s.id, s.ref, s.project_id, 'preparing', 'review', s.revision);
  return jsonb_build_object('section_id', s.id, 'request_id', v_request);
end $$;

create or replace function app.handover_apply(r public.approval_requests, p_actor uuid, p_outcome text, p_reason text)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare s public.handover_sections; v jsonb; v_state text := case p_outcome when 'approve' then 'approved' else 'preparing' end;
begin
  select * into s from public.handover_sections where id = r.subject_id for update;
  if s.state <> 'review' or s.revision <> r.subject_revision then perform app.fail('stale_version', 'This section changed after it was submitted.'); end if;
  if p_outcome = 'approve' then
    v := app.section_blockers(s);
    if jsonb_array_length(v) > 0 then perform app.fail('stale_version', 'Something changed since this was submitted. ' || app.blocker_text(v) || '.'); end if;
    update public.handover_sections set state = 'approved', approved_at = now(), manifest = (select jsonb_agg(jsonb_build_object('kind', h.kind, 'title', h.title, 'state', h.state, 'document_id', h.document_id, 'revision_id', h.revision_id,
        'ref', d.ref, 'label', x.label, 'note', h.note) order by h.created_at, h.kind) from public.handover_items h left join public.documents d on d.id = h.document_id left join public.document_revisions x on x.id = h.revision_id where h.section_id = s.id) where id = s.id;
  else
    update public.handover_sections set state = 'preparing' where id = s.id;
    perform app.notify(r.requested_by, 'action', 'A section handover was returned', coalesce(p_reason, s.name), 'handover_section', s.id, s.ref, 'returned', 'handover-return:' || r.id::text);
  end if;
  perform app.log_event(p_actor, 'E12.SECTION_' || upper(p_outcome), 'handover_section', s.id, s.ref, s.project_id, 'review', v_state, s.revision, p_reason);
  return jsonb_build_object('section_id', s.id, 'state', v_state);
end $$;

create or replace function app.op_handover_accept(p_actor uuid, p jsonb)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare s public.handover_sections; v_doc uuid := app.j_uuid(p, 'document_id'); v_rev uuid; v_kind text := p ->> 'acceptance'; d public.documents; v_owner uuid;
begin
  perform app.require_fields(p, 'section_id', 'acceptance', 'document_id', 'accepted_by_client', 'effective_on', 'service_owner_id');
  select * into s from public.handover_sections where id = app.j_uuid(p, 'section_id') for update;
  if not found then perform app.fail('not_found', 'This item is unavailable.'); end if;
  perform app.eng_manager(p_actor, s.project_id);
  if s.state <> 'approved' then perform app.fail('invalid_transition', case s.state when 'accepted' then 'The client acceptance is already recorded.' else 'The technical decision comes first.' end); end if;
  if v_kind not in ('complete', 'conditional') then perform app.fail('invalid_input', 'Choose complete or conditional.'); end if;
  if v_kind = 'conditional' then perform app.require_fields(p, 'conditions'); end if;
  if v_kind = 'complete' and exists (select 1 from public.defects x where x.package_id = any (s.package_ids) and app.defect_open(x.state)) then perform app.fail('policy_hold', 'Agreed open items remain in this section. Record the acceptance as conditional.'); end if;
  v_rev := app.eng_evidence(p_actor, v_doc, s.project_id);
  select * into d from public.documents where id = v_doc;
  if d.filing_class_code <> 'FILE.A63' then perform app.fail('missing_evidence', 'Attach the signed handover certificate (A63). An uploaded package alone does not show that the client accepted it.'); end if;
  if app.j_date(p, 'effective_on') > app.business_date() then perform app.fail('invalid_input', 'Acceptance cannot be dated in the future.'); end if;
  v_owner := app.eng_person(app.j_uuid(p, 'service_owner_id'), 'service owner');
  update public.handover_sections set state = 'accepted', acceptance = v_kind, acceptance_document_id = v_doc, acceptance_revision_id = v_rev, accepted_by_client = btrim(p ->> 'accepted_by_client'), effective_on = app.j_date(p, 'effective_on'),
    conditions = app.j_text(p, 'conditions'), service_owner_id = v_owner, recorded_by = p_actor, recorded_at = now() where id = s.id;
  perform app.notify(v_owner, 'info', 'You are the service contact for a handed-over section', s.name, 'handover_section', s.id, s.ref, 'service', 'handover-service:' || s.id::text);
  perform app.log_event(p_actor, 'EN15.ACCEPTED', 'handover_section', s.id, s.ref, s.project_id, 'approved', 'accepted', s.revision, app.j_text(p, 'conditions'), jsonb_build_object('acceptance', v_kind, 'client', p ->> 'accepted_by_client', 'effective_on', p ->> 'effective_on'));
  return jsonb_build_object('section_id', s.id, 'state', 'accepted');
end $$;

create or replace function app.op_handover_obligation(p_actor uuid, p jsonb)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare pr public.projects; v_owner uuid; v_task uuid; v_sec uuid := app.j_uuid(p, 'section_id'); v_kind text := p ->> 'kind'; v_id uuid := gen_random_uuid(); v_rev uuid;
begin
  perform app.require_fields(p, 'project_id', 'kind', 'title', 'owner_id', 'due_at');
  pr := app.eng_project(app.j_uuid(p, 'project_id')); perform app.eng_manager(p_actor, pr.id);
  if v_kind not in ('retention', 'final_payment', 'claim', 'snag', 'warranty', 'service', 'spares') then perform app.fail('invalid_input', 'Choose the kind of duty.'); end if;
  if v_sec is not null and not exists (select 1 from public.handover_sections where id = v_sec and project_id = pr.id) then perform app.fail('invalid_input', 'Choose a section of this project.'); end if;
  v_owner := app.eng_person(app.j_uuid(p, 'owner_id'), 'owner');
  if v_kind in ('retention', 'final_payment') then select holder_id into v_rev from app.resolve_authority('FIN', pr.id, null, now()); else v_rev := pr.pm_id; end if;
  v_task := app.eng_task(pr.id, null, p_actor, v_owner, case when v_rev <> v_owner then v_rev end, btrim(p ->> 'title'), 'The duty is settled with evidence.',
    coalesce(app.j_text(p, 'evidence'), 'The settlement record is filed in the project.'), app.j_ts(p, 'due_at'), 'obligation:' || v_id::text);
  insert into public.handover_obligations (id, project_id, section_id, kind, title, task_id, created_by) values (v_id, pr.id, v_sec, v_kind, btrim(p ->> 'title'), v_task, p_actor);
  perform app.log_event(p_actor, 'EN15.OBLIGATION', 'project', pr.id, pr.ref, pr.id, null, null, null, null, jsonb_build_object('kind', v_kind, 'title', p ->> 'title', 'task_id', v_task));
  return jsonb_build_object('obligation_id', v_id, 'task_id', v_task);
end $$;

-- EQ20: the project moves to aftercare only after every required section was accepted.
create or replace function app.handover_blockers(p_project uuid)
returns jsonb language sql stable security definer set search_path = '' as $$
  select coalesce((select jsonb_agg(jsonb_build_object('kind', 'section', 'id', s.id, 'text', 'Section not accepted by the client: ' || s.name, 'who', app.person_name((select pm_id from public.projects where id = p_project)))) from public.handover_sections s
                    where s.project_id = p_project and s.required and s.state <> 'accepted'), '[]'::jsonb)
      || app.package_test_blockers((select array_agg(w.id) from public.work_packages w where w.project_id = p_project and w.state <> 'cancelled'
                                      and not exists (select 1 from public.handover_sections s where s.project_id = p_project and s.state = 'accepted' and w.id = any (s.package_ids))))
$$;
alter function app.op_project_request_handover(uuid, jsonb) rename to project_request_handover_core;
create or replace function app.op_project_request_handover(p_actor uuid, p jsonb)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare v_project uuid := app.j_uuid(p, 'project_id'); v jsonb;
begin
  if app.person_manages_project(p_actor, v_project) then
    v := app.handover_blockers(v_project);
    if jsonb_array_length(v) > 0 then perform app.fail('missing_evidence', 'The project cannot be handed over yet. ' || app.blocker_text(v) || '.'); end if;
  end if;
  return app.project_request_handover_core(p_actor, p);
end $$;
create or replace function app.guard_project_handover()
returns trigger language plpgsql security definer set search_path = '' as $$
declare v jsonb;
begin
  if old.stage = 'testing' and new.stage = 'aftercare' then
    v := app.handover_blockers(new.id);
    if jsonb_array_length(v) > 0 then perform app.fail('stale_version', 'Something changed since this was requested. ' || app.blocker_text(v) || '.'); end if;
  end if;
  return new;
end $$;
create trigger projects_handover_guard before update of stage on public.projects for each row execute function app.guard_project_handover();
