-- Volume 06, part 3: factory, shipment, landed cost, receipt, money, settlement (PR11 to PR21).

-- ---------------------------------------------------------------------------------------------
-- Dates: the first promise is kept, the forecast moves
-- ---------------------------------------------------------------------------------------------
create or replace function app.supply_risk(p_supply uuid)
returns void language plpgsql security definer set search_path = '' as $$
declare r record;
begin
  for r in select n.id, n.ref, n.request_id, n.description, n.unit, n.needed_on, n.project_id, x.q, q.requester_id, s.expected_on from public.stock_supplies s join lateral (select a.need_id, a.quantity q from public.buy_allocations a join public.buy_order_lines l on l.id = a.line_id where l.supply_id = s.id and a.need_id is not null and a.plan is null
        union all select need_id, quantity from public.buy_inbound where supply_id = s.id and released_at is null and plan is null) x on true join public.buy_needs n on n.id = x.need_id join public.buy_requests q on q.id = n.request_id where s.id = p_supply and app.supply_late(s.id, n.needed_on, x.q) > 0 loop
    perform app.notify(coalesce((select pm_id from public.projects where id = r.project_id), r.requester_id), 'action', 'Goods will come too late', r.description || ', ' || app.qty_text(r.q, r.unit) || ', now expected ' || coalesce(to_char(r.expected_on, 'DD Mon YYYY'), 'on an unknown date'), 'buy_request', r.request_id, (select ref from public.buy_requests where id = r.request_id), 'risk:' || r.id::text, 'buy-risk:' || r.id::text || ':' || p_supply::text || ':' || coalesce(r.expected_on::text, 'none'), r.needed_on::timestamptz);
  end loop;
end $$;

create or replace function app.op_step_plan(p_actor uuid, p jsonb)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare o public.buy_orders; h public.buy_shipments; x jsonb; v_no int; k int := 0;
begin
  if app.j_uuid(p, 'order_id') is not null then
    o := app.order_get(p_actor, app.j_uuid(p, 'order_id'));
    if not (coalesce(p_actor in (o.coordinator_id, o.backup_id, o.buyer_id), false) or app.stock_role(p_actor, 'ACC', o.project_id)) then perform app.fail('forbidden', 'The coordinator, the buyer or an accountant plans the steps.'); end if;
    if not app.order_live(o.state) or o.state = 'closed' then perform app.fail('invalid_transition', 'This order is not running.'); end if;
  else h := app.shipment_get(p_actor, app.j_uuid(p, 'shipment_id'), array['planned', 'released', 'moving', 'arrived']); end if;
  select coalesce(max(no), 0) into v_no from public.buy_steps where order_id = o.id or shipment_id = h.id;
  for x in select * from app.rows_of(p, 'steps') loop
    continue when app.j_text(x, 'name') is null; k := k + 1;
    insert into public.buy_steps (order_id, shipment_id, no, name, kind, days, working_days, beside, planned_on, forecast_on, updated_by)
    values (o.id, h.id, v_no + k, btrim(x ->> 'name'), coalesce(app.j_text(x, 'kind'), 'other'), app.j_num(x, 'days')::int, app.j_bool(x, 'working_days', false), app.j_bool(x, 'beside', false), app.j_date(x, 'planned_on'), app.j_date(x, 'planned_on'), p_actor);
  end loop;
  if k = 0 then perform app.fail('missing_fields', 'Add at least one step.'); end if;
  return jsonb_build_object('steps', k);
end $$;

create or replace function app.op_step_report(p_actor uuid, p jsonb)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare s public.buy_steps; o public.buy_orders; h public.buy_shipments; v_doc uuid := app.j_uuid(p, 'document_id'); v_arr date := app.j_date(p, 'arrival_on'); v_supply uuid; v_project uuid;
begin
  perform app.require_fields(p, 'step_id');
  select * into s from public.buy_steps where id = app.j_uuid(p, 'step_id') for update;
  if not found then perform app.fail('not_found', 'This item is unavailable.'); end if;
  if s.order_id is not null then
    o := app.order_get(p_actor, s.order_id); v_project := o.project_id;
    if not (coalesce(p_actor in (o.coordinator_id, o.backup_id, o.buyer_id), false) or app.stock_role(p_actor, 'ACC', o.project_id)) then perform app.fail('forbidden', 'The coordinator, the buyer or an accountant reports progress.'); end if;
  else h := app.shipment_get(p_actor, s.shipment_id, array['planned', 'released', 'moving', 'arrived']); end if;
  if s.actual_on is not null and app.j_date(p, 'actual_on') is distinct from s.actual_on then perform app.require_fields(p, 'note'); end if;
  if app.j_date(p, 'actual_on') > app.business_date() then perform app.fail('invalid_input', 'A real date cannot be in the future.'); end if;
  if app.j_date(p, 'actual_on') is not null and s.kind in ('collection', 'transport', 'documents', 'clearance', 'inland', 'sample', 'packing') then perform app.stock_evidence(p_actor, v_doc, 'Attach the evidence of this step.'); else perform app.stock_evidence(p_actor, v_doc); end if;
  if app.j_date(p, 'forecast_on') is null and app.j_date(p, 'actual_on') is null and app.j_num(p, 'reported_quantity') is null and v_arr is null and app.j_text(p, 'note') is null then perform app.fail('missing_fields', 'Say what changed.'); end if;
  update public.buy_steps set forecast_on = coalesce(app.j_date(p, 'forecast_on'), forecast_on), actual_on = coalesce(app.j_date(p, 'actual_on'), actual_on), reported_quantity = coalesce(app.j_num(p, 'reported_quantity'), reported_quantity), carrier_ref = coalesce(app.j_text(p, 'carrier_ref'), carrier_ref),
      note = coalesce(app.j_text(p, 'note'), note), document_id = coalesce(v_doc, document_id), updated_by = p_actor, updated_at = now() where id = s.id;
  if v_arr is not null then
    if h.id is not null then update public.buy_shipments set forecast_on = v_arr where id = h.id; end if;
    for v_supply in update public.stock_supplies set expected_on = v_arr where state = 'open' and expected_on is distinct from v_arr and id in (select l.supply_id from public.buy_order_lines l where (h.id is null and l.order_id = o.id) or l.id in (select line_id from public.buy_lots where shipment_id = h.id)) returning id loop perform app.supply_risk(v_supply); end loop;
  end if;
  perform app.stock_link(p_actor, v_doc, case when o.id is null then 'buy_shipment' else 'buy_order' end, coalesce(o.id, h.id));
  perform app.log_event(p_actor, 'PR13.PROGRESS', case when o.id is null then 'buy_shipment' else 'buy_order' end, coalesce(o.id, h.id), coalesce(o.po_no, h.ref), v_project, s.forecast_on::text, coalesce(p ->> 'actual_on', p ->> 'forecast_on'), null, app.j_text(p, 'note'), jsonb_build_object('step', s.name, 'arrival', v_arr, 'reported_quantity', app.j_num(p, 'reported_quantity')));
  return jsonb_build_object('step_id', s.id);
end $$;

create or replace function app.back_days(p_date date, p_days int, p_working boolean)
returns date language plpgsql stable security definer set search_path = '' as $$
declare v date := p_date; n int := coalesce(p_days, 0); guard int := 0;
begin
  if not p_working then return p_date - n; end if;
  while n > 0 and guard < 2000 loop v := v - 1; guard := guard + 1; if app.is_working_day(v) then n := n - 1; end if; end loop;
  return v;
end $$;

-- Backwards from the date on site. Steps that run beside each other are not added up.
create or replace function app.step_schedule(p_order uuid, p_shipment uuid, p_finish date)
returns jsonb language plpgsql stable security definer set search_path = '' as $$
declare s record; v jsonb := '[]'; v_finish date := p_finish; v_start date; v_group date := null; v_done date;
begin
  for s in select y.*, row_number() over (order by (y.shipment_id is not null), y.no) rn from public.buy_steps y where y.order_id = p_order or y.shipment_id = p_shipment order by rn desc loop
    v_start := app.back_days(v_finish, s.days, s.working_days); v_group := least(v_group, v_start); v_done := coalesce(s.actual_on, s.forecast_on, s.planned_on);
    v := jsonb_build_array(jsonb_build_object('id', s.id, 'name', s.name, 'kind', s.kind, 'days', s.days, 'working_days', s.working_days, 'beside', s.beside, 'planned_on', s.planned_on, 'forecast_on', s.forecast_on, 'actual_on', s.actual_on, 'reported_quantity', s.reported_quantity, 'carrier_ref', s.carrier_ref, 'note', s.note,
        'document', app.doc_brief(s.document_id), 'updated_by', app.person_name(s.updated_by), 'updated_at', s.updated_at, 'mine', case when p_order is not null then s.order_id is not null else true end, 'latest_start', case when p_finish is not null then v_start end, 'latest_finish', case when p_finish is not null then v_finish end, 'float', v_finish - v_done)) || v;
    if not s.beside then v_finish := v_group; v_group := null; end if;
  end loop;
  return v;
end $$;

-- ---------------------------------------------------------------------------------------------
-- PR13 Factory inspection
-- ---------------------------------------------------------------------------------------------
create or replace function app.line_passed(p_line uuid)
returns numeric language sql stable security definer set search_path = '' as $$
  select coalesce(sum(i.passed), 0) from public.buy_inspections i join public.buy_orders o on o.id = i.order_id where i.line_id = p_line and i.state = 'approved' and i.order_version = o.version
$$;

create or replace function app.op_factory_submit(p_actor uuid, p jsonb)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare l public.buy_order_lines; o public.buy_orders; i public.buy_inspections; v_doc uuid := app.j_uuid(p, 'document_id'); v_rev uuid := app.j_uuid(p, 'reviewer_id'); v_req uuid;
begin
  perform app.require_fields(p, 'line_id', 'lot', 'passed', 'test_note');
  select * into l from public.buy_order_lines where id = app.j_uuid(p, 'line_id');
  o := app.order_get(p_actor, l.order_id);
  if not app.stock_role(p_actor, 'ENG', o.project_id) then perform app.fail('forbidden', 'An engineer records the factory inspection.'); end if;
  if app.buy_was_buyer(p_actor, o.id) then perform app.fail('forbidden', 'You bought these goods. A different engineer inspects them.'); end if;
  if l.kind <> 'goods' or o.state not in ('placed', 'confirmed') then perform app.fail('invalid_transition', 'Inspect the goods of a running order.'); end if;
  if v_rev is not null and (v_rev = p_actor or not app.stock_role(v_rev, 'REV', o.project_id)) then perform app.fail('invalid_input', 'Name an independent reviewer.'); end if;
  if app.j_uuid(p, 'retest_of') is not null and not exists (select 1 from public.buy_inspections where id = app.j_uuid(p, 'retest_of') and line_id = l.id and failed > 0) then perform app.fail('invalid_input', 'Choose the failed inspection of this line.'); end if;
  if app.line_passed(l.id) + app.j_num(p, 'passed') > l.quantity + coalesce((select (app.supply_totals(s) ->> 'returned')::numeric from public.stock_supplies s where s.id = l.supply_id), 0) then perform app.fail('invalid_input', 'More would pass than was ordered.'); end if;
  perform app.stock_evidence(p_actor, v_doc, 'Attach the test report and photos.');
  insert into public.buy_inspections (ref, order_id, line_id, order_version, lot, passed, failed, test_note, retest_of, document_id, inspector_id)
  values (app.next_ref('buy_inspection', 'LC-FAT', 5), o.id, l.id, o.version, btrim(p ->> 'lot'), app.j_num(p, 'passed'), coalesce(app.j_num(p, 'failed'), 0), btrim(p ->> 'test_note'), app.j_uuid(p, 'retest_of'), v_doc, p_actor) returning * into i;
  perform app.stock_link(p_actor, v_doc, 'buy_order', o.id);
  v_req := app.open_approval(p_actor, 'PR13', 'buy_inspection', i.id, i.ref, 1, o.project_id, 'Factory inspection: ' || l.description || ', lot ' || i.lot, jsonb_build_object('Order', o.po_no || ', version ' || o.version, 'Item', l.description, 'Lot', i.lot, 'Passed', app.qty_text(i.passed, l.unit), 'Failed', app.qty_text(i.failed, l.unit), 'Test', i.test_note),
      case when v_rev is null then '[{"requirement":"TEC","label":"Technical approver"}]'::jsonb else jsonb_build_array(jsonb_build_object('requirement', 'REV', 'label', 'Named reviewer', 'designated', v_rev)) end, null, array_append(o.past_buyers, o.buyer_id));
  if i.failed > 0 then perform app.buy_open_case(p_actor, o.id, l.id, 'rejected', app.qty_text(i.failed, l.unit) || ' of ' || l.description || ' failed at the factory', i.failed, null, coalesce(o.coordinator_id, o.buyer_id), null, null, null, v_doc); end if;
  return jsonb_build_object('inspection_id', i.id, 'request_id', v_req);
end $$;

-- ---------------------------------------------------------------------------------------------
-- PR14 Shipment, PR15 Clearance
-- ---------------------------------------------------------------------------------------------
create or replace function app.shipment_get(p_actor uuid, p_id uuid, p_states text[])
returns public.buy_shipments language plpgsql security definer set search_path = '' as $$
declare h public.buy_shipments;
begin
  select * into h from public.buy_shipments where id = p_id for update;
  if not found or not app.can_read_buy('buy_shipment', h.id, p_actor) then perform app.fail('not_found', 'This item is unavailable.'); end if;
  if not (coalesce(p_actor in (h.coordinator_id, h.backup_id, h.processor_id, h.created_by), false) or app.stock_role(p_actor, 'ACC')) then perform app.fail('forbidden', 'The coordinator, the processor or an accountant works on this shipment.'); end if;
  if not h.state = any (p_states) then perform app.fail('invalid_transition', 'This is not possible while the shipment is ' || case h.state when 'planned' then 'planned' when 'released' then 'released' when 'moving' then 'on the way' when 'arrived' then 'at its destination' else 'finished' end || '.'); end if;
  return h;
end $$;

