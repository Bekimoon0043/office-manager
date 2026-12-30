-- Volume 17: decisions, reads for the pages, what waits for whom, the automatic run, forms and privileges.

create or replace function app.ex_type(p_type text)
returns boolean language sql immutable set search_path = '' as $$ select p_type in ('ex_record', 'ex_unit', 'ws_definition', 'ws_alternative', 'ws_order', 'ws_rate', 'ws_cost', 'sw_release', 'cu_plan', 'cu_entitlement', 'ev_event', 'bd_rule', 'es_hold', 'es_change') $$;
alter function app.apply_approval(uuid, uuid) rename to apply_approval_office;
create or replace function app.apply_approval(p_request uuid, p_actor uuid)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare r public.approval_requests; g text; v jsonb;
begin
  select * into r from public.approval_requests where id = p_request; if not coalesce(app.ex_type(r.subject_type), false) then return app.apply_approval_office(p_request, p_actor); end if;
  select reason into g from public.approval_gates where request_id = r.id and decided_by = p_actor order by decided_at desc limit 1;
  execute format('select app.%I($1, $2, $3, $4)', 'decide_' || r.subject_type) into v using r, p_actor, 'approve', g; return v;
end $$;
alter function app.apply_rejection(uuid, uuid, text, text, jsonb) rename to apply_rejection_office;
create or replace function app.apply_rejection(p_request uuid, p_actor uuid, p_outcome text, p_reason text, p_extra jsonb)
returns void language plpgsql security definer set search_path = '' as $$
declare r public.approval_requests; v jsonb;
begin
  select * into r from public.approval_requests where id = p_request; if not coalesce(app.ex_type(r.subject_type), false) then perform app.apply_rejection_office(p_request, p_actor, p_outcome, p_reason, p_extra); return; end if;
  execute format('select app.%I($1, $2, $3, $4)', 'decide_' || r.subject_type) into v using r, p_actor, p_outcome, p_reason;
end $$;

insert into public.actions (code, title, matrix, initiator, decision, control, maker_may_decide, implemented, source_ref) values
  ('EXT', 'Approve an optional function', 'shared', 'EMP', 'MGT + FIN when funded', 'Fixed people, places, products and dates. A fresh release before use. A way to stop.', false, true, 'Vol 17 EX01-EX12, X01'),
  ('EXU', 'Open a separate company', 'shared', 'MGT', 'MGT + MGT', 'Two managers confirm. Access, books and records stay apart.', true, true, 'Vol 17 EX12'),
  ('EXD', 'Release a product definition', 'shared', 'ENG', 'TEC', 'Current drawing, materials, operations, checks. No cycle in the materials.', false, true, 'Vol 17 EX01, X02'),
  ('EXO', 'Approve a production order', 'shared', 'Planner', 'TEC + FIN when money is spent', 'The definition, quantity, destinations and dates are fixed.', false, true, 'Vol 17 EX02, X03'),
  ('EXC', 'Approve production cost', 'shared', 'ACC', 'FIN', 'Every value has a source. The split adds up to the total.', false, true, 'Vol 17 EX05, X07'),
  ('EXP', 'Approve a product plan', 'shared', 'LEAD', 'MGT', 'Price, notice, support and cancellation are stated.', false, true, 'Vol 17 EX07'),
  ('EXN', 'Approve customer access', 'shared', 'Support owner', 'Product lead', 'The agreement, the plan, the seats and the dates agree.', false, true, 'Vol 17 EX07, X09'),
  ('EXV', 'Approve a paid event', 'shared', 'Organizer', 'MGT', 'Price, cancellation and payment exceptions are stated before tickets are sold.', false, true, 'Vol 17 EX08'),
  ('EXR', 'Approve bidding rules', 'shared', 'Operator', 'MGT', 'Direction, time, ties, withdrawal, fees and disputes are fixed.', false, true, 'Vol 17 EX09'),
  ('EXH', 'Confirm a unit reservation', 'shared', 'Civil lead', 'Authorized manager', 'The first confirmed reservation wins. It ends by itself.', false, true, 'Vol 17 EX10, X13'),
  ('EXG', 'Approve a change in a unit', 'shared', 'Project owner', 'TEC + FIN', 'Services, packages, cost and time are stated. The earlier drawing stays.', false, true, 'Vol 17 EX10');
update public.actions set implemented = true where code = 'A10';

-- Adds the name beside every person key: lead_id gives lead_name.
create or replace function app.nm(j jsonb, variadic k text[])
returns jsonb language sql stable security definer set search_path = '' as $$ select j || coalesce((select jsonb_object_agg(regexp_replace(x, '_id$', '') || '_name', app.person_name((j ->> x)::uuid)) from unnest(k) x), '{}'::jsonb) $$;
create or replace function app.jl(j jsonb) returns jsonb language sql immutable set search_path = '' as $$ select coalesce(j, '[]'::jsonb) $$;

-- ---------------------------------------------------------------------------------------------
-- Who sees what
-- ---------------------------------------------------------------------------------------------
create or replace function app.ws_sees(m uuid)
returns boolean language sql stable security definer set search_path = '' as $$
  select app.person_is_active(m) and exists (select 1 from public.ex_records where code between 'EX01' and 'EX05') and (exists (select 1 from generate_series(1, 5) g where app.ex_sees(m, 'EX0' || g)) or exists (select 1 from public.ws_steps where m in (owner_id, inspector_id) and ended_at is null) or exists (select 1 from public.ws_checks where reviewer_id = m) or exists (select 1 from public.ex_units where kind in ('location', 'work_center') and m in (lead_id, alternate_id)) or exists (select 1 from public.ws_impacts where owner_id = m))
$$;
create or replace function app.sw_sees(m uuid)
returns boolean language sql stable security definer set search_path = '' as $$
  select app.person_is_active(m) and (app.ex_sees(m, 'EX06') or app.ex_sees(m, 'EX07')) or exists (select 1 from public.sw_products where m in (lead_id, support_id, alternate_id)) or exists (select 1 from public.sw_releases where m in (operator_id, reviewer_id)) or exists (select 1 from public.sw_work where m in (developer_id, reviewer_id, budget_owner_id))
$$;
create or replace function app.sp_sees(m uuid, z public.sp_zones)
returns boolean language sql stable security definer set search_path = '' as $$ select app.person_can_read_project(m, z.project_id) $$;
create or replace function app.ex_area(m uuid, p_area text)
returns boolean language sql stable security definer set search_path = '' as $$
  select case p_area when 'workshop' then app.ws_sees(m) when 'products' then app.sw_sees(m) or exists (select 1 from public.cu_customers c where app.cu_reads(m, c.id))
    when 'events' then app.ex_sees(m, 'EX08') or exists (select 1 from public.ev_organizers where m = any (operators) or support_id = m) when 'bidding' then app.bd_works(m)
    when 'estate' then app.ex_sees(m, 'EX10') when 'spaces' then app.ex_sees(m, 'EX11') or exists (select 1 from public.sp_zones z where app.sp_sees(m, z)) else false end
$$;
create or replace function public.growth_mine()
returns jsonb language plpgsql stable security definer set search_path = '' as $$
declare m uuid := app.current_person_id(); v_on boolean := exists (select 1 from public.ex_records where revision_id is not null);
begin
  if m is null then return '{}'::jsonb; end if;
  -- an area appears once its function was approved for the first time
  return jsonb_build_object('growth', app.person_has_role(m, 'MGT') or app.person_has_role(m, 'AUD') or exists (select 1 from public.ex_revisions where m = any (people) or m in (pilot_owner_id, alternate_id, proposed_by, cost_owner_id)) or exists (select 1 from public.ex_units where m in (lead_id, alternate_id)) or exists (select 1 from public.ex_steps where owner_id = m),
    'workshop', v_on and app.ws_sees(m), 'products', v_on and exists (select 1 from public.ex_records where code in ('EX06', 'EX07') and revision_id is not null) and app.ex_area(m, 'products'), 'events', v_on and exists (select 1 from public.ex_records where code = 'EX08' and revision_id is not null) and app.ex_area(m, 'events'),
    'bidding', v_on and exists (select 1 from public.ex_records where code = 'EX09' and revision_id is not null) and app.ex_area(m, 'bidding'), 'estate', v_on and exists (select 1 from public.ex_records where code = 'EX10' and revision_id is not null) and app.ex_area(m, 'estate'), 'spaces', v_on and exists (select 1 from public.ex_records where code = 'EX11' and revision_id is not null) and app.ex_area(m, 'spaces'));
end $$;

-- Evidence follows the record it belongs to.
alter function app.person_can_read_document(uuid, uuid) rename to person_can_read_document_rollout;
create or replace function app.person_can_read_document(p_person uuid, p_document uuid)
returns boolean language sql stable security definer set search_path = '' as $$
  select coalesce(app.person_can_read_document_rollout(p_person, p_document), false) or (app.person_is_active(p_person) and (
       exists (select 1 from public.ws_definitions d where p_document in (d.drawing_id, d.test_id) and (d.owner_id = p_person or exists (select 1 from public.ws_orders o where o.definition_id = d.id and app.ws_lead(p_person, o.workshop_id)) or exists (select 1 from public.ws_steps s join public.ws_parts t on t.id = s.part_id join public.ws_orders o on o.id = t.order_id where t.definition_id = d.id and o.state = 'released' and s.ended_at is null and p_person in (s.owner_id, s.inspector_id, o.planner_id, o.engineer_id))))
    or exists (select 1 from public.ws_inspections i join public.ws_units u on u.id = i.unit_id join public.ws_orders o on o.id = u.order_id where i.document_id = p_document and (p_person in (o.engineer_id, o.planner_id, i.reviewer_id) or app.ws_lead(p_person, o.workshop_id)))
    or exists (select 1 from public.cu_customers c where c.document_id = p_document and app.cu_reads(p_person, c.id)) or exists (select 1 from public.cu_renewals n join public.cu_entitlements e on e.id = n.entitlement_id where n.document_id = p_document and app.cu_reads(p_person, e.customer_id))
    or exists (select 1 from public.sw_releases r join public.sw_products s on s.id = r.product_id where r.document_id = p_document and (p_person in (r.operator_id, r.reviewer_id, r.created_by) or app.sw_leads(p_person, s)))
    or exists (select 1 from public.bd_listings l where l.document_id = p_document and (l.reviewer_id = p_person or (app.bd_works(p_person) and l.state <> 'draft')))
    or exists (select 1 from public.ex_steps s join public.ex_units u on u.id = s.unit_id where s.document_id = p_document and (p_person in (u.lead_id, u.alternate_id) or app.person_has_role(p_person, 'MGT')))
    or exists (select 1 from public.sp_checks k where k.document_id = p_document and k.reviewer_id = p_person) or exists (select 1 from public.sp_interfaces i where i.document_id = p_document and p_person in (i.giver_id, i.receiver_id))))
$$;
-- The open decision about a record, for those who may read it.
create or replace function app.ex_request(p_type text, p_id uuid)
returns uuid language sql stable security definer set search_path = '' as $$ select id from public.approval_requests where subject_type = p_type and subject_id = p_id and state = 'open' and app.can_read_request(id) limit 1 $$;
-- Material issued for production is part of its order, so whoever follows the order can open the issue.
alter function app.can_read_stock(text, uuid) rename to can_read_stock_store;
create or replace function app.can_read_stock(p_type text, p_id uuid)
returns boolean language sql stable security definer set search_path = '' as $$
  select coalesce(app.can_read_stock_store(p_type, p_id), false) or (p_type = 'issue' and app.ws_sees(app.current_person_id()) and exists (select 1 from public.stock_issues k join public.stock_reservations r on r.id = k.reservation_id join public.ws_needs n on n.demand_id = r.demand_id where k.id = p_id))
$$;
-- Whether the page of a record that uses a document opens for the reader.
create or replace function public.growth_page(p_type text, p_id uuid)
returns boolean language plpgsql stable security definer set search_path = '' as $$
declare m uuid := app.current_person_id();
begin
  if m is null then return false; end if;
  return coalesce(case when p_type like 'ws!_%' escape '!' then app.ws_sees(m) when p_type like 'sw!_%' escape '!' then app.sw_sees(m) when p_type like 'ex!_%' escape '!' then true
    when p_type = 'cu_customer' then app.cu_reads(m, p_id) when p_type = 'es_unit' then exists (select 1 from public.es_units u where u.id = p_id and app.es_reads(m, u.project_id))
    when p_type = 'sp_zone' then exists (select 1 from public.sp_zones z where z.id = p_id and app.sp_sees(m, z)) when p_type like 'bd!_%' escape '!' then app.bd_works(m) when p_type = 'ev_event' then app.ex_area(m, 'events') end, false);
end $$;

create index ws_definitions_drawing_idx on public.ws_definitions (drawing_id);
create index ws_definitions_test_idx on public.ws_definitions (test_id) where test_id is not null;
create index ws_inspections_document_idx on public.ws_inspections (document_id) where document_id is not null;
create index cu_customers_document_idx on public.cu_customers (document_id) where document_id is not null;
create index cu_renewals_document_idx on public.cu_renewals (document_id) where document_id is not null;
create index sw_releases_document_idx on public.sw_releases (document_id) where document_id is not null;
create index bd_listings_document_idx on public.bd_listings (document_id) where document_id is not null;
create index ex_steps_document_idx on public.ex_steps (document_id) where document_id is not null;
create index sp_checks_document_idx on public.sp_checks (document_id) where document_id is not null;
create index sp_interfaces_document_idx on public.sp_interfaces (document_id) where document_id is not null;

