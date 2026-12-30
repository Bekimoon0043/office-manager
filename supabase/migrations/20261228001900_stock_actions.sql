-- Volume 08, part 2: the stock actions S01 to S13 and what follows from them.

-- ---------------------------------------------------------------------------------------------
-- S01 Items and places
-- ---------------------------------------------------------------------------------------------
create or replace function app.stock_duplicates(i public.stock_items)
returns jsonb language sql stable security definer set search_path = '' as $$
  select coalesce(jsonb_agg(jsonb_build_object('id', x.id, 'ref', x.ref, 'name', x.name, 'model', x.model, 'state', x.state) order by x.ref), '[]'::jsonb) from public.stock_items x
   where x.id <> i.id and x.state <> 'retired' and (app.normalize(x.name) = app.normalize(i.name) or (i.model is not null and app.normalize(x.model) = app.normalize(i.model))
      or app.normalize(i.name) in (select app.normalize(a) from unnest(x.aliases) a) or app.normalize(x.name) in (select app.normalize(a) from unnest(i.aliases) a))
$$;

create or replace function app.stock_list(p jsonb, p_key text)
returns text[] language sql immutable set search_path = '' as $$
  select coalesce(array_agg(distinct btrim(x)) filter (where btrim(x) <> ''), '{}') from (
    select jsonb_array_elements_text(case jsonb_typeof(p -> p_key) when 'array' then p -> p_key else '[]'::jsonb end) x
    union all select regexp_split_to_table(case when jsonb_typeof(p -> p_key) = 'string' then p ->> p_key else '' end, E'\n')) z
$$;

create or replace function app.op_item_save(p_actor uuid, p jsonb)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare i public.stock_items; v_id uuid := app.j_uuid(p, 'item_id'); v_doc uuid := app.j_uuid(p, 'document_id');
begin
  if not (app.stock_role(p_actor, 'STORE') or app.stock_role(p_actor, 'ENG')) then perform app.fail('forbidden', 'A custodian or an engineer registers items.'); end if;
  perform app.require_fields(p, 'name', 'category', 'tracking', 'unit');
  if v_id is not null then
    select * into i from public.stock_items where id = v_id for update;
    if not found then perform app.fail('not_found', 'This item is unavailable.'); end if;
    if i.state <> 'provisional' then perform app.fail('invalid_transition', 'An approved item keeps its definition. Register a new item for a different specification.'); end if;
    if i.unit <> btrim(p ->> 'unit') and exists (select 1 from public.stock_batches where item_id = i.id) then perform app.fail('policy_hold', 'Stock is already recorded in ' || i.unit || '. The unit cannot change.'); end if;
    if i.tracking <> p ->> 'tracking' and exists (select 1 from public.stock_batches where item_id = i.id) then perform app.fail('policy_hold', 'Stock is already recorded. The way it is tracked cannot change.'); end if;
  end if;
  if app.j_text(p, 'order_unit') is not null and coalesce(app.j_num(p, 'order_ratio'), 0) <= 0 then perform app.fail('missing_fields', 'State how many ' || btrim(p ->> 'unit') || ' are in one ' || btrim(p ->> 'order_unit') || '.'); end if;
  if p ->> 'category' not in ('equipment', 'component', 'bulk', 'reel', 'consumable', 'tool', 'installed') or p ->> 'tracking' not in ('quantity', 'lot', 'reel', 'serial') then perform app.fail('invalid_input', 'Choose a category and how the item is tracked.'); end if;
  perform app.stock_evidence(p_actor, v_doc);
  if i.id is null then
    insert into public.stock_items (ref, name, category, tracking, unit, created_by) values (app.next_ref('stock_item', 'LC-ITM', 6), btrim(p ->> 'name'), p ->> 'category', p ->> 'tracking', btrim(p ->> 'unit'), p_actor) returning * into i;
  end if;
  update public.stock_items set name = btrim(p ->> 'name'), category = p ->> 'category', tracking = p ->> 'tracking', unit = btrim(p ->> 'unit'), whole_units = (p ->> 'tracking') = 'serial' or app.j_bool(p, 'whole_units', (p ->> 'tracking') <> 'reel'),
    order_unit = app.j_text(p, 'order_unit'), order_ratio = case when app.j_text(p, 'order_unit') is not null then app.j_num(p, 'order_ratio') end, pack_size = app.j_num(p, 'pack_size'), manufacturer = app.j_text(p, 'manufacturer'), model = app.j_text(p, 'model'),
    grade = app.j_text(p, 'grade'), specification = app.j_text(p, 'specification'), aliases = app.stock_list(p, 'aliases'), technical = app.j_bool(p, 'technical', true), needs_expiry = app.j_bool(p, 'needs_expiry', false),
    needs_calibration = app.j_bool(p, 'needs_calibration', false), needs_certificate = app.j_bool(p, 'needs_certificate', false), parts = app.stock_list(p, 'parts'), alternative_of_id = app.j_uuid(p, 'alternative_of_id'), document_id = v_doc
   where id = i.id returning * into i;
  perform app.stock_link(p_actor, v_doc, 'stock_item', i.id);
  perform app.log_event(p_actor, 'S01.SAVE', 'stock_item', i.id, i.ref, null, null, i.state);
  return jsonb_build_object('item_id', i.id, 'ref', i.ref, 'similar', app.stock_duplicates(i));
end $$;

create or replace function app.op_item_submit(p_actor uuid, p jsonb)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare i public.stock_items; v_req uuid;
begin
  perform app.require_fields(p, 'item_id');
  select * into i from public.stock_items where id = app.j_uuid(p, 'item_id') for update;
  if not found then perform app.fail('not_found', 'This item is unavailable.'); end if;
  if not (app.stock_role(p_actor, 'STORE') or app.stock_role(p_actor, 'ENG')) then perform app.fail('forbidden', 'A custodian or an engineer submits items.'); end if;
  if i.state <> 'provisional' then perform app.fail('invalid_transition', 'This item was already submitted.'); end if;
  if i.specification is null then perform app.fail('missing_fields', 'State the specification that distinguishes this item.'); end if;
  if i.technical and i.category in ('equipment', 'component', 'tool', 'installed') and i.model is null then perform app.fail('missing_fields', 'State the manufacturer model.'); end if;
  if jsonb_array_length(app.stock_duplicates(i)) > 0 and app.j_text(p, 'difference') is null then
    perform app.fail('duplicate', 'A similar item exists: ' || (select string_agg(x ->> 'ref' || ' ' || (x ->> 'name'), ', ') from jsonb_array_elements(app.stock_duplicates(i)) x) || '. State the difference, or use that item.');
  end if;
  update public.stock_items set state = 'review', decision_note = app.j_text(p, 'difference') where id = i.id;
  v_req := app.open_approval(p_actor, 'S01', 'stock_item', i.id, i.ref, 1, null, 'New item: ' || i.name, jsonb_build_object('difference', p ->> 'difference'),
    jsonb_build_array(jsonb_build_object('requirement', 'REV', 'label', 'Specification, unit and duplicates')), null, array[i.created_by]);
  return jsonb_build_object('item_id', i.id, 'request_id', v_req);
end $$;

-- Reorder levels are a reviewed policy, apart from the definition. Blank levels switch suggestions off.
create or replace function app.op_item_levels(p_actor uuid, p jsonb)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare i public.stock_items;
begin
  perform app.require_fields(p, 'item_id');
  if not (app.person_has_role(p_actor, 'MGT') or app.stock_role(p_actor, 'REV')) then perform app.fail('forbidden', 'Management or a reviewer sets the reorder levels.'); end if;
  if app.j_num(p, 'target') < app.j_num(p, 'reorder_at') then perform app.fail('invalid_input', 'The target must be at least the reorder level.'); end if;
  update public.stock_items set reorder_at = app.j_num(p, 'reorder_at'), target = app.j_num(p, 'target'), pack_size = coalesce(app.j_num(p, 'pack_size'), pack_size), lead_days = app.j_num(p, 'lead_days')::int where id = app.j_uuid(p, 'item_id') and state = 'active' returning * into i;
  if i.id is null then perform app.fail('invalid_transition', 'Only an approved item has reorder levels.'); end if;
  perform app.log_event(p_actor, 'S01.LEVELS', 'stock_item', i.id, i.ref, null, null, null, null, null, jsonb_build_object('reorder_at', i.reorder_at, 'target', i.target));
  return jsonb_build_object('item_id', i.id);
end $$;

create or replace function app.op_item_retire(p_actor uuid, p jsonb)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare i public.stock_items;
begin
  perform app.require_fields(p, 'item_id', 'reason');
  if not (app.person_has_role(p_actor, 'MGT') or app.stock_role(p_actor, 'REV')) then perform app.fail('forbidden', 'Management or a reviewer retires an item.'); end if;
  update public.stock_items set state = 'retired', retired_reason = btrim(p ->> 'reason'), replaced_by_id = app.j_uuid(p, 'replaced_by_id') where id = app.j_uuid(p, 'item_id') and state in ('active', 'provisional') returning * into i;
  if i.id is null then perform app.fail('invalid_transition', 'This item cannot be retired now.'); end if;
  perform app.log_event(p_actor, 'S01.RETIRE', 'stock_item', i.id, i.ref, null, null, 'retired', null, i.retired_reason);
  return jsonb_build_object('item_id', i.id, 'state', 'retired');
end $$;

create or replace function app.op_stock_place(p_actor uuid, p jsonb)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare l public.stock_locations; v_id uuid := app.j_uuid(p, 'location_id'); v_project uuid := app.j_uuid(p, 'project_id'); v_active boolean := app.j_bool(p, 'is_active', true); x uuid;
begin
  if v_id is not null then
    select * into l from public.stock_locations where id = v_id for update;
    if not found then perform app.fail('not_found', 'This item is unavailable.'); end if;
    v_project := l.project_id;                                   -- goods already posted there belong to its project history
  end if;
  if not (app.person_has_role(p_actor, 'MGT') or (v_project is not null and app.person_manages_project(p_actor, v_project))) then
    perform app.fail('forbidden', 'Management registers places. A project owner registers the places of the project.');
  end if;
  perform app.require_fields(p, 'name', 'kind', 'custodian_id');
  if p ->> 'kind' not in ('store', 'office', 'workshop', 'site', 'vendor') then perform app.fail('invalid_input', 'Choose the kind of place.'); end if;
  if v_project is not null and v_id is null then perform app.eng_project(v_project); end if;
  if app.j_uuid(p, 'backup_id') = app.j_uuid(p, 'custodian_id') then perform app.fail('invalid_input', 'The backup must be a different person.'); end if;
  foreach x in array array_remove(array[app.j_uuid(p, 'custodian_id'), app.j_uuid(p, 'backup_id')], null) loop
    if not app.stock_role(x, 'STORE', v_project) then perform app.fail('invalid_input', app.person_name(x) || ' does not hold the custodian role for this place. Grant the role first.'); end if;
  end loop;
  if exists (select 1 from public.stock_locations where lower(name) = lower(btrim(p ->> 'name')) and is_active and id is distinct from v_id) then perform app.fail('duplicate', 'Another place already has this name.'); end if;
  if not v_active and exists (select 1 from public.stock_balances where location_id = v_id and quantity > 0) then perform app.fail('policy_hold', 'Goods are still recorded there. Move or settle them before closing the place.'); end if;
  if v_id is null then
    insert into public.stock_locations (ref, name, kind, project_id, address, custodian_id, backup_id, created_by)
    values (app.next_ref('stock_place', 'LC-LOC', 4), btrim(p ->> 'name'), p ->> 'kind', v_project, app.j_text(p, 'address'), app.j_uuid(p, 'custodian_id'), app.j_uuid(p, 'backup_id'), p_actor) returning * into l;
  else
    update public.stock_locations set name = btrim(p ->> 'name'), kind = p ->> 'kind', address = app.j_text(p, 'address'), custodian_id = app.j_uuid(p, 'custodian_id'), backup_id = app.j_uuid(p, 'backup_id'), is_active = v_active where id = v_id returning * into l;
  end if;
  perform app.log_event(p_actor, 'STOCK.PLACE', 'stock_place', l.id, l.ref, l.project_id, null, case when l.is_active then 'active' else 'closed' end, null, null, jsonb_build_object('custodian_id', l.custodian_id, 'backup_id', l.backup_id));
  return jsonb_build_object('location_id', l.id, 'ref', l.ref);
