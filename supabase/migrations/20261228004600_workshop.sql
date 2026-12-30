-- Volume 17 EX01 and EX02: what the workshop may make, production orders, dated needs and capacity.
-- The stock ledger stays the only place where goods move.

-- One approved revision of something the workshop makes (X02)
create table public.ws_definitions (
  id                  uuid primary key default gen_random_uuid(),
  ref                 text not null unique,
  item_id             uuid not null references public.stock_items(id),
  variant             text,
  revision            text not null,
  drawing_id          uuid not null references public.documents(id),
  drawing_revision_id uuid not null references public.document_revisions(id),
  test_id             uuid references public.documents(id),
  test_revision_id    uuid references public.document_revisions(id),
  effective_from      date not null,
  effective_until     date,
  owner_id            uuid not null references public.people(id),
  state               text not null default 'draft' check (state in ('draft', 'review', 'returned', 'approved', 'withdrawn')),
  change_no           int not null default 1,
  reason              text,
  created_by          uuid not null references public.people(id),
  created_at          timestamptz not null default now(),
  approved_by         uuid references public.people(id),
  approved_at         timestamptz,
  updated_at          timestamptz not null default now(),
  constraint ws_definitions_period_ck check (effective_until >= effective_from),
  constraint ws_definitions_revision_key unique nulls not distinct (item_id, variant, revision)
);
create trigger ws_definitions_touch before update on public.ws_definitions for each row execute function app.touch_updated_at();
create table public.ws_materials (
  id            uuid primary key default gen_random_uuid(),
  definition_id uuid not null references public.ws_definitions(id),
  line_no       int not null,
  item_id       uuid not null references public.stock_items(id),
  quantity      numeric(18, 6) not null check (quantity > 0),          -- for one output, in the unit of the drawing
  unit          text not null,
  conversion    numeric(18, 8) check (conversion > 0),                 -- stock units in one drawing unit
  grade         text,
  allowance     numeric(18, 6) not null default 0 check (allowance >= 0), -- planned loss for one output, in stock units
  cut_length    numeric(18, 4) check (cut_length > 0),                 -- shortest unbroken piece, in stock units
  location_id   uuid references public.stock_locations(id),
  unique (definition_id, line_no)
);
create index ws_materials_item_idx on public.ws_materials (item_id);
create table public.ws_operations (
  id            uuid primary key default gen_random_uuid(),
  definition_id uuid not null references public.ws_definitions(id),
  seq           int not null,
  after_seq     int,
  title         text not null,
  center_id     uuid references public.ex_units(id),
  capability    text,
  setup_minutes numeric(10, 2) not null default 0 check (setup_minutes >= 0),
  run_minutes   numeric(10, 2) not null check (run_minutes >= 0),      -- for one output
  evidence      text,
  hold_point    boolean not null default false,
  unique (definition_id, seq), constraint ws_operations_after_ck check (after_seq < seq)
);
create table public.ws_tools (
  id            uuid primary key default gen_random_uuid(),
  definition_id uuid not null references public.ws_definitions(id),
  item_id       uuid not null references public.stock_items(id),
  note          text,
  unique (definition_id, item_id)
);
create table public.ws_checks (
  id            uuid primary key default gen_random_uuid(),
  definition_id uuid not null references public.ws_definitions(id),
  line_no       int not null,
  title         text not null,
  method        text,
  unit          text,
  rule          text,
  low           numeric(18, 6),
  high          numeric(18, 6),
  sample        text,
  reviewer_id   uuid references public.people(id),
  failure       text,
  unique (definition_id, line_no), constraint ws_checks_range_ck check (high >= low)
);
create table public.ws_alternatives (
  id           uuid primary key default gen_random_uuid(),
  ref          text not null unique,
  material_id  uuid not null references public.ws_materials(id),
  item_id      uuid not null references public.stock_items(id),
  conversion   numeric(18, 8) not null default 1 check (conversion > 0), -- units of the substitute for one unit of the original
  evaluation   text not null,
  restrictions text not null,
  document_id  uuid not null references public.documents(id),
  starts_on    date not null,
  ends_on      date not null check (ends_on >= starts_on),
  state        text not null default 'review' check (state in ('review', 'approved', 'refused')),
  proposed_by  uuid not null references public.people(id),
  decided_by   uuid references public.people(id),
  decided_at   timestamptz,
  created_at   timestamptz not null default now()
);
create index ws_alternatives_material_idx on public.ws_alternatives (material_id);

-- X03. An order is a commitment to work. It creates no goods.
create table public.ws_orders (
  id             uuid primary key default gen_random_uuid(),
  ref            text not null unique,
  origin         text not null check (origin in ('project', 'replenishment', 'prototype')),
  definition_id  uuid not null references public.ws_definitions(id),
  quantity       numeric(18, 4) not null check (quantity > 0),
  workshop_id    uuid not null references public.ex_units(id),
  cost_center_id uuid references public.ex_units(id),
  planner_id     uuid not null references public.people(id),
  engineer_id    uuid not null references public.people(id),           -- technical owner
  parent_id      uuid references public.ws_orders(id),
  charter_id     uuid references public.projects(id),                  -- prototype: the approved internal project
  reason         text not null,
  route          text not null check (route in ('make', 'buy', 'subcontract')),
  route_reason   text not null,
  vendor         text,
  spend          numeric(18, 2) check (spend > 0),
  currency       text,
  spend_ref      text,
  may_split      boolean not null default false,
  starts_on      date not null,
  due_on         date not null,
  state          text not null default 'draft' check (state in ('draft', 'review', 'returned', 'ready', 'released', 'closed', 'cancelled')),
  revision       int not null default 1,
  note           text,
  buy_request_id uuid references public.buy_requests(id),
  released_by    uuid references public.people(id),
  released_at    timestamptz,
  closed_by      uuid references public.people(id),
  closed_at      timestamptz,
  close_note     text,
  created_at     timestamptz not null default now(),
  updated_at     timestamptz not null default now(),
  constraint ws_orders_period_ck check (due_on >= starts_on), constraint ws_orders_parent_ck check (parent_id is distinct from id),
  constraint ws_orders_spend_ck check ((spend is null) = (currency is null))
);
create index ws_orders_definition_idx on public.ws_orders (definition_id);
create index ws_orders_parent_idx on public.ws_orders (parent_id) where parent_id is not null;
create index ws_orders_open_idx on public.ws_orders (due_on) where state not in ('closed', 'cancelled');
create trigger ws_orders_touch before update on public.ws_orders for each row execute function app.touch_updated_at();
-- Who gets the outputs. The original demand is never rewritten by a design change.
create table public.ws_lines (
  id             uuid primary key default gen_random_uuid(),
  order_id       uuid not null references public.ws_orders(id),
  line_no        int not null,
  project_id     uuid references public.projects(id),
  package_id     uuid references public.work_packages(id),
  quantity       numeric(18, 4) not null check (quantity > 0),
  destination_id uuid not null references public.stock_locations(id),
  needed_on      date not null,
  unique (order_id, line_no)
);
create index ws_lines_project_idx on public.ws_lines (project_id) where project_id is not null;
-- Quantities by definition revision. A change ends one line and starts others.
create table public.ws_parts (
  id            uuid primary key default gen_random_uuid(),
  order_id      uuid not null references public.ws_orders(id),
  definition_id uuid not null references public.ws_definitions(id),
  quantity      numeric(18, 4) not null check (quantity > 0),
  change_id     uuid,
  created_at    timestamptz not null default now(),
  ended_at      timestamptz
);
create index ws_parts_order_idx on public.ws_parts (order_id);
-- What the order needs, frozen at release. The store sets it aside and issues it through S07 and S08.
create table public.ws_needs (
  id          uuid primary key default gen_random_uuid(),
  order_id    uuid not null references public.ws_orders(id),
  part_id     uuid not null references public.ws_parts(id),
  material_id uuid not null references public.ws_materials(id),
  item_id     uuid not null references public.stock_items(id),
  net         numeric(18, 4) not null check (net > 0),
  gross       numeric(18, 4) not null check (gross >= net),
  cut_length  numeric(18, 4),
  asked       numeric(18, 4) not null check (asked > 0),
  asked_note  text,
  alternative_id uuid references public.ws_alternatives(id),
  demand_id   uuid references public.stock_demands(id),
  ended_at    timestamptz
);
create index ws_needs_order_idx on public.ws_needs (order_id);
create index ws_needs_item_idx on public.ws_needs (item_id) where ended_at is null;
alter table public.stock_demands alter column project_id drop not null, add column ws_need_id uuid references public.ws_needs(id);
alter table public.stock_demands add constraint stock_demands_for_ck check (project_id is not null or ws_need_id is not null);
create index stock_demands_need_idx on public.stock_demands (ws_need_id) where ws_need_id is not null;
-- One continuing case for each material an order is short of
create table public.ws_shortages (
  id             uuid primary key default gen_random_uuid(),
  need_id        uuid not null unique references public.ws_needs(id),
  quantity       numeric(18, 4) not null check (quantity >= 0),
  pieces         int not null default 0,                               -- unbroken lengths still missing
  owner_id       uuid not null references public.people(id),
  buy_request_id uuid references public.buy_requests(id),
  plan           text,
  opened_at      timestamptz not null default now(),
  changed_at     timestamptz not null default now(),
  settled_at     timestamptz
);

