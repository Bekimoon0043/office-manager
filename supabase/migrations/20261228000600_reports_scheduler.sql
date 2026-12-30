-- 0006 Daily logs, daily reports and the scheduler (Vol 01 p.10, Vol 03 p.8-9, Vol 05 p.9,
-- Vol 12 UI13, Vol 15 p.14)
--
-- One dated report per active project and per ongoing process. A missing update stays visible.
-- A late log produces a linked amendment. The first edition is never rewritten.

create or replace function app.business_date(p_at timestamptz default now())
returns date language sql stable set search_path = '' as $$
  select (p_at at time zone 'Africa/Addis_Ababa')::date
$$;

create or replace function app.report_cutoff(p_date date)
returns timestamptz language sql stable security definer set search_path = '' as $$
  select (p_date::timestamp + app.policy_text('reports.cutoff_time', '18:00')::time) at time zone 'Africa/Addis_Ababa'
$$;

-- ---------------------------------------------------------------------------------------------
-- Daily logs (site, production, installation, office). A field observation, not acceptance.
-- ---------------------------------------------------------------------------------------------
create table public.daily_logs (
  id           uuid primary key default gen_random_uuid(),
  ref          text not null unique,                  -- LC-LOG-2026-000026
  project_id   uuid references public.projects(id),
  process_id   uuid references public.processes(id),
  report_date  date not null,
  log_type     text not null default 'site' check (log_type in ('site', 'production', 'installation', 'office')),
  author_id    uuid not null references public.people(id),
  location     text,
  shift        text,
  crew_total   int check (crew_total is null or crew_total >= 0),
  work_done    text,
  equipment    text,
  materials    text,
  issues       text,
  tomorrow     text,
  quantities   jsonb not null default '[]'::jsonb,    -- reported [{package_id, quantity, note}], never accepted progress
  no_activity  boolean not null default false,        -- "No activity confirmed" by the accountable owner
  captured_at  timestamptz,                           -- device time, supporting metadata only
  received_at  timestamptz not null default now(),    -- confirmed server time
  is_late      boolean not null default false,
  state        text not null default 'submitted' check (state in ('submitted', 'accepted', 'returned')),
  reviewed_by  uuid references public.people(id),
  reviewed_at  timestamptz,
  review_note  text,
  constraint daily_logs_scope_ck check ((project_id is not null) <> (process_id is not null))
);
create index daily_logs_project_idx on public.daily_logs (project_id, report_date) where project_id is not null;
create index daily_logs_process_idx on public.daily_logs (process_id, report_date) where process_id is not null;
create index daily_logs_author_idx on public.daily_logs (author_id, report_date);

-- ---------------------------------------------------------------------------------------------
-- Report runs, the frozen expected list, reports and their editions
-- ---------------------------------------------------------------------------------------------
create table public.report_runs (
  id              uuid primary key default gen_random_uuid(),
  business_date   date not null unique,
  cutoff_at       timestamptz not null,
  calendar_id     uuid references public.calendars(id),
  started_at      timestamptz not null default now(),
  finished_at     timestamptz,
  expected_count  int not null default 0,
  produced_count  int not null default 0,
  source_seq_to   bigint,
  rule_version    text,
  state           text not null default 'running' check (state in ('running', 'complete', 'incomplete'))
);

create table public.reports (
  id              uuid primary key default gen_random_uuid(),
  run_id          uuid not null references public.report_runs(id),
  scope_type      text not null check (scope_type in ('project', 'process')),
  project_id      uuid references public.projects(id),
  process_id      uuid references public.processes(id),
  business_date   date not null,
  produced        boolean not null default false,        -- false = expected but not produced (visible gap)
  current_edition int not null default 0,
  input_status    text check (input_status in ('complete', 'pending_review', 'update_missing', 'no_activity_confirmed')),
  reviewer_id     uuid references public.people(id),
  reviewed_by     uuid references public.people(id),
  reviewed_at     timestamptz,
  failure         text,
  constraint reports_scope_ck check ((scope_type = 'project' and project_id is not null and process_id is null)
                                  or (scope_type = 'process' and process_id is not null and project_id is null))
);
create unique index reports_project_day_key on public.reports (project_id, business_date) where project_id is not null;
create unique index reports_process_day_key on public.reports (process_id, business_date) where process_id is not null;
create index reports_run_idx on public.reports (run_id);
create index reports_date_idx on public.reports (business_date desc);

create table public.report_editions (
  id               uuid primary key default gen_random_uuid(),
  report_id        uuid not null references public.reports(id),
  edition          int not null,
  kind             text not null check (kind in ('original', 'amendment')),
  generated_at     timestamptz not null default now(),
  cutoff_at        timestamptz not null,
  source_seq_from  bigint,
  source_seq_to    bigint,
  input_status     text not null,
  missing_inputs   jsonb not null default '[]'::jsonb,
  content          jsonb not null,
  amends_edition   int,
  amendment_reason text,
  changed_fields   jsonb,
  unique (report_id, edition)
);
create trigger report_editions_immutable before update or delete on public.report_editions
  for each row execute function app.block_mutation();