end $$;

-- ---------------------------------------------------------------------------------------------
-- S04 to S06 Expected deliveries, arrival, inspection, return to the supplier
-- ---------------------------------------------------------------------------------------------
create or replace function app.supply_totals(s public.stock_supplies)
returns jsonb language sql stable security definer set search_path = '' as $$
  with b as (select id from public.stock_batches where supply_id = s.id),
  m as (select coalesce(sum(quantity) filter (where from_status = 'supplier'), 0) arrived, coalesce(sum(quantity) filter (where to_status = 'supplier'), 0) returned,
          coalesce(sum(quantity) filter (where to_status = 'accepted' and from_status in ('inspection', 'quarantine', 'rejected')), 0)
        - coalesce(sum(quantity) filter (where from_status in ('accepted', 'issued', 'transit', 'installed') and to_status in ('quarantine', 'rejected')), 0) accepted
          from public.stock_moves where batch_id in (select id from b)),
  n as (select coalesce(sum(quantity) filter (where status = 'inspection'), 0) waiting, coalesce(sum(quantity) filter (where status = 'quarantine'), 0) held, coalesce(sum(quantity) filter (where status = 'rejected'), 0) rejected
          from public.stock_balances where batch_id in (select id from b))
  select jsonb_build_object('ordered', s.quantity, 'arrived', m.arrived, 'returned', m.returned, 'accepted', m.accepted, 'waiting', n.waiting, 'held', n.held, 'rejected', n.rejected,
    'undelivered', greatest(s.quantity - (m.arrived - m.returned), 0), 'still_needed', greatest(s.quantity - m.accepted, 0)) from m, n
$$;

create or replace function app.op_supply_save(p_actor uuid, p jsonb)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare s public.stock_supplies; i public.stock_items; l public.stock_locations; v_id uuid := app.j_uuid(p, 'supply_id'); v_project uuid := app.j_uuid(p, 'project_id'); v_sub uuid := app.j_uuid(p, 'submittal_id'); v_buyer uuid; v_new boolean;
begin
  if v_id is not null then
    select * into s from public.stock_supplies where id = v_id for update;
    if not found then perform app.fail('not_found', 'This item is unavailable.'); end if;
    if s.state = 'closed' then perform app.fail('invalid_transition', 'This delivery is closed.'); end if;
  end if;
  v_new := s.id is null;
  perform app.require_fields(p, 'item_id', 'supplier', 'order_reference', 'buyer_id', 'location_id', 'quantity');
  if not (app.stock_role(p_actor, 'STORE') or app.stock_role(p_actor, 'ENG') or p_actor = app.j_uuid(p, 'buyer_id') or (v_project is not null and app.person_manages_project(p_actor, v_project)) or app.person_has_role(p_actor, 'MGT')) then
    perform app.fail('forbidden', 'The buyer, a custodian, an engineer or the project owner registers an expected delivery.');
  end if;
  select * into i from public.stock_items where id = app.j_uuid(p, 'item_id');
  if not found or i.state = 'retired' then perform app.fail('invalid_input', 'Choose an item in use.'); end if;
  select * into l from public.stock_locations where id = app.j_uuid(p, 'location_id') and is_active;
  if not found then perform app.fail('invalid_input', 'Choose the place that receives it.'); end if;
  if v_project is null then v_project := l.project_id; end if;
  if l.project_id is not null and l.project_id <> v_project then perform app.fail('invalid_input', l.name || ' belongs to another project.'); end if;
  if v_project is not null then perform app.eng_project(v_project); perform app.eng_package(app.j_uuid(p, 'package_id'), v_project); end if;
  if v_sub is not null and not exists (select 1 from public.submittals where id = v_sub and project_id = v_project) then perform app.fail('invalid_input', 'Choose an approved model of this project.'); end if;
  perform app.stock_check_quantity(i, app.j_num(p, 'quantity'));
  v_buyer := app.eng_person(app.j_uuid(p, 'buyer_id'), 'buyer');
  if not v_new and exists (select 1 from public.stock_receipts where supply_id = s.id) and (s.item_id <> i.id or s.buyer_id <> v_buyer or s.project_id is distinct from v_project) then
    perform app.fail('policy_hold', 'Goods already arrived on this order. Its item, buyer and project stay as they are.');
  end if;
  if v_new then
    insert into public.stock_supplies (ref, item_id, supplier, order_reference, buyer_id, project_id, package_id, submittal_id, location_id, quantity, expected_on, created_by)
    values (app.next_ref('stock_supply', 'LC-SUP', 5), i.id, btrim(p ->> 'supplier'), btrim(p ->> 'order_reference'), v_buyer, v_project, app.j_uuid(p, 'package_id'), v_sub, l.id, app.j_num(p, 'quantity'), app.j_date(p, 'expected_on'), p_actor) returning * into s;
  else
    if app.j_num(p, 'quantity') < (app.supply_totals(s) ->> 'accepted')::numeric then perform app.fail('policy_hold', 'More than this was already accepted.'); end if;
    update public.stock_supplies set item_id = i.id, supplier = btrim(p ->> 'supplier'), order_reference = btrim(p ->> 'order_reference'), buyer_id = v_buyer, project_id = v_project, package_id = app.j_uuid(p, 'package_id'), submittal_id = v_sub, location_id = l.id,
      quantity = app.j_num(p, 'quantity'), expected_on = app.j_date(p, 'expected_on') where id = s.id returning * into s;
  end if;
  perform app.log_event(p_actor, 'S04.EXPECT', 'stock_supply', s.id, s.ref, s.project_id, null, 'open', null, app.j_text(p, 'reason'), jsonb_build_object('quantity', s.quantity, 'order', s.order_reference));
  if v_new and l.custodian_id <> p_actor then perform app.notify(l.custodian_id, 'info', 'A delivery is expected', i.name || ', ' || app.qty_text(s.quantity, i.unit), 'stock_supply', s.id, s.ref, 'expected', 'stock-supply:' || s.id::text); end if;
  return jsonb_build_object('supply_id', s.id, 'ref', s.ref);
end $$;

create or replace function app.op_supply_close(p_actor uuid, p jsonb)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare s public.stock_supplies; t jsonb;
begin
  perform app.require_fields(p, 'supply_id', 'reason');
  select * into s from public.stock_supplies where id = app.j_uuid(p, 'supply_id') for update;
  if not found then perform app.fail('not_found', 'This item is unavailable.'); end if;
  if s.state = 'closed' then perform app.fail('invalid_transition', 'This delivery is already closed.'); end if;
  if not (p_actor = s.buyer_id or app.stock_keeps(p_actor, s.location_id) or app.person_has_role(p_actor, 'MGT') or (s.project_id is not null and app.person_manages_project(p_actor, s.project_id))) then perform app.fail('forbidden', 'The buyer, the custodian or the project owner closes a delivery.'); end if;
  t := app.supply_totals(s);
  if (t ->> 'waiting')::numeric + (t ->> 'held')::numeric + (t ->> 'rejected')::numeric > 0 then perform app.fail('policy_hold', 'Units still wait for inspection, are held or are rejected. Settle them first.'); end if;
  update public.stock_supplies set state = 'closed', close_reason = btrim(p ->> 'reason') where id = s.id;
  perform app.log_event(p_actor, 'S04.CLOSE', 'stock_supply', s.id, s.ref, s.project_id, 'open', 'closed', null, p ->> 'reason', t);
  return jsonb_build_object('supply_id', s.id, 'state', 'closed');
end $$;

create or replace function app.op_supply_receive(p_actor uuid, p jsonb)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare
  s public.stock_supplies; i public.stock_items; l public.stock_locations; r public.stock_receipts; b public.stock_batches; t jsonb; v_serials text[]; v_n int; v_qty numeric := app.j_num(p, 'quantity'); v_doc uuid := app.j_uuid(p, 'document_id');
  v_at timestamptz := coalesce(app.j_ts(p, 'arrived_at'), now()); v_who uuid; v_ids uuid[] := '{}'; v_repl boolean := app.j_bool(p, 'replacement', false); v_base jsonb; k int;
begin
  perform app.require_fields(p, 'supply_id', 'quantity');
  select * into s from public.stock_supplies where id = app.j_uuid(p, 'supply_id') for update;
  if not found then perform app.fail('not_found', 'This item is unavailable.'); end if;
  if s.state = 'closed' then perform app.fail('invalid_transition', 'This delivery is closed.'); end if;
  select * into i from public.stock_items where id = s.item_id;
  select * into l from public.stock_locations where id = coalesce(app.j_uuid(p, 'location_id'), s.location_id) and is_active;
  if not found or (l.project_id is not null and l.project_id is distinct from s.project_id) then perform app.fail('invalid_input', 'Choose the real place of arrival, in the store or on this project.'); end if;
  if not (app.stock_keeps(p_actor, l.id) or app.stock_engineer(p_actor, s.project_id)) then perform app.fail('forbidden', 'The custodian of ' || l.name || ' or an engineer records the arrival.'); end if;
  perform app.stock_check_quantity(i, v_qty);
  if v_at > now() + interval '1 minute' then perform app.fail('invalid_input', 'The arrival cannot be in the future.'); end if;
  perform app.stock_evidence(p_actor, v_doc);
  t := app.supply_totals(s);
  if v_repl and v_qty > (t ->> 'returned')::numeric - (select coalesce(sum(quantity), 0) from public.stock_receipts where supply_id = s.id and replacement) then
    perform app.fail('invalid_input', 'Only returned units are replaced. Record the rest as a separate arrival.');
  end if;
  insert into public.stock_receipts (ref, supply_id, location_id, quantity, arrived_at, replacement, damage, document_id, received_by)
  values (app.next_ref('stock_receipt', 'LC-GRN', 5), s.id, l.id, v_qty, v_at, v_repl, app.j_text(p, 'damage'), v_doc, p_actor) returning * into r;
  v_base := jsonb_build_object('receipt_id', r.id, 'supply_id', s.id, 'owner_kind', coalesce(app.j_text(p, 'owner_kind'), 'company'), 'owner_name', p ->> 'owner_name', 'for_project_id', s.project_id, 'owner_due_on', p ->> 'owner_due_on',
    'lot_no', p ->> 'lot_no', 'expires_on', p ->> 'expires_on', 'condition', p ->> 'damage', 'no_serial_reason', p ->> 'no_serial_reason', 'bin', p ->> 'bin');
  if v_base ->> 'owner_kind' not in ('company', 'client', 'lessor', 'supplier') then perform app.fail('invalid_input', 'Choose who owns the goods.'); end if;
  if v_base ->> 'owner_kind' <> 'company' and app.j_text(p, 'owner_name') is null then perform app.fail('missing_fields', 'Name the owner of the goods.'); end if;
  if v_base ->> 'owner_kind' = 'company' then v_base := v_base - 'for_project_id'; end if;
  if i.tracking = 'serial' then
    select coalesce(array_agg(x order by o), '{}') into v_serials from (select btrim(x) x, o from jsonb_array_elements_text(case jsonb_typeof(p -> 'serials') when 'array' then p -> 'serials' else '[]'::jsonb end) with ordinality z(x, o)) y where x <> '';
    if cardinality(v_serials) > v_qty or (cardinality(v_serials) < v_qty and app.j_text(p, 'no_serial_reason') is null) then
      perform app.fail('invalid_input', 'Enter one serial number for each of the ' || app.num_text(v_qty) || ' units, or say why some have none.');
    end if;
    v_n := v_qty::int;
  else v_n := 1; end if;
  for k in 1 .. v_n loop
    b := app.stock_new_batch(p_actor, i, 'receipt', v_base || jsonb_build_object('serial', case when i.tracking = 'serial' then v_serials[k] end));
    perform app.stock_post(p_actor, b.id, case when i.tracking = 'serial' then 1 else v_qty end, 'S04', 'supplier', null, null, 'inspection', l.id, null, s.project_id, 'stock_receipt', r.id, v_at, v_doc, app.j_text(p, 'damage'));
    v_ids := v_ids || b.id;
  end loop;
  perform app.stock_link(p_actor, v_doc, 'stock_supply', s.id);
  perform app.log_event(p_actor, 'S04', 'stock_supply', s.id, s.ref, s.project_id, null, null, null, app.j_text(p, 'damage'), jsonb_build_object('receipt', r.ref, 'quantity', v_qty, 'replacement', v_repl, 'place', l.ref));
  -- the inspector is never the buyer. Without one, the goods wait and management is told.
  if i.technical or app.policy_bool('stock.routine_by_engineer', false) then
    v_n := 0;
    for v_who in select x from app.people_with_role('ENG', s.project_id, (select lead_division_id from public.projects where id = s.project_id)) x where x <> s.buyer_id loop
      v_n := v_n + 1;
      perform app.notify(v_who, 'action', 'Goods arrived and wait for technical inspection', i.name || ', ' || app.qty_text(v_qty, i.unit), 'stock_supply', s.id, s.ref, 'inspect', 'stock-inspect:' || r.id::text || ':' || v_who::text);
    end loop;
    if v_n = 0 then perform app.raise_exception_case('no_inspector', 'stock_supply', s.id, s.ref, s.project_id, 'No engineer other than the buyer can inspect ' || i.name || ' (' || r.ref || ').', 'Name an engineer for this inspection. The goods stay on hold until then.', 'stock-inspector:' || s.id::text); end if;
  end if;
  if (t ->> 'arrived')::numeric - (t ->> 'returned')::numeric + v_qty > s.quantity then
    perform app.notify(s.buyer_id, 'alert', 'More arrived than was ordered', i.name || ', ' || s.order_reference, 'stock_supply', s.id, s.ref, 'excess', 'stock-excess:' || r.id::text);
  end if;
  return jsonb_build_object('receipt_id', r.id, 'ref', r.ref, 'batch_ids', to_jsonb(v_ids), 'totals', app.supply_totals(s));
