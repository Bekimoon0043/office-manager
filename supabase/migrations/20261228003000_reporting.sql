-- 0030 Volume 13, part 1: the expected list, daily production, the independent check,
--      corrections and working-time arithmetic (R01, R02, R03, R10; VA10, A03)
--
-- Rules carried here
--   * The expected list is built from lifecycle records, never from activity. An empty feed cannot shrink it.
--   * One report per accountable subject and date: a project, a standing process, or one open case.
--   * A second, separate check compares the expected list with what was published. It also notices a missing run.
--   * A published edition is never changed. A correction adds an edition that names what differs.
--   * Accepted progress is read as it stood at the cutoff, also when the report is produced later.

insert into public.policy_settings (key, value, description, status, source_ref) values
  ('reports.publish_minutes', '10', 'Minutes after the cutoff by which every daily report should be published.', 'proposed', 'Vol 13 RD01'),
  ('reports.check_minutes', '15', 'Minutes after the cutoff when the independent check compares expected and published reports.', 'proposed', 'Vol 13 RD01'),
  ('reports.week_end_day', '5', 'Last day of the reporting week (1 = Monday, 7 = Sunday). The weekly review is produced after its cutoff.', 'proposed', 'Vol 13 R05'),
  ('reports.review_response_days', '5', 'Working days an employee has to check the evidence of a review.', 'proposed', 'Vol 13 RD04'),
  ('reports.check_response_days', '3', 'Working days to decide a challenge or a report correction before management is reminded.', 'proposed', 'Vol 13 RD04'),
  ('reports.reviews_trial', 'true', 'Reviews are a trial: a conclusion is marked as not for use in consequential decisions. Management switches this off after a complete observation cycle.', 'proposed', 'Vol 13 RD06')
on conflict (key) do nothing;

-- ---------------------------------------------------------------------------------------------
-- Tables
-- ---------------------------------------------------------------------------------------------
-- RD03: a standing operation has one report that lists its items. Where every item is a case, each case has its own.
alter table public.processes add column report_mode text not null default 'whole' check (report_mode in ('whole', 'cases'));
update public.processes set report_mode = 'cases' where code = 'RENEWALS';

alter table public.reports drop constraint reports_scope_ck, drop constraint reports_scope_type_check, drop constraint reports_input_status_check;
alter table public.reports
  add column case_type text check (case_type in ('renewal_case', 'buy_request', 'task')),
  add column case_id uuid,
  add column case_ref text,
  add column title text,
  add column linked_projects uuid[] not null default '{}',
  add column owner_id uuid references public.people(id),
  add column inclusion text check (inclusion in ('open', 'opened', 'reopened', 'closed', 'opened_closed')),
  add column expected_inputs jsonb not null default '[]'::jsonb,
  add column published_at timestamptz,
  add constraint reports_scope_type_check check (scope_type in ('project', 'process', 'case')),
  add constraint reports_input_status_check check (input_status in ('complete', 'pending_review', 'update_missing', 'no_activity_confirmed', 'not_required', 'unavailable')),
  add constraint reports_scope_ck check (num_nonnulls(project_id, process_id, case_id) = 1 and (scope_type = 'project') = (project_id is not null) and (scope_type = 'process') = (process_id is not null) and (case_id is null) = (case_type is null));
create unique index reports_case_day_key on public.reports (case_type, case_id, business_date) where case_id is not null;
create index reports_linked_idx on public.reports using gin (linked_projects);
update public.reports r set published_at = (select e.generated_at from public.report_editions e where e.report_id = r.id and e.edition = 1) where r.produced;

alter table public.report_runs add column interval_from timestamptz, add column publish_by timestamptz;
update public.report_runs set interval_from = cutoff_at - interval '1 day', publish_by = cutoff_at + interval '10 minutes';

-- R03: the result of the independent check, one row per date. The first result stays.
create table public.report_checks (
  business_date date primary key,
  first_state   text not null check (first_state in ('ok', 'absent', 'gaps')),
  state         text not null check (state in ('ok', 'absent', 'gaps')),
  expected      int not null,
  published     int not null,
  on_time       int not null,
  complete      int not null,
  missing       jsonb not null default '[]'::jsonb,     -- expected subjects without a published report
  first_checked_at timestamptz not null default now(),
  checked_at    timestamptz not null default now()
);

-- What each work package counted at any moment, so that a report can be rebuilt as of its cutoff.
create table public.package_history (
  id                bigint generated always as identity primary key,
  package_id        uuid not null references public.work_packages(id),
  at                timestamptz not null default now(),
  accepted_quantity numeric(18, 4),
  accepted_fraction numeric(7, 6),
  baseline_quantity numeric(18, 4),
  weight            numeric(7, 4),
  state             text not null
);
create index package_history_idx on public.package_history (package_id, at desc, id desc);
insert into public.package_history (package_id, accepted_quantity, accepted_fraction, baseline_quantity, weight, state)
select id, accepted_quantity, accepted_fraction, baseline_quantity, weight, state from public.work_packages;
create or replace function app.package_track()
returns trigger language plpgsql security definer set search_path = '' as $$
begin
  if tg_op = 'INSERT' or (old.accepted_quantity, old.accepted_fraction, old.baseline_quantity, old.weight, old.state) is distinct from (new.accepted_quantity, new.accepted_fraction, new.baseline_quantity, new.weight, new.state) then
    insert into public.package_history (package_id, accepted_quantity, accepted_fraction, baseline_quantity, weight, state)
    values (new.id, new.accepted_quantity, new.accepted_fraction, new.baseline_quantity, new.weight, new.state);
  end if;
  return new;
end $$;
create trigger work_packages_track after insert or update on public.work_packages for each row execute function app.package_track();
create trigger package_history_immutable before update or delete on public.package_history for each row execute function app.block_mutation();

-- R10: a disputed fact in a published report
create table public.report_corrections (
  id              uuid primary key default gen_random_uuid(),
  ref             text not null unique,
  report_id       uuid not null references public.reports(id),
  edition         int not null,
  fact            text not null,
  published_value text not null,
  corrected_value text not null,
  effective_on    date not null,                 -- the day the fact belongs to
  reason          text not null,
  document_id     uuid references public.documents(id),
  raised_by       uuid not null references public.people(id),
  raised_at       timestamptz not null default now(),
  reviewer_id     uuid references public.people(id),
  due_at          timestamptz,
  state           text not null default 'open' check (state in ('open', 'accepted', 'declined')),
  source_ref      text,                          -- where the owning record was corrected
  decision_note   text,
  decided_by      uuid references public.people(id),
  decided_at      timestamptz,
  new_edition     int,
  constraint report_corrections_independent_ck check (decided_by is null or decided_by <> raised_by)
);
create index report_corrections_report_idx on public.report_corrections (report_id);
create index report_corrections_open_idx on public.report_corrections (reviewer_id) where state = 'open';

-- A hold counts as blocked time only after somebody other than the person held up confirmed it.
alter table public.task_blockers
  add column checked_state text not null default 'waiting' check (checked_state in ('waiting', 'confirmed', 'refused')),
  add column checked_by uuid references public.people(id),
  add column checked_at timestamptz,
  add column checked_note text,
  add column checked_from timestamptz,
  add column checked_to timestamptz;

-- ---------------------------------------------------------------------------------------------
-- Working time (K09, K18). Overlap counts once and breaks count never.
-- ---------------------------------------------------------------------------------------------
create or replace function app.working_ranges(p_calendar uuid, p_from timestamptz, p_to timestamptz)
returns tstzmultirange language sql stable security definer set search_path = '' as $$
  select case when p_from is null or p_to is null or p_to <= p_from then '{}'::tstzmultirange else coalesce((
    select range_agg(tstzrange((d.day + make_interval(mins => (s.value ->> 0)::int)) at time zone c.timezone, (d.day + make_interval(mins => (s.value ->> 1)::int)) at time zone c.timezone))
      from public.calendars c,
           generate_series((p_from at time zone c.timezone)::date::timestamp, (p_to at time zone c.timezone)::date::timestamp, interval '1 day') d(day),
           jsonb_array_elements(coalesce(c.week -> extract(isodow from d.day)::int::text, '[]'::jsonb)) s
     where c.id = coalesce(p_calendar, app.default_calendar_id()) and not (d.day::date = any (c.holidays))), '{}'::tstzmultirange) * tstzmultirange(tstzrange(p_from, p_to)) end
$$;
create or replace function app.range_minutes(p tstzmultirange)
returns numeric language sql immutable set search_path = '' as $$
  select coalesce(round(sum(extract(epoch from upper(r) - lower(r))) / 60, 2), 0) from unnest(p) r