-- ---------------------------------------------------------------------------------------------
-- Growth
-- ---------------------------------------------------------------------------------------------
create or replace function app.ex_mode(p_code text)
returns text language sql stable security definer set search_path = '' as $$
  select case when r.id is null then 'off' when a.stopped_at is not null then 'stopped' when (app.ex_live(p_code)).id is not null then 'on' when exists (select 1 from public.ex_revisions where record_id = r.id and state = 'open') then 'asked' when a.id is not null then 'over' when r.state in ('trial', 'use') then 'approved' when r.state = 'deferred' then 'deferred' when r.state = 'rejected' then 'rejected' else 'off' end
    from (select 1) one left join public.ex_records r on r.code = p_code left join public.ex_activations a on a.record_id = r.id and a.ended_at is null
$$;
create or replace function app.ex_measure_sum(p_record uuid, p_basis text)
returns jsonb language sql stable security definer set search_path = '' as $$
  -- counts are added first. A rate is never an average of rates
  select case when count(*) = 0 or sum(cases) = 0 then jsonb_build_object('cases', coalesce(sum(cases), 0)) else jsonb_build_object('cases', sum(cases), 'minutes_per_case', round((sum(handling_minutes) + sum(checking_minutes) + sum(support_minutes))::numeric / sum(cases), 1), 'corrections', sum(corrections), 'unresolved', sum(unresolved)) end from public.ex_measures where record_id = p_record and basis = p_basis
$$;
create or replace function public.growth_home()
returns jsonb language plpgsql stable security definer set search_path = '' as $$
declare m uuid := app.current_person_id();
begin
  if m is null then return null; end if;
  return jsonb_build_object('manages', app.person_has_role(m, 'MGT'), 'functions', (select jsonb_agg(jsonb_build_object('code', c.code, 'title', c.title, 'purpose', c.purpose, 'mode', app.ex_mode(c.code), 'record_id', r.id, 'ref', r.ref, 'mine', app.ex_in(m, c.code), 'ends_on', v.ends_on, 'owner', app.person_name(v.pilot_owner_id), 'review_on', (select x.review_on from public.ex_revisions x where x.record_id = r.id and x.state = 'deferred' order by x.no desc limit 1)) order by c.code) from public.ex_catalogue c left join public.ex_records r on r.code = c.code left join public.ex_revisions v on v.id = r.revision_id),
    'units', app.jl((select jsonb_agg(jsonb_build_object('id', u.id, 'ref', u.ref, 'kind', u.kind, 'name', u.name, 'state', u.state, 'lead', app.person_name(u.lead_id), 'open_steps', (select count(*) from public.ex_steps where unit_id = u.id and state <> 'checked'), 'parent', (select name from public.ex_units where id = u.parent_id)) order by u.state = 'closed', u.kind, u.name) from public.ex_units u where app.person_has_role(m, 'MGT') or app.person_has_role(m, 'AUD') or m in (u.lead_id, u.alternate_id) or exists (select 1 from public.ex_steps where unit_id = u.id and owner_id = m) or app.ex_in(m, 'EX12') or app.ex_in(m, 'EX02'))),
    'can_unit', app.person_has_role(m, 'MGT') and ((app.ex_live('EX12')).id is not null or (app.ex_live('EX02')).id is not null), 'wide', (app.ex_live('EX12')).id is not null);
end $$;
create or replace function public.get_growth(p_code text)
returns jsonb language plpgsql stable security definer set search_path = '' as $$
declare m uuid := app.current_person_id(); k public.ex_catalogue; r public.ex_records; v public.ex_revisions; a public.ex_activations; v_full boolean;
begin
  select * into k from public.ex_catalogue where code = p_code; if m is null or k.code is null then return null; end if; select * into r from public.ex_records where code = k.code; select * into v from public.ex_revisions where id = r.revision_id; select * into a from public.ex_activations where record_id = r.id and ended_at is null;
  v_full := app.person_has_role(m, 'MGT') or app.person_has_role(m, 'AUD') or app.is_authority_holder(m, 'FIN') or exists (select 1 from public.ex_revisions where record_id = r.id and (m = any (people) or m in (pilot_owner_id, alternate_id, proposed_by, cost_owner_id)));
  return to_jsonb(k) || jsonb_build_object('mode', app.ex_mode(k.code), 'ref', r.ref, 'record_id', r.id, 'state', r.state, 'full', v_full, 'revision_id', r.revision_id,
    'revisions', case when v_full then app.jl((select jsonb_agg(app.nm(to_jsonb(x) - 'people' - 'location_ids', 'pilot_owner_id', 'alternate_id', 'cost_owner_id', 'proposed_by', 'decided_by') || jsonb_build_object('people', x.people, 'people_names', (select jsonb_agg(app.person_name(q) order by app.person_name(q)) from unnest(x.people) q), 'location_ids', x.location_ids, 'places', app.jl((select jsonb_agg(name order by name) from public.stock_locations where id = any (x.location_ids)))) order by x.no desc) from public.ex_revisions x where x.record_id = r.id)) else '[]'::jsonb end,
    'activation', case when a.id is not null and v_full then app.nm(to_jsonb(a), 'started_by', 'stopped_by') || jsonb_build_object('release', (select jsonb_build_object('id', z.id, 'ref', z.ref, 'title', z.title, 'readable', app.ro_reads(m, z.id)) from public.ro_releases z where z.id = a.release_id)) end,
    'restarts', case when v_full then app.jl((select jsonb_agg(app.nm(to_jsonb(q), 'restarted_by') order by q.id desc) from public.ex_restarts q join public.ex_activations y on y.id = q.activation_id where y.record_id = r.id)) else '[]'::jsonb end,
    'measures', case when v_full then app.jl((select jsonb_agg(app.nm(to_jsonb(q), 'recorded_by') || jsonb_build_object('document', case when q.document_id is not null then app.doc_brief(q.document_id) end) order by q.from_on desc, q.basis) from public.ex_measures q where q.record_id = r.id)) else '[]'::jsonb end, 'before', app.ex_measure_sum(r.id, 'before'), 'trial_sum', app.ex_measure_sum(r.id, 'trial'),
    'releases', app.jl((select jsonb_agg(jsonb_build_object('value', z.id, 'label', z.ref || ' ' || z.title) order by z.created_at desc) from public.ro_releases z where z.state = 'live' and z.created_at >= v.decided_at and not exists (select 1 from public.ex_activations where release_id = z.id))),
    'approval', app.last_approval('ex_record', r.id), 'history', case when v_full then app.history('ex_record', r.id) else '[]'::jsonb end,
    'can', jsonb_build_object('manage', app.person_has_role(m, 'MGT'), 'propose', not exists (select 1 from public.ex_revisions where record_id = r.id and state = 'open'), 'use', r.state in ('trial', 'use') and (select count(distinct basis) from public.ex_measures where record_id = r.id) = 2, 'stop', app.ex_mode(k.code) = 'on' and (app.person_has_role(m, 'MGT') or coalesce(m in (v.pilot_owner_id, v.alternate_id), false)), 'measure', v.id is not null and coalesce(m = any (v.people) or m in (v.pilot_owner_id, v.alternate_id), false)));
end $$;
create or replace function public.get_growth_unit(p_id uuid)
returns jsonb language plpgsql stable security definer set search_path = '' as $$
declare m uuid := app.current_person_id(); u public.ex_units; v_mgt boolean := app.person_has_role(app.current_person_id(), 'MGT'); c public.routing_changes;
begin
  select * into u from public.ex_units where id = p_id; if m is null or u.id is null or not (v_mgt or app.person_has_role(m, 'AUD') or m in (u.lead_id, u.alternate_id) or exists (select 1 from public.ex_steps where unit_id = u.id and owner_id = m) or app.ex_in(m, 'EX12') or app.ex_in(m, 'EX02') or app.is_authority_holder(m, 'FIN')) then return null; end if;
  return app.nm(to_jsonb(u), 'lead_id', 'alternate_id', 'created_by', 'opened_by') || jsonb_build_object('parent', (select jsonb_build_object('id', id, 'name', name) from public.ex_units where id = u.parent_id), 'place', (select jsonb_build_object('id', id, 'name', name) from public.stock_locations where id = u.location_id),
    'children', app.jl((select jsonb_agg(jsonb_build_object('id', id, 'name', name, 'state', state, 'capability', capability) order by name) from public.ex_units where parent_id = u.id)),
    'steps', app.jl((select jsonb_agg(app.nm(to_jsonb(s), 'owner_id', 'done_by', 'checked_by') || jsonb_build_object('document', case when s.document_id is not null then app.doc_brief(s.document_id) end, 'can_do', s.owner_id = m and s.state in ('open', 'returned') and u.state = 'setup', 'can_check', s.state = 'done' and s.done_by <> m and case when s.by_finance then app.is_authority_holder(m, 'FIN') else m = u.lead_id or v_mgt end) order by s.state = 'checked', s.due_on, s.title) from public.ex_steps s where s.unit_id = u.id)),
    'downtimes', app.jl((select jsonb_agg(app.nm(to_jsonb(d), 'recorded_by') order by d.starts_at) from public.ws_downtimes d where d.center_id = u.id and d.cancelled_at is null and d.ends_at > now())), 'days', case when u.kind = 'work_center' then (select jsonb_agg(app.ws_capacity(u.id, app.business_date() + g, 0, 0, 0) order by g) from generate_series(0, 6) g) end,
    'routing', (select jsonb_build_object('tec', app.person_name(app.unit_authority('TEC', u.id)), 'fin', app.person_name(app.unit_authority('FIN', u.id)), 'own', exists (select 1 from public.authority_assignments where unit_id = u.id and (valid_until is null or valid_until > now())))),
    'approval', app.last_approval('ex_unit', u.id), 'history', app.history('ex_unit', u.id), 'can', jsonb_build_object('manage', v_mgt and u.state <> 'closed', 'assign', u.state = 'setup' and (v_mgt or m = u.lead_id), 'down', u.kind = 'work_center' and u.state <> 'closed' and (m in (u.lead_id, u.alternate_id) or app.ws_lead(m, u.parent_id))));
end $$;

-- ---------------------------------------------------------------------------------------------
-- Workshop
-- ---------------------------------------------------------------------------------------------
create or replace function app.ws_order_row(o public.ws_orders)
returns jsonb language sql stable security definer set search_path = '' as $$
  select jsonb_build_object('id', o.id, 'ref', o.ref, 'state', o.state, 'item', i.name, 'unit', i.unit, 'variant', d.variant, 'revision', d.revision, 'quantity', o.quantity, 'accepted', (select coalesce(sum(quantity), 0) from public.ws_units where order_id = o.id and state = 'accepted'), 'held', (select coalesce(sum(quantity), 0) from public.ws_units where order_id = o.id and state = 'held'), 'waiting', (select coalesce(sum(quantity), 0) from public.ws_units where order_id = o.id and state = 'ready'),
    'due_on', o.due_on, 'starts_on', o.starts_on, 'planner', app.person_name(o.planner_id), 'workshop', (select name from public.ex_units where id = o.workshop_id), 'late', o.state in ('ready', 'released') and o.due_on < app.business_date(), 'short', (select count(*) from public.ws_shortages s join public.ws_needs n on n.id = s.need_id where n.order_id = o.id and s.settled_at is null), 'change', exists (select 1 from public.ws_changes where order_id = o.id and state <> 'done'), 'route', o.route, 'closed_at', o.closed_at)
    from public.ws_definitions d join public.stock_items i on i.id = d.item_id where d.id = o.definition_id
$$;
create or replace function app.people_list(p_role text default null)
returns jsonb language sql stable security definer set search_path = '' as $$ select app.jl((select jsonb_agg(jsonb_build_object('value', id, 'label', full_name) order by full_name) from public.people where app.person_is_active(id) and (p_role is null or app.stock_role(id, p_role)))) $$;
create or replace function app.unit_list(p_kind text, p_parent uuid default null)
returns jsonb language sql stable security definer set search_path = '' as $$ select app.jl((select jsonb_agg(jsonb_build_object('value', id, 'label', name) order by name) from public.ex_units where kind = p_kind and state = 'open' and (p_parent is null or parent_id = p_parent))) $$;
create or replace function public.workshop_choices()
returns jsonb language plpgsql stable security definer set search_path = '' as $$
declare m uuid := app.current_person_id();
begin
  if not coalesce(app.ws_sees(m), false) then return null; end if;
  return jsonb_build_object('items', app.jl((select jsonb_agg(jsonb_build_object('value', id, 'label', name || coalesce(' ' || model, '') || ' (' || ref || ', ' || unit || ')') order by name) from public.stock_items where state not in ('retired', 'draft'))), 'places', app.jl((select jsonb_agg(jsonb_build_object('value', id, 'label', name) order by name) from public.stock_locations where is_active)), 'definitions', app.jl((select jsonb_agg(jsonb_build_object('value', d.id, 'label', i.name || coalesce(' ' || d.variant, '') || ', revision ' || d.revision) order by i.name, d.revision) from public.ws_definitions d join public.stock_items i on i.id = d.item_id where d.state = 'approved')),
    'workshops', app.unit_list('location'), 'centers', app.unit_list('work_center'), 'cost_centers', app.unit_list('cost_center'), 'engineers', app.people_list('ENG'), 'reviewers', app.people_list('REV'), 'people', app.people_list(),
    'projects', app.jl((select jsonb_agg(jsonb_build_object('value', id, 'label', ref || ' ' || name) order by ref) from public.projects where app.person_can_read_project(m, id) and stage not in ('closed', 'cancelled'))), 'packages', app.jl((select jsonb_agg(jsonb_build_object('value', w.id, 'label', q.ref || ' ' || w.code || ' ' || w.name) order by q.ref, w.code) from public.work_packages w join public.projects q on q.id = w.project_id where w.state not in ('cancelled', 'complete') and app.person_can_read_project(m, q.id) and q.stage not in ('closed', 'cancelled'))),
    'documents', app.jl((select jsonb_agg(jsonb_build_object('value', d.id, 'label', d.ref || ' ' || d.title) order by d.ref) from (select * from public.documents q where q.status = 'active' and app.person_can_read_document(m, q.id) order by q.created_at desc limit 200) d)),
    'orders', app.jl((select jsonb_agg(jsonb_build_object('value', id, 'label', ref) order by ref) from public.ws_orders where state in ('ready', 'released'))),
    'buys', app.jl((select jsonb_agg(jsonb_build_object('value', id, 'label', ref || case when requester_id = m then ' ' || title else '' end) order by ref desc) from public.buy_requests where state = 'sent')));