create table public.ws_steps (
  id            uuid primary key default gen_random_uuid(),
  order_id      uuid not null references public.ws_orders(id),
  part_id       uuid not null references public.ws_parts(id),
  operation_id  uuid not null references public.ws_operations(id),
  seq           int not null,
  owner_id      uuid references public.people(id),
  inspector_id  uuid references public.people(id),
  passed_by     uuid references public.people(id),                     -- hold point
  passed_at     timestamptz,
  passed_note   text,
  ended_at      timestamptz,
  unique (part_id, operation_id)
);
create index ws_steps_order_idx on public.ws_steps (order_id);
create table public.ws_downtimes (
  id         uuid primary key default gen_random_uuid(),
  center_id  uuid not null references public.ex_units(id),
  starts_at  timestamptz not null,
  ends_at    timestamptz not null check (ends_at > starts_at),
  reason     text not null,
  recorded_by uuid not null references public.people(id),
  cancelled_at timestamptz
);
create index ws_downtimes_center_idx on public.ws_downtimes (center_id, starts_at) where cancelled_at is null;
create table public.ws_bookings (
  id           uuid primary key default gen_random_uuid(),
  step_id      uuid not null references public.ws_steps(id),
  center_id    uuid not null references public.ex_units(id),
  person_id    uuid not null references public.people(id),
  tool_id      uuid references public.stock_batches(id),
  quantity     numeric(18, 4) not null check (quantity > 0),
  starts_at    timestamptz not null,
  ends_at      timestamptz not null check (ends_at > starts_at),
  booked_by    uuid not null references public.people(id),
  cancelled_at timestamptz
);
create index ws_bookings_center_idx on public.ws_bookings (center_id, starts_at) where cancelled_at is null;
create index ws_bookings_person_idx on public.ws_bookings (person_id, starts_at) where cancelled_at is null;

-- ---------------------------------------------------------------------------------------------
-- Definition
-- ---------------------------------------------------------------------------------------------
create or replace function app.ws_drawing_problem(p_document uuid, p_revision uuid)
returns text language sql stable security definer set search_path = '' as $$
  select case when d.status <> 'active' then d.ref || ' is archived' when d.current_revision_id is distinct from p_revision then d.ref || ' has a newer revision' when v.state not in ('registered', 'approved') then d.ref || ' is not approved'
    when exists (select 1 from public.document_issues where document_id = d.id) and not exists (select 1 from public.document_issues where document_id = d.id and revision_id = p_revision and status = 'current') then d.ref || ' was withdrawn' end
  from public.documents d left join public.document_revisions v on v.id = p_revision where d.id = p_document
$$;
-- The chain of subassemblies that leads back to the output itself.
create or replace function app.ws_cycle(p_definition uuid)
returns text language sql stable security definer set search_path = '' as $$
  with recursive walk as (
    select d.item_id root, m.item_id, array[d.item_id] seen, (select name from public.stock_items where id = d.item_id) || ' > ' || i.name path from public.ws_definitions d join public.ws_materials m on m.definition_id = d.id join public.stock_items i on i.id = m.item_id where d.id = p_definition
    union all
    select w.root, m.item_id, w.seen || w.item_id, w.path || ' > ' || i.name from walk w join public.ws_definitions d on d.item_id = w.item_id and d.state in ('approved', 'review') join public.ws_materials m on m.definition_id = d.id join public.stock_items i on i.id = m.item_id where w.item_id <> w.root and not w.item_id = any (w.seen))
  select path from walk where item_id = root order by length(path) limit 1
$$;
create or replace function app.ws_def_blocks(p_definition uuid)
returns text[] language sql stable security definer set search_path = '' as $$
  select coalesce(array_agg(t order by k, t), '{}') from (
    select 1 k, 'It contains itself: ' || app.ws_cycle(p_definition) t where app.ws_cycle(p_definition) is not null
    union all select 2, app.ws_drawing_problem(d.drawing_id, d.drawing_revision_id) from public.ws_definitions d where d.id = p_definition
    union all select 2, app.ws_drawing_problem(d.test_id, d.test_revision_id) from public.ws_definitions d where d.id = p_definition and d.test_id is not null
    union all select 3, 'The item ' || i.name || ' is not approved' from public.ws_definitions d join public.stock_items i on i.id = d.item_id where d.id = p_definition and i.state <> 'active'
    union all select 4, 'The material list is empty' where not exists (select 1 from public.ws_materials where definition_id = p_definition)
    union all select 4, i.name || ' is not in use as a material' from public.ws_materials m join public.stock_items i on i.id = m.item_id where m.definition_id = p_definition and i.state <> 'active'
    union all select 4, i.name || ': how many ' || i.unit || ' are in one ' || m.unit || '?' from public.ws_materials m join public.stock_items i on i.id = m.item_id where m.definition_id = p_definition and m.conversion is null and app.normalize(m.unit) <> app.normalize(i.unit)
    union all select 4, i.name || ' is a tool. List it as equipment' from public.ws_materials m join public.stock_items i on i.id = m.item_id where m.definition_id = p_definition and i.category in ('tool', 'equipment') and not exists (select 1 from public.ws_definitions x where x.item_id = i.id)
    union all select 5, 'There are no operations' where not exists (select 1 from public.ws_operations where definition_id = p_definition)
    union all select 5, o.title || ' has no work center' from public.ws_operations o where o.definition_id = p_definition and o.center_id is null
    union all select 5, o.title || ' follows an operation that is not listed' from public.ws_operations o where o.definition_id = p_definition and o.after_seq is not null and not exists (select 1 from public.ws_operations x where x.definition_id = p_definition and x.seq = o.after_seq)
    union all select 6, 'There is no inspection plan' where not exists (select 1 from public.ws_checks where definition_id = p_definition)
    union all select 6, c.title || ' has no ' || case when c.method is null then 'method' when c.rule is null then 'acceptance rule' when c.reviewer_id is null then 'reviewer' else 'failure route' end from public.ws_checks c where c.definition_id = p_definition and (c.method is null or c.rule is null or c.reviewer_id is null or c.failure is null)) z where t is not null
$$;
create or replace function app.ws_def_open(p_actor uuid, p_id uuid)
returns public.ws_definitions language plpgsql security definer set search_path = '' as $$
declare d public.ws_definitions;
begin
  select * into d from public.ws_definitions where id = p_id for update; if not found then perform app.fail('not_found', 'This item is unavailable.'); end if;
  perform app.ex_need(p_actor, 'EX01', (select name from public.stock_items where id = d.item_id));
  if not (d.owner_id = p_actor or app.stock_role(p_actor, 'ENG')) then perform app.fail('forbidden', 'An engineer prepares the definition.'); end if;
  if d.state not in ('draft', 'returned') then perform app.fail('invalid_transition', 'This revision is fixed. Prepare a new revision.'); end if;
  update public.ws_definitions set change_no = change_no + 1 where id = d.id; return d;