-- ---------------------------------------------------------------------------------------------
-- Access
-- ---------------------------------------------------------------------------------------------
create or replace function app.person_can_read_process(p_person uuid, p_process uuid)
returns boolean language sql stable security definer set search_path = '' as $$
  select exists (select 1 from public.processes pr where pr.id = p_process
                   and (pr.owner_id = p_person or pr.backup_id = p_person
                        or (pr.division_id is not null and app.person_has_role(p_person, 'LEAD', null, pr.division_id))))
      or app.person_has_role(p_person, 'MGT') or app.person_has_role(p_person, 'AUD')
      or exists (select 1 from public.role_assignments ra where ra.person_id = p_person and ra.scope_type = 'process'
                   and ra.process_id = p_process and ra.revoked_at is null
                   and ra.valid_from <= now() and (ra.valid_until is null or ra.valid_until > now()))
$$;

create or replace function app.can_read_report(p_report uuid)
returns boolean language sql stable security definer set search_path = '' as $$
  select exists (select 1 from public.reports r where r.id = p_report
     and ((r.project_id is not null and app.person_can_read_project(app.current_person_id(), r.project_id))
       or (r.process_id is not null and app.person_can_read_process(app.current_person_id(), r.process_id))))
$$;

create or replace function app.can_read_log(p_log uuid)
returns boolean language sql stable security definer set search_path = '' as $$
  select exists (select 1 from public.daily_logs l where l.id = p_log
     and (l.author_id = app.current_person_id()
       or (l.project_id is not null and app.person_can_read_project(app.current_person_id(), l.project_id))
       or (l.process_id is not null and app.person_can_read_process(app.current_person_id(), l.process_id))))
$$;

-- ---------------------------------------------------------------------------------------------
-- Report content
-- ---------------------------------------------------------------------------------------------
-- Planned progress at a date from the approved package dates. Null when a package has no dates.
create or replace function app.project_planned_progress(p_project uuid, p_date date)
returns numeric language sql stable security definer set search_path = '' as $$
  select case when count(*) = 0 or count(*) filter (where w.planned_start is null or w.planned_finish is null) > 0
              then null
              else round(sum(w.weight * least(greatest(
                     (p_date - w.planned_start + 1)::numeric / greatest((w.planned_finish - w.planned_start + 1), 1), 0), 1)), 2) end
    from public.work_packages w where w.project_id = p_project and w.state <> 'cancelled'
$$;

create or replace function app.log_input_status(p_project uuid, p_process uuid, p_date date, p_cutoff timestamptz,
  out status text, out missing jsonb, out logs jsonb)
language plpgsql stable security definer set search_path = '' as $$
declare v_stage text; v_count int; v_pending int; v_none int;
begin
  select coalesce(jsonb_agg(jsonb_build_object('log_id', l.id, 'ref', l.ref, 'type', l.log_type,
           'author', app.person_name(l.author_id), 'state', l.state, 'received_at', l.received_at,
           'captured_at', l.captured_at, 'no_activity', l.no_activity, 'work_done', l.work_done,
           'crew_total', l.crew_total, 'issues', l.issues, 'tomorrow', l.tomorrow, 'quantities', l.quantities)
           order by l.received_at), '[]'::jsonb),
         count(*), count(*) filter (where l.state = 'submitted'), count(*) filter (where l.no_activity)
    into logs, v_count, v_pending, v_none
    from public.daily_logs l
   where l.report_date = p_date and l.received_at <= p_cutoff and l.state <> 'returned'
     and l.project_id is not distinct from p_project and l.process_id is not distinct from p_process;
  missing := '[]'::jsonb;
  if p_project is not null then
    select stage into v_stage from public.projects where id = p_project;
  end if;
  if v_count = 0 then
    -- a job in execution or testing owes a daily update. Elsewhere the records speak for the day.
    if v_stage in ('executing', 'testing') then
      status := 'update_missing'; missing := jsonb_build_array('Site update');
    else
      status := 'complete';
    end if;
  elsif v_none = v_count then status := 'no_activity_confirmed';
  elsif v_pending > 0 then status := 'pending_review';
  else status := 'complete';
  end if;
end $$;

create or replace function app.build_project_report(p_project uuid, p_date date, p_cutoff timestamptz)
returns jsonb language plpgsql stable security definer set search_path = '' as $$
declare
  p public.projects; v_from timestamptz := p_cutoff - interval '1 day';
  v_progress jsonb; v_planned numeric; i record; v_gate text;
