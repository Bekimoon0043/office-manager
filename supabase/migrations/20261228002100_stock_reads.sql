-- Volume 08, part 4: decisions, timers, project closure, screens' reads, access rules.

-- ---------------------------------------------------------------------------------------------
-- Decisions and timers of this module
-- ---------------------------------------------------------------------------------------------
create or replace function app.stock_decide(r public.approval_requests, p_actor uuid, p_outcome text, p_reason text)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare i public.stock_items; t public.stock_transfers; v_ok boolean := p_outcome = 'approve';
begin
  case r.subject_type
    when 'stock_item' then
      update public.stock_items set state = case when v_ok then 'active' else 'provisional' end, decision_note = coalesce(p_reason, decision_note) where id = r.subject_id returning * into i;
      perform app.notify(i.created_by, case when v_ok then 'info' else 'action' end, case when v_ok then 'The item is approved for use' else 'The item needs correction' end, coalesce(p_reason, i.name), 'stock_item', i.id, i.ref, 'decided', 'stock-item:' || r.id::text);
      perform app.log_event(p_actor, 'S01', 'stock_item', i.id, i.ref, null, 'review', i.state, null, p_reason);
    when 'stock_transfer' then
      select * into t from public.stock_transfers where id = r.subject_id for update;
      if v_ok then perform app.transfer_authorize(t.id, p_actor);
      else update public.stock_transfers set state = 'cancelled', close_reason = p_reason, closed_at = now() where id = t.id; end if;
      perform app.notify(t.requested_by, 'info', case when v_ok then 'The transfer was agreed' else 'The transfer was not agreed' end, coalesce(p_reason, t.reason), 'stock_transfer', t.id, t.ref, 'decided', 'stock-transfer:' || r.id::text);
      perform app.log_event(p_actor, 'S08.DECIDE', 'stock_transfer', t.id, t.ref, r.project_id, 'requested', case when v_ok then 'authorized' else 'cancelled' end, null, p_reason);
    when 'stock_count' then return app.count_apply(r, p_actor, p_outcome, p_reason);
    when 'stock_adjustment' then return app.adjust_apply(r, p_actor, p_outcome, p_reason);
    when 'stock_disposal' then return app.disposal_apply(r, p_actor, p_outcome, p_reason);
  end case;
  return jsonb_build_object('id', r.subject_id);
end $$;

alter function app.apply_approval(uuid, uuid) rename to apply_approval_engineering;
create or replace function app.apply_approval(p_request uuid, p_actor uuid)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare r public.approval_requests; g text;
begin
  select * into r from public.approval_requests where id = p_request;
  if r.subject_type not in ('stock_item', 'stock_transfer', 'stock_count', 'stock_adjustment', 'stock_disposal') then return app.apply_approval_engineering(p_request, p_actor); end if;
  select reason into g from public.approval_gates where request_id = r.id and decided_by = p_actor order by decided_at desc limit 1;
  return app.stock_decide(r, p_actor, 'approve', g);
end $$;

alter function app.apply_rejection(uuid, uuid, text, text, jsonb) rename to apply_rejection_engineering;
create or replace function app.apply_rejection(p_request uuid, p_actor uuid, p_outcome text, p_reason text, p_extra jsonb)
returns void language plpgsql security definer set search_path = '' as $$
declare r public.approval_requests;
begin
  select * into r from public.approval_requests where id = p_request;
  if r.subject_type in ('stock_item', 'stock_transfer', 'stock_count', 'stock_adjustment', 'stock_disposal') then perform app.stock_decide(r, p_actor, p_outcome, p_reason);
  else perform app.apply_rejection_engineering(p_request, p_actor, p_outcome, p_reason, p_extra); end if;
end $$;

alter function app.fire_timer(public.timers) rename to fire_timer_engineering;
create or replace function app.fire_timer(tm public.timers)
returns void language plpgsql security definer set search_path = '' as $$
declare k public.stock_issues; t public.stock_transfers; q public.stock_cases; s public.stock_services; b public.stock_batches; l public.stock_locations; x public.stock_balances; v_who uuid; v_name text; v_key text := 'timer:' || tm.id::text; v_project uuid;
begin
  case tm.subject_type
  when 'stock_issue' then
    select * into k from public.stock_issues where id = tm.subject_id;
    if not found or app.issue_out(k.id) + app.issue_out(k.id, 'transit') = 0 then return; end if;
    select i.name into v_name from public.stock_batches y join public.stock_items i on i.id = y.item_id where y.id = k.batch_id;
    select * into l from public.stock_locations where id = k.location_id;
    if tm.stage = 'remind' then perform app.notify(k.holder_id, 'reminder', 'Return this today', v_name, 'stock_issue', k.id, k.ref, 'due', v_key, coalesce(k.extended_to, k.due_on)::timestamptz);
    else
      select pm_id into v_project from public.projects where id = k.project_id;
      for v_who in select distinct y from unnest(array[k.holder_id, l.custodian_id, l.backup_id, v_project]) y where y is not null loop
        perform app.notify(v_who, 'escalation', 'Company goods are overdue', v_name || ' with ' || app.person_name(k.holder_id), 'stock_issue', k.id, k.ref, 'due', v_key || ':' || v_who::text, coalesce(k.extended_to, k.due_on)::timestamptz);
      end loop;
    end if;
  when 'stock_transfer' then
    select * into t from public.stock_transfers where id = tm.subject_id;
    if not found or t.state <> 'sent' then return; end if;
    for v_who in select distinct y from public.stock_locations z, unnest(array[z.custodian_id, z.backup_id, t.sent_by]) y where z.id in (t.from_location_id, t.to_location_id) and y is not null loop
      perform app.notify(v_who, 'escalation', 'Goods have not been confirmed on arrival', t.reason, 'stock_transfer', t.id, t.ref, 'late', v_key || ':' || v_who::text, t.expected_on::timestamptz);
    end loop;
  when 'stock_case' then
    select * into q from public.stock_cases where id = tm.subject_id;
    if not found or q.state <> 'open' then return; end if;
    for v_who in select q.owner_id union select y from app.people_with_role('MGT') y loop
      perform app.notify(v_who, 'escalation', 'A stock discrepancy is past its date', q.title, 'stock_case', q.id, q.ref, 'late', v_key || ':' || v_who::text, q.check_on::timestamptz);
    end loop;
  when 'stock_service' then
    select * into s from public.stock_services where id = tm.subject_id;
    if not found or s.state <> 'away' then return; end if;
    perform app.notify(s.owner_id, 'escalation', 'A unit has not come back from service', coalesce(s.vendor, s.symptom), 'stock_service', s.id, s.ref, 'late', v_key, s.expected_on::timestamptz);
  when 'stock_schedule' then perform app.schedule_due(tm.subject_id);
  when 'stock_batch' then
    select * into b from public.stock_batches where id = tm.subject_id;
    x := app.batch_position(b.id);
    if x.id is null then return; end if;
    select z.* into l from public.stock_locations z where z.id = coalesce(x.location_id, (select location_id from public.stock_issues where id = x.link_id), (select to_location_id from public.stock_transfers where id = x.link_id), (select location_id from public.stock_services where id = x.link_id));
    for v_who in select distinct y from unnest(array[l.custodian_id, case when tm.stage = 'overdue' then (select pm_id from public.projects where id = coalesce(l.project_id, b.for_project_id)) end]) y where y is not null loop
      perform app.notify(v_who, case when tm.stage = 'overdue' then 'escalation' else 'reminder' end, 'Goods must go back to their owner', coalesce(b.owner_name, 'Owner') || ', ' || (select name from public.stock_items where id = b.item_id), 'stock_batch', b.id, b.ref, 'owner', v_key || ':' || v_who::text, b.owner_due_on::timestamptz);
    end loop;
  else perform app.fire_timer_engineering(tm);
  end case;
end $$;

-- ---------------------------------------------------------------------------------------------
-- Who may read what
-- ---------------------------------------------------------------------------------------------
create or replace function app.stock_reads(p_project uuid)
returns boolean language sql stable security definer set search_path = '' as $$
  select case when p_project is null then app.stock_staff(x.me)
      else app.person_can_read_project(x.me, p_project) or app.stock_role(x.me, 'STORE', p_project) or app.stock_role(x.me, 'REV', p_project) or app.stock_finance(x.me) or app.person_has_role(x.me, 'AUD') or app.is_authority_holder(x.me, 'TEC', p_project) end
    from (select app.current_person_id() me) x where x.me is not null
$$;

create or replace function app.can_read_stock(p_type text, p_id uuid)
returns boolean language plpgsql stable security definer set search_path = '' as $$
declare m uuid := app.current_person_id(); v uuid; v2 uuid; a uuid; z uuid;
begin
  if m is null then return false; end if;
  case p_type
    when 'issue' then
      select project_id, holder_id, issued_by into v, a, z from public.stock_issues where id = p_id;
      return found and (coalesce(m in (a, z), false) or app.stock_reads(v));
    when 'transfer' then
      select f.project_id, t.project_id, x.requested_by into v, v2, a from public.stock_transfers x join public.stock_locations f on f.id = x.from_location_id join public.stock_locations t on t.id = x.to_location_id where x.id = p_id;
      return found and (m = a or app.stock_reads(v) or app.stock_reads(v2));
    when 'supply' then select project_id, buyer_id into v, a from public.stock_supplies where id = p_id; return found and (m = a or app.stock_reads(v));
    when 'demand' then select project_id, requested_by into v, a from public.stock_demands where id = p_id; return found and (m = a or app.stock_reads(v));
    when 'case' then select project_id, owner_id, opened_by into v, a, z from public.stock_cases where id = p_id; return found and (coalesce(m in (a, z), false) or app.stock_reads(v));
    when 'service' then
      select l.project_id, s.owner_id, s.requested_by into v, a, z from public.stock_services s left join public.stock_locations l on l.id = s.location_id where s.id = p_id;
      return found and (coalesce(m in (a, z), false) or app.stock_reads(v));
    when 'count' then
      return exists (select 1 from public.stock_counts where id = p_id) and (app.stock_reads(null) or exists (select 1 from public.stock_count_zones where count_id = p_id and counter_id = m) or exists (select 1 from public.stock_count_lines where count_id = p_id and follow_up_id = m));
    when 'adjustment' then select l.project_id into v from public.stock_adjustments x join public.stock_locations l on l.id = x.location_id where x.id = p_id; return found and app.stock_reads(v);
    when 'disposal' then select l.project_id into v from public.stock_disposals x join public.stock_locations l on l.id = x.location_id where x.id = p_id; return found and app.stock_reads(v);
    -- full details of a unit: staff, and those who hold it, asked for it or run the project
    when 'batch' then
      return app.stock_reads(null) or exists (select 1 from public.stock_issues where batch_id = p_id and holder_id = m)
        or exists (select 1 from public.stock_moves y where y.batch_id = p_id and y.project_id is not null and app.person_can_read_project(m, y.project_id));
    else return false;
  end case;
end $$;

-- A paper that proves a stock record is open to the people who work on stock or decide about it, so
-- nobody has to decide on evidence they cannot see. Limited and cost files keep their own rules.
alter function app.person_can_read_document(uuid, uuid) rename to person_can_read_document_quality;
create or replace function app.person_can_read_document(p_person uuid, p_document uuid)
returns boolean language sql stable security definer set search_path = '' as $$
  select app.person_can_read_document_quality(p_person, p_document)
      or (p_person is not null and exists (select 1 from public.documents d where d.id = p_document and d.access_class = 'TEAM'
            and (exists (select 1 from public.document_links l where l.document_id = d.id and l.entity_type like 'stock%')
              or exists (select 1 from public.stock_count_lines where document_id = d.id) or exists (select 1 from public.stock_closings where document_id = d.id)
              or exists (select 1 from public.stock_adjustments where document_id = d.id) or exists (select 1 from public.stock_disposals where document_id = d.id))
            and case when d.project_id is null then app.stock_staff(p_person)
                     else app.stock_role(p_person, 'STORE', d.project_id) or app.stock_role(p_person, 'REV', d.project_id) or app.is_authority_holder(p_person, 'TEC', d.project_id) or app.is_authority_holder(p_person, 'FIN', d.project_id) end))
$$;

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
    when 'stock_item' then true
    when 'stock_transfer' then app.can_read_stock('transfer', r.subject_id)
    when 'stock_count' then app.can_read_stock('count', r.subject_id)
    when 'stock_adjustment' then app.can_read_stock('adjustment', r.subject_id)
    when 'stock_disposal' then app.can_read_stock('disposal', r.subject_id)
    else false end;
end $$;

-- ---------------------------------------------------------------------------------------------
-- Small pieces shared by the reads
-- ---------------------------------------------------------------------------------------------
create or replace function app.unit_places(p_batch uuid)
returns jsonb language sql stable security definer set search_path = '' as $$
  select coalesce(jsonb_agg(jsonb_build_object('status', x.status, 'quantity', x.quantity, 'location_id', x.location_id, 'place', l.name, 'place_ref', l.ref,
      'keeper', app.person_name(coalesce(l.custodian_id, (select custodian_id from public.stock_locations where id = coalesce(k.location_id, s.location_id, t.from_location_id)))),
      'holder', app.person_name(k.holder_id), 'issue_id', k.id, 'transfer_id', t.id, 'service_id', s.id, 'link_ref', coalesce(k.ref, t.ref, s.ref),
      'open', case when k.id is not null then app.can_read_stock('issue', k.id) when t.id is not null then app.can_read_stock('transfer', t.id) when s.id is not null then app.can_read_stock('service', s.id) else l.id is not null end, 'vendor', s.vendor, 'due_on', coalesce(k.extended_to, k.due_on, t.expected_on, s.expected_on),
      'project', (select ref || ' ' || name from public.projects where id = coalesce(l.project_id, k.project_id)), 'installed_at', case when x.status = 'installed' then (select string_agg(f.location || ', ' || n.code, '; ') from public.installations y join public.install_points n on n.id = y.point_id join public.work_fronts f on f.id = n.front_id where y.stock_issue_id = x.link_id and y.removed_at is null and y.stock_posted_at is not null) end)
      order by x.quantity desc, x.id), '[]'::jsonb)
    from public.stock_balances x left join public.stock_locations l on l.id = x.location_id left join public.stock_issues k on k.id = x.link_id left join public.stock_transfers t on t.id = x.link_id left join public.stock_services s on s.id = x.link_id
   where x.batch_id = p_batch and x.quantity > 0
