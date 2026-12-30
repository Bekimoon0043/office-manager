-- Volume 17 EX03, EX04 and EX05: work on the floor, material, inspection, dispatch, cost and closing.

-- An output keeps its identity through rework. A replacement is a new unit linked to the first one.
create table public.ws_units (
  id           uuid primary key default gen_random_uuid(),
  order_id     uuid not null references public.ws_orders(id),
  part_id      uuid not null references public.ws_parts(id),
  no           int not null,
  quantity     numeric(18, 4) not null check (quantity > 0),           -- one, or the size of a lot
  serial       text,                                                   -- serial or lot number
  state        text not null default 'planned' check (state in ('planned', 'making', 'ready', 'held', 'accepted', 'rejected', 'scrapped', 'lost', 'cancelled')),
  hold_reason  text,                                                   -- a hold on top of the state: change or questioned material
  hold_owner_id uuid references public.people(id),
  hold_review_on date,
  first_result text check (first_result in ('pass', 'hold', 'fail')),  -- written once
  first_at     timestamptz,
  made_on      date,
  batch_id     uuid unique references public.stock_batches(id),        -- one acceptance, one stock record
  accepted_at  timestamptz,
  replaces_id  uuid unique references public.ws_units(id),
  settle_note  text,
  unique (order_id, no)
);
create index ws_units_part_idx on public.ws_units (part_id);
create or replace function app.ws_unit_guard()
returns trigger language plpgsql set search_path = '' as $$
begin
  if old.first_result is not null and new.first_result is distinct from old.first_result then raise exception 'The first result of a unit never changes.' using errcode = 'P0001', detail = 'immutable'; end if;
  if old.batch_id is not null and new.batch_id is distinct from old.batch_id then raise exception 'An accepted unit has one stock record.' using errcode = 'P0001', detail = 'immutable'; end if; return new;
end $$;
create trigger ws_units_guard before update on public.ws_units for each row execute function app.ws_unit_guard();

create table public.ws_runs (
  id              uuid primary key default gen_random_uuid(),
  order_id        uuid not null references public.ws_orders(id),
  step_id         uuid not null references public.ws_steps(id),
  kind            text not null check (kind in ('work', 'rework')),
  performed_by    uuid not null references public.people(id),
  entered_by      uuid not null references public.people(id),
  started_at      timestamptz not null,
  stopped_at      timestamptz not null check (stopped_at > started_at),
  quantity        numeric(18, 4) not null check (quantity > 0),
  unit_ids        uuid[] not null default '{}',
  equipment       text,
  machine_minutes numeric(12, 2) not null default 0 check (machine_minutes >= 0),
  note            text not null,
  problem         text,
  document_id     uuid references public.documents(id),
  state           text not null default 'recorded' check (state in ('recorded', 'approved', 'refused')),
  decided_by      uuid references public.people(id),
  decided_at      timestamptz,
  decision_note   text,
  created_at      timestamptz not null default now()
);
create index ws_runs_order_idx on public.ws_runs (order_id);
create index ws_runs_step_idx on public.ws_runs (step_id);
create table public.ws_inspections (
  id          uuid primary key default gen_random_uuid(),
  unit_id     uuid not null references public.ws_units(id),
  attempt     int not null,
  result      text not null check (result in ('pass', 'hold', 'fail')),
  values      jsonb not null,
  reviewer_id uuid not null references public.people(id),
  document_id uuid references public.documents(id),
  note        text,
  rework_id   uuid references public.ws_runs(id),                      -- the rework this retest follows
  at          timestamptz not null default now(),
  unique (unit_id, attempt)
);
create trigger ws_inspections_immutable before update or delete on public.ws_inspections for each row execute function app.block_mutation();
-- How issued material was accounted for. The quantity itself is posted by the stock closing.
create table public.ws_uses (
  id         uuid primary key default gen_random_uuid(),
  order_id   uuid not null references public.ws_orders(id),
  closing_id uuid not null references public.stock_closings(id),
  issue_id   uuid not null references public.stock_issues(id),
  unit_id    uuid references public.ws_units(id),
  kind       text not null check (kind in ('output', 'offcut', 'uncut', 'loss')),
  quantity   numeric(18, 4) not null check (quantity > 0),
  constraint ws_uses_unit_ck check (unit_id is null or kind = 'output')
);
create index ws_uses_order_idx on public.ws_uses (order_id);
create index ws_uses_unit_idx on public.ws_uses (unit_id) where unit_id is not null;
create index ws_uses_issue_idx on public.ws_uses (issue_id);
create index ws_uses_closing_idx on public.ws_uses (closing_id);
create table public.ws_signs (                                          -- X04, signed once per position
  id          uuid primary key default gen_random_uuid(),
  order_id    uuid not null references public.ws_orders(id),
  position    jsonb not null,
  note        text,
  signed_by   uuid not null references public.people(id),
  signed_at   timestamptz not null default now()
);
create index ws_signs_order_idx on public.ws_signs (order_id);
create table public.ws_outside (
  id           uuid primary key default gen_random_uuid(),
  ref          text not null unique,
  order_id     uuid not null references public.ws_orders(id),
  vendor       text not null,
  custodian    text not null,
  work         text not null,
  reference    text not null,
  sent_on      date not null,
  due_on       date not null check (due_on >= sent_on),
  condition    text not null,
  document_id  uuid references public.documents(id),
  unit_ids     uuid[] not null check (cardinality(unit_ids) > 0),
  back_ids     uuid[] not null default '{}',
  back_note    text,
  state        text not null default 'out' check (state in ('out', 'closed')),
  missing_note text,
  sent_by      uuid not null references public.people(id),
  closed_by    uuid references public.people(id),
  closed_at    timestamptz
);
create index ws_outside_order_idx on public.ws_outside (order_id);
create table public.ws_dispatches (
  id          uuid primary key default gen_random_uuid(),
  order_id    uuid not null references public.ws_orders(id),
  line_id     uuid not null references public.ws_lines(id),
  transfer_id uuid not null unique references public.stock_transfers(id),
  unit_ids    uuid[] not null,
  created_at  timestamptz not null default now()
);
create index ws_dispatches_order_idx on public.ws_dispatches (order_id);
create table public.ws_changes (
  id          uuid primary key default gen_random_uuid(),
  ref         text not null unique,
  order_id    uuid not null references public.ws_orders(id),
  part_id     uuid not null references public.ws_parts(id),
  from_id     uuid not null references public.ws_definitions(id),
  to_id       uuid not null references public.ws_definitions(id),
  reason      text not null,
  effects     text not null,                                           -- reserved stock, site interfaces, outstanding work
  started     int not null,
  outstanding int not null,
  state       text not null default 'open' check (state in ('open', 'decided', 'done')),
  stay        uuid[] not null default '{}',
  rework      uuid[] not null default '{}',
  stay_quantity numeric(18, 4),
  decision    text,
  opened_by   uuid not null references public.people(id),
  opened_at   timestamptz not null default now(),
  decided_by  uuid references public.people(id),
  decided_at  timestamptz,
  restarted_by uuid references public.people(id),
  restarted_at timestamptz,
  receipt     text                                                     -- who acknowledged the new drawing
);
create unique index ws_changes_one_open on public.ws_changes (order_id) where state <> 'done';
alter table public.ws_parts add constraint ws_parts_change_fk foreign key (change_id) references public.ws_changes(id);
-- A questioned material lot, with one case for every project it reached
create table public.ws_questions (
  id         uuid primary key default gen_random_uuid(),
  ref        text not null unique,
  batch_id   uuid not null references public.stock_batches(id),
  reason     text not null,
  document_id uuid references public.documents(id),
  opened_by  uuid not null references public.people(id),
  opened_at  timestamptz not null default now(),
  closed_by  uuid references public.people(id),
  closed_at  timestamptz,
  outcome    text
);
create unique index ws_questions_one_open on public.ws_questions (batch_id) where closed_at is null;
create table public.ws_impacts (
  id          uuid primary key default gen_random_uuid(),
  question_id uuid not null references public.ws_questions(id),
  project_id  uuid references public.projects(id),
  order_id    uuid not null references public.ws_orders(id),
  owner_id    uuid not null references public.people(id),
  unit_ids    uuid[] not null,
  outcome     text,
  settled_by  uuid references public.people(id),
  settled_at  timestamptz,
  unique nulls not distinct (question_id, project_id, order_id)
);
create index ws_impacts_owner_idx on public.ws_impacts (owner_id) where settled_at is null;

-- EX05. Rates and cost sheets are read by Finance and accounts only.
create table public.ws_rates (
  id          uuid primary key default gen_random_uuid(),
  ref         text not null unique,
  kind        text not null check (kind in ('labor', 'machine')),
  center_id   uuid references public.ex_units(id),                     -- null: every work center
  amount      numeric(18, 4) not null check (amount > 0),              -- for one hour
  currency    text not null,
  starts_on   date not null,
  ends_on     date check (ends_on >= starts_on),
  basis       text not null,
  state       text not null default 'review' check (state in ('review', 'approved', 'refused')),
  proposed_by uuid not null references public.people(id),
  created_at  timestamptz not null default now(),
  decided_by  uuid references public.people(id),
  decided_at  timestamptz
);
create index ws_rates_center_idx on public.ws_rates (center_id) where center_id is not null;
create table public.ws_costs (
  id           uuid primary key default gen_random_uuid(),
  ref          text not null unique,
  order_id     uuid not null references public.ws_orders(id),
  version      int not null,
  currency     text not null,
  lines        jsonb not null,                                          -- every element with its basis and source
  material     numeric(18, 2) not null,
  labor        numeric(18, 2) not null,
  machine      numeric(18, 2) not null,
  external     numeric(18, 2) not null,
  total        numeric(18, 2) not null,
  accepted     numeric(18, 4) not null,
  each         numeric(18, 4),
  allocation   jsonb not null default '[]'::jsonb,
  missing      text[] not null default '{}',
  state        text not null check (state in ('incomplete', 'review', 'returned', 'approved', 'replaced')),
  reason       text,
  prepared_by  uuid not null references public.people(id),
  prepared_at  timestamptz not null default now(),
  decided_by   uuid references public.people(id),
  decided_at   timestamptz,
  unique (order_id, version)
);
create or replace function app.ws_cost_guard()
returns trigger language plpgsql set search_path = '' as $$
begin
  if tg_op = 'DELETE' or (new.order_id, new.version, new.currency, new.lines, new.material, new.labor, new.machine, new.external, new.total, new.accepted, new.allocation) is distinct from (old.order_id, old.version, old.currency, old.lines, old.material, old.labor, old.machine, old.external, old.total, old.accepted, old.allocation) then raise exception 'A cost sheet is kept as it was. Prepare a new version.' using errcode = 'P0001', detail = 'immutable'; end if; return new;
end $$;
create trigger ws_costs_guard before update or delete on public.ws_costs for each row execute function app.ws_cost_guard();
alter table public.stock_batches drop constraint stock_batches_origin_check;
alter table public.stock_batches add constraint stock_batches_origin_check check (origin in ('opening', 'receipt', 'piece', 'recovered', 'found', 'made'));

