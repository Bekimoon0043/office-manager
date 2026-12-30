-- Volume 17 EX10 and EX11: units of a development with two separate histories, and what is installed where.

create table public.es_units (
  id           uuid primary key default gen_random_uuid(),
  ref          text not null unique,                                   -- permanent, whatever the door says
  project_id   uuid not null references public.projects(id),
  building     text not null,
  floor        text not null,
  code         text not null,
  label        text,                                                   -- marketing name, may change
  kind         text not null default 'unit' check (kind in ('unit', 'shared')),
  area         numeric(12, 2) check (area > 0),
  area_basis   text not null,
  shared_with  text,
  drawing_id   uuid not null references public.documents(id),
  drawing_revision_id uuid not null references public.document_revisions(id),
  build_state  text not null default 'proposed' check (build_state in ('proposed', 'designed', 'building', 'inspected', 'correcting', 'accepted', 'handed_over')),
  sale_state   text not null default 'unavailable' check (sale_state in ('unavailable', 'available', 'held', 'allocated')),
  created_by   uuid not null references public.people(id),
  created_at   timestamptz not null default now(),
  updated_at   timestamptz not null default now(),
  unique (project_id, building, code)
);
create trigger es_units_touch before update on public.es_units for each row execute function app.touch_updated_at();
create table public.es_history (
  id         bigint generated always as identity primary key,
  unit_id    uuid not null references public.es_units(id),
  track      text not null check (track in ('construction', 'commercial', 'identity')),
  from_state text,
  to_state   text not null,
  reason     text not null,
  document_id uuid references public.documents(id),
  by_id      uuid not null references public.people(id),
  at         timestamptz not null default now()
);
create index es_history_unit_idx on public.es_history (unit_id, track);
create trigger es_history_immutable before update or delete on public.es_history for each row execute function app.block_mutation();
create table public.es_holds (                                         -- X13
  id           uuid primary key default gen_random_uuid(),
  ref          text not null unique,
  unit_id      uuid not null references public.es_units(id),
  purchaser    text not null,
  contact      text,
  terms        text not null,
  starts_at    timestamptz not null,
  ends_at      timestamptz not null check (ends_at > starts_at),
  state        text not null default 'asked' check (state in ('asked', 'refused', 'held', 'allocated', 'released', 'expired', 'cancelled')),
  agreement_ref text,
  document_id  uuid references public.documents(id),
  requested_by uuid not null references public.people(id),
  requested_at timestamptz not null default now(),
  decided_by   uuid references public.people(id),
  decided_at   timestamptz,
  end_reason   text,
  ended_at     timestamptz
);
create unique index es_holds_one_active on public.es_holds (unit_id) where state in ('held', 'allocated');
create index es_holds_unit_idx on public.es_holds (unit_id);
create table public.es_payments (
  id          uuid primary key default gen_random_uuid(),
  hold_id     uuid not null references public.es_holds(id),
  title       text not null,
  due_event   text not null,
  due_on      date not null,
  amount      numeric(18, 2) not null check (amount > 0),
  currency    text not null,
  receipt_ref text,
  received_on date,
  received    numeric(18, 2) check (received > 0),
  verified_by uuid references public.people(id),
  state       text not null default 'due' check (state in ('due', 'received', 'review', 'settled')), -- review: the hold was already over
  review_note text,
  created_by  uuid not null references public.people(id),
  created_at  timestamptz not null default now()
);
create index es_payments_hold_idx on public.es_payments (hold_id);
create table public.es_changes (
  id           uuid primary key default gen_random_uuid(),
  ref          text not null unique,
  unit_id      uuid not null references public.es_units(id),
  hold_id      uuid references public.es_holds(id),
  request      text not null,
  services     text not null,
  package_ids  uuid[] not null default '{}',
  before_id    uuid not null references public.document_revisions(id), -- the drawing as it was
  cost         numeric(18, 2),
  currency     text,
  days         int,
  review_note  text,
  state        text not null default 'asked' check (state in ('asked', 'priced', 'review', 'approved', 'refused', 'issued')),
  after_id     uuid references public.document_revisions(id),
  requested_by uuid not null references public.people(id),
  requested_at timestamptz not null default now(),
  decided_at   timestamptz,
  decision_note text
);
create index es_changes_unit_idx on public.es_changes (unit_id);
create table public.es_handovers (
  id          uuid primary key default gen_random_uuid(),
  unit_id     uuid not null unique references public.es_units(id),
  inspected_on date not null,
  defects     text not null,
  keys        text not null,
  equipment   text not null,
  manuals     text not null,
  aftercare_id uuid not null references public.people(id),
  document_id uuid not null references public.documents(id),
  received_by text not null,
  handed_on   date not null,
  recorded_by uuid not null references public.people(id),
  recorded_at timestamptz not null default now()
);

