-- 0037 Volume 09, part 4: decisions, clocks, the worker, reports, reads and privileges

-- ---------------------------------------------------------------------------------------------
-- Decisions
-- ---------------------------------------------------------------------------------------------
create or replace function app.office_decide(r public.approval_requests, p_actor uuid, p_outcome text, p_reason text)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare c public.office_cases; v_ok boolean := p_outcome = 'approve'; v_priv jsonb; v_to text;
begin
  select * into c from public.office_cases where id = r.subject_id for update; if c.closed_at is not null then perform app.fail('invalid_transition', 'This case is closed.'); end if;
  if r.action_code = 'VA21' then
    if v_ok then update public.office_cases set details = details || jsonb_build_object('limit', coalesce((details ->> 'limit')::numeric, 0) + (r.payload ->> 'amount')::numeric) where id = c.id; end if;
    perform app.log_event(p_actor, 'VA21.EXTRA', 'office_case', c.id, c.ref, c.project_id, null, p_outcome, null, p_reason, jsonb_build_object('amount', r.payload -> 'amount')); return jsonb_build_object('case_id', c.id);
  end if;
  if not v_ok then
    -- refused new dates change nothing: the approved leave stays in force
    if r.action_code = 'VA06' and exists (select 1 from public.leave_records where case_id = c.id and approved_at is not null) then perform app.log_event(p_actor, 'VA06.KEEP', 'office_case', c.id, c.ref, null, null, null, null, p_reason); return null; end if;
    perform app.office_state(p_actor, c.id, case p_outcome when 'return' then 'returned' else 'refused' end, r.action_code || case p_outcome when 'return' then '.RETURN' else '.REFUSE' end, p_reason, case when p_outcome <> 'return' then 'Refused' end);
    if r.action_code = 'VA06' and p_outcome <> 'return' then perform app.office_tell(c.owner_id, c, 'info', 'A leave request was refused', 'refused') where c.owner_id <> p_actor; end if; return null;
  end if;
  case r.action_code
    when 'VA06' then return app.leave_apply(r, p_actor);
    when 'VA02' then
      v_priv := c.private;
      case v_priv ->> 'field' when 'full_name' then update public.people set full_name = v_priv ->> 'value' where id = c.person_id; when 'phone' then update public.people set phone = v_priv ->> 'value' where id = c.person_id; when 'job_title' then update public.people set job_title = v_priv ->> 'value' where id = c.person_id;
        when 'location' then insert into public.office_staff (person_id, location, updated_by) values (c.person_id, v_priv ->> 'value', p_actor) on conflict (person_id) do update set location = excluded.location, updated_by = excluded.updated_by, updated_at = now(); else null; end case;
      perform app.office_state(p_actor, c.id, 'done', 'VA02.CORRECT', null, 'Corrected');
    when 'VA28' then c := app.office_state(p_actor, c.id, 'open', 'VA28.APPROVE'); perform app.office_tell(c.owner_id, c, 'action', 'The position is approved. Register candidates', 'candidates') where c.owner_id <> p_actor;
    when 'VA07' then c := app.office_state(p_actor, c.id, 'open', 'VA07.APPROVE'); perform app.office_tell(x, c, 'action', 'A move is approved. Hand over the open work', 'cover') from (select c.owner_id x union select c.person_id) z where x <> p_actor; if (c.details ->> 'starts_on')::date <= app.business_date() then perform app.move_apply(c.id); end if; perform app.cover_check(c.id);
    when 'VA26' then c := app.office_state(p_actor, c.id, 'open', 'VA26.CONFIRM'); perform app.departure_start(p_actor, c);
    when 'VA14' then
      if (select current_revision_id from public.documents where id = (c.details ->> 'draft_id')::uuid) is distinct from (c.details ->> 'draft_revision')::uuid then perform app.fail('stale_version', 'The draft has a newer version than the one submitted. Return the letter.'); end if;
      update public.office_cases set details = details || jsonb_build_object('approved_at', now(), 'approved_by', p_actor) where id = c.id; c := app.office_state(p_actor, c.id, 'open', 'VA14.RELEASE'); perform app.office_tell(x, c, 'action', 'A letter is released. Send it and record the proof', 'send', c.due_at) from (select y x from app.people_with_role('DOC') y union select c.owner_id) z where x <> p_actor;
    when 'VA13', 'VA27' then return app.notice_publish(p_actor, c.id);
    when 'VA23' then c := app.office_state(p_actor, c.id, 'open', 'VA23.APPROVE'); if (c.details ->> 'advance')::boolean then perform app.office_tell(x, c, 'action', 'A trip needs an advance', 'advance') from app.people_with_role('ACC') x where x <> p_actor; end if; perform app.cover_check(c.id);
  end case;
  return jsonb_build_object('case_id', c.id);
end $$;

alter function app.apply_approval(uuid, uuid) rename to apply_approval_contracts;
create or replace function app.apply_approval(p_request uuid, p_actor uuid)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare r public.approval_requests; g text;
begin
  select * into r from public.approval_requests where id = p_request; if r.subject_type <> 'office_case' then return app.apply_approval_contracts(p_request, p_actor); end if;
  select reason into g from public.approval_gates where request_id = r.id and decided_by = p_actor order by decided_at desc limit 1; return app.office_decide(r, p_actor, 'approve', g);
end $$;
alter function app.apply_rejection(uuid, uuid, text, text, jsonb) rename to apply_rejection_contracts;
create or replace function app.apply_rejection(p_request uuid, p_actor uuid, p_outcome text, p_reason text, p_extra jsonb)
returns void language plpgsql security definer set search_path = '' as $$
declare r public.approval_requests;
begin select * into r from public.approval_requests where id = p_request; if r.subject_type = 'office_case' then perform app.office_decide(r, p_actor, p_outcome, p_reason); else perform app.apply_rejection_contracts(p_request, p_actor, p_outcome, p_reason, p_extra); end if; end $$;

alter function app.can_read_request(uuid) rename to can_read_request_contracts;
create or replace function app.can_read_request(p_request uuid)
returns boolean language plpgsql stable security definer set search_path = '' as $$
declare r public.approval_requests; c public.office_cases; m uuid := app.current_person_id();
begin
  select * into r from public.approval_requests where id = p_request; if r.subject_type is distinct from 'office_case' then return app.can_read_request_contracts(p_request); end if;
  if m is null then return false; end if; if r.requested_by = m or exists (select 1 from public.approval_gates g where g.request_id = r.id and (g.decided_by = m or g.designated_person_id = m)) then return true; end if;
  select * into c from public.office_cases where id = r.subject_id;
  return coalesce(app.office_reach(m, c) = 'whole' and (c.kind not in ('leave', 'hiring', 'onboarding', 'probation', 'transfer', 'departure', 'correction') or app.office_private(m, c)), false);
end $$;

-- the row rules follow the function they were created with, so they are pointed at the new one
alter policy approval_requests_read on public.approval_requests using (app.can_read_request(id));
alter policy approval_gates_read on public.approval_gates using (app.can_read_request(request_id));

-- The raw history and exceptions of personnel cases are for management, not for every overseer.
create or replace function app.i_manage()
returns boolean language sql stable security definer set search_path = '' as $$ select app.person_has_role(app.current_person_id(), 'MGT') $$;
drop policy events_read on public.events;
create policy events_read on public.events for select to authenticated
  using (actor_id = (select app.current_person_id()) or ((select app.i_oversee()) and (subject_type not in ('office_case', 'staff_paper') or (select app.i_manage()))));

alter function app.person_can_read_document(uuid, uuid) rename to person_can_read_document_reports;
create or replace function app.person_can_read_document(p_person uuid, p_document uuid)
returns boolean language sql stable security definer set search_path = '' as $$
  select coalesce(app.person_can_read_document_reports(p_person, p_document), false) or (app.person_is_active(p_person) and (
       exists (select 1 from public.office_files f join public.office_cases c on c.id = f.case_id where f.document_id = p_document
          and case when f.is_private then app.office_private(p_person, c) or exists (select 1 from public.office_interviews i where i.candidate_id = f.candidate_id and i.interviewer_id = p_person and i.cancelled_at is null) else app.office_reach(p_person, c) in ('whole', 'part') end)
    or exists (select 1 from public.staff_papers s where s.document_id = p_document and s.person_id = p_person)))
$$;

-- ---------------------------------------------------------------------------------------------
-- Clocks and the worker
-- ---------------------------------------------------------------------------------------------
alter function app.fire_timer(public.timers) rename to fire_timer_contracts;
create or replace function app.fire_timer(tm public.timers)
returns void language plpgsql security definer set search_path = '' as $$
declare c public.office_cases; v_who uuid; v_late boolean := tm.stage = 'overdue'; v_title text;
begin
  if tm.subject_type <> 'office_case' then perform app.fire_timer_contracts(tm); return; end if;
  select * into c from public.office_cases where id = tm.subject_id; if c.id is null or c.closed_at is not null then return; end if;
  v_title := case when tm.clock = 'review' then 'A first review is coming. Prepare the evidence' when tm.clock = 'check' then 'It is time to follow up' when c.kind = 'meeting' then 'The minutes of a meeting are missing' when c.kind = 'notice' then 'Somebody has not confirmed a notice' else 'An office case is late' end;
  for v_who in select c.owner_id union select c.backup_id where v_late union select p.owner_id from public.processes p where p.id = c.process_id and v_late and c.kind not in ('probation', 'departure', 'hiring', 'onboarding') union select x from app.people_with_role('MGT') x where (v_late or tm.clock = 'review') and x is distinct from c.person_id loop
    if v_who is not null then perform app.notify(v_who, case when v_late then 'escalation' else 'reminder' end, v_title, app.office_public(c), 'office_case', c.id, c.ref, tm.clock, 'timer:' || tm.id::text || ':' || v_who::text, tm.fire_at); end if; end loop;
  if c.kind = 'notice' and v_late then perform app.notify(r.person_id, 'reminder', 'A notice still waits for your confirmation', c.title, 'office_case', c.id, c.ref, 'receive', 'timer:' || tm.id::text || ':r:' || r.person_id::text, tm.fire_at) from public.office_receipts r where r.case_id = c.id and r.acknowledged_at is null and r.withdrawn_at is null; end if;