-- ---------------------------------------------------------------------------------------------
-- Work
-- ---------------------------------------------------------------------------------------------
create or replace function app.ws_drawing_hold(p_part uuid)
returns text language sql stable security definer set search_path = '' as $$ select coalesce(app.ws_drawing_problem(d.drawing_id, d.drawing_revision_id), app.ws_drawing_problem(d.test_id, d.test_revision_id)) from public.ws_parts t join public.ws_definitions d on d.id = t.definition_id where t.id = p_part $$;
create or replace function app.ws_done(p_step uuid)
returns numeric language sql stable security definer set search_path = '' as $$ select coalesce(sum(quantity), 0) from public.ws_runs where step_id = p_step and kind = 'work' and state <> 'refused' $$;
create or replace function app.op_workshop_run(p_actor uuid, p jsonb)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare s public.ws_steps; o public.ws_orders; q public.ws_operations; b public.ws_steps; t public.ws_parts; v_kind text := coalesce(app.j_text(p, 'kind'), 'work'); v_who uuid := coalesce(app.j_uuid(p, 'performed_by'), p_actor); v_units uuid[] := app.ex_uuids(p, 'unit_ids'); v_qty numeric; x public.ws_units; v_why text; r public.ws_runs; v_from timestamptz := app.j_ts(p, 'started_at'); v_to timestamptz := app.j_ts(p, 'stopped_at');
begin
  perform app.require_fields(p, 'step_id', 'started_at', 'stopped_at', 'note'); select * into s from public.ws_steps where id = app.j_uuid(p, 'step_id') for update; o := app.ws_order(s.order_id); select * into q from public.ws_operations where id = s.operation_id; select * into t from public.ws_parts where id = s.part_id;
  if o.state <> 'released' or s.ended_at is not null then perform app.fail('invalid_transition', 'This operation is not open.'); end if;
  if not (s.owner_id is not distinct from p_actor or v_who = p_actor and app.ex_in(p_actor, 'EX02') or app.ws_lead(p_actor, o.workshop_id)) then perform app.fail('forbidden', 'The operator or the workshop lead records the work.'); end if; perform app.eng_person(v_who, 'person who did the work');
  if v_kind not in ('work', 'rework') then perform app.fail('invalid_input', 'Choose work or rework.'); end if;
  if v_to <= v_from or v_to > now() + interval '5 minutes' then perform app.fail('invalid_input', 'The times must be in order and not in the future.'); end if;
  v_why := app.ws_drawing_hold(t.id); if v_why is not null then perform app.fail('policy_hold', 'Work waits. ' || v_why || '. Record the change first.'); end if;
  if exists (select 1 from public.ws_changes where order_id = o.id and part_id = t.id and state <> 'done') then perform app.fail('policy_hold', 'Work waits for the decision on the changed definition.'); end if;
  foreach v_why in array array(select u.no::text from public.ws_units u where u.id = any (v_units) and (u.order_id <> o.id or u.part_id <> t.id or u.hold_reason is not null or (v_kind = 'work' and u.state not in ('planned', 'making')) or (v_kind = 'rework' and u.state <> 'held'))) loop perform app.fail('policy_hold', 'Unit ' || v_why || ' cannot be worked on now.'); end loop;
  if v_kind = 'rework' and cardinality(v_units) = 0 then perform app.fail('missing_fields', 'Choose the held units.'); end if;
  v_qty := case when cardinality(v_units) > 0 then (select sum(quantity) from public.ws_units where id = any (v_units)) else app.j_num(p, 'quantity') end; if v_qty is null or v_qty <= 0 then perform app.fail('missing_fields', 'State the quantity or choose the units.'); end if;
  if v_kind = 'work' then
    if app.ws_done(s.id) + v_qty > t.quantity then perform app.fail('invalid_input', 'Only ' || app.num_text(t.quantity - app.ws_done(s.id)) || ' are still to do at this operation.'); end if;
    if q.after_seq is not null then
      select * into b from public.ws_steps where part_id = t.id and seq = q.after_seq;
      if exists (select 1 from public.ws_operations where id = b.operation_id and hold_point) and b.passed_at is null then perform app.fail('policy_hold', 'The operation before is a hold point. A reviewer passes it first.'); end if;
      if app.ws_done(b.id) < app.ws_done(s.id) + v_qty then perform app.fail('policy_hold', 'Only ' || app.num_text(app.ws_done(b.id)) || ' passed the operation before.'); end if;
    end if;
  end if;
  if exists (select 1 from public.ws_runs where performed_by = v_who and state <> 'refused' and tstzrange(started_at, stopped_at) && tstzrange(v_from, v_to)) then perform app.fail('invalid_input', app.person_name(v_who) || ' already has work recorded in that time.'); end if;
  if q.evidence is not null and app.j_uuid(p, 'document_id') is null then perform app.fail('missing_evidence', 'This operation needs evidence: ' || q.evidence || '.'); end if; perform app.stock_evidence(p_actor, app.j_uuid(p, 'document_id'));
  insert into public.ws_runs (order_id, step_id, kind, performed_by, entered_by, started_at, stopped_at, quantity, unit_ids, equipment, machine_minutes, note, problem, document_id)
  values (o.id, s.id, v_kind, v_who, p_actor, v_from, v_to, v_qty, v_units, app.j_text(p, 'equipment'), coalesce(app.j_num(p, 'machine_minutes'), 0), btrim(p ->> 'note'), app.j_text(p, 'problem'), app.j_uuid(p, 'document_id')) returning * into r;
  if v_kind = 'work' then update public.ws_units set state = 'making' where id = any (v_units) and state = 'planned'; end if; perform app.stock_link(p_actor, r.document_id, 'ws_order', o.id);
  perform app.log_event(p_actor, 'WS.WORK', 'ws_order', o.id, o.ref, null, null, v_kind, null, r.note, jsonb_build_object('operation', q.title, 'quantity', v_qty, 'performed_by', v_who, 'minutes', extract(epoch from v_to - v_from) / 60)); return jsonb_build_object('order_id', o.id, 'run_id', r.id);
end $$;
create or replace function app.op_workshop_time(p_actor uuid, p jsonb)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare o public.ws_orders := app.ws_order(app.j_uuid(p, 'order_id')); v_ids uuid[] := app.ex_uuids(p, 'run_ids'); v_ok boolean := p ->> 'outcome' = 'accept'; n int;
begin
  perform app.require_fields(p, 'outcome'); if not app.ws_lead(p_actor, o.workshop_id) then perform app.fail('forbidden', 'The workshop lead confirms working time.'); end if; if not v_ok then perform app.require_fields(p, 'note'); end if;
  if exists (select 1 from public.ws_runs where id = any (v_ids) and performed_by = p_actor) then perform app.fail('forbidden', 'Nobody confirms their own time. The other lead does it.'); end if;
  update public.ws_runs set state = case when v_ok then 'approved' else 'refused' end, decided_by = p_actor, decided_at = now(), decision_note = app.j_text(p, 'note') where id = any (v_ids) and order_id = o.id and state = 'recorded'; get diagnostics n = row_count; if n = 0 then perform app.fail('invalid_input', 'Choose the entries to confirm.'); end if;
  perform app.log_event(p_actor, 'WS.TIME', 'ws_order', o.id, o.ref, null, 'recorded', case when v_ok then 'approved' else 'refused' end, null, app.j_text(p, 'note'), jsonb_build_object('entries', n)); return jsonb_build_object('order_id', o.id);
end $$;
create or replace function app.op_workshop_pass(p_actor uuid, p jsonb)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare s public.ws_steps; o public.ws_orders;
begin
  perform app.require_fields(p, 'step_id', 'note'); select * into s from public.ws_steps where id = app.j_uuid(p, 'step_id') for update; o := app.ws_order(s.order_id); if o.state <> 'released' or s.passed_at is not null or not exists (select 1 from public.ws_operations where id = s.operation_id and hold_point) then perform app.fail('invalid_transition', 'No hold point is waiting here.'); end if;
  if not (s.inspector_id = p_actor or (s.inspector_id is null and app.stock_role(p_actor, 'REV'))) or exists (select 1 from public.ws_runs where step_id = s.id and performed_by = p_actor) then perform app.fail('forbidden', 'An independent reviewer passes the hold point.'); end if;
  if app.ws_done(s.id) = 0 then perform app.fail('policy_hold', 'No work is recorded at this operation yet.'); end if; perform app.stock_evidence(p_actor, app.j_uuid(p, 'document_id'));
  update public.ws_steps set passed_by = p_actor, passed_at = now(), passed_note = btrim(p ->> 'note') where id = s.id; perform app.log_event(p_actor, 'WS.PASS', 'ws_order', o.id, o.ref, null, 'waiting', 'passed', null, p ->> 'note', jsonb_build_object('operation', s.seq)); return jsonb_build_object('order_id', o.id);
end $$;
-- Finished and ready for inspection. The serial number is fixed here and stays through rework.
create or replace function app.op_workshop_finish(p_actor uuid, p jsonb)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare o public.ws_orders := app.ws_order(app.j_uuid(p, 'order_id')); i public.stock_items; x jsonb; u public.ws_units; t public.ws_parts; n int := 0; v_last numeric; v_have numeric; v_who uuid;
begin
  if o.state <> 'released' then perform app.fail('invalid_transition', 'This order is not open.'); end if; if not (app.ws_lead(p_actor, o.workshop_id) or exists (select 1 from public.ws_steps where order_id = o.id and owner_id = p_actor)) then perform app.fail('forbidden', 'The operator or the workshop lead presents finished units.'); end if;
  select z.* into i from public.stock_items z join public.ws_definitions d on d.item_id = z.id where d.id = o.definition_id; perform app.require_fields(p, 'lines');
  for x in select value from jsonb_array_elements(p -> 'lines') loop
    if app.j_text(x, 'serial') is null then continue; end if;
    if i.tracking = 'serial' then
      select * into u from public.ws_units where id = app.j_uuid(x, 'unit_id') and order_id = o.id for update; if u.id is null or u.state <> 'making' or u.hold_reason is not null then perform app.fail('policy_hold', 'Unit ' || coalesce(u.no::text, '?') || ' is not being made now.'); end if;
      if exists (select 1 from public.stock_batches where item_id = i.id and lower(serial) = lower(btrim(x ->> 'serial'))) or exists (select 1 from public.ws_units z join public.ws_orders y on y.id = z.order_id join public.ws_definitions d on d.id = y.definition_id where d.item_id = i.id and z.id <> u.id and lower(z.serial) = lower(btrim(x ->> 'serial'))) then perform app.fail('duplicate', 'Serial ' || btrim(x ->> 'serial') || ' is already used.'); end if;
      update public.ws_units set serial = btrim(x ->> 'serial'), state = 'ready', made_on = app.business_date() where id = u.id;
    else
      perform app.stock_check_quantity(i, app.j_num(x, 'quantity')); select * into t from public.ws_parts where order_id = o.id and ended_at is null order by created_at desc limit 1;
      insert into public.ws_units (order_id, part_id, no, quantity, serial, state, made_on) values (o.id, t.id, (select coalesce(max(no), 0) + 1 from public.ws_units where order_id = o.id), app.j_num(x, 'quantity'), btrim(x ->> 'serial'), 'ready', app.business_date());
    end if; n := n + 1;
  end loop;
  if n = 0 then perform app.fail('missing_fields', 'Enter the serial or lot numbers.'); end if;
  for t in select * from public.ws_parts where order_id = o.id and ended_at is null loop
    select app.ws_done(id) into v_last from public.ws_steps where part_id = t.id order by seq desc limit 1; select coalesce(sum(quantity), 0) into v_have from public.ws_units where part_id = t.id and replaces_id is null and state not in ('planned', 'making', 'cancelled');
    if v_have > v_last then perform app.fail('policy_hold', 'Only ' || app.num_text(v_last) || ' passed the last operation.'); end if;
  end loop;
  for v_who in select distinct reviewer_id from public.ws_checks where definition_id = o.definition_id and reviewer_id is not null loop perform app.notify(v_who, 'action', 'Finished units wait for inspection', i.name || ', ' || o.ref, 'ws_order', o.id, o.ref, 'inspect', 'ws-inspect:' || o.id::text || ':' || v_who::text || ':' || extract(epoch from now())::text); end loop;
  perform app.log_event(p_actor, 'WS.FINISH', 'ws_order', o.id, o.ref, null, 'making', 'ready', null, null, jsonb_build_object('units', n)); return jsonb_build_object('order_id', o.id);