begin
  select * into p from public.projects where id = p_project;
  v_progress := app.project_progress(p_project);
  v_planned := app.project_planned_progress(p_project, p_date);
  select * into i from app.log_input_status(p_project, null, p_date, p_cutoff);
  v_gate := case p.stage when 'mobilizing' then 'G10' when 'executing' then 'G11' when 'testing' then 'G13'
                         when 'aftercare' then 'G14' end;
  return jsonb_build_object(
    'scope', jsonb_build_object('project_id', p.id, 'ref', p.ref, 'name', p.name, 'stage', p.stage,
      'paused', p.is_paused, 'owner', app.person_name(p.pm_id)),
    'progress', v_progress || jsonb_build_object('planned_pct', v_planned,
      'variance_points', case when v_planned is not null and v_progress ->> 'status' = 'ok'
                              then (v_progress ->> 'accepted_pct')::numeric - v_planned end,
      'baseline_revision', (select max(revision) from public.project_baselines where project_id = p.id),
      'last_verified_update_at', p.last_verified_update_at,
      'packages', (select coalesce(jsonb_agg(jsonb_build_object('code', w.code, 'name', w.name, 'weight', w.weight,
                     'unit', w.unit, 'baseline_quantity', w.baseline_quantity, 'accepted_quantity', w.accepted_quantity,
                     'fraction', app.package_fraction(w), 'state', w.state) order by w.code), '[]'::jsonb)
                     from public.work_packages w where w.project_id = p.id and w.state <> 'cancelled')),
    'logs', i.logs,
    'input_status', i.status,
    'work', jsonb_build_object(
      'open', (select count(*) from public.tasks t where t.project_id = p.id and t.kind = 'controlled'
                 and t.state in ('requested', 'assigned', 'ready', 'active', 'blocked', 'review', 'correction', 'approved')),
      'new', (select count(*) from public.tasks t where t.project_id = p.id and t.kind = 'controlled'
                 and t.intake_at > v_from and t.intake_at <= p_cutoff),
      'closed', (select count(*) from public.events e where e.project_id = p.id and e.subject_type = 'task'
                 and e.action = 'W16' and e.occurred_at > v_from and e.occurred_at <= p_cutoff),
      'overdue', (select coalesce(jsonb_agg(jsonb_build_object('task_id', t.id, 'ref', t.ref, 'title', t.title,
                    'owner', app.person_name(t.owner_id), 'due_at', t.due_at, 'state', t.state) order by t.due_at), '[]'::jsonb)
                    from public.tasks t where t.project_id = p.id and t.kind = 'controlled' and t.due_at < p_cutoff
                     and t.state in ('assigned', 'ready', 'active', 'blocked', 'correction')),
      'blocked', (select coalesce(jsonb_agg(jsonb_build_object('task_id', t.id, 'ref', t.ref, 'title', t.title,
                    'owner', app.person_name(t.owner_id), 'reason', b.reason_code, 'impact', b.impact,
                    'next_action_holder', app.person_name(b.follow_up_owner_id), 'since', b.raised_at,
                    'next_check_at', b.next_check_at) order by b.raised_at), '[]'::jsonb)
                    from public.task_blockers b join public.tasks t on t.id = b.task_id
                   where t.project_id = p.id and b.state = 'open' and b.raised_at <= p_cutoff),
      'in_review', (select coalesce(jsonb_agg(jsonb_build_object('task_id', t.id, 'ref', t.ref, 'title', t.title,
                    'submitted_at', t.submitted_at, 'reviewer', app.person_name(t.reviewer_id)) order by t.submitted_at), '[]'::jsonb)
                    from public.tasks t where t.project_id = p.id and t.state = 'review' and t.submitted_at <= p_cutoff)),
    'decisions', (select coalesce(jsonb_agg(jsonb_build_object('request_id', r.id, 'ref', r.ref, 'title', r.title,
                    'waiting_since', r.requested_at,
                    'waiting_on', (select string_agg(distinct g.requirement, ', ') from public.approval_gates g
                                    where g.request_id = r.id and g.state in ('pending', 'held'))) order by r.requested_at), '[]'::jsonb)
                    from public.approval_requests r where r.project_id = p.id and r.state = 'open' and r.requested_at <= p_cutoff),
    'evidence_gaps', case when v_gate is null then '[]'::jsonb else
       (select coalesce(jsonb_agg(x), '[]'::jsonb) from jsonb_array_elements(app.project_gate_readiness(p.id, v_gate)) x
         where x ->> 'kind' = 'required' and not (x ->> 'satisfied')::boolean) end,
    'tomorrow', (select coalesce(jsonb_agg(jsonb_build_object('task_id', t.id, 'ref', t.ref, 'title', t.title,
                    'owner', app.person_name(t.owner_id), 'due_at', t.due_at) order by t.due_at), '[]'::jsonb)
                    from public.tasks t where t.project_id = p.id and t.kind = 'controlled'
                     and t.state in ('assigned', 'ready', 'active', 'blocked', 'correction')
                     and app.business_date(t.due_at) = p_date + 1));
end $$;

-- Process day: opening backlog + new + reopened - closed - declined - cancelled = closing backlog.
create or replace function app.build_process_report(p_process uuid, p_date date, p_cutoff timestamptz)
returns jsonb language plpgsql stable security definer set search_path = '' as $$
declare
  pr public.processes; v_from timestamptz := p_cutoff - interval '1 day';
  v_new int; v_reopened int; v_closed int; v_declined int; v_cancelled int; v_closing int; i record;