$$;

create or replace function app.batch_brief(b public.stock_batches)
returns jsonb language sql stable security definer set search_path = '' as $$
  select jsonb_build_object('id', b.id, 'ref', b.ref, 'item_id', i.id, 'item_ref', i.ref, 'item', i.name, 'model', i.model, 'unit', i.unit, 'tracking', i.tracking, 'serial', b.serial, 'lot_no', b.lot_no, 'expires_on', b.expires_on, 'calibrated_until', b.calibrated_until,
      'owner_kind', b.owner_kind, 'condition', b.condition, 'bin', b.bin, 'held_by', app.stock_hold_reason(b, b.for_project_id, true)) from public.stock_items i where i.id = b.item_id
$$;

create or replace function app.issue_brief(k public.stock_issues)
returns jsonb language sql stable security definer set search_path = '' as $$
  select jsonb_build_object('id', k.id, 'ref', k.ref, 'item', i.name, 'unit', i.unit, 'batch_id', b.id, 'batch_ref', b.ref, 'serial', b.serial, 'quantity', k.quantity, 'purpose', k.purpose, 'holder_id', k.holder_id, 'holder', app.person_name(k.holder_id), 'issued_at', k.issued_at,
      'place', l.name, 'project', (select ref || ' ' || name from public.projects where id = k.project_id), 'due_on', k.due_on, 'extended_to', k.extended_to, 'on_the_way', app.issue_out(k.id, 'transit'), 'with_holder', app.issue_out(k.id), 'left', app.issue_left(k.id),
      'overdue', coalesce(k.extended_to, k.due_on) < app.business_date() and app.issue_out(k.id) + app.issue_out(k.id, 'transit') > 0,
      'state', case when app.issue_out(k.id, 'transit') > 0 then 'sent' when exists (select 1 from public.stock_closings where issue_id = k.id and state = 'reported') then 'checking' when app.issue_out(k.id) > 0 then 'held' else 'cleared' end)
    from public.stock_batches b join public.stock_items i on i.id = b.item_id, public.stock_locations l where b.id = k.batch_id and l.id = k.location_id
$$;

create or replace function app.transfer_brief(t public.stock_transfers)
returns jsonb language sql stable security definer set search_path = '' as $$
  select jsonb_build_object('id', t.id, 'ref', t.ref, 'from', f.name, 'to', z.name, 'reason', t.reason, 'state', t.state, 'expected_on', t.expected_on, 'sent_at', t.sent_at, 'late', t.state = 'sent' and t.expected_on < app.business_date(), 'on_the_way', app.issue_out(t.id, 'transit'),
      'goods', (select string_agg(app.qty_text(n.quantity, i.unit) || ' ' || i.name || coalesce(' ' || b.serial, ''), ', ' order by i.name, b.ref) from public.stock_transfer_lines n join public.stock_batches b on b.id = n.batch_id join public.stock_items i on i.id = b.item_id where n.transfer_id = t.id))
    from public.stock_locations f, public.stock_locations z where f.id = t.from_location_id and z.id = t.to_location_id
$$;

create or replace function app.supply_brief(s public.stock_supplies)
returns jsonb language sql stable security definer set search_path = '' as $$
  select jsonb_build_object('id', s.id, 'ref', s.ref, 'item_id', i.id, 'item', i.name, 'unit', i.unit, 'supplier', s.supplier, 'order_reference', s.order_reference, 'state', s.state, 'expected_on', s.expected_on, 'place', l.name, 'project', (select ref || ' ' || name from public.projects where id = s.project_id),
      'buyer', app.person_name(s.buyer_id), 'totals', app.supply_totals(s), 'late', s.state = 'open' and s.expected_on < app.business_date() and (app.supply_totals(s) ->> 'undelivered')::numeric > 0)
    from public.stock_items i, public.stock_locations l where i.id = s.item_id and l.id = s.location_id
$$;

create or replace function app.demand_brief(d public.stock_demands)
returns jsonb language sql stable security definer set search_path = '' as $$
  select jsonb_build_object('id', d.id, 'ref', d.ref, 'item_id', i.id, 'item', i.name, 'unit', i.unit, 'quantity', d.quantity, 'covered', app.demand_covered(d.id), 'uncovered', greatest(d.quantity - app.demand_covered(d.id), 0), 'one_piece', d.one_piece, 'needed_on', d.needed_on, 'state', d.state, 'use', d.intended_use,
      'late', d.state = 'open' and d.needed_on < app.business_date(), 'project', (select ref || ' ' || name from public.projects where id = d.project_id), 'package', (select code || ' ' || name from public.work_packages where id = d.package_id), 'requested_by', app.person_name(d.requested_by)) from public.stock_items i where i.id = d.item_id
$$;

create or replace function app.case_brief(q public.stock_cases)
returns jsonb language sql stable security definer set search_path = '' as $$
  select jsonb_build_object('id', q.id, 'ref', q.ref, 'kind', q.kind, 'title', q.title, 'state', q.state, 'owner', app.person_name(q.owner_id), 'check_on', q.check_on, 'late', q.state = 'open' and q.check_on < app.business_date(), 'opened_at', q.opened_at, 'quantity', q.quantity, 'place', (select name from public.stock_locations where id = q.location_id))
$$;

create or replace function app.service_brief(s public.stock_services)
returns jsonb language sql stable security definer set search_path = '' as $$
  select jsonb_build_object('id', s.id, 'ref', s.ref, 'kind', s.kind, 'symptom', s.symptom, 'state', s.state, 'review', s.review, 'due_on', s.due_on, 'expected_on', s.expected_on, 'vendor', s.vendor, 'late', s.state in ('open', 'away') and coalesce(s.expected_on, s.due_on) < app.business_date(),
      'item', i.name, 'batch_id', b.id, 'batch_ref', b.ref, 'serial', b.serial, 'owner', app.person_name(s.owner_id), 'place', (select name from public.stock_locations where id = s.location_id), 'closed_at', s.closed_at, 'test_result', s.test_result)
    from public.stock_batches b join public.stock_items i on i.id = b.item_id where b.id = s.batch_id
$$;

create or replace function app.change_brief(p_kind text, p_id uuid)
returns jsonb language sql stable security definer set search_path = '' as $$
  select jsonb_build_object('kind', 'adjustment', 'id', a.id, 'ref', a.ref, 'item', i.name, 'unit', i.unit, 'quantity', a.difference, 'state', a.state, 'place', l.name, 'created_at', a.created_at, 'why', a.cause) from public.stock_adjustments a join public.stock_items i on i.id = a.item_id join public.stock_locations l on l.id = a.location_id where p_kind = 'adjustment' and a.id = p_id
  union all
  select jsonb_build_object('kind', 'disposal', 'id', d.id, 'ref', d.ref, 'item', i.name, 'unit', i.unit, 'quantity', d.quantity, 'state', d.state, 'place', l.name, 'created_at', d.created_at, 'why', d.reason) from public.stock_disposals d join public.stock_batches b on b.id = d.batch_id join public.stock_items i on i.id = b.item_id join public.stock_locations l on l.id = d.location_id where p_kind = 'disposal' and d.id = p_id
$$;

create or replace function app.count_brief(c public.stock_counts)
returns jsonb language sql stable security definer set search_path = '' as $$
  select jsonb_build_object('id', c.id, 'ref', c.ref, 'kind', c.kind, 'name', c.name, 'state', c.state, 'cutoff_at', c.cutoff_at, 'due_on', c.due_on, 'late', c.state = 'open' and c.due_on < app.business_date(), 'owner', app.person_name(c.owner_id), 'reviewer', app.person_name(c.reviewer_id),
      'zones', (select jsonb_build_object('total', count(*), 'done', count(*) filter (where state in ('counted', 'empty')), 'inaccessible', count(*) filter (where state = 'inaccessible')) from public.stock_count_zones where count_id = c.id),
      'unresolved', (select count(*) from public.stock_count_lines where count_id = c.id and (state = 'excluded' or (state = 'open' and (conflict is not null or item_id is null)))))
$$;

-- What one person may do here. The commands check again.
create or replace function app.stock_me()
returns jsonb language sql stable security definer set search_path = '' as $$
  select jsonb_build_object('id', m, 'store', app.stock_role(m, 'STORE'), 'engineer', app.stock_role(m, 'ENG'), 'reviewer', app.stock_role(m, 'REV'), 'accounts', app.stock_role(m, 'ACC') or app.is_authority_holder(m, 'FIN'), 'management', app.person_has_role(m, 'MGT'), 'finance', app.stock_finance(m), 'staff', app.stock_staff(m),
    'keeps', (select coalesce(jsonb_agg(l.id), '[]'::jsonb) from public.stock_locations l where l.is_active and app.stock_keeps(m, l.id))) from (select app.current_person_id() m) x
$$;

create or replace function app.item_totals(p_item uuid)
returns jsonb language sql stable security definer set search_path = '' as $$
  select jsonb_build_object('accepted', coalesce(sum(x.quantity) filter (where x.status = 'accepted'), 0), 'on_hold', coalesce(sum(x.quantity) filter (where x.status in ('inspection', 'quarantine', 'rejected')), 0), 'issued', coalesce(sum(x.quantity) filter (where x.status = 'issued'), 0),
      'on_the_way', coalesce(sum(x.quantity) filter (where x.status = 'transit'), 0), 'repair', coalesce(sum(x.quantity) filter (where x.status = 'repair'), 0), 'installed', coalesce(sum(x.quantity) filter (where x.status = 'installed'), 0),
      'reserved', (select coalesce(sum(open_quantity), 0) from public.stock_reservations where item_id = p_item and open_quantity > 0), 'free', (select coalesce(sum(app.stock_free(p_item, l.id)), 0) from public.stock_locations l where l.is_active),
      'incoming', (select coalesce(sum((app.supply_totals(s) ->> 'undelivered')::numeric), 0) from public.stock_supplies s where s.item_id = p_item and s.state = 'open'))
    from public.stock_balances x join public.stock_batches b on b.id = x.batch_id where b.item_id = p_item and x.quantity > 0
$$;

-- p.8: free eligible stock plus unallocated incoming supply against the reviewed reorder level.
create or replace function app.reorder_brief(i public.stock_items)
returns jsonb language sql stable security definer set search_path = '' as $$
  select jsonb_build_object('free', z.free, 'incoming', z.incoming, 'reorder_at', i.reorder_at, 'target', i.target, 'pack_size', i.pack_size, 'lead_days', i.lead_days, 'low', z.free + z.incoming <= i.reorder_at,
      'suggest', case when z.free + z.incoming <= i.reorder_at then case when i.pack_size is not null then ceil((coalesce(i.target, i.reorder_at) - z.free - z.incoming) / i.pack_size) * i.pack_size else coalesce(i.target, i.reorder_at) - z.free - z.incoming end end)
    from (select (select coalesce(sum(greatest(app.stock_free(i.id, l.id), 0)), 0) from public.stock_locations l where l.is_active and l.project_id is null) free,
                 (select coalesce(sum((app.supply_totals(s) ->> 'undelivered')::numeric), 0) from public.stock_supplies s where s.item_id = i.id and s.state = 'open' and s.project_id is null) incoming) z where i.state = 'active' and i.reorder_at is not null
$$;