end $$;
-- X05. Acceptance creates one stock record. A failed first result stays on record for ever.
create or replace function app.op_workshop_inspect(p_actor uuid, p jsonb)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare u public.ws_units; o public.ws_orders; d public.ws_definitions; i public.stock_items; c public.ws_checks; x jsonb; v_values jsonb := '[]'::jsonb; v_result text := p ->> 'result'; v_num numeric; b public.stock_batches; w public.ex_units; v_to text; v_at int; v_run uuid; v_lead uuid;
begin
  perform app.require_fields(p, 'unit_id', 'result'); select * into u from public.ws_units where id = app.j_uuid(p, 'unit_id') for update; if u.id is null then perform app.fail('not_found', 'This item is unavailable.'); end if; o := app.ws_order(u.order_id); select f.* into d from public.ws_definitions f join public.ws_parts t on t.definition_id = f.id where t.id = u.part_id; select * into i from public.stock_items where id = d.item_id;
  if v_result not in ('pass', 'hold', 'fail') then perform app.fail('invalid_input', 'Choose pass, hold or fail.'); end if;
  if u.state not in ('ready', 'held') then perform app.fail('invalid_transition', case u.state when 'accepted' then 'This unit is already accepted.' else 'This unit is not waiting for an inspection.' end); end if;
  if not exists (select 1 from public.ws_checks where definition_id = d.id and reviewer_id = p_actor) and not app.stock_role(p_actor, 'REV') then perform app.fail('forbidden', 'An assigned reviewer records the result.'); end if;
  if exists (select 1 from public.ws_runs where performed_by = p_actor and u.id = any (unit_ids)) then perform app.fail('forbidden', 'You worked on this unit. Another reviewer inspects it.'); end if;
  if u.hold_reason is not null then perform app.fail('policy_hold', 'This unit is on hold: ' || u.hold_reason || '.'); end if; if o.state <> 'released' then perform app.fail('invalid_transition', 'This order is not open.'); end if;
  for c in select * from public.ws_checks where definition_id = d.id order by line_no loop
    select value into x from jsonb_array_elements(case when jsonb_typeof(p -> 'values') = 'array' then p -> 'values' else '[]'::jsonb end) where value ->> 'check_id' = c.id::text; if x is null or app.j_text(x, 'value') is null then perform app.fail('missing_fields', 'Enter the result of ' || c.title || '.'); end if;
    if c.low is not null or c.high is not null then
      begin v_num := (x ->> 'value')::numeric; exception when others then perform app.fail('invalid_input', c.title || ' needs a number.'); end;
      if v_result = 'pass' and (v_num < c.low or v_num > c.high) then perform app.fail('policy_hold', c.title || ' is outside the approved rule: ' || c.rule || '.'); end if; end if;
    v_values := v_values || jsonb_build_object('check_id', c.id, 'title', c.title, 'method', c.method, 'rule', c.rule, 'unit', c.unit, 'value', btrim(x ->> 'value')); x := null;
  end loop;
  if v_result <> 'pass' then perform app.require_fields(p, 'note'); end if; perform app.stock_evidence(p_actor, app.j_uuid(p, 'document_id'), 'Attach the inspection record.');
  if u.state = 'held' then select id into v_run from public.ws_runs where u.id = any (unit_ids) and kind = 'rework' order by created_at desc limit 1; end if;
  select coalesce(max(attempt), 0) + 1 into v_at from public.ws_inspections where unit_id = u.id;
  insert into public.ws_inspections (unit_id, attempt, result, values, reviewer_id, document_id, note, rework_id) values (u.id, v_at, v_result, v_values, p_actor, app.j_uuid(p, 'document_id'), app.j_text(p, 'note'), v_run);
  if v_result = 'pass' then
    select * into w from public.ex_units where id = o.workshop_id; b := app.stock_new_batch(p_actor, i, 'made', jsonb_build_object('serial', case when i.tracking = 'serial' then u.serial end, 'lot_no', case when i.tracking <> 'serial' then u.serial end, 'expires_on', p ->> 'expires_on'));
    -- an experimental output is kept apart and never issued by the ordinary route
    v_to := case when o.origin = 'prototype' then 'quarantine' else 'accepted' end; if o.origin = 'prototype' then update public.stock_batches set condition = 'Experimental. Not for ordinary issue (' || o.ref || ')' where id = b.id; end if;
    perform app.stock_post(p_actor, b.id, u.quantity, 'MADE', 'made', null, null, v_to, w.location_id, null, null, 'ws_unit', u.id, null, app.j_uuid(p, 'document_id'), o.ref);
    update public.ws_units set state = 'accepted', batch_id = b.id, accepted_at = now(), first_result = coalesce(first_result, v_result), first_at = coalesce(first_at, now()), hold_owner_id = null, hold_review_on = null where id = u.id; perform app.stock_link(p_actor, app.j_uuid(p, 'document_id'), 'stock_batch', b.id);
  else
    select lead_id into v_lead from public.ex_units where id = o.workshop_id;
    update public.ws_units set state = case v_result when 'hold' then 'held' else 'rejected' end, first_result = coalesce(first_result, v_result), first_at = coalesce(first_at, now()), hold_owner_id = coalesce(app.j_uuid(p, 'owner_id'), v_lead), hold_review_on = coalesce(app.j_date(p, 'review_on'), app.add_working_days(app.business_date(), 2)) where id = u.id;
    perform app.notify(coalesce(app.j_uuid(p, 'owner_id'), v_lead), 'action', case v_result when 'hold' then 'A unit is held after inspection' else 'A unit was rejected' end, coalesce(u.serial, u.no::text) || ': ' || (p ->> 'note'), 'ws_order', o.id, o.ref, 'held:' || u.id::text, 'ws-held:' || u.id::text || ':' || v_at::text, app.j_date(p, 'review_on')::timestamptz);
  end if;
  perform app.stock_link(p_actor, app.j_uuid(p, 'document_id'), 'ws_order', o.id); if v_result = 'pass' then perform app.close_inbox('ws_order', o.id, 'held:' || u.id::text); end if;
  if not exists (select 1 from public.ws_units where order_id = o.id and state = 'ready') then perform app.close_inbox('ws_order', o.id, 'inspect'); end if;
  perform app.log_event(p_actor, 'WS.INSPECT', 'ws_order', o.id, o.ref, null, u.state, v_result, v_at, app.j_text(p, 'note'), jsonb_build_object('unit', coalesce(u.serial, u.no::text), 'quantity', u.quantity, 'batch', b.ref)); return jsonb_build_object('order_id', o.id, 'unit_id', u.id, 'batch_id', b.id);
end $$;
-- What happens to a unit that is not accepted. The authority is technical.
create or replace function app.op_workshop_settle(p_actor uuid, p jsonb)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare u public.ws_units; o public.ws_orders; v text := p ->> 'decision'; v_new uuid; v_own uuid;
begin
  perform app.require_fields(p, 'unit_id', 'decision', 'note'); select * into u from public.ws_units where id = app.j_uuid(p, 'unit_id') for update; o := app.ws_order(u.order_id);
  if app.unit_authority('TEC', o.workshop_id) is distinct from p_actor then perform app.fail('forbidden', 'The technical authority of this workshop decides.'); end if; if u.state not in ('held', 'rejected') or o.state <> 'released' then perform app.fail('invalid_transition', 'This unit is not waiting for a decision.'); end if;
  if v not in ('rework', 'scrap', 'replace') then perform app.fail('invalid_input', 'Choose rework, scrap or replace.'); end if;
  if v = 'rework' then update public.ws_units set state = 'held', settle_note = btrim(p ->> 'note') where id = u.id; select owner_id into v_own from public.ws_steps where part_id = u.part_id order by seq limit 1; if v_own is not null then perform app.notify(v_own, 'action', 'Rework is approved', p ->> 'note', 'ws_order', o.id, o.ref, 'work', 'ws-rework:' || u.id::text || ':' || extract(epoch from now())::text); end if;
  else update public.ws_units set state = 'scrapped', settle_note = btrim(p ->> 'note') where id = u.id;
    if v = 'replace' then insert into public.ws_units (order_id, part_id, no, quantity, state, replaces_id) values (o.id, u.part_id, (select max(no) + 1 from public.ws_units where order_id = o.id), u.quantity, 'planned', u.id) returning id into v_new; update public.ws_parts set quantity = quantity + u.quantity where id = u.part_id; end if;
    perform app.close_inbox('ws_order', o.id, 'held:' || u.id::text); end if;
  perform app.log_event(p_actor, 'WS.SETTLE', 'ws_order', o.id, o.ref, null, u.state, v, null, p ->> 'note', jsonb_build_object('unit', coalesce(u.serial, u.no::text))); return jsonb_build_object('order_id', o.id, 'unit_id', coalesce(v_new, u.id));
end $$;
create or replace function app.op_workshop_hold(p_actor uuid, p jsonb)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare o public.ws_orders := app.ws_order(app.j_uuid(p, 'order_id')); v_ids uuid[] := app.ex_uuids(p, 'unit_ids'); n int; v_off boolean := app.j_bool(p, 'release');
begin
  perform app.require_fields(p, 'reason'); if not (app.ws_lead(p_actor, o.workshop_id) or app.stock_role(p_actor, 'REV') or p_actor = o.engineer_id) then perform app.fail('forbidden', 'The workshop lead, the engineer or a reviewer holds units.'); end if;
  if v_off then
    if exists (select 1 from public.ws_units where id = any (v_ids) and hold_owner_id = p_actor and hold_reason is not null) and not app.stock_role(p_actor, 'REV') then perform app.fail('forbidden', 'A reviewer lifts the hold.'); end if;
    if exists (select 1 from public.ws_changes where order_id = o.id and state <> 'done') or exists (select 1 from public.ws_impacts m join public.ws_questions q on q.id = m.question_id where m.order_id = o.id and q.closed_at is null and m.unit_ids && v_ids) then perform app.fail('policy_hold', 'A change or a questioned lot still holds these units.'); end if;
    update public.ws_units set hold_reason = null, hold_review_on = null where id = any (v_ids) and order_id = o.id and hold_reason is not null;
  else perform app.require_fields(p, 'review_on'); update public.ws_units set hold_reason = btrim(p ->> 'reason'), hold_owner_id = coalesce(app.j_uuid(p, 'owner_id'), p_actor), hold_review_on = app.j_date(p, 'review_on') where id = any (v_ids) and order_id = o.id and state in ('planned', 'making', 'ready', 'held'); end if;
  get diagnostics n = row_count; if n = 0 then perform app.fail('invalid_input', 'Choose units that are still in the workshop. Accepted units are held in stock.'); end if;
  perform app.log_event(p_actor, 'WS.HOLD', 'ws_order', o.id, o.ref, null, null, case when v_off then 'free' else 'held' end, null, p ->> 'reason', jsonb_build_object('units', n)); return jsonb_build_object('order_id', o.id);