begin
  select * into pr from public.processes where id = p_process;
  select * into i from app.log_input_status(null, p_process, p_date, p_cutoff);
  select count(*) into v_new from public.tasks t
   where t.process_id = p_process and t.kind = 'controlled' and t.intake_at > v_from and t.intake_at <= p_cutoff;
  select count(*) filter (where e.action = 'W20'), count(*) filter (where e.action = 'W16'),
         count(*) filter (where e.action in ('W04', 'W17')),
         count(*) filter (where e.action = 'W19' or (e.action = 'W18' and e.from_state = 'requested'))
    into v_reopened, v_closed, v_declined, v_cancelled
    from public.events e join public.tasks t on t.id = e.subject_id
   where e.subject_type = 'task' and t.process_id = p_process and t.kind = 'controlled'
     and e.occurred_at > v_from and e.occurred_at <= p_cutoff;
  -- a clarification draft stays in the backlog: it entered Requested once and has no final outcome
  select count(*) into v_closing from public.tasks t
   where t.process_id = p_process and t.kind = 'controlled' and t.intake_at is not null and t.intake_at <= p_cutoff
     and t.state not in ('closed', 'declined', 'cancelled');
  return jsonb_build_object(
    'scope', jsonb_build_object('process_id', pr.id, 'code', pr.code, 'name', pr.name, 'owner', app.person_name(pr.owner_id)),
    'backlog', jsonb_build_object('opening', v_closing - v_new - v_reopened + v_closed + v_declined + v_cancelled,
      'new', v_new, 'reopened', v_reopened, 'closed', v_closed, 'declined', v_declined, 'cancelled', v_cancelled,
      'closing', v_closing),
    'oldest_unresolved', (select jsonb_build_object('task_id', t.id, 'ref', t.ref, 'title', t.title, 'state', t.state,
                            'owner', app.person_name(t.owner_id), 'since', t.intake_at)
                            from public.tasks t where t.process_id = p_process and t.kind = 'controlled'
                             and t.intake_at <= p_cutoff and t.state not in ('closed', 'declined', 'cancelled')
                           order by t.intake_at limit 1),
    'overdue', (select coalesce(jsonb_agg(jsonb_build_object('task_id', t.id, 'ref', t.ref, 'title', t.title,
                  'owner', app.person_name(t.owner_id), 'due_at', t.due_at, 'state', t.state) order by t.due_at), '[]'::jsonb)
                  from public.tasks t where t.process_id = p_process and t.kind = 'controlled' and t.due_at < p_cutoff
                   and t.state in ('assigned', 'ready', 'active', 'blocked', 'correction')),
    'blocked', (select coalesce(jsonb_agg(jsonb_build_object('task_id', t.id, 'ref', t.ref, 'title', t.title,
                  'owner', app.person_name(t.owner_id), 'next_action_holder', app.person_name(b.follow_up_owner_id),
                  'since', b.raised_at) order by b.raised_at), '[]'::jsonb)
                  from public.task_blockers b join public.tasks t on t.id = b.task_id
                 where t.process_id = p_process and b.state = 'open' and b.raised_at <= p_cutoff),
    'logs', i.logs,
    'input_status', i.status);
end $$;

-- ---------------------------------------------------------------------------------------------
-- Generation. The expected list is frozen first, independently of activity, so that a report
-- that could not be produced stays visible as a gap (Vol 12 UI13, Vol 15 p.14).
-- ---------------------------------------------------------------------------------------------
create or replace function app.generate_daily_reports(p_date date)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare
  v_run uuid; v_cutoff timestamptz := app.report_cutoff(p_date); v_seq bigint; r record;
  v_content jsonb; v_status text; v_missing jsonb; v_produced int := 0; v_expected int := 0; i record;
begin
  if exists (select 1 from public.report_runs where business_date = p_date) then
    return jsonb_build_object('business_date', p_date, 'skipped', true);       -- a retry returns the same run
  end if;
  select coalesce(max(seq), 0) into v_seq from public.events;
  insert into public.report_runs (business_date, cutoff_at, calendar_id, source_seq_to, rule_version)
  values (p_date, v_cutoff, app.default_calendar_id(), v_seq, app.policy_text('platform.policy_version', '1'))
  returning id into v_run;

  insert into public.reports (run_id, scope_type, project_id, business_date, reviewer_id)
  select v_run, 'project', p.id, p_date, p.pm_id from public.projects p
   where p.stage in ('mobilizing', 'executing', 'testing', 'aftercare');
  insert into public.reports (run_id, scope_type, process_id, business_date, reviewer_id)
  select v_run, 'process', pr.id, p_date, pr.owner_id from public.processes pr where pr.is_active;

  for r in select * from public.reports where run_id = v_run loop
    v_expected := v_expected + 1;
    begin
      if r.scope_type = 'project' then
        v_content := app.build_project_report(r.project_id, p_date, v_cutoff);
      else
        v_content := app.build_process_report(r.process_id, p_date, v_cutoff);
      end if;
      select * into i from app.log_input_status(r.project_id, r.process_id, p_date, v_cutoff);
      v_status := i.status; v_missing := i.missing;
      insert into public.report_editions (report_id, edition, kind, cutoff_at, source_seq_to, input_status, missing_inputs, content)
      values (r.id, 1, 'original', v_cutoff, v_seq, v_status, v_missing, v_content);
      update public.reports set produced = true, current_edition = 1, input_status = v_status where id = r.id;
      v_produced := v_produced + 1;
      if v_status = 'update_missing' then
        perform app.notify(r.reviewer_id, 'alert', 'A daily site update is missing', v_content -> 'scope' ->> 'ref',
          'report', r.id, null, 'missing', 'report-missing:' || r.id::text);
      else
        perform app.notify(r.reviewer_id, 'info', 'A daily report is ready for review',
          coalesce(v_content -> 'scope' ->> 'ref', v_content -> 'scope' ->> 'name'),
          'report', r.id, null, 'review', 'report-ready:' || r.id::text);
      end if;
    exception when others then
      update public.reports set failure = left(sqlerrm, 300) where id = r.id;
    end;
  end loop;

  update public.report_runs set finished_at = now(), expected_count = v_expected, produced_count = v_produced,
         state = case when v_produced = v_expected then 'complete' else 'incomplete' end
   where id = v_run;
  if v_produced < v_expected then
    perform app.raise_exception_case('report_gap', 'report_run', v_run, p_date::text, null,
      (v_expected - v_produced) || ' daily report(s) could not be produced for ' || p_date::text || '.',
      'Open the report list, find the incomplete reports and have the platform operator correct the cause.',
      'report-run:' || v_run::text);
  end if;
  return jsonb_build_object('business_date', p_date, 'expected', v_expected, 'produced', v_produced);