create or replace function app.es_unit(p_actor uuid, p_id uuid)
returns public.es_units language plpgsql security definer set search_path = '' as $$
declare u public.es_units; begin select * into u from public.es_units where id = p_id for update; if u.id is null or not app.es_reads(p_actor, u.project_id) then perform app.fail('not_found', 'This item is unavailable.'); end if; return u; end $$;
create or replace function app.es_reads(p_person uuid, p_project uuid)
returns boolean language sql stable security definer set search_path = '' as $$ select app.person_is_active(p_person) and app.ex_sees(p_person, 'EX10') and (app.person_can_read_project(p_person, p_project) or (app.ex_in(p_person, 'EX10') and app.stock_role(p_person, 'ACC'))) $$;
create or replace function app.es_note(p_actor uuid, p_unit uuid, p_track text, p_from text, p_to text, p_reason text, p_document uuid default null)
returns void language sql security definer set search_path = '' as $$ insert into public.es_history (unit_id, track, from_state, to_state, reason, document_id, by_id) values (p_unit, p_track, p_from, p_to, p_reason, p_document, p_actor) $$;
create or replace function app.op_estate_unit(p_actor uuid, p jsonb)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare u public.es_units; v_doc uuid := app.j_uuid(p, 'drawing_id'); v_rev uuid; pr public.projects;
begin
  if app.j_uuid(p, 'unit_id') is not null then u := app.es_unit(p_actor, app.j_uuid(p, 'unit_id')); end if; perform app.require_fields(p, 'building', 'floor', 'code', 'area_basis', 'drawing_id'); select * into pr from public.projects where id = coalesce(u.project_id, app.j_uuid(p, 'project_id')); if pr.id is null then perform app.fail('invalid_input', 'Choose the parent project.'); end if;
  perform app.ex_need(p_actor, 'EX10'); perform app.eng_project(pr.id); if not (app.person_manages_project(p_actor, pr.id) or app.person_has_role(p_actor, 'ENG', pr.id)) then perform app.fail('forbidden', 'The project owner or an engineer records units.'); end if; v_rev := app.eng_evidence(p_actor, v_doc, pr.id); if coalesce(app.j_num(p, 'area'), 1) <= 0 then perform app.fail('invalid_input', 'The area is above zero.'); end if;
  if u.id is null then
    if exists (select 1 from public.es_units where project_id = pr.id and lower(building) = lower(btrim(p ->> 'building')) and lower(code) = lower(btrim(p ->> 'code'))) then perform app.fail('duplicate', 'This unit already exists.'); end if;
    insert into public.es_units (ref, project_id, building, floor, code, label, kind, area, area_basis, shared_with, drawing_id, drawing_revision_id, created_by) values (app.next_ref('es_unit', 'LC-DU', 5), pr.id, btrim(p ->> 'building'), btrim(p ->> 'floor'), btrim(p ->> 'code'), app.j_text(p, 'label'), coalesce(app.j_text(p, 'kind'), 'unit'), app.j_num(p, 'area'), btrim(p ->> 'area_basis'), app.j_text(p, 'shared_with'), v_doc, v_rev, p_actor) returning * into u; perform app.es_note(p_actor, u.id, 'identity', null, u.building || ', ' || u.code, 'Recorded'); perform app.es_note(p_actor, u.id, 'construction', null, 'proposed', 'Recorded'); perform app.es_note(p_actor, u.id, 'commercial', null, 'unavailable', 'Recorded');
  else perform app.require_fields(p, 'reason'); if u.sale_state in ('held', 'allocated') and u.drawing_revision_id <> v_rev then perform app.fail('policy_hold', 'Somebody holds this unit. Its drawing changes through a change request only.'); end if;
    update public.es_units set building = btrim(p ->> 'building'), floor = btrim(p ->> 'floor'), code = btrim(p ->> 'code'), label = app.j_text(p, 'label'), area = app.j_num(p, 'area'), area_basis = btrim(p ->> 'area_basis'), shared_with = app.j_text(p, 'shared_with'), drawing_id = v_doc, drawing_revision_id = v_rev where id = u.id; perform app.es_note(p_actor, u.id, 'identity', concat_ws(', ', u.building, u.code, u.label), concat_ws(', ', btrim(p ->> 'building'), btrim(p ->> 'code'), app.j_text(p, 'label')), btrim(p ->> 'reason')); end if;
  perform app.log_event(p_actor, 'ES.UNIT', 'es_unit', u.id, u.ref, pr.id, null, 'saved', null, app.j_text(p, 'reason')); return jsonb_build_object('unit_id', u.id, 'ref', u.ref);
exception when unique_violation then perform app.fail('duplicate', 'This unit already exists.'); return null;
end $$;
create or replace function app.op_estate_build(p_actor uuid, p jsonb)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare u public.es_units := app.es_unit(p_actor, app.j_uuid(p, 'unit_id')); v text := p ->> 'state'; v_doc uuid := app.j_uuid(p, 'document_id');
begin
  perform app.require_fields(p, 'state', 'reason'); if not (case u.build_state when 'proposed' then v = 'designed' when 'designed' then v = 'building' when 'building' then v in ('inspected', 'correcting') when 'inspected' then v in ('accepted', 'correcting') when 'correcting' then v = 'inspected' else false end) then perform app.fail('invalid_transition', 'That is not the next step of the construction.'); end if;
  if v in ('inspected', 'accepted') then if not app.stock_role(p_actor, 'REV') then perform app.fail('forbidden', 'A reviewer records an inspection.'); end if; perform app.require_fields(p, 'document_id'); elsif not (app.person_manages_project(p_actor, u.project_id) or app.person_has_role(p_actor, 'ENG', u.project_id)) then perform app.fail('forbidden', 'The project owner or an engineer records this.'); end if; perform app.eng_evidence(p_actor, v_doc, u.project_id);
  update public.es_units set build_state = v where id = u.id; perform app.es_note(p_actor, u.id, 'construction', u.build_state, v, btrim(p ->> 'reason'), v_doc); perform app.log_event(p_actor, 'ES.BUILD', 'es_unit', u.id, u.ref, u.project_id, u.build_state, v, null, p ->> 'reason'); return jsonb_build_object('unit_id', u.id);
end $$;
create or replace function app.op_estate_offer(p_actor uuid, p jsonb)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare u public.es_units := app.es_unit(p_actor, app.j_uuid(p, 'unit_id')); v text := case when app.j_bool(p, 'available') then 'available' else 'unavailable' end;
begin
  perform app.require_fields(p, 'reason'); if not app.person_has_role(p_actor, 'MGT') then perform app.fail('forbidden', 'Management decides which units are available.'); end if; if u.kind = 'shared' then perform app.fail('policy_hold', 'A shared area is not reserved.'); end if; if u.sale_state in ('held', 'allocated') then perform app.fail('policy_hold', 'Somebody holds this unit.'); end if; if u.sale_state = v then perform app.fail('invalid_transition', 'Nothing changes.'); end if;
  update public.es_units set sale_state = v where id = u.id; perform app.es_note(p_actor, u.id, 'commercial', u.sale_state, v, btrim(p ->> 'reason')); perform app.log_event(p_actor, 'ES.OFFER', 'es_unit', u.id, u.ref, u.project_id, u.sale_state, v, null, p ->> 'reason'); return jsonb_build_object('unit_id', u.id);
end $$;
create or replace function app.es_expire(p_unit uuid)
returns void language plpgsql security definer set search_path = '' as $$
declare h public.es_holds;
begin
  update public.es_holds set state = 'expired', ended_at = now(), end_reason = 'The time ran out.' where unit_id = p_unit and state = 'held' and ends_at <= clock_timestamp() returning * into h;
  if h.id is not null then update public.es_units set sale_state = 'available' where id = p_unit; perform app.es_note(app.bot_id(), p_unit, 'commercial', 'held', 'available', 'Hold ' || h.ref || ' ran out'); perform app.log_event(app.bot_id(), 'ES.HOLD', 'es_unit', p_unit, (select ref from public.es_units where id = p_unit), (select project_id from public.es_units where id = p_unit), 'held', 'expired', null, null, jsonb_build_object('hold', h.ref)); perform app.notify(h.requested_by, 'info', 'A unit reservation ran out', h.ref, 'es_unit', p_unit, h.ref, null, 'es-expired:' || h.id::text); end if;
