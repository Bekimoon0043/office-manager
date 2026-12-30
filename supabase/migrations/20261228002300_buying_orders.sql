-- Volume 06, part 2: request, stock check, sourcing, offers, award, order, change (PR01 to PR10).

-- ---------------------------------------------------------------------------------------------
-- Suppliers, payment details (F13), budget lines
-- ---------------------------------------------------------------------------------------------
create or replace function app.op_supplier_save(p_actor uuid, p jsonb)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare s public.buy_suppliers; v_id uuid := app.j_uuid(p, 'supplier_id'); v_party uuid; v_name text; v_rel uuid := app.j_uuid(p, 'related_to');
begin
  if not (app.stock_role(p_actor, 'ACC') or app.is_authority_holder(p_actor, 'FIN')) then perform app.fail('forbidden', 'An accountant or the financial approver keeps the supplier file.'); end if;
  perform app.require_fields(p, 'legal_name', 'kind');
  v_name := btrim(p ->> 'legal_name');
  if v_rel is not null then
    select coalesce(related_to, id) into v_rel from public.buy_suppliers where id = v_rel;
    if v_rel is null or v_rel = v_id then perform app.fail('invalid_input', 'Choose the other company of the same group.'); end if;
  end if;
  if v_id is null then
    if exists (select 1 from public.buy_suppliers x where app.normalize(v_name) in (app.normalize(x.legal_name), app.normalize(x.trading_name))) then perform app.fail('duplicate', 'This supplier is already in the file.'); end if;
    select id into v_party from public.parties where normalized_name = app.normalize(v_name) and not exists (select 1 from public.buy_suppliers b where b.party_id = parties.id) limit 1;
    if v_party is null then insert into public.parties (kind, name, normalized_name, contact, created_by) values ('supplier', v_name, coalesce(app.normalize(v_name), lower(v_name)), app.j_text(p, 'contact'), p_actor) returning id into v_party; end if;
    insert into public.buy_suppliers (ref, party_id, legal_name, trading_name, original_name, kind, country, contact, products, warranty_note, related_to, created_by)
    values (app.next_ref('buy_supplier', 'LC-SPL', 4), v_party, v_name, app.j_text(p, 'trading_name'), app.j_text(p, 'original_name'), p ->> 'kind', app.j_text(p, 'country'), app.j_text(p, 'contact'), app.j_text(p, 'products'), app.j_text(p, 'warranty_note'), v_rel, p_actor) returning * into s;
  else
    update public.buy_suppliers set legal_name = v_name, trading_name = app.j_text(p, 'trading_name'), original_name = app.j_text(p, 'original_name'), kind = p ->> 'kind', country = app.j_text(p, 'country'), contact = app.j_text(p, 'contact'),
      products = app.j_text(p, 'products'), warranty_note = app.j_text(p, 'warranty_note'), related_to = v_rel, is_active = app.j_bool(p, 'is_active', true) where id = v_id returning * into s;
    if not found then perform app.fail('not_found', 'This item is unavailable.'); end if;
  end if;
  perform app.log_event(p_actor, 'SUPPLIER.SAVE', 'buy_supplier', s.id, s.ref, null, null, null, null, null, jsonb_build_object('name', s.legal_name, 'contact', s.contact, 'active', s.is_active));
  return jsonb_build_object('supplier_id', s.id, 'ref', s.ref);
end $$;

-- A changed bank detail, from any source, stops every live instruction to that supplier.
create or replace function app.payee_freeze(p_actor uuid, p_supplier uuid, p_reason text)
returns void language plpgsql security definer set search_path = '' as $$
declare y record; v_who uuid; s public.buy_suppliers;
begin
  update public.buy_suppliers set payee_hold = p_reason where id = p_supplier returning * into s;
  for y in update public.buy_payments set state = 'held', hold_reason = p_reason where supplier_id = p_supplier and state in ('approved', 'review') returning id, ref, project_id loop
    perform app.close_approvals('buy_payment', y.id, 'F08', 'invalidated', p_reason);
    perform app.log_event(p_actor, 'F13.HOLD', 'buy_payment', y.id, y.ref, y.project_id, null, 'held', null, p_reason);
  end loop;
  for v_who in select app.people_with_role('ACC') union select r.holder_id from app.resolve_authority('FIN', null) r where r.status = 'ok' loop
    perform app.notify(v_who, 'alert', 'Payments to a supplier are stopped', app.buy_supplier_name(p_supplier) || ': the payment details must be checked again', 'buy_supplier', s.id, s.ref, 'payee', 'buy-freeze:' || gen_random_uuid()::text);
  end loop;
  perform app.log_event(p_actor, 'F13.FREEZE', 'buy_supplier', s.id, s.ref, null, null, null, null, p_reason);
end $$;

create or replace function app.op_payee_submit(p_actor uuid, p jsonb)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare s public.buy_suppliers; y public.buy_payees; v_doc uuid := app.j_uuid(p, 'document_id'); v_id uuid;
begin
  perform app.buy_accountant(p_actor, null);
  perform app.require_fields(p, 'supplier_id', 'beneficiary', 'bank', 'account', 'currency', 'confirmed_with');
  select * into s from public.buy_suppliers where id = app.j_uuid(p, 'supplier_id') for update;
  if not found then perform app.fail('not_found', 'This item is unavailable.'); end if;
  if exists (select 1 from public.buy_payees where supplier_id = s.id and state = 'review') then perform app.fail('invalid_transition', 'New payment details are already being checked.'); end if;
  perform app.stock_evidence(p_actor, v_doc, 'Attach the record of the independent confirmation.');
  insert into public.buy_payees (supplier_id, version, beneficiary, bank, account, currency, confirmed_with, document_id, created_by)
  values (s.id, (select coalesce(max(version), 0) + 1 from public.buy_payees where supplier_id = s.id), btrim(p ->> 'beneficiary'), btrim(p ->> 'bank'), btrim(p ->> 'account'), upper(btrim(p ->> 'currency')), btrim(p ->> 'confirmed_with'), v_doc, p_actor) returning * into y;
  perform app.stock_link(p_actor, v_doc, 'buy_payee', y.id);
  if exists (select 1 from public.buy_payees where supplier_id = s.id and state = 'verified') then perform app.payee_freeze(p_actor, s.id, 'The supplier''s payment details are changing.'); end if;
  v_id := app.open_approval(p_actor, 'F13', 'buy_payee', y.id, s.ref, y.version, null, 'Payment details of ' || app.buy_supplier_name(s.id), jsonb_build_object('Supplier', s.legal_name, 'Beneficiary', y.beneficiary, 'Bank', y.bank, 'Account', y.account, 'Currency', y.currency, 'Confirmed with', y.confirmed_with, 'Known contact', coalesce(s.contact, 'Not on file'), 'Earlier details', coalesce((select beneficiary || ', ' || bank || ', ' || account from public.buy_payees where supplier_id = s.id and state = 'verified'), 'None')),
    '[{"requirement":"FIN","label":"Financial approver"},{"requirement":"REV","label":"Independent reviewer"}]'::jsonb);
  return jsonb_build_object('payee_id', y.id, 'request_id', v_id);
end $$;

create or replace function app.op_budget_save(p_actor uuid, p jsonb)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare b public.buy_budgets; pr public.projects; v_id uuid := app.j_uuid(p, 'budget_id'); v_project uuid := app.j_uuid(p, 'project_id'); v_kind text; v numeric := app.j_num(p, 'amount'); v_left numeric; v_doc uuid := app.j_uuid(p, 'document_id');
begin
  perform app.require_fields(p, 'amount', 'reason');
  if v < 0 then perform app.fail('invalid_input', 'The amount cannot be negative.'); end if;
  if v_id is not null then
    select * into b from public.buy_budgets where id = v_id for update;
    if not found then perform app.fail('not_found', 'This item is unavailable.'); end if;
    v_project := b.project_id;
  end if;
  if not app.is_authority_holder(p_actor, 'FIN', v_project) then perform app.fail('forbidden', 'The financial approver of this work sets a budget line.'); end if;
  perform app.stock_evidence(p_actor, v_doc);
  if v_project is not null then
    pr := app.eng_project(v_project);
    v_kind := case when pr.stage in ('pursuit', 'submitted', 'awarded') then 'pursuit' else 'project' end;
  else v_kind := 'office'; end if;
  if coalesce(b.kind, v_kind) = 'pursuit' then
    select c.pursuit_allowance - coalesce((select sum(amount) from public.buy_budgets x where x.project_id = v_project and x.kind = 'pursuit' and x.id is distinct from v_id), 0) into v_left from public.project_commercials c where c.project_id = v_project;
    if v_left is null or v > v_left then perform app.fail('policy_hold', case when v_left is null then 'This project has no approved proposal allowance, so nothing can be bought for it yet.' else 'Only ' || app.num_text(greatest(v_left, 0)) || ' of the approved proposal allowance is left.' end); end if;
  end if;
  if v_id is null then
    perform app.require_fields(p, 'name', 'currency', 'tax_basis');
    if v_kind = 'pursuit' and upper(p ->> 'currency') is distinct from (select currency from public.project_commercials where project_id = v_project) then perform app.fail('invalid_input', 'Use the currency of the approved proposal allowance.'); end if;
    insert into public.buy_budgets (ref, project_id, package_id, name, kind, currency, tax_basis, amount, created_by)
    values (app.next_ref('buy_budget', 'LC-BUD', 4), v_project, app.eng_package(app.j_uuid(p, 'package_id'), v_project), btrim(p ->> 'name'), v_kind, upper(btrim(p ->> 'currency')), p ->> 'tax_basis', v, p_actor) returning * into b;
  else
    if v < (app.budget_figures(b.id) ->> 'exposure')::numeric then perform app.fail('policy_hold', 'More than this is already committed on the line.'); end if;
    update public.buy_budgets set amount = v, version = version + 1, state = case when app.j_bool(p, 'closed', false) then 'closed' else 'active' end where id = b.id returning * into b;
  end if;
  insert into public.buy_budget_versions (budget_id, version, amount, reason, document_id, set_by) values (b.id, b.version, b.amount, btrim(p ->> 'reason'), v_doc, p_actor);
  perform app.stock_link(p_actor, v_doc, 'buy_budget', b.id);
  perform app.log_event(p_actor, 'BUDGET.SET', 'buy_budget', b.id, b.ref, b.project_id, null, b.state, b.version, p ->> 'reason', jsonb_build_object('name', b.name));
  return jsonb_build_object('budget_id', b.id, 'ref', b.ref);
end $$;

-- ---------------------------------------------------------------------------------------------
-- PR01 Request (F01) and PR03 Technical need (F02)
-- ---------------------------------------------------------------------------------------------
create or replace function app.request_edit(p_actor uuid, p_id uuid)
returns public.buy_requests language plpgsql security definer set search_path = '' as $$
declare q public.buy_requests;
begin
  select * into q from public.buy_requests where id = p_id for update;
  if not found or not (q.requester_id is not distinct from p_actor or app.buy_team(p_actor, q.project_id)) then perform app.fail('not_found', 'This item is unavailable.'); end if;
  if q.requester_id is distinct from p_actor then perform app.fail('forbidden', 'Only ' || app.person_name(q.requester_id) || ' changes this request.'); end if;
  return q;
end $$;

create or replace function app.need_write(p_actor uuid, q public.buy_requests, p jsonb)
returns public.buy_needs language plpgsql security definer set search_path = '' as $$
declare n public.buy_needs; o public.buy_needs; i public.stock_items; v_id uuid := app.j_uuid(p, 'need_id'); v_kind text := coalesce(app.j_text(p, 'kind'), 'goods'); v_tech boolean; v_doc uuid := app.j_uuid(p, 'spec_document_id'); v_unit text; v_name text; v_spec text; v_budget uuid := app.j_uuid(p, 'budget_id'); v_qty numeric := app.j_num(p, 'quantity');
begin
  if v_id is not null then
    select * into o from public.buy_needs where id = v_id and request_id = q.id for update;
    if not found then perform app.fail('not_found', 'This item is unavailable.'); end if;
    if o.state not in ('draft', 'returned', 'cleared') then perform app.fail('invalid_transition', 'This line cannot be changed now.'); end if;
    if exists (select 1 from public.buy_round_lines l join public.buy_rounds z on z.id = l.round_id where l.need_id = o.id and z.state in ('review', 'open'))
       or exists (select 1 from public.buy_allocations a join public.buy_order_lines l on l.id = a.line_id join public.buy_orders z on z.id = l.order_id where a.need_id = o.id and a.quantity > 0 and z.state not in ('cancelled', 'returned')) then
      perform app.fail('policy_hold', 'Offers or an order already use this line. Ask for another line, or stop the sourcing first.');
    end if;
  end if;
  perform app.require_fields(p, 'quantity', 'needed_on');
  if app.j_uuid(p, 'item_id') is not null then
    select * into i from public.stock_items where id = app.j_uuid(p, 'item_id') and state in ('active', 'provisional', 'review');
    if not found then perform app.fail('invalid_input', 'Choose an item in use.'); end if;
    v_kind := 'goods'; perform app.stock_check_quantity(i, v_qty);
  end if;
  v_name := coalesce(app.j_text(p, 'description'), i.name || coalesce(' ' || i.model, '')); v_spec := coalesce(app.j_text(p, 'specification'), i.specification); v_unit := coalesce(i.unit, app.j_text(p, 'unit'));
  if v_name is null or v_spec is null or v_unit is null then perform app.fail('missing_fields', 'Describe the item: name, specification and unit.'); end if;
  if v_qty <= 0 then perform app.fail('invalid_input', 'The quantity must be greater than zero.'); end if;
  v_tech := coalesce(i.technical, false) or app.j_bool(p, 'technical', i.id is null);
  if not v_tech and coalesce(app.j_text(p, 'routine_reason'), case when i.state = 'active' then 'The item list marks it as a routine item.' end) is null then perform app.fail('missing_fields', 'Say why this needs no technical check.'); end if;
  if v_budget is not null and not exists (select 1 from public.buy_budgets where id = v_budget and state = 'active' and project_id is not distinct from q.project_id) then perform app.fail('invalid_input', 'Choose a budget line of the same project or cost centre.'); end if;
  perform app.eng_package(app.j_uuid(p, 'package_id'), q.project_id);
  if v_doc is not null then perform app.stock_evidence(p_actor, v_doc); end if;
  if v_id is null then
    insert into public.buy_needs (ref, request_id, project_id, description, specification, quantity, unit, needed_on, technical, routine_reason) values (app.next_ref('buy_need', 'LC-NEED', 5), q.id, q.project_id, v_name, v_spec, v_qty, v_unit, app.j_date(p, 'needed_on'), true, null) returning * into n;
  else n := o; end if;
  update public.buy_needs set package_id = app.j_uuid(p, 'package_id'), budget_id = coalesce(v_budget, case when package_id is not distinct from app.j_uuid(p, 'package_id') then budget_id end), kind = v_kind, item_id = i.id, description = v_name, specification = v_spec, spec_document_id = v_doc,
      spec_revision_id = (select current_revision_id from public.documents where id = v_doc), quantity = v_qty, unit = v_unit, boq_ref = app.j_text(p, 'boq_ref'), boq_quantity = app.j_num(p, 'boq_quantity'), beyond_reason = app.j_text(p, 'beyond_reason'), needed_on = app.j_date(p, 'needed_on'), latest_on = app.j_date(p, 'latest_on'),
      lead_days = app.j_num(p, 'lead_days')::int, priority = coalesce(app.j_text(p, 'priority'), 'normal'), delay_effect = app.j_text(p, 'delay_effect'), est_amount = app.j_num(p, 'est_amount'), est_currency = upper(app.j_text(p, 'est_currency')), suggested = app.j_text(p, 'suggested'), sole_reason = app.j_text(p, 'sole_reason'),
      overlap_reason = app.j_text(p, 'overlap_reason'), technical = v_tech, routine_reason = case when not v_tech then coalesce(app.j_text(p, 'routine_reason'), 'The item list marks it as a routine item.') end, state = 'draft', version = case when v_id is null then 1 else version + 1 end where id = n.id returning * into n;
  perform app.stock_link(p_actor, v_doc, 'buy_need', n.id);
  if n.demand_id is not null and i.id is distinct from o.item_id then
    if app.demand_covered(n.demand_id) > 0 then perform app.fail('policy_hold', 'Stock is reserved for this line. Release it before choosing another item.'); end if;
    update public.stock_demands set state = 'cancelled', close_reason = 'The request changed to another item.' where id = n.demand_id;
    update public.buy_needs set demand_id = null where id = n.id returning * into n;
  end if;
  return n;