end $$;

-- A late input never rewrites the first edition. It adds a linked amendment naming what changed.
create or replace function app.amend_report(p_report uuid, p_reason text)
returns int language plpgsql security definer set search_path = '' as $$
declare r public.reports; e public.report_editions; i record; v_content jsonb; v_changed jsonb := '[]'::jsonb; v_no int;
begin
  select * into r from public.reports where id = p_report for update;
  if not found or not r.produced then return null; end if;
  select * into e from public.report_editions where report_id = r.id and edition = r.current_edition;
  -- everything received so far for that business date
  select * into i from app.log_input_status(r.project_id, r.process_id, r.business_date, now());
  v_content := e.content || jsonb_build_object('logs', i.logs, 'input_status', i.status);
  if e.content -> 'logs' is distinct from i.logs then v_changed := v_changed || '["logs"]'::jsonb; end if;
  if e.input_status is distinct from i.status then v_changed := v_changed || '["input_status"]'::jsonb; end if;
  if e.missing_inputs is distinct from i.missing then v_changed := v_changed || '["missing_inputs"]'::jsonb; end if;
  if jsonb_array_length(v_changed) = 0 then return r.current_edition; end if;
  v_no := r.current_edition + 1;
  insert into public.report_editions (report_id, edition, kind, cutoff_at, source_seq_from, source_seq_to, input_status,
    missing_inputs, content, amends_edition, amendment_reason, changed_fields)
  values (r.id, v_no, 'amendment', e.cutoff_at, e.source_seq_to, (select coalesce(max(seq), 0) from public.events),
    i.status, i.missing, v_content, e.edition, p_reason, v_changed);
  update public.reports set current_edition = v_no, input_status = i.status, reviewed_by = null, reviewed_at = null where id = r.id;
  perform app.notify(r.reviewer_id, 'info', 'A daily report was amended', p_reason, 'report', r.id, null,
    'amended', 'report-amended:' || r.id::text || ':' || v_no::text);
  return v_no;
end $$;

-- ---------------------------------------------------------------------------------------------
-- Commands: daily log, review (E09), no-activity confirmation, report review (A03)
-- ---------------------------------------------------------------------------------------------
create or replace function app.person_reviews_scope(p_person uuid, p_project uuid, p_process uuid)
returns boolean language sql stable security definer set search_path = '' as $$
  select (p_project is not null and app.person_manages_project(p_person, p_project))
      or (p_process is not null and exists (select 1 from public.processes pr
            where pr.id = p_process and (pr.owner_id = p_person or pr.backup_id = p_person)))
$$;

create or replace function app.op_log_submit(p_actor uuid, p jsonb)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare
  v_project uuid := app.j_uuid(p, 'project_id'); v_process uuid := app.j_uuid(p, 'process_id');
  v_date date := coalesce(app.j_date(p, 'report_date'), app.business_date());
  v_id uuid := gen_random_uuid(); v_ref text; v_none boolean := app.j_bool(p, 'no_activity');
  v_report uuid; v_late boolean := false; v_edition int; q jsonb; v_stage text; v_pm uuid;