$$;
create or replace function app.working_minutes(p_calendar uuid, p_from timestamptz, p_to timestamptz)
returns numeric language sql stable security definer set search_path = '' as $$ select app.range_minutes(app.working_ranges(p_calendar, p_from, p_to)) $$;
-- a public holiday of the company calendar is not a working day
create or replace function app.is_working_day(p_date date)
returns boolean language sql stable security definer set search_path = '' as $$
  select coalesce((select not (p_date = any (c.holidays)) and jsonb_array_length(coalesce(c.week -> extract(isodow from p_date)::int::text, '[]'::jsonb)) > 0 from public.calendars c where c.id = app.default_calendar_id()), false)
$$;
create or replace function app.working_days_on(p_date timestamptz, p_days int)
returns timestamptz language sql stable security definer set search_path = '' as $$ select app.add_working_minutes(null, p_date, p_days * 480) $$;

-- ---------------------------------------------------------------------------------------------
-- State at a moment in the past
-- ---------------------------------------------------------------------------------------------
create or replace function app.package_at(p_package uuid, p_at timestamptz)
returns public.work_packages language plpgsql stable security definer set search_path = '' as $$
declare w public.work_packages; h public.package_history;
begin
  select * into w from public.work_packages where id = p_package;
  select * into h from public.package_history where package_id = p_package and at <= p_at order by at desc, id desc limit 1;
  -- nothing was recorded yet at that moment: the package as it was first entered
  if not found then select * into h from public.package_history where package_id = p_package order by at, id limit 1; end if;
  if found then w.accepted_quantity := h.accepted_quantity; w.accepted_fraction := h.accepted_fraction; w.baseline_quantity := h.baseline_quantity; w.weight := h.weight; w.state := h.state; end if;
  return w;
end $$;

create or replace function app.project_progress_at(p_project uuid, p_at timestamptz)
returns jsonb language plpgsql stable security definer set search_path = '' as $$
declare v_weight numeric; v_missing int; v_count int; v_progress numeric; v_packages jsonb;
begin
  select coalesce(sum((x.w).weight), 0), count(*) filter (where app.package_fraction(x.w) is null), count(*), sum((x.w).weight * app.package_fraction(x.w)),
         coalesce(jsonb_agg(jsonb_build_object('package_id', (x.w).id, 'code', (x.w).code, 'name', (x.w).name, 'weight', (x.w).weight, 'unit', (x.w).unit, 'baseline_quantity', (x.w).baseline_quantity, 'accepted_quantity', (x.w).accepted_quantity,
           'fraction', app.package_fraction(x.w), 'points', round((x.w).weight * app.package_fraction(x.w), 2), 'state', (x.w).state, 'owner', app.person_name((x.w).owner_id)) order by (x.w).code), '[]'::jsonb)
    into v_weight, v_missing, v_count, v_progress, v_packages
    from (select app.package_at(p.id, p_at) w from public.work_packages p where p.project_id = p_project offset 0) x where (x.w).state <> 'cancelled';
  return jsonb_build_object('packages', v_packages) || case
    when v_count = 0 then jsonb_build_object('status', 'baseline_pending', 'reason', 'No work packages are defined.')
    when v_weight <> 100 then jsonb_build_object('status', 'basis_missing', 'reason', 'Package weights total ' || app.num_text(v_weight) || '%, not 100%.')
    when v_missing > 0 then jsonb_build_object('status', 'basis_missing', 'reason', v_missing || ' package(s) have no approved baseline quantity.')
    else jsonb_build_object('status', 'ok', 'accepted_pct', round(v_progress, 2)) end;
end $$;

create or replace function app.task_state_at(p_task uuid, p_at timestamptz)
returns text language sql stable security definer set search_path = '' as $$
  select e.to_state from public.events e where e.subject_type = 'task' and e.subject_id = p_task and e.to_state is not null and e.occurred_at <= p_at order by e.seq desc limit 1
$$;
-- The process a case belonged to. A transfer between groups moves it and leaves the history in both.
create or replace function app.task_process_at(p_task uuid, p_at timestamptz)
returns uuid language sql stable security definer set search_path = '' as $$
  select coalesce((select (e.details ->> 'to_process')::uuid from public.events e where e.subject_type = 'task' and e.subject_id = p_task and e.action = 'CASE.TRANSFER' and e.occurred_at <= p_at order by e.seq desc limit 1),
                  (select (e.details ->> 'from_process')::uuid from public.events e where e.subject_type = 'task' and e.subject_id = p_task and e.action = 'CASE.TRANSFER' and e.occurred_at > p_at order by e.seq limit 1),
                  (select process_id from public.tasks where id = p_task))
$$;

-- ---------------------------------------------------------------------------------------------
-- The queue of a process (R07, K04). Opening and closing are counted apart from the movements,
-- so a difference shows a real gap in the records.
-- ---------------------------------------------------------------------------------------------
create or replace function app.process_queue(p_process uuid, p_from timestamptz, p_cutoff timestamptz)
returns jsonb language sql stable security definer set search_path = '' as $$
  with t as (
    select t.id, t.ref, t.title, t.intake_at, t.owner_id, t.due_at, app.task_process_at(t.id, p_from) p0, app.task_process_at(t.id, p_cutoff) p1, app.task_process_at(t.id, t.intake_at) pi, app.task_state_at(t.id, p_from) s0, app.task_state_at(t.id, p_cutoff) s1
      from public.tasks t where t.kind = 'controlled' and t.intake_at <= p_cutoff
       and (t.process_id = p_process or exists (select 1 from public.events e where e.subject_type = 'task' and e.subject_id = t.id and e.action = 'CASE.TRANSFER' and (e.details ->> 'from_process')::uuid = p_process))
  ), m as (
    select t.id, t.ref, case when e.action = 'W20' then 'reopened' when e.action = 'W16' then 'closed' when e.action in ('W04', 'W17') then 'declined' when e.action = 'CASE.TRANSFER' then case when (e.details ->> 'to_process')::uuid = p_process then 'inbound' else 'outbound' end else 'cancelled' end what,
           e.details ->> 'transfer_id' transfer_id, case when e.action = 'CASE.TRANSFER' then (select name from public.processes where id = case when (e.details ->> 'to_process')::uuid = p_process then (e.details ->> 'from_process')::uuid else (e.details ->> 'to_process')::uuid end) end other
      from t join public.events e on e.subject_type = 'task' and e.subject_id = t.id and e.occurred_at > p_from and e.occurred_at <= p_cutoff
     where (e.action = 'CASE.TRANSFER' and p_process in ((e.details ->> 'to_process')::uuid, (e.details ->> 'from_process')::uuid))
        or ((e.action in ('W20', 'W16', 'W04', 'W17', 'W19') or (e.action = 'W18' and e.from_state = 'requested')) and app.task_process_at(t.id, e.occurred_at) = p_process)
    union all select t.id, t.ref, 'new', null, null from t where t.intake_at > p_from and t.pi = p_process
  ), c as (
    select (select count(*) from t where intake_at <= p_from and p0 = p_process and s0 not in ('closed', 'declined', 'cancelled')) opening, (select count(*) from t where p1 = p_process and s1 not in ('closed', 'declined', 'cancelled')) closing,
      count(*) filter (where what = 'new') n, count(*) filter (where what = 'reopened') r, count(*) filter (where what = 'inbound') i, count(*) filter (where what = 'closed') x, count(*) filter (where what = 'declined') d, count(*) filter (where what = 'cancelled') k, count(*) filter (where what = 'outbound') o from m
  )
  select jsonb_build_object('opening', opening, 'new', n, 'reopened', r, 'inbound', i, 'closed', x, 'declined', d, 'cancelled', k, 'outbound', o, 'closing', closing, 'calculated', opening + n + r + i - x - d - k - o, 'reconciled', opening + n + r + i - x - d - k - o = closing,
    'movements', (select coalesce(jsonb_agg(jsonb_build_object('task_id', id, 'ref', ref, 'what', what, 'transfer_id', transfer_id, 'other', other) order by what, ref), '[]'::jsonb) from m),
    'items', (select coalesce(jsonb_agg(jsonb_build_object('task_id', id, 'ref', ref, 'title', title, 'state', s1, 'owner', app.person_name(owner_id), 'since', intake_at, 'due_at', due_at, 'overdue', due_at < p_cutoff and s1 in ('assigned', 'ready', 'active', 'blocked', 'correction')) order by intake_at), '[]'::jsonb) from t where p1 = p_process and s1 not in ('closed', 'declined', 'cancelled'))) from c