end $$;
create or replace function public.workshop_home()
returns jsonb language plpgsql stable security definer set search_path = '' as $$
declare m uuid := app.current_person_id();
begin
  if not coalesce(app.ws_sees(m), false) then return null; end if;
  return jsonb_build_object('orders', app.jl((select jsonb_agg(app.ws_order_row(o) order by o.state in ('closed', 'cancelled'), o.due_on) from (select * from public.ws_orders order by state in ('closed', 'cancelled'), created_at desc limit 200) o)),
    'definitions', app.jl((select jsonb_agg(jsonb_build_object('id', d.id, 'ref', d.ref, 'item', i.name, 'variant', d.variant, 'revision', d.revision, 'state', d.state, 'owner', app.person_name(d.owner_id), 'effective_from', d.effective_from, 'problem', case when d.state = 'approved' then app.ws_drawing_problem(d.drawing_id, d.drawing_revision_id) end) order by d.state = 'withdrawn', i.name, d.created_at desc) from public.ws_definitions d join public.stock_items i on i.id = d.item_id)),
    'shortages', app.jl((select jsonb_agg(jsonb_build_object('id', s.id, 'order_id', o.id, 'order', o.ref, 'item', i.name, 'unit', i.unit, 'quantity', s.quantity, 'pieces', s.pieces, 'cut_length', n.cut_length, 'owner', app.person_name(s.owner_id), 'needed_on', o.starts_on, 'buy', (select ref from public.buy_requests where id = s.buy_request_id)) order by o.starts_on) from public.ws_shortages s join public.ws_needs n on n.id = s.need_id join public.ws_orders o on o.id = n.order_id join public.stock_items i on i.id = n.item_id where s.settled_at is null)),
    'centers', app.jl((select jsonb_agg(jsonb_build_object('id', u.id, 'name', u.name, 'state', u.state, 'capability', u.capability, 'today', app.ws_capacity(u.id, app.business_date(), 0, 0, 0)) order by u.name) from public.ex_units u where u.kind = 'work_center' and u.state <> 'closed')),
    'mine', app.jl((select jsonb_agg(jsonb_build_object('order_id', o.id, 'order', o.ref, 'step', q.title, 'left', t.quantity - app.ws_done(s.id), 'inspector', s.inspector_id = m, 'item', i.name) order by o.due_on, s.seq) from public.ws_steps s join public.ws_parts t on t.id = s.part_id join public.ws_orders o on o.id = s.order_id join public.ws_operations q on q.id = s.operation_id join public.ws_definitions d on d.id = t.definition_id join public.stock_items i on i.id = d.item_id where o.state = 'released' and s.ended_at is null and m in (s.owner_id, s.inspector_id) and (app.ws_done(s.id) < t.quantity or (s.inspector_id = m and s.passed_at is null)))),
    'rates', case when app.ex_sees(m, 'EX05') or app.is_authority_holder(m, 'FIN') then app.jl((select jsonb_agg(app.nm(to_jsonb(r), 'proposed_by', 'decided_by') || jsonb_build_object('center', (select name from public.ex_units where id = r.center_id)) order by r.starts_on desc) from public.ws_rates r)) end,
    'questions', app.jl((select jsonb_agg(app.nm(to_jsonb(q), 'opened_by') || jsonb_build_object('item', i.name, 'lot', coalesce(b.serial, b.lot_no, b.ref)) order by q.opened_at desc) from public.ws_questions q join public.stock_batches b on b.id = q.batch_id join public.stock_items i on i.id = b.item_id where q.closed_at is null)),
    'can', jsonb_build_object('define', app.ex_in(m, 'EX01') and app.stock_role(m, 'ENG'), 'plan', app.ex_in(m, 'EX02'), 'rate', app.ex_in(m, 'EX05') and app.stock_role(m, 'ACC'), 'cost', app.ex_sees(m, 'EX05') or app.is_authority_holder(m, 'FIN')));
end $$;
create or replace function public.get_workshop_definition(p_id uuid)
returns jsonb language plpgsql stable security definer set search_path = '' as $$
declare m uuid := app.current_person_id(); d public.ws_definitions; i public.stock_items; v_eng boolean;
begin
  select * into d from public.ws_definitions where id = p_id; if d.id is null or not coalesce(app.ws_sees(m) or app.is_authority_holder(m, 'TEC'), false) then return null; end if; select * into i from public.stock_items where id = d.item_id; v_eng := app.ex_in(m, 'EX01') and (d.owner_id = m or app.stock_role(m, 'ENG'));
  return app.nm(to_jsonb(d), 'owner_id', 'created_by', 'approved_by') || jsonb_build_object('item', i.name, 'item_ref', i.ref, 'unit', i.unit, 'tracking', i.tracking, 'drawing', app.doc_brief(d.drawing_id, d.drawing_revision_id), 'test', case when d.test_id is not null then app.doc_brief(d.test_id, d.test_revision_id) end, 'drawing_problem', app.ws_drawing_problem(d.drawing_id, d.drawing_revision_id), 'cycle', app.ws_cycle(d.id), 'blocks', to_jsonb(app.ws_def_blocks(d.id)),
    'materials', app.jl((select jsonb_agg(to_jsonb(q) || jsonb_build_object('item', x.name, 'item_ref', x.ref, 'stock_unit', x.unit, 'place', (select name from public.stock_locations where id = q.location_id), 'made', exists (select 1 from public.ws_definitions where item_id = q.item_id and state = 'approved'), 'alternatives', app.jl((select jsonb_agg(app.nm(to_jsonb(a), 'proposed_by', 'decided_by') || jsonb_build_object('item', (select name from public.stock_items where id = a.item_id))) from public.ws_alternatives a where a.material_id = q.id))) order by q.line_no) from public.ws_materials q join public.stock_items x on x.id = q.item_id where q.definition_id = d.id)),
    'operations', app.jl((select jsonb_agg(to_jsonb(q) || jsonb_build_object('center', (select name from public.ex_units where id = q.center_id)) order by q.seq) from public.ws_operations q where q.definition_id = d.id)), 'tools', app.jl((select jsonb_agg(jsonb_build_object('id', x.id, 'item', x.name) order by x.name) from public.ws_tools q join public.stock_items x on x.id = q.item_id where q.definition_id = d.id)),
    'checks', app.jl((select jsonb_agg(app.nm(to_jsonb(q), 'reviewer_id') order by q.line_no) from public.ws_checks q where q.definition_id = d.id)), 'others', app.jl((select jsonb_agg(jsonb_build_object('id', q.id, 'ref', q.ref, 'revision', q.revision, 'variant', q.variant, 'state', q.state) order by q.created_at desc) from public.ws_definitions q where q.item_id = d.item_id and q.id <> d.id)),
    'orders', app.jl((select jsonb_agg(jsonb_build_object('id', q.id, 'ref', q.ref, 'state', q.state, 'quantity', q.quantity) order by q.created_at desc) from public.ws_orders q where q.definition_id = d.id)), 'approval', app.last_approval('ws_definition', d.id), 'history', app.history('ws_definition', d.id),
    'can', jsonb_build_object('edit', v_eng and d.state in ('draft', 'returned'), 'revise', v_eng and d.state in ('approved', 'withdrawn'), 'withdraw', d.state = 'approved' and (d.owner_id = m or app.is_authority_holder(m, 'TEC')), 'alternative', v_eng and d.state = 'approved'));
end $$;
create or replace function public.get_workshop_order(p_id uuid)
returns jsonb language plpgsql stable security definer set search_path = '' as $$
declare m uuid := app.current_person_id(); o public.ws_orders; v_lead boolean; v_eng boolean; v_cost boolean; v_tec boolean; d public.ws_definitions; v_loc uuid;
begin
  select * into o from public.ws_orders where id = p_id; if o.id is null or not coalesce(app.ws_sees(m) or app.is_authority_holder(m, 'TEC') or app.is_authority_holder(m, 'FIN'), false) then return null; end if;
  select * into d from public.ws_definitions where id = o.definition_id; v_lead := app.ws_lead(m, o.workshop_id); v_tec := app.unit_authority('TEC', o.workshop_id) = m; v_cost := app.ex_sees(m, 'EX05') or app.is_authority_holder(m, 'FIN'); v_eng := o.engineer_id = m or app.stock_role(m, 'ENG'); select location_id into v_loc from public.ex_units where id = o.workshop_id;
  return app.nm(to_jsonb(o), 'planner_id', 'engineer_id', 'released_by', 'closed_by') || app.ws_order_row(o) || jsonb_build_object('location_id', v_loc, 'cost_center', (select name from public.ex_units where id = o.cost_center_id), 'parent', (select jsonb_build_object('id', id, 'ref', ref) from public.ws_orders where id = o.parent_id), 'charter', (select jsonb_build_object('id', id, 'ref', ref, 'name', name) from public.projects where id = o.charter_id and app.person_can_read_project(m, id)), 'buy', (select ref from public.buy_requests where id = o.buy_request_id),
    'lines', app.jl((select jsonb_agg(to_jsonb(l) || jsonb_build_object('project', (select ref || ' ' || name from public.projects where id = l.project_id and app.person_can_read_project(m, id)), 'project_ref', (select ref from public.projects where id = l.project_id), 'package', (select code || ' ' || name from public.work_packages where id = l.package_id), 'destination', (select name from public.stock_locations where id = l.destination_id), 'sent', (select coalesce(sum(cardinality(x.unit_ids)), 0) from public.ws_dispatches x where x.line_id = l.id)) order by l.line_no) from public.ws_lines l where l.order_id = o.id)),
    'parts', app.jl((select jsonb_agg(jsonb_build_object('id', t.id, 'quantity', t.quantity, 'ended_at', t.ended_at, 'definition_id', t.definition_id, 'revision', q.revision, 'hold', app.ws_drawing_hold(t.id), 'drawing', app.doc_brief(q.drawing_id, q.drawing_revision_id)) order by t.created_at) from public.ws_parts t join public.ws_definitions q on q.id = t.definition_id where t.order_id = o.id)),
    'needs', app.jl((select jsonb_agg(to_jsonb(n) || jsonb_build_object('item', i.name, 'unit', i.unit, 'supply', case when o.state = 'released' then app.ws_need_supply(n) end, 'demand', (select jsonb_build_object('id', id, 'ref', ref, 'open', app.can_read_stock('demand', id)) from public.stock_demands where id = n.demand_id), 'shortage', (select to_jsonb(s) from public.ws_shortages s where s.need_id = n.id and s.settled_at is null), 'alternatives', app.jl((select jsonb_agg(jsonb_build_object('value', a.id, 'label', (select name from public.stock_items where id = a.item_id))) from public.ws_alternatives a where a.material_id = n.material_id and a.state = 'approved' and app.business_date() between a.starts_on and a.ends_on))) order by i.name) from public.ws_needs n join public.stock_items i on i.id = n.item_id where n.order_id = o.id and n.ended_at is null)),
    'steps', app.jl((select jsonb_agg(app.nm(to_jsonb(s), 'owner_id', 'inspector_id', 'passed_by') || jsonb_build_object('title', q.title, 'hold_point', q.hold_point, 'evidence', q.evidence, 'center', (select name from public.ex_units where id = q.center_id), 'center_id', q.center_id, 'done', app.ws_done(s.id), 'planned', (select quantity from public.ws_parts where id = s.part_id), 'setup', q.setup_minutes, 'run', q.run_minutes, 'last', not exists (select 1 from public.ws_steps z where z.part_id = s.part_id and z.seq > s.seq), 'bookings', app.jl((select jsonb_agg(app.nm(to_jsonb(b), 'person_id') || jsonb_build_object('center', (select name from public.ex_units where id = b.center_id)) order by b.starts_at) from public.ws_bookings b where b.step_id = s.id and b.cancelled_at is null))) order by s.ended_at is not null, s.seq) from public.ws_steps s join public.ws_operations q on q.id = s.operation_id where s.order_id = o.id and s.ended_at is null)),
    'units', app.jl((select jsonb_agg(app.nm(to_jsonb(u), 'hold_owner_id') || jsonb_build_object('attempts', (select count(*) from public.ws_inspections where unit_id = u.id), 'free', u.state = 'accepted' and exists (select 1 from public.stock_balances where batch_id = u.batch_id and status = 'accepted' and location_id = v_loc and quantity > 0), 'inspections', app.jl((select jsonb_agg(app.nm(to_jsonb(x), 'reviewer_id') || jsonb_build_object('document', case when x.document_id is not null then app.doc_brief(x.document_id) end) order by x.attempt) from public.ws_inspections x where x.unit_id = u.id))) order by u.no) from public.ws_units u where u.order_id = o.id)),
    'checks', app.jl((select jsonb_agg(app.nm(to_jsonb(q), 'reviewer_id') order by q.line_no) from public.ws_checks q where q.definition_id = d.id)),
    'runs', app.jl((select jsonb_agg(app.nm(to_jsonb(r), 'performed_by', 'entered_by', 'decided_by') || jsonb_build_object('step', (select q.title from public.ws_steps s join public.ws_operations q on q.id = s.operation_id where s.id = r.step_id)) order by r.started_at desc) from public.ws_runs r where r.order_id = o.id)),
    'balance', app.ws_balance(o.id), 'signed', app.ws_signed(o.id), 'issues', app.jl((select jsonb_agg(jsonb_build_object('id', k.id, 'ref', k.ref, 'item', i.name, 'unit', i.unit, 'lot', coalesce(b.serial, b.lot_no, b.ref), 'batch_id', b.id, 'quantity', k.quantity, 'received', k.received_quantity, 'left', app.issue_out(k.id), 'holder', app.person_name(k.holder_id), 'mine', k.holder_id = m) order by k.ref) from app.ws_issues(o.id) k join public.stock_batches b on b.id = k.batch_id join public.stock_items i on i.id = b.item_id)),
    'uses', app.jl((select jsonb_agg(jsonb_build_object('id', c.id, 'state', c.state, 'item', i.name, 'unit', i.unit, 'issue', k.ref, 'lines', x.lines, 'can_accept', c.state = 'reported' and app.stock_role(m, 'REV') and k.holder_id <> m) order by c.id) from (select closing_id, issue_id, jsonb_agg(jsonb_build_object('kind', kind, 'quantity', quantity, 'unit_no', (select no from public.ws_units where id = unit_id))) lines from public.ws_uses where order_id = o.id group by 1, 2) x join public.stock_closings c on c.id = x.closing_id join public.stock_issues k on k.id = x.issue_id join public.stock_batches b on b.id = k.batch_id join public.stock_items i on i.id = b.item_id)),
    'changes', app.jl((select jsonb_agg(app.nm(to_jsonb(c), 'opened_by', 'decided_by', 'restarted_by') || jsonb_build_object('from', (select revision from public.ws_definitions where id = c.from_id), 'to', (select revision from public.ws_definitions where id = c.to_id)) order by c.opened_at desc) from public.ws_changes c where c.order_id = o.id)),
    'outside', app.jl((select jsonb_agg(app.nm(to_jsonb(q), 'sent_by', 'closed_by') order by q.sent_on desc) from public.ws_outside q where q.order_id = o.id)), 'dispatches', app.jl((select jsonb_agg(jsonb_build_object('id', q.id, 'transfer_id', t.id, 'open', app.can_read_stock('transfer', t.id), 'ref', t.ref, 'state', t.state, 'count', cardinality(q.unit_ids)) order by q.created_at) from public.ws_dispatches q join public.stock_transfers t on t.id = q.transfer_id where q.order_id = o.id)),
    'costs', case when v_cost then app.jl((select jsonb_agg(app.nm(to_jsonb(c), 'prepared_by', 'decided_by') order by c.version desc) from public.ws_costs c where c.order_id = o.id)) end, 'close_blocks', case when o.state = 'released' then to_jsonb(app.ws_close_blocks(o.id)) else '[]'::jsonb end,
    'definitions', app.jl((select jsonb_agg(jsonb_build_object('value', q.id, 'label', 'Revision ' || q.revision) order by q.created_at desc) from public.ws_definitions q where q.item_id = d.item_id and q.state = 'approved' and q.id <> d.id)),
    'approval', app.last_approval('ws_order', o.id), 'cost_approval', case when v_cost then app.last_approval('ws_cost', (select id from public.ws_costs where order_id = o.id order by version desc limit 1)) end, 'history', app.history('ws_order', o.id),
    'can', jsonb_build_object('edit', o.planner_id = m and o.state in ('draft', 'returned'), 'release', o.state = 'ready' and v_lead and o.planner_id <> m, 'lead', v_lead and o.state = 'released', 'plan', o.state = 'released' and (v_lead or o.planner_id = m), 'review', app.stock_role(m, 'REV') and o.state = 'released', 'work', o.state = 'released' and (v_lead or exists (select 1 from public.ws_steps where order_id = o.id and owner_id = m and ended_at is null)), 'change', o.state = 'released' and v_eng, 'tec', coalesce(v_tec, false), 'hold', o.state = 'released' and (v_lead or o.engineer_id = m or app.stock_role(m, 'REV')), 'cost', app.ex_in(m, 'EX05') and app.stock_role(m, 'ACC'), 'close', o.state = 'released' and v_lead, 'cancel', o.state not in ('closed', 'cancelled') and (o.planner_id = m or v_lead or app.person_has_role(m, 'MGT')), 'store', o.state = 'released' and app.stock_keeps(m, v_loc)));