end $$;

-- ---------------------------------------------------------------------------------------------
-- Material
-- ---------------------------------------------------------------------------------------------
create or replace function app.ws_issues(p_order uuid)
returns setof public.stock_issues language sql stable security definer set search_path = '' as $$ select k.* from public.stock_issues k join public.stock_reservations r on r.id = k.reservation_id join public.ws_needs n on n.demand_id = r.demand_id where n.order_id = p_order $$;
-- Two demands of one item belong to two needs, so every issue counts for one order only.
create or replace function app.ws_balance(p_order uuid)
returns jsonb language sql stable security definer set search_path = '' as $$
  with k as (select k.id, k.batch_id, b.item_id, coalesce(k.received_quantity, 0) q, app.issue_out(k.id) held, app.issue_out(k.id, 'transit') way from app.ws_issues(p_order) k join public.stock_batches b on b.id = k.batch_id),
  u as (select k.item_id, x.kind, sum(x.quantity) filter (where c.state = 'accepted') ok, sum(x.quantity) filter (where c.state = 'reported') wait from public.ws_uses x join public.stock_closings c on c.id = x.closing_id join k on k.id = x.issue_id where x.order_id = p_order group by 1, 2),
  s as (select k.item_id, sum(k.q) issued, sum(k.way) way, sum(k.held) held from k group by 1)
  select coalesce(jsonb_agg(jsonb_build_object('item_id', i.id, 'item', i.name, 'unit', i.unit, 'issued', s.issued, 'on_the_way', s.way, 'output', coalesce((select ok from u where u.item_id = i.id and kind = 'output'), 0), 'offcut', coalesce((select ok from u where u.item_id = i.id and kind = 'offcut'), 0), 'uncut', coalesce((select ok from u where u.item_id = i.id and kind = 'uncut'), 0), 'loss', coalesce((select ok from u where u.item_id = i.id and kind = 'loss'), 0),
      'waiting', coalesce((select sum(wait) from u where u.item_id = i.id), 0), 'unexplained', s.issued - coalesce((select sum(coalesce(ok, 0) + coalesce(wait, 0)) from u where u.item_id = i.id), 0)) order by i.name), '[]'::jsonb) from s join public.stock_items i on i.id = s.item_id
$$;
-- What went into production is confirmed in the workshop: by a reviewer or the lead, besides the custodian.
create or replace function app.can_confirm_use(p_person uuid, k public.stock_issues)
returns boolean language sql stable security definer set search_path = '' as $$
  select case when k.project_id is not null then app.person_manages_project(p_person, k.project_id) or app.stock_role(p_person, 'REV', k.project_id)
    else app.stock_keeps(p_person, k.location_id) or exists (select 1 from public.stock_reservations r join public.ws_needs n on n.demand_id = r.demand_id join public.ws_orders o on o.id = n.order_id where r.id = k.reservation_id and (app.stock_role(p_person, 'REV') or app.ws_lead(p_person, o.workshop_id))) end
$$;
create or replace function app.op_workshop_use(p_actor uuid, p jsonb)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare k public.stock_issues; o public.ws_orders; v_order uuid; v_ids uuid[] := app.ex_uuids(p, 'unit_ids'); v_used numeric := coalesce(app.j_num(p, 'used'), 0); v_uncut numeric := coalesce(app.j_num(p, 'uncut'), 0); v_loss numeric := coalesce(app.j_num(p, 'loss'), 0); v_off numeric; r jsonb; n int; v_each numeric; v_left numeric; x uuid; v_cut numeric[]; v_sum numeric;
begin
  perform app.require_fields(p, 'issue_id'); select * into k from public.stock_issues where id = app.j_uuid(p, 'issue_id'); select n2.order_id into v_order from public.ws_needs n2 join public.stock_reservations q on q.demand_id = n2.demand_id where q.id = k.reservation_id; if v_order is null then perform app.fail('invalid_input', 'Choose material issued for a production order.'); end if; o := app.ws_order(v_order);
  select coalesce(array_agg(y::numeric), '{}') into v_cut from jsonb_array_elements_text(case when jsonb_typeof(p -> 'offcuts') = 'array' then p -> 'offcuts' else '[]'::jsonb end) y where btrim(y) <> ''; select coalesce(sum(y), 0) into v_off from unnest(v_cut) y;
  if least(v_used, v_uncut, v_loss) < 0 or exists (select 1 from unnest(v_cut) y where y <= 0) or v_used + v_uncut + v_loss + v_off <= 0 then perform app.fail('missing_fields', 'State what was used, returned or lost.'); end if; v_sum := v_used + v_uncut + v_loss + v_off;
  if v_sum > app.issue_left(k.id) then perform app.fail('invalid_input', app.num_text(v_sum) || ' is more than the ' || app.num_text(app.issue_left(k.id)) || ' left from this issue.'); end if;
  if v_used > 0 then
    n := cardinality(v_ids); if n = 0 or exists (select 1 from unnest(v_ids) y where not exists (select 1 from public.ws_units where id = y and order_id = o.id and state not in ('cancelled', 'lost'))) then perform app.fail('missing_fields', 'Choose the units that contain it.'); end if;
    r := app.op_issue_use(p_actor, jsonb_build_object('issue_id', k.id, 'quantity', v_used, 'activity', 'Production order ' || o.ref, 'document_id', p ->> 'document_id', 'note', p ->> 'note')); v_left := v_used; v_each := round(v_used / n, 4);
    foreach x in array v_ids loop n := n - 1; insert into public.ws_uses (order_id, closing_id, issue_id, unit_id, kind, quantity) values (o.id, (r ->> 'closing_id')::uuid, k.id, x, 'output', case when n = 0 then v_left else v_each end); v_left := v_left - v_each; end loop;
  end if;
  foreach v_each in array v_cut loop r := app.op_issue_return(p_actor, jsonb_build_object('issue_id', k.id, 'quantity', v_each, 'note', 'Offcut from ' || o.ref)); insert into public.ws_uses (order_id, closing_id, issue_id, kind, quantity) values (o.id, (r ->> 'closing_id')::uuid, k.id, 'offcut', v_each); end loop;
  if v_uncut > 0 then r := app.op_issue_return(p_actor, jsonb_build_object('issue_id', k.id, 'quantity', v_uncut, 'note', 'Not cut, from ' || o.ref)); insert into public.ws_uses (order_id, closing_id, issue_id, kind, quantity) values (o.id, (r ->> 'closing_id')::uuid, k.id, 'uncut', v_uncut); end if;
  if v_loss > 0 then perform app.require_fields(p, 'note'); r := app.op_issue_use(p_actor, jsonb_build_object('issue_id', k.id, 'quantity', v_loss, 'activity', 'Cutting loss of ' || o.ref, 'kind', 'waste', 'note', p ->> 'note', 'document_id', p ->> 'document_id')); insert into public.ws_uses (order_id, closing_id, issue_id, kind, quantity) values (o.id, (r ->> 'closing_id')::uuid, k.id, 'loss', v_loss); end if;
  perform app.log_event(p_actor, 'WS.USE', 'ws_order', o.id, o.ref, null, null, null, null, app.j_text(p, 'note'), jsonb_build_object('issue', k.ref, 'used', v_used, 'offcuts', to_jsonb(v_cut), 'uncut', v_uncut, 'loss', v_loss)); return jsonb_build_object('order_id', o.id);
end $$;
-- A difference nobody can explain stops the trial until it is settled.
create or replace function app.op_workshop_difference(p_actor uuid, p jsonb)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare k public.stock_issues; o public.ws_orders; v_order uuid; r jsonb;
begin
  perform app.require_fields(p, 'issue_id', 'quantity', 'note'); select * into k from public.stock_issues where id = app.j_uuid(p, 'issue_id'); select n.order_id into v_order from public.ws_needs n join public.stock_reservations q on q.demand_id = n.demand_id where q.id = k.reservation_id; if v_order is null then perform app.fail('invalid_input', 'Choose material issued for a production order.'); end if; o := app.ws_order(v_order);
  r := app.op_issue_loss(p_actor, jsonb_build_object('issue_id', k.id, 'quantity', p -> 'quantity', 'note', p ->> 'note'));
  perform app.log_event(p_actor, 'WS.DIFFERENCE', 'ws_order', o.id, o.ref, null, null, 'unexplained', null, p ->> 'note', jsonb_build_object('issue', k.ref, 'quantity', p -> 'quantity')); perform app.ex_halt('EX03', p_actor, 'Material of ' || o.ref || ' cannot be explained.', 'ws_order', o.id, o.ref); perform app.ex_halt('EX02', p_actor, 'Material of ' || o.ref || ' cannot be explained.', 'ws_order', o.id, o.ref);
  return jsonb_build_object('order_id', o.id, 'case_id', r -> 'case_id');
end $$;
create or replace function app.op_workshop_sign(p_actor uuid, p jsonb)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare o public.ws_orders := app.ws_order(app.j_uuid(p, 'order_id')); b jsonb := app.ws_balance(o.id); x jsonb;
begin
  if not (app.stock_role(p_actor, 'REV') or app.ws_lead(p_actor, o.workshop_id)) or exists (select 1 from app.ws_issues(o.id) where holder_id = p_actor) then perform app.fail('forbidden', 'A reviewer signs the material, not the person who held it.'); end if;
  if o.state <> 'released' or jsonb_array_length(b) = 0 then perform app.fail('invalid_transition', 'No material was issued for this order.'); end if;
  for x in select value from jsonb_array_elements(b) loop if (x ->> 'unexplained')::numeric <> 0 or (x ->> 'waiting')::numeric <> 0 or (x ->> 'on_the_way')::numeric <> 0 then perform app.fail('policy_hold', x ->> 'item' || ': ' || app.qty_text((x ->> 'unexplained')::numeric, x ->> 'unit') || ' not explained and ' || app.qty_text((x ->> 'waiting')::numeric + (x ->> 'on_the_way')::numeric, x ->> 'unit') || ' waiting for confirmation.'); end if; end loop;
  insert into public.ws_signs (order_id, position, note, signed_by) values (o.id, b, app.j_text(p, 'note'), p_actor); perform app.log_event(p_actor, 'WS.SIGN', 'ws_order', o.id, o.ref, null, null, 'reconciled', null, app.j_text(p, 'note'), jsonb_build_object('position', b)); return jsonb_build_object('order_id', o.id);
