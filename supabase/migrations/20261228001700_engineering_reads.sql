-- Volume 10, part 3: decisions, timers, screens' reads, access rules.

-- ---------------------------------------------------------------------------------------------
-- Decisions and timers of this module
-- ---------------------------------------------------------------------------------------------
alter function app.apply_approval(uuid, uuid) rename to apply_approval_renewals;
create or replace function app.apply_approval(p_request uuid, p_actor uuid)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare r public.approval_requests; g text;
begin
  select * into r from public.approval_requests where id = p_request;
  select reason into g from public.approval_gates where request_id = r.id and decided_by = p_actor order by decided_at desc limit 1;
  return case r.subject_type
    when 'submittal' then app.submittal_apply(r, p_actor, 'approve', g)
    when 'defect' then app.defect_apply_concession(r, p_actor, 'approve', g)
    when 'handover_section' then app.handover_apply(r, p_actor, 'approve', g)
    else app.apply_approval_renewals(p_request, p_actor) end;
end $$;

alter function app.apply_rejection(uuid, uuid, text, text, jsonb) rename to apply_rejection_renewals;
create or replace function app.apply_rejection(p_request uuid, p_actor uuid, p_outcome text, p_reason text, p_extra jsonb)
returns void language plpgsql security definer set search_path = '' as $$
declare r public.approval_requests;
begin
  select * into r from public.approval_requests where id = p_request;
  case r.subject_type
    when 'submittal' then perform app.submittal_apply(r, p_actor, p_outcome, p_reason);
    when 'defect' then perform app.defect_apply_concession(r, p_actor, p_outcome, p_reason);
    when 'handover_section' then perform app.handover_apply(r, p_actor, p_outcome, p_reason);
    else perform app.apply_rejection_renewals(p_request, p_actor, p_outcome, p_reason, p_extra);
  end case;
end $$;

alter function app.fire_timer(public.timers) rename to fire_timer_renewals;
create or replace function app.fire_timer(tm public.timers)
returns void language plpgsql security definer set search_path = '' as $$
declare i public.inspections; q public.rfis; v_who uuid; v_key text := 'timer:' || tm.id::text;
begin
  if tm.subject_type = 'inspection' then
    select * into i from public.inspections where id = tm.subject_id;
    if not found or i.state not in ('requested', 'scheduled') then return; end if;
    -- the passing of the planned time never releases anything. It only asks for the result.
    for v_who in select distinct x from unnest(array[i.requested_by, i.reviewer_id]) x loop
      perform app.notify(v_who, 'reminder', 'An inspection is due. Record what happened', i.ref, 'inspection', i.id, i.ref, 'due', v_key || ':' || v_who::text, i.planned_at);
    end loop;
  elsif tm.subject_type = 'rfi' then
    select * into q from public.rfis where id = tm.subject_id;
    if not found or q.state <> 'open' then return; end if;
    for v_who in select distinct x from unnest(array[q.owner_id, (select pm_id from public.projects where id = q.project_id)]) x where x is not null loop
      perform app.notify(v_who, 'escalation', 'A question is past its answer date', q.question, 'rfi', q.id, q.ref, 'overdue', v_key || ':' || v_who::text, q.required_by::timestamptz);
    end loop;
  else
    perform app.fire_timer_renewals(tm);
  end if;
end $$;

-- ---------------------------------------------------------------------------------------------
-- Reads
-- ---------------------------------------------------------------------------------------------
-- Whoever can open the submittal, defect or handover section can see its decision.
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
    when 'submittal' then app.can_read_quality('submittal', r.subject_id, r.project_id)
    when 'defect' then app.can_read_quality('defect', r.subject_id, r.project_id)
    when 'handover_section' then app.person_can_read_project(v_me, r.project_id)
    else false end;
end $$;

create or replace function app.doc_brief(p_document uuid, p_revision uuid default null)
returns jsonb language sql stable security definer set search_path = '' as $$
  select jsonb_build_object('id', d.id, 'ref', d.ref, 'title', case when x.ok then d.title end, 'label', v.label, 'revision_id', case when x.ok then v.id end, 'readable', x.ok)
    from public.documents d left join public.document_revisions v on v.id = coalesce(p_revision, d.current_revision_id),
         lateral (select app.person_can_read_document(app.current_person_id(), d.id) ok) x where d.id = p_document
$$;

create or replace function app.impacts_json(p_kind text, p_cause uuid, p_target uuid)
returns jsonb language sql stable security definer set search_path = '' as $$
  select coalesce(jsonb_agg(to_jsonb(m) || jsonb_build_object('assessed_by_name', app.person_name(m.assessed_by)) order by (m.state = 'awaiting') desc, m.created_at desc), '[]'::jsonb)
    from public.impact_items m where (p_cause is not null and m.cause_id = p_cause) or (p_target is not null and m.target_kind = p_kind and m.target_id = p_target)
$$;

create or replace function app.eng_checkers(p_project uuid)
returns jsonb language sql stable security definer set search_path = '' as $$
  select coalesce(jsonb_agg(jsonb_build_object('value', x.id, 'label', x.full_name) order by x.full_name), '[]'::jsonb) from public.people x where app.person_checks_work(x.id, p_project)
$$;

create or replace function app.inspection_brief(i public.inspections)
returns jsonb language sql stable security definer set search_path = '' as $$
  select jsonb_build_object('id', i.id, 'ref', i.ref, 'project_id', i.project_id, 'check', q.code || ' ' || q.title, 'quality_point_id', q.id, 'stage', q.stage, 'attempt', i.attempt, 'state', i.state, 'result', i.result,
    'planned_at', i.planned_at, 'performed_at', i.performed_at, 'reviewer', app.person_name(i.reviewer_id), 'quantity', i.quantity, 'unit', i.unit, 'accepted_quantity', i.accepted_quantity, 'held_quantity', i.held_quantity,
    'rejected_quantity', i.rejected_quantity, 'where', coalesce((select o.ref || ' ' || o.name from public.production_lots o where o.id = i.lot_id),
      (select case when count(*) <= 6 then string_agg(n.code, ', ' order by length(n.code), n.code) else count(*) || ' positions' end from public.install_points n where n.id = any (i.point_ids) having count(*) > 0), i.location))
    from public.quality_points q where q.id = i.quality_point_id
$$;

create or replace function app.defect_brief(d public.defects)
returns jsonb language sql stable security definer set search_path = '' as $$
  select jsonb_build_object('id', d.id, 'ref', d.ref, 'title', d.title, 'project_id', d.project_id, 'location', d.location, 'state', d.state, 'urgent', d.urgent, 'reported_at', d.reported_at, 'closed_at', d.closed_at,
    'lead', app.person_name(d.lead_id), 'verifier', app.person_name(d.verifier_id), 'residual', d.residual_document_id is not null, 'commercial_event', d.commercial_event,
    'holds', (select a.code || ' ' || a.name from public.activities a where a.id = d.successor_id))
$$;

create or replace function app.eng_can(p_project uuid)
returns jsonb language sql stable security definer set search_path = '' as $$
  select jsonb_build_object('me', x.me, 'member', app.person_works_on(x.me, p_project), 'manager', app.person_manages_project(x.me, p_project), 'checker', app.person_checks_work(x.me, p_project),
    'tec', app.is_authority_holder(x.me, 'TEC', p_project)) from (select app.current_person_id() me) x
$$;