end $$;
create or replace function public.workshop_trace(p_q text default null, p_question uuid default null)
returns jsonb language plpgsql stable security definer set search_path = '' as $$
declare m uuid := app.current_person_id(); b public.stock_batches; q public.ws_questions; u public.ws_units; l text := btrim(coalesce(p_q, ''));
begin
  if not coalesce(app.ws_sees(m) or app.stock_staff(m), false) then return null; end if; if p_question is not null then select * into q from public.ws_questions where id = p_question; select * into b from public.stock_batches where id = q.batch_id; elsif l <> '' then select * into b from public.stock_batches where lower(l) in (lower(serial), lower(lot_no), lower(ref)) order by (lower(serial) = lower(l)) desc nulls last, created_at limit 1; end if;
  if b.id is null then return jsonb_build_object('found', false, 'questions', app.jl((select jsonb_agg(jsonb_build_object('id', x.id, 'ref', x.ref, 'reason', x.reason, 'closed_at', x.closed_at) order by x.closed_at is not null, x.opened_at desc) from public.ws_questions x))); end if; select * into u from public.ws_units where batch_id = b.id;
  return jsonb_build_object('found', true, 'batch_id', b.id, 'ref', b.ref, 'serial', b.serial, 'lot', b.lot_no, 'item', (select name from public.stock_items where id = b.item_id), 'unit', (select unit from public.stock_items where id = b.item_id), 'where', app.ws_where(b.id),
    'made', case when u.id is not null then jsonb_build_object('order_id', u.order_id, 'order', (select ref from public.ws_orders where id = u.order_id), 'no', u.no, 'revision', (select x.revision from public.ws_parts t join public.ws_definitions x on x.id = t.definition_id where t.id = u.part_id), 'accepted_at', u.accepted_at, 'materials', app.jl((select jsonb_agg(jsonb_build_object('item', i.name, 'unit', i.unit, 'quantity', x.quantity, 'lot', coalesce(k2.serial, k2.lot_no, k2.ref), 'issue', k.ref) order by i.name) from public.ws_uses x join public.stock_closings c on c.id = x.closing_id and c.state <> 'refused' join public.stock_issues k on k.id = x.issue_id join public.stock_batches k2 on k2.id = k.batch_id join public.stock_items i on i.id = k2.item_id where x.unit_id = u.id)),
        'work', app.jl((select jsonb_agg(jsonb_build_object('step', o.title, 'by', app.person_name(r.performed_by), 'at', r.stopped_at, 'kind', r.kind) order by r.started_at) from public.ws_runs r join public.ws_steps s on s.id = r.step_id join public.ws_operations o on o.id = s.operation_id where u.id = any (r.unit_ids) and r.state <> 'refused')), 'inspections', app.jl((select jsonb_agg(jsonb_build_object('attempt', attempt, 'result', result, 'by', app.person_name(reviewer_id), 'at', at) order by attempt) from public.ws_inspections where unit_id = u.id))) end,
    'reaches', app.jl((select jsonb_agg(jsonb_build_object('unit_id', x.id, 'serial', x.serial, 'no', x.no, 'order_id', x.order_id, 'order', o.ref, 'state', x.state, 'quantity', r.quantity, 'where', case when x.batch_id is not null then app.ws_where(x.batch_id) else '[]'::jsonb end) order by o.ref, x.no) from app.ws_reach(b.id) r join public.ws_units x on x.id = r.unit_id join public.ws_orders o on o.id = x.order_id)),
    'question', case when q.id is not null then app.nm(to_jsonb(q), 'opened_by', 'closed_by') || jsonb_build_object('document', case when q.document_id is not null then app.doc_brief(q.document_id) end, 'impacts', app.jl((select jsonb_agg(app.nm(to_jsonb(x), 'owner_id', 'settled_by') || jsonb_build_object('project', (select ref from public.projects where id = x.project_id), 'order', (select ref from public.ws_orders where id = x.order_id), 'mine', x.owner_id = m and x.settled_at is null) order by x.settled_at is not null) from public.ws_impacts x where x.question_id = q.id))) end,
    'questions', app.jl((select jsonb_agg(jsonb_build_object('id', x.id, 'ref', x.ref, 'reason', x.reason, 'closed_at', x.closed_at) order by x.opened_at desc) from public.ws_questions x where x.batch_id = b.id)), 'can_question', app.ex_in(m, 'EX03') and (app.stock_role(m, 'STORE') or app.stock_role(m, 'ENG') or app.stock_role(m, 'REV')), 'can_close', app.stock_role(m, 'REV'));
end $$;

-- ---------------------------------------------------------------------------------------------
-- Products and customers
-- ---------------------------------------------------------------------------------------------
create or replace function public.products_home()
returns jsonb language plpgsql stable security definer set search_path = '' as $$
declare m uuid := app.current_person_id(); s boolean;
begin
  if not coalesce(app.ex_area(m, 'products'), false) then return null; end if; s := app.sw_sees(m);
  return jsonb_build_object('products', case when s then app.jl((select jsonb_agg(app.nm(to_jsonb(p), 'lead_id', 'support_id') || jsonb_build_object('build', (select version from public.sw_builds where product_id = p.id order by created_at desc limit 1), 'incidents', (select count(*) from public.cu_incidents where product_id = p.id and state <> 'closed'), 'major', (select count(*) from public.cu_incidents where product_id = p.id and state <> 'closed' and major), 'releases', (select count(*) from public.sw_releases where product_id = p.id and state in ('review', 'approved', 'reassess', 'paused'))) order by p.stage = 'retired', p.name) from public.sw_products p)) else '[]'::jsonb end,
    'releases', case when s then app.jl((select jsonb_agg(jsonb_build_object('id', r.id, 'ref', r.ref, 'state', r.state, 'version', b.version, 'product', p.name, 'window_from', r.window_from, 'figures', app.sw_figures(r.id)) order by r.state = 'closed', r.window_from desc) from public.sw_releases r join public.sw_builds b on b.id = r.build_id join public.sw_products p on p.id = r.product_id)) else '[]'::jsonb end,
    'incidents', case when s then app.jl((select jsonb_agg(jsonb_build_object('id', i.id, 'ref', i.ref, 'title', i.title, 'state', i.state, 'major', i.major, 'product', p.name, 'version', i.version, 'owner', app.person_name(i.owner_id), 'started_at', i.started_at) order by i.state = 'closed', i.major desc, i.started_at desc) from public.cu_incidents i join public.sw_products p on p.id = i.product_id)) else '[]'::jsonb end,
    'customers', app.jl((select jsonb_agg(jsonb_build_object('id', c.id, 'ref', c.ref, 'name', c.name, 'state', c.state, 'owner', app.person_name(c.owner_id), 'ends_on', (select min(ends_on) from public.cu_entitlements where customer_id = c.id and state = 'active'), 'open', (select count(*) from public.cu_reports where customer_id = c.id and state = 'open')) order by c.state = 'closed', c.name) from public.cu_customers c where app.cu_reads(m, c.id))),
    'people', app.people_list(), 'documents', (public.document_choices()), 'can', jsonb_build_object('product', app.ex_in(m, 'EX06'), 'customer', app.ex_in(m, 'EX07')));