end $$;
create or replace function app.op_estate_hold(p_actor uuid, p jsonb)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare u public.es_units := app.es_unit(p_actor, app.j_uuid(p, 'unit_id')); h public.es_holds; v uuid;
begin
  perform app.require_fields(p, 'purchaser', 'terms', 'ends_at', 'manager_id'); perform app.ex_need(p_actor, 'EX10'); if not (app.person_manages_project(p_actor, u.project_id) or app.person_has_role(p_actor, 'LEAD', u.project_id, (select lead_division_id from public.projects where id = u.project_id))) then perform app.fail('forbidden', 'The Civil lead or the project owner asks for a reservation.'); end if; perform app.es_expire(u.id); select * into u from public.es_units where id = u.id;
  if u.sale_state <> 'available' then perform app.fail('policy_hold', case u.sale_state when 'held' then 'This unit is already held.' when 'allocated' then 'This unit is already allocated.' else 'This unit is not available.' end); end if; if app.j_ts(p, 'ends_at') <= now() then perform app.fail('invalid_input', 'The hold must end later than now.'); end if; if not app.person_has_role(app.j_uuid(p, 'manager_id'), 'MGT') or app.j_uuid(p, 'manager_id') = p_actor then perform app.fail('invalid_input', 'Choose the authorized manager.'); end if;
  insert into public.es_holds (ref, unit_id, purchaser, contact, terms, starts_at, ends_at, requested_by) values (app.next_ref('es_hold', 'LC-HLD', 5), u.id, btrim(p ->> 'purchaser'), app.j_text(p, 'contact'), btrim(p ->> 'terms'), now(), app.j_ts(p, 'ends_at'), p_actor) returning * into h;
  v := app.ex_ask(p_actor, 'EXH', 'es_hold', h.id, h.ref, 1, u.project_id, 'Reserve ' || u.building || ', ' || u.code, jsonb_build_object('basis', h.terms, 'note', 'Until ' || to_char(h.ends_at at time zone 'Africa/Addis_Ababa', 'DD Mon YYYY HH24:MI')), jsonb_build_array(jsonb_build_object('requirement', 'MGT', 'designated', app.j_uuid(p, 'manager_id'), 'label', 'Authorized manager')));
  perform app.log_event(p_actor, 'ES.HOLD', 'es_unit', u.id, u.ref, u.project_id, null, 'asked', null, null, jsonb_build_object('hold', h.ref)); return jsonb_build_object('unit_id', u.id, 'hold_id', h.id, 'request_id', v);
end $$;
-- The first confirmed reservation wins. The index refuses a second one even if two decisions meet.
create or replace function app.decide_es_hold(r public.approval_requests, p_actor uuid, p_outcome text, p_reason text)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare h public.es_holds; u public.es_units;
begin
  select unit_id into h.unit_id from public.es_holds where id = r.subject_id; select * into u from public.es_units where id = h.unit_id for update; perform app.es_expire(u.id); select * into u from public.es_units where id = u.id; select * into h from public.es_holds where id = r.subject_id for update;
  if p_outcome = 'approve' then if u.sale_state <> 'available' then perform app.fail('policy_hold', 'Another reservation of this unit was confirmed first.'); end if; if h.ends_at <= now() then perform app.fail('policy_hold', 'The time of this reservation has passed.'); end if; update public.es_holds set state = 'held', decided_by = p_actor, decided_at = now() where id = h.id; update public.es_units set sale_state = 'held' where id = u.id; perform app.es_note(p_actor, u.id, 'commercial', 'available', 'held', h.ref);
  else update public.es_holds set state = 'refused', decided_by = p_actor, decided_at = now(), end_reason = p_reason, ended_at = now() where id = h.id; end if;
  perform app.log_event(p_actor, 'ES.HOLD', 'es_unit', u.id, u.ref, u.project_id, 'asked', case p_outcome when 'approve' then 'held' else 'refused' end, null, p_reason, jsonb_build_object('hold', h.ref)); return jsonb_build_object('unit_id', u.id, 'hold_id', h.id);
end $$;
create or replace function app.op_estate_settle(p_actor uuid, p jsonb)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare h public.es_holds; u public.es_units; v text := p ->> 'outcome';
begin
  perform app.require_fields(p, 'hold_id', 'outcome', 'reason'); select unit_id into h.unit_id from public.es_holds where id = app.j_uuid(p, 'hold_id'); u := app.es_unit(p_actor, h.unit_id); perform app.es_expire(u.id); select * into h from public.es_holds where id = app.j_uuid(p, 'hold_id') for update; if not app.person_has_role(p_actor, 'MGT') then perform app.fail('forbidden', 'Management allocates or releases a unit.'); end if;
  if v = 'allocate' then if h.state <> 'held' then perform app.fail('policy_hold', case h.state when 'expired' then 'This reservation ran out. Ask for a new one.' else 'This reservation is not in force.' end); end if; perform app.require_fields(p, 'agreement_ref'); perform app.eng_evidence(p_actor, app.j_uuid(p, 'document_id'), u.project_id); if app.j_uuid(p, 'document_id') is null then perform app.fail('missing_evidence', 'Attach the signed agreement.'); end if;
    update public.es_holds set state = 'allocated', agreement_ref = btrim(p ->> 'agreement_ref'), document_id = app.j_uuid(p, 'document_id'), ends_at = 'infinity' where id = h.id; update public.es_units set sale_state = 'allocated' where id = u.id; perform app.es_note(p_actor, u.id, 'commercial', 'held', 'allocated', p ->> 'reason', app.j_uuid(p, 'document_id'));
  elsif v = 'release' then if h.state not in ('held', 'allocated') then perform app.fail('invalid_transition', 'This reservation is over.'); end if; if u.build_state = 'handed_over' then perform app.fail('policy_hold', 'This unit was handed over.'); end if; if h.state = 'allocated' then perform app.require_fields(p, 'document_id'); perform app.eng_evidence(p_actor, app.j_uuid(p, 'document_id'), u.project_id); end if;
    update public.es_holds set state = case h.state when 'held' then 'released' else 'cancelled' end, end_reason = btrim(p ->> 'reason'), ended_at = now() where id = h.id; update public.es_units set sale_state = 'available' where id = u.id; perform app.es_note(p_actor, u.id, 'commercial', u.sale_state, 'available', p ->> 'reason', app.j_uuid(p, 'document_id'));
  else perform app.fail('invalid_input', 'Choose allocate or release.'); end if; perform app.log_event(p_actor, 'ES.HOLD', 'es_unit', u.id, u.ref, u.project_id, h.state, v, null, p ->> 'reason', jsonb_build_object('hold', h.ref)); return jsonb_build_object('unit_id', u.id, 'hold_id', h.id);