end $$;
create or replace function app.op_workshop_definition(p_actor uuid, p jsonb)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare d public.ws_definitions; i public.stock_items; v_id uuid := app.j_uuid(p, 'definition_id'); v_from uuid := app.j_uuid(p, 'copy_id'); v_draw uuid := app.j_uuid(p, 'drawing_id'); v_test uuid := app.j_uuid(p, 'test_id');
begin
  if v_id is not null then d := app.ws_def_open(p_actor, v_id); end if;
  perform app.require_fields(p, 'item_id', 'revision', 'drawing_id', 'effective_from', 'owner_id');
  select * into i from public.stock_items where id = app.j_uuid(p, 'item_id') and state <> 'retired'; if not found then perform app.fail('invalid_input', 'Choose an item in use.'); end if; perform app.ex_need(p_actor, 'EX01', i.name);
  if not app.stock_role(p_actor, 'ENG') then perform app.fail('forbidden', 'An engineer prepares the definition.'); end if;
  if d.id is not null and d.item_id <> i.id then perform app.fail('invalid_input', 'A revision stays with its item.'); end if; if i.tracking = 'reel' then perform app.fail('invalid_input', 'An output is tracked by serial number, lot or quantity.'); end if;
  perform app.eng_person(app.j_uuid(p, 'owner_id'), 'owner'); perform app.stock_evidence(p_actor, v_draw, 'Attach the drawing.'); perform app.stock_evidence(p_actor, v_test);
  if d.id is null then
    insert into public.ws_definitions (ref, item_id, variant, revision, drawing_id, drawing_revision_id, test_id, test_revision_id, effective_from, effective_until, owner_id, created_by)
    values (app.next_ref('ws_definition', 'LC-DEF', 4), i.id, app.j_text(p, 'variant'), btrim(p ->> 'revision'), v_draw, (select current_revision_id from public.documents where id = v_draw), v_test, (select current_revision_id from public.documents where id = v_test), app.j_date(p, 'effective_from'), app.j_date(p, 'effective_until'), app.j_uuid(p, 'owner_id'), p_actor) returning * into d;
    if v_from is not null and exists (select 1 from public.ws_definitions where id = v_from and item_id = i.id) then
      insert into public.ws_materials (definition_id, line_no, item_id, quantity, unit, conversion, grade, allowance, cut_length, location_id) select d.id, line_no, item_id, quantity, unit, conversion, grade, allowance, cut_length, location_id from public.ws_materials where definition_id = v_from;
      insert into public.ws_operations (definition_id, seq, after_seq, title, center_id, capability, setup_minutes, run_minutes, evidence, hold_point) select d.id, seq, after_seq, title, center_id, capability, setup_minutes, run_minutes, evidence, hold_point from public.ws_operations where definition_id = v_from;
      insert into public.ws_tools (definition_id, item_id, note) select d.id, item_id, note from public.ws_tools where definition_id = v_from;
      insert into public.ws_checks (definition_id, line_no, title, method, unit, rule, low, high, sample, reviewer_id, failure) select d.id, line_no, title, method, unit, rule, low, high, sample, reviewer_id, failure from public.ws_checks where definition_id = v_from;
    end if;
  else update public.ws_definitions set variant = app.j_text(p, 'variant'), revision = btrim(p ->> 'revision'), drawing_id = v_draw, drawing_revision_id = (select current_revision_id from public.documents where id = v_draw), test_id = v_test, test_revision_id = (select current_revision_id from public.documents where id = v_test), effective_from = app.j_date(p, 'effective_from'), effective_until = app.j_date(p, 'effective_until'), owner_id = app.j_uuid(p, 'owner_id') where id = d.id; end if;
  perform app.stock_link(p_actor, v_draw, 'ws_definition', d.id); perform app.stock_link(p_actor, v_test, 'ws_definition', d.id);
  perform app.log_event(p_actor, 'WS.DEFINE', 'ws_definition', d.id, d.ref, null, null, 'draft', d.change_no, null, jsonb_build_object('item', i.ref, 'revision', p ->> 'revision')); return jsonb_build_object('definition_id', d.id, 'ref', d.ref);
exception when unique_violation then perform app.fail('duplicate', 'This revision already exists for the item.'); return null;
end $$;
create or replace function app.op_workshop_materials(p_actor uuid, p jsonb)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare d public.ws_definitions; x jsonb; n int := 0; i public.stock_items;
begin
  d := app.ws_def_open(p_actor, app.j_uuid(p, 'definition_id')); perform app.require_fields(p, 'lines'); delete from public.ws_materials where definition_id = d.id;
  for x in select value from jsonb_array_elements(p -> 'lines') loop
    if app.j_uuid(x, 'item_id') is null then continue; end if; perform app.require_fields(x, 'quantity', 'unit'); n := n + 1;
    select * into i from public.stock_items where id = app.j_uuid(x, 'item_id'); if not found then perform app.fail('invalid_input', 'Choose the material of line ' || n || '.'); end if;
    if app.j_num(x, 'quantity') <= 0 or coalesce(app.j_num(x, 'allowance'), 0) < 0 then perform app.fail('invalid_input', 'Line ' || n || ' needs a quantity above zero and an allowance of zero or more.'); end if;
    insert into public.ws_materials (definition_id, line_no, item_id, quantity, unit, conversion, grade, allowance, cut_length, location_id)
    values (d.id, n, i.id, app.j_num(x, 'quantity'), btrim(x ->> 'unit'), coalesce(app.j_num(x, 'conversion'), case when app.normalize(x ->> 'unit') = app.normalize(i.unit) then 1 end), app.j_text(x, 'grade'), coalesce(app.j_num(x, 'allowance'), 0), app.j_num(x, 'cut_length'), app.j_uuid(x, 'location_id'));
  end loop;
  if n = 0 then perform app.fail('missing_fields', 'List at least one material.'); end if; perform app.log_event(p_actor, 'WS.DEFINE', 'ws_definition', d.id, d.ref, null, null, null, d.change_no + 1, null, jsonb_build_object('materials', n)); return jsonb_build_object('definition_id', d.id);
end $$;
create or replace function app.op_workshop_operations(p_actor uuid, p jsonb)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare d public.ws_definitions; x jsonb; n int := 0;
begin
  d := app.ws_def_open(p_actor, app.j_uuid(p, 'definition_id')); perform app.require_fields(p, 'lines'); delete from public.ws_operations where definition_id = d.id;
  for x in select value from jsonb_array_elements(p -> 'lines') loop
    if app.j_text(x, 'title') is null then continue; end if; perform app.require_fields(x, 'run_minutes'); n := n + 1;
    if app.j_num(x, 'after_seq') >= n then perform app.fail('invalid_input', x ->> 'title' || ' can only follow an earlier operation.'); end if;
    if app.j_uuid(x, 'center_id') is not null and not exists (select 1 from public.ex_units where id = app.j_uuid(x, 'center_id') and kind = 'work_center' and state <> 'closed') then perform app.fail('invalid_input', 'Choose a work center in use.'); end if;
    insert into public.ws_operations (definition_id, seq, after_seq, title, center_id, capability, setup_minutes, run_minutes, evidence, hold_point) values (d.id, n, app.j_num(x, 'after_seq'), btrim(x ->> 'title'), app.j_uuid(x, 'center_id'), app.j_text(x, 'capability'), coalesce(app.j_num(x, 'setup_minutes'), 0), app.j_num(x, 'run_minutes'), app.j_text(x, 'evidence'), coalesce(app.j_text(x, 'hold_point') in ('yes', 'true'), false));
  end loop;
  if n = 0 then perform app.fail('missing_fields', 'List at least one operation.'); end if; perform app.log_event(p_actor, 'WS.DEFINE', 'ws_definition', d.id, d.ref, null, null, null, d.change_no + 1, null, jsonb_build_object('operations', n)); return jsonb_build_object('definition_id', d.id);
end $$;
create or replace function app.op_workshop_tools(p_actor uuid, p jsonb)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare d public.ws_definitions; x uuid;
begin
  d := app.ws_def_open(p_actor, app.j_uuid(p, 'definition_id')); delete from public.ws_tools where definition_id = d.id;
  foreach x in array app.ex_uuids(p, 'item_ids') loop if not exists (select 1 from public.stock_items where id = x and category in ('tool', 'equipment')) then perform app.fail('invalid_input', 'Equipment is chosen from tools and equipment.'); end if; insert into public.ws_tools (definition_id, item_id) values (d.id, x); end loop;
  perform app.log_event(p_actor, 'WS.DEFINE', 'ws_definition', d.id, d.ref, null, null, null, d.change_no + 1); return jsonb_build_object('definition_id', d.id);
end $$;
create or replace function app.op_workshop_checks(p_actor uuid, p jsonb)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare d public.ws_definitions; x jsonb; n int := 0;
begin
  d := app.ws_def_open(p_actor, app.j_uuid(p, 'definition_id')); perform app.require_fields(p, 'lines'); delete from public.ws_checks where definition_id = d.id;
  for x in select value from jsonb_array_elements(p -> 'lines') loop
    if app.j_text(x, 'title') is null then continue; end if; n := n + 1;
    if app.j_uuid(x, 'reviewer_id') is not null and not app.stock_role(app.j_uuid(x, 'reviewer_id'), 'REV') then perform app.fail('invalid_input', app.person_name(app.j_uuid(x, 'reviewer_id')) || ' does not hold the reviewer role.'); end if;
    insert into public.ws_checks (definition_id, line_no, title, method, unit, rule, low, high, sample, reviewer_id, failure) values (d.id, n, btrim(x ->> 'title'), app.j_text(x, 'method'), app.j_text(x, 'unit'), app.j_text(x, 'rule'), app.j_num(x, 'low'), app.j_num(x, 'high'), app.j_text(x, 'sample'), app.j_uuid(x, 'reviewer_id'), app.j_text(x, 'failure'));
  end loop;
  if n = 0 then perform app.fail('missing_fields', 'List at least one check.'); end if; perform app.log_event(p_actor, 'WS.DEFINE', 'ws_definition', d.id, d.ref, null, null, null, d.change_no + 1, null, jsonb_build_object('checks', n)); return jsonb_build_object('definition_id', d.id);