begin
  if (v_project is null) = (v_process is null) then
    perform app.fail('missing_fields', 'Choose one project or one company process.');
  end if;
  if v_project is not null then
    if not (app.person_is_project_member(p_actor, v_project)
            or exists (select 1 from public.tasks t where t.project_id = v_project and t.owner_id is not distinct from p_actor
                        and t.state in ('assigned', 'ready', 'active', 'blocked', 'review', 'correction'))) then
      perform app.fail('forbidden', 'Only people working on this project can submit its daily log.');
    end if;
    select stage, pm_id into v_stage, v_pm from public.projects where id = v_project;
    if v_stage not in ('pursuit', 'submitted', 'awarded', 'mobilizing', 'executing', 'testing', 'aftercare') then
      perform app.fail('invalid_transition', 'This project is not active.');
    end if;
  elsif not (app.person_can_read_process(p_actor, v_process)
             or exists (select 1 from public.tasks t where t.process_id = v_process and t.owner_id is not distinct from p_actor)) then
    perform app.fail('forbidden', 'Only people working in this process can submit its daily log.');
  end if;
  if v_date > app.business_date() then perform app.fail('invalid_input', 'A log cannot be dated in the future.'); end if;
  -- "No activity confirmed" is the accountable owner's statement, never an assumption
  if v_none then
    if not app.person_reviews_scope(p_actor, v_project, v_process) then
      perform app.fail('forbidden', 'Only the project owner or process owner can confirm that there was no activity.');
    end if;
  elsif app.j_text(p, 'work_done') is null then
    perform app.fail('missing_fields', 'Missing required information: work completed.');
  end if;
  for q in select value from jsonb_array_elements(coalesce(p -> 'quantities', '[]'::jsonb)) loop
    if not exists (select 1 from public.work_packages w where w.id = nullif(q ->> 'package_id', '')::uuid and w.project_id = v_project)
       or coalesce((q ->> 'quantity')::numeric, -1) < 0 then
      perform app.fail('invalid_input', 'Each reported quantity needs a package of this project and a quantity of zero or more.');
    end if;
  end loop;

  select id into v_report from public.reports
   where business_date = v_date and project_id is not distinct from v_project and process_id is not distinct from v_process
     and produced;
  v_late := v_report is not null;
  v_ref := app.next_ref('daily_log', 'LC-LOG', 6, true);
  insert into public.daily_logs (id, ref, project_id, process_id, report_date, log_type, author_id, location, shift,
    crew_total, work_done, equipment, materials, issues, tomorrow, quantities, no_activity, captured_at, is_late, state,
    reviewed_by, reviewed_at)
  values (v_id, v_ref, v_project, v_process, v_date, coalesce(app.j_text(p, 'log_type'), case when v_process is null then 'site' else 'office' end),
    p_actor, app.j_text(p, 'location'), app.j_text(p, 'shift'), (p ->> 'crew_total')::int,
    case when v_none then 'No activity confirmed' else btrim(p ->> 'work_done') end, app.j_text(p, 'equipment'),
    app.j_text(p, 'materials'), app.j_text(p, 'issues'), app.j_text(p, 'tomorrow'), coalesce(p -> 'quantities', '[]'::jsonb),
    v_none, app.j_ts(p, 'captured_at'), v_late,
    case when v_none then 'accepted' else 'submitted' end,
    case when v_none then p_actor end, case when v_none then now() end);
  perform app.log_event(p_actor, 'LOG.SUBMIT', 'daily_log', v_id, v_ref, v_project, null, 'submitted', null, null,
    jsonb_build_object('report_date', v_date, 'late', v_late, 'no_activity', v_none));
  if v_project is not null then
    update public.projects set last_verified_update_at = now() where id = v_project;
  end if;
  if not v_none then
    perform app.notify(coalesce(v_pm, (select owner_id from public.processes where id = v_process)), 'action',
      'A daily log is waiting for your review', v_ref, 'daily_log', v_id, v_ref, 'review', 'log-review:' || v_id::text);
  end if;
  if v_late then
    -- device time cannot backdate the record: the original edition keeps showing the gap
    v_edition := app.amend_report(v_report, 'Late daily log ' || v_ref || ' received after the cutoff');
  end if;
  return jsonb_build_object('log_id', v_id, 'ref', v_ref, 'late', v_late, 'amended_edition', v_edition);
end $$;

-- E09: the reviewer accepts or returns the log. Accepting a log does not accept its quantities.
create or replace function app.op_log_review(p_actor uuid, p jsonb)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare l public.daily_logs; v_outcome text := p ->> 'outcome';
begin
  perform app.require_fields(p, 'log_id', 'outcome');
  select * into l from public.daily_logs where id = app.j_uuid(p, 'log_id') for update;
  if not found then perform app.fail('not_found', 'This item is unavailable.'); end if;
  if l.state <> 'submitted' then perform app.fail('invalid_transition', 'This log was already reviewed.'); end if;
  if v_outcome not in ('accept', 'return') then perform app.fail('invalid_input', 'Choose accept or return.'); end if;
  if l.author_id = p_actor or not app.person_reviews_scope(p_actor, l.project_id, l.process_id) then
    perform app.fail('forbidden', 'Only the project owner or process owner can review a daily log, and never their own.');
  end if;
  if v_outcome = 'return' and coalesce(btrim(p ->> 'note'), '') = '' then
    perform app.fail('missing_fields', 'A reason is required when returning a log.');
  end if;
  update public.daily_logs set state = case v_outcome when 'accept' then 'accepted' else 'returned' end,
         reviewed_by = p_actor, reviewed_at = now(), review_note = app.j_text(p, 'note') where id = l.id;
  perform app.close_inbox('daily_log', l.id, 'review');
  perform app.log_event(p_actor, 'E09.' || upper(v_outcome), 'daily_log', l.id, l.ref, l.project_id, 'submitted',
    case v_outcome when 'accept' then 'accepted' else 'returned' end, null, p ->> 'note');
  if v_outcome = 'return' then
    perform app.notify(l.author_id, 'action', 'Your daily log was returned', l.ref, 'daily_log', l.id, l.ref,
      'returned', 'log-returned:' || l.id::text);
  end if;
  return jsonb_build_object('log_id', l.id, 'state', case v_outcome when 'accept' then 'accepted' else 'returned' end);