end $$;
create or replace function app.op_estate_payment(p_actor uuid, p jsonb)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare y public.es_payments; h public.es_holds; u public.es_units; v_state text;
begin
  if app.j_uuid(p, 'payment_id') is not null then select * into y from public.es_payments where id = app.j_uuid(p, 'payment_id') for update; end if; select unit_id into h.unit_id from public.es_holds where id = coalesce(y.hold_id, app.j_uuid(p, 'hold_id')); u := app.es_unit(p_actor, h.unit_id); perform app.es_expire(u.id); select * into h from public.es_holds where id = coalesce(y.hold_id, app.j_uuid(p, 'hold_id')) for update;
  if not (app.stock_role(p_actor, 'ACC') or app.is_authority_holder(p_actor, 'FIN')) then perform app.fail('forbidden', 'Accounts records the payment plan and receipts.'); end if;
  if y.id is null then perform app.require_fields(p, 'title', 'due_event', 'due_on', 'amount', 'currency'); if app.j_num(p, 'amount') <= 0 then perform app.fail('invalid_input', 'The amount is above zero.'); end if; if h.state not in ('held', 'allocated') then perform app.fail('invalid_transition', 'This reservation is not in force.'); end if; insert into public.es_payments (hold_id, title, due_event, due_on, amount, currency, created_by) values (h.id, btrim(p ->> 'title'), btrim(p ->> 'due_event'), app.j_date(p, 'due_on'), app.j_num(p, 'amount'), btrim(p ->> 'currency'), p_actor) returning * into y; v_state := 'due';
  elsif y.state = 'review' then if not app.is_authority_holder(p_actor, 'FIN') then perform app.fail('forbidden', 'Finance settles a late payment.'); end if; perform app.require_fields(p, 'review_note'); update public.es_payments set state = 'settled', review_note = btrim(p ->> 'review_note') where id = y.id; v_state := 'settled'; perform app.resolve_exception_case('es-late:' || y.id::text, p_actor, p ->> 'review_note');
  else if y.state <> 'due' then perform app.fail('duplicate', 'This payment is already recorded.'); end if; perform app.require_fields(p, 'receipt_ref', 'received_on', 'received'); if app.j_date(p, 'received_on') > app.business_date() or app.j_num(p, 'received') <= 0 then perform app.fail('invalid_input', 'Check the date and the amount.'); end if;
    v_state := case when h.state in ('held', 'allocated') and app.j_num(p, 'received') = y.amount then 'received' else 'review' end; update public.es_payments set receipt_ref = btrim(p ->> 'receipt_ref'), received_on = app.j_date(p, 'received_on'), received = app.j_num(p, 'received'), verified_by = p_actor, state = v_state where id = y.id;
    if v_state = 'review' then perform app.raise_exception_case('late_payment', 'es_unit', u.id, u.ref, u.project_id, case when h.state in ('held', 'allocated') then 'A payment for ' || u.ref || ' differs from its plan.' else 'A payment for ' || u.ref || ' arrived after the reservation ended.' end, 'Finance decides what happens to the money. The unit stays with whoever holds it now.', 'es-late:' || y.id::text, app.unit_authority('FIN', null, u.project_id)); end if; end if;
  perform app.log_event(p_actor, 'ES.PAY', 'es_unit', u.id, u.ref, u.project_id, y.state, v_state, null, null, jsonb_build_object('hold', h.ref)); return jsonb_build_object('unit_id', u.id, 'payment_id', y.id, 'state', v_state);
end $$;
create or replace function app.op_estate_change(p_actor uuid, p jsonb)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare c public.es_changes; u public.es_units; v uuid; x uuid;
begin
  if app.j_uuid(p, 'change_id') is null then u := app.es_unit(p_actor, app.j_uuid(p, 'unit_id')); perform app.ex_need(p_actor, 'EX10'); perform app.require_fields(p, 'request', 'services'); foreach x in array app.ex_uuids(p, 'package_ids') loop perform app.eng_package(x, u.project_id); end loop; if u.build_state = 'handed_over' then perform app.fail('invalid_transition', 'This unit was handed over.'); end if;
    insert into public.es_changes (ref, unit_id, hold_id, request, services, package_ids, before_id, requested_by) values (app.next_ref('es_change', 'LC-UCH', 4), u.id, (select id from public.es_holds where unit_id = u.id and state in ('held', 'allocated')), btrim(p ->> 'request'), btrim(p ->> 'services'), app.ex_uuids(p, 'package_ids'), u.drawing_revision_id, p_actor) returning * into c;
  else select * into c from public.es_changes where id = app.j_uuid(p, 'change_id') for update; u := app.es_unit(p_actor, c.unit_id);
    if c.state = 'asked' then if not (app.person_has_role(p_actor, 'ENG', u.project_id) or app.person_manages_project(p_actor, u.project_id)) then perform app.fail('forbidden', 'An engineer reviews the design and the cost.'); end if; perform app.require_fields(p, 'review_note', 'cost', 'currency', 'days'); if cardinality(c.package_ids) = 0 and cardinality(app.ex_uuids(p, 'package_ids')) = 0 then perform app.fail('missing_fields', 'Name the affected work packages.'); end if; foreach x in array app.ex_uuids(p, 'package_ids') loop perform app.eng_package(x, u.project_id); end loop;
      update public.es_changes set review_note = btrim(p ->> 'review_note'), cost = app.j_num(p, 'cost'), currency = btrim(p ->> 'currency'), days = app.j_num(p, 'days')::int, package_ids = case when cardinality(app.ex_uuids(p, 'package_ids')) > 0 then app.ex_uuids(p, 'package_ids') else package_ids end, state = 'review' where id = c.id;
      v := app.ex_ask(p_actor, 'EXG', 'es_change', c.id, c.ref, 1, u.project_id, 'Change in ' || u.building || ', ' || u.code, jsonb_build_object('reason', c.request, 'basis', p ->> 'review_note', 'amount', app.j_num(p, 'cost'), 'currency', p ->> 'currency'), '[{"requirement":"TEC","label":"Design"},{"requirement":"FIN","label":"Cost"}]'::jsonb);
    elsif c.state = 'approved' then if not app.person_manages_project(p_actor, u.project_id) then perform app.fail('forbidden', 'The project owner issues the changed drawing.'); end if; perform app.require_fields(p, 'drawing_id'); x := app.eng_evidence(p_actor, app.j_uuid(p, 'drawing_id'), u.project_id); if x = c.before_id then perform app.fail('policy_hold', 'This is still the earlier drawing.'); end if; update public.es_changes set after_id = x, state = 'issued' where id = c.id; update public.es_units set drawing_id = app.j_uuid(p, 'drawing_id'), drawing_revision_id = x where id = u.id;
    else perform app.fail('invalid_transition', 'Nothing is waiting here.'); end if; end if;
  perform app.log_event(p_actor, 'ES.CHANGE', 'es_unit', u.id, u.ref, u.project_id, c.state, coalesce((select state from public.es_changes where id = c.id), c.state), null, null, jsonb_build_object('change', c.ref)); return jsonb_build_object('unit_id', u.id, 'change_id', c.id, 'request_id', v);