end $$;

-- S05 for technical goods, S06 for routine supplies. The same action settles units held earlier.
create or replace function app.op_stock_assess(p_actor uuid, p jsonb)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare
  b public.stock_batches; i public.stock_items; l public.stock_locations; s public.stock_supplies; v_from text := coalesce(app.j_text(p, 'bucket'), 'inspection'); v_have numeric; v_project uuid; v_doc uuid := app.j_uuid(p, 'document_id');
  v_ok numeric := coalesce(app.j_num(p, 'accepted'), 0); v_held numeric := coalesce(app.j_num(p, 'held'), 0); v_bad numeric := coalesce(app.j_num(p, 'rejected'), 0); v_act text; v_why text; t jsonb;
begin
  perform app.require_fields(p, 'batch_id', 'location_id');
  select * into b from public.stock_batches where id = app.j_uuid(p, 'batch_id') for update;
  if not found then perform app.fail('not_found', 'This item is unavailable.'); end if;
  select * into i from public.stock_items where id = b.item_id; select * into l from public.stock_locations where id = app.j_uuid(p, 'location_id'); select * into s from public.stock_supplies where id = b.supply_id for update;
  if v_from not in ('inspection', 'quarantine') then perform app.fail('invalid_input', 'Only goods that wait for inspection or are on hold can be assessed.'); end if;
  v_project := coalesce(s.project_id, l.project_id);
  if i.technical or app.policy_bool('stock.routine_by_engineer', false) then
    v_act := 'S05';
    if not app.stock_engineer(p_actor, v_project) then perform app.fail('forbidden', 'An engineer inspects technical goods.'); end if;
  else
    v_act := 'S06'; perform app.stock_keeper(p_actor, l.id);
  end if;
  if exists (select 1 from public.stock_disposals where batch_id = b.id and location_id = l.id and state in ('review', 'approved')) then perform app.fail('policy_hold', 'The disposal of these goods is being decided.'); end if;
  if s.buyer_id = p_actor then perform app.fail('forbidden', 'You bought these goods. A different person inspects them.'); end if;
  if exists (select 1 from public.stock_services where batch_id = b.id and state in ('open', 'away', 'back') and kind = 'repair') then perform app.fail('policy_hold', 'A repair case is open. The return test decides.'); end if;
  if least(v_ok, v_held, v_bad) < 0 or v_ok + v_held + v_bad <= 0 then perform app.fail('invalid_input', 'State how many are accepted, held and rejected.'); end if;
  v_have := app.stock_balance(b.id, v_from, l.id);
  if v_from = 'inspection' and v_ok + v_held + v_bad <> v_have then perform app.fail('invalid_input', 'Accepted, held and rejected must add up to the ' || app.num_text(v_have) || ' that arrived.'); end if;
  if v_from = 'quarantine' and v_ok + v_held + v_bad > v_have then perform app.fail('invalid_input', 'Only ' || app.num_text(v_have) || ' are on hold there.'); end if;
  if v_held + v_bad > 0 then perform app.require_fields(p, 'note'); end if;
  if v_ok > 0 then
    v_why := app.stock_hold_reason(b, coalesce(v_project, b.for_project_id), false);
    if v_why is not null then perform app.fail('policy_hold', 'These goods cannot be accepted yet. ' || v_why || '.'); end if;
    perform app.stock_evidence(p_actor, v_doc, case when i.needs_certificate then 'Attach the certificate of this batch.' when v_act = 'S05' then 'Attach the inspection record.' end);
    if s.id is not null then
      t := app.supply_totals(s);
      if (t ->> 'accepted')::numeric + v_ok > s.quantity then perform app.fail('policy_hold', 'Only ' || (t ->> 'still_needed') || ' more can be accepted on this order. Hold the excess for the buyer.'); end if;
    end if;
    perform app.stock_post(p_actor, b.id, v_ok, v_act, v_from, l.id, null, 'accepted', l.id, null, v_project, 'stock_batch', b.id, null, v_doc, app.j_text(p, 'note'));
  end if;
  if v_held > 0 and v_from = 'inspection' then perform app.stock_post(p_actor, b.id, v_held, v_act, v_from, l.id, null, 'quarantine', l.id, null, v_project, 'stock_batch', b.id, null, v_doc, app.j_text(p, 'note')); end if;
  if v_bad > 0 then perform app.stock_post(p_actor, b.id, v_bad, v_act, v_from, l.id, null, 'rejected', l.id, null, v_project, 'stock_batch', b.id, null, v_doc, app.j_text(p, 'note')); end if;
  update public.stock_batches set condition = coalesce(app.j_text(p, 'note'), case when v_held + v_bad = 0 then 'Serviceable' end, condition) where id = b.id;
  perform app.stock_link(p_actor, v_doc, 'stock_batch', b.id);
  perform app.log_event(p_actor, v_act, 'stock_batch', b.id, b.ref, v_project, null, null, null, app.j_text(p, 'note'), jsonb_build_object('accepted', v_ok, 'held', v_held, 'rejected', v_bad, 'place', l.ref));
  if s.id is not null then
    if app.stock_balance(b.id, 'inspection', l.id) = 0 then perform app.close_inbox('stock_supply', s.id, 'inspect'); perform app.resolve_exception_case('stock-inspector:' || s.id::text, p_actor, 'The goods were inspected.'); end if;
    if v_held + v_bad > 0 then perform app.notify(s.buyer_id, 'action', 'Some delivered goods were not accepted', i.name || ': ' || app.num_text(v_held) || ' held, ' || app.num_text(v_bad) || ' rejected', 'stock_supply', s.id, s.ref, 'resolve', 'stock-notok:' || gen_random_uuid()::text); end if;
  end if;
  return jsonb_build_object('batch_id', b.id, 'accepted', v_ok, 'held', v_held, 'rejected', v_bad);
end $$;

create or replace function app.op_supply_return(p_actor uuid, p jsonb)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare b public.stock_batches; s public.stock_supplies; l public.stock_locations; v_from text := coalesce(app.j_text(p, 'bucket'), 'rejected'); v_doc uuid := app.j_uuid(p, 'document_id'); v_qty numeric := app.j_num(p, 'quantity');
begin
  perform app.require_fields(p, 'batch_id', 'location_id', 'quantity', 'note');
  select * into b from public.stock_batches where id = app.j_uuid(p, 'batch_id'); select * into s from public.stock_supplies where id = b.supply_id;
  if s.id is null then perform app.fail('invalid_input', 'These goods did not come from a registered delivery.'); end if;
  l := app.stock_keeper(p_actor, app.j_uuid(p, 'location_id'));
  if v_from not in ('rejected', 'quarantine') then perform app.fail('invalid_input', 'Only rejected or held goods go back to the supplier.'); end if;
  perform app.stock_evidence(p_actor, v_doc, 'Attach the return note or shipping record.');
  if v_qty > app.stock_balance(b.id, v_from, l.id) then perform app.fail('invalid_input', 'Fewer units than this are there.'); end if;
  perform app.stock_post(p_actor, b.id, v_qty, 'S04.RETURN', v_from, l.id, null, 'supplier', null, null, s.project_id, 'stock_supply', s.id, app.j_ts(p, 'sent_at'), v_doc, p ->> 'note');
  perform app.stock_link(p_actor, v_doc, 'stock_supply', s.id);
  perform app.log_event(p_actor, 'S04.RETURN', 'stock_supply', s.id, s.ref, s.project_id, null, null, null, p ->> 'note', jsonb_build_object('quantity', v_qty, 'batch', b.ref));
  perform app.notify(s.buyer_id, 'info', 'Goods went back to the supplier', s.supplier || ', ' || app.num_text(v_qty), 'stock_supply', s.id, s.ref, 'returned', 'stock-back:' || gen_random_uuid()::text);
  return jsonb_build_object('supply_id', s.id, 'totals', app.supply_totals(s));
end $$;

create or replace function app.op_stock_hold(p_actor uuid, p jsonb)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare b public.stock_batches; l public.stock_locations;
begin
  perform app.require_fields(p, 'batch_id', 'location_id', 'quantity', 'reason');
  select * into b from public.stock_batches where id = app.j_uuid(p, 'batch_id'); select * into l from public.stock_locations where id = app.j_uuid(p, 'location_id');
  if b.id is null or l.id is null then perform app.fail('not_found', 'This item is unavailable.'); end if;
  if not (app.stock_keeps(p_actor, l.id) or app.stock_engineer(p_actor, l.project_id) or app.stock_role(p_actor, 'REV', l.project_id)) then perform app.fail('forbidden', 'The custodian, an engineer or a reviewer puts goods on hold.'); end if;
  perform app.stock_post(p_actor, b.id, app.j_num(p, 'quantity'), 'HOLD', 'accepted', l.id, null, 'quarantine', l.id, null, l.project_id, 'stock_batch', b.id, null, null, p ->> 'reason');
  update public.stock_batches set condition = btrim(p ->> 'reason') where id = b.id;
  perform app.stock_verify_free(b.item_id, l.id);
  perform app.log_event(p_actor, 'STOCK.HOLD', 'stock_batch', b.id, b.ref, l.project_id, 'accepted', 'quarantine', null, p ->> 'reason', jsonb_build_object('quantity', app.j_num(p, 'quantity')));
  return jsonb_build_object('batch_id', b.id);