end $$;
create or replace function app.op_workshop_definition_submit(p_actor uuid, p jsonb)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare d public.ws_definitions; b text[]; v uuid;
begin
  d := app.ws_def_open(p_actor, app.j_uuid(p, 'definition_id')); b := app.ws_def_blocks(d.id); if cardinality(b) > 0 then perform app.fail('policy_hold', array_to_string(b, '. ') || '.'); end if;
  update public.ws_definitions set state = 'review', reason = null where id = d.id;
  v := app.ex_ask(p_actor, 'EXD', 'ws_definition', d.id, d.ref, d.change_no + 1, null, 'Definition of ' || (select name from public.stock_items where id = d.item_id) || ', revision ' || d.revision, '{}'::jsonb, '[{"requirement":"TEC","label":"Technical approval"}]'::jsonb);
  perform app.log_event(p_actor, 'WS.DEFINE', 'ws_definition', d.id, d.ref, null, d.state, 'review', d.change_no + 1); return jsonb_build_object('definition_id', d.id, 'request_id', v);
end $$;
create or replace function app.decide_ws_definition(r public.approval_requests, p_actor uuid, p_outcome text, p_reason text)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare b text[];
begin
  if p_outcome = 'approve' then b := app.ws_def_blocks(r.subject_id); if cardinality(b) > 0 then perform app.fail('policy_hold', array_to_string(b, '. ') || '.'); end if; end if;
  update public.ws_definitions set state = case p_outcome when 'approve' then 'approved' when 'return' then 'returned' else 'withdrawn' end, reason = p_reason, approved_by = case p_outcome when 'approve' then p_actor end, approved_at = case p_outcome when 'approve' then now() end where id = r.subject_id;
  perform app.log_event(p_actor, 'WS.DEFINE', 'ws_definition', r.subject_id, r.subject_ref, null, 'review', p_outcome, r.subject_revision, p_reason); return jsonb_build_object('definition_id', r.subject_id);
end $$;
create or replace function app.op_workshop_definition_withdraw(p_actor uuid, p jsonb)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare d public.ws_definitions;
begin
  perform app.require_fields(p, 'definition_id', 'reason'); select * into d from public.ws_definitions where id = app.j_uuid(p, 'definition_id') for update;
  if d.id is null or not (d.owner_id = p_actor or app.is_authority_holder(p_actor, 'TEC')) then perform app.fail('forbidden', 'The owner or the technical authority withdraws a revision.'); end if; if d.state = 'withdrawn' then perform app.fail('invalid_transition', 'It is already withdrawn.'); end if;
  perform app.close_approvals('ws_definition', d.id, null, 'cancelled', p ->> 'reason'); update public.ws_definitions set state = 'withdrawn', reason = btrim(p ->> 'reason') where id = d.id;
  perform app.log_event(p_actor, 'WS.DEFINE', 'ws_definition', d.id, d.ref, null, d.state, 'withdrawn', null, p ->> 'reason'); return jsonb_build_object('definition_id', d.id);
end $$;
create or replace function app.op_workshop_alternative(p_actor uuid, p jsonb)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare m public.ws_materials; a public.ws_alternatives; i public.stock_items;
begin
  perform app.require_fields(p, 'material_id', 'item_id', 'evaluation', 'restrictions', 'document_id', 'starts_on', 'ends_on'); perform app.ex_need(p_actor, 'EX01'); if not app.stock_role(p_actor, 'ENG') then perform app.fail('forbidden', 'An engineer proposes a substitute.'); end if;
  select * into m from public.ws_materials where id = app.j_uuid(p, 'material_id'); select * into i from public.stock_items where id = app.j_uuid(p, 'item_id') and state = 'active'; if m.id is null or i.id is null or i.id = m.item_id then perform app.fail('invalid_input', 'Choose the original line and a different approved item.'); end if;
  if app.j_date(p, 'ends_on') < app.business_date() then perform app.fail('invalid_input', 'The end date is in the past.'); end if; perform app.stock_evidence(p_actor, app.j_uuid(p, 'document_id'), 'Attach the evaluation. A similar name proves nothing.');
  insert into public.ws_alternatives (ref, material_id, item_id, conversion, evaluation, restrictions, document_id, starts_on, ends_on, proposed_by) values (app.next_ref('ws_alternative', 'LC-ALT', 4), m.id, i.id, coalesce(app.j_num(p, 'conversion'), 1), btrim(p ->> 'evaluation'), btrim(p ->> 'restrictions'), app.j_uuid(p, 'document_id'), app.j_date(p, 'starts_on'), app.j_date(p, 'ends_on'), p_actor) returning * into a;
  perform app.stock_link(p_actor, a.document_id, 'ws_definition', m.definition_id); perform app.ex_ask(p_actor, 'EXD', 'ws_alternative', a.id, a.ref, 1, null, i.name || ' instead of ' || (select name from public.stock_items where id = m.item_id), jsonb_build_object('reason', a.evaluation, 'basis', a.restrictions), '[{"requirement":"TEC","label":"Technical approval"}]'::jsonb);
  perform app.log_event(p_actor, 'WS.ALTERNATIVE', 'ws_alternative', a.id, a.ref, null, null, 'review', null, a.evaluation); return jsonb_build_object('alternative_id', a.id, 'definition_id', m.definition_id);
end $$;
create or replace function app.decide_ws_alternative(r public.approval_requests, p_actor uuid, p_outcome text, p_reason text)
returns jsonb language plpgsql security definer set search_path = '' as $$
begin
  update public.ws_alternatives set state = case p_outcome when 'approve' then 'approved' else 'refused' end, decided_by = p_actor, decided_at = now() where id = r.subject_id;
  perform app.log_event(p_actor, 'WS.ALTERNATIVE', 'ws_alternative', r.subject_id, r.subject_ref, null, 'review', p_outcome, null, p_reason); return jsonb_build_object('alternative_id', r.subject_id);
end $$;

-- ---------------------------------------------------------------------------------------------
-- What is there, what is coming, what is missing
-- ---------------------------------------------------------------------------------------------
-- p_quantity in stock units, p_pieces unbroken lengths of p_cut. p_own: already set aside for this need.
create or replace function app.ws_supply(p_item uuid, p_quantity numeric, p_cut numeric, p_net numeric, p_by date, p_own numeric default 0)
returns jsonb language plpgsql stable security definer set search_path = '' as $$
declare v_hand numeric; v_free numeric; v_due numeric; v_late numeric; v_need int := 0; v_have int := 0; v_long numeric; v_short numeric;
begin
  select coalesce(sum(x.quantity), 0) into v_hand from public.stock_balances x join public.stock_batches b on b.id = x.batch_id join public.stock_locations l on l.id = x.location_id where b.item_id = p_item and x.status = 'accepted' and l.project_id is null and app.stock_hold_reason(b, null, false) is null;
  select coalesce(sum(greatest(app.stock_free(p_item, l.id), 0)), 0) into v_free from public.stock_locations l where l.is_active and l.project_id is null;
  select coalesce(sum(q) filter (where s.expected_on <= p_by), 0), coalesce(sum(q) filter (where s.expected_on is null or s.expected_on > p_by), 0) into v_due, v_late from public.stock_supplies s, lateral (select (app.supply_totals(s) ->> 'undelivered')::numeric + (app.supply_totals(s) ->> 'waiting')::numeric q) t where s.item_id = p_item and s.state = 'open' and s.project_id is null;
  if p_cut is not null then
    v_need := ceil(p_net / p_cut);
    select coalesce(sum(floor(greatest(f, 0) / p_cut)), 0), max(f) into v_have, v_long from (select app.stock_batch_free(b.id, x.location_id) f from public.stock_balances x join public.stock_batches b on b.id = x.batch_id join public.stock_locations l on l.id = x.location_id where b.item_id = p_item and x.status = 'accepted' and x.quantity > 0 and l.project_id is null) z;
    v_have := v_have + floor(p_own / p_cut);
  end if;
  v_short := greatest(p_quantity - p_own - v_free - v_due, 0);
  return jsonb_build_object('need', p_quantity, 'on_hand', v_hand, 'reserved_elsewhere', greatest(v_hand - v_free - p_own, 0), 'own', p_own, 'free', v_free, 'due', v_due, 'late', v_late, 'short', v_short, 'short_today', greatest(p_quantity - p_own - v_free, 0), 'cut_length', p_cut, 'pieces_needed', v_need, 'pieces_possible', v_have, 'pieces_short', greatest(v_need - v_have, 0), 'longest', v_long);
end $$;
create or replace function app.ws_need_supply(n public.ws_needs)
returns jsonb language sql stable security definer set search_path = '' as $$
  select app.ws_supply(n.item_id, greatest(n.asked - coalesce((select sum(r.used_quantity) from public.stock_reservations r where r.demand_id = n.demand_id), 0), 0), n.cut_length, greatest(n.net - coalesce((select sum(r.used_quantity) from public.stock_reservations r where r.demand_id = n.demand_id), 0), 0),
    (select starts_on from public.ws_orders where id = n.order_id), coalesce((select sum(r.open_quantity) from public.stock_reservations r where r.demand_id = n.demand_id), 0))