end $$;

create or replace function app.op_request_save(p_actor uuid, p jsonb)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare q public.buy_requests; n public.buy_needs; v_id uuid := app.j_uuid(p, 'request_id'); v_project uuid := app.j_uuid(p, 'project_id'); l public.stock_locations;
begin
  perform app.require_fields(p, 'title', 'purpose');
  if v_id is not null then q := app.request_edit(p_actor, v_id); v_project := q.project_id;
  elsif v_project is not null then
    perform app.eng_project(v_project);
    if not (app.person_works_on(p_actor, v_project) or app.buy_team(p_actor, v_project)) then perform app.fail('forbidden', 'You do not work on this project.'); end if;
  end if;
  if app.j_uuid(p, 'location_id') is not null then
    select * into l from public.stock_locations where id = app.j_uuid(p, 'location_id') and is_active;
    if not found or (l.project_id is not null and l.project_id is distinct from v_project) then perform app.fail('invalid_input', 'Choose the store, or a place of this project.'); end if;
  end if;
  if app.j_uuid(p, 'receiver_id') is not null then perform app.eng_person(app.j_uuid(p, 'receiver_id'), 'receiver'); end if;
  if app.j_uuid(p, 'alternate_id') is not null then perform app.eng_person(app.j_uuid(p, 'alternate_id'), 'second receiver'); end if;
  if v_id is null then insert into public.buy_requests (ref, title, purpose, project_id, requester_id) values (app.next_ref('buy_request', 'LC-PR', 5), btrim(p ->> 'title'), btrim(p ->> 'purpose'), v_project, p_actor) returning * into q; end if;
  update public.buy_requests set title = btrim(p ->> 'title'), purpose = btrim(p ->> 'purpose'), location_id = l.id, site_contact = app.j_text(p, 'site_contact'), access_note = app.j_text(p, 'access_note'), receiver_id = app.j_uuid(p, 'receiver_id'), alternate_id = app.j_uuid(p, 'alternate_id') where id = q.id returning * into q;
  if v_id is null and app.j_num(p, 'quantity') is not null then n := app.need_write(p_actor, q, p - 'need_id'); end if;
  perform app.log_event(p_actor, 'F01.DRAFT', 'buy_request', q.id, q.ref, q.project_id);
  return jsonb_build_object('request_id', q.id, 'ref', q.ref, 'need_id', n.id);
end $$;

create or replace function app.op_request_line(p_actor uuid, p jsonb)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare n public.buy_needs;
begin
  perform app.require_fields(p, 'request_id');
  n := app.need_write(p_actor, app.request_edit(p_actor, app.j_uuid(p, 'request_id')), p);
  return jsonb_build_object('need_id', n.id, 'ref', n.ref);
end $$;

-- A cleared need asks the store first. What stock covers is never bought (PR02).
create or replace function app.need_cleared(p_need uuid, p_actor uuid)
returns void language plpgsql security definer set search_path = '' as $$
declare n public.buy_needs; q public.buy_requests; d public.stock_demands; i public.stock_items; v_who uuid;
begin
  update public.buy_needs set state = 'cleared' where id = p_need returning * into n;
  select * into q from public.buy_requests where id = n.request_id;
  if n.item_id is not null and n.project_id is not null then
    select * into i from public.stock_items where id = n.item_id;
    if n.demand_id is null then
      insert into public.stock_demands (ref, project_id, package_id, item_id, quantity, intended_use, needed_on, destination_id, requested_by)
      values (app.next_ref('stock_demand', 'LC-REQ', 5), n.project_id, n.package_id, n.item_id, n.quantity, q.purpose, n.needed_on, (select id from public.stock_locations where id = q.location_id), q.requester_id) returning * into d;
      update public.buy_needs set demand_id = d.id where id = n.id;
    else
      update public.stock_demands set quantity = greatest(n.quantity, app.demand_covered(id)), needed_on = n.needed_on, package_id = n.package_id where id = n.demand_id returning * into d;
      perform app.demand_refresh(d.id);
    end if;
    for v_who in select distinct l.custodian_id from public.stock_locations l where l.is_active and (l.project_id is null or l.project_id = n.project_id) and app.stock_free(i.id, l.id) > 0 loop
      perform app.notify(v_who, 'action', 'A project asks for stock you hold', i.name || ', ' || app.qty_text(n.quantity, i.unit), 'stock_demand', d.id, d.ref, 'reserve', 'stock-demand:' || d.id::text || ':' || v_who::text, n.needed_on::timestamptz);
    end loop;
  end if;
  for v_who in select app.people_with_role('ACC', n.project_id) loop
    perform app.notify(v_who, 'action', 'A purchase request is ready for offers', n.description || ', ' || app.qty_text(n.quantity, n.unit), 'buy_request', q.id, q.ref, 'source:' || n.id::text, 'buy-source:' || n.id::text || ':' || n.version::text || ':' || v_who::text);
  end loop;
  if n.lead_days is not null and app.business_date() + n.lead_days > n.needed_on then
    perform app.notify(coalesce((select pm_id from public.projects where id = n.project_id), q.requester_id), 'alert', 'A purchase cannot arrive in time', n.description || ' is needed on ' || to_char(n.needed_on, 'DD Mon') || ' and takes about ' || n.lead_days || ' days', 'buy_request', q.id, q.ref, 'late', 'buy-late:' || n.id::text || ':' || n.version::text);
  end if;
end $$;

create or replace function app.op_request_submit(p_actor uuid, p jsonb)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare q public.buy_requests; n public.buy_needs; v_hit text; v_sum numeric; v_n int := 0; v_ok boolean;
begin
  q := app.request_edit(p_actor, app.j_uuid(p, 'request_id'));
  if q.project_id is not null then perform app.eng_project(q.project_id); end if;
  for n in select * from public.buy_needs where request_id = q.id and state in ('draft', 'returned') order by ref for update loop
    v_n := v_n + 1;
    select x.ref into v_hit from public.buy_needs x where x.id <> n.id and x.item_id = n.item_id and x.project_id is not distinct from n.project_id and x.state in ('review', 'cleared') and (app.need_figures(x.id) ->> 'gap')::numeric > 0 limit 1;
    if v_hit is not null and n.overlap_reason is null then perform app.fail('duplicate', n.description || ' is already asked for in ' || v_hit || '. Say why this is a separate need, or remove the line.'); end if;
    if n.boq_ref is not null and n.boq_quantity is not null then
      select sum(quantity) into v_sum from public.buy_needs where project_id = n.project_id and lower(boq_ref) = lower(n.boq_ref) and unit = n.unit and state <> 'cancelled';
      if v_sum > n.boq_quantity and n.beyond_reason is null then perform app.fail('policy_hold', 'Requests for ' || n.boq_ref || ' add up to ' || app.qty_text(v_sum, n.unit) || '. The bill of quantities allows ' || app.num_text(n.boq_quantity) || '. Explain the extra amount.'); end if;
    end if;
    select state = 'active' into v_ok from public.stock_items where id = n.item_id;
    if n.technical and n.spec_document_id is null and not coalesce(v_ok, false) then perform app.fail('missing_evidence', 'Attach the drawing, specification or approved sample for ' || n.description || '. If it is routine, edit the line, switch the technical check off and say why.'); end if;
    if not n.technical and coalesce(v_ok, false) then
      perform app.need_cleared(n.id, p_actor);
    else
      -- technical goods, and anything the item list does not confirm as routine (T01)
      update public.buy_needs set state = 'review' where id = n.id;
      perform app.open_approval(p_actor, 'F02', 'buy_need', n.id, n.ref, n.version, n.project_id, n.description || ', ' || app.qty_text(n.quantity, n.unit),
        jsonb_build_object('Item', n.description, 'Quantity', app.qty_text(n.quantity, n.unit), 'Specification', n.specification, 'Proposed route', case when n.technical then 'Technical' else 'Routine' end, 'Reason', coalesce(n.routine_reason, q.purpose), 'Needed on', to_char(n.needed_on, 'DD Mon YYYY')),
        '[{"requirement":"TEC","label":"Technical approver"}]'::jsonb);
    end if;
    perform app.log_event(p_actor, 'F01', 'buy_need', n.id, n.ref, n.project_id, n.state, 'sent', n.version, null, jsonb_build_object('quantity', n.quantity, 'technical', n.technical));
  end loop;
  if v_n = 0 then perform app.fail('missing_fields', 'Add at least one line first.'); end if;
  update public.buy_requests set state = 'sent' where id = q.id;
  perform app.close_inbox('buy_request', q.id, 'correct');
  return jsonb_build_object('request_id', q.id, 'lines', v_n);
end $$;

create or replace function app.op_need_cancel(p_actor uuid, p jsonb)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare n public.buy_needs; q public.buy_requests; r public.stock_reservations;
begin
  perform app.require_fields(p, 'need_id', 'reason');
  select * into n from public.buy_needs where id = app.j_uuid(p, 'need_id') for update;
  select * into q from public.buy_requests where id = n.request_id;
  if n.id is null or not (q.requester_id is not distinct from p_actor or app.buy_team(p_actor, n.project_id)) then perform app.fail('not_found', 'This item is unavailable.'); end if;
  if not (q.requester_id is not distinct from p_actor or (n.project_id is not null and app.person_manages_project(p_actor, n.project_id)) or (n.project_id is null and app.person_has_role(p_actor, 'MGT'))) then perform app.fail('forbidden', 'The requester or the project owner ends a request.'); end if;
  if n.state = 'cancelled' then perform app.fail('invalid_transition', 'This line is already ended.'); end if;
  if exists (select 1 from public.buy_allocations a join public.buy_order_lines l on l.id = a.line_id join public.buy_orders o on o.id = l.order_id where a.need_id = n.id and a.quantity > 0 and o.state not in ('cancelled', 'returned', 'closed')) then perform app.fail('policy_hold', 'An order is running for this line. Stop the order first.'); end if;
  if exists (select 1 from public.buy_round_lines l join public.buy_rounds z on z.id = l.round_id where l.need_id = n.id and z.state = 'review') then perform app.fail('policy_hold', 'Finance is deciding the sourcing of this line. Withdraw that first.'); end if;
  perform app.close_approvals('buy_need', n.id, 'F02', 'cancelled', p ->> 'reason');
  update public.buy_needs set state = 'cancelled', cancel_reason = btrim(p ->> 'reason') where id = n.id;
  update public.buy_inbound set released_at = now() where need_id = n.id and released_at is null;
  if n.demand_id is not null then
    if exists (select 1 from public.stock_transfer_lines l join public.stock_transfers t on t.id = l.transfer_id join public.stock_reservations x on x.id = l.reservation_id where x.demand_id = n.demand_id and t.state in ('requested', 'authorized', 'sent')) then perform app.fail('policy_hold', 'A transfer for this request is open. Settle it first.'); end if;
    update public.stock_demands set state = case when exists (select 1 from public.stock_reservations where demand_id = n.demand_id and used_quantity > 0) then 'closed' else 'cancelled' end, close_reason = btrim(p ->> 'reason') where id = n.demand_id;
    for r in select * from public.stock_reservations where demand_id = n.demand_id and open_quantity > 0 for update loop perform app.reservation_release(p_actor, r, r.open_quantity, btrim(p ->> 'reason')); end loop;
    perform app.close_inbox('stock_demand', n.demand_id);
  end if;
  perform app.close_inbox('buy_request', q.id, 'source:' || n.id::text);
  perform app.log_event(p_actor, 'F01.CANCEL', 'buy_need', n.id, n.ref, n.project_id, n.state, 'cancelled', n.version, p ->> 'reason');
  return jsonb_build_object('need_id', n.id);
end $$;