end $$;
create or replace function app.ws_signed(p_order uuid)
returns boolean language sql stable security definer set search_path = '' as $$ select coalesce((select position = app.ws_balance(p_order) from public.ws_signs where order_id = p_order order by signed_at desc limit 1), app.ws_balance(p_order) = '[]'::jsonb) $$;

-- Outside processing. A unit that does not come back keeps the job open.
create or replace function app.op_workshop_outside(p_actor uuid, p jsonb)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare s public.ws_outside; o public.ws_orders; v_ids uuid[] := app.ex_uuids(p, 'unit_ids'); v_left uuid[];
begin
  if app.j_uuid(p, 'outside_id') is null then
    o := app.ws_order(app.j_uuid(p, 'order_id')); perform app.require_fields(p, 'vendor', 'custodian', 'work', 'reference', 'sent_on', 'due_on', 'condition'); if not app.ws_lead(p_actor, o.workshop_id) then perform app.fail('forbidden', 'The workshop lead sends units out.'); end if; if o.state <> 'released' then perform app.fail('invalid_transition', 'This order is not open.'); end if;
    if cardinality(v_ids) = 0 or exists (select 1 from unnest(v_ids) y where not exists (select 1 from public.ws_units where id = y and order_id = o.id and state in ('making', 'ready', 'held') and hold_reason is null)) then perform app.fail('invalid_input', 'Choose units that are in the workshop and free to move.'); end if; if app.j_date(p, 'due_on') < app.j_date(p, 'sent_on') then perform app.fail('invalid_input', 'The return date is before the dispatch.'); end if;
    if exists (select 1 from public.ws_outside where order_id = o.id and state = 'out' and exists (select 1 from unnest(unit_ids) y where y = any (v_ids) and not y = any (back_ids))) then perform app.fail('duplicate', 'One of these units is already outside.'); end if; perform app.stock_evidence(p_actor, app.j_uuid(p, 'document_id'), 'Attach the dispatch record.');
    insert into public.ws_outside (ref, order_id, vendor, custodian, work, reference, sent_on, due_on, condition, document_id, unit_ids, sent_by) values (app.next_ref('ws_outside', 'LC-OUT', 4), o.id, btrim(p ->> 'vendor'), btrim(p ->> 'custodian'), btrim(p ->> 'work'), btrim(p ->> 'reference'), app.j_date(p, 'sent_on'), app.j_date(p, 'due_on'), btrim(p ->> 'condition'), app.j_uuid(p, 'document_id'), v_ids, p_actor) returning * into s;
    perform app.stock_link(p_actor, s.document_id, 'ws_order', o.id); perform app.log_event(p_actor, 'WS.OUT', 'ws_order', o.id, o.ref, null, 'workshop', 'outside', null, s.work, jsonb_build_object('units', cardinality(v_ids), 'vendor', s.vendor)); return jsonb_build_object('order_id', o.id, 'outside_id', s.id);
  end if;
  select * into s from public.ws_outside where id = app.j_uuid(p, 'outside_id') for update; o := app.ws_order(s.order_id); if s.state <> 'out' then perform app.fail('invalid_transition', 'This outside job is closed.'); end if; if not app.ws_lead(p_actor, o.workshop_id) then perform app.fail('forbidden', 'The workshop lead records the return.'); end if;
  if not v_ids <@ s.unit_ids or v_ids && s.back_ids then perform app.fail('invalid_input', 'Choose units that are still outside.'); end if; if cardinality(v_ids) > 0 then perform app.require_fields(p, 'condition'); end if;
  update public.ws_outside set back_ids = back_ids || v_ids, back_note = concat_ws(E'\n', back_note, app.j_text(p, 'condition')) where id = s.id returning * into s; select array_agg(y) into v_left from unnest(s.unit_ids) y where not y = any (s.back_ids);
  if v_left is null then update public.ws_outside set state = 'closed', closed_by = p_actor, closed_at = now() where id = s.id;
  elsif app.j_bool(p, 'close') then perform app.require_fields(p, 'missing_note'); update public.ws_units set state = 'lost', settle_note = btrim(p ->> 'missing_note') where id = any (v_left); update public.ws_outside set state = 'closed', missing_note = btrim(p ->> 'missing_note'), closed_by = p_actor, closed_at = now() where id = s.id;
    perform app.raise_exception_case('unit_missing', 'ws_order', o.id, o.ref, null, cardinality(v_left) || ' units did not come back from ' || s.vendor || '.', 'Claim them or approve the loss.', 'ws-out:' || s.id::text, (select lead_id from public.ex_units where id = o.workshop_id));
  elsif cardinality(v_ids) = 0 then perform app.fail('missing_fields', 'Choose the units that came back.'); end if;
  perform app.log_event(p_actor, 'WS.OUT', 'ws_order', o.id, o.ref, null, 'outside', 'workshop', null, coalesce(app.j_text(p, 'missing_note'), app.j_text(p, 'condition')), jsonb_build_object('back', cardinality(v_ids), 'still_out', coalesce(cardinality(v_left), 0))); return jsonb_build_object('order_id', o.id, 'outside_id', s.id);
end $$;
-- Dispatch is an ordinary stock transfer of the exact accepted units.
create or replace function app.op_workshop_dispatch(p_actor uuid, p jsonb)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare o public.ws_orders := app.ws_order(app.j_uuid(p, 'order_id')); l public.ws_lines; v_ids uuid[] := app.ex_uuids(p, 'unit_ids'); u public.ex_units; r jsonb; v_lines jsonb; v_sum numeric; v_sent numeric;
begin
  perform app.require_fields(p, 'line_id', 'expected_on'); select * into l from public.ws_lines where id = app.j_uuid(p, 'line_id') and order_id = o.id; if l.id is null then perform app.fail('invalid_input', 'Choose the destination.'); end if; select * into u from public.ex_units where id = o.workshop_id;
  if o.origin = 'prototype' then perform app.fail('policy_hold', 'Experimental outputs are not sent out by the ordinary route.'); end if; if cardinality(v_ids) = 0 or exists (select 1 from unnest(v_ids) y where not exists (select 1 from public.ws_units where id = y and order_id = o.id and state = 'accepted' and batch_id is not null)) then perform app.fail('policy_hold', 'Only accepted units can leave.'); end if;
  select sum(quantity) into v_sum from public.ws_units where id = any (v_ids); select coalesce(sum(z.quantity), 0) into v_sent from public.ws_dispatches d join public.stock_transfers t on t.id = d.transfer_id and t.state <> 'cancelled' join public.ws_units z on z.id = any (d.unit_ids) where d.line_id = l.id;
  if v_sent + v_sum > l.quantity then perform app.fail('invalid_input', 'This destination needs ' || app.num_text(l.quantity - v_sent) || ' more.'); end if;
  select jsonb_agg(jsonb_build_object('batch_id', batch_id, 'quantity', quantity::text)) into v_lines from public.ws_units where id = any (v_ids);
  r := app.op_transfer_request(p_actor, jsonb_build_object('from_location_id', u.location_id, 'to_location_id', l.destination_id, 'reason', 'Dispatch of ' || o.ref, 'expected_on', p ->> 'expected_on', 'contact', p ->> 'contact', 'lines', v_lines));
  insert into public.ws_dispatches (order_id, line_id, transfer_id, unit_ids) values (o.id, l.id, (r ->> 'transfer_id')::uuid, v_ids); perform app.log_event(p_actor, 'WS.DISPATCH', 'ws_order', o.id, o.ref, l.project_id, null, 'requested', null, null, jsonb_build_object('transfer', r ->> 'ref', 'quantity', v_sum)); return r || jsonb_build_object('order_id', o.id);
end $$;

-- ---------------------------------------------------------------------------------------------
-- A new drawing after work started
-- ---------------------------------------------------------------------------------------------
create or replace function app.op_workshop_change(p_actor uuid, p jsonb)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare o public.ws_orders := app.ws_order(app.j_uuid(p, 'order_id')); d public.ws_definitions; t public.ws_parts; c public.ws_changes; v_tec uuid; v_started int; v_out int;
begin
  perform app.require_fields(p, 'definition_id', 'reason', 'effects'); if not (app.stock_role(p_actor, 'ENG') or p_actor = o.engineer_id) then perform app.fail('forbidden', 'An engineer records the change.'); end if; if o.state <> 'released' then perform app.fail('invalid_transition', 'This order is not open.'); end if;
  if exists (select 1 from public.ws_changes where order_id = o.id and state <> 'done') then perform app.fail('duplicate', 'Another change of this order is still open.'); end if; select * into t from public.ws_parts where order_id = o.id and ended_at is null order by created_at desc limit 1; select * into d from public.ws_definitions where id = app.j_uuid(p, 'definition_id');
  if d.state is distinct from 'approved' or d.id = t.definition_id or d.item_id <> (select item_id from public.ws_definitions where id = o.definition_id) then perform app.fail('invalid_input', 'Choose another approved revision of the same item.'); end if;
  select count(*) filter (where state in ('making', 'ready', 'held')), count(*) filter (where state = 'planned') into v_started, v_out from public.ws_units where part_id = t.id;
  if (select tracking from public.stock_items where id = d.item_id) <> 'serial' then v_started := ceil(coalesce((select max(app.ws_done(id)) from public.ws_steps where part_id = t.id), 0)); v_out := greatest(t.quantity - v_started, 0); end if;
  update public.ws_units set hold_reason = 'A new revision is being assessed', hold_owner_id = o.engineer_id, hold_review_on = app.add_working_days(app.business_date(), 2) where part_id = t.id and state in ('planned', 'making', 'ready', 'held');
  update public.ws_bookings b set cancelled_at = now() from public.ws_steps s where s.id = b.step_id and s.part_id = t.id and b.cancelled_at is null and b.starts_at > now();
  insert into public.ws_changes (ref, order_id, part_id, from_id, to_id, reason, effects, started, outstanding, opened_by) values (app.next_ref('ws_change', 'LC-WCH', 4), o.id, t.id, t.definition_id, d.id, btrim(p ->> 'reason'), btrim(p ->> 'effects'), v_started, v_out, p_actor) returning * into c;
  v_tec := app.unit_authority('TEC', o.workshop_id); if v_tec is not null then perform app.notify(v_tec, 'action', 'Decide which units keep the old revision', o.ref || ': ' || v_started || ' started, ' || v_out || ' not started', 'ws_order', o.id, o.ref, 'change', 'ws-change:' || c.id::text); end if;
  perform app.log_event(p_actor, 'WS.CHANGE', 'ws_order', o.id, o.ref, null, null, 'open', null, c.reason, jsonb_build_object('change', c.ref, 'from', (select revision from public.ws_definitions where id = c.from_id), 'to', d.revision, 'started', v_started, 'outstanding', v_out)); return jsonb_build_object('order_id', o.id, 'change_id', c.id);