end $$;

create or replace function app.op_report_review(p_actor uuid, p jsonb)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare r public.reports;
begin
  perform app.require_fields(p, 'report_id');
  select * into r from public.reports where id = app.j_uuid(p, 'report_id') for update;
  if not found or not r.produced then perform app.fail('not_found', 'This item is unavailable.'); end if;
  if not (app.person_reviews_scope(p_actor, r.project_id, r.process_id) or app.person_has_role(p_actor, 'MGT')) then
    perform app.fail('forbidden', 'Only the designated reviewer can mark this report as reviewed.');
  end if;
  update public.reports set reviewed_by = p_actor, reviewed_at = now() where id = r.id;
  perform app.close_inbox('report', r.id, null, p_actor);
  perform app.log_event(p_actor, 'A03.REVIEW', 'report', r.id, r.business_date::text, r.project_id, null, null,
    r.current_edition, app.j_text(p, 'note'));
  return jsonb_build_object('report_id', r.id, 'edition', r.current_edition);
end $$;

-- ---------------------------------------------------------------------------------------------
-- Timers
-- ---------------------------------------------------------------------------------------------
create or replace function app.fire_timer(tm public.timers)
returns void language plpgsql security definer set search_path = '' as $$
declare t public.tasks; g public.approval_gates; r public.approval_requests; b public.task_blockers;
  v_person uuid; v_key text := 'timer:' || tm.id::text;
begin
  if tm.subject_type = 'gate' then
    select * into g from public.approval_gates where id = tm.subject_id;
    if not found or g.state not in ('pending', 'held') then return; end if;
    select * into r from public.approval_requests where id = g.request_id;
    if tm.stage = 'remind' then
      for v_person in select app.gate_candidates(g.id) loop
        perform app.notify(v_person, 'reminder', 'A decision is still waiting for you', r.title, 'approval', r.id, r.ref,
          'gate:' || g.id::text, v_key || ':' || v_person::text, g.due_at);
      end loop;
    else
      -- no approval is ever issued by timeout: management is told the decision is still waiting
      for v_person in select app.people_with_role('MGT') loop
        perform app.notify(v_person, 'escalation', 'A decision has waited past its review time', r.title, 'approval', r.id, r.ref,
          'gate-escalation:' || g.id::text, v_key || ':' || v_person::text);
      end loop;
    end if;

  elsif tm.subject_type = 'task' then
    select * into t from public.tasks where id = tm.subject_id;
    if not found then return; end if;
    if tm.clock = 'intake' and t.state = 'requested' then
      if tm.stage = 'remind' then
        for v_person in select app.task_intake_holders(t) loop
          perform app.notify(v_person, 'reminder', 'A work request is still waiting for your decision', t.title,
            'task', t.id, t.ref, 'intake', v_key || ':' || v_person::text);
        end loop;
      else
        for v_person in select app.people_with_role('MGT') loop
          perform app.notify(v_person, 'escalation', 'A work request has no disposition', t.title, 'task', t.id, t.ref,
            'intake-escalation', v_key || ':' || v_person::text);
        end loop;
      end if;
    elsif tm.clock = 'acknowledgment' and t.state = 'assigned' then
      if tm.stage = 'remind' then
        perform app.notify(t.owner_id, 'reminder', 'Please acknowledge your assignment', t.title, 'task', t.id, t.ref,
          'acknowledge', v_key);
      else
        -- alert the assigning lead. There is no automatic acceptance.
        perform app.notify(t.assigner_id, 'escalation', 'An assignment is still unacknowledged', t.title, 'task', t.id, t.ref,
          'ack-escalation', v_key);
      end if;
    elsif tm.clock = 'delivery' and t.state in ('assigned', 'ready', 'active', 'blocked', 'correction') then
      if tm.stage = 'warn' then
        perform app.notify(t.owner_id, 'reminder', 'Work is due soon', t.title, 'task', t.id, t.ref, 'due', v_key, t.due_at);
      elsif tm.stage = 'overdue' then
        perform app.notify(t.owner_id, 'alert', 'Work is overdue. Record a recovery update', t.title, 'task', t.id, t.ref,
          'overdue', v_key, t.due_at);
      elsif t.kind = 'controlled' then
        for v_person in select distinct x from unnest(array[t.assigner_id,
                             (select pm_id from public.projects where id = t.project_id)]) x
                         where x is not null and x <> t.owner_id loop
          perform app.notify(v_person, 'escalation', 'Assigned work is overdue', t.title, 'task', t.id, t.ref,
            'overdue-escalation', v_key || ':' || v_person::text);
        end loop;
      end if;
    end if;

  elsif tm.subject_type = 'blocker' then
    select * into b from public.task_blockers where id = tm.subject_id;
    if not found or b.state <> 'open' then return; end if;
    select * into t from public.tasks where id = b.task_id;
    if tm.stage = 'remind' then
      perform app.notify(b.follow_up_owner_id, 'reminder', 'A hold is due for follow-up', t.title, 'task', t.id, t.ref,
        'blocker:' || b.id::text, v_key, b.next_check_at);
    elsif b.next_check_at <= now() then
      for v_person in select distinct x from unnest(array[t.assigner_id, t.owner_id]) x
                       where x is not null and x <> b.follow_up_owner_id loop
        perform app.notify(v_person, 'escalation', 'A hold has no follow-up update', t.title, 'task', t.id, t.ref,
          'blocker-escalation:' || b.id::text, v_key || ':' || v_person::text);
      end loop;
    end if;
  end if;