create or replace function app.op_need_budget(p_actor uuid, p jsonb)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare n public.buy_needs;
begin
  perform app.require_fields(p, 'need_id', 'budget_id');
  select * into n from public.buy_needs where id = app.j_uuid(p, 'need_id') for update;
  if not found then perform app.fail('not_found', 'This item is unavailable.'); end if;
  if not (app.stock_role(p_actor, 'ACC', n.project_id) or app.is_authority_holder(p_actor, 'FIN', n.project_id)) then perform app.fail('forbidden', 'An accountant or the financial approver names the budget line.'); end if;
  if exists (select 1 from public.buy_allocations a join public.buy_order_lines l on l.id = a.line_id join public.buy_orders o on o.id = l.order_id where a.need_id = n.id and o.state not in ('cancelled', 'returned')) then perform app.fail('policy_hold', 'An order already uses the budget line of this need.'); end if;
  if not exists (select 1 from public.buy_budgets where id = app.j_uuid(p, 'budget_id') and state = 'active' and project_id is not distinct from n.project_id) then perform app.fail('invalid_input', 'Choose a budget line of the same project or cost centre.'); end if;
  update public.buy_needs set budget_id = app.j_uuid(p, 'budget_id') where id = n.id;
  perform app.log_event(p_actor, 'F03.BUDGET', 'buy_need', n.id, n.ref, n.project_id);
  return jsonb_build_object('need_id', n.id);
end $$;

-- PR02 for a cost centre, where no project reservation exists.
create or replace function app.op_need_cover(p_actor uuid, p jsonb)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare n public.buy_needs; v numeric := app.j_num(p, 'quantity');
begin
  perform app.require_fields(p, 'need_id', 'quantity', 'note');
  select * into n from public.buy_needs where id = app.j_uuid(p, 'need_id') for update;
  if not found then perform app.fail('not_found', 'This item is unavailable.'); end if;
  if not app.stock_role(p_actor, 'STORE') then perform app.fail('forbidden', 'A custodian checks company stock.'); end if;
  if n.demand_id is not null then perform app.fail('invalid_transition', 'Reserve stock on the store''s own request for this project.'); end if;
  if n.state <> 'cleared' then perform app.fail('invalid_transition', 'This line is not ready for a stock check.'); end if;
  if v < 0 or v > n.quantity then perform app.fail('invalid_input', 'Between 0 and ' || app.num_text(n.quantity) || ' can come from stock.'); end if;
  if v > coalesce((select sum(app.stock_free(n.item_id, id)) from public.stock_locations where is_active and project_id is null), 0) then perform app.fail('policy_hold', 'Company stock does not have that many free.'); end if;
  update public.buy_needs set stock_quantity = v, stock_note = btrim(p ->> 'note') where id = n.id;
  perform app.log_event(p_actor, 'S07', 'buy_need', n.id, n.ref, null, null, null, null, p ->> 'note', jsonb_build_object('quantity', v));
  return jsonb_build_object('need_id', n.id, 'figures', app.need_figures(n.id));
end $$;

create or replace function app.op_need_inbound(p_actor uuid, p jsonb)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare n public.buy_needs; s public.stock_supplies; v numeric := app.j_num(p, 'quantity'); v_free numeric; v_gap numeric;
begin
  perform app.require_fields(p, 'need_id', 'supply_id', 'quantity');
  select * into n from public.buy_needs where id = app.j_uuid(p, 'need_id') for update;
  if not found then perform app.fail('not_found', 'This item is unavailable.'); end if;
  if not (app.stock_role(p_actor, 'STORE', n.project_id) or (n.project_id is not null and app.person_manages_project(p_actor, n.project_id))) then perform app.fail('forbidden', 'A custodian or the project owner assigns goods on the way.'); end if;
  select * into s from public.stock_supplies where id = app.j_uuid(p, 'supply_id') for update;
  if s.id is null or s.item_id is distinct from n.item_id or (s.project_id is not null and s.project_id is distinct from n.project_id) then perform app.fail('invalid_input', 'Choose an open delivery of the same item, for this project or for the store.'); end if;
  if n.state <> 'cleared' then perform app.fail('invalid_transition', 'This line is not ready yet.'); end if;
  if s.state <> 'open' or s.expected_on is null or s.expected_on > n.needed_on or s.expected_on < app.business_date() then perform app.fail('policy_hold', 'Only a delivery expected before ' || to_char(n.needed_on, 'DD Mon YYYY') || ' can cover this need.'); end if;
  v_free := app.supply_unclaimed(s.id); v_gap := (app.need_figures(n.id) ->> 'gap')::numeric;
  if v <= 0 or v > v_free then perform app.fail('policy_hold', 'Only ' || app.qty_text(v_free, n.unit) || ' of that delivery are not promised to another need.'); end if;
  if v > v_gap then perform app.fail('invalid_input', 'Only ' || app.qty_text(v_gap, n.unit) || ' are still uncovered.'); end if;
  insert into public.buy_inbound (need_id, supply_id, quantity, created_by) values (n.id, s.id, v, p_actor)
  on conflict (need_id, supply_id) do update set quantity = case when buy_inbound.released_at is null then buy_inbound.quantity + excluded.quantity else excluded.quantity end, released_at = null, plan = null, plan_note = null;
  perform app.log_event(p_actor, 'S07.INBOUND', 'buy_need', n.id, n.ref, n.project_id, null, null, null, null, jsonb_build_object('delivery', s.ref, 'quantity', v));
  return jsonb_build_object('need_id', n.id, 'figures', app.need_figures(n.id));
end $$;

-- What happens to units that will be late. Nothing is ordered twice before this is answered.
create or replace function app.op_need_plan(p_actor uuid, p jsonb)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare n public.buy_needs; v_s uuid := app.j_uuid(p, 'supply_id'); v int; k int;
begin
  perform app.require_fields(p, 'need_id', 'supply_id', 'plan', 'note');
  select * into n from public.buy_needs where id = app.j_uuid(p, 'need_id') for update;
  if not found then perform app.fail('not_found', 'This item is unavailable.'); end if;
  if not ((n.project_id is not null and app.person_manages_project(p_actor, n.project_id)) or app.person_has_role(p_actor, 'MGT')) then perform app.fail('forbidden', 'The project owner or management decides about late goods.'); end if;
  if p ->> 'plan' not in ('expedite', 'transfer', 'resequence', 'replace') then perform app.fail('invalid_input', 'Choose what happens with the late goods.'); end if;
  update public.buy_allocations a set plan = p ->> 'plan', plan_note = btrim(p ->> 'note'), plan_by = p_actor from public.buy_order_lines l where l.id = a.line_id and l.supply_id = v_s and a.need_id = n.id; get diagnostics v = row_count;
  update public.buy_inbound set plan = p ->> 'plan', plan_note = btrim(p ->> 'note'), plan_by = p_actor where need_id = n.id and supply_id = v_s and released_at is null; get diagnostics k = row_count;
  if v + k = 0 then perform app.fail('not_found', 'That delivery is not assigned to this need.'); end if;
  perform app.close_inbox('buy_request', n.request_id, 'risk:' || n.id::text);
  perform app.log_event(p_actor, 'PR02.PLAN', 'buy_need', n.id, n.ref, n.project_id, null, p ->> 'plan', null, p ->> 'note', app.need_figures(n.id));
  return jsonb_build_object('need_id', n.id, 'figures', app.need_figures(n.id));
end $$;

-- ---------------------------------------------------------------------------------------------
-- PR04 Sourcing instruction (F03)
-- ---------------------------------------------------------------------------------------------
create or replace function app.rows_of(p jsonb, p_key text)
returns setof jsonb language sql immutable set search_path = '' as $$
  select x from jsonb_array_elements(case jsonb_typeof(p -> p_key) when 'array' then p -> p_key else '[]'::jsonb end) x where jsonb_typeof(x) = 'object' and exists (select 1 from jsonb_each_text(x) e where btrim(e.value) <> '')
$$;

create or replace function app.instruction_write(p_actor uuid, p_round uuid, p jsonb, p_id uuid default null)
returns public.buy_instructions language plpgsql security definer set search_path = '' as $$
declare i public.buy_instructions; v_sup jsonb; v_rates jsonb; v_min int := app.j_num(p, 'min_offers')::int; v_ex text := app.j_text(p, 'exception_kind'); v_cur text := upper(app.j_text(p, 'currency'));
begin
  perform app.require_fields(p, 'min_offers', 'currency', 'tax_basis', 'delivery_point', 'budget_basis', 'respond_by', 'accountant_id');
  if v_min < 1 then perform app.fail('invalid_input', 'At least one offer is needed.'); end if;
  if app.j_date(p, 'respond_by') < app.business_date() then perform app.fail('invalid_input', 'The response date has passed.'); end if;
  if app.j_date(p, 'compare_by') < app.j_date(p, 'respond_by') then perform app.fail('invalid_input', 'Compare the offers after the response date.'); end if;
  select coalesce(jsonb_agg(jsonb_build_object('supplier_id', x ->> 'supplier_id', 'rule', coalesce(app.j_text(x, 'rule'), 'may'))), '[]'::jsonb) into v_sup from app.rows_of(p, 'suppliers') x;
  if exists (select 1 from jsonb_array_elements(v_sup) x where x ->> 'rule' not in ('may', 'invite', 'offer') or not exists (select 1 from public.buy_suppliers s where s.id::text = x ->> 'supplier_id' and s.is_active)) then perform app.fail('invalid_input', 'Choose suppliers from the supplier file and what is required of each.'); end if;
  if (select count(*) <> count(distinct x ->> 'supplier_id') from jsonb_array_elements(v_sup) x) then perform app.fail('invalid_input', 'Name each supplier once.'); end if;
  select coalesce(jsonb_agg(jsonb_build_object('currency', upper(x ->> 'currency'), 'rate', app.j_num(x, 'rate'), 'on', app.j_date(x, 'on'), 'source', x ->> 'source')), '[]'::jsonb) into v_rates from app.rows_of(p, 'rates') x;
  if exists (select 1 from jsonb_array_elements(v_rates) x where coalesce((x ->> 'rate')::numeric, 0) <= 0 or x ->> 'on' is null or coalesce(btrim(x ->> 'source'), '') = '' or x ->> 'currency' !~ '^[A-Z]{3}$') then perform app.fail('invalid_input', 'Each exchange rate needs a currency, a rate, its date and its source.'); end if;
  if v_min = 1 and v_ex is null then perform app.fail('missing_fields', 'Say why one offer is enough.'); end if;
  if v_ex is not null then perform app.require_fields(p, 'exception_reason'); end if;
  if v_ex = 'emergency' then perform app.require_fields(p, 'review_on'); if jsonb_array_length(v_sup) = 0 then perform app.fail('missing_fields', 'Name the supplier for an emergency purchase.'); end if; end if;
  perform app.eng_person(app.j_uuid(p, 'accountant_id'), 'accountant');
  if p_id is null then
    insert into public.buy_instructions (round_id, version, min_offers, currency, tax_basis, delivery_point, budget_basis, respond_by, accountant_id, created_by)
    values (p_round, (select coalesce(max(version), 0) + 1 from public.buy_instructions where round_id = p_round), v_min, v_cur, p ->> 'tax_basis', btrim(p ->> 'delivery_point'), btrim(p ->> 'budget_basis'), app.j_date(p, 'respond_by'), app.j_uuid(p, 'accountant_id'), p_actor) returning * into i;
  else select * into i from public.buy_instructions where id = p_id; end if;
  update public.buy_instructions set min_offers = v_min, suppliers = v_sup, rates = v_rates, partial_ok = app.j_bool(p, 'partial_ok', false), alternatives_ok = app.j_bool(p, 'alternatives_ok', false), currency = v_cur, tax_basis = p ->> 'tax_basis', delivery_point = btrim(p ->> 'delivery_point'), terms = app.j_text(p, 'terms'),
      budget_basis = btrim(p ->> 'budget_basis'), respond_by = app.j_date(p, 'respond_by'), compare_by = app.j_date(p, 'compare_by'), accountant_id = app.j_uuid(p, 'accountant_id'), backup_id = app.j_uuid(p, 'backup_id'), escalate_to = app.j_uuid(p, 'escalate_to'),
      exception_kind = v_ex, exception_reason = case when v_ex is not null then app.j_text(p, 'exception_reason') end, review_on = app.j_date(p, 'review_on') where id = i.id returning * into i;
  return i;
end $$;

create or replace function app.instruction_facts(i public.buy_instructions)
returns jsonb language sql stable security definer set search_path = '' as $$
  select jsonb_strip_nulls(jsonb_build_object('Lines', (select string_agg(n.description || ', ' || app.qty_text(l.quantity, n.unit), '; ' order by n.ref) from public.buy_round_lines l join public.buy_needs n on n.id = l.need_id where l.round_id = i.round_id),
      'Offers needed', i.min_offers, 'Named suppliers', (select string_agg(app.buy_supplier_name((x ->> 'supplier_id')::uuid) || case x ->> 'rule' when 'invite' then ' (must be invited)' when 'offer' then ' (valid offer required)' else '' end, ', ') from jsonb_array_elements(i.suppliers) x),
      'Answer by', to_char(i.respond_by, 'DD Mon YYYY'), 'Budget basis', i.budget_basis, 'Currency', i.currency, 'Delivery point', i.delivery_point, 'Terms', i.terms, 'Accountant', app.person_name(i.accountant_id), 'Exception', i.exception_reason))
$$;

