-- 0005 Work engine (Vol 03, module M02)
--
-- A task has one accountable owner. Its state changes only through the named transitions
-- W01-W22. Any unlisted change is refused. Review decisions run through the approval gates of
-- migration 0002 so that a decision is always tied to the exact submitted revision.

create table public.tasks (
  id                    uuid primary key default gen_random_uuid(),
  company_id            uuid not null default app.company_id() references public.companies(id),
  ref                   text not null unique,                 -- LC-T-000001, allocated at W01
  kind                  text not null default 'controlled' check (kind in ('personal', 'controlled')),
  title                 text not null,
  intended_result       text,
  description           text,
  project_id            uuid references public.projects(id),
  process_id            uuid references public.processes(id),
  work_package_id       uuid references public.work_packages(id),
  linked_task_id        uuid references public.tasks(id),     -- revised request or follow-on deliverable
  chain_id              uuid not null,                        -- decision chain for prior-participation checks
  receiving_division_id uuid references public.divisions(id),
  priority              text not null default 'normal' check (priority in ('low', 'normal', 'high', 'urgent')),
  requested_date        timestamptz,                          -- a proposal only, never a deadline
  request_reason        text,
  creator_id            uuid not null references public.people(id),
  owner_id              uuid references public.people(id),    -- the one accountable delivery owner
  assigner_id           uuid references public.people(id),
  reviewer_id           uuid references public.people(id),
  final_authority       text check (final_authority in ('TEC', 'FIN', 'TEC_FIN')),
  planned_start         timestamptz,
  due_at                timestamptz,                          -- current approved due time
  original_due_at       timestamptz,
  calendar_id           uuid references public.calendars(id),
  acceptance_checklist  text,
  evidence_required     boolean not null default true,
  requires_issue        boolean not null default false,       -- W16 waits for recorded distribution (E04)
  has_commitment        boolean not null default false,       -- an order or other commitment exists (test Q16)
  state                 text not null default 'draft' check (state in (
                          'draft', 'requested', 'assigned', 'ready', 'active', 'blocked', 'review',
                          'correction', 'approved', 'closed', 'declined', 'cancelled')),
  blocked_from          text check (blocked_from in ('ready', 'active')),
  cycle                 int not null default 1,               -- W20 starts a new work cycle under the same ID
  submission_no         int not null default 0,
  clarification         text,
  dispute_reason        text,
  dispute_at            timestamptz,
  outcome_reason        text,
  residual_obligations  text,
  correction_due_at     timestamptz,
  recurrence_key        text unique,                          -- one task per recurring cycle (test Q11)
  intake_at             timestamptz,                          -- first entry into Requested or Assigned
  assigned_at           timestamptz,
  acknowledged_at       timestamptz,
  started_at            timestamptz,                          -- first start, saved once
  submitted_at          timestamptz,
  approved_at           timestamptz,
  closed_at             timestamptz,
  version               int not null default 1,
  created_at            timestamptz not null default now(),
  updated_at            timestamptz not null default now(),
  constraint tasks_reviewer_ck check (reviewer_id is null or reviewer_id <> owner_id)
);
create index tasks_owner_idx on public.tasks (owner_id, state);
create index tasks_creator_idx on public.tasks (creator_id);
create index tasks_reviewer_idx on public.tasks (reviewer_id) where reviewer_id is not null;
create index tasks_project_idx on public.tasks (project_id, state) where project_id is not null;
create index tasks_process_idx on public.tasks (process_id, state) where process_id is not null;
create index tasks_package_idx on public.tasks (work_package_id) where work_package_id is not null;
create index tasks_division_idx on public.tasks (receiving_division_id, state);
create index tasks_due_idx on public.tasks (due_at) where state in ('assigned', 'ready', 'active', 'blocked', 'correction');
create trigger tasks_touch before update on public.tasks
  for each row execute function app.touch_updated_at();

-- Each submission is an immutable revision of the deliverable. Earlier ones stay readable.
create table public.task_submissions (
  id                    uuid primary key default gen_random_uuid(),
  task_id               uuid not null references public.tasks(id),
  revision_no           int not null,
  cycle                 int not null,
  summary               text not null,                 -- response to each acceptance criterion
  unresolved_exceptions text,
  evidence              jsonb not null default '[]'::jsonb,   -- fixed [{document_id, revision_id}]
  quantity_claimed      numeric(18, 4),                -- reported quantity, never progress by itself
  quantity_accepted     numeric(18, 4),
  fraction_claimed      numeric(7, 6),
  fraction_accepted     numeric(7, 6),
  state                 text not null default 'submitted'
                          check (state in ('submitted', 'returned', 'accepted', 'refused', 'invalidated', 'withdrawn')),
  approval_request_id   uuid references public.approval_requests(id),
  submitted_by          uuid not null references public.people(id),
  submitted_at          timestamptz not null default now(),
  decided_by            uuid references public.people(id),
  decided_at            timestamptz,
  decision_reason       text,
  failed_criteria       text,
  unique (task_id, revision_no)
);
create index task_submissions_task_idx on public.task_submissions (task_id);

-- Holds. Each is tracked separately. Closing one cannot clear another (Vol 03 p.7).
create table public.task_blockers (
  id                 uuid primary key default gen_random_uuid(),
  task_id            uuid not null references public.tasks(id),
  reason_code        text not null check (reason_code in (
                       'information', 'decision', 'material', 'access', 'predecessor', 'external', 'resource', 'other')),
  impact             text not null,
  explanation        text,
  external_party     text,
  follow_up_owner_id uuid not null references public.people(id),   -- the internal person who can remove the delay
  next_check_at      timestamptz not null,
  state              text not null default 'open' check (state in ('open', 'resolved')),
  last_update        text,
  last_update_at     timestamptz,
  raised_by          uuid not null references public.people(id),
  raised_at          timestamptz not null default now(),
  resolved_by        uuid references public.people(id),
  resolved_at        timestamptz,
  resolution         text
);
create index task_blockers_task_idx on public.task_blockers (task_id, state);
create index task_blockers_follow_up_idx on public.task_blockers (follow_up_owner_id) where state = 'open';

create table public.task_dependencies (
  id                 uuid primary key default gen_random_uuid(),
  task_id            uuid not null references public.tasks(id),
  depends_on_task_id uuid not null references public.tasks(id),
  kind               text not null check (kind in ('hard_start', 'hard_finish', 'advisory')),
  required_event     text not null default 'closed' check (required_event in ('approved', 'closed')),
  note               text,
  created_by         uuid not null references public.people(id),
  created_at         timestamptz not null default now(),
  unique (task_id, depends_on_task_id),
  constraint task_dependencies_self_ck check (task_id <> depends_on_task_id)
);
create index task_dependencies_pred_idx on public.task_dependencies (depends_on_task_id);

-- Deadline changes keep the original, the current approved date and every request (Vol 03 p.7).
create table public.task_deadline_requests (
  id              uuid primary key default gen_random_uuid(),
  task_id         uuid not null references public.tasks(id),
  prior_due_at    timestamptz,
  requested_due_at timestamptz not null,
  reason          text not null,
  impact          text not null,
  recovery_plan   text,
  state           text not null default 'pending' check (state in ('pending', 'approved', 'refused', 'withdrawn')),
  requested_by    uuid not null references public.people(id),
  requested_at    timestamptz not null default now(),
  decided_by      uuid references public.people(id),
  decided_at      timestamptz,
  decision_reason text
);
create index task_deadline_requests_task_idx on public.task_deadline_requests (task_id, state);
create unique index task_deadline_requests_one_pending on public.task_deadline_requests (task_id) where state = 'pending';

-- ---------------------------------------------------------------------------------------------
-- Access and authority helpers
-- ---------------------------------------------------------------------------------------------
create or replace function app.current_actor()
returns uuid language sql stable set search_path = '' as $$
  select nullif(current_setting('app.actor_id', true), '')::uuid
$$;

create or replace function app.person_can_read_task(p_person uuid, p_task uuid)
returns boolean language plpgsql stable security definer set search_path = '' as $$
declare t public.tasks;
begin
  if p_person is null or p_task is null then return false; end if;
  select * into t from public.tasks where id = p_task;
  if not found then return false; end if;
  if t.creator_id = p_person or t.owner_id = p_person then return true; end if;
  -- a personal reminder and an unsubmitted draft belong to their author only
  if t.kind = 'personal' or t.state = 'draft' then return false; end if;
  if t.reviewer_id = p_person or t.assigner_id = p_person then return true; end if;
  if app.person_has_role(p_person, 'MGT') or app.person_has_role(p_person, 'AUD') then return true; end if;
  if t.receiving_division_id is not null and app.person_has_role(p_person, 'LEAD', null, t.receiving_division_id) then
    return true;
  end if;
  if t.project_id is not null and (app.person_is_project_member(p_person, t.project_id)
       or exists (select 1 from public.projects p where p.id = t.project_id
                    and app.person_has_role(p_person, 'LEAD', null, p.lead_division_id))) then
    return true;
  end if;
  if t.process_id is not null and exists (select 1 from public.processes pr
        where pr.id = t.process_id and (pr.owner_id = p_person or pr.backup_id = p_person)) then
    return true;
  end if;
  if exists (select 1 from public.task_blockers b where b.task_id = t.id and b.follow_up_owner_id = p_person) then
    return true;
  end if;
  -- a person asked to decide on the task sees what they decide
  return exists (select 1 from public.approval_requests r join public.approval_gates g on g.request_id = r.id
                  where r.subject_type = 'task' and r.subject_id = t.id
                    and (g.decided_by = p_person
                         or (g.state in ('pending', 'held') and g.requirement in ('TEC', 'FIN')
                             and app.is_authority_holder(p_person, g.requirement, t.project_id))));
end $$;

create or replace function app.can_read_task(p_task uuid)
returns boolean language sql stable security definer set search_path = '' as $$
  select app.person_can_read_task(app.current_person_id(), p_task)
$$;

-- The "authorized lead" for a task: who may assign, transfer, cancel or change its deadline.
create or replace function app.person_leads_task(p_person uuid, t public.tasks)
returns boolean language plpgsql stable security definer set search_path = '' as $$
begin
  if t.kind = 'personal' then return t.creator_id = p_person; end if;
  if app.person_has_role(p_person, 'MGT') then return true; end if;
  if t.project_id is not null and app.person_manages_project(p_person, t.project_id) then return true; end if;
  if t.receiving_division_id is not null and app.person_has_role(p_person, 'LEAD', null, t.receiving_division_id) then
    return true;
  end if;
  if t.process_id is not null and exists (select 1 from public.processes pr
        where pr.id = t.process_id and (pr.owner_id = p_person or pr.backup_id = p_person)) then
    return true;
  end if;
  return false;
end $$;