end $$;
create or replace function public.document_choices()
returns jsonb language sql stable security definer set search_path = '' as $$ select app.jl((select jsonb_agg(jsonb_build_object('value', d.id, 'label', d.ref || ' ' || d.title) order by d.ref) from (select * from public.documents q where q.status = 'active' and app.person_can_read_document(app.current_person_id(), q.id) order by q.created_at desc limit 200) d)) $$;
create or replace function public.get_product(p_id uuid)
returns jsonb language plpgsql stable security definer set search_path = '' as $$
declare m uuid := app.current_person_id(); s public.sw_products; v_lead boolean; v_dev boolean;
begin
  select * into s from public.sw_products where id = p_id; if s.id is null or not coalesce(app.sw_sees(m), false) then return null; end if; v_lead := app.sw_leads(m, s); v_dev := app.stock_role(m, 'DEV');
  return app.nm(to_jsonb(s), 'lead_id', 'support_id', 'alternate_id', 'created_by') || jsonb_build_object('names', app.jl((select jsonb_agg(app.nm(to_jsonb(q), 'changed_by') order by q.until_at desc) from public.sw_names q where q.product_id = s.id)), 'stages', app.jl((select jsonb_agg(app.nm(to_jsonb(q), 'decided_by') order by q.recorded_at desc) from public.sw_stages q where q.product_id = s.id)),
    'work', app.jl((select jsonb_agg(app.nm(to_jsonb(q), 'developer_id', 'reviewer_id', 'budget_owner_id', 'created_by') || jsonb_build_object('build', (select version from public.sw_builds where id = q.build_id), 'waits_for', (select ref || ' ' || title from public.sw_work where id = q.depends_on_id and state <> 'done'), 'parent', (select title from public.sw_work where id = q.parent_id), 'mine', m in (q.developer_id, q.reviewer_id, q.budget_owner_id)) order by q.state in ('done', 'dropped'), case q.priority when 'high' then 1 when 'normal' then 2 else 3 end, q.created_at) from public.sw_work q where q.product_id = s.id)),
    'builds', app.jl((select jsonb_agg(app.nm(to_jsonb(q), 'created_by') || jsonb_build_object('rollback', (select version from public.sw_builds where id = q.rollback_id), 'changes', (select count(*) from public.sw_artifacts where build_id = q.id)) order by q.created_at desc) from public.sw_builds q where q.product_id = s.id)),
    'releases', app.jl((select jsonb_agg(jsonb_build_object('id', r.id, 'ref', r.ref, 'state', r.state, 'version', b.version, 'window_from', r.window_from, 'figures', app.sw_figures(r.id)) order by r.window_from desc) from public.sw_releases r join public.sw_builds b on b.id = r.build_id where r.product_id = s.id)),
    'plans', app.jl((select jsonb_agg(app.nm(to_jsonb(q), 'created_by', 'decided_by') || jsonb_build_object('request_id', app.ex_request('cu_plan', q.id)) order by q.name, q.revision desc) from public.cu_plans q where q.product_id = s.id)), 'incidents', app.jl((select jsonb_agg(jsonb_build_object('id', id, 'ref', ref, 'title', title, 'state', state, 'major', major, 'version', version, 'started_at', started_at) order by state = 'closed', started_at desc) from public.cu_incidents where product_id = s.id)),
    'customers', (select count(distinct e.customer_id) from public.cu_entitlements e join public.cu_plans q on q.id = e.plan_id where q.product_id = s.id and e.state = 'active'), 'people', app.people_list(), 'developers', app.people_list('DEV'), 'operators', app.people_list('IT'), 'reviewers', app.people_list('REV'), 'documents', public.document_choices(), 'charters', app.jl((select jsonb_agg(jsonb_build_object('value', id, 'label', ref || ' ' || name) order by ref) from public.projects where entry_route = 'internal' and app.person_can_read_project(m, id) and stage not in ('closed', 'cancelled'))),
    'target_customers', app.jl((select jsonb_agg(jsonb_build_object('value', c.id, 'label', c.name) order by c.name) from public.cu_customers c where c.state = 'active' and app.cu_reads(m, c.id))), 'history', app.history('sw_product', s.id),
    'can', jsonb_build_object('lead', v_lead and s.stage <> 'retired', 'manage', app.person_has_role(m, 'MGT'), 'build', v_dev and app.ex_in(m, 'EX06'), 'work', app.ex_in(m, 'EX06'), 'plan', app.ex_in(m, 'EX07') and (v_lead or s.support_id = m), 'incident', app.ex_in(m, 'EX07'), 'use', app.ex_in(m, 'EX06')));
end $$;
create or replace function public.get_product_release(p_id uuid)
returns jsonb language plpgsql stable security definer set search_path = '' as $$
declare m uuid := app.current_person_id(); r public.sw_releases; b public.sw_builds; s public.sw_products;
begin
  select * into r from public.sw_releases where id = p_id; if r.id is null or not coalesce(app.sw_sees(m), false) then return null; end if; select * into b from public.sw_builds where id = r.build_id; select * into s from public.sw_products where id = r.product_id;
  return app.nm(to_jsonb(r), 'operator_id', 'reviewer_id', 'created_by') || jsonb_build_object('product', s.name, 'build', app.nm(to_jsonb(b), 'created_by') || jsonb_build_object('rollback', (select jsonb_build_object('id', id, 'version', version) from public.sw_builds where id = b.rollback_id)), 'artifact_same', r.artifact = b.artifact, 'document', case when r.document_id is not null then app.doc_brief(r.document_id) end, 'figures', app.sw_figures(r.id), 'points', to_jsonb(app.sw_points()),
    'targets', app.jl((select jsonb_agg(jsonb_build_object('id', t.id, 'group_no', t.group_no, 'name', case when t.customer_id is null or app.cu_reads(m, t.customer_id) or m = r.operator_id or app.sw_leads(m, s) then t.name else 'A customer' end, 'customer_id', t.customer_id, 'attempts', app.jl((select jsonb_agg(app.nm(to_jsonb(d), 'by_id') order by d.attempt desc) from public.sw_deployments d where d.target_id = t.id)), 'recoveries', app.jl((select jsonb_agg(app.nm(to_jsonb(c), 'by_id') || jsonb_build_object('version', (select version from public.sw_builds where id = c.build_id)) order by c.at desc) from public.sw_recoveries c where c.target_id = t.id))) order by t.group_no, t.name) from public.sw_targets t where t.release_id = r.id)),
    'groups', app.jl((select jsonb_agg(app.nm(to_jsonb(g), 'by_id') order by g.at desc) from public.sw_groups g where g.release_id = r.id)), 'builds', app.jl((select jsonb_agg(jsonb_build_object('value', q.id, 'label', q.version) order by q.created_at desc) from public.sw_builds q where q.product_id = s.id and q.id <> b.id)), 'incidents', app.jl((select jsonb_agg(jsonb_build_object('id', id, 'ref', ref, 'title', title, 'state', state)) from public.cu_incidents where release_id = r.id)), 'documents', public.document_choices(),
    'approval', app.last_approval('sw_release', r.id), 'history', app.history('sw_release', r.id), 'can', jsonb_build_object('edit', r.created_by = m and r.state in ('draft', 'returned', 'reassess'), 'verify', r.reviewer_id = m and r.state in ('draft', 'returned', 'reassess'), 'deploy', r.operator_id = m and r.state = 'approved', 'recover', app.stock_role(m, 'IT') and r.state in ('approved', 'paused', 'closed'), 'group', app.sw_leads(m, s) and r.state in ('approved', 'paused')));
end $$;
create or replace function public.get_product_incident(p_id uuid)
returns jsonb language plpgsql stable security definer set search_path = '' as $$
declare m uuid := app.current_person_id(); i public.cu_incidents; s public.sw_products;
begin
  select * into i from public.cu_incidents where id = p_id; if i.id is null or not coalesce(app.sw_sees(m) or i.owner_id = m or exists (select 1 from public.cu_reports where incident_id = i.id and app.cu_reads(m, customer_id)), false) then return null; end if; select * into s from public.sw_products where id = i.product_id;
  return app.nm(to_jsonb(i), 'owner_id', 'created_by', 'closed_by') || jsonb_build_object('product', s.name, 'release', (select jsonb_build_object('id', id, 'ref', ref) from public.sw_releases where id = i.release_id), 'affected', (select count(*) from public.cu_reports where incident_id = i.id), 'waiting', (select count(*) from public.cu_reports where incident_id = i.id and state = 'open'),
    -- one customer never learns about another. A person sees only the customers assigned to them
    'reports', app.jl((select jsonb_agg(app.nm(to_jsonb(q), 'owner_id') || jsonb_build_object('customer', (select name from public.cu_customers where id = q.customer_id), 'messages', app.jl((select jsonb_agg(app.nm(to_jsonb(g), 'by_id') order by g.at) from public.cu_messages g where g.report_id = q.id))) order by q.state, q.next_response_at) from public.cu_reports q where q.incident_id = i.id and app.cu_reads(m, q.customer_id))),
    'customers', app.jl((select jsonb_agg(jsonb_build_object('value', c.id, 'label', c.name) order by c.name) from public.cu_customers c where app.cu_reads(m, c.id) and not exists (select 1 from public.cu_reports where incident_id = i.id and customer_id = c.id) and exists (select 1 from public.cu_entitlements e join public.cu_plans q on q.id = e.plan_id where e.customer_id = c.id and q.product_id = i.product_id and e.state in ('active', 'ended')))),
    'history', app.history('cu_incident', i.id), 'can', jsonb_build_object('fix', i.owner_id = m and i.state = 'open', 'reopen', i.state = 'fixed' and (app.sw_leads(m, s) or m in (i.owner_id, s.support_id)), 'close', i.state = 'fixed' and app.sw_leads(m, s) and i.owner_id <> m));
end $$;
create or replace function public.get_customer(p_id uuid)
returns jsonb language plpgsql stable security definer set search_path = '' as $$
declare m uuid := app.current_person_id(); c public.cu_customers; v_acc boolean; v_fin boolean;
begin
  select * into c from public.cu_customers where id = p_id; if m is null or c.id is null or not app.cu_reads(m, c.id) then return null; end if; v_acc := app.stock_role(m, 'ACC'); v_fin := app.is_authority_holder(m, 'FIN');
  return app.nm(to_jsonb(c), 'owner_id', 'verified_by', 'created_by') || jsonb_build_object('assigned_names', app.jl((select jsonb_agg(app.person_name(x)) from unnest(c.assigned) x)), 'document', case when c.document_id is not null then app.doc_brief(c.document_id) end,
    'entitlements', app.jl((select jsonb_agg(app.nm(to_jsonb(e), 'created_by', 'decided_by') || jsonb_build_object('plan', q.name, 'plan_revision', q.revision, 'product', s.name, 'product_id', s.id, 'used', (select count(*) from public.cu_seats where entitlement_id = e.id and state = 'active'), 'over', app.business_date() > e.ends_on, 'grace_until', e.ends_on + q.grace_days, 'seats_list', app.jl((select jsonb_agg(app.nm(to_jsonb(t), 'by_id') order by t.state <> 'active', t.requested_at) from public.cu_seats t where t.entitlement_id = e.id)), 'renewal', (select app.nm(to_jsonb(n), 'owner_id', 'decided_by') from public.cu_renewals n where n.entitlement_id = e.id order by n.ends_on desc limit 1), 'request_id', app.ex_request('cu_entitlement', e.id)) order by e.state in ('ended', 'refused'), e.ends_on) from public.cu_entitlements e join public.cu_plans q on q.id = e.plan_id join public.sw_products s on s.id = q.product_id where e.customer_id = c.id)),
    'bills', app.jl((select jsonb_agg(app.nm(to_jsonb(b), 'recorded_by', 'checked_by') || jsonb_build_object('received', (select coalesce(sum(amount), 0) from public.cu_receipts where billing_id = b.id), 'receipts', app.jl((select jsonb_agg(app.nm(to_jsonb(r), 'recorded_by') order by r.received_on) from public.cu_receipts r where r.billing_id = b.id)), 'can_check', v_fin and b.checked_at is null and b.recorded_by <> m, 'can_receive', v_acc) order by b.due_on desc) from public.cu_billing b where b.customer_id = c.id)),
    'reports', app.jl((select jsonb_agg(app.nm(to_jsonb(q), 'owner_id') || jsonb_build_object('incident', (select title from public.cu_incidents where id = q.incident_id), 'incident_state', (select state from public.cu_incidents where id = q.incident_id), 'messages', app.jl((select jsonb_agg(app.nm(to_jsonb(g), 'by_id') order by g.at) from public.cu_messages g where g.report_id = q.id))) order by q.state, q.next_response_at) from public.cu_reports q where q.customer_id = c.id)),
    'plans', app.jl((select jsonb_agg(jsonb_build_object('value', q.id, 'label', s.name || ', ' || q.name || ' revision ' || q.revision) order by s.name, q.name) from public.cu_plans q join public.sw_products s on s.id = q.product_id where q.state = 'approved')), 'people', app.people_list(), 'documents', public.document_choices(), 'exit_blocks', to_jsonb(app.cu_exit_blocks(c.id)), 'history', app.history('cu_customer', c.id),
    'can', jsonb_build_object('edit', c.owner_id = m and c.state <> 'closed', 'verify', c.state = 'checking' and c.created_by <> m, 'work', app.ex_in(m, 'EX07') and c.state = 'active', 'bill', v_acc and c.state in ('active', 'leaving'), 'leave', c.owner_id = m and c.state = 'active', 'close', c.state = 'leaving' and app.person_has_role(m, 'MGT')));
end $$;

-- ---------------------------------------------------------------------------------------------
-- Events and bidding
-- ---------------------------------------------------------------------------------------------
create or replace function public.events_home()
returns jsonb language plpgsql stable security definer set search_path = '' as $$
declare m uuid := app.current_person_id();
begin
  if not coalesce(app.ex_area(m, 'events'), false) then return null; end if;
  return jsonb_build_object('events', app.jl((select jsonb_agg(jsonb_build_object('id', e.id, 'ref', e.ref, 'title', e.title, 'place', e.place, 'time_zone', e.time_zone, 'state', e.state, 'organizer', o.name, 'starts_at', (select min(starts_at) from public.ev_sessions where event_id = e.id), 'totals', app.ev_totals(e.id), 'runs', app.ev_runs(m, e.id)) order by e.state in ('closed', 'cancelled'), (select min(starts_at) from public.ev_sessions where event_id = e.id)) from public.ev_events e join public.ev_organizers o on o.id = e.organizer_id where app.ev_oversees(m, e.id))),
    'organizers', app.jl((select jsonb_agg(app.nm(to_jsonb(o), 'support_id', 'verified_by') || jsonb_build_object('operator_names', (select jsonb_agg(app.person_name(x)) from unnest(o.operators) x), 'runs', m = any (o.operators), 'can_verify', o.state = 'checking' and o.created_by <> m and (o.support_id = m or app.person_has_role(m, 'MGT'))) order by o.name) from public.ev_organizers o where m = any (o.operators) or o.support_id = m or app.person_has_role(m, 'MGT'))),
    'people', app.people_list(), 'can', jsonb_build_object('organizer', app.ex_in(m, 'EX08'), 'event', exists (select 1 from public.ev_organizers where m = any (operators) and state = 'active') and app.ex_in(m, 'EX08')));