create or replace function app.op_round_save(p_actor uuid, p jsonb)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare z public.buy_rounds; i public.buy_instructions; n public.buy_needs; b public.buy_budgets; v_ids uuid[]; v_id uuid := app.j_uuid(p, 'round_id'); f jsonb; v_req uuid; v_project uuid; k int := 0;
begin
  if v_id is not null then
    select * into z from public.buy_rounds where id = v_id for update;
    if not found or not app.buy_team(p_actor, z.project_id) then perform app.fail('not_found', 'This item is unavailable.'); end if;
    if z.state not in ('open', 'review') then perform app.fail('invalid_transition', 'This sourcing is finished.'); end if;
    if exists (select 1 from public.buy_instructions where round_id = z.id and state = 'review') then perform app.fail('invalid_transition', 'Finance is still deciding the current proposal.'); end if;
    v_project := z.project_id;
  else
    perform app.require_fields(p, 'title');
    select array_agg(distinct x::uuid) into v_ids from jsonb_array_elements_text(case jsonb_typeof(p -> 'need_ids') when 'array' then p -> 'need_ids' else '[]'::jsonb end) x where x <> '';
    if v_ids is null then perform app.fail('missing_fields', 'Choose what offers are needed for.'); end if;
    select project_id into v_project from public.buy_needs where id = v_ids[1];
  end if;
  if not (app.stock_role(p_actor, 'ACC', v_project) or (v_project is not null and app.person_manages_project(p_actor, v_project))) then perform app.fail('forbidden', 'An accountant or the project owner asks for offers.'); end if;
  if v_project is not null then perform app.eng_project(v_project); end if;
  if v_id is null then
    insert into public.buy_rounds (ref, title, project_id, state, created_by) values (app.next_ref('buy_round', 'LC-RFQ', 5), btrim(p ->> 'title'), v_project, 'review', p_actor) returning * into z;
    for n in select * from public.buy_needs where id = any (v_ids) order by id for update loop
      k := k + 1;
      if n.project_id is distinct from v_project then perform app.fail('invalid_input', 'Ask for offers for one project at a time, so the right people decide.'); end if;
      if n.state <> 'cleared' then perform app.fail('policy_hold', n.description || ' is not cleared yet.'); end if;
      if exists (select 1 from public.buy_round_lines l join public.buy_rounds x on x.id = l.round_id where l.need_id = n.id and x.state in ('review', 'open')) then perform app.fail('duplicate', 'Offers are already being asked for ' || n.description || '.'); end if;
      if n.package_id is not null and exists (select 1 from public.work_packages w join public.projects pr on pr.id = w.project_id where w.id = n.package_id and w.state not in ('released', 'complete') and pr.stage in ('executing', 'testing', 'aftercare')) then perform app.fail('policy_hold', 'The work package of ' || n.description || ' is not released yet.'); end if;
      f := app.need_figures(n.id);
      if (f ->> 'late_undecided')::numeric > 0 then perform app.fail('policy_hold', app.qty_text((f ->> 'late_undecided')::numeric, n.unit) || ' of ' || n.description || ' are on the way but late. The project owner decides about them first.'); end if;
      if (f ->> 'gap')::numeric <= 0 then perform app.fail('policy_hold', n.description || ' is already covered. Nothing is left to buy.'); end if;
      select * into b from public.buy_budgets where id = n.budget_id and state = 'active';
      if b.id is null then perform app.fail('policy_hold', 'Name a budget line for ' || n.description || ' first.'); end if;
      if b.currency <> upper(p ->> 'currency') or b.tax_basis <> p ->> 'tax_basis' then perform app.fail('invalid_input', 'Compare in the currency and tax basis of the budget line: ' || b.currency || ', tax ' || b.tax_basis || '.'); end if;
      insert into public.buy_round_lines (round_id, need_id, need_version, quantity) values (z.id, n.id, n.version, (f ->> 'gap')::numeric);
    end loop;
    if k <> cardinality(v_ids) then perform app.fail('not_found', 'One of the lines is unavailable.'); end if;
  end if;
  i := app.instruction_write(p_actor, z.id, p);
  if v_id is not null and exists (select 1 from public.buy_round_lines l join public.buy_needs x on x.id = l.need_id join public.buy_budgets y on y.id = x.budget_id where l.round_id = z.id and (y.currency <> i.currency or y.tax_basis <> i.tax_basis)) then perform app.fail('invalid_input', 'Compare in the currency and tax basis of the budget line.'); end if;
  v_req := app.open_approval(p_actor, 'F03', 'buy_instruction', i.id, z.ref, i.version, z.project_id, 'Ask for offers: ' || z.title, app.instruction_facts(i), '[{"requirement":"FIN","label":"Financial approver"}]'::jsonb);
  return jsonb_build_object('round_id', z.id, 'ref', z.ref, 'instruction_id', i.id, 'request_id', v_req);
end $$;

-- The financial approver may set the instruction themself and approve it in the same step.
create or replace function app.op_round_adjust(p_actor uuid, p jsonb)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare i public.buy_instructions; r public.approval_requests; g public.approval_gates; c record;
begin
  perform app.require_fields(p, 'round_id');
  select * into i from public.buy_instructions where round_id = app.j_uuid(p, 'round_id') and state = 'review' for update;
  select * into r from public.approval_requests where subject_type = 'buy_instruction' and subject_id = i.id and state = 'open';
  select * into g from public.approval_gates where request_id = r.id and state in ('pending', 'held');
  if g.id is null then perform app.fail('not_found', 'This item is unavailable.'); end if;
  select * into c from app.gate_check(g.id, p_actor);
  if not c.ok then perform app.fail(c.code, c.message); end if;
  i := app.instruction_write(p_actor, i.round_id, p, i.id);
  if exists (select 1 from public.buy_round_lines l join public.buy_needs x on x.id = l.need_id join public.buy_budgets y on y.id = x.budget_id where l.round_id = i.round_id and (y.currency <> i.currency or y.tax_basis <> i.tax_basis)) then perform app.fail('invalid_input', 'Compare in the currency and tax basis of the budget line.'); end if;
  update public.approval_requests set payload = app.instruction_facts(i) where id = r.id;
  return app.gate_decide(p_actor, g.id, r.subject_revision, 'approve', app.j_text(p, 'reason')) || jsonb_build_object('round_id', i.round_id);
end $$;

create or replace function app.instruction_approve(p_id uuid, p_actor uuid)
returns void language plpgsql security definer set search_path = '' as $$
declare i public.buy_instructions; z public.buy_rounds; v_who uuid;
begin
  update public.buy_instructions set state = 'replaced' where round_id = (select round_id from public.buy_instructions where id = p_id) and state = 'approved';
  update public.buy_instructions set state = 'approved', decided_at = now() where id = p_id returning * into i;
  update public.buy_rounds set state = 'open', instruction_id = i.id where id = i.round_id returning * into z;
  insert into public.buy_invitations (round_id, supplier_id) select z.id, (x ->> 'supplier_id')::uuid from jsonb_array_elements(i.suppliers) x on conflict do nothing;
  perform app.cancel_timers('buy_round', z.id);
  perform app.set_timer('buy_round', z.id, 'offers', 'overdue', app.buy_evening(i.respond_by));
  if i.review_on is not null then perform app.set_timer('buy_round', z.id, 'emergency', 'remind', (i.review_on::timestamp + interval '8 hours') at time zone 'Africa/Addis_Ababa'); end if;
  for v_who in select x from unnest(array[i.accountant_id, i.backup_id]) x where x is not null loop
    perform app.notify(v_who, 'action', 'Collect offers', z.title, 'buy_round', z.id, z.ref, 'offers', 'buy-offers:' || i.id::text || ':' || v_who::text, app.report_cutoff(i.respond_by));
  end loop;
  perform app.close_inbox('buy_request', n.request_id, 'source:' || n.id::text) from public.buy_round_lines l join public.buy_needs n on n.id = l.need_id where l.round_id = z.id;
end $$;

create or replace function app.round_get(p_actor uuid, p_id uuid, p_live boolean default true)
returns public.buy_rounds language plpgsql security definer set search_path = '' as $$
declare z public.buy_rounds;
begin
  select * into z from public.buy_rounds where id = p_id for update;
  if not found or not app.buy_team(p_actor, z.project_id) then perform app.fail('not_found', 'This item is unavailable.'); end if;
  if p_live and z.state <> 'open' then perform app.fail('invalid_transition', case z.state when 'review' then 'Finance has not approved the sourcing yet.' else 'This sourcing is finished.' end); end if;
  return z;
end $$;

create or replace function app.op_round_invite(p_actor uuid, p jsonb)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare z public.buy_rounds; v_s uuid := app.j_uuid(p, 'supplier_id'); v_no boolean := app.j_bool(p, 'declined', false);
begin
  perform app.require_fields(p, 'round_id', 'supplier_id');
  z := app.round_get(p_actor, app.j_uuid(p, 'round_id')); perform app.buy_accountant(p_actor, z.project_id);
  if not exists (select 1 from public.buy_suppliers where id = v_s and is_active) then perform app.fail('invalid_input', 'Choose a supplier from the file.'); end if;
  if v_no then perform app.require_fields(p, 'note'); else perform app.require_fields(p, 'channel'); end if;
  insert into public.buy_invitations (round_id, supplier_id) values (z.id, v_s) on conflict do nothing;
  update public.buy_invitations set invited_on = coalesce(invited_on, app.j_date(p, 'on'), app.business_date()), channel = coalesce(app.j_text(p, 'channel'), channel), invited_by = coalesce(invited_by, p_actor), declined_on = case when v_no then coalesce(app.j_date(p, 'on'), app.business_date()) end, decline_note = case when v_no then app.j_text(p, 'note') end where round_id = z.id and supplier_id = v_s;
  perform app.log_event(p_actor, case when v_no then 'F04.DECLINED' else 'F04.INVITE' end, 'buy_round', z.id, z.ref, z.project_id, null, null, null, app.j_text(p, 'note'), jsonb_build_object('supplier', app.buy_supplier_name(v_s), 'channel', p ->> 'channel'));
  return jsonb_build_object('round_id', z.id);
end $$;

create or replace function app.op_round_cancel(p_actor uuid, p jsonb)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare z public.buy_rounds;
begin
  perform app.require_fields(p, 'round_id', 'reason');
  z := app.round_get(p_actor, app.j_uuid(p, 'round_id'), false);
  if not (app.stock_role(p_actor, 'ACC', z.project_id) or (z.project_id is not null and app.person_manages_project(p_actor, z.project_id)) or app.is_authority_holder(p_actor, 'FIN', z.project_id)) then perform app.fail('forbidden', 'The accountant, the project owner or the financial approver ends the sourcing.'); end if;
  if z.state not in ('review', 'open') then perform app.fail('invalid_transition', 'This sourcing is already finished.'); end if;
  if exists (select 1 from public.buy_orders where round_id = z.id and state = 'review') then perform app.fail('policy_hold', 'An order from these offers waits for a decision.'); end if;
  perform app.close_approvals('buy_instruction', i.id, 'F03', 'cancelled', p ->> 'reason') from public.buy_instructions i where i.round_id = z.id and i.state = 'review';
  update public.buy_instructions set state = 'returned' where round_id = z.id and state = 'review';
  update public.buy_rounds set state = case when exists (select 1 from public.buy_orders where round_id = z.id and app.order_live(state)) then 'awarded' else 'cancelled' end, close_reason = btrim(p ->> 'reason') where id = z.id returning * into z;
  perform app.cancel_timers('buy_round', z.id); perform app.close_inbox('buy_round', z.id);
  perform app.log_event(p_actor, 'F03.END', 'buy_round', z.id, z.ref, z.project_id, null, z.state, null, p ->> 'reason');
  return jsonb_build_object('round_id', z.id);
end $$;

-- ---------------------------------------------------------------------------------------------
-- PR05 Offers (F04), PR06 Technical assessment (F05)
-- ---------------------------------------------------------------------------------------------
create or replace function app.op_offer_save(p_actor uuid, p jsonb)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare z public.buy_rounds; f public.buy_offers; r public.buy_round_lines; n public.buy_needs; s public.buy_suppliers; x jsonb; v_costs jsonb; v_doc uuid := app.j_uuid(p, 'document_id'); v_ext uuid := app.j_uuid(p, 'extract_id'); v_rev uuid; v_sub boolean; v_n int := 0; v_who uuid; v_tech boolean := false;
begin
  perform app.require_fields(p, 'round_id', 'supplier_id', 'quote_no', 'issued_on', 'currency', 'tax_basis');
  z := app.round_get(p_actor, app.j_uuid(p, 'round_id')); perform app.buy_accountant(p_actor, z.project_id);
  select * into s from public.buy_suppliers where id = app.j_uuid(p, 'supplier_id') and is_active for update;
  if not found then perform app.fail('invalid_input', 'Choose a supplier from the file.'); end if;
  if app.j_date(p, 'expires_on') < app.j_date(p, 'issued_on') then perform app.fail('invalid_input', 'The offer ends before it starts.'); end if;
  if exists (select 1 from public.buy_orders o join public.buy_offers y on y.id = o.offer_id where y.round_id = z.id and y.supplier_id = s.id and o.state = 'review') then perform app.fail('policy_hold', 'Finance is deciding on this supplier''s offer. Withdraw that proposal before registering a new revision.'); end if;
  v_rev := app.stock_evidence(p_actor, v_doc, 'Attach the original offer.');
  if v_ext is not null then perform app.stock_evidence(p_actor, v_ext); end if;
  select coalesce(jsonb_agg(jsonb_strip_nulls(jsonb_build_object('kind', y ->> 'kind', 'status', y ->> 'status', 'amount', app.j_num(y, 'amount'), 'payee', coalesce(app.j_text(y, 'payee'), 'supplier')))), '[]'::jsonb) into v_costs from app.rows_of(p, 'costs') y where app.j_text(y, 'kind') is not null;
  if exists (select 1 from jsonb_array_elements(v_costs) c where c ->> 'status' not in ('included', 'known', 'estimate', 'unknown') or c ->> 'status' is null or c ->> 'payee' not in ('supplier', 'other') or (c ->> 'status' in ('known', 'estimate')) <> (c ? 'amount') or (c ->> 'amount')::numeric < 0) then
    perform app.fail('invalid_input', 'For each cost say whether it is included, known, estimated or unknown. Give an amount only when it is known or estimated.');
  end if;
  update public.buy_offers set is_current = false where round_id = z.id and supplier_id = s.id and is_current;
  insert into public.buy_offers (ref, round_id, supplier_id, revision_no, quote_no, issued_on, expires_on, currency, tax_basis, discount, costs, delivery_point, payment_terms, warranty, exclusions, arrives_on, date_basis, document_id, revision_id, extract_id, created_by)
  values (app.next_ref('buy_offer', 'LC-OFR', 5), z.id, s.id, (select coalesce(max(revision_no), 0) + 1 from public.buy_offers where round_id = z.id and supplier_id = s.id), btrim(p ->> 'quote_no'), app.j_date(p, 'issued_on'), app.j_date(p, 'expires_on'), upper(btrim(p ->> 'currency')), p ->> 'tax_basis',
    coalesce(app.j_num(p, 'discount'), 0), v_costs, app.j_text(p, 'delivery_point'), app.j_text(p, 'payment_terms'), app.j_text(p, 'warranty'), app.j_text(p, 'exclusions'), app.j_date(p, 'arrives_on'), app.j_text(p, 'date_basis'), v_doc, v_rev, v_ext, p_actor) returning * into f;
  for x in select * from app.rows_of(p, 'lines') loop
    continue when app.j_num(x, 'unit_price') is null and app.j_num(x, 'units') is null;          -- a line this supplier did not quote
    if app.j_num(x, 'unit_price') is null or app.j_num(x, 'units') is null or app.j_text(x, 'model') is null then perform app.fail('missing_fields', 'Each offered line needs a model, a quantity and a unit price.'); end if;
    select * into r from public.buy_round_lines where id = app.j_uuid(x, 'line') and round_id = z.id;
    if not found then perform app.fail('invalid_input', 'Choose the lines of this sourcing.'); end if;
    select * into n from public.buy_needs where id = r.need_id;
    v_sub := app.j_bool(x, 'substitute', false); v_n := v_n + 1; v_tech := v_tech or n.technical or v_sub;
    insert into public.buy_offer_lines (offer_id, round_line_id, model, substitute, units, unit_name, factor, pack, min_units, unit_price, tech_state)
    values (f.id, r.id, btrim(x ->> 'model'), v_sub, app.j_num(x, 'units'), coalesce(app.j_text(x, 'unit_name'), n.unit), coalesce(app.j_num(x, 'factor'), 1), coalesce(app.j_num(x, 'pack'), 1), coalesce(app.j_num(x, 'min_units'), 0), app.j_num(x, 'unit_price'), case when n.technical or v_sub then 'pending' else 'not_needed' end);
  end loop;
  if v_n = 0 then perform app.fail('missing_fields', 'Enter at least one offered line.'); end if;
  insert into public.buy_invitations (round_id, supplier_id) values (z.id, s.id) on conflict do nothing;
  update public.buy_invitations set invited_on = coalesce(invited_on, app.business_date()), declined_on = null where round_id = z.id and supplier_id = s.id;
  perform app.stock_link(p_actor, v_doc, 'buy_offer', f.id); perform app.stock_link(p_actor, v_ext, 'buy_extract', f.id);
  if app.j_bool(p, 'bank_changed', false) then perform app.payee_freeze(p_actor, s.id, 'Offer ' || f.quote_no || ' shows different bank details.'); end if;
  if f.expires_on is not null then perform app.set_timer('buy_offer', f.id, 'validity', 'remind', ((f.expires_on - 2)::timestamp + interval '8 hours') at time zone 'Africa/Addis_Ababa'); end if;
  if v_tech then
    for v_who in select app.people_with_role('ENG', z.project_id, (select lead_division_id from public.projects where id = z.project_id)) loop
      perform app.notify(v_who, 'action', 'Check an offer against the specification', app.buy_supplier_name(s.id) || ', ' || z.title, 'buy_round', z.id, z.ref, 'assess:' || f.id::text, 'buy-assess:' || f.id::text || ':' || v_who::text);
    end loop;
  end if;
  perform app.log_event(p_actor, 'F04', 'buy_round', z.id, z.ref, z.project_id, null, null, f.revision_no, null, jsonb_build_object('offer', f.ref, 'supplier', app.buy_supplier_name(s.id), 'quote', f.quote_no, 'revision', f.revision_no));
  return jsonb_build_object('offer_id', f.id, 'ref', f.ref, 'revision', f.revision_no);