$$;

create or replace function app.op_case_transfer(p_actor uuid, p jsonb)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare t public.tasks; v_to public.processes; v_from public.processes; v_id uuid := gen_random_uuid();
begin
  perform app.require_fields(p, 'task_id', 'process_id', 'reason'); t := app.task_lock(app.j_uuid(p, 'task_id'));
  if t.kind <> 'controlled' or t.process_id is null or t.state in ('draft', 'closed', 'declined', 'cancelled') then perform app.fail('invalid_transition', 'Only an open case of a company process can move to another process.'); end if;
  if exists (select 1 from public.renewal_cases where task_id = t.id) then perform app.fail('policy_hold', 'A renewal case stays with the renewals process.'); end if;
  if not app.person_leads_task(p_actor, t) then perform app.fail('forbidden', 'The owner of the process or management moves a case.'); end if;
  select * into v_to from public.processes where id = app.j_uuid(p, 'process_id') and is_active; select * into v_from from public.processes where id = t.process_id;
  if v_to.id is null or v_to.id = t.process_id then perform app.fail('invalid_input', 'Choose another active process.'); end if;
  update public.tasks set process_id = v_to.id, version = version + 1 where id = t.id;
  perform app.log_event(p_actor, 'CASE.TRANSFER', 'task', t.id, t.ref, null, null, null, null, p ->> 'reason', jsonb_build_object('from_process', v_from.id, 'to_process', v_to.id, 'transfer_id', v_id));
  perform app.notify(v_to.owner_id, 'action', 'A case was moved to your process', t.title, 'task', t.id, t.ref, 'transfer', 'case-transfer:' || v_id::text);
  return jsonb_build_object('task_id', t.id, 'transfer_id', v_id);
end $$;

-- ---------------------------------------------------------------------------------------------
-- The expected list (A03, VA10)
-- ---------------------------------------------------------------------------------------------
create or replace function app.request_open(p_request uuid)
returns boolean language sql stable security definer set search_path = '' as $$
  select exists (select 1 from public.buy_needs n where n.request_id = p_request and (n.state in ('review', 'returned') or (n.state = 'cleared' and (app.need_brief(n) ->> 'state') <> 'covered')))
$$;

create or replace function app.report_census(p_from timestamptz, p_cutoff timestamptz)
returns table (scope_type text, project_id uuid, process_id uuid, case_type text, case_id uuid, case_ref text, title text, linked uuid[], owner_id uuid, reviewer_id uuid, inclusion text)
language sql stable security definer set search_path = '' as $$
  -- approved potential, client and internal projects, paused ones too, and those that ended inside the interval
  select 'project', p.id, null::uuid, null::text, null::uuid, p.ref, p.name, array[p.id], p.pm_id, p.pm_id,
         case when p.stage in ('closed', 'unsuccessful', 'terminated') then 'closed' when p.intake_at > p_from then 'opened' else 'open' end
    from public.projects p where coalesce(p.intake_at, p.created_at) <= p_cutoff
     and (p.stage in ('pursuit', 'submitted', 'awarded', 'mobilizing', 'executing', 'testing', 'aftercare') or (p.stage in ('closed', 'unsuccessful', 'terminated') and p.closed_at > p_from))
  union all
  select 'process', null, r.id, null, null, r.code, r.name, '{}', r.owner_id, coalesce(r.owner_id, r.backup_id), 'open' from public.processes r where r.is_active and r.report_mode = 'whole'
  union all
  select 'case', null, null, 'renewal_case', c.id, c.ref, r.title, case when r.project_id is null then '{}' else array[r.project_id] end, c.processor_id, coalesce((select coalesce(owner_id, backup_id) from public.processes where id = r.process_id), r.escalation_id),
         case when c.closed_at <= p_cutoff then case when c.opened_at > p_from then 'opened_closed' else 'closed' end when c.opened_at > p_from then 'opened' else 'open' end
    from public.renewal_cases c join public.renewals r on r.id = c.renewal_id where c.opened_at <= p_cutoff and (c.closed_at is null or c.closed_at > p_from)
  union all
  select 'case', null, null, 'buy_request', q.id, q.ref, q.title, array(select distinct x from (select q.project_id x union select n.project_id from public.buy_needs n where n.request_id = q.id) z where x is not null), q.requester_id, q.requester_id,
         case when not v.open then case when s.at > p_from then 'opened_closed' else 'closed' end when s.at > p_from then 'opened' else 'open' end
    from public.buy_requests q, lateral (select min(e.occurred_at) at from public.events e join public.buy_needs n on n.id = e.subject_id where e.subject_type = 'buy_need' and e.action = 'F01' and e.to_state = 'sent' and n.request_id = q.id) s, lateral (select app.request_open(q.id) open) v
   where q.state = 'sent' and s.at <= p_cutoff and (v.open or s.at > p_from
      or coalesce((select x.inclusion not in ('closed', 'opened_closed') from public.reports x where x.case_type = 'buy_request' and x.case_id = q.id and x.business_date < app.business_date(p_cutoff) order by x.business_date desc limit 1), false))
  union all
  select 'case', null, null, 'task', t.id, t.ref, t.title, '{}', t.owner_id, coalesce((select coalesce(owner_id, backup_id) from public.processes where id = t.process_id), t.assigner_id, t.creator_id),
         case when z.done then case when t.intake_at > p_from then 'opened_closed' else 'closed' end when t.intake_at > p_from then 'opened' when exists (select 1 from public.events e where e.subject_type = 'task' and e.subject_id = t.id and e.action = 'W20' and e.occurred_at > p_from and e.occurred_at <= p_cutoff) then 'reopened' else 'open' end
    from public.tasks t, lateral (select coalesce(app.task_state_at(t.id, p_cutoff), t.state) in ('closed', 'declined', 'cancelled') done, exists (select 1 from public.events e where e.subject_type = 'task' and e.subject_id = t.id and e.to_state in ('closed', 'declined', 'cancelled') and e.occurred_at > p_from and e.occurred_at <= p_cutoff) now_done) z
   where t.kind = 'controlled' and t.project_id is null and t.intake_at <= p_cutoff and (not z.done or z.now_done)
     and (t.process_id is null or exists (select 1 from public.processes r where r.id = t.process_id and r.report_mode = 'cases')) and not exists (select 1 from public.renewal_cases c where c.task_id = t.id)
$$;

create or replace function app.op_process_report_mode(p_actor uuid, p jsonb)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare v public.processes;
begin
  if not app.person_has_role(p_actor, 'MGT') then perform app.fail('forbidden', 'Only management decides how a process is reported.'); end if;
  perform app.require_fields(p, 'process_id', 'report_mode');
  if p ->> 'report_mode' not in ('whole', 'cases') then perform app.fail('invalid_input', 'Choose one report for the process or one for each case.'); end if;
  update public.processes set report_mode = p ->> 'report_mode' where id = app.j_uuid(p, 'process_id') returning * into v;
  if not found then perform app.fail('not_found', 'This item is unavailable.'); end if;
  perform app.log_event(p_actor, 'PROCESS.REPORT', 'process', v.id, v.code, null, null, v.report_mode, null, app.j_text(p, 'reason'));
  return jsonb_build_object('process_id', v.id);
end $$;

-- ---------------------------------------------------------------------------------------------
-- Report content. One unreadable source is named and does not stop the rest.
-- ---------------------------------------------------------------------------------------------
create or replace function app.log_input_status(p_project uuid, p_process uuid, p_date date, p_cutoff timestamptz, out status text, out missing jsonb, out logs jsonb)
language plpgsql stable security definer set search_path = '' as $$
declare v_stage text; v_paused boolean; v_count int; v_pending int; v_none int;
begin
  select coalesce(jsonb_agg(jsonb_build_object('log_id', l.id, 'ref', l.ref, 'type', l.log_type, 'author', app.person_name(l.author_id), 'state', l.state, 'received_at', l.received_at, 'captured_at', l.captured_at, 'no_activity', l.no_activity, 'work_done', l.work_done,
           'crew_total', l.crew_total, 'issues', l.issues, 'tomorrow', l.tomorrow, 'quantities', l.quantities) order by l.received_at), '[]'::jsonb), count(*), count(*) filter (where l.state = 'submitted'), count(*) filter (where l.no_activity)
    into logs, v_count, v_pending, v_none from public.daily_logs l
   where l.report_date = p_date and l.received_at <= p_cutoff and l.state <> 'returned' and l.project_id is not distinct from p_project and l.process_id is not distinct from p_process;
  missing := '[]'::jsonb;
  if p_project is not null then select stage, is_paused into v_stage, v_paused from public.projects where id = p_project; end if;
  if v_count = 0 then
    -- a job in execution or testing owes a daily update on a working day. Elsewhere the records speak for the day.
    if v_stage not in ('executing', 'testing') or v_stage is null then status := 'complete';
    elsif v_paused or not app.is_working_day(p_date) then status := 'not_required';
    else status := 'update_missing'; missing := jsonb_build_array('Site update'); end if;
  elsif v_none = v_count then status := 'no_activity_confirmed';
  elsif v_pending > 0 then status := 'pending_review';
  else status := 'complete'; end if;
