-- 0012 Management brief and progress history
--
-- Two read functions behind the dashboard (Vol 12 p.4, Vol 13 p.7). Both resolve the caller
-- from the session and count only records that person may open, so a figure and the list
-- behind it always describe the same population.

create or replace function public.dashboard_brief()
returns jsonb language plpgsql stable security definer set search_path = '' as $$
declare
  v_me uuid := app.current_person_id(); v_is_mgt boolean; v_is_doc boolean;
  v_projects uuid[]; v_attention jsonb; v_coverage jsonb; v_changes jsonb; v_commercial jsonb;
begin
  if v_me is null then perform app.fail('unauthenticated', 'Sign in with an active Luxurycon account.'); end if;
  v_is_mgt := app.person_has_role(v_me, 'MGT');
  v_is_doc := exists (select 1 from public.role_assignments ra where ra.person_id = v_me and ra.role_code = 'DOC'
                        and ra.revoked_at is null and app.person_has_role(v_me, 'DOC', ra.project_id));

  select coalesce(array_agg(p.id), '{}') into v_projects from public.projects p
   where p.stage <> 'draft' and app.person_can_read_project(v_me, p.id);

  -- Each affected record appears once, with every reason, who can clear it and what they do.
  with open_tasks as materialized (
    select t.* from public.tasks t
     where t.kind = 'controlled' and t.state in ('assigned', 'ready', 'active', 'blocked', 'correction')
       and (t.state = 'blocked' or t.due_at < now())
       and (v_is_mgt or app.person_can_read_task(v_me, t.id))
  ), gates as materialized (
    select g.*, q.ref as q_ref, q.title as q_title, q.project_id as q_project, q.id as q_id,
           (select array_agg(c) from app.gate_candidates(g.id) c) as candidates
      from public.approval_gates g join public.approval_requests q on q.id = g.request_id and q.state = 'open'
     where g.state in ('pending', 'held')
       and (v_is_mgt or q.requested_by = v_me or (select c.ok from app.gate_check(g.id, v_me) c)
            or (q.project_id is not null and app.person_manages_project(v_me, q.project_id)))
  ), issues as (
    select 'task' as kind, t.id, t.ref, t.title, t.project_id, 1 as rank,
           'On hold: ' || b.impact as reason, app.person_name(b.follow_up_owner_id) as holder,
           b.follow_up_owner_id = v_me as mine, 'Remove the hold or post an update' as action, b.raised_at as since,
           b.next_check_at < now() as late
      from open_tasks t join public.task_blockers b on b.task_id = t.id and b.state = 'open'
    union all
    select 'task', t.id, t.ref, t.title, t.project_id, 2, 'Overdue', app.person_name(t.owner_id), t.owner_id = v_me,
           'Finish it, or ask for a new due time', t.due_at, true
      from open_tasks t where t.due_at < now()
    union all
    select 'approval', g.q_id, g.q_ref, g.q_title, g.q_project, 0,
           coalesce(g.hold_reason, 'No eligible approver'), null, false,
           'Management assigns an alternate decision maker', g.opened_at, true
      from gates g where g.state = 'held' or g.candidates is null
    union all
    select 'approval', g.q_id, g.q_ref, g.q_title, g.q_project, 1, 'Decision past its review time', app.people_names(g.candidates),
           v_me = any (g.candidates), 'Decide', g.due_at, true
      from gates g where g.state = 'pending' and g.candidates is not null and g.due_at < now()
    union all
    select 'project', p.id, p.ref, p.name, p.id, 2, 'Paused: ' || coalesce(p.pause_reason, 'no reason recorded'),
           (select app.people_names(array_agg(x)) from app.people_with_role('MGT') x), v_is_mgt,
           'Resume it or decide its future', p.paused_at, p.pause_review_date < app.business_date()
      from public.projects p where p.id = any (v_projects) and p.is_paused and p.stage not in ('closed', 'unsuccessful', 'terminated')
    union all
    select 'project', p.id, p.ref, p.name, p.id, 0, 'No project owner', null, false, 'Management names an owner', p.updated_at, true
      from public.projects p where p.id = any (v_projects) and p.pm_id is null
       and p.stage in ('pursuit', 'submitted', 'awarded', 'mobilizing', 'executing', 'testing', 'aftercare')
    union all
    select 'project', p.id, p.ref, p.name, p.id, 2, 'Progress basis missing: ' || (app.project_progress(p.id) ->> 'reason'),
           app.person_name(p.pm_id), p.pm_id = v_me, 'Correct the baseline', null, false
      from public.projects p where p.id = any (v_projects) and p.stage in ('executing', 'testing')
       and app.project_progress(p.id) ->> 'status' <> 'ok'
    union all
    select 'project', p.id, p.ref, p.name, p.id, 2, 'Site update missing for ' || to_char(rp.business_date, 'DD Mon'),
           app.person_name(p.pm_id), p.pm_id = v_me, 'Obtain the late log', rr.cutoff_at, true
      from public.reports rp join public.projects p on p.id = rp.project_id join public.report_runs rr on rr.id = rp.run_id
     where rp.project_id = any (v_projects) and rp.input_status = 'update_missing'
       and rp.business_date = (select max(business_date) from public.report_runs)
    union all
    select coalesce(case when e.subject_id is not null then e.subject_type end, 'exception'), coalesce(e.subject_id, e.id), e.subject_ref,
           e.summary, e.project_id, 1, e.summary, app.person_name(e.owner_id), e.owner_id = v_me,
           coalesce(e.action_needed, 'Resolve the exception'), e.opened_at, false
      from public.exceptions e where e.state = 'open' and (v_is_mgt or e.owner_id = v_me)
  ), merged as (
    select i.kind, i.id, (array_agg(i.ref order by i.rank))[1] as ref,
           (array_agg(i.title order by i.rank desc))[1] as title,
           (array_agg(i.project_id order by i.rank))[1] as project_id, min(i.rank) as rank,
           jsonb_agg(distinct i.reason) as reasons,
           (array_agg(i.holder order by i.rank))[1] as holder, bool_or(coalesce(i.mine, false)) as mine,
           (array_agg(i.action order by i.rank))[1] as action, min(i.since) as since, bool_or(coalesce(i.late, false)) as late
      from issues i group by i.kind, i.id
  )
  select coalesce(jsonb_agg(jsonb_build_object('kind', m.kind, 'id', m.id, 'ref', m.ref, 'title', m.title, 'reasons', m.reasons,
           'holder', m.holder, 'mine', m.mine, 'action', m.action, 'since', m.since, 'late', m.late,
           'project_ref', p.ref, 'project_name', p.name, 'division', d.code)
           order by m.rank, m.late desc, m.since nulls last, m.ref), '[]'::jsonb)
    into v_attention
    from merged m left join public.projects p on p.id = m.project_id left join public.divisions d on d.id = p.lead_division_id;

  -- K01 and K02 for the last 14 runs, over the reports this person may open.
  select coalesce(jsonb_agg(jsonb_build_object('business_date', s.business_date, 'expected', s.expected, 'produced', s.produced,
           'complete', s.complete, 'missing', s.missing, 'pending', s.pending) order by s.business_date), '[]'::jsonb)
    into v_coverage
    from (select rr.business_date, count(rp.id) as expected, count(rp.id) filter (where rp.produced) as produced,
                 count(rp.id) filter (where rp.produced and rp.input_status in ('complete', 'no_activity_confirmed')) as complete,
                 count(rp.id) filter (where rp.input_status = 'update_missing') as missing,
                 count(rp.id) filter (where rp.input_status = 'pending_review') as pending
            from (select * from public.report_runs order by business_date desc limit 14) rr
            join public.reports rp on rp.run_id = rr.id
           where v_is_mgt or (rp.project_id is not null and rp.project_id = any (v_projects))
              or (rp.process_id is not null and app.person_can_read_process(v_me, rp.process_id))
           group by rr.business_date) s;

  -- What changed in the last seven days. Prices, access changes and file openings stay out.
  select coalesce(jsonb_agg(x order by (x ->> 'seq')::bigint desc), '[]'::jsonb) into v_changes from (
    select jsonb_build_object('seq', e.seq, 'at', e.occurred_at, 'actor', app.person_name(e.actor_id), 'action', e.action,
             'subject_type', e.subject_type, 'subject_id', e.subject_id, 'subject_ref', e.subject_ref,
             'title', case e.subject_type when 'task' then (select t.title from public.tasks t where t.id = e.subject_id)
                                          when 'project' then (select p.name from public.projects p where p.id = e.subject_id)
                                          when 'document' then (select d.title from public.documents d where d.id = e.subject_id) end) x
      from public.events e
     where e.project_id = any (v_projects) and e.occurred_at > now() - interval '7 days'
       and e.subject_type in ('task', 'project', 'document')
       and e.action not in ('COMMERCIAL.UPDATE', 'FILE.OPEN', 'PACKAGE.SAVE')
       and case e.subject_type when 'task' then app.person_can_read_task(v_me, e.subject_id)
                               when 'document' then app.person_can_read_document(v_me, e.subject_id) else true end
     order by e.seq desc limit 20) s;

  -- Commercial position: only for holders of the financial authority and those granted cost access.
  select jsonb_agg(jsonb_build_object('project_id', p.id, 'ref', p.ref, 'name', p.name, 'stage', p.stage, 'currency', c.currency,
           'contract_value', c.contract_value, 'preliminary_value', c.preliminary_value, 'pursuit_allowance', c.pursuit_allowance,
           'pursuit_spend', c.pursuit_spend, 'pursuit_spend_confirmed', c.pursuit_spend_confirmed) order by p.ref)
    into v_commercial
    from public.projects p join public.project_commercials c on c.project_id = p.id
   where p.id = any (v_projects) and p.stage not in ('closed', 'unsuccessful') and app.person_can_read_commercial(v_me, p.id);

  return jsonb_build_object(
    'as_of', now(),
    'authority', jsonb_build_object(
      'tec', (select jsonb_build_object('name', app.person_name(h.holder_id), 'basis', h.basis, 'status', h.status,
                 'original', app.person_name(h.original_holder_id)) from app.resolve_authority('TEC', null) h),
      'fin', (select jsonb_build_object('name', app.person_name(h.holder_id), 'basis', h.basis, 'status', h.status,
                 'original', app.person_name(h.original_holder_id)) from app.resolve_authority('FIN', null) h)),
    'attention', v_attention,
    'coverage', v_coverage,
    'changes', v_changes,
    'commercial', v_commercial,
    -- K05: overdue items over open items that have a deadline; undated items are listed separately
    'overdue_work', case when v_is_mgt then (select jsonb_build_object(
        'overdue', count(*) filter (where t.due_at < now()), 'dated', count(*) filter (where t.due_at is not null),
        'undated', count(*) filter (where t.due_at is null))
        from public.tasks t where t.kind = 'controlled' and t.state in ('assigned', 'ready', 'active', 'blocked', 'correction')) end,
    -- the same open work once more, each task in one group only: late comes before on hold
    'task_split', (select jsonb_build_object(
        'late', count(*) filter (where t.state <> 'review' and t.due_at < now()),
        'blocked', count(*) filter (where t.state = 'blocked' and (t.due_at is null or t.due_at >= now())),
        'to_accept', count(*) filter (where t.state = 'assigned' and (t.due_at is null or t.due_at >= now())),
        'working', count(*) filter (where t.state in ('ready', 'active', 'correction') and (t.due_at is null or t.due_at >= now())),
        'review', count(*) filter (where t.state = 'review'))
        from public.tasks t where t.state in ('assigned', 'ready', 'active', 'blocked', 'correction', 'review')
         and case when v_is_mgt then t.kind = 'controlled' else t.owner_id = v_me end),
    'my_records', jsonb_build_object(
      'to_acknowledge', (select coalesce(jsonb_agg(jsonb_build_object('document_id', d.id, 'ref', d.ref, 'title', d.title,
            'issue_ref', i.ref, 'since', r.dispatched_at) order by r.dispatched_at), '[]'::jsonb)
          from public.document_issue_recipients r join public.document_issues i on i.id = r.issue_id and i.status = 'current'
          join public.documents d on d.id = i.document_id
         where r.person_id = v_me and r.ack_required and r.acknowledged_at is null),
      'held', (select coalesce(jsonb_agg(jsonb_build_object('ref', ci.ref, 'title', d.title, 'due', ci.expected_return,
            'overdue', ci.expected_return < now()) order by ci.expected_return nulls last), '[]'::jsonb)
          from public.custody_items ci join public.documents d on d.id = ci.document_id
         where ci.holder_id = v_me and ci.status in ('checked_out', 'in_transfer'))),
    'distribution', case when v_is_mgt or v_is_doc then (select jsonb_build_object(
        'unacknowledged', count(*) filter (where r.acknowledged_at is null and r.ack_required and i.status = 'current'),
        'recalls_open', count(*) filter (where r.recall_state = 'pending'))
        from public.document_issue_recipients r join public.document_issues i on i.id = r.issue_id
       where app.person_can_read_document(v_me, i.document_id)) end);