-- The whole technical file of one project, by section.
create or replace function public.get_engineering(p_project uuid, p_view text default 'ready')
returns jsonb language plpgsql stable security definer set search_path = '' as $$
declare pr public.projects; v jsonb; v_until date := app.business_date() + app.policy_int('engineering.lookahead_days', 21);
begin
  if not app.can_read_project(p_project) then return null; end if;
  select * into pr from public.projects where id = p_project;
  v := jsonb_build_object('project', jsonb_build_object('id', pr.id, 'ref', pr.ref, 'name', pr.name, 'stage', pr.stage, 'is_paused', pr.is_paused, 'pm', app.person_name(pr.pm_id)), 'can', app.eng_can(pr.id), 'checkers', app.eng_checkers(pr.id),
    'today', app.business_date(), 'lookahead_until', v_until,
    'packages', (select coalesce(jsonb_agg(jsonb_build_object('id', w.id, 'code', w.code, 'name', w.name, 'state', w.state, 'measurement', w.measurement, 'unit', w.unit, 'baseline_quantity', w.baseline_quantity, 'accepted_quantity', w.accepted_quantity,
        'fraction', app.package_fraction(w), 'weight', w.weight, 'progress_source', w.progress_source) order by w.code), '[]'::jsonb) from public.work_packages w where w.project_id = pr.id and w.state <> 'cancelled'),
    'counts', jsonb_build_object(
      'basis', (select count(*) from public.requirements where project_id = pr.id and state = 'draft') + (select count(*) from public.design_inputs where project_id = pr.id and state in ('missing', 'assumed')) + (select count(*) from public.rfis where project_id = pr.id and state in ('open', 'answered')),
      'impacts', (select count(*) from public.impact_items where project_id = pr.id and state = 'awaiting'),
      'materials', (select count(*) from public.submittals where project_id = pr.id and state in ('draft', 'returned', 'review')),
      'quality', (select count(*) from public.inspections where project_id = pr.id and state in ('requested', 'scheduled', 'pending')) + (select count(*) from public.defects where project_id = pr.id and app.defect_open(state)),
      'work', (select count(*) from public.install_points where project_id = pr.id and state in ('reported', 'verified')), 'progress', (select count(*) from public.progress_entries where project_id = pr.id and state = 'reported')));
  if p_view = 'ready' then
    v := v || jsonb_build_object(
      'fronts', (select coalesce(jsonb_agg(jsonb_build_object('id', f.id, 'ref', f.ref, 'name', f.name, 'location', f.location, 'lead', app.person_name(f.lead_id), 'blockers', app.front_blockers(f.id),
          'open', (select count(*) from public.install_points n where n.front_id = f.id and n.state = 'open')) order by f.ref), '[]'::jsonb) from public.work_fronts f where f.project_id = pr.id and f.state = 'open'),
      'lookahead', (select coalesce(jsonb_agg(jsonb_build_object('id', a.id, 'code', a.code, 'name', a.name, 'state', a.state, 'owner', app.person_name(a.owner_id), 'forecast_start', a.forecast_start, 'forecast_finish', a.forecast_finish, 'planned_start', a.planned_start,
          'planned_finish', a.planned_finish, 'blockers', case when a.state = 'planned' then app.activity_blockers(a.id) else app.activity_quality_open(a.id) end) order by a.forecast_start, a.code), '[]'::jsonb)
          from public.activities a where a.project_id = pr.id and a.state in ('planned', 'active') and a.forecast_start <= v_until),
      'inspections', (select coalesce(jsonb_agg(app.inspection_brief(i) order by i.planned_at), '[]'::jsonb) from public.inspections i where i.project_id = pr.id and i.state in ('requested', 'scheduled', 'pending')),
      'defects', (select coalesce(jsonb_agg(app.defect_brief(d) order by d.urgent desc, d.reported_at), '[]'::jsonb) from public.defects d where d.project_id = pr.id and app.defect_open(d.state)),
      'documents', (select coalesce(jsonb_agg(jsonb_build_object('document', app.doc_brief(d.id), 'blockers', app.design_blockers(d.id)) order by d.ref), '[]'::jsonb) from public.documents d where d.project_id = pr.id and d.status = 'active' and app.design_blockers(d.id) <> '[]'::jsonb));
  elsif p_view = 'basis' then
    v := v || jsonb_build_object(
      'requirements', (select coalesce(jsonb_agg(to_jsonb(r) || jsonb_build_object('missing', app.requirement_missing(r), 'created_by_name', app.person_name(r.created_by), 'decided_by_name', app.person_name(r.decided_by), 'source', app.doc_brief(r.source_document_id, r.source_revision_id)) order by r.ref), '[]'::jsonb) from public.requirements r where r.project_id = pr.id),
      'inputs', (select coalesce(jsonb_agg(to_jsonb(i) || jsonb_build_object('owner_name', app.person_name(i.owner_id), 'engineer_name', app.person_name(i.engineer_id), 'source', app.doc_brief(i.source_document_id, i.source_revision_id),
          'used_by', (select coalesce(jsonb_agg(app.doc_brief(l.document_id)), '[]'::jsonb) from public.design_links l where l.target_kind = 'input' and l.target_id = i.id)) order by i.ref), '[]'::jsonb) from public.design_inputs i where i.project_id = pr.id and i.state <> 'retired'),
      'rfis', (select coalesce(jsonb_agg(to_jsonb(q) || jsonb_build_object('owner_name', app.person_name(q.owner_id), 'settled_by_name', app.person_name(q.settled_by), 'overdue', q.state = 'open' and q.required_by < app.business_date(), 'document', app.doc_brief(q.document_id), 'response_document', app.doc_brief(q.response_document_id),
          'packages', (select string_agg(w.code, ', ' order by w.code) from public.work_packages w where w.id = any (q.package_ids)), 'held', (select coalesce(jsonb_agg(app.doc_brief(l.document_id)), '[]'::jsonb) from public.design_links l where l.target_kind = 'rfi' and l.target_id = q.id)) order by q.ref desc), '[]'::jsonb) from public.rfis q where q.project_id = pr.id),
      'links', (select coalesce(jsonb_agg(jsonb_build_object('id', l.id, 'document', app.doc_brief(l.document_id), 'kind', l.target_kind, 'used', case l.target_kind
          when 'input' then (select ref || ' ' || name from public.design_inputs where id = l.target_id) when 'rfi' then (select ref from public.rfis where id = l.target_id) when 'submittal' then (select ref || ' ' || model from public.submittals where id = l.target_id)
          when 'requirement' then (select ref from public.requirements where id = l.target_id) else (select ref || ' ' || title || coalesce(' ' || (select label from public.document_revisions where id = l.target_revision_id), '') from public.documents where id = l.target_id) end) order by l.created_at), '[]'::jsonb) from public.design_links l where l.project_id = pr.id),
      'impacts', (select coalesce(jsonb_agg(to_jsonb(m) || jsonb_build_object('assessed_by_name', app.person_name(m.assessed_by)) order by (m.state = 'awaiting') desc, m.created_at desc), '[]'::jsonb) from public.impact_items m where m.project_id = pr.id));
  elsif p_view = 'materials' then
    v := v || jsonb_build_object(
      'submittals', (select coalesce(jsonb_agg(jsonb_build_object('id', s.id, 'ref', s.ref, 'title', s.title, 'manufacturer', s.manufacturer, 'model', s.model, 'state', s.state, 'replaces', (select ref || ' ' || model from public.submittals where id = s.replaces_id), 'to_assess', app.submittal_open_impacts(s.id)) order by s.ref desc), '[]'::jsonb) from public.submittals s where s.project_id = pr.id),
      'requirements', (select coalesce(jsonb_agg(jsonb_build_object('value', r.id, 'label', r.ref || ' ' || left(r.wording, 60)) order by r.ref), '[]'::jsonb) from public.requirements r where r.project_id = pr.id and r.state <> 'withdrawn'),
      'lots', (select coalesce(jsonb_agg(jsonb_build_object('id', o.id, 'ref', o.ref, 'name', o.name, 'maker', o.maker, 'workshop', o.workshop, 'state', o.state, 'quantity', o.quantity, 'unit', o.unit, 'reported', app.lot_reported(o.id), 'factory', app.lot_quantities(o.id, 'factory'), 'site', app.lot_quantities(o.id, 'receiving'),
          'installed', app.lot_installed(o.id), 'promised_on', o.promised_on, 'forecast_on', o.forecast_on) order by o.ref), '[]'::jsonb) from public.production_lots o where o.project_id = pr.id),
      'life', (select coalesce(jsonb_agg(app.life_view(l) || jsonb_build_object('source', app.doc_brief(l.source_document_id, l.source_revision_id)) order by l.ref), '[]'::jsonb) from public.life_records l where l.project_id = pr.id));
  elsif p_view = 'programme' then
    v := v || jsonb_build_object(
      'activities', (select coalesce(jsonb_agg(to_jsonb(a) || jsonb_build_object('owner_name', app.person_name(a.owner_id), 'package', w.code, 'blockers', case when a.state = 'planned' then app.activity_blockers(a.id) else '[]'::jsonb end,
          'links', (select coalesce(jsonb_agg(jsonb_build_object('id', l.id, 'relation', l.relation, 'lag_days', l.lag_days, 'kind', l.kind, 'code', o.code, 'name', o.name)), '[]'::jsonb) from public.activity_links l join public.activities o on o.id = l.predecessor_id where l.activity_id = a.id),
          'entries', (select coalesce(jsonb_agg(to_jsonb(e) || jsonb_build_object('reported_by_name', app.person_name(e.reported_by), 'decided_by_name', app.person_name(e.decided_by), 'document', app.doc_brief(e.document_id)) order by e.work_date desc, e.reported_at desc), '[]'::jsonb) from public.progress_entries e where e.activity_id = a.id),
          'delays', (select coalesce(jsonb_agg(to_jsonb(y) || jsonb_build_object('owner_name', app.person_name(y.owner_id)) order by y.recorded_at desc), '[]'::jsonb) from public.activity_delays y where y.activity_id = a.id)) order by a.planned_start, a.code), '[]'::jsonb)
          from public.activities a join public.work_packages w on w.id = a.package_id where a.project_id = pr.id));
  elsif p_view = 'work' then
    v := v || jsonb_build_object(
      'fronts', (select coalesce(jsonb_agg(jsonb_build_object('id', f.id, 'ref', f.ref, 'name', f.name, 'location', f.location, 'lead', app.person_name(f.lead_id), 'state', f.state, 'package', w.code, 'blockers', case when f.state = 'open' then app.front_blockers(f.id) else '[]'::jsonb end,
          'points', (select jsonb_build_object('total', count(*), 'open', count(*) filter (where n.state = 'open'), 'waiting', count(*) filter (where n.state in ('reported', 'verified')), 'failed', count(*) filter (where n.state = 'failed'), 'accepted', count(*) filter (where n.state = 'accepted')) from public.install_points n where n.front_id = f.id)) order by f.ref), '[]'::jsonb)
          from public.work_fronts f join public.work_packages w on w.id = f.package_id where f.project_id = pr.id));
  elsif p_view = 'quality' then
    v := v || jsonb_build_object(
      'points', (select coalesce(jsonb_agg(to_jsonb(q) || jsonb_build_object('package', w.code, 'reviewer_name', app.person_name(q.reviewer_id), 'decided_by_name', app.person_name(q.decided_by), 'method', app.doc_brief(q.method_document_id, q.method_revision_id), 'ok', q.state = 'active' and app.quality_point_ok(q.id),
          'activity', (select code || ' ' || name from public.activities where id = q.activity_id), 'successor', (select code || ' ' || name from public.activities where id = q.successor_id), 'used', exists (select 1 from public.inspections i where i.quality_point_id = q.id)) order by q.code), '[]'::jsonb)
          from public.quality_points q join public.work_packages w on w.id = q.package_id where q.project_id = pr.id),
      'inspections', (select coalesce(jsonb_agg(app.inspection_brief(i) order by i.requested_at desc), '[]'::jsonb) from public.inspections i where i.project_id = pr.id),
      'defects', (select coalesce(jsonb_agg(app.defect_brief(d) order by app.defect_open(d.state) desc, d.reported_at desc), '[]'::jsonb) from public.defects d where d.project_id = pr.id),
      'impacts', (select coalesce(jsonb_agg(to_jsonb(m) || jsonb_build_object('assessed_by_name', app.person_name(m.assessed_by)) order by m.created_at desc), '[]'::jsonb) from public.impact_items m where m.project_id = pr.id and m.cause_kind = 'build'));
  elsif p_view = 'handover' then
    v := v || jsonb_build_object('blockers', app.handover_blockers(pr.id),
      'sections', (select coalesce(jsonb_agg(to_jsonb(s) || jsonb_build_object('package_codes', (select string_agg(w.code, ', ' order by w.code) from public.work_packages w where w.id = any (s.package_ids)), 'service_owner_name', app.person_name(s.service_owner_id), 'acceptance_document', app.doc_brief(s.acceptance_document_id, s.acceptance_revision_id),
          'request_id', (select r.id from public.approval_requests r where r.subject_type = 'handover_section' and r.subject_id = s.id order by r.requested_at desc limit 1), 'blockers', case when s.state = 'preparing' then app.section_blockers(s) else '[]'::jsonb end,
          'items', (select coalesce(jsonb_agg(to_jsonb(h) || jsonb_build_object('document', app.doc_brief(h.document_id, h.revision_id), 'provided_by_name', app.person_name(h.provided_by), 'decided_by_name', app.person_name(h.decided_by)) order by array_position(array['as_built', 'manuals', 'training', 'spares', 'snags', 'aftercare'], h.kind)), '[]'::jsonb) from public.handover_items h where h.section_id = s.id)) order by s.ref), '[]'::jsonb) from public.handover_sections s where s.project_id = pr.id),
      'obligations', (select coalesce(jsonb_agg(jsonb_build_object('id', o.id, 'kind', o.kind, 'title', o.title, 'task_id', t.id, 'task_ref', t.ref, 'task_state', t.state, 'task_readable', app.person_can_read_task(app.current_person_id(), t.id), 'due_at', t.due_at, 'owner', app.person_name(t.owner_id)) order by t.due_at), '[]'::jsonb) from public.handover_obligations o join public.tasks t on t.id = o.task_id where o.project_id = pr.id));
  end if;
  return v;