-- People who receive a request for a unit. A vacant lead routes to management (Vol 03 p.2).
create or replace function app.task_intake_holders(t public.tasks)
returns setof uuid language plpgsql stable security definer set search_path = '' as $$
declare v_found boolean := false; v uuid;
begin
  if t.project_id is not null then
    for v in select pm_id from public.projects where id = t.project_id and pm_id is not null
                and (t.receiving_division_id is null or lead_division_id = t.receiving_division_id) loop
      v_found := true; return next v;
    end loop;
  end if;
  if t.receiving_division_id is not null then
    for v in select app.people_with_role('LEAD', null, t.receiving_division_id) loop
      v_found := true; return next v;
    end loop;
  end if;
  if not v_found and t.process_id is not null then
    for v in select owner_id from public.processes where id = t.process_id and owner_id is not null loop
      v_found := true; return next v;
    end loop;
  end if;
  if not v_found then
    return query select app.people_with_role('MGT');
  end if;
end $$;

create or replace function app.task_lock(p_task uuid, p_expected_version int default null)
returns public.tasks language plpgsql security definer set search_path = '' as $$
declare t public.tasks;
begin
  select * into t from public.tasks where id = p_task for update;
  if not found then perform app.fail('not_found', 'This item is unavailable.'); end if;
  if p_expected_version is not null and t.version <> p_expected_version then
    perform app.fail('stale_version', 'This task changed after you opened it. Review the current record.');
  end if;
  return t;
end $$;

-- One state change, one version increment, one event (Vol 03 p.10 "Atomic save").
create or replace function app.task_transition(
  t public.tasks, p_transition text, p_to text, p_actor uuid, p_reason text default null,
  p_details jsonb default '{}'::jsonb)
returns uuid language plpgsql security definer set search_path = '' as $$
begin
  update public.tasks set state = p_to, version = version + 1 where id = t.id;
  return app.log_event(p_actor, p_transition, 'task', t.id, t.ref, t.project_id, t.state, p_to,
    nullif(t.submission_no, 0), p_reason, p_details);
end $$;

create or replace function app.task_result(p_task uuid)
returns jsonb language sql stable security definer set search_path = '' as $$
  select jsonb_build_object('task_id', t.id, 'ref', t.ref, 'state', t.state, 'version', t.version,
           'owner_id', t.owner_id, 'due_at', t.due_at)
    from public.tasks t where t.id = p_task
$$;

-- Project work is held until the commitment is authorised (Vol 03 p.2 "New commitment").
create or replace function app.require_project_open_for_work(p_project uuid, p_package uuid)
returns void language plpgsql stable security definer set search_path = '' as $$
declare p public.projects; w public.work_packages;
begin
  if p_project is null then return; end if;
  select * into p from public.projects where id = p_project;
  if not found then perform app.fail('invalid_input', 'Choose a valid project.'); end if;
  if p.stage in ('draft', 'intake') then
    perform app.fail('policy_hold', 'This project is not authorised yet. Work can be assigned after pursuit or activation is approved.');
  end if;
  if p.stage in ('closed', 'unsuccessful') then
    perform app.fail('policy_hold', 'This project is closed. New work needs a new or reopened commitment.');
  end if;
  if p.is_paused then
    perform app.fail('policy_hold', 'This project is paused. Routine work cannot be released until it resumes.');
  end if;
  if p_package is not null then
    select * into w from public.work_packages where id = p_package and project_id = p_project;
    if not found then perform app.fail('invalid_input', 'The work package does not belong to this project.'); end if;
    if w.state <> 'released' then
      perform app.fail('policy_hold', 'This work package is not released. The project owner releases a package before its work is assigned.');
    end if;
  end if;
end $$;

-- ---------------------------------------------------------------------------------------------
-- Service clocks (Vol 03 p.8). Timers only write inbox entries. They never change a state.
-- ---------------------------------------------------------------------------------------------
create or replace function app.task_set_delivery_timers(p_task uuid, p_due timestamptz, p_calendar uuid)
returns void language plpgsql security definer set search_path = '' as $$
declare v_warn int := app.policy_int('clocks.delivery_warn_minutes', 240); v_at timestamptz; v_step timestamptz;
begin
  perform app.cancel_timers('task', p_task, array['delivery']);
  if p_due is null then return; end if;
  -- warn four working hours before the due time: walk back to the latest instant whose
  -- working distance to the due time is at least the warning window
  v_at := p_due - make_interval(mins => v_warn);
  for i in 1..40 loop
    exit when app.add_working_minutes(p_calendar, v_at, v_warn) <= p_due;
    v_at := v_at - interval '1 hour';
  end loop;
  perform app.set_timer('task', p_task, 'delivery', 'warn', greatest(v_at, now()));
  perform app.set_timer('task', p_task, 'delivery', 'overdue', p_due);
  v_step := app.add_working_minutes(p_calendar, p_due, app.policy_int('clocks.delivery_escalate_minutes', 240));
  perform app.set_timer('task', p_task, 'delivery', 'escalate', v_step);
end $$;

create or replace function app.task_set_ack_timers(p_task uuid, p_calendar uuid)
returns void language plpgsql security definer set search_path = '' as $$
begin
  perform app.cancel_timers('task', p_task, array['acknowledgment']);
  perform app.set_timer('task', p_task, 'acknowledgment', 'remind',
    app.add_working_minutes(p_calendar, now(), app.policy_int('clocks.ack_target_minutes', 120)));
  perform app.set_timer('task', p_task, 'acknowledgment', 'escalate',
    app.add_working_minutes(p_calendar, now(), app.policy_int('clocks.ack_escalate_minutes', 240)));
end $$;

-- ---------------------------------------------------------------------------------------------
-- W01 Create and edit a draft. A draft is private and never assigns another employee.
-- ---------------------------------------------------------------------------------------------
create or replace function app.op_task_save_draft(p_actor uuid, p jsonb)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare
  v_id uuid := app.j_uuid(p, 'task_id');
  t public.tasks;
  v_kind text := coalesce(p ->> 'kind', 'controlled');
  v_ref text;
  v_linked uuid := app.j_uuid(p, 'linked_task_id');
  v_chain uuid;
begin
  perform app.require_fields(p, 'title');
  if v_kind not in ('personal', 'controlled') then perform app.fail('invalid_input', 'Unknown task type.'); end if;
  if v_id is null then
    v_id := gen_random_uuid();
    v_ref := app.next_ref('task', 'LC-T', 6);
    if v_linked is not null then
      select chain_id into v_chain from public.tasks where id = v_linked and app.person_can_read_task(p_actor, id);
      if not found then perform app.fail('invalid_input', 'The linked task is unavailable.'); end if;
    end if;
    insert into public.tasks (id, ref, kind, title, creator_id, chain_id, linked_task_id)
    values (v_id, v_ref, v_kind, btrim(p ->> 'title'), p_actor, coalesce(v_chain, v_id), v_linked);
    perform app.log_event(p_actor, 'W01', 'task', v_id, v_ref, app.j_uuid(p, 'project_id'), null, 'draft');
  else
    t := app.task_lock(v_id, (p ->> 'expected_version')::int);
    if t.creator_id is distinct from p_actor or t.state <> 'draft' then
      perform app.fail('forbidden', 'Only the author can change a draft that has not been submitted.');
    end if;
  end if;
  if app.j_uuid(p, 'project_id') is not null and not app.person_can_read_project(p_actor, app.j_uuid(p, 'project_id')) then
    perform app.fail('invalid_input', 'Choose a project you can access.');
  end if;
  update public.tasks set
    title = btrim(p ->> 'title'),
    kind = v_kind,
    intended_result = app.j_text(p, 'intended_result'),
    description = app.j_text(p, 'description'),
    project_id = case when v_kind = 'personal' then null else app.j_uuid(p, 'project_id') end,
    process_id = case when v_kind = 'personal' then null else app.j_uuid(p, 'process_id') end,
    work_package_id = case when v_kind = 'personal' then null else app.j_uuid(p, 'work_package_id') end,
    receiving_division_id = case when v_kind = 'personal' then null else app.j_uuid(p, 'receiving_division_id') end,
    priority = coalesce(app.j_text(p, 'priority'), 'normal'),
    requested_date = app.j_ts(p, 'requested_date'),
    request_reason = app.j_text(p, 'request_reason'),
    acceptance_checklist = app.j_text(p, 'acceptance_checklist'),
    version = version + 1
  where id = v_id;
  return app.task_result(v_id);
end $$;

-- A personal reminder (P05). The author is its own owner, so the engine records W01, W05, W06
-- and W07 for the author in one step. It has no project, approval or evaluation effect.
create or replace function app.op_task_reminder_create(p_actor uuid, p jsonb)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare v_id uuid := gen_random_uuid(); v_ref text; t public.tasks;
begin
  perform app.require_fields(p, 'title');
  v_ref := app.next_ref('task', 'LC-T', 6);
  insert into public.tasks (id, ref, kind, title, description, creator_id, owner_id, assigner_id, chain_id,
    due_at, original_due_at, evidence_required, assigned_at, acknowledged_at, started_at)
  values (v_id, v_ref, 'personal', btrim(p ->> 'title'), app.j_text(p, 'description'), p_actor, p_actor, p_actor, v_id,
    app.j_ts(p, 'due_at'), app.j_ts(p, 'due_at'), false, now(), now(), now());
  perform app.log_event(p_actor, 'W01', 'task', v_id, v_ref, null, null, 'draft');
  select * into t from public.tasks where id = v_id;
  perform app.task_transition(t, 'W05', 'assigned', p_actor);
  select * into t from public.tasks where id = v_id;
  perform app.task_transition(t, 'W06', 'ready', p_actor);
  select * into t from public.tasks where id = v_id;
  perform app.task_transition(t, 'W07', 'active', p_actor);
  if app.j_ts(p, 'due_at') is not null then
    perform app.set_timer('task', v_id, 'delivery', 'overdue', app.j_ts(p, 'due_at'));
  end if;
  return app.task_result(v_id);
end $$;

-- W12 Personal done. Nothing else is recorded (test Q02).
create or replace function app.op_task_personal_done(p_actor uuid, p jsonb)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare t public.tasks;
begin
  perform app.require_fields(p, 'task_id');
  t := app.task_lock(app.j_uuid(p, 'task_id'), (p ->> 'expected_version')::int);
  if t.kind <> 'personal' then
    perform app.fail('invalid_transition', 'Only a personal reminder can be completed without review.');
  end if;
  if t.owner_id is distinct from p_actor then perform app.fail('not_found', 'This item is unavailable.'); end if;
  if t.state <> 'active' then perform app.fail('invalid_transition', 'This reminder is not active.'); end if;
  update public.tasks set closed_at = now() where id = t.id;
  perform app.task_transition(t, 'W12', 'closed', p_actor);
  perform app.cancel_timers('task', t.id);
  perform app.close_inbox('task', t.id);
  return app.task_result(t.id);
end $$;