create or replace function app.op_shipment_save(p_actor uuid, p jsonb)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare h public.buy_shipments; v_id uuid := app.j_uuid(p, 'shipment_id'); x jsonb; l public.buy_order_lines; o public.buy_orders; v_q numeric; v_repl boolean; v_sum numeric; v_n int := 0; v_ret numeric; v_doc text;
begin
  perform app.require_fields(p, 'title', 'mode', 'origin', 'destination', 'coordinator_id', 'planned_on');
  if v_id is not null then h := app.shipment_get(p_actor, v_id, array['planned']);
  elsif not (app.stock_role(p_actor, 'ACC') or app.stock_role(p_actor, 'BUY')) then perform app.fail('forbidden', 'A buyer or an accountant prepares a shipment.'); end if;
  perform app.eng_person(app.j_uuid(p, 'coordinator_id'), 'coordinator');
  if v_id is null then
    insert into public.buy_shipments (ref, title, mode, origin, destination, coordinator_id, planned_on, forecast_on, created_by) values (app.next_ref('buy_shipment', 'LC-SHP', 5), btrim(p ->> 'title'), p ->> 'mode', btrim(p ->> 'origin'), btrim(p ->> 'destination'), app.j_uuid(p, 'coordinator_id'), app.j_date(p, 'planned_on'), app.j_date(p, 'planned_on'), p_actor) returning * into h;
    for v_doc in select jsonb_array_elements_text(value) from public.policy_settings where key = 'buying.shipment_papers' and p ->> 'mode' in ('sea', 'air', 'mixed') loop insert into public.buy_papers (shipment_id, name) values (h.id, v_doc) on conflict do nothing; end loop;
  end if;
  update public.buy_shipments set title = btrim(p ->> 'title'), mode = p ->> 'mode', forwarder = app.j_text(p, 'forwarder'), origin = btrim(p ->> 'origin'), destination = btrim(p ->> 'destination'), carrier_ref = app.j_text(p, 'carrier_ref'), coordinator_id = app.j_uuid(p, 'coordinator_id'), backup_id = app.j_uuid(p, 'backup_id'), processor_id = app.j_uuid(p, 'processor_id') where id = h.id returning * into h;
  delete from public.buy_lots where shipment_id = h.id;
  for x in select * from app.rows_of(p, 'lots') loop
    v_q := app.j_num(x, 'quantity'); continue when v_q is null; v_n := v_n + 1; v_repl := app.j_bool(x, 'replacement', false);
    select * into l from public.buy_order_lines where id = app.j_uuid(x, 'line') for update;
    if not found or l.kind <> 'goods' then perform app.fail('invalid_input', 'Choose the order line of each lot.'); end if;
    o := app.order_get(p_actor, l.order_id);
    if o.state not in ('placed', 'confirmed') then perform app.fail('policy_hold', o.po_no || ' must be sent to the supplier before its goods ship.'); end if;
    if app.j_text(x, 'marks') is null then perform app.fail('missing_fields', 'Give each lot its package marks.'); end if;
    perform app.stock_check_quantity((select i from public.stock_items i where i.id = l.item_id), v_q);
    insert into public.buy_lots (shipment_id, line_id, quantity, replacement, marks, packages, net_kg, gross_kg, volume_m3, handling) values (h.id, l.id, v_q, v_repl, btrim(x ->> 'marks'), app.j_num(x, 'packages'), app.j_num(x, 'net_kg'), app.j_num(x, 'gross_kg'), app.j_num(x, 'volume_m3'), app.j_text(x, 'handling'));
    select coalesce(sum(b.quantity), 0) into v_sum from public.buy_lots b join public.buy_shipments y on y.id = b.shipment_id where b.line_id = l.id and b.replacement = v_repl and y.state <> 'cancelled';
    if not v_repl and v_sum > l.quantity then perform app.fail('policy_hold', 'Only ' || app.qty_text(l.quantity - (v_sum - v_q), l.unit) || ' of ' || l.description || ' are not on a shipment yet.'); end if;
    if v_repl then select (app.supply_totals(s) ->> 'returned')::numeric + (app.supply_totals(s) ->> 'rejected')::numeric + (app.supply_totals(s) ->> 'held')::numeric into v_ret from public.stock_supplies s where s.id = l.supply_id; if v_sum > v_ret then perform app.fail('policy_hold', 'Only rejected units of ' || l.description || ' are replaced.'); end if; end if;
  end loop;
  if v_n = 0 then perform app.fail('missing_fields', 'Add the goods of this shipment.'); end if;
  if v_id is null then perform app.notify(h.coordinator_id, 'action', 'You coordinate a shipment', h.title, 'buy_shipment', h.id, h.ref, 'release', 'buy-shipment:' || h.id::text); end if;
  perform app.log_event(p_actor, 'PR14.PLAN', 'buy_shipment', h.id, h.ref, null, null, h.state, null, null, jsonb_build_object('lots', v_n));
  return jsonb_build_object('shipment_id', h.id, 'ref', h.ref);
end $$;

create or replace function app.op_shipment_release(p_actor uuid, p jsonb)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare h public.buy_shipments; r record;
begin
  perform app.require_fields(p, 'shipment_id', 'note'); h := app.shipment_get(p_actor, app.j_uuid(p, 'shipment_id'), array['planned']);
  if not coalesce(p_actor in (h.coordinator_id, coalesce(h.backup_id, h.coordinator_id)), false) then perform app.fail('forbidden', app.person_name(h.coordinator_id) || ' releases this shipment.'); end if;
  for r in select l.id, l.description, l.unit, o.po_no, o.state, o.factory_check, (select sum(b.quantity) from public.buy_lots b join public.buy_shipments y on y.id = b.shipment_id where b.line_id = l.id and (y.id = h.id or y.state in ('released', 'moving', 'arrived', 'closed'))) q from public.buy_order_lines l join public.buy_orders o on o.id = l.order_id where l.id in (select line_id from public.buy_lots where shipment_id = h.id) loop
    if r.state <> 'confirmed' then perform app.fail('policy_hold', r.po_no || ' is not confirmed by the supplier as ordered.'); end if;
    if r.factory_check and r.q > app.line_passed(r.id) then perform app.fail('policy_hold', 'Only ' || app.qty_text(app.line_passed(r.id), r.unit) || ' of ' || r.description || ' passed the factory inspection for the current order. ' || app.num_text(r.q) || ' would ship.'); end if;
  end loop;
  update public.buy_shipments set state = 'released', release_note = btrim(p ->> 'note'), released_by = p_actor where id = h.id;
  perform app.close_inbox('buy_shipment', h.id, 'release');
  perform app.log_event(p_actor, 'PR14.RELEASE', 'buy_shipment', h.id, h.ref, null, 'planned', 'released', null, p ->> 'note');
  return jsonb_build_object('shipment_id', h.id);
end $$;

create or replace function app.op_shipment_dispatch(p_actor uuid, p jsonb)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare h public.buy_shipments; v_doc uuid := app.j_uuid(p, 'document_id'); v_supply uuid;
begin
  perform app.require_fields(p, 'shipment_id', 'dispatched_on', 'forecast_on', 'carrier_ref'); h := app.shipment_get(p_actor, app.j_uuid(p, 'shipment_id'), array['released']);
  if app.j_date(p, 'dispatched_on') > app.business_date() then perform app.fail('invalid_input', 'The goods cannot have left in the future.'); end if;
  perform app.stock_evidence(p_actor, v_doc, 'Attach the packing list or transport document.');
  update public.buy_shipments set state = 'moving', dispatched_on = app.j_date(p, 'dispatched_on'), forecast_on = app.j_date(p, 'forecast_on'), carrier_ref = btrim(p ->> 'carrier_ref') where id = h.id;
  for v_supply in update public.stock_supplies set expected_on = app.j_date(p, 'forecast_on') where state = 'open' and id in (select l.supply_id from public.buy_lots b join public.buy_order_lines l on l.id = b.line_id where b.shipment_id = h.id) returning id loop perform app.supply_risk(v_supply); end loop;
  perform app.set_timer('buy_shipment', h.id, 'arrival', 'overdue', app.buy_evening(app.j_date(p, 'forecast_on')));
  perform app.stock_link(p_actor, v_doc, 'buy_shipment', h.id);
  perform app.log_event(p_actor, 'PR14', 'buy_shipment', h.id, h.ref, null, 'released', 'moving', null, null, jsonb_build_object('carrier', p ->> 'carrier_ref', 'arrival', p ->> 'forecast_on'));
  return jsonb_build_object('shipment_id', h.id);
end $$;

-- Reaching the gate is not a receipt. The store or site still counts and inspects (S04, S05).
create or replace function app.op_shipment_arrive(p_actor uuid, p jsonb)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare h public.buy_shipments; v uuid;
begin
  perform app.require_fields(p, 'shipment_id', 'arrived_on'); h := app.shipment_get(p_actor, app.j_uuid(p, 'shipment_id'), array['moving']);
  if app.j_date(p, 'arrived_on') > app.business_date() then perform app.fail('invalid_input', 'The arrival cannot be in the future.'); end if;
  update public.buy_shipments set state = 'arrived', arrived_on = app.j_date(p, 'arrived_on') where id = h.id; perform app.cancel_timers('buy_shipment', h.id); perform app.close_inbox('buy_shipment', h.id, 'late');
  for v in select distinct z.custodian_id from public.buy_lots b join public.buy_order_lines l on l.id = b.line_id join public.stock_supplies s on s.id = l.supply_id join public.stock_locations z on z.id = s.location_id where b.shipment_id = h.id loop
    perform app.notify(v, 'action', 'Count the goods of a shipment', h.title, 'buy_shipment', h.id, h.ref, 'count', 'buy-count:' || h.id::text || ':' || v::text);
  end loop;
  perform app.log_event(p_actor, 'PR14.ARRIVE', 'buy_shipment', h.id, h.ref, null, 'moving', 'arrived', null, app.j_text(p, 'note'));
  return jsonb_build_object('shipment_id', h.id);
end $$;

create or replace function app.op_shipment_paper(p_actor uuid, p jsonb)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare h public.buy_shipments; y public.buy_papers; v_doc uuid := app.j_uuid(p, 'document_id'); v_state text := coalesce(app.j_text(p, 'state'), 'open');
begin
  if app.j_uuid(p, 'paper_id') is null then
    perform app.require_fields(p, 'shipment_id', 'name'); h := app.shipment_get(p_actor, app.j_uuid(p, 'shipment_id'), array['planned', 'released', 'moving', 'arrived']);
    if exists (select 1 from public.buy_papers where shipment_id = h.id and lower(name) = lower(btrim(p ->> 'name'))) then perform app.fail('duplicate', 'This document is already on the list.'); end if;
    insert into public.buy_papers (shipment_id, name, source, effective_on, note) values (h.id, btrim(p ->> 'name'), app.j_text(p, 'source'), app.j_date(p, 'effective_on'), app.j_text(p, 'note')) returning * into y;
  else
    select * into y from public.buy_papers where id = app.j_uuid(p, 'paper_id') for update; h := app.shipment_get(p_actor, y.shipment_id, array['planned', 'released', 'moving', 'arrived']);
    if v_state = 'verified' then perform app.require_fields(p, 'source'); perform app.stock_evidence(p_actor, v_doc, 'Attach the document.'); elsif v_state = 'not_required' then perform app.require_fields(p, 'source', 'note'); end if;
    update public.buy_papers set state = v_state, source = coalesce(app.j_text(p, 'source'), source), effective_on = coalesce(app.j_date(p, 'effective_on'), effective_on), note = app.j_text(p, 'note'), document_id = coalesce(v_doc, document_id), checked_by = p_actor, checked_at = now() where id = y.id;
    perform app.stock_link(p_actor, v_doc, 'buy_shipment', h.id);
  end if;
  perform app.log_event(p_actor, 'PR15', 'buy_shipment', h.id, h.ref, null, null, v_state, null, app.j_text(p, 'note'), jsonb_build_object('paper', y.name));
  return jsonb_build_object('paper_id', y.id);
end $$;

create or replace function app.op_shipment_end(p_actor uuid, p jsonb)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare h public.buy_shipments; v_open text;
begin
  perform app.require_fields(p, 'shipment_id', 'note'); h := app.shipment_get(p_actor, app.j_uuid(p, 'shipment_id'), array['planned', 'released', 'arrived']);
  if h.state <> 'arrived' then
    if exists (select 1 from public.buy_charges where shipment_id = h.id and state in ('review', 'approved')) then perform app.fail('policy_hold', 'Charges are recorded for this shipment. Settle them first.'); end if;
    update public.buy_shipments set state = 'cancelled' where id = h.id;
  else
    select string_agg(name, ', ') into v_open from public.buy_papers where shipment_id = h.id and state = 'open';
    if v_open is not null then perform app.fail('policy_hold', 'These documents are not checked: ' || v_open || '.'); end if;
    if exists (select 1 from public.buy_charges where shipment_id = h.id and (state = 'review' or (state = 'approved' and stage <> 'actual'))) then perform app.fail('policy_hold', 'A charge is still an estimate or waits for a decision.'); end if;
    update public.buy_shipments set state = 'closed' where id = h.id;
  end if;
  perform app.close_inbox('buy_shipment', h.id); perform app.cancel_timers('buy_shipment', h.id);
  perform app.log_event(p_actor, 'PR14.END', 'buy_shipment', h.id, h.ref, null, h.state, case when h.state = 'arrived' then 'closed' else 'cancelled' end, null, p ->> 'note');
  return jsonb_build_object('shipment_id', h.id);
end $$;

-- ---------------------------------------------------------------------------------------------
-- Landed cost: shared charges are divided once, exactly
-- ---------------------------------------------------------------------------------------------
create or replace function app.charge_measures(c public.buy_charges)
returns table (line_id uuid, measure numeric) language sql stable security definer set search_path = '' as $$
  select l.id, case c.basis when 'direct' then case when l.id = c.line_id then 1 end when 'weight' then case when count(*) = count(b.gross_kg) then sum(b.gross_kg) end when 'volume' then case when count(*) = count(b.volume_m3) then sum(b.volume_m3) end
      when 'packages' then case when count(*) = count(b.packages) then sum(b.packages) end else sum(case when l.quantity > 0 then l.total * b.quantity / l.quantity * o.rate else 0 end) end
    from public.buy_lots b join public.buy_order_lines l on l.id = b.line_id join public.buy_orders o on o.id = l.order_id where b.shipment_id = c.shipment_id and (c.basis <> 'direct' or l.id = c.line_id) group by l.id order by l.id
$$;