end $$;

create or replace function public.get_submittal(p_id uuid)
returns jsonb language plpgsql stable security definer set search_path = '' as $$
declare s public.submittals; v_request uuid;
begin
  select * into s from public.submittals where id = p_id;
  if not found or not app.can_read_quality('submittal', s.id, s.project_id) then return null; end if;
  select id into v_request from public.approval_requests where subject_type = 'submittal' and subject_id = s.id order by requested_at desc limit 1;
  return jsonb_build_object('submittal', to_jsonb(s) || jsonb_build_object('created_by_name', app.person_name(s.created_by), 'decided_by_name', app.person_name(s.decided_by), 'data', app.doc_brief(s.data_document_id, s.data_revision_id), 'package', (select code || ' ' || name from public.work_packages where id = s.package_id),
      'requirement', (select ref || ' ' || wording from public.requirements where id = s.requirement_id), 'replaces', (select jsonb_build_object('id', o.id, 'ref', o.ref, 'manufacturer', o.manufacturer, 'model', o.model, 'compliance', o.compliance) from public.submittals o where o.id = s.replaces_id),
      'replaced_by', (select jsonb_build_object('id', o.id, 'ref', o.ref, 'model', o.model, 'state', o.state) from public.submittals o where o.replaces_id = s.id and o.state <> 'refused' order by o.created_at desc limit 1)),
    'project', (select jsonb_build_object('id', p.id, 'ref', p.ref, 'name', p.name) from public.projects p where p.id = s.project_id), 'can', app.eng_can(s.project_id), 'impacts', app.impacts_json(null, s.id, null),
    'packages', (select coalesce(jsonb_agg(jsonb_build_object('value', w.id, 'label', w.code || ' ' || w.name) order by w.code), '[]'::jsonb) from public.work_packages w where w.project_id = s.project_id and w.state <> 'cancelled'),
    'installed', (select coalesce(jsonb_agg(jsonb_build_object('position', n.code, 'serial', i.serial, 'front_id', n.front_id, 'location', f.location, 'state', n.state) order by length(n.code), n.code), '[]'::jsonb) from public.installations i join public.install_points n on n.id = i.point_id join public.work_fronts f on f.id = n.front_id where i.submittal_id = s.id and i.removed_at is null),
    'life', (select coalesce(jsonb_agg(app.life_view(l)), '[]'::jsonb) from public.life_records l where l.submittal_id = s.id),
    'review', case when v_request is not null then public.get_approval(v_request) end, 'history', app.history('submittal', s.id));