end $$;

-- ---------------------------------------------------------------------------------------------
-- S07 Needs and reservations
-- ---------------------------------------------------------------------------------------------
create or replace function app.demand_covered(p_demand uuid)
returns numeric language sql stable security definer set search_path = '' as $$
  select coalesce((select sum(open_quantity + used_quantity) from public.stock_reservations where demand_id = p_demand), 0)
       + coalesce((select sum(l.quantity - l.good - l.damaged - l.returned - l.written_off) from public.stock_transfer_lines l join public.stock_transfers t on t.id = l.transfer_id join public.stock_reservations r on r.id = l.reservation_id where r.demand_id = p_demand and t.state = 'sent'), 0)
$$;

create or replace function app.demand_refresh(p_demand uuid)
returns void language sql security definer set search_path = '' as $$
  update public.stock_demands d set state = case when app.demand_covered(d.id) >= d.quantity then 'covered' else 'open' end where id = p_demand and state in ('open', 'covered')
$$;

create or replace function app.op_demand_save(p_actor uuid, p jsonb)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare d public.stock_demands; i public.stock_items; v_who uuid;
begin
  perform app.require_fields(p, 'project_id', 'item_id', 'quantity', 'intended_use', 'needed_on');
  perform app.eng_project(app.j_uuid(p, 'project_id')); perform app.eng_member(p_actor, app.j_uuid(p, 'project_id'));
  select * into i from public.stock_items where id = app.j_uuid(p, 'item_id') and state <> 'retired';
  if not found then perform app.fail('invalid_input', 'Choose an item in use.'); end if;
  perform app.stock_check_quantity(i, app.j_num(p, 'quantity'));
  if app.j_uuid(p, 'destination_id') is not null and not exists (select 1 from public.stock_locations l where l.id = app.j_uuid(p, 'destination_id') and l.is_active and (l.project_id is null or l.project_id = app.j_uuid(p, 'project_id'))) then perform app.fail('invalid_input', 'Choose a destination of this project.'); end if;
  insert into public.stock_demands (ref, project_id, package_id, item_id, quantity, one_piece, intended_use, needed_on, destination_id, requested_by)
  values (app.next_ref('stock_demand', 'LC-REQ', 5), app.j_uuid(p, 'project_id'), app.eng_package(app.j_uuid(p, 'package_id'), app.j_uuid(p, 'project_id')), i.id, app.j_num(p, 'quantity'), app.j_bool(p, 'one_piece', false), btrim(p ->> 'intended_use'), app.j_date(p, 'needed_on'), app.j_uuid(p, 'destination_id'), p_actor) returning * into d;
  for v_who in select distinct l.custodian_id from public.stock_locations l where l.is_active and (l.project_id is null or l.project_id = d.project_id) and app.stock_free(i.id, l.id) > 0 loop
    perform app.notify(v_who, 'action', 'A project asks for stock you hold', i.name || ', ' || app.qty_text(d.quantity, i.unit), 'stock_demand', d.id, d.ref, 'reserve', 'stock-demand:' || d.id::text || ':' || v_who::text, d.needed_on::timestamptz);
  end loop;
  perform app.log_event(p_actor, 'S07.REQUEST', 'stock_demand', d.id, d.ref, d.project_id, null, 'open', null, null, jsonb_build_object('item', i.ref, 'quantity', d.quantity));
  return jsonb_build_object('demand_id', d.id, 'ref', d.ref);
end $$;

create or replace function app.op_demand_reserve(p_actor uuid, p jsonb)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare d public.stock_demands; i public.stock_items; b public.stock_batches; l public.stock_locations; v_qty numeric := app.j_num(p, 'quantity'); v_free numeric; v_left numeric; v_why text; v_id uuid;
begin
  perform app.require_fields(p, 'demand_id', 'location_id', 'quantity');
  select * into d from public.stock_demands where id = app.j_uuid(p, 'demand_id') for update;
  if not found then perform app.fail('not_found', 'This item is unavailable.'); end if;
  if d.state not in ('open', 'covered') then perform app.fail('invalid_transition', 'This request is closed.'); end if;
  l := app.stock_keeper(p_actor, app.j_uuid(p, 'location_id'));
  if l.project_id is not null and l.project_id <> d.project_id then perform app.fail('policy_hold', 'That stock is held for another project. Request a transfer, so its owner can agree.'); end if;
  -- one lock per item: two people can never claim the same units
  select * into i from public.stock_items where id = d.item_id for update;
  perform app.stock_check_quantity(i, v_qty);
  if i.state <> 'active' then perform app.fail('policy_hold', 'The item is not approved yet.'); end if;
  v_left := d.quantity - app.demand_covered(d.id);
  if v_qty > v_left then perform app.fail('invalid_input', 'Only ' || app.num_text(greatest(v_left, 0)) || ' are still needed.'); end if;
  if app.j_uuid(p, 'batch_id') is not null then
    select * into b from public.stock_batches where id = app.j_uuid(p, 'batch_id') and item_id = i.id;
    if not found then perform app.fail('invalid_input', 'Choose a batch of this item.'); end if;
    v_why := app.stock_hold_reason(b, d.project_id, false);
    if v_why is not null then perform app.fail('policy_hold', b.ref || ' cannot be reserved. ' || v_why || '.'); end if;
    v_free := app.stock_batch_free(b.id, l.id);
  elsif d.one_piece or i.tracking in ('reel', 'serial') then
    perform app.fail('missing_fields', case i.tracking when 'serial' then 'Choose the exact unit.' else 'Choose the reel or piece. Lengths from different pieces do not make one run.' end);
  else v_free := app.stock_free(i.id, l.id); end if;
  if d.one_piece and v_qty <> d.quantity then perform app.fail('invalid_input', 'One continuous length of ' || app.qty_text(d.quantity, i.unit) || ' is needed. It cannot be split.'); end if;
  if v_qty > v_free then
    perform app.fail('policy_hold', case when d.one_piece then b.ref || ' has only ' || app.qty_text(greatest(v_free, 0), i.unit) || ' in one piece.' else 'Only ' || app.qty_text(greatest(v_free, 0), i.unit) || ' are free at ' || l.name || '.' end);
  end if;
  insert into public.stock_reservations (demand_id, item_id, location_id, batch_id, quantity, open_quantity, confirmed_by) values (d.id, i.id, l.id, b.id, v_qty, v_qty, p_actor) returning id into v_id;
  perform app.demand_refresh(d.id);
  if v_qty = v_left then perform app.close_inbox('stock_demand', d.id, 'reserve'); end if;
  perform app.notify(d.requested_by, 'info', case when v_qty = v_left then 'Stock was reserved for you' else 'Part of your request was reserved' end, i.name || ', ' || app.qty_text(v_qty, i.unit), 'stock_demand', d.id, d.ref, 'reserved', 'stock-reserved:' || v_id::text);
  perform app.log_event(p_actor, 'S07', 'stock_demand', d.id, d.ref, d.project_id, null, null, null, null, jsonb_build_object('quantity', v_qty, 'place', l.ref, 'uncovered', v_left - v_qty));
  return jsonb_build_object('reservation_id', v_id, 'uncovered', v_left - v_qty);
end $$;

create or replace function app.reservation_release(p_actor uuid, r public.stock_reservations, p_quantity numeric, p_reason text)
returns void language plpgsql security definer set search_path = '' as $$
declare d public.stock_demands;
begin
  update public.stock_reservations set open_quantity = open_quantity - p_quantity, released_by = p_actor, released_at = now(), release_reason = p_reason where id = r.id;
  select * into d from public.stock_demands where id = r.demand_id;
  perform app.demand_refresh(d.id); perform app.stock_verify_free(r.item_id, r.location_id);
  perform app.notify((select pm_id from public.projects where id = d.project_id), 'info', 'Reserved stock was released', p_reason, 'stock_demand', d.id, d.ref, 'released', 'stock-released:' || gen_random_uuid()::text);
  perform app.log_event(p_actor, 'S07.RELEASE', 'stock_demand', d.id, d.ref, d.project_id, null, null, null, p_reason, jsonb_build_object('quantity', p_quantity, 'left', r.open_quantity - p_quantity));
end $$;

create or replace function app.op_demand_release(p_actor uuid, p jsonb)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare r public.stock_reservations; d public.stock_demands; v numeric;
begin
  perform app.require_fields(p, 'reservation_id', 'reason');
  select * into r from public.stock_reservations where id = app.j_uuid(p, 'reservation_id') for update;
  if not found then perform app.fail('not_found', 'This item is unavailable.'); end if;
  select * into d from public.stock_demands where id = r.demand_id;
  if not (app.stock_keeps(p_actor, r.location_id) or p_actor = d.requested_by or app.person_manages_project(p_actor, d.project_id)) then perform app.fail('forbidden', 'The custodian, the requester or the project owner releases a reservation.'); end if;
  if exists (select 1 from public.stock_transfer_lines l join public.stock_transfers t on t.id = l.transfer_id where l.reservation_id = r.id and t.state in ('requested', 'authorized')) then perform app.fail('policy_hold', 'A transfer uses this reservation. Cancel the transfer first.'); end if;
  v := coalesce(app.j_num(p, 'quantity'), r.open_quantity);
  if r.open_quantity <= 0 or v <= 0 or v > r.open_quantity then perform app.fail('invalid_input', 'Only ' || app.num_text(r.open_quantity) || ' are still reserved and not issued.'); end if;
  perform app.reservation_release(p_actor, r, v, btrim(p ->> 'reason'));
  return jsonb_build_object('reservation_id', r.id, 'released', v);
end $$;

create or replace function app.op_demand_cancel(p_actor uuid, p jsonb)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare r public.stock_reservations; d public.stock_demands;
begin
  perform app.require_fields(p, 'demand_id', 'reason');
  select * into d from public.stock_demands where id = app.j_uuid(p, 'demand_id') for update;
  if not found then perform app.fail('not_found', 'This item is unavailable.'); end if;
  if not (p_actor = d.requested_by or app.person_manages_project(p_actor, d.project_id)) then perform app.fail('forbidden', 'The requester or the project owner ends a request.'); end if;
  if d.state not in ('open', 'covered') then perform app.fail('invalid_transition', 'This request is already closed.'); end if;
  if exists (select 1 from public.stock_transfer_lines l join public.stock_transfers t on t.id = l.transfer_id join public.stock_reservations x on x.id = l.reservation_id where x.demand_id = d.id and t.state in ('requested', 'authorized', 'sent')) then perform app.fail('policy_hold', 'A transfer for this request is open. Settle it first.'); end if;
  update public.stock_demands set state = case when exists (select 1 from public.stock_reservations where demand_id = d.id and used_quantity > 0) then 'closed' else 'cancelled' end, close_reason = btrim(p ->> 'reason') where id = d.id;
  for r in select * from public.stock_reservations where demand_id = d.id and open_quantity > 0 for update loop perform app.reservation_release(p_actor, r, r.open_quantity, btrim(p ->> 'reason')); end loop;
  perform app.close_inbox('stock_demand', d.id);
  return jsonb_build_object('demand_id', d.id);
end $$;

-- ---------------------------------------------------------------------------------------------
-- S08 Issue to a person, S10 return, use and loss
-- ---------------------------------------------------------------------------------------------
alter table public.installations add column stock_issue_id uuid references public.stock_issues(id), add column stock_posted_at timestamptz;
create index installations_stock_idx on public.installations (stock_issue_id) where stock_issue_id is not null;

create or replace function app.issue_out(p_issue uuid, p_status text default 'issued')
returns numeric language sql stable security definer set search_path = '' as $$
  select coalesce((select sum(quantity) from public.stock_balances where link_id = p_issue and status = p_status), 0)