create or replace function app.op_charge_submit(p_actor uuid, p jsonb)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare h public.buy_shipments; c public.buy_charges; old public.buy_charges; v_doc uuid := app.j_uuid(p, 'document_id'); v_cur text; v_n int; v_req uuid; v_project uuid; v_parts numeric[]; v_m numeric[]; v_names text[]; v_other text;
begin
  perform app.require_fields(p, 'shipment_id', 'kind', 'description', 'stage', 'amount', 'currency', 'basis');
  h := app.shipment_get(p_actor, app.j_uuid(p, 'shipment_id'), array['planned', 'released', 'moving', 'arrived', 'closed']); perform app.buy_accountant(p_actor, null);
  select min(o.budget_currency), count(distinct o.budget_currency) into v_cur, v_n from public.buy_lots b join public.buy_order_lines l on l.id = b.line_id join public.buy_orders o on o.id = l.order_id where b.shipment_id = h.id;
  if v_n <> 1 then perform app.fail('policy_hold', 'The orders on this shipment use different budget currencies. Record their charges on separate shipments.'); end if;
  if upper(p ->> 'currency') <> v_cur then perform app.require_fields(p, 'rate', 'rate_on', 'rate_source'); end if;
  if h.state = 'closed' or app.j_uuid(p, 'replaces_id') is not null then perform app.require_fields(p, 'override_reason'); end if;
  if app.j_uuid(p, 'replaces_id') is not null then
    select * into old from public.buy_charges where id = app.j_uuid(p, 'replaces_id') and shipment_id = h.id;
    if not found or old.state <> 'approved' then perform app.fail('invalid_input', 'Choose the approved charge this one replaces.'); end if;
    if exists (select 1 from public.buy_payments where charge_id = old.id and state <> 'cancelled' and state <> 'returned') and app.j_num(p, 'amount') < (select sum(amount) from public.buy_payments where charge_id = old.id and state not in ('cancelled', 'returned')) then perform app.fail('policy_hold', 'More than this was already approved for payment.'); end if;
  else
    select ref into v_other from public.buy_charges where shipment_id = h.id and kind = p ->> 'kind' and state in ('review', 'approved') and coalesce(line_id::text, '') = coalesce(app.j_text(p, 'line_id'), '') and lower(description) = lower(btrim(p ->> 'description')) limit 1;
    if v_other is not null then perform app.fail('duplicate', 'This charge is already recorded as ' || v_other || '. Replace it instead of adding it again.'); end if;
  end if;
  if p ->> 'stage' = 'actual' then perform app.stock_evidence(p_actor, v_doc, 'Attach the invoice or assessment of this charge.'); perform app.require_fields(p, 'supplier_id'); else perform app.stock_evidence(p_actor, v_doc); end if;
  insert into public.buy_charges (ref, shipment_id, kind, description, supplier_id, stage, amount, currency, rate, rate_on, rate_source, recoverable, basis, line_id, override_reason, replaces_id, document_id, created_by)
  values (app.next_ref('buy_charge', 'LC-CST', 5), h.id, p ->> 'kind', btrim(p ->> 'description'), app.j_uuid(p, 'supplier_id'), p ->> 'stage', app.j_num(p, 'amount'), upper(btrim(p ->> 'currency')), case when upper(p ->> 'currency') = v_cur then 1 else app.j_num(p, 'rate') end, coalesce(app.j_date(p, 'rate_on'), app.business_date()), coalesce(app.j_text(p, 'rate_source'), 'Same currency'),
    coalesce(app.j_num(p, 'recoverable'), 0), p ->> 'basis', case when p ->> 'basis' = 'direct' then app.j_uuid(p, 'line_id') end, app.j_text(p, 'override_reason'), old.id, v_doc, p_actor) returning * into c;
  select array_agg(m.measure order by m.line_id), array_agg(l.description order by m.line_id) into v_m, v_names from app.charge_measures(c) m join public.buy_order_lines l on l.id = m.line_id;
  if v_m is null then perform app.fail('invalid_input', 'That line is not on this shipment.'); end if;
  if exists (select 1 from unnest(v_m) x where x is null) then perform app.fail('policy_hold', 'Give every lot its ' || case c.basis when 'weight' then 'gross weight' when 'volume' then 'volume' else 'number of packages' end || ' first. Without it the charge cannot be shared.'); end if;
  v_parts := app.split_amount(round((c.amount - c.recoverable) * c.rate, 2), v_m);
  select case when count(distinct coalesce(o.project_id, '00000000-0000-0000-0000-000000000000')) = 1 then min(o.project_id::text)::uuid end into v_project from public.buy_lots b join public.buy_order_lines l on l.id = b.line_id join public.buy_orders o on o.id = l.order_id where b.shipment_id = h.id;
  perform app.stock_link(p_actor, v_doc, 'buy_charge', c.id);
  v_req := app.open_approval(p_actor, 'F06', 'buy_charge', c.id, h.ref, 1, v_project, initcap(c.kind) || ' charge for ' || h.title, jsonb_strip_nulls(jsonb_build_object('Shipment', h.title, 'Charge', c.description, 'Amount', c.currency || ' ' || to_char(c.amount, 'FM999,999,999,990.00'), 'Stage', initcap(c.stage), 'Rate', case when c.rate <> 1 then app.num_text(c.rate) || ' on ' || to_char(c.rate_on, 'DD Mon YYYY') || ', ' || c.rate_source end,
      'Shared', (select string_agg(n || ' ' || v_cur || ' ' || to_char(a, 'FM999,999,999,990.00'), '; ') from unnest(v_names, v_parts) z(n, a)), 'Replaces', old.ref, 'Reason', c.override_reason)), app.buy_gates(v_project, c.supplier_id, v_cur, round(c.amount * c.rate, 2)));
  return jsonb_build_object('charge_id', c.id, 'request_id', v_req);
end $$;

create or replace function app.charge_approve(p_charge uuid, p_actor uuid)
returns void language plpgsql security definer set search_path = '' as $$
declare c public.buy_charges; v_ids uuid[]; v_m numeric[]; v_parts numeric[]; k int; r record; v_b uuid[]; v_w numeric[]; v_p numeric[]; j int; v_kind text;
begin
  select * into c from public.buy_charges where id = p_charge for update;
  if c.replaces_id is not null then
    if (select state from public.buy_charges where id = c.replaces_id) <> 'approved' then perform app.fail('policy_hold', 'The charge this one replaces was already replaced.'); end if;
    insert into public.buy_postings (budget_id, kind, amount, source_type, source_id, reason, actor_id) select budget_id, kind, -sum(amount), 'buy_charge', c.replaces_id, 'Replaced by ' || c.ref, p_actor from public.buy_postings where source_type = 'buy_charge' and source_id = c.replaces_id group by budget_id, kind having sum(amount) <> 0;
    update public.buy_charges set state = 'replaced' where id = c.replaces_id;
    update public.buy_payments set charge_id = c.id where charge_id = c.replaces_id; update public.buy_invoices set charge_id = c.id where charge_id = c.replaces_id;
  end if;
  select array_agg(line_id order by line_id), array_agg(measure order by line_id) into v_ids, v_m from app.charge_measures(c);
  v_parts := app.split_amount(round((c.amount - c.recoverable) * c.rate, 2), v_m);
  for k in 1 .. cardinality(v_ids) loop
    insert into public.buy_shares (charge_id, line_id, measure, amount) values (c.id, v_ids[k], v_m[k], v_parts[k]);
    select array_agg(b order by b), array_agg(q order by b) into v_b, v_w from (select n.budget_id b, sum(a.quantity) q from public.buy_allocations a join public.buy_needs n on n.id = a.need_id where a.line_id = v_ids[k] group by 1) z;
    v_p := app.split_amount(v_parts[k], v_w);
    for j in 1 .. cardinality(v_b) loop
      perform 1 from public.buy_budgets where id = v_b[j] for update;
      foreach v_kind in array case when c.stage = 'actual' then array['commit', 'recognise'] else array['commit'] end loop
        if v_p[j] <> 0 then insert into public.buy_postings (budget_id, kind, amount, source_type, source_id, reason, actor_id) values (v_b[j], v_kind, v_p[j], 'buy_charge', c.id, initcap(c.kind) || ' charge ' || c.ref, p_actor); end if;
      end loop;
      if (app.budget_figures(v_b[j]) ->> 'available')::numeric < 0 then perform app.fail('policy_hold', 'The budget line ' || (select ref || ' ' || name from public.buy_budgets where id = v_b[j]) || ' cannot carry this charge.'); end if;
    end loop;
  end loop;
  update public.buy_charges set state = 'approved', decided_at = now() where id = c.id;
end $$;

-- Cost of each line at its destination, in the budget currency.
create or replace function app.landed(p_order uuid, p_shipment uuid default null)
returns jsonb language sql stable security definer set search_path = '' as $$
  with l as (select l.*, o.rate, o.budget_currency, o.po_no, round(l.total * o.rate, 2) goods from public.buy_order_lines l join public.buy_orders o on o.id = l.order_id where l.kind = 'goods' and (o.id = p_order or l.id in (select line_id from public.buy_lots where shipment_id = p_shipment))),
  s as (select x.line_id, c.kind, sum(x.amount) a from public.buy_shares x join public.buy_charges c on c.id = x.charge_id and c.state = 'approved' where x.line_id in (select id from l) group by 1, 2)
  select jsonb_build_object('currency', (select min(budget_currency) from l), 'lines', coalesce((select jsonb_agg(jsonb_build_object('line_id', l.id, 'order', l.po_no, 'what', l.description, 'unit', l.unit, 'quantity', l.quantity, 'goods', l.goods, 'charges', (select coalesce(jsonb_object_agg(kind, a), '{}'::jsonb) from s where s.line_id = l.id), 'total', l.goods + coalesce((select sum(a) from s where s.line_id = l.id), 0),
      'per_unit', case when l.quantity > 0 then round((l.goods + coalesce((select sum(a) from s where s.line_id = l.id), 0)) / l.quantity, 2) end) order by l.po_no, l.line_no) from l), '[]'::jsonb), 'total', coalesce((select sum(goods) from l), 0) + coalesce((select sum(a) from s), 0), 'provisional', exists (select 1 from public.buy_charges c join public.buy_shares x on x.charge_id = c.id where x.line_id in (select id from l) and c.state = 'approved' and c.stage <> 'actual'))
$$;

-- ---------------------------------------------------------------------------------------------
-- PR16 Receive, PR17 Inspect: the stock module does it. These rules are added for ordered goods.
-- ---------------------------------------------------------------------------------------------
alter function app.op_supply_save(uuid, jsonb) rename to op_supply_save_stock;
create or replace function app.op_supply_save(p_actor uuid, p jsonb)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare v jsonb;
begin
  if exists (select 1 from public.buy_order_lines where supply_id = app.j_uuid(p, 'supply_id')) then perform app.fail('policy_hold', 'This delivery belongs to an approved order. Ask for a change of the order instead.'); end if;
  v := app.op_supply_save_stock(p_actor, p); perform app.supply_risk((v ->> 'supply_id')::uuid); return v;
end $$;

alter function app.op_supply_close(uuid, jsonb) rename to op_supply_close_stock;
create or replace function app.op_supply_close(p_actor uuid, p jsonb)
returns jsonb language plpgsql security definer set search_path = '' as $$
begin
  if exists (select 1 from public.buy_order_lines l join public.buy_orders o on o.id = l.order_id where l.supply_id = app.j_uuid(p, 'supply_id') and o.state <> 'cancelled') then perform app.fail('policy_hold', 'This delivery closes with its order, after the final check.'); end if;
  return app.op_supply_close_stock(p_actor, p);
end $$;

alter function app.op_supply_receive(uuid, jsonb) rename to op_supply_receive_stock;
create or replace function app.op_supply_receive(p_actor uuid, p jsonb)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare v_order uuid; v jsonb;
begin
  select order_id into v_order from public.buy_order_lines where supply_id = app.j_uuid(p, 'supply_id');
  if app.buy_was_buyer(p_actor, v_order) then perform app.fail('forbidden', 'You bought these goods. A different person counts them.'); end if;
  v := app.op_supply_receive_stock(p_actor, p);
  return v;
end $$;

alter function app.op_demand_cancel(uuid, jsonb) rename to op_demand_cancel_stock;
create or replace function app.op_demand_cancel(p_actor uuid, p jsonb)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare v text;
begin
  select ref into v from public.buy_needs where demand_id = app.j_uuid(p, 'demand_id') and state = 'cleared';
  if v is not null then perform app.fail('policy_hold', 'This belongs to purchase request line ' || v || '. End it there.'); end if;
  return app.op_demand_cancel_stock(p_actor, p);
end $$;

-- Accepted units go straight to the needs they were bought for.
create or replace function app.supply_reserve(p_actor uuid, p_batch uuid, p_location uuid, p_quantity numeric)
returns void language plpgsql security definer set search_path = '' as $$
declare b public.stock_batches; r record; d public.stock_demands; v_left numeric := p_quantity; v_take numeric;
begin
  select * into b from public.stock_batches where id = p_batch;
  perform 1 from public.stock_items where id = b.item_id for update;
  for r in select n.demand_id, x.q from (select a.need_id, a.quantity q from public.buy_allocations a join public.buy_order_lines l on l.id = a.line_id where l.supply_id = b.supply_id and a.need_id is not null union all select need_id, quantity from public.buy_inbound where supply_id = b.supply_id and released_at is null) x join public.buy_needs n on n.id = x.need_id where n.demand_id is not null and n.state = 'cleared' order by n.needed_on, n.ref loop
    exit when v_left <= 0;
    select * into d from public.stock_demands where id = r.demand_id for update; continue when d.state not in ('open', 'covered');
    v_take := least(v_left, r.q - coalesce((select sum(quantity) from public.stock_reservations where demand_id = d.id and supply_id = b.supply_id), 0), d.quantity - app.demand_covered(d.id), app.stock_batch_free(b.id, p_location));
    continue when v_take <= 0;
    insert into public.stock_reservations (demand_id, item_id, location_id, batch_id, quantity, open_quantity, confirmed_by, supply_id) values (d.id, b.item_id, p_location, b.id, v_take, v_take, p_actor, b.supply_id);
    v_left := v_left - v_take; perform app.demand_refresh(d.id);
    perform app.notify(d.requested_by, 'info', 'Bought goods are ready for you', (select name || ', ' || app.qty_text(v_take, unit) from public.stock_items where id = b.item_id), 'stock_demand', d.id, d.ref, 'reserved', 'stock-reserved:' || gen_random_uuid()::text);
    perform app.log_event(p_actor, 'S07', 'stock_demand', d.id, d.ref, d.project_id, null, null, null, null, jsonb_build_object('quantity', v_take, 'batch', b.ref));
  end loop;
end $$;