-- ---------------------------------------------------------------------------------------------
-- W02 Request, W03 Clarify, W04 Decline, W18 Withdraw
-- ---------------------------------------------------------------------------------------------
create or replace function app.op_task_request(p_actor uuid, p jsonb)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare t public.tasks; v_holder uuid; v_similar jsonb;
begin
  perform app.require_fields(p, 'task_id');
  t := app.task_lock(app.j_uuid(p, 'task_id'), (p ->> 'expected_version')::int);
  if t.creator_id is distinct from p_actor then perform app.fail('not_found', 'This item is unavailable.'); end if;
  if t.state <> 'draft' then perform app.fail('invalid_transition', 'Only a draft can be submitted as a request.'); end if;
  if t.kind <> 'controlled' then
    perform app.fail('invalid_transition', 'A personal reminder is not requested from anyone. Create a controlled task for shared work.');
  end if;
  -- a controlled task needs a valid parent and a receiving unit
  if t.project_id is null and t.process_id is null then
    perform app.fail('missing_fields', 'Missing required information: project or company process.');
  end if;
  if coalesce(t.intended_result, '') = '' or (t.receiving_division_id is null and t.process_id is null) then
    perform app.fail('missing_fields', 'Missing required information: intended result, receiving unit.');
  end if;
  if t.project_id is not null then
    perform app.require_project_open_for_work(t.project_id, null);
  end if;

  select coalesce(jsonb_agg(jsonb_build_object('task_id', o.id, 'ref', o.ref, 'title', o.title, 'state', o.state)), '[]'::jsonb)
    into v_similar
    from public.tasks o
   where o.id <> t.id and o.kind = 'controlled'
     and o.state in ('requested', 'assigned', 'ready', 'active', 'blocked', 'review', 'correction')
     and o.project_id is not distinct from t.project_id and o.process_id is not distinct from t.process_id
     and app.normalize(o.title) = app.normalize(t.title)
     and app.person_can_read_task(p_actor, o.id);
  if jsonb_array_length(v_similar) > 0 and not app.j_bool(p, 'confirm_not_duplicate') then
    return jsonb_build_object('status', 'similar_found', 'similar', v_similar, 'task_id', t.id, 'state', t.state, 'version', t.version);
  end if;

  update public.tasks set intake_at = coalesce(intake_at, now()), clarification = null where id = t.id;
  perform app.task_transition(t, 'W02', 'requested', p_actor);
  -- intake clock: remind the receiving lead at 4 working hours, management at 8
  perform app.set_timer('task', t.id, 'intake', 'remind',
    app.add_working_minutes(null, now(), app.policy_int('clocks.intake_target_minutes', 240)));
  perform app.set_timer('task', t.id, 'intake', 'escalate',
    app.add_working_minutes(null, now(), app.policy_int('clocks.intake_escalate_minutes', 480)));
  for v_holder in select app.task_intake_holders(t) loop
    perform app.notify(v_holder, 'action', 'A work request is waiting for your decision', t.title,
      'task', t.id, t.ref, 'intake', 'task-intake:' || t.id::text || ':' || t.version::text || ':' || v_holder::text);
  end loop;
  return app.task_result(t.id);
end $$;

create or replace function app.require_intake_holder(p_actor uuid, t public.tasks)
returns void language plpgsql stable security definer set search_path = '' as $$
begin
  if not (app.person_leads_task(p_actor, t)
          or exists (select 1 from app.task_intake_holders(t) h where h = p_actor)) then
    perform app.fail('forbidden', 'This request is waiting for the receiving lead.');
  end if;
  if t.creator_id = p_actor and not app.person_leads_task(p_actor, t) then
    perform app.fail('forbidden', 'You cannot dispose of your own request.');
  end if;
end $$;

create or replace function app.op_task_clarify(p_actor uuid, p jsonb)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare t public.tasks;
begin
  perform app.require_fields(p, 'task_id', 'missing_details');
  t := app.task_lock(app.j_uuid(p, 'task_id'), (p ->> 'expected_version')::int);
  if t.state <> 'requested' then perform app.fail('invalid_transition', 'Only a pending request can be sent back for details.'); end if;
  perform app.require_intake_holder(p_actor, t);
  update public.tasks set clarification = btrim(p ->> 'missing_details') where id = t.id;
  perform app.task_transition(t, 'W03', 'draft', p_actor, p ->> 'missing_details');
  perform app.cancel_timers('task', t.id, array['intake']);
  perform app.close_inbox('task', t.id, 'intake');
  perform app.notify(t.creator_id, 'action', 'Your work request needs more detail', t.title, 'task', t.id, t.ref,
    'clarify', 'task-clarify:' || t.id::text || ':' || t.version::text);
  return app.task_result(t.id);
end $$;

create or replace function app.op_task_decline(p_actor uuid, p jsonb)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare t public.tasks;
begin
  perform app.require_fields(p, 'task_id', 'reason');
  t := app.task_lock(app.j_uuid(p, 'task_id'), (p ->> 'expected_version')::int);
  if t.state <> 'requested' then perform app.fail('invalid_transition', 'Only a pending request can be declined.'); end if;
  perform app.require_intake_holder(p_actor, t);
  update public.tasks set outcome_reason = btrim(p ->> 'reason'), closed_at = now() where id = t.id;
  perform app.task_transition(t, 'W04', 'declined', p_actor, p ->> 'reason');
  perform app.cancel_timers('task', t.id);
  perform app.close_inbox('task', t.id);
  perform app.notify(t.creator_id, 'info', 'Your work request was declined', t.title, 'task', t.id, t.ref,
    'outcome', 'task-declined:' || t.id::text);
  return app.task_result(t.id);
end $$;

create or replace function app.op_task_withdraw(p_actor uuid, p jsonb)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare t public.tasks; v_holder uuid;
begin
  perform app.require_fields(p, 'task_id', 'reason');
  t := app.task_lock(app.j_uuid(p, 'task_id'), (p ->> 'expected_version')::int);
  if t.creator_id is distinct from p_actor then perform app.fail('not_found', 'This item is unavailable.'); end if;
  if t.state not in ('draft', 'requested') then
    perform app.fail('invalid_transition', 'A request can be withdrawn only before it is assigned.');
  end if;
  update public.tasks set outcome_reason = btrim(p ->> 'reason'), closed_at = now() where id = t.id;
  perform app.task_transition(t, 'W18', 'cancelled', p_actor, p ->> 'reason');
  perform app.cancel_timers('task', t.id);
  perform app.close_inbox('task', t.id);
  if t.state = 'requested' then
    for v_holder in select app.task_intake_holders(t) loop
      perform app.notify(v_holder, 'info', 'A work request was withdrawn', t.title, 'task', t.id, t.ref,
        'outcome', 'task-withdrawn:' || t.id::text || ':' || v_holder::text);
    end loop;
  end if;
  return app.task_result(t.id);
end $$;

-- ---------------------------------------------------------------------------------------------
-- W05 Assign (P06 direct by an authorized lead, P07 by the receiving lead)
-- ---------------------------------------------------------------------------------------------
create or replace function app.task_do_assign(
  t public.tasks, p_actor uuid, p_owner uuid, p_reviewer uuid, p_final text, p_planned_start timestamptz,
  p_due timestamptz, p_checklist text, p_calendar uuid, p_transition text, p_reason text)
returns void language plpgsql security definer set search_path = '' as $$
declare v_calendar uuid := coalesce(p_calendar, t.calendar_id, app.default_calendar_id());
begin
  update public.tasks set
    owner_id = p_owner, assigner_id = p_actor, reviewer_id = p_reviewer, final_authority = p_final,
    planned_start = p_planned_start, due_at = p_due, original_due_at = coalesce(original_due_at, p_due),
    acceptance_checklist = coalesce(p_checklist, acceptance_checklist), calendar_id = v_calendar,
    intake_at = coalesce(intake_at, now()), assigned_at = now(), acknowledged_at = null,
    dispute_reason = null, dispute_at = null
  where id = t.id;
  perform app.task_transition(t, p_transition, 'assigned', p_actor, p_reason,
    jsonb_build_object('owner_id', p_owner, 'reviewer_id', p_reviewer, 'due_at', p_due));
  perform app.cancel_timers('task', t.id, array['intake']);
  perform app.close_inbox('task', t.id, 'intake');
  perform app.task_set_ack_timers(t.id, v_calendar);
  perform app.task_set_delivery_timers(t.id, p_due, v_calendar);
  perform app.notify(p_owner, 'action', 'New work was assigned to you', t.title, 'task', t.id, t.ref,
    'acknowledge', 'task-assigned:' || t.id::text || ':' || p_owner::text || ':' || (t.version + 1)::text, p_due);
end $$;

create or replace function app.op_task_assign(p_actor uuid, p jsonb)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare
  t public.tasks;
  v_owner uuid := app.j_uuid(p, 'owner_id');
  v_reviewer uuid := app.j_uuid(p, 'reviewer_id');
  v_due timestamptz := app.j_ts(p, 'due_at');
  v_start timestamptz := app.j_ts(p, 'planned_start');
  v_final text := app.j_text(p, 'final_authority');
  v_checklist text;
  v_load int;
begin
  perform app.require_fields(p, 'task_id', 'owner_id');
  t := app.task_lock(app.j_uuid(p, 'task_id'), (p ->> 'expected_version')::int);
  if t.state not in ('draft', 'requested') then
    perform app.fail('invalid_transition', 'Only a draft or a pending request can be assigned.');
  end if;
  if t.kind = 'personal' then
    perform app.fail('invalid_transition', 'A personal reminder belongs to its author and is not assigned to others.');
  end if;
  if t.state = 'draft' and t.creator_id is distinct from p_actor then perform app.fail('not_found', 'This item is unavailable.'); end if;
  if t.project_id is null and t.process_id is null then
    perform app.fail('missing_fields', 'Missing required information: project or company process.');
  end if;
  if not app.person_leads_task(p_actor, t) then
    perform app.fail('forbidden', case when t.state = 'draft'
      then 'You cannot assign this work directly. Send it as a request to the receiving lead.'
      else 'This request is waiting for the receiving lead.' end);
  end if;
  perform app.require_project_open_for_work(t.project_id, t.work_package_id);

  if not exists (select 1 from public.people where id = v_owner and status = 'active' and not is_service_account) then
    perform app.fail('invalid_input', 'The owner must be an active employee.');
  end if;
  if v_reviewer is not null then
    if v_reviewer = v_owner then
      perform app.fail('authority_conflict', 'The owner cannot review their own work. Choose an independent reviewer.');
    end if;
    if not exists (select 1 from public.people where id = v_reviewer and status = 'active' and not is_service_account) then
      perform app.fail('invalid_input', 'The reviewer must be an active employee.');
    end if;
  end if;
  if v_final is not null and v_final not in ('TEC', 'FIN', 'TEC_FIN') then
    perform app.fail('invalid_input', 'Unknown final authority.');
  end if;
  v_checklist := coalesce(app.j_text(p, 'acceptance_checklist'), t.acceptance_checklist);
  if v_checklist is null or v_due is null then
    perform app.fail('missing_fields', 'Missing required information: due time, acceptance checklist.');
  end if;
  if v_due <= now() or (v_start is not null and v_due <= v_start) then
    perform app.fail('invalid_input', 'The due time must be in the future and after the planned start.');
  end if;

  update public.tasks set
    evidence_required = app.j_bool(p, 'evidence_required', true),
    requires_issue = app.j_bool(p, 'requires_issue', false),
    has_commitment = app.j_bool(p, 'has_commitment', false)
  where id = t.id;
  perform app.task_do_assign(t, p_actor, v_owner, v_reviewer, v_final, v_start, v_due, v_checklist,
    app.j_uuid(p, 'calendar_id'), 'W05', null);
  if t.creator_id not in (p_actor, v_owner) then
    perform app.notify(t.creator_id, 'info', 'Your work request was assigned', t.title, 'task', t.id, t.ref,
      'outcome', 'task-request-assigned:' || t.id::text);
  end if;
  -- workload warning only. It never blocks the assignment.
  select count(*) into v_load from public.tasks o
   where o.owner_id = v_owner and o.id <> t.id and o.kind = 'controlled'
     and o.state in ('assigned', 'ready', 'active', 'blocked', 'correction')
     and o.due_at is not null and o.due_at <= v_due;
  return app.task_result(t.id) || jsonb_build_object('workload_warning',
    case when v_load > 0 then v_load || ' other open task(s) for this owner fall due before this one.' end);