$$;
-- In the holder's hands and not already reported as used, returned or fitted.
create or replace function app.issue_left(p_issue uuid)
returns numeric language sql stable security definer set search_path = '' as $$
  select app.issue_out(p_issue) - coalesce((select sum(quantity) from public.stock_closings where issue_id = p_issue and state = 'reported'), 0)
       - (select count(*) from public.installations where stock_issue_id = p_issue and removed_at is null and stock_posted_at is null)
$$;

create or replace function app.issue_timer(k public.stock_issues)
returns void language plpgsql security definer set search_path = '' as $$
begin
  perform app.cancel_timers('stock_issue', k.id);
  if coalesce(k.extended_to, k.due_on) is not null then
    perform app.set_timer('stock_issue', k.id, 'return', 'remind', (coalesce(k.extended_to, k.due_on)::timestamp + interval '8 hours') at time zone 'Africa/Addis_Ababa');
    perform app.set_timer('stock_issue', k.id, 'return', 'overdue', (coalesce(k.extended_to, k.due_on)::timestamp + interval '32 hours') at time zone 'Africa/Addis_Ababa');
  end if;
end $$;

-- A movement that happened earlier and was never recorded needs its original paper.
create or replace function app.stock_late(p_at timestamptz)
returns text language sql stable set search_path = '' as $$
  select case when p_at < now() - interval '24 hours' then 'This movement happened earlier. Attach the original signed record.' end
$$;

create or replace function app.op_issue_send(p_actor uuid, p jsonb)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare
  l public.stock_locations; b public.stock_batches; i public.stock_items; r public.stock_reservations; k public.stock_issues; d public.stock_demands;
  v_qty numeric := app.j_num(p, 'quantity'); v_project uuid := app.j_uuid(p, 'project_id'); v_package uuid := app.j_uuid(p, 'package_id'); v_use text := p ->> 'purpose'; v_who uuid := app.j_uuid(p, 'holder_id'); v_why text; v_free numeric; v_doc uuid := app.j_uuid(p, 'document_id'); v_at timestamptz := app.j_ts(p, 'occurred_at');
begin
  perform app.require_fields(p, 'location_id', 'batch_id', 'quantity', 'purpose', 'holder_id');
  l := app.stock_keeper(p_actor, app.j_uuid(p, 'location_id'));
  select * into b from public.stock_batches where id = app.j_uuid(p, 'batch_id');
  if not found then perform app.fail('not_found', 'This item is unavailable.'); end if;
  select * into i from public.stock_items where id = b.item_id for update;
  perform app.stock_check_quantity(i, v_qty);
  if v_use not in ('installation', 'consumption', 'loan', 'spares') then perform app.fail('invalid_input', 'State what will happen to the goods.'); end if;
  perform app.eng_person(v_who, 'receiver');
  if v_who = p_actor then perform app.fail('forbidden', 'You cannot issue goods to yourself. The other custodian of this place does it.'); end if;
  if app.j_uuid(p, 'reservation_id') is not null then
    select * into r from public.stock_reservations where id = app.j_uuid(p, 'reservation_id') for update;
    select * into d from public.stock_demands where id = r.demand_id;
    if r.id is null or r.item_id <> i.id or r.location_id <> l.id or (r.batch_id is not null and r.batch_id <> b.id) then perform app.fail('invalid_input', 'This reservation is for other goods.'); end if;
    if v_qty > r.open_quantity then perform app.fail('policy_hold', 'Only ' || app.num_text(r.open_quantity) || ' are still reserved.'); end if;
    v_project := coalesce(v_project, d.project_id); v_package := coalesce(v_package, d.package_id);
    if v_project <> d.project_id then perform app.fail('invalid_input', 'These goods are reserved for another project.'); end if;
  end if;
  v_project := coalesce(v_project, l.project_id);
  if l.project_id is not null and l.project_id <> v_project then perform app.fail('policy_hold', 'That stock is held for another project. Use a transfer.'); end if;
  if v_use in ('installation', 'spares') and v_project is null then perform app.fail('missing_fields', 'Choose the project.'); end if;
  if v_project is not null then
    perform app.eng_project(v_project, v_use = 'installation'); perform app.eng_package(v_package, v_project);
    if not app.person_works_on(v_who, v_project) then perform app.fail('invalid_input', app.person_name(v_who) || ' does not work on this project.'); end if;
  end if;
  if v_use = 'loan' and app.j_date(p, 'due_on') is null then perform app.fail('missing_fields', 'State when the loan must come back.'); end if;
  if v_use <> 'loan' and i.category in ('tool', 'equipment') and i.tracking = 'serial' and v_use = 'consumption' then perform app.fail('invalid_input', 'A tool is lent, not used up.'); end if;
  if app.j_date(p, 'due_on') < app.business_date() then perform app.fail('invalid_input', 'The return date is in the past.'); end if;
  v_why := app.stock_hold_reason(b, v_project, app.j_bool(p, 'accurate_work', true));
  if v_why is not null then perform app.fail('policy_hold', 'It cannot be issued. ' || v_why || '.'); end if;
  if app.j_uuid(p, 'service_id') is not null and not exists (select 1 from public.stock_services where id = app.j_uuid(p, 'service_id') and state in ('open', 'away', 'back')) then perform app.fail('invalid_input', 'Choose an open repair case.'); end if;
  perform app.stock_evidence(p_actor, v_doc, app.stock_late(v_at));
  if b.owner_kind = 'company' and app.stock_free(i.id, l.id) < 0 then perform app.fail('policy_hold', 'More is reserved here than is available. Release a reservation before issuing more.'); end if;
  if r.id is null then
    v_free := app.stock_batch_free(b.id, l.id);
    if v_qty > v_free then perform app.fail('policy_hold', 'Only ' || app.qty_text(greatest(v_free, 0), i.unit) || ' are free. The rest is reserved or not there.'); end if;
  elsif r.batch_id is null and v_qty > app.stock_balance(b.id, 'accepted', l.id) - (select coalesce(sum(open_quantity), 0) from public.stock_reservations where batch_id = b.id and location_id = l.id) then
    perform app.fail('policy_hold', 'Part of this batch is reserved for others. Choose another batch.');
  end if;
  insert into public.stock_issues (ref, batch_id, location_id, quantity, purpose, project_id, package_id, reservation_id, service_id, holder_id, due_on, condition, accurate_work, document_id, note, issued_by)
  values (app.next_ref('stock_issue', 'LC-ISS', 5), b.id, l.id, v_qty, v_use, v_project, v_package, r.id, app.j_uuid(p, 'service_id'), v_who, app.j_date(p, 'due_on'), app.j_text(p, 'condition'), app.j_bool(p, 'accurate_work', false), v_doc, app.j_text(p, 'note'), p_actor) returning * into k;
  perform app.stock_post(p_actor, b.id, v_qty, 'S08', 'accepted', l.id, null, 'transit', null, k.id, v_project, 'stock_issue', k.id, v_at, v_doc, app.j_text(p, 'note'));
  if r.id is not null then
    update public.stock_reservations set open_quantity = open_quantity - v_qty, used_quantity = used_quantity + v_qty where id = r.id;
    perform app.demand_refresh(r.demand_id);
  end if;
  perform app.issue_timer(k);
  perform app.notify(v_who, 'action', 'Goods were handed to you. Confirm what you received', i.name || ', ' || app.qty_text(v_qty, i.unit), 'stock_issue', k.id, k.ref, 'receive', 'stock-issue:' || k.id::text, k.due_on::timestamptz);
  perform app.log_event(p_actor, 'S08', 'stock_issue', k.id, k.ref, v_project, null, 'sent', null, app.j_text(p, 'note'), jsonb_build_object('batch', b.ref, 'quantity', v_qty, 'purpose', v_use, 'holder_id', v_who, 'place', l.ref));
  return jsonb_build_object('issue_id', k.id, 'ref', k.ref);
end $$;

create or replace function app.op_issue_receive(p_actor uuid, p jsonb)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare k public.stock_issues; i public.stock_items; v_qty numeric := app.j_num(p, 'quantity'); v_out numeric; v_left numeric;
begin
  perform app.require_fields(p, 'issue_id', 'quantity');
  select * into k from public.stock_issues where id = app.j_uuid(p, 'issue_id') for update;
  if not found then perform app.fail('not_found', 'This item is unavailable.'); end if;
  if k.holder_id is distinct from p_actor then perform app.fail('forbidden', app.person_name(k.holder_id) || ' confirms what was received.'); end if;
  select x.* into i from public.stock_items x join public.stock_batches b on b.item_id = x.id where b.id = k.batch_id;
  v_out := app.issue_out(k.id, 'transit');
  if v_out = 0 then perform app.fail('invalid_transition', 'Nothing is waiting for your confirmation.'); end if;
  if v_qty is null or v_qty < 0 or v_qty > v_out then perform app.fail('invalid_input', 'At most ' || app.num_text(v_out) || ' are on the way to you.'); end if;
  if v_qty < v_out then perform app.require_fields(p, 'note'); end if;
  if v_qty > 0 then perform app.stock_post(p_actor, k.batch_id, v_qty, 'S08.RECEIVE', 'transit', null, k.id, 'issued', null, k.id, k.project_id, 'stock_issue', k.id, null, null, app.j_text(p, 'note')); end if;
  update public.stock_issues set received_quantity = coalesce(received_quantity, 0) + v_qty, received_at = now(), received_note = coalesce(app.j_text(p, 'note'), received_note) where id = k.id;
  v_left := v_out - v_qty;
  if v_left > 0 and not exists (select 1 from public.stock_cases where link_id = k.id and kind = 'missing' and state = 'open') then
    perform app.stock_open_case(p_actor, 'missing', app.qty_text(v_left, i.unit) || ' of ' || i.name || ' not received (' || k.ref || ')', p ->> 'note', k.batch_id, k.location_id, k.id, k.project_id, v_left, k.issued_by);
  elsif v_left = 0 then
    update public.stock_cases set state = 'closed', resolution = 'Everything was received.', closed_by = p_actor, closed_at = now() where link_id = k.id and kind = 'missing' and state = 'open';
    perform app.close_inbox('stock_issue', k.id, 'receive');
  end if;
  perform app.log_event(p_actor, 'S08.RECEIVE', 'stock_issue', k.id, k.ref, k.project_id, 'sent', 'held', null, app.j_text(p, 'note'), jsonb_build_object('received', v_qty, 'not_received', v_left));
  return jsonb_build_object('issue_id', k.id, 'received', v_qty, 'not_received', v_left);
end $$;

-- Units that never reached the receiver come back to the store that sent them, on hold until checked.
create or replace function app.op_issue_recover(p_actor uuid, p jsonb)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare k public.stock_issues; v_qty numeric := app.j_num(p, 'quantity');
begin
  perform app.require_fields(p, 'issue_id', 'quantity', 'note');
  select * into k from public.stock_issues where id = app.j_uuid(p, 'issue_id') for update;
  if not found then perform app.fail('not_found', 'This item is unavailable.'); end if;
  perform app.stock_keeper(p_actor, k.location_id);
  if v_qty > app.issue_out(k.id, 'transit') then perform app.fail('invalid_input', 'Only ' || app.num_text(app.issue_out(k.id, 'transit')) || ' are unconfirmed.'); end if;
  perform app.stock_post(p_actor, k.batch_id, v_qty, 'S08.BACK', 'transit', null, k.id, 'quarantine', k.location_id, null, k.project_id, 'stock_issue', k.id, null, null, p ->> 'note');
  if app.issue_out(k.id, 'transit') = 0 then
    update public.stock_cases set state = 'closed', resolution = 'The units came back to the store.', closed_by = p_actor, closed_at = now() where link_id = k.id and kind = 'missing' and state = 'open';
    perform app.close_inbox('stock_issue', k.id, 'receive');
  end if;
  perform app.log_event(p_actor, 'S08.BACK', 'stock_issue', k.id, k.ref, k.project_id, null, null, null, p ->> 'note', jsonb_build_object('quantity', v_qty));
  return jsonb_build_object('issue_id', k.id);