end $$;

create or replace function app.office_tick()
returns jsonb language plpgsql security definer set search_path = '' as $$
declare c record; s record; v_today date := app.business_date(); v_bot uuid := app.bot_id(); v_left int := 0; v_moved int := 0; v_leave int := 0; v_duty int; v_held numeric; t public.leave_types; v_who uuid;
begin
  -- the end of access comes first and never waits for anything
  for c in select id from public.office_cases where kind = 'departure' and state = 'open' and not details ? 'ended_at' and (details ->> 'effective_at')::timestamptz <= now() loop perform app.departure_effect(c.id); v_left := v_left + 1; end loop;
  for c in select id from public.office_cases where kind = 'transfer' and state = 'open' and not details ? 'applied_at' and (details ->> 'starts_on')::date <= v_today loop perform app.move_apply(c.id); v_moved := v_moved + 1; end loop;
  -- leave that has ended is posted as used, once
  for c in select k.id, k.ref, k.person_id, l.type_id, l.amount, l.ends_on, l.starts_on from public.leave_records l join public.office_cases k on k.id = l.case_id where l.approved_at is not null and l.posted_at is null and l.ends_on < v_today and k.state = 'open' and not exists (select 1 from public.approval_requests r where r.subject_id = k.id and r.state = 'open') loop
    select * into t from public.leave_types where id = c.type_id; v_held := app.leave_held(c.id);
    if v_held > 0 then insert into public.leave_moves (person_id, type_code, unit, kind, amount, case_id, basis, effective_on, actor_id) values (c.person_id, t.code, t.unit, 'release', v_held, c.id, 'Leave taken', c.ends_on, v_bot), (c.person_id, t.code, t.unit, 'use', v_held, c.id, 'Leave taken, ' || c.ref, c.ends_on, v_bot); end if;
    update public.leave_records set posted_at = now() where case_id = c.id; perform app.office_state(v_bot, c.id, 'done', 'VA06.TAKEN', null, 'Leave taken'); v_leave := v_leave + 1; end loop;
  v_duty := app.schedule_tick();
  for c in select id from public.office_cases where kind in ('leave', 'travel', 'transfer', 'departure') and state in ('open', 'asked') and person_id is not null loop perform app.cover_check(c.id); end loop;
  for c in select id from public.office_cases where kind = 'notice' and state = 'open' loop perform app.notice_try_close(c.id); end loop;
  for c in select k.* from public.office_cases k where k.closed_at is null and k.kind <> 'leave' and k.state <> 'draft' and not coalesce(app.person_is_active(k.owner_id), false) and not coalesce(app.person_is_active(k.backup_id), false) loop
    perform app.raise_exception_case('office_owner', 'office_case', c.id, c.ref, c.project_id, 'An office case has no owner who works here.', 'Name an owner in ' || c.ref || '. The due date stays as it is.', 'office-owner:' || c.id::text); end loop;
  for c in select k.id, k.ref, k.owner_id from public.office_cases k where k.kind = 'supplies' and k.state = 'outside' and k.details ? 'request_id' and exists (select 1 from public.buy_requests q where q.id = (k.details ->> 'request_id')::uuid and q.state = 'sent') and not app.request_open((k.details ->> 'request_id')::uuid) loop
    perform app.notify(c.owner_id, 'action', 'Supplies you asked for were bought. Hand them out', c.ref, 'office_case', c.id, c.ref, 'supply', 'supplies-here:' || c.id::text); end loop;
  for s in select * from public.staff_papers where state = 'verified' and expires_on is not null and expires_on - coalesce(notice_days, 0) <= v_today and exists (select 1 from public.people p where p.id = person_id and p.status = 'active') loop
    perform app.raise_exception_case('staff_expiry', 'staff_paper', s.id, s.ref, null, 'A staff paper ends on ' || to_char(s.expires_on, 'DD Mon YYYY') || '.', 'Ask for the new paper, or record that it is no longer needed.', 'staff-expiry:' || s.id::text); perform app.notify(s.person_id, 'reminder', 'A paper of yours ends soon', s.ref, 'staff_paper', s.id, s.ref, 'expiry', 'staff-expiry:' || s.id::text || ':' || s.person_id::text, s.expires_on::timestamptz); end loop;
  return jsonb_build_object('departures', v_left, 'moves', v_moved, 'leave_posted', v_leave, 'duties', v_duty);
end $$;

create or replace function public.worker_tick()
returns jsonb language plpgsql security definer set search_path = '' as $$
declare
  v_run bigint; v_details jsonb := '{}'::jsonb; v_date date; v_today date := app.business_date();
  v_routing int; v_timers int; v_closed int := 0; v_reports jsonb := '[]'::jsonb; v_renewals jsonb; v_office jsonb; t record;
begin
  insert into public.job_runs (job) values ('tick') returning id into v_run;
  begin
    perform set_config('app.actor_id', coalesce(app.bot_id()::text, ''), true);
    v_routing := app.routing_tick();
    -- a fault in one office rule must not stop renewals, reminders and reports. It shows on the service page.
    begin v_office := app.office_tick();
    exception when others then v_office := jsonb_build_object('error', left(sqlerrm, 300)); perform app.raise_exception_case('office_worker', 'worker', null, 'OFFICE', null, 'The office part of the automatic run failed.', 'IT checks the last run. ' || left(sqlerrm, 200), 'office-worker'); end;
    if not v_office ? 'error' then perform app.resolve_exception_case('office-worker', null, 'The automatic run works again.'); end if;
    v_renewals := app.renewal_tick();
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
      'tasks_closed', v_closed, 'reports', v_reports, 'renewals', v_renewals, 'office', v_office);
    update public.job_runs set finished_at = now(), ok = true, details = v_details where id = v_run;
  exception when others then
    update public.job_runs set finished_at = now(), ok = false,
           details = jsonb_build_object('error', left(sqlerrm, 500)) where id = v_run;
    v_details := jsonb_build_object('error', left(sqlerrm, 500));
  end;
  return v_details || jsonb_build_object('run_id', v_run);
end $$;

-- ---------------------------------------------------------------------------------------------
-- Daily reports (VA10): the office queue reconciles with the same arithmetic as tasks
-- ---------------------------------------------------------------------------------------------
alter function app.process_queue(uuid, timestamptz, timestamptz) rename to process_queue_tasks;
create or replace function app.process_queue(p_process uuid, p_from timestamptz, p_cutoff timestamptz)
returns jsonb language sql stable security definer set search_path = '' as $$
  with q as (select app.process_queue_tasks(p_process, p_from, p_cutoff) v),
  o as (select c.id, c.ref, app.office_public(c) title, c.state, c.owner_id, c.opened_at, c.closed_at, c.due_at, c.kind in ('leave', 'hiring', 'onboarding', 'probation', 'transfer', 'departure', 'correction') personal from public.office_cases c where c.process_id = p_process and c.opened_at <= p_cutoff and (c.closed_at is null or c.closed_at > p_from)),
  n as (select count(*) filter (where opened_at <= p_from) a, count(*) filter (where opened_at > p_from) b, count(*) filter (where closed_at <= p_cutoff and state = 'done') x, count(*) filter (where closed_at <= p_cutoff and state = 'refused') d, count(*) filter (where closed_at <= p_cutoff and state = 'cancelled') k, count(*) filter (where closed_at is null or closed_at > p_cutoff) z from o)
  select v || jsonb_build_object('opening', (v ->> 'opening')::int + a, 'new', (v ->> 'new')::int + b, 'closed', (v ->> 'closed')::int + x, 'declined', (v ->> 'declined')::int + d, 'cancelled', (v ->> 'cancelled')::int + k, 'closing', (v ->> 'closing')::int + z,
    'calculated', (v ->> 'calculated')::int + a + b - x - d - k, 'reconciled', (v ->> 'calculated')::int + a + b - x - d - k = (v ->> 'closing')::int + z,
    'movements', (v -> 'movements') || (select coalesce(jsonb_agg(jsonb_build_object('type', 'office_case', 'task_id', w.id, 'ref', w.ref, 'what', w.what) order by w.what, w.ref), '[]'::jsonb) from (select id, ref, 'new' what from o where opened_at > p_from union all select id, ref, case state when 'done' then 'closed' when 'refused' then 'declined' else 'cancelled' end from o where closed_at <= p_cutoff) w),
    'items', (v -> 'items') || (select coalesce(jsonb_agg(jsonb_build_object('type', 'office_case', 'task_id', o.id, 'ref', o.ref, 'title', o.title, 'state', case when o.closed_at > p_cutoff then 'open' else o.state end, 'owner', app.person_name(o.owner_id), 'since', o.opened_at, 'due_at', case when not personal then o.due_at end, 'overdue', o.due_at < p_cutoff) order by o.opened_at), '[]'::jsonb) from o where o.closed_at is null or o.closed_at > p_cutoff)) from q, n
$$;

alter function app.report_census(timestamptz, timestamptz) rename to report_census_tasks;
create or replace function app.report_census(p_from timestamptz, p_cutoff timestamptz)
returns table (scope_type text, project_id uuid, process_id uuid, case_type text, case_id uuid, case_ref text, title text, linked uuid[], owner_id uuid, reviewer_id uuid, inclusion text)
language sql stable security definer set search_path = '' as $$
  select * from app.report_census_tasks(p_from, p_cutoff)
  union all
  select 'case', null, null, 'office_case', c.id, c.ref, app.office_public(c), case when c.project_id is null then '{}' else array[c.project_id] end, c.owner_id, coalesce(r.owner_id, r.backup_id, c.owner_id),
         case when c.closed_at <= p_cutoff then case when c.opened_at > p_from then 'opened_closed' else 'closed' end when c.opened_at > p_from then 'opened' else 'open' end
    from public.office_cases c join public.processes r on r.id = c.process_id where r.report_mode = 'cases' and c.opened_at <= p_cutoff and (c.closed_at is null or c.closed_at > p_from)