alter function app.op_stock_assess(uuid, jsonb) rename to op_stock_assess_stock;
create or replace function app.op_stock_assess(p_actor uuid, p jsonb)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare v jsonb; b public.stock_batches; l public.buy_order_lines; o public.buy_orders; v_bad numeric;
begin
  select * into b from public.stock_batches where id = app.j_uuid(p, 'batch_id'); select * into l from public.buy_order_lines where supply_id = b.supply_id; select * into o from public.buy_orders where id = l.order_id;
  if app.buy_was_buyer(p_actor, o.id) then perform app.fail('forbidden', 'You bought these goods. A different person inspects them.'); end if;
  v := app.op_stock_assess_stock(p_actor, p);
  if b.supply_id is not null and (v ->> 'accepted')::numeric > 0 then perform app.supply_reserve(p_actor, b.id, app.j_uuid(p, 'location_id'), (v ->> 'accepted')::numeric); end if;
  v_bad := (v ->> 'held')::numeric + (v ->> 'rejected')::numeric;
  if o.id is not null and v_bad > 0 and coalesce(p ->> 'bucket', 'inspection') = 'inspection' and not exists (select 1 from public.buy_cases where line_id = l.id and kind = 'rejected' and state <> 'closed') then
    perform app.buy_open_case(p_actor, o.id, l.id, 'rejected', app.qty_text(v_bad, l.unit) || ' of ' || l.description || ' not accepted', v_bad, null, o.buyer_id, null, null, null, app.j_uuid(p, 'document_id'));
  end if;
  return v;
end $$;

-- Services and subcontract work: verified completion, never stock.
create or replace function app.op_order_accept(p_actor uuid, p jsonb)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare l public.buy_order_lines; o public.buy_orders; v_doc uuid := app.j_uuid(p, 'document_id'); v numeric := app.j_num(p, 'quantity'); v_mine boolean;
begin
  perform app.require_fields(p, 'line_id', 'quantity', 'period', 'deliverable');
  select * into l from public.buy_order_lines where id = app.j_uuid(p, 'line_id'); o := app.order_get(p_actor, l.order_id);
  if l.kind <> 'service' then perform app.fail('invalid_input', 'Goods are received by the store or site.'); end if;
  select exists (select 1 from public.buy_allocations a join public.buy_needs n on n.id = a.need_id join public.buy_requests q on q.id = n.request_id where a.line_id = l.id and q.requester_id = p_actor) into v_mine;
  if app.buy_was_buyer(p_actor, o.id) then perform app.fail('forbidden', 'You bought this service. A different person accepts it.'); end if;
  if not (app.stock_role(p_actor, 'ENG', o.project_id) or (o.project_id is not null and app.person_manages_project(p_actor, o.project_id)) or (o.project_id is null and v_mine)) then perform app.fail('forbidden', 'An engineer or the project owner accepts the work.'); end if;
  if o.state not in ('placed', 'confirmed') then perform app.fail('invalid_transition', 'This order is not running.'); end if;
  if v <= 0 or v > l.quantity - app.line_accepted(l) then perform app.fail('invalid_input', 'Only ' || app.qty_text(l.quantity - app.line_accepted(l), l.unit) || ' are left to accept.'); end if;
  perform app.stock_evidence(p_actor, v_doc, 'Attach the completion record.');
  insert into public.buy_acceptances (line_id, quantity, period, deliverable, document_id, accepted_by) values (l.id, v, btrim(p ->> 'period'), btrim(p ->> 'deliverable'), v_doc, p_actor);
  perform app.stock_link(p_actor, v_doc, 'buy_order', o.id);
  perform app.log_event(p_actor, 'PR17', 'buy_order', o.id, o.po_no, o.project_id, null, null, null, p ->> 'deliverable', jsonb_build_object('quantity', v, 'line', l.description));
  return jsonb_build_object('order_id', o.id);
end $$;

-- ---------------------------------------------------------------------------------------------
-- Invoices
-- ---------------------------------------------------------------------------------------------
create or replace function app.supplier_group(p_id uuid)
returns uuid language sql stable security definer set search_path = '' as $$ select coalesce(related_to, id) from public.buy_suppliers where id = p_id $$;

create or replace function app.op_invoice_save(p_actor uuid, p jsonb)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare v public.buy_invoices; o public.buy_orders; c public.buy_charges; l public.buy_order_lines; x jsonb; v_doc uuid := app.j_uuid(p, 'document_id'); v_dup public.buy_invoices; v_sum numeric := 0; v_sup uuid; v_cur text; v_a numeric := app.j_num(p, 'amount'); v_who uuid;
begin
  perform app.require_fields(p, 'number', 'issued_on', 'amount');
  if app.j_uuid(p, 'order_id') is not null then
    o := app.order_get(p_actor, app.j_uuid(p, 'order_id')); perform app.buy_accountant(p_actor, o.project_id); v_sup := o.supplier_id; v_cur := o.currency;
    if o.state not in ('placed', 'confirmed', 'held') then perform app.fail('invalid_transition', 'This order is not running.'); end if;
  else
    perform app.require_fields(p, 'charge_id'); perform app.buy_accountant(p_actor, null);
    select * into c from public.buy_charges where id = app.j_uuid(p, 'charge_id') and state = 'approved' and supplier_id is not null;
    if not found then perform app.fail('invalid_input', 'Choose an approved charge with a named company.'); end if; v_sup := c.supplier_id; v_cur := c.currency;
  end if;
  perform app.stock_evidence(p_actor, v_doc, 'Attach the invoice.');
  -- the same bill under another number, name or file
  select y.* into v_dup from public.buy_invoices y where y.state <> 'cancelled' and ((app.supplier_group(y.supplier_id) = app.supplier_group(v_sup) and (app.normalize(y.number) = app.normalize(p ->> 'number') or (y.amount = v_a and y.order_id is not distinct from o.id and y.charge_id is not distinct from c.id)))
      or (app.normalize(y.number) = app.normalize(p ->> 'number') and y.amount = v_a and y.currency = v_cur)) order by y.created_at limit 1;
  insert into public.buy_invoices (ref, supplier_id, order_id, charge_id, number, issued_on, due_on, currency, amount, document_id, duplicate_of, state, note, created_by)
  values (app.next_ref('buy_invoice', 'LC-INV', 5), v_sup, o.id, c.id, btrim(p ->> 'number'), app.j_date(p, 'issued_on'), app.j_date(p, 'due_on'), v_cur, v_a, v_doc, v_dup.id, case when v_dup.id is null then 'registered' else 'held' end, app.j_text(p, 'note'), p_actor) returning * into v;
  if o.id is not null then
    for x in select * from app.rows_of(p, 'lines') loop
      continue when app.j_num(x, 'quantity') is null;
      select * into l from public.buy_order_lines where id = app.j_uuid(x, 'line') and order_id = o.id;
      if not found or app.j_num(x, 'amount') is null then perform app.fail('invalid_input', 'Choose the order lines on the invoice, with quantity and amount.'); end if;
      insert into public.buy_invoice_lines (invoice_id, line_id, quantity, amount) values (v.id, l.id, app.j_num(x, 'quantity'), app.j_num(x, 'amount')); v_sum := v_sum + app.j_num(x, 'amount');
    end loop;
    if v_sum <> v_a then perform app.fail('invalid_input', 'The lines add up to ' || to_char(v_sum, 'FM999,999,999,990.00') || ', the invoice says ' || to_char(v_a, 'FM999,999,999,990.00') || '.'); end if;
  end if;
  perform app.stock_link(p_actor, v_doc, 'buy_invoice', v.id);
  if v_dup.id is not null then for v_who in select app.people_with_role('REV', o.project_id) loop perform app.notify(v_who, 'action', 'An invoice may be a duplicate', v.number || ' looks like ' || v_dup.ref, case when o.id is null then 'buy_shipment' else 'buy_order' end, coalesce(o.id, c.shipment_id), coalesce(o.po_no, v.ref), 'duplicate:' || v.id::text, 'buy-duplicate:' || v.id::text || ':' || v_who::text); end loop; end if;
  if app.j_bool(p, 'bank_changed', false) then perform app.payee_freeze(p_actor, v_sup, 'Invoice ' || v.number || ' shows different bank details.'); end if;
  perform app.log_event(p_actor, 'INVOICE', case when o.id is null then 'buy_shipment' else 'buy_order' end, coalesce(o.id, c.shipment_id), coalesce(o.po_no, v.ref), o.project_id, null, v.state, null, null, jsonb_build_object('invoice', v.ref, 'number', v.number, 'duplicate_of', v_dup.ref));
  return jsonb_build_object('invoice_id', v.id, 'ref', v.ref, 'state', v.state, 'duplicate_of', v_dup.ref);
end $$;

create or replace function app.invoice_get(p_actor uuid, p_id uuid)
returns public.buy_invoices language plpgsql security definer set search_path = '' as $$
declare v public.buy_invoices;
begin
  select * into v from public.buy_invoices where id = p_id for update;
  if not found or not app.buy_money(p_actor, (select project_id from public.buy_orders where id = v.order_id)) then perform app.fail('not_found', 'This item is unavailable.'); end if;
  return v;
end $$;

create or replace function app.op_invoice_clear(p_actor uuid, p jsonb)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare v public.buy_invoices; v_project uuid; v_keep boolean := p ->> 'decision' = 'different';
begin
  perform app.require_fields(p, 'invoice_id', 'decision', 'note'); v := app.invoice_get(p_actor, app.j_uuid(p, 'invoice_id')); select project_id into v_project from public.buy_orders where id = v.order_id;
  if p_actor = v.created_by or not (app.stock_role(p_actor, 'REV', v_project) or app.is_authority_holder(p_actor, 'FIN', v_project)) then perform app.fail('forbidden', 'An independent reviewer decides whether this is a duplicate.'); end if;
  if v.state <> 'held' then perform app.fail('invalid_transition', 'This invoice is not on hold.'); end if;
  update public.buy_invoices set state = case when v_keep then 'registered' else 'cancelled' end, note = btrim(p ->> 'note') where id = v.id;
  perform app.close_inbox(case when v.order_id is null then 'buy_shipment' else 'buy_order' end, coalesce(v.order_id, (select shipment_id from public.buy_charges where id = v.charge_id)), 'duplicate:' || v.id::text);
  perform app.log_event(p_actor, 'INVOICE.CLEAR', case when v.order_id is null then 'buy_shipment' else 'buy_order' end, coalesce(v.order_id, (select shipment_id from public.buy_charges where id = v.charge_id)), v.ref, v_project, 'held', case when v_keep then 'registered' else 'cancelled' end, null, p ->> 'note');
  return jsonb_build_object('invoice_id', v.id);
end $$;

-- What can be matched now: accepted units not billed before, at the approved price.
create or replace function app.invoice_matchable(p_invoice uuid)
returns table (line_id uuid, quantity numeric, amount numeric) language sql stable security definer set search_path = '' as $$
  select l.id, q.q, least(round(m.amount * q.q / m.quantity, 2), case when q.q = l.quantity then l.total else round(q.q * l.unit_price, 2) end)
    from public.buy_invoice_lines m join public.buy_order_lines l on l.id = m.line_id,
      lateral (select greatest(least(m.quantity, app.line_accepted(l) - coalesce((select sum(z.matched_quantity) from public.buy_invoice_lines z join public.buy_invoices y on y.id = z.invoice_id where z.line_id = l.id and z.invoice_id <> m.invoice_id and y.state <> 'cancelled'), 0)
        - coalesce((select sum(s.quantity) from public.buy_settlements s where s.line_id = l.id and s.state = 'verified'), 0)), 0) q) q where m.invoice_id = p_invoice
$$;

create or replace function app.op_invoice_match(p_actor uuid, p jsonb)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare v public.buy_invoices; o public.buy_orders; v_sum numeric; v_req uuid; v_facts jsonb;
begin
  perform app.require_fields(p, 'invoice_id'); v := app.invoice_get(p_actor, app.j_uuid(p, 'invoice_id')); select * into o from public.buy_orders where id = v.order_id; perform app.buy_accountant(p_actor, o.project_id);
  if v.state = 'held' then perform app.fail('policy_hold', 'This invoice looks like a duplicate. An independent reviewer decides first.'); end if;
  if v.state not in ('registered', 'matched') or v.matched_amount >= v.amount then perform app.fail('invalid_transition', 'This invoice cannot be matched now.'); end if;
  if v.charge_id is not null then
    select least(v.amount, c.amount - coalesce((select sum(matched_amount) from public.buy_invoices where charge_id = c.id and id <> v.id and state <> 'cancelled'), 0)) into v_sum from public.buy_charges c where c.id = v.charge_id and c.stage = 'actual' and c.state = 'approved';
    if coalesce(v_sum, 0) <= 0 then perform app.fail('policy_hold', 'The real charge must be approved first.'); end if;
    v_facts := jsonb_build_object('Charge', (select description from public.buy_charges where id = v.charge_id));
  else
    select sum(m.amount), jsonb_build_object('Matched lines', string_agg(l.description || ': ' || app.num_text(m.quantity) || ' accepted of ' || app.num_text(b.quantity) || ' billed', '; ' order by l.line_no)) into v_sum, v_facts from app.invoice_matchable(v.id) m join public.buy_order_lines l on l.id = m.line_id join public.buy_invoice_lines b on b.invoice_id = v.id and b.line_id = l.id;
  end if;
  if v_sum <= v.matched_amount then perform app.fail('policy_hold', case when v.matched_amount > 0 then 'Nothing more was accepted since the last match.' else 'Nothing on this invoice is accepted yet. It stays open.' end); end if;
  v_req := app.open_approval(p_actor, 'F11', 'buy_invoice', v.id, v.ref, 1, o.project_id, 'Match invoice ' || v.number, v_facts || jsonb_build_object('Supplier', app.buy_supplier_name(v.supplier_id), 'Invoice', v.currency || ' ' || to_char(v.amount, 'FM999,999,999,990.00'), 'Matched', v.currency || ' ' || to_char(v_sum, 'FM999,999,999,990.00'), 'Still disputed', v.currency || ' ' || to_char(v.amount - v_sum, 'FM999,999,999,990.00')),
      '[{"requirement":"REV","label":"Independent reviewer"}]'::jsonb, null, case when o.id is null then '{}'::uuid[] else array_append(o.past_buyers, o.buyer_id) end);
  update public.buy_invoices set state = 'review' where id = v.id;
  return jsonb_build_object('invoice_id', v.id, 'matched', v_sum, 'request_id', v_req);
end $$;

create or replace function app.invoice_matched(p_invoice uuid, p_actor uuid)
returns void language plpgsql security definer set search_path = '' as $$
declare v public.buy_invoices; m record; v_sum numeric := 0;
begin
  select * into v from public.buy_invoices where id = p_invoice for update;
  if v.charge_id is not null then select least(v.amount, amount) into v_sum from public.buy_charges where id = v.charge_id;
  else
    perform 1 from public.buy_orders where id = v.order_id for update;
    for m in select * from app.invoice_matchable(v.id) loop update public.buy_invoice_lines set matched_quantity = m.quantity, matched_amount = m.amount where invoice_id = v.id and line_id = m.line_id; v_sum := v_sum + m.amount; end loop;
    perform app.order_recognise(v.order_id, v_sum - v.matched_amount, p_actor, 'buy_invoice', v.id, 'Invoice ' || v.number || ' matched');
  end if;
  update public.buy_invoices set state = 'matched', matched_amount = v_sum where id = v.id;