end $$;
create or replace function public.get_event(p_id uuid)
returns jsonb language plpgsql stable security definer set search_path = '' as $$
declare m uuid := app.current_person_id(); e public.ev_events; o public.ev_organizers; v_runs boolean;
begin
  select * into e from public.ev_events where id = p_id; if m is null or e.id is null or not app.ev_oversees(m, e.id) then return null; end if; select * into o from public.ev_organizers where id = e.organizer_id; v_runs := app.ev_runs(m, e.id);
  return app.nm(to_jsonb(e), 'created_by', 'closed_by') || jsonb_build_object('organizer', o.name, 'support', app.person_name(o.support_id), 'totals', app.ev_totals(e.id), 'runs', v_runs,
    'sessions', app.jl((select jsonb_agg(to_jsonb(s) || jsonb_build_object('used', app.ev_used(s.id), 'left', s.capacity - app.ev_used(s.id), 'entered', (select count(*) from public.ev_places l join public.ev_bookings b on b.id = l.booking_id where b.session_id = s.id and l.first_at is not null)) order by s.starts_at) from public.ev_sessions s where s.event_id = e.id)),
    -- attendees stay with the organizer
    'bookings', case when v_runs then app.jl((select jsonb_agg(to_jsonb(b) || jsonb_build_object('session', s.name, 'state', case when b.state = 'held' and b.hold_until <= now() then 'expired' else b.state end, 'places_list', app.jl((select jsonb_agg(jsonb_build_object('ref', l.ref, 'first_at', l.first_at) order by l.no) from public.ev_places l where l.booking_id = b.id))) order by b.created_at desc) from public.ev_bookings b join public.ev_sessions s on s.id = b.session_id where s.event_id = e.id)) end,
    'exceptions', app.jl((select jsonb_agg(app.nm(to_jsonb(x), 'owner_id', 'decided_by') || jsonb_build_object('session', s.name, 'mine', x.owner_id = m and x.state = 'open') order by x.state, x.asked_at desc) from public.ev_exceptions x join public.ev_sessions s on s.id = x.session_id where s.event_id = e.id)), 'revisions', app.jl((select jsonb_agg(app.nm(to_jsonb(r), 'published_by') order by r.no desc) from public.ev_revisions r where r.event_id = e.id)),
    'approval', app.last_approval('ev_event', e.id), 'history', app.history('ev_event', e.id), 'can', jsonb_build_object('edit', v_runs and e.state in ('draft', 'published') and app.ex_in(m, 'EX08'), 'publish', v_runs and e.state = 'draft', 'book', v_runs and e.state = 'published' and now() between e.opens_at and e.closes_at, 'enter', v_runs and e.state = 'published', 'finish', v_runs and e.state in ('published', 'cancelled') and e.report is null, 'cancel', v_runs and e.state in ('draft', 'published')));
end $$;
create or replace function app.bd_open(m uuid, l public.bd_listings)
returns boolean language sql stable security definer set search_path = '' as $$ select l.state not in ('draft', 'published') or (now() >= l.closes_at) $$;
create or replace function public.bidding_home()
returns jsonb language plpgsql stable security definer set search_path = '' as $$
declare m uuid := app.current_person_id();
begin
  if not coalesce(app.bd_works(m), false) then return null; end if;
  return jsonb_build_object('listings', app.jl((select jsonb_agg(jsonb_build_object('id', l.id, 'ref', l.ref, 'title', l.title, 'state', l.state, 'direction', r.direction, 'currency', l.currency, 'opens_at', l.opens_at, 'closes_at', l.closes_at, 'offers', (select count(*) from public.bd_bids where listing_id = l.id and state = 'valid'), 'reviewer', app.person_name(l.reviewer_id), 'mine', l.reviewer_id = m and l.state = 'closed') order by l.state in ('awarded', 'no_award', 'cancelled'), l.closes_at) from public.bd_listings l join public.bd_rules r on r.id = l.rule_id)),
    'accounts', app.jl((select jsonb_agg(app.nm(to_jsonb(a), 'verified_by', 'created_by') || jsonb_build_object('can_check', a.created_by <> m and not m = any (a.people)) order by a.name) from public.bd_accounts a)), 'rules', app.jl((select jsonb_agg(to_jsonb(r) || jsonb_build_object('request_id', app.ex_request('bd_rule', r.id)) order by r.name, r.revision desc) from public.bd_rules r)),
    'people', app.people_list(), 'reviewers', app.jl((select jsonb_agg(jsonb_build_object('value', p.id, 'label', p.full_name) order by p.full_name) from public.people p where app.ex_in(p.id, 'EX09') and p.id <> m)), 'documents', public.document_choices(), 'can', app.ex_in(m, 'EX09'));
end $$;
create or replace function public.get_listing(p_id uuid)
returns jsonb language plpgsql stable security definer set search_path = '' as $$
declare m uuid := app.current_person_id(); l public.bd_listings; r public.bd_rules; v_in boolean; v_open boolean; f public.bd_fulfilments;
begin
  select * into l from public.bd_listings where id = p_id; if l.id is null or not coalesce(app.bd_works(m), false) then return null; end if; select * into r from public.bd_rules where id = l.rule_id; v_in := app.bd_involved(m, l.id); v_open := app.bd_open(m, l) and not v_in; select * into f from public.bd_fulfilments where listing_id = l.id;
  return app.nm(to_jsonb(l), 'reviewer_id', 'created_by', 'published_by') || jsonb_build_object('seller', (select name from public.bd_accounts where id = l.seller_id), 'rule', to_jsonb(r), 'document', case when l.document_id is not null then app.doc_brief(l.document_id) end, 'involved', v_in, 'visible', v_open, 'over', now() >= l.closes_at,
    -- before the end, and to anybody who takes part, only the receipts of the own account are shown
    'bids', app.jl((select jsonb_agg(jsonb_build_object('id', b.id, 'ref', b.ref, 'account', case when v_open or m = any (a.people) or b.entered_by = m then a.name end, 'amount', case when v_open or m = any (a.people) or b.entered_by = m then b.amount end, 'received_at', b.received_at, 'state', b.state, 'reason', case when v_open or m = any (a.people) or b.entered_by = m then b.reason end) order by b.no) from public.bd_bids b join public.bd_accounts a on a.id = b.account_id where b.listing_id = l.id)),
    'results', case when v_open or l.state in ('awarded', 'no_award') then app.jl((select jsonb_agg(app.nm(to_jsonb(z) - 'eligible', 'reviewer_id', 'closed_by') || jsonb_build_object('winner', (select jsonb_build_object('ref', b.ref, 'account', a.name, 'amount', b.amount, 'received_at', b.received_at) from public.bd_bids b join public.bd_accounts a on a.id = b.account_id where b.id = z.bid_id)) order by z.round desc) from public.bd_results z where z.listing_id = l.id)) else '[]'::jsonb end,
    'disputes', app.jl((select jsonb_agg(app.nm(to_jsonb(d), 'raised_by', 'settled_by') || jsonb_build_object('mine', l.reviewer_id = m and d.settled_at is null and d.raised_by <> m) order by d.raised_at desc) from public.bd_disputes d where d.listing_id = l.id)), 'fulfilment', case when f.id is not null then app.nm(to_jsonb(f), 'closed_by') || jsonb_build_object('buy', (select ref from public.buy_requests where id = f.buy_request_id)) end,
    'accounts', app.jl((select jsonb_agg(jsonb_build_object('value', a.id, 'label', a.name) order by a.name) from public.bd_accounts a where a.state = 'active' and a.id <> l.seller_id)), 'buys', app.jl((select jsonb_agg(jsonb_build_object('value', b.id, 'label', b.ref || ' ' || b.title) order by b.ref) from public.buy_requests b where b.state = 'sent' and b.requester_id = m)), 'history', app.history('bd_listing', l.id),
    'can', jsonb_build_object('edit', l.state = 'draft' and app.ex_in(m, 'EX09') and not v_in, 'publish', l.state = 'draft' and l.created_by <> m and not v_in and app.ex_in(m, 'EX09'), 'offer', l.state = 'published' and l.reviewer_id <> m and app.ex_in(m, 'EX09'), 'close', l.state = 'published' and now() >= l.closes_at, 'cancel', l.state in ('draft', 'published') and not v_in, 'award', l.state = 'closed' and l.reviewer_id = m and not v_in, 'disqualify', l.reviewer_id = m and not v_in and l.state in ('published', 'closed'), 'fulfil', f.state = 'open' and app.ex_sees(m, 'EX09'), 'dispute', l.state not in ('draft', 'cancelled')));
end $$;

-- ---------------------------------------------------------------------------------------------
-- Units and spaces
-- ---------------------------------------------------------------------------------------------
create or replace function app.project_list(m uuid, p_code text)
returns jsonb language sql stable security definer set search_path = '' as $$ select app.jl((select jsonb_agg(jsonb_build_object('value', id, 'label', ref || ' ' || name) order by ref) from public.projects where app.person_can_read_project(m, id) and stage not in ('closed', 'cancelled') and (app.person_manages_project(m, id) or app.person_has_role(m, 'ENG', id)))) $$;
create or replace function app.es_sale(u public.es_units)
returns text language sql stable security definer set search_path = '' as $$ select case when u.sale_state = 'held' and exists (select 1 from public.es_holds where unit_id = u.id and state = 'held' and ends_at <= now()) then 'available' else u.sale_state end $$;
create or replace function public.estate_home()
returns jsonb language plpgsql stable security definer set search_path = '' as $$
declare m uuid := app.current_person_id();
begin
  if not coalesce(app.ex_sees(m, 'EX10'), false) then return null; end if;
  return jsonb_build_object('units', app.jl((select jsonb_agg(jsonb_build_object('id', u.id, 'ref', u.ref, 'building', u.building, 'floor', u.floor, 'code', u.code, 'label', u.label, 'kind', u.kind, 'area', u.area, 'build_state', u.build_state, 'sale_state', app.es_sale(u), 'project', p.ref || ' ' || p.name, 'until', (select ends_at from public.es_holds where unit_id = u.id and state = 'held' and ends_at > now())) order by p.ref, u.building, u.floor, u.code) from public.es_units u join public.projects p on p.id = u.project_id where app.es_reads(m, u.project_id))),
    'late', app.jl((select jsonb_agg(jsonb_build_object('unit_id', u.id, 'unit', u.building || ', ' || u.code, 'title', y.title, 'amount', y.amount, 'currency', y.currency, 'due_on', y.due_on, 'state', y.state) order by y.due_on) from public.es_payments y join public.es_holds h on h.id = y.hold_id join public.es_units u on u.id = h.unit_id where app.es_reads(m, u.project_id) and (y.state = 'review' or (y.state = 'due' and y.due_on < app.business_date() and h.state in ('held', 'allocated'))))),
    'projects', app.project_list(m, 'EX10'), 'documents', public.document_choices(), 'can', app.ex_in(m, 'EX10') and app.project_list(m, 'EX10') <> '[]'::jsonb);
end $$;
create or replace function public.get_estate_unit(p_id uuid)
returns jsonb language plpgsql stable security definer set search_path = '' as $$
declare m uuid := app.current_person_id(); u public.es_units; v_pm boolean; v_eng boolean; v_money boolean;
begin
  select * into u from public.es_units where id = p_id; if m is null or u.id is null or not (app.es_reads(m, u.project_id)) then return null; end if; v_pm := app.person_manages_project(m, u.project_id); v_eng := v_pm or app.person_has_role(m, 'ENG', u.project_id); v_money := v_pm or app.person_has_role(m, 'MGT') or app.stock_role(m, 'ACC') or app.is_authority_holder(m, 'FIN') or app.person_has_role(m, 'AUD');
  return to_jsonb(u) || jsonb_build_object('sale_state', app.es_sale(u), 'project', (select jsonb_build_object('id', id, 'ref', ref, 'name', name, 'open', app.person_can_read_project(m, id)) from public.projects where id = u.project_id), 'drawing', app.doc_brief(u.drawing_id, u.drawing_revision_id), 'tracks', app.jl((select jsonb_agg(app.nm(to_jsonb(h), 'by_id') || jsonb_build_object('document', case when h.document_id is not null then app.doc_brief(h.document_id) end) order by h.id desc) from public.es_history h where h.unit_id = u.id)),
    'holds', app.jl((select jsonb_agg(app.nm(to_jsonb(h) || case when h.ends_at = 'infinity' then '{"ends_at": null}'::jsonb else '{}'::jsonb end || case when h.state = 'held' and h.ends_at <= now() then '{"state": "expired"}'::jsonb else '{}'::jsonb end, 'requested_by', 'decided_by') || jsonb_build_object('document', case when h.document_id is not null then app.doc_brief(h.document_id) end, 'request_id', app.ex_request('es_hold', h.id), 'payments', case when v_money then app.jl((select jsonb_agg(app.nm(to_jsonb(y), 'verified_by') order by y.due_on) from public.es_payments y where y.hold_id = h.id)) end) order by h.requested_at desc) from public.es_holds h where h.unit_id = u.id)),
    'changes', app.jl((select jsonb_agg(app.nm(to_jsonb(c), 'requested_by') || jsonb_build_object('packages', app.jl((select jsonb_agg(code || ' ' || name order by code) from public.work_packages where id = any (c.package_ids))), 'before', (select d.ref || ' ' || v.label from public.document_revisions v join public.documents d on d.id = v.document_id where v.id = c.before_id), 'after', (select d.ref || ' ' || v.label from public.document_revisions v join public.documents d on d.id = v.document_id where v.id = c.after_id), 'request_id', app.ex_request('es_change', c.id)) order by c.requested_at desc) from public.es_changes c where c.unit_id = u.id)),
    'handover', (select app.nm(to_jsonb(h), 'aftercare_id', 'recorded_by') || jsonb_build_object('document', app.doc_brief(h.document_id)) from public.es_handovers h where h.unit_id = u.id), 'packages', app.jl((select jsonb_agg(jsonb_build_object('value', id, 'label', code || ' ' || name) order by code) from public.work_packages where project_id = u.project_id and state <> 'cancelled')), 'managers', app.jl((select jsonb_agg(jsonb_build_object('value', p.id, 'label', p.full_name) order by p.full_name) from public.people p where app.person_has_role(p.id, 'MGT') and p.id <> m)), 'documents', public.document_choices(), 'history', app.history('es_unit', u.id),
    'can', jsonb_build_object('edit', v_eng and app.ex_in(m, 'EX10'), 'build', v_eng, 'inspect', app.stock_role(m, 'REV'), 'manage', app.person_has_role(m, 'MGT'), 'hold', app.ex_in(m, 'EX10') and app.es_sale(u) = 'available' and (v_pm or app.person_has_role(m, 'LEAD', u.project_id, (select lead_division_id from public.projects where id = u.project_id))), 'pay', app.stock_role(m, 'ACC') or app.is_authority_holder(m, 'FIN'), 'settle_late', app.is_authority_holder(m, 'FIN'), 'change', app.ex_in(m, 'EX10') and u.build_state <> 'handed_over', 'price', v_eng, 'issue', v_pm, 'handover', v_pm and u.build_state = 'accepted'));