end $$;

-- Engine-created controlled task (activation, pursuit, settlement). Recorded as W01 and W05 by
-- the person whose decision created the obligation. The owner must still acknowledge it.
create or replace function app.task_create_for_owner(p_project uuid, p_owner uuid, p_title text, p_description text)
returns uuid language plpgsql security definer set search_path = '' as $$
declare
  v_id uuid := gen_random_uuid(); v_ref text; t public.tasks;
  v_actor uuid := coalesce(app.current_actor(), app.bot_id());
  v_division uuid;
begin
  if p_owner is null then return null; end if;
  select lead_division_id into v_division from public.projects where id = p_project;
  v_ref := app.next_ref('task', 'LC-T', 6);
  insert into public.tasks (id, ref, kind, title, intended_result, description, project_id, receiving_division_id,
    creator_id, chain_id, acceptance_checklist)
  values (v_id, v_ref, 'controlled', p_title, p_title, p_description, p_project, v_division, v_actor, v_id,
    'The record is filed in the project and reviewed.');
  perform app.log_event(v_actor, 'W01', 'task', v_id, v_ref, p_project, null, 'draft', null, null,
    jsonb_build_object('created_by_engine', true));
  select * into t from public.tasks where id = v_id;
  -- no due time is invented: undated work stays in its own visible group until a lead sets one
  perform app.task_do_assign(t, v_actor, p_owner, null, null, null, null, null, null, 'W05',
    'Created by the approved project decision');
  return v_id;
end $$;

-- ---------------------------------------------------------------------------------------------
-- W06 Acknowledge, dispute, W07 Start
-- ---------------------------------------------------------------------------------------------
create or replace function app.op_task_acknowledge(p_actor uuid, p jsonb)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare t public.tasks;
begin
  perform app.require_fields(p, 'task_id');
  t := app.task_lock(app.j_uuid(p, 'task_id'), (p ->> 'expected_version')::int);
  if t.owner_id is distinct from p_actor then
    perform app.fail('forbidden', 'Only the assigned employee can acknowledge this work.');
  end if;
  if t.state <> 'assigned' then perform app.fail('invalid_transition', 'This work is not waiting for acknowledgment.'); end if;
  update public.tasks set acknowledged_at = now() where id = t.id;
  perform app.task_transition(t, 'W06', 'ready', p_actor);
  perform app.cancel_timers('task', t.id, array['acknowledgment']);
  perform app.close_inbox('task', t.id, 'acknowledge');
  perform app.resolve_exception_case('task-owner:' || t.id::text, p_actor, 'The new owner acknowledged the work.');
  return app.task_result(t.id);
end $$;

-- A dispute keeps the assignment in place and asks the assigning lead to confirm, reassign or cancel.
create or replace function app.op_task_dispute(p_actor uuid, p jsonb)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare t public.tasks;
begin
  perform app.require_fields(p, 'task_id', 'reason');
  t := app.task_lock(app.j_uuid(p, 'task_id'), (p ->> 'expected_version')::int);
  if t.owner_id is distinct from p_actor then perform app.fail('forbidden', 'Only the assigned employee can dispute this work.'); end if;
  if t.state not in ('assigned', 'ready') then
    perform app.fail('invalid_transition', 'Capacity or scope can be disputed before the work starts.');
  end if;
  update public.tasks set dispute_reason = btrim(p ->> 'reason'), dispute_at = now(), version = version + 1 where id = t.id;
  perform app.log_event(p_actor, 'TASK.DISPUTE', 'task', t.id, t.ref, t.project_id, t.state, t.state, null, p ->> 'reason');
  perform app.notify(t.assigner_id, 'action', 'An assignment was disputed', t.title, 'task', t.id, t.ref,
    'dispute', 'task-dispute:' || t.id::text || ':' || (t.version + 1)::text);
  return app.task_result(t.id);
end $$;

create or replace function app.op_task_confirm_assignment(p_actor uuid, p jsonb)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare t public.tasks;
begin
  perform app.require_fields(p, 'task_id', 'reason');
  t := app.task_lock(app.j_uuid(p, 'task_id'), (p ->> 'expected_version')::int);
  if not app.person_leads_task(p_actor, t) or t.owner_id = p_actor then
    perform app.fail('forbidden', 'Only the assigning lead can answer a dispute.');
  end if;
  if t.dispute_at is null then perform app.fail('invalid_transition', 'No dispute is open on this task.'); end if;
  update public.tasks set dispute_reason = null, dispute_at = null, version = version + 1 where id = t.id;
  perform app.log_event(p_actor, 'TASK.DISPUTE.CONFIRM', 'task', t.id, t.ref, t.project_id, t.state, t.state, null, p ->> 'reason');
  perform app.close_inbox('task', t.id, 'dispute');
  perform app.notify(t.owner_id, 'info', 'Your assignment was confirmed', t.title, 'task', t.id, t.ref,
    'dispute-answer', 'task-dispute-answer:' || t.id::text || ':' || (t.version + 1)::text);
  return app.task_result(t.id);
end $$;

create or replace function app.dependency_satisfied(d public.task_dependencies)
returns boolean language sql stable security definer set search_path = '' as $$
  select exists (select 1 from public.tasks o where o.id = d.depends_on_task_id
                   and (o.state = 'closed' or (d.required_event = 'approved' and o.state = 'approved')))
$$;

create or replace function app.task_unmet_dependencies(p_task uuid, p_kind text)
returns text language sql stable security definer set search_path = '' as $$
  select string_agg(o.ref || ' ' || o.title, '; ')
    from public.task_dependencies d join public.tasks o on o.id = d.depends_on_task_id
   where d.task_id = p_task and d.kind = p_kind and not app.dependency_satisfied(d)
$$;

create or replace function app.op_task_start(p_actor uuid, p jsonb)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare t public.tasks; v_unmet text;
begin
  perform app.require_fields(p, 'task_id');
  t := app.task_lock(app.j_uuid(p, 'task_id'), (p ->> 'expected_version')::int);
  if t.owner_id is distinct from p_actor then perform app.fail('forbidden', 'Only the owner can start this work.'); end if;
  if t.state <> 'ready' then
    perform app.fail('invalid_transition', case when t.state = 'assigned'
      then 'Acknowledge the assignment before starting.' else 'This work cannot be started from its current state.' end);
  end if;
  if exists (select 1 from public.task_blockers where task_id = t.id and state = 'open') then
    perform app.fail('blocked_dependency', 'An open hold must be resolved before this work can start.');
  end if;
  v_unmet := app.task_unmet_dependencies(t.id, 'hard_start');
  if v_unmet is not null then
    perform app.fail('blocked_dependency', 'This work waits for: ' || v_unmet || '.');
  end if;
  if t.project_id is not null and (select is_paused from public.projects where id = t.project_id) then
    perform app.fail('policy_hold', 'This project is paused.');
  end if;
  update public.tasks set started_at = coalesce(started_at, now()) where id = t.id;
  perform app.task_transition(t, 'W07', 'active', p_actor);
  return app.task_result(t.id);
end $$;

-- ---------------------------------------------------------------------------------------------
-- W08 Block, hold updates, W09 Resume, W10 Restore ready
-- ---------------------------------------------------------------------------------------------
create or replace function app.op_task_block(p_actor uuid, p jsonb)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare t public.tasks; v_id uuid := gen_random_uuid(); v_next timestamptz := app.j_ts(p, 'next_check_at');
  v_follow uuid := app.j_uuid(p, 'follow_up_owner_id'); v_code text := coalesce(p ->> 'reason_code', 'other');
  v_person uuid; v_warning text;
begin
  perform app.require_fields(p, 'task_id', 'impact', 'follow_up_owner_id', 'next_check_at');
  t := app.task_lock(app.j_uuid(p, 'task_id'), (p ->> 'expected_version')::int);
  if t.owner_id is distinct from p_actor then perform app.fail('forbidden', 'Only the owner can report a dependency on this work.'); end if;
  if t.state not in ('active', 'ready', 'blocked') then
    perform app.fail('invalid_transition', 'A hold can be reported on work that is ready or active.');
  end if;
  if v_code not in ('information', 'decision', 'material', 'access', 'predecessor', 'external', 'resource', 'other') then
    perform app.fail('invalid_input', 'Unknown reason code.');
  end if;
  if v_next is null or v_next <= now() then
    perform app.fail('invalid_input', 'The next check must be in the future.');
  end if;
  -- an external party still needs an internal follow-up owner
  if not exists (select 1 from public.people where id = v_follow and status = 'active' and not is_service_account) then
    perform app.fail('invalid_input', 'The follow-up owner must be an active Luxurycon employee.');
  end if;
  if coalesce(app.j_text(p, 'explanation'), app.j_text(p, 'evidence_document_id')) is null then
    perform app.fail('missing_fields', 'Add an explanation or evidence for the hold.');
  end if;
  insert into public.task_blockers (id, task_id, reason_code, impact, explanation, external_party, follow_up_owner_id,
    next_check_at, raised_by)
  values (v_id, t.id, v_code, btrim(p ->> 'impact'), app.j_text(p, 'explanation'), app.j_text(p, 'external_party'),
    v_follow, v_next, p_actor);
  if t.state <> 'blocked' then
    update public.tasks set blocked_from = t.state where id = t.id;
    perform app.task_transition(t, 'W08', 'blocked', p_actor, p ->> 'impact',
      jsonb_build_object('blocker_id', v_id, 'former_state', t.state, 'follow_up_owner_id', v_follow, 'reason_code', v_code));
  else
    update public.tasks set version = version + 1 where id = t.id;
    perform app.log_event(p_actor, 'W08', 'task', t.id, t.ref, t.project_id, 'blocked', 'blocked', null, p ->> 'impact',
      jsonb_build_object('blocker_id', v_id, 'additional_hold', true, 'follow_up_owner_id', v_follow, 'reason_code', v_code));
  end if;
  perform app.set_timer('blocker', v_id, 'blocker', 'remind', v_next);
  perform app.set_timer('blocker', v_id, 'blocker', 'escalate',
    app.add_working_minutes(t.calendar_id, v_next, app.policy_int('clocks.blocker_escalate_minutes', 120)));
  perform app.notify(v_follow, 'action', 'A hold on someone''s work needs your follow-up', t.title, 'task', t.id, t.ref,
    'blocker:' || v_id::text, 'blocker:' || v_id::text || ':' || v_follow::text, v_next);
  for v_person in select distinct x from unnest(array[t.assigner_id, t.reviewer_id]) x
                   where x is not null and x not in (p_actor, v_follow) loop
    perform app.notify(v_person, 'info', 'Work you follow is on hold', t.title, 'task', t.id, t.ref,
      'blocked', 'task-blocked:' || v_id::text || ':' || v_person::text);
  end loop;
  if t.due_at is not null and v_next > t.due_at then
    v_warning := 'The next check falls after the current due time.';
  end if;
  return app.task_result(t.id) || jsonb_build_object('blocker_id', v_id, 'warning', v_warning);