end $$;

create or replace function app.op_issue_use(p_actor uuid, p jsonb)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare k public.stock_issues; i public.stock_items; c public.stock_closings; v_kind text := coalesce(app.j_text(p, 'kind'), 'use'); v_doc uuid := app.j_uuid(p, 'document_id'); v_who uuid; v_on date := coalesce(app.j_date(p, 'happened_on'), app.business_date());
begin
  perform app.require_fields(p, 'issue_id', 'quantity', 'activity');
  select * into k from public.stock_issues where id = app.j_uuid(p, 'issue_id') for update;
  if not found then perform app.fail('not_found', 'This item is unavailable.'); end if;
  if k.holder_id is distinct from p_actor then perform app.fail('forbidden', app.person_name(k.holder_id) || ' holds these goods and reports their use.'); end if;
  select x.* into i from public.stock_items x join public.stock_batches b on b.item_id = x.id where b.id = k.batch_id;
  if v_kind not in ('use', 'waste', 'client') or (v_kind = 'client') <> (k.purpose = 'spares' and v_kind <> 'waste') then
    perform app.fail('invalid_input', case when k.purpose = 'spares' then 'Spare parts are handed to the client.' else 'State whether the goods were used or wasted.' end);
  end if;
  if k.purpose = 'loan' then perform app.fail('invalid_input', 'Lent goods are returned, not used up.'); end if;
  perform app.stock_check_quantity(i, app.j_num(p, 'quantity'));
  if app.j_num(p, 'quantity') > app.issue_left(k.id) then perform app.fail('invalid_input', 'Only ' || app.qty_text(app.issue_left(k.id), i.unit) || ' are left with you.'); end if;
  if v_on > app.business_date() then perform app.fail('invalid_input', 'The date cannot be in the future.'); end if;
  perform app.stock_evidence(p_actor, v_doc, case when v_kind = 'client' then 'Attach the signed handover list.' when k.purpose = 'installation' and v_kind = 'use' then 'Attach a photo or record of where it was fitted.' end);
  if v_kind = 'waste' then perform app.require_fields(p, 'note'); end if;
  insert into public.stock_closings (issue_id, kind, quantity, activity, happened_on, document_id, note, reported_by) values (k.id, v_kind, app.j_num(p, 'quantity'), btrim(p ->> 'activity'), v_on, v_doc, app.j_text(p, 'note'), p_actor) returning * into c;
  perform app.stock_link(p_actor, v_doc, 'stock_batch', k.batch_id);
  v_who := coalesce((select pm_id from public.projects where id = k.project_id), (select custodian_id from public.stock_locations where id = k.location_id));
  perform app.notify(v_who, 'action', 'Used material is waiting for confirmation', i.name || ', ' || app.qty_text(c.quantity, i.unit), 'stock_issue', k.id, k.ref, 'confirm:' || c.id::text, 'stock-use:' || c.id::text);
  perform app.log_event(p_actor, 'S08.USE', 'stock_issue', k.id, k.ref, k.project_id, null, 'reported', null, app.j_text(p, 'note'), jsonb_build_object('kind', v_kind, 'quantity', c.quantity, 'activity', c.activity));
  return jsonb_build_object('closing_id', c.id, 'left', app.issue_left(k.id));
end $$;

create or replace function app.can_confirm_use(p_person uuid, k public.stock_issues)
returns boolean language sql stable security definer set search_path = '' as $$
  select case when k.project_id is not null then app.person_manages_project(p_person, k.project_id) or app.stock_role(p_person, 'REV', k.project_id) else app.stock_keeps(p_person, k.location_id) end
$$;

create or replace function app.op_issue_confirm(p_actor uuid, p jsonb)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare k public.stock_issues; c public.stock_closings; v_ok boolean := p ->> 'outcome' = 'accept';
begin
  perform app.require_fields(p, 'closing_id', 'outcome');
  select * into c from public.stock_closings where id = app.j_uuid(p, 'closing_id') for update;
  if not found or c.kind = 'return' then perform app.fail('not_found', 'This item is unavailable.'); end if;
  if c.state <> 'reported' then perform app.fail('invalid_transition', 'This report was already decided.'); end if;
  select * into k from public.stock_issues where id = c.issue_id;
  if c.reported_by = p_actor or not app.can_confirm_use(p_actor, k) then perform app.fail('forbidden', 'The project owner or a reviewer confirms the use, not the person who reported it.'); end if;
  if not v_ok then perform app.require_fields(p, 'note'); end if;
  update public.stock_closings set state = case when v_ok then 'accepted' else 'refused' end, decided_by = p_actor, decided_at = now(), decision_note = app.j_text(p, 'note') where id = c.id;
  if v_ok then
    -- S09: goods fitted without a numbered position stay on record as installed. The store balance is not touched again.
    perform app.stock_post(p_actor, k.batch_id, c.quantity, case when k.purpose = 'installation' and c.kind = 'use' then 'S09' else 'S08.USE' end, 'issued', null, k.id,
      case when c.kind = 'use' and k.purpose = 'installation' then 'installed' when c.kind = 'use' then 'used' else c.kind end, null, case when c.kind = 'use' and k.purpose = 'installation' then k.id end, k.project_id, 'stock_closing', c.id, null, c.document_id, c.activity);
  end if;
  perform app.close_inbox('stock_issue', k.id, 'confirm:' || c.id::text);
  if not v_ok then perform app.notify(c.reported_by, 'action', 'Your use report was not confirmed', p ->> 'note', 'stock_issue', k.id, k.ref, 'refused', 'stock-use-no:' || c.id::text); end if;
  perform app.log_event(p_actor, case when k.purpose = 'installation' and c.kind = 'use' then 'S09' else 'S08.CONFIRM' end, 'stock_issue', k.id, k.ref, k.project_id, 'reported', case when v_ok then 'accepted' else 'refused' end, null, app.j_text(p, 'note'), jsonb_build_object('quantity', c.quantity));
  return jsonb_build_object('closing_id', c.id, 'accepted', v_ok);
end $$;

create or replace function app.op_issue_return(p_actor uuid, p jsonb)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare k public.stock_issues; c public.stock_closings; l public.stock_locations; i public.stock_items;
begin
  perform app.require_fields(p, 'issue_id', 'quantity');
  select * into k from public.stock_issues where id = app.j_uuid(p, 'issue_id') for update;
  if not found then perform app.fail('not_found', 'This item is unavailable.'); end if;
  if not (k.holder_id is not distinct from p_actor or app.person_has_role(p_actor, 'MGT') or (k.project_id is not null and app.person_manages_project(p_actor, k.project_id))) then perform app.fail('forbidden', 'The holder starts the return. The project owner or management can do it when the holder is away.'); end if;
  select * into l from public.stock_locations where id = coalesce(app.j_uuid(p, 'location_id'), k.location_id) and is_active;
  if not found or (l.project_id is not null and l.project_id is distinct from k.project_id) then perform app.fail('invalid_input', 'Choose a store that can take these goods back.'); end if;
  select x.* into i from public.stock_items x join public.stock_batches b on b.item_id = x.id where b.id = k.batch_id;
  perform app.stock_check_quantity(i, app.j_num(p, 'quantity'));
  if app.j_num(p, 'quantity') > app.issue_left(k.id) then perform app.fail('invalid_input', 'Only ' || app.qty_text(app.issue_left(k.id), i.unit) || ' are left to return.'); end if;
  insert into public.stock_closings (issue_id, kind, quantity, happened_on, location_id, note, reported_by) values (k.id, 'return', app.j_num(p, 'quantity'), app.business_date(), l.id, app.j_text(p, 'note'), p_actor) returning * into c;
  perform app.notify(l.custodian_id, 'action', 'Goods are coming back. Check them', i.name || ', ' || app.qty_text(c.quantity, i.unit), 'stock_issue', k.id, k.ref, 'return:' || c.id::text, 'stock-return:' || c.id::text);
  perform app.log_event(p_actor, 'S10.REQUEST', 'stock_issue', k.id, k.ref, k.project_id, null, null, null, app.j_text(p, 'note'), jsonb_build_object('quantity', c.quantity, 'place', l.ref));
  return jsonb_build_object('closing_id', c.id);
end $$;

-- S10: custody ends for what the store really took back, and only for that.
create or replace function app.op_issue_accept(p_actor uuid, p jsonb)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare k public.stock_issues; c public.stock_closings; l public.stock_locations; i public.stock_items; b public.stock_batches; n public.stock_batches; v_good numeric := coalesce(app.j_num(p, 'good'), 0); v_poor numeric := coalesce(app.j_num(p, 'poor'), 0); v_missing text[] := app.stock_list(p, 'missing_parts'); v_into uuid; v_hold boolean;
begin
  perform app.require_fields(p, 'closing_id');
  select * into c from public.stock_closings where id = app.j_uuid(p, 'closing_id') for update;
  if not found or c.kind <> 'return' then perform app.fail('not_found', 'This item is unavailable.'); end if;
  if c.state <> 'reported' then perform app.fail('invalid_transition', 'This return was already checked.'); end if;
  select * into k from public.stock_issues where id = c.issue_id;
  l := app.stock_keeper(p_actor, c.location_id);
  if c.reported_by = p_actor or k.holder_id = p_actor then perform app.fail('forbidden', 'You cannot accept your own return. The other custodian does it.'); end if;
  select * into b from public.stock_batches where id = k.batch_id; select * into i from public.stock_items where id = b.item_id;
  if least(v_good, v_poor) < 0 or v_good + v_poor > c.quantity then perform app.fail('invalid_input', 'At most ' || app.num_text(c.quantity) || ' were announced.'); end if;
  if exists (select 1 from unnest(v_missing) x where not (x = any (i.parts))) then perform app.fail('invalid_input', 'Choose the missing parts from the parts list.'); end if;
  if v_good + v_poor < c.quantity or v_poor > 0 or cardinality(v_missing) > 0 then perform app.require_fields(p, 'note'); end if;
  -- an incomplete kit or a unit with an open repair never goes back to free stock
  v_hold := cardinality(v_missing) > 0 or exists (select 1 from public.stock_services where batch_id = b.id and state in ('open', 'back') and kind = 'repair');
  if v_hold then v_poor := v_poor + v_good; v_good := 0; end if;
  update public.stock_closings set state = case when v_good + v_poor > 0 then 'accepted' else 'refused' end, good_quantity = v_good, poor_quantity = v_poor, missing_parts = v_missing, decision_note = app.j_text(p, 'note'), decided_by = p_actor, decided_at = now() where id = c.id;
  if v_good + v_poor > 0 then
    v_into := b.id;
    -- what comes back from a reel is a piece of its own length. It is never added to another piece.
    if i.tracking = 'reel' and (v_good + v_poor < k.quantity or exists (select 1 from public.stock_balances where batch_id = b.id and quantity > 0 and link_id is distinct from k.id)) then
      if v_good > 0 and v_poor > 0 then perform app.fail('invalid_input', 'Return each piece on its own.'); end if;
      n := app.stock_new_batch(p_actor, i, 'piece', jsonb_build_object('parent_id', b.id, 'lot_no', b.lot_no, 'expires_on', b.expires_on, 'owner_kind', b.owner_kind, 'owner_name', b.owner_name, 'for_project_id', b.for_project_id, 'condition', p ->> 'note', 'bin', p ->> 'bin'));
      v_into := n.id;
      perform app.stock_post(p_actor, b.id, v_good + v_poor, 'S10', 'issued', null, k.id, 'split', null, null, k.project_id, 'stock_closing', c.id, null, null, n.ref);
      perform app.stock_post(p_actor, n.id, v_good + v_poor, 'S10', 'split', null, null, case when v_good > 0 then 'accepted' else 'quarantine' end, l.id, null, k.project_id, 'stock_closing', c.id, null, null, b.ref);
    else
      if v_good > 0 then perform app.stock_post(p_actor, b.id, v_good, 'S10', 'issued', null, k.id, 'accepted', l.id, null, k.project_id, 'stock_closing', c.id, null, null, app.j_text(p, 'note')); end if;
      if v_poor > 0 then perform app.stock_post(p_actor, b.id, v_poor, 'S10', 'issued', null, k.id, 'quarantine', l.id, null, k.project_id, 'stock_closing', c.id, null, null, app.j_text(p, 'note')); end if;
      update public.stock_batches set condition = coalesce(app.j_text(p, 'note'), condition), bin = coalesce(app.j_text(p, 'bin'), bin) where id = b.id;
      update public.stock_services set location_id = l.id where batch_id = b.id and state = 'open';
    end if;
  end if;
  if cardinality(v_missing) > 0 then
    perform app.stock_open_case(p_actor, 'missing_part', 'Missing from ' || i.name || ' (' || b.ref || '): ' || array_to_string(v_missing, ', '), p ->> 'note', b.id, l.id, k.id, k.project_id, null, k.holder_id);
  end if;
  if app.issue_out(k.id) = 0 and app.issue_out(k.id, 'transit') = 0 then
    perform app.cancel_timers('stock_issue', k.id); perform app.close_inbox('stock_issue', k.id);
    update public.stock_cases set state = 'closed', resolution = 'The goods came back.', closed_by = p_actor, closed_at = now() where link_id = k.id and kind = 'loss' and state = 'open';
  else perform app.close_inbox('stock_issue', k.id, 'return:' || c.id::text); end if;
  perform app.notify(k.holder_id, 'info', case when v_good + v_poor = c.quantity and cardinality(v_missing) = 0 then 'Your return was accepted' else 'Your return was only partly cleared' end, i.name, 'stock_issue', k.id, k.ref, 'returned', 'stock-returned:' || c.id::text);
  perform app.log_event(p_actor, 'S10', 'stock_issue', k.id, k.ref, k.project_id, null, null, null, app.j_text(p, 'note'), jsonb_build_object('good', v_good, 'on_hold', v_poor, 'missing_parts', to_jsonb(v_missing), 'still_out', app.issue_out(k.id)));
  return jsonb_build_object('closing_id', c.id, 'batch_id', v_into, 'still_out', app.issue_out(k.id));