end $$;

create or replace function app.invoice_open(p_invoice uuid)
returns numeric language sql stable security definer set search_path = '' as $$
  select v.matched_amount - coalesce((select sum(amount) from public.buy_applications where invoice_id = v.id), 0) - coalesce((select sum(amount) from public.buy_payments where invoice_id = v.id and state in ('review', 'approved', 'held', 'unclear', 'reported')), 0) from public.buy_invoices v where v.id = p_invoice
$$;

create or replace function app.payment_unused(p_payment uuid)
returns numeric language sql stable security definer set search_path = '' as $$
  select case when y.state = 'paid' then y.amount - coalesce((select sum(amount) from public.buy_applications where payment_id = y.id), 0) else 0 end from public.buy_payments y where y.id = p_payment
$$;

-- An earlier deposit or a credit settles part of an invoice. No new transfer.
create or replace function app.op_invoice_apply(p_actor uuid, p jsonb)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare v public.buy_invoices; y public.buy_payments; c public.buy_credits; a numeric := app.j_num(p, 'amount'); v_left numeric;
begin
  perform app.require_fields(p, 'invoice_id', 'source', 'amount'); v := app.invoice_get(p_actor, app.j_uuid(p, 'invoice_id')); perform app.buy_accountant(p_actor, (select project_id from public.buy_orders where id = v.order_id));
  select * into y from public.buy_payments where id::text = p ->> 'source' and order_id = v.order_id and kind = 'supplier' for update;
  select * into c from public.buy_credits where id::text = p ->> 'source' and order_id = v.order_id and kind = 'credit' and state = 'verified' for update;
  if y.id is null and c.id is null then perform app.fail('invalid_input', 'Choose a confirmed payment or credit of the same order.'); end if;
  v_left := case when y.id is not null then app.payment_unused(y.id) else c.amount - coalesce((select sum(amount) from public.buy_applications where credit_id = c.id), 0) end;
  if a <= 0 or a > v_left then perform app.fail('policy_hold', 'Only ' || v.currency || ' ' || to_char(v_left, 'FM999,999,999,990.00') || ' of it is unused.'); end if;
  if a > app.invoice_open(v.id) then perform app.fail('policy_hold', 'Only ' || v.currency || ' ' || to_char(greatest(app.invoice_open(v.id), 0), 'FM999,999,999,990.00') || ' of the matched invoice is open.'); end if;
  insert into public.buy_applications (invoice_id, payment_id, credit_id, amount, created_by) values (v.id, y.id, c.id, a, p_actor);
  perform app.log_event(p_actor, 'INVOICE.APPLY', 'buy_order', v.order_id, v.ref, null, null, null, null, null, jsonb_build_object('source', coalesce(y.ref, c.ref)));
  return jsonb_build_object('invoice_id', v.id);
end $$;

-- ---------------------------------------------------------------------------------------------
-- PR11 Payment request (F08), PR12 Cash record (F09)
-- ---------------------------------------------------------------------------------------------
create or replace function app.payment_live(p_state text)
returns boolean language sql immutable set search_path = '' as $$ select p_state in ('review', 'approved', 'held', 'unclear', 'reported', 'paid') $$;

-- Why a payment may not go on. Null when nothing stands in the way. Asked again when Finance decides.
create or replace function app.payment_issue(p_payment uuid)
returns text language plpgsql stable security definer set search_path = '' as $$
declare y public.buy_payments; o public.buy_orders; t public.buy_terms; s public.buy_suppliers; c public.buy_charges; a public.buy_advances; e public.buy_settlements; m jsonb; v numeric; v_name text; v_free numeric;
begin
  select * into y from public.buy_payments where id = p_payment; select * into o from public.buy_orders where id = y.order_id;
  if y.supplier_id is not null then
    select * into s from public.buy_suppliers where id = y.supplier_id;
    if s.payee_hold is not null then return 'Payments to this supplier are stopped. ' || s.payee_hold || ' The details must be verified again first.'; end if;
    if y.payee_id is null or not exists (select 1 from public.buy_payees where id = y.payee_id and state = 'verified' and supplier_id = s.id) then return 'The payment details of ' || app.buy_supplier_name(s.id) || ' are not verified.'; end if;
  end if;
  if y.kind = 'supplier' then
    m := app.order_money(o.id); select * into t from public.buy_terms where id = y.term_id;
    if o.state <> 'confirmed' then return case when o.state in ('approved', 'placed') then 'The supplier has not confirmed the order yet.' when o.state = 'held' then 'The supplier confirmed something else. Settle that first.' else 'This order is finished or stopped.' end; end if;
    if exists (select 1 from public.buy_payments where order_id = o.id and kind = 'supplier' and id <> y.id and state = 'unclear') then return 'An earlier payment has an unclear result. Find out what the bank did before asking again.'; end if;
    if exists (select 1 from public.buy_payments where order_id = o.id and kind = 'supplier' and id <> y.id and state in ('review', 'approved', 'held', 'reported') and (amount = y.amount or term_id = y.term_id)) then return 'Another payment for the same step or amount is already waiting.'; end if;
    if exists (select 1 from public.buy_advances where order_id = o.id and (state = 'approved' or (state = 'review') or (state = 'open' and app.advance_balance(id) > 0))) then return 'The buyer holds an advance for this order. Settle it first, so the supplier is not paid twice.'; end if;
    select coalesce(sum(amount), 0) into v from public.buy_payments where term_id = t.id and id <> y.id and app.payment_live(state);
    if y.amount > t.amount - v then return 'Only ' || o.currency || ' ' || to_char(greatest(t.amount - v, 0), 'FM999,999,999,990.00') || ' of "' || t.name || '" is not paid or requested yet.'; end if;
    v_free := (m ->> 'left_to_pay')::numeric + case when y.state in ('approved', 'held', 'unclear', 'reported') then y.amount else 0 end - (select coalesce(sum(amount), 0) from public.buy_payments where order_id = o.id and kind = 'supplier' and id <> y.id and state = 'review');
    if y.amount > v_free then return 'Only ' || o.currency || ' ' || to_char(greatest(v_free, 0), 'FM999,999,999,990.00') || ' of the order is left to pay.'; end if;
    if t.condition is not null and y.document_id is null then return 'Attach the evidence for this step: ' || t.condition || '.'; end if;
    if t.kind = 'dispatch' then
      if o.factory_check then
        select l.description into v_name from public.buy_order_lines l where l.order_id = o.id and l.kind = 'goods' and app.line_passed(l.id) < l.quantity limit 1;
        if v_name is not null then return 'The factory inspection of the current order does not cover all of ' || v_name || '.'; end if;
      elsif y.document_id is null then return 'Attach the agreed evidence for payment before dispatch.'; end if;
    elsif t.kind = 'receipt' then
      if y.invoice_id is null or not exists (select 1 from public.buy_invoices where id = y.invoice_id and order_id = o.id and matched_amount > 0) then return 'Match the invoice with the accepted goods first.'; end if;
      if y.amount > app.invoice_open(y.invoice_id) + (case when y.state in ('review', 'approved', 'held', 'unclear', 'reported') then y.amount else 0 end) then return 'Only the matched and still open part of the invoice can be paid.'; end if;
      v := (m ->> 'accepted_value')::numeric - (m ->> 'credits')::numeric - (m ->> 'bought')::numeric + (m ->> 'refunds')::numeric - (select coalesce(sum(amount), 0) from public.buy_payments where order_id = o.id and kind = 'supplier' and id <> y.id and app.payment_live(state));
      if y.amount > v then return 'Accepted goods, less earlier payments, allow ' || o.currency || ' ' || to_char(greatest(v, 0), 'FM999,999,999,990.00') || '.'; end if;
    elsif t.kind = 'other' and y.document_id is null then return 'Attach the evidence for this step.'; end if;
  elsif y.kind = 'charge' then
    select * into c from public.buy_charges where id = y.charge_id;
    if c.state <> 'approved' or c.stage <> 'actual' then return 'Only an approved, real charge is paid.'; end if;
    select coalesce(sum(amount), 0) into v from public.buy_payments where charge_id = c.id and id <> y.id and app.payment_live(state);
    if y.amount > c.amount - v then return 'Only ' || c.currency || ' ' || to_char(greatest(c.amount - v, 0), 'FM999,999,999,990.00') || ' of this charge is not paid or requested yet.'; end if;
  elsif y.kind = 'advance' then
    select * into a from public.buy_advances where id = y.advance_id;
    if app.policy_bool('buying.block_overdue_advance', true) and exists (select 1 from public.buy_advances x where x.holder_id = a.holder_id and x.id <> a.id and x.state = 'open' and x.settle_by < app.business_date()) then return app.person_name(a.holder_id) || ' has an older advance that is overdue.'; end if;
    if a.order_id is not null then
      if o.state not in ('approved', 'placed', 'confirmed') or o.buyer_id <> a.holder_id then return 'The advance goes to the named buyer of a running order.'; end if;
      m := app.order_money(o.id);
      if exists (select 1 from public.buy_payments where order_id = o.id and kind = 'supplier' and state in ('review', 'approved', 'held', 'unclear', 'reported')) then return 'A payment to the supplier is already waiting for this order.'; end if;
      if exists (select 1 from public.buy_advances x where x.order_id = o.id and x.id <> a.id and (x.state in ('review', 'approved') or (x.state = 'open' and app.advance_balance(x.id) > 0))) then return 'Another advance for this order is not settled.'; end if;
      if (m ->> 'left_to_pay')::numeric <= 0 then return 'Nothing is left to pay on this order.'; end if;
    elsif y.state = 'review' and y.amount > (app.budget_figures(a.budget_id) ->> 'available')::numeric then return 'The budget line does not have this amount left.'; end if;
  else
    select * into e from public.buy_settlements where id = y.settlement_id;
    if e.state <> 'verified' then return 'The expense is not verified yet.'; end if;
    if exists (select 1 from public.buy_payments where settlement_id = e.id and id <> y.id and app.payment_live(state)) then return 'This expense is already being repaid.'; end if;
  end if;
  return null;
end $$;

create or replace function app.payment_ask(p_actor uuid, p_payment uuid)
returns uuid language plpgsql security definer set search_path = '' as $$
declare y public.buy_payments; v text; o public.buy_orders; m jsonb;
begin
  v := app.payment_issue(p_payment); if v is not null then perform app.fail('policy_hold', v); end if;
  select * into y from public.buy_payments where id = p_payment; select * into o from public.buy_orders where id = y.order_id; m := app.order_money(o.id);
  return app.open_approval(p_actor, 'F08', 'buy_payment', y.id, y.ref, 1, y.project_id, case y.kind when 'supplier' then 'Pay ' || app.buy_supplier_name(y.supplier_id) when 'charge' then 'Pay a shipment charge' when 'advance' then 'Advance for ' || app.person_name(y.person_id) else 'Repay ' || app.person_name(y.person_id) end,
    jsonb_strip_nulls(jsonb_build_object('Amount', y.currency || ' ' || to_char(y.amount, 'FM999,999,999,990.00'), 'For', y.reason, 'Order', o.po_no, 'Payment step', (select name from public.buy_terms where id = y.term_id), 'Paid to', coalesce((select beneficiary || ', ' || bank from public.buy_payees where id = y.payee_id), app.person_name(y.person_id)), 'Order total', case when o.id is not null then o.currency || ' ' || to_char(o.total, 'FM999,999,999,990.00') end,
      'Already paid', case when o.id is not null then o.currency || ' ' || to_char((m ->> 'paid')::numeric, 'FM999,999,999,990.00') end, 'Accepted value', case when o.id is not null then o.currency || ' ' || to_char((m ->> 'accepted_value')::numeric, 'FM999,999,999,990.00') end)), app.buy_gates(y.project_id, y.supplier_id, y.currency, y.amount, o.id), null, case when y.person_id is null then '{}'::uuid[] else array[y.person_id] end);
end $$;

create or replace function app.op_payment_submit(p_actor uuid, p jsonb)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare y public.buy_payments; o public.buy_orders; c public.buy_charges; e public.buy_settlements; v_id uuid := app.j_uuid(p, 'payment_id'); v_doc uuid := app.j_uuid(p, 'document_id'); v_req uuid; v_kind text; v_project uuid;
begin
  if v_id is not null then
    select * into y from public.buy_payments where id = v_id for update;
    if not found or not app.buy_money(p_actor, y.project_id) then perform app.fail('not_found', 'This item is unavailable.'); end if;
    perform app.buy_accountant(p_actor, y.project_id);
    if y.state not in ('returned', 'held') then perform app.fail('invalid_transition', 'Only a returned or stopped payment is asked for again.'); end if;
    perform app.stock_evidence(p_actor, v_doc);
    update public.buy_payments set state = 'review', hold_reason = null, created_by = p_actor, amount = case when kind = 'supplier' or kind = 'charge' then coalesce(app.j_num(p, 'amount'), amount) else amount end, reason = coalesce(app.j_text(p, 'reason'), reason), document_id = coalesce(v_doc, document_id), invoice_id = coalesce(app.j_uuid(p, 'invoice_id'), invoice_id), payee_id = case when supplier_id is not null then (select id from public.buy_payees where supplier_id = y.supplier_id and state = 'verified') end, order_version = (select version from public.buy_orders where id = y.order_id) where id = y.id returning * into y;
  else
    if app.j_uuid(p, 'settlement_id') is not null then
      v_kind := 'claim'; select * into e from public.buy_settlements where id = app.j_uuid(p, 'settlement_id') and kind = 'claim'; if not found then perform app.fail('not_found', 'This item is unavailable.'); end if;
      select * into o from public.buy_orders where id = e.order_id; v_project := o.project_id; p := p || jsonb_build_object('amount', e.amount, 'reason', coalesce(app.j_text(p, 'reason'), 'Repay ' || e.ref));
    elsif app.j_uuid(p, 'charge_id') is not null then
      v_kind := 'charge'; select * into c from public.buy_charges where id = app.j_uuid(p, 'charge_id'); if not found then perform app.fail('not_found', 'This item is unavailable.'); end if;
    else v_kind := 'supplier'; perform app.require_fields(p, 'order_id', 'term_id'); o := app.order_get(p_actor, app.j_uuid(p, 'order_id')); v_project := o.project_id; end if;
    perform app.buy_accountant(p_actor, v_project); perform app.require_fields(p, 'amount', 'reason'); perform app.stock_evidence(p_actor, v_doc);
    if v_kind = 'supplier' and not exists (select 1 from public.buy_terms where id = app.j_uuid(p, 'term_id') and order_id = o.id) then perform app.fail('invalid_input', 'Choose a payment step of this order.'); end if;
    insert into public.buy_payments (ref, kind, order_id, term_id, invoice_id, charge_id, settlement_id, supplier_id, payee_id, person_id, project_id, amount, currency, reason, order_version, document_id, created_by)
    values (app.next_ref('buy_payment', 'LC-PAY', 5), v_kind, o.id, app.j_uuid(p, 'term_id'), app.j_uuid(p, 'invoice_id'), c.id, e.id, case v_kind when 'supplier' then o.supplier_id when 'charge' then c.supplier_id end, (select id from public.buy_payees where supplier_id = case v_kind when 'supplier' then o.supplier_id when 'charge' then c.supplier_id end and state = 'verified'), e.person_id, v_project,
      app.j_num(p, 'amount'), coalesce(e.currency, c.currency, o.currency), btrim(p ->> 'reason'), o.version, v_doc, p_actor) returning * into y;
  end if;
  perform app.stock_link(p_actor, v_doc, 'buy_payment', y.id);
  v_req := app.payment_ask(p_actor, y.id);
  return jsonb_build_object('payment_id', y.id, 'ref', y.ref, 'request_id', v_req);