-- ---------------------------------------------------------------------------------------------
-- The stock screens
-- ---------------------------------------------------------------------------------------------
create or replace function public.stock_overview(p_view text default 'now')
returns jsonb language plpgsql stable security definer set search_path = '' as $$
declare m uuid := app.current_person_id(); v jsonb; v_today date := app.business_date();
begin
  if m is null then return null; end if;
  v := jsonb_build_object('me', app.stock_me(), 'today', v_today);
  if p_view = 'now' then
    return v || jsonb_build_object(
      'receive', (select coalesce(jsonb_agg(app.issue_brief(k) order by k.issued_at), '[]'::jsonb) from public.stock_issues k where k.holder_id = m and app.issue_out(k.id, 'transit') > 0),
      'arrivals', (select coalesce(jsonb_agg(app.transfer_brief(t) order by t.expected_on), '[]'::jsonb) from public.stock_transfers t where t.state in ('authorized', 'sent') and (app.stock_keeps(m, t.to_location_id) or app.stock_keeps(m, t.from_location_id))),
      'inspect', (select coalesce(jsonb_agg(app.batch_brief(b) || jsonb_build_object('location_id', l.id, 'place', l.name, 'status', x.status, 'quantity', x.quantity) order by b.created_at), '[]'::jsonb) from public.stock_balances x join public.stock_batches b on b.id = x.batch_id join public.stock_locations l on l.id = x.location_id
          where x.quantity > 0 and x.status in ('inspection', 'quarantine', 'rejected') and app.stock_reads(l.project_id)),
      'expected', (select coalesce(jsonb_agg(app.supply_brief(s) order by s.expected_on nulls last), '[]'::jsonb) from public.stock_supplies s where s.state = 'open' and app.can_read_stock('supply', s.id)),
      'demands', (select coalesce(jsonb_agg(app.demand_brief(d) order by d.needed_on), '[]'::jsonb) from public.stock_demands d where d.state = 'open' and app.can_read_stock('demand', d.id)),
      'overdue', (select coalesce(jsonb_agg(app.issue_brief(k) order by coalesce(k.extended_to, k.due_on)), '[]'::jsonb) from public.stock_issues k where coalesce(k.extended_to, k.due_on) < v_today and app.issue_out(k.id) > 0 and app.can_read_stock('issue', k.id)),
      'cases', (select coalesce(jsonb_agg(app.case_brief(q) order by q.check_on), '[]'::jsonb) from public.stock_cases q where q.state = 'open' and app.can_read_stock('case', q.id)),
      'confirm', (select coalesce(jsonb_agg(app.issue_brief(k) || jsonb_build_object('waiting', c.kind, 'waiting_quantity', c.quantity) order by c.reported_at), '[]'::jsonb) from public.stock_closings c join public.stock_issues k on k.id = c.issue_id where c.state = 'reported' and c.reported_by <> m and k.holder_id <> m
          and case when c.kind = 'return' then app.stock_keeps(m, c.location_id) else app.can_confirm_use(m, k) end),
      'low', (select coalesce(jsonb_agg(jsonb_build_object('id', i.id, 'ref', i.ref, 'name', i.name, 'unit', i.unit) || y.r order by i.name), '[]'::jsonb) from public.stock_items i, lateral (select app.reorder_brief(i) r) y where (y.r ->> 'low')::boolean),
      'going_back', (select coalesce(jsonb_agg(app.batch_brief(b) || jsonb_build_object('owner_name', b.owner_name, 'owner_due_on', b.owner_due_on, 'late', b.owner_due_on < v_today) order by b.owner_due_on), '[]'::jsonb) from public.stock_batches b where b.owner_due_on is not null and exists (select 1 from public.stock_balances where batch_id = b.id and quantity > 0) and app.can_read_stock('batch', b.id)),
      'integrity', (select coalesce(jsonb_agg(jsonb_build_object('id', e.id, 'summary', e.summary)), '[]'::jsonb) from public.exceptions e where e.kind in ('stock_overclaimed', 'no_inspector') and e.state = 'open' and app.stock_staff(m)));
  elsif p_view = 'items' then
    return v || jsonb_build_object('items', (select coalesce(jsonb_agg(jsonb_build_object('id', i.id, 'ref', i.ref, 'name', i.name, 'category', i.category, 'model', i.model, 'manufacturer', i.manufacturer, 'unit', i.unit, 'state', i.state, 'aliases', i.aliases, 'totals', app.item_totals(i.id),
        'places', (select string_agg(distinct l.name, ', ') from public.stock_balances x join public.stock_batches b on b.id = x.batch_id join public.stock_locations l on l.id = x.location_id where b.item_id = i.id and x.quantity > 0 and x.status = 'accepted')) order by (i.state = 'retired'), i.name), '[]'::jsonb) from public.stock_items i));
  elsif p_view = 'places' then
    return v || jsonb_build_object('places', (select coalesce(jsonb_agg(jsonb_build_object('id', l.id, 'ref', l.ref, 'name', l.name, 'kind', l.kind, 'is_active', l.is_active, 'custodian', app.person_name(l.custodian_id), 'backup', app.person_name(l.backup_id), 'project', (select ref || ' ' || name from public.projects where id = l.project_id),
        'kinds_held', (select count(distinct b.item_id) from public.stock_balances x join public.stock_batches b on b.id = x.batch_id where x.location_id = l.id and x.quantity > 0), 'uncovered', not app.stock_keeps(l.custodian_id, l.id)) order by l.is_active desc, l.name), '[]'::jsonb) from public.stock_locations l));
  elsif p_view = 'mine' then
    return v || jsonb_build_object('held', (select coalesce(jsonb_agg(app.issue_brief(k) order by coalesce(k.extended_to, k.due_on) nulls last, k.issued_at), '[]'::jsonb) from public.stock_issues k where k.holder_id = m and app.issue_out(k.id) + app.issue_out(k.id, 'transit') > 0),
      'past', (select coalesce(jsonb_agg(x), '[]'::jsonb) from (select app.issue_brief(k) x from public.stock_issues k where k.holder_id = m and app.issue_out(k.id) + app.issue_out(k.id, 'transit') = 0 order by k.issued_at desc limit 20) z));
  elsif p_view = 'deliveries' then
    return v || jsonb_build_object('supplies', (select coalesce(jsonb_agg(app.supply_brief(s) order by s.state desc, s.expected_on nulls last, s.created_at desc), '[]'::jsonb) from public.stock_supplies s where app.can_read_stock('supply', s.id)));
  elsif p_view = 'requests' then
    return v || jsonb_build_object('demands', (select coalesce(jsonb_agg(app.demand_brief(d) order by (d.state in ('open', 'covered')) desc, d.needed_on), '[]'::jsonb) from public.stock_demands d where app.can_read_stock('demand', d.id)));
  elsif p_view = 'moves' then
    return v || jsonb_build_object('transfers', (select coalesce(jsonb_agg(app.transfer_brief(t) order by (t.state in ('requested', 'authorized', 'sent')) desc, t.created_at desc), '[]'::jsonb) from public.stock_transfers t where app.can_read_stock('transfer', t.id)),
      'issues', (select coalesce(jsonb_agg(x), '[]'::jsonb) from (select app.issue_brief(k) x from public.stock_issues k where app.can_read_stock('issue', k.id) order by (app.issue_out(k.id) + app.issue_out(k.id, 'transit') > 0) desc, k.issued_at desc limit 200) z));
  elsif p_view = 'counts' then
    return v || jsonb_build_object('counts', (select coalesce(jsonb_agg(app.count_brief(c) order by (c.state = 'open') desc, c.created_at desc), '[]'::jsonb) from public.stock_counts c where app.can_read_stock('count', c.id)),
      'changes', (select coalesce(jsonb_agg(x order by x ->> 'created_at' desc), '[]'::jsonb) from (select app.change_brief('adjustment', a.id) x from public.stock_adjustments a where app.can_read_stock('adjustment', a.id) union all select app.change_brief('disposal', d.id) from public.stock_disposals d where app.can_read_stock('disposal', d.id)) z),
      'cases', (select coalesce(jsonb_agg(app.case_brief(q) order by (q.state = 'open') desc, q.check_on desc), '[]'::jsonb) from public.stock_cases q where app.can_read_stock('case', q.id)),
      'accuracy', (select jsonb_build_object('comparable', count(*), 'matching', count(*) filter (where n.quantity = app.stock_place_at(n.batch_id, z.location_id, n.observed_at) or not exists (select 1 from public.stock_adjustments a where a.line_id = n.id) and app.line_variance(n.id) = 0)) from public.stock_count_lines n join public.stock_counts c on c.id = n.count_id join public.stock_count_zones z on z.id = n.zone_id
          where c.kind = 'cycle' and n.batch_id is not null and n.state <> 'excluded' and c.created_at > now() - interval '365 days' and app.stock_staff(m)));
  elsif p_view = 'services' then
    return v || jsonb_build_object('services', (select coalesce(jsonb_agg(app.service_brief(s) order by (s.state in ('open', 'away', 'back')) desc, coalesce(s.due_on, s.created_at::date)), '[]'::jsonb) from public.stock_services s where app.can_read_stock('service', s.id)),
      'schedules', (select coalesce(jsonb_agg(jsonb_build_object('id', c.id, 'kind', c.kind, 'title', c.title, 'next_on', c.next_on, 'next_reading', c.next_reading, 'reading_unit', c.reading_unit, 'owner', app.person_name(c.owner_id), 'batch_id', b.id, 'batch_ref', b.ref, 'item', i.name, 'late', c.next_on < v_today) order by c.next_on nulls last), '[]'::jsonb)
          from public.stock_schedules c join public.stock_batches b on b.id = c.batch_id join public.stock_items i on i.id = b.item_id where c.is_active and app.can_read_stock('batch', b.id) and exists (select 1 from public.stock_balances where batch_id = b.id and quantity > 0)));
  elsif p_view = 'value' then
    if not app.stock_finance(m) then return null; end if;
    return v || jsonb_build_object('units', (select coalesce(jsonb_agg(app.batch_brief(b) || jsonb_build_object('value_status', y.status, 'amount', y.amount, 'currency', y.currency, 'quantity', (select sum(quantity) from public.stock_balances where batch_id = b.id)) order by (y.status = 'pending') desc, b.ref), '[]'::jsonb) from public.stock_batches b
          join lateral (select * from public.stock_valuations where batch_id = b.id order by version desc limit 1) y on true where exists (select 1 from public.stock_balances where batch_id = b.id and quantity > 0)),
      -- currencies are never added together
      'totals', (select coalesce(jsonb_agg(z), '[]'::jsonb) from (select y.status, y.currency, sum(y.amount) amount, count(*) units from public.stock_batches b join lateral (select * from public.stock_valuations where batch_id = b.id order by version desc limit 1) y on true
          where exists (select 1 from public.stock_balances where batch_id = b.id and quantity > 0) group by y.status, y.currency order by y.status, y.currency) z));
  end if;
  return v;
end $$;

-- Choices for the forms: items, places and goods that can be named. No quantity of others' projects.
create or replace function public.stock_choices(p_kind text, p_a uuid default null)
returns jsonb language plpgsql stable security definer set search_path = '' as $$
declare m uuid := app.current_person_id();
begin
  if m is null then return '[]'::jsonb; end if;
  return coalesce(case p_kind
    when 'items' then (select jsonb_agg(jsonb_build_object('value', id, 'label', name || coalesce(' ' || model, '') || ' (' || ref || ', ' || unit || ')') order by name) from public.stock_items where state <> 'retired')
    when 'places' then (select jsonb_agg(jsonb_build_object('value', l.id, 'label', l.name) order by l.name) from public.stock_locations l where l.is_active)
    when 'my_places' then (select jsonb_agg(jsonb_build_object('value', l.id, 'label', l.name) order by l.name) from public.stock_locations l where l.is_active and app.stock_keeps(m, l.id))
    -- goods that can leave one place
    when 'stock_at' then (select jsonb_agg(jsonb_build_object('value', b.id, 'label', i.name || ' ' || coalesce(b.serial, b.lot_no, b.ref) || ', ' || app.qty_text(app.stock_balance(b.id, 'accepted', p_a), i.unit)) order by i.name, b.ref) from public.stock_balances x join public.stock_batches b on b.id = x.batch_id join public.stock_items i on i.id = b.item_id
        where x.location_id = p_a and x.status = 'accepted' and x.quantity > 0 and exists (select 1 from public.stock_locations l where l.id = p_a and app.stock_reads(l.project_id)))
    -- for a stocktake: names only, never the expected quantity
    when 'countable' then (select jsonb_agg(jsonb_build_object('value', b.id, 'label', i.name || ' ' || coalesce(b.serial, b.lot_no, '') || ' (' || b.ref || ')') order by i.name, b.ref) from public.stock_batches b join public.stock_items i on i.id = b.item_id
        where exists (select 1 from public.stock_balances where batch_id = b.id and quantity > 0) and (app.stock_role(m, 'STORE') or app.stock_role(m, 'ENG') or app.stock_role(m, 'REV')))
    when 'people' then (select jsonb_agg(jsonb_build_object('value', p.id, 'label', p.full_name) order by p.full_name) from public.people p where app.person_is_active(p.id))
    when 'inspected_by' then (select jsonb_agg(jsonb_build_object('value', p.id, 'label', p.full_name) order by p.full_name) from public.people p where app.stock_role(p.id, 'REV'))
    when 'keepers' then (select jsonb_agg(jsonb_build_object('value', p.id, 'label', p.full_name) order by p.full_name) from public.people p where app.stock_role(p.id, 'STORE', p_a))
    when 'counters' then (select jsonb_agg(jsonb_build_object('value', p.id, 'label', p.full_name) order by p.full_name) from public.people p where app.stock_role(p.id, 'STORE') or app.stock_role(p.id, 'ENG'))
    when 'submittals' then (select jsonb_agg(jsonb_build_object('value', s.id, 'label', s.ref || ' ' || s.manufacturer || ' ' || s.model) order by s.ref) from public.submittals s where s.project_id = p_a and s.state = 'approved' and app.can_read_project(p_a))
    when 'packages' then (select jsonb_agg(jsonb_build_object('value', w.id, 'label', w.code || ' ' || w.name) order by w.code) from public.work_packages w where w.project_id = p_a and w.state <> 'cancelled' and app.can_read_project(p_a))
    when 'installable' then (select jsonb_agg(jsonb_build_object('value', k.id, 'label', i.name || ' ' || coalesce(b.serial, b.ref) || ', ' || app.qty_text(app.issue_left(k.id), i.unit) || ' with ' || app.person_name(k.holder_id)) order by i.name, k.ref) from public.stock_issues k join public.stock_batches b on b.id = k.batch_id join public.stock_items i on i.id = b.item_id
        where k.project_id = p_a and k.purpose = 'installation' and app.issue_left(k.id) >= 1 and app.can_read_project(p_a))
    end, '[]'::jsonb);
end $$;