end $$;
create or replace function app.op_workshop_change_decide(p_actor uuid, p jsonb)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare c public.ws_changes; o public.ws_orders; v_stay uuid[] := app.ex_uuids(p, 'stay'); v_re uuid[] := app.ex_uuids(p, 'rework'); v_open uuid[]; w uuid; v_serial boolean; v_qty numeric := app.j_num(p, 'stay_quantity');
begin
  perform app.require_fields(p, 'change_id', 'decision'); select * into c from public.ws_changes where id = app.j_uuid(p, 'change_id') for update; o := app.ws_order(c.order_id);
  if app.unit_authority('TEC', o.workshop_id) is distinct from p_actor then perform app.fail('forbidden', 'The technical authority of this workshop decides.'); end if; if c.opened_by = p_actor then perform app.fail('forbidden', 'You recorded this change. An independent decision is required.'); end if; if c.state <> 'open' then perform app.fail('invalid_transition', 'This change is already decided.'); end if;
  select tracking = 'serial' into v_serial from public.stock_items where id = (select item_id from public.ws_definitions where id = c.to_id);
  if v_serial then select coalesce(array_agg(id), '{}') into v_open from public.ws_units where part_id = c.part_id and state in ('making', 'ready', 'held');
    if v_stay && v_re or not (v_open <@ (v_stay || v_re)) or not ((v_stay || v_re) <@ v_open) then perform app.fail('missing_fields', 'Decide for every started unit: it keeps the old revision or it is reworked.'); end if;
  elsif v_qty is null or v_qty < 0 or v_qty > (select quantity from public.ws_parts where id = c.part_id) then perform app.fail('missing_fields', 'State how many keep the old revision.'); end if;
  update public.ws_changes set state = 'decided', stay = v_stay, rework = v_re, stay_quantity = v_qty, decision = btrim(p ->> 'decision'), decided_by = p_actor, decided_at = now() where id = c.id; perform app.close_inbox('ws_order', o.id, 'change');
  for w in select x from public.ex_units u, unnest(array[u.lead_id, u.alternate_id]) x where u.id = o.workshop_id and x is not null loop perform app.notify(w, 'action', 'A change is decided. Restart the order', p ->> 'decision', 'ws_order', o.id, o.ref, 'restart', 'ws-restart:' || c.id::text || ':' || w::text); end loop;
  perform app.log_event(p_actor, 'WS.CHANGE', 'ws_order', o.id, o.ref, null, 'open', 'decided', null, p ->> 'decision', jsonb_build_object('change', c.ref, 'stay', cardinality(v_stay), 'rework', cardinality(v_re))); return jsonb_build_object('order_id', o.id);
end $$;
create or replace function app.op_workshop_restart(p_actor uuid, p jsonb)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare c public.ws_changes; o public.ws_orders; t public.ws_parts; v_new uuid; v_move numeric; v_keep numeric; m public.ws_materials; n public.ws_needs; i public.stock_items; q numeric; g numeric; v_dem uuid; v_serial boolean; v_done boolean;
begin
  perform app.require_fields(p, 'change_id', 'receipt'); select * into c from public.ws_changes where id = app.j_uuid(p, 'change_id') for update; o := app.ws_order(c.order_id); if not app.ws_lead(p_actor, o.workshop_id) then perform app.fail('forbidden', 'The workshop lead restarts the order.'); end if; if c.state <> 'decided' then perform app.fail('invalid_transition', 'This change is not decided yet.'); end if;
  if cardinality(app.ws_def_blocks(c.to_id)) > 0 then perform app.fail('policy_hold', array_to_string(app.ws_def_blocks(c.to_id), '. ') || '.'); end if;
  select * into t from public.ws_parts where id = c.part_id for update; select tracking = 'serial' into v_serial from public.stock_items where id = (select item_id from public.ws_definitions where id = c.to_id);
  if v_serial then select coalesce(sum(quantity), 0) into v_move from public.ws_units where part_id = t.id and (id = any (c.rework) or state = 'planned'); else v_move := t.quantity - c.stay_quantity; end if; v_keep := t.quantity - v_move;
  if v_move > 0 then
    v_new := app.ws_part(p_actor, o, c.to_id, v_move, c.id, false); update public.ws_steps set owner_id = (select owner_id from public.ws_steps where part_id = t.id order by seq limit 1) where part_id = v_new;
    update public.ws_units set part_id = v_new, state = case when id = any (c.rework) then 'making' else state end where part_id = t.id and (id = any (c.rework) or state = 'planned');
    -- the needs follow the new revision. What is already set aside or issued is never cancelled behind the store's back.
    for n in select * from public.ws_needs where order_id = o.id and part_id = t.id and ended_at is null loop
      select * into m from public.ws_materials where id = n.material_id; select * into i from public.stock_items where id = n.item_id; g := round((m.quantity * coalesce(m.conversion, 1) + m.allowance) * v_keep, 4); q := round(m.quantity * coalesce(m.conversion, 1) * v_keep, 4);
      select * into m from public.ws_materials where definition_id = c.to_id and item_id = n.item_id limit 1; v_done := m.id is not null; if v_done then g := g + round((m.quantity * coalesce(m.conversion, 1) + m.allowance) * v_move, 4); q := q + round(m.quantity * coalesce(m.conversion, 1) * v_move, 4); end if; if i.whole_units then g := ceil(g); q := ceil(q); end if;
      g := greatest(g, app.demand_covered(n.demand_id)); if q <= 0 and g <= 0 then update public.ws_needs set ended_at = now() where id = n.id; update public.stock_demands set state = 'cancelled', close_reason = 'Changed revision ' || c.ref where id = n.demand_id;
      else update public.ws_needs set net = greatest(q, 0.0001), gross = greatest(g, 0.0001), asked = greatest(g, 0.0001), asked_note = 'Changed revision ' || c.ref where id = n.id; update public.stock_demands set quantity = greatest(g, 0.0001) where id = n.demand_id; perform app.demand_refresh(n.demand_id); end if; perform app.ws_shortage(n.id);
    end loop;
    for m in select * from public.ws_materials x where x.definition_id = c.to_id and not exists (select 1 from public.ws_needs z where z.order_id = o.id and z.part_id = t.id and z.item_id = x.item_id) loop
      select * into i from public.stock_items where id = m.item_id; q := round(m.quantity * coalesce(m.conversion, 1) * v_move, 4); g := round(q + m.allowance * v_move, 4); if i.whole_units then g := ceil(g); q := ceil(q); end if;
      insert into public.ws_needs (order_id, part_id, material_id, item_id, net, gross, cut_length, asked) values (o.id, v_new, m.id, i.id, q, g, m.cut_length, g) returning * into n; insert into public.stock_demands (ref, item_id, quantity, intended_use, needed_on, destination_id, requested_by, ws_need_id) values (app.next_ref('stock_demand', 'LC-REQ', 5), i.id, g, 'Production order ' || o.ref, greatest(o.starts_on, app.business_date()), (select location_id from public.ex_units where id = o.workshop_id), p_actor, n.id) returning id into v_dem; update public.ws_needs set demand_id = v_dem where id = n.id; perform app.ws_shortage(n.id);
    end loop;
    if v_keep = 0 then update public.ws_parts set ended_at = now() where id = t.id; update public.ws_steps set ended_at = now() where part_id = t.id; else update public.ws_parts set quantity = v_keep where id = t.id; end if;
  end if;
  update public.ws_units set hold_reason = null, hold_owner_id = null, hold_review_on = null where order_id = o.id and hold_reason = 'A new revision is being assessed';
  update public.ws_changes set state = 'done', restarted_by = p_actor, restarted_at = now(), receipt = btrim(p ->> 'receipt') where id = c.id; perform app.close_inbox('ws_order', o.id, 'restart');
  perform app.log_event(p_actor, 'WS.CHANGE', 'ws_order', o.id, o.ref, null, 'decided', 'restarted', null, p ->> 'receipt', jsonb_build_object('change', c.ref, 'old_quantity', v_keep, 'new_quantity', v_move)); return jsonb_build_object('order_id', o.id);
end $$;

-- ---------------------------------------------------------------------------------------------
-- X06: from an output to its material, and from a lot to everything it reached
-- ---------------------------------------------------------------------------------------------
create or replace function app.ws_where(p_batch uuid)
returns jsonb language sql stable security definer set search_path = '' as $$
  select coalesce(jsonb_agg(jsonb_build_object('status', x.status, 'quantity', x.quantity, 'place', l.name, 'project', pr.ref, 'project_id', coalesce(l.project_id, k.project_id), 'position', case when x.status = 'installed' then (select q.code from public.installations n join public.install_points q on q.id = n.point_id where n.stock_issue_id = x.link_id and n.removed_at is null limit 1) end)), '[]'::jsonb)
    from public.stock_balances x left join public.stock_locations l on l.id = x.location_id left join public.stock_issues k on k.id = x.link_id left join public.projects pr on pr.id = coalesce(l.project_id, k.project_id) where x.batch_id = p_batch and x.quantity > 0
$$;
-- Every production unit that contains material of this lot, through its cut pieces and through subassemblies.
create or replace function app.ws_reach(p_batch uuid)
returns table (unit_id uuid, quantity numeric) language sql stable security definer set search_path = '' as $$
  with recursive lot as (select p_batch id
    union select n.id from lot cross join lateral (select b.id from public.stock_batches b where b.parent_id = lot.id
      union all select u.batch_id from public.ws_units u join public.ws_uses x on x.unit_id = u.id join public.stock_issues k on k.id = x.issue_id where k.batch_id = lot.id and u.batch_id is not null) n)
  select x.unit_id, sum(x.quantity) from public.ws_uses x join public.stock_issues k on k.id = x.issue_id join lot on lot.id = k.batch_id join public.stock_closings c on c.id = x.closing_id and c.state <> 'refused' where x.unit_id is not null group by 1