end $$;

-- Accepted and planned progress as each daily report froze them (K06, K07). Earlier points keep
-- the figures and the baseline they were published with.
create or replace function public.project_progress_history(p_project uuid, p_days int default 60)
returns jsonb language plpgsql stable security definer set search_path = '' as $$
declare v_me uuid := app.current_person_id();
begin
  if v_me is null or not app.person_can_read_project(v_me, p_project) then return null; end if;
  return (select coalesce(jsonb_agg(jsonb_build_object('date', rp.business_date, 'report_id', rp.id,
            'accepted', (e.content -> 'progress' ->> 'accepted_pct')::numeric,
            'planned', (e.content -> 'progress' ->> 'planned_pct')::numeric,
            'baseline', (e.content -> 'progress' ->> 'baseline_revision')::int) order by rp.business_date), '[]'::jsonb)
     from public.reports rp join public.report_editions e on e.report_id = rp.id and e.edition = rp.current_edition
    where rp.project_id = p_project and rp.produced
      and rp.business_date > app.business_date() - least(greatest(p_days, 7), 366)
      and e.content -> 'progress' ->> 'accepted_pct' is not null);
end $$;

revoke all on function public.dashboard_brief() from public, anon, authenticated, service_role;
revoke all on function public.project_progress_history(uuid, int) from public, anon, authenticated, service_role;
grant execute on function public.dashboard_brief() to authenticated;
grant execute on function public.project_progress_history(uuid, int) to authenticated;