end $$;

create or replace function app.safe_section(p_fn text, p_scope uuid, p_from timestamptz, p_cutoff timestamptz)
returns jsonb language plpgsql stable security definer set search_path = '' as $$
declare v jsonb;
begin
  execute format('select app.%I($1, $2, $3)', p_fn) into v using p_scope, p_from, p_cutoff; return v;
exception when others then return jsonb_build_object('unavailable', true);
end $$;

create or replace function app.build_project_report(p_project uuid, p_date date, p_cutoff timestamptz)
returns jsonb language plpgsql stable security definer set search_path = '' as $$
declare v jsonb := app.build_project_report_core(p_project, p_date, p_cutoff); v_from timestamptz := p_cutoff - interval '1 day'; v_pr jsonb := app.project_progress_at(p_project, p_cutoff); v_plan numeric := (v -> 'progress' ->> 'planned_pct')::numeric; p public.projects;
begin
  select * into p from public.projects where id = p_project;
  return v || jsonb_build_object(
    'progress', (v -> 'progress') - array['accepted_pct', 'reason'] || v_pr || jsonb_build_object('variance_points', case when v_plan is not null and v_pr ->> 'status' = 'ok' then (v_pr ->> 'accepted_pct')::numeric - v_plan end),
    -- one report keeps both phases when a proposal turns into a job during the day
    'phases', (select coalesce(jsonb_agg(jsonb_build_object('from', e.from_state, 'to', e.to_state, 'at', e.occurred_at, 'by', app.person_name(e.actor_id)) order by e.seq), '[]'::jsonb) from public.events e where e.subject_type = 'project' and e.subject_id = p_project and e.to_state is distinct from e.from_state
                 and e.from_state in (select unnest(array['draft', 'intake', 'pursuit', 'submitted', 'awarded', 'mobilizing', 'executing', 'testing', 'aftercare'])) and e.occurred_at > v_from and e.occurred_at <= p_cutoff),
    'pause', case when p.is_paused then jsonb_build_object('reason', p.pause_reason, 'review_on', p.pause_review_date) end,
    'purchases', (select coalesce(jsonb_agg(jsonb_build_object('type', 'buy_request', 'id', q.id, 'ref', q.ref, 'title', q.title) order by q.ref), '[]'::jsonb) from public.buy_requests q where q.state = 'sent' and (q.project_id = p_project or exists (select 1 from public.buy_needs n where n.request_id = q.id and n.project_id = p_project)) and app.request_open(q.id)),
    'stock', app.safe_section('stock_report', p_project, v_from, p_cutoff), 'buying', app.safe_section('buying_report', p_project, v_from, p_cutoff), 'contracts', app.safe_section('contracts_report', p_project, v_from, p_cutoff));
end $$;

alter function app.build_process_report(uuid, date, timestamptz) rename to build_process_report_buying;
create or replace function app.build_process_report(p_process uuid, p_date date, p_cutoff timestamptz)
returns jsonb language sql stable security definer set search_path = '' as $$
  select app.build_process_report_buying(p_process, p_date, p_cutoff) || jsonb_build_object('backlog', app.process_queue(p_process, p_cutoff - interval '1 day', p_cutoff))
$$;

-- R02: what happened, which dates run, who holds the next step and what closes the case. No prices.
create or replace function app.build_case_report(p_type text, p_id uuid, p_from timestamptz, p_cutoff timestamptz)
returns jsonb language plpgsql stable security definer set search_path = '' as $$
declare v jsonb; c public.renewal_cases; r public.renewals; q public.buy_requests; t public.tasks; b public.task_blockers; v_ids uuid[]; v_missing jsonb := '[]'::jsonb; v_owner uuid; v_next jsonb; v_done boolean; v_when timestamptz; v_need record;
begin
  if p_type = 'renewal_case' then
    select * into c from public.renewal_cases where id = p_id; select * into r from public.renewals where id = c.renewal_id; select * into t from public.tasks where id = c.task_id;
    v_ids := array[c.id, r.id, c.task_id]; v_owner := c.processor_id; v_done := c.closed_at <= p_cutoff; v_when := c.next_check_at;
    v_next := jsonb_build_object('text', case when v_done then 'Closed' when t.state = 'review' then 'Verify the renewed document' when exists (select 1 from public.renewal_filings f where f.case_id = c.id) then 'Follow up with ' || r.issuing_office else 'Prepare and file the application' end, 'holder', app.person_name(case when t.state = 'review' then c.verifier_id else c.processor_id end), 'due_at', c.next_check_at);
    v := jsonb_build_object('state', c.state, 'opened_at', c.opened_at, 'dates', jsonb_build_array(jsonb_build_object('label', 'Verified expiry', 'on', (select expiry_date from public.renewal_revisions where id = r.source_revision_id)), jsonb_build_object('label', 'Renewal deadline', 'on', c.deadline),
        jsonb_build_object('label', 'Next office visit', 'at', (select min(scheduled_at) from public.renewal_visits where case_id = c.id and state = 'planned')), jsonb_build_object('label', 'Next follow-up', 'at', c.next_check_at)),
      'waiting_for', case when exists (select 1 from public.renewal_filings f where f.case_id = c.id) and not v_done then r.issuing_office end,
      'closure', jsonb_build_array(jsonb_build_object('label', 'Renewed document verified', 'done', exists (select 1 from public.renewal_revisions x where x.case_id = c.id and x.state = 'verified')), jsonb_build_object('label', 'Location of the original recorded', 'done', c.custody_checked_at is not null)));
  elsif p_type = 'buy_request' then
    select * into q from public.buy_requests where id = p_id;
    v_ids := array(select q.id union select n.id from public.buy_needs n where n.request_id = q.id union select l.order_id from public.buy_allocations a join public.buy_needs n on n.id = a.need_id join public.buy_order_lines l on l.id = a.line_id where n.request_id = q.id
      union select l.round_id from public.buy_round_lines l join public.buy_needs n on n.id = l.need_id where n.request_id = q.id);
    v_owner := q.requester_id; v_done := not app.request_open(q.id);
    select n.id, n.ref, n.description, n.needed_on, app.need_brief(n) ->> 'state' st into v_need from public.buy_needs n where n.request_id = q.id and n.state <> 'cancelled' and (app.need_brief(n) ->> 'state') <> 'covered' order by n.needed_on limit 1;
    v_when := v_need.needed_on::timestamptz;
    v_next := jsonb_build_object('text', case when v_done then 'Everything requested is here or cancelled' else case v_need.st when 'review' then 'Technical decision on ' when 'returned' then 'Correct ' when 'to_buy' then 'Ask suppliers for ' when 'sourcing' then 'Collect and compare offers for ' when 'ordered' then 'Wait for delivery of ' else 'Decide how to replace late ' end || v_need.description end,
      'holder', case when v_need.st = 'review' then (select app.people_names(array_agg(x)) from public.approval_requests a join public.approval_gates g on g.request_id = a.id and g.state = 'pending', app.gate_candidates(g.id) x where a.subject_id = v_need.id and a.state = 'open')
                     when v_need.st = 'ordered' then (select string_agg(distinct app.person_name(o.buyer_id), ', ') from public.buy_allocations a join public.buy_order_lines l on l.id = a.line_id join public.buy_orders o on o.id = l.order_id where a.need_id = v_need.id) else app.person_name(q.requester_id) end, 'due_at', v_need.needed_on);
    v := jsonb_build_object('state', case when v_done then 'closed' else 'open' end, 'dates', jsonb_build_array(jsonb_build_object('label', 'First item needed on', 'on', v_need.needed_on)),
      'lines', (select coalesce(jsonb_agg(jsonb_build_object('ref', n.ref, 'item', n.description, 'quantity', n.quantity, 'unit', n.unit, 'needed_on', n.needed_on, 'state', app.need_brief(n) ->> 'state', 'project', app.buy_project_name(n.project_id)) order by n.ref), '[]'::jsonb) from public.buy_needs n where n.request_id = q.id),
      'closure', jsonb_build_array(jsonb_build_object('label', 'Every line accepted, taken from stock or cancelled', 'done', v_done)));
  else
    select * into t from public.tasks where id = p_id; select * into b from public.task_blockers where task_id = t.id and state = 'open' order by next_check_at limit 1;
    v_ids := array[t.id]; v_owner := t.owner_id; v_done := t.state in ('closed', 'declined', 'cancelled'); v_when := coalesce(b.next_check_at, t.due_at);
    v_next := jsonb_build_object('text', case t.state when 'requested' then 'Accept or decline the request' when 'assigned' then 'Acknowledge the work' when 'review' then 'Review the result' when 'blocked' then 'Remove the hold: ' || coalesce(b.impact, '') when 'approved' then 'Finish the closing conditions' when 'draft' then 'Answer the question on the request' else case when v_done then 'Closed' else 'Deliver the result' end end,
      'holder', case when t.state = 'requested' then (select app.people_names(array_agg(x)) from app.task_intake_holders(t) x) when t.state = 'review' then app.person_name(t.reviewer_id) when b.id is not null then app.person_name(b.follow_up_owner_id) else app.person_name(coalesce(t.owner_id, t.creator_id)) end, 'due_at', v_when);
    v := jsonb_build_object('state', t.state, 'opened_at', t.intake_at, 'dates', jsonb_build_array(jsonb_build_object('label', 'Due', 'at', t.due_at), jsonb_build_object('label', 'Next follow-up', 'at', b.next_check_at)), 'waiting_for', b.external_party,
      'closure', jsonb_build_array(jsonb_build_object('label', coalesce(t.intended_result, 'Result accepted'), 'done', t.state = 'closed')));
  end if;
  if not coalesce(v_done, false) and v_owner is null and not (p_type = 'task' and t.state in ('requested', 'draft')) then v_missing := v_missing || '["Named owner"]'::jsonb; end if;
  if not coalesce(v_done, false) and v_when is null and not (p_type = 'task' and t.state in ('requested', 'draft')) then v_missing := v_missing || '["Next follow-up date"]'::jsonb; end if;
  return v || jsonb_build_object('scope', jsonb_build_object('case_type', p_type, 'case_id', p_id, 'owner', app.person_name(v_owner), 'name', coalesce(r.title, q.title, t.title), 'ref', coalesce(c.ref, q.ref, t.ref)), 'closed', coalesce(v_done, false), 'next', v_next, 'late', not coalesce(v_done, false) and v_when < p_cutoff, 'missing', v_missing, 'logs', '[]'::jsonb, 'input_status', case when jsonb_array_length(v_missing) > 0 then 'update_missing' else 'complete' end,
    'activity', (select coalesce(jsonb_agg(jsonb_build_object('action', e.action, 'type', e.subject_type, 'ref', e.subject_ref, 'by', app.person_name(e.actor_id), 'at', e.occurred_at) order by e.seq), '[]'::jsonb) from public.events e where e.subject_id = any (v_ids) and e.occurred_at > p_from and e.occurred_at <= p_cutoff));