end $$;

create or replace function app.op_issue_extend(p_actor uuid, p jsonb)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare k public.stock_issues; v date := app.j_date(p, 'extended_to');
begin
  perform app.require_fields(p, 'issue_id', 'extended_to', 'reason');
  select * into k from public.stock_issues where id = app.j_uuid(p, 'issue_id') for update;
  if not found then perform app.fail('not_found', 'This item is unavailable.'); end if;
  perform app.stock_keeper(p_actor, k.location_id);
  if v <= app.business_date() then perform app.fail('invalid_input', 'The new date must be in the future.'); end if;
  update public.stock_issues set extended_to = v where id = k.id returning * into k;
  perform app.issue_timer(k); perform app.close_inbox('stock_issue', k.id, 'due');
  perform app.log_event(p_actor, 'S08.EXTEND', 'stock_issue', k.id, k.ref, k.project_id, null, null, null, p ->> 'reason', jsonb_build_object('first_due', k.due_on, 'extended_to', v));
  return jsonb_build_object('issue_id', k.id);
end $$;

-- A report starts an investigation. It clears nothing and charges nobody.
create or replace function app.op_issue_loss(p_actor uuid, p jsonb)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare k public.stock_issues; i public.stock_items; b public.stock_batches; v uuid; v_qty numeric := app.j_num(p, 'quantity');
begin
  perform app.require_fields(p, 'issue_id', 'quantity', 'note');
  select * into k from public.stock_issues where id = app.j_uuid(p, 'issue_id') for update;
  if not found then perform app.fail('not_found', 'This item is unavailable.'); end if;
  if not (k.holder_id is not distinct from p_actor or app.stock_keeps(p_actor, k.location_id)) then perform app.fail('forbidden', 'The holder or the custodian reports a loss.'); end if;
  if v_qty is null or v_qty <= 0 or v_qty > app.issue_out(k.id) then perform app.fail('invalid_input', 'Only ' || app.num_text(app.issue_out(k.id)) || ' are with the holder.'); end if;
  if exists (select 1 from public.stock_cases where link_id = k.id and kind = 'loss' and state = 'open') then perform app.fail('duplicate', 'This loss is already being investigated.'); end if;
  select * into b from public.stock_batches where id = k.batch_id; select * into i from public.stock_items where id = b.item_id;
  v := app.stock_open_case(p_actor, 'loss', i.name || ' reported lost (' || b.ref || ')', p ->> 'note', b.id, k.location_id, k.id, k.project_id, v_qty, (select custodian_id from public.stock_locations where id = k.location_id));
  return jsonb_build_object('case_id', v);
end $$;

-- ---------------------------------------------------------------------------------------------
-- S08 Transfers between places
-- ---------------------------------------------------------------------------------------------
create or replace function app.transfer_check(t public.stock_transfers)
returns void language plpgsql stable security definer set search_path = '' as $$
declare x record; v numeric; v_why text; l public.stock_locations;
begin
  select * into l from public.stock_locations where id = t.to_location_id;
  for x in select n.*, b as batch, i.name, i.unit from public.stock_transfer_lines n join public.stock_batches b on b.id = n.batch_id join public.stock_items i on i.id = b.item_id where n.transfer_id = t.id loop
    v_why := app.stock_hold_reason(x.batch, coalesce(l.project_id, (x.batch).for_project_id), false);
    if v_why is not null then perform app.fail('policy_hold', x.name || ' cannot be moved. ' || v_why || '.'); end if;
    v := case when x.reservation_id is not null then (select open_quantity from public.stock_reservations where id = x.reservation_id) else app.stock_batch_free(x.batch_id, t.from_location_id) + case when t.state = 'authorized' then x.quantity else 0 end end;
    if x.quantity > v or x.quantity > app.stock_balance(x.batch_id, 'accepted', t.from_location_id) then perform app.fail('policy_hold', 'Only ' || app.qty_text(greatest(v, 0), x.unit) || ' of ' || x.name || ' can leave that place.'); end if;
  end loop;
end $$;

create or replace function app.op_transfer_request(p_actor uuid, p jsonb)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare a public.stock_locations; z public.stock_locations; t public.stock_transfers; x jsonb; b public.stock_batches; i public.stock_items; r public.stock_reservations; d public.stock_demands; v_from_pm uuid; v_to_pm uuid; v_gates jsonb := '[]'::jsonb; v_req uuid;
begin
  perform app.require_fields(p, 'from_location_id', 'to_location_id', 'reason', 'expected_on', 'lines');
  select * into a from public.stock_locations where id = app.j_uuid(p, 'from_location_id') and is_active; select * into z from public.stock_locations where id = app.j_uuid(p, 'to_location_id') and is_active;
  if a.id is null or z.id is null or a.id = z.id then perform app.fail('invalid_input', 'Choose two different places.'); end if;
  if not (app.stock_keeps(p_actor, a.id) or app.stock_keeps(p_actor, z.id) or (z.project_id is not null and app.person_works_on(p_actor, z.project_id)) or (a.project_id is not null and app.person_manages_project(p_actor, a.project_id))) then
    perform app.fail('forbidden', 'A custodian of either place, or someone working on the receiving project, asks for a transfer.');
  end if;
  if app.j_date(p, 'expected_on') < app.business_date() then perform app.fail('invalid_input', 'The arrival date is in the past.'); end if;
  if z.project_id is not null then perform app.eng_project(z.project_id); end if;
  if app.j_uuid(p, 'reservation_id') is not null then
    select * into r from public.stock_reservations where id = app.j_uuid(p, 'reservation_id'); select * into d from public.stock_demands where id = r.demand_id;
    if r.id is null or r.location_id <> a.id or d.project_id is distinct from z.project_id then perform app.fail('invalid_input', 'The reservation is for another place or project.'); end if;
  end if;
  insert into public.stock_transfers (ref, from_location_id, to_location_id, reason, expected_on, contact, requested_by) values (app.next_ref('stock_transfer', 'LC-TRF', 5), a.id, z.id, btrim(p ->> 'reason'), app.j_date(p, 'expected_on'), app.j_text(p, 'contact'), p_actor) returning * into t;
  for x in select value from jsonb_array_elements(p -> 'lines') loop
    if app.j_uuid(x, 'batch_id') is null and app.j_num(x, 'quantity') is null then continue; end if;
    select * into b from public.stock_batches where id = app.j_uuid(x, 'batch_id');
    if not found then perform app.fail('invalid_input', 'Choose the goods on each line.'); end if;
    select * into i from public.stock_items where id = b.item_id for update;
    perform app.stock_check_quantity(i, app.j_num(x, 'quantity'));
    if r.id is not null and (r.item_id <> i.id or (r.batch_id is not null and r.batch_id <> b.id)) then perform app.fail('invalid_input', 'The reservation is for other goods.'); end if;
    if exists (select 1 from public.stock_transfer_lines where transfer_id = t.id and batch_id = b.id) then perform app.fail('duplicate', b.ref || ' is listed twice.'); end if;
    insert into public.stock_transfer_lines (transfer_id, batch_id, reservation_id, quantity) values (t.id, b.id, r.id, app.j_num(x, 'quantity'));
  end loop;
  if not exists (select 1 from public.stock_transfer_lines where transfer_id = t.id) then perform app.fail('missing_fields', 'List the goods to move.'); end if;
  if r.id is not null and (select sum(quantity) from public.stock_transfer_lines where transfer_id = t.id) > r.open_quantity then perform app.fail('policy_hold', 'Only ' || app.num_text(r.open_quantity) || ' are still reserved.'); end if;
  perform app.transfer_check(t);
  -- the project that gives up goods agrees, the project that takes them agrees, and FIN sees a change of cost
  if a.project_id is distinct from z.project_id then
    select pm_id into v_from_pm from public.projects where id = a.project_id; select pm_id into v_to_pm from public.projects where id = z.project_id;
    if v_from_pm is not null and v_from_pm <> p_actor then v_gates := v_gates || jsonb_build_object('requirement', 'PM', 'slot', 1, 'designated', v_from_pm, 'label', 'Release by the sending project'); end if;
    if v_to_pm is not null and v_to_pm <> p_actor and v_to_pm is distinct from v_from_pm then v_gates := v_gates || jsonb_build_object('requirement', 'PM', 'slot', 2, 'designated', v_to_pm, 'label', 'Need of the receiving project'); end if;
    if a.project_id is not null and z.project_id is not null then v_gates := v_gates || jsonb_build_object('requirement', 'FIN', 'label', 'Change of project cost'); end if;
  end if;
  if jsonb_array_length(v_gates) > 0 then
    v_req := app.open_approval(p_actor, 'S08', 'stock_transfer', t.id, t.ref, 1, coalesce(a.project_id, z.project_id), 'Transfer from ' || a.name || ' to ' || z.name, jsonb_build_object('reason', t.reason), v_gates);
  else perform app.transfer_authorize(t.id, p_actor); end if;
  perform app.log_event(p_actor, 'S08.TRANSFER', 'stock_transfer', t.id, t.ref, coalesce(z.project_id, a.project_id), null, (select state from public.stock_transfers where id = t.id), null, t.reason);
  return jsonb_build_object('transfer_id', t.id, 'ref', t.ref, 'request_id', v_req);
end $$;