end $$;
create or replace function public.spaces_home()
returns jsonb language plpgsql stable security definer set search_path = '' as $$
declare m uuid := app.current_person_id();
begin
  if not coalesce(app.ex_area(m, 'spaces'), false) then return null; end if;
  return jsonb_build_object('zones', app.jl((select jsonb_agg(jsonb_build_object('id', z.id, 'ref', z.ref, 'name', z.name, 'project', p.ref || ' ' || p.name, 'credited_at', z.credited_at, 'open', cardinality(app.sp_blocks(z.id)), 'places', (select count(*) from public.sp_configs where zone_id = z.id and state <> 'replaced')) order by z.credited_at is not null, p.ref, z.name) from public.sp_zones z join public.projects p on p.id = z.project_id where app.sp_sees(m, z))), 'projects', app.project_list(m, 'EX11'),
    'packages', app.jl((select jsonb_agg(jsonb_build_object('value', w.id, 'label', p.ref || ' ' || w.code || ' ' || w.name) order by p.ref, w.code) from public.work_packages w join public.projects p on p.id = w.project_id where w.measurement = 'milestone' and w.progress_source = 'tasks' and w.state not in ('complete', 'cancelled') and app.person_manages_project(m, p.id) and not exists (select 1 from public.sp_zones where package_id = w.id))), 'can', app.ex_in(m, 'EX11'));
end $$;
create or replace function public.get_space(p_id uuid, p_at timestamptz default null)
returns jsonb language plpgsql stable security definer set search_path = '' as $$
declare m uuid := app.current_person_id(); z public.sp_zones; v_pm boolean;
begin
  select * into z from public.sp_zones where id = p_id; if m is null or z.id is null or not app.sp_sees(m, z) then return null; end if; v_pm := app.person_manages_project(m, z.project_id);
  return app.nm(to_jsonb(z), 'credited_by', 'created_by') || jsonb_build_object('project', (select jsonb_build_object('id', id, 'ref', ref, 'name', name) from public.projects where id = z.project_id), 'milestone', (select code || ' ' || name from public.work_packages where id = z.package_id), 'weight', (select weight from public.work_packages where id = z.package_id), 'credit_document', case when z.credit_document_id is not null then app.doc_brief(z.credit_document_id) end, 'blocks', to_jsonb(app.sp_blocks(z.id)), 'at', p_at,
    'interfaces', app.jl((select jsonb_agg(app.nm(to_jsonb(i), 'giver_id', 'receiver_id') || jsonb_build_object('from', (select code || ' ' || name from public.work_packages where id = i.from_package_id), 'to', (select code || ' ' || name from public.work_packages where id = i.to_package_id), 'document', case when i.document_id is not null then app.doc_brief(i.document_id, i.revision_id) end, 'can_give', i.giver_id = m and i.state in ('open', 'returned'), 'can_take', i.receiver_id = m and i.state = 'submitted', 'late', i.state <> 'verified' and i.due_on < app.business_date()) order by i.state = 'verified', i.due_on) from public.sp_interfaces i where i.zone_id = z.id)),
    'configs', app.jl((select jsonb_agg(app.nm(to_jsonb(c), 'owner_id', 'created_by') || jsonb_build_object('drawing', app.doc_brief(c.drawing_id, c.drawing_revision_id), 'replaces', (select ref from public.sp_configs where id = c.replaces_id), 'checks', app.jl((select jsonb_agg(app.nm(to_jsonb(k), 'reviewer_id') || jsonb_build_object('document', case when k.document_id is not null then app.doc_brief(k.document_id) end, 'mine', k.reviewer_id = m and k.state in ('open', 'fail') and c.state <> 'replaced') order by k.title) from public.sp_checks k where k.config_id = c.id))) order by lower(c.place), c.no desc) from public.sp_configs c where c.zone_id = z.id and (p_at is null or (c.from_at <= p_at and (c.until_at is null or c.until_at > p_at))))),
    'packages', app.jl((select jsonb_agg(jsonb_build_object('value', id, 'label', code || ' ' || name) order by code) from public.work_packages where project_id = z.project_id and state <> 'cancelled')), 'people', app.people_list(), 'reviewers', app.people_list('REV'), 'builds', app.jl((select jsonb_agg(jsonb_build_object('value', b.id, 'label', s.name || ' ' || b.version) order by s.name) from public.sw_builds b join public.sw_products s on s.id = b.product_id where exists (select 1 from public.sw_releases r where r.build_id = b.id and r.state in ('approved', 'closed')))), 'documents', public.document_choices(), 'history', app.history('sp_zone', z.id),
    'can', jsonb_build_object('manage', v_pm and z.credited_at is null, 'config', v_pm and app.ex_in(m, 'EX11'), 'accept', z.credited_at is null and app.stock_role(m, 'REV') and z.created_by <> m));
end $$;

-- Where the subject of a request or a message lives.
create or replace function public.growth_locate(p_type text, p_id uuid)
returns text language plpgsql stable security definer set search_path = '' as $$
declare m uuid := app.current_person_id(); v text;
begin
  if m is null then return null; end if;
  v := case p_type when 'ex_record' then (select '/growth/' || code from public.ex_records where id = p_id) when 'ws_alternative' then (select '/workshop/definitions/' || q.definition_id from public.ws_alternatives a join public.ws_materials q on q.id = a.material_id where a.id = p_id) when 'ws_cost' then (select '/workshop/orders/' || order_id from public.ws_costs where id = p_id) when 'cu_plan' then (select '/products/' || product_id from public.cu_plans where id = p_id) when 'cu_entitlement' then (select '/products/customers/' || customer_id from public.cu_entitlements where id = p_id)
    when 'es_hold' then (select '/estate/' || unit_id from public.es_holds where id = p_id) when 'es_change' then (select '/estate/' || unit_id from public.es_changes where id = p_id) end; return v;
end $$;

-- ---------------------------------------------------------------------------------------------
-- What waits, search, the automatic run
-- ---------------------------------------------------------------------------------------------
create or replace function app.ex_next(m uuid)
returns table (rank int, type text, id uuid, ref text, title text, action text, due_at timestamptz, since timestamptz) language sql stable security definer set search_path = '' as $$
  select 3, 'ex_record', r.id, r.ref, k.title, 'Settle a stopped function', null::timestamptz, a.stopped_at from public.ex_activations a join public.ex_records r on r.id = a.record_id join public.ex_catalogue k on k.code = r.code where a.ended_at is null and a.stopped_at is not null and app.person_has_role(m, 'MGT')
  union all select 14, 'ex_unit', u.id, u.ref, u.name, 'Finish a setup step: ' || s.title, s.due_on::timestamptz, u.created_at from public.ex_steps s join public.ex_units u on u.id = s.unit_id where u.state = 'setup' and s.owner_id = m and s.state in ('open', 'returned')
  union all select 13, 'ex_unit', u.id, u.ref, u.name, 'Check setup steps: ' || count(*), null, min(s.done_at) from public.ex_steps s join public.ex_units u on u.id = s.unit_id where u.state = 'setup' and s.state = 'done' and s.done_by <> m and case when s.by_finance then app.is_authority_holder(m, 'FIN') else u.lead_id = m end group by u.id, u.ref, u.name
  union all select 8, 'ws_order', o.id, o.ref, i.name, 'Cover missing material', o.starts_on::timestamptz, s.opened_at from public.ws_shortages s join public.ws_needs n on n.id = s.need_id join public.ws_orders o on o.id = n.order_id join public.stock_items i on i.id = n.item_id where s.settled_at is null and s.owner_id = m
  union all select 9, 'ws_order', o.id, o.ref, i.name, 'Release a production order', o.starts_on::timestamptz, o.updated_at from public.ws_orders o join public.ws_definitions d on d.id = o.definition_id join public.stock_items i on i.id = d.item_id where o.state = 'ready' and app.ws_lead(m, o.workshop_id) and o.planner_id <> m
  union all select 12, 'ws_order', o.id, o.ref, i.name, 'Do the work: ' || q.title, o.due_on::timestamptz, o.released_at from public.ws_steps s join public.ws_parts t on t.id = s.part_id join public.ws_orders o on o.id = s.order_id join public.ws_operations q on q.id = s.operation_id join public.ws_definitions d on d.id = t.definition_id join public.stock_items i on i.id = d.item_id where o.state = 'released' and s.ended_at is null and s.owner_id = m and app.ws_done(s.id) < t.quantity
  union all select 9, 'ws_order', o.id, o.ref, i.name, 'Inspect finished units: ' || count(*), o.due_on::timestamptz, min(u.made_on)::timestamptz from public.ws_units u join public.ws_orders o on o.id = u.order_id join public.ws_parts t on t.id = u.part_id join public.ws_definitions d on d.id = t.definition_id join public.stock_items i on i.id = d.item_id where u.state = 'ready' and o.state = 'released' and exists (select 1 from public.ws_checks c where c.definition_id = d.id and c.reviewer_id = m) group by o.id, o.ref, i.name, o.due_on
  union all select 9, 'ws_order', o.id, o.ref, c.reason, 'Decide what a new definition changes', null, c.opened_at from public.ws_changes c join public.ws_orders o on o.id = c.order_id where c.state = 'open' and app.unit_authority('TEC', o.workshop_id) = m and c.opened_by <> m
  union all select 9, 'ws_order', o.id, o.ref, c.reason, 'Restart production after a change', null, c.decided_at from public.ws_changes c join public.ws_orders o on o.id = c.order_id where c.state = 'decided' and app.ws_lead(m, o.workshop_id)
  union all select 9, 'ws_question', q.id, q.ref, q.reason, 'Say what a questioned lot means for your work', null, q.opened_at from public.ws_impacts x join public.ws_questions q on q.id = x.question_id where x.settled_at is null and x.owner_id = m
  union all select 9, 'sw_release', r.id, r.ref, s.name || ' ' || b.version, 'Check a software build', r.window_from, r.created_at from public.sw_releases r join public.sw_builds b on b.id = r.build_id join public.sw_products s on s.id = r.product_id where r.reviewer_id = m and r.state in ('draft', 'returned', 'reassess') and r.checks is null
  union all select 10, 'sw_release', r.id, r.ref, s.name || ' ' || b.version, 'Install a release', r.window_from, r.updated_at from public.sw_releases r join public.sw_builds b on b.id = r.build_id join public.sw_products s on s.id = r.product_id where r.operator_id = m and r.state = 'approved' and exists (select 1 from public.sw_targets t where t.release_id = r.id and t.group_no <= r.open_group and not exists (select 1 from public.sw_deployments where target_id = t.id))
  union all select case when i.major then 2 else 11 end, 'cu_incident', i.id, i.ref, i.title, 'Correct a product incident', null, i.started_at from public.cu_incidents i where i.state = 'open' and i.owner_id = m
  union all select 8, 'cu_customer', c.id, c.ref, c.name, 'Answer a customer', q.next_response_at, q.created_at from public.cu_reports q join public.cu_customers c on c.id = q.customer_id where q.state = 'open' and q.owner_id = m
  union all select 15, 'cu_customer', c.id, c.ref, c.name, 'Agree on a renewal', n.ends_on::timestamptz, n.created_at from public.cu_renewals n join public.cu_entitlements e on e.id = n.entitlement_id join public.cu_customers c on c.id = e.customer_id where n.outcome is null and n.owner_id = m and e.state = 'active'
  union all select 7, 'ev_event', e.id, e.ref, e.title, 'Decide an event exception', null, x.asked_at from public.ev_exceptions x join public.ev_sessions s on s.id = x.session_id join public.ev_events e on e.id = s.event_id where x.state = 'open' and x.owner_id = m
  union all select 9, 'bd_listing', l.id, l.ref, l.title, 'Review the result of a lot', null, z.closed_at from public.bd_results z join public.bd_listings l on l.id = z.listing_id where z.state = 'open' and z.reviewer_id = m
  union all select 11, 'sp_zone', z.id, z.ref, i.title, 'Hand something over to another team', i.due_on::timestamptz, null from public.sp_interfaces i join public.sp_zones z on z.id = i.zone_id where i.state in ('open', 'returned') and i.giver_id = m
  union all select 9, 'sp_zone', z.id, z.ref, i.title, 'Check a handoff from another team', i.due_on::timestamptz, i.submitted_at from public.sp_interfaces i join public.sp_zones z on z.id = i.zone_id where i.state = 'submitted' and i.receiver_id = m
  union all select 11, 'sp_zone', z.id, z.ref, c.place, 'Check what is installed: ' || count(*), null, min(c.from_at) from public.sp_checks k join public.sp_configs c on c.id = k.config_id join public.sp_zones z on z.id = c.zone_id where k.state = 'open' and k.reviewer_id = m and c.state <> 'replaced' group by z.id, z.ref, c.place
