-- 0009 Read API
--
-- Screens read through these functions (and through plain selects filtered by RLS). Each
-- function resolves the caller from the session and returns only what that person may see,
-- together with the next step and the actions currently open to them. The command handler
-- re-checks every action when it is saved, so these hints never authorise anything.

create or replace function app.people_names(p_ids uuid[])
returns text language sql stable security definer set search_path = '' as $$
  select string_agg(full_name, ', ' order by full_name) from public.people where id = any (p_ids)
$$;

create or replace function app.history(p_type text, p_id uuid, p_limit int default 200)
returns jsonb language sql stable security definer set search_path = '' as $$
  select coalesce(jsonb_agg(x order by (x ->> 'seq')::bigint desc), '[]'::jsonb) from (
    select jsonb_build_object('seq', e.seq, 'at', e.occurred_at, 'actor', app.person_name(e.actor_id), 'action', e.action,
             'from', e.from_state, 'to', e.to_state, 'revision', e.revision, 'reason', e.reason,
             'role', e.effective_role, 'on_behalf_of', app.person_name(e.on_behalf_of), 'details', e.details) x
      from public.events e where e.subject_type = p_type and e.subject_id = p_id
     order by e.seq desc limit p_limit) s
$$;

-- ---------------------------------------------------------------------------------------------
-- Who am I
-- ---------------------------------------------------------------------------------------------
create or replace function public.whoami()
returns jsonb language plpgsql stable security definer set search_path = '' as $$
declare v_me uuid := app.current_person_id(); p public.people;
begin
  if v_me is null then
    return jsonb_build_object('person', null,
      'registered', exists (select 1 from public.people where auth_user_id = (select auth.uid())),
      -- the password was right and the code of the authenticator is still missing
      'needs_code', coalesce((select auth.jwt()) ->> 'aal', 'aal1') <> 'aal2'
        and exists (select 1 from auth.mfa_factors f where f.user_id = (select auth.uid()) and f.status::text = 'verified'));
  end if;
  select * into p from public.people where id = v_me;
  return jsonb_build_object(
    'person', jsonb_build_object('id', p.id, 'name', p.full_name, 'email', p.email, 'employee_ref', p.employee_ref,
      'job_title', p.job_title, 'division_id', p.primary_division_id,
      'division', (select name from public.divisions where id = p.primary_division_id)),
    'roles', (select coalesce(jsonb_agg(jsonb_build_object('role', ra.role_code, 'scope_type', ra.scope_type,
                'division_id', ra.division_id, 'project_id', ra.project_id, 'process_id', ra.process_id)), '[]'::jsonb)
                from public.role_assignments ra where ra.person_id = v_me and ra.revoked_at is null
                 and ra.valid_from <= now() and (ra.valid_until is null or ra.valid_until > now())),
    'is_mgt', app.person_has_role(v_me, 'MGT'),
    'is_tec', app.is_authority_holder(v_me, 'TEC'),
    'is_fin', app.is_authority_holder(v_me, 'FIN'),
    'is_lead', exists (select 1 from public.role_assignments ra where ra.person_id = v_me and ra.role_code = 'LEAD'
                 and ra.revoked_at is null and ra.valid_from <= now() and (ra.valid_until is null or ra.valid_until > now())),
    'is_pm', exists (select 1 from public.projects pr where pr.pm_id = v_me
                 and pr.stage not in ('closed', 'unsuccessful', 'terminated')),
    'is_it', app.person_has_role(v_me, 'IT'),
    'is_aud', app.person_has_role(v_me, 'AUD'),
    'two_step', exists (select 1 from auth.mfa_factors f where f.user_id = p.auth_user_id and f.status::text = 'verified'),
    'unread', (select count(*) from public.inbox_items i where i.recipient_id = v_me and i.state = 'open'));
end $$;

-- ---------------------------------------------------------------------------------------------
-- Project next step: one sentence on what happens next and who holds it.
-- ---------------------------------------------------------------------------------------------
create or replace function app.project_next_step(p_project uuid)
returns jsonb language plpgsql stable security definer set search_path = '' as $$
declare
  p public.projects; a public.project_agreements; v_text text; v_holder text; v_open text; v_weight numeric;
  v_missing text; v_pending text;
  function_result jsonb;
begin
  select * into p from public.projects where id = p_project;
  select string_agg(r.action_code, ',') into v_open from public.approval_requests r
   where r.subject_type = 'project' and r.subject_id = p.id and r.state = 'open';
  v_open := coalesce(v_open, '');
  select * into a from public.project_agreements where project_id = p.id and state <> 'superseded';

  if p.stage = 'draft' then v_text := 'Submit the intake so management can review it.'; v_holder := 'initiator';
  elsif p.is_paused then v_text := 'Paused: ' || coalesce(p.pause_reason, 'no reason recorded') || '. Management resumes it.'; v_holder := 'MGT';
  elsif p.duplicate_state = 'review' then v_text := 'Management resolves the possible duplicate.'; v_holder := 'MGT';
  elsif v_open like '%P11%' then v_text := 'Management decides whether to close the pursuit.'; v_holder := 'MGT';
  elsif v_open like '%G15%' then v_text := 'Management decides the termination.'; v_holder := 'MGT';
  elsif p.stage = 'intake' and p.entry_route = 'potential' then
    if v_open like '%P02%' then v_text := 'Management decides pursuit (P02).'; v_holder := 'MGT';
    else v_text := 'Request pursuit (P02): name the owner, the bid deadline and the permitted effort.'; v_holder := 'initiator'; end if;
  elsif p.stage = 'intake' and p.entry_route = 'internal' then
    if v_open like '%P04%' then v_text := 'Management decides the charter (P04).'; v_holder := 'MGT';
    else v_text := 'File the charter (FILE.C15) and request its approval (P04).'; v_holder := 'initiator'; end if;
  elsif (p.stage = 'intake' and p.entry_route = 'direct') or p.stage = 'awarded' then
    if v_open like '%P03%' then v_text := 'Management decides activation (P03).'; v_holder := 'MGT';
    elsif a.id is null then v_text := 'Upload the signed agreement (FILE.A03) and attach it to the project.'; v_holder := 'PM';
    elsif a.state <> 'verified' then
      select string_agg(case check_code when 'identity' then 'identity (PM)' when 'technical' then 'technical scope (TEC)'
                          when 'commercial' then 'commercial terms (FIN)' else 'time and duties (PM)' end, ', ')
        into v_pending from public.agreement_checks where agreement_id = a.id and result <> 'ok';
      v_text := 'Verify the agreement: ' || v_pending || '.'; v_holder := 'verifiers';
    else v_text := 'Request activation (P03).'; v_holder := 'PM'; end if;
  elsif p.stage = 'pursuit' then
    if v_open like '%P03%' then v_text := 'Management decides activation (P03).'; v_holder := 'MGT';
    elsif v_open like '%E05%' then v_text := 'TEC and FIN decide the offer package (E05).'; v_holder := 'TEC+FIN';
    elsif exists (select 1 from public.approval_requests r where r.subject_type = 'project' and r.subject_id = p.id
                    and r.action_code = 'E05' and r.state = 'approved' and r.subject_revision = p.submission_no + 1) then
      v_text := 'Dispatch the approved offer and record the submission (G03).'; v_holder := 'PM';
    else v_text := 'Prepare the technical and financial offer, then request its approval (E05).'; v_holder := 'PM'; end if;
  elsif p.stage = 'submitted' then
    v_text := 'Waiting for the client. Record the award, reopen the bid or close the pursuit.'; v_holder := 'PM';
  elsif p.stage = 'mobilizing' then
    select coalesce(sum(weight), 0) into v_weight from public.work_packages where project_id = p.id and state <> 'cancelled';
    select string_agg(x ->> 'label', ', ') into v_missing
      from jsonb_array_elements(app.project_gate_readiness(p.id, 'G10')) x
     where x ->> 'kind' = 'required' and not (x ->> 'satisfied')::boolean;
    if v_weight <> 100 then v_text := 'Define the work packages. Their weights must total 100% (now ' || v_weight || '%).';
    elsif not exists (select 1 from public.work_packages where project_id = p.id and state = 'released') then
      v_text := 'Release the first authorised work package.';
    elsif v_missing is not null then v_text := 'File the records required to start: ' || v_missing || '.';
    else v_text := 'Start execution (G10).'; end if;
    v_holder := 'PM';
  elsif p.stage = 'executing' then
    v_text := 'Deliver the released packages. Open testing when the scope is ready (G11).'; v_holder := 'PM';
  elsif p.stage = 'testing' then
    if v_open like '%E12%' then v_text := 'TEC decides the handover (E12).'; v_holder := 'TEC';
    else v_text := 'Complete testing, then request handover (E12) or return the job to execution.'; v_holder := 'PM'; end if;
  elsif p.stage = 'aftercare' then
    if v_open like '%P12%' then v_text := 'TEC and FIN clear the closure (P12).'; v_holder := 'TEC+FIN';
    else v_text := 'Settle the remaining obligations, then request closure (P12).'; v_holder := 'PM'; end if;
  elsif p.stage = 'terminated' then v_text := 'Terminated. Settlement work continues with its named owner.'; v_holder := 'settlement owner';
  else v_text := null; v_holder := null;
  end if;
  return jsonb_build_object('text', v_text, 'holder', v_holder,
    'holder_names', case v_holder
      when 'PM' then coalesce(app.person_name(p.pm_id), app.person_name(p.creator_id))
      when 'initiator' then app.person_name(p.creator_id)
      when 'MGT' then (select app.people_names(array_agg(x)) from app.people_with_role('MGT') x)
      when 'TEC' then app.person_name((select h.holder_id from app.resolve_authority('TEC', p.id, null, now()) h))
      when 'TEC+FIN' then concat_ws(', ', app.person_name((select h.holder_id from app.resolve_authority('TEC', p.id, null, now()) h)),
                                          app.person_name((select h.holder_id from app.resolve_authority('FIN', p.id, null, now()) h)))
      when 'settlement owner' then app.person_name(p.residual_owner_id)
      else null end);