end $$;

-- ---------------------------------------------------------------------------------------------
-- Access
-- ---------------------------------------------------------------------------------------------
create or replace function app.person_can_read_case(p_person uuid, p_type text, p_id uuid)
returns boolean language sql stable security definer set search_path = '' as $$
  select case p_type when 'renewal_case' then app.person_can_read_renewal(p_person, (select renewal_id from public.renewal_cases where id = p_id)) when 'buy_request' then app.can_read_buy('buy_request', p_id, p_person) when 'task' then app.person_can_read_task(p_person, p_id) else false end
$$;
create or replace function app.person_can_read_report(p_person uuid, p_report uuid)
returns boolean language sql stable security definer set search_path = '' as $$
  select p_person is not null and exists (select 1 from public.reports r where r.id = p_report and case r.scope_type when 'project' then app.person_can_read_project(p_person, r.project_id) when 'process' then app.person_can_read_process(p_person, r.process_id) else app.person_can_read_case(p_person, r.case_type, r.case_id) end)
$$;
create or replace function app.can_read_report(p_report uuid)
returns boolean language sql stable security definer set search_path = '' as $$ select app.person_can_read_report(app.current_person_id(), p_report) $$;
create or replace function app.person_reviews_report(p_person uuid, r public.reports)
returns boolean language sql stable security definer set search_path = '' as $$
  select app.person_reviews_scope(p_person, r.project_id, r.process_id) or (r.scope_type = 'case' and p_person is not distinct from r.reviewer_id)
$$;

-- ---------------------------------------------------------------------------------------------
-- Production. Each subject is built apart: a failure leaves a named gap and never stops the others.
-- ---------------------------------------------------------------------------------------------
create or replace function app.publish_report(p_report uuid)
returns boolean language plpgsql security definer set search_path = '' as $$
declare r public.reports; n public.report_runs; v jsonb; v_status text; v_missing jsonb := '[]'::jsonb; i record;
begin
  select * into r from public.reports where id = p_report for update; if r.produced then return true; end if;   -- a retry returns the first edition
  select * into n from public.report_runs where id = r.run_id;
  begin
    if r.scope_type = 'case' then v := app.build_case_report(r.case_type, r.case_id, n.interval_from, n.cutoff_at); v_status := v ->> 'input_status'; v_missing := v -> 'missing';
    else
      v := case when r.scope_type = 'project' then app.build_project_report(r.project_id, r.business_date, n.cutoff_at) else app.build_process_report(r.process_id, r.business_date, n.cutoff_at) end;
      select * into i from app.log_input_status(r.project_id, r.process_id, r.business_date, n.cutoff_at); v_status := i.status; v_missing := i.missing;
    end if;
    if 'true' in (v -> 'stock' ->> 'unavailable', v -> 'buying' ->> 'unavailable', v -> 'contracts' ->> 'unavailable') and v_status <> 'update_missing' then v_status := 'unavailable'; end if;
    if now() > n.cutoff_at + interval '2 hours' then v := v || jsonb_build_object('produced_late', true); end if;
    insert into public.report_editions (report_id, edition, kind, cutoff_at, source_seq_to, input_status, missing_inputs, content) values (r.id, 1, 'original', n.cutoff_at, n.source_seq_to, v_status, v_missing, v || jsonb_build_object('input_status', v_status));
    update public.reports set produced = true, current_edition = 1, input_status = v_status, expected_inputs = case when r.scope_type = 'project' and v_status <> 'not_required' and v -> 'scope' ->> 'stage' in ('executing', 'testing') then '["Site update"]'::jsonb else '[]'::jsonb end, published_at = clock_timestamp(), failure = null where id = r.id;
    if v_status = 'update_missing' then
      perform app.notify(case when r.scope_type = 'case' then coalesce(r.owner_id, r.reviewer_id) else r.reviewer_id end, 'alert', case when r.scope_type = 'case' then 'A case has no owner or follow-up date' else 'A daily site update is missing' end, v -> 'scope' ->> 'ref', 'report', r.id, r.case_ref, 'missing', 'report-missing:' || r.id::text);
    elsif r.scope_type <> 'case' then   -- cases wait in the list of reports, without one message each
      perform app.notify(r.reviewer_id, 'info', 'A daily report is ready for review', coalesce(v -> 'scope' ->> 'ref', v -> 'scope' ->> 'name'), 'report', r.id, null, 'review', 'report-ready:' || r.id::text);
    end if;
    return true;
  exception when others then
    update public.reports set failure = left(sqlerrm, 300) where id = r.id; return false;
  end;
end $$;

create or replace function app.close_run(p_run uuid)
returns void language sql security definer set search_path = '' as $$
  update public.report_runs n set finished_at = now(), expected_count = x.e, produced_count = x.p, state = case when x.e = x.p then 'complete' else 'incomplete' end from (select count(*) e, count(*) filter (where produced) p from public.reports where run_id = p_run) x where n.id = p_run
$$;