end $$;

create or replace function app.fire_due_timers(p_limit int default 500)
returns int language plpgsql security definer set search_path = '' as $$
declare tm public.timers; v_count int := 0;
begin
  for tm in select * from public.timers where state = 'pending' and fire_at <= now()
             order by fire_at limit p_limit for update skip locked loop
    perform app.fire_timer(tm);
    update public.timers set state = 'fired', fired_at = now() where id = tm.id;
    v_count := v_count + 1;
  end loop;
  return v_count;
end $$;

-- ---------------------------------------------------------------------------------------------
-- Worker entry points (service role only). The worker is a small scheduled process on Railway.
-- ---------------------------------------------------------------------------------------------
create or replace function public.worker_tick()
returns jsonb language plpgsql security definer set search_path = '' as $$
declare
  v_run bigint; v_details jsonb := '{}'::jsonb; v_date date; v_today date := app.business_date();
  v_routing int; v_timers int; v_closed int := 0; v_reports jsonb := '[]'::jsonb; t record;
begin
  insert into public.job_runs (job) values ('tick') returning id into v_run;
  begin
    perform set_config('app.actor_id', coalesce(app.bot_id()::text, ''), true);
    v_routing := app.routing_tick();
    v_timers := app.fire_due_timers();
    for t in select id from public.tasks where state = 'approved' loop
      if app.task_try_close(t.id, app.bot_id()) then v_closed := v_closed + 1; end if;
    end loop;
    -- catch up missed days after an outage, oldest first. Existing runs are skipped.
    for v_date in select d::date from generate_series(v_today - 7, v_today, interval '1 day') d loop
      if now() >= app.report_cutoff(v_date)
         and v_date >= coalesce((select min(app.business_date(created_at)) from public.companies), v_today)
         and not exists (select 1 from public.report_runs where business_date = v_date) then
        v_reports := v_reports || jsonb_build_array(app.generate_daily_reports(v_date));
      end if;
    end loop;
    v_details := jsonb_build_object('routing_changes', v_routing, 'timers_fired', v_timers,
      'tasks_closed', v_closed, 'reports', v_reports);
    update public.job_runs set finished_at = now(), ok = true, details = v_details where id = v_run;
  exception when others then
    update public.job_runs set finished_at = now(), ok = false,
           details = jsonb_build_object('error', left(sqlerrm, 500)) where id = v_run;
    v_details := jsonb_build_object('error', left(sqlerrm, 500));
  end;
  return v_details || jsonb_build_object('run_id', v_run);
end $$;

-- Push deliveries: the worker claims queued items, sends them and reports the result. The
-- payload is a generic title and a link. Nothing sensitive reaches a lock screen.
create or replace function public.worker_claim_push(p_limit int default 50)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare v jsonb;
begin
  with due as (
    select d.id from public.notification_deliveries d
     where d.state = 'queued' and d.next_attempt_at <= now()
     order by d.next_attempt_at limit p_limit for update skip locked
  ), claimed as (
    update public.notification_deliveries d
       set attempts = attempts + 1, next_attempt_at = now() + make_interval(mins => least(60, 2 * (attempts + 1)))
      from due where d.id = due.id
    returning d.id, d.inbox_item_id, d.attempts
  )
  select coalesce(jsonb_agg(jsonb_build_object('delivery_id', c.id, 'attempts', c.attempts, 'title', i.title,
           'inbox_item_id', i.id, 'state', i.state,
           'subscriptions', (select coalesce(jsonb_agg(jsonb_build_object('endpoint', s.endpoint, 'p256dh', s.p256dh,
                               'auth', s.auth_secret)), '[]'::jsonb)
                               from public.push_subscriptions s where s.person_id = i.recipient_id and s.revoked_at is null))), '[]'::jsonb)
    into v from claimed c join public.inbox_items i on i.id = c.inbox_item_id;
  return v;
end $$;

create or replace function public.worker_push_result(p_delivery uuid, p_state text, p_error text default null,
  p_dead_endpoints text[] default '{}')
returns void language plpgsql security definer set search_path = '' as $$
begin
  -- the inbox entry stays authoritative whatever happens to the push
  update public.notification_deliveries
     set state = case when p_state in ('sent', 'skipped') then p_state
                      when attempts >= 5 then 'failed' else 'queued' end,
         sent_at = case when p_state = 'sent' then now() end, last_error = left(p_error, 300)
   where id = p_delivery;
  update public.push_subscriptions set revoked_at = now() where endpoint = any (p_dead_endpoints) and revoked_at is null;
end $$;