$$;
alter table public.reports drop constraint reports_case_type_check, add constraint reports_case_type_check check (case_type in ('renewal_case', 'buy_request', 'task', 'office_case'));

-- What must happen next, in one line. The same text on the case, the list and the report.
create or replace function app.office_step(c public.office_cases)
returns text language sql stable security definer set search_path = '' as $$
  select case when c.closed_at is not null then coalesce(c.outcome, 'Closed') when c.state = 'asked' then 'Wait for the decision' when c.state = 'returned' then 'Correct the request and send it again' else case c.kind
    when 'leave' then case when (select approved_at is null from public.leave_records where case_id = c.id) then 'Complete the absence request' when app.cover_open(c.id) > 0 then 'Arrange cover for open duties' else 'Approved. Posted after the last day' end
    when 'hiring' then case when not exists (select 1 from public.office_candidates where case_id = c.id) then 'Register candidates' when exists (select 1 from public.office_candidates where case_id = c.id and stage = 'selected') then 'Confirm the appointment' else 'Hold interviews and select' end
    when 'onboarding' then case when exists (select 1 from public.office_tracks where case_id = c.id and state = 'open') then 'Finish: ' || (select string_agg(lower(title), ', ' order by sort) from public.office_tracks where case_id = c.id and state = 'open') when not (c.details ? 'review_on' or c.details ? 'no_review') then 'Record the review date' else 'Close the preparation' end
    when 'probation' then case when c.state = 'check' then case when c.details ? 'answer' then 'Management decides' else 'The employee answers, then management decides' end else 'The supervisor prepares the evidence' end
    when 'transfer' then case when not c.details ? 'applied_at' then 'Hand over the work before the move' when app.cover_open(c.id) > 0 then 'Decide on the open duties' else 'Close the move' end
    when 'departure' then case when not c.details ? 'ended_at' then 'Hand over before the access ends' when exists (select 1 from public.office_tracks where case_id = c.id and state = 'open') then 'Finish: ' || (select string_agg(lower(title), ', ' order by sort) from public.office_tracks where case_id = c.id and state = 'open') else 'Close the clearance' end
    when 'letter_in' then case when not c.details ? 'checked_at' then 'The owner checks the route and the answer date' else 'Send the answer' end
    when 'letter_out' then case when c.state = 'outside' then 'Get the proof of delivery' when c.details ? 'approved_at' then 'Document control sends the letter' else 'Send the draft for release' end
    when 'meeting' then case when c.state = 'check' then 'The chair confirms the minutes' when (c.details ->> 'at')::timestamptz > now() then 'Hold the meeting' else 'Write the minutes' end
    when 'notice' then (select count(*) filter (where acknowledged_at is null) || ' of ' || count(*) || ' have not confirmed yet' from public.office_receipts where case_id = c.id and withdrawn_at is null)
    when 'travel' then case when c.state = 'check' then 'Check the result and the money' when (c.details ->> 'starts_on')::date > app.business_date() then 'Prepare the trip' else 'The traveller reports the result' end
    when 'supplies' then case when c.state = 'check' then 'The person who asked confirms the receipt' when c.state = 'outside' then 'Wait for the purchase, then hand out' else 'The store hands out or starts a purchase' end
    when 'support' then case when c.state = 'check' then 'The person who asked checks the solution' when c.state = 'outside' then 'Follow up with ' || coalesce(c.details ->> 'waiting_for', 'the supplier') else 'IT works on it' end
    when 'errand' then case when c.state = 'check' then 'The person who asked confirms the result' when c.state = 'outside' then 'Follow up with ' || (c.details ->> 'office') else 'Visit ' || (c.details ->> 'office') end
    when 'duty' then case when c.state = 'check' then 'The process owner confirms the result' else 'Do it and report the result' end when 'correction' then 'Management decides' end end
$$;

alter function app.build_case_report(text, uuid, timestamptz, timestamptz) rename to build_case_report_tasks;
create or replace function app.build_case_report(p_type text, p_id uuid, p_from timestamptz, p_cutoff timestamptz)
returns jsonb language plpgsql stable security definer set search_path = '' as $$
declare c public.office_cases; v_done boolean; v_when timestamptz; v_missing jsonb := '[]'::jsonb;
begin
  if p_type <> 'office_case' then return app.build_case_report_tasks(p_type, p_id, p_from, p_cutoff); end if;
  select * into c from public.office_cases where id = p_id; v_done := coalesce(c.closed_at <= p_cutoff, false); v_when := coalesce(case when c.next_check_at > p_cutoff then least(c.next_check_at, c.due_at) end, c.due_at, (select max(g.due_at) from public.approval_requests r join public.approval_gates g on g.request_id = r.id where r.subject_id = c.id and r.state = 'open'), (select starts_on::timestamptz from public.leave_records where case_id = c.id), (c.details ->> 'effective_at')::timestamptz, (c.details ->> 'starts_on')::timestamptz);
  if not v_done and c.owner_id is null then v_missing := v_missing || '["Named owner"]'::jsonb; end if; if not v_done and v_when is null then v_missing := v_missing || '["Next follow-up date"]'::jsonb; end if;
  return jsonb_build_object('state', c.state, 'opened_at', c.opened_at, 'dates', jsonb_build_array(jsonb_build_object('label', 'Due', 'at', c.due_at), jsonb_build_object('label', 'Next follow-up', 'at', c.next_check_at)), 'waiting_for', case when c.state = 'outside' then coalesce(c.details ->> 'waiting_for', c.details ->> 'office', c.details ->> 'recipient') end, 'closure', jsonb_build_array(jsonb_build_object('label', coalesce(c.outcome, 'Result confirmed'), 'done', v_done)),
    'scope', jsonb_build_object('case_type', p_type, 'case_id', p_id, 'owner', app.person_name(c.owner_id), 'name', app.office_public(c), 'ref', c.ref), 'closed', v_done, 'next', jsonb_build_object('text', case when v_done then 'Closed' else app.office_step(c) end, 'holder', app.person_name(c.owner_id), 'due_at', v_when), 'late', not v_done and v_when < p_cutoff, 'missing', v_missing, 'logs', '[]'::jsonb,
    'input_status', case when jsonb_array_length(v_missing) > 0 then 'update_missing' when v_done or exists (select 1 from public.events e where e.subject_id = c.id and e.occurred_at > p_from and e.occurred_at <= p_cutoff) then 'complete' else 'no_activity_confirmed' end,
    'activity', (select coalesce(jsonb_agg(jsonb_build_object('action', e.action, 'type', e.subject_type, 'ref', e.subject_ref, 'by', app.person_name(e.actor_id), 'at', e.occurred_at) order by e.seq), '[]'::jsonb) from public.events e where e.subject_id = c.id and e.occurred_at > p_from and e.occurred_at <= p_cutoff));
end $$;
alter function app.person_can_read_case(uuid, text, uuid) rename to person_can_read_case_tasks;
create or replace function app.person_can_read_case(p_person uuid, p_type text, p_id uuid)
returns boolean language sql stable security definer set search_path = '' as $$ select case when p_type = 'office_case' then coalesce(app.office_reach(p_person, (select c from public.office_cases c where c.id = p_id)) = 'whole', false) else app.person_can_read_case_tasks(p_person, p_type, p_id) end $$;
alter function app.can_open(uuid, text, uuid, uuid) rename to can_open_tasks;
create or replace function app.can_open(p_person uuid, p_kind text, p_id uuid, p_project uuid)
returns boolean language sql stable security definer set search_path = '' as $$ select case when p_kind = 'office_case' then app.can_read_office(p_person, p_id) else app.can_open_tasks(p_person, p_kind, p_id, p_project) end $$;