create or replace function app.generate_daily_reports(p_date date)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare v_run public.report_runs; v_cutoff timestamptz := app.report_cutoff(p_date); v_from timestamptz; r record;
begin
  if exists (select 1 from public.report_runs where business_date = p_date) then return jsonb_build_object('business_date', p_date, 'skipped', true); end if;
  -- after the previous cutoff, up to and including this one. A gap of several days starts one day back.
  v_from := coalesce((select cutoff_at from public.report_runs where business_date = p_date - 1), v_cutoff - interval '1 day');
  insert into public.report_runs (business_date, cutoff_at, interval_from, publish_by, calendar_id, source_seq_to, rule_version)
  values (p_date, v_cutoff, v_from, v_cutoff + make_interval(mins => app.policy_int('reports.publish_minutes', 10)), app.default_calendar_id(), (select coalesce(max(seq), 0) from public.events where occurred_at <= v_cutoff), app.policy_text('platform.policy_version', '1')) returning * into v_run;
  insert into public.reports (run_id, scope_type, project_id, process_id, case_type, case_id, case_ref, title, linked_projects, owner_id, reviewer_id, inclusion, business_date)
  select v_run.id, c.scope_type, c.project_id, c.process_id, c.case_type, c.case_id, c.case_ref, c.title, c.linked, c.owner_id, c.reviewer_id, c.inclusion, p_date from app.report_census(v_from, v_cutoff) c;
  for r in select id from public.reports where run_id = v_run.id order by scope_type desc, case_ref loop perform app.publish_report(r.id); end loop;
  perform app.close_run(v_run.id); select * into v_run from public.report_runs where id = v_run.id;
  return jsonb_build_object('business_date', p_date, 'expected', v_run.expected_count, 'produced', v_run.produced_count);
end $$;

-- ---------------------------------------------------------------------------------------------
-- R03: the independent check. It reads the calendar and the lifecycle records itself.
-- ---------------------------------------------------------------------------------------------
create or replace function app.check_daily_run(p_date date)
returns text language plpgsql security definer set search_path = '' as $$
declare n public.report_runs; v_cutoff timestamptz := app.report_cutoff(p_date); v_state text; v_missing jsonb; e int; pub int; ok int; tm int; v_key text := 'report-run:' || p_date::text; v_who uuid; v_text text;
begin
  select * into n from public.report_runs where business_date = p_date;
  if n.id is null then
    select count(*), coalesce(jsonb_agg(jsonb_build_object('ref', case_ref, 'scope', scope_type)), '[]'::jsonb) into e, v_missing from app.report_census(v_cutoff - interval '1 day', v_cutoff);
    v_state := 'absent'; pub := 0; ok := 0; tm := 0; v_text := 'No daily report run exists for ' || to_char(p_date, 'DD Mon YYYY') || '. ' || e || ' reports are missing.';
  else
    -- the frozen list, and any live subject that the frozen list forgot
    select count(*) + (select count(*) from app.report_census(n.interval_from, n.cutoff_at) c where p_date = app.business_date() and not exists (select 1 from public.reports r where r.run_id = n.id and (r.project_id = c.project_id or r.process_id = c.process_id or (r.case_type = c.case_type and r.case_id = c.case_id)))),
      count(*) filter (where r.produced), count(*) filter (where r.produced and r.input_status in ('complete', 'no_activity_confirmed', 'not_required')), count(*) filter (where r.published_at <= n.publish_by), coalesce(jsonb_agg(jsonb_build_object('report_id', r.id, 'ref', r.case_ref, 'scope', r.scope_type)) filter (where not r.produced), '[]'::jsonb)
      into e, pub, ok, tm, v_missing from public.reports r where r.run_id = n.id;
    v_state := case when pub < e then 'gaps' else 'ok' end; v_text := (e - pub) || ' of ' || e || ' daily reports for ' || to_char(p_date, 'DD Mon YYYY') || ' could not be produced.';
  end if;
  insert into public.report_checks (business_date, first_state, state, expected, published, on_time, complete, missing) values (p_date, v_state, v_state, e, pub, tm, ok, v_missing)
  on conflict (business_date) do update set state = excluded.state, expected = excluded.expected, published = excluded.published, on_time = excluded.on_time, complete = excluded.complete, missing = excluded.missing, checked_at = now();
  if v_state = 'ok' then perform app.resolve_exception_case(v_key, app.bot_id(), 'Every expected report is published.');
  else
    perform app.raise_exception_case('report_gap', 'report_run', n.id, p_date::text, null, v_text, 'The platform operator restores the reports. The rest of the reports stay available.', v_key);
    for v_who in select app.people_with_role('IT') loop perform app.notify(v_who, 'alert', 'Daily reports are missing', p_date::text, 'report_run', coalesce(n.id, app.bot_id()), p_date::text, 'restore', v_key || ':it:' || v_state || ':' || v_who::text); end loop;
  end if;
  return v_state;
end $$;

-- An operator restores a failed report without seeing its content.
create or replace function app.op_report_retry(p_actor uuid, p jsonb)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare r public.reports; v_date date := app.j_date(p, 'business_date'); v_ok boolean; v jsonb;
begin
  if not (app.person_has_role(p_actor, 'IT') or app.person_has_role(p_actor, 'MGT')) then perform app.fail('forbidden', 'The platform operator restores a failed report.'); end if;
  if v_date is not null then
    if v_date > app.business_date() or now() < app.report_cutoff(v_date) or v_date < app.business_date() - 31 then perform app.fail('invalid_input', 'Choose a day whose cutoff has passed, at most a month back.'); end if;
    v := app.generate_daily_reports(v_date); if v ? 'skipped' then perform app.fail('duplicate', 'This day already has a run.'); end if;
    perform app.check_daily_run(v_date); perform app.log_event(p_actor, 'REPORT.RUN', 'report_run', (select id from public.report_runs where business_date = v_date), v_date::text); return v;
  end if;
  perform app.require_fields(p, 'report_id'); select * into r from public.reports where id = app.j_uuid(p, 'report_id');
  if not found or r.produced then perform app.fail('not_found', 'This report does not need to be restored.'); end if;
  v_ok := app.publish_report(r.id); perform app.close_run(r.run_id); perform app.check_daily_run(r.business_date);
  perform app.log_event(p_actor, 'REPORT.RETRY', 'report', r.id, r.business_date::text, r.project_id, null, case when v_ok then 'published' else 'failed' end);
  return jsonb_build_object('report_id', r.id, 'published', v_ok, 'warning', case when not v_ok then 'The report failed again. The reason is shown in the list.' end);
end $$;

-- ---------------------------------------------------------------------------------------------
-- Amendments (R10). Original, latest corrected and the difference between them stay readable.
-- ---------------------------------------------------------------------------------------------
create or replace function app.amend_report(p_report uuid, p_reason text, p_correction jsonb default null)
returns int language plpgsql security definer set search_path = '' as $$
declare r public.reports; e public.report_editions; i record; v jsonb; v_changed jsonb := '[]'::jsonb; v_no int; v_status text; v_missing jsonb;
begin
  select * into r from public.reports where id = p_report for update; if not found or not r.produced then return null; end if;
  select * into e from public.report_editions where report_id = r.id and edition = r.current_edition;
  v := e.content; v_status := e.input_status; v_missing := e.missing_inputs;
  if r.scope_type <> 'case' then
    select * into i from app.log_input_status(r.project_id, r.process_id, r.business_date, now());
    -- a source that could not be read stays named, whatever arrives afterwards
    v_status := case when e.input_status = 'unavailable' and i.status <> 'update_missing' then 'unavailable' else i.status end; v_missing := i.missing; v := v || jsonb_build_object('logs', i.logs, 'input_status', v_status);
    if e.content -> 'logs' is distinct from i.logs then v_changed := v_changed || jsonb_build_array(jsonb_build_object('field', 'Daily logs', 'was', jsonb_array_length(e.content -> 'logs') || ' received', 'now', jsonb_array_length(i.logs) || ' received')); end if;
    if e.input_status is distinct from v_status then v_changed := v_changed || jsonb_build_array(jsonb_build_object('field', 'Input', 'was', e.input_status, 'now', v_status)); end if;
  end if;
  if p_correction is not null then
    v := v || jsonb_build_object('corrections', coalesce(v -> 'corrections', '[]'::jsonb) || jsonb_build_array(p_correction));
    v_changed := v_changed || jsonb_build_array(jsonb_build_object('field', p_correction ->> 'fact', 'was', p_correction ->> 'was', 'now', p_correction ->> 'now', 'effective_on', p_correction ->> 'effective_on'));
  end if;
  if jsonb_array_length(v_changed) = 0 then return r.current_edition; end if;
  v_no := r.current_edition + 1;
  insert into public.report_editions (report_id, edition, kind, cutoff_at, source_seq_from, source_seq_to, input_status, missing_inputs, content, amends_edition, amendment_reason, changed_fields)
  values (r.id, v_no, 'amendment', e.cutoff_at, e.source_seq_to, (select coalesce(max(seq), 0) from public.events), v_status, v_missing, v, e.edition, p_reason, v_changed);
  update public.reports set current_edition = v_no, input_status = v_status, reviewed_by = null, reviewed_at = null where id = r.id;
  if v_status <> 'update_missing' then perform app.close_inbox('report', r.id, 'missing'); end if;
  perform app.notify(r.reviewer_id, 'info', 'A daily report was amended', p_reason, 'report', r.id, null, 'amended', 'report-amended:' || r.id::text || ':' || v_no::text);
  perform app.papers_outdated(r, v_no, p_reason);
  return v_no;