end $$;
create or replace function app.decide_es_change(r public.approval_requests, p_actor uuid, p_outcome text, p_reason text)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare c public.es_changes;
begin update public.es_changes set state = case p_outcome when 'approve' then 'approved' when 'return' then 'asked' else 'refused' end, decided_at = now(), decision_note = p_reason where id = r.subject_id returning * into c; perform app.log_event(p_actor, 'ES.CHANGE', 'es_unit', c.unit_id, (select ref from public.es_units where id = c.unit_id), r.project_id, 'review', p_outcome, null, p_reason, jsonb_build_object('change', c.ref)); return jsonb_build_object('unit_id', c.unit_id); end $$;
-- Physical completion and money are two statements. Handing over shows both and decides neither.
create or replace function app.op_estate_handover(p_actor uuid, p jsonb)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare u public.es_units := app.es_unit(p_actor, app.j_uuid(p, 'unit_id'));
begin
  perform app.require_fields(p, 'inspected_on', 'defects', 'keys', 'equipment', 'manuals', 'aftercare_id', 'document_id', 'received_by', 'handed_on'); if not app.person_manages_project(p_actor, u.project_id) then perform app.fail('forbidden', 'The project owner hands the unit over.'); end if; if u.build_state <> 'accepted' then perform app.fail('policy_hold', 'The unit is not accepted yet.'); end if; if u.kind = 'unit' and u.sale_state <> 'allocated' then perform app.fail('policy_hold', 'The unit is not allocated under an agreement.'); end if; if exists (select 1 from public.es_changes where unit_id = u.id and state in ('asked', 'review', 'approved')) then perform app.fail('policy_hold', 'A change is still open.'); end if;
  if app.j_date(p, 'handed_on') > app.business_date() then perform app.fail('invalid_input', 'The handover is in the future.'); end if; perform app.eng_person(app.j_uuid(p, 'aftercare_id'), 'aftercare owner'); perform app.eng_evidence(p_actor, app.j_uuid(p, 'document_id'), u.project_id);
  insert into public.es_handovers (unit_id, inspected_on, defects, keys, equipment, manuals, aftercare_id, document_id, received_by, handed_on, recorded_by) values (u.id, app.j_date(p, 'inspected_on'), btrim(p ->> 'defects'), btrim(p ->> 'keys'), btrim(p ->> 'equipment'), btrim(p ->> 'manuals'), app.j_uuid(p, 'aftercare_id'), app.j_uuid(p, 'document_id'), btrim(p ->> 'received_by'), app.j_date(p, 'handed_on'), p_actor);
  update public.es_units set build_state = 'handed_over' where id = u.id; perform app.es_note(p_actor, u.id, 'construction', 'accepted', 'handed_over', 'Received by ' || (p ->> 'received_by'), app.j_uuid(p, 'document_id')); perform app.log_event(p_actor, 'ES.HANDOVER', 'es_unit', u.id, u.ref, u.project_id, 'accepted', 'handed_over'); return jsonb_build_object('unit_id', u.id);
end $$;

-- ---------------------------------------------------------------------------------------------
-- EX11 Smart Spaces (X14)
-- ---------------------------------------------------------------------------------------------
create table public.sp_zones (
  id          uuid primary key default gen_random_uuid(),
  ref         text not null unique,
  project_id  uuid not null references public.projects(id),
  name        text not null,
  package_id  uuid not null references public.work_packages(id),       -- the shared handover milestone
  credited_at timestamptz,                                             -- its weight counts once
  credited_by uuid references public.people(id),
  credit_note text,
  credit_document_id uuid references public.documents(id),
  created_by  uuid not null references public.people(id),
  created_at  timestamptz not null default now(),
  unique (project_id, name), unique (package_id)
);
create table public.sp_interfaces (
  id           uuid primary key default gen_random_uuid(),
  ref          text not null unique,
  zone_id      uuid not null references public.sp_zones(id),
  title        text not null,
  from_package_id uuid not null references public.work_packages(id),
  to_package_id   uuid not null references public.work_packages(id),
  required     text not null,
  giver_id     uuid not null references public.people(id),
  receiver_id  uuid not null references public.people(id),
  due_on       date not null,
  state        text not null default 'open' check (state in ('open', 'submitted', 'returned', 'verified')),
  document_id  uuid references public.documents(id),
  revision_id  uuid references public.document_revisions(id),
  submitted_at timestamptz,
  answer       text,
  decided_at   timestamptz,
  created_by   uuid not null references public.people(id),
  constraint sp_interfaces_ck check (giver_id <> receiver_id and from_package_id <> to_package_id)
);
create index sp_interfaces_zone_idx on public.sp_interfaces (zone_id);
create table public.sp_configs (
  id           uuid primary key default gen_random_uuid(),
  ref          text not null unique,
  zone_id      uuid not null references public.sp_zones(id),
  place        text not null,
  equipment_ref text not null,
  batch_id     uuid references public.stock_batches(id),
  drawing_id   uuid not null references public.documents(id),
  drawing_revision_id uuid not null references public.document_revisions(id),
  software_ref text not null,
  build_id     uuid references public.sw_builds(id),
  setting_ref  text not null,
  rollback_ref text not null,
  owner_id     uuid not null references public.people(id),             -- later maintenance
  no           int not null default 1,
  changed      text[] not null default '{}',                           -- what differs from the one before
  replaces_id  uuid unique references public.sp_configs(id),
  reason       text not null,
  state        text not null default 'checking' check (state in ('checking', 'verified', 'replaced')),
  from_at      timestamptz not null default now(),
  until_at     timestamptz,
  verified_at  timestamptz,
  created_by   uuid not null references public.people(id)
);
create unique index sp_configs_one_current on public.sp_configs (zone_id, lower(place)) where state <> 'replaced';
create table public.sp_checks (
  id          uuid primary key default gen_random_uuid(),
  config_id   uuid not null references public.sp_configs(id),
  title       text not null,
  basis       text[] not null check (cardinality(basis) > 0 and basis <@ array['equipment', 'drawing', 'software', 'setting']),
  reviewer_id uuid not null references public.people(id),
  state       text not null default 'open' check (state in ('open', 'pass', 'fail', 'kept')),
  kept_from_id uuid references public.sp_checks(id),
  rationale   text,                                                    -- why earlier evidence still stands
  note        text,
  document_id uuid references public.documents(id),
  at          timestamptz
);
create index sp_checks_config_idx on public.sp_checks (config_id);