create or replace function app.transfer_authorize(p_transfer uuid, p_actor uuid)
returns void language plpgsql security definer set search_path = '' as $$
declare t public.stock_transfers; a public.stock_locations;
begin
  select * into t from public.stock_transfers where id = p_transfer for update;
  perform 1 from public.stock_items where id in (select b.item_id from public.stock_transfer_lines n join public.stock_batches b on b.id = n.batch_id where n.transfer_id = t.id) order by id for update;
  perform app.transfer_check(t);
  update public.stock_transfers set state = 'authorized' where id = t.id;
  select * into a from public.stock_locations where id = t.from_location_id;
  if a.custodian_id <> p_actor then perform app.notify(a.custodian_id, 'action', 'A transfer is ready to send', t.reason, 'stock_transfer', t.id, t.ref, 'send', 'stock-send:' || t.id::text, t.expected_on::timestamptz); end if;
end $$;

create or replace function app.op_transfer_send(p_actor uuid, p jsonb)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare t public.stock_transfers; a public.stock_locations; z public.stock_locations; x public.stock_transfer_lines; v_doc uuid := app.j_uuid(p, 'document_id'); v_who uuid;
begin
  perform app.require_fields(p, 'transfer_id', 'contact', 'condition');
  select * into t from public.stock_transfers where id = app.j_uuid(p, 'transfer_id') for update;
  if not found then perform app.fail('not_found', 'This item is unavailable.'); end if;
  a := app.stock_keeper(p_actor, t.from_location_id); select * into z from public.stock_locations where id = t.to_location_id;
  if t.state <> 'authorized' then perform app.fail('invalid_transition', case t.state when 'requested' then 'The projects have not agreed yet.' else 'This transfer already left or was cancelled.' end); end if;
  perform app.stock_evidence(p_actor, v_doc, app.stock_late(app.j_ts(p, 'occurred_at'))); perform app.transfer_check(t);
  for x in select * from public.stock_transfer_lines where transfer_id = t.id loop
    perform app.stock_post(p_actor, x.batch_id, x.quantity, 'S08', 'accepted', a.id, null, 'transit', null, t.id, a.project_id, 'stock_transfer', t.id, app.j_ts(p, 'occurred_at'), v_doc, p ->> 'condition');
    if x.reservation_id is not null then update public.stock_reservations set open_quantity = open_quantity - x.quantity where id = x.reservation_id; end if;
  end loop;
  update public.stock_transfers set state = 'sent', contact = btrim(p ->> 'contact'), dispatch_note = btrim(p ->> 'condition'), document_id = v_doc, sent_by = p_actor, sent_at = coalesce(app.j_ts(p, 'occurred_at'), now()) where id = t.id;
  perform app.stock_link(p_actor, v_doc, 'stock_transfer', t.id);
  perform app.close_inbox('stock_transfer', t.id, 'send');
  foreach v_who in array array_remove(array[z.custodian_id, z.backup_id], null) loop
    if v_who <> p_actor then perform app.notify(v_who, 'action', 'Goods are on the way to you', a.name || ' to ' || z.name, 'stock_transfer', t.id, t.ref, 'receive', 'stock-arrive:' || t.id::text || ':' || v_who::text, t.expected_on::timestamptz); end if;
  end loop;
  perform app.set_timer('stock_transfer', t.id, 'arrival', 'overdue', (t.expected_on::timestamp + interval '32 hours') at time zone 'Africa/Addis_Ababa');
  perform app.log_event(p_actor, 'S08', 'stock_transfer', t.id, t.ref, a.project_id, 'authorized', 'sent', null, p ->> 'condition', jsonb_build_object('contact', p ->> 'contact'));
  return jsonb_build_object('transfer_id', t.id, 'state', 'sent');
end $$;

create or replace function app.transfer_settle(p_transfer uuid, p_actor uuid)
returns numeric language plpgsql security definer set search_path = '' as $$
declare v numeric; t public.stock_transfers;
begin
  v := app.issue_out(p_transfer, 'transit');
  if v = 0 then
    update public.stock_transfers set state = 'closed', closed_at = now() where id = p_transfer and state = 'sent' returning * into t;
    update public.stock_cases set state = 'closed', resolution = 'Every unit now has a confirmed place.', closed_by = p_actor, closed_at = now() where link_id = p_transfer and kind = 'missing' and state = 'open';
    perform app.cancel_timers('stock_transfer', p_transfer); perform app.close_inbox('stock_transfer', p_transfer);
    if t.id is not null then perform app.log_event(p_actor, 'S08.CLOSE', 'stock_transfer', t.id, t.ref, null, 'sent', 'closed'); end if;
  end if;
  return v;
end $$;

create or replace function app.op_transfer_receive(p_actor uuid, p jsonb)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare t public.stock_transfers; z public.stock_locations; x jsonb; n public.stock_transfer_lines; b public.stock_batches; i public.stock_items; r public.stock_reservations; v_good numeric; v_bad numeric; v_any numeric := 0; v_left numeric;
begin
  perform app.require_fields(p, 'transfer_id', 'lines');
  select * into t from public.stock_transfers where id = app.j_uuid(p, 'transfer_id') for update;
  if not found then perform app.fail('not_found', 'This item is unavailable.'); end if;
  if t.state <> 'sent' then perform app.fail('invalid_transition', case when t.state = 'closed' then 'Everything on this transfer is already settled.' else 'These goods have not left yet.' end); end if;
  z := app.stock_keeper(p_actor, t.to_location_id);
  if t.sent_by = p_actor then perform app.fail('forbidden', 'You sent these goods. The other custodian of ' || z.name || ' confirms the arrival.'); end if;
  for x in select value from jsonb_array_elements(p -> 'lines') loop
    v_good := coalesce(app.j_num(x, 'good'), 0); v_bad := coalesce(app.j_num(x, 'damaged'), 0);
    if v_good = 0 and v_bad = 0 then continue; end if;
    select * into n from public.stock_transfer_lines where id = app.j_uuid(x, 'line_id') and transfer_id = t.id for update;
    if not found then perform app.fail('invalid_input', 'This line is not part of the transfer.'); end if;
    select * into b from public.stock_batches where id = n.batch_id; select * into i from public.stock_items where id = b.item_id;
    if least(v_good, v_bad) < 0 or v_good + v_bad > n.quantity - n.good - n.damaged - n.returned - n.written_off then perform app.fail('stale_version', b.ref || ': only ' || app.num_text(n.quantity - n.good - n.damaged - n.returned - n.written_off) || ' are still on the way.'); end if;
    v_any := v_any + v_good + v_bad;
    if v_good > 0 then perform app.stock_post(p_actor, b.id, v_good, 'S08.RECEIVE', 'transit', null, t.id, 'accepted', z.id, null, z.project_id, 'stock_transfer', t.id, app.j_ts(p, 'occurred_at'), null, app.j_text(p, 'note')); end if;
    if v_bad > 0 then
      perform app.require_fields(p, 'note');
      perform app.stock_post(p_actor, b.id, v_bad, 'S08.RECEIVE', 'transit', null, t.id, 'quarantine', z.id, null, z.project_id, 'stock_transfer', t.id, app.j_ts(p, 'occurred_at'), null, p ->> 'note');
      update public.stock_batches set condition = btrim(p ->> 'note') where id = b.id;
      perform app.stock_open_case(p_actor, 'damage', app.qty_text(v_bad, i.unit) || ' of ' || i.name || ' arrived damaged (' || b.ref || ')', p ->> 'note', b.id, z.id, t.id, z.project_id, v_bad, z.custodian_id);
    end if;
    update public.stock_transfer_lines set good = good + v_good, damaged = damaged + v_bad where id = n.id;
    if n.reservation_id is not null and v_good > 0 then                   -- the claim travels with the goods
      select * into r from public.stock_reservations where id = n.reservation_id;
      insert into public.stock_reservations (demand_id, item_id, location_id, batch_id, quantity, open_quantity, confirmed_by) values (r.demand_id, r.item_id, z.id, r.batch_id, v_good, v_good, p_actor);
    end if;
    if n.reservation_id is not null then perform app.demand_refresh((select demand_id from public.stock_reservations where id = n.reservation_id)); end if;
  end loop;
  if v_any = 0 then perform app.fail('invalid_input', 'State what arrived.'); end if;
  v_left := app.transfer_settle(t.id, p_actor);
  if v_left > 0 and not exists (select 1 from public.stock_cases where link_id = t.id and kind = 'missing' and state = 'open') then
    perform app.stock_open_case(p_actor, 'missing', app.num_text(v_left) || ' unit(s) of ' || t.ref || ' did not arrive', app.j_text(p, 'note'), case when (select count(*) from public.stock_balances where link_id = t.id and quantity > 0) = 1 then (select batch_id from public.stock_balances where link_id = t.id and quantity > 0) end, t.from_location_id, t.id, z.project_id, v_left, t.sent_by);
  end if;
  perform app.log_event(p_actor, 'S08.RECEIVE', 'stock_transfer', t.id, t.ref, z.project_id, null, null, null, app.j_text(p, 'note'), jsonb_build_object('received', v_any, 'still_in_transit', v_left));
  return jsonb_build_object('transfer_id', t.id, 'received', v_any, 'in_transit', v_left);
end $$;

create or replace function app.op_transfer_recover(p_actor uuid, p jsonb)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare t public.stock_transfers; n public.stock_transfer_lines; v_qty numeric := app.j_num(p, 'quantity');
begin
  perform app.require_fields(p, 'line_id', 'quantity', 'note');
  select * into n from public.stock_transfer_lines where id = app.j_uuid(p, 'line_id') for update;
  select * into t from public.stock_transfers where id = n.transfer_id for update;
  if t.id is null then perform app.fail('not_found', 'This item is unavailable.'); end if;
  perform app.stock_keeper(p_actor, t.from_location_id);
  if t.state <> 'sent' or v_qty > n.quantity - n.good - n.damaged - n.returned - n.written_off then perform app.fail('invalid_input', 'Fewer units than this are still on the way.'); end if;
  perform app.stock_post(p_actor, n.batch_id, v_qty, 'S08.BACK', 'transit', null, t.id, 'quarantine', t.from_location_id, null, (select project_id from public.stock_locations where id = t.from_location_id), 'stock_transfer', t.id, null, null, p ->> 'note');
  update public.stock_transfer_lines set returned = returned + v_qty where id = n.id;
  perform app.log_event(p_actor, 'S08.BACK', 'stock_transfer', t.id, t.ref, null, null, null, null, p ->> 'note', jsonb_build_object('quantity', v_qty));
  if n.reservation_id is not null then perform app.demand_refresh((select demand_id from public.stock_reservations where id = n.reservation_id)); end if;
  return jsonb_build_object('transfer_id', t.id, 'in_transit', app.transfer_settle(t.id, p_actor));
end $$;

create or replace function app.op_transfer_cancel(p_actor uuid, p jsonb)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare t public.stock_transfers;
begin
  perform app.require_fields(p, 'transfer_id', 'reason');
  select * into t from public.stock_transfers where id = app.j_uuid(p, 'transfer_id') for update;
  if not found then perform app.fail('not_found', 'This item is unavailable.'); end if;
  if t.state not in ('requested', 'authorized') then perform app.fail('invalid_transition', 'The goods already left. Record where each unit went instead.'); end if;
  if not (t.requested_by is not distinct from p_actor or app.stock_keeps(p_actor, t.from_location_id)) then perform app.fail('forbidden', 'The requester or the sending custodian cancels a transfer.'); end if;
  update public.stock_transfers set state = 'cancelled', close_reason = btrim(p ->> 'reason'), closed_at = now() where id = t.id;
  perform app.close_approvals('stock_transfer', t.id, null, 'cancelled', p ->> 'reason'); perform app.close_inbox('stock_transfer', t.id);
  perform app.log_event(p_actor, 'S08.CANCEL', 'stock_transfer', t.id, t.ref, null, t.state, 'cancelled', null, p ->> 'reason');
  return jsonb_build_object('transfer_id', t.id);
end $$;