end $$;

create or replace function app.op_task_blocker_update(p_actor uuid, p jsonb)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare b public.task_blockers; t public.tasks; v_next timestamptz := app.j_ts(p, 'next_check_at');
begin
  perform app.require_fields(p, 'blocker_id', 'update', 'next_check_at');
  select * into b from public.task_blockers where id = app.j_uuid(p, 'blocker_id') for update;
  if not found or b.state <> 'open' then perform app.fail('not_found', 'This hold is not open.'); end if;
  t := app.task_lock(b.task_id);
  if not coalesce(p_actor in (b.follow_up_owner_id, t.owner_id), false) then
    perform app.fail('forbidden', 'Only the follow-up owner or the task owner can update this hold.');
  end if;
  if v_next is null or v_next <= now() then perform app.fail('invalid_input', 'The next check must be in the future.'); end if;
  update public.task_blockers set last_update = btrim(p ->> 'update'), last_update_at = now(), next_check_at = v_next where id = b.id;
  perform app.cancel_timers('blocker', b.id);
  perform app.set_timer('blocker', b.id, 'blocker', 'remind', v_next);
  perform app.set_timer('blocker', b.id, 'blocker', 'escalate',
    app.add_working_minutes(t.calendar_id, v_next, app.policy_int('clocks.blocker_escalate_minutes', 120)));
  perform app.log_event(p_actor, 'BLOCKER.UPDATE', 'task', t.id, t.ref, t.project_id, null, null, null, p ->> 'update',
    jsonb_build_object('blocker_id', b.id, 'next_check_at', v_next));
  return jsonb_build_object('blocker_id', b.id);
end $$;

-- A comment cannot release a hold. The release is a recorded act with its resolution.
create or replace function app.op_task_blocker_resolve(p_actor uuid, p jsonb)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare b public.task_blockers; t public.tasks; v_open int;
begin
  perform app.require_fields(p, 'blocker_id', 'resolution');
  select * into b from public.task_blockers where id = app.j_uuid(p, 'blocker_id') for update;
  if not found or b.state <> 'open' then perform app.fail('not_found', 'This hold is not open.'); end if;
  t := app.task_lock(b.task_id);
  if not coalesce(p_actor in (b.follow_up_owner_id, t.owner_id), false) and not app.person_leads_task(p_actor, t) then
    perform app.fail('forbidden', 'Only the follow-up owner, the task owner or the lead can release this hold.');
  end if;
  update public.task_blockers set state = 'resolved', resolved_by = p_actor, resolved_at = now(),
         resolution = btrim(p ->> 'resolution') where id = b.id;
  update public.tasks set version = version + 1 where id = t.id;
  perform app.cancel_timers('blocker', b.id);
  perform app.close_inbox('task', t.id, 'blocker:' || b.id::text);
  perform app.log_event(p_actor, 'BLOCKER.RESOLVE', 'task', t.id, t.ref, t.project_id, null, null, null, p ->> 'resolution',
    jsonb_build_object('blocker_id', b.id));
  select count(*) into v_open from public.task_blockers where task_id = t.id and state = 'open';
  if v_open = 0 and t.owner_id is not null and t.owner_id <> p_actor then
    perform app.notify(t.owner_id, 'action', 'The hold on your work was released', t.title, 'task', t.id, t.ref,
      'resume', 'task-resume:' || b.id::text);
  end if;
  return jsonb_build_object('blocker_id', b.id, 'open_holds', v_open);
end $$;

create or replace function app.op_task_resume(p_actor uuid, p jsonb)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare t public.tasks; v_open int;
begin
  perform app.require_fields(p, 'task_id');
  t := app.task_lock(app.j_uuid(p, 'task_id'), (p ->> 'expected_version')::int);
  if t.owner_id is distinct from p_actor then perform app.fail('forbidden', 'Only the owner can resume this work.'); end if;
  if t.state <> 'blocked' then perform app.fail('invalid_transition', 'This work is not blocked.'); end if;
  select count(*) into v_open from public.task_blockers where task_id = t.id and state = 'open';
  if v_open > 0 then
    perform app.fail('blocked_dependency', v_open || ' hold(s) are still open. Every hold must be released before work resumes.');
  end if;
  update public.tasks set blocked_from = null where id = t.id;
  if t.blocked_from = 'active' then
    perform app.task_transition(t, 'W09', 'active', p_actor);
  else
    perform app.task_transition(t, 'W10', 'ready', p_actor);
  end if;
  perform app.close_inbox('task', t.id, 'resume');
  return app.task_result(t.id);
end $$;

-- ---------------------------------------------------------------------------------------------
-- Dependencies. Circular links are rejected, including indirect loops (test Q04).
-- ---------------------------------------------------------------------------------------------
create or replace function app.op_task_add_dependency(p_actor uuid, p jsonb)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare t public.tasks; v_pred uuid := app.j_uuid(p, 'depends_on_task_id'); v_kind text := coalesce(p ->> 'kind', 'hard_start');
  v_id uuid;
begin
  perform app.require_fields(p, 'task_id', 'depends_on_task_id');
  t := app.task_lock(app.j_uuid(p, 'task_id'));
  if not (t.owner_id is not distinct from p_actor or t.creator_id is not distinct from p_actor or app.person_leads_task(p_actor, t)) then
    perform app.fail('forbidden', 'Only the owner or the lead can link a dependency.');
  end if;
  if t.state in ('closed', 'declined', 'cancelled') then perform app.fail('invalid_transition', 'This task is finished.'); end if;
  if v_kind not in ('hard_start', 'hard_finish', 'advisory') then perform app.fail('invalid_input', 'Unknown dependency type.'); end if;
  if v_pred = t.id or not app.person_can_read_task(p_actor, v_pred) then
    perform app.fail('invalid_input', 'Choose another task you can access.');
  end if;
  if exists (
    with recursive up(id) as (
      select d.depends_on_task_id from public.task_dependencies d where d.task_id = v_pred
      union
      select d.depends_on_task_id from public.task_dependencies d join up on d.task_id = up.id
    ) select 1 from up where id = t.id) then
    perform app.fail('invalid_input', 'This link would create a circular dependency. The existing links are unchanged.');
  end if;
  insert into public.task_dependencies (task_id, depends_on_task_id, kind, required_event, note, created_by)
  values (t.id, v_pred, v_kind, coalesce(app.j_text(p, 'required_event'), 'closed'), app.j_text(p, 'note'), p_actor)
  on conflict (task_id, depends_on_task_id) do update set kind = excluded.kind, required_event = excluded.required_event,
    note = excluded.note
  returning id into v_id;
  perform app.log_event(p_actor, 'DEPENDENCY.ADD', 'task', t.id, t.ref, t.project_id, null, null, null, null,
    jsonb_build_object('depends_on', v_pred, 'kind', v_kind));
  return jsonb_build_object('dependency_id', v_id);
end $$;

create or replace function app.op_task_remove_dependency(p_actor uuid, p jsonb)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare d public.task_dependencies; t public.tasks;
begin
  perform app.require_fields(p, 'dependency_id', 'reason');
  select * into d from public.task_dependencies where id = app.j_uuid(p, 'dependency_id');
  if not found then perform app.fail('not_found', 'This item is unavailable.'); end if;
  t := app.task_lock(d.task_id);
  -- the owner cannot lift their own hard prerequisite
  if not app.person_leads_task(p_actor, t) or (t.owner_id = p_actor and d.kind <> 'advisory' and t.kind <> 'personal') then
    perform app.fail('forbidden', 'Only the lead can remove a dependency.');
  end if;
  delete from public.task_dependencies where id = d.id;
  perform app.log_event(p_actor, 'DEPENDENCY.REMOVE', 'task', t.id, t.ref, t.project_id, null, null, null, p ->> 'reason',
    jsonb_build_object('depends_on', d.depends_on_task_id, 'kind', d.kind));
  return jsonb_build_object('dependency_id', d.id);
end $$;

-- A cancelled, refused or reopened predecessor is never treated as fulfilment.
create or replace function app.notify_dependents(t public.tasks, p_what text)
returns void language plpgsql security definer set search_path = '' as $$
declare d record;
begin
  for d in select o.id, o.ref, o.title, o.owner_id, o.project_id from public.task_dependencies x
             join public.tasks o on o.id = x.task_id
            where x.depends_on_task_id = t.id and o.state not in ('closed', 'declined', 'cancelled') loop
    perform app.notify(d.owner_id, 'alert', 'Work you depend on was ' || p_what, d.title, 'task', d.id, d.ref,
      'dependency', 'dependency:' || t.id::text || ':' || d.id::text || ':' || p_what || ':' || t.version::text);
    perform app.log_event(app.bot_id(), 'DEPENDENCY.FLAG', 'task', d.id, d.ref, d.project_id, null, null, null,
      'Predecessor ' || t.ref || ' was ' || p_what, jsonb_build_object('predecessor', t.id));
  end loop;
end $$;

-- ---------------------------------------------------------------------------------------------
-- W11 Submit: freeze a complete revision and open the review on that exact revision.
-- ---------------------------------------------------------------------------------------------
create or replace function app.op_task_submit(p_actor uuid, p jsonb)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare
  t public.tasks; v_id uuid := gen_random_uuid(); v_no int; v_ev jsonb; v_doc uuid; v_rev uuid;
  v_evidence jsonb := '[]'::jsonb; v_unmet text; v_gates jsonb; v_request uuid; w public.work_packages;
  v_qty numeric := app.j_num(p, 'quantity_claimed'); v_frac numeric := app.j_num(p, 'fraction_claimed');