end $$;
drop function app.amend_report(uuid, text);

-- Accepting, returning or adding a log after publication changes what the day shows, so it adds an edition.
alter function app.op_log_review(uuid, jsonb) rename to op_log_review_core;
create or replace function app.op_log_review(p_actor uuid, p jsonb)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare v jsonb := app.op_log_review_core(p_actor, p); l public.daily_logs; r uuid;
begin
  select * into l from public.daily_logs where id = app.j_uuid(p, 'log_id');
  select id into r from public.reports where business_date = l.report_date and project_id is not distinct from l.project_id and process_id is not distinct from l.process_id and case_id is null and produced;
  if r is not null then perform app.amend_report(r, 'Daily log ' || l.ref || case l.state when 'accepted' then ' was accepted' else ' was returned' end || ' after publication'); end if;
  return v;
end $$;

create or replace function app.op_report_dispute(p_actor uuid, p jsonb)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare r public.reports; k public.report_corrections; v_reviewer uuid; v_who uuid;
begin
  perform app.require_fields(p, 'report_id', 'edition', 'fact', 'published_value', 'corrected_value', 'reason');
  select * into r from public.reports where id = app.j_uuid(p, 'report_id') for update;
  if not found or not r.produced or not app.person_can_read_report(p_actor, r.id) then perform app.fail('not_found', 'This item is unavailable.'); end if;
  if (p ->> 'edition')::int <> r.current_edition then perform app.fail('stale_version', 'A newer edition exists. Check it first.'); end if;
  if app.j_uuid(p, 'document_id') is not null and not app.person_can_read_document(p_actor, app.j_uuid(p, 'document_id')) then perform app.fail('not_found', 'This document is unavailable.'); end if;
  if coalesce(app.j_date(p, 'effective_on'), r.business_date) > app.business_date() then perform app.fail('invalid_input', 'The day of the fact cannot be in the future.'); end if;
  -- the reviewer of the report, unless they raised it. Then a manager who did not.
  v_reviewer := case when r.reviewer_id <> p_actor and app.person_is_active(r.reviewer_id) then r.reviewer_id else (select x from app.people_with_role('MGT') x where x <> p_actor order by x limit 1) end;
  insert into public.report_corrections (ref, report_id, edition, fact, published_value, corrected_value, effective_on, reason, document_id, raised_by, reviewer_id, due_at)
  values (app.next_ref('report_correction', 'LC-RC', 6), r.id, r.current_edition, btrim(p ->> 'fact'), btrim(p ->> 'published_value'), btrim(p ->> 'corrected_value'), coalesce(app.j_date(p, 'effective_on'), r.business_date), btrim(p ->> 'reason'), app.j_uuid(p, 'document_id'), p_actor, v_reviewer, app.working_days_on(now(), app.policy_int('reports.check_response_days', 3))) returning * into k;
  if v_reviewer is null then perform app.raise_exception_case('report_dispute', 'report_correction', k.id, k.ref, r.project_id, 'A disputed report has no independent reviewer.', 'Name a reviewer for ' || k.ref || '.', 'report-dispute:' || k.id::text);
  else perform app.notify(v_reviewer, 'action', 'A fact in a daily report is disputed', k.ref, 'report_correction', k.id, k.ref, 'decide', 'report-dispute:' || k.id::text, k.due_at); end if;
  perform app.log_event(p_actor, 'R10.OPEN', 'report_correction', k.id, k.ref, r.project_id, null, 'open', r.current_edition, k.reason);
  return jsonb_build_object('correction_id', k.id, 'ref', k.ref);
end $$;

create or replace function app.op_report_dispute_assign(p_actor uuid, p jsonb)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare k public.report_corrections; r public.reports; v uuid := app.j_uuid(p, 'reviewer_id');
begin
  perform app.require_fields(p, 'correction_id', 'reviewer_id'); select * into k from public.report_corrections where id = app.j_uuid(p, 'correction_id') for update;
  if not found or k.state <> 'open' then perform app.fail('not_found', 'This item is unavailable.'); end if;
  if not app.person_has_role(p_actor, 'MGT') then perform app.fail('forbidden', 'Management names another reviewer.'); end if;
  if v = k.raised_by or not app.person_is_active(v) or not app.person_can_read_report(v, k.report_id) then perform app.fail('authority_conflict', 'Choose an active person who can open the report and did not raise the dispute.'); end if;
  update public.report_corrections set reviewer_id = v where id = k.id; perform app.close_inbox('report_correction', k.id); perform app.resolve_exception_case('report-dispute:' || k.id::text, p_actor, 'A reviewer was named.');
  perform app.notify(v, 'action', 'A fact in a daily report is disputed', k.ref, 'report_correction', k.id, k.ref, 'decide', 'report-dispute:' || k.id::text || ':' || v::text, k.due_at);
  perform app.log_event(p_actor, 'R10.ASSIGN', 'report_correction', k.id, k.ref, (select project_id from public.reports where id = k.report_id), null, null, null, app.j_text(p, 'reason'), jsonb_build_object('reviewer_id', v));
  return jsonb_build_object('correction_id', k.id);
end $$;

create or replace function app.op_report_dispute_decide(p_actor uuid, p jsonb)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare k public.report_corrections; r public.reports; v_ok boolean; v_no int;
begin
  perform app.require_fields(p, 'correction_id', 'outcome', 'note'); select * into k from public.report_corrections where id = app.j_uuid(p, 'correction_id') for update;
  if not found or not app.person_can_read_report(p_actor, k.report_id) then perform app.fail('not_found', 'This item is unavailable.'); end if;
  if k.state <> 'open' then perform app.fail('invalid_transition', 'This dispute was already decided.'); end if;
  if p_actor is distinct from k.reviewer_id or p_actor = k.raised_by then perform app.fail('forbidden', 'Only the named reviewer decides, and never on their own dispute.'); end if;
  if p ->> 'outcome' not in ('accept', 'decline') then perform app.fail('invalid_input', 'Choose accept or decline.'); end if;
  v_ok := p ->> 'outcome' = 'accept';
  -- the source record is corrected in its own workflow first. The edition only points at it.
  if v_ok and app.j_text(p, 'source_ref') is null then perform app.fail('missing_fields', 'Name the record where the correction was verified.'); end if;
  select * into r from public.reports where id = k.report_id;
  if v_ok then v_no := app.amend_report(r.id, k.ref || ': ' || k.reason, jsonb_build_object('ref', k.ref, 'fact', k.fact, 'was', k.published_value, 'now', k.corrected_value, 'effective_on', k.effective_on, 'source', app.j_text(p, 'source_ref'), 'decided_by', app.person_name(p_actor))); end if;
  update public.report_corrections set state = case when v_ok then 'accepted' else 'declined' end, decision_note = btrim(p ->> 'note'), source_ref = app.j_text(p, 'source_ref'), decided_by = p_actor, decided_at = now(), new_edition = v_no where id = k.id;
  perform app.close_inbox('report_correction', k.id);
  perform app.notify(k.raised_by, 'info', case when v_ok then 'Your report correction was accepted' else 'Your report correction was declined' end, k.ref, 'report_correction', k.id, k.ref, 'outcome', 'report-dispute-done:' || k.id::text);
  perform app.log_event(p_actor, 'R10.' || case when v_ok then 'ACCEPT' else 'DECLINE' end, 'report_correction', k.id, k.ref, r.project_id, 'open', case when v_ok then 'accepted' else 'declined' end, v_no, p ->> 'note');
  return jsonb_build_object('correction_id', k.id, 'edition', v_no);
end $$;