end $$;

create or replace function app.payment_recheck(p_order uuid, p_actor uuid, p_reason text)
returns void language plpgsql security definer set search_path = '' as $$
declare y record;
begin
  for y in update public.buy_payments set state = 'held', hold_reason = p_reason || ' Ask for approval again.' where order_id = p_order and state in ('review', 'approved') returning id, ref, project_id, created_by loop
    perform app.close_approvals('buy_payment', y.id, 'F08', 'invalidated', p_reason);
    perform app.notify(y.created_by, 'action', 'A payment needs a new approval', p_reason, 'buy_payment', y.id, y.ref, 'renew', 'buy-renew:' || gen_random_uuid()::text);
    perform app.log_event(p_actor, 'F08.HOLD', 'buy_payment', y.id, y.ref, y.project_id, null, 'held', null, p_reason);
  end loop;
end $$;

create or replace function app.op_payment_record(p_actor uuid, p jsonb)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare y public.buy_payments; o public.buy_orders; v_doc uuid := app.j_uuid(p, 'document_id'); v_req uuid; v_other text;
begin
  perform app.require_fields(p, 'payment_id', 'paid_on', 'bank_ref', 'amount');
  select * into y from public.buy_payments where id = app.j_uuid(p, 'payment_id') for update;
  if not found or not app.buy_money(p_actor, y.project_id) then perform app.fail('not_found', 'This item is unavailable.'); end if;
  perform app.buy_accountant(p_actor, y.project_id); select * into o from public.buy_orders where id = y.order_id;
  if y.state not in ('approved', 'unclear') then perform app.fail('invalid_transition', case y.state when 'held' then 'This payment is stopped: ' || y.hold_reason else 'Only an approved payment is recorded as made.' end); end if;
  if app.j_num(p, 'amount') <> y.amount then perform app.fail('policy_hold', 'The approved amount is ' || y.currency || ' ' || to_char(y.amount, 'FM999,999,999,990.00') || '. Report a difference as an unclear payment.'); end if;
  if app.j_date(p, 'paid_on') > app.business_date() then perform app.fail('invalid_input', 'The payment cannot be in the future.'); end if;
  perform app.stock_evidence(p_actor, v_doc, 'Attach the bank or cash record.');
  select ref into v_other from public.buy_payments where id <> y.id and app.normalize(bank_ref) = app.normalize(p ->> 'bank_ref') and state in ('reported', 'paid') limit 1;
  if v_other is not null then perform app.fail('duplicate', 'This bank reference already belongs to ' || v_other || '.'); end if;
  update public.buy_payments set state = 'reported', paid_on = app.j_date(p, 'paid_on'), bank_ref = btrim(p ->> 'bank_ref'), fee = app.j_num(p, 'fee'), proof_document_id = v_doc, reported_by = p_actor where id = y.id;
  perform app.stock_link(p_actor, v_doc, 'buy_payment', y.id); perform app.close_inbox('buy_payment', y.id);
  v_req := app.open_approval(p_actor, 'F09', 'buy_payment', y.id, y.ref, 1, y.project_id, 'Check payment ' || y.ref, jsonb_strip_nulls(jsonb_build_object('Amount', y.currency || ' ' || to_char(y.amount, 'FM999,999,999,990.00'), 'Paid on', to_char(app.j_date(p, 'paid_on'), 'DD Mon YYYY'), 'Bank reference', p ->> 'bank_ref', 'Bank fee', app.num_text(app.j_num(p, 'fee')), 'Paid to', coalesce((select beneficiary || ', ' || bank || ', ' || account from public.buy_payees where id = y.payee_id), app.person_name(y.person_id)), 'For', y.reason)),
      '[{"requirement":"REV","label":"Independent reviewer"}]'::jsonb, null, (select coalesce(array_agg(x), '{}') from unnest(array[y.person_id, o.buyer_id, y.created_by] || coalesce(o.past_buyers, '{}')) x where x is not null));
  return jsonb_build_object('payment_id', y.id, 'request_id', v_req);
end $$;

create or replace function app.op_payment_unclear(p_actor uuid, p jsonb)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare y public.buy_payments;
begin
  perform app.require_fields(p, 'payment_id', 'note'); select * into y from public.buy_payments where id = app.j_uuid(p, 'payment_id') for update;
  if not found or not app.buy_money(p_actor, y.project_id) then perform app.fail('not_found', 'This item is unavailable.'); end if; perform app.buy_accountant(p_actor, y.project_id);
  if y.state <> 'approved' then perform app.fail('invalid_transition', 'Only an approved payment can have an unclear result.'); end if;
  update public.buy_payments set state = 'unclear', hold_reason = btrim(p ->> 'note') where id = y.id;
  perform app.log_event(p_actor, 'F09.UNCLEAR', 'buy_payment', y.id, y.ref, y.project_id, 'approved', 'unclear', null, p ->> 'note');
  return jsonb_build_object('payment_id', y.id);
end $$;

create or replace function app.op_payment_cancel(p_actor uuid, p jsonb)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare y public.buy_payments; v_doc uuid := app.j_uuid(p, 'document_id'); a public.buy_advances;
begin
  perform app.require_fields(p, 'payment_id', 'reason'); select * into y from public.buy_payments where id = app.j_uuid(p, 'payment_id') for update;
  if not found or not app.buy_money(p_actor, y.project_id) then perform app.fail('not_found', 'This item is unavailable.'); end if;
  if not (app.stock_role(p_actor, 'ACC', y.project_id) or app.is_authority_holder(p_actor, 'FIN', y.project_id)) then perform app.fail('forbidden', 'An accountant or the financial approver withdraws a payment.'); end if;
  if y.state not in ('review', 'returned', 'approved', 'held', 'unclear') then perform app.fail('invalid_transition', 'This payment was already made.'); end if;
  if y.state = 'unclear' then perform app.stock_evidence(p_actor, v_doc, 'Attach the bank''s confirmation that nothing was paid.'); perform app.stock_link(p_actor, v_doc, 'buy_payment', y.id); end if;
  perform app.close_approvals('buy_payment', y.id, 'F08', 'cancelled', p ->> 'reason');
  update public.buy_payments set state = 'cancelled', hold_reason = btrim(p ->> 'reason') where id = y.id; perform app.close_inbox('buy_payment', y.id);
  if y.advance_id is not null then
    update public.buy_advances set state = 'refused' where id = y.advance_id returning * into a;
    insert into public.buy_postings (budget_id, kind, amount, source_type, source_id, reason, actor_id) select budget_id, 'commit', -sum(amount), 'buy_advance', a.id, 'Advance withdrawn', p_actor from public.buy_postings where source_type = 'buy_advance' and source_id = a.id and kind = 'commit' group by 1 having sum(amount) <> 0;
  end if;
  perform app.log_event(p_actor, 'F08.CANCEL', 'buy_payment', y.id, y.ref, y.project_id, y.state, 'cancelled', null, p ->> 'reason');
  return jsonb_build_object('payment_id', y.id);
end $$;

-- ---------------------------------------------------------------------------------------------
-- PR19 Employee advances and claims (F10)
-- ---------------------------------------------------------------------------------------------
create or replace function app.op_advance_request(p_actor uuid, p jsonb)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare a public.buy_advances; o public.buy_orders; b public.buy_budgets; y public.buy_payments; v_holder uuid; v_req uuid; v_amount numeric := app.j_num(p, 'amount');
begin
  perform app.require_fields(p, 'amount', 'purpose', 'settle_by');
  if app.j_uuid(p, 'order_id') is not null then o := app.order_get(p_actor, app.j_uuid(p, 'order_id')); v_holder := o.buyer_id;
    if v_amount > (app.order_money(o.id) ->> 'left_to_pay')::numeric then perform app.require_fields(p, 'over_reason'); end if;
  else
    perform app.require_fields(p, 'budget_id', 'holder_id'); select * into b from public.buy_budgets where id = app.j_uuid(p, 'budget_id') and state = 'active'; if not found then perform app.fail('invalid_input', 'Choose an open budget line.'); end if;
    v_holder := app.eng_person(app.j_uuid(p, 'holder_id'), 'employee');
    if not (app.stock_role(v_holder, 'PROC') or app.stock_role(v_holder, 'BUY') or app.stock_role(v_holder, 'ACC')) then perform app.fail('invalid_input', 'Only a buyer, processor or accountant receives an advance.'); end if;
  end if;
  perform app.buy_accountant(p_actor, coalesce(o.project_id, b.project_id));
  if app.j_date(p, 'settle_by') < app.business_date() then perform app.fail('invalid_input', 'The settlement date has passed.'); end if;
  insert into public.buy_advances (ref, holder_id, order_id, budget_id, purpose, currency, amount, settle_by) values (app.next_ref('buy_advance', 'LC-ADV', 5), v_holder, o.id, b.id, btrim(p ->> 'purpose') || coalesce('. ' || app.j_text(p, 'over_reason'), ''), coalesce(o.currency, b.currency), v_amount, app.j_date(p, 'settle_by')) returning * into a;
  insert into public.buy_payments (ref, kind, order_id, advance_id, person_id, project_id, amount, currency, reason, order_version, created_by) values (app.next_ref('buy_payment', 'LC-PAY', 5), 'advance', o.id, a.id, v_holder, coalesce(o.project_id, b.project_id), a.amount, a.currency, a.purpose, o.version, p_actor) returning * into y;
  v_req := app.payment_ask(p_actor, y.id);
  return jsonb_build_object('advance_id', a.id, 'payment_id', y.id, 'request_id', v_req);
end $$;

-- The same receipt cannot be used twice: not in another settlement, and not beside a supplier invoice.
create or replace function app.receipt_duplicate(p_supplier text, p_receipt text, p_amount numeric, p_on date, p_order uuid)
returns text language sql stable security definer set search_path = '' as $$
  select ref from (select s.ref from public.buy_settlements s where s.kind <> 'cash' and s.state <> 'refused' and app.normalize(s.supplier) = app.normalize(p_supplier) and (app.normalize(s.receipt_no) = app.normalize(p_receipt) or (s.amount = p_amount and s.spent_on = p_on and s.receipt_no is null))
    union all select v.ref from public.buy_invoices v join public.buy_suppliers x on x.id = v.supplier_id where v.state <> 'cancelled' and app.normalize(v.number) = app.normalize(p_receipt) and (app.normalize(p_supplier) in (app.normalize(x.legal_name), app.normalize(x.trading_name)) or v.order_id = p_order)) z limit 1
$$;

create or replace function app.spend_write(p_actor uuid, p jsonb, p_kind text, a public.buy_advances, o public.buy_orders)
returns public.buy_settlements language plpgsql security definer set search_path = '' as $$
declare s public.buy_settlements; v_doc uuid := app.j_uuid(p, 'document_id'); v_dup text; l public.buy_order_lines; v_cat text := coalesce(app.j_text(p, 'category'), 'goods'); v_who uuid;
begin
  perform app.require_fields(p, 'amount', 'spent_on');
  if app.j_num(p, 'amount') <= 0 then perform app.fail('invalid_input', 'The amount must be greater than zero.'); end if;
  if app.j_date(p, 'spent_on') > app.business_date() then perform app.fail('invalid_input', 'The date cannot be in the future.'); end if;
  perform app.stock_evidence(p_actor, v_doc, case when p_kind = 'cash' then 'Attach the cash receipt or deposit slip.' else 'Attach the receipt.' end);
  if p_kind <> 'cash' then
    perform app.require_fields(p, 'supplier', 'receipt_no', 'method');
    if o.id is not null and v_cat = 'goods' then
      perform app.require_fields(p, 'line_id', 'quantity'); select * into l from public.buy_order_lines where id = app.j_uuid(p, 'line_id') and order_id = o.id;
      if not found then perform app.fail('invalid_input', 'Choose the order line you paid for.'); end if;
    end if;
    v_dup := app.receipt_duplicate(p ->> 'supplier', p ->> 'receipt_no', app.j_num(p, 'amount'), app.j_date(p, 'spent_on'), o.id);
    if v_dup is not null then perform app.fail('duplicate', 'This receipt is already recorded as ' || v_dup || '.'); end if;
    if not app.j_bool(p, 'original', true) then perform app.require_fields(p, 'note'); end if;
  else perform app.require_fields(p, 'receipt_no'); end if;
  insert into public.buy_settlements (ref, kind, advance_id, order_id, person_id, amount, currency, category, supplier, receipt_no, spent_on, method, original, line_id, quantity, prior_note, document_id)
  values (app.next_ref('buy_settlement', 'LC-EXP', 5), p_kind, a.id, o.id, p_actor, app.j_num(p, 'amount'), coalesce(a.currency, o.currency), case when p_kind <> 'cash' then v_cat end, app.j_text(p, 'supplier'), app.j_text(p, 'receipt_no'), app.j_date(p, 'spent_on'), app.j_text(p, 'method'), app.j_bool(p, 'original', true), l.id, case when l.id is not null then app.j_num(p, 'quantity') end, coalesce(app.j_text(p, 'prior_note'), app.j_text(p, 'note')), v_doc) returning * into s;
  perform app.stock_link(p_actor, v_doc, 'buy_settlement', s.id);
  for v_who in select x from app.people_with_role(case when app.stock_role(p_actor, 'ACC') then 'REV' else 'ACC' end, o.project_id) x where x <> p_actor and not app.buy_was_buyer(x, o.id) loop
    perform app.notify(v_who, 'action', case p_kind when 'cash' then 'Confirm returned cash' else 'Check an expense' end, app.person_name(p_actor) || ', ' || s.ref, 'buy_settlement', s.id, s.ref, 'verify', 'buy-verify:' || s.id::text || ':' || v_who::text);
  end loop;
  return s;