end $$;

create or replace function app.task_next_step(t public.tasks)
returns jsonb language plpgsql stable security definer set search_path = '' as $$
declare v_text text; v_names text;
begin
  case t.state
    when 'draft' then v_text := case when t.clarification is not null then 'Add the missing details and send the request again.'
                                     else 'Send the request, or assign it if you lead this work.' end;
                      v_names := app.person_name(t.creator_id);
    when 'requested' then v_text := 'The receiving lead accepts, asks for details or declines.';
                      select app.people_names(array_agg(x)) into v_names from app.task_intake_holders(t) x;
    when 'assigned' then v_text := 'The owner acknowledges the assignment.'; v_names := app.person_name(t.owner_id);
    when 'ready' then v_text := coalesce('Waits for: ' || app.task_unmet_dependencies(t.id, 'hard_start'), 'The owner starts the work.');
                      v_names := app.person_name(t.owner_id);
    when 'active' then v_text := 'The owner completes the work and submits it with evidence.'; v_names := app.person_name(t.owner_id);
    when 'blocked' then v_text := 'On hold. The follow-up owner removes the cause, then the owner resumes.';
                      select app.people_names(array_agg(b.follow_up_owner_id)) into v_names
                        from public.task_blockers b where b.task_id = t.id and b.state = 'open';
                      v_names := coalesce(v_names, app.person_name(t.owner_id));
    when 'review' then v_text := 'The reviewer decides on the submitted revision.';
                      select app.people_names(array_agg(c)) into v_names from public.approval_requests r
                        join public.approval_gates g on g.request_id = r.id and g.state in ('pending', 'held'),
                        lateral app.gate_candidates(g.id) c
                       where r.subject_type = 'task' and r.subject_id = t.id and r.state = 'open';
    when 'correction' then v_text := 'The owner corrects the returned work and submits it again.'; v_names := app.person_name(t.owner_id);
    when 'approved' then v_text := coalesce(t.residual_obligations, 'Closing.'); v_names := app.person_name(coalesce(t.assigner_id, t.owner_id));
    else v_text := null;
  end case;
  return jsonb_build_object('text', v_text, 'holder_names', v_names);
end $$;

-- ---------------------------------------------------------------------------------------------
-- Home: what do I do next
-- ---------------------------------------------------------------------------------------------
create or replace function public.my_work()
returns jsonb language plpgsql stable security definer set search_path = '' as $$
declare
  v_me uuid := app.current_person_id(); v_next jsonb := '[]'::jsonb; v_waiting jsonb := '[]'::jsonb;
  v_is_mgt boolean; r record; v_mgmt jsonb;
begin
  if v_me is null then perform app.fail('unauthenticated', 'Sign in with an active Luxurycon account.'); end if;
  v_is_mgt := app.person_has_role(v_me, 'MGT');

  -- 1. decisions routed to me
  for r in
    select g.id as gate_id, rq.id, rq.ref, rq.title, rq.action_code, g.requirement, g.due_at, g.label, rq.requested_at
      from public.approval_gates g join public.approval_requests rq on rq.id = g.request_id and rq.state = 'open'
     where g.state = 'pending' and (select c.ok from app.gate_check(g.id, v_me) c)
     order by g.due_at nulls last
  loop
    v_next := v_next || jsonb_build_array(jsonb_build_object('kind', 'decision', 'rank', 10, 'type', 'approval', 'id', r.id,
      'ref', r.ref, 'title', r.title, 'action', 'Decide', 'detail', coalesce(r.label, r.requirement), 'due_at', r.due_at,
      'since', r.requested_at));
  end loop;

  -- 2. my own work
  for r in
    select t.*, (t.due_at is not null and t.due_at < now()) as overdue
      from public.tasks t
     where t.owner_id = v_me and t.state in ('assigned', 'ready', 'active', 'blocked', 'correction')
     order by t.due_at nulls last
  loop
    v_next := v_next || jsonb_build_array(jsonb_build_object('kind', case when r.kind = 'personal' then 'reminder' else 'task' end,
      'rank', case when r.state = 'correction' then 20 when r.overdue then 25 when r.state = 'assigned' then 30
                   when r.state = 'blocked' then 60 else 40 end,
      'type', 'task', 'id', r.id, 'ref', r.ref, 'title', r.title, 'state', r.state, 'overdue', r.overdue, 'due_at', r.due_at,
      'action', case r.state when 'assigned' then 'Acknowledge' when 'ready' then 'Start' when 'active' then
                       case when r.kind = 'personal' then 'Mark done' else 'Submit when complete' end
                     when 'correction' then 'Correct and resubmit' else 'On hold' end,
      'detail', case when r.state = 'blocked' then
          (select 'Waiting on ' || app.people_names(array_agg(b.follow_up_owner_id)) from public.task_blockers b
            where b.task_id = r.id and b.state = 'open') end));
  end loop;

  -- 3. requests waiting for my disposition as receiving lead
  for r in select t.* from public.tasks t where t.state = 'requested' and t.creator_id <> v_me
              and exists (select 1 from app.task_intake_holders(t) h where h = v_me) order by t.intake_at loop
    v_next := v_next || jsonb_build_array(jsonb_build_object('kind', 'intake', 'rank', 35, 'type', 'task', 'id', r.id,
      'ref', r.ref, 'title', r.title, 'action', 'Assign, ask for details or decline', 'since', r.intake_at,
      'detail', 'Requested by ' || app.person_name(r.creator_id)));
  end loop;

  -- 4. holds I must follow up
  for r in select b.id as blocker_id, b.next_check_at, b.impact, t.id, t.ref, t.title, t.owner_id
             from public.task_blockers b join public.tasks t on t.id = b.task_id
            where b.follow_up_owner_id = v_me and b.state = 'open' order by b.next_check_at loop
    v_next := v_next || jsonb_build_array(jsonb_build_object('kind', 'follow_up', 'rank', case when r.next_check_at < now() then 22 else 45 end,
      'type', 'task', 'id', r.id, 'ref', r.ref, 'title', r.title, 'action', 'Remove the hold or post an update',
      'due_at', r.next_check_at, 'detail', app.person_name(r.owner_id) || ' is waiting: ' || r.impact));
  end loop;

  -- 5. deadline requests and disputes I decide as lead
  for r in select d.id as request_id, d.requested_due_at, t.* from public.task_deadline_requests d
             join public.tasks t on t.id = d.task_id
            where d.state = 'pending' and d.requested_by <> v_me and app.person_leads_task(v_me, t) loop
    v_next := v_next || jsonb_build_array(jsonb_build_object('kind', 'deadline', 'rank', 32, 'type', 'task', 'id', r.id,
      'ref', r.ref, 'title', r.title, 'action', 'Decide the due time change',
      'detail', app.person_name(r.owner_id) || ' asks for a new due time'));
  end loop;
  for r in select t.* from public.tasks t where t.dispute_at is not null and t.owner_id <> v_me
              and t.state in ('assigned', 'ready') and app.person_leads_task(v_me, t) loop
    v_next := v_next || jsonb_build_array(jsonb_build_object('kind', 'dispute', 'rank', 33, 'type', 'task', 'id', r.id,
      'ref', r.ref, 'title', r.title, 'action', 'Confirm, reassign or cancel',
      'detail', app.person_name(r.owner_id) || ' disputes this assignment'));
  end loop;

  -- 6. agreement checks that are mine
  for r in select c.id as check_id, c.check_code, p.id, p.ref, p.name from public.agreement_checks c
             join public.project_agreements a on a.id = c.agreement_id and a.state <> 'superseded'
             join public.projects p on p.id = a.project_id
            where c.result <> 'ok' and p.stage in ('intake', 'pursuit', 'submitted', 'awarded')
              and app.person_can_verify_check(v_me, p.id, c.requirement) loop
    v_next := v_next || jsonb_build_array(jsonb_build_object('kind', 'verify', 'rank', 15, 'type', 'project', 'id', r.id,
      'ref', r.ref, 'title', r.name, 'action', 'Verify the agreement', 'detail', replace(r.check_code, '_', ' and ')));
  end loop;

  -- 7. daily logs and reports I review
  for r in select l.* from public.daily_logs l where l.state = 'submitted' and l.author_id <> v_me
              and app.person_reviews_scope(v_me, l.project_id, l.process_id) order by l.received_at loop
    v_next := v_next || jsonb_build_array(jsonb_build_object('kind', 'log', 'rank', 50, 'type', 'log', 'id', r.id, 'ref', r.ref,
      'title', 'Daily log ' || r.report_date::text, 'action', 'Review the log', 'detail', app.person_name(r.author_id)));
  end loop;
  for r in select rp.*, coalesce(p.ref || ' ' || p.name, pr.name) as scope_name from public.reports rp
             left join public.projects p on p.id = rp.project_id left join public.processes pr on pr.id = rp.process_id
            where rp.reviewer_id = v_me and rp.produced and rp.reviewed_at is null
              and rp.business_date >= app.business_date() - 7 order by rp.business_date desc loop
    v_next := v_next || jsonb_build_array(jsonb_build_object('kind', 'report', 'rank', case when r.input_status = 'update_missing' then 28 else 70 end,
      'type', 'report', 'id', r.id, 'ref', r.business_date::text, 'title', r.scope_name,
      'action', case when r.input_status = 'update_missing' then 'Site update missing' else 'Review the daily report' end,
      'detail', 'Daily report ' || r.business_date::text));
  end loop;

  -- 8. projects whose next step is mine
  for r in select p.*, app.project_next_step(p.id) as step from public.projects p
            where p.stage not in ('closed', 'unsuccessful', 'terminated')
              and ((p.pm_id = v_me) or (p.pm_id is null and p.creator_id = v_me) or (v_is_mgt and p.stage <> 'draft')) loop
    if (r.step ->> 'holder' = 'PM' and coalesce(r.pm_id, r.creator_id) = v_me)
       or (r.step ->> 'holder' = 'initiator' and r.creator_id = v_me)
       or (r.step ->> 'holder' = 'MGT' and v_is_mgt
           and not exists (select 1 from public.approval_requests q where q.subject_type = 'project' and q.subject_id = r.id and q.state = 'open')) then
      v_next := v_next || jsonb_build_array(jsonb_build_object('kind', 'project', 'rank', case when r.stage = 'draft' then 80 else 38 end,
        'type', 'project', 'id', r.id, 'ref', coalesce(r.ref, 'Draft'), 'title', r.name, 'action', r.step ->> 'text', 'state', r.stage));
    end if;
  end loop;
  if v_is_mgt then
    for r in select p.* from public.projects p where p.stage = 'intake'
               and not exists (select 1 from public.approval_requests q where q.subject_type = 'project' and q.subject_id = p.id and q.state = 'open')
               and p.creator_id <> v_me loop
      if not exists (select 1 from jsonb_array_elements(v_next) x where x ->> 'id' = r.id::text) then
        v_next := v_next || jsonb_build_array(jsonb_build_object('kind', 'project', 'rank', 36, 'type', 'project', 'id', r.id,
          'ref', r.ref, 'title', r.name, 'action', 'Review the new intake', 'state', r.stage,
          'detail', 'Submitted by ' || app.person_name(r.creator_id)));
      end if;
    end loop;
  end if;

  -- 9. records that name me as next owner, and my unfinished drafts
  for r in select f.*, d.title as form_title from public.form_records f join public.form_definitions d on d.id = f.form_id
            where (f.next_owner_id = v_me and f.state in ('recorded', 'approved') and (f.follow_up_at is null or f.follow_up_at > now() - interval '30 days'))
               or (f.created_by = v_me and f.state in ('draft', 'returned')) loop
    v_next := v_next || jsonb_build_array(jsonb_build_object('kind', 'record', 'rank', case when r.state = 'returned' then 21 when r.state = 'draft' then 85 else 55 end,
      'type', 'form_record', 'id', r.id, 'ref', r.ref, 'title', r.form_title, 'due_at', r.follow_up_at,
      'action', case r.state when 'draft' then 'Finish and submit' when 'returned' then 'Correct and resubmit' else 'Follow up' end));
  end loop;
  for r in select t.* from public.tasks t where t.creator_id = v_me and t.state = 'draft' loop
    v_next := v_next || jsonb_build_array(jsonb_build_object('kind', 'draft', 'rank', case when r.clarification is not null then 24 else 85 end,
      'type', 'task', 'id', r.id, 'ref', r.ref, 'title', r.title,
      'action', case when r.clarification is not null then 'Add the requested details' else 'Finish the draft' end));
  end loop;

  -- waiting on others
  select coalesce(jsonb_agg(x order by x ->> 'since'), '[]'::jsonb) into v_waiting from (
    select jsonb_build_object('type', 'task', 'id', t.id, 'ref', t.ref, 'title', t.title, 'state', t.state,
             'since', coalesce(t.submitted_at, t.intake_at), 'waiting_on', app.task_next_step(t) ->> 'holder_names') x
      from public.tasks t
     where (t.owner_id = v_me and t.state in ('review', 'approved')) or (t.creator_id = v_me and t.state = 'requested')
    union all
    select jsonb_build_object('type', 'approval', 'id', q.id, 'ref', q.ref, 'title', q.title, 'state', 'open', 'since', q.requested_at,
             'waiting_on', (select string_agg(distinct coalesce(g.label, g.requirement), ', ') from public.approval_gates g
                             where g.request_id = q.id and g.state in ('pending', 'held')))
      from public.approval_requests q
     where q.requested_by = v_me and q.state = 'open' and q.subject_type <> 'task') s;

  if v_is_mgt then
    v_mgmt := jsonb_build_object(
      'exceptions', (select coalesce(jsonb_agg(jsonb_build_object('id', e.id, 'kind', e.kind, 'summary', e.summary,
                       'action_needed', e.action_needed, 'subject_type', e.subject_type, 'subject_id', e.subject_id,
                       'subject_ref', e.subject_ref, 'opened_at', e.opened_at, 'owner', app.person_name(e.owner_id))
                       order by e.opened_at), '[]'::jsonb) from public.exceptions e where e.state = 'open'),
      'unowned_processes', (select coalesce(jsonb_agg(jsonb_build_object('id', pr.id, 'name', pr.name)), '[]'::jsonb)
                              from public.processes pr where pr.is_active and pr.owner_id is null));
  end if;

  return jsonb_build_object(
    'next', (select coalesce(jsonb_agg(x order by (x ->> 'rank')::int, x ->> 'due_at' nulls last), '[]'::jsonb)
               from jsonb_array_elements(v_next) x),
    'waiting', v_waiting,
    'unread', (select count(*) from public.inbox_items i where i.recipient_id = v_me and i.state = 'open'),
    'management', v_mgmt);