$$;
create or replace function app.op_workshop_question(p_actor uuid, p jsonb)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare b public.stock_batches; q public.ws_questions; r record; m public.ws_impacts; v_own uuid;
begin
  if app.j_uuid(p, 'question_id') is not null then
    perform app.require_fields(p, 'outcome'); select * into q from public.ws_questions where id = app.j_uuid(p, 'question_id') for update; if q.id is null or q.closed_at is not null then perform app.fail('invalid_transition', 'This question is closed.'); end if; if not app.stock_role(p_actor, 'REV') then perform app.fail('forbidden', 'A reviewer closes the question.'); end if;
    if exists (select 1 from public.ws_impacts where question_id = q.id and settled_at is null) then perform app.fail('policy_hold', 'Not every affected project has answered.'); end if;
    update public.ws_questions set closed_at = now(), closed_by = p_actor, outcome = btrim(p ->> 'outcome') where id = q.id; update public.ws_units set hold_reason = null, hold_owner_id = null, hold_review_on = null where hold_reason = 'Questioned material ' || q.ref;
    perform app.log_event(p_actor, 'WS.QUESTION', 'stock_batch', q.batch_id, q.ref, null, 'open', 'closed', null, p ->> 'outcome'); return jsonb_build_object('question_id', q.id, 'batch_id', q.batch_id);
  end if;
  perform app.require_fields(p, 'batch_id', 'reason'); perform app.ex_need(p_actor, 'EX03'); if not (app.stock_role(p_actor, 'REV') or app.stock_role(p_actor, 'ENG') or app.stock_role(p_actor, 'STORE')) then perform app.fail('forbidden', 'A custodian, an engineer or a reviewer questions a lot.'); end if;
  select * into b from public.stock_batches where id = app.j_uuid(p, 'batch_id'); if b.id is null then perform app.fail('not_found', 'This item is unavailable.'); end if; if exists (select 1 from public.ws_questions where batch_id = b.id and closed_at is null) then perform app.fail('duplicate', 'This lot is already questioned.'); end if; perform app.stock_evidence(p_actor, app.j_uuid(p, 'document_id'));
  insert into public.ws_questions (ref, batch_id, reason, document_id, opened_by) values (app.next_ref('ws_question', 'LC-QML', 4), b.id, btrim(p ->> 'reason'), app.j_uuid(p, 'document_id'), p_actor) returning * into q;
  for r in select u.order_id, z.project_id, array_agg(distinct u.id) ids from app.ws_reach(b.id) x join public.ws_units u on u.id = x.unit_id left join lateral (select l.project_id from public.ws_dispatches d join public.ws_lines l on l.id = d.line_id join public.stock_transfers t on t.id = d.transfer_id and t.state <> 'cancelled' where u.id = any (d.unit_ids) limit 1) z on true group by 1, 2 loop
    v_own := coalesce((select pm_id from public.projects where id = r.project_id), (select w.lead_id from public.ws_orders o join public.ex_units w on w.id = o.workshop_id where o.id = r.order_id));
    insert into public.ws_impacts (question_id, project_id, order_id, owner_id, unit_ids) values (q.id, r.project_id, r.order_id, v_own, r.ids) returning * into m; update public.ws_units set hold_reason = 'Questioned material ' || q.ref, hold_owner_id = v_own, hold_review_on = app.add_working_days(app.business_date(), 2) where id = any (r.ids) and state in ('planned', 'making', 'ready', 'held') and hold_reason is null;
    perform app.notify(v_own, 'alert', 'Material in your units is questioned', q.reason, 'stock_batch', b.id, q.ref, 'impact:' || m.id::text, 'ws-impact:' || m.id::text);
  end loop;
  perform app.log_event(p_actor, 'WS.QUESTION', 'stock_batch', b.id, q.ref, null, null, 'open', null, q.reason, jsonb_build_object('cases', (select count(*) from public.ws_impacts where question_id = q.id))); return jsonb_build_object('question_id', q.id, 'batch_id', b.id);
end $$;
create or replace function app.op_workshop_impact(p_actor uuid, p jsonb)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare m public.ws_impacts;
begin
  perform app.require_fields(p, 'impact_id', 'outcome'); select * into m from public.ws_impacts where id = app.j_uuid(p, 'impact_id') for update; if m.owner_id is distinct from p_actor then perform app.fail('forbidden', 'The owner of the affected project answers.'); end if; if m.settled_at is not null then perform app.fail('invalid_transition', 'This case is settled.'); end if;
  update public.ws_impacts set outcome = btrim(p ->> 'outcome'), settled_by = p_actor, settled_at = now() where id = m.id; perform app.close_inbox('stock_batch', (select batch_id from public.ws_questions where id = m.question_id), 'impact:' || m.id::text);
  perform app.log_event(p_actor, 'WS.QUESTION', 'ws_order', m.order_id, (select ref from public.ws_orders where id = m.order_id), m.project_id, 'open', 'settled', null, p ->> 'outcome'); return jsonb_build_object('impact_id', m.id);
end $$;

-- ---------------------------------------------------------------------------------------------
-- Cost (X07)
-- ---------------------------------------------------------------------------------------------
create or replace function app.op_workshop_rate(p_actor uuid, p jsonb)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare r public.ws_rates;
begin
  perform app.ex_need(p_actor, 'EX05'); if not app.stock_role(p_actor, 'ACC') then perform app.fail('forbidden', 'Accounts proposes a rate.'); end if; perform app.require_fields(p, 'kind', 'amount', 'currency', 'starts_on', 'basis'); if p ->> 'kind' not in ('labor', 'machine') or app.j_num(p, 'amount') <= 0 then perform app.fail('invalid_input', 'Choose labor or machine and an amount above zero.'); end if;
  insert into public.ws_rates (ref, kind, center_id, amount, currency, starts_on, ends_on, basis, proposed_by) values (app.next_ref('ws_rate', 'LC-RTE', 4), p ->> 'kind', app.j_uuid(p, 'center_id'), app.j_num(p, 'amount'), btrim(p ->> 'currency'), app.j_date(p, 'starts_on'), app.j_date(p, 'ends_on'), btrim(p ->> 'basis'), p_actor) returning * into r;
  perform app.ex_ask(p_actor, 'EXC', 'ws_rate', r.id, r.ref, 1, null, 'Hourly rate for ' || case r.kind when 'labor' then 'labor' else 'machines' end, jsonb_build_object('basis', r.basis, 'amount', r.amount, 'currency', r.currency), '[{"requirement":"FIN","label":"Rate"}]'::jsonb); perform app.log_event(p_actor, 'WS.RATE', 'ws_rate', r.id, r.ref, null, null, 'review'); return jsonb_build_object('rate_id', r.id);
end $$;
create or replace function app.decide_ws_rate(r public.approval_requests, p_actor uuid, p_outcome text, p_reason text)
returns jsonb language plpgsql security definer set search_path = '' as $$
begin update public.ws_rates set state = case p_outcome when 'approve' then 'approved' else 'refused' end, decided_by = p_actor, decided_at = now() where id = r.subject_id; perform app.log_event(p_actor, 'WS.RATE', 'ws_rate', r.subject_id, r.subject_ref, null, 'review', p_outcome, null, p_reason); return jsonb_build_object('rate_id', r.subject_id); end $$;
create or replace function app.ws_rate(p_kind text, p_center uuid, p_on date, p_currency text)
returns public.ws_rates language sql stable security definer set search_path = '' as $$ select * from public.ws_rates where kind = p_kind and state = 'approved' and currency = p_currency and (center_id = p_center or center_id is null) and p_on between starts_on and coalesce(ends_on, 'infinity'::date) order by center_id nulls last, starts_on desc, decided_at desc limit 1 $$;
-- p.issued and p.returned: amounts for each issue and each returned piece. p.outside: amounts for outside jobs.
create or replace function app.op_workshop_cost(p_actor uuid, p jsonb)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare o public.ws_orders := app.ws_order(app.j_uuid(p, 'order_id')); v_cur text := app.j_text(p, 'currency'); v_lines jsonb := '[]'::jsonb; v_missing text[] := '{}'; k record; a numeric; c public.ws_costs; v_mat numeric := 0; v_lab numeric := 0; v_mac numeric := 0; v_ext numeric := 0; v_tot numeric; v_acc numeric; r public.ws_rates; v_alloc jsonb := '[]'::jsonb; v_left numeric; v_last uuid; v_open numeric; v_share numeric; v_fin uuid;
begin
  if not app.stock_role(p_actor, 'ACC') then perform app.fail('forbidden', 'Accounts prepares the cost sheet.'); end if; perform app.require_fields(p, 'currency'); perform app.ex_need(p_actor, 'EX05'); if o.state not in ('released', 'closed') or o.released_at is null then perform app.fail('invalid_transition', 'This order has no cost yet.'); end if;
  if exists (select 1 from public.ws_costs where order_id = o.id and state = 'review') then perform app.fail('invalid_transition', 'A cost sheet is with Finance.'); end if;
  for k in select x.id, x.ref, x.received_quantity q, i.name, i.unit from app.ws_issues(o.id) x join public.stock_batches b on b.id = x.batch_id join public.stock_items i on i.id = b.item_id where coalesce(x.received_quantity, 0) > 0 order by x.ref loop
    select app.j_num(value, 'amount') into a from jsonb_array_elements(case when jsonb_typeof(p -> 'issued') = 'array' then p -> 'issued' else '[]'::jsonb end) where value ->> 'issue_id' = k.id::text limit 1;
    if a is null then v_missing := v_missing || ('Value of ' || k.name || ' (' || k.ref || ')'); else if a < 0 then perform app.fail('invalid_input', 'An amount cannot be negative.'); end if; v_mat := v_mat + round(a, 2); v_lines := v_lines || jsonb_build_object('kind', 'material', 'text', k.name || ', ' || app.qty_text(k.q, k.unit), 'source', k.ref, 'source_id', k.id, 'amount', round(a, 2)); end if; a := null;
  end loop;
  for k in select x.closing_id id, y.ref, x.quantity q, i.name, i.unit from public.ws_uses x join public.stock_closings z on z.id = x.closing_id and z.state = 'accepted' join public.stock_issues y on y.id = x.issue_id join public.stock_batches b on b.id = y.batch_id join public.stock_items i on i.id = b.item_id where x.order_id = o.id and x.kind in ('offcut', 'uncut') order by y.ref loop
    select app.j_num(value, 'amount') into a from jsonb_array_elements(case when jsonb_typeof(p -> 'returned') = 'array' then p -> 'returned' else '[]'::jsonb end) where value ->> 'closing_id' = k.id::text limit 1;
    if a is null then v_missing := v_missing || ('Value of returned ' || k.name || ', ' || app.qty_text(k.q, k.unit)); else if a < 0 then perform app.fail('invalid_input', 'An amount cannot be negative.'); end if; v_mat := v_mat - round(a, 2); v_lines := v_lines || jsonb_build_object('kind', 'material', 'text', 'Returned ' || k.name || ', ' || app.qty_text(k.q, k.unit), 'source', k.ref, 'source_id', k.id, 'amount', -round(a, 2)); end if; a := null;
  end loop;
  if v_mat < 0 then perform app.fail('invalid_input', 'More value came back than was issued.'); end if;
  if exists (select 1 from public.ws_runs where order_id = o.id and state = 'recorded') then v_missing := v_missing || 'Working time that the lead has not confirmed'::text; end if;
  for k in select q.center_id, u.name, (x.started_at at time zone 'Africa/Addis_Ababa')::date d, sum(extract(epoch from x.stopped_at - x.started_at) / 60)::numeric lab, sum(x.machine_minutes) mac from public.ws_runs x join public.ws_steps s on s.id = x.step_id join public.ws_operations q on q.id = s.operation_id join public.ex_units u on u.id = q.center_id where x.order_id = o.id and x.state = 'approved' group by 1, 2, 3 order by 3, 2 loop
    if k.lab > 0 then r := app.ws_rate('labor', k.center_id, k.d, v_cur); if r.id is null then v_missing := v_missing || ('Labor rate for ' || k.name || ' on ' || to_char(k.d, 'DD Mon YYYY')); else a := round(k.lab / 60 * r.amount, 2); v_lab := v_lab + a; v_lines := v_lines || jsonb_build_object('kind', 'labor', 'text', k.name || ', ' || app.num_text(round(k.lab / 60, 2)) || ' hours at ' || app.num_text(r.amount), 'source', r.ref, 'on', k.d, 'amount', a); end if; end if;
    if k.mac > 0 then r := app.ws_rate('machine', k.center_id, k.d, v_cur); if r.id is null then v_missing := v_missing || ('Machine rate for ' || k.name || ' on ' || to_char(k.d, 'DD Mon YYYY')); else a := round(k.mac / 60 * r.amount, 2); v_mac := v_mac + a; v_lines := v_lines || jsonb_build_object('kind', 'machine', 'text', k.name || ', ' || app.num_text(round(k.mac / 60, 2)) || ' hours at ' || app.num_text(r.amount), 'source', r.ref, 'on', k.d, 'amount', a); end if; end if; a := null;
  end loop;
  for k in select id, ref, vendor, work from public.ws_outside where order_id = o.id order by ref loop
    select app.j_num(value, 'amount') into a from jsonb_array_elements(case when jsonb_typeof(p -> 'outside') = 'array' then p -> 'outside' else '[]'::jsonb end) where value ->> 'outside_id' = k.id::text limit 1;
    if a is null then v_missing := v_missing || ('Verified amount of ' || k.vendor || ' (' || k.ref || ')'); else if a < 0 then perform app.fail('invalid_input', 'An amount cannot be negative.'); end if; v_ext := v_ext + round(a, 2); v_lines := v_lines || jsonb_build_object('kind', 'external', 'text', k.vendor || ', ' || k.work, 'source', k.ref, 'source_id', k.id, 'amount', round(a, 2)); end if; a := null;
  end loop;
  v_tot := v_mat + v_lab + v_mac + v_ext; select coalesce(sum(quantity) filter (where state = 'accepted'), 0), coalesce(sum(quantity) filter (where state in ('planned', 'making', 'ready', 'held', 'rejected')), 0) into v_acc, v_open from public.ws_units where order_id = o.id;
  -- unfinished units keep their share visible. Nothing is divided over the accepted units alone.
  if v_open > 0 then v_missing := v_missing || (app.num_text(v_open) || ' units are not settled yet'); elsif v_acc = 0 then v_missing := v_missing || 'No accepted units'::text; end if;
  if cardinality(v_missing) = 0 then
    if v_acc <> (select sum(quantity) from public.ws_lines where order_id = o.id) then perform app.require_fields(p, 'shares'); end if; v_left := v_tot; select id into v_last from public.ws_lines where order_id = o.id order by line_no desc limit 1; v_open := 0;
    for k in select l.id, l.project_id, l.quantity, (select ref || ' ' || name from public.projects where id = l.project_id) project, d.name place, coalesce((select app.j_num(value, 'units') from jsonb_array_elements(case when jsonb_typeof(p -> 'shares') = 'array' then p -> 'shares' else '[]'::jsonb end) where value ->> 'line_id' = l.id::text limit 1), l.quantity) q from public.ws_lines l join public.stock_locations d on d.id = l.destination_id where l.order_id = o.id order by l.line_no loop
      v_share := case when k.id = v_last then v_left else round(v_tot * k.q / v_acc, 2) end; v_left := v_left - v_share; v_open := v_open + k.q; v_alloc := v_alloc || jsonb_build_object('line_id', k.id, 'project_id', k.project_id, 'to', coalesce(k.project, k.place), 'units', k.q, 'amount', v_share);
    end loop; if v_open <> v_acc then perform app.fail('invalid_input', 'The units per destination add up to ' || app.num_text(v_open) || ', ' || app.num_text(v_acc) || ' are accepted.'); end if;
  end if;
  update public.ws_costs set state = 'replaced' where order_id = o.id and state in ('incomplete', 'returned');
  insert into public.ws_costs (ref, order_id, version, currency, lines, material, labor, machine, external, total, accepted, each, allocation, missing, state, prepared_by)
  values (app.next_ref('ws_cost', 'LC-CST', 5), o.id, coalesce((select max(version) from public.ws_costs where order_id = o.id), 0) + 1, v_cur, v_lines, v_mat, v_lab, v_mac, v_ext, v_tot, v_acc, case when cardinality(v_missing) = 0 then round(v_tot / v_acc, 4) end, v_alloc, v_missing, case when cardinality(v_missing) = 0 then 'review' else 'incomplete' end, p_actor) returning * into c;
  if cardinality(v_missing) = 0 then
    perform app.ex_ask(p_actor, 'EXC', 'ws_cost', c.id, c.ref, c.version, null, 'Production cost of ' || o.ref, jsonb_build_object('amount', v_tot, 'currency', v_cur), '[{"requirement":"FIN","label":"Cost and split"}]'::jsonb, o.workshop_id); perform app.resolve_exception_case('ws-cost:' || o.id::text, p_actor, 'The valuation is complete.');
  else v_fin := app.unit_authority('FIN', o.workshop_id); perform app.raise_exception_case('valuation', 'ws_order', o.id, o.ref, null, 'The valuation of ' || o.ref || ' is incomplete.', array_to_string(v_missing, '. '), 'ws-cost:' || o.id::text, v_fin); if v_fin is not null then perform app.notify(v_fin, 'action', 'A production cost is incomplete', array_to_string(v_missing, '. '), 'ws_order', o.id, o.ref, 'valuation', 'ws-cost:' || c.id::text); end if; end if;
  perform app.log_event(p_actor, 'WS.COST', 'ws_order', o.id, o.ref, null, null, c.state, c.version); return jsonb_build_object('order_id', o.id, 'cost_id', c.id, 'state', c.state);