-- ---------------------------------------------------------------------------------------------
-- What waits for one person
-- ---------------------------------------------------------------------------------------------
create or replace function app.office_next(m uuid)
returns table (rank int, type text, id uuid, ref text, title text, action text, due_at timestamptz, since timestamptz)
language sql stable security definer set search_path = '' as $$
  with me as (select app.person_has_role(m, 'MGT') mgt, app.stock_role(m, 'DOC') doc, app.stock_role(m, 'STORE') store, app.person_has_role(m, 'IT') it, app.stock_role(m, 'ACC') acc), c as materialized (select * from public.office_cases where closed_at is null)
  select 8, 'office_case', c.id, c.ref, c.title, case when c.kind = 'departure' then 'Do your check: ' else 'Prepare: ' end || lower(t.title), c.due_at, c.opened_at from c join public.office_tracks t on t.case_id = c.id cross join me where c.kind in ('departure', 'onboarding') and c.state = 'open' and t.state = 'open' and app.track_may(m, c, t) and not (me.mgt and t.role_code <> 'MGT' and m is distinct from c.owner_id and m is distinct from app.supervisor_of(c.person_id) and exists (select 1 from app.people_with_role(t.role_code) x where x <> m))
  union all select 9, 'office_case', c.id, c.ref, c.title, 'Close the case. All checks are done', c.due_at, c.opened_at from c where c.kind in ('departure', 'onboarding') and c.state = 'open' and c.owner_id = m and not exists (select 1 from public.office_tracks t where t.case_id = c.id and t.state = 'open')
  union all select 14, 'office_case', c.id, c.ref, v.title, 'Say if you can stand in for a colleague', null, v.planned_at from c join public.office_covers v on v.case_id = c.id where v.person_id = m and v.plan = 'stand_in' and v.accepted_at is null and v.declined_note is null
  union all select 16, 'office_case', n.id, n.ref, n.title, 'Read a notice and confirm receipt', r.due_at, n.opened_at from public.office_receipts r join public.office_cases n on n.id = r.case_id where r.person_id = m and r.acknowledged_at is null and r.withdrawn_at is null and n.details ? 'published_at' and not n.details ? 'replaced_by'
  union all select 15, 'office_case', n.id, n.ref, n.title, 'Answer a question about a notice', null, r.asked_at from public.office_receipts r join public.office_cases n on n.id = r.case_id where r.question is not null and r.answer is null and n.owner_id = m
  union all select 19, 'office_case', c.id, c.ref, c.title, 'Answer an invitation', (c.details ->> 'at')::timestamptz, c.opened_at from c join public.office_attendees a on a.case_id = c.id where c.kind = 'meeting' and c.state = 'open' and a.person_id = m and a.answer is null and (c.details ->> 'at')::timestamptz > now()
  union all select 17, 'office_case', c.id, c.ref, c.title, 'Write the minutes', c.due_at, c.opened_at from c where c.kind = 'meeting' and c.state = 'open' and c.owner_id = m and (c.details ->> 'until')::timestamptz < now()
  union all select 12, 'office_case', c.id, c.ref, c.title, 'Confirm the minutes', c.due_at, c.opened_at from c where c.kind = 'meeting' and c.state = 'check' and c.details ->> 'chair_id' = m::text
  union all select 9, 'office_case', c.id, c.ref, c.title, 'Correct your request', c.due_at, c.opened_at from c where c.state = 'returned' and coalesce(case when c.kind = 'leave' then c.person_id end, c.requester_id) = m
  union all select 12, 'office_case', c.id, c.ref, 'Your absence', 'Complete your absence request', null, c.opened_at from c join public.leave_records l on l.case_id = c.id where c.state = 'open' and l.approved_at is null and c.person_id = m
  union all select 10, 'office_case', c.id, c.ref, c.title, 'Arrange cover for open duties', app.report_cutoff(coalesce(l.starts_on, (c.details ->> 'starts_on')::date) - 1), c.opened_at from c left join public.leave_records l on l.case_id = c.id where c.kind in ('leave', 'travel', 'transfer') and c.state = 'open' and coalesce(case when c.kind = 'travel' then app.supervisor_of(c.person_id) end, c.owner_id) = m and coalesce(l.starts_on, (c.details ->> 'starts_on')::date) <= app.business_date() + 14 and coalesce(l.ends_on, (c.details ->> 'ends_on')::date, 'infinity') >= app.business_date() and app.cover_open(c.id) > 0
  union all select 13, 'office_case', c.id, c.ref, c.title, case when c.kind = 'hiring' then app.office_step(c) else 'Close the move' end, null, c.opened_at from c where c.state = 'open' and c.owner_id = m and (c.kind = 'hiring' or (c.kind = 'transfer' and c.details ? 'applied_at' and app.cover_open(c.id) = 0))
  union all select case when i.at < now() then 11 else 24 end, 'office_case', c.id, c.ref, k.name, case when i.at < now() then 'Record your interview notes' else 'Hold an interview' end, i.at, c.opened_at from public.office_interviews i join public.office_candidates k on k.id = i.candidate_id join c on c.id = k.case_id where i.interviewer_id = m and i.answered_at is null and i.cancelled_at is null
  union all select 13, 'office_case', c.id, c.ref, c.title, 'Prepare the evidence for a first review', c.due_at, c.opened_at from c where c.kind = 'probation' and c.state = 'open' and c.owner_id = m and (c.details ->> 'review_on')::date - app.policy_int('office.probation_notice_days', 14) <= app.business_date()
  union all select 11, 'office_case', c.id, c.ref, 'Your first review', 'Read the evidence and answer', c.due_at, c.opened_at from c where c.kind = 'probation' and c.state = 'check' and c.person_id = m and not c.details ? 'answer'
  union all select 12, 'office_case', c.id, c.ref, c.title, 'Decide a first review', c.due_at, c.opened_at from c cross join me where c.kind = 'probation' and c.state = 'check' and me.mgt and c.person_id <> m and (c.details ? 'answer' or c.due_at < now())
  union all select 11, 'office_case', c.id, c.ref, c.title, 'Check the route and the answer date', c.due_at, c.opened_at from c where c.kind = 'letter_in' and c.owner_id = m and not c.details ? 'checked_at'
  union all select 18, 'office_case', c.id, c.ref, c.title, 'Answer a letter', c.due_at, c.opened_at from c where c.kind = 'letter_in' and c.owner_id = m and c.details ? 'checked_at'
  union all select 20, 'office_case', c.id, c.ref, c.title, 'Finish a letter', c.due_at, c.opened_at from c where c.kind = 'letter_out' and c.state = 'open' and c.owner_id = m and not c.details ? 'approved_at'
  union all select 12, 'office_case', c.id, c.ref, c.title, 'Send a released letter', c.due_at, c.opened_at from c cross join me where c.kind = 'letter_out' and c.state = 'open' and c.details ? 'approved_at' and me.doc
  union all select 26, 'office_case', c.id, c.ref, c.title, 'Get the proof of delivery', c.due_at, c.opened_at from c cross join me where c.kind = 'letter_out' and c.state = 'outside' and me.doc
  union all select 14, 'office_case', c.id, c.ref, c.title, 'Report the result of your trip', c.due_at, c.opened_at from c where c.kind = 'travel' and c.state = 'open' and c.person_id = m and (c.details ->> 'ends_on')::date <= app.business_date()
  union all select 15, 'office_case', c.id, c.ref, c.title, 'Check the result and the money of a trip', c.due_at, c.opened_at from c cross join me where c.kind = 'travel' and c.state = 'check' and c.person_id <> m and (app.supervisor_of(c.person_id) = m or (me.acc and (c.details ->> 'cost')::numeric > 0))
  union all select 16, 'office_case', c.id, c.ref, c.title, 'Hand out supplies or start a purchase', c.due_at, c.opened_at from c where c.kind = 'supplies' and c.state = 'open' and c.owner_id = m
  union all select 13, 'office_case', c.id, c.ref, c.title, case c.kind when 'supplies' then 'Confirm what you received' when 'support' then 'Check the solution' else 'Check the result' end, null, c.opened_at from c where c.kind in ('supplies', 'support', 'errand') and c.state = 'check' and c.requester_id = m
  union all select case when (c.details ->> 'stops_work')::boolean or c.details ->> 'type' = 'security' then 4 else 17 end, 'office_case', c.id, c.ref, c.title, 'Help with an IT request', c.due_at, c.opened_at from c where c.kind = 'support' and c.owner_id = m and (c.state = 'open' or (c.state = 'outside' and c.next_check_at < now() + interval '1 day'))
  union all select 15, 'office_case', c.id, c.ref, c.title, case c.state when 'open' then 'Visit an outside office' else 'Follow up with an outside office' end, coalesce(case when c.state = 'outside' then c.next_check_at end, c.due_at), c.opened_at from c where c.kind = 'errand' and c.owner_id = m and c.state in ('open', 'outside')
  union all select 15, 'office_case', c.id, c.ref, c.title, 'Do a regular duty', c.due_at, c.opened_at from c where c.kind = 'duty' and c.state = 'open' and c.owner_id = m
  union all select 16, 'office_case', c.id, c.ref, c.title, 'Confirm a regular duty', c.due_at, c.opened_at from c join public.processes p on p.id = c.process_id cross join me where c.kind = 'duty' and c.state = 'check' and (p.owner_id = m or (p.owner_id is null and me.mgt)) and c.owner_id is distinct from m
  union all select 18, 'staff_paper', s.id, s.ref, s.title, case s.state when 'returned' then 'Correct a paper for your staff file' else 'Bring a paper for your staff file' end, s.due_on::timestamptz, s.created_at from public.staff_papers s where s.person_id = m and s.state in ('missing', 'returned')
  union all select 17, 'staff_paper', s.id, s.ref, app.person_name(s.person_id), 'Check a staff paper', null, s.created_at from public.staff_papers s cross join me where s.state = 'submitted' and me.mgt and m not in (s.person_id, s.added_by)
  union all select 14, 'leave_type', t.id, t.code, t.name, 'Confirm a leave rule', null, t.created_at from public.leave_types t cross join me where t.state = 'proposed' and me.mgt and t.proposed_by <> m
  union all select 16, 'office_schedule', s.id, s.ref, s.title, 'Confirm a regular duty plan', null, s.created_at from public.office_schedules s join public.processes p on p.id = s.process_id cross join me where s.state = 'proposed' and (p.owner_id = m or (p.owner_id is null and me.mgt))
$$;

alter function public.my_work() set schema app;
alter function app.my_work() rename to my_work_reports;
create or replace function public.my_work()
returns jsonb language plpgsql stable security definer set search_path = '' as $$
declare v jsonb := app.my_work_reports(); m uuid := app.current_person_id(); v_more jsonb;
begin
  if m is null then return v; end if;
  select coalesce(jsonb_agg(jsonb_build_object('kind', 'office', 'rank', n.rank, 'type', n.type, 'id', n.id, 'ref', n.ref, 'title', n.title, 'action', n.action, 'due_at', n.due_at, 'since', n.since, 'overdue', n.due_at < now())), '[]'::jsonb) into v_more from app.office_next(m) n; if jsonb_array_length(v_more) = 0 then return v; end if;
  return v || jsonb_build_object('next', (select coalesce(jsonb_agg(x order by (x ->> 'rank')::int, x ->> 'due_at' nulls last), '[]'::jsonb) from jsonb_array_elements((v -> 'next') || v_more) x));
end $$;