end $$;

create or replace function public.get_lot(p_id uuid)
returns jsonb language plpgsql stable security definer set search_path = '' as $$
declare o public.production_lots;
begin
  select * into o from public.production_lots where id = p_id;
  if not found or not app.can_read_project(o.project_id) then return null; end if;
  return jsonb_build_object('lot', to_jsonb(o) || jsonb_build_object('responsible_name', app.person_name(o.responsible_id), 'released_by_name', app.person_name(o.released_by), 'package', (select code || ' ' || name from public.work_packages where id = o.package_id),
      'submittal', (select jsonb_build_object('id', s.id, 'ref', s.ref, 'model', s.manufacturer || ' ' || s.model, 'state', s.state) from public.submittals s where s.id = o.submittal_id), 'drawing', app.doc_brief(o.drawing_document_id)),
    'project', (select jsonb_build_object('id', p.id, 'ref', p.ref, 'name', p.name) from public.projects p where p.id = o.project_id), 'can', app.eng_can(o.project_id), 'blockers', case when o.state = 'planned' then app.lot_blockers(o) else '[]'::jsonb end,
    'reported', app.lot_reported(o.id), 'factory', app.lot_quantities(o.id, 'factory'), 'site', app.lot_quantities(o.id, 'receiving'), 'installed', app.lot_installed(o.id),
    'reports', (select coalesce(jsonb_agg(to_jsonb(r) || jsonb_build_object('by', app.person_name(r.recorded_by), 'document', app.doc_brief(r.document_id)) order by r.seq desc), '[]'::jsonb) from public.lot_reports r where r.lot_id = o.id),
    'checks', (select coalesce(jsonb_agg(jsonb_build_object('value', q.id, 'label', q.code || ' ' || q.title, 'stage', q.stage, 'witness', q.witness_party, 'notice_hours', q.notice_hours) order by q.code), '[]'::jsonb) from public.quality_points q where q.package_id = o.package_id and q.stage in ('factory', 'receiving') and q.state = 'active'),
    'inspections', (select coalesce(jsonb_agg(app.inspection_brief(i) order by i.requested_at desc), '[]'::jsonb) from public.inspections i where i.lot_id = o.id),
    'defects', (select coalesce(jsonb_agg(app.defect_brief(d) order by d.reported_at desc), '[]'::jsonb) from public.defects d where d.lot_id = o.id), 'impacts', app.impacts_json('lot', null, o.id), 'history', app.history('lot', o.id));
end $$;

create or replace function public.get_work_front(p_id uuid)
returns jsonb language plpgsql stable security definer set search_path = '' as $$
declare f public.work_fronts;
begin
  select * into f from public.work_fronts where id = p_id;
  if not found or not (app.can_read_project(f.project_id) or exists (select 1 from public.work_front_checks c where c.front_id = f.id and c.owner_id = app.current_person_id())) then return null; end if;
  return jsonb_build_object('front', to_jsonb(f) || jsonb_build_object('lead_name', app.person_name(f.lead_id), 'package', (select code || ' ' || name from public.work_packages where id = f.package_id), 'activity', (select code || ' ' || name from public.activities where id = f.activity_id)),
    'project', (select jsonb_build_object('id', p.id, 'ref', p.ref, 'name', p.name) from public.projects p where p.id = f.project_id), 'can', app.eng_can(f.project_id), 'blockers', app.front_blockers(f.id),
    'measure', (select jsonb_build_object('unit', w.unit, 'baseline', w.baseline_quantity, 'accepted', w.accepted_quantity, 'weight', w.weight, 'points', round(coalesce(app.package_fraction(w), 0) * w.weight, 2)) from public.work_packages w where w.id = f.package_id),
    'documents', (select coalesce(jsonb_agg(app.doc_brief(d.document_id) || jsonb_build_object('issue', (select jsonb_build_object('ref', i.ref, 'label', v.label, 'issued_at', i.issued_at, 'zone', i.zone) from public.document_issues i join public.document_revisions v on v.id = i.revision_id where i.id = app.valid_issue(d.document_id, 'installation', f.location, f.package_id)))), '[]'::jsonb) from public.work_front_documents d where d.front_id = f.id),
    'checks', (select coalesce(jsonb_agg(to_jsonb(c) || jsonb_build_object('owner_name', app.person_name(c.owner_id)) order by c.state desc, c.need_by), '[]'::jsonb) from public.work_front_checks c where c.front_id = f.id),
    'points', (select coalesce(jsonb_agg(jsonb_build_object('id', n.id, 'code', n.code, 'item', n.item, 'state', n.state, 'submittal_id', n.submittal_id, 'serial', i.serial, 'lot', (select ref from public.production_lots where id = i.lot_id), 'installed_on', i.installed_on, 'recorded_by', app.person_name(i.recorded_by), 'recorded_by_id', i.recorded_by,
        'verified_by', app.person_name(coalesce(i.accepted_by, i.verified_by)), 'document', app.doc_brief(i.document_id), 'needs', case when n.state in ('reported', 'verified') then app.point_blockers(n.id) else '[]'::jsonb end,
        'defect', (select jsonb_build_object('id', d.id, 'ref', d.ref) from public.defects d where d.point_id = n.id and app.defect_open(d.state) limit 1),
        'removed', (select coalesce(jsonb_agg(jsonb_build_object('serial', z.serial, 'removed_at', z.removed_at, 'reason', z.removal_reason, 'to', z.removed_to, 'condition', z.removed_condition, 'by', app.person_name(z.removed_by)) order by z.removed_at desc), '[]'::jsonb) from public.installations z where z.point_id = n.id and z.removed_at is not null)) order by length(n.code), n.code), '[]'::jsonb)
        from public.install_points n left join public.installations i on i.id = n.installation_id where n.front_id = f.id),
    'lots', (select coalesce(jsonb_agg(jsonb_build_object('value', o.id, 'label', o.ref || ' ' || o.name || ' (' || app.num_text(greatest((app.lot_quantities(o.id, 'receiving') ->> 'accepted')::numeric - app.lot_installed(o.id), 0)) || ' available)') order by o.ref), '[]'::jsonb) from public.production_lots o where o.package_id = f.package_id and o.state <> 'cancelled'),
    'submittals', (select coalesce(jsonb_agg(jsonb_build_object('value', s.id, 'label', s.manufacturer || ' ' || s.model) order by s.ref), '[]'::jsonb) from public.submittals s where s.project_id = f.project_id and s.state = 'approved'),
    'quality', (select coalesce(jsonb_agg(jsonb_build_object('value', q.id, 'label', q.code || ' ' || q.title, 'witness', q.witness_party, 'notice_hours', q.notice_hours) order by q.code), '[]'::jsonb) from public.quality_points q where q.package_id = f.package_id and q.stage = 'installation' and q.state = 'active' and (q.activity_id is null or q.activity_id = f.activity_id)),
    'activities', (select coalesce(jsonb_agg(jsonb_build_object('value', a.id, 'label', a.code || ' ' || a.name) order by a.code), '[]'::jsonb) from public.activities a where a.package_id = f.package_id and a.state <> 'cancelled'),
    'inspections', (select coalesce(jsonb_agg(app.inspection_brief(i) order by i.requested_at desc), '[]'::jsonb) from public.inspections i where i.point_ids && (select coalesce(array_agg(n.id), '{}') from public.install_points n where n.front_id = f.id)), 'history', app.history('work_front', f.id));