end $$;
create or replace function app.decide_ws_cost(r public.approval_requests, p_actor uuid, p_outcome text, p_reason text)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare c public.ws_costs;
begin
  select * into c from public.ws_costs where id = r.subject_id for update; if p_outcome = 'approve' then update public.ws_costs set state = 'replaced' where order_id = c.order_id and state = 'approved'; end if;
  update public.ws_costs set state = case p_outcome when 'approve' then 'approved' else 'returned' end, reason = p_reason, decided_by = p_actor, decided_at = now() where id = c.id; perform app.log_event(p_actor, 'WS.COST', 'ws_order', c.order_id, (select ref from public.ws_orders where id = c.order_id), null, 'review', p_outcome, c.version, p_reason); return jsonb_build_object('cost_id', c.id);
end $$;

-- ---------------------------------------------------------------------------------------------
-- Closing and stopping
-- ---------------------------------------------------------------------------------------------
create or replace function app.ws_close_blocks(p_order uuid, p_cancel boolean default false)
returns text[] language sql stable security definer set search_path = '' as $$
  select coalesce(array_agg(t order by k), '{}') from (
    select 1 k, count(*) || case when count(*) = 1 then ' unit is' else ' units are' end || ' still in work, waiting or held' t from public.ws_units where order_id = p_order and state in ('making', 'ready', 'held', 'rejected') having count(*) > 0
    union all select 1, app.num_text(sum(quantity)) || case when sum(quantity) = 1 then ' unit is' else ' units are' end || ' not started' from public.ws_units where order_id = p_order and state = 'planned' and not p_cancel having count(*) > 0
    union all select 2, 'Stock is still set aside' where exists (select 1 from public.ws_needs n join public.stock_reservations r on r.demand_id = n.demand_id and r.open_quantity > 0 where n.order_id = p_order)
    union all select 3, 'The material is not reconciled and signed' where not app.ws_signed(p_order)
    union all select 4, 'Units are still at an outside company' where exists (select 1 from public.ws_outside where order_id = p_order and state = 'out')
    union all select 5, 'Working time is not confirmed' where exists (select 1 from public.ws_runs where order_id = p_order and state = 'recorded')
    union all select 6, 'A change is still open' where exists (select 1 from public.ws_changes where order_id = p_order and state <> 'done')
    union all select 7, 'A smaller order still feeds this one' where exists (select 1 from public.ws_orders where parent_id = p_order and state not in ('closed', 'cancelled'))
    union all select 8, 'Accepted units have not left for ' || d.name from public.ws_lines l join public.stock_locations d on d.id = l.destination_id where not p_cancel and l.order_id = p_order and d.id <> (select u.location_id from public.ws_orders o join public.ex_units u on u.id = o.workshop_id where o.id = p_order) and (select origin from public.ws_orders where id = p_order) <> 'prototype'
      and exists (select 1 from public.ws_units u where u.order_id = p_order and u.state = 'accepted' and not exists (select 1 from public.ws_dispatches x join public.stock_transfers t on t.id = x.transfer_id and t.state <> 'cancelled' where u.id = any (x.unit_ids))) and coalesce((select sum(z.quantity) from public.ws_dispatches x join public.stock_transfers t on t.id = x.transfer_id and t.state <> 'cancelled' join public.ws_units z on z.id = any (x.unit_ids) where x.line_id = l.id), 0) < l.quantity) z
$$;
create or replace function app.op_workshop_close(p_actor uuid, p jsonb)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare o public.ws_orders := app.ws_order(app.j_uuid(p, 'order_id')); b text[]; v_stop boolean := app.j_bool(p, 'cancel'); v_acc numeric; v_short numeric;
begin
  if o.state in ('closed', 'cancelled') then perform app.fail('invalid_transition', 'This order is already closed.'); end if;
  if v_stop then
    perform app.require_fields(p, 'note'); if not (p_actor = o.planner_id or app.ws_lead(p_actor, o.workshop_id) or app.person_has_role(p_actor, 'MGT')) then perform app.fail('forbidden', 'The planner, the workshop lead or management cancels an order.'); end if;
  elsif not app.ws_lead(p_actor, o.workshop_id) then perform app.fail('forbidden', 'The workshop lead closes the order.'); elsif o.state <> 'released' then perform app.fail('invalid_transition', 'This order was not released.'); end if;
  if o.state = 'released' then b := app.ws_close_blocks(o.id, v_stop); if cardinality(b) > 0 then perform app.fail('policy_hold', array_to_string(b, '. ') || '.'); end if; end if;
  select coalesce(sum(quantity), 0) into v_acc from public.ws_units where order_id = o.id and state = 'accepted'; v_short := o.quantity - v_acc; if o.state = 'released' and v_short > 0 then perform app.require_fields(p, 'note'); end if;
  perform app.close_approvals('ws_order', o.id, null, 'cancelled', coalesce(app.j_text(p, 'note'), 'Closed')); update public.ws_units set state = 'cancelled' where order_id = o.id and state = 'planned';
  update public.stock_demands d set state = 'closed', close_reason = o.ref || ' closed' from public.ws_needs n where n.order_id = o.id and d.id = n.demand_id and d.state in ('open', 'covered'); update public.ws_needs set ended_at = coalesce(ended_at, now()) where order_id = o.id; update public.ws_bookings b2 set cancelled_at = now() from public.ws_steps s where s.id = b2.step_id and s.order_id = o.id and b2.cancelled_at is null and b2.starts_at > now();
  update public.ws_orders set state = case when v_stop then 'cancelled' else 'closed' end, closed_by = p_actor, closed_at = now(), close_note = app.j_text(p, 'note') where id = o.id;
  perform app.ws_shortage(id) from public.ws_needs where order_id = o.id; perform app.close_inbox('ws_order', o.id); perform app.log_event(p_actor, 'WS.CLOSE', 'ws_order', o.id, o.ref, null, o.state, case when v_stop then 'cancelled' else 'closed' end, null, app.j_text(p, 'note'), jsonb_build_object('accepted', v_acc, 'unfulfilled', v_short)); return jsonb_build_object('order_id', o.id, 'unfulfilled', v_short);
end $$;