alter function public.search(text) set schema app;
alter function app.search(text) rename to search_contracts;
create or replace function public.search(p_q text)
returns jsonb language plpgsql stable security definer set search_path = '' as $$
declare v jsonb := app.search_contracts(p_q); m uuid := app.current_person_id(); l text := '%' || replace(replace(btrim(coalesce(p_q, '')), '%', ''), '_', '') || '%';
begin
  return v || jsonb_build_object('office', case when m is null or length(btrim(coalesce(p_q, ''))) < 2 then '[]'::jsonb else (select coalesce(jsonb_agg(jsonb_build_object('type', 'office_case', 'id', c.id, 'ref', c.ref, 'title', c.title, 'state', c.state) order by c.opened_at desc), '[]'::jsonb) from public.office_cases c where (c.ref ilike l or c.title ilike l or (c.kind in ('letter_in', 'letter_out') and (c.details ->> 'sender' ilike l or c.details ->> 'recipient' ilike l or c.details ->> 'their_ref' ilike l))) and app.can_read_office(m, c.id)) end);
end $$;

-- ---------------------------------------------------------------------------------------------
-- Pages
-- ---------------------------------------------------------------------------------------------
create or replace function app.office_brief(c public.office_cases)
returns jsonb language sql stable security definer set search_path = '' as $$
  select jsonb_build_object('id', c.id, 'ref', c.ref, 'kind', c.kind, 'title', c.title, 'state', c.state, 'owner', app.person_name(c.owner_id), 'due_at', case when c.closed_at is null then c.due_at end, 'overdue', c.closed_at is null and c.due_at < now(), 'step', app.office_step(c), 'opened_at', c.opened_at, 'closed_at', c.closed_at, 'outcome', c.outcome)
$$;
create or replace function app.office_can(m uuid)
returns jsonb language sql stable security definer set search_path = '' as $$
  select jsonb_build_object('mgt', app.person_has_role(m, 'MGT'), 'lead', app.stock_role(m, 'LEAD'), 'doc', app.stock_role(m, 'DOC'), 'store', app.stock_role(m, 'STORE'), 'it', app.person_has_role(m, 'IT'), 'acc', app.stock_role(m, 'ACC'), 'rev', app.stock_role(m, 'REV'), 'proc', app.stock_role(m, 'PROC'), 'process', exists (select 1 from public.processes where is_active and m in (owner_id, backup_id)), 'team', exists (select 1 from public.office_staff where supervisor_id = m))
$$;
create or replace function app.office_balances(p_person uuid)
returns jsonb language sql stable security definer set search_path = '' as $$
  select coalesce(jsonb_agg(jsonb_build_object('type_id', t.id, 'code', t.code, 'name', t.name, 'unit', t.unit) || app.leave_balance(p_person, t.code) order by t.name), '[]'::jsonb) from public.leave_types t where t.state = 'active' and t.needs_balance
$$;
-- Absences as everybody may see them: who and when. Not why.
create or replace function app.office_away(p_from date, p_to date)
returns table (person_id uuid, name text, starts_on date, ends_on date, part text, case_id uuid)
language sql stable security definer set search_path = '' as $$
  select l.person_id, app.person_name(l.person_id), l.starts_on, l.ends_on, l.part, c.id from public.leave_records l join public.office_cases c on c.id = l.case_id where c.state not in ('refused', 'cancelled', 'draft') and (l.approved_at is not null or l.urgent) and l.starts_on <= p_to and coalesce(l.ends_on, 'infinity') >= p_from
$$;

create or replace function public.office_home()
returns jsonb language plpgsql stable security definer set search_path = '' as $$
declare m uuid := app.current_person_id(); d date := app.business_date();
begin
  if m is null then return null; end if;
  return jsonb_build_object('can', app.office_can(m), 'balances', app.office_balances(m),
    'types', (select coalesce(jsonb_agg(jsonb_build_object('value', id, 'label', name, 'unit', unit, 'half_days', half_days, 'needs_paper', needs_paper, 'balance', needs_balance) order by name), '[]'::jsonb) from public.leave_types where state = 'active'),
    'next', (select coalesce(jsonb_agg(to_jsonb(n) order by n.rank, n.due_at nulls last), '[]'::jsonb) from app.office_next(m) n),
    'mine', (select coalesce(jsonb_agg(app.office_brief(c) order by c.opened_at desc), '[]'::jsonb) from public.office_cases c where c.closed_at is null and m in (c.requester_id, c.person_id) and app.can_read_office(m, c.id)),
    'away', (select coalesce(jsonb_agg(jsonb_build_object('name', a.name, 'starts_on', a.starts_on, 'ends_on', a.ends_on, 'part', a.part, 'cover', (select string_agg(distinct app.person_name(v.person_id), ', ') from public.office_covers v where v.case_id = a.case_id and v.accepted_at is not null)) order by a.starts_on, a.name), '[]'::jsonb) from app.office_away(d, d + 13) a),
    'open_cover', (select coalesce(jsonb_agg(app.office_brief(c) || jsonb_build_object('uncovered', n) order by c.opened_at), '[]'::jsonb) from public.office_cases c cross join lateral (select app.cover_open(c.id) n) x where c.kind in ('leave', 'travel', 'transfer', 'departure') and c.state = 'open' and x.n > 0 and app.office_reach(m, c) = 'whole' and c.person_id <> m),
    'counts', (select coalesce(jsonb_object_agg(kind, n), '{}'::jsonb) from (select c.kind, count(*) n from public.office_cases c where c.closed_at is null and app.office_reach(m, c) in ('whole', 'part') group by 1) z));
end $$;

create or replace function public.office_list(p_kinds text[], p_closed boolean default false)
returns jsonb language sql stable security definer set search_path = '' as $$
  select coalesce(jsonb_agg(app.office_brief(c) order by case when p_closed then c.closed_at end desc, c.due_at nulls last, c.opened_at desc), '[]'::jsonb) from (select * from public.office_cases x where x.kind = any (p_kinds) and (x.closed_at is not null) = p_closed and app.office_reach(app.current_person_id(), x) in ('whole', 'part', 'own') order by x.opened_at desc limit 300) c
$$;

create or replace function public.office_calendar(p_from date, p_to date)
returns jsonb language plpgsql stable security definer set search_path = '' as $$
declare m uuid := app.current_person_id(); b date := least(p_to, p_from + 92); f timestamptz := p_from::timestamp at time zone 'Africa/Addis_Ababa'; z timestamptz := (least(p_to, p_from + 92) + 1)::timestamp at time zone 'Africa/Addis_Ababa';
begin
  if m is null then return '[]'::jsonb; end if;
  return (select coalesce(jsonb_agg(x order by x ->> 'day', x ->> 'at' nulls first, x ->> 'title'), '[]'::jsonb) from (
    select jsonb_build_object('kind', 'meeting', 'day', app.business_date((c.details ->> 'at')::timestamptz), 'at', c.details ->> 'at', 'until', c.details ->> 'until', 'title', c.title, 'note', c.details ->> 'place', 'type', 'office_case', 'id', c.id) x from public.office_cases c where c.kind = 'meeting' and c.state <> 'cancelled' and (c.details ->> 'at')::timestamptz between f and z and app.can_read_office(m, c.id)
    union all select jsonb_build_object('kind', 'holiday', 'day', x, 'title', coalesce(k.holiday_names ->> x::text, 'Office closed')) from public.calendars k, unnest(k.holidays) x where k.is_default and x between p_from and b
    union all select jsonb_build_object('kind', 'away', 'day', greatest(a.starts_on, p_from), 'last_day', a.ends_on, 'title', a.name || ' is away', 'note', case a.part when 'morning' then 'Morning' when 'afternoon' then 'Afternoon' when 'hours' then 'Some hours' end) || case when app.can_read_office(m, a.case_id) then jsonb_build_object('type', 'office_case', 'id', a.case_id) else '{}'::jsonb end from app.office_away(p_from, b) a
    union all select jsonb_build_object('kind', 'trip', 'day', greatest((c.details ->> 'starts_on')::date, p_from), 'last_day', c.details ->> 'ends_on', 'title', app.person_name(c.person_id) || ' travels', 'note', c.details ->> 'destination', 'type', 'office_case', 'id', c.id) from public.office_cases c where c.kind = 'travel' and c.state in ('open', 'check', 'done') and (c.details ->> 'starts_on')::date <= b and (c.details ->> 'ends_on')::date >= p_from and app.can_read_office(m, c.id)
    union all select jsonb_build_object('kind', 'visit', 'day', app.business_date(v.scheduled_at), 'at', v.scheduled_at, 'title', v.office, 'note', v.purpose, 'type', 'renewal_case', 'id', v.case_id) from public.renewal_visits v join public.renewal_cases k on k.id = v.case_id where v.state = 'planned' and v.scheduled_at between f and z and app.person_can_read_renewal(m, k.renewal_id)
    union all select jsonb_build_object('kind', 'follow_up', 'day', app.business_date(c.next_check_at), 'at', c.next_check_at, 'title', c.title, 'note', app.office_step(c), 'type', 'office_case', 'id', c.id) from public.office_cases c where c.closed_at is null and c.owner_id = m and c.next_check_at between f and z
    union all select jsonb_build_object('kind', 'due', 'day', app.business_date(c.due_at), 'at', c.due_at, 'title', c.title, 'note', app.office_step(c), 'type', 'office_case', 'id', c.id) from public.office_cases c where c.closed_at is null and c.kind not in ('meeting', 'notice') and c.owner_id = m and c.due_at between f and z
    union all select jsonb_build_object('kind', 'due', 'day', app.business_date(t.due_at), 'at', t.due_at, 'title', t.title, 'note', 'Work due', 'type', 'task', 'id', t.id) from public.tasks t where t.owner_id = m and t.due_at between f and z and t.state in ('assigned', 'ready', 'active', 'blocked', 'correction')
    union all select jsonb_build_object('kind', 'duty', 'day', d, 'title', s.title, 'note', app.person_name(s.owner_id)) from public.office_schedules s, lateral app.schedule_dates(s, p_from, b) d where s.state = 'active' and m in (s.owner_id, s.backup_id) and not exists (select 1 from public.office_cases c where c.occurrence = 'schedule:' || s.id::text || ':' || d::text)) q);