create or replace function public.get_stock_item(p_id uuid)
returns jsonb language plpgsql stable security definer set search_path = '' as $$
declare i public.stock_items; m uuid := app.current_person_id(); me jsonb := app.stock_me(); v_req uuid; v_define boolean;
begin
  select * into i from public.stock_items where id = p_id;
  if m is null or i.id is null then return null; end if;
  select id into v_req from public.approval_requests where subject_type = 'stock_item' and subject_id = i.id order by requested_at desc limit 1;
  v_define := (me ->> 'store')::boolean or (me ->> 'engineer')::boolean;
  return jsonb_build_object('me', me, 'item', to_jsonb(i) || jsonb_build_object('created_by_name', app.person_name(i.created_by), 'document', app.doc_brief(i.document_id), 'alternative_of', (select jsonb_build_object('id', id, 'ref', ref, 'name', name) from public.stock_items where id = i.alternative_of_id),
      'replaced_by', (select jsonb_build_object('id', id, 'ref', ref, 'name', name) from public.stock_items where id = i.replaced_by_id)), 'similar', case when i.state in ('provisional', 'review') then app.stock_duplicates(i) else '[]'::jsonb end,
    'totals', app.item_totals(i.id), 'reorder', app.reorder_brief(i),
    'places', (select coalesce(jsonb_agg(jsonb_build_object('id', l.id, 'name', l.name, 'project', (select ref from public.projects where id = l.project_id), 'custodian', app.person_name(l.custodian_id), 'accepted', y.accepted, 'reserved', y.reserved, 'on_hold', y.on_hold, 'free', app.stock_free(i.id, l.id)) order by l.name), '[]'::jsonb)
        from public.stock_locations l, lateral (select coalesce((select sum(x.quantity) from public.stock_balances x join public.stock_batches b on b.id = x.batch_id where b.item_id = i.id and x.location_id = l.id and x.status = 'accepted'), 0) accepted,
          coalesce((select sum(x.quantity) from public.stock_balances x join public.stock_batches b on b.id = x.batch_id where b.item_id = i.id and x.location_id = l.id and x.status in ('inspection', 'quarantine', 'rejected')), 0) on_hold, coalesce((select sum(open_quantity) from public.stock_reservations where item_id = i.id and location_id = l.id), 0) reserved) y where y.accepted + y.on_hold + y.reserved > 0),
    'units', (select coalesce(jsonb_agg(app.batch_brief(b) || jsonb_build_object('places', app.unit_places(b.id)) order by b.ref), '[]'::jsonb) from public.stock_batches b where b.item_id = i.id and exists (select 1 from public.stock_balances where batch_id = b.id and quantity > 0)),
    -- other projects' claims are shown without naming the project to people outside it
    'reservations', (select coalesce(jsonb_agg(jsonb_build_object('quantity', r.open_quantity, 'place', (select name from public.stock_locations where id = r.location_id), 'demand_id', case when app.can_read_stock('demand', d.id) then d.id end, 'for', case when app.can_read_stock('demand', d.id) then d.ref || ', ' || (select ref || ' ' || name from public.projects where id = d.project_id) end, 'needed_on', d.needed_on) order by d.needed_on), '[]'::jsonb)
        from public.stock_reservations r join public.stock_demands d on d.id = r.demand_id where r.item_id = i.id and r.open_quantity > 0),
    'incoming', (select coalesce(jsonb_agg(jsonb_build_object('id', case when app.can_read_stock('supply', s.id) then s.id end, 'ref', s.ref, 'undelivered', app.supply_totals(s) -> 'undelivered', 'expected_on', s.expected_on, 'place', (select name from public.stock_locations where id = s.location_id), 'allocated', s.project_id is not null) order by s.expected_on nulls last), '[]'::jsonb) from public.stock_supplies s where s.item_id = i.id and s.state = 'open'),
    'review', case when v_req is not null and app.can_read_request(v_req) then public.get_approval(v_req) end, 'history', app.history('stock_item', i.id),
    'can', jsonb_build_object('edit', v_define and i.state = 'provisional', 'submit', v_define and i.state = 'provisional', 'levels', i.state = 'active' and ((me ->> 'management')::boolean or (me ->> 'reviewer')::boolean), 'retire', i.state in ('active', 'provisional') and ((me ->> 'management')::boolean or (me ->> 'reviewer')::boolean)));
end $$;

create or replace function public.get_stock_unit(p_id uuid)
returns jsonb language plpgsql stable security definer set search_path = '' as $$
declare b public.stock_batches; i public.stock_items; x public.stock_balances; m uuid := app.current_person_id(); me jsonb := app.stock_me(); v_full boolean; k public.stock_issues; v_keep boolean; v_lab public.stock_labels; d public.stock_disposals; v_project uuid;
begin
  select * into b from public.stock_batches where id = p_id;
  if m is null or b.id is null then return null; end if;
  select * into i from public.stock_items where id = b.item_id; x := app.batch_position(b.id); v_full := app.can_read_stock('batch', b.id);
  if x.status = 'issued' then select * into k from public.stock_issues where id = x.link_id; end if;
  v_keep := exists (select 1 from public.stock_balances y where y.batch_id = b.id and y.quantity > 0 and y.location_id is not null and app.stock_keeps(m, y.location_id));
  select * into v_lab from public.stock_labels where batch_id = b.id and retired_at is null; select * into d from public.stock_disposals where batch_id = b.id order by created_at desc limit 1;
  select project_id into v_project from public.stock_locations where id = x.location_id;
  return jsonb_build_object('me', me, 'full', v_full, 'unit', app.batch_brief(b) || jsonb_build_object('manufacturer', i.manufacturer, 'category', i.category, 'specification', i.specification, 'parts', i.parts, 'no_serial_reason', b.no_serial_reason, 'commissioned_on', b.commissioned_on, 'origin', b.origin, 'needs_calibration', i.needs_calibration, 'technical', i.technical, 'created_at', b.created_at,
      'owner_name', case when v_full then b.owner_name end, 'owner_due_on', case when v_full then b.owner_due_on end, 'for_project', case when v_full then (select ref || ' ' || name from public.projects where id = b.for_project_id) end, 'title_document', case when v_full then app.doc_brief(b.title_document_id) end,
      'parent', (select jsonb_build_object('id', id, 'ref', ref) from public.stock_batches where id = b.parent_id), 'pieces', (select coalesce(jsonb_agg(jsonb_build_object('id', c.id, 'ref', c.ref, 'quantity', (select sum(quantity) from public.stock_balances where batch_id = c.id))), '[]'::jsonb) from public.stock_batches c where c.parent_id = b.id),
      'receipt', case when v_full then (select jsonb_build_object('ref', r.ref, 'arrived_at', r.arrived_at, 'supply_id', s.id, 'supply_ref', s.ref, 'supplier', s.supplier, 'order_reference', s.order_reference, 'readable', app.can_read_stock('supply', s.id), 'document', app.doc_brief(r.document_id)) from public.stock_receipts r join public.stock_supplies s on s.id = r.supply_id where r.id = b.receipt_id) end),
    'places', app.unit_places(b.id), 'gone', x.id is null, 'last_seen', (select max(occurred_at) from public.stock_moves where batch_id = b.id),
    'services', (select coalesce(jsonb_agg(app.service_brief(s) || jsonb_build_object('readable', app.can_read_stock('service', s.id)) order by s.created_at desc), '[]'::jsonb) from public.stock_services s where s.batch_id = b.id), 'cases', (select coalesce(jsonb_agg(app.case_brief(q) || jsonb_build_object('readable', app.can_read_stock('case', q.id)) order by q.opened_at desc), '[]'::jsonb) from public.stock_cases q where q.batch_id = b.id),
    'schedules', (select coalesce(jsonb_agg(to_jsonb(c) || jsonb_build_object('owner_name', app.person_name(c.owner_id), 'source', app.doc_brief(c.document_id, c.revision_id)) order by c.is_active desc, c.next_on nulls last), '[]'::jsonb) from public.stock_schedules c where c.batch_id = b.id),
    'readings', (select coalesce(jsonb_agg(z), '[]'::jsonb) from (select r.read_on, r.reading, r.total, r.unit, r.is_reset, r.reason, app.person_name(r.recorded_by) by from public.stock_readings r where r.batch_id = b.id order by r.recorded_at desc, r.id desc limit 20) z),
    'moves', case when v_full then app.moves_json(null, b.id, null, 100) else '[]'::jsonb end,
    'documents', case when v_full then (select coalesce(jsonb_agg(z), '[]'::jsonb) from (select distinct app.doc_brief(l.document_id) z from public.document_links l where l.entity_type = 'stock_batch' and l.entity_id = b.id) y) else '[]'::jsonb end,
    'values', case when app.stock_finance(m) then (select coalesce(jsonb_agg(to_jsonb(v) || jsonb_build_object('recorded_by_name', app.person_name(v.recorded_by), 'document', app.doc_brief(v.document_id)) order by v.version desc), '[]'::jsonb) from public.stock_valuations v where v.batch_id = b.id) end,
    'label', case when v_lab.id is not null then jsonb_build_object('printed_at', v_lab.printed_at, 'token', case when (me ->> 'store')::boolean or (me ->> 'reviewer')::boolean then v_lab.token end) end, 'disposal', case when d.id is not null and app.can_read_stock('disposal', d.id) then app.change_brief('disposal', d.id) end, 'history', case when v_full then app.history('stock_batch', b.id) else '[]'::jsonb end,
    'can', jsonb_build_object('keeper', v_keep, 'holder', coalesce(k.holder_id = m, false), 'issue_id', k.id, 'assess', x.id is not null and (case when i.technical or app.policy_bool('stock.routine_by_engineer', false) then app.stock_engineer(m, v_project) else v_keep end) and m is distinct from (select buyer_id from public.stock_supplies where id = b.supply_id),
      'service', x.id is not null and x.status not in ('transit', 'repair') and (v_keep or coalesce(k.holder_id = m, false) or app.stock_engineer(m, v_project)), 'report', x.id is not null, 'reading', x.id is not null and (v_keep or (me ->> 'engineer')::boolean or coalesce(k.holder_id = m, false)),
      'schedule', x.id is not null and ((me ->> 'engineer')::boolean or app.is_authority_holder(m, 'TEC')), 'label', x.id is not null and ((me ->> 'store')::boolean or (me ->> 'reviewer')::boolean), 'value', (me ->> 'accounts')::boolean and b.owner_kind = 'company', 'owner', (me ->> 'management')::boolean or (me ->> 'reviewer')::boolean or app.stock_role(m, 'ACC'),
      'hold', v_keep or app.stock_engineer(m, v_project) or app.stock_role(m, 'REV', v_project)));
end $$;

-- Movements in plain facts, newest first, for one unit, one place or one project.
create or replace function app.moves_json(p_project uuid, p_batch uuid, p_location uuid, p_limit int)
returns jsonb language sql stable security definer set search_path = '' as $$
  select coalesce(jsonb_agg(z), '[]'::jsonb) from (
    select m.id, m.quantity, m.action, m.from_status, m.to_status, a.name as from_place, c.name as to_place, app.person_name((select holder_id from public.stock_issues where id = m.from_link_id)) as from_holder, app.person_name((select holder_id from public.stock_issues where id = m.to_link_id)) as to_holder,
           m.occurred_at, m.posted_at, m.posted_at - m.occurred_at > interval '12 hours' as late, app.person_name(m.actor_id) as actor, m.note, b.id as batch_id, b.ref as batch_ref, b.serial, i.name as item, i.unit
      from public.stock_moves m join public.stock_batches b on b.id = m.batch_id join public.stock_items i on i.id = b.item_id left join public.stock_locations a on a.id = m.from_location_id left join public.stock_locations c on c.id = m.to_location_id
     where (p_project is null or m.project_id = p_project) and (p_batch is null or m.batch_id = p_batch) and (p_location is null or p_location in (m.from_location_id, m.to_location_id)) order by m.id desc limit p_limit) z
$$;

create or replace function public.get_stock_place(p_id uuid)
returns jsonb language plpgsql stable security definer set search_path = '' as $$
declare l public.stock_locations; m uuid := app.current_person_id(); v_full boolean;
begin
  select * into l from public.stock_locations where id = p_id;
  if m is null or l.id is null then return null; end if;
  v_full := app.stock_reads(l.project_id);
  return jsonb_build_object('me', app.stock_me(), 'full', v_full, 'place', to_jsonb(l) || jsonb_build_object('custodian', app.person_name(l.custodian_id), 'backup', app.person_name(l.backup_id), 'project', (select ref || ' ' || name from public.projects where id = l.project_id), 'covered', app.stock_keeps(l.custodian_id, l.id)),
    'goods', (select coalesce(jsonb_agg(app.batch_brief(b) || jsonb_build_object('status', x.status, 'quantity', x.quantity) order by i.name, x.status, b.ref), '[]'::jsonb) from public.stock_balances x join public.stock_batches b on b.id = x.batch_id join public.stock_items i on i.id = b.item_id where x.location_id = l.id and x.quantity > 0 and (v_full or x.status = 'accepted')),
    'free', (select coalesce(jsonb_agg(jsonb_build_object('id', i.id, 'name', i.name, 'unit', i.unit, 'free', app.stock_free(i.id, l.id), 'reserved', coalesce((select sum(open_quantity) from public.stock_reservations where item_id = i.id and location_id = l.id), 0)) order by i.name), '[]'::jsonb) from public.stock_items i where exists (select 1 from public.stock_balances x join public.stock_batches b on b.id = x.batch_id where b.item_id = i.id and x.location_id = l.id and x.status = 'accepted' and x.quantity > 0)),
    'reservations', case when v_full then (select coalesce(jsonb_agg(jsonb_build_object('id', r.id, 'demand_id', d.id, 'ref', d.ref, 'item', i.name, 'unit', i.unit, 'quantity', r.open_quantity, 'needed_on', d.needed_on, 'project', (select ref || ' ' || name from public.projects where id = d.project_id), 'readable', app.can_read_stock('demand', d.id)) order by d.needed_on), '[]'::jsonb) from public.stock_reservations r join public.stock_demands d on d.id = r.demand_id join public.stock_items i on i.id = r.item_id where r.location_id = l.id and r.open_quantity > 0) else '[]'::jsonb end,
    'moves', case when v_full then app.moves_json(null, null, l.id, 60) else '[]'::jsonb end, 'history', case when v_full then app.history('stock_place', l.id) else '[]'::jsonb end,
    'can', jsonb_build_object('keeper', app.stock_keeps(m, l.id), 'edit', app.person_has_role(m, 'MGT') or (l.project_id is not null and app.person_manages_project(m, l.project_id))));
end $$;