$$;
-- The same case is updated while the numbers move. It closes when nothing is missing.
create or replace function app.ws_shortage(p_need uuid)
returns void language plpgsql security definer set search_path = '' as $$
declare n public.ws_needs; o public.ws_orders; x jsonb; s public.ws_shortages; q numeric; k int; v_key text := 'ws-short:' || p_need::text; i public.stock_items;
begin
  select * into n from public.ws_needs where id = p_need; select * into o from public.ws_orders where id = n.order_id; select * into s from public.ws_shortages where need_id = n.id for update; select * into i from public.stock_items where id = n.item_id;
  if n.ended_at is not null or o.state <> 'released' then q := 0; k := 0; else x := app.ws_need_supply(n); q := (x ->> 'short')::numeric; k := (x ->> 'pieces_short')::int; end if;
  if s.id is null and q = 0 and k = 0 then return; end if;
  if s.id is null then
    insert into public.ws_shortages (need_id, quantity, pieces, owner_id) values (n.id, q, k, o.planner_id) returning * into s;
    perform app.log_event(app.bot_id(), 'WS.SHORT', 'ws_order', o.id, o.ref, null, null, 'short', null, null, jsonb_build_object('item', i.ref, 'short', q, 'pieces', k));
  elsif s.quantity <> q or s.pieces <> k or (s.settled_at is null) <> (q > 0 or k > 0) then
    update public.ws_shortages set quantity = q, pieces = k, changed_at = now(), settled_at = case when q > 0 or k > 0 then null else now() end where id = s.id;
    perform app.log_event(app.bot_id(), 'WS.SHORT', 'ws_order', o.id, o.ref, null, null, case when q > 0 or k > 0 then 'short' else 'covered' end, null, null, jsonb_build_object('item', i.ref, 'was', s.quantity, 'short', q, 'pieces', k));
  else return; end if;
  if q > 0 or k > 0 then
    perform app.raise_exception_case('material_short', 'ws_order', o.id, o.ref, null, i.name || ' is short for ' || o.ref || '.', 'Buy it, move the date or make fewer.', v_key, o.planner_id);
    update public.exceptions set summary = i.name || ' is short for ' || o.ref || ': ' || case when q > 0 then app.qty_text(q, i.unit) else k || ' unbroken lengths of ' || app.qty_text(n.cut_length, i.unit) end || '.' where dedupe_key = v_key and state = 'open';
    perform app.notify(o.planner_id, 'action', 'Material is short', i.name || ', ' || o.ref, 'ws_order', o.id, o.ref, 'short:' || n.id::text, 'ws-short:' || n.id::text || ':' || q::text || ':' || k::text);
  else perform app.resolve_exception_case(v_key, app.bot_id(), 'The material is covered.'); perform app.close_inbox('ws_order', o.id, 'short:' || n.id::text); end if;
end $$;
-- A new delivery date is felt at once.
create or replace function app.ws_supply_moved()
returns trigger language plpgsql security definer set search_path = '' as $$
begin
  perform app.ws_shortage(n.id) from public.ws_needs n join public.ws_orders o on o.id = n.order_id and o.state = 'released' where n.item_id in (new.item_id) and n.ended_at is null; return null;
end $$;
create trigger stock_supplies_shortage after insert or update of expected_on, quantity, state on public.stock_supplies for each row execute function app.ws_supply_moved();

-- Free minutes of one work center on one day. Overlapping downtime and bookings count once.
create or replace function app.ws_capacity(p_center uuid, p_day date, p_setup numeric, p_run numeric, p_quantity numeric)
returns jsonb language plpgsql stable security definer set search_path = '' as $$
declare u public.ex_units; w tstzrange; d tstzmultirange; b tstzmultirange; v_down numeric; v_all numeric; v_free numeric; v_need numeric := p_setup + p_run * p_quantity;
begin
  select * into u from public.ex_units where id = p_center; w := tstzrange((p_day + u.shift_starts) at time zone 'Africa/Addis_Ababa', (p_day + u.shift_starts) at time zone 'Africa/Addis_Ababa' + make_interval(mins => u.shift_minutes));
  select coalesce(range_agg(tstzrange(starts_at, ends_at) * w), '{}') into d from public.ws_downtimes where center_id = u.id and cancelled_at is null and tstzrange(starts_at, ends_at) && w;
  select coalesce(range_agg(tstzrange(starts_at, ends_at) * w), '{}') into b from public.ws_bookings where center_id = u.id and cancelled_at is null and tstzrange(starts_at, ends_at) && w;
  select coalesce(sum(extract(epoch from upper(r) - lower(r)) / 60), 0) into v_down from unnest(d) r; select coalesce(sum(extract(epoch from upper(r) - lower(r)) / 60), 0) into v_all from unnest(d + b) r;
  v_free := case when app.is_working_day(p_day) then u.shift_minutes - v_all else 0 end;
  return jsonb_build_object('day', p_day, 'working', app.is_working_day(p_day), 'shift', u.shift_minutes, 'down', v_down, 'booked', v_all - v_down, 'free', v_free, 'needed', v_need, 'short', greatest(v_need - v_free, 0), 'fits', case when p_run > 0 then least(greatest(floor((v_free - p_setup) / p_run), 0), p_quantity) when v_free >= p_setup then p_quantity else 0 end);
end $$;