begin
  perform app.require_fields(p, 'task_id', 'summary');
  t := app.task_lock(app.j_uuid(p, 'task_id'), (p ->> 'expected_version')::int);
  if t.owner_id is distinct from p_actor then perform app.fail('forbidden', 'Only the owner can submit this work.'); end if;
  if t.kind = 'personal' then perform app.fail('invalid_transition', 'A personal reminder is completed without review.'); end if;
  if t.state <> 'active' then
    perform app.fail('invalid_transition', case t.state
      when 'assigned' then 'Acknowledge and start the work before submitting it.'
      when 'ready' then 'Start the work before submitting it.'
      when 'correction' then 'Open the next working revision before submitting again.'
      else 'This work cannot be submitted from its current state.' end);
  end if;
  v_unmet := app.task_unmet_dependencies(t.id, 'hard_finish');
  if v_unmet is not null then
    perform app.fail('blocked_dependency', 'Submission waits for: ' || v_unmet || '.');
  end if;

  for v_ev in select value from jsonb_array_elements(coalesce(p -> 'evidence', '[]'::jsonb)) loop
    v_doc := nullif(v_ev ->> 'document_id', '')::uuid;
    v_rev := coalesce(nullif(v_ev ->> 'revision_id', '')::uuid,
                      (select current_revision_id from public.documents where id = v_doc));
    if v_doc is null or v_rev is null or not app.person_can_read_document(p_actor, v_doc)
       or not exists (select 1 from public.document_revisions where id = v_rev and document_id = v_doc)
       or not app.revision_is_evidence(v_rev) then
      perform app.fail('missing_evidence', 'Evidence must be a registered record with a readable file. Upload it before submitting.');
    end if;
    insert into public.document_links (document_id, revision_id, entity_type, entity_id, purpose, created_by)
    values (v_doc, v_rev, 'task', t.id, 'evidence', p_actor) on conflict do nothing;
    v_evidence := v_evidence || jsonb_build_array(jsonb_build_object('document_id', v_doc, 'revision_id', v_rev));
  end loop;
  if t.evidence_required and jsonb_array_length(v_evidence) = 0 then
    perform app.fail('missing_evidence', 'This work needs at least one evidence record before it can be submitted.');
  end if;
  -- the reviewer must be able to read every evidence record
  if t.reviewer_id is not null and exists (
       select 1 from jsonb_array_elements(v_evidence) e
        where not app.person_can_read_revision(t.reviewer_id, (e ->> 'revision_id')::uuid)) then
    perform app.fail('missing_evidence', 'The reviewer cannot read one of the evidence records. Ask its owner to grant access first.');
  end if;

  if t.work_package_id is not null then
    select * into w from public.work_packages where id = t.work_package_id;
    if v_qty is not null and (w.measurement <> 'quantity' or v_qty < 0) then
      perform app.fail('invalid_input', 'This package is not measured by quantity.');
    end if;
    if v_frac is not null and (w.measurement <> 'milestone' or v_frac < 0 or v_frac > 1) then
      perform app.fail('invalid_input', 'Report milestone completion between 0 and 100%.');
    end if;
  elsif v_qty is not null or v_frac is not null then
    perform app.fail('invalid_input', 'A quantity can be reported only for work inside a package.');
  end if;

  v_no := t.submission_no + 1;
  -- single review by the designated reviewer. An unfilled reviewer routes to management.
  v_gates := jsonb_build_array(case when t.reviewer_id is not null
    then jsonb_build_object('requirement', 'REV', 'seq', 1, 'designated', t.reviewer_id, 'label', 'P09 Review')
    else jsonb_build_object('requirement', 'MGT', 'seq', 1, 'label', 'P09 Review (no reviewer named)') end);
  if t.final_authority in ('TEC', 'TEC_FIN') then
    v_gates := v_gates || jsonb_build_array(jsonb_build_object('requirement', 'TEC', 'seq', 2, 'label', 'Technical decision'));
  end if;
  if t.final_authority in ('FIN', 'TEC_FIN') then
    v_gates := v_gates || jsonb_build_array(jsonb_build_object('requirement', 'FIN', 'seq', 2, 'label', 'Financial decision'));
  end if;

  update public.tasks set submission_no = v_no, submitted_at = now(), correction_due_at = null where id = t.id;
  insert into public.task_submissions (id, task_id, revision_no, cycle, summary, unresolved_exceptions, evidence,
    quantity_claimed, fraction_claimed, submitted_by)
  values (v_id, t.id, v_no, t.cycle, btrim(p ->> 'summary'), app.j_text(p, 'unresolved_exceptions'), v_evidence,
    v_qty, v_frac, p_actor);
  t.submission_no := v_no;
  perform app.task_transition(t, 'W11', 'review', p_actor, null, jsonb_build_object('submission_id', v_id, 'revision', v_no));
  v_request := app.open_approval(p_actor, 'P09', 'task', t.id, t.ref, v_no, t.project_id,
    'Review submitted work — ' || t.ref || ' R' || lpad(v_no::text, 2, '0'),
    jsonb_build_object('submission_id', v_id), v_gates, t.chain_id, array[t.owner_id]);
  update public.task_submissions set approval_request_id = v_request where id = v_id;
  perform app.close_inbox('task', t.id, 'correction');
  return app.task_result(t.id) || jsonb_build_object('submission_id', v_id, 'revision', v_no, 'request_id', v_request);
end $$;

-- ---------------------------------------------------------------------------------------------
-- W16 Close: the engine verifies the closure conditions and records one closure event.
-- ---------------------------------------------------------------------------------------------
create or replace function app.task_close_blockers(t public.tasks)
returns text language plpgsql stable security definer set search_path = '' as $$
declare v_unmet text; s public.task_submissions;
begin
  if exists (select 1 from public.approval_requests where subject_type = 'task' and subject_id = t.id and state = 'open') then
    return 'A decision on this work is still open.';
  end if;
  v_unmet := app.task_unmet_dependencies(t.id, 'hard_finish');
  if v_unmet is not null then return 'Waiting for: ' || v_unmet || '.'; end if;
  if t.requires_issue then
    select * into s from public.task_submissions where task_id = t.id and state = 'accepted'
     order by revision_no desc limit 1;
    if not exists (select 1 from jsonb_array_elements(coalesce(s.evidence, '[]'::jsonb)) e
                     join public.document_issues i on i.revision_id = (e ->> 'revision_id')::uuid and i.status = 'current') then
      return 'The approved revision has not been issued. Distribution evidence is required before closure.';
    end if;
  end if;
  return null;
end $$;

create or replace function app.task_try_close(p_task uuid, p_actor uuid)
returns boolean language plpgsql security definer set search_path = '' as $$
declare t public.tasks; v_reason text; v_person uuid;
begin
  select * into t from public.tasks where id = p_task for update;
  if t.state <> 'approved' then return false; end if;
  v_reason := app.task_close_blockers(t);
  if v_reason is not null then
    update public.tasks set residual_obligations = v_reason where id = t.id;
    for v_person in select distinct x from unnest(array[t.assigner_id, t.owner_id]) x where x is not null loop
      perform app.notify(v_person, 'action', 'Approved work is waiting for a closure condition', t.title, 'task', t.id, t.ref,
        'close', 'task-close:' || t.id::text || ':' || t.cycle::text || ':' || v_person::text);
    end loop;
    return false;
  end if;
  update public.tasks set closed_at = now(), residual_obligations = null where id = t.id;
  perform app.task_transition(t, 'W16', 'closed', p_actor);
  perform app.cancel_timers('task', t.id);
  perform app.close_inbox('task', t.id);
  return true;
end $$;

create or replace function app.op_task_close(p_actor uuid, p jsonb)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare t public.tasks;
begin
  perform app.require_fields(p, 'task_id');
  t := app.task_lock(app.j_uuid(p, 'task_id'), (p ->> 'expected_version')::int);
  if not app.person_can_read_task(p_actor, t.id) then perform app.fail('not_found', 'This item is unavailable.'); end if;
  if t.state <> 'approved' then perform app.fail('invalid_transition', 'Only approved work can be closed.'); end if;
  if not app.task_try_close(t.id, p_actor) then
    perform app.fail('blocked_dependency', coalesce(app.task_close_blockers(t), 'A closure condition is not met.'));
  end if;
  return app.task_result(t.id);
end $$;

-- ---------------------------------------------------------------------------------------------
-- W15 Accept (all mandatory gates passed on this revision), W13 Return, W17 Refuse
-- ---------------------------------------------------------------------------------------------
create or replace function app.task_apply_accept(r public.approval_requests, p_actor uuid)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare
  t public.tasks; s public.task_submissions; w public.work_packages;
  v_extra jsonb := coalesce(r.payload -> 'accept', '{}'::jsonb);
  v_qty numeric; v_frac numeric; v_closed boolean;
begin
  select * into t from public.tasks where id = r.subject_id for update;
  select * into s from public.task_submissions where id = app.j_uuid(r.payload, 'submission_id') for update;
  if t.state <> 'review' or s.revision_no <> t.submission_no or s.state <> 'submitted' then
    perform app.fail('stale_version', 'This review is no longer current. Refresh and review the latest revision.');
  end if;

  -- reported and accepted quantities stay distinct. Only the accepted figure moves progress.
  if s.quantity_claimed is not null then
    v_qty := app.j_num(v_extra, 'quantity_accepted');
    if v_qty is null or v_qty < 0 or v_qty > s.quantity_claimed then
      perform app.fail('missing_fields', 'Record the accepted quantity (between 0 and the reported ' || s.quantity_claimed || ').');
    end if;
  end if;
  if s.fraction_claimed is not null then
    v_frac := app.j_num(v_extra, 'fraction_accepted');
    if v_frac is null or v_frac < 0 or v_frac > s.fraction_claimed then
      perform app.fail('missing_fields', 'Record the accepted milestone completion.');
    end if;
  end if;

  update public.task_submissions
     set state = 'accepted', decided_by = p_actor, decided_at = now(), quantity_accepted = v_qty, fraction_accepted = v_frac
   where id = s.id;
  update public.tasks set approved_at = now() where id = t.id;
  perform app.task_transition(t, 'W15', 'approved', p_actor, null,
    jsonb_build_object('submission_id', s.id, 'request_id', r.id, 'quantity_accepted', v_qty, 'fraction_accepted', v_frac));

  if t.work_package_id is not null and (v_qty is not null or v_frac is not null) then
    select * into w from public.work_packages where id = t.work_package_id for update;
    update public.work_packages
       set accepted_quantity = accepted_quantity + coalesce(v_qty, 0),
           accepted_fraction = case when v_frac is not null then greatest(coalesce(accepted_fraction, 0), v_frac) else accepted_fraction end
     where id = w.id;
    update public.projects set last_verified_update_at = now() where id = w.project_id;
    perform app.log_event(p_actor, 'PROGRESS.ACCEPT', 'project', w.project_id, null, w.project_id, null, null,
      w.baseline_revision, null, jsonb_build_object('package_id', w.id, 'package', w.code, 'task_id', t.id,
        'submission_id', s.id, 'quantity_accepted', v_qty, 'fraction_accepted', v_frac,
        'cumulative_quantity', w.accepted_quantity + coalesce(v_qty, 0)));
    -- quantity beyond the approved baseline is capped in progress and routed to review
    if w.measurement = 'quantity' and w.baseline_quantity is not null
       and w.accepted_quantity + coalesce(v_qty, 0) > w.baseline_quantity then
      perform app.raise_exception_case('measurement_excess', 'project', w.project_id, null, w.project_id,
        'Accepted quantity on package ' || w.code || ' exceeds its approved baseline.',
        'Review the measurement or raise a variation. Progress stays capped at 100% for the package.',
        'package-excess:' || w.id::text, (select pm_id from public.projects where id = w.project_id));
    end if;
  end if;

  v_closed := app.task_try_close(t.id, p_actor);
  perform app.notify(t.owner_id, 'info', 'Your submitted work was accepted', t.title, 'task', t.id, t.ref,
    'outcome', 'task-accepted:' || s.id::text);
  return jsonb_build_object('task_id', t.id, 'state', case when v_closed then 'closed' else 'approved' end);
end $$;

create or replace function app.task_apply_rejection(
  r public.approval_requests, p_actor uuid, p_outcome text, p_reason text, p_extra jsonb)