create or replace function app.sp_zone(p_actor uuid, p_id uuid)
returns public.sp_zones language plpgsql security definer set search_path = '' as $$
declare z public.sp_zones; begin select * into z from public.sp_zones where id = p_id for update; if z.id is null or not app.person_can_read_project(p_actor, z.project_id) then perform app.fail('not_found', 'This item is unavailable.'); end if; return z; end $$;
create or replace function app.op_space_zone(p_actor uuid, p jsonb)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare z public.sp_zones; w public.work_packages; v_pr uuid := app.j_uuid(p, 'project_id');
begin
  perform app.ex_need(p_actor, 'EX11'); perform app.require_fields(p, 'project_id', 'name', 'package_id'); perform app.eng_project(v_pr, true); if not app.person_manages_project(p_actor, v_pr) then perform app.fail('forbidden', 'The project owner sets up a zone.'); end if; perform app.eng_package(app.j_uuid(p, 'package_id'), v_pr); select * into w from public.work_packages where id = app.j_uuid(p, 'package_id'); if w.measurement <> 'milestone' or w.progress_source <> 'tasks' then perform app.fail('policy_hold', 'The shared handover is a milestone package.'); end if;
  if exists (select 1 from public.sp_zones where package_id = w.id or (project_id = v_pr and lower(name) = lower(btrim(p ->> 'name')))) then perform app.fail('duplicate', 'This zone or milestone is already in use.'); end if;
  insert into public.sp_zones (ref, project_id, name, package_id, created_by) values (app.next_ref('sp_zone', 'LC-ZON', 4), v_pr, btrim(p ->> 'name'), w.id, p_actor) returning * into z; perform app.log_event(p_actor, 'SP.ZONE', 'sp_zone', z.id, z.ref, v_pr, null, 'open'); return jsonb_build_object('zone_id', z.id, 'ref', z.ref);
end $$;
create or replace function app.op_space_interface(p_actor uuid, p jsonb)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare z public.sp_zones; i public.sp_interfaces; v text := p ->> 'step';
begin
  if app.j_uuid(p, 'interface_id') is null then z := app.sp_zone(p_actor, app.j_uuid(p, 'zone_id')); perform app.ex_need(p_actor, 'EX11'); if not app.person_manages_project(p_actor, z.project_id) then perform app.fail('forbidden', 'The project owner records handoffs.'); end if; if z.credited_at is not null then perform app.fail('invalid_transition', 'This zone is accepted.'); end if; perform app.require_fields(p, 'title', 'from_package_id', 'to_package_id', 'required', 'giver_id', 'receiver_id', 'due_on'); perform app.eng_package(app.j_uuid(p, 'from_package_id'), z.project_id); perform app.eng_package(app.j_uuid(p, 'to_package_id'), z.project_id); perform app.eng_person(app.j_uuid(p, 'giver_id'), 'person who gives'); perform app.eng_person(app.j_uuid(p, 'receiver_id'), 'person who receives'); if not app.person_can_read_project(app.j_uuid(p, 'giver_id'), z.project_id) or not app.person_can_read_project(app.j_uuid(p, 'receiver_id'), z.project_id) then perform app.fail('invalid_input', 'Both people must have access to this project.'); end if;
    if app.j_uuid(p, 'giver_id') = app.j_uuid(p, 'receiver_id') or app.j_uuid(p, 'from_package_id') = app.j_uuid(p, 'to_package_id') then perform app.fail('invalid_input', 'A handoff joins two packages and two people.'); end if; insert into public.sp_interfaces (ref, zone_id, title, from_package_id, to_package_id, required, giver_id, receiver_id, due_on, created_by) values (app.next_ref('sp_interface', 'LC-IFC', 5), z.id, btrim(p ->> 'title'), app.j_uuid(p, 'from_package_id'), app.j_uuid(p, 'to_package_id'), btrim(p ->> 'required'), app.j_uuid(p, 'giver_id'), app.j_uuid(p, 'receiver_id'), app.j_date(p, 'due_on'), p_actor) returning * into i;
    perform app.notify(i.giver_id, 'action', 'Another team waits for your handoff', i.title, 'sp_zone', z.id, i.ref, 'give:' || i.id::text, 'sp-give:' || i.id::text, i.due_on::timestamptz);
  else select * into i from public.sp_interfaces where id = app.j_uuid(p, 'interface_id') for update; z := app.sp_zone(p_actor, i.zone_id);
    if v = 'submit' then if i.giver_id <> p_actor then perform app.fail('forbidden', 'The person who gives submits it.'); end if; if i.state not in ('open', 'returned') then perform app.fail('invalid_transition', 'This handoff is not waiting for you.'); end if; perform app.require_fields(p, 'document_id'); update public.sp_interfaces set state = 'submitted', document_id = app.j_uuid(p, 'document_id'), revision_id = app.eng_evidence(p_actor, app.j_uuid(p, 'document_id'), z.project_id), submitted_at = now() where id = i.id; perform app.close_inbox('sp_zone', z.id, 'give:' || i.id::text); perform app.notify(i.receiver_id, 'action', 'Check a handoff from another team', i.title, 'sp_zone', z.id, i.ref, 'take:' || i.id::text, 'sp-take:' || i.id::text || ':' || extract(epoch from now())::text);
    elsif v in ('verify', 'return') then if i.receiver_id <> p_actor then perform app.fail('forbidden', 'The person who receives decides.'); end if; if i.state <> 'submitted' then perform app.fail('invalid_transition', 'This handoff is not waiting for a decision.'); end if; perform app.require_fields(p, 'answer'); if v = 'verify' and i.revision_id is distinct from (select current_revision_id from public.documents where id = i.document_id) then perform app.fail('stale_version', 'The record has a newer revision. Ask for it again.'); end if; update public.sp_interfaces set state = case v when 'verify' then 'verified' else 'returned' end, answer = btrim(p ->> 'answer'), decided_at = now() where id = i.id; perform app.close_inbox('sp_zone', z.id, 'take:' || i.id::text);
      if v = 'return' then perform app.notify(i.giver_id, 'action', 'A handoff came back', p ->> 'answer', 'sp_zone', z.id, i.ref, 'give:' || i.id::text, 'sp-back:' || i.id::text || ':' || extract(epoch from now())::text); end if;
    elsif v = 'reopen' then if not app.person_manages_project(p_actor, z.project_id) then perform app.fail('forbidden', 'The project owner opens a handoff again.'); end if; if i.state <> 'verified' then perform app.fail('invalid_transition', 'This handoff is not verified.'); end if; perform app.require_fields(p, 'answer'); update public.sp_interfaces set state = 'returned', answer = btrim(p ->> 'answer') where id = i.id; perform app.notify(i.giver_id, 'action', 'A handoff is open again', p ->> 'answer', 'sp_zone', z.id, i.ref, 'give:' || i.id::text, 'sp-again:' || i.id::text || ':' || extract(epoch from now())::text);
    else perform app.fail('invalid_input', 'Choose the next step.'); end if; end if;
  perform app.log_event(p_actor, 'SP.INTERFACE', 'sp_zone', z.id, z.ref, z.project_id, i.state, coalesce(v, 'open'), null, app.j_text(p, 'answer'), jsonb_build_object('handoff', i.ref)); return jsonb_build_object('zone_id', z.id, 'interface_id', i.id);