-- ---------------------------------------------------------------------------------------------
-- Orders
-- ---------------------------------------------------------------------------------------------
create or replace function app.ws_lead(p_person uuid, p_workshop uuid)
returns boolean language sql stable security definer set search_path = '' as $$ select exists (select 1 from public.ex_units where id = p_workshop and p_person in (lead_id, alternate_id)) $$;
create or replace function app.ws_order(p_id uuid)
returns public.ws_orders language plpgsql security definer set search_path = '' as $$
declare o public.ws_orders; begin select * into o from public.ws_orders where id = p_id for update; if not found then perform app.fail('not_found', 'This item is unavailable.'); end if; return o; end $$;
create or replace function app.op_workshop_order(p_actor uuid, p jsonb)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare o public.ws_orders; d public.ws_definitions; i public.stock_items; u public.ex_units; v_id uuid := app.j_uuid(p, 'order_id'); v_origin text := p ->> 'origin'; x jsonb; n int := 0; v_sum numeric := 0; v_project uuid; l public.stock_locations; pr public.projects;
begin
  if v_id is not null then o := app.ws_order(v_id); if o.state not in ('draft', 'returned') then perform app.fail('invalid_transition', 'This order can no longer be edited.'); end if; if o.planner_id <> p_actor then perform app.fail('forbidden', 'The planner edits the draft.'); end if; end if;
  perform app.require_fields(p, 'origin', 'definition_id', 'quantity', 'workshop_id', 'engineer_id', 'reason', 'route', 'route_reason', 'starts_on', 'due_on', 'lines');
  select * into d from public.ws_definitions where id = app.j_uuid(p, 'definition_id'); if d.state is distinct from 'approved' then perform app.fail('policy_hold', 'Choose an approved definition.'); end if; select * into i from public.stock_items where id = d.item_id;
  u := app.ex_workshop(app.j_uuid(p, 'workshop_id')); perform app.ex_need(p_actor, 'EX02', i.name, u.location_id); perform app.stock_check_quantity(i, app.j_num(p, 'quantity'));
  if v_origin not in ('project', 'replenishment', 'prototype') or p ->> 'route' not in ('make', 'buy', 'subcontract') then perform app.fail('invalid_input', 'Choose where the need comes from and how it is covered.'); end if;
  if app.j_date(p, 'starts_on') < app.business_date() or app.j_date(p, 'due_on') < app.j_date(p, 'starts_on') then perform app.fail('invalid_input', 'The dates must be today or later, and in order.'); end if;
  if app.j_uuid(p, 'cost_center_id') is not null and not exists (select 1 from public.ex_units where id = app.j_uuid(p, 'cost_center_id') and kind = 'cost_center' and state = 'open') then perform app.fail('invalid_input', 'Choose an open cost center.'); end if;
  if not app.stock_role(app.j_uuid(p, 'engineer_id'), 'ENG') then perform app.fail('invalid_input', 'The technical owner must be an engineer.'); end if; if app.j_num(p, 'spend') is not null then perform app.require_fields(p, 'currency', 'spend_ref'); end if; if p ->> 'route' = 'subcontract' then perform app.require_fields(p, 'vendor'); end if;
  if v_origin = 'replenishment' and not app.stock_role(p_actor, 'STORE') then perform app.fail('forbidden', 'A custodian proposes a replenishment.'); end if;
  if v_origin = 'prototype' then select * into pr from public.projects where id = app.j_uuid(p, 'charter_id'); if pr.id is null or pr.entry_route <> 'internal' or pr.stage not in ('executing', 'mobilizing', 'testing') then perform app.fail('policy_hold', 'A prototype needs an approved internal project.'); end if; end if;
  if app.j_uuid(p, 'parent_id') is not null and not exists (select 1 from public.ws_orders q join public.ws_materials m on m.definition_id = q.definition_id where q.id = app.j_uuid(p, 'parent_id') and m.item_id = i.id and q.state not in ('closed', 'cancelled')) then perform app.fail('invalid_input', 'The larger order does not use this item.'); end if;
  if o.id is null then
    insert into public.ws_orders (ref, origin, definition_id, quantity, workshop_id, cost_center_id, planner_id, engineer_id, parent_id, charter_id, reason, route, route_reason, vendor, spend, currency, spend_ref, may_split, starts_on, due_on)
    values (app.next_ref('ws_order', 'LC-WO', 5), v_origin, d.id, app.j_num(p, 'quantity'), u.id, app.j_uuid(p, 'cost_center_id'), p_actor, app.j_uuid(p, 'engineer_id'), app.j_uuid(p, 'parent_id'), case v_origin when 'prototype' then pr.id end, btrim(p ->> 'reason'), p ->> 'route', btrim(p ->> 'route_reason'), app.j_text(p, 'vendor'), app.j_num(p, 'spend'), case when app.j_num(p, 'spend') is not null then app.j_text(p, 'currency') end, app.j_text(p, 'spend_ref'), app.j_bool(p, 'may_split'), app.j_date(p, 'starts_on'), app.j_date(p, 'due_on')) returning * into o;
  else
    update public.ws_orders set origin = v_origin, definition_id = d.id, quantity = app.j_num(p, 'quantity'), workshop_id = u.id, cost_center_id = app.j_uuid(p, 'cost_center_id'), engineer_id = app.j_uuid(p, 'engineer_id'), parent_id = app.j_uuid(p, 'parent_id'), charter_id = case v_origin when 'prototype' then pr.id end, reason = btrim(p ->> 'reason'), route = p ->> 'route', route_reason = btrim(p ->> 'route_reason'), vendor = app.j_text(p, 'vendor'), spend = app.j_num(p, 'spend'), currency = case when app.j_num(p, 'spend') is not null then app.j_text(p, 'currency') end, spend_ref = app.j_text(p, 'spend_ref'),
      may_split = app.j_bool(p, 'may_split'), starts_on = app.j_date(p, 'starts_on'), due_on = app.j_date(p, 'due_on'), revision = revision + 1 where id = o.id returning * into o; delete from public.ws_lines where order_id = o.id;
  end if;
  for x in select value from jsonb_array_elements(p -> 'lines') loop
    if app.j_num(x, 'quantity') is null then continue; end if; n := n + 1; v_project := app.j_uuid(x, 'project_id');
    select * into l from public.stock_locations where id = app.j_uuid(x, 'destination_id') and is_active; if l.id is null then perform app.fail('invalid_input', 'Choose where line ' || n || ' goes.'); end if;
    if (v_origin = 'project') <> (v_project is not null) then perform app.fail('invalid_input', case when v_origin = 'project' then 'Choose the project of line ' || n || '.' else 'Only a project order names projects.' end); end if;
    if v_project is not null then if not app.person_can_read_project(p_actor, v_project) then perform app.fail('not_found', 'Choose a project you take part in for line ' || n || '.'); end if; perform app.eng_project(v_project); if app.j_uuid(x, 'package_id') is null then perform app.fail('missing_fields', 'Choose the work package of line ' || n || '.'); end if; perform app.eng_package(app.j_uuid(x, 'package_id'), v_project); if l.project_id is not null and l.project_id <> v_project then perform app.fail('invalid_input', l.name || ' belongs to another project.'); end if; end if;
    insert into public.ws_lines (order_id, line_no, project_id, package_id, quantity, destination_id, needed_on) values (o.id, n, v_project, app.j_uuid(x, 'package_id'), app.j_num(x, 'quantity'), l.id, coalesce(app.j_date(x, 'needed_on'), o.due_on)); v_sum := v_sum + app.j_num(x, 'quantity');
  end loop;
  if v_sum <> o.quantity then perform app.fail('invalid_input', 'The destinations add up to ' || app.num_text(v_sum) || ', the order is for ' || app.num_text(o.quantity) || '.'); end if;
  perform app.log_event(p_actor, 'WS.ORDER', 'ws_order', o.id, o.ref, null, null, 'draft', o.revision, o.reason); return jsonb_build_object('order_id', o.id, 'ref', o.ref);
end $$;
create or replace function app.op_workshop_submit(p_actor uuid, p jsonb)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare o public.ws_orders := app.ws_order(app.j_uuid(p, 'order_id')); u public.ex_units; g jsonb := '[{"requirement":"TEC","label":"Technical suitability"}]'::jsonb; n int := 0; x record; v uuid;
begin
  if o.planner_id <> p_actor then perform app.fail('forbidden', 'The planner sends the order.'); end if; if o.state not in ('draft', 'returned') then perform app.fail('invalid_transition', 'This order was already sent.'); end if; u := app.ex_workshop(o.workshop_id); perform app.ex_need(p_actor, 'EX02', null, u.location_id);
  for x in select pr.pm_id, string_agg(distinct pr.name, ' and ') name from public.ws_lines l join public.projects pr on pr.id = l.project_id where l.order_id = o.id group by 1 loop
    if x.pm_id is null then perform app.fail('policy_hold', x.name || ' has no project owner.'); end if;
    -- one person decides once per request: an owner who is also the authority confirms the need with that decision
    if x.pm_id = app.unit_authority('TEC', o.workshop_id) then g := jsonb_set(g, '{0,label}', to_jsonb('Technical suitability and need of ' || x.name));
    elsif x.pm_id <> p_actor and not (o.spend is not null and x.pm_id = app.unit_authority('FIN', o.workshop_id)) then n := n + 1; g := g || jsonb_build_object('requirement', 'PM', 'slot', n, 'designated', x.pm_id, 'label', 'Need of ' || x.name); end if;
  end loop;
  if o.spend is not null then g := g || jsonb_build_object('requirement', 'FIN', 'label', 'Spending'); end if; if o.origin = 'replenishment' then g := g || jsonb_build_object('requirement', 'MGT', 'label', 'Quantity and funding'); end if;
  update public.ws_orders set state = 'review', note = null where id = o.id;
  v := app.ex_ask(p_actor, 'EXO', 'ws_order', o.id, o.ref, o.revision, null, 'Production order ' || o.ref || ': ' || app.num_text(o.quantity) || ' of ' || (select i.name from public.ws_definitions d join public.stock_items i on i.id = d.item_id where d.id = o.definition_id), jsonb_build_object('reason', o.reason, 'basis', o.route_reason, 'amount', o.spend, 'currency', o.currency), g, o.workshop_id);
  perform app.log_event(p_actor, 'WS.ORDER', 'ws_order', o.id, o.ref, null, o.state, 'review', o.revision); return jsonb_build_object('order_id', o.id, 'request_id', v);
end $$;
create or replace function app.decide_ws_order(r public.approval_requests, p_actor uuid, p_outcome text, p_reason text)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare o public.ws_orders := app.ws_order(r.subject_id); u public.ex_units; w uuid;
begin
  update public.ws_orders set state = case p_outcome when 'approve' then 'ready' when 'return' then 'returned' else 'cancelled' end, note = p_reason where id = o.id; select * into u from public.ex_units where id = o.workshop_id;
  if p_outcome = 'approve' then if o.route = 'buy' then perform app.notify(o.planner_id, 'action', 'The need is approved. Link its purchase request', o.reason, 'ws_order', o.id, o.ref, 'buy', 'ws-buy:' || o.id::text);
    else foreach w in array array_remove(array[u.lead_id, u.alternate_id], null) loop perform app.notify(w, 'action', 'A production order is ready to release', o.reason, 'ws_order', o.id, o.ref, 'release', 'ws-ready:' || o.id::text || ':' || w::text, o.starts_on::timestamptz); end loop; end if; end if;
  perform app.log_event(p_actor, 'WS.ORDER', 'ws_order', o.id, o.ref, null, 'review', p_outcome, o.revision, p_reason); return jsonb_build_object('order_id', o.id);