end $$;

create or replace function app.advance_get(p_actor uuid, p_id uuid)
returns public.buy_advances language plpgsql security definer set search_path = '' as $$
declare a public.buy_advances;
begin
  select * into a from public.buy_advances where id = p_id for update;
  if not found or not (a.holder_id is not distinct from p_actor or app.buy_money(p_actor, (select project_id from public.buy_orders where id = a.order_id))) then perform app.fail('not_found', 'This item is unavailable.'); end if;
  if a.holder_id is distinct from p_actor then perform app.fail('forbidden', 'Only ' || app.person_name(a.holder_id) || ' reports on this advance.'); end if;
  if a.state <> 'open' then perform app.fail('invalid_transition', case when a.state = 'settled' then 'This advance is settled.' else 'The money was not confirmed as given yet.' end); end if;
  return a;
end $$;

create or replace function app.op_advance_spend(p_actor uuid, p jsonb)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare a public.buy_advances; s public.buy_settlements; v_left numeric;
begin
  perform app.require_fields(p, 'advance_id', 'amount'); a := app.advance_get(p_actor, app.j_uuid(p, 'advance_id'));
  v_left := app.advance_balance(a.id) - coalesce((select sum(amount) from public.buy_settlements where advance_id = a.id and state in ('reported', 'disputed')), 0);
  if app.j_num(p, 'amount') > v_left then perform app.fail('policy_hold', 'You have ' || a.currency || ' ' || to_char(v_left, 'FM999,999,999,990.00') || ' left. Claim anything above it separately. An advance never grows by itself.'); end if;
  s := app.spend_write(p_actor, p, 'expense', a, (select o from public.buy_orders o where o.id = a.order_id));
  perform app.log_event(p_actor, 'F10.SPEND', 'buy_advance', a.id, a.ref, null, null, 'reported', null, null, jsonb_build_object('receipt', s.ref));
  return jsonb_build_object('settlement_id', s.id, 'ref', s.ref);
end $$;

create or replace function app.op_advance_return(p_actor uuid, p jsonb)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare a public.buy_advances; s public.buy_settlements; o public.buy_orders; v_left numeric;
begin
  perform app.require_fields(p, 'advance_id', 'amount'); a := app.advance_get(p_actor, app.j_uuid(p, 'advance_id')); select * into o from public.buy_orders where id = a.order_id;
  v_left := app.advance_balance(a.id) - coalesce((select sum(amount) from public.buy_settlements where advance_id = a.id and state in ('reported', 'disputed')), 0);
  if app.j_num(p, 'amount') > v_left then perform app.fail('invalid_input', 'Only ' || a.currency || ' ' || to_char(v_left, 'FM999,999,999,990.00') || ' is left to return.'); end if;
  s := app.spend_write(p_actor, p, 'cash', a, o);
  perform app.log_event(p_actor, 'F10.RETURN', 'buy_advance', a.id, a.ref, null, null, 'reported', null, null, jsonb_build_object('receipt', s.ref));
  return jsonb_build_object('settlement_id', s.id, 'ref', s.ref);
end $$;

create or replace function app.op_advance_claim(p_actor uuid, p jsonb)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare o public.buy_orders; s public.buy_settlements;
begin
  perform app.require_fields(p, 'order_id', 'prior_note'); o := app.order_get(p_actor, app.j_uuid(p, 'order_id'));
  if not app.buy_was_buyer(p_actor, o.id) then perform app.fail('forbidden', 'Only the buyer of this order claims money back for it.'); end if;
  if o.state not in ('placed', 'confirmed') then perform app.fail('invalid_transition', 'This order is not running.'); end if;
  s := app.spend_write(p_actor, p, 'claim', null, o);
  perform app.log_event(p_actor, 'F10.CLAIM', 'buy_order', o.id, o.po_no, o.project_id, null, 'reported', null, p ->> 'prior_note', jsonb_build_object('receipt', s.ref));
  return jsonb_build_object('settlement_id', s.id, 'ref', s.ref);
end $$;

create or replace function app.op_advance_check(p_actor uuid, p jsonb)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare s public.buy_settlements; a public.buy_advances; o public.buy_orders; l public.buy_order_lines; v_out text := p ->> 'outcome'; v numeric; m jsonb; v_project uuid;
begin
  perform app.require_fields(p, 'settlement_id', 'outcome');
  select * into s from public.buy_settlements where id = app.j_uuid(p, 'settlement_id') for update; select * into a from public.buy_advances where id = s.advance_id for update; select * into o from public.buy_orders where id = coalesce(s.order_id, a.order_id) for update;
  v_project := coalesce(o.project_id, (select project_id from public.buy_budgets where id = a.budget_id));
  if s.id is null or not (s.person_id is not distinct from p_actor or app.buy_money(p_actor, v_project)) then perform app.fail('not_found', 'This item is unavailable.'); end if;
  if s.person_id = p_actor or app.buy_was_buyer(p_actor, o.id) then perform app.fail('forbidden', 'You cannot check your own purchase or settlement.'); end if;
  if not (app.stock_role(p_actor, 'REV', v_project) or (app.stock_role(p_actor, 'ACC', v_project) and not app.stock_role(s.person_id, 'ACC', v_project))) then perform app.fail('forbidden', case when app.stock_role(s.person_id, 'ACC', v_project) then 'An accountant prepared this. An independent reviewer checks it.' else 'An accountant or an independent reviewer checks this.' end); end if;
  if s.state not in ('reported', 'disputed') then perform app.fail('invalid_transition', 'This was already decided.'); end if;
  if v_out not in ('verified', 'disputed', 'refused') then perform app.fail('invalid_input', 'Choose the result.'); end if;
  if v_out <> 'verified' or not s.original then perform app.require_fields(p, 'note'); end if;
  if v_out = 'verified' and s.kind <> 'cash' and o.id is not null then
    if s.line_id is not null then
      select * into l from public.buy_order_lines where id = s.line_id;
      select coalesce(sum(quantity), 0) into v from public.buy_settlements where line_id = l.id and state = 'verified';
      select v + coalesce(sum(m2.matched_quantity), 0) into v from public.buy_invoice_lines m2 join public.buy_invoices y on y.id = m2.invoice_id where m2.line_id = l.id and y.state <> 'cancelled';
      if v + s.quantity > app.line_accepted(l) then perform app.fail('policy_hold', 'Only ' || app.qty_text(greatest(app.line_accepted(l) - v, 0), l.unit) || ' of ' || l.description || ' are accepted and not yet settled. The goods must be accepted first.'); end if;
      if s.amount > round(s.quantity * l.unit_price, 2) then perform app.fail('policy_hold', 'The approved price for ' || app.qty_text(s.quantity, l.unit) || ' is ' || o.currency || ' ' || to_char(round(s.quantity * l.unit_price, 2), 'FM999,999,999,990.00') || '. A higher price needs an approved change of the order.'); end if;
    end if;
    m := app.order_money(o.id);
    if s.category = 'goods' and s.amount > o.total - (m ->> 'credits')::numeric - (m ->> 'bought')::numeric - (m ->> 'paid')::numeric - (m ->> 'approved_unpaid')::numeric + (m ->> 'refunds')::numeric then perform app.fail('policy_hold', 'This would pay more than the approved order.'); end if;
  end if;
  update public.buy_settlements set state = v_out, decision_note = app.j_text(p, 'note'), decided_by = p_actor, decided_at = now() where id = s.id;
  perform app.close_inbox('buy_settlement', s.id);
  if v_out = 'verified' and s.kind <> 'cash' then
    if o.id is not null then
      if s.category <> 'goods' then insert into public.buy_postings (budget_id, kind, amount, order_id, source_type, source_id, reason, actor_id) select w.budget_id, 'commit', x.v, o.id, 'buy_payment', s.id, 'Extra expense ' || s.ref, p_actor from (select array_agg(budget_id) b, array_agg(weight) w from app.order_weights(o.id)) z, unnest(z.b, app.split_amount(round(s.amount * o.rate, 2), z.w)) x(id, v) join lateral (select x.id budget_id) w on true; end if;
      perform app.order_recognise(o.id, s.amount, p_actor, 'buy_settlement', s.id, 'Expense ' || s.ref || ' verified');
    else insert into public.buy_postings (budget_id, kind, amount, source_type, source_id, reason, actor_id) values (a.budget_id, 'recognise', s.amount, 'buy_advance', a.id, 'Expense ' || s.ref || ' verified', p_actor); end if;
  end if;
  if a.id is not null and app.advance_balance(a.id) = 0 and not exists (select 1 from public.buy_settlements where advance_id = a.id and state in ('reported', 'disputed')) then
    update public.buy_advances set state = 'settled' where id = a.id; perform app.cancel_timers('buy_advance', a.id); perform app.close_inbox('buy_payment', (select id from public.buy_payments where advance_id = a.id), 'settle');
    if a.budget_id is not null then insert into public.buy_postings (budget_id, kind, amount, source_type, source_id, reason, actor_id) select a.budget_id, 'commit', sum(amount) filter (where kind = 'recognise') - sum(amount) filter (where kind = 'commit'), 'buy_advance', a.id, 'Advance settled', p_actor from public.buy_postings where source_type = 'buy_advance' and source_id = a.id having coalesce(sum(amount) filter (where kind = 'recognise'), 0) <> coalesce(sum(amount) filter (where kind = 'commit'), 0) and count(*) filter (where kind = 'recognise') > 0;
      insert into public.buy_postings (budget_id, kind, amount, source_type, source_id, reason, actor_id) select a.budget_id, 'commit', -sum(amount), 'buy_advance', a.id, 'Advance returned unused', p_actor from public.buy_postings where source_type = 'buy_advance' and source_id = a.id having count(*) filter (where kind = 'recognise') = 0 and sum(amount) <> 0; end if;
  end if;
  perform app.notify(s.person_id, case when v_out = 'verified' then 'info' else 'action' end, case v_out when 'verified' then 'Your record was accepted' when 'disputed' then 'A question about your receipt' else 'Your receipt was refused' end, coalesce(app.j_text(p, 'note'), s.ref), 'buy_settlement', s.id, s.ref, 'decided', 'buy-decided:' || gen_random_uuid()::text);
  perform app.log_event(p_actor, 'F10', case when a.id is null then 'buy_order' else 'buy_advance' end, coalesce(a.id, o.id), coalesce(a.ref, o.po_no), v_project, s.state, v_out, null, app.j_text(p, 'note'), jsonb_build_object('receipt', s.ref, 'kind', s.kind));
  return jsonb_build_object('settlement_id', s.id, 'balance', app.advance_balance(a.id));
end $$;

-- ---------------------------------------------------------------------------------------------
-- PR18 Problems with a supplier, credits and refunds
-- ---------------------------------------------------------------------------------------------
create or replace function app.op_claim_open(p_actor uuid, p jsonb)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare o public.buy_orders; c public.buy_cases; v_doc uuid := app.j_uuid(p, 'document_id'); v_line uuid := app.j_uuid(p, 'line_id'); v_ship uuid := app.j_uuid(p, 'shipment_id');
begin
  perform app.require_fields(p, 'order_id', 'kind', 'title'); o := app.order_get(p_actor, app.j_uuid(p, 'order_id'));
  if not app.order_live(o.state) and o.state <> 'cancelled' then perform app.fail('invalid_transition', 'This order does not exist yet.'); end if;
  if v_line is not null and not exists (select 1 from public.buy_order_lines where id = v_line and order_id = o.id) then perform app.fail('invalid_input', 'Choose a line of this order.'); end if;
  if v_ship is not null and not exists (select 1 from public.buy_lots b join public.buy_order_lines l on l.id = b.line_id where b.shipment_id = v_ship and l.order_id = o.id) then perform app.fail('invalid_input', 'Choose a shipment of this order.'); end if;
  perform app.stock_evidence(p_actor, v_doc);
  c := app.buy_open_case(p_actor, o.id, v_line, p ->> 'kind', btrim(p ->> 'title'), app.j_num(p, 'quantity'), app.j_num(p, 'amount'), coalesce(app.j_uuid(p, 'owner_id'), o.coordinator_id, o.buyer_id), app.j_date(p, 'due_on'), v_ship, app.j_text(p, 'next_contact'), v_doc);
  perform app.stock_link(p_actor, v_doc, 'buy_case', c.id);
  return jsonb_build_object('case_id', c.id, 'ref', c.ref);
end $$;

create or replace function app.case_get(p_actor uuid, p_id uuid)
returns public.buy_cases language plpgsql security definer set search_path = '' as $$
declare c public.buy_cases; o public.buy_orders;
begin
  select * into c from public.buy_cases where id = p_id for update; if not found then perform app.fail('not_found', 'This item is unavailable.'); end if;
  o := app.order_get(p_actor, c.order_id);
  if not (coalesce(p_actor in (c.owner_id, o.buyer_id), false) or app.stock_role(p_actor, 'ACC', o.project_id)) then perform app.fail('forbidden', app.person_name(c.owner_id) || ' settles this with the supplier.'); end if;
  if c.state = 'closed' then perform app.fail('invalid_transition', 'This case is closed.'); end if;
  return c;
end $$;