end $$;

create or replace function public.get_office_case(p_id uuid)
returns jsonb language plpgsql stable security definer set search_path = '' as $$
declare m uuid := app.current_person_id(); c public.office_cases; v text; p boolean; j jsonb; l public.leave_records; v_whole boolean; v_ids uuid[]; r public.processes; o public.office_cases;
begin
  select * into c from public.office_cases where id = p_id; v := app.office_reach(m, c); if v is null then return null; end if; p := coalesce(app.office_private(m, c), false); v_whole := v = 'whole'; select * into r from public.processes where id = c.process_id;
  j := app.office_brief(c) || jsonb_build_object('reach', v, 'me', m, 'next_check_at', c.next_check_at, 'project', (select jsonb_build_object('id', x.id, 'name', x.name) from public.projects x where x.id = c.project_id and app.person_can_read_project(m, x.id)), 'process', r.name, 'person_id', c.person_id, 'person', app.person_name(c.person_id), 'requester', app.person_name(c.requester_id), 'requester_id', c.requester_id, 'owner_id', c.owner_id, 'backup_id', c.backup_id, 'backup', app.person_name(c.backup_id), 'division', (select name from public.divisions where id = c.division_id), 'division_id', c.division_id,
    'can', app.office_can(m) || jsonb_build_object('leads', app.office_leads(m, c), 'owner', m = c.owner_id, 'backup', coalesce(m = c.backup_id, false), 'requester', coalesce(m = c.requester_id, false), 'subject', coalesce(m = c.person_id, false), 'supervises', coalesce(app.supervises(m, c.person_id), false), 'process_owner', coalesce(m = r.owner_id, false)),
    'parent', (select app.office_brief(x) from public.office_cases x where x.id = c.parent_id and app.can_read_office(m, x.id)), 'children', (select coalesce(jsonb_agg(app.office_brief(x)), '[]'::jsonb) from public.office_cases x where x.parent_id = c.id and app.can_read_office(m, x.id)));
  if v = 'cover' then return j || jsonb_build_object('covers', (select coalesce(jsonb_agg(jsonb_build_object('id', x.id, 'ref', x.ref, 'title', x.title, 'note', x.note, 'accepted_at', x.accepted_at, 'mine', true)), '[]'::jsonb) from public.office_covers x where x.case_id = c.id and x.person_id = m and x.declined_note is null)); end if;
  if v = 'part' and c.kind in ('onboarding', 'departure') then j := j || jsonb_build_object('details', (c.details - 'terms')); elsif v = 'part' and c.kind = 'hiring' then j := j || jsonb_build_object('details', jsonb_build_object('role', c.details -> 'role', 'location', c.details -> 'location')); elsif c.kind = 'departure' and v = 'own' then j := j || jsonb_build_object('details', jsonb_build_object('effective_at', c.details -> 'effective_at')); else j := j || jsonb_build_object('details', c.details); end if;
  if p then j := j || jsonb_build_object('private', c.private); end if;
  select array_agg(x::uuid) into v_ids from (select value #>> '{}' x from jsonb_each(c.details) where key like '%\_id' or key in ('sent_by', 'approved_by')) q where x ~ '^[0-9a-f-]{36}$';
  j := j || jsonb_build_object('names', (select coalesce(jsonb_object_agg(x.id, x.full_name), '{}'::jsonb) from public.people x where x.id = any (v_ids)), 'files', (select coalesce(jsonb_agg(app.doc_brief(f.document_id, f.revision_id) || jsonb_build_object('purpose', f.purpose, 'by', app.person_name(f.added_by), 'at', f.added_at, 'candidate_id', f.candidate_id) order by f.added_at), '[]'::jsonb) from public.office_files f where f.case_id = c.id and app.person_can_read_document(m, f.document_id)),
    'notes', case when v in ('whole', 'own') then (select coalesce(jsonb_agg(jsonb_build_object('id', n.id, 'kind', n.kind, 'text', n.text, 'data', n.data, 'by', app.person_name(n.author_id), 'at', n.happened_at, 'document', case when n.document_id is not null then app.doc_brief(n.document_id) end) order by n.recorded_at desc), '[]'::jsonb) from public.office_notes n where n.case_id = c.id) else '[]'::jsonb end,
    'requests', (select coalesce(jsonb_agg(jsonb_build_object('id', q.id, 'state', q.state, 'action', q.action_code) order by q.requested_at desc), '[]'::jsonb) from public.approval_requests q where q.subject_type = 'office_case' and q.subject_id = c.id and app.can_read_request(q.id)),
    'history', case when p or (v_whole and c.kind not in ('leave', 'hiring', 'onboarding', 'probation', 'transfer', 'departure', 'correction')) then app.history('office_case', c.id) else '[]'::jsonb end);
  if c.kind in ('leave', 'travel', 'transfer', 'departure') and v_whole then j := j || jsonb_build_object('uncovered', app.cover_open(c.id), 'covers', (select coalesce(jsonb_agg(to_jsonb(x) || jsonb_build_object('person', app.person_name(x.person_id), 'readable', coalesce(case x.href_type when 'task' then app.person_can_read_task(m, x.subject_id) when 'office_case' then app.can_read_office(m, x.subject_id) when 'project' then app.person_can_read_project(m, x.subject_id) when 'renewal_case' then app.person_can_read_case(m, 'renewal_case', x.subject_id) when 'stock_issue' then app.can_read_stock('issue', x.subject_id) when 'buy_order' then app.can_read_buy('buy_order', x.subject_id) when 'approval' then app.can_read_request(x.subject_id) end, false)) order by x.settled, x.due_at nulls last, x.ref), '[]'::jsonb) from app.cover_rows(c.id) x where x.held or x.plan is not null)); end if;
  if c.kind in ('onboarding', 'departure') then j := j || jsonb_build_object('tracks', (select coalesce(jsonb_agg(jsonb_build_object('id', t.id, 'code', t.code, 'title', t.title, 'state', t.state, 'note', t.note, 'by', app.person_name(t.decided_by), 'at', t.decided_at, 'mine', app.track_may(m, c, t), 'role', t.role_code, 'waiting_on', case when t.state = 'open' then coalesce((select app.people_names(array_agg(x)) from app.people_with_role(t.role_code) x where t.role_code not in ('LEAD', 'MGT') and x is distinct from c.person_id), case when t.role_code = 'LEAD' then app.person_name(app.supervisor_of(c.person_id)) else 'Management' end) end,
      'blockers', case when v_whole or app.track_may(m, c, t) then app.track_blockers(c, t.code) else '[]'::jsonb end) order by t.sort), '[]'::jsonb) from public.office_tracks t where t.case_id = c.id and v <> 'own' and (v_whole or app.track_may(m, c, t) or t.state <> 'open')),
      'advances', case when app.stock_role(m, 'ACC') and not app.person_is_active(c.person_id) then (select coalesce(jsonb_agg(jsonb_build_object('id', a.id, 'ref', a.ref, 'currency', a.currency, 'balance', app.advance_balance(a.id))), '[]'::jsonb) from public.buy_advances a where a.holder_id = c.person_id and a.state = 'open') else '[]'::jsonb end,
      'person_status', (select status from public.people where id = c.person_id), 'papers', case when v_whole and p then (select coalesce(jsonb_agg(jsonb_build_object('ref', s.ref, 'title', s.title, 'state', s.state)), '[]'::jsonb) from public.staff_papers s where s.person_id = c.person_id) else '[]'::jsonb end); end if;
  if c.kind = 'leave' then select * into l from public.leave_records where case_id = c.id; j := j || jsonb_build_object('leave', to_jsonb(l) - 'type_id' || jsonb_build_object('substitute', app.person_name(l.substitute_id)) || case when p then jsonb_build_object('type_id', l.type_id, 'type', (select name from public.leave_types where id = l.type_id), 'unit', (select unit from public.leave_types where id = l.type_id), 'balance', (select app.leave_balance(l.person_id, code) || jsonb_build_object('unit', unit, 'needed', needs_balance) from public.leave_types where id = l.type_id)) else '{}'::jsonb end,
      'types', case when m = c.person_id then (select coalesce(jsonb_agg(jsonb_build_object('value', id, 'label', name) order by name), '[]'::jsonb) from public.leave_types where state = 'active') else '[]'::jsonb end); end if;
  if c.kind = 'hiring' then j := j || jsonb_build_object('candidates', (select coalesce(jsonb_agg(jsonb_build_object('id', k.id, 'ref', k.ref, 'name', k.name, 'stage', k.stage, 'reason', case when v_whole then k.reason end, 'contact', case when v_whole then k.contact end, 'source', k.source, 'private_note', case when p then k.private_note end, 'person_id', case when v_whole then k.person_id end, 'interviews', (select coalesce(jsonb_agg(jsonb_build_object('id', i.id, 'person', app.person_name(i.interviewer_id), 'mine', i.interviewer_id = m, 'at', i.at, 'place', i.place, 'criteria', i.criteria, 'advice', i.advice, 'feedback', i.feedback, 'answered_at', i.answered_at) order by i.at), '[]'::jsonb) from public.office_interviews i where i.candidate_id = k.id and i.cancelled_at is null and (v_whole or i.interviewer_id = m))) order by k.created_at), '[]'::jsonb) from public.office_candidates k where k.case_id = c.id and (v_whole or exists (select 1 from public.office_interviews i where i.candidate_id = k.id and i.interviewer_id = m and i.cancelled_at is null)))); end if;
  if c.kind = 'meeting' then j := j || jsonb_build_object('attendees', (select jsonb_agg(jsonb_build_object('id', a.person_id, 'name', app.person_name(a.person_id), 'answer', a.answer, 'note', a.note, 'present', a.present) order by app.person_name(a.person_id)) from public.office_attendees a where a.case_id = c.id), 'tasks', (select coalesce(jsonb_agg(jsonb_build_object('id', t.id, 'ref', t.ref, 'title', t.title, 'state', t.state, 'readable', app.person_can_read_task(m, t.id))), '[]'::jsonb) from jsonb_array_elements(coalesce(c.details -> 'tasks', '[]'::jsonb)) x join public.tasks t on t.id = (x ->> 'task_id')::uuid)); end if;
  if c.kind = 'notice' then select * into o from public.office_cases where id = (c.details ->> 'replaces_id')::uuid; j := j || jsonb_build_object('receipt', (select to_jsonb(x) from public.office_receipts x where x.case_id = c.id and x.person_id = m), 'replaces', o.ref, 'receipts', case when app.office_leads(m, c) or app.stock_role(m, 'DOC') then (select coalesce(jsonb_agg(jsonb_build_object('person_id', x.person_id, 'name', app.person_name(x.person_id), 'at', x.acknowledged_at, 'withdrawn', x.withdrawn_at is not null, 'due_at', x.due_at, 'question', x.question, 'answer', x.answer) order by x.acknowledged_at nulls first, app.person_name(x.person_id)), '[]'::jsonb) from public.office_receipts x where x.case_id = c.id) else '[]'::jsonb end); end if;
  if c.kind = 'travel' then j := j || jsonb_build_object('money', (select coalesce(jsonb_agg(z.x), '[]'::jsonb) from (select jsonb_build_object('type', 'buy_payment', 'id', (select y.id from public.buy_payments y where y.advance_id = a.id limit 1), 'ref', a.ref, 'text', 'Advance ' || a.currency || ' ' || to_char(a.amount, 'FM999,999,999,990.00') || ', ' || to_char(app.advance_balance(a.id), 'FM999,999,999,990.00') || ' open', 'settled', a.state <> 'open') x from public.office_travel_money w join public.buy_advances a on a.id = w.advance_id where w.case_id = c.id union all select jsonb_build_object('type', 'buy_settlement', 'id', s.id, 'ref', s.ref, 'text', 'Expense ' || s.currency || ' ' || to_char(s.amount, 'FM999,999,999,990.00'), 'settled', s.state = 'verified') from public.office_travel_money w join public.buy_settlements s on s.id = w.settlement_id where w.case_id = c.id) z),
      'choices', case when m = c.person_id or app.stock_role(m, 'ACC') then (select coalesce(jsonb_agg(z.x), '[]'::jsonb) from (select jsonb_build_object('value', 'a:' || a.id, 'label', 'Advance ' || a.ref || ', ' || a.currency || ' ' || to_char(a.amount, 'FM999,999,999,990.00')) x from public.buy_advances a where a.holder_id = c.person_id and not exists (select 1 from public.office_travel_money w where w.advance_id = a.id) union all select jsonb_build_object('value', 's:' || s.id, 'label', 'Expense ' || s.ref || ', ' || s.currency || ' ' || to_char(s.amount, 'FM999,999,999,990.00')) from public.buy_settlements s where s.person_id = c.person_id and s.advance_id is null and not exists (select 1 from public.office_travel_money w where w.settlement_id = s.id)) z) else '[]'::jsonb end); end if;
  if c.kind = 'supplies' then j := j || jsonb_build_object('item', (select name from public.stock_items where id = (c.details ->> 'item_id')::uuid), 'issue_ref', (select ref from public.stock_issues where id = (c.details ->> 'issue_id')::uuid), 'free', case when app.stock_role(m, 'STORE') then (select coalesce(jsonb_agg(jsonb_build_object('location', w.name, 'free', w.f)), '[]'::jsonb) from (select x.name, app.stock_free((c.details ->> 'item_id')::uuid, x.id) f from public.stock_locations x where x.is_active and c.details ? 'item_id') w where w.f > 0) else '[]'::jsonb end,
      'batches', case when app.stock_role(m, 'STORE') then (select coalesce(jsonb_agg(jsonb_build_object('value', x.location_id || ':' || b.id, 'label', i.name || ', ' || b.ref || ', ' || w.name || ', ' || app.qty_text(x.quantity, i.unit)) order by (b.item_id = (c.details ->> 'item_id')::uuid) desc nulls last, i.name), '[]'::jsonb) from public.stock_balances x join public.stock_batches b on b.id = x.batch_id join public.stock_items i on i.id = b.item_id join public.stock_locations w on w.id = x.location_id where x.status = 'accepted' and x.quantity > 0 and w.project_id is null and (not c.details ? 'item_id' or b.item_id = (c.details ->> 'item_id')::uuid)) else '[]'::jsonb end, 'waiting', (select case when (c.details ? 'issue_id') then app.issue_out((c.details ->> 'issue_id')::uuid, 'transit') end)); end if;
  if c.kind = 'errand' then j := j || jsonb_build_object('trips', (select coalesce(jsonb_agg(jsonb_build_object('id', t.id, 'ref', t.ref, 'office', t.office, 'at', t.at, 'by', app.person_name(t.person_id), 'outcome', s.outcome, 'share', s.amount, 'total', x.amount, 'currency', x.currency, 'expense', x.ref, 'expense_state', x.state, 'cases', (select count(*) from public.office_trip_shares z where z.trip_id = t.id)) order by t.at desc), '[]'::jsonb) from public.office_trip_shares s join public.office_trips t on t.id = s.trip_id left join public.buy_settlements x on x.id = t.settlement_id where s.case_id = c.id), 'spent', (select coalesce(sum(s.amount), 0) from public.office_trip_shares s join public.office_trips t on t.id = s.trip_id join public.buy_settlements x on x.id = t.settlement_id and x.state <> 'refused' where s.case_id = c.id)); end if;
  if c.kind in ('errand') and app.stock_role(m, 'PROC') then j := j || public.office_visit_choices(); end if;
  return j;
end $$;

create or replace function public.office_visit_choices()
returns jsonb language sql stable security definer set search_path = '' as $$
  select jsonb_build_object('visit_cases', (select coalesce(jsonb_agg(z.x), '[]'::jsonb) from (select jsonb_build_object('value', c.id, 'label', c.ref || ' ' || c.title) x from public.office_cases c where c.kind = 'errand' and c.closed_at is null and app.current_person_id() in (c.owner_id, c.backup_id) union all select jsonb_build_object('value', k.id, 'label', k.ref || ' ' || r.title) from public.renewal_cases k join public.renewals r on r.id = k.renewal_id where k.closed_at is null and k.processor_id = app.current_person_id()) z),
    'my_advances', (select coalesce(jsonb_agg(jsonb_build_object('value', a.id, 'label', a.ref || ', ' || a.currency || ' ' || to_char(app.advance_balance(a.id), 'FM999,999,999,990.00') || ' left')), '[]'::jsonb) from public.buy_advances a where a.holder_id = app.current_person_id() and a.state = 'open'))
$$;

-- which cases of a report may this reader open
create or replace function public.office_readable(p_ids uuid[])
returns uuid[] language sql stable security definer set search_path = '' as $$ select coalesce(array_agg(x), '{}') from unnest(p_ids) x where app.can_read_office(app.current_person_id(), x) $$;

create or replace function app.paper_brief(s public.staff_papers)
returns jsonb language sql stable security definer set search_path = '' as $$
  select jsonb_build_object('id', s.id, 'ref', s.ref, 'kind', s.kind, 'title', s.title, 'state', s.state, 'due_on', s.due_on, 'expires_on', s.expires_on, 'notice_days', s.notice_days, 'basis', s.basis, 'note', s.note, 'verified_by', app.person_name(s.verified_by), 'verified_at', s.verified_at, 'mine', s.added_by = app.current_person_id(), 'document', case when s.document_id is not null then app.doc_brief(s.document_id, s.revision_id) end)
$$;
create or replace function public.office_staff_file(p_person uuid)
returns jsonb language plpgsql stable security definer set search_path = '' as $$
declare m uuid := app.current_person_id(); pe public.people; s public.office_staff; v_full boolean; v_mgt boolean := app.person_has_role(m, 'MGT');
begin
  select * into pe from public.people where id = p_person and not is_service_account; v_full := v_mgt or m = pe.id; if pe.id is null or m is null or not (v_full or app.supervises(m, pe.id)) then return null; end if; select * into s from public.office_staff where person_id = pe.id;
  return jsonb_build_object('id', pe.id, 'ref', pe.employee_ref, 'name', pe.full_name, 'status', pe.status, 'job_title', pe.job_title, 'phone', case when v_full then pe.phone end, 'email', case when v_full then pe.email end, 'division', (select name from public.divisions where id = pe.primary_division_id), 'division_id', pe.primary_division_id, 'location', s.location, 'starts_on', s.starts_on, 'started_on', s.started_on, 'ended_at', s.ended_at, 'access_ends_at', pe.access_ends_at, 'supervisor_id', s.supervisor_id, 'supervisor', app.person_name(app.supervisor_of(pe.id)), 'me', m = pe.id, 'can', app.office_can(m), 'full', v_full,
    'roles', (select coalesce(jsonb_agg(jsonb_build_object('role', r.role_code, 'scope', r.scope_type, 'name', coalesce((select name from public.projects where id = r.project_id), (select name from public.divisions where id = r.division_id), (select name from public.processes where id = r.process_id)), 'until', r.valid_until)), '[]'::jsonb) from public.role_assignments r where r.person_id = pe.id and r.revoked_at is null and (r.valid_until is null or r.valid_until > now())),
    'papers', case when v_full then (select coalesce(jsonb_agg(app.paper_brief(x) order by case x.state when 'returned' then 0 when 'missing' then 1 when 'submitted' then 2 when 'verified' then 3 else 4 end, x.created_at desc), '[]'::jsonb) from public.staff_papers x where x.person_id = pe.id) end,
    'balances', case when v_full then app.office_balances(pe.id) end, 'moves', case when v_full then (select coalesce(jsonb_agg(jsonb_build_object('at', x.posted_at, 'on', x.effective_on, 'type', x.type_code, 'unit', x.unit, 'kind', x.kind, 'amount', x.amount, 'basis', x.basis, 'by', app.person_name(x.actor_id)) order by x.id desc), '[]'::jsonb) from (select * from public.leave_moves where person_id = pe.id order by id desc limit 100) x) end,
    'cases', (select coalesce(jsonb_agg(app.office_brief(c) order by c.opened_at desc), '[]'::jsonb) from public.office_cases c where c.person_id = pe.id and app.office_reach(m, c) in ('whole', 'own')), 'duties', case when v_mgt or m = pe.id or app.supervises(m, pe.id) then (select coalesce(jsonb_agg(jsonb_build_object('kind', d.kind, 'ref', d.ref, 'title', d.title, 'due_at', d.due_at) order by d.due_at nulls last), '[]'::jsonb) from app.duties_of(pe.id) d) end,
    'types', case when v_mgt then (select coalesce(jsonb_agg(jsonb_build_object('value', code, 'label', name || ' (' || unit || 's)') order by name), '[]'::jsonb) from public.leave_types where state = 'active' and needs_balance) else '[]'::jsonb end);
end $$;
create or replace function public.staff_paper_person(p_id uuid)
returns uuid language sql stable security definer set search_path = '' as $$ select person_id from public.staff_papers where id = p_id and (person_id = app.current_person_id() or app.i_manage()) $$;

create or replace function public.office_people()
returns jsonb language plpgsql stable security definer set search_path = '' as $$
declare m uuid := app.current_person_id(); v_mgt boolean := app.person_has_role(m, 'MGT');
begin
  if m is null then return '[]'::jsonb; end if;
  return (select coalesce(jsonb_agg(jsonb_build_object('id', p.id, 'ref', p.employee_ref, 'name', p.full_name, 'status', p.status, 'job_title', p.job_title, 'division', (select name from public.divisions where id = p.primary_division_id), 'supervisor', app.person_name(app.supervisor_of(p.id)), 'away', app.is_away(p.id), 'missing', case when v_mgt then (select count(*) from public.staff_papers s where s.person_id = p.id and s.state in ('missing', 'returned')) end, 'to_check', case when v_mgt then (select count(*) from public.staff_papers s where s.person_id = p.id and s.state = 'submitted') end) order by p.status = 'departed', p.full_name), '[]'::jsonb) from public.people p where not p.is_service_account and (v_mgt or app.supervises(m, p.id)));
end $$;

create or replace function public.office_setup()
returns jsonb language plpgsql stable security definer set search_path = '' as $$
declare m uuid := app.current_person_id(); v_mgt boolean := app.person_has_role(m, 'MGT');
begin
  if m is null or not (v_mgt or exists (select 1 from public.processes where m in (owner_id, backup_id))) then return null; end if;
  return jsonb_build_object('can', app.office_can(m), 'types', case when v_mgt then (select coalesce(jsonb_agg(to_jsonb(t) || jsonb_build_object('proposed_name', app.person_name(t.proposed_by), 'mine', t.proposed_by = m, 'document', case when t.document_id is not null then app.doc_brief(t.document_id) end) order by t.state = 'replaced', t.name, t.version desc), '[]'::jsonb) from public.leave_types t where t.state <> 'refused') else '[]'::jsonb end,
    'holidays', (select coalesce(jsonb_agg(jsonb_build_object('day', x, 'name', k.holiday_names ->> x::text) order by x), '[]'::jsonb) from public.calendars k, unnest(k.holidays) x where k.is_default and x >= app.business_date()),
    'schedules', (select coalesce(jsonb_agg(to_jsonb(s) || jsonb_build_object('process', p.name, 'owner', app.person_name(s.owner_id), 'backup', app.person_name(s.backup_id), 'decide', v_mgt or p.owner_id = m, 'next', (select min(d) from app.schedule_dates(s, app.business_date(), app.business_date() + 400) d)) order by s.state = 'stopped', s.title), '[]'::jsonb) from public.office_schedules s join public.processes p on p.id = s.process_id where v_mgt or m in (p.owner_id, p.backup_id)),
    'processes', (select coalesce(jsonb_agg(to_jsonb(p) || jsonb_build_object('owner', app.person_name(p.owner_id), 'backup', app.person_name(p.backup_id), 'mine', v_mgt or m in (p.owner_id, p.backup_id)) order by p.name), '[]'::jsonb) from public.processes p where p.is_active and (v_mgt or m in (p.owner_id, p.backup_id))));
end $$;

-- ---------------------------------------------------------------------------------------------
-- Catalogue, row level security and privileges
-- ---------------------------------------------------------------------------------------------
insert into public.actions (code, title, matrix, initiator, decision, control, maker_may_decide, implemented, source_ref) values
  ('VA02', 'Correct a staff record', 'office', 'Employee', 'MGT', 'Keep the earlier value and the reason.', false, true, 'Vol 09 VA02'),
  ('VA06', 'Approve leave', 'office', 'Employee', 'Supervisor / MGT', 'Check overlap and balance again when the decision is recorded. Leave gives nobody else a decision right.', false, true, 'Vol 09 VA06'),
  ('VA07', 'Move an employee', 'office', 'LEAD', 'LEAD + LEAD / MGT', 'Both leads confirm the handover. Old division rights end on the day of the move.', false, true, 'Vol 09 VA07'),
  ('VA13', 'Issue a notice', 'office', 'DOC / LEAD', 'Issuer', 'Confirming receipt is not agreement and not completion.', false, true, 'Vol 09 VA13'),
  ('VA14', 'Release a letter', 'office', 'Author', 'SIGN / PM / supervisor', 'Release the exact revision. Delivery needs its own proof.', false, true, 'Vol 09 VA14'),
  ('VA21', 'Approve an extra cost', 'office', 'PROC', 'FIN', 'State the first limit, the extra amount and the reason.', false, true, 'Vol 09 VA21'),
  ('VA23', 'Approve a trip', 'office', 'Employee', 'Supervisor + FIN', 'The trip closes after its result and its money are checked.', false, true, 'Vol 09 VA23'),
  ('VA26', 'Confirm a departure', 'office', 'LEAD', 'MGT', 'Access ends on time. Open property and money keep the clearance open, not the access.', false, true, 'Vol 09 VA26'),
  ('VA27', 'Approve a company rule', 'office', 'DOC', 'MGT', 'A new version keeps earlier confirmations and asks again where needed.', false, true, 'Vol 09 VA27'),
  ('VA28', 'Approve a new position', 'office', 'LEAD', 'MGT', 'People select. Record the reason. An appointment gives no access by itself.', false, true, 'Vol 09 VA28') on conflict (code) do nothing;
update public.form_definitions set entry_mode = 'native', native_path = case id when 'VA02' then '/office/people/me' when 'VA03' then '/office/people/me' when 'VA04' then '/office?view=people' when 'VA06' then '/office?view=leave' when 'VA11' then '/office?view=meetings' when 'VA12' then '/office?view=meetings' when 'VA13' then '/office?view=letters' when 'VA14' then '/office?view=letters' when 'VA15' then '/office?view=letters' when 'VA16' then '/office/calendar' when 'VA20' then '/office?view=services' when 'VA21' then '/purchasing' when 'VA22' then '/stock' when 'VA23' then '/office?view=services' when 'VA24' then '/documents' when 'VA26' then '/office?view=people' when 'VA27' then '/office?view=letters' when 'VA28' then '/office?view=people' when 'VA30' then '/office?view=services&kind=duty' end
  where id in ('VA02', 'VA03', 'VA04', 'VA06', 'VA11', 'VA12', 'VA13', 'VA14', 'VA15', 'VA16', 'VA20', 'VA21', 'VA22', 'VA23', 'VA24', 'VA26', 'VA27', 'VA28', 'VA30');

do $$
declare t text; f record;
begin
  foreach t in array array['office_staff', 'office_cases', 'office_files', 'office_notes', 'office_tracks', 'office_covers', 'leave_types', 'leave_moves', 'leave_records', 'office_candidates', 'office_interviews', 'staff_papers', 'office_attendees', 'office_receipts', 'office_travel_money', 'office_trips', 'office_trip_shares', 'office_schedules'] loop
    execute format('alter table public.%I enable row level security', t); execute format('revoke all on public.%I from public, anon, authenticated, service_role', t); execute format('grant select on public.%I to service_role', t);
  end loop;
  for f in select p.oid::regprocedure as sig from pg_proc p join pg_namespace n on n.oid = p.pronamespace where n.nspname in ('app', 'public')
              and (p.proacl is null or exists (select 1 from aclexplode(p.proacl) a where a.grantee = 0) or (n.nspname = 'app' and p.proname in ('op_advance_check_core', 'op_person_set_status_core', 'apply_approval_contracts', 'apply_rejection_contracts', 'can_read_request_contracts', 'person_can_read_document_reports', 'fire_timer_contracts', 'process_queue_tasks', 'report_census_tasks', 'build_case_report_tasks', 'person_can_read_case_tasks', 'can_open_tasks', 'my_work_reports', 'search_contracts'))) loop
    execute 'revoke all on function ' || f.sig || ' from public, anon, authenticated, service_role';
  end loop;
  for f in select p.oid::regprocedure as sig from pg_proc p join pg_namespace n on n.oid = p.pronamespace where n.nspname = 'public' and p.proname in ('office_home', 'office_list', 'office_calendar', 'get_office_case', 'office_readable', 'office_visit_choices', 'office_staff_file', 'staff_paper_person', 'office_people', 'office_setup', 'my_work', 'search') loop
    execute 'grant execute on function ' || f.sig || ' to authenticated';
  end loop;
  grant execute on function app.can_read_request(uuid), app.i_manage() to authenticated; grant execute on function public.worker_tick() to service_role;
end $$;