returns void language plpgsql security definer set search_path = '' as $$
declare t public.tasks; s public.task_submissions; v_due timestamptz := app.j_ts(p_extra, 'correction_due');
begin
  select * into t from public.tasks where id = r.subject_id for update;
  select * into s from public.task_submissions where id = app.j_uuid(r.payload, 'submission_id') for update;
  if t.state <> 'review' or s.revision_no <> t.submission_no then
    perform app.fail('stale_version', 'This review is no longer current. Refresh and review the latest revision.');
  end if;
  if p_outcome = 'return' then
    -- a return names the failed criteria and a correction date. The owner stays accountable.
    if v_due is null or v_due <= now() then
      perform app.fail('missing_fields', 'A return needs a correction date in the future.');
    end if;
    update public.task_submissions set state = 'returned', decided_by = p_actor, decided_at = now(),
           decision_reason = p_reason, failed_criteria = coalesce(app.j_text(p_extra, 'failed_criteria'), p_reason)
     where id = s.id;
    update public.tasks set correction_due_at = v_due where id = t.id;
    perform app.task_transition(t, 'W13', 'correction', p_actor, p_reason,
      jsonb_build_object('submission_id', s.id, 'request_id', r.id, 'correction_due', v_due));
    perform app.notify(t.owner_id, 'action', 'Your submitted work was returned for correction', t.title, 'task', t.id, t.ref,
      'correction', 'task-returned:' || s.id::text, v_due);
  else
    update public.task_submissions set state = 'refused', decided_by = p_actor, decided_at = now(), decision_reason = p_reason
     where id = s.id;
    update public.tasks set outcome_reason = p_reason, closed_at = now() where id = t.id;
    perform app.task_transition(t, 'W17', 'declined', p_actor, p_reason,
      jsonb_build_object('submission_id', s.id, 'request_id', r.id));
    perform app.cancel_timers('task', t.id);
    perform app.close_inbox('task', t.id);
    perform app.notify(t.owner_id, 'info', 'Your submitted work was refused', t.title, 'task', t.id, t.ref,
      'outcome', 'task-refused:' || s.id::text);
    perform app.notify_dependents(t, 'refused');
  end if;
end $$;

-- W14 Revise: the owner opens the next working revision. The prior submission stays readable.
create or replace function app.op_task_revise(p_actor uuid, p jsonb)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare t public.tasks;
begin
  perform app.require_fields(p, 'task_id');
  t := app.task_lock(app.j_uuid(p, 'task_id'), (p ->> 'expected_version')::int);
  if t.owner_id is distinct from p_actor then perform app.fail('forbidden', 'Only the owner can revise this work.'); end if;
  if t.state <> 'correction' then perform app.fail('invalid_transition', 'This work is not waiting for correction.'); end if;
  perform app.task_transition(t, 'W14', 'active', p_actor, null,
    jsonb_build_object('next_revision', t.submission_no + 1,
      'carried_comments', (select failed_criteria from public.task_submissions
                            where task_id = t.id and revision_no = t.submission_no)));
  return app.task_result(t.id);
end $$;

-- W22 Invalidate: a changed or invalid premise before closure retires the approval.
create or replace function app.op_task_invalidate(p_actor uuid, p jsonb)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare t public.tasks; v_due timestamptz := app.j_ts(p, 'correction_due');
begin
  perform app.require_fields(p, 'task_id', 'reason', 'correction_due');
  t := app.task_lock(app.j_uuid(p, 'task_id'), (p ->> 'expected_version')::int);
  if t.state <> 'approved' then perform app.fail('invalid_transition', 'Only approved work that is not yet closed can be invalidated.'); end if;
  if p_actor = t.owner_id or not (t.reviewer_id is not distinct from p_actor or app.person_leads_task(p_actor, t)
       or exists (select 1 from public.approval_gates g join public.approval_requests r on r.id = g.request_id
                   where r.subject_type = 'task' and r.subject_id = t.id and r.subject_revision = t.submission_no
                     and g.decided_by is not distinct from p_actor and g.state = 'approved')) then
    perform app.fail('forbidden', 'Only an authorized reviewer can invalidate an approval.');
  end if;
  if v_due is null or v_due <= now() then perform app.fail('invalid_input', 'The correction date must be in the future.'); end if;
  update public.approval_requests set state = 'invalidated', close_reason = btrim(p ->> 'reason')
   where subject_type = 'task' and subject_id = t.id and action_code = 'P09' and subject_revision = t.submission_no
     and state = 'approved';
  update public.task_submissions set state = 'invalidated', decision_reason = btrim(p ->> 'reason'),
         failed_criteria = btrim(p ->> 'reason')
   where task_id = t.id and revision_no = t.submission_no;
  update public.tasks set approved_at = null, correction_due_at = v_due where id = t.id;
  perform app.task_transition(t, 'W22', 'correction', p_actor, p ->> 'reason', jsonb_build_object('correction_due', v_due));
  perform app.close_inbox('task', t.id, 'close');
  perform app.notify(t.owner_id, 'action', 'An approval on your work was withdrawn for correction', t.title, 'task', t.id, t.ref,
    'correction', 'task-invalidated:' || t.id::text || ':' || t.version::text, v_due);
  return app.task_result(t.id);
end $$;

-- ---------------------------------------------------------------------------------------------
-- W19 Cancel, W21 Transfer, W20 Reopen
-- ---------------------------------------------------------------------------------------------
create or replace function app.op_task_cancel(p_actor uuid, p jsonb)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare t public.tasks;
begin
  perform app.require_fields(p, 'task_id', 'reason');
  t := app.task_lock(app.j_uuid(p, 'task_id'), (p ->> 'expected_version')::int);
  if t.state = 'approved' then
    perform app.fail('invalid_transition', 'Approved work must be invalidated (W22) before it can be cancelled.');
  end if;
  if t.state not in ('assigned', 'ready', 'active', 'blocked', 'review', 'correction') then
    perform app.fail('invalid_transition', 'This work cannot be cancelled from its current state.');
  end if;
  if not app.person_leads_task(p_actor, t) then
    perform app.fail('forbidden', 'Only the authorized lead can cancel assigned work.');
  end if;
  if t.kind = 'controlled' then
    if app.j_text(p, 'impact') is null then
      perform app.fail('missing_fields', 'Describe the impact of cancelling this work.');
    end if;
    -- a changed commitment needs management, and the commitment itself is never erased
    if (t.has_commitment or app.j_bool(p, 'changes_commitment')) then
      if not app.person_has_role(p_actor, 'MGT') then
        perform app.fail('forbidden', 'This work carries a commitment. Management must decide its cancellation.');
      end if;
      if app.j_text(p, 'residual_obligations') is null then
        perform app.fail('missing_fields', 'Record how the remaining commitment will be resolved and who owns it.');
      end if;
    end if;
  end if;
  update public.tasks set outcome_reason = btrim(p ->> 'reason'), closed_at = now(),
         residual_obligations = app.j_text(p, 'residual_obligations') where id = t.id;
  perform app.task_transition(t, 'W19', 'cancelled', p_actor, p ->> 'reason',
    jsonb_build_object('impact', p ->> 'impact', 'had_commitment', t.has_commitment));
  perform app.close_approvals('task', t.id, null, 'cancelled', 'Task cancelled');
  update public.task_submissions set state = 'withdrawn' where task_id = t.id and state = 'submitted';
  perform app.cancel_timers('task', t.id);
  perform app.cancel_timers('blocker', b.id) from public.task_blockers b where b.task_id = t.id and b.state = 'open';
  perform app.close_inbox('task', t.id);
  perform app.resolve_exception_case('task-owner:' || t.id::text, p_actor, 'Task cancelled.');
  if t.owner_id is not null and t.owner_id <> p_actor then
    perform app.notify(t.owner_id, 'info', 'Work assigned to you was cancelled', t.title, 'task', t.id, t.ref,
      'outcome', 'task-cancelled:' || t.id::text);
  end if;
  perform app.notify_dependents(t, 'cancelled');
  if t.has_commitment then
    perform app.raise_exception_case('commitment_open', 'task', t.id, t.ref, t.project_id,
      'A cancelled task still carries a commitment that needs an authorized resolution.',
      app.j_text(p, 'residual_obligations'), 'task-commitment:' || t.id::text);
  end if;
  return app.task_result(t.id);
end $$;

-- Transfer keeps the due time, the holds and the elapsed history. The successor must acknowledge.
create or replace function app.op_task_transfer(p_actor uuid, p jsonb)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare t public.tasks; v_new uuid := app.j_uuid(p, 'owner_id'); v_calendar uuid;
begin
  perform app.require_fields(p, 'task_id', 'owner_id', 'reason', 'handover');
  t := app.task_lock(app.j_uuid(p, 'task_id'), (p ->> 'expected_version')::int);
  if t.kind = 'personal' then perform app.fail('invalid_transition', 'A personal reminder cannot be transferred.'); end if;
  if t.state = 'review' then
    perform app.fail('invalid_transition', 'This work is in review. It must be returned (W13) before the owner can change.');
  end if;
  if t.state not in ('assigned', 'ready', 'active', 'blocked', 'correction') then
    perform app.fail('invalid_transition', 'This work cannot be transferred from its current state.');
  end if;
  if not app.person_leads_task(p_actor, t) then
    perform app.fail('forbidden', 'Only the authorized lead can transfer this work.');
  end if;
  if v_new = t.owner_id then perform app.fail('invalid_input', 'Choose a different owner.'); end if;
  if not exists (select 1 from public.people where id = v_new and status = 'active' and not is_service_account) then
    perform app.fail('invalid_input', 'The new owner must be an active employee.');
  end if;
  if v_new = t.reviewer_id then
    perform app.fail('authority_conflict', 'The reviewer cannot become the owner. Change the reviewer first.');
  end if;
  v_calendar := coalesce(t.calendar_id, app.default_calendar_id());
  -- retire the former owner's reminders. Holds, due time and history stay.
  update public.inbox_items set state = 'withdrawn', closed_at = now()
   where subject_type = 'task' and subject_id = t.id and recipient_id = t.owner_id and state in ('open', 'read');
  update public.tasks set owner_id = v_new, assigned_at = now(), acknowledged_at = null, blocked_from = null,
         dispute_reason = null, dispute_at = null where id = t.id;
  perform app.task_transition(t, 'W21', 'assigned', p_actor, p ->> 'reason',
    jsonb_build_object('from_owner', t.owner_id, 'to_owner', v_new, 'handover', p ->> 'handover',
      'open_holds', (select count(*) from public.task_blockers where task_id = t.id and state = 'open')));
  perform app.task_set_ack_timers(t.id, v_calendar);
  perform app.notify(v_new, 'action', 'Work was transferred to you', t.title, 'task', t.id, t.ref,
    'acknowledge', 'task-assigned:' || t.id::text || ':' || v_new::text || ':' || (t.version + 1)::text, t.due_at);
  if t.owner_id is not null then
    perform app.notify(t.owner_id, 'info', 'Work was transferred from you', t.title, 'task', t.id, t.ref,
      'outcome', 'task-transferred:' || t.id::text || ':' || (t.version + 1)::text);
  end if;
  perform app.resolve_exception_case('task-owner:' || t.id::text, p_actor, 'Transferred to a new owner.');
  return app.task_result(t.id);
end $$;