end $$;

create or replace function app.offer_get(p_actor uuid, p_id uuid)
returns public.buy_offers language plpgsql security definer set search_path = '' as $$
declare f public.buy_offers;
begin
  select * into f from public.buy_offers where id = p_id for update;
  if not found then perform app.fail('not_found', 'This item is unavailable.'); end if;
  perform app.round_get(p_actor, f.round_id);
  if not f.is_current or f.withdrawn_reason is not null then perform app.fail('stale_version', 'A newer revision replaced this offer, or it was withdrawn.'); end if;
  return f;
end $$;

create or replace function app.op_offer_extend(p_actor uuid, p jsonb)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare f public.buy_offers; z public.buy_rounds; v_doc uuid := app.j_uuid(p, 'document_id');
begin
  perform app.require_fields(p, 'offer_id', 'expires_on');
  f := app.offer_get(p_actor, app.j_uuid(p, 'offer_id')); select * into z from public.buy_rounds where id = f.round_id; perform app.buy_accountant(p_actor, z.project_id);
  if app.j_date(p, 'expires_on') <= coalesce(f.expires_on, '-infinity'::date) or app.j_date(p, 'expires_on') < app.business_date() then perform app.fail('invalid_input', 'Enter the new, later end date.'); end if;
  perform app.stock_evidence(p_actor, v_doc, 'Attach the supplier''s written extension.');
  update public.buy_offers set expires_on = app.j_date(p, 'expires_on') where id = f.id;
  perform app.stock_link(p_actor, v_doc, 'buy_offer', f.id); perform app.cancel_timers('buy_offer', f.id);
  perform app.set_timer('buy_offer', f.id, 'validity', 'remind', ((app.j_date(p, 'expires_on') - 2)::timestamp + interval '8 hours') at time zone 'Africa/Addis_Ababa');
  perform app.log_event(p_actor, 'F04.EXTEND', 'buy_round', z.id, z.ref, z.project_id, f.expires_on::text, p ->> 'expires_on', f.revision_no, null, jsonb_build_object('offer', f.ref));
  return jsonb_build_object('offer_id', f.id);
end $$;

create or replace function app.op_offer_withdraw(p_actor uuid, p jsonb)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare f public.buy_offers; z public.buy_rounds;
begin
  perform app.require_fields(p, 'offer_id', 'reason');
  f := app.offer_get(p_actor, app.j_uuid(p, 'offer_id')); select * into z from public.buy_rounds where id = f.round_id; perform app.buy_accountant(p_actor, z.project_id);
  if exists (select 1 from public.buy_orders where offer_id = f.id and state = 'review') then perform app.fail('policy_hold', 'Finance is deciding on this offer.'); end if;
  update public.buy_offers set withdrawn_reason = btrim(p ->> 'reason') where id = f.id;
  perform app.close_approvals('buy_offer', f.id, 'F05', 'invalidated', p ->> 'reason'); perform app.cancel_timers('buy_offer', f.id); perform app.close_inbox('buy_round', z.id, 'assess:' || f.id::text);
  perform app.log_event(p_actor, 'F04.WITHDRAW', 'buy_round', z.id, z.ref, z.project_id, null, null, f.revision_no, p ->> 'reason', jsonb_build_object('offer', f.ref));
  return jsonb_build_object('offer_id', f.id);
end $$;

create or replace function app.op_offer_assess(p_actor uuid, p jsonb)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare f public.buy_offers; z public.buy_rounds; i public.buy_instructions; l public.buy_offer_lines; x jsonb; v_facts jsonb := '{}'; v_n int := 0; v_id uuid; v_what text;
begin
  perform app.require_fields(p, 'offer_id');
  f := app.offer_get(p_actor, app.j_uuid(p, 'offer_id')); select * into z from public.buy_rounds where id = f.round_id; select * into i from public.buy_instructions where id = z.instruction_id;
  if not app.stock_role(p_actor, 'ENG', z.project_id) then perform app.fail('forbidden', 'An engineer compares the offer with the specification.'); end if;
  if f.extract_id is null and not app.person_can_read_document(p_actor, f.document_id) then perform app.fail('missing_evidence', 'The accountant must add the technical pages of this offer without prices first.'); end if;
  if exists (select 1 from public.approval_requests where subject_type = 'buy_offer' and subject_id = f.id and state = 'open') then perform app.fail('invalid_transition', 'The technical approver is deciding this offer.'); end if;
  for x in select * from app.rows_of(p, 'lines') loop
    v_what := app.j_text(x, 'result'); continue when v_what is null;
    select * into l from public.buy_offer_lines where id = app.j_uuid(x, 'line') and offer_id = f.id;
    if not found or l.tech_state = 'not_needed' then perform app.fail('invalid_input', 'Choose a technical line of this offer.'); end if;
    if v_what not in ('compliant', 'clarify', 'substitute', 'accepted', 'failed') then perform app.fail('invalid_input', 'Choose a result for each line.'); end if;
    if v_what <> 'compliant' and app.j_text(x, 'note') is null then perform app.fail('missing_fields', 'Explain the result for ' || l.model || '.'); end if;
    if l.substitute and v_what = 'compliant' then perform app.fail('invalid_input', l.model || ' is a different model. Recommend it as an accepted substitute, or not at all.'); end if;
    if v_what = 'accepted' and not i.alternatives_ok then perform app.fail('policy_hold', 'The sourcing instruction does not allow substitutes.'); end if;
    update public.buy_offer_lines set tech_state = 'review', tech_proposed = v_what, tech_note = app.j_text(x, 'note'), tech_by = p_actor where id = l.id;
    v_facts := v_facts || jsonb_build_object(l.model, case v_what when 'compliant' then 'Meets the specification' when 'clarify' then 'Needs clarification' when 'substitute' then 'Substitute, not decided' when 'accepted' then 'Substitute recommended' else 'Does not meet the specification' end || coalesce(': ' || app.j_text(x, 'note'), ''));
    v_n := v_n + 1;
  end loop;
  if v_n = 0 then perform app.fail('missing_fields', 'Give a result for at least one line.'); end if;
  v_id := app.open_approval(p_actor, 'F05', 'buy_offer', f.id, f.ref, f.revision_no, z.project_id, 'Technical check: ' || app.buy_supplier_name(f.supplier_id) || ', ' || z.title, jsonb_build_object('Supplier', app.buy_supplier_name(f.supplier_id), 'Offer', f.quote_no || ', revision ' || f.revision_no) || v_facts, '[{"requirement":"TEC","label":"Technical approver"}]'::jsonb);
  perform app.close_inbox('buy_round', z.id, 'assess:' || f.id::text);
  return jsonb_build_object('offer_id', f.id, 'request_id', v_id);
end $$;

-- ---------------------------------------------------------------------------------------------
-- PR07 Award (F06): order and commitment in one step
-- ---------------------------------------------------------------------------------------------
-- Amount bands are a management decision (PC01). Until they are set, every amount goes to FIN.
create or replace function app.buy_gates(p_project uuid, p_supplier uuid, p_currency text, p_amount numeric, p_self uuid default null)
returns jsonb language plpgsql stable security definer set search_path = '' as $$
declare v_gates jsonb := '[{"requirement":"FIN","label":"Financial approver"}]'; v_max numeric; v_linked numeric;
begin
  if app.policy_text('buying.amount_rule', 'all_to_fin') = 'all_to_fin' then return v_gates; end if;
  select (value ->> p_currency)::numeric into v_max from public.policy_settings where key = 'buying.fin_ceiling';
  if v_max is null then perform app.fail('policy_hold', 'No approval limit is set for ' || p_currency || '. Management must set it before this amount can be decided.'); end if;
  -- linked orders are added before comparing, so a purchase cannot be split under the limit
  select coalesce(sum(o.total * o.rate), 0) into v_linked from public.buy_orders o join public.buy_suppliers s on s.id = o.supplier_id where app.order_live(o.state) and o.id is distinct from p_self and o.project_id is not distinct from p_project and o.budget_currency = p_currency
     and coalesce(s.related_to, s.id) = (select coalesce(related_to, id) from public.buy_suppliers where id = p_supplier) and o.approved_at > now() - make_interval(days => app.policy_int('buying.linked_days', 30));
  if p_amount + v_linked > v_max then v_gates := v_gates || '[{"requirement":"MGT","label":"Management, above the limit"}]'::jsonb; end if;
  return v_gates;
end $$;

-- Everything that stands between a proposal and an order. Checked when proposed, shown to Finance, checked again when approved.
create or replace function app.order_issues(p_order uuid)
returns jsonb language plpgsql stable security definer set search_path = '' as $$
declare o public.buy_orders; f public.buy_offers; z public.buy_rounds; i public.buy_instructions; r record; v jsonb := '[]'; c jsonb; fig jsonb; v_parts numeric[]; v_ids uuid[]; v_w numeric[]; k int; v_av numeric;
begin
  select * into o from public.buy_orders where id = p_order; select * into f from public.buy_offers where id = o.offer_id; select * into z from public.buy_rounds where id = o.round_id; select * into i from public.buy_instructions where id = z.instruction_id;
  if z.state not in ('open', 'awarded') then v := v || jsonb_build_object('code', 'sourcing', 'text', 'The sourcing instruction is not in force'); end if;
  if o.project_id is not null and exists (select 1 from public.projects where id = o.project_id and (is_paused or stage not in ('pursuit', 'submitted', 'awarded', 'mobilizing', 'executing', 'testing', 'aftercare'))) then v := v || jsonb_build_object('code', 'project', 'text', 'The project is paused or not active'); end if;
  if not f.is_current or f.withdrawn_reason is not null then v := v || jsonb_build_object('code', 'offer', 'text', 'The offer was replaced or withdrawn'); end if;
  if f.expires_on is null then v := v || jsonb_build_object('code', 'expired', 'text', 'The offer does not say how long it is valid');
  elsif f.expires_on < app.business_date() then v := v || jsonb_build_object('code', 'expired', 'text', 'The offer ended on ' || to_char(f.expires_on, 'DD Mon YYYY') || '. A written extension or a new revision is needed'); end if;
  if f.tax_basis <> i.tax_basis then v := v || jsonb_build_object('code', 'tax', 'text', 'The offer and the budget do not treat tax the same way'); end if;
  if app.round_rate(i, f.currency) is null then v := v || jsonb_build_object('code', 'rate', 'text', 'The sourcing instruction has no exchange rate for ' || f.currency); end if;
  if exists (select 1 from jsonb_array_elements(f.costs) x where x ->> 'status' = 'unknown') and o.estimate_note is null then v := v || jsonb_build_object('code', 'cost', 'text', 'The cost is incomplete: ' || (select string_agg(x ->> 'kind', ', ') from jsonb_array_elements(f.costs) x where x ->> 'status' = 'unknown') || ' is unknown'); end if;
  for r in select x ->> 'supplier' s, x ->> 'rule' rule, (x ->> 'declined')::boolean d from jsonb_array_elements(app.round_missing(z.id)) x loop
    v := v || jsonb_build_object('code', 'mandatory', 'text', case when r.rule = 'invite' then r.s || ' must be invited first' else 'A valid offer from ' || r.s || ' is required' || case when r.d then '. They declined, so Finance must change the instruction' else '' end end);
  end loop;
  for r in select l.*, a.need_id, a.quantity aq, n.description nd, n.unit nu, n.state ns, n.version nv, rl.id rid, rl.need_version, rl.quantity rq, y.tech_state, y.units * y.factor offered, w.state ps, pr.stage from public.buy_order_lines l join public.buy_allocations a on a.line_id = l.id and a.need_id is not null join public.buy_needs n on n.id = a.need_id
      join public.buy_offer_lines y on y.id = l.offer_line_id join public.buy_round_lines rl on rl.id = y.round_line_id left join public.work_packages w on w.id = n.package_id left join public.projects pr on pr.id = n.project_id where l.order_id = o.id order by l.line_no loop
    if r.tech_state not in ('compliant', 'accepted', 'not_needed') then v := v || jsonb_build_object('code', 'technical', 'text', r.nd || ' has no technical approval in this offer'); end if;
    if r.ns <> 'cleared' or r.nv <> r.need_version then v := v || jsonb_build_object('code', 'need', 'text', r.nd || ' changed after offers were asked for'); end if;
    if r.ps is not null and r.ps not in ('released', 'complete') and r.stage in ('executing', 'testing', 'aftercare') then v := v || jsonb_build_object('code', 'package', 'text', 'The work package of ' || r.nd || ' is not released'); end if;
    if r.quantity > r.offered then v := v || jsonb_build_object('code', 'quantity', 'text', 'The supplier offered only ' || app.qty_text(r.offered, r.nu) || ' of ' || r.nd); end if;
    c := app.round_line_counts(r.rid);
    if (c ->> 'eligible')::int < (c ->> 'needed')::int then v := v || jsonb_build_object('code', 'count', 'text', r.nd || ' has ' || (c ->> 'eligible') || ' of ' || (c ->> 'needed') || ' valid offers'); end if;
    fig := app.need_figures(r.need_id);
    if o.state in ('review', 'returned') and r.aq > (fig ->> 'gap')::numeric then v := v || jsonb_build_object('code', 'gap', 'text', 'Only ' || app.qty_text((fig ->> 'gap')::numeric, r.nu) || ' of ' || r.nd || ' are still needed, not ' || app.num_text(r.aq)); end if;
    if (fig ->> 'late_undecided')::numeric > 0 then v := v || jsonb_build_object('code', 'late', 'text', app.qty_text((fig ->> 'late_undecided')::numeric, r.nu) || ' of ' || r.nd || ' are on the way but late, and nobody decided about them'); end if;
  end loop;
  select array_agg(budget_id), array_agg(weight) into v_ids, v_w from app.order_weights(o.id);
  v_parts := app.split_amount(round(o.total * o.rate, 2), v_w);
  for k in 1 .. coalesce(cardinality(v_ids), 0) loop
    v_av := (app.budget_figures(v_ids[k]) ->> 'available')::numeric;
    if exists (select 1 from public.buy_budgets where id = v_ids[k] and state = 'closed') then v := v || jsonb_build_object('code', 'budget', 'text', 'The budget line is closed'); end if;
    if v_parts[k] > v_av then v := v || jsonb_build_object('code', 'budget', 'text', (select ref || ' ' || name from public.buy_budgets where id = v_ids[k]) || ' has ' || o.budget_currency || ' ' || to_char(v_av, 'FM999,999,999,990.00') || ' left. This needs ' || to_char(v_parts[k], 'FM999,999,999,990.00')); end if;
  end loop;
  return v;