end $$;
-- X03 stops here: the purchase itself follows F01 with its own decisions.
create or replace function app.op_workshop_buy(p_actor uuid, p jsonb)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare o public.ws_orders := app.ws_order(app.j_uuid(p, 'order_id')); v_buy uuid := app.j_uuid(p, 'buy_request_id'); s public.ws_shortages;
begin
  perform app.require_fields(p, 'buy_request_id'); if not (o.planner_id = p_actor or app.ws_lead(p_actor, o.workshop_id)) then perform app.fail('forbidden', 'The planner or the workshop lead links the purchase.'); end if; if not exists (select 1 from public.buy_requests where id = v_buy and state = 'sent') then perform app.fail('invalid_input', 'Choose a purchase request that was sent.'); end if;
  if app.j_uuid(p, 'shortage_id') is not null then
    update public.ws_shortages h set buy_request_id = v_buy, plan = app.j_text(p, 'note') from public.ws_needs n where h.id = app.j_uuid(p, 'shortage_id') and n.id = h.need_id and n.order_id = o.id returning h.* into s; if s.id is null then perform app.fail('invalid_input', 'Choose a shortage of this order.'); end if;
  else if o.route <> 'buy' or o.state <> 'ready' then perform app.fail('invalid_transition', 'This order is not covered by buying.'); end if; update public.ws_orders set state = 'closed', buy_request_id = v_buy, closed_by = p_actor, closed_at = now(), close_note = 'Covered by a purchase request.' where id = o.id; perform app.close_inbox('ws_order', o.id, 'buy'); end if;
  perform app.log_event(p_actor, 'WS.BUY', 'ws_order', o.id, o.ref, null, null, null, null, app.j_text(p, 'note'), jsonb_build_object('request', (select ref from public.buy_requests where id = v_buy))); return jsonb_build_object('order_id', o.id);
end $$;
-- Freeze one quantity under one definition: materials, operations and, for serial numbers, the units.
create or replace function app.ws_part(p_actor uuid, o public.ws_orders, p_definition uuid, p_quantity numeric, p_change uuid, p_first boolean)
returns uuid language plpgsql security definer set search_path = '' as $$
declare t public.ws_parts; m public.ws_materials; i public.stock_items; n public.ws_needs; q numeric; g numeric; v_dem uuid; v_who uuid;
begin
  insert into public.ws_parts (order_id, definition_id, quantity, change_id) values (o.id, p_definition, p_quantity, p_change) returning * into t;
  insert into public.ws_steps (order_id, part_id, operation_id, seq) select o.id, t.id, id, seq from public.ws_operations where definition_id = p_definition;
  if not p_first then return t.id; end if;
  for m in select * from public.ws_materials where definition_id = p_definition order by line_no loop
    select * into i from public.stock_items where id = m.item_id; q := round(m.quantity * coalesce(m.conversion, 1) * p_quantity, 4); g := round(q + m.allowance * p_quantity, 4); if i.whole_units then g := ceil(g); q := ceil(q); end if;
    insert into public.ws_needs (order_id, part_id, material_id, item_id, net, gross, cut_length, asked) values (o.id, t.id, m.id, i.id, q, g, m.cut_length, g) returning * into n;
    insert into public.stock_demands (ref, item_id, quantity, intended_use, needed_on, destination_id, requested_by, ws_need_id) values (app.next_ref('stock_demand', 'LC-REQ', 5), i.id, g, 'Production order ' || o.ref, o.starts_on, (select location_id from public.ex_units where id = o.workshop_id), p_actor, n.id) returning id into v_dem;
    update public.ws_needs set demand_id = v_dem where id = n.id;
    for v_who in select distinct l.custodian_id from public.stock_locations l where l.is_active and l.project_id is null and app.stock_free(i.id, l.id) > 0 loop perform app.notify(v_who, 'action', 'The workshop asks for stock you hold', i.name || ', ' || app.qty_text(g, i.unit), 'stock_demand', v_dem, (select ref from public.stock_demands where id = v_dem), 'reserve', 'stock-demand:' || v_dem::text || ':' || v_who::text, o.starts_on::timestamptz); end loop;
    perform app.ws_shortage(n.id);
  end loop; return t.id;
end $$;
create or replace function app.op_workshop_release(p_actor uuid, p jsonb)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare o public.ws_orders := app.ws_order(app.j_uuid(p, 'order_id')); d public.ws_definitions; b text[]; u public.ex_units; v_part uuid; w uuid; i public.stock_items; k int;
begin
  if not app.ws_lead(p_actor, o.workshop_id) then perform app.fail('forbidden', 'The workshop lead releases the order.'); end if; if o.planner_id = p_actor then perform app.fail('forbidden', 'You planned this order. The other lead releases it.'); end if;
  if o.state <> 'ready' or o.route = 'buy' then perform app.fail('invalid_transition', 'This order is not ready to release.'); end if; u := app.ex_workshop(o.workshop_id); select * into d from public.ws_definitions where id = o.definition_id; select * into i from public.stock_items where id = d.item_id; perform app.ex_need(p_actor, 'EX02', i.name, u.location_id);
  b := app.ws_def_blocks(d.id); if d.state <> 'approved' then b := b || ('The definition is not approved any more'::text); end if; if app.business_date() not between d.effective_from and coalesce(d.effective_until, 'infinity'::date) then b := b || ('The definition is not in force today'::text); end if;
  if exists (select 1 from public.ws_operations q join public.ex_units c on c.id = q.center_id where q.definition_id = d.id and c.state <> 'open') then b := b || ('A work center is not open'::text); end if;
  if cardinality(b) > 0 then perform app.fail('policy_hold', array_to_string(b, '. ') || '.'); end if;
  perform app.require_fields(p, 'operator_id'); w := app.eng_person(app.j_uuid(p, 'operator_id'), 'operator'); if not app.ex_in(w, 'EX02') then perform app.fail('invalid_input', app.person_name(w) || ' is not part of the approved group.'); end if;
  update public.ws_orders set state = 'released', released_by = p_actor, released_at = now() where id = o.id returning * into o; v_part := app.ws_part(p_actor, o, d.id, o.quantity, null, true);
  update public.ws_steps set owner_id = w where part_id = v_part;
  if i.tracking = 'serial' then for k in 1 .. o.quantity::int loop insert into public.ws_units (order_id, part_id, no, quantity) values (o.id, v_part, k, 1); end loop; end if;
  perform app.close_inbox('ws_order', o.id, 'release'); perform app.notify(w, 'action', 'A production order is released to you', i.name || ', ' || app.qty_text(o.quantity, i.unit), 'ws_order', o.id, o.ref, 'work', 'ws-work:' || o.id::text || ':' || w::text, o.due_on::timestamptz);
  perform app.log_event(p_actor, 'WS.RELEASE', 'ws_order', o.id, o.ref, null, 'ready', 'released', o.revision, app.j_text(p, 'note'), jsonb_build_object('definition', d.ref, 'revision', d.revision, 'quantity', o.quantity)); return jsonb_build_object('order_id', o.id);
end $$;
create or replace function app.op_workshop_assign(p_actor uuid, p jsonb)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare s public.ws_steps; o public.ws_orders; v uuid := app.j_uuid(p, 'owner_id');
begin
  select * into s from public.ws_steps where id = app.j_uuid(p, 'step_id') for update; o := app.ws_order(s.order_id); if not app.ws_lead(p_actor, o.workshop_id) then perform app.fail('forbidden', 'The workshop lead assigns the work.'); end if; if o.state <> 'released' then perform app.fail('invalid_transition', 'This order is not open.'); end if;
  perform app.eng_person(v, 'operator'); if not app.ex_in(v, 'EX02') then perform app.fail('invalid_input', app.person_name(v) || ' is not part of the approved group.'); end if; if app.j_uuid(p, 'inspector_id') is not null and (app.j_uuid(p, 'inspector_id') = v or not app.stock_role(app.j_uuid(p, 'inspector_id'), 'REV')) then perform app.fail('invalid_input', 'The hold point needs an independent reviewer.'); end if;
  update public.ws_steps set owner_id = v, inspector_id = app.j_uuid(p, 'inspector_id') where id = s.id; perform app.notify(v, 'action', 'A workshop operation is yours', (select title from public.ws_operations where id = s.operation_id) || ', ' || o.ref, 'ws_order', o.id, o.ref, 'work', 'ws-step:' || s.id::text || ':' || v::text);
  perform app.log_event(p_actor, 'WS.ASSIGN', 'ws_order', o.id, o.ref, null, null, null, null, null, jsonb_build_object('operation', s.seq, 'owner_id', v)); return jsonb_build_object('order_id', o.id);