-- Reopen starts a new work cycle under the same ID. The original closure stays in history and
-- nothing downstream is reversed automatically (tests Q14).
create or replace function app.op_task_reopen(p_actor uuid, p jsonb)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare t public.tasks; v_due timestamptz := app.j_ts(p, 'due_at'); v_calendar uuid;
begin
  perform app.require_fields(p, 'task_id', 'failed_criterion', 'due_at');
  t := app.task_lock(app.j_uuid(p, 'task_id'), (p ->> 'expected_version')::int);
  if t.kind <> 'controlled' then perform app.fail('invalid_transition', 'Only controlled work can be reopened.'); end if;
  if t.state <> 'closed' then perform app.fail('invalid_transition', 'Only closed work can be reopened.'); end if;
  if p_actor = t.owner_id or not (t.reviewer_id is not distinct from p_actor
        or (t.project_id is not null and app.person_manages_project(p_actor, t.project_id))
        or app.person_leads_task(p_actor, t)) then
    perform app.fail('forbidden', 'Only the project owner or the reviewer can reopen closed work.');
  end if;
  if v_due is null or v_due <= now() then perform app.fail('invalid_input', 'The new due time must be in the future.'); end if;
  if t.owner_id is null or not exists (select 1 from public.people where id = t.owner_id and status = 'active') then
    perform app.fail('policy_hold', 'The previous owner is no longer active. Name a new owner when reopening.');
  end if;
  v_calendar := coalesce(t.calendar_id, app.default_calendar_id());
  update public.tasks set cycle = cycle + 1, due_at = v_due, assigned_at = now(), acknowledged_at = null,
         approved_at = null, assigner_id = p_actor where id = t.id;
  perform app.task_transition(t, 'W20', 'assigned', p_actor, p ->> 'failed_criterion',
    jsonb_build_object('original_closed_at', t.closed_at, 'new_due_at', v_due, 'cycle', t.cycle + 1));
  perform app.task_set_ack_timers(t.id, v_calendar);
  perform app.task_set_delivery_timers(t.id, v_due, v_calendar);
  perform app.notify(t.owner_id, 'action', 'Closed work was reopened', t.title, 'task', t.id, t.ref,
    'acknowledge', 'task-assigned:' || t.id::text || ':' || t.owner_id::text || ':' || (t.version + 1)::text, v_due);
  perform app.notify_dependents(t, 'reopened');
  return app.task_result(t.id);
end $$;

-- ---------------------------------------------------------------------------------------------
-- Deadline change. An unapproved request leaves the existing timer running.
-- ---------------------------------------------------------------------------------------------
create or replace function app.op_task_request_deadline(p_actor uuid, p jsonb)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare t public.tasks; v_due timestamptz := app.j_ts(p, 'requested_due_at'); v_id uuid; v_person uuid; v_count int := 0;
begin
  perform app.require_fields(p, 'task_id', 'requested_due_at', 'reason', 'impact');
  t := app.task_lock(app.j_uuid(p, 'task_id'));
  if t.owner_id is distinct from p_actor then perform app.fail('forbidden', 'Only the owner can request a new due time.'); end if;
  if t.state not in ('assigned', 'ready', 'active', 'blocked', 'correction') then
    perform app.fail('invalid_transition', 'A new due time can be requested while the work is open.');
  end if;
  if v_due is null or v_due <= now() then perform app.fail('invalid_input', 'The requested due time must be in the future.'); end if;
  if exists (select 1 from public.task_deadline_requests where task_id = t.id and state = 'pending') then
    perform app.fail('invalid_transition', 'A deadline request is already waiting for a decision.');
  end if;
  insert into public.task_deadline_requests (task_id, prior_due_at, requested_due_at, reason, impact, recovery_plan, requested_by)
  values (t.id, t.due_at, v_due, btrim(p ->> 'reason'), btrim(p ->> 'impact'), app.j_text(p, 'recovery_plan'), p_actor)
  returning id into v_id;
  perform app.log_event(p_actor, 'DEADLINE.REQUEST', 'task', t.id, t.ref, t.project_id, null, null, null, p ->> 'reason',
    jsonb_build_object('deadline_request_id', v_id, 'current_due_at', t.due_at, 'requested_due_at', v_due));
  for v_person in select p2.id from public.people p2
                   where p2.status = 'active' and not p2.is_service_account and p2.id <> p_actor
                     and (p2.id = t.assigner_id or (t.project_id is not null and app.person_manages_project(p2.id, t.project_id))) loop
    v_count := v_count + 1;
    perform app.notify(v_person, 'decision', 'A due time change needs your decision', t.title, 'task', t.id, t.ref,
      'deadline:' || v_id::text, 'deadline:' || v_id::text || ':' || v_person::text);
  end loop;
  if v_count = 0 then
    for v_person in select app.people_with_role('MGT') loop
      perform app.notify(v_person, 'decision', 'A due time change needs your decision', t.title, 'task', t.id, t.ref,
        'deadline:' || v_id::text, 'deadline:' || v_id::text || ':' || v_person::text);
    end loop;
  end if;
  return jsonb_build_object('deadline_request_id', v_id);
end $$;

create or replace function app.op_task_decide_deadline(p_actor uuid, p jsonb)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare d public.task_deadline_requests; t public.tasks; v_outcome text := p ->> 'outcome'; w public.work_packages;
begin
  perform app.require_fields(p, 'deadline_request_id', 'outcome');
  select * into d from public.task_deadline_requests where id = app.j_uuid(p, 'deadline_request_id') for update;
  if not found or d.state <> 'pending' then perform app.fail('not_found', 'This request is no longer open.'); end if;
  t := app.task_lock(d.task_id);
  if v_outcome not in ('approve', 'refuse') then perform app.fail('invalid_input', 'Choose approve or refuse.'); end if;
  if d.requested_by = p_actor or not app.person_leads_task(p_actor, t) then
    perform app.fail('forbidden', 'Only the authorized lead can decide a due time change, and never for their own work.');
  end if;
  if v_outcome = 'refuse' and coalesce(btrim(p ->> 'reason'), '') = '' then
    perform app.fail('missing_fields', 'A reason is required when refusing.');
  end if;
  if v_outcome = 'approve' and t.work_package_id is not null then
    -- a lead changes an internal target only. A change to the approved baseline follows P10.
    select * into w from public.work_packages where id = t.work_package_id;
    if w.planned_finish is not null and (d.requested_due_at at time zone 'Africa/Addis_Ababa')::date > w.planned_finish then
      perform app.fail('policy_hold', 'The requested time is after the approved package finish. Use a baseline change (P10).');
    end if;
  end if;
  update public.task_deadline_requests set state = case v_outcome when 'approve' then 'approved' else 'refused' end,
         decided_by = p_actor, decided_at = now(), decision_reason = app.j_text(p, 'reason') where id = d.id;
  if v_outcome = 'approve' then
    update public.tasks set due_at = d.requested_due_at, version = version + 1 where id = t.id;
    perform app.task_set_delivery_timers(t.id, d.requested_due_at, coalesce(t.calendar_id, app.default_calendar_id()));
    perform app.close_inbox('task', t.id, 'overdue');
  end if;
  perform app.close_inbox('task', t.id, 'deadline:' || d.id::text);
  perform app.log_event(p_actor, 'DEADLINE.' || upper(v_outcome), 'task', t.id, t.ref, t.project_id, null, null, null,
    p ->> 'reason', jsonb_build_object('deadline_request_id', d.id, 'prior_due_at', d.prior_due_at,
      'requested_due_at', d.requested_due_at, 'original_due_at', t.original_due_at));
  perform app.notify(d.requested_by, 'info', 'Your due time request was ' || case v_outcome when 'approve' then 'approved' else 'refused' end,
    t.title, 'task', t.id, t.ref, 'outcome', 'deadline-outcome:' || d.id::text);
  return jsonb_build_object('deadline_request_id', d.id, 'state', case v_outcome when 'approve' then 'approved' else 'refused' end);
end $$;

-- A lead can change the reviewer of open work (approved reviewer routing, Vol 03 p.4).
create or replace function app.op_task_set_reviewer(p_actor uuid, p jsonb)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare t public.tasks; v_new uuid := app.j_uuid(p, 'reviewer_id');
begin
  perform app.require_fields(p, 'task_id', 'reviewer_id', 'reason');
  t := app.task_lock(app.j_uuid(p, 'task_id'), (p ->> 'expected_version')::int);
  if not app.person_leads_task(p_actor, t) or t.kind = 'personal' then
    perform app.fail('forbidden', 'Only the authorized lead can change the reviewer.');
  end if;
  if t.state in ('review', 'approved', 'closed', 'declined', 'cancelled') then
    perform app.fail('invalid_transition', 'The reviewer cannot change while a review is open or after the outcome.');
  end if;
  if v_new = t.owner_id then perform app.fail('authority_conflict', 'The owner cannot review their own work.'); end if;
  if not exists (select 1 from public.people where id = v_new and status = 'active' and not is_service_account) then
    perform app.fail('invalid_input', 'The reviewer must be an active employee.');
  end if;
  update public.tasks set reviewer_id = v_new, version = version + 1 where id = t.id;
  perform app.log_event(p_actor, 'TASK.REVIEWER', 'task', t.id, t.ref, t.project_id, null, null, null, p ->> 'reason',
    jsonb_build_object('from', t.reviewer_id, 'to', v_new));
  return app.task_result(t.id);
end $$;

-- A lead sets or corrects the due time of undated engine-created work before it starts.
create or replace function app.op_task_set_due(p_actor uuid, p jsonb)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare t public.tasks; v_due timestamptz := app.j_ts(p, 'due_at');
begin
  perform app.require_fields(p, 'task_id', 'due_at', 'reason');
  t := app.task_lock(app.j_uuid(p, 'task_id'), (p ->> 'expected_version')::int);
  if not app.person_leads_task(p_actor, t) or (t.owner_id = p_actor and t.kind = 'controlled' and t.due_at is not null) then
    perform app.fail('forbidden', 'Only the authorized lead can set the due time. An owner requests a change instead.');
  end if;
  if t.state not in ('assigned', 'ready', 'active', 'blocked', 'correction') then
    perform app.fail('invalid_transition', 'The due time can change while the work is open.');
  end if;
  if v_due is null or v_due <= now() then perform app.fail('invalid_input', 'The due time must be in the future.'); end if;
  update public.tasks set due_at = v_due, original_due_at = coalesce(original_due_at, v_due), version = version + 1 where id = t.id;
  perform app.task_set_delivery_timers(t.id, v_due, coalesce(t.calendar_id, app.default_calendar_id()));
  perform app.log_event(p_actor, 'DEADLINE.SET', 'task', t.id, t.ref, t.project_id, null, null, null, p ->> 'reason',
    jsonb_build_object('prior_due_at', t.due_at, 'due_at', v_due, 'original_due_at', coalesce(t.original_due_at, v_due)));
  if t.owner_id is not null and t.owner_id <> p_actor then
    perform app.notify(t.owner_id, 'info', 'The due time of your work changed', t.title, 'task', t.id, t.ref,
      'due', 'task-due:' || t.id::text || ':' || (t.version + 1)::text, v_due);
  end if;
  return app.task_result(t.id);
end $$;