end $$;

-- ---------------------------------------------------------------------------------------------
-- Role-based dashboard
-- ---------------------------------------------------------------------------------------------
create or replace function public.dashboard()
returns jsonb language plpgsql stable security definer set search_path = '' as $$
declare
  v_me uuid := app.current_person_id(); v_is_mgt boolean; v_tick public.job_runs; v_last_ok timestamptz;
  v_projects jsonb; v_decisions jsonb; v_people jsonb; v_reports jsonb; v_division jsonb;
begin
  if v_me is null then perform app.fail('unauthenticated', 'Sign in with an active Luxurycon account.'); end if;
  v_is_mgt := app.person_has_role(v_me, 'MGT');

  -- projects I can see, with the figures behind every card
  select coalesce(jsonb_agg(jsonb_build_object('id', p.id, 'ref', p.ref, 'name', p.name, 'stage', p.stage,
           'entry_route', p.entry_route, 'paused', p.is_paused, 'owner', app.person_name(p.pm_id), 'mine', p.pm_id = v_me,
           'client', p.client_name, 'division', (select code from public.divisions d where d.id = p.lead_division_id),
           'progress', case when p.stage in ('mobilizing', 'executing', 'testing', 'aftercare') then app.project_progress(p.id) end,
           'planned_pct', case when p.stage in ('executing', 'testing') then app.project_planned_progress(p.id, app.business_date()) end,
           'next_step', app.project_next_step(p.id),
           'open_tasks', (select count(*) from public.tasks t where t.project_id = p.id and t.kind = 'controlled'
                            and t.state in ('requested', 'assigned', 'ready', 'active', 'blocked', 'review', 'correction')),
           'overdue_tasks', (select count(*) from public.tasks t where t.project_id = p.id and t.due_at < now()
                            and t.state in ('assigned', 'ready', 'active', 'blocked', 'correction')),
           'blocked_tasks', (select count(*) from public.tasks t where t.project_id = p.id and t.state = 'blocked'),
           'pending_decisions', (select count(*) from public.approval_requests q where q.project_id = p.id and q.state = 'open'),
           'last_update', p.last_verified_update_at,
           'report_status', (select rp.input_status from public.reports rp where rp.project_id = p.id and rp.produced
                              order by rp.business_date desc limit 1))
           order by case when p.stage in ('mobilizing', 'executing', 'testing', 'aftercare') then 0 else 1 end, p.updated_at desc), '[]'::jsonb)
    into v_projects
    from public.projects p
   where p.stage not in ('draft', 'closed', 'unsuccessful', 'terminated') and app.person_can_read_project(v_me, p.id);

  -- decisions waiting, with who holds them and for how long (management sees all, others see what they can read)
  select coalesce(jsonb_agg(jsonb_build_object('request_id', q.id, 'ref', q.ref, 'title', q.title, 'action', q.action_code,
           'requirement', g.requirement, 'label', g.label, 'state', g.state, 'opened_at', g.opened_at, 'due_at', g.due_at,
           'overdue', g.due_at < now(), 'hold_reason', g.hold_reason,
           'waiting_on', (select app.people_names(array_agg(c)) from app.gate_candidates(g.id) c),
           'mine', (select c.ok from app.gate_check(g.id, v_me) c)) order by g.opened_at), '[]'::jsonb)
    into v_decisions
    from public.approval_gates g join public.approval_requests q on q.id = g.request_id and q.state = 'open'
   where g.state in ('pending', 'held')
     and (v_is_mgt or q.requested_by = v_me or (select c.ok from app.gate_check(g.id, v_me) c)
          or (q.project_id is not null and app.person_manages_project(v_me, q.project_id) and (q.subject_type !~ '^(buy|com)_' or app.can_read_request(q.id))));

  if v_is_mgt or exists (select 1 from public.role_assignments ra where ra.person_id = v_me and ra.role_code = 'LEAD'
                           and ra.revoked_at is null) then
    -- workload by person: management sees everyone, a lead sees the people of their division
    select coalesce(jsonb_agg(jsonb_build_object('person_id', pe.id, 'name', pe.full_name,
             'division', (select code from public.divisions d where d.id = pe.primary_division_id),
             'open', s.open, 'overdue', s.overdue, 'blocked', s.blocked, 'to_acknowledge', s.to_ack, 'in_review', s.in_review)
             order by s.overdue desc, s.open desc, pe.full_name), '[]'::jsonb)
      into v_people
      from public.people pe
      cross join lateral (
        select count(*) filter (where t.state in ('assigned', 'ready', 'active', 'blocked', 'correction')) as open,
               count(*) filter (where t.state in ('assigned', 'ready', 'active', 'blocked', 'correction') and t.due_at < now()) as overdue,
               count(*) filter (where t.state = 'blocked') as blocked,
               count(*) filter (where t.state = 'assigned') as to_ack,
               count(*) filter (where t.state = 'review') as in_review
          from public.tasks t where t.owner_id = pe.id and t.kind = 'controlled') s
     where pe.status = 'active' and not pe.is_service_account
       and (v_is_mgt or app.person_has_role(v_me, 'LEAD', null, pe.primary_division_id));
  end if;

  if exists (select 1 from public.role_assignments ra where ra.person_id = v_me and ra.role_code = 'LEAD' and ra.revoked_at is null) or v_is_mgt then
    select coalesce(jsonb_agg(jsonb_build_object('task_id', t.id, 'ref', t.ref, 'title', t.title, 'since', t.intake_at,
             'requested_by', app.person_name(t.creator_id),
             'division', (select code from public.divisions d where d.id = t.receiving_division_id)) order by t.intake_at), '[]'::jsonb)
      into v_division
      from public.tasks t where t.state = 'requested'
       and (v_is_mgt or exists (select 1 from app.task_intake_holders(t) h where h = v_me));
  end if;

  select coalesce(jsonb_agg(jsonb_build_object('business_date', rr.business_date, 'expected', rr.expected_count,
           'produced', rr.produced_count, 'state', rr.state,
           'missing_updates', (select count(*) from public.reports rp where rp.run_id = rr.id and rp.input_status = 'update_missing'
                                and ((rp.project_id is not null and app.person_can_read_project(v_me, rp.project_id))
                                  or (rp.process_id is not null and app.person_can_read_process(v_me, rp.process_id)))))
           order by rr.business_date desc), '[]'::jsonb)
    into v_reports from (select * from public.report_runs order by business_date desc limit 7) rr;

  select * into v_tick from public.job_runs where job = 'tick' order by started_at desc limit 1;
  select max(finished_at) into v_last_ok from public.job_runs where job = 'tick' and ok;

  return jsonb_build_object(
    'scope', case when v_is_mgt then 'company' when v_division is not null then 'division' else 'personal' end,
    'projects', v_projects,
    'stage_counts', (select coalesce(jsonb_object_agg(x ->> 'stage', n), '{}'::jsonb)
                       from (select x, count(*) over (partition by x ->> 'stage') n from jsonb_array_elements(v_projects) x) s),
    'decisions', v_decisions,
    'people', v_people,
    'intake_queue', v_division,
    'my_tasks', (select jsonb_build_object(
                   'open', count(*) filter (where t.state in ('assigned', 'ready', 'active', 'blocked', 'correction')),
                   'overdue', count(*) filter (where t.state in ('assigned', 'ready', 'active', 'blocked', 'correction') and t.due_at < now()),
                   'due_today', count(*) filter (where t.state in ('assigned', 'ready', 'active', 'blocked', 'correction')
                                                  and app.business_date(t.due_at) = app.business_date()),
                   'in_review', count(*) filter (where t.state = 'review'),
                   'blocked', count(*) filter (where t.state = 'blocked'))
                   from public.tasks t where t.owner_id = v_me),
    'reports', v_reports,
    'exceptions_open', case when v_is_mgt then (select count(*) from public.exceptions where state = 'open') end,
    'scheduler', case when v_is_mgt or app.person_has_role(v_me, 'IT') then jsonb_build_object(
        'last_run_at', v_tick.started_at, 'last_run_ok', v_tick.ok, 'last_success_at', v_last_ok,
        'stale', v_last_ok is null or v_last_ok < now() - interval '20 minutes',
        'last_error', case when v_tick.ok = false then v_tick.details ->> 'error' end) end);