end $$;

create or replace function public.get_inspection(p_id uuid)
returns jsonb language plpgsql stable security definer set search_path = '' as $$
declare i public.inspections; q public.quality_points; v_me uuid := app.current_person_id(); v_can jsonb; v_live boolean;
begin
  select * into i from public.inspections where id = p_id;
  if not found or not app.can_read_quality('inspection', i.id, i.project_id) then return null; end if;
  select * into q from public.quality_points where id = i.quality_point_id;
  v_can := app.eng_can(i.project_id); v_live := i.state in ('requested', 'scheduled', 'pending');
  return jsonb_build_object('inspection', to_jsonb(i) || app.inspection_brief(i) || jsonb_build_object('requested_by_name', app.person_name(i.requested_by), 'performed_by_name', app.person_name(i.performed_by), 'decided_by_name', app.person_name(i.decided_by), 'document', app.doc_brief(i.document_id, i.document_revision_id), 'calibration', app.doc_brief(i.calibration_document_id),
      'points', (select coalesce(jsonb_agg(jsonb_build_object('value', n.id, 'label', n.code, 'front_id', n.front_id, 'accepted', n.id = any (i.accepted_point_ids)) order by length(n.code), n.code), '[]'::jsonb) from public.install_points n where n.id = any (i.point_ids))),
    'check', to_jsonb(q) || jsonb_build_object('successor', (select code || ' ' || name from public.activities where id = q.successor_id), 'method', app.doc_brief(q.method_document_id, q.method_revision_id), 'requirement', (select ref || ' ' || coalesce(clause, '') from public.requirements where id = q.requirement_id)),
    'project', (select jsonb_build_object('id', p.id, 'ref', p.ref, 'name', p.name) from public.projects p where p.id = i.project_id), 'blockers', app.inspection_blockers(i), 'checkers', app.eng_checkers(i.project_id),
    'attempts', (select coalesce(jsonb_agg(app.inspection_brief(x) || jsonb_build_object('measured', x.measured) order by x.attempt desc), '[]'::jsonb) from public.inspections x where x.quality_point_id = q.id and x.id <> i.id),
    'defects', (select coalesce(jsonb_agg(app.defect_brief(d)), '[]'::jsonb) from public.defects d where d.inspection_id = i.id), 'impacts', app.impacts_json('inspection', null, i.id), 'history', app.history('inspection', i.id),
    'can', v_can || jsonb_build_object('schedule', i.state in ('requested', 'scheduled') and (v_me = i.reviewer_id or (v_can ->> 'manager')::boolean), 'record', v_live and (v_me = i.reviewer_id or (v_can ->> 'member')::boolean), 'decide', v_live and v_me = i.reviewer_id,
      'cancel', i.state in ('requested', 'scheduled') and (v_me = i.requested_by or (v_can ->> 'manager')::boolean), 'retest', i.state = 'resolved' and (v_can ->> 'member')::boolean and v_me <> q.reviewer_id
        and (i.result in ('partial', 'failed') or app.inspection_open_impact(i.id)) and not exists (select 1 from public.inspections x where x.retest_of_id = i.id and x.state in ('requested', 'scheduled', 'pending'))
        and (app.inspection_open_impact(i.id) or exists (select 1 from public.defects d where d.inspection_id = i.id and d.state = 'ready'))));
end $$;