create or replace function app.op_claim_propose(p_actor uuid, p jsonb)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare c public.buy_cases; o public.buy_orders; v_doc uuid := app.j_uuid(p, 'document_id'); v_r text := p ->> 'remedy'; v_gates jsonb; v_req uuid;
begin
  perform app.require_fields(p, 'case_id', 'remedy', 'note'); c := app.case_get(p_actor, app.j_uuid(p, 'case_id')); select * into o from public.buy_orders where id = c.order_id;
  if c.state = 'review' then perform app.fail('invalid_transition', 'A proposal is already being decided.'); end if;
  if v_r not in ('replacement', 'return', 'concession', 'credit', 'refund', 'cancellation', 'none') then perform app.fail('invalid_input', 'Choose how this is settled.'); end if;
  if v_r = 'cancellation' then perform app.fail('invalid_transition', 'Use "Stop the order" for the units that will not come.'); end if;
  if v_r in ('credit', 'refund') then perform app.require_fields(p, 'amount'); end if;
  perform app.stock_evidence(p_actor, v_doc, 'Attach the supplier''s answer.'); perform app.stock_link(p_actor, v_doc, 'buy_case', c.id);
  v_gates := case when v_r = 'concession' then '[{"requirement":"TEC","label":"Technical approver"},{"requirement":"FIN","label":"Financial approver"}]' when v_r in ('credit', 'refund', 'none') or app.j_bool(p, 'extra_cost', false) then '[{"requirement":"FIN","label":"Financial approver"}]' end::jsonb;
  update public.buy_cases set remedy = v_r, remedy_note = btrim(p ->> 'note'), amount = coalesce(app.j_num(p, 'amount'), amount), document_id = v_doc, next_contact = coalesce(app.j_text(p, 'next_contact'), next_contact), due_on = coalesce(app.j_date(p, 'due_on'), due_on), state = case when v_gates is null then 'agreed' else 'review' end where id = c.id returning * into c;
  if v_gates is not null then v_req := app.open_approval(p_actor, 'PR18', 'buy_case', c.id, c.ref, 1, o.project_id, 'Settle: ' || c.title, jsonb_strip_nulls(jsonb_build_object('Order', o.po_no, 'Problem', c.title, 'Settlement', initcap(v_r), 'Explanation', c.remedy_note, 'Units', app.num_text(c.quantity), 'Amount', case when c.amount is not null then o.currency || ' ' || to_char(c.amount, 'FM999,999,999,990.00') end)), v_gates); end if;
  perform app.cancel_timers('buy_case', c.id); perform app.set_timer('buy_case', c.id, 'due', 'overdue', app.buy_evening(c.due_on));
  perform app.log_event(p_actor, 'PR18', 'buy_case', c.id, c.ref, o.project_id, 'open', c.state, null, c.remedy_note, jsonb_build_object('remedy', v_r));
  return jsonb_build_object('case_id', c.id, 'request_id', v_req);
end $$;

create or replace function app.op_claim_close(p_actor uuid, p jsonb)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare c public.buy_cases; o public.buy_orders; l public.buy_order_lines; t jsonb; v_owed numeric;
begin
  perform app.require_fields(p, 'case_id', 'note'); c := app.case_get(p_actor, app.j_uuid(p, 'case_id')); select * into o from public.buy_orders where id = c.order_id; select * into l from public.buy_order_lines where id = c.line_id;
  if c.state = 'review' then perform app.fail('invalid_transition', 'A proposal is being decided.'); end if;
  if c.kind = 'recovery' then
    v_owed := (app.order_money(o.id) ->> 'supplier_owes')::numeric;
    if v_owed > 0 then perform app.fail('policy_hold', 'The supplier still owes ' || o.currency || ' ' || to_char(v_owed, 'FM999,999,999,990.00') || '. Record the refund first.'); end if;
  elsif c.remedy is null and c.kind not in ('delay', 'other') then perform app.fail('policy_hold', 'Record how this is settled first.'); end if;
  if l.supply_id is not null and c.kind in ('rejected', 'damage', 'shortage', 'excess') then
    select app.supply_totals(s) into t from public.stock_supplies s where s.id = l.supply_id;
    if (t ->> 'held')::numeric + (t ->> 'rejected')::numeric > 0 then perform app.fail('policy_hold', app.num_text((t ->> 'held')::numeric + (t ->> 'rejected')::numeric) || ' units are still on hold or rejected in the store.'); end if;
    if c.remedy = 'replacement' and (t ->> 'still_needed')::numeric > 0 then perform app.fail('policy_hold', app.num_text((t ->> 'still_needed')::numeric) || ' units are still to be accepted.'); end if;
  end if;
  if c.remedy in ('credit', 'refund') and not exists (select 1 from public.buy_credits where case_id = c.id and kind = c.remedy and state = 'verified') then perform app.fail('policy_hold', 'Record the ' || c.remedy || ' and have it checked first.'); end if;
  update public.buy_cases set state = 'closed', resolution = btrim(p ->> 'note'), closed_by = p_actor, closed_at = now() where id = c.id;
  perform app.close_inbox('buy_case', c.id); perform app.cancel_timers('buy_case', c.id);
  perform app.log_event(p_actor, 'PR18.CLOSE', 'buy_case', c.id, c.ref, o.project_id, c.state, 'closed', null, p ->> 'note');
  return jsonb_build_object('case_id', c.id);
end $$;

create or replace function app.op_credit_save(p_actor uuid, p jsonb)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare o public.buy_orders; c public.buy_credits; m jsonb; v_doc uuid := app.j_uuid(p, 'document_id'); v numeric := app.j_num(p, 'amount'); v_req uuid;
begin
  perform app.require_fields(p, 'order_id', 'kind', 'amount', 'reference', 'dated_on'); o := app.order_get(p_actor, app.j_uuid(p, 'order_id')); perform app.buy_accountant(p_actor, o.project_id); m := app.order_money(o.id);
  if v <= 0 then perform app.fail('invalid_input', 'The amount must be greater than zero.'); end if;
  if app.j_uuid(p, 'case_id') is not null and not exists (select 1 from public.buy_cases where id = app.j_uuid(p, 'case_id') and order_id = o.id) then perform app.fail('invalid_input', 'Choose a case of this order.'); end if;
  if exists (select 1 from public.buy_credits where order_id = o.id and kind = p ->> 'kind' and state <> 'refused' and app.normalize(reference) = app.normalize(p ->> 'reference')) then perform app.fail('duplicate', 'This reference is already recorded.'); end if;
  -- cash back is never counted twice: it returns money for a credit or a stopped order that already lowered the debt
  if p ->> 'kind' = 'refund' and v > (m ->> 'supplier_owes')::numeric - coalesce((select sum(amount) from public.buy_credits where order_id = o.id and kind = 'refund' and state = 'review'), 0) then perform app.fail('policy_hold', 'The supplier owes ' || o.currency || ' ' || to_char((m ->> 'supplier_owes')::numeric, 'FM999,999,999,990.00') || '. Record a credit or stop the order first if more is coming back.'); end if;
  if p ->> 'kind' = 'credit' and v > o.total - (m ->> 'credits')::numeric then perform app.fail('invalid_input', 'The credit is larger than the order.'); end if;
  perform app.stock_evidence(p_actor, v_doc, 'Attach the credit note or bank record.');
  insert into public.buy_credits (ref, order_id, case_id, kind, amount, currency, reference, dated_on, document_id, created_by) values (app.next_ref('buy_credit', 'LC-CRD', 5), o.id, app.j_uuid(p, 'case_id'), p ->> 'kind', v, o.currency, btrim(p ->> 'reference'), app.j_date(p, 'dated_on'), v_doc, p_actor) returning * into c;
  perform app.stock_link(p_actor, v_doc, 'buy_credit', c.id);
  v_req := app.open_approval(p_actor, 'F09', 'buy_credit', c.id, c.ref, 1, o.project_id, case c.kind when 'credit' then 'Check a supplier credit' else 'Check a supplier refund' end, jsonb_build_object('Order', o.po_no, 'Supplier', app.buy_supplier_name(o.supplier_id), 'Amount', c.currency || ' ' || to_char(c.amount, 'FM999,999,999,990.00'), 'Reference', c.reference, 'Date', to_char(c.dated_on, 'DD Mon YYYY')), '[{"requirement":"REV","label":"Independent reviewer"}]'::jsonb, null, array_append(o.past_buyers, o.buyer_id));
  return jsonb_build_object('credit_id', c.id, 'request_id', v_req);
end $$;

-- ---------------------------------------------------------------------------------------------
-- PR20 Final check of an order (F11)
-- ---------------------------------------------------------------------------------------------
create or replace function app.order_blockers(p_order uuid)
returns jsonb language plpgsql stable security definer set search_path = '' as $$
declare o public.buy_orders; l public.buy_order_lines; m jsonb; t jsonb; v text[] := '{}'; r record;
begin
  select * into o from public.buy_orders where id = p_order; m := app.order_money(o.id);
  if o.state in ('approved', 'placed') then v := array_append(v, 'The supplier has not confirmed the order'); elsif o.state = 'held' then v := array_append(v, 'The supplier confirmed something else'); end if;
  for l in select * from public.buy_order_lines where order_id = o.id and kind <> 'charge' order by line_no loop
    if app.line_accepted(l) < l.quantity then v := array_append(v, app.qty_text(l.quantity - app.line_accepted(l), l.unit) || ' of ' || l.description || ' are not accepted'); end if;
    if l.supply_id is not null then select app.supply_totals(s) into t from public.stock_supplies s where s.id = l.supply_id; if (t ->> 'waiting')::numeric + (t ->> 'held')::numeric + (t ->> 'rejected')::numeric > 0 then v := array_append(v, 'Units of ' || l.description || ' wait for inspection, are held or are rejected'); end if; end if;
  end loop;
  if (m ->> 'matched')::numeric + (m ->> 'bought')::numeric < o.total then v := array_append(v, 'Invoices and checked receipts do not cover the order yet'); end if;
  if exists (select 1 from public.buy_invoices where order_id = o.id and (state in ('registered', 'held', 'review') or (state = 'matched' and matched_amount < amount))) then v := array_append(v, 'An invoice is not fully matched'); end if;
  if exists (select 1 from public.buy_payments where order_id = o.id and state in ('review', 'returned', 'approved', 'held', 'unclear', 'reported')) then v := array_append(v, 'A payment is not finished'); end if;
  if (m ->> 'left_to_pay')::numeric > 0 then v := array_append(v, 'A part of the order is not paid'); end if;
  if (m ->> 'supplier_owes')::numeric > 0 then v := array_append(v, 'The supplier owes money'); end if;
  if exists (select 1 from public.buy_settlements where order_id = o.id and state in ('reported', 'disputed')) or exists (select 1 from public.buy_advances where order_id = o.id and state in ('review', 'approved', 'open')) then v := array_append(v, 'The buyer''s advance is not settled'); end if;
  if exists (select 1 from public.buy_credits where order_id = o.id and state = 'review') then v := array_append(v, 'A credit or refund is not checked'); end if;
  for r in select title from public.buy_cases where order_id = o.id and state <> 'closed' loop v := array_append(v, 'Open problem: ' || r.title); end loop;
  if exists (select 1 from public.buy_charges c where c.shipment_id in (select b.shipment_id from public.buy_lots b join public.buy_order_lines x on x.id = b.line_id where x.order_id = o.id) and (c.state = 'review' or (c.state = 'approved' and c.stage <> 'actual'))) then v := array_append(v, 'A shipment charge is still an estimate or waits for a decision'); end if;
  if exists (select 1 from public.buy_changes where order_id = o.id and state = 'review') then v := array_append(v, 'A change of the order is being decided'); end if;
  return to_jsonb(v);
end $$;

create or replace function app.op_order_close(p_actor uuid, p jsonb)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare o public.buy_orders; v jsonb; v_req uuid; m jsonb;
begin
  perform app.require_fields(p, 'order_id', 'note'); o := app.order_get(p_actor, app.j_uuid(p, 'order_id')); perform app.buy_accountant(p_actor, o.project_id);
  if o.state <> 'confirmed' then perform app.fail('invalid_transition', 'Only a confirmed order is closed.'); end if;
  v := app.order_blockers(o.id); if jsonb_array_length(v) > 0 then perform app.fail('policy_hold', (select string_agg(x, '. ') from jsonb_array_elements_text(v) x) || '.'); end if;
  update public.buy_orders set warranty_owner = app.j_uuid(p, 'warranty_owner'), service_on = app.j_date(p, 'service_on'), close_note = btrim(p ->> 'note') where id = o.id; m := app.order_money(o.id);
  v_req := app.open_approval(p_actor, 'F11', 'buy_order', o.id, o.po_no, o.version, o.project_id, 'Close order ' || o.po_no, jsonb_build_object('Supplier', app.buy_supplier_name(o.supplier_id), 'Accepted', (select string_agg(app.qty_text(app.line_accepted(l), l.unit) || ' of ' || l.description, '; ' order by l.line_no) from public.buy_order_lines l where l.order_id = o.id and l.kind <> 'charge'),
      'Order total', o.currency || ' ' || to_char(o.total, 'FM999,999,999,990.00'), 'Paid to the supplier', o.currency || ' ' || to_char((m ->> 'paid')::numeric, 'FM999,999,999,990.00'), 'Bought by the buyer', o.currency || ' ' || to_char((m ->> 'bought')::numeric, 'FM999,999,999,990.00'), 'Note', p ->> 'note'), '[{"requirement":"REV","label":"Independent reviewer"}]'::jsonb, null, array_append(o.past_buyers, o.buyer_id));
  return jsonb_build_object('order_id', o.id, 'request_id', v_req);
end $$;

create or replace function app.order_finish(p_order uuid, p_actor uuid)
returns void language plpgsql security definer set search_path = '' as $$
declare o public.buy_orders; v jsonb;
begin
  select * into o from public.buy_orders where id = p_order for update;
  v := app.order_blockers(o.id); if jsonb_array_length(v) > 0 then perform app.fail('policy_hold', 'This changed since it was asked. ' || (select string_agg(x, '. ') from jsonb_array_elements_text(v) x) || '.'); end if;
  -- a commitment that was not used goes back to the budget line
  insert into public.buy_postings (budget_id, kind, amount, order_id, source_type, source_id, reason, actor_id) select budget_id, 'commit', coalesce(sum(amount) filter (where kind = 'recognise'), 0) - coalesce(sum(amount) filter (where kind = 'commit'), 0), o.id, 'buy_order', o.id, 'Order closed', p_actor from public.buy_postings where order_id = o.id group by budget_id having coalesce(sum(amount) filter (where kind = 'recognise'), 0) <> coalesce(sum(amount) filter (where kind = 'commit'), 0);
  update public.stock_supplies set state = 'closed', close_reason = 'Order ' || o.po_no || ' was closed after the final check.' where id in (select supply_id from public.buy_order_lines where order_id = o.id) and state = 'open';
  update public.buy_orders set state = 'closed', closed_at = now() where id = o.id; perform app.close_inbox('buy_order', o.id); perform app.cancel_timers('buy_order', o.id);
  if o.warranty_owner is not null then perform app.notify(o.warranty_owner, 'info', 'You look after a supplier warranty', o.po_no || coalesce(', next service ' || to_char(o.service_on, 'DD Mon YYYY'), ''), 'buy_order', o.id, o.po_no, 'warranty', 'buy-warranty:' || o.id::text); end if;
  if o.service_on is not null then perform app.set_timer('buy_order', o.id, 'service', 'remind', greatest(((o.service_on - app.policy_int('stock.service_notice_days', 14))::timestamp + interval '8 hours') at time zone 'Africa/Addis_Ababa', now())); end if;
  perform app.log_event(p_actor, 'F11', 'buy_order', o.id, o.po_no, o.project_id, 'confirmed', 'closed', o.version, o.close_note);
end $$;