-- The designated reviewer of a case report may confirm it too.
create or replace function app.op_report_review(p_actor uuid, p jsonb)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare r public.reports;
begin
  perform app.require_fields(p, 'report_id'); select * into r from public.reports where id = app.j_uuid(p, 'report_id') for update;
  if not found or not r.produced or not app.person_can_read_report(p_actor, r.id) then perform app.fail('not_found', 'This item is unavailable.'); end if;
  if not (app.person_reviews_report(p_actor, r) or app.person_has_role(p_actor, 'MGT')) then perform app.fail('forbidden', 'Only the designated reviewer can mark this report as reviewed.'); end if;
  if app.j_text(p, 'edition') is not null and (p ->> 'edition')::int <> r.current_edition then perform app.fail('stale_version', 'A newer edition exists. Check it first.'); end if;
  update public.reports set reviewed_by = p_actor, reviewed_at = now() where id = r.id; perform app.close_inbox('report', r.id, null, p_actor);
  perform app.log_event(p_actor, 'A03.REVIEW', 'report', r.id, r.business_date::text, r.project_id, null, null, r.current_edition, app.j_text(p, 'note'));
  return jsonb_build_object('report_id', r.id, 'edition', r.current_edition);
end $$;

-- K18: somebody who leads or reviews the work confirms that a hold really stopped it, and for which time.
create or replace function app.op_task_check_hold(p_actor uuid, p jsonb)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare b public.task_blockers; t public.tasks; v_from timestamptz := app.j_ts(p, 'from'); v_to timestamptz := app.j_ts(p, 'to');
begin
  perform app.require_fields(p, 'blocker_id', 'outcome'); select * into b from public.task_blockers where id = app.j_uuid(p, 'blocker_id') for update;
  if not found or not app.person_can_read_task(p_actor, b.task_id) then perform app.fail('not_found', 'This item is unavailable.'); end if; select * into t from public.tasks where id = b.task_id;
  if p_actor in (b.raised_by, t.owner_id) or not (app.person_leads_task(p_actor, t) or t.reviewer_id is not distinct from p_actor) then perform app.fail('forbidden', 'The lead or the reviewer of this work checks a hold, never the person who was held up.'); end if;
  if b.state = 'open' then perform app.fail('invalid_transition', 'Check the hold after it was removed, when its end is known.'); end if;
  if p ->> 'outcome' not in ('confirm', 'refuse') then perform app.fail('invalid_input', 'Choose confirm or refuse.'); end if;
  if p ->> 'outcome' = 'refuse' and app.j_text(p, 'note') is null then perform app.fail('missing_fields', 'Give the reason.'); end if;
  if coalesce(v_from, b.raised_at) < b.raised_at - interval '14 days' or coalesce(v_to, b.resolved_at) > b.resolved_at or coalesce(v_from, b.raised_at) >= coalesce(v_to, b.resolved_at) then perform app.fail('invalid_input', 'The checked time must end no later than the hold and start before it ends.'); end if;
  if (v_from is not null or v_to is not null) and app.j_text(p, 'note') is null then perform app.fail('missing_fields', 'Say why the time differs from the recorded hold.'); end if;
  update public.task_blockers set checked_state = case p ->> 'outcome' when 'confirm' then 'confirmed' else 'refused' end, checked_by = p_actor, checked_at = now(), checked_note = app.j_text(p, 'note'), checked_from = coalesce(v_from, raised_at), checked_to = coalesce(v_to, resolved_at) where id = b.id;
  perform app.log_event(p_actor, 'BLOCKER.CHECK', 'task', t.id, t.ref, t.project_id, null, null, null, app.j_text(p, 'note'), jsonb_build_object('blocker_id', b.id, 'outcome', p ->> 'outcome', 'from', coalesce(v_from, b.raised_at), 'to', coalesce(v_to, b.resolved_at)));
  return jsonb_build_object('blocker_id', b.id);
end $$;

-- ---------------------------------------------------------------------------------------------
-- R08, R09: evidence and review of one person. Private to that person, the assigned manager and
-- the reviewer of a challenge.
-- ---------------------------------------------------------------------------------------------
create table public.review_standards (
  id           uuid primary key default gen_random_uuid(),
  ref          text not null unique,
  person_id    uuid not null references public.people(id),
  period_from  date not null,
  period_to    date not null,
  role_label   text not null,
  expectations text not null,                    -- the expected results, in words
  evidence     text not null,                    -- what proves them
  context      text,                             -- what the reviewer must look at beside the figures
  set_by       uuid not null references public.people(id),
  set_at       timestamptz not null default now(),
  accepted_at  timestamptz,
  comment      text,                             -- the employee's own words
  replaced_at  timestamptz,
  constraint review_standards_period_ck check (period_to >= period_from),
  constraint review_standards_self_ck check (set_by <> person_id)
);
create unique index review_standards_live_key on public.review_standards (person_id, period_from, period_to) where replaced_at is null;

create table public.reviews (
  id              uuid primary key default gen_random_uuid(),
  ref             text not null unique,
  person_id       uuid not null references public.people(id),
  manager_id      uuid not null references public.people(id),
  period_from     date not null,
  period_to       date not null,
  standard_id     uuid references public.review_standards(id),
  is_trial        boolean not null,
  state           text not null default 'prepared' check (state in ('prepared', 'shared', 'discussed', 'finalized', 'reopened')),
  current_edition int not null default 0,
  prepared_by     uuid not null references public.people(id),
  prepared_at     timestamptz not null default now(),
  shared_at       timestamptz,
  respond_by      timestamptz,
  opened_at       timestamptz,                   -- the employee opened it
  received_at     timestamptz,                   -- the employee confirmed receipt. Neither is agreement.
  stance          text check (stance in ('agree', 'partly', 'disagree')),
  response        text,
  responded_at    timestamptz,
  discussed_at    timestamptz,
  discussion      text,
  disagreement    text,
  finalized_at    timestamptz,
  next_review_on  date,
  recheck_reason  jsonb,                          -- evidence changed after the conclusion
  recheck_at      timestamptz,
  constraint reviews_period_ck check (period_to >= period_from),
  constraint reviews_self_ck check (manager_id <> person_id)
);
create unique index reviews_period_key on public.reviews (person_id, period_from, period_to);
create index reviews_manager_idx on public.reviews (manager_id, state);

create table public.review_editions (
  review_id   uuid not null references public.reviews(id),
  edition     int not null,
  content     jsonb not null,
  reason      text,
  changes     jsonb not null default '[]'::jsonb,
  created_by  uuid references public.people(id),
  created_at  timestamptz not null default now(),
  primary key (review_id, edition)
);
create trigger review_editions_immutable before update or delete on public.review_editions for each row execute function app.block_mutation();

create table public.review_conclusions (
  review_id     uuid not null references public.reviews(id),
  no            int not null,
  edition       int not null,                    -- the evidence it rests on
  achieved      text not null,
  gaps          text not null,
  dependencies  text not null,
  support       text not null,
  next_objective text not null,
  commitments   jsonb not null,                  -- [{person_id, person, what, due_on}]
  next_review_on date not null,
  is_trial      boolean not null,
  decided_by    uuid not null references public.people(id),
  decided_at    timestamptz not null default now(),
  primary key (review_id, no)
);
create trigger review_conclusions_immutable before update or delete on public.review_conclusions for each row execute function app.block_mutation();

create table public.review_challenges (
  id            uuid primary key default gen_random_uuid(),
  ref           text not null unique,
  review_id     uuid not null references public.reviews(id),
  edition       int not null,
  task_id       uuid references public.tasks(id),
  subject       text not null,
  explanation   text not null,
  document_id   uuid references public.documents(id),
  raised_by     uuid not null references public.people(id),
  raised_at     timestamptz not null default now(),
  reviewer_id   uuid references public.people(id),
  due_at        timestamptz not null,
  state         text not null default 'open' check (state in ('open', 'upheld', 'partly', 'declined')),
  effect        text not null default 'none' check (effect in ('none', 'exclude')),
  decision_note text,
  source_ref    text,
  decided_by    uuid references public.people(id),
  decided_at    timestamptz,
  constraint review_challenges_independent_ck check (decided_by is null or decided_by <> raised_by)
);
create index review_challenges_review_idx on public.review_challenges (review_id);
create index review_challenges_task_idx on public.review_challenges (task_id);

-- Who took what out of the platform. A download works for a short time and checks access again.
create table public.report_exports (
  id          uuid primary key default gen_random_uuid(),
  kind        text not null check (kind in ('report', 'paper', 'figure', 'evidence')),
  params      jsonb not null,
  subject     text not null,
  person_id   uuid not null references public.people(id),
  created_at  timestamptz not null default now(),
  expires_at  timestamptz not null default now() + interval '15 minutes',
  downloads   int not null default 0
);