create or replace function public.get_defect(p_id uuid)
returns jsonb language plpgsql stable security definer set search_path = '' as $$
declare d public.defects; v_me uuid := app.current_person_id(); v_can jsonb; v_lead boolean; v_request uuid; v_open boolean; v_text text; v_who text; v_retest public.inspections; v_worked boolean;
begin
  select * into d from public.defects where id = p_id;
  if not found or not app.can_read_quality('defect', d.id, d.project_id) then return null; end if;
  v_can := app.eng_can(d.project_id); v_open := app.defect_open(d.state);
  v_lead := v_me = d.lead_id or (v_can ->> 'manager')::boolean or (v_can ->> 'tec')::boolean;
  select id into v_request from public.approval_requests where subject_type = 'defect' and subject_id = d.id order by requested_at desc limit 1;
  select x.* into v_retest from public.inspections x where x.retest_of_id = d.inspection_id and (d.point_id is null or d.point_id = any (x.point_ids)) and x.state <> 'cancelled' and x.result is distinct from 'not_performed' order by x.attempt desc limit 1;
  v_worked := exists (select 1 from public.defect_corrections c join public.tasks t on t.id = c.task_id where c.defect_id = d.id and t.owner_id = v_me);
  v_text := case d.state when 'reported' then 'State what is affected and what is on hold.' when 'contained' then 'Decide what will be done and assign it.' when 'correcting' then 'The correction is in progress.'
    when 'ready' then case when d.inspection_id is not null and d.disposition <> 'rejection' and v_retest.id is null then 'Corrected. Request the retest of the failed check.' when v_retest.state in ('requested', 'scheduled', 'pending') then 'Corrected. The retest is waiting for its result.' else 'Corrected. The verifier decides whether it can be closed.' end
    when 'concession' then 'A concession is waiting for the technical and commercial decisions.' when 'no_defect' then 'A reviewer found no defect. The observation is kept.' else 'Closed.' end;
  v_who := case d.state when 'correcting' then (select app.person_name(t.owner_id) from public.defect_corrections c join public.tasks t on t.id = c.task_id where c.defect_id = d.id order by c.round desc limit 1)
    when 'ready' then case when d.inspection_id is not null and d.disposition <> 'rejection' and v_retest.id is null then app.person_name(d.lead_id) else app.person_name(d.verifier_id) end
    when 'concession' then (select app.people_names(array_agg(x)) from public.approval_gates g, lateral app.gate_candidates(g.id) x where g.request_id = v_request and g.state in ('pending', 'held')) when 'reported' then app.person_name(d.lead_id) when 'contained' then app.person_name(d.lead_id) end;
  return jsonb_build_object('defect', to_jsonb(d) || app.defect_brief(d) || jsonb_build_object('reporter', app.person_name(d.reporter_id), 'closed_by_name', app.person_name(d.closed_by), 'package', (select code || ' ' || name from public.work_packages where id = d.package_id), 'document', app.doc_brief(d.document_id), 'concession_document', app.doc_brief(d.concession_document_id),
      'residual_document', app.doc_brief(d.residual_document_id), 'inspection', (select jsonb_build_object('id', i.id, 'ref', i.ref, 'result', i.result) from public.inspections i where i.id = d.inspection_id), 'lot', (select jsonb_build_object('id', o.id, 'ref', o.ref, 'name', o.name) from public.production_lots o where o.id = d.lot_id),
      'point', (select jsonb_build_object('code', n.code, 'front_id', n.front_id) from public.install_points n where n.id = d.point_id), 'recurrence', (select jsonb_build_object('id', o.id, 'ref', o.ref) from public.defects o where o.id = d.recurrence_of)),
    'project', (select jsonb_build_object('id', p.id, 'ref', p.ref, 'name', p.name) from public.projects p where p.id = d.project_id), 'next', jsonb_build_object('text', v_text, 'holder_names', v_who),
    'retest', case when v_retest.id is not null then app.inspection_brief(v_retest) end, 'checkers', app.eng_checkers(d.project_id),
    'activities', (select coalesce(jsonb_agg(jsonb_build_object('value', a.id, 'label', a.code || ' ' || a.name) order by a.code), '[]'::jsonb) from public.activities a where a.project_id = d.project_id and a.state in ('planned', 'active')),
    'corrections', (select coalesce(jsonb_agg(to_jsonb(c) || jsonb_build_object('task_ref', t.ref, 'task_state', t.state, 'owner', app.person_name(t.owner_id), 'due_at', t.due_at, 'decided_by_name', app.person_name(c.decided_by), 'document', app.doc_brief(c.document_id), 'task_readable', app.person_can_read_task(v_me, t.id)) order by c.round desc), '[]'::jsonb) from public.defect_corrections c join public.tasks t on t.id = c.task_id where c.defect_id = d.id),
    'review', case when v_request is not null then public.get_approval(v_request) end, 'history', app.history('defect', d.id),
    'can', v_can || jsonb_build_object('contain', v_lead and d.state in ('reported', 'contained', 'correcting', 'ready'), 'assign', v_lead and d.state = 'contained', 'concession', v_lead and d.state = 'contained', 'retest', d.state = 'ready' and d.inspection_id is not null and d.disposition <> 'rejection' and (v_retest.id is null or (v_retest.state = 'resolved' and app.defect_held_left(d) > 0)) and (v_can ->> 'member')::boolean and v_me <> d.verifier_id,
      'verify', d.state = 'ready' and v_me = d.verifier_id and not v_worked and (d.inspection_id is null or d.disposition = 'rejection' or (v_retest.state = 'resolved' and app.defect_held_left(d) = 0)), 'set_verifier', v_lead and d.state in ('correcting', 'ready'),
      'dismiss', d.state in ('reported', 'contained') and d.inspection_id is null and (v_can ->> 'checker')::boolean and v_me not in (d.reporter_id, d.lead_id), 'residual', v_open and (v_can ->> 'manager')::boolean, 'recur', not v_open));
end $$;

-- Across every project the caller can open: what failed, what is due, what waits.
create or replace function public.quality_overview()
returns jsonb language plpgsql stable security definer set search_path = '' as $$
declare v_me uuid := app.current_person_id(); v_ids uuid[];
begin
  select coalesce(array_agg(p.id), '{}') into v_ids from public.projects p where app.person_can_read_project(v_me, p.id);
  return jsonb_build_object(
    'projects', (select coalesce(jsonb_object_agg(p.id, p.ref || ' ' || p.name), '{}'::jsonb) from public.projects p where p.id = any (v_ids)
      or p.id in (select project_id from public.defects d where app.person_in_quality(v_me, 'defect', d.id)) or p.id in (select project_id from public.inspections i where app.person_in_quality(v_me, 'inspection', i.id))),
    'defects', (select coalesce(jsonb_agg(app.defect_brief(d) order by d.urgent desc, d.reported_at), '[]'::jsonb) from public.defects d where app.defect_open(d.state) and (d.project_id = any (v_ids) or app.person_in_quality(v_me, 'defect', d.id))),
    'inspections', (select coalesce(jsonb_agg(app.inspection_brief(i) order by i.planned_at), '[]'::jsonb) from public.inspections i where i.state in ('requested', 'scheduled', 'pending') and (i.project_id = any (v_ids) or app.person_in_quality(v_me, 'inspection', i.id))),
    'closed', (select coalesce(jsonb_agg(x), '[]'::jsonb) from (select app.defect_brief(d) x from public.defects d where not app.defect_open(d.state) and (d.project_id = any (v_ids) or app.person_in_quality(v_me, 'defect', d.id)) order by d.closed_at desc limit 40) z),
    'failed_30', (select count(*) from public.inspections i where i.project_id = any (v_ids) and i.result in ('failed', 'partial') and i.decided_at > now() - interval '30 days'),
    'questions_overdue', (select count(*) from public.rfis q where q.project_id = any (v_ids) and q.state = 'open' and q.required_by < app.business_date()),
    'late_activities', (select count(*) from public.activities a where a.project_id = any (v_ids) and a.state in ('planned', 'active') and a.forecast_finish > a.planned_finish));
end $$;

-- What holds or depends on one document, for the document page.
create or replace function public.get_document_basis(p_document uuid)
returns jsonb language plpgsql stable security definer set search_path = '' as $$
declare d public.documents;
begin
  select * into d from public.documents where id = p_document;
  if not found or d.project_id is null or not app.person_can_read_document(app.current_person_id(), d.id) or not app.can_read_project(d.project_id) then return null; end if;
  return jsonb_build_object('blockers', app.design_blockers(d.id), 'impacts', app.impacts_json('document', null, d.id), 'can', app.eng_can(d.project_id), 'checkers', app.eng_checkers(d.project_id),
    'links', (select coalesce(jsonb_agg(jsonb_build_object('id', l.id, 'kind', l.target_kind, 'used', case l.target_kind when 'input' then (select ref || ' ' || name from public.design_inputs where id = l.target_id) when 'rfi' then (select ref || ' ' || left(question, 80) from public.rfis where id = l.target_id)
        when 'submittal' then (select ref || ' ' || model from public.submittals where id = l.target_id) when 'requirement' then (select ref || ' ' || left(wording, 80) from public.requirements where id = l.target_id)
        else (select ref || ' ' || title || coalesce(' ' || (select label from public.document_revisions where id = l.target_revision_id), '') from public.documents where id = l.target_id) end) order by l.created_at), '[]'::jsonb) from public.design_links l where l.document_id = d.id),
    'options', (select coalesce(jsonb_agg(x), '[]'::jsonb) from (
      select jsonb_build_object('kind', 'input', 'value', id, 'label', ref || ' ' || name) x from public.design_inputs where project_id = d.project_id and state <> 'retired'
      union all select jsonb_build_object('kind', 'rfi', 'value', id, 'label', ref || ' ' || left(question, 60)) from public.rfis where project_id = d.project_id and state <> 'withdrawn'
      union all select jsonb_build_object('kind', 'submittal', 'value', id, 'label', ref || ' ' || model) from public.submittals where project_id = d.project_id and state not in ('refused', 'replaced')
      union all select jsonb_build_object('kind', 'requirement', 'value', id, 'label', ref || ' ' || left(wording, 60)) from public.requirements where project_id = d.project_id and state <> 'withdrawn'
      union all select jsonb_build_object('kind', 'document', 'value', o.id, 'label', o.ref || ' ' || o.title) from public.documents o where o.project_id = d.project_id and o.id <> d.id and o.status = 'active' and o.filing_class_code in ('FILE.A20', 'FILE.A21', 'FILE.A22', 'FILE.A24', 'FILE.A26')) z));