end $$;
-- Installing something else opens a new configuration. Only checks whose basis changed open again.
create or replace function app.op_space_config(p_actor uuid, p jsonb)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare z public.sp_zones; o public.sp_configs; c public.sp_configs; v_rev uuid; v_diff text[] := '{}'; k public.sp_checks; x jsonb; n int := 0; v_basis text[]; b public.sw_builds;
begin
  if app.j_uuid(p, 'config_id') is not null then select * into o from public.sp_configs where id = app.j_uuid(p, 'config_id') for update; z := app.sp_zone(p_actor, o.zone_id); if o.state = 'replaced' then perform app.fail('invalid_transition', 'This is an earlier configuration.'); end if; else z := app.sp_zone(p_actor, app.j_uuid(p, 'zone_id')); end if;
  perform app.ex_need(p_actor, 'EX11'); if not app.person_manages_project(p_actor, z.project_id) then perform app.fail('forbidden', 'The project owner records what is installed.'); end if; perform app.require_fields(p, 'place', 'equipment_ref', 'drawing_id', 'software_ref', 'setting_ref', 'rollback_ref', 'owner_id', 'reason'); v_rev := app.eng_evidence(p_actor, app.j_uuid(p, 'drawing_id'), z.project_id); perform app.eng_person(app.j_uuid(p, 'owner_id'), 'maintenance owner');
  if app.j_uuid(p, 'build_id') is not null then select * into b from public.sw_builds where id = app.j_uuid(p, 'build_id'); if not exists (select 1 from public.sw_releases where build_id = b.id and artifact = b.artifact and state in ('approved', 'closed') and checks is not null) then perform app.fail('policy_hold', 'This software build is not released.'); end if; end if;
  if o.id is not null then
    if o.equipment_ref <> btrim(p ->> 'equipment_ref') or o.batch_id is distinct from app.j_uuid(p, 'batch_id') then v_diff := v_diff || 'equipment'::text; end if; if o.drawing_revision_id <> v_rev then v_diff := v_diff || 'drawing'::text; end if; if o.software_ref <> btrim(p ->> 'software_ref') or o.build_id is distinct from app.j_uuid(p, 'build_id') then v_diff := v_diff || 'software'::text; end if; if o.setting_ref <> btrim(p ->> 'setting_ref') then v_diff := v_diff || 'setting'::text; end if;
    if cardinality(v_diff) = 0 then perform app.fail('invalid_input', 'Nothing changed.'); end if; perform app.require_fields(p, 'rationale'); update public.sp_configs set state = 'replaced', until_at = now() where id = o.id;
  elsif exists (select 1 from public.sp_configs where zone_id = z.id and lower(place) = lower(btrim(p ->> 'place')) and state <> 'replaced') then perform app.fail('duplicate', 'Something is already recorded for this place. Record a change instead.'); end if;
  insert into public.sp_configs (ref, zone_id, place, equipment_ref, batch_id, drawing_id, drawing_revision_id, software_ref, build_id, setting_ref, rollback_ref, owner_id, no, changed, replaces_id, reason, created_by) values (app.next_ref('sp_config', 'LC-CFG', 5), z.id, coalesce(o.place, btrim(p ->> 'place')), btrim(p ->> 'equipment_ref'), app.j_uuid(p, 'batch_id'), app.j_uuid(p, 'drawing_id'), v_rev, btrim(p ->> 'software_ref'), app.j_uuid(p, 'build_id'), btrim(p ->> 'setting_ref'), btrim(p ->> 'rollback_ref'), app.j_uuid(p, 'owner_id'), coalesce(o.no, 0) + 1, v_diff, o.id, btrim(p ->> 'reason'), p_actor) returning * into c;
  if o.id is not null then
    for k in select * from public.sp_checks where config_id = o.id loop
      if k.basis && v_diff or k.state in ('open', 'fail') then insert into public.sp_checks (config_id, title, basis, reviewer_id) values (c.id, k.title, k.basis, k.reviewer_id); perform app.notify(k.reviewer_id, 'action', 'A check is open again after a change', k.title || ', ' || c.place, 'sp_zone', z.id, c.ref, 'check', 'sp-check:' || c.id::text || ':' || k.id::text);
      else insert into public.sp_checks (config_id, title, basis, reviewer_id, state, kept_from_id, rationale, note, document_id, at) values (c.id, k.title, k.basis, k.reviewer_id, 'kept', coalesce(k.kept_from_id, k.id), btrim(p ->> 'rationale'), k.note, k.document_id, k.at); end if; end loop;
  else for x in select value from jsonb_array_elements(case when jsonb_typeof(p -> 'checks') = 'array' then p -> 'checks' else '[]'::jsonb end) loop if app.j_text(x, 'title') is null then continue; end if; n := n + 1; v_basis := case when jsonb_typeof(x -> 'basis') = 'array' then app.stock_list(x, 'basis') when app.j_text(x, 'basis') = 'all' then array['equipment', 'drawing', 'software', 'setting'] else array[app.j_text(x, 'basis')] end; if app.j_uuid(x, 'reviewer_id') = p_actor or not app.stock_role(app.j_uuid(x, 'reviewer_id'), 'REV') or not app.person_can_read_project(app.j_uuid(x, 'reviewer_id'), z.project_id) then perform app.fail('invalid_input', 'Choose an independent reviewer with access to this project for ' || (x ->> 'title') || '.'); end if; if v_basis[1] is null or not v_basis <@ array['equipment', 'drawing', 'software', 'setting'] then perform app.fail('invalid_input', 'State what ' || (x ->> 'title') || ' depends on.'); end if; insert into public.sp_checks (config_id, title, basis, reviewer_id) values (c.id, btrim(x ->> 'title'), v_basis, app.j_uuid(x, 'reviewer_id')); perform app.notify(app.j_uuid(x, 'reviewer_id'), 'action', 'Check an installed configuration', (x ->> 'title') || ', ' || c.place, 'sp_zone', z.id, c.ref, 'check', 'sp-check:' || c.id::text || ':' || n::text); end loop; if n = 0 then perform app.fail('missing_fields', 'List the checks of this configuration.'); end if; end if;
  perform app.log_event(p_actor, 'SP.CONFIG', 'sp_zone', z.id, z.ref, z.project_id, o.ref, c.ref, c.no, c.reason, jsonb_build_object('place', c.place, 'changed', to_jsonb(v_diff))); return jsonb_build_object('zone_id', z.id, 'config_id', c.id, 'changed', to_jsonb(v_diff));