end $$;
-- Whole bars or reels can be longer than the calculated need. The reason stays with the request.
create or replace function app.op_workshop_ask(p_actor uuid, p jsonb)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare n public.ws_needs; o public.ws_orders; i public.stock_items; q numeric := app.j_num(p, 'quantity'); a public.ws_alternatives; v_dem uuid;
begin
  perform app.require_fields(p, 'need_id', 'quantity', 'reason'); select * into n from public.ws_needs where id = app.j_uuid(p, 'need_id') for update; o := app.ws_order(n.order_id); if not (p_actor = o.planner_id or app.ws_lead(p_actor, o.workshop_id)) then perform app.fail('forbidden', 'The planner or the workshop lead changes the request.'); end if;
  if o.state <> 'released' or n.ended_at is not null then perform app.fail('invalid_transition', 'This need is closed.'); end if;
  if app.j_uuid(p, 'alternative_id') is not null then
    select * into a from public.ws_alternatives where id = app.j_uuid(p, 'alternative_id') and material_id = n.material_id and state = 'approved' and app.business_date() between starts_on and ends_on; if a.id is null then perform app.fail('policy_hold', 'This substitute is not approved for the line today.'); end if;
    if exists (select 1 from public.stock_reservations where demand_id = n.demand_id and open_quantity + used_quantity > 0) then perform app.fail('policy_hold', 'Stock is already set aside. Release it first.'); end if;
  end if;
  select * into i from public.stock_items where id = coalesce(a.item_id, n.item_id); perform app.stock_check_quantity(i, q); if q < app.demand_covered(n.demand_id) then perform app.fail('policy_hold', 'More than this is already set aside.'); end if;
  if a.id is not null and a.id is distinct from n.alternative_id then
    update public.ws_needs set item_id = i.id, alternative_id = a.id, net = round(net * a.conversion, 4), gross = round(gross * a.conversion, 4), asked = q, asked_note = btrim(p ->> 'reason'), cut_length = cut_length * a.conversion where id = n.id; update public.stock_demands set item_id = i.id, quantity = q where id = n.demand_id;
  else update public.ws_needs set asked = q, asked_note = btrim(p ->> 'reason') where id = n.id; update public.stock_demands set quantity = q where id = n.demand_id; end if;
  perform app.demand_refresh(n.demand_id); perform app.ws_shortage(n.id); perform app.log_event(p_actor, 'WS.ASK', 'ws_order', o.id, o.ref, null, null, null, null, p ->> 'reason', jsonb_build_object('item', i.ref, 'was', n.asked, 'now', q)); return jsonb_build_object('order_id', o.id);
end $$;
create or replace function app.op_workshop_downtime(p_actor uuid, p jsonb)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare u public.ex_units; v uuid := app.j_uuid(p, 'downtime_id');
begin
  if v is not null then select c.* into u from public.ex_units c join public.ws_downtimes d on d.center_id = c.id where d.id = v; else perform app.require_fields(p, 'center_id', 'starts_at', 'ends_at', 'reason'); select * into u from public.ex_units where id = app.j_uuid(p, 'center_id') and kind = 'work_center'; end if;
  if u.id is null then perform app.fail('invalid_input', 'Choose a work center.'); end if; if not (p_actor in (u.lead_id, u.alternate_id) or app.ws_lead(p_actor, u.parent_id)) then perform app.fail('forbidden', 'The lead of the work center records this.'); end if;
  if v is not null then update public.ws_downtimes set cancelled_at = now() where id = v; else if app.j_ts(p, 'ends_at') <= app.j_ts(p, 'starts_at') then perform app.fail('invalid_input', 'The end must be after the start.'); end if; insert into public.ws_downtimes (center_id, starts_at, ends_at, reason, recorded_by) values (u.id, app.j_ts(p, 'starts_at'), app.j_ts(p, 'ends_at'), btrim(p ->> 'reason'), p_actor) returning id into v; end if;
  perform app.log_event(p_actor, 'WS.DOWN', 'ex_unit', u.id, u.ref, null, null, null, null, app.j_text(p, 'reason')); return jsonb_build_object('unit_id', u.id, 'downtime_id', v);
end $$;
create or replace function app.op_workshop_book(p_actor uuid, p jsonb)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare s public.ws_steps; o public.ws_orders; q public.ws_operations; u public.ex_units; w tstzrange; v_need numeric; v_qty numeric := app.j_num(p, 'quantity'); c jsonb; h text; v_who uuid := app.j_uuid(p, 'person_id'); v_tool uuid := app.j_uuid(p, 'tool_id'); v_day date; v_left numeric; v_id uuid;
begin
  if app.j_uuid(p, 'booking_id') is not null then select x.* into s from public.ws_steps x join public.ws_bookings b on b.step_id = x.id where b.id = app.j_uuid(p, 'booking_id'); else perform app.require_fields(p, 'step_id', 'starts_at', 'quantity', 'person_id'); select * into s from public.ws_steps where id = app.j_uuid(p, 'step_id'); end if;
  o := app.ws_order(s.order_id); if not (app.ws_lead(p_actor, o.workshop_id) or p_actor = o.planner_id) then perform app.fail('forbidden', 'The planner or the workshop lead books capacity.'); end if;
  if app.j_uuid(p, 'booking_id') is not null then update public.ws_bookings set cancelled_at = now() where id = app.j_uuid(p, 'booking_id') and cancelled_at is null; perform app.log_event(p_actor, 'WS.BOOK', 'ws_order', o.id, o.ref, null, 'booked', 'free'); return jsonb_build_object('order_id', o.id); end if;
  if o.state <> 'released' or s.ended_at is not null then perform app.fail('invalid_transition', 'This operation is not open.'); end if; perform app.ex_need(p_actor, 'EX02');
  select * into q from public.ws_operations where id = s.operation_id; select * into u from public.ex_units where id = coalesce(app.j_uuid(p, 'center_id'), q.center_id) and kind = 'work_center' and state = 'open' for update; if u.id is null then perform app.fail('policy_hold', 'This work center is not open.'); end if;
  if u.id <> q.center_id and app.normalize(coalesce(q.capability, '')) <> app.normalize(u.capability) then perform app.fail('policy_hold', u.name || ' is not qualified for this operation.'); end if;
  perform app.eng_person(v_who, 'operator'); select quantity into v_left from public.ws_parts where id = s.part_id; v_left := v_left - coalesce((select sum(quantity) from public.ws_bookings where step_id = s.id and cancelled_at is null), 0); if v_qty is null or v_qty <= 0 or v_qty > v_left then perform app.fail('invalid_input', 'At most ' || app.num_text(v_left) || ' are still to plan.'); end if;
  if v_qty < v_left and not o.may_split then perform app.fail('policy_hold', 'This order may not be split.'); end if;
  v_day := (app.j_ts(p, 'starts_at') at time zone 'Africa/Addis_Ababa')::date; c := app.ws_capacity(u.id, v_day, q.setup_minutes, q.run_minutes, v_qty);
  if (c ->> 'short')::numeric > 0 then perform app.fail('policy_hold', 'It needs ' || app.num_text((c ->> 'needed')::numeric) || ' minutes and ' || app.num_text((c ->> 'free')::numeric) || ' are free: ' || app.num_text((c ->> 'short')::numeric) || ' short. ' || app.num_text((c ->> 'fits')::numeric) || ' would fit if the batch may be split.'); end if;
  v_need := (c ->> 'needed')::numeric; w := tstzrange(app.j_ts(p, 'starts_at'), app.j_ts(p, 'starts_at') + make_interval(secs => (v_need * 60)::double precision));
  if not w <@ tstzrange((v_day + u.shift_starts) at time zone 'Africa/Addis_Ababa', (v_day + u.shift_starts) at time zone 'Africa/Addis_Ababa' + make_interval(mins => u.shift_minutes)) then perform app.fail('policy_hold', 'It does not fit in the shift from that time.'); end if;
  select reason into h from public.ws_downtimes where center_id = u.id and cancelled_at is null and tstzrange(starts_at, ends_at) && w limit 1; if h is not null then perform app.fail('policy_hold', u.name || ' is not available then: ' || h || '.'); end if;
  if exists (select 1 from public.ws_bookings where center_id = u.id and cancelled_at is null and tstzrange(starts_at, ends_at) && w) then perform app.fail('policy_hold', u.name || ' is already booked then.'); end if;
  perform pg_advisory_xact_lock(hashtextextended('ws-book', 0));
  if exists (select 1 from public.ws_bookings where person_id = v_who and cancelled_at is null and tstzrange(starts_at, ends_at) && w) then perform app.fail('policy_hold', app.person_name(v_who) || ' is already booked then.'); end if;
  if v_tool is not null then
    if not exists (select 1 from public.stock_batches b join public.ws_tools t on t.item_id = b.item_id where b.id = v_tool and t.definition_id = q.definition_id) then perform app.fail('invalid_input', 'Choose equipment from the equipment list.'); end if;
    if exists (select 1 from public.ws_bookings where tool_id = v_tool and cancelled_at is null and tstzrange(starts_at, ends_at) && w) then perform app.fail('policy_hold', 'This equipment is already booked then.'); end if; end if;
  insert into public.ws_bookings (step_id, center_id, person_id, tool_id, quantity, starts_at, ends_at, booked_by) values (s.id, u.id, v_who, v_tool, v_qty, lower(w), upper(w), p_actor) returning id into v_id;
  perform app.log_event(p_actor, 'WS.BOOK', 'ws_order', o.id, o.ref, null, null, 'booked', null, null, jsonb_build_object('center', u.name, 'quantity', v_qty, 'from', lower(w), 'to', upper(w))); return jsonb_build_object('order_id', o.id, 'booking_id', v_id, 'ends_at', upper(w));
end $$;