$$;
alter function public.my_work() set schema app;
alter function app.my_work() rename to my_work_rollout;
create or replace function public.my_work()
returns jsonb language plpgsql stable security definer set search_path = '' as $$
declare v jsonb := app.my_work_rollout(); m uuid := app.current_person_id(); v_more jsonb;
begin
  if m is null then return v; end if;
  select coalesce(jsonb_agg(jsonb_build_object('kind', 'growth', 'rank', n.rank, 'type', n.type, 'id', n.id, 'ref', n.ref, 'title', n.title, 'action', n.action, 'due_at', n.due_at, 'since', n.since, 'overdue', n.due_at < now())), '[]'::jsonb) into v_more from app.ex_next(m) n; if jsonb_array_length(v_more) = 0 then return v; end if;
  return v || jsonb_build_object('next', (select coalesce(jsonb_agg(x order by (x ->> 'rank')::int, x ->> 'due_at' nulls last), '[]'::jsonb) from jsonb_array_elements((v -> 'next') || v_more) x));
end $$;

-- Attendees and offers are never searchable. An event is found by the people who run it.
alter function public.search(text) set schema app;
alter function app.search(text) rename to search_rollout;
create or replace function public.search(p_q text)
returns jsonb language plpgsql stable security definer set search_path = '' as $$
declare v jsonb := app.search_rollout(p_q); m uuid := app.current_person_id(); l text := '%' || replace(replace(btrim(coalesce(p_q, '')), '%', ''), '_', '') || '%'; w boolean; s boolean; b boolean; e boolean;
begin
  if m is null or length(btrim(coalesce(p_q, ''))) < 2 then return v || '{"growth": []}'::jsonb; end if; w := app.ws_sees(m); s := app.sw_sees(m); b := app.bd_works(m); e := app.ex_sees(m, 'EX10');
  return v || jsonb_build_object('growth', (select coalesce(jsonb_agg(x), '[]'::jsonb) from (
    select jsonb_build_object('type', 'ws_order', 'id', o.id, 'ref', o.ref, 'title', i.name, 'state', o.state) x from public.ws_orders o join public.ws_definitions d on d.id = o.definition_id join public.stock_items i on i.id = d.item_id where w and (o.ref ilike l or i.name ilike l)
    union all select jsonb_build_object('type', 'ws_definition', 'id', d.id, 'ref', d.ref, 'title', i.name || ', revision ' || d.revision, 'state', d.state) from public.ws_definitions d join public.stock_items i on i.id = d.item_id where w and (d.ref ilike l or i.name ilike l)
    union all select jsonb_build_object('type', 'sw_product', 'id', p.id, 'ref', p.ref, 'title', p.name, 'state', p.stage) from public.sw_products p where s and (p.ref ilike l or p.name ilike l)
    union all select jsonb_build_object('type', 'cu_incident', 'id', i.id, 'ref', i.ref, 'title', i.title, 'state', i.state) from public.cu_incidents i where s and (i.ref ilike l or i.title ilike l)
    union all select jsonb_build_object('type', 'cu_customer', 'id', c.id, 'ref', c.ref, 'title', c.name, 'state', c.state) from public.cu_customers c where app.cu_reads(m, c.id) and (c.ref ilike l or c.name ilike l)
    union all select jsonb_build_object('type', 'ev_event', 'id', q.id, 'ref', q.ref, 'title', q.title, 'state', q.state) from public.ev_events q where app.ev_oversees(m, q.id) and (q.ref ilike l or q.title ilike l)
    union all select jsonb_build_object('type', 'bd_listing', 'id', q.id, 'ref', q.ref, 'title', q.title, 'state', q.state) from public.bd_listings q where b and (q.ref ilike l or q.title ilike l)
    union all select jsonb_build_object('type', 'es_unit', 'id', u.id, 'ref', u.ref, 'title', u.building || ', ' || u.code || coalesce(', ' || u.label, ''), 'state', u.build_state) from public.es_units u where e and app.es_reads(m, u.project_id) and (u.ref ilike l or u.code ilike l or u.label ilike l)
    union all select jsonb_build_object('type', 'sp_zone', 'id', z.id, 'ref', z.ref, 'title', z.name, 'state', case when z.credited_at is null then 'open' else 'accepted' end) from public.sp_zones z where app.sp_sees(m, z) and (z.ref ilike l or z.name ilike l) limit 20) z));
end $$;

create or replace function app.ex_tick()
returns jsonb language plpgsql security definer set search_path = '' as $$
declare x record; n int := 0; v_day text := app.business_date()::text; v uuid;
begin
  for x in select s.id from public.ws_needs s join public.ws_orders o on o.id = s.order_id where o.state = 'released' and s.ended_at is null loop perform app.ws_shortage(x.id); end loop;
  for x in select unit_id from public.es_holds where state = 'held' and ends_at <= now() loop perform app.es_expire(x.unit_id); n := n + 1; end loop;
  update public.ev_bookings set state = 'expired', ended_at = now() where state = 'held' and hold_until <= now();
  for x in select id from public.bd_listings where state = 'published' and closes_at <= now() loop perform app.bd_close(app.bot_id(), x.id); perform app.log_event(app.bot_id(), 'BD.LISTING', 'bd_listing', x.id, (select ref from public.bd_listings where id = x.id), null, 'published', 'closed'); n := n + 1; end loop;
  for x in select e.id, e.ends_on, c.id customer_id, c.owner_id, c.ref, c.name from public.cu_entitlements e join public.cu_customers c on c.id = e.customer_id where e.state = 'active' and c.state = 'active' and e.ends_on <= app.business_date() + 30 loop
    insert into public.cu_renewals (entitlement_id, ends_on, owner_id) values (x.id, x.ends_on, x.owner_id) on conflict (entitlement_id, ends_on) do nothing;
    if found then perform app.notify(x.owner_id, 'action', 'A customer agreement ends soon', x.name, 'cu_customer', x.customer_id, x.ref, 'renew:' || x.id::text, 'cu-renew:' || x.id::text || ':' || x.ends_on::text, x.ends_on::timestamptz); n := n + 1; end if; end loop;
  for x in select r.id, r.ref, k.title, v2.pilot_owner_id, v2.ends_on, v2.id rev from public.ex_records r join public.ex_catalogue k on k.code = r.code join public.ex_revisions v2 on v2.id = r.revision_id join public.ex_activations a on a.record_id = r.id and a.ended_at is null where v2.ends_on <= app.business_date() + 7 loop
    perform app.notify(x.pilot_owner_id, 'reminder', case when x.ends_on < app.business_date() then 'A trial is over. Record the result' else 'A trial ends soon' end, x.title, 'ex_record', x.id, x.ref, 'ending', 'ex-end:' || x.rev::text || ':' || (x.ends_on < app.business_date())::text, x.ends_on::timestamptz); end loop;
  for x in select r.id, r.ref, k.title, v2.pilot_owner_id from public.ex_records r join public.ex_catalogue k on k.code = r.code join public.ex_revisions v2 on v2.id = r.revision_id join public.ex_activations a on a.record_id = r.id and a.ended_at is null and a.stopped_at is null loop
    if not app.person_is_active(x.pilot_owner_id) then select min(id::text)::uuid into v from public.people where app.person_has_role(id, 'MGT'); perform app.raise_exception_case('function_owner', 'ex_record', x.id, x.ref, null, x.title || ' has no active owner.', 'Management names a new owner in a new request, or stops the function.', 'ex-owner:' || x.id::text, v); else perform app.resolve_exception_case('ex-owner:' || x.id::text, app.bot_id(), 'The owner is active.'); end if; end loop;
  for x in select s.id, s.owner_id, s.title, s.due_on, u.id unit_id, u.ref, u.name from public.ex_steps s join public.ex_units u on u.id = s.unit_id where u.state = 'setup' and s.state in ('open', 'returned') and s.owner_id is not null and s.due_on < app.business_date() loop perform app.notify(x.owner_id, 'reminder', 'A setup step is late', x.title || ', ' || x.name, 'ex_unit', x.unit_id, x.ref, 'step:' || x.id::text, 'unit-late:' || x.id::text || ':' || v_day, x.due_on::timestamptz); end loop;
  for x in select q.id, q.owner_id, q.summary, q.next_response_at, c.id customer_id, c.ref from public.cu_reports q join public.cu_customers c on c.id = q.customer_id where q.state = 'open' and q.next_response_at < now() loop perform app.notify(x.owner_id, 'reminder', 'A customer still waits for an answer', x.summary, 'cu_customer', x.customer_id, x.ref, 'report:' || x.id::text, 'cu-late:' || x.id::text || ':' || v_day, x.next_response_at); end loop;
  for x in select o.id, o.ref, o.planner_id, o.due_on, i.name from public.ws_orders o join public.ws_definitions d on d.id = o.definition_id join public.stock_items i on i.id = d.item_id where o.state = 'released' and o.due_on < app.business_date() loop perform app.notify(x.planner_id, 'reminder', 'A production order is late', x.name, 'ws_order', x.id, x.ref, 'late', 'ws-late:' || x.id::text || ':' || v_day, x.due_on::timestamptz); end loop;
  for x in select u.id, u.no, u.hold_owner_id, u.hold_reason, o.id order_id, o.ref from public.ws_units u join public.ws_orders o on o.id = u.order_id where u.state = 'held' and u.hold_owner_id is not null and u.hold_review_on <= app.business_date() loop perform app.notify(x.hold_owner_id, 'reminder', 'A held unit is due for review', 'Unit ' || x.no || coalesce(': ' || x.hold_reason, ''), 'ws_order', x.order_id, x.ref, 'hold:' || x.id::text, 'ws-hold:' || x.id::text || ':' || v_day); end loop;
  return jsonb_build_object('handled', n);
end $$;
alter function public.worker_tick() set schema app;
alter function app.worker_tick() rename to worker_tick_rollout;
create or replace function public.worker_tick()
returns jsonb language plpgsql security definer set search_path = '' as $$
declare v jsonb := app.worker_tick_rollout(); x jsonb;
begin
  begin x := app.ex_tick();
  exception when others then x := jsonb_build_object('error', left(sqlerrm, 300)); perform app.raise_exception_case('growth_worker', 'worker', null, 'GROWTH', null, 'The automatic run of the optional functions failed.', 'IT checks the last run. ' || left(sqlerrm, 200), 'growth-worker'); end;
  if not x ? 'error' then perform app.resolve_exception_case('growth-worker', null, 'The automatic run works again.'); end if; return v || jsonb_build_object('growth', x);
end $$;

-- The forms stay optional: they work only while their function is in use.
update public.form_definitions set entry_mode = 'native', native_path = '/growth/templates/' || id where id ~ '^X(0[1-9]|1[0-4])$';

do $$
declare t text; f record;
begin
  for t in select c.relname from pg_class c join pg_namespace n on n.oid = c.relnamespace where n.nspname = 'public' and c.relkind = 'r' and c.relname ~ '^(ex|ws|sw|cu|ev|bd|es|sp)_' loop
    execute format('alter table public.%I enable row level security', t); execute format('revoke all on public.%I from public, anon, authenticated, service_role', t); execute format('grant select on public.%I to service_role', t); end loop;
  for f in select p.oid::regprocedure as sig from pg_proc p join pg_namespace n on n.oid = p.pronamespace where n.nspname in ('app', 'public')
              and (p.proacl is null or exists (select 1 from aclexplode(p.proacl) a where a.grantee = 0) or (n.nspname = 'app' and p.proname in ('worker_tick_rollout', 'my_work_rollout', 'search_rollout', 'person_can_read_document_rollout'))) loop
    execute 'revoke all on function ' || f.sig || ' from public, anon, authenticated, service_role'; end loop;
  for f in select p.oid::regprocedure as sig from pg_proc p join pg_namespace n on n.oid = p.pronamespace where n.nspname = 'public' and p.proname in ('growth_mine', 'growth_home', 'get_growth', 'get_growth_unit', 'growth_locate', 'growth_page', 'workshop_choices', 'workshop_home', 'get_workshop_definition', 'get_workshop_order', 'workshop_trace', 'products_home', 'document_choices', 'get_product', 'get_product_release', 'get_product_incident', 'get_customer', 'events_home', 'get_event', 'bidding_home', 'get_listing', 'estate_home', 'get_estate_unit', 'spaces_home', 'get_space', 'my_work', 'search') loop
    execute 'grant execute on function ' || f.sig || ' to authenticated'; end loop;
  grant execute on function public.worker_tick() to service_role;
end $$;