end $$;

create or replace function app.order_facts(o public.buy_orders)
returns jsonb language sql stable security definer set search_path = '' as $$
  select jsonb_strip_nulls(jsonb_build_object('Supplier', app.buy_supplier_name(o.supplier_id), 'Lines', (select string_agg(description || ', ' || app.qty_text(quantity, unit), '; ' order by line_no) from public.buy_order_lines where order_id = o.id and kind <> 'charge'), 'Order total', o.currency || ' ' || to_char(o.total, 'FM999,999,999,990.00'),
      'In budget currency', case when o.currency <> o.budget_currency then o.budget_currency || ' ' || to_char(round(o.total * o.rate, 2), 'FM999,999,999,990.00') end, 'Payment', (select string_agg(name || ' ' || app.num_text(percent) || '%', ', ' order by no) from public.buy_terms where order_id = o.id), 'Agreed delivery', to_char(o.promised_on, 'DD Mon YYYY'), 'Reason', o.rationale, 'Buyer', app.person_name(o.buyer_id),
      'More than needed', o.surplus_reason, 'Unknown cost', o.estimate_note))
$$;

create or replace function app.order_retotal(p_order uuid)
returns void language plpgsql security definer set search_path = '' as $$
declare o public.buy_orders; v_ids uuid[]; v_w numeric[]; v_parts numeric[]; k int;
begin
  update public.buy_orders set total = (select coalesce(sum(total), 0) from public.buy_order_lines where order_id = p_order) where id = p_order returning * into o;
  select array_agg(id order by no), array_agg(percent order by no) into v_ids, v_w from public.buy_terms where order_id = p_order;
  v_parts := app.split_amount(o.total, v_w);
  for k in 1 .. cardinality(v_ids) loop update public.buy_terms set amount = v_parts[k] where id = v_ids[k]; end loop;
end $$;

create or replace function app.op_order_propose(p_actor uuid, p jsonb)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare
  z public.buy_rounds; f public.buy_offers; i public.buy_instructions; o public.buy_orders; y public.buy_offer_lines; r public.buy_round_lines; n public.buy_needs; q public.buy_requests; l public.buy_order_lines; loc public.stock_locations; x jsonb; v_id uuid := app.j_uuid(p, 'order_id'); v_no int := 0;
  v_qty numeric; v_units numeric; v_real numeric; v_total numeric; v_buyer uuid; v_sum numeric; v_issues jsonb; v_req uuid; v_rate numeric; v_price numeric;
begin
  perform app.require_fields(p, 'offer_id', 'rationale', 'buyer_id', 'promised_on');
  f := app.offer_get(p_actor, app.j_uuid(p, 'offer_id'));
  select * into z from public.buy_rounds where id = f.round_id; select * into i from public.buy_instructions where id = z.instruction_id;
  perform app.buy_accountant(p_actor, z.project_id);
  if v_id is not null then
    select * into o from public.buy_orders where id = v_id for update;
    if not found or o.round_id <> z.id then perform app.fail('not_found', 'This item is unavailable.'); end if;
    if o.state <> 'returned' then perform app.fail('invalid_transition', 'Only a returned proposal can be changed.'); end if;
    delete from public.buy_allocations where line_id in (select id from public.buy_order_lines where order_id = o.id); delete from public.buy_order_lines where order_id = o.id; delete from public.buy_terms where order_id = o.id;
  end if;
  v_buyer := app.eng_person(app.j_uuid(p, 'buyer_id'), 'buyer');
  if not (app.stock_role(v_buyer, 'BUY', z.project_id) or app.stock_role(v_buyer, 'ACC', z.project_id)) then perform app.fail('invalid_input', app.person_name(v_buyer) || ' does not hold the buyer or accountant role.'); end if;
  if app.j_date(p, 'promised_on') < app.business_date() then perform app.fail('invalid_input', 'The delivery date has passed.'); end if;
  if app.j_uuid(p, 'location_id') is not null then
    select * into loc from public.stock_locations where id = app.j_uuid(p, 'location_id') and is_active;
    if not found or (loc.project_id is not null and loc.project_id is distinct from z.project_id) then perform app.fail('invalid_input', 'Choose the store, or a place of this project.'); end if;
  end if;
  if app.j_bool(p, 'international', false) then perform app.require_fields(p, 'coordinator_id', 'backup_id', 'delivery_term'); end if;
  if app.j_text(p, 'estimate_note') is not null then perform app.require_fields(p, 'estimate_limit', 'estimate_owner'); end if;
  v_rate := app.round_rate(i, f.currency);
  if v_rate is null then perform app.fail('policy_hold', 'The sourcing instruction has no exchange rate for ' || f.currency || '.'); end if;
  if v_id is null then
    insert into public.buy_orders (ref, round_id, offer_id, supplier_id, project_id, currency, tax_basis, budget_currency, rate, rationale, delivery_point, promised_on, buyer_id, created_by)
    values (app.next_ref('buy_award', 'LC-AWD', 5), z.id, f.id, f.supplier_id, z.project_id, f.currency, f.tax_basis, i.currency, v_rate, btrim(p ->> 'rationale'), i.delivery_point, app.j_date(p, 'promised_on'), v_buyer, p_actor) returning * into o;
  end if;
  update public.buy_orders set offer_id = f.id, supplier_id = f.supplier_id, currency = f.currency, rate = v_rate, rationale = btrim(p ->> 'rationale'), surplus_reason = app.j_text(p, 'surplus_reason'), estimate_note = app.j_text(p, 'estimate_note'), estimate_limit = app.j_num(p, 'estimate_limit'), estimate_owner = app.j_uuid(p, 'estimate_owner'),
      delivery_point = coalesce(app.j_text(p, 'delivery_point'), i.delivery_point), delivery_term = app.j_text(p, 'delivery_term'), location_id = loc.id, promised_on = app.j_date(p, 'promised_on'), buyer_id = v_buyer, coordinator_id = app.j_uuid(p, 'coordinator_id'), backup_id = app.j_uuid(p, 'backup_id'), international = app.j_bool(p, 'international', false),
      factory_check = app.j_bool(p, 'factory_check', false), needs_signature = app.j_bool(p, 'needs_signature', false), state = 'review', version = case when v_id is null then 1 else version + 1 end where id = o.id returning * into o;
  for x in select * from app.rows_of(p, 'lines') loop
    v_qty := app.j_num(x, 'quantity'); continue when coalesce(v_qty, 0) = 0;
    select * into y from public.buy_offer_lines where id = app.j_uuid(x, 'line') and offer_id = f.id;
    if not found then perform app.fail('invalid_input', 'Choose the lines of this offer.'); end if;
    select * into r from public.buy_round_lines where id = y.round_line_id; select * into n from public.buy_needs where id = r.need_id; select * into q from public.buy_requests where id = n.request_id;
    if v_qty < 0 then perform app.fail('invalid_input', 'The quantity must be greater than zero.'); end if;
    if n.kind = 'goods' then
      if n.item_id is null then perform app.fail('policy_hold', 'Add ' || n.description || ' to the item list and the request first, so it can be received.'); end if;
      if not exists (select 1 from public.stock_items where id = n.item_id and state = 'active') then perform app.fail('policy_hold', n.description || ' is not approved in the item list yet.'); end if;
      if loc.id is null then perform app.fail('missing_fields', 'Choose the place that receives the goods.'); end if;
    end if;
    if q.receiver_id = v_buyer and (q.alternate_id is null or q.alternate_id = v_buyer) then perform app.fail('policy_hold', app.person_name(v_buyer) || ' would buy and receive ' || n.description || '. Name another receiver on ' || q.ref || '.'); end if;
    v_units := app.offer_units(y, v_qty); v_real := v_units * y.factor; v_total := round(v_units * y.unit_price, 2); v_no := v_no + 1; v_price := case when v_real = 0 then 0 else y.unit_price / y.factor end;
    if v_real > v_qty and o.surplus_reason is null then perform app.fail('missing_fields', n.description || ' is sold in packs: ' || app.qty_text(v_real, n.unit) || ' must be bought for ' || app.num_text(v_qty) || '. Say who pays for the other ' || app.num_text(v_real - v_qty) || ' and where they are kept.'); end if;
    insert into public.buy_order_lines (order_id, line_no, kind, offer_line_id, item_id, description, unit, quantity, first_quantity, unit_price, total)
    values (o.id, v_no, n.kind, y.id, n.item_id, y.model || case when position(lower(n.description) in lower(y.model)) > 0 then '' else ' (' || n.description || ')' end, n.unit, v_real, v_real, v_price, v_total) returning * into l;
    insert into public.buy_allocations (line_id, need_id, quantity) values (l.id, n.id, v_qty);
    if v_real > v_qty then insert into public.buy_allocations (line_id, need_id, quantity) values (l.id, null, v_real - v_qty); end if;
  end loop;
  if v_no = 0 then perform app.fail('missing_fields', 'Choose at least one line and its quantity.'); end if;
  -- what the supplier charges besides the goods, and the discount
  insert into public.buy_order_lines (order_id, line_no, kind, description, unit, quantity, first_quantity, unit_price, total)
  select o.id, v_no + row_number() over (), 'charge', initcap(c ->> 'kind'), 'lump sum', 1, 1, (c ->> 'amount')::numeric, (c ->> 'amount')::numeric from jsonb_array_elements(f.costs) c where c ->> 'status' = 'known' and c ->> 'payee' = 'supplier' and (c ->> 'amount')::numeric > 0;
  if f.discount > 0 then insert into public.buy_order_lines (order_id, line_no, kind, description, unit, quantity, first_quantity, unit_price, total) select o.id, max(line_no) + 1, 'charge', 'Discount', 'lump sum', 1, 1, -f.discount, -f.discount from public.buy_order_lines where order_id = o.id; end if;
  insert into public.buy_terms (order_id, no, name, kind, percent, amount, condition) select o.id, row_number() over (), coalesce(app.j_text(t, 'name'), 'Payment'), t ->> 'kind', app.j_num(t, 'percent'), 0, app.j_text(t, 'condition') from app.rows_of(p, 'terms') t;
  if not found then insert into public.buy_terms (order_id, no, name, kind, percent, amount) values (o.id, 1, 'After acceptance', 'receipt', 100, 0); end if;
  select sum(percent) into v_sum from public.buy_terms where order_id = o.id;
  if v_sum <> 100 then perform app.fail('invalid_input', 'The payment steps add up to ' || app.num_text(v_sum) || '%, not 100%.'); end if;
  perform app.order_retotal(o.id); select * into o from public.buy_orders where id = o.id;
  if o.total <= 0 then perform app.fail('invalid_input', 'The order has no value.'); end if;
  v_issues := app.order_issues(o.id);
  if jsonb_array_length(v_issues) > 0 then perform app.fail('policy_hold', (select string_agg(e ->> 'text', '. ') from jsonb_array_elements(v_issues) e) || '.'); end if;
  v_req := app.open_approval(p_actor, 'F06', 'buy_order', o.id, o.ref, o.version, o.project_id, 'Order from ' || app.buy_supplier_name(o.supplier_id) || ': ' || z.title, app.order_facts(o), app.buy_gates(o.project_id, o.supplier_id, o.budget_currency, round(o.total * o.rate, 2), o.id));
  return jsonb_build_object('order_id', o.id, 'ref', o.ref, 'request_id', v_req, 'total', o.total);
end $$;