create or replace function public.get_stock_supply(p_id uuid)
returns jsonb language plpgsql stable security definer set search_path = '' as $$
declare s public.stock_supplies; i public.stock_items; m uuid := app.current_person_id(); v_keep boolean; v_inspect boolean;
begin
  select * into s from public.stock_supplies where id = p_id;
  if not found or not app.can_read_stock('supply', s.id) then return null; end if;
  select * into i from public.stock_items where id = s.item_id; v_keep := app.stock_keeps(m, s.location_id);
  v_inspect := m <> s.buyer_id and case when i.technical or app.policy_bool('stock.routine_by_engineer', false) then app.stock_engineer(m, s.project_id) else v_keep end;
  return jsonb_build_object('me', app.stock_me(), 'supply', to_jsonb(s) || app.supply_brief(s) || jsonb_build_object('tracking', i.tracking, 'item_ref', i.ref, 'technical', i.technical, 'needs_expiry', i.needs_expiry, 'needs_certificate', i.needs_certificate, 'order_unit', i.order_unit, 'order_ratio', i.order_ratio, 'submittal', (select ref || ' ' || manufacturer || ' ' || model from public.submittals where id = s.submittal_id), 'package', (select code || ' ' || name from public.work_packages where id = s.package_id)),
    'receipts', (select coalesce(jsonb_agg(to_jsonb(r) || jsonb_build_object('received_by_name', app.person_name(r.received_by), 'place', (select name from public.stock_locations where id = r.location_id), 'document', app.doc_brief(r.document_id)) order by r.arrived_at desc), '[]'::jsonb) from public.stock_receipts r where r.supply_id = s.id),
    'units', (select coalesce(jsonb_agg(app.batch_brief(b) || jsonb_build_object('places', app.unit_places(b.id)) order by b.ref), '[]'::jsonb) from public.stock_batches b where b.supply_id = s.id), 'history', app.history('stock_supply', s.id),
    'can', jsonb_build_object('receive', s.state = 'open' and (v_keep or app.stock_engineer(m, s.project_id)), 'inspect', v_inspect, 'edit', s.state = 'open' and (v_keep or m = s.buyer_id or app.stock_role(m, 'ENG') or app.person_has_role(m, 'MGT') or (s.project_id is not null and app.person_manages_project(m, s.project_id))), 'send_back', v_keep,
      'close', s.state = 'open' and (v_keep or m = s.buyer_id or app.person_has_role(m, 'MGT') or (s.project_id is not null and app.person_manages_project(m, s.project_id))), 'is_buyer', m = s.buyer_id));
end $$;

create or replace function public.get_stock_demand(p_id uuid)
returns jsonb language plpgsql stable security definer set search_path = '' as $$
declare d public.stock_demands; i public.stock_items; m uuid := app.current_person_id();
begin
  select * into d from public.stock_demands where id = p_id;
  if not found or not app.can_read_stock('demand', d.id) then return null; end if;
  select * into i from public.stock_items where id = d.item_id;
  return jsonb_build_object('me', app.stock_me(), 'demand', to_jsonb(d) || app.demand_brief(d) || jsonb_build_object('project_open', app.stock_reads(d.project_id), 'tracking', i.tracking, 'destination', (select name from public.stock_locations where id = d.destination_id)),
    'reservations', (select coalesce(jsonb_agg(to_jsonb(r) || jsonb_build_object('place', l.name, 'batch', (select ref || coalesce(' ' || serial, '') from public.stock_batches where id = r.batch_id), 'confirmed_by_name', app.person_name(r.confirmed_by), 'can_issue', app.stock_keeps(m, l.id),
        'can_release', app.stock_keeps(m, l.id) or m = d.requested_by or app.person_manages_project(m, d.project_id)) order by r.confirmed_at), '[]'::jsonb) from public.stock_reservations r join public.stock_locations l on l.id = r.location_id where r.demand_id = d.id),
    'available', (select coalesce(jsonb_agg(jsonb_build_object('location_id', l.id, 'place', l.name, 'custodian', app.person_name(l.custodian_id), 'free', app.stock_free(i.id, l.id), 'other_project', l.project_id is not null and l.project_id <> d.project_id, 'mine', app.stock_keeps(m, l.id),
        'batches', (select coalesce(jsonb_agg(jsonb_build_object('value', b.id, 'label', coalesce(b.serial, b.lot_no, b.ref) || ', ' || app.qty_text(app.stock_batch_free(b.id, l.id), i.unit), 'free', app.stock_batch_free(b.id, l.id)) order by b.expires_on nulls last, b.ref), '[]'::jsonb) from public.stock_batches b where b.item_id = i.id and app.stock_balance(b.id, 'accepted', l.id) > 0 and app.stock_batch_free(b.id, l.id) > 0 and app.stock_hold_reason(b, d.project_id, false) is null)) order by l.name), '[]'::jsonb)
        from public.stock_locations l where l.is_active and exists (select 1 from public.stock_balances x join public.stock_batches b on b.id = x.batch_id where b.item_id = i.id and x.location_id = l.id and x.status = 'accepted' and x.quantity > 0)),
    'incoming', (select coalesce(jsonb_agg(jsonb_build_object('ref', s.ref, 'undelivered', app.supply_totals(s) -> 'undelivered', 'expected_on', s.expected_on, 'in_time', s.expected_on <= d.needed_on, 'mine', s.project_id = d.project_id) order by s.expected_on nulls last), '[]'::jsonb) from public.stock_supplies s where s.item_id = i.id and s.state = 'open' and (s.project_id is null or s.project_id = d.project_id) and (app.supply_totals(s) ->> 'undelivered')::numeric > 0),
    'history', app.history('stock_demand', d.id), 'can', jsonb_build_object('cancel', d.state in ('open', 'covered') and (m = d.requested_by or app.person_manages_project(m, d.project_id))));
end $$;

create or replace function public.get_stock_issue(p_id uuid)
returns jsonb language plpgsql stable security definer set search_path = '' as $$
declare k public.stock_issues; i public.stock_items; m uuid := app.current_person_id(); v_left numeric; v_keep boolean; v_hold boolean;
begin
  select * into k from public.stock_issues where id = p_id;
  if not found or not app.can_read_stock('issue', k.id) then return null; end if;
  select x.* into i from public.stock_items x join public.stock_batches b on b.item_id = x.id where b.id = k.batch_id;
  v_left := app.issue_left(k.id); v_keep := app.stock_keeps(m, k.location_id); v_hold := k.holder_id = m;
  return jsonb_build_object('me', app.stock_me(), 'issue', to_jsonb(k) || app.issue_brief(k) || jsonb_build_object('project_open', app.stock_reads(k.project_id), 'issued_by_name', app.person_name(k.issued_by), 'parts', i.parts, 'tracking', i.tracking, 'package', (select code || ' ' || name from public.work_packages where id = k.package_id), 'document', app.doc_brief(k.document_id),
      'demand', (select jsonb_build_object('id', d.id, 'ref', d.ref) from public.stock_reservations r join public.stock_demands d on d.id = r.demand_id where r.id = k.reservation_id and app.can_read_stock('demand', d.id)), 'service', (select jsonb_build_object('id', id, 'ref', ref) from public.stock_services where id = k.service_id)),
    'closings', (select coalesce(jsonb_agg(to_jsonb(c) || jsonb_build_object('reported_by_name', app.person_name(c.reported_by), 'decided_by_name', app.person_name(c.decided_by), 'place', (select name from public.stock_locations where id = c.location_id), 'document', app.doc_brief(c.document_id),
        'can_decide', c.state = 'reported' and c.reported_by <> m and k.holder_id <> m and case when c.kind = 'return' then app.stock_keeps(m, c.location_id) else app.can_confirm_use(m, k) end) order by c.reported_at desc), '[]'::jsonb) from public.stock_closings c where c.issue_id = k.id),
    'fitted', (select coalesce(jsonb_agg(jsonb_build_object('front_id', f.id, 'where', f.location || ', ' || n.code, 'counted', y.stock_posted_at is not null, 'readable', app.can_read_project(f.project_id)) order by n.code), '[]'::jsonb) from public.installations y join public.install_points n on n.id = y.point_id join public.work_fronts f on f.id = n.front_id where y.stock_issue_id = k.id and y.removed_at is null),
    'cases', (select coalesce(jsonb_agg(app.case_brief(q)), '[]'::jsonb) from public.stock_cases q where q.link_id = k.id), 'return_to', (select coalesce(jsonb_agg(jsonb_build_object('value', l.id, 'label', l.name) order by (l.id = k.location_id) desc, l.name), '[]'::jsonb) from public.stock_locations l where l.is_active and (l.project_id is null or l.project_id = k.project_id)), 'history', app.history('stock_issue', k.id),
    'can', jsonb_build_object('holder', v_hold, 'receive', v_hold and app.issue_out(k.id, 'transit') > 0, 'recover', v_keep and app.issue_out(k.id, 'transit') > 0, 'use', v_hold and v_left > 0 and k.purpose <> 'loan', 'return', v_left > 0 and (v_hold or app.person_has_role(m, 'MGT') or (k.project_id is not null and app.person_manages_project(m, k.project_id))),
      'extend', v_keep and app.issue_out(k.id) > 0, 'loss', (v_hold or v_keep) and app.issue_out(k.id) > 0));
end $$;

create or replace function public.get_stock_transfer(p_id uuid)
returns jsonb language plpgsql stable security definer set search_path = '' as $$
declare t public.stock_transfers; m uuid := app.current_person_id(); v_req uuid; v_from boolean; v_to boolean;
begin
  select * into t from public.stock_transfers where id = p_id;
  if not found or not app.can_read_stock('transfer', t.id) then return null; end if;
  select id into v_req from public.approval_requests where subject_type = 'stock_transfer' and subject_id = t.id order by requested_at desc limit 1;
  v_from := app.stock_keeps(m, t.from_location_id); v_to := app.stock_keeps(m, t.to_location_id);
  return jsonb_build_object('me', app.stock_me(), 'transfer', to_jsonb(t) || app.transfer_brief(t) || jsonb_build_object('requested_by_name', app.person_name(t.requested_by), 'sent_by_name', app.person_name(t.sent_by), 'document', app.doc_brief(t.document_id),
      'from_keeper', (select app.person_name(custodian_id) from public.stock_locations where id = t.from_location_id), 'to_keeper', (select app.person_name(custodian_id) from public.stock_locations where id = t.to_location_id)),
    'lines', (select coalesce(jsonb_agg(to_jsonb(n) || app.batch_brief(b) || jsonb_build_object('id', n.id, 'on_the_way', case when t.state = 'sent' then n.quantity - n.good - n.damaged - n.returned - n.written_off else 0 end) order by b.ref), '[]'::jsonb) from public.stock_transfer_lines n join public.stock_batches b on b.id = n.batch_id where n.transfer_id = t.id),
    'cases', (select coalesce(jsonb_agg(app.case_brief(q)), '[]'::jsonb) from public.stock_cases q where q.link_id = t.id), 'review', case when v_req is not null then public.get_approval(v_req) end, 'history', app.history('stock_transfer', t.id),
    'can', jsonb_build_object('send', v_from and t.state = 'authorized', 'receive', v_to and t.state = 'sent' and t.sent_by <> m, 'recover', v_from and t.state = 'sent', 'cancel', t.state in ('requested', 'authorized') and (m = t.requested_by or v_from)));
end $$;

create or replace function public.get_stock_service(p_id uuid)
returns jsonb language plpgsql stable security definer set search_path = '' as $$
declare s public.stock_services; m uuid := app.current_person_id(); v_project uuid; v_keep boolean; v_eng boolean;
begin
  select * into s from public.stock_services where id = p_id;
  if not found or not app.can_read_stock('service', s.id) then return null; end if;
  select project_id into v_project from public.stock_locations where id = s.location_id; v_keep := app.stock_keeps(m, s.location_id); v_eng := app.stock_engineer(m, v_project);
  return jsonb_build_object('me', app.stock_me(), 'service', to_jsonb(s) || app.service_brief(s) || jsonb_build_object('requested_by_name', app.person_name(s.requested_by), 'reviewed_by_name', app.person_name(s.reviewed_by), 'verified_by_name', app.person_name(s.verified_by), 'handled_by_name', app.person_name(s.handled_by)), 'places', app.unit_places(s.batch_id),
    'warranties', (select coalesce(jsonb_agg(jsonb_build_object('title', c.title, 'next_on', c.next_on)), '[]'::jsonb) from public.stock_schedules c where c.batch_id = s.batch_id and c.kind = 'warranty' and c.is_active),
    'parts', (select coalesce(jsonb_agg(app.issue_brief(k) || jsonb_build_object('readable', app.can_read_stock('issue', k.id))), '[]'::jsonb) from public.stock_issues k where k.service_id = s.id), 'history', app.history('stock_service', s.id),
    'can', jsonb_build_object('review', s.state = 'open' and s.kind = 'repair' and s.review is null and v_eng, 'send', s.state = 'open' and v_keep and (s.kind <> 'repair' or s.review = 'repair'), 'back', v_keep and (s.state = 'away' or (s.state = 'open' and (s.kind <> 'repair' or s.review = 'repair'))),
      'verify', s.state = 'back' and s.handled_by <> m and (v_eng or app.stock_role(m, 'REV', v_project)), 'cancel', s.state = 'open' and v_eng and s.schedule_id is null));
end $$;

create or replace function public.get_stock_case(p_id uuid)
returns jsonb language plpgsql stable security definer set search_path = '' as $$
declare q public.stock_cases; m uuid := app.current_person_id(); v_own boolean; v_link jsonb;
begin
  select * into q from public.stock_cases where id = p_id;
  if not found or not app.can_read_stock('case', q.id) then return null; end if;
  v_own := m = q.owner_id or app.person_has_role(m, 'MGT') or app.stock_keeps(m, q.location_id);
  select x into v_link from (select jsonb_build_object('type', 'stock_issue', 'id', id, 'ref', ref) x from public.stock_issues where id = q.link_id union all select jsonb_build_object('type', 'stock_transfer', 'id', id, 'ref', ref) from public.stock_transfers where id = q.link_id union all select jsonb_build_object('type', 'stock_count', 'id', count_id, 'ref', ref) from public.stock_count_lines where id = q.link_id) z;
  return jsonb_build_object('me', app.stock_me(), 'case', to_jsonb(q) || app.case_brief(q) || jsonb_build_object('opened_by_name', app.person_name(q.opened_by), 'closed_by_name', app.person_name(q.closed_by)), 'unit', (select app.batch_brief(b) from public.stock_batches b where b.id = q.batch_id), 'places', case when q.batch_id is not null then app.unit_places(q.batch_id) else '[]'::jsonb end, 'link', v_link,
    'goods', (select coalesce(jsonb_agg(jsonb_build_object('value', b.id, 'label', (select name from public.stock_items where id = b.item_id) || ' ' || coalesce(b.serial, b.ref))), '[]'::jsonb) from public.stock_balances x join public.stock_batches b on b.id = x.batch_id where x.link_id = q.link_id and x.status = 'transit' and x.quantity > 0),
    'changes', (select coalesce(jsonb_agg(app.change_brief('adjustment', a.id)), '[]'::jsonb) from public.stock_adjustments a where a.case_id = q.id), 'history', app.history('stock_case', q.id),
    'can', jsonb_build_object('close', q.state = 'open' and (v_own or app.stock_role(m, 'REV')), 'assign', q.state = 'open' and v_own, 'write_off', q.state = 'open' and q.kind in ('missing', 'loss') and app.stock_keeps(m, q.location_id) and not exists (select 1 from public.stock_adjustments where case_id = q.id and state = 'review')));