end $$;

-- Inbox links for records that live inside a project screen.
create or replace function public.engineering_locate(p_type text, p_id uuid)
returns jsonb language plpgsql stable security definer set search_path = '' as $$
declare v_project uuid; v_view text;
begin
  case p_type
    when 'requirement' then select project_id, 'basis' into v_project, v_view from public.requirements where id = p_id;
    when 'design_input' then select project_id, 'basis' into v_project, v_view from public.design_inputs where id = p_id;
    when 'rfi' then select project_id, 'basis' into v_project, v_view from public.rfis where id = p_id;
    when 'activity' then select project_id, 'programme' into v_project, v_view from public.activities where id = p_id;
    when 'quality_point' then select project_id, 'quality' into v_project, v_view from public.quality_points where id = p_id;
    when 'life_record' then select project_id, 'materials' into v_project, v_view from public.life_records where id = p_id;
    when 'handover_section' then select project_id, 'handover' into v_project, v_view from public.handover_sections where id = p_id;
    else return null;
  end case;
  if v_project is null or not app.can_read_project(v_project) then return null; end if;
  return jsonb_build_object('project_id', v_project, 'view', v_view);
end $$;

create or replace function public.defect_for_task(p_task uuid)
returns jsonb language sql stable security definer set search_path = '' as $$
  select jsonb_build_object('id', d.id, 'ref', d.ref, 'title', d.title) from public.defect_corrections c join public.defects d on d.id = c.defect_id
   where c.task_id = p_task and app.can_read_quality('defect', d.id, d.project_id) limit 1
$$;

-- ---------------------------------------------------------------------------------------------
-- Home and search
-- ---------------------------------------------------------------------------------------------
alter function public.my_work() set schema app;
alter function app.my_work() rename to my_work_renewals;
create or replace function public.my_work()
returns jsonb language plpgsql stable security definer set search_path = '' as $$
declare v jsonb := app.my_work_renewals(); m uuid := app.current_person_id(); v_more jsonb;
begin
  select coalesce(jsonb_agg(x), '[]'::jsonb) into v_more from (
    select n as x from jsonb_array_elements(v -> 'next') n
    union all
    select jsonb_build_object('kind', 'quality', 'rank', case when i.state = 'pending' then 14 else 32 end, 'type', 'inspection', 'id', i.id, 'ref', i.ref, 'title', q.code || ' ' || q.title, 'due_at', i.planned_at,
             'action', case when i.state = 'pending' then 'Decide the inspection result' when i.planned_at < now() then 'Record what happened at the visit' when i.state = 'requested' then 'Confirm the inspection visit' else 'Inspection visit planned' end)
      from public.inspections i join public.quality_points q on q.id = i.quality_point_id where i.reviewer_id = m and i.state in ('requested', 'scheduled', 'pending')
    union all
    select jsonb_build_object('kind', 'quality', 'rank', 30, 'type', 'inspection', 'id', i.id, 'ref', i.ref, 'title', q.code || ' ' || q.title, 'due_at', i.planned_at, 'action', 'Record what happened at the visit')
      from public.inspections i join public.quality_points q on q.id = i.quality_point_id where i.requested_by = m and i.state in ('requested', 'scheduled') and i.planned_at < now()
    union all
    select jsonb_build_object('kind', 'quality', 'rank', case when d.urgent then 5 else 15 end, 'type', 'defect', 'id', d.id, 'ref', d.ref, 'title', d.title, 'action', case d.state when 'reported' then 'Contain the defect' when 'contained' then 'Assign the correction' else 'Verify the correction' end, 'since', d.updated_at)
      from public.defects d where (d.lead_id = m and d.state in ('reported', 'contained')) or (d.verifier_id = m and d.state = 'ready')
    union all
    select jsonb_build_object('kind', 'engineering', 'rank', case when i.is_critical then 16 else 28 end, 'type', 'design_input', 'id', i.id, 'ref', i.ref, 'title', i.name, 'due_at', i.need_by, 'action', case i.state when 'missing' then 'Supply a design input' else 'Verify an assumed value' end)
      from public.design_inputs i where i.owner_id = m and i.state in ('missing', 'assumed')
    union all
    select jsonb_build_object('kind', 'engineering', 'rank', case when q.state = 'answered' then 17 when q.required_by < app.business_date() then 13 else 40 end, 'type', 'rfi', 'id', q.id, 'ref', q.ref, 'title', left(q.question, 120), 'due_at', q.required_by, 'action', case q.state when 'answered' then 'Assess the answer' else 'Follow up the question' end)
      from public.rfis q where (q.state = 'open' and q.owner_id = m) or (q.state = 'answered' and q.created_by = m)
    union all
    select jsonb_build_object('kind', 'engineering', 'rank', 19, 'type', 'quality_point', 'id', q.id, 'ref', q.code, 'title', q.title, 'action', 'Confirm or exclude this check') from public.quality_points q where q.state = 'proposed' and q.created_by <> m and app.is_authority_holder(m, 'TEC', q.project_id)
    union all
    select jsonb_build_object('kind', 'engineering', 'rank', 21, 'type', 'work_front', 'id', f.id, 'ref', f.ref, 'title', c.title, 'due_at', c.need_by, 'action', 'Confirm a work front condition') from public.work_front_checks c join public.work_fronts f on f.id = c.front_id where c.owner_id = m and c.state = 'open' and f.state = 'open'
    union all
    select jsonb_build_object('kind', 'engineering', 'rank', 22, 'type', 'work_front', 'id', f.id, 'ref', f.ref, 'title', f.name, 'action', 'Verify ' || count(*) || ' installed position(s)') from public.install_points n join public.work_fronts f on f.id = n.front_id join public.installations i on i.id = n.installation_id
     where n.state in ('reported', 'verified') and i.recorded_by <> m and app.person_manages_project(m, f.project_id) group by f.id
    union all
    select jsonb_build_object('kind', 'engineering', 'rank', 22, 'type', 'activity', 'id', a.id, 'ref', a.code, 'title', a.name, 'action', 'Accept a reported quantity') from public.progress_entries e join public.activities a on a.id = e.activity_id where e.state = 'reported' and e.reported_by <> m and app.person_manages_project(m, a.project_id)
    union all
    select jsonb_build_object('kind', 'engineering', 'rank', 12, 'type', 'engineering_impacts', 'id', p.id, 'ref', p.ref, 'title', p.name, 'action', 'Assess ' || count(*) || ' effect(s) of a change') from public.impact_items z join public.projects p on p.id = z.project_id
     where z.state = 'awaiting' and p.pm_id = m and p.stage not in ('closed', 'cancelled') group by p.id
    union all
    select jsonb_build_object('kind', 'engineering', 'rank', 35, 'type', 'submittal', 'id', s.id, 'ref', s.ref, 'title', s.manufacturer || ' ' || s.model, 'action', 'Correct the submittal', 'detail', s.decision_note) from public.submittals s where s.created_by = m and s.state = 'returned') z;
  return v || jsonb_build_object('next', (select coalesce(jsonb_agg(x order by (x ->> 'rank')::int, x ->> 'due_at' nulls last), '[]'::jsonb) from jsonb_array_elements(v_more) x));