end $$;
create or replace function app.op_space_check(p_actor uuid, p jsonb)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare k public.sp_checks; c public.sp_configs; z public.sp_zones; v text := p ->> 'result';
begin
  perform app.require_fields(p, 'check_id', 'result', 'note', 'document_id'); select * into k from public.sp_checks where id = app.j_uuid(p, 'check_id') for update; select * into c from public.sp_configs where id = k.config_id for update; z := app.sp_zone(p_actor, c.zone_id); if k.reviewer_id <> p_actor then perform app.fail('forbidden', 'The assigned reviewer records the check.'); end if; if c.state = 'replaced' or k.state not in ('open', 'fail') then perform app.fail('invalid_transition', 'This check is not open.'); end if; if v not in ('pass', 'fail') then perform app.fail('invalid_input', 'Choose pass or fail.'); end if; perform app.eng_evidence(p_actor, app.j_uuid(p, 'document_id'), z.project_id);
  update public.sp_checks set state = v, note = btrim(p ->> 'note'), document_id = app.j_uuid(p, 'document_id'), at = now() where id = k.id; if not exists (select 1 from public.sp_checks where config_id = c.id and state in ('open', 'fail')) then update public.sp_configs set state = 'verified', verified_at = now() where id = c.id; end if; if not exists (select 1 from public.sp_checks q join public.sp_configs y on y.id = q.config_id where y.zone_id = z.id and y.state <> 'replaced' and q.reviewer_id = p_actor and q.state = 'open') then perform app.close_inbox('sp_zone', z.id, 'check', p_actor); end if;
  perform app.log_event(p_actor, 'SP.CHECK', 'sp_zone', z.id, z.ref, z.project_id, k.state, v, c.no, p ->> 'note', jsonb_build_object('check', k.title, 'place', c.place)); return jsonb_build_object('zone_id', z.id, 'config_id', c.id);
end $$;
create or replace function app.sp_blocks(p_zone uuid)
returns text[] language sql stable security definer set search_path = '' as $$
  select coalesce(array_agg(t), '{}') from (select 'No handoff is recorded' t where not exists (select 1 from public.sp_interfaces where zone_id = p_zone) union all select 'Handoff ' || title || ' is not verified' from public.sp_interfaces where zone_id = p_zone and state <> 'verified'
    union all select 'Nothing is recorded as installed' where not exists (select 1 from public.sp_configs where zone_id = p_zone and state <> 'replaced') union all select place || ' is not verified' from public.sp_configs where zone_id = p_zone and state = 'checking') z
$$;
create or replace function app.op_space_accept(p_actor uuid, p jsonb)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare z public.sp_zones := app.sp_zone(p_actor, app.j_uuid(p, 'zone_id')); b text[]; w public.work_packages;
begin
  if not app.stock_role(p_actor, 'REV') then perform app.fail('forbidden', 'An independent reviewer records the integrated acceptance.'); end if;
  if z.credited_at is not null then return jsonb_build_object('zone_id', z.id, 'repeated', true, 'credited_at', z.credited_at); end if; if z.created_by = p_actor then perform app.fail('forbidden', 'You set up this zone. Another reviewer accepts it.'); end if;
  perform app.require_fields(p, 'note', 'document_id'); b := app.sp_blocks(z.id); if cardinality(b) > 0 then perform app.fail('policy_hold', array_to_string(b, '. ') || '.'); end if; perform app.eng_evidence(p_actor, app.j_uuid(p, 'document_id'), z.project_id); perform app.eng_project(z.project_id, true);
  update public.sp_zones set credited_at = now(), credited_by = p_actor, credit_note = btrim(p ->> 'note'), credit_document_id = app.j_uuid(p, 'document_id') where id = z.id; select * into w from public.work_packages where id = z.package_id for update; update public.work_packages set accepted_fraction = 1 where id = w.id; update public.projects set last_verified_update_at = now() where id = z.project_id;
  if coalesce(w.accepted_fraction, 0) < 1 then perform app.log_event(p_actor, 'PROGRESS.ACCEPT', 'project', z.project_id, null, z.project_id, null, null, w.baseline_revision, null, jsonb_build_object('package_id', w.id, 'package', w.code, 'zone', z.ref, 'fraction_accepted', 1)); end if; perform app.log_event(p_actor, 'SP.ACCEPT', 'sp_zone', z.id, z.ref, z.project_id, 'open', 'accepted', null, p ->> 'note'); return jsonb_build_object('zone_id', z.id, 'repeated', false);
end $$;
-- The configuration that was installed when something happened, never the newest one.
create or replace function app.sp_at(p_zone uuid, p_place text, p_at timestamptz)
returns uuid language sql stable security definer set search_path = '' as $$ select id from public.sp_configs where zone_id = p_zone and lower(place) = lower(p_place) and from_at <= p_at and (until_at is null or until_at > p_at) order by no desc limit 1 $$;