create or replace function app.op_order_withdraw(p_actor uuid, p jsonb)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare o public.buy_orders;
begin
  perform app.require_fields(p, 'order_id', 'reason');
  select * into o from public.buy_orders where id = app.j_uuid(p, 'order_id') for update;
  if not found or not app.buy_money(p_actor, o.project_id) then perform app.fail('not_found', 'This item is unavailable.'); end if;
  if o.created_by is distinct from p_actor then perform app.fail('forbidden', 'The person who proposed the order withdraws it.'); end if;
  if o.state not in ('review', 'returned') then perform app.fail('invalid_transition', 'An approved order is stopped, not withdrawn.'); end if;
  perform app.close_approvals('buy_order', o.id, 'F06', 'cancelled', p ->> 'reason');
  update public.buy_orders set state = 'cancelled', close_note = btrim(p ->> 'reason') where id = o.id;
  perform app.log_event(p_actor, 'F06.WITHDRAW', 'buy_order', o.id, o.ref, o.project_id, o.state, 'cancelled', o.version, p ->> 'reason');
  return jsonb_build_object('order_id', o.id);
end $$;

create or replace function app.order_approve(p_order uuid, p_actor uuid)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare o public.buy_orders; l public.buy_order_lines; n public.buy_needs; v_issues jsonb; v_supply public.stock_supplies; v_place public.stock_locations; v_who uuid;
begin
  select * into o from public.buy_orders where id = p_order for update;
  if o.state <> 'review' then perform app.fail('invalid_transition', 'This proposal is no longer open.'); end if;
  -- one queue per need and per budget line: two approvals can never use the same demand or money
  perform 1 from public.buy_needs where id in (select a.need_id from public.buy_allocations a join public.buy_order_lines x on x.id = a.line_id where x.order_id = o.id) order by id for update;
  perform 1 from public.buy_budgets where id in (select budget_id from app.order_weights(o.id)) order by id for update;
  v_issues := app.order_issues(o.id);
  if jsonb_array_length(v_issues) > 0 then perform app.fail('policy_hold', 'This changed since it was proposed. ' || (select string_agg(e ->> 'text', '. ') from jsonb_array_elements(v_issues) e) || '.'); end if;
  update public.buy_orders set state = 'approved', approved_at = now(), po_no = app.next_ref('buy_order', 'LC-PO', 5) where id = o.id returning * into o;
  perform app.order_commit(o.id, p_actor, 'buy_order', o.id, 'Order ' || o.po_no || ' approved');
  for l in select * from public.buy_order_lines where order_id = o.id and kind = 'goods' order by line_no loop
    select y.* into n from public.buy_allocations a join public.buy_needs y on y.id = a.need_id where a.line_id = l.id limit 1;
    insert into public.stock_supplies (ref, item_id, supplier, order_reference, buyer_id, project_id, package_id, location_id, quantity, expected_on, created_by)
    values (app.next_ref('stock_supply', 'LC-SUP', 5), l.item_id, app.buy_supplier_name(o.supplier_id), o.po_no, o.buyer_id, o.project_id, n.package_id, o.location_id, l.quantity, o.promised_on, p_actor) returning * into v_supply;
    update public.buy_order_lines set supply_id = v_supply.id where id = l.id;
    perform app.log_event(p_actor, 'S04.EXPECT', 'stock_supply', v_supply.id, v_supply.ref, o.project_id, null, 'open', null, null, jsonb_build_object('quantity', l.quantity, 'order', o.po_no));
  end loop;
  select * into v_place from public.stock_locations where id = o.location_id;
  if v_supply.id is not null then perform app.notify(v_place.custodian_id, 'info', 'A delivery is expected', app.buy_supplier_name(o.supplier_id) || ', ' || o.po_no, 'stock_supply', v_supply.id, v_supply.ref, 'expected', 'stock-supply:' || v_supply.id::text); end if;
  if not exists (select 1 from public.buy_round_lines r where r.round_id = o.round_id and (app.need_figures(r.need_id) ->> 'gap')::numeric > 0) then
    update public.buy_rounds set state = 'awarded' where id = o.round_id; perform app.cancel_timers('buy_round', o.round_id); perform app.close_inbox('buy_round', o.round_id);
  end if;
  perform app.notify(o.buyer_id, 'action', 'Place this order', app.buy_supplier_name(o.supplier_id) || ', ' || o.po_no, 'buy_order', o.id, o.po_no, 'place', 'buy-place:' || o.id::text || ':' || o.version::text, app.report_cutoff(app.add_working_days(app.business_date(), 1)));
  for v_who in select distinct q.requester_id from public.buy_allocations a join public.buy_order_lines x on x.id = a.line_id join public.buy_needs m on m.id = a.need_id join public.buy_requests q on q.id = m.request_id where x.order_id = o.id loop
    perform app.notify(v_who, 'info', 'What you asked for is being ordered', 'Expected on ' || to_char(o.promised_on, 'DD Mon YYYY'), 'buy_order', o.id, o.po_no, 'ordered', 'buy-ordered:' || o.id::text || ':' || v_who::text);
  end loop;
  perform app.log_event(p_actor, 'F06', 'buy_order', o.id, o.po_no, o.project_id, 'review', 'approved', o.version, null, jsonb_build_object('proposal', o.ref));
  return jsonb_build_object('order_id', o.id, 'po_no', o.po_no);
end $$;

-- ---------------------------------------------------------------------------------------------
-- PR08 Place the order (F07) and the supplier's answer
-- ---------------------------------------------------------------------------------------------
create or replace function app.order_get(p_actor uuid, p_id uuid)
returns public.buy_orders language plpgsql security definer set search_path = '' as $$
declare o public.buy_orders;
begin
  select * into o from public.buy_orders where id = p_id for update;
  if not found or not app.can_read_buy('buy_order', o.id, p_actor) then perform app.fail('not_found', 'This item is unavailable.'); end if;
  return o;
end $$;

create or replace function app.op_order_assign(p_actor uuid, p jsonb)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare o public.buy_orders; v uuid := app.j_uuid(p, 'buyer_id');
begin
  perform app.require_fields(p, 'order_id', 'buyer_id', 'reason'); o := app.order_get(p_actor, app.j_uuid(p, 'order_id'));
  if not (app.stock_role(p_actor, 'ACC', o.project_id) or app.is_authority_holder(p_actor, 'FIN', o.project_id)) then perform app.fail('forbidden', 'An accountant or the financial approver changes the buyer.'); end if;
  if o.state not in ('approved', 'placed', 'confirmed', 'held') then perform app.fail('invalid_transition', 'This order is not running.'); end if;
  if not (app.stock_role(v, 'BUY', o.project_id) or app.stock_role(v, 'ACC', o.project_id)) then perform app.fail('invalid_input', app.person_name(v) || ' does not hold the buyer or accountant role.'); end if;
  update public.buy_orders set buyer_id = v, past_buyers = array_append(past_buyers, o.buyer_id) where id = o.id;
  update public.stock_supplies set buyer_id = v where id in (select supply_id from public.buy_order_lines where order_id = o.id);
  perform app.close_inbox('buy_order', o.id, 'place'); perform app.notify(v, 'action', 'An order was assigned to you', app.buy_supplier_name(o.supplier_id) || ', ' || o.po_no, 'buy_order', o.id, o.po_no, 'place', 'buy-place:' || o.id::text || ':' || o.version::text || ':' || v::text);
  perform app.log_event(p_actor, 'F07.ASSIGN', 'buy_order', o.id, o.po_no, o.project_id, null, null, o.version, p ->> 'reason', jsonb_build_object('from', app.person_name(o.buyer_id), 'to', app.person_name(v)));
  return jsonb_build_object('order_id', o.id);
end $$;

create or replace function app.op_order_place(p_actor uuid, p jsonb)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare o public.buy_orders; v_doc uuid := app.j_uuid(p, 'document_id'); v_sign uuid := app.j_uuid(p, 'signed_by');
begin
  perform app.require_fields(p, 'order_id', 'channel', 'recipient', 'total'); o := app.order_get(p_actor, app.j_uuid(p, 'order_id'));
  if o.buyer_id is distinct from p_actor or not (app.stock_role(p_actor, 'BUY', o.project_id) or app.stock_role(p_actor, 'ACC', o.project_id)) then perform app.fail('forbidden', 'Only ' || app.person_name(o.buyer_id) || ' places this order.'); end if;
  if o.state <> 'approved' then perform app.fail('invalid_transition', case when o.state in ('placed', 'confirmed') then 'This order was already sent.' else 'This order cannot be sent now.' end); end if;
  if exists (select 1 from public.buy_changes where order_id = o.id and state = 'review') then perform app.fail('policy_hold', 'A change of this order is being decided.'); end if;
  if app.j_num(p, 'total') <> o.total then perform app.fail('policy_hold', 'The approved total is ' || o.currency || ' ' || to_char(o.total, 'FM999,999,999,990.00') || '. A different quantity or price needs an approved change first.'); end if;
  if o.needs_signature then
    if v_sign is null or not app.person_has_role(v_sign, 'SIGN') then perform app.fail('policy_hold', 'This order needs the signature of a person with a recorded mandate.'); end if;
    perform app.stock_evidence(p_actor, v_doc, 'Attach the signed order.');
  end if;
  perform app.stock_evidence(p_actor, v_doc);
  update public.buy_orders set state = 'placed', sent_on = coalesce(app.j_date(p, 'sent_on'), app.business_date()), sent_channel = btrim(p ->> 'channel'), sent_to = btrim(p ->> 'recipient'), sent_by = p_actor, sent_document_id = v_doc, signed_by = v_sign where id = o.id;
  perform app.stock_link(p_actor, v_doc, 'buy_order', o.id); perform app.close_inbox('buy_order', o.id, 'place');
  perform app.set_timer('buy_order', o.id, 'answer', 'overdue', app.buy_evening(app.add_working_days(app.business_date(), app.policy_int('buying.answer_days', 3))), jsonb_build_object('version', o.version));
  perform app.log_event(p_actor, 'F07', 'buy_order', o.id, o.po_no, o.project_id, 'approved', 'placed', o.version, null, jsonb_build_object('channel', p ->> 'channel', 'to', p ->> 'recipient'));
  return jsonb_build_object('order_id', o.id);
end $$;

create or replace function app.op_order_confirm(p_actor uuid, p jsonb)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare o public.buy_orders; v_doc uuid := app.j_uuid(p, 'document_id'); v_diff text[]; v_who uuid;
begin
  perform app.require_fields(p, 'order_id', 'reference'); o := app.order_get(p_actor, app.j_uuid(p, 'order_id'));
  if not (p_actor = o.buyer_id or app.stock_role(p_actor, 'ACC', o.project_id)) then perform app.fail('forbidden', 'The buyer or an accountant records the supplier''s answer.'); end if;
  if o.state not in ('placed', 'held') then perform app.fail('invalid_transition', 'The order must be sent first.'); end if;
  perform app.stock_evidence(p_actor, v_doc, 'Attach the supplier''s confirmation.');
  select array_agg(x) into v_diff from jsonb_array_elements_text(case jsonb_typeof(p -> 'differences') when 'array' then p -> 'differences' else '[]'::jsonb end) x where x <> '';
  perform app.stock_link(p_actor, v_doc, 'buy_order', o.id);
  if v_diff is not null then
    perform app.require_fields(p, 'note');
    update public.buy_orders set state = 'held', hold_reason = 'The supplier confirmed something else (' || array_to_string(v_diff, ', ') || '): ' || btrim(p ->> 'note'), confirm_document_id = v_doc where id = o.id;
    if 'bank details' = any (v_diff) then perform app.payee_freeze(p_actor, o.supplier_id, 'The confirmation of ' || o.po_no || ' shows different bank details.'); end if;
    for v_who in select app.people_with_role('ACC', o.project_id) loop perform app.notify(v_who, 'action', 'A supplier confirmed something else', o.po_no || ': ' || array_to_string(v_diff, ', '), 'buy_order', o.id, o.po_no, 'variance', 'buy-variance:' || gen_random_uuid()::text); end loop;
  else
    update public.buy_orders set state = 'confirmed', hold_reason = null, confirmed_on = coalesce(app.j_date(p, 'confirmed_on'), app.business_date()), confirm_ref = btrim(p ->> 'reference'), confirm_document_id = v_doc where id = o.id;
    perform app.close_inbox('buy_order', o.id, 'variance'); perform app.cancel_timers('buy_order', o.id, array['answer']);
  end if;
  perform app.log_event(p_actor, 'F07.ANSWER', 'buy_order', o.id, o.po_no, o.project_id, o.state, case when v_diff is null then 'confirmed' else 'held' end, o.version, app.j_text(p, 'note'), jsonb_build_object('differences', to_jsonb(v_diff)));
  return jsonb_build_object('order_id', o.id, 'state', case when v_diff is null then 'confirmed' else 'held' end);
end $$;

-- ---------------------------------------------------------------------------------------------
-- PR09 Change and PR10 Stop
-- ---------------------------------------------------------------------------------------------
-- Units that can no longer be taken off an order: arrived and kept, on the way, or invoiced.
create or replace function app.line_floor(l public.buy_order_lines)
returns numeric language sql stable security definer set search_path = '' as $$
  select case l.kind when 'service' then app.line_accepted(l) when 'charge' then 0 else greatest(
      coalesce((select greatest((t ->> 'arrived')::numeric - (t ->> 'returned')::numeric, (t ->> 'accepted')::numeric) from (select app.supply_totals(s) t from public.stock_supplies s where s.id = l.supply_id) x), 0),
      coalesce((select sum(b.quantity) from public.buy_lots b join public.buy_shipments h on h.id = b.shipment_id where b.line_id = l.id and h.state in ('released', 'moving', 'arrived', 'closed') and not b.replacement), 0),
      coalesce((select sum(m.matched_quantity) from public.buy_invoice_lines m join public.buy_invoices v on v.id = m.invoice_id where m.line_id = l.id and v.state <> 'cancelled'), 0)) end
$$;