end $$;

-- Expected quantities stay hidden from the person who still has to count.
create or replace function public.get_stock_count(p_id uuid)
returns jsonb language plpgsql stable security definer set search_path = '' as $$
declare c public.stock_counts; m uuid := app.current_person_id(); v_blind boolean; v_req uuid; v_own boolean;
begin
  select * into c from public.stock_counts where id = p_id;
  if not found or not app.can_read_stock('count', c.id) then return null; end if;
  v_own := m in (c.owner_id, c.created_by);
  v_blind := c.state = 'open' and (exists (select 1 from public.stock_count_zones where count_id = c.id and counter_id = m and state = 'assigned') or not (v_own or m = c.reviewer_id or app.stock_staff(m)));
  select id into v_req from public.approval_requests where subject_type = 'stock_count' and subject_id = c.id order by requested_at desc limit 1;
  return jsonb_build_object('me', app.stock_me(), 'count', to_jsonb(c) || app.count_brief(c), 'blind', v_blind,
    'zones', (select coalesce(jsonb_agg(to_jsonb(z) || jsonb_build_object('place', l.name, 'counter', app.person_name(z.counter_id), 'mine', z.counter_id = m, 'lines', (select count(*) from public.stock_count_lines where zone_id = z.id and state <> 'excluded')) order by l.name, z.name), '[]'::jsonb) from public.stock_count_zones z join public.stock_locations l on l.id = z.location_id where z.count_id = c.id),
    'lines', (select coalesce(jsonb_agg(to_jsonb(n) || jsonb_build_object('item', i.name, 'item_ref', i.ref, 'unit', i.unit, 'tracking', i.tracking, 'batch_ref', b.ref, 'place', l.name, 'zone', z.name, 'counted_by_name', app.person_name(n.counted_by), 'recount_by_name', app.person_name(n.recount_by), 'holder', app.person_name(n.holder_id), 'follow_up', app.person_name(n.follow_up_id), 'document', app.doc_brief(n.document_id),
        'at_cutoff', case when c.kind = 'opening' then app.line_at_cutoff(n.id) end, 'movements', (select coalesce(jsonb_agg(jsonb_build_object('direction', y.direction, 'quantity', y.quantity, 'moved_at', y.moved_at, 'holder', app.person_name(y.holder_id), 'note', y.note) order by y.moved_at), '[]'::jsonb) from public.stock_count_moves y where y.line_id = n.id),
        'difference', case when c.kind = 'cycle' and not v_blind and n.state in ('open', 'review') then app.line_variance(n.id) end, 'expected', case when c.kind = 'cycle' and not v_blind and n.batch_id is not null then app.stock_place_at(n.batch_id, z.location_id, n.observed_at) end, 'can_adjust', c.state = 'open' and app.stock_keeps(m, l.id),
        'buckets', case when not v_blind and n.batch_id is not null then (select coalesce(jsonb_agg(x.status), '[]'::jsonb) from public.stock_balances x where x.batch_id = n.batch_id and x.location_id = l.id and x.quantity > 0) else '[]'::jsonb end,
        'adjustment', (select app.change_brief('adjustment', a.id) from public.stock_adjustments a where a.line_id = n.id order by a.created_at desc limit 1)) order by n.ref), '[]'::jsonb)
        from public.stock_count_lines n join public.stock_count_zones z on z.id = n.zone_id join public.stock_locations l on l.id = z.location_id left join public.stock_items i on i.id = n.item_id left join public.stock_batches b on b.id = n.batch_id where n.count_id = c.id and (not v_blind or z.counter_id = m)),
    -- not counted is never the same as counted and found empty
    'not_counted', case when c.kind = 'cycle' and not v_blind then (select coalesce(jsonb_agg(app.batch_brief(b) || jsonb_build_object('place', l.name) order by l.name, b.ref), '[]'::jsonb) from public.stock_locations l join public.stock_batches b on app.stock_place_at(b.id, l.id, c.cutoff_at) > 0
        where l.id in (select location_id from public.stock_count_zones where count_id = c.id) and not exists (select 1 from public.stock_count_lines n join public.stock_count_zones z on z.id = n.zone_id where n.count_id = c.id and n.batch_id = b.id and z.location_id = l.id and n.state <> 'excluded')) else '[]'::jsonb end,
    'review', case when v_req is not null and app.can_read_request(v_req) then public.get_approval(v_req) end, 'history', app.history('stock_count', c.id),
    'can', jsonb_build_object('run', c.state = 'open' and v_own, 'submit', c.state = 'open' and c.kind = 'opening' and m = c.owner_id, 'recount', c.state = 'open' and (m = c.reviewer_id or app.stock_role(m, 'REV') or app.stock_role(m, 'STORE') or app.stock_role(m, 'ENG')), 'set_aside', c.state = 'open' and m in (c.owner_id, c.reviewer_id), 'identify', c.state = 'open' and (m = c.owner_id or app.stock_role(m, 'ENG'))));
end $$;

create or replace function public.get_stock_change(p_id uuid)
returns jsonb language plpgsql stable security definer set search_path = '' as $$
declare a public.stock_adjustments; d public.stock_disposals; m uuid := app.current_person_id(); v_kind text; v_req uuid; v jsonb;
begin
  select * into a from public.stock_adjustments where id = p_id; select * into d from public.stock_disposals where id = p_id;
  v_kind := case when a.id is not null then 'adjustment' when d.id is not null then 'disposal' end;
  if v_kind is null or not app.can_read_stock(v_kind, p_id) then return null; end if;
  select id into v_req from public.approval_requests where subject_type = 'stock_' || v_kind and subject_id = p_id order by requested_at desc limit 1;
  v := case v_kind when 'adjustment' then to_jsonb(a) || jsonb_build_object('created_by_name', app.person_name(a.created_by), 'document', app.doc_brief(a.document_id), 'count', (select jsonb_build_object('id', c.id, 'ref', c.ref, 'line', n.ref, 'first', n.quantity, 'second', n.recount) from public.stock_count_lines n join public.stock_counts c on c.id = n.count_id where n.id = a.line_id), 'case', (select jsonb_build_object('id', id, 'ref', ref, 'title', title) from public.stock_cases where id = a.case_id))
    else to_jsonb(d) || jsonb_build_object('created_by_name', app.person_name(d.created_by), 'document', app.doc_brief(d.document_id), 'proof', app.doc_brief(d.proof_id), 'released_by_name', app.person_name(d.released_by), 'recovered', (select coalesce(jsonb_agg(app.batch_brief(b)), '[]'::jsonb) from public.stock_batches b join public.stock_moves y on y.batch_id = b.id where y.action = 'S12.RECOVER' and y.source_id = d.id)) end;
  return jsonb_build_object('me', app.stock_me(), 'change', v || app.change_brief(v_kind, p_id), 'unit', (select app.batch_brief(b) from public.stock_batches b where b.id = coalesce(a.batch_id, d.batch_id)), 'review', case when v_req is not null then public.get_approval(v_req) end, 'history', app.history('stock_' || v_kind, p_id),
    'can', jsonb_build_object('release', d.state = 'approved' and app.stock_keeps(m, d.location_id)));
end $$;

-- A label is only a way to find the record. A replaced one leads nowhere.
create or replace function public.scan_stock(p_token text)
returns jsonb language plpgsql stable security definer set search_path = '' as $$
declare v public.stock_labels; b public.stock_batches;
begin
  if app.current_person_id() is null then return null; end if;
  select * into v from public.stock_labels where token = btrim(p_token);
  if not found then return jsonb_build_object('state', 'unknown'); end if;
  select * into b from public.stock_batches where id = v.batch_id;
  if v.retired_at is not null then return jsonb_build_object('state', 'replaced', 'ref', b.ref, 'retired_at', v.retired_at); end if;
  return jsonb_build_object('state', 'current', 'id', b.id, 'ref', b.ref);
end $$;

-- ---------------------------------------------------------------------------------------------
-- One project: needs, holdings, reconciliation and what stops its closure
-- ---------------------------------------------------------------------------------------------
create or replace function app.position_project(p_status text, p_location uuid, p_link uuid)
returns uuid language sql stable security definer set search_path = '' as $$
  select case when p_status in ('inspection', 'accepted', 'quarantine', 'rejected') then (select project_id from public.stock_locations where id = p_location)
              when p_status in ('issued', 'installed', 'transit') then (select project_id from public.stock_issues where id = p_link)
              when p_status = 'repair' then (select l.project_id from public.stock_services s join public.stock_locations l on l.id = s.location_id where s.id = p_link) end
$$;

create or replace function app.stock_blockers(p_project uuid)
returns jsonb language sql stable security definer set search_path = '' as $$
  select coalesce(jsonb_agg(jsonb_build_object('text', t, 'type', ty, 'id', i)), '[]'::jsonb) from (
    select i.name || ' (' || k.ref || ') is still with ' || app.person_name(k.holder_id) t, 'stock_issue' ty, k.id i from public.stock_issues k join public.stock_batches b on b.id = k.batch_id join public.stock_items i on i.id = b.item_id where k.project_id = p_project and app.issue_out(k.id) + app.issue_out(k.id, 'transit') > 0
    union all select i.name || ' (' || b.ref || '), ' || app.qty_text(sum(x.quantity), i.unit) || ', is still at ' || l.name || case when b.owner_kind in ('lessor', 'client', 'supplier') then ' and belongs to ' || b.owner_name else '' end, 'stock_batch', b.id
        from public.stock_balances x join public.stock_locations l on l.id = x.location_id join public.stock_batches b on b.id = x.batch_id join public.stock_items i on i.id = b.item_id where l.project_id = p_project and x.quantity > 0 group by i.id, b.id, l.id
    -- hired or lent goods kept somewhere else still have to go back
    union all select i.name || ' (' || b.ref || ') belongs to ' || b.owner_name || ' and has not gone back', 'stock_batch', b.id from public.stock_batches b join public.stock_items i on i.id = b.item_id where b.for_project_id = p_project and b.owner_kind in ('lessor', 'client', 'supplier')
        and exists (select 1 from public.stock_balances x where x.batch_id = b.id and x.quantity > 0 and x.status not in ('installed', 'issued') and app.position_project(x.status, x.location_id, x.link_id) is distinct from p_project)
    union all select 'Transfer ' || t.ref || ' is not settled', 'stock_transfer', t.id from public.stock_transfers t join public.stock_locations f on f.id = t.from_location_id join public.stock_locations z on z.id = t.to_location_id where p_project in (f.project_id, z.project_id) and t.state in ('requested', 'authorized', 'sent')
    union all select i.name || ' (' || s.ref || ') is away for repair', 'stock_service', s.id from public.stock_services s join public.stock_locations l on l.id = s.location_id join public.stock_batches b on b.id = s.batch_id join public.stock_items i on i.id = b.item_id where l.project_id = p_project and s.state = 'away'
    union all select q.title || ' (' || q.ref || ')', 'stock_case', q.id from public.stock_cases q where q.project_id = p_project and q.state = 'open'
    union all select 'Stock is still reserved: ' || d.ref, 'stock_demand', d.id from public.stock_demands d where d.project_id = p_project and exists (select 1 from public.stock_reservations where demand_id = d.id and open_quantity > 0)
    union all select 'Delivery ' || s.ref || ' from ' || s.supplier || ' is open', 'stock_supply', s.id from public.stock_supplies s where s.project_id = p_project and s.state = 'open') z
$$;

alter function app.op_project_request_close(uuid, jsonb) rename to op_project_request_close_core;
create or replace function app.op_project_request_close(p_actor uuid, p jsonb)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare v jsonb := app.stock_blockers(app.j_uuid(p, 'project_id'));
begin
  if app.person_manages_project(p_actor, app.j_uuid(p, 'project_id')) and jsonb_array_length(v) > 0 then
    perform app.fail('policy_hold', 'Stock of this project is not settled. ' || (select string_agg(x ->> 'text', '. ') from (select x from jsonb_array_elements(v) x limit 5) z) || case when jsonb_array_length(v) > 5 then '. And ' || jsonb_array_length(v) - 5 || ' more' else '' end || '.');
  end if;
  return app.op_project_request_close_core(p_actor, p);
end $$;