end $$;

-- ---------------------------------------------------------------------------------------------
-- Approval detail
-- ---------------------------------------------------------------------------------------------
create or replace function app.can_read_request(p_request uuid)
returns boolean language plpgsql stable security definer set search_path = '' as $$
declare r public.approval_requests; v_me uuid := app.current_person_id();
begin
  if v_me is null then return false; end if;
  select * into r from public.approval_requests where id = p_request;
  if not found then return false; end if;
  if r.requested_by = v_me or app.person_has_role(v_me, 'MGT') or app.person_has_role(v_me, 'AUD') then return true; end if;
  if exists (select 1 from public.approval_gates g where g.request_id = r.id
              and (g.decided_by = v_me or g.designated_person_id = v_me
                   or (g.state in ('pending', 'held') and (select c.ok from app.gate_check(g.id, v_me) c)))) then
    return true;
  end if;
  return case r.subject_type
    when 'project' then app.person_can_read_project(v_me, r.subject_id)
    when 'task' then app.person_can_read_task(v_me, r.subject_id)
    when 'document' then app.person_can_read_document(v_me, r.subject_id)
    when 'form_record' then app.person_can_read_form_record(v_me, r.subject_id)
    else false end;
end $$;

create or replace function public.get_approval(p_id uuid)
returns jsonb language plpgsql stable security definer set search_path = '' as $$
declare r public.approval_requests; v_me uuid := app.current_person_id(); v_subject jsonb; v_payload jsonb; v_full boolean;
begin
  if not app.can_read_request(p_id) then return null; end if;
  select * into r from public.approval_requests where id = p_id;
  -- the detailed payload (it may hold commercial figures) is shown to the people deciding it,
  -- the requester and those entitled to the cost class only
  v_full := r.requested_by = v_me
    or exists (select 1 from public.approval_gates g where g.request_id = r.id
                and (g.decided_by = v_me or (select c.ok from app.gate_check(g.id, v_me) c)))
    or (r.project_id is not null and app.person_can_read_commercial(v_me, r.project_id));
  v_payload := case when v_full then r.payload
                    else r.payload - 'pursuit_allowance' - 'budget_amount' - 'contract_value' - 'pursuit_cost' - 'currency' end;
  -- purchases: who decides on the scope or the technical side of an order does so without its amounts
  if r.subject_type like 'buy\_%' and jsonb_typeof(v_payload) = 'object' and r.requested_by is distinct from v_me and not coalesce(app.buy_money(v_me, r.project_id), false) then
    select jsonb_object_agg(k, case when jsonb_typeof(x) = 'string' then to_jsonb(regexp_replace(x #>> '{}', ', price [0-9.,]+ to [0-9.,]+', '', 'g')) else x end) into v_payload
      from jsonb_each(v_payload) e(k, x) where not coalesce(x #>> '{}', '') ~ '^[A-Z]{3} -?[0-9]';
  end if;
  -- contract matters: the technical side decides on scope, quantities and days
  if r.subject_type like 'com\_%' and jsonb_typeof(v_payload) = 'object' and r.requested_by is distinct from v_me and not coalesce(app.com_money(v_me, r.project_id), false) then
    select jsonb_object_agg(k, case when jsonb_typeof(x) = 'string' then to_jsonb(regexp_replace(x #>> '{}', '( at -?[0-9.]+ =)? [A-Z]{3} -?[0-9][0-9,]*\.[0-9]{2}', '', 'g')) else x end) into v_payload
      from jsonb_each(v_payload) e(k, x) where not coalesce(x #>> '{}', '') ~ '^[A-Z]{3} -?[0-9]';
  end if;
  v_subject := case r.subject_type
    when 'project' then (select jsonb_build_object('type', 'project', 'id', p.id, 'ref', p.ref, 'name', p.name, 'stage', p.stage)
                           from public.projects p where p.id = r.subject_id)
    when 'task' then (select jsonb_build_object('type', 'task', 'id', t.id, 'ref', t.ref, 'name', t.title, 'state', t.state,
                               'acceptance_checklist', t.acceptance_checklist, 'owner', app.person_name(t.owner_id),
                               'submission', (select jsonb_build_object('id', s.id, 'revision', s.revision_no, 'summary', s.summary,
                                                'unresolved_exceptions', s.unresolved_exceptions, 'quantity_claimed', s.quantity_claimed,
                                                'fraction_claimed', s.fraction_claimed, 'submitted_at', s.submitted_at,
                                                'evidence', (select coalesce(jsonb_agg(jsonb_build_object('document_id', d.id, 'ref', d.ref,
                                                               'title', d.title, 'revision_id', v.id, 'label', v.label)), '[]'::jsonb)
                                                               from jsonb_array_elements(s.evidence) e
                                                               join public.documents d on d.id = (e ->> 'document_id')::uuid
                                                               join public.document_revisions v on v.id = (e ->> 'revision_id')::uuid))
                                                from public.task_submissions s where s.id = (r.payload ->> 'submission_id')::uuid),
                               'unit', (select w.unit from public.work_packages w where w.id = t.work_package_id))
                        from public.tasks t where t.id = r.subject_id)
    when 'document' then (select jsonb_build_object('type', 'document', 'id', d.id, 'ref', d.ref, 'name', d.title,
                                   'revision_id', r.payload ->> 'revision_id',
                                   'label', (select v.label from public.document_revisions v where v.id = (r.payload ->> 'revision_id')::uuid))
                            from public.documents d where d.id = r.subject_id)
    when 'form_record' then (select jsonb_build_object('type', 'form_record', 'id', f.id, 'ref', f.ref, 'name', d.title, 'state', f.state)
                               from public.form_records f join public.form_definitions d on d.id = f.form_id where f.id = r.subject_id)
    when 'routing_change' then (select jsonb_build_object('type', 'routing_change', 'id', c.id, 'ref', c.ref, 'name', r.title,
                                   'mode', c.mode, 'reason', c.reason, 'starts_at', c.starts_at, 'ends_at', c.ends_at,
                                   'tec_holder', app.person_name(c.tec_holder_id), 'fin_holder', app.person_name(c.fin_holder_id),
                                   'holder', app.person_name(c.holder_id), 'covered', app.person_name(c.covered_person_id),
                                   'authority', c.authority,
                                   'project', (select p.ref || ' ' || p.name from public.projects p where p.id = c.project_id))
                                  from public.routing_changes c where c.id = r.subject_id)
    when 'person' then (select jsonb_build_object('type', 'person', 'id', pe.id, 'ref', pe.employee_ref, 'name', pe.full_name)
                          from public.people pe where pe.id = r.subject_id)
    else jsonb_build_object('type', r.subject_type, 'id', r.subject_id, 'ref', r.subject_ref, 'name', r.title) end;
  return jsonb_build_object(
    'request', jsonb_build_object('id', r.id, 'ref', r.ref, 'action_code', r.action_code, 'title', r.title, 'state', r.state,
      'subject_revision', r.subject_revision, 'attempt', r.attempt, 'requested_by', app.person_name(r.requested_by),
      'requested_at', r.requested_at, 'closed_at', r.closed_at, 'close_reason', r.close_reason, 'project_id', r.project_id,
      'action', (select jsonb_build_object('title', a.title, 'control', a.control, 'decision', a.decision)
                   from public.actions a where a.code = r.action_code)),
    'payload', v_payload,
    'subject', v_subject,
    'gates', (select coalesce(jsonb_agg(jsonb_build_object('id', g.id, 'seq', g.seq, 'requirement', g.requirement, 'label', g.label,
                'state', g.state, 'hold_reason', g.hold_reason, 'opened_at', g.opened_at, 'due_at', g.due_at,
                'decided_by', app.person_name(g.decided_by), 'decided_at', g.decided_at, 'reason', g.reason,
                'route_basis', g.route_basis, 'on_behalf_of', app.person_name(g.original_holder_id),
                'waiting_on', case when g.state in ('pending', 'held') then (select app.people_names(array_agg(c)) from app.gate_candidates(g.id) c) end,
                'can_decide', g.state = 'pending' and (select c.ok from app.gate_check(g.id, v_me) c),
                'why_not', case when g.state in ('pending', 'held') then (select c.message from app.gate_check(g.id, v_me) c) end)
                order by g.seq, g.slot, g.requirement), '[]'::jsonb)
                from public.approval_gates g where g.request_id = r.id));
end $$;

-- ---------------------------------------------------------------------------------------------
-- Task detail
-- ---------------------------------------------------------------------------------------------
create or replace function public.get_task(p_id uuid)
returns jsonb language plpgsql stable security definer set search_path = '' as $$
declare
  v_me uuid := app.current_person_id(); t public.tasks; v_owner boolean; v_lead boolean; v_creator boolean; v_intake boolean;
  v_open boolean; v_request uuid;
begin
  if not app.person_can_read_task(v_me, p_id) then return null; end if;
  select * into t from public.tasks where id = p_id;
  v_owner := t.owner_id = v_me; v_creator := t.creator_id = v_me; v_lead := app.person_leads_task(v_me, t);
  v_intake := exists (select 1 from app.task_intake_holders(t) h where h = v_me);
  v_open := t.state in ('assigned', 'ready', 'active', 'blocked', 'correction');
  select id into v_request from public.approval_requests
   where subject_type = 'task' and subject_id = t.id order by requested_at desc limit 1;
  return jsonb_build_object(
    'task', to_jsonb(t) || jsonb_build_object(
      'owner_name', app.person_name(t.owner_id), 'creator_name', app.person_name(t.creator_id),
      'assigner_name', app.person_name(t.assigner_id), 'reviewer_name', app.person_name(t.reviewer_id),
      'overdue', v_open and t.due_at is not null and t.due_at < now(),
      'project', (select jsonb_build_object('id', p.id, 'ref', p.ref, 'name', p.name) from public.projects p where p.id = t.project_id),
      'process', (select jsonb_build_object('id', pr.id, 'code', pr.code, 'name', pr.name) from public.processes pr where pr.id = t.process_id),
      'package', (select jsonb_build_object('id', w.id, 'code', w.code, 'name', w.name, 'unit', w.unit, 'measurement', w.measurement)
                    from public.work_packages w where w.id = t.work_package_id),
      'division', (select name from public.divisions d where d.id = t.receiving_division_id),
      'linked_task', (select jsonb_build_object('id', l.id, 'ref', l.ref, 'title', l.title) from public.tasks l where l.id = t.linked_task_id)),
    'next', app.task_next_step(t),
    'submissions', (select coalesce(jsonb_agg(to_jsonb(s) || jsonb_build_object('submitted_by_name', app.person_name(s.submitted_by),
                      'decided_by_name', app.person_name(s.decided_by),
                      'evidence_docs', (select coalesce(jsonb_agg(jsonb_build_object('document_id', d.id, 'ref', d.ref, 'title', d.title,
                                          'revision_id', v.id, 'label', v.label)), '[]'::jsonb)
                                          from jsonb_array_elements(s.evidence) e
                                          join public.documents d on d.id = (e ->> 'document_id')::uuid
                                          join public.document_revisions v on v.id = (e ->> 'revision_id')::uuid))
                      order by s.revision_no desc), '[]'::jsonb) from public.task_submissions s where s.task_id = t.id),
    'blockers', (select coalesce(jsonb_agg(to_jsonb(b) || jsonb_build_object('follow_up_owner_name', app.person_name(b.follow_up_owner_id),
                   'raised_by_name', app.person_name(b.raised_by), 'resolved_by_name', app.person_name(b.resolved_by),
                   'can_resolve', b.state = 'open' and (v_me in (b.follow_up_owner_id, t.owner_id) or v_lead),
                   'can_update', b.state = 'open' and v_me in (b.follow_up_owner_id, t.owner_id))
                   order by b.raised_at desc), '[]'::jsonb) from public.task_blockers b where b.task_id = t.id),
    'dependencies', (select coalesce(jsonb_agg(jsonb_build_object('id', d.id, 'kind', d.kind, 'required_event', d.required_event,
                       'note', d.note, 'satisfied', app.dependency_satisfied(d),
                       'task', jsonb_build_object('id', o.id, 'ref', o.ref, 'title', o.title, 'state', o.state,
                                                  'owner', app.person_name(o.owner_id)))), '[]'::jsonb)
                       from public.task_dependencies d join public.tasks o on o.id = d.depends_on_task_id where d.task_id = t.id),
    'dependents', (select coalesce(jsonb_agg(jsonb_build_object('id', o.id, 'ref', o.ref, 'title', o.title, 'state', o.state, 'kind', d.kind)), '[]'::jsonb)
                     from public.task_dependencies d join public.tasks o on o.id = d.task_id
                    where d.depends_on_task_id = t.id and app.person_can_read_task(v_me, o.id)),
    'deadline_requests', (select coalesce(jsonb_agg(to_jsonb(d) || jsonb_build_object('requested_by_name', app.person_name(d.requested_by),
                            'decided_by_name', app.person_name(d.decided_by),
                            'can_decide', d.state = 'pending' and d.requested_by <> v_me and v_lead) order by d.requested_at desc), '[]'::jsonb)
                            from public.task_deadline_requests d where d.task_id = t.id),
    'review', case when v_request is not null then public.get_approval(v_request) end,
    'history', app.history('task', t.id),
    'can', jsonb_build_object(
      'edit_draft', v_creator and t.state = 'draft',
      'request', v_creator and t.state = 'draft' and t.kind = 'controlled',
      'assign', t.kind = 'controlled' and v_lead and ((t.state = 'draft' and v_creator) or t.state = 'requested'),
      'clarify', t.state = 'requested' and (v_lead or v_intake) and not (v_creator and not v_lead),
      'decline', t.state = 'requested' and (v_lead or v_intake) and not (v_creator and not v_lead),
      'withdraw', v_creator and t.state in ('draft', 'requested'),
      'acknowledge', v_owner and t.state = 'assigned',
      'dispute', v_owner and t.state in ('assigned', 'ready') and t.kind = 'controlled' and t.dispute_at is null,
      'confirm_assignment', v_lead and not v_owner and t.dispute_at is not null,
      'start', v_owner and t.state = 'ready',
      'block', v_owner and t.state in ('ready', 'active', 'blocked'),
      'resume', v_owner and t.state = 'blocked',
      'submit', v_owner and t.state = 'active' and t.kind = 'controlled',
      'personal_done', v_owner and t.state = 'active' and t.kind = 'personal',
      'revise', v_owner and t.state = 'correction',
      'request_deadline', v_owner and v_open and t.kind = 'controlled'
                          and not exists (select 1 from public.task_deadline_requests d where d.task_id = t.id and d.state = 'pending'),
      'set_due', v_lead and v_open and not (v_owner and t.kind = 'controlled' and t.due_at is not null),
      'set_reviewer', v_lead and t.kind = 'controlled' and t.state not in ('review', 'approved', 'closed', 'declined', 'cancelled'),
      'transfer', v_lead and v_open and t.kind = 'controlled',
      'cancel', v_lead and t.state in ('assigned', 'ready', 'active', 'blocked', 'review', 'correction'),
      'invalidate', t.state = 'approved' and not v_owner and (t.reviewer_id = v_me or v_lead),
      'close', t.state = 'approved',
      'reopen', t.state = 'closed' and t.kind = 'controlled' and not v_owner and (t.reviewer_id = v_me or v_lead),
      'add_dependency', (v_owner or v_creator or v_lead) and t.state not in ('closed', 'declined', 'cancelled') and t.kind = 'controlled',
      'remove_dependency', v_lead and not v_owner));
end $$;

-- ---------------------------------------------------------------------------------------------
-- Project detail
-- ---------------------------------------------------------------------------------------------
create or replace function public.get_project(p_id uuid)
returns jsonb language plpgsql stable security definer set search_path = '' as $$
declare
  v_me uuid := app.current_person_id(); p public.projects; a public.project_agreements;
  v_pm boolean; v_mgt boolean; v_creator boolean; v_open text; v_pending boolean; v_potential boolean; v_cost boolean;
begin
  if not app.person_can_read_project(v_me, p_id) then return null; end if;
  select * into p from public.projects where id = p_id;
  select * into a from public.project_agreements where project_id = p.id and state <> 'superseded';
  v_pm := app.person_manages_project(v_me, p.id); v_mgt := app.person_has_role(v_me, 'MGT'); v_creator := p.creator_id = v_me;
  v_cost := app.person_can_read_commercial(v_me, p.id);
  select coalesce(string_agg(r.action_code, ','), '') into v_open from public.approval_requests r
   where r.subject_type = 'project' and r.subject_id = p.id and r.state = 'open';
  v_pending := p.stage in ('intake', 'pursuit', 'submitted', 'awarded');
  v_potential := p.entry_route = 'potential';
  return jsonb_build_object(
    'project', to_jsonb(p) || jsonb_build_object(
      'view', case when p.stage in ('draft', 'intake', 'pursuit', 'submitted', 'awarded') then 'potential'
                   when p.stage in ('mobilizing', 'executing', 'testing', 'aftercare') then 'ongoing' else 'history' end,
      'owner_name', app.person_name(p.pm_id), 'creator_name', app.person_name(p.creator_id),
      'sponsor_name', app.person_name(p.sponsor_id), 'residual_owner_name', app.person_name(p.residual_owner_id),
      'lead_division', (select name from public.divisions d where d.id = p.lead_division_id),
      'contributing_divisions', (select coalesce(jsonb_agg(d.name), '[]'::jsonb) from public.divisions d where d.id = any (p.contributing_division_ids)),
      'related_project', (select jsonb_build_object('id', o.id, 'ref', o.ref, 'name', o.name) from public.projects o
                           where o.id = p.related_project_id and app.person_can_read_project(v_me, o.id))),
    'next', app.project_next_step(p.id),
    'authority', jsonb_build_object(
      'tec', (select jsonb_build_object('name', app.person_name(h.holder_id), 'basis', h.basis, 'status', h.status,
                                        'original', app.person_name(h.original_holder_id))
                from app.resolve_authority('TEC', p.id, null, now()) h),
      'fin', (select jsonb_build_object('name', app.person_name(h.holder_id), 'basis', h.basis, 'status', h.status,
                                        'original', app.person_name(h.original_holder_id))
                from app.resolve_authority('FIN', p.id, null, now()) h)),
    'commercial', case when v_cost then (select to_jsonb(c) from public.project_commercials c where c.project_id = p.id) end,
    'commercial_visible', v_cost,
    'agreement', case when a.id is not null then jsonb_build_object('id', a.id, 'agreement_ref', a.agreement_ref,
        'agreement_date', a.agreement_date, 'counterparty', a.counterparty, 'effective_date', a.effective_date, 'state', a.state,
        'document_id', a.document_id, 'revision_id', a.revision_id,
        'document_ref', (select d.ref from public.documents d where d.id = a.document_id),
        'checks', (select coalesce(jsonb_agg(jsonb_build_object('id', c.id, 'check', c.check_code, 'requirement', c.requirement,
                     'result', c.result, 'notes', c.notes, 'verified_by', app.person_name(c.verified_by), 'verified_at', c.verified_at,
                     'can_verify', v_pending and app.person_can_verify_check(v_me, p.id, c.requirement))
                     order by case c.check_code when 'identity' then 1 when 'technical' then 2 when 'commercial' then 3 else 4 end), '[]'::jsonb)
                     from public.agreement_checks c where c.agreement_id = a.id)) end,
    'duplicates', case when p.duplicate_state = 'review' and (v_mgt or v_creator) then
        (select coalesce(jsonb_agg(jsonb_build_object('id', o.id, 'ref', o.ref, 'name', o.name, 'stage', o.stage,
                  'client', o.client_name, 'site', o.site_location, 'exact_contract', d.exact_contract)), '[]'::jsonb)
           from app.project_duplicates(p.id) d join public.projects o on o.id = d.project_id
          where v_mgt or app.person_can_read_project(v_me, o.id)) end,
    'progress', app.project_progress(p.id) || jsonb_build_object(
        'planned_pct', app.project_planned_progress(p.id, app.business_date()),
        'baseline_revision', (select max(revision) from public.project_baselines b where b.project_id = p.id)),
    'packages', (select coalesce(jsonb_agg(to_jsonb(w) || jsonb_build_object('owner_name', app.person_name(w.owner_id),
                   'reviewer_name', app.person_name(w.reviewer_id), 'fraction', app.package_fraction(w),
                   'division', (select code from public.divisions d where d.id = w.division_id),
                   'open_tasks', (select count(*) from public.tasks t where t.work_package_id = w.id
                                   and t.state in ('requested', 'assigned', 'ready', 'active', 'blocked', 'review', 'correction')))
                   order by w.code), '[]'::jsonb) from public.work_packages w where w.project_id = p.id),
    'readiness', (select coalesce(jsonb_object_agg(g, app.project_gate_readiness(p.id, g)), '{}'::jsonb)
                    from unnest(case p.stage when 'intake' then array[case p.entry_route when 'potential' then 'G02' when 'direct' then 'G07' else 'G08' end]
                                             when 'pursuit' then array['G03', 'G06'] when 'submitted' then array['G06'] when 'awarded' then array['G06']
                                             when 'mobilizing' then array['G10'] when 'executing' then array['G11']
                                             when 'testing' then array['G13'] when 'aftercare' then array['G14'] else array[]::text[] end) g),
    'evidence_enforcement', app.policy_text('projects.evidence_enforcement', 'enforce'),
    'approvals', (select coalesce(jsonb_agg(jsonb_build_object('id', r.id, 'ref', r.ref, 'action_code', r.action_code, 'title', r.title,
                    'state', r.state, 'requested_at', r.requested_at, 'requested_by', app.person_name(r.requested_by),
                    'waiting_on', (select string_agg(coalesce(g.label, g.requirement) || ': ' ||
                                     coalesce((select app.people_names(array_agg(c)) from app.gate_candidates(g.id) c), 'no eligible approver'), '; ')
                                     from public.approval_gates g where g.request_id = r.id and g.state in ('pending', 'held')))
                    order by r.requested_at desc), '[]'::jsonb)
                    from public.approval_requests r where r.project_id = p.id and r.subject_type = 'project'),
    'team', (select coalesce(jsonb_agg(distinct jsonb_build_object('person_id', ra.person_id, 'name', app.person_name(ra.person_id),
               'role', ra.role_code)), '[]'::jsonb)
               from public.role_assignments ra where ra.project_id = p.id and ra.scope_type = 'project' and ra.revoked_at is null
                and ra.valid_from <= now() and (ra.valid_until is null or ra.valid_until > now())),
    'task_summary', (select jsonb_build_object(
                       'open', count(*) filter (where t.state in ('requested', 'assigned', 'ready', 'active', 'blocked', 'review', 'correction', 'approved')),
                       'overdue', count(*) filter (where t.state in ('assigned', 'ready', 'active', 'blocked', 'correction') and t.due_at < now()),
                       'blocked', count(*) filter (where t.state = 'blocked'),
                       'in_review', count(*) filter (where t.state = 'review'),
                       'closed', count(*) filter (where t.state = 'closed'))
                       from public.tasks t where t.project_id = p.id and t.kind = 'controlled'),
    'history', app.history('project', p.id),
    'can', jsonb_build_object(
      'edit_draft', v_creator and p.stage = 'draft',
      'submit', v_creator and p.stage = 'draft',
      'resolve_duplicate', v_mgt and p.duplicate_state = 'review',
      'request_pursuit', p.stage = 'intake' and v_potential and v_open not like '%P02%' and p.duplicate_state <> 'review',
      'request_internal_start', p.stage = 'intake' and p.entry_route = 'internal' and v_open not like '%P04%' and p.duplicate_state <> 'review',
      'attach_agreement', p.entry_route <> 'internal' and v_pending and (v_creator or v_pm or v_mgt or app.person_has_role(v_me, 'DOC', p.id)),
      'request_activation', p.entry_route <> 'internal' and v_open not like '%P03%' and (v_creator or v_pm or v_mgt)
          and ((v_potential and p.stage in ('pursuit', 'submitted', 'awarded')) or (p.entry_route = 'direct' and p.stage = 'intake')),
      'request_offer_approval', p.stage = 'pursuit' and v_open not like '%E05%' and (v_pm or app.person_has_role(v_me, 'DOC', p.id)),
      'record_submission', p.stage = 'pursuit' and (v_pm or app.person_has_role(v_me, 'DOC', p.id)),
      'revise_bid', p.stage = 'submitted' and v_pm,
      'record_award', p.stage = 'submitted' and v_pm,
      'request_stop', v_pending and v_open not like '%P11%' and (v_pm or v_mgt or (p.pm_id is null and v_creator)),
      'manage_packages', p.stage = 'mobilizing' and v_pm,
      'release_package', p.stage in ('mobilizing', 'executing') and v_pm,
      'start', p.stage = 'mobilizing' and v_pm,
      'begin_testing', p.stage = 'executing' and v_pm,
      'rework', p.stage = 'testing' and v_pm,
      'request_handover', p.stage = 'testing' and v_pm and v_open not like '%E12%',
      'request_close', p.stage = 'aftercare' and v_pm and v_open not like '%P12%',
      'request_baseline_change', p.stage in ('executing', 'testing') and v_pm and v_open not like '%P10%',
      'request_terminate', p.stage in ('mobilizing', 'executing', 'testing', 'aftercare') and (v_pm or v_mgt) and v_open not like '%G15%',
      'request_pause', p.stage not in ('draft', 'closed', 'unsuccessful', 'terminated') and (v_pm or v_mgt) and v_open not like '%PAUSE%',
      'set_owner', v_mgt and p.stage not in ('draft', 'closed', 'unsuccessful'),
      'update_commercials', app.is_authority_holder(v_me, 'FIN', p.id) or app.person_has_role(v_me, 'ACC', p.id),
      'assign_work', (v_pm or v_mgt) and p.stage not in ('draft', 'intake', 'closed', 'unsuccessful') and not p.is_paused,
      'submit_log', p.stage in ('pursuit', 'submitted', 'awarded', 'mobilizing', 'executing', 'testing', 'aftercare')
          and app.person_is_project_member(v_me, p.id),
      'confirm_no_activity', v_pm and p.stage in ('executing', 'testing')));
end $$;

-- ---------------------------------------------------------------------------------------------
-- Document detail
-- ---------------------------------------------------------------------------------------------
create or replace function public.get_document(p_id uuid)
returns jsonb language plpgsql stable security definer set search_path = '' as $$
declare v_me uuid := app.current_person_id(); d public.documents; v_controls boolean; v_owner boolean; v_cur public.document_revisions;
begin
  if v_me is null or not app.can_read_document(p_id) then return null; end if;
  select * into d from public.documents where id = p_id;
  v_controls := app.person_controls_document(v_me, d.id);
  v_owner := d.owner_id = v_me;
  select * into v_cur from public.document_revisions where id = d.current_revision_id;
  return jsonb_build_object(
    'document', to_jsonb(d) || jsonb_build_object('owner_name', app.person_name(d.owner_id),
      'class', (select jsonb_build_object('code', f.code, 'label', f.label, 'contents', f.contents) from public.filing_classes f where f.code = d.filing_class_code),
      'project', (select jsonb_build_object('id', p.id, 'ref', p.ref, 'name', p.name) from public.projects p where p.id = d.project_id),
      'process', (select jsonb_build_object('id', pr.id, 'name', pr.name) from public.processes pr where pr.id = d.process_id),
      'on_hold', exists (select 1 from public.document_holds h where h.document_id = d.id and h.released_at is null)),
    'revisions', (select coalesce(jsonb_agg(to_jsonb(v) || jsonb_build_object('author_name', app.person_name(v.author_id),
                    'is_current', v.id = d.current_revision_id,
                    'files', (select coalesce(jsonb_agg(jsonb_build_object('id', f.id, 'filename', f.original_filename, 'size_bytes', f.size_bytes,
                                'mime_type', f.mime_type, 'state', f.state) order by f.file_index), '[]'::jsonb)
                                from public.document_files f where f.revision_id = v.id and f.state <> 'quarantined'),
                    'review', (select jsonb_build_object('id', r.id, 'ref', r.ref, 'state', r.state, 'action_code', r.action_code)
                                 from public.approval_requests r where r.subject_type = 'document' and r.subject_id = d.id
                                  and (r.payload ->> 'revision_id')::uuid = v.id order by r.requested_at desc limit 1))
                    order by v.created_at desc), '[]'::jsonb)
                    from public.document_revisions v where v.document_id = d.id and app.person_can_read_revision(v_me, v.id)),
    'issues', (select coalesce(jsonb_agg(to_jsonb(i) || jsonb_build_object('issuer_name', app.person_name(i.issuer_id),
                 'revision_label', (select v.label from public.document_revisions v where v.id = i.revision_id),
                 'recipients', (select coalesce(jsonb_agg(jsonb_build_object('id', rc.id, 'name', coalesce(app.person_name(rc.person_id), rc.external_name),
                                  'internal', rc.person_id is not null, 'ack_required', rc.ack_required, 'acknowledged_at', rc.acknowledged_at,
                                  'recall_state', rc.recall_state, 'is_me', rc.person_id = v_me)), '[]'::jsonb)
                                  from public.document_issue_recipients rc where rc.issue_id = i.id))
                 order by i.issued_at desc), '[]'::jsonb) from public.document_issues i where i.document_id = d.id),
    'links', (select coalesce(jsonb_agg(jsonb_build_object('entity_type', l.entity_type, 'entity_id', l.entity_id, 'purpose', l.purpose,
                'revision_id', l.revision_id,
                'label', case l.entity_type when 'task' then (select t.ref || ' ' || t.title from public.tasks t where t.id = l.entity_id)
                                            when 'project' then (select p.ref || ' ' || p.name from public.projects p where p.id = l.entity_id)
                                            else l.entity_type end)), '[]'::jsonb)
                from public.document_links l where l.document_id = d.id),
    'holds', (select coalesce(jsonb_agg(to_jsonb(h) || jsonb_build_object('placed_by_name', app.person_name(h.placed_by)) order by h.placed_at desc), '[]'::jsonb)
                from public.document_holds h where h.document_id = d.id),
    'history', app.history('document', d.id),
    'can', jsonb_build_object(
      'new_revision', d.status = 'active' and (v_owner or v_controls or (d.project_id is not null and app.person_is_project_member(v_me, d.project_id))),
      'submit', d.status = 'active' and v_cur.state in ('draft', 'registered') and (v_cur.author_id = v_me or v_owner),
      'issue', d.status = 'active' and v_controls and v_cur.state in ('registered', 'approved'),
      'archive', d.status = 'active' and (v_controls or v_owner),
      'hold', v_controls or app.person_has_role(v_me, 'MGT'),
      'reclassify', v_controls or app.person_has_role(v_me, 'MGT'),
      'grant_access', d.access_class <> 'TEAM' and (v_owner or app.person_has_role(v_me, 'MGT'))));
end $$;

-- ---------------------------------------------------------------------------------------------
-- Catalogue record detail, report edition, routing overview, search
-- ---------------------------------------------------------------------------------------------
create or replace function public.get_form_record(p_id uuid)
returns jsonb language plpgsql stable security definer set search_path = '' as $$
declare v_me uuid := app.current_person_id(); f public.form_records;
begin
  if not app.person_can_read_form_record(v_me, p_id) then return null; end if;
  select * into f from public.form_records where id = p_id;
  return jsonb_build_object(
    'record', to_jsonb(f) || jsonb_build_object('owner_name', app.person_name(f.owner_id),
      'next_owner_name', app.person_name(f.next_owner_id), 'reviewer_name', app.person_name(f.reviewer_id),
      'project', (select jsonb_build_object('id', p.id, 'ref', p.ref, 'name', p.name) from public.projects p where p.id = f.project_id),
      'process', (select jsonb_build_object('id', pr.id, 'name', pr.name) from public.processes pr where pr.id = f.process_id),
      'evidence_docs', (select coalesce(jsonb_agg(jsonb_build_object('document_id', d.id, 'ref', d.ref, 'title', d.title,
                          'revision_id', v.id, 'label', v.label)), '[]'::jsonb)
                          from jsonb_array_elements(f.evidence) e
                          join public.documents d on d.id = (e ->> 'document_id')::uuid
                          join public.document_revisions v on v.id = (e ->> 'revision_id')::uuid)),
    'definition', (select to_jsonb(d) from public.form_definitions d where d.id = f.form_id),
    'review', case when f.approval_request_id is not null then public.get_approval(f.approval_request_id) end,
    'history', app.history('form_record', f.id),
    'can', jsonb_build_object(
      'edit', f.created_by = v_me and f.state in ('draft', 'returned'),
      'submit', f.created_by = v_me and f.state = 'draft',
      'void', f.state <> 'void' and ((f.created_by = v_me and f.state in ('draft', 'submitted', 'returned')) or app.person_has_role(v_me, 'MGT'))));
end $$;

create or replace function public.get_report(p_id uuid, p_edition int default null)
returns jsonb language plpgsql stable security definer set search_path = '' as $$
declare v_me uuid := app.current_person_id(); r public.reports;
begin
  if v_me is null or not app.can_read_report(p_id) then return null; end if;
  select * into r from public.reports where id = p_id;
  return jsonb_build_object(
    'report', to_jsonb(r) || jsonb_build_object('reviewer_name', app.person_name(r.reviewer_id),
      'reviewed_by_name', app.person_name(r.reviewed_by),
      'scope_name', coalesce((select p.ref || ' ' || p.name from public.projects p where p.id = r.project_id),
                             (select pr.name from public.processes pr where pr.id = r.process_id))),
    'edition', (select to_jsonb(e) from public.report_editions e
                 where e.report_id = r.id and e.edition = coalesce(p_edition, r.current_edition)),
    'editions', (select coalesce(jsonb_agg(jsonb_build_object('edition', e.edition, 'kind', e.kind, 'generated_at', e.generated_at,
                   'input_status', e.input_status, 'amendment_reason', e.amendment_reason, 'changed_fields', e.changed_fields)
                   order by e.edition), '[]'::jsonb) from public.report_editions e where e.report_id = r.id),
    'can', jsonb_build_object('review', r.produced and r.reviewed_at is null
        and (app.person_reviews_scope(v_me, r.project_id, r.process_id) or app.person_has_role(v_me, 'MGT'))));
end $$;

-- UI16: who decides what, now. Visible to every employee. Only management can change it.
create or replace function public.routing_overview()
returns jsonb language plpgsql stable security definer set search_path = '' as $$
declare v_me uuid := app.current_person_id(); v_mgt boolean;
begin
  if v_me is null then perform app.fail('unauthenticated', 'Sign in with an active Luxurycon account.'); end if;
  v_mgt := app.person_has_role(v_me, 'MGT');
  return jsonb_build_object(
    'company', jsonb_build_object(
      'tec', (select jsonb_build_object('holder_id', h.holder_id, 'name', app.person_name(h.holder_id), 'basis', h.basis,
                'status', h.status, 'original', app.person_name(h.original_holder_id)) from app.resolve_authority('TEC', null, null, now()) h),
      'fin', (select jsonb_build_object('holder_id', h.holder_id, 'name', app.person_name(h.holder_id), 'basis', h.basis,
                'status', h.status, 'original', app.person_name(h.original_holder_id)) from app.resolve_authority('FIN', null, null, now()) h)),
    'project_pairs', (select coalesce(jsonb_agg(jsonb_build_object('project_id', p.id, 'ref', p.ref, 'name', p.name,
                        'tec', (select app.person_name(h.holder_id) from app.resolve_authority('TEC', p.id, null, now()) h),
                        'fin', (select app.person_name(h.holder_id) from app.resolve_authority('FIN', p.id, null, now()) h))), '[]'::jsonb)
                        from public.projects p
                       where exists (select 1 from public.authority_assignments a where a.scope_type = 'project' and a.project_id = p.id
                                       and a.valid_from <= now() and (a.valid_until is null or a.valid_until > now()))),
    'changes', case when v_mgt then (select coalesce(jsonb_agg(jsonb_build_object('id', c.id, 'ref', c.ref, 'mode', c.mode,
                  'state', c.state, 'authority', c.authority, 'reason', c.reason, 'starts_at', c.starts_at, 'ends_at', c.ends_at,
                  'project', (select p.ref || ' ' || p.name from public.projects p where p.id = c.project_id),
                  'tec_holder', app.person_name(c.tec_holder_id), 'fin_holder', app.person_name(c.fin_holder_id),
                  'holder', app.person_name(c.holder_id), 'covered', app.person_name(c.covered_person_id),
                  'proposed_by', app.person_name(c.proposed_by), 'created_at', c.created_at,
                  'request_id', (select r.id from public.approval_requests r where r.subject_type = 'routing_change' and r.subject_id = c.id
                                  order by r.requested_at desc limit 1))
                  order by c.created_at desc), '[]'::jsonb)
                  from (select * from public.routing_changes order by created_at desc limit 50) c) end,
    'held', case when v_mgt then (select coalesce(jsonb_agg(jsonb_build_object('gate_id', g.id, 'request_id', r.id, 'ref', r.ref,
               'title', r.title, 'requirement', g.requirement, 'state', g.state, 'hold_reason', g.hold_reason,
               'candidates', (select app.people_names(array_agg(c)) from app.gate_candidates(g.id) c))), '[]'::jsonb)
               from public.approval_gates g join public.approval_requests r on r.id = g.request_id and r.state = 'open'
              where g.requirement in ('TEC', 'FIN') and g.state in ('pending', 'held')) end,
    'can_change', v_mgt);
end $$;

create or replace function public.routing_preview(p jsonb)
returns jsonb language plpgsql stable security definer set search_path = '' as $$
begin
  if not app.person_has_role(app.current_person_id(), 'MGT') then
    perform app.fail('forbidden', 'Only management can preview a routing change.');
  end if;
  return app.routing_preview(p);
end $$;

create or replace function public.search(p_q text)
returns jsonb language plpgsql stable security definer set search_path = '' as $$
declare v_me uuid := app.current_person_id(); v_like text := '%' || replace(replace(btrim(coalesce(p_q, '')), '%', ''), '_', '') || '%';
begin
  if v_me is null then perform app.fail('unauthenticated', 'Sign in with an active Luxurycon account.'); end if;
  if length(btrim(coalesce(p_q, ''))) < 2 then return jsonb_build_object('projects', '[]'::jsonb, 'tasks', '[]'::jsonb, 'documents', '[]'::jsonb, 'people', '[]'::jsonb); end if;
  -- only records the caller may open are returned. A restricted record is never hinted at.
  return jsonb_build_object(
    'projects', (select coalesce(jsonb_agg(x), '[]'::jsonb) from (
        select jsonb_build_object('id', p.id, 'ref', p.ref, 'name', p.name, 'stage', p.stage) x from public.projects p
         where (p.name ilike v_like or p.ref ilike v_like or p.client_name ilike v_like or p.site_location ilike v_like)
           and app.person_can_read_project(v_me, p.id) order by p.updated_at desc limit 20) s),
    'tasks', (select coalesce(jsonb_agg(x), '[]'::jsonb) from (
        select jsonb_build_object('id', t.id, 'ref', t.ref, 'title', t.title, 'state', t.state) x from public.tasks t
         where (t.title ilike v_like or t.ref ilike v_like) and app.person_can_read_task(v_me, t.id)
         order by t.updated_at desc limit 20) s),
    'documents', (select coalesce(jsonb_agg(x), '[]'::jsonb) from (
        select jsonb_build_object('id', d.id, 'ref', d.ref, 'title', d.title, 'class', d.filing_class_code) x from public.documents d
         where (d.title ilike v_like or d.ref ilike v_like or d.external_ref ilike v_like) and app.person_can_read_document(v_me, d.id)
         order by d.updated_at desc limit 20) s),
    'people', (select coalesce(jsonb_agg(x), '[]'::jsonb) from (
        select jsonb_build_object('id', pe.id, 'name', pe.full_name, 'job_title', pe.job_title) x from public.people pe
         where pe.full_name ilike v_like and pe.status = 'active' and not pe.is_service_account order by pe.full_name limit 20) s));
end $$;

-- ACT.A12 Inspect history: management and the assigned read-only reviewer. The inquiry is recorded.
create or replace function public.audit_trail(p_limit int default 200, p_before bigint default null, p_action text default null)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare v_me uuid := app.current_person_id();
begin
  if v_me is null or not (app.person_has_role(v_me, 'MGT') or app.person_has_role(v_me, 'AUD')) then
    perform app.fail('forbidden', 'History inspection is limited to management and the assigned reviewer.');
  end if;
  return jsonb_build_object(
    'events', (select coalesce(jsonb_agg(x), '[]'::jsonb) from (
        select jsonb_build_object('seq', e.seq, 'at', e.occurred_at, 'actor', app.person_name(e.actor_id), 'action', e.action,
                 'subject_type', e.subject_type, 'subject_id', e.subject_id, 'subject_ref', e.subject_ref, 'from', e.from_state,
                 'to', e.to_state, 'reason', e.reason, 'role', e.effective_role) x
          from public.events e
         where (p_before is null or e.seq < p_before) and (p_action is null or e.action ilike p_action || '%')
         order by e.seq desc limit least(greatest(p_limit, 1), 500)) s),
    'refusals', (select coalesce(jsonb_agg(x), '[]'::jsonb) from (
        select jsonb_build_object('at', r.occurred_at, 'actor', app.person_name(r.actor_id), 'operation', r.operation,
                 'code', r.code, 'message', r.message) x
          from public.refusal_log r order by r.id desc limit 100) s));
end $$;

-- People administration (management and the platform operator). Contact details and the login
-- link state are not part of the staff directory that every employee can read.
create or replace function public.admin_people()
returns jsonb language plpgsql stable security definer set search_path = '' as $$
declare v_me uuid := app.current_person_id();
begin
  if v_me is null or not (app.person_has_role(v_me, 'MGT') or app.person_has_role(v_me, 'IT')) then
    perform app.fail('forbidden', 'People administration is limited to management and the platform operator.');
  end if;
  return (select coalesce(jsonb_agg(jsonb_build_object('id', p.id, 'employee_ref', p.employee_ref, 'name', p.full_name,
            'email', p.email, 'phone', p.phone, 'job_title', p.job_title, 'status', p.status,
            'division_id', p.primary_division_id, 'division', (select d.code from public.divisions d where d.id = p.primary_division_id),
            'has_login', p.auth_user_id is not null,
            'roles', (select coalesce(jsonb_agg(jsonb_build_object('id', ra.id, 'role', ra.role_code, 'scope_type', ra.scope_type,
                        'division', (select d.code from public.divisions d where d.id = ra.division_id),
                        'project', (select pr.ref from public.projects pr where pr.id = ra.project_id),
                        'process', (select pc.name from public.processes pc where pc.id = ra.process_id),
                        'valid_until', ra.valid_until, 'duties', ra.duties) order by ra.role_code), '[]'::jsonb)
                        from public.role_assignments ra where ra.person_id = p.id and ra.revoked_at is null
                         and (ra.valid_until is null or ra.valid_until > now())),
            'open_tasks', (select count(*) from public.tasks t where t.owner_id = p.id
                            and t.state in ('assigned', 'ready', 'active', 'blocked', 'correction')))
            order by p.full_name), '[]'::jsonb)
            from public.people p where not p.is_service_account);
end $$;