create or replace function app.change_save(p_actor uuid, o public.buy_orders, p jsonb, p_kind text)
returns public.buy_changes language plpgsql security definer set search_path = '' as $$
declare c public.buy_changes; l public.buy_order_lines; x jsonb; v_lines jsonb := '[]'; v_q numeric; v_p numeric; v_doc uuid := app.j_uuid(p, 'document_id');
begin
  if o.state not in ('approved', 'placed', 'confirmed', 'held') then perform app.fail('invalid_transition', 'Only a running order can be changed.'); end if;
  if exists (select 1 from public.buy_changes where order_id = o.id and state = 'review') then perform app.fail('invalid_transition', 'Another change of this order is being decided.'); end if;
  for x in select * from app.rows_of(p, 'lines') loop
    v_q := app.j_num(x, 'quantity'); v_p := app.j_num(x, 'price'); continue when v_q is null and v_p is null;
    select * into l from public.buy_order_lines where id = app.j_uuid(x, 'line') and order_id = o.id;
    if not found then perform app.fail('invalid_input', 'Choose the lines of this order.'); end if;
    v_q := coalesce(v_q, l.quantity); v_p := coalesce(v_p, l.unit_price); continue when v_q = l.quantity and v_p = l.unit_price;
    if v_q < app.line_floor(l) then perform app.fail('policy_hold', app.qty_text(app.line_floor(l), l.unit) || ' of ' || l.description || ' already arrived, are on the way or are invoiced.'); end if;
    if v_p < 0 and l.kind <> 'charge' then perform app.fail('invalid_input', 'A price cannot be negative.'); end if;
    if l.kind = 'goods' and v_q > 0 then perform app.stock_check_quantity((select i from public.stock_items i where i.id = l.item_id), v_q); end if;
    v_lines := v_lines || jsonb_build_object('line', l.id, 'what', l.description, 'unit', l.unit, 'quantity', v_q, 'price', v_p, 'old_quantity', l.quantity, 'old_price', l.unit_price);
  end loop;
  perform app.stock_evidence(p_actor, v_doc, case when p_kind = 'cancel' then 'Attach the supplier''s agreement or the authority for the cancellation.' end);
  insert into public.buy_changes (ref, order_id, kind, reason, technical, proposed, before, retained, document_id, created_by)
  values (app.next_ref('buy_change', 'LC-CHG', 5), o.id, p_kind, btrim(p ->> 'reason'), app.j_bool(p, 'technical', false), jsonb_strip_nulls(jsonb_build_object('lines', v_lines, 'arrives_on', app.j_date(p, 'arrives_on'), 'text', app.j_text(p, 'text'))),
    jsonb_build_object('total', o.total, 'promised_on', o.promised_on, 'revised_on', o.revised_on, 'version', o.version), coalesce(app.j_num(p, 'retained'), 0), v_doc, p_actor) returning * into c;
  perform app.stock_link(p_actor, v_doc, 'buy_order', o.id);
  return c;
end $$;

create or replace function app.change_total(c public.buy_changes)
returns numeric language sql stable security definer set search_path = '' as $$
  select sum(coalesce((select round((x ->> 'quantity')::numeric * (x ->> 'price')::numeric, 2) from jsonb_array_elements(c.proposed -> 'lines') x where x ->> 'line' = l.id::text), l.total)) + c.retained from public.buy_order_lines l where l.order_id = c.order_id
$$;

create or replace function app.change_facts(c public.buy_changes, o public.buy_orders)
returns jsonb language sql stable security definer set search_path = '' as $$
  select jsonb_strip_nulls(jsonb_build_object('Supplier', app.buy_supplier_name(o.supplier_id), 'Changes', nullif((select string_agg((x ->> 'what') || ': ' || app.qty_text((x ->> 'old_quantity')::numeric, x ->> 'unit') || ' to ' || app.num_text((x ->> 'quantity')::numeric) || case when x ->> 'price' <> x ->> 'old_price' then ', price ' || app.num_text((x ->> 'old_price')::numeric) || ' to ' || app.num_text((x ->> 'price')::numeric) else '' end, '; ') from jsonb_array_elements(c.proposed -> 'lines') x), ''),
      'Other terms', c.proposed ->> 'text', 'New delivery date', to_char((c.proposed ->> 'arrives_on')::date, 'DD Mon YYYY'), 'Total before', o.currency || ' ' || to_char(o.total, 'FM999,999,999,990.00'), 'Total after', o.currency || ' ' || to_char(app.change_total(c), 'FM999,999,999,990.00'), 'Kept by the supplier', case when c.retained > 0 then o.currency || ' ' || to_char(c.retained, 'FM999,999,999,990.00') end, 'Reason', c.reason))
$$;

create or replace function app.op_order_amend(p_actor uuid, p jsonb)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare o public.buy_orders; c public.buy_changes; v_gates jsonb; v_req uuid; v_issue text;
begin
  perform app.require_fields(p, 'order_id', 'reason'); o := app.order_get(p_actor, app.j_uuid(p, 'order_id')); perform app.buy_accountant(p_actor, o.project_id);
  c := app.change_save(p_actor, o, p, 'amend');
  if jsonb_array_length(c.proposed -> 'lines') = 0 and not c.proposed ?| array['arrives_on', 'text'] then perform app.fail('missing_fields', 'Say what changes: a quantity, a price, the date or another term.'); end if;
  v_issue := app.change_issue(c); if v_issue is not null then perform app.fail('policy_hold', v_issue); end if;
  v_gates := app.buy_gates(o.project_id, o.supplier_id, o.budget_currency, round(app.change_total(c) * o.rate, 2), o.id);
  if c.technical then v_gates := '[{"requirement":"TEC","label":"Technical approver","seq":1}]'::jsonb || (select jsonb_agg(g || '{"seq":2}'::jsonb) from jsonb_array_elements(v_gates) g); end if;
  v_req := app.open_approval(p_actor, 'F06', 'buy_change', c.id, o.po_no, 1, o.project_id, 'Change order ' || o.po_no, app.change_facts(c, o), v_gates);
  return jsonb_build_object('change_id', c.id, 'request_id', v_req);
end $$;

create or replace function app.op_order_cancel(p_actor uuid, p jsonb)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare o public.buy_orders; c public.buy_changes; v_req uuid;
begin
  perform app.require_fields(p, 'order_id', 'reason'); o := app.order_get(p_actor, app.j_uuid(p, 'order_id'));
  if not (app.stock_role(p_actor, 'ACC', o.project_id) or (o.project_id is not null and app.person_manages_project(p_actor, o.project_id))) then perform app.fail('forbidden', 'An accountant or the project owner asks to stop an order.'); end if;
  if exists (select 1 from app.rows_of(p, 'lines') x where app.j_num(x, 'price') is not null) then perform app.fail('invalid_input', 'A cancellation changes quantities only.'); end if;
  -- without a list, everything that has not arrived is cancelled
  if not exists (select 1 from app.rows_of(p, 'lines') x where app.j_num(x, 'quantity') is not null) then p := p || jsonb_build_object('lines', (select jsonb_agg(jsonb_build_object('line', l.id::text, 'quantity', case when l.kind = 'charge' and exists (select 1 from public.buy_order_lines y where y.order_id = o.id and y.kind <> 'charge' and app.line_floor(y) > 0) then l.quantity else app.line_floor(l) end::text)) from public.buy_order_lines l where l.order_id = o.id)); end if;
  if coalesce(app.j_num(p, 'retained'), 0) < 0 then perform app.fail('invalid_input', 'The amount kept by the supplier cannot be negative.'); end if;
  c := app.change_save(p_actor, o, p, 'cancel');
  if jsonb_array_length(c.proposed -> 'lines') = 0 then perform app.fail('policy_hold', 'Nothing is left that can be cancelled.'); end if;
  if exists (select 1 from jsonb_array_elements(c.proposed -> 'lines') x where (x ->> 'quantity')::numeric > (x ->> 'old_quantity')::numeric) then perform app.fail('invalid_input', 'A cancellation can only lower quantities.'); end if;
  if app.change_total(c) > o.total then perform app.fail('invalid_input', 'The supplier cannot keep more than the order was worth.'); end if;
  v_req := app.open_approval(p_actor, 'PR10', 'buy_change', c.id, o.po_no, 1, o.project_id, 'Stop order ' || o.po_no, app.change_facts(c, o), case when o.project_id is null then '[{"requirement":"FIN","label":"Financial approver"},{"requirement":"MGT","label":"Management, for the scope"}]' 
      -- the owner of the scope who asks has already given their side of the decision
      when app.person_manages_project(p_actor, o.project_id) then '[{"requirement":"FIN","label":"Financial approver"}]' else '[{"requirement":"FIN","label":"Financial approver"},{"requirement":"PM","label":"Owner of the scope"}]' end::jsonb);
  return jsonb_build_object('change_id', c.id, 'request_id', v_req);
end $$;

-- The need and the money for a change, or null.
create or replace function app.change_issue(c public.buy_changes)
returns text language plpgsql stable security definer set search_path = '' as $$
declare o public.buy_orders; r record; v_more numeric; v_ids uuid[]; v_w numeric[]; v_parts numeric[]; k int; v_av numeric; v_gap numeric;
begin
  select * into o from public.buy_orders where id = c.order_id;
  for r in select x, l.* from jsonb_array_elements(c.proposed -> 'lines') x join public.buy_order_lines l on l.id::text = x ->> 'line' loop
    if (r.x ->> 'quantity')::numeric < app.line_floor((select y from public.buy_order_lines y where y.id = r.id)) then return r.description || ' arrived, left or was invoiced in the meantime.'; end if;
    v_more := (r.x ->> 'quantity')::numeric - r.quantity;
    if v_more > 0 and r.kind <> 'charge' then
      select coalesce(sum((app.need_figures(a.need_id) ->> 'gap')::numeric), 0) into v_gap from public.buy_allocations a where a.line_id = r.id and a.need_id is not null;
      if v_more > v_gap then return 'Only ' || app.qty_text(v_gap, r.unit) || ' more of ' || r.description || ' are needed.'; end if;
    end if;
  end loop;
  v_more := round((app.change_total(c) - o.total) * o.rate, 2);
  if v_more > 0 then
    select array_agg(budget_id), array_agg(weight) into v_ids, v_w from app.order_weights(o.id); v_parts := app.split_amount(v_more, v_w);
    for k in 1 .. cardinality(v_ids) loop v_av := (app.budget_figures(v_ids[k]) ->> 'available')::numeric; if v_parts[k] > v_av then return 'The budget line has only ' || o.budget_currency || ' ' || to_char(v_av, 'FM999,999,999,990.00') || ' left.'; end if; end loop;
  end if;
  return null;
end $$;

create or replace function app.change_apply(p_change uuid, p_actor uuid)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare c public.buy_changes; o public.buy_orders; l public.buy_order_lines; a record; x jsonb; v_issue text; v_new numeric; v_left numeric; v_take numeric; v_all boolean; v_state text;
begin
  select * into c from public.buy_changes where id = p_change for update; select * into o from public.buy_orders where id = c.order_id for update;
  perform 1 from public.buy_needs where id in (select y.need_id from public.buy_allocations y join public.buy_order_lines z on z.id = y.line_id where z.order_id = o.id) order by id for update;
  perform 1 from public.buy_budgets where id in (select budget_id from app.order_weights(o.id)) order by id for update;
  v_issue := app.change_issue(c); if v_issue is not null then perform app.fail('policy_hold', v_issue); end if;
  for x in select * from jsonb_array_elements(c.proposed -> 'lines') loop
    v_new := (x ->> 'quantity')::numeric; select * into l from public.buy_order_lines where id = (x ->> 'line')::uuid;
    update public.buy_order_lines set quantity = v_new, unit_price = (x ->> 'price')::numeric, total = round(v_new * (x ->> 'price')::numeric, 2) where id = l.id;
    if l.kind <> 'charge' then
      v_left := v_new - l.quantity;
      -- less: surplus goes first, then the needs. More: the needs that still have a gap.
      for a in select y.id, y.need_id, y.quantity from public.buy_allocations y where y.line_id = l.id order by (y.need_id is not null), y.id desc loop
        exit when v_left = 0;
        if v_left < 0 then v_take := greatest(-a.quantity, v_left); elsif a.need_id is null then continue; else v_take := least(v_left, (app.need_figures(a.need_id) ->> 'gap')::numeric); end if;
        update public.buy_allocations set quantity = quantity + v_take where id = a.id; v_left := v_left - v_take;
      end loop;
    end if;
    if l.supply_id is not null then
      if v_new > 0 then update public.stock_supplies set quantity = v_new where id = l.supply_id;
      else update public.stock_supplies set state = 'closed', close_reason = 'Order ' || o.po_no || ' was stopped: ' || c.reason where id = l.supply_id; end if;
    end if;
  end loop;
  if c.retained > 0 then insert into public.buy_order_lines (order_id, line_no, kind, description, unit, quantity, first_quantity, unit_price, total) select o.id, max(line_no) + 1, 'charge', 'Kept by the supplier after cancellation', 'lump sum', 1, 1, c.retained, c.retained from public.buy_order_lines where order_id = o.id; end if;
  if c.proposed ? 'arrives_on' then
    update public.buy_orders set revised_on = (c.proposed ->> 'arrives_on')::date where id = o.id;
    update public.stock_supplies set expected_on = (c.proposed ->> 'arrives_on')::date where id in (select supply_id from public.buy_order_lines where order_id = o.id) and state = 'open';
  end if;
  select bool_and(quantity = 0) into v_all from public.buy_order_lines where order_id = o.id and kind <> 'charge';
  v_state := case when v_all then 'cancelled' when c.kind = 'cancel' then o.state else 'approved' end;
  update public.buy_orders set version = version + 1, state = v_state, hold_reason = null where id = o.id;
  update public.buy_changes set state = 'approved', decided_at = now() where id = c.id;
  perform app.order_retotal(o.id); perform app.order_commit(o.id, p_actor, 'buy_change', c.id, case c.kind when 'cancel' then 'Order stopped' else 'Order changed' end);
  if v_state = 'approved' and o.state <> 'approved' or c.kind = 'amend' then
    perform app.close_inbox('buy_order', o.id, 'variance');
    perform app.notify(o.buyer_id, 'action', 'Send the changed order', o.po_no, 'buy_order', o.id, o.po_no, 'place', 'buy-place:' || o.id::text || ':' || (o.version + 1)::text);
  end if;
  -- an approved payment rests on the terms it was approved for
  perform app.payment_recheck(o.id, p_actor, 'Order ' || o.po_no || ' changed.');
  perform app.order_recover(o.id, p_actor);
  perform app.log_event(p_actor, case c.kind when 'cancel' then 'PR10' else 'PR09' end, 'buy_order', o.id, o.po_no, o.project_id, o.state, v_state, o.version + 1, c.reason, jsonb_build_object('change', c.ref));
  return jsonb_build_object('order_id', o.id, 'version', o.version + 1);
end $$;