create or replace function app.stock_reconcile(p_project uuid)
returns jsonb language sql stable security definer set search_path = '' as $$
  with m as (
    select b.item_id, b.owner_kind, y.quantity, y.from_status, y.to_status, app.position_project(y.from_status, y.from_location_id, y.from_link_id) is not distinct from p_project as was_here, app.position_project(y.to_status, y.to_location_id, y.to_link_id) is not distinct from p_project as is_here
      from public.stock_moves y join public.stock_batches b on b.id = y.batch_id
  ), h as (
    select b.item_id, b.owner_kind, x.status, sum(x.quantity) q from public.stock_balances x join public.stock_batches b on b.id = x.batch_id where x.quantity > 0 and app.position_project(x.status, x.location_id, x.link_id) = p_project group by 1, 2, 3
  ), r as (
    select item_id, owner_kind,
      coalesce(sum(quantity) filter (where is_here and not was_here and from_status = 'opening'), 0) opening, coalesce(sum(quantity) filter (where is_here and not was_here and from_status = 'supplier'), 0) received,
      coalesce(sum(quantity) filter (where is_here and not was_here and app.stock_inside(from_status)), 0) moved_in, coalesce(sum(quantity) filter (where is_here and not was_here and from_status in ('found', 'split')), 0) found,
      coalesce(sum(quantity) filter (where was_here and not is_here and to_status in ('used', 'waste')), 0) used, coalesce(sum(quantity) filter (where was_here and not is_here and app.stock_inside(to_status)), 0) moved_out,
      coalesce(sum(quantity) filter (where was_here and not is_here and to_status in ('supplier', 'owner', 'client')), 0) handed_over, coalesce(sum(quantity) filter (where was_here and not is_here and to_status in ('lost', 'disposed', 'split')), 0) written_off
      from m where was_here or is_here group by 1, 2)
  select coalesce(jsonb_agg(to_jsonb(r) || jsonb_build_object('item', i.name, 'ref', i.ref, 'unit', i.unit, 'installed', coalesce(e.installed, 0), 'issued', coalesce(e.issued, 0), 'in_store', coalesce(e.in_store, 0), 'in_repair', coalesce(e.in_repair, 0),
      'balanced', r.opening + r.received + r.moved_in + r.found - r.used - r.moved_out - r.handed_over - r.written_off = coalesce(e.total, 0)) order by i.name, r.owner_kind), '[]'::jsonb)
    from r join public.stock_items i on i.id = r.item_id
    left join (select item_id, owner_kind, sum(q) total, sum(q) filter (where status = 'installed') installed, sum(q) filter (where status in ('issued', 'transit')) issued, sum(q) filter (where app.stock_at_place(status)) in_store, sum(q) filter (where status = 'repair') in_repair from h group by 1, 2) e on e.item_id = r.item_id and e.owner_kind = r.owner_kind
$$;

create or replace function public.get_project_stock(p_project uuid)
returns jsonb language plpgsql stable security definer set search_path = '' as $$
declare pr public.projects; m uuid := app.current_person_id();
begin
  -- the custodians, reviewers and accounts who already read these records see them together here
  if not app.stock_reads(p_project) then return null; end if;
  select * into pr from public.projects where id = p_project;
  if not found then return null; end if;
  return jsonb_build_object('me', app.stock_me(), 'project', jsonb_build_object('id', pr.id, 'ref', pr.ref, 'name', pr.name, 'stage', pr.stage, 'is_paused', pr.is_paused), 'today', app.business_date(),
    'demands', (select coalesce(jsonb_agg(app.demand_brief(d) order by (d.state in ('open', 'covered')) desc, d.needed_on), '[]'::jsonb) from public.stock_demands d where d.project_id = pr.id),
    'places', (select coalesce(jsonb_agg(jsonb_build_object('id', l.id, 'name', l.name, 'custodian', app.person_name(l.custodian_id), 'is_active', l.is_active)), '[]'::jsonb) from public.stock_locations l where l.project_id = pr.id),
    'supplies', (select coalesce(jsonb_agg(app.supply_brief(s) order by s.state desc, s.expected_on nulls last), '[]'::jsonb) from public.stock_supplies s where s.project_id = pr.id),
    'issues', (select coalesce(jsonb_agg(app.issue_brief(k) order by k.issued_at desc), '[]'::jsonb) from public.stock_issues k where k.project_id = pr.id and app.issue_out(k.id) + app.issue_out(k.id, 'transit') > 0),
    'transfers', (select coalesce(jsonb_agg(app.transfer_brief(t) order by t.expected_on), '[]'::jsonb) from public.stock_transfers t where t.state in ('requested', 'authorized', 'sent') and exists (select 1 from public.stock_locations l where l.id in (t.from_location_id, t.to_location_id) and l.project_id = pr.id)),
    'reconcile', app.stock_reconcile(pr.id), 'blockers', app.stock_blockers(pr.id), 'moves', app.moves_json(pr.id, null, null, 40),
    'can', jsonb_build_object('ask', app.person_works_on(m, pr.id) and not pr.is_paused and pr.stage in ('pursuit', 'submitted', 'awarded', 'mobilizing', 'executing', 'testing', 'aftercare'), 'manage', app.person_manages_project(m, pr.id)));
end $$;

-- ---------------------------------------------------------------------------------------------
-- Daily reports. Different units are never added together.
-- ---------------------------------------------------------------------------------------------
create or replace function app.stock_report(p_project uuid, p_from timestamptz, p_cutoff timestamptz)
returns jsonb language sql stable security definer set search_path = '' as $$
  select jsonb_build_object(
    'moves', (select coalesce(jsonb_agg(z), '[]'::jsonb) from (select i.name item, i.unit, case when y.from_status = 'supplier' then 'arrived' when y.to_status = 'accepted' and y.from_status in ('inspection', 'quarantine') then 'accepted' when y.to_status = 'supplier' then 'returned to supplier' when y.action = 'S08' and y.source_type = 'stock_issue' then 'issued'
              when y.action = 'S08' then 'sent' when y.action = 'S08.RECEIVE' and y.source_type = 'stock_transfer' then 'received' when y.to_status = 'installed' then 'installed' when y.to_status = 'used' then 'used' when y.action = 'S10' and y.from_status = 'issued' then 'returned' when y.to_status = 'waste' then 'wasted' when y.action = 'S11' then 'corrected' when y.action = 'S03' then 'opened' when y.to_status = 'disposed' then 'disposed of' end what,
            sum(y.quantity) quantity, count(*) filter (where y.occurred_at <= p_from) as late from public.stock_moves y join public.stock_batches b on b.id = y.batch_id join public.stock_items i on i.id = b.item_id
          where y.project_id is not distinct from p_project and y.posted_at > p_from and y.posted_at <= p_cutoff group by 1, 2, 3 having (case when bool_or(y.from_status = 'supplier' or y.to_status in ('accepted', 'supplier', 'installed', 'used', 'waste', 'disposed') or y.action in ('S08', 'S10', 'S11', 'S03', 'S08.RECEIVE')) then true end) order by 1, 3) z where z.what is not null),
    'waiting', (select coalesce(jsonb_agg(jsonb_build_object('item', i.name, 'unit', i.unit, 'status', x.status, 'quantity', x.q)), '[]'::jsonb) from (select b.item_id, y.status, sum(y.n) q from (select batch_id, to_status status, to_location_id location_id, quantity n from public.stock_moves where posted_at <= p_cutoff union all select batch_id, from_status, from_location_id, -quantity from public.stock_moves where posted_at <= p_cutoff) y join public.stock_batches b on b.id = y.batch_id join public.stock_locations l on l.id = y.location_id where y.status in ('inspection', 'quarantine', 'rejected') and l.project_id is not distinct from p_project group by 1, 2 having sum(y.n) > 0) x join public.stock_items i on i.id = x.item_id),
    'owed', (select coalesce(jsonb_agg(jsonb_build_object('ref', s.ref, 'item', i.name, 'unit', i.unit, 'supplier', s.supplier, 'quantity', app.supply_totals(s) -> 'undelivered')), '[]'::jsonb) from public.stock_supplies s join public.stock_items i on i.id = s.item_id where s.state = 'open' and s.created_at <= p_cutoff and s.project_id is not distinct from p_project and (app.supply_totals(s) ->> 'undelivered')::numeric > 0),
    'cases', (select coalesce(jsonb_agg(app.case_brief(q) order by q.opened_at), '[]'::jsonb) from public.stock_cases q where q.opened_at <= p_cutoff and (q.closed_at is null or q.closed_at > p_cutoff) and q.project_id is not distinct from p_project),
    'needs', case when p_project is not null then (select coalesce(jsonb_agg(app.demand_brief(d) order by d.needed_on), '[]'::jsonb) from public.stock_demands d where d.project_id = p_project and d.state = 'open' and d.created_at <= p_cutoff) else '[]'::jsonb end,
    'overdue', (select coalesce(jsonb_agg(app.issue_brief(k)), '[]'::jsonb) from public.stock_issues k where k.project_id is not distinct from p_project and k.issued_at <= p_cutoff and coalesce(k.extended_to, k.due_on) < app.business_date(p_cutoff) and app.issue_out(k.id) > 0))
$$;

alter function app.build_project_report(uuid, date, timestamptz) rename to build_project_report_core;
create or replace function app.build_project_report(p_project uuid, p_date date, p_cutoff timestamptz)
returns jsonb language sql stable security definer set search_path = '' as $$
  select app.build_project_report_core(p_project, p_date, p_cutoff) || jsonb_build_object('stock', app.stock_report(p_project, p_cutoff - interval '1 day', p_cutoff))
$$;

alter function app.build_process_report(uuid, date, timestamptz) rename to build_process_report_core;
create or replace function app.build_process_report(p_process uuid, p_date date, p_cutoff timestamptz)
returns jsonb language sql stable security definer set search_path = '' as $$
  select app.build_process_report_core(p_process, p_date, p_cutoff) || case when exists (select 1 from public.processes where id = p_process and code = 'SUPPLIES') then jsonb_build_object('stock', app.stock_report(null, p_cutoff - interval '1 day', p_cutoff) || jsonb_build_object(
      'counts', (select coalesce(jsonb_agg(app.count_brief(c)), '[]'::jsonb) from public.stock_counts c where c.state = 'open' and c.created_at <= p_cutoff), 'unvalued', (select count(*) from public.stock_batches b join lateral (select status from public.stock_valuations where batch_id = b.id order by version desc limit 1) v on true where v.status = 'pending' and exists (select 1 from public.stock_balances where batch_id = b.id and quantity > 0)),
      'services', (select coalesce(jsonb_agg(app.service_brief(s)), '[]'::jsonb) from public.stock_services s where s.state in ('open', 'away', 'back') and s.created_at <= p_cutoff))) else '{}'::jsonb end
$$;

-- ---------------------------------------------------------------------------------------------
-- Home and search
-- ---------------------------------------------------------------------------------------------
alter function public.my_work() set schema app;
alter function app.my_work() rename to my_work_engineering;
create or replace function public.my_work()
returns jsonb language plpgsql stable security definer set search_path = '' as $$
declare v jsonb := app.my_work_engineering(); m uuid := app.current_person_id(); v_more jsonb; v_today date := app.business_date();
begin
  if m is null then return v; end if;
  select coalesce(jsonb_agg(x), '[]'::jsonb) into v_more from (
    select n as x from jsonb_array_elements(v -> 'next') n
    union all select jsonb_build_object('kind', 'stock', 'rank', 11, 'type', 'stock_issue', 'id', k.id, 'ref', k.ref, 'title', i.name || ', ' || app.qty_text(app.issue_out(k.id, 'transit'), i.unit), 'action', 'Confirm what you received', 'since', k.issued_at)
      from public.stock_issues k join public.stock_batches b on b.id = k.batch_id join public.stock_items i on i.id = b.item_id where k.holder_id = m and app.issue_out(k.id, 'transit') > 0
    union all select jsonb_build_object('kind', 'stock', 'rank', case when coalesce(k.extended_to, k.due_on) < v_today then 9 else 24 end, 'type', 'stock_issue', 'id', k.id, 'ref', k.ref, 'title', i.name, 'action', 'Return it to ' || l.name, 'due_at', coalesce(k.extended_to, k.due_on))
      from public.stock_issues k join public.stock_batches b on b.id = k.batch_id join public.stock_items i on i.id = b.item_id join public.stock_locations l on l.id = k.location_id where k.holder_id = m and app.issue_left(k.id) > 0 and coalesce(k.extended_to, k.due_on) <= v_today + 2
    union all select jsonb_build_object('kind', 'stock', 'rank', 15, 'type', 'stock_issue', 'id', k.id, 'ref', k.ref, 'title', i.name || ', ' || app.qty_text(c.quantity, i.unit), 'action', case when c.kind = 'return' then 'Check returned goods' else 'Confirm used material' end, 'since', c.reported_at)
      from public.stock_closings c join public.stock_issues k on k.id = c.issue_id join public.stock_batches b on b.id = k.batch_id join public.stock_items i on i.id = b.item_id where c.state = 'reported' and c.reported_by <> m and k.holder_id <> m
       and case when c.kind = 'return' then exists (select 1 from public.stock_locations l where l.id = c.location_id and m in (l.custodian_id, l.backup_id)) else m = (select pm_id from public.projects where id = k.project_id) or (k.project_id is null and app.stock_keeps(m, k.location_id)) end
    union all select jsonb_build_object('kind', 'stock', 'rank', case when t.expected_on < v_today then 10 else 18 end, 'type', 'stock_transfer', 'id', t.id, 'ref', t.ref, 'title', f.name || ' to ' || z.name, 'action', case when t.state = 'sent' then 'Confirm goods on arrival' else 'Send the goods' end, 'due_at', t.expected_on)
      from public.stock_transfers t join public.stock_locations f on f.id = t.from_location_id join public.stock_locations z on z.id = t.to_location_id where (t.state = 'authorized' and m in (f.custodian_id, f.backup_id)) or (t.state = 'sent' and t.sent_by <> m and m in (z.custodian_id, z.backup_id))
    -- a line for each delivery or lot that this person may inspect
    union all select jsonb_build_object('kind', 'stock', 'rank', 13, 'type', case when s.id is not null then 'stock_supply' else 'stock_batch' end, 'id', coalesce(s.id, b.id), 'ref', coalesce(s.ref, b.ref), 'title', i.name || ', ' || app.qty_text(sum(x.quantity), i.unit), 'action', 'Inspect delivered goods', 'since', min(b.created_at))
      from public.stock_balances x join public.stock_batches b on b.id = x.batch_id join public.stock_items i on i.id = b.item_id join public.stock_locations l on l.id = x.location_id left join public.stock_supplies s on s.id = b.supply_id
      where x.status = 'inspection' and x.quantity > 0 and s.buyer_id is distinct from m and case when i.technical or app.policy_bool('stock.routine_by_engineer', false) then app.stock_role(m, 'ENG', coalesce(s.project_id, l.project_id)) else app.stock_keeps(m, l.id) end group by coalesce(s.id, b.id), s.id, b.id, i.id having s.id is null or b.id = (select min(y.id::text)::uuid from public.stock_batches y where y.supply_id = s.id and exists (select 1 from public.stock_balances where batch_id = y.id and status = 'inspection' and quantity > 0))
    union all select jsonb_build_object('kind', 'stock', 'rank', 23, 'type', 'stock_demand', 'id', d.id, 'ref', d.ref, 'title', i.name || ', ' || app.qty_text(d.quantity - app.demand_covered(d.id), i.unit), 'action', 'Reserve stock for a project', 'due_at', d.needed_on) from public.stock_demands d join public.stock_items i on i.id = d.item_id where d.state = 'open'
       and exists (select 1 from public.stock_locations l where l.is_active and l.custodian_id = m and (l.project_id is null or l.project_id = d.project_id) and app.stock_free(d.item_id, l.id) > 0)
    union all select jsonb_build_object('kind', 'stock', 'rank', case when q.check_on < v_today then 8 else 20 end, 'type', 'stock_case', 'id', q.id, 'ref', q.ref, 'title', q.title, 'action', 'Settle a stock discrepancy', 'due_at', q.check_on) from public.stock_cases q where q.owner_id = m and q.state = 'open'
    union all select jsonb_build_object('kind', 'stock', 'rank', 21, 'type', 'stock_count', 'id', c.id, 'ref', c.ref, 'title', l.name || ', ' || z.name, 'action', 'Count this zone', 'due_at', c.due_on) from public.stock_count_zones z join public.stock_counts c on c.id = z.count_id join public.stock_locations l on l.id = z.location_id where z.counter_id = m and z.state = 'assigned' and c.state = 'open'
    union all select jsonb_build_object('kind', 'stock', 'rank', 27, 'type', 'stock_count', 'id', c.id, 'ref', c.ref, 'title', c.name, 'action', 'Finish the count', 'due_at', c.due_on) from public.stock_counts c where c.owner_id = m and c.state = 'open'
    union all select jsonb_build_object('kind', 'stock', 'rank', 25, 'type', 'stock_service', 'id', s.id, 'ref', s.ref, 'title', i.name || ': ' || s.symptom, 'action', case s.state when 'back' then 'Test a repaired unit' when 'away' then 'Follow up the repair' else 'Arrange the service' end, 'due_at', coalesce(s.expected_on, s.due_on)) from public.stock_services s join public.stock_batches b on b.id = s.batch_id join public.stock_items i on i.id = b.item_id
       where (s.owner_id = m and s.state in ('open', 'away') and (s.kind <> 'repair' or s.review is not null)) or (s.state = 'back' and s.handled_by <> m and app.stock_role(m, 'ENG', (select project_id from public.stock_locations where id = s.location_id)))
    union all select jsonb_build_object('kind', 'stock', 'rank', 19, 'type', 'stock_service', 'id', s.id, 'ref', s.ref, 'title', i.name || ': ' || s.symptom, 'action', 'Decide repair or replacement', 'since', s.created_at) from public.stock_services s join public.stock_batches b on b.id = s.batch_id join public.stock_items i on i.id = b.item_id
       where s.state = 'open' and s.kind = 'repair' and s.review is null and app.stock_role(m, 'ENG', (select project_id from public.stock_locations where id = s.location_id))
    union all select jsonb_build_object('kind', 'stock', 'rank', 26, 'type', 'stock_disposal', 'id', d.id, 'ref', d.ref, 'title', d.reason, 'action', 'Record the release of disposed goods') from public.stock_disposals d where d.created_by = m and d.state = 'approved'
    union all select jsonb_build_object('kind', 'stock', 'rank', 45, 'type', 'stock_value', 'id', m, 'ref', '', 'title', count(*) || ' unit(s) without a known cost', 'action', 'Find the cost of company stock') from public.stock_batches b join lateral (select status from public.stock_valuations where batch_id = b.id order by version desc limit 1) y on true
       where y.status = 'pending' and exists (select 1 from public.stock_balances where batch_id = b.id and quantity > 0) and app.stock_role(m, 'ACC') having count(*) > 0) z;
  return v || jsonb_build_object('next', (select coalesce(jsonb_agg(x order by (x ->> 'rank')::int, x ->> 'due_at' nulls last), '[]'::jsonb) from (select case when y ->> 'kind' = 'stock' and (y ->> 'due_at')::date < v_today then y || '{"overdue": true}'::jsonb else y end x from jsonb_array_elements(v_more) y) z));