end $$;

alter function public.search(text) set schema app;
alter function app.search(text) rename to search_renewals;
create or replace function public.search(p_q text)
returns jsonb language plpgsql stable security definer set search_path = '' as $$
declare v jsonb := app.search_renewals(p_q); m uuid := app.current_person_id(); l text := '%' || replace(replace(btrim(coalesce(p_q, '')), '%', ''), '_', '') || '%';
begin
  return v || jsonb_build_object('engineering', case when length(btrim(coalesce(p_q, ''))) < 2 then '[]'::jsonb else (select coalesce(jsonb_agg(jsonb_build_object('type', z.t, 'id', z.id, 'ref', z.ref, 'title', z.title, 'state', z.state)), '[]'::jsonb) from (
    select * from (
      select 'defect' t, id, ref, title, state, project_id from public.defects where title ilike l or ref ilike l or location ilike l
      union all select 'inspection', i.id, i.ref, q.code || ' ' || q.title, coalesce(i.result, i.state), i.project_id from public.inspections i join public.quality_points q on q.id = i.quality_point_id where i.ref ilike l or q.title ilike l or q.code ilike l
      union all select 'submittal', id, ref, manufacturer || ' ' || model, state, project_id from public.submittals where ref ilike l or model ilike l or manufacturer ilike l or title ilike l
      union all select 'lot', id, ref, name, state, project_id from public.production_lots where ref ilike l or name ilike l or maker ilike l
      union all select 'work_front', id, ref, name || ', ' || location, state, project_id from public.work_fronts where ref ilike l or name ilike l or location ilike l
      -- p.8: a serial number leads to the place where the unit is fitted
      union all select 'work_front', f.id, f.ref, 'Serial ' || i.serial || ' at ' || n.code || ', ' || f.location, case when i.removed_at is null then n.state else 'removed' end, i.project_id from public.installations i join public.install_points n on n.id = i.point_id join public.work_fronts f on f.id = n.front_id where i.serial ilike l
      union all select 'rfi', id, ref, left(question, 100), state, project_id from public.rfis where ref ilike l or question ilike l
      union all select 'requirement', id, ref, left(wording, 100), state, project_id from public.requirements where ref ilike l or wording ilike l or clause ilike l) y
     where app.person_can_read_project(m, y.project_id) limit 30) z) end);
end $$;

-- ---------------------------------------------------------------------------------------------
-- Settings and catalogue
-- ---------------------------------------------------------------------------------------------
insert into public.policy_settings (key, value, description, status, source_ref) values
  ('engineering.lookahead_days', '21', 'How many days ahead the project screen lists activities and what blocks them.', 'proposed', 'Vol 10 p.10');
update public.form_definitions set entry_mode = 'native', native_path = '/quality' where id in ('E10', 'E11', 'Q04', 'Q07');
update public.form_definitions set entry_mode = 'native', native_path = '/projects' where id in ('F05', 'S05', 'S09', 'Q01', 'Q02', 'Q03', 'Q06');
update public.actions set implemented = true where code in ('E10', 'E11', 'F05', 'S05', 'S09');

-- ---------------------------------------------------------------------------------------------
-- Row level security and privileges
-- ---------------------------------------------------------------------------------------------
do $$
declare t text; f record;
begin
  foreach t in array array['requirements', 'design_inputs', 'rfis', 'design_links', 'impact_items', 'life_records', 'activities', 'activity_delays', 'progress_entries', 'production_lots', 'quality_points', 'work_fronts', 'install_points', 'installations', 'handover_sections', 'handover_obligations'] loop
    execute format('alter table public.%I enable row level security', t);
    execute format('create policy %I on public.%I for select to authenticated using (app.can_read_project(project_id))', t || '_read', t);
  end loop;
  foreach t in array array['submittal', 'inspection', 'defect'] loop
    execute format('alter table public.%I enable row level security', t || 's');
    execute format('create policy %I on public.%I for select to authenticated using (app.can_read_quality(%L, id, project_id))', t || 's_read', t || 's', t);
  end loop;
  -- child rows are visible exactly when their parent row is
  for f in select * from (values ('life_readings', 'life_id', 'life_records'), ('activity_links', 'activity_id', 'activities'), ('lot_reports', 'lot_id', 'production_lots'), ('work_front_documents', 'front_id', 'work_fronts'), ('work_front_checks', 'front_id', 'work_fronts'),
      ('defect_corrections', 'defect_id', 'defects'), ('handover_items', 'section_id', 'handover_sections')) x(child, col, parent) loop
    execute format('alter table public.%I enable row level security', f.child);
    execute format('create policy %I on public.%I for select to authenticated using (exists (select 1 from public.%I p where p.id = %I))', f.child || '_read', f.child, f.parent, f.col);
  end loop;
  foreach t in array array['requirements', 'design_inputs', 'rfis', 'submittals', 'design_links', 'impact_items', 'life_records', 'life_readings', 'activities', 'activity_links', 'activity_delays', 'progress_entries', 'production_lots', 'lot_reports',
      'quality_points', 'work_fronts', 'work_front_documents', 'work_front_checks', 'install_points', 'installations', 'inspections', 'defects', 'defect_corrections', 'handover_sections', 'handover_items', 'handover_obligations'] loop
    execute format('revoke all on public.%I from public, anon, authenticated, service_role', t);
    execute format('grant select on public.%I to authenticated, service_role', t);
  end loop;
end $$;

-- New functions arrive closed. Only the reads below and one policy helper are opened.
do $$
declare f record;
begin
  for f in select p.oid::regprocedure as sig from pg_proc p join pg_namespace n on n.oid = p.pronamespace
            where n.nspname in ('app', 'public')
              and (p.proacl is null
                or exists (select 1 from aclexplode(p.proacl) a where a.grantee = 0)
                or (n.nspname = 'app' and p.proname in ('my_work_renewals', 'search_renewals', 'person_can_read_document_core', 'document_submit_core', 'project_request_handover_core'))
                or (n.nspname = 'public' and p.proname in ('get_engineering', 'get_submittal', 'get_lot', 'get_work_front', 'get_inspection', 'get_defect', 'quality_overview', 'get_document_basis', 'engineering_locate', 'defect_for_task', 'my_work', 'search'))) loop
    execute 'revoke all on function ' || f.sig || ' from public, anon, authenticated, service_role';
  end loop;
end $$;
grant execute on function app.can_read_quality(text, uuid, uuid) to authenticated;
grant execute on function public.get_engineering(uuid, text) to authenticated;
grant execute on function public.get_submittal(uuid) to authenticated;
grant execute on function public.get_lot(uuid) to authenticated;
grant execute on function public.get_work_front(uuid) to authenticated;
grant execute on function public.get_inspection(uuid) to authenticated;
grant execute on function public.get_defect(uuid) to authenticated;
grant execute on function public.quality_overview() to authenticated;
grant execute on function public.get_document_basis(uuid) to authenticated;
grant execute on function public.engineering_locate(text, uuid) to authenticated;
grant execute on function public.defect_for_task(uuid) to authenticated;
grant execute on function public.my_work() to authenticated;
grant execute on function public.search(text) to authenticated;