end $$;

alter function public.search(text) set schema app;
alter function app.search(text) rename to search_engineering;
create or replace function public.search(p_q text)
returns jsonb language plpgsql stable security definer set search_path = '' as $$
declare v jsonb := app.search_engineering(p_q); m uuid := app.current_person_id(); l text := '%' || replace(replace(btrim(coalesce(p_q, '')), '%', ''), '_', '') || '%';
begin
  return v || jsonb_build_object('stock', case when m is null or length(btrim(coalesce(p_q, ''))) < 2 then '[]'::jsonb else (select coalesce(jsonb_agg(jsonb_build_object('type', z.t, 'id', z.id, 'ref', z.ref, 'title', z.title, 'state', z.state)), '[]'::jsonb) from (
    select * from (select 'stock_item' t, i.id, i.ref, i.name || coalesce(' ' || i.model, '') title, i.state from public.stock_items i where i.name ilike l or i.ref ilike l or i.model ilike l or i.manufacturer ilike l or array_to_string(i.aliases, ' ') ilike l limit 12) a
    union all select * from (select 'stock_batch', b.id, b.ref, i.name || coalesce(' ' || b.serial, ' ' || b.lot_no, ''), coalesce((app.batch_position(b.id)).status, 'gone') from public.stock_batches b join public.stock_items i on i.id = b.item_id where b.ref ilike l or b.serial ilike l or b.lot_no ilike l limit 12) a
    union all select 'stock_place', id, ref, name, case when is_active then 'active' else 'closed' end from public.stock_locations where name ilike l or ref ilike l
    union all select * from (select 'stock_supply', id, ref, supplier || ', ' || order_reference, state from public.stock_supplies s where (ref ilike l or supplier ilike l or order_reference ilike l) and app.can_read_stock('supply', s.id) limit 12) a
    union all select 'stock_issue', k.id, k.ref, 'Goods with ' || app.person_name(k.holder_id), app.issue_brief(k) ->> 'state' from public.stock_issues k where k.ref ilike l and app.can_read_stock('issue', k.id)
    union all select 'stock_transfer', t.id, t.ref, t.reason, t.state from public.stock_transfers t where t.ref ilike l and app.can_read_stock('transfer', t.id)
    union all select 'stock_demand', d.id, d.ref, d.intended_use, d.state from public.stock_demands d where d.ref ilike l and app.can_read_stock('demand', d.id)
    union all select 'stock_service', s.id, s.ref, s.symptom, s.state from public.stock_services s where s.ref ilike l and app.can_read_stock('service', s.id)
    union all select 'stock_case', q.id, q.ref, q.title, q.state from public.stock_cases q where q.ref ilike l and app.can_read_stock('case', q.id)
    union all select 'stock_count', c.id, c.ref, c.name, c.state from public.stock_counts c where (c.ref ilike l or c.name ilike l) and app.can_read_stock('count', c.id)) z) end);
end $$;

-- The ledger against the balances. Empty when everything agrees.
create or replace function app.stock_integrity()
returns table (batch_id uuid, status text, location_id uuid, link_id uuid, ledger numeric, balance numeric) language sql stable security definer set search_path = '' as $$
  with e as (select m.batch_id, m.to_status s, m.to_location_id l, m.to_link_id k, m.quantity q from public.stock_moves m where app.stock_inside(m.to_status) union all select m.batch_id, m.from_status, m.from_location_id, m.from_link_id, -m.quantity from public.stock_moves m where app.stock_inside(m.from_status)),
  g as (select e.batch_id, e.s, e.l, e.k, sum(e.q) q from e group by 1, 2, 3, 4)
  select coalesce(g.batch_id, x.batch_id), coalesce(g.s, x.status), coalesce(g.l, x.location_id), coalesce(g.k, x.link_id), coalesce(g.q, 0), coalesce(x.quantity, 0)
    from g full join public.stock_balances x on x.batch_id = g.batch_id and x.status = g.s and coalesce(x.location_id, '00000000-0000-0000-0000-000000000000') = coalesce(g.l, '00000000-0000-0000-0000-000000000000') and coalesce(x.link_id, '00000000-0000-0000-0000-000000000000') = coalesce(g.k, '00000000-0000-0000-0000-000000000000')
   where coalesce(g.q, 0) <> coalesce(x.quantity, 0)
$$;

-- ---------------------------------------------------------------------------------------------
-- Settings and catalogue
-- ---------------------------------------------------------------------------------------------
insert into public.policy_settings (key, value, description, status, source_ref) values
  ('stock.case_check_days', '2', 'Working days before an open stock discrepancy is escalated.', 'proposed', 'Vol 08 p.10'),
  ('stock.service_notice_days', '14', 'Days of notice before service, calibration, warranty and hired-goods dates.', 'proposed', 'Vol 08 p.12'),
  ('stock.routine_by_engineer', 'false', 'An engineer also confirms routine supplies. Off: an independent custodian accepts them (S06).', 'proposed', 'Vol 08 p.4, decision D05');
update public.form_definitions set entry_mode = 'native', native_path = '/stock' where id in ('S01', 'S02', 'S03', 'S04', 'S06', 'S07', 'S08', 'S10', 'S11', 'S12', 'S13', 'I01', 'I02', 'I03', 'I04', 'I05');
update public.actions set implemented = true where code in ('S01', 'S02', 'S03', 'S04', 'S06', 'S07', 'S08', 'S10', 'S11', 'S12', 'S13');

-- ---------------------------------------------------------------------------------------------
-- Row level security and privileges
-- ---------------------------------------------------------------------------------------------
do $$
declare t text; f record;
begin
  foreach t in array array['stock_items', 'stock_locations'] loop
    execute format('alter table public.%I enable row level security', t);
    execute format('create policy %I on public.%I for select to authenticated using ((select app.is_active_person()))', t || '_read', t);
  end loop;
  for f in select * from (values ('stock_supplies', 'supply'), ('stock_demands', 'demand'), ('stock_batches', 'batch'), ('stock_services', 'service'), ('stock_issues', 'issue'), ('stock_transfers', 'transfer'), ('stock_cases', 'case'), ('stock_counts', 'count'), ('stock_adjustments', 'adjustment'), ('stock_disposals', 'disposal')) x(tab, kind) loop
    execute format('alter table public.%I enable row level security', f.tab);
    execute format('create policy %I on public.%I for select to authenticated using (app.can_read_stock(%L, id))', f.tab || '_read', f.tab, f.kind);
  end loop;
  for f in select * from (values ('stock_receipts', 'supply', 'supply_id'), ('stock_reservations', 'demand', 'demand_id'), ('stock_closings', 'issue', 'issue_id'), ('stock_transfer_lines', 'transfer', 'transfer_id'), ('stock_schedules', 'batch', 'batch_id'), ('stock_readings', 'batch', 'batch_id'), ('stock_moves', 'batch', 'batch_id'), ('stock_balances', 'batch', 'batch_id')) x(tab, kind, col) loop
    execute format('alter table public.%I enable row level security', f.tab);
    execute format('create policy %I on public.%I for select to authenticated using (app.can_read_stock(%L, %I))', f.tab || '_read', f.tab, f.kind, f.col);
  end loop;
  -- a count is read through its screen, which hides expected figures from the counters; tokens and values are never open
  foreach t in array array['stock_count_zones', 'stock_count_lines', 'stock_count_moves', 'stock_labels', 'stock_valuations'] loop execute format('alter table public.%I enable row level security', t); end loop;
  create policy stock_valuations_read on public.stock_valuations for select to authenticated using ((select app.stock_finance(app.current_person_id())));
  foreach t in array array['stock_items', 'stock_locations', 'stock_supplies', 'stock_receipts', 'stock_batches', 'stock_demands', 'stock_reservations', 'stock_services', 'stock_issues', 'stock_closings', 'stock_transfers', 'stock_transfer_lines', 'stock_cases', 'stock_counts', 'stock_count_zones', 'stock_count_lines', 'stock_count_moves', 'stock_adjustments', 'stock_disposals', 'stock_labels', 'stock_schedules', 'stock_readings', 'stock_valuations', 'stock_moves', 'stock_balances'] loop
    execute format('revoke all on public.%I from public, anon, authenticated, service_role', t);
    execute format('grant select on public.%I to service_role', t);
    if t not in ('stock_count_zones', 'stock_count_lines', 'stock_count_moves', 'stock_labels') then execute format('grant select on public.%I to authenticated', t); end if;
  end loop;
end $$;

do $$
declare f record;
begin
  for f in select p.oid::regprocedure as sig from pg_proc p join pg_namespace n on n.oid = p.pronamespace
            where n.nspname in ('app', 'public')
              and (p.proacl is null or exists (select 1 from aclexplode(p.proacl) a where a.grantee = 0)
                or (n.nspname = 'app' and p.proname in ('my_work_engineering', 'search_engineering', 'op_install_record_core', 'op_project_request_close_core', 'build_project_report_core', 'build_process_report_core', 'person_can_read_document_quality'))) loop
    execute 'revoke all on function ' || f.sig || ' from public, anon, authenticated, service_role';
  end loop;
end $$;
grant execute on function app.can_read_stock(text, uuid) to authenticated;
grant execute on function app.stock_finance(uuid) to authenticated;
grant execute on function app.current_person_id() to authenticated;
do $$
declare f record;
begin
  for f in select p.oid::regprocedure as sig from pg_proc p join pg_namespace n on n.oid = p.pronamespace where n.nspname = 'public'
      and p.proname in ('stock_overview', 'stock_choices', 'get_stock_item', 'get_stock_unit', 'get_stock_place', 'get_stock_supply', 'get_stock_demand', 'get_stock_issue', 'get_stock_transfer', 'get_stock_service', 'get_stock_case', 'get_stock_count', 'get_stock_change', 'scan_stock', 'get_project_stock', 'my_work', 'search') loop
    execute 'grant execute on function ' || f.sig || ' to authenticated';
  end loop;
end $$;
