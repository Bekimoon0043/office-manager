-- 0035 Volume 09, part 2: leave, hiring, the first months, moves, departures and the staff file
--
-- Rules carried here
--   * A new employee stays without access until management confirms the appointment and the login is prepared.
--   * No review date is guessed. A missing term is a task for management.
--   * A selection, a confirmation after probation and a departure are decisions of people. Nothing here decides them.
--   * Access ends at the confirmed moment, with or without open property and money. Clearance ends only when each
--     owner of a check has seen that nothing is left.

-- ---------------------------------------------------------------------------------------------
-- Leave types and the balance ledger (AD03)
-- ---------------------------------------------------------------------------------------------
create or replace function app.op_leave_type_save(p_actor uuid, p jsonb)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare t public.leave_types; o public.leave_types; v_code text := upper(regexp_replace(btrim(coalesce(p ->> 'code', '')), '[^A-Za-z0-9]+', '-', 'g'));
begin
  if not app.person_has_role(p_actor, 'MGT') then perform app.fail('forbidden', 'Management sets the leave rules.'); end if;
  perform app.require_fields(p, 'code', 'name', 'unit', 'count_basis', 'source');
  if p ->> 'unit' not in ('day', 'hour') or p ->> 'count_basis' not in ('working', 'calendar') then perform app.fail('invalid_input', 'Choose the unit and which days count.'); end if;
  if app.j_bool(p, 'half_days') and p ->> 'unit' <> 'day' then perform app.fail('invalid_input', 'Half days belong to leave counted in days.'); end if;
  if app.j_uuid(p, 'document_id') is not null and not app.person_can_read_document(p_actor, app.j_uuid(p, 'document_id')) then perform app.fail('not_found', 'This record is unavailable.'); end if;
  if exists (select 1 from public.leave_types where code = v_code and state = 'proposed') then perform app.fail('duplicate', 'A change of this leave type already waits for the other manager.'); end if;
  select * into o from public.leave_types where code = v_code and state = 'active';
  if o.unit is distinct from p ->> 'unit' and exists (select 1 from public.leave_moves where type_code = v_code) then perform app.fail('policy_hold', 'Balances of this type exist in another unit. Create a new leave type.'); end if;
  insert into public.leave_types (code, version, name, unit, count_basis, half_days, day_hours, needs_balance, needs_paper, source, document_id, proposed_by)
  values (v_code, (select coalesce(max(version), 0) + 1 from public.leave_types where code = v_code), btrim(p ->> 'name'), p ->> 'unit', p ->> 'count_basis', app.j_bool(p, 'half_days'), app.j_num(p, 'day_hours'), app.j_bool(p, 'needs_balance', true), app.j_bool(p, 'needs_paper'), btrim(p ->> 'source'), app.j_uuid(p, 'document_id'), p_actor) returning * into t;
  perform app.notify(x, 'decision', 'A leave rule needs your confirmation', t.name, 'leave_type', t.id, t.code, 'confirm', 'leave-type:' || t.id::text || ':' || x::text) from app.people_with_role('MGT') x where x <> p_actor;
  perform app.log_event(p_actor, 'VA06.TYPE', 'leave_type', t.id, t.code, null, null, 'proposed', t.version);
  return jsonb_build_object('type_id', t.id);
end $$;

create or replace function app.op_leave_type_decide(p_actor uuid, p jsonb)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare t public.leave_types; v_ok boolean := app.j_bool(p, 'accept');
begin
  perform app.require_fields(p, 'type_id'); select * into t from public.leave_types where id = app.j_uuid(p, 'type_id') for update;
  if not found then perform app.fail('not_found', 'This item is unavailable.'); end if;
  if not app.person_has_role(p_actor, 'MGT') then perform app.fail('forbidden', 'Management confirms the leave rules.'); end if;
  if t.proposed_by = p_actor then perform app.fail('authority_conflict', 'The other manager confirms this rule.'); end if;
  if t.state <> 'proposed' then perform app.fail('invalid_transition', 'This was already decided.'); end if;
  if v_ok then update public.leave_types set state = 'replaced' where code = t.code and state = 'active'; end if;
  update public.leave_types set state = case when v_ok then 'active' else 'refused' end, decided_by = p_actor, decided_at = now() where id = t.id;
  perform app.close_inbox('leave_type', t.id);
  perform app.log_event(p_actor, 'VA06.TYPE', 'leave_type', t.id, t.code, null, 'proposed', case when v_ok then 'active' else 'refused' end, t.version, app.j_text(p, 'reason'));
  return jsonb_build_object('type_id', t.id);
end $$;

create or replace function app.op_leave_balance(p_actor uuid, p jsonb)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare t public.leave_types; v_person uuid := app.j_uuid(p, 'person_id'); v_amount numeric := app.j_num(p, 'amount'); v numeric;
begin
  perform app.require_fields(p, 'person_id', 'type_code', 'kind', 'amount', 'basis');
  if not app.person_has_role(p_actor, 'MGT') then perform app.fail('forbidden', 'Management records leave balances.'); end if;
  if v_person = p_actor then perform app.fail('authority_conflict', 'Another manager records your balance.'); end if;
  if not exists (select 1 from public.people where id = v_person and not is_service_account) then perform app.fail('invalid_input', 'Choose an employee.'); end if;
  select * into t from public.leave_types where code = p ->> 'type_code' and state = 'active'; if not found or not t.needs_balance then perform app.fail('invalid_input', 'Choose a confirmed leave type that has a balance.'); end if;
  if p ->> 'kind' not in ('opening', 'addition', 'adjustment') then perform app.fail('invalid_input', 'Choose what this entry is.'); end if;
  if v_amount = 0 or (v_amount < 0 and p ->> 'kind' <> 'adjustment') then perform app.fail('invalid_input', 'Only a correction can lower a balance.'); end if;
  perform 1 from public.people where id = v_person for update;
  if p ->> 'kind' = 'opening' and exists (select 1 from public.leave_moves where person_id = v_person and type_code = t.code and kind = 'opening') then perform app.fail('duplicate', 'The opening balance is already recorded. Use a correction.'); end if;
  insert into public.leave_moves (person_id, type_code, unit, kind, amount, basis, effective_on, document_id, actor_id) values (v_person, t.code, t.unit, p ->> 'kind', v_amount, btrim(p ->> 'basis'), coalesce(app.j_date(p, 'effective_on'), app.business_date()), app.j_uuid(p, 'document_id'), p_actor);
  v := (app.leave_balance(v_person, t.code) ->> 'available')::numeric;
  if v < 0 then perform app.fail('policy_hold', 'The balance would fall below approved leave. Change that leave first.'); end if;
  perform app.log_event(p_actor, 'VA06.BALANCE', 'person', v_person, null, null, null, null, null, p ->> 'basis', jsonb_build_object('type', t.code, 'kind', p ->> 'kind', 'amount', v_amount));
  return jsonb_build_object('available', v);
end $$;

-- Opening + additions + corrections - used - reserved. A reservation is released when its use is posted.
create or replace function app.leave_balance(p_person uuid, p_code text)
returns jsonb language sql stable security definer set search_path = '' as $$
  select jsonb_build_object('entitled', e, 'used', u, 'reserved', r, 'available', e - u - r, 'known', known, 'asked', (select coalesce(sum(l.amount), 0) from public.leave_records l join public.office_cases c on c.id = l.case_id join public.leave_types t on t.id = l.type_id where l.person_id = p_person and t.code = p_code and l.approved_at is null and c.state = 'asked'))
    from (select coalesce(sum(amount) filter (where kind in ('opening', 'addition', 'adjustment')), 0) e, coalesce(sum(amount) filter (where kind = 'use'), 0) u, coalesce(sum(amount) filter (where kind = 'reserve'), 0) - coalesce(sum(amount) filter (where kind = 'release'), 0) r, coalesce(bool_or(kind = 'opening'), false) known from public.leave_moves where person_id = p_person and type_code = p_code) x
$$;

create or replace function app.leave_amount(t public.leave_types, a date, b date, p_part text, t1 time, t2 time)
returns numeric language plpgsql stable security definer set search_path = '' as $$
declare v_days int;
begin
  if p_part = 'hours' then
    if t.unit <> 'hour' then perform app.fail('invalid_input', t.name || ' is counted in days. Management has approved no conversion from hours.'); end if;
    if a <> b or t1 is null or t2 is null or t2 <= t1 then perform app.fail('invalid_input', 'For some hours, enter one day with a start and an end time.'); end if;
    return round(extract(epoch from t2 - t1) / 3600, 2);
  elsif p_part in ('morning', 'afternoon') then
    if not t.half_days then perform app.fail('invalid_input', t.name || ' has no half days.'); end if;
    if a <> b then perform app.fail('invalid_input', 'A half day is one day.'); end if;
    if t.count_basis = 'working' and not app.is_working_day(a) then perform app.fail('invalid_input', 'This is not a working day.'); end if;
    return 0.5;
  end if;
  select count(*) into v_days from generate_series(a, b, interval '1 day') d where t.count_basis = 'calendar' or app.is_working_day(d::date);
  if v_days = 0 then perform app.fail('invalid_input', 'There is no working day in these dates.'); end if;
  if t.unit = 'hour' then if t.day_hours is null then perform app.fail('policy_hold', t.name || ' is counted in hours. Management has set no hours for a full day.'); end if; return v_days * t.day_hours; end if;
  return v_days;
end $$;

create or replace function app.leave_overlap(p_person uuid, p_case uuid, a date, b date, p_part text, t1 time, t2 time, p_decided boolean)
returns text language sql stable security definer set search_path = '' as $$
  select c.ref from public.leave_records l join public.office_cases c on c.id = l.case_id
   where l.person_id = p_person and l.case_id is distinct from p_case and c.state not in ('refused', 'cancelled', 'draft') and (not p_decided or l.approved_at is not null)
     and l.starts_on <= coalesce(b, 'infinity'::date) and coalesce(l.ends_on, 'infinity'::date) >= a
     and not (l.starts_on = l.ends_on and a = b and ((l.part = 'morning' and p_part = 'afternoon') or (l.part = 'afternoon' and p_part = 'morning') or (l.part = 'hours' and p_part = 'hours' and (l.to_time <= t1 or l.from_time >= t2)))) limit 1
$$;

create or replace function app.leave_ask(p_actor uuid, p_case uuid, p_terms jsonb)
returns uuid language plpgsql security definer set search_path = '' as $$
declare c public.office_cases; t public.leave_types; v_id uuid;
begin
  select * into c from public.office_cases where id = p_case; select * into t from public.leave_types where id = (p_terms ->> 'type_id')::uuid;
  v_id := app.open_approval(p_actor, 'VA06', 'office_case', c.id, c.ref, c.version, null, app.office_public(c), p_terms, jsonb_build_array(app.supervisor_gate(p_actor, c.person_id)), null, array[c.person_id]);
  return v_id;
end $$;

-- Reads and checks the wanted dates. The same check runs again when the decision is recorded.
create or replace function app.leave_terms(p_person uuid, p_case uuid, p jsonb)
returns jsonb language plpgsql stable security definer set search_path = '' as $$
declare t public.leave_types; a date := app.j_date(p, 'starts_on'); b date := app.j_date(p, 'ends_on'); v_part text := coalesce(app.j_text(p, 'part'), 'full'); v numeric; v_ref text; t1 time := nullif(p ->> 'from_time', '')::time; t2 time := nullif(p ->> 'to_time', '')::time;
begin
  perform app.require_fields(p, 'type_id', 'starts_on'); b := coalesce(b, case when v_part <> 'full' then a end); if b is null then perform app.fail('missing_fields', 'Missing required information: last day.'); end if;
  if v_part not in ('full', 'morning', 'afternoon', 'hours') then perform app.fail('invalid_input', 'Choose the part of the day.'); end if;
  if b < a then perform app.fail('invalid_input', 'The last day is before the first day.'); end if; if b - a > 366 then perform app.fail('invalid_input', 'One request covers at most a year.'); end if;
  select * into t from public.leave_types where id = app.j_uuid(p, 'type_id'); if not found or t.state <> 'active' then perform app.fail('invalid_input', 'Choose a leave type that management has confirmed.'); end if;
  v := app.leave_amount(t, a, b, v_part, t1, t2); v_ref := app.leave_overlap(p_person, p_case, a, b, v_part, t1, t2, false);
  if v_ref is not null then perform app.fail('duplicate', 'These dates overlap with ' || v_ref || '.'); end if;
  return jsonb_strip_nulls(jsonb_build_object('type_id', t.id, 'type', t.name, 'version', t.version, 'starts_on', a, 'ends_on', b, 'part', v_part, 'from_time', t1, 'to_time', t2, 'amount', v, 'unit', t.unit));
end $$;

create or replace function app.leave_need_balance(p_person uuid, t public.leave_types, p_amount numeric, p_held numeric)
returns void language plpgsql stable security definer set search_path = '' as $$
declare b jsonb;
begin
  if not t.needs_balance then return; end if; b := app.leave_balance(p_person, t.code);
  if not (b ->> 'known')::boolean then perform app.fail('policy_hold', 'No opening balance is recorded for ' || t.name || '. Management records it first.'); end if;
  if p_amount > (b ->> 'available')::numeric + p_held then perform app.fail('policy_hold', 'Only ' || app.num_text((b ->> 'available')::numeric + p_held) || ' ' || t.unit || 's of ' || t.name || ' are free. This needs ' || app.num_text(p_amount) || '.'); end if;
end $$;

create or replace function app.op_leave_request(p_actor uuid, p jsonb)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare c public.office_cases; l public.leave_records; q jsonb; v_req uuid; t public.leave_types; v_id uuid := app.j_uuid(p, 'case_id');
begin
  if v_id is not null then c := app.office_get(p_actor, p, 'leave', array['returned', 'open']); select * into l from public.leave_records where case_id = c.id; if c.person_id <> p_actor or l.approved_at is not null then perform app.fail('forbidden', 'Only the employee completes their own request.'); end if; end if;
  q := app.leave_terms(p_actor, v_id, p); select * into t from public.leave_types where id = (q ->> 'type_id')::uuid; perform app.leave_need_balance(p_actor, t, (q ->> 'amount')::numeric, 0);
  if t.needs_paper and app.j_uuid(p, 'document_id') is null and not exists (select 1 from public.office_files where case_id = v_id) then perform app.fail('missing_evidence', t.name || ' needs a supporting paper.'); end if;
  if app.j_uuid(p, 'substitute_id') = p_actor then perform app.fail('invalid_input', 'Suggest a colleague, not yourself.'); end if;
  if v_id is null then
    c := app.office_new(p_actor, 'leave', 'Leave of ' || app.person_name(p_actor), coalesce(app.supervisor_of(p_actor), (select x from app.people_with_role('MGT') x where x <> p_actor order by x limit 1)), 'asked', jsonb_build_object('person_id', p_actor, 'private', jsonb_strip_nulls(jsonb_build_object('reason', app.j_text(p, 'reason')))));
    insert into public.leave_records (case_id, person_id, starts_on) values (c.id, p_actor, (q ->> 'starts_on')::date);
  else update public.office_cases set private = private || jsonb_strip_nulls(jsonb_build_object('reason', app.j_text(p, 'reason'))) where id = c.id; c := app.office_state(p_actor, c.id, 'asked', 'VA06.REQUEST'); end if;
  update public.leave_records set type_id = t.id, starts_on = (q ->> 'starts_on')::date, ends_on = (q ->> 'ends_on')::date, part = q ->> 'part', from_time = (q ->> 'from_time')::time, to_time = (q ->> 'to_time')::time, amount = (q ->> 'amount')::numeric, place = app.j_text(p, 'place'), substitute_id = app.j_uuid(p, 'substitute_id') where case_id = c.id;
  perform app.office_file(p_actor, c.id, app.j_uuid(p, 'document_id'), 'Supporting paper', true);
  v_req := app.leave_ask(p_actor, c.id, q);
  return jsonb_build_object('case_id', c.id, 'ref', c.ref, 'request_id', v_req);
end $$;

-- An urgent absence is known at once. The paperwork and the decision follow.
create or replace function app.op_leave_urgent(p_actor uuid, p jsonb)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare c public.office_cases; v_person uuid := coalesce(app.j_uuid(p, 'person_id'), p_actor); a date := coalesce(app.j_date(p, 'starts_on'), app.business_date()); b date := app.j_date(p, 'ends_on'); v_ref text; v_lead uuid := app.supervisor_of(coalesce(app.j_uuid(p, 'person_id'), p_actor));
begin
  if v_person <> p_actor and not app.supervises(p_actor, v_person) then perform app.fail('forbidden', 'The supervisor or management reports the absence of somebody else.'); end if;
  if not app.person_is_active(v_person) then perform app.fail('invalid_input', 'Choose an active employee.'); end if;
  if a > app.business_date() + 1 then perform app.fail('invalid_input', 'Use a leave request for an absence that starts later.'); end if; if b < a then perform app.fail('invalid_input', 'The last day is before the first day.'); end if;
  v_ref := app.leave_overlap(v_person, null, a, b, 'full', null, null, false); if v_ref is not null then perform app.fail('duplicate', 'This absence is already recorded as ' || v_ref || '.'); end if;
  c := app.office_new(p_actor, 'leave', 'Urgent absence of ' || app.person_name(v_person), coalesce(v_lead, (select x from app.people_with_role('MGT') x where x <> v_person order by x limit 1)), 'open', jsonb_build_object('person_id', v_person, 'private', jsonb_strip_nulls(jsonb_build_object('reason', app.j_text(p, 'reason')))));
  insert into public.leave_records (case_id, person_id, starts_on, ends_on, urgent) values (c.id, v_person, a, b, true);
  perform app.office_tell(x, c, 'alert', 'An employee is away unexpectedly. Check the open work', 'cover') from (select c.owner_id x union select y from app.people_with_role('MGT') y) z where x <> p_actor and x <> v_person;
  if v_person <> p_actor then perform app.office_tell(v_person, c, 'action', 'Your absence was reported. Complete it when you can', 'complete'); end if;
  perform app.cover_check(c.id);
  return jsonb_build_object('case_id', c.id, 'ref', c.ref);
end $$;

create or replace function app.leave_held(p_case uuid)
returns numeric language sql stable security definer set search_path = '' as $$ select coalesce(sum(amount) filter (where kind = 'reserve'), 0) - coalesce(sum(amount) filter (where kind = 'release'), 0) from public.leave_moves where case_id = p_case $$;

-- Days on which the office is closed. The working calendar gets a new version, so past work keeps its own calendar
-- (Vol 03 p.8). Approved leave that spans the day is counted again.
alter table public.calendars add column if not exists holiday_names jsonb not null default '{}'::jsonb;
create or replace function app.op_calendar_holiday(p_actor uuid, p jsonb)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare k public.calendars; v public.calendars; d date := app.j_date(p, 'day'); v_free boolean := coalesce((p ->> 'free')::boolean, true); l record; t public.leave_types; v_new numeric; v_held numeric; n int := 0;
begin
  if not app.person_has_role(p_actor, 'MGT') then perform app.fail('forbidden', 'Management decides on which days the office is closed.'); end if;
  perform app.require_fields(p, 'day', 'name'); if d <= app.business_date() then perform app.fail('invalid_input', 'Choose a day after today. Past days keep the calendar they had.'); end if;
  select * into k from public.calendars where is_default for update;
  if v_free and d = any (k.holidays) then perform app.fail('duplicate', 'This day is already on the list.'); elsif not v_free and not d = any (k.holidays) then perform app.fail('not_found', 'This day is not on the list.'); end if;
  update public.calendars set is_default = false where id = k.id;
  insert into public.calendars (code, version, name, timezone, week, holidays, holiday_names, is_default)
    values (k.code, (select max(version) + 1 from public.calendars where code = k.code), k.name, k.timezone, k.week, case when v_free then (select array_agg(x order by x) from unnest(k.holidays || d) x) else array_remove(k.holidays, d) end,
      case when v_free then k.holiday_names || jsonb_build_object(d::text, btrim(p ->> 'name')) else k.holiday_names - d::text end, true) returning * into v;
  for l in select r.*, c.ref, c.id as cid from public.leave_records r join public.office_cases c on c.id = r.case_id where r.approved_at is not null and r.posted_at is null and c.state = 'open' and r.part = 'full' and d between r.starts_on and r.ends_on order by c.id for update of r loop
    select * into t from public.leave_types where id = l.type_id; continue when t.count_basis <> 'working';
    select count(*) * case when t.unit = 'hour' then t.day_hours else 1 end into v_new from generate_series(l.starts_on, l.ends_on, interval '1 day') g where app.is_working_day(g::date);
    v_held := app.leave_held(l.cid); update public.leave_records set amount = v_new where case_id = l.cid; n := n + 1;
    if t.needs_balance then
      if v_held > 0 then insert into public.leave_moves (person_id, type_code, unit, kind, amount, case_id, basis, effective_on, actor_id) values (l.person_id, t.code, t.unit, 'release', v_held, l.cid, 'Counted again: ' || btrim(p ->> 'name'), app.business_date(), p_actor); end if;
      if v_new > 0 then insert into public.leave_moves (person_id, type_code, unit, kind, amount, case_id, basis, effective_on, actor_id) values (l.person_id, t.code, t.unit, 'reserve', v_new, l.cid, 'Counted again: ' || btrim(p ->> 'name'), l.starts_on, p_actor); end if;
    end if;
    perform app.log_event(p_actor, 'LEAVE.RECOUNT', 'office_case', l.cid, l.ref, null, null, null, null, p ->> 'name', jsonb_build_object('amount', v_new));
  end loop;
  perform app.log_event(p_actor, 'CALENDAR.HOLIDAY', 'calendar', v.id, v.code || ' v' || v.version, null, null, null, null, p ->> 'name', jsonb_build_object('day', d, 'free', v_free, 'leave_recounted', n));
  return jsonb_build_object('calendar_id', v.id, 'leave_recounted', n);
end $$;

create or replace function app.leave_apply(r public.approval_requests, p_actor uuid)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare c public.office_cases; l public.leave_records; t public.leave_types; q jsonb := r.payload; v_held numeric; v_ref text;
begin
  -- one decision about a person at a time: two requests can never use the same days
  select * into c from public.office_cases where id = r.subject_id for update; perform 1 from public.people where id = c.person_id for update; select * into l from public.leave_records where case_id = c.id;
  select * into t from public.leave_types where id = (q ->> 'type_id')::uuid;
  if t.state <> 'active' then perform app.fail('stale_version', 'The rule of this leave type changed after the request. Return it, so the employee can send it again.'); end if;
  v_ref := app.leave_overlap(c.person_id, c.id, (q ->> 'starts_on')::date, (q ->> 'ends_on')::date, q ->> 'part', (q ->> 'from_time')::time, (q ->> 'to_time')::time, true);
  if v_ref is not null then perform app.fail('duplicate', 'These dates overlap with ' || v_ref || ', which is already approved.'); end if;
  if app.leave_amount(t, (q ->> 'starts_on')::date, (q ->> 'ends_on')::date, q ->> 'part', (q ->> 'from_time')::time, (q ->> 'to_time')::time) is distinct from (q ->> 'amount')::numeric then perform app.fail('stale_version', 'The free days changed after the request. Return it, so the employee can send it again.'); end if;
  v_held := app.leave_held(c.id); perform app.leave_need_balance(c.person_id, t, (q ->> 'amount')::numeric, v_held);
  if t.needs_balance then
    if v_held > 0 then insert into public.leave_moves (person_id, type_code, unit, kind, amount, case_id, basis, effective_on, actor_id) values (c.person_id, t.code, t.unit, 'release', v_held, c.id, 'Replaced by the changed dates', app.business_date(), p_actor); end if;
    insert into public.leave_moves (person_id, type_code, unit, kind, amount, case_id, basis, effective_on, actor_id) values (c.person_id, t.code, t.unit, 'reserve', (q ->> 'amount')::numeric, c.id, 'Approved leave ' || c.ref || ', rule ' || t.code || ' v' || t.version, (q ->> 'starts_on')::date, p_actor);
  end if;
  update public.leave_records set type_id = t.id, starts_on = (q ->> 'starts_on')::date, ends_on = (q ->> 'ends_on')::date, part = q ->> 'part', from_time = (q ->> 'from_time')::time, to_time = (q ->> 'to_time')::time, amount = (q ->> 'amount')::numeric, approved_at = now() where case_id = c.id;
  c := app.office_state(p_actor, c.id, 'open', 'VA06.APPROVE', null, null, jsonb_build_object('rule', t.code, 'version', t.version, 'amount', q -> 'amount'));
  if l.substitute_id is not null and l.approved_at is null then perform app.office_tell(c.owner_id, c, 'action', 'Arrange cover for an approved absence', 'cover', ((q ->> 'starts_on')::date)::timestamptz); end if;
  perform app.cover_check(c.id);
  return jsonb_build_object('case_id', c.id);
end $$;

create or replace function app.op_leave_change(p_actor uuid, p jsonb)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare c public.office_cases := app.office_get(p_actor, p, 'leave', array['open']); l public.leave_records; q jsonb;
begin
  select * into l from public.leave_records where case_id = c.id; perform app.require_fields(p, 'reason');
  if l.approved_at is null then perform app.fail('invalid_transition', 'Complete the request first.'); end if;
  if p_actor <> c.person_id and not app.supervises(p_actor, c.person_id) then perform app.fail('forbidden', 'The employee or the supervisor changes the dates.'); end if;
  if l.starts_on <= app.business_date() and app.j_date(p, 'starts_on') is distinct from l.starts_on and app.j_text(p, 'starts_on') is not null then perform app.fail('invalid_input', 'This leave has started. Only the last day can change.'); end if;
  q := app.leave_terms(c.person_id, c.id, jsonb_build_object('type_id', l.type_id, 'part', l.part, 'from_time', l.from_time, 'to_time', l.to_time, 'starts_on', coalesce(app.j_text(p, 'starts_on'), l.starts_on::text), 'ends_on', coalesce(app.j_text(p, 'ends_on'), l.ends_on::text)));
  if (q ->> 'starts_on')::date = l.starts_on and (q ->> 'ends_on')::date = l.ends_on then perform app.fail('invalid_input', 'These are the approved dates.'); end if;
  perform app.leave_need_balance(c.person_id, (select t from public.leave_types t where t.id = l.type_id), (q ->> 'amount')::numeric, app.leave_held(c.id));
  -- the approved dates stay in force until the change is decided
  return jsonb_build_object('case_id', c.id, 'request_id', app.leave_ask(p_actor, c.id, q || jsonb_build_object('change', true, 'was_from', l.starts_on, 'was_to', l.ends_on, 'note', btrim(p ->> 'reason'))));
end $$;

create or replace function app.op_leave_cancel(p_actor uuid, p jsonb)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare c public.office_cases := app.office_get(p_actor, p, 'leave', array['asked', 'returned', 'open']); l public.leave_records; t public.leave_types; v numeric;
begin
  select * into l from public.leave_records where case_id = c.id; perform app.require_fields(p, 'reason');
  if p_actor <> c.person_id and not (l.urgent and l.approved_at is null and app.supervises(p_actor, c.person_id)) then perform app.fail('forbidden', 'Only the employee withdraws their leave.'); end if;
  if l.approved_at is not null and l.starts_on <= app.business_date() then perform app.fail('invalid_transition', 'This leave has started. Change the last day instead.'); end if;
  perform app.close_approvals('office_case', c.id, null, 'cancelled', 'Leave withdrawn'); v := app.leave_held(c.id); select * into t from public.leave_types where id = l.type_id;
  if v > 0 then insert into public.leave_moves (person_id, type_code, unit, kind, amount, case_id, basis, effective_on, actor_id) values (c.person_id, t.code, t.unit, 'release', v, c.id, 'Leave withdrawn', app.business_date(), p_actor); end if;
  c := app.office_state(p_actor, c.id, 'cancelled', 'VA06.CANCEL', p ->> 'reason', 'Withdrawn'); if c.owner_id <> p_actor then perform app.office_tell(c.owner_id, c, 'info', 'Leave was withdrawn', 'cancelled'); end if;
  return jsonb_build_object('case_id', c.id);
end $$;

-- ---------------------------------------------------------------------------------------------
-- Cover: every duty with its own route
-- ---------------------------------------------------------------------------------------------
create or replace function app.cover_open(p_case uuid)
returns int language sql stable security definer set search_path = '' as $$ select count(*)::int from app.cover_rows(p_case) where relevant and not settled $$;
create or replace function app.cover_check(p_case uuid)
returns int language plpgsql security definer set search_path = '' as $$
declare c public.office_cases; v int := app.cover_open(p_case); v_from date;
begin
  select * into c from public.office_cases where id = p_case; if c.closed_at is not null then return 0; end if;
  v_from := coalesce((select case when approved_at is not null or urgent then starts_on end from public.leave_records where case_id = c.id), (c.details ->> 'starts_on')::date, app.business_date((c.details ->> 'effective_at')::timestamptz));
  if v = 0 then perform app.resolve_exception_case('office-cover:' || c.id::text, null, 'All duties are arranged.');
  elsif v_from is not null and app.working_days_on(now(), app.policy_int('office.cover_notice_days', 2)) >= v_from::timestamptz then
    perform app.raise_exception_case('office_cover', 'office_case', c.id, c.ref, null, 'An absence or departure has duties without cover.', 'Arrange each open duty in ' || c.ref || '. No deadline moves by itself.', 'office-cover:' || c.id::text, c.owner_id); end if;
  return v;
end $$;

create or replace function app.op_cover_plan(p_actor uuid, p jsonb)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare c public.office_cases; r record; v_plan text := p ->> 'plan'; v_who uuid := app.j_uuid(p, 'person_id'); v_kind text := p ->> 'kind'; v_id uuid := app.j_uuid(p, 'subject_id'); v_res jsonb := '{}'::jsonb;
begin
  perform app.require_fields(p, 'case_id', 'kind', 'subject_id', 'plan', 'note'); c := app.office_get(p_actor, p);
  if c.closed_at is not null or c.kind not in ('leave', 'travel', 'transfer', 'departure') then perform app.fail('invalid_transition', 'There is no cover to plan here.'); end if;
  if p_actor = c.person_id or not (app.supervises(p_actor, c.person_id) or app.office_leads(p_actor, c)) then perform app.fail('forbidden', 'The supervisor or management arranges the cover.'); end if;
  select * into r from app.cover_rows(c.id) x where x.kind = v_kind and x.subject_id = v_id and x.held; if not found then perform app.fail('not_found', 'This duty is already with somebody else.'); end if;
  if v_plan not in ('move', 'stand_in', 'waits') then perform app.fail('invalid_input', 'Choose what happens with this duty.'); end if;
  if v_plan <> 'waits' then
    if v_who = c.person_id or not app.person_is_active(v_who) then perform app.fail('invalid_input', 'Choose an active colleague.'); end if;
    if app.is_away(v_who, greatest(app.business_date(), coalesce((select starts_on from public.leave_records where case_id = c.id), (c.details ->> 'starts_on')::date, app.business_date()))) then perform app.fail('policy_hold', app.person_name(v_who) || ' is away at that time.'); end if;
  elsif c.kind = 'departure' then perform app.fail('policy_hold', 'This person does not come back. Give the duty to somebody else.'); end if;
  if v_plan = 'stand_in' and v_kind in ('decision', 'place', 'asset', 'asset_case', 'advance', 'claim') then
    perform app.fail('policy_hold', case v_kind when 'decision' then 'A stand-in gets no decision right. Management changes the routing, or another reviewer is named.' when 'advance' then 'Money already given out stays with its holder until it is settled.' when 'claim' then 'An expense stays with the person who paid it.' else 'Goods move only through the store.' end); end if;
  if v_plan = 'move' then
    if v_kind = 'task' then v_res := app.op_task_transfer(p_actor, jsonb_build_object('task_id', v_id, 'owner_id', v_who, 'reason', 'Cover for ' || c.ref, 'handover', p ->> 'note'));
    elsif v_kind = 'case' then v_res := app.op_office_assign(p_actor, jsonb_build_object('case_id', v_id, 'owner_id', v_who, 'reason', p ->> 'note'));
    elsif v_kind = 'process' then
      if not app.person_has_role(p_actor, 'MGT') then perform app.fail('forbidden', 'Management names the owner of a company process.'); end if;
      update public.processes set owner_id = v_who, backup_id = nullif(backup_id, v_who) where id = v_id; perform app.log_event(p_actor, 'PROCESS.SAVE', 'process', v_id, r.ref, null, null, null, null, p ->> 'note', jsonb_build_object('owner_id', v_who));
      perform app.notify(v_who, 'action', 'You were named owner of a company process', r.title, 'process', v_id, r.ref, 'owner', 'process-owner:' || v_id::text || ':' || gen_random_uuid()::text);
    else perform app.fail('invalid_input', 'Change this on the record itself. The list follows on its own.'); end if;
  end if;
  insert into public.office_covers (case_id, kind, subject_id, ref, title, plan, person_id, note, accepted_at, planned_by) values (c.id, v_kind, v_id, r.ref, r.title, case v_plan when 'move' then 'moved' else v_plan end, case when v_plan <> 'waits' then v_who end, btrim(p ->> 'note'), case when v_plan = 'move' then now() end, p_actor)
  on conflict (case_id, kind, subject_id) do update set plan = excluded.plan, person_id = excluded.person_id, note = excluded.note, accepted_at = excluded.accepted_at, declined_note = null, planned_by = excluded.planned_by, planned_at = now();
  if v_plan = 'stand_in' then perform app.notify(v_who, 'action', 'You are asked to stand in for a colleague', r.title, 'office_case', c.id, c.ref, 'stand_in', 'cover:' || c.id::text || ':' || v_kind || ':' || v_id::text || ':' || gen_random_uuid()::text); end if;
  perform app.log_event(p_actor, 'COVER.PLAN', 'office_case', c.id, c.ref, null, null, null, null, p ->> 'note', jsonb_build_object('duty', r.ref, 'plan', v_plan, 'person_id', v_who)); perform app.cover_check(c.id);
  return v_res || jsonb_build_object('case_id', c.id);
end $$;

create or replace function app.op_cover_answer(p_actor uuid, p jsonb)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare v public.office_covers; c public.office_cases; v_ok boolean := app.j_bool(p, 'accept');
begin
  perform app.require_fields(p, 'cover_id'); select * into v from public.office_covers where id = app.j_uuid(p, 'cover_id') for update;
  if not found or v.person_id is distinct from p_actor or v.plan <> 'stand_in' then perform app.fail('not_found', 'This item is unavailable.'); end if;
  if v.accepted_at is not null or v.declined_note is not null then perform app.fail('invalid_transition', 'You already answered.'); end if; if not v_ok then perform app.require_fields(p, 'reason'); end if;
  update public.office_covers set accepted_at = case when v_ok then now() end, declined_note = case when not v_ok then btrim(p ->> 'reason') end where id = v.id; select * into c from public.office_cases where id = v.case_id;
  if not exists (select 1 from public.office_covers where case_id = c.id and person_id = p_actor and plan = 'stand_in' and accepted_at is null and declined_note is null) then perform app.close_inbox('office_case', c.id, 'stand_in', p_actor); end if;
  if not v_ok then perform app.notify(v.planned_by, 'action', 'A colleague cannot stand in', v.title, 'office_case', c.id, c.ref, 'cover', 'cover-no:' || gen_random_uuid()::text); end if;
  perform app.log_event(p_actor, case when v_ok then 'COVER.ACCEPT' else 'COVER.DECLINE' end, 'office_case', c.id, c.ref, null, null, null, null, app.j_text(p, 'reason'), jsonb_build_object('duty', v.ref)); perform app.cover_check(c.id);
  return jsonb_build_object('case_id', c.id);
end $$;

create or replace function app.op_office_assign(p_actor uuid, p jsonb)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare c public.office_cases; v_who uuid := app.j_uuid(p, 'owner_id'); v_back uuid := app.j_uuid(p, 'backup_id'); v_old uuid; v_role text;
begin
  perform app.require_fields(p, 'case_id', 'owner_id', 'reason'); c := app.office_get(p_actor, p); if c.closed_at is not null then perform app.fail('invalid_transition', 'This case is closed.'); end if;
  if not app.office_leads(p_actor, c) and not (c.kind = 'support' and app.person_has_role(p_actor, 'IT')) then perform app.fail('forbidden', 'The owner of the case or management names another owner.'); end if;
  if not app.person_is_active(v_who) then perform app.fail('invalid_input', 'Choose an active employee.'); end if;
  if v_who = c.person_id and c.kind in ('leave', 'onboarding', 'probation', 'transfer', 'departure', 'correction', 'hiring') then perform app.fail('authority_conflict', 'Nobody handles their own personnel case.'); end if;
  v_role := case c.kind when 'errand' then 'PROC' when 'support' then 'IT' when 'supplies' then 'STORE' end;
  if v_role is not null and not app.stock_role(v_who, v_role) then perform app.fail('invalid_input', app.person_name(v_who) || ' does not hold the role this needs.'); end if;
  if c.kind in ('hiring', 'onboarding', 'departure', 'probation', 'correction', 'leave', 'transfer') and not (app.person_has_role(v_who, 'MGT') or app.supervises(v_who, c.person_id) or (c.kind = 'hiring' and app.stock_role(v_who, 'LEAD'))) then perform app.fail('invalid_input', 'A personnel case stays with the supervisor or management.'); end if;
  v_old := c.owner_id; update public.office_cases set owner_id = v_who, backup_id = nullif(coalesce(v_back, backup_id), v_who), version = version + 1 where id = c.id returning * into c;
  update public.inbox_items set state = 'withdrawn', closed_at = now() where subject_type = 'office_case' and subject_id = c.id and recipient_id = v_old and state in ('open', 'read');
  perform app.resolve_exception_case('office-owner:' || c.id::text, p_actor, 'An owner was named.'); perform app.office_tell(v_who, c, 'action', 'An office case is now with you', 'owner', c.due_at);
  perform app.log_event(p_actor, 'OFFICE.ASSIGN', 'office_case', c.id, c.ref, c.project_id, null, null, c.version, p ->> 'reason', jsonb_build_object('from_owner', v_old, 'to_owner', v_who));
  return jsonb_build_object('case_id', c.id);
end $$;

-- ---------------------------------------------------------------------------------------------
-- Hiring (VA28)
-- ---------------------------------------------------------------------------------------------
create table public.office_candidates (
  id         uuid primary key default gen_random_uuid(),
  ref        text not null unique,
  case_id    uuid not null references public.office_cases(id),
  name       text not null,
  contact    text,
  source     text,
  stage      text not null default 'received' check (stage in ('received', 'shortlist', 'interview', 'selected', 'not_selected', 'withdrawn', 'appointed')),
  reason     text,
  private_note text,                  -- terms proposed. Management and the requester only
  person_id  uuid references public.people(id),
  decided_by uuid references public.people(id),
  decided_at timestamptz,
  created_by uuid references public.people(id),
  created_at timestamptz not null default now()
);
create index office_candidates_case_idx on public.office_candidates (case_id);
create table public.office_interviews (
  id           uuid primary key default gen_random_uuid(),
  candidate_id uuid not null references public.office_candidates(id),
  interviewer_id uuid not null references public.people(id),
  at           timestamptz not null,
  place        text,
  criteria     text not null,
  advice       text check (advice in ('yes', 'no', 'unsure')),
  feedback     text,
  answered_at  timestamptz,
  cancelled_at timestamptz,
  created_by   uuid references public.people(id)
);
create index office_interviews_candidate_idx on public.office_interviews (candidate_id);
create index office_interviews_person_idx on public.office_interviews (interviewer_id) where answered_at is null;
alter table public.office_files add foreign key (candidate_id) references public.office_candidates(id);

create or replace function app.op_hiring_request(p_actor uuid, p jsonb)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare c public.office_cases; v_req uuid; v_id uuid := app.j_uuid(p, 'case_id'); v_d jsonb; v_div uuid := app.j_uuid(p, 'division_id');
begin
  perform app.require_fields(p, 'role', 'division_id', 'reason', 'location', 'supervisor_id', 'starts_on', 'resources');
  if not (app.person_has_role(p_actor, 'MGT') or app.person_has_role(p_actor, 'LEAD', null, v_div)) then perform app.fail('forbidden', 'The lead of the division or management asks for a new position.'); end if;
  if not app.person_is_active(app.j_uuid(p, 'supervisor_id')) then perform app.fail('invalid_input', 'Choose the supervisor of this position.'); end if;
  v_d := jsonb_build_object('role', btrim(p ->> 'role'), 'reason', btrim(p ->> 'reason'), 'location', btrim(p ->> 'location'), 'supervisor_id', p ->> 'supervisor_id', 'starts_on', p ->> 'starts_on', 'resources', btrim(p ->> 'resources'));
  if v_id is null then c := app.office_new(p_actor, 'hiring', 'New position: ' || btrim(p ->> 'role'), p_actor, 'asked', jsonb_build_object('division_id', v_div, 'details', v_d, 'private', jsonb_strip_nulls(jsonb_build_object('terms', app.j_text(p, 'terms')))));
  else c := app.office_get(p_actor, p, 'hiring', array['returned']); if c.requester_id <> p_actor then perform app.fail('forbidden', 'Only the author corrects this request.'); end if;
    update public.office_cases set details = v_d, title = 'New position: ' || btrim(p ->> 'role'), division_id = v_div, private = jsonb_strip_nulls(jsonb_build_object('terms', app.j_text(p, 'terms'))) where id = c.id; c := app.office_state(p_actor, c.id, 'asked', 'VA28.REQUEST'); end if;
  v_req := app.open_approval(p_actor, 'VA28', 'office_case', c.id, c.ref, c.version, null, app.office_public(c), v_d || c.private, '[{"requirement": "MGT", "label": "Management", "seq": 1}]');
  return jsonb_build_object('case_id', c.id, 'ref', c.ref, 'request_id', v_req);
end $$;

create or replace function app.hiring_lead(p_actor uuid, p_candidate uuid, p_states text[], out k public.office_candidates, out c public.office_cases)
language plpgsql security definer set search_path = '' as $$
begin
  select * into k from public.office_candidates where id = p_candidate for update; select * into c from public.office_cases where id = k.case_id;
  if k.id is null or app.office_reach(p_actor, c) is null then perform app.fail('not_found', 'This item is unavailable.'); end if;
  if app.office_reach(p_actor, c) <> 'whole' then perform app.fail('forbidden', 'The owner of the position or management does this.'); end if;
  if c.state <> 'open' then perform app.fail('invalid_transition', 'This position is not open.'); end if;
  if p_states is not null and not (k.stage = any (p_states)) then perform app.fail('invalid_transition', 'This step is not open for this candidate.'); end if;
end $$;

create or replace function app.op_candidate_save(p_actor uuid, p jsonb)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare c public.office_cases; k public.office_candidates; v_dup text;
begin
  perform app.require_fields(p, 'case_id', 'name'); c := app.office_get(p_actor, p, 'hiring', array['open']); if app.office_reach(p_actor, c) <> 'whole' then perform app.fail('forbidden', 'The owner of the position or management registers candidates.'); end if;
  if exists (select 1 from public.office_candidates where case_id = c.id and app.normalize(name) = app.normalize(p ->> 'name') and stage <> 'withdrawn') then perform app.fail('duplicate', 'This candidate is already registered here.'); end if;
  insert into public.office_candidates (ref, case_id, name, contact, source, private_note, created_by) values (app.next_ref('office_candidate', 'LC-CN', 5), c.id, btrim(p ->> 'name'), app.j_text(p, 'contact'), app.j_text(p, 'source'), app.j_text(p, 'private_note'), p_actor) returning * into k;
  perform app.office_file(p_actor, c.id, app.j_uuid(p, 'document_id'), 'Application', true, k.id);
  select string_agg(ref, ', ') into v_dup from public.office_candidates where id <> k.id and app.normalize(name) = app.normalize(k.name);
  perform app.log_event(p_actor, 'VA28.CANDIDATE', 'office_case', c.id, c.ref, null, null, null, null, null, jsonb_build_object('candidate', k.ref));
  return jsonb_build_object('candidate_id', k.id, 'ref', k.ref, 'warning', case when v_dup is not null then 'The same name was registered before as ' || v_dup || '.' end);
end $$;

create or replace function app.op_candidate_stage(p_actor uuid, p jsonb)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare x record; v_to text := p ->> 'stage';
begin
  perform app.require_fields(p, 'candidate_id', 'stage', 'reason'); select * into x from app.hiring_lead(p_actor, app.j_uuid(p, 'candidate_id'), array['received', 'shortlist', 'interview', 'selected']);
  if v_to not in ('shortlist', 'not_selected', 'withdrawn') then perform app.fail('invalid_input', 'Choose the next step.'); end if;
  update public.office_candidates set stage = v_to, reason = btrim(p ->> 'reason'), decided_by = p_actor, decided_at = now() where id = (x.k).id;
  if v_to <> 'shortlist' then update public.office_interviews set cancelled_at = now() where candidate_id = (x.k).id and answered_at is null and cancelled_at is null; end if;
  perform app.log_event(p_actor, 'VA28.STAGE', 'office_case', (x.c).id, (x.c).ref, null, null, null, null, p ->> 'reason', jsonb_build_object('candidate', (x.k).ref, 'stage', v_to)); return jsonb_build_object('candidate_id', (x.k).id);
end $$;

create or replace function app.op_interview_plan(p_actor uuid, p jsonb)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare x record; i public.office_interviews; v_who uuid := app.j_uuid(p, 'interviewer_id'); v_at timestamptz := app.j_ts(p, 'at');
begin
  perform app.require_fields(p, 'candidate_id', 'interviewer_id', 'at', 'criteria'); select * into x from app.hiring_lead(p_actor, app.j_uuid(p, 'candidate_id'), array['received', 'shortlist', 'interview']);
  perform app.eng_person(v_who, 'interviewer'); if v_at < now() - interval '30 days' then perform app.fail('invalid_input', 'Enter the time of the interview.'); end if;
  insert into public.office_interviews (candidate_id, interviewer_id, at, place, criteria, created_by) values ((x.k).id, v_who, v_at, app.j_text(p, 'place'), btrim(p ->> 'criteria'), p_actor) returning * into i;
  update public.office_candidates set stage = 'interview' where id = (x.k).id;
  perform app.notify(v_who, 'action', 'You are asked to hold an interview', 'Open position', 'office_case', (x.c).id, (x.c).ref, 'interview:' || i.id::text, 'interview:' || i.id::text, v_at);
  return jsonb_build_object('interview_id', i.id, 'warning', case when app.is_away(v_who, app.business_date(v_at)) then app.person_name(v_who) || ' is away on that day.' end);
end $$;
create or replace function app.op_interview_answer(p_actor uuid, p jsonb)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare i public.office_interviews; k public.office_candidates; c public.office_cases;
begin
  perform app.require_fields(p, 'interview_id', 'advice', 'feedback'); select * into i from public.office_interviews where id = app.j_uuid(p, 'interview_id') for update;
  if not found or i.interviewer_id <> p_actor or i.cancelled_at is not null then perform app.fail('not_found', 'This item is unavailable.'); end if; if i.answered_at is not null then perform app.fail('invalid_transition', 'Your notes are already recorded.'); end if;
  if p ->> 'advice' not in ('yes', 'no', 'unsure') then perform app.fail('invalid_input', 'Choose your advice.'); end if; if i.at > now() then perform app.fail('invalid_transition', 'The interview has not taken place yet.'); end if;
  update public.office_interviews set advice = p ->> 'advice', feedback = btrim(p ->> 'feedback'), answered_at = now() where id = i.id; select * into k from public.office_candidates where id = i.candidate_id; select * into c from public.office_cases where id = k.case_id;
  perform app.close_inbox('office_case', c.id, 'interview:' || i.id::text); perform app.notify(c.owner_id, 'info', 'Interview notes are ready', app.office_public(c), 'office_case', c.id, c.ref, 'notes', 'interview-done:' || i.id::text);
  return jsonb_build_object('interview_id', i.id);
end $$;

-- Management selects and says why. The new record stays pending: no login and no rights.
create or replace function app.op_candidate_select(p_actor uuid, p jsonb)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare x record;
begin
  perform app.require_fields(p, 'candidate_id', 'reason'); select * into x from app.hiring_lead(p_actor, app.j_uuid(p, 'candidate_id'), array['received', 'shortlist', 'interview']);
  if not app.person_has_role(p_actor, 'MGT') then perform app.fail('forbidden', 'Management selects the candidate.'); end if;
  if not exists (select 1 from public.office_interviews where candidate_id = (x.k).id and answered_at is not null) then perform app.fail('missing_evidence', 'Record at least one interview first.'); end if;
  if exists (select 1 from public.office_candidates where case_id = (x.c).id and stage in ('selected', 'appointed')) then perform app.fail('duplicate', 'Another candidate is already selected for this position.'); end if;
  update public.office_candidates set stage = 'selected', reason = btrim(p ->> 'reason'), decided_by = p_actor, decided_at = now() where id = (x.k).id;
  perform app.log_event(p_actor, 'VA28.SELECT', 'office_case', (x.c).id, (x.c).ref, null, null, null, null, p ->> 'reason', jsonb_build_object('candidate', (x.k).ref)); return jsonb_build_object('candidate_id', (x.k).id);
end $$;

create or replace function app.op_candidate_appoint(p_actor uuid, p jsonb)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare x record; v_person uuid := app.j_uuid(p, 'person_id'); v_same text; v jsonb;
begin
  perform app.require_fields(p, 'candidate_id'); select * into x from app.hiring_lead(p_actor, app.j_uuid(p, 'candidate_id'), array['selected']);
  if not app.person_has_role(p_actor, 'MGT') then perform app.fail('forbidden', 'Management confirms the appointment.'); end if;
  if v_person is null then
    select string_agg(full_name || ' ' || employee_ref, ', ') into v_same from public.people where not is_service_account and (app.normalize(full_name) = app.normalize((x.k).name) or lower(email) = lower(app.j_text(p, 'email')));
    if v_same is not null and not app.j_bool(p, 'not_same') then perform app.fail('duplicate', 'An employee record may already exist: ' || v_same || '. Choose it, or confirm that this is another person.'); end if;
    v := app.op_person_save(p_actor, jsonb_build_object('full_name', (x.k).name, 'email', p ->> 'email', 'job_title', (x.c).details ->> 'role', 'primary_division_id', (x.c).division_id)); v_person := (v ->> 'person_id')::uuid;
  end if;
  v := app.op_onboarding_open(p_actor, p || jsonb_build_object('person_id', v_person, 'supervisor_id', coalesce(app.j_text(p, 'supervisor_id'), (x.c).details ->> 'supervisor_id'), 'location', coalesce(app.j_text(p, 'location'), (x.c).details ->> 'location'), 'parent_id', (x.c).id));
  update public.office_candidates set stage = 'appointed', person_id = v_person where id = (x.k).id;
  perform app.office_state(p_actor, (x.c).id, 'done', 'VA28.APPOINT', null, 'Position filled'); return v;
end $$;
create or replace function app.op_hiring_close(p_actor uuid, p jsonb)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare c public.office_cases := app.office_get(p_actor, p, 'hiring', array['returned', 'open', 'asked']);
begin
  perform app.require_fields(p, 'reason'); if app.office_reach(p_actor, c) <> 'whole' then perform app.fail('forbidden', 'The owner of the position or management does this.'); end if;
  perform app.close_approvals('office_case', c.id, null, 'cancelled', p ->> 'reason'); perform app.office_state(p_actor, c.id, 'cancelled', 'VA28.CANCEL', p ->> 'reason', 'Closed without an appointment'); return jsonb_build_object('case_id', c.id);
end $$;

-- ---------------------------------------------------------------------------------------------
-- The first months (VA01, VA03, VA04)
-- ---------------------------------------------------------------------------------------------
create or replace function app.op_onboarding_open(p_actor uuid, p jsonb)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare c public.office_cases; pe public.people; v_sup uuid := app.j_uuid(p, 'supervisor_id'); v_review date := app.j_date(p, 'review_on'); v_doc uuid := app.j_uuid(p, 'terms_document_id'); b public.office_cases;
begin
  perform app.require_fields(p, 'person_id', 'supervisor_id', 'starts_on', 'terms'); if not app.person_has_role(p_actor, 'MGT') then perform app.fail('forbidden', 'Management confirms an appointment.'); end if;
  select * into pe from public.people where id = app.j_uuid(p, 'person_id') and not is_service_account for update; if not found or pe.status in ('departed', 'suspended') and not app.j_bool(p, 'returning') then perform app.fail('invalid_input', 'Choose a new or active employee. A former employee needs the confirmation that they return.'); end if;
  if pe.id = p_actor then perform app.fail('authority_conflict', 'Another manager confirms your appointment.'); end if; if v_sup = pe.id or not app.person_is_active(v_sup) then perform app.fail('invalid_input', 'Choose another active employee as supervisor.'); end if;
  if exists (select 1 from public.office_cases where kind = 'onboarding' and person_id = pe.id and closed_at is null) then perform app.fail('duplicate', 'This start is already being prepared.'); end if;
  if exists (select 1 from public.office_cases where kind = 'departure' and person_id = pe.id and closed_at is null) then perform app.fail('policy_hold', 'The clearance of an earlier departure is still open.'); end if;
  if pe.status = 'departed' then update public.people set status = 'pending', access_ends_at = null, deactivated_at = null where id = pe.id; end if;
  insert into public.office_staff (person_id, supervisor_id, location, starts_on, updated_by) values (pe.id, v_sup, app.j_text(p, 'location'), app.j_date(p, 'starts_on'), p_actor)
  on conflict (person_id) do update set supervisor_id = excluded.supervisor_id, location = coalesce(excluded.location, public.office_staff.location), starts_on = excluded.starts_on, ended_at = null, updated_by = p_actor, updated_at = now();
  c := app.office_new(p_actor, 'onboarding', 'Start of ' || pe.full_name, p_actor, 'open', jsonb_build_object('person_id', pe.id, 'backup_id', v_sup, 'parent_id', p ->> 'parent_id', 'due_at', app.report_cutoff((p ->> 'starts_on')::date - 1),
    'details', jsonb_strip_nulls(jsonb_build_object('starts_on', p ->> 'starts_on', 'supervisor_id', v_sup, 'location', app.j_text(p, 'location'), 'equipment', app.j_text(p, 'equipment'), 'access', app.j_text(p, 'access'))), 'private', jsonb_build_object('terms', btrim(p ->> 'terms'))));
  insert into public.office_tracks (case_id, code, title, role_code, sort) values (c.id, 'employment', 'Identity and employment confirmed', 'MGT', 1), (c.id, 'agreement', 'Agreement signed', 'MGT', 2), (c.id, 'access', 'Access ready', 'IT', 3), (c.id, 'equipment', 'Equipment handed over', 'STORE', 4), (c.id, 'orientation', 'Rules read and introductions done', 'LEAD', 5), (c.id, 'first_plan', 'First work planned', 'LEAD', 6);
  if app.j_text(p, 'equipment') is null then update public.office_tracks set state = 'not_needed', note = 'No equipment was asked for', decided_by = p_actor, decided_at = now() where case_id = c.id and code = 'equipment'; end if;
  if v_doc is not null then perform app.office_file(p_actor, c.id, v_doc, 'Employment terms', true); end if;
  perform app.probation_plan(p_actor, c, v_review, v_doc);
  perform app.office_tell(x, c, 'action', 'Prepare the start of a new employee', 'track', c.due_at) from (select v_sup x union select y from app.people_with_role('IT') y union select z from app.people_with_role('STORE') z where app.j_text(p, 'equipment') is not null) q where x <> p_actor;
  return jsonb_build_object('case_id', c.id, 'ref', c.ref, 'person_id', pe.id);
end $$;

-- The review date comes from checked terms. Without a date and its source nothing is scheduled.
create or replace function app.probation_plan(p_actor uuid, c public.office_cases, p_on date, p_document uuid)
returns void language plpgsql security definer set search_path = '' as $$
declare b public.office_cases; v_sup uuid := app.supervisor_of(c.person_id);
begin
  if p_on is null or p_document is null then
    perform app.raise_exception_case('review_terms', 'office_case', c.id, c.ref, null, 'The first review of a new employee has no verified date.', 'Record the review date with the signed terms in ' || c.ref || ', or state that no review applies.', 'review-terms:' || c.id::text); return;
  end if;
  if p_on <= app.business_date() then perform app.fail('invalid_input', 'The review date must be in the future.'); end if;
  b := app.office_new(p_actor, 'probation', 'First review of ' || app.person_name(c.person_id), v_sup, 'open', jsonb_build_object('person_id', c.person_id, 'parent_id', c.id, 'due_at', app.report_cutoff(p_on), 'details', jsonb_build_object('review_on', p_on)));
  perform app.office_file(p_actor, b.id, p_document, 'Source of the review date', true);
  perform app.set_timer('office_case', b.id, 'review', 'remind', (p_on - app.policy_int('office.probation_notice_days', 14))::timestamptz);
  update public.office_cases set details = details || jsonb_build_object('review_on', p_on) where id = c.id; perform app.resolve_exception_case('review-terms:' || c.id::text, p_actor, 'The date was recorded with its source.');
end $$;
create or replace function app.op_onboarding_review_date(p_actor uuid, p jsonb)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare c public.office_cases := app.office_get(p_actor, p, 'onboarding', array['open']);
begin
  if not app.person_has_role(p_actor, 'MGT') or p_actor = c.person_id then perform app.fail('forbidden', 'Management records the review date.'); end if;
  if c.details ? 'review_on' or c.details ? 'no_review' then perform app.fail('invalid_transition', 'This was already recorded.'); end if;
  if app.j_bool(p, 'none') then perform app.require_fields(p, 'reason'); update public.office_cases set details = details || jsonb_build_object('no_review', btrim(p ->> 'reason')) where id = c.id; perform app.resolve_exception_case('review-terms:' || c.id::text, p_actor, 'No review applies.');
  else perform app.require_fields(p, 'review_on', 'document_id'); perform app.probation_plan(p_actor, c, app.j_date(p, 'review_on'), app.j_uuid(p, 'document_id')); end if;
  perform app.log_event(p_actor, 'VA04.TERMS', 'office_case', c.id, c.ref, null, null, null, null, app.j_text(p, 'reason')); return jsonb_build_object('case_id', c.id);
end $$;
create or replace function app.op_onboarding_started(p_actor uuid, p jsonb)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare c public.office_cases := app.office_get(p_actor, p, 'onboarding', array['open']); v date := app.j_date(p, 'started_on');
begin
  perform app.require_fields(p, 'started_on'); if not app.supervises(p_actor, c.person_id) then perform app.fail('forbidden', 'The supervisor confirms the first day.'); end if;
  if v > app.business_date() then perform app.fail('invalid_input', 'The first day has not come yet.'); end if;
  update public.office_staff set started_on = v where person_id = c.person_id; update public.office_cases set details = details || jsonb_build_object('started_on', v) where id = c.id;
  -- current rules for everybody are given to the new employee
  insert into public.office_receipts (case_id, person_id, due_at) select n.id, c.person_id, app.working_days_on(now(), app.policy_int('office.notice_days', 5)) from public.office_cases n where n.kind = 'notice' and n.state in ('open', 'done') and n.details ->> 'type' = 'policy' and not n.details ? 'replaced_by' and (n.details ->> 'audience' = 'all' or (n.details ->> 'audience' = 'division' and n.division_id = app.division_of(c.person_id))) on conflict do nothing;
  perform app.log_event(p_actor, 'VA01.STARTED', 'office_case', c.id, c.ref, null, null, null, null, null, jsonb_build_object('started_on', v)); return jsonb_build_object('case_id', c.id);
end $$;

-- What still stands against a check. Empty means it may be confirmed.
create or replace function app.track_blockers(c public.office_cases, p_code text)
returns jsonb language plpgsql stable security definer set search_path = '' as $$
declare v jsonb := '[]'::jsonb; pe public.people;
begin
  select * into pe from public.people where id = c.person_id;
  if c.kind = 'departure' then
    if p_code in ('work', 'assets', 'originals', 'money') then
      select coalesce(jsonb_agg(jsonb_build_object('kind', r.kind, 'type', r.href_type, 'id', r.subject_id, 'ref', r.ref, 'title', r.title || case when r.kind = 'advance' then ', ' || (select a.currency || ' ' || to_char(app.advance_balance(a.id), 'FM999,999,999,990.00') || ' open' from public.buy_advances a where a.id = r.subject_id) else '' end) order by r.kind, r.ref), '[]'::jsonb) into v
        from app.cover_rows(c.id) r where not r.settled and r.kind = any (case p_code when 'work' then array['task', 'review', 'decision', 'renewal', 'case', 'process', 'project', 'order'] when 'assets' then array['asset', 'asset_case', 'place'] when 'originals' then array['original'] else array['advance', 'claim'] end);
    elsif p_code = 'access' and pe.status = 'active' then v := jsonb_build_array(jsonb_build_object('title', 'The access has not ended yet'));
    end if;
  elsif c.kind = 'onboarding' then
    if p_code = 'agreement' and not exists (select 1 from public.staff_papers where person_id = c.person_id and kind = 'agreement' and state = 'verified') then v := '[{"title": "The signed agreement is not checked yet"}]';
    elsif p_code = 'access' and (pe.status <> 'active' or pe.auth_user_id is null) then v := jsonb_build_array(jsonb_build_object('title', case when pe.status <> 'active' then 'Management has not activated the employee' else 'The login is not prepared' end));
    elsif p_code = 'orientation' then
      if not c.details ? 'started_on' then v := '[{"title": "The first day is not confirmed"}]'; end if;
      select v || coalesce(jsonb_agg(jsonb_build_object('type', 'office_case', 'id', n.id, 'ref', n.ref, 'title', n.title || ' not confirmed yet')), '[]'::jsonb) into v from public.office_receipts r join public.office_cases n on n.id = r.case_id where r.person_id = c.person_id and r.acknowledged_at is null and r.withdrawn_at is null;
    end if;
  end if;
  return v;
end $$;

create or replace function app.track_may(p_actor uuid, c public.office_cases, t public.office_tracks)
returns boolean language sql stable security definer set search_path = '' as $$
  select p_actor is distinct from c.person_id and case t.role_code when 'MGT' then app.person_has_role(p_actor, 'MGT') when 'LEAD' then app.supervises(p_actor, c.person_id) when 'ACC' then app.stock_role(p_actor, 'ACC') or app.stock_role(p_actor, 'REV')
    else app.stock_role(p_actor, t.role_code) or (app.person_has_role(p_actor, 'MGT') and not exists (select 1 from app.people_with_role(t.role_code) x where x <> c.person_id)) end
$$;

create or replace function app.op_office_track(p_actor uuid, p jsonb)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare t public.office_tracks; c public.office_cases; b jsonb; v_to text := coalesce(app.j_text(p, 'state'), 'done');
begin
  perform app.require_fields(p, 'track_id', 'note'); select * into t from public.office_tracks where id = app.j_uuid(p, 'track_id') for update; select * into c from public.office_cases where id = t.case_id for update;
  if t.id is null or app.office_reach(p_actor, c) is null then perform app.fail('not_found', 'This item is unavailable.'); end if;
  if not app.track_may(p_actor, c, t) then perform app.fail('forbidden', 'This check belongs to somebody else.'); end if;
  if c.state <> 'open' then perform app.fail('invalid_transition', 'This case is not open.'); end if;
  if v_to not in ('done', 'not_needed', 'open') then perform app.fail('invalid_input', 'Choose the result.'); end if;
  if v_to = 'not_needed' and (c.kind = 'departure' or t.code not in ('equipment', 'access', 'first_plan')) then perform app.fail('policy_hold', 'This check cannot be left out.'); end if;
  if v_to = 'done' then b := app.track_blockers(c, t.code); if jsonb_array_length(b) > 0 then perform app.fail('policy_hold', 'Still open: ' || (select string_agg(coalesce(x ->> 'ref' || ' ', '') || (x ->> 'title'), '; ') from jsonb_array_elements(b) x) || '.'); end if; end if;
  if app.j_uuid(p, 'document_id') is not null then perform app.office_file(p_actor, c.id, app.j_uuid(p, 'document_id'), t.title); end if;
  update public.office_tracks set state = v_to, note = btrim(p ->> 'note'), document_id = coalesce(app.j_uuid(p, 'document_id'), document_id), decided_by = p_actor, decided_at = now() where id = t.id;
  perform app.log_event(p_actor, 'OFFICE.TRACK', 'office_case', c.id, c.ref, null, t.state, v_to, null, null, jsonb_build_object('check', t.title));
  if not exists (select 1 from public.office_tracks where case_id = c.id and state = 'open') then perform app.office_tell(c.owner_id, c, 'action', 'All checks are done. Close the case', 'final'); end if;
  return jsonb_build_object('case_id', c.id);
end $$;

create or replace function app.op_onboarding_close(p_actor uuid, p jsonb)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare c public.office_cases := app.office_get(p_actor, p, 'onboarding', array['open']);
begin
  if not app.person_has_role(p_actor, 'MGT') or p_actor = c.person_id then perform app.fail('forbidden', 'Management closes the preparation.'); end if;
  if exists (select 1 from public.office_tracks where case_id = c.id and state = 'open') then perform app.fail('policy_hold', 'Some checks are still open.'); end if;
  if not (c.details ? 'review_on' or c.details ? 'no_review') then perform app.fail('policy_hold', 'Record the review date, or that no review applies.'); end if;
  perform app.office_state(p_actor, c.id, 'done', 'VA01.CLOSE', null, 'Start complete'); return jsonb_build_object('case_id', c.id);
end $$;
create or replace function app.op_onboarding_cancel(p_actor uuid, p jsonb)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare c public.office_cases := app.office_get(p_actor, p, 'onboarding', array['open']);
begin
  perform app.require_fields(p, 'reason'); if not app.person_has_role(p_actor, 'MGT') then perform app.fail('forbidden', 'Management decides this.'); end if; if c.details ? 'started_on' then perform app.fail('invalid_transition', 'The employee has started. Use a departure.'); end if;
  perform app.office_state(p_actor, x.id, 'cancelled', 'VA04.CANCEL', p ->> 'reason', 'The appointment did not take place') from public.office_cases x where x.parent_id = c.id and x.kind = 'probation' and x.closed_at is null;
  perform app.office_state(p_actor, c.id, 'cancelled', 'VA01.CANCEL', p ->> 'reason', 'The appointment did not take place'); return jsonb_build_object('case_id', c.id);
end $$;

-- First review: the supervisor supplies evidence, the employee can answer, management decides.
create or replace function app.op_probation_evidence(p_actor uuid, p jsonb)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare c public.office_cases := app.office_get(p_actor, p, 'probation', array['open', 'check']);
begin
  perform app.require_fields(p, 'results', 'dependencies', 'advice'); if p_actor = c.person_id or not app.supervises(p_actor, c.person_id) then perform app.fail('forbidden', 'The supervisor prepares the evidence.'); end if;
  update public.office_cases set private = private || jsonb_build_object('advice', btrim(p ->> 'advice')), details = (details - 'answer') || jsonb_build_object('results', btrim(p ->> 'results'), 'dependencies', btrim(p ->> 'dependencies')) where id = c.id;
  c := app.office_state(p_actor, c.id, 'check', 'VA04.EVIDENCE'); perform app.office_tell(c.person_id, c, 'action', 'Read the evidence for your first review and answer', 'answer', c.due_at); perform app.office_tell(x, c, 'decision', 'A first review needs your decision', 'decide', c.due_at) from app.people_with_role('MGT') x where x not in (p_actor, c.person_id);
  return jsonb_build_object('case_id', c.id);
end $$;
create or replace function app.op_probation_answer(p_actor uuid, p jsonb)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare c public.office_cases := app.office_get(p_actor, p, 'probation', array['check']);
begin
  perform app.require_fields(p, 'answer'); if p_actor <> c.person_id then perform app.fail('forbidden', 'Only the employee answers.'); end if;
  update public.office_cases set details = details || jsonb_build_object('answer', btrim(p ->> 'answer'), 'answered_at', now()) where id = c.id; perform app.close_inbox('office_case', c.id, 'answer', p_actor); perform app.log_event(p_actor, 'VA04.ANSWER', 'office_case', c.id, c.ref); return jsonb_build_object('case_id', c.id);
end $$;
create or replace function app.op_probation_decide(p_actor uuid, p jsonb)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare c public.office_cases := app.office_get(p_actor, p, 'probation', array['check']); v text := p ->> 'outcome'; b date := app.j_date(p, 'review_on');
begin
  perform app.require_fields(p, 'outcome', 'reason'); if not app.person_has_role(p_actor, 'MGT') or p_actor = c.person_id then perform app.fail('forbidden', 'Management decides a first review.'); end if;
  if v not in ('confirmed', 'extended', 'ends') then perform app.fail('invalid_input', 'Choose the decision.'); end if;
  if not c.details ? 'answer' and not app.j_bool(p, 'no_answer') then perform app.fail('policy_hold', 'The employee has not answered yet. Confirm that they had the chance.'); end if;
  if v = 'extended' then
    perform app.require_fields(p, 'review_on', 'document_id'); if b <= app.business_date() then perform app.fail('invalid_input', 'The new review date must be in the future.'); end if; perform app.office_file(p_actor, c.id, app.j_uuid(p, 'document_id'), 'Agreed extension', true);
    update public.office_cases set due_at = app.report_cutoff(b), details = (details - 'answer' - 'results' - 'dependencies') || jsonb_build_object('review_on', b, 'extended', true) where id = c.id; perform app.cancel_timers('office_case', c.id); perform app.close_inbox('office_case', c.id);
    perform app.set_timer('office_case', c.id, 'review', 'remind', (b - app.policy_int('office.probation_notice_days', 14))::timestamptz); perform app.set_timer('office_case', c.id, 'due', 'overdue', app.report_cutoff(b));
    c := app.office_state(p_actor, c.id, 'open', 'VA04.EXTEND', p ->> 'reason');
  else c := app.office_state(p_actor, c.id, 'done', 'VA04.DECIDE', p ->> 'reason', case v when 'confirmed' then 'Employment confirmed' else 'Employment ends. Open the departure' end); end if;
  perform app.office_tell(c.person_id, c, 'info', 'Your first review was decided', 'decided'); return jsonb_build_object('case_id', c.id, 'person_id', c.person_id);
end $$;

-- ---------------------------------------------------------------------------------------------
-- A move to another division
-- ---------------------------------------------------------------------------------------------
create or replace function app.op_move_request(p_actor uuid, p jsonb)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare c public.office_cases; v_person uuid := app.j_uuid(p, 'person_id'); v_from uuid := app.division_of(app.j_uuid(p, 'person_id')); v_to uuid := app.j_uuid(p, 'division_id'); g jsonb := '[]'; v_req uuid; v_l uuid; v_leads uuid[] := '{}'; d jsonb; v_id uuid := app.j_uuid(p, 'case_id');
begin
  perform app.require_fields(p, 'person_id', 'division_id', 'supervisor_id', 'starts_on', 'reason'); if not app.supervises(p_actor, v_person) and not app.person_has_role(p_actor, 'LEAD', null, v_to) then perform app.fail('forbidden', 'A lead or management asks for a move.'); end if;
  if v_person = p_actor then perform app.fail('authority_conflict', 'Nobody moves themself.'); end if; if v_to = v_from then perform app.fail('invalid_input', 'The employee is already in this division.'); end if; perform app.eng_person(v_person, 'employee'); perform app.eng_person(app.j_uuid(p, 'supervisor_id'), 'supervisor');
  if app.j_uuid(p, 'supervisor_id') = v_person then perform app.fail('invalid_input', 'Choose another person as supervisor.'); end if; if app.j_date(p, 'starts_on') < app.business_date() then perform app.fail('invalid_input', 'The date has passed.'); end if;
  if v_id is null and exists (select 1 from public.office_cases where kind in ('transfer', 'departure') and person_id = v_person and closed_at is null) then perform app.fail('duplicate', 'A move or departure of this employee is already open.'); end if;
  d := jsonb_build_object('from_division', v_from, 'to_division', v_to, 'supervisor_id', p ->> 'supervisor_id', 'starts_on', p ->> 'starts_on', 'title', app.j_text(p, 'job_title'), 'reason', btrim(p ->> 'reason'));
  if v_id is null then c := app.office_new(p_actor, 'transfer', 'Move of ' || app.person_name(v_person), p_actor, 'asked', jsonb_build_object('person_id', v_person, 'details', d));
  else c := app.office_get(p_actor, p, 'transfer', array['returned']); update public.office_cases set details = d where id = c.id; c := app.office_state(p_actor, c.id, 'asked', 'VA07.REQUEST'); end if;
  -- both leads confirm the handover. A vacant lead routes to a manager.
  for v_l in select z from unnest(array[v_from, v_to]) q, lateral (select x z from app.people_with_role('LEAD', null, q) x where x not in (p_actor, v_person) and exists (select 1 from public.role_assignments r where r.person_id = x and r.role_code = 'LEAD' and r.division_id = q and r.revoked_at is null) order by x limit 1) y loop
    if not v_l = any (v_leads) then v_leads := v_leads || v_l; g := g || jsonb_build_array(jsonb_build_object('requirement', 'LEAD', 'label', 'Division lead', 'designated', v_l, 'seq', 1, 'slot', cardinality(v_leads))); end if; end loop;
  if g = '[]'::jsonb or not app.person_has_role(p_actor, 'MGT') then g := g || '[{"requirement": "MGT", "label": "Management", "seq": 2}]'; end if;
  v_req := app.open_approval(p_actor, 'VA07', 'office_case', c.id, c.ref, c.version, null, app.office_public(c), d, g, null, array[v_person]); return jsonb_build_object('case_id', c.id, 'ref', c.ref, 'request_id', v_req);
end $$;

create or replace function app.move_apply(p_case uuid)
returns void language plpgsql security definer set search_path = '' as $$
declare c public.office_cases; v_bot uuid := app.bot_id(); r public.role_assignments;
begin
  select * into c from public.office_cases where id = p_case for update; if c.details ? 'applied_at' then return; end if;
  update public.people set primary_division_id = (c.details ->> 'to_division')::uuid, job_title = coalesce(c.details ->> 'title', job_title) where id = c.person_id;
  insert into public.office_staff (person_id, supervisor_id, updated_by) values (c.person_id, (c.details ->> 'supervisor_id')::uuid, c.requester_id) on conflict (person_id) do update set supervisor_id = excluded.supervisor_id, updated_by = excluded.updated_by, updated_at = now();
  -- rights of the old division end. Project and company roles stay until management changes them.
  for r in select * from public.role_assignments where person_id = c.person_id and scope_type = 'division' and division_id = (c.details ->> 'from_division')::uuid and revoked_at is null loop
    update public.role_assignments set revoked_at = now(), revoked_by = c.requester_id, revoke_reason = 'Move ' || c.ref where id = r.id; perform app.log_event(v_bot, 'A07.REVOKE', 'person', c.person_id, null, null, null, null, null, 'Move ' || c.ref, jsonb_build_object('role_assignment_id', r.id, 'role', r.role_code)); end loop;
  update public.office_cases set details = details || jsonb_build_object('applied_at', now()) where id = c.id returning * into c; perform app.log_event(v_bot, 'VA07.MOVED', 'office_case', c.id, c.ref); perform app.office_tell(x, c, 'info', 'An employee changed division', 'moved') from unnest(array[c.person_id, c.owner_id, (c.details ->> 'supervisor_id')::uuid]) x; perform app.cover_check(c.id);
end $$;
create or replace function app.op_move_close(p_actor uuid, p jsonb)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare c public.office_cases := app.office_get(p_actor, p, 'transfer', array['open', 'returned']);
begin
  if p_actor = c.person_id or not (app.office_leads(p_actor, c) or app.supervises(p_actor, c.person_id)) then perform app.fail('forbidden', 'A lead or management closes the move.'); end if;
  if app.j_bool(p, 'cancel') then perform app.require_fields(p, 'reason'); if c.details ? 'applied_at' then perform app.fail('invalid_transition', 'The move has taken place.'); end if; perform app.office_state(p_actor, c.id, 'cancelled', 'VA07.CANCEL', p ->> 'reason', 'The move did not take place'); return jsonb_build_object('case_id', c.id); end if;
  if not c.details ? 'applied_at' then perform app.fail('invalid_transition', 'The day of the move has not come yet.'); end if; if app.cover_open(c.id) > 0 then perform app.fail('policy_hold', 'Decide for every open duty whether it moves or stays with the employee.'); end if;
  perform app.office_state(p_actor, c.id, 'done', 'VA07.CLOSE', null, 'Move complete'); return jsonb_build_object('case_id', c.id);
end $$;

-- ---------------------------------------------------------------------------------------------
-- Departure (VA26)
-- ---------------------------------------------------------------------------------------------
create or replace function app.departure_start(p_actor uuid, c public.office_cases)
returns void language plpgsql security definer set search_path = '' as $$
declare v_at timestamptz := (c.details ->> 'effective_at')::timestamptz;
begin
  insert into public.office_tracks (case_id, code, title, role_code, sort) values (c.id, 'work', 'Work handed over', 'LEAD', 1), (c.id, 'access', 'Access ended in every system', 'IT', 2), (c.id, 'assets', 'Goods and tools returned', 'STORE', 3), (c.id, 'originals', 'Original documents returned or taken over', 'DOC', 4), (c.id, 'money', 'Advances and expenses settled', 'ACC', 5) on conflict do nothing;
  update public.people set access_ends_at = v_at where id = c.person_id;
  perform app.office_tell(x, c, 'action', 'A departure needs your check', 'track', v_at) from (select app.supervisor_of(c.person_id) x union select y from app.people_with_role('IT') y union select y from app.people_with_role('STORE') y union select y from app.people_with_role('DOC') y union select y from app.people_with_role('ACC') y union select c.owner_id) z where x is distinct from p_actor and x is distinct from c.person_id;
  if v_at <= now() then perform app.departure_effect(c.id); end if; perform app.cover_check(c.id);
end $$;

create or replace function app.op_departure_open(p_actor uuid, p jsonb)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare c public.office_cases; pe public.people; v_mgt boolean := app.person_has_role(p_actor, 'MGT'); v_owner uuid := app.j_uuid(p, 'owner_id'); v_at timestamptz := app.j_ts(p, 'effective_at'); d jsonb; v_req uuid; v_id uuid := app.j_uuid(p, 'case_id');
begin
  perform app.require_fields(p, 'person_id', 'effective_at', 'reason'); select * into pe from public.people where id = app.j_uuid(p, 'person_id') and not is_service_account; if not found or pe.status not in ('active', 'suspended') then perform app.fail('invalid_input', 'Choose an employee who works here.'); end if;
  if pe.id = p_actor then perform app.fail('authority_conflict', 'Another person opens your departure.'); end if; if not app.supervises(p_actor, pe.id) then perform app.fail('forbidden', 'The supervisor proposes and management confirms a departure.'); end if;
  if v_at < now() - interval '1 day' then perform app.fail('invalid_input', 'The end of access cannot lie in the past.'); end if;
  if v_id is null and exists (select 1 from public.office_cases where kind = 'departure' and person_id = pe.id and closed_at is null) then perform app.fail('duplicate', 'A departure of this employee is already open.'); end if;
  v_owner := coalesce(v_owner, case when v_mgt then p_actor end, (select x from app.people_with_role('MGT') x where x <> pe.id order by x limit 1)); if v_owner = pe.id or not app.person_has_role(v_owner, 'MGT') then perform app.fail('invalid_input', 'A manager is responsible for the clearance.'); end if;
  d := jsonb_build_object('effective_at', v_at, 'was_division', pe.primary_division_id);
  if v_id is null then c := app.office_new(p_actor, 'departure', 'Departure of ' || pe.full_name, v_owner, case when v_mgt then 'open' else 'asked' end, jsonb_build_object('person_id', pe.id, 'backup_id', p ->> 'backup_id', 'details', d, 'private', jsonb_build_object('reason', btrim(p ->> 'reason'))));
  else c := app.office_get(p_actor, p, 'departure', array['returned']); update public.office_cases set details = d, private = jsonb_build_object('reason', btrim(p ->> 'reason')) where id = c.id; c := app.office_state(p_actor, c.id, case when v_mgt then 'open' else 'asked' end, 'VA26.REQUEST'); end if;
  if v_mgt then perform app.departure_start(p_actor, c); else v_req := app.open_approval(p_actor, 'VA26', 'office_case', c.id, c.ref, c.version, null, app.office_public(c), d || c.private, '[{"requirement": "MGT", "label": "Management", "seq": 1}]', null, array[pe.id]); end if;
  return jsonb_build_object('case_id', c.id, 'ref', c.ref, 'request_id', v_req);
end $$;

create or replace function app.op_departure_date(p_actor uuid, p jsonb)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare c public.office_cases := app.office_get(p_actor, p, 'departure', array['open']); v_at timestamptz := app.j_ts(p, 'effective_at');
begin
  perform app.require_fields(p, 'reason'); if not app.person_has_role(p_actor, 'MGT') or p_actor = c.person_id then perform app.fail('forbidden', 'Management changes this.'); end if; if c.details ? 'ended_at' then perform app.fail('invalid_transition', 'The access has ended. It is not opened again for clearance.'); end if;
  if app.j_bool(p, 'cancel') then update public.people set access_ends_at = null where id = c.person_id; perform app.office_state(p_actor, c.id, 'cancelled', 'VA26.CANCEL', p ->> 'reason', 'The employee stays'); return jsonb_build_object('case_id', c.id); end if;
  perform app.require_fields(p, 'effective_at'); if v_at < now() - interval '5 minutes' then perform app.fail('invalid_input', 'The end of access cannot lie in the past.'); end if;
  update public.office_cases set details = details || jsonb_build_object('effective_at', v_at) where id = c.id; update public.people set access_ends_at = v_at where id = c.person_id; perform app.log_event(p_actor, 'VA26.DATE', 'office_case', c.id, c.ref, null, null, null, null, p ->> 'reason', jsonb_build_object('effective_at', v_at));
  if v_at <= now() then perform app.departure_effect(c.id); end if; return jsonb_build_object('case_id', c.id);
end $$;

-- At the confirmed moment. Nothing that is still open can delay it.
create or replace function app.departure_effect(p_case uuid)
returns void language plpgsql security definer set search_path = '' as $$
declare c public.office_cases; v_who uuid; r public.role_assignments; pe public.people; v_n int;
begin
  select * into c from public.office_cases where id = p_case for update; if c.details ? 'ended_at' or c.state <> 'open' then return; end if; v_who := coalesce(app.current_actor(), app.bot_id()); select * into pe from public.people where id = c.person_id for update;
  for r in select * from public.role_assignments where person_id = pe.id and revoked_at is null loop update public.role_assignments set revoked_at = now(), revoked_by = c.owner_id, revoke_reason = 'Departure ' || c.ref where id = r.id; perform app.log_event(v_who, 'A07.REVOKE', 'person', pe.id, pe.employee_ref, r.project_id, null, null, null, 'Departure ' || c.ref, jsonb_build_object('role_assignment_id', r.id, 'role', r.role_code)); end loop;
  update public.access_grants set revoked_at = now(), revoked_by = c.owner_id where person_id = pe.id and revoked_at is null; update public.push_subscriptions set revoked_at = now() where person_id = pe.id and revoked_at is null;
  update public.people set status = 'departed', deactivated_at = now() where id = pe.id; update public.office_staff set ended_at = now() where person_id = pe.id; update public.office_cases set details = details || jsonb_build_object('ended_at', now()) where id = c.id returning * into c;
  v_n := app.flag_orphaned_work(pe.id, v_who); update public.inbox_items set state = 'withdrawn', closed_at = now() where recipient_id = pe.id and state in ('open', 'read'); perform app.refresh_authority_gates();
  perform app.log_event(v_who, 'PERSON.STATUS', 'person', pe.id, pe.employee_ref, null, pe.status, 'departed', null, 'Departure ' || c.ref, jsonb_build_object('open_work_flagged', v_n)); perform app.log_event(v_who, 'VA26.ACCESS', 'office_case', c.id, c.ref);
  perform app.office_tell(x, c, 'action', 'Access ended. Confirm the connected systems', 'access') from app.people_with_role('IT') x; perform app.cover_check(c.id);
end $$;

create or replace function app.op_departure_close(p_actor uuid, p jsonb)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare c public.office_cases := app.office_get(p_actor, p, 'departure', array['open']); t public.office_tracks; b jsonb;
begin
  perform app.require_fields(p, 'note'); if not app.person_has_role(p_actor, 'MGT') or p_actor = c.person_id then perform app.fail('forbidden', 'Management closes a clearance.'); end if;
  if not c.details ? 'ended_at' then perform app.fail('policy_hold', 'The access has not ended yet.'); end if;
  -- a check confirmed earlier is looked at again: something may have come back to this person
  for t in select * from public.office_tracks where case_id = c.id order by sort loop b := app.track_blockers(c, t.code); if t.state = 'open' or jsonb_array_length(b) > 0 then perform app.fail('policy_hold', 'Not cleared: ' || t.title || coalesce('. ' || (select string_agg(coalesce(x ->> 'ref' || ' ', '') || (x ->> 'title'), '; ') from jsonb_array_elements(b) x), '') || '.'); end if; end loop;
  perform app.office_state(p_actor, c.id, 'done', 'VA26.CLOSE', p ->> 'note', 'Everything cleared'); return jsonb_build_object('case_id', c.id);
end $$;

-- A receipt or a cash return that arrives after the departure is recorded against the original advance.
alter table public.buy_settlements add column recorded_by uuid references public.people(id);
create or replace function app.op_departure_receipt(p_actor uuid, p jsonb)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare a public.buy_advances; s public.buy_settlements; v_left numeric; v_kind text := p ->> 'kind';
begin
  perform app.require_fields(p, 'advance_id', 'kind', 'amount', 'document_id'); select * into a from public.buy_advances where id = app.j_uuid(p, 'advance_id') for update;
  if not found or not app.stock_role(p_actor, 'ACC') then perform app.fail('forbidden', 'An accountant records this.'); end if; if a.state <> 'open' then perform app.fail('invalid_transition', 'This advance is settled.'); end if;
  if app.person_is_active(a.holder_id) then perform app.fail('forbidden', 'The holder works here and records this themself.'); end if; if v_kind not in ('expense', 'cash') then perform app.fail('invalid_input', 'Choose a receipt or returned cash.'); end if;
  v_left := app.advance_balance(a.id) - coalesce((select sum(amount) from public.buy_settlements where advance_id = a.id and state in ('reported', 'disputed')), 0);
  if app.j_num(p, 'amount') > v_left then perform app.fail('policy_hold', 'Only ' || a.currency || ' ' || to_char(v_left, 'FM999,999,999,990.00') || ' is open on this advance.'); end if;
  s := app.spend_write(p_actor, p, v_kind, a, (select o from public.buy_orders o where o.id = a.order_id)); update public.buy_settlements set person_id = a.holder_id, recorded_by = p_actor where id = s.id;
  perform app.log_event(p_actor, case v_kind when 'cash' then 'F10.RETURN' else 'F10.SPEND' end, 'buy_advance', a.id, a.ref, null, null, 'reported', null, 'Recorded after the departure of the holder', jsonb_build_object('receipt', s.ref)); return jsonb_build_object('settlement_id', s.id, 'ref', s.ref);
end $$;
alter function app.op_advance_check(uuid, jsonb) rename to op_advance_check_core;
create or replace function app.op_advance_check(p_actor uuid, p jsonb)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare s public.buy_settlements; b public.buy_budgets; v_out text := p ->> 'outcome';
begin
  select * into s from public.buy_settlements where id = app.j_uuid(p, 'settlement_id') for update;
  if s.recorded_by = p_actor then perform app.fail('forbidden', 'You recorded this for a former employee. Another person checks it.'); end if;
  if s.id is null or s.kind <> 'claim' or s.order_id is not null then return app.op_advance_check_core(p_actor, p); end if;
  -- an expense for the office without an order, such as a visit to an authority: the checker names the budget line it belongs to
  if s.person_id = p_actor or not (app.stock_role(p_actor, 'REV') or (app.stock_role(p_actor, 'ACC') and not app.stock_role(s.person_id, 'ACC'))) then perform app.fail('forbidden', 'An independent accountant or reviewer checks this.'); end if;
  if s.state not in ('reported', 'disputed') then perform app.fail('invalid_transition', 'This was already decided.'); end if; if v_out not in ('verified', 'disputed', 'refused') then perform app.fail('invalid_input', 'Choose the result.'); end if; if v_out <> 'verified' or not s.original then perform app.require_fields(p, 'note'); end if;
  if v_out = 'verified' then
    perform app.require_fields(p, 'budget_id'); select * into b from public.buy_budgets where id = app.j_uuid(p, 'budget_id') and state = 'active'; if not found or b.currency <> s.currency then perform app.fail('invalid_input', 'Choose an open budget line in ' || s.currency || '.'); end if;
    insert into public.buy_postings (budget_id, kind, amount, source_type, source_id, reason, actor_id) select b.id, k, s.amount, 'buy_settlement', s.id, 'Expense ' || s.ref || ' verified', p_actor from unnest(array['commit', 'recognise']) k; end if;
  update public.buy_settlements set state = v_out, decision_note = app.j_text(p, 'note'), decided_by = p_actor, decided_at = now() where id = s.id; perform app.close_inbox('buy_settlement', s.id);
  perform app.notify(s.person_id, case when v_out = 'verified' then 'info' else 'action' end, case v_out when 'verified' then 'Your record was accepted' when 'disputed' then 'A question about your receipt' else 'Your receipt was refused' end, coalesce(app.j_text(p, 'note'), s.ref), 'buy_settlement', s.id, s.ref, 'decided', 'buy-decided:' || gen_random_uuid()::text);
  perform app.log_event(p_actor, 'F10', 'buy_settlement', s.id, s.ref, null, s.state, v_out, null, app.j_text(p, 'note')); return jsonb_build_object('settlement_id', s.id);
end $$;

-- The administration page keeps its buttons. "Left" now opens the clearance, and nobody is switched on again for it.
alter function app.op_person_set_status(uuid, jsonb) rename to op_person_set_status_core;
create or replace function app.op_person_set_status(p_actor uuid, p jsonb)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare v_who uuid := app.j_uuid(p, 'person_id'); c public.office_cases; v jsonb;
begin
  if not app.person_has_role(p_actor, 'MGT') then return app.op_person_set_status_core(p_actor, p); end if;
  select * into c from public.office_cases where kind = 'departure' and person_id = v_who and closed_at is null;
  if p ->> 'status' = 'active' and c.id is not null and c.details ? 'ended_at' then perform app.fail('policy_hold', 'The clearance ' || c.ref || ' is still open. Late papers are recorded without opening the access again.'); end if;
  if p ->> 'status' = 'departed' and exists (select 1 from public.people where id = v_who and status in ('active', 'suspended') and not is_service_account) and v_who <> p_actor and app.j_text(p, 'reason') is not null then
    if c.id is null then v := app.op_departure_open(p_actor, jsonb_build_object('person_id', v_who, 'effective_at', now(), 'reason', p ->> 'reason'));
    else if c.state <> 'open' then perform app.close_approvals('office_case', c.id, null, 'cancelled', 'Management ended the access at once'); c := app.office_state(p_actor, c.id, 'open', 'VA26.CONFIRM', p ->> 'reason'); update public.office_cases set details = details || jsonb_build_object('effective_at', now()) where id = c.id returning * into c; perform app.departure_start(p_actor, c); else perform app.op_departure_date(p_actor, jsonb_build_object('case_id', c.id, 'effective_at', now(), 'reason', p ->> 'reason')); end if; v := jsonb_build_object('case_id', c.id); end if;
    return v || jsonb_build_object('person_id', v_who, 'status', 'departed', 'open_work_flagged', (select count(*) from public.exceptions e join public.tasks t on t.id = e.subject_id where e.kind = 'unowned_work' and e.state = 'open' and t.owner_id = v_who));
  end if;
  v := app.op_person_set_status_core(p_actor, p); if p ->> 'status' = 'active' then update public.people set access_ends_at = null where id = v_who; end if; return v;
end $$;

-- ---------------------------------------------------------------------------------------------
-- The staff file (VA02, VA03, VA19) and corrections by the employee
-- ---------------------------------------------------------------------------------------------
create table public.staff_papers (
  id          uuid primary key default gen_random_uuid(),
  ref         text not null unique,
  person_id   uuid not null references public.people(id),
  kind        text not null check (kind in ('agreement', 'identity', 'certificate', 'contact', 'change', 'other')),
  title       text not null,
  document_id uuid references public.documents(id),
  revision_id uuid references public.document_revisions(id),
  state       text not null default 'missing' check (state in ('missing', 'submitted', 'verified', 'returned', 'not_needed', 'replaced')),
  due_on      date,
  valid_from  date,
  expires_on  date,
  notice_days int check (notice_days between 0 and 730),
  basis       text,               -- original seen, or the approved evidence
  note        text,
  added_by    uuid references public.people(id),
  verified_by uuid references public.people(id),
  verified_at timestamptz,
  created_at  timestamptz not null default now()
);
create index staff_papers_person_idx on public.staff_papers (person_id, state);
create index staff_papers_document_idx on public.staff_papers (document_id);
create index staff_papers_expiry_idx on public.staff_papers (expires_on) where state = 'verified';

create or replace function app.op_staff_paper(p_actor uuid, p jsonb)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare s public.staff_papers; v_person uuid := app.j_uuid(p, 'person_id'); v_doc uuid := app.j_uuid(p, 'document_id'); v_mgt boolean := app.person_has_role(p_actor, 'MGT'); v_new boolean := app.j_uuid(p, 'paper_id') is null; w uuid;
begin
  if v_new then
    perform app.require_fields(p, 'person_id', 'kind', 'title'); if not (v_mgt or v_person = p_actor) then perform app.fail('forbidden', 'Only the employee and management add papers to a staff file.'); end if;
    if v_doc is null and not v_mgt then perform app.fail('missing_evidence', 'Attach the paper.'); end if;
    insert into public.staff_papers (ref, person_id, kind, title, due_on, added_by) values (app.next_ref('staff_paper', 'LC-SF', 5), v_person, p ->> 'kind', btrim(p ->> 'title'), app.j_date(p, 'due_on'), p_actor) returning * into s;
  else select * into s from public.staff_papers where id = app.j_uuid(p, 'paper_id') for update; if not found or not (v_mgt or s.person_id = p_actor) then perform app.fail('not_found', 'This item is unavailable.'); end if; perform app.require_fields(p, 'document_id'); end if;
  if s.state not in ('missing', 'returned', 'submitted') then perform app.fail('invalid_transition', 'A checked paper stays. Add the new one as a separate paper.'); end if;
  if v_doc is not null then
    if not app.person_can_read_document(p_actor, v_doc) then perform app.fail('missing_evidence', 'This record is unavailable. Upload it first.'); end if;
    if not exists (select 1 from public.documents where id = v_doc and access_class = 'LIMITED') then perform app.fail('policy_hold', 'File personal papers under Staff records, so that colleagues cannot open them.'); end if;
    update public.staff_papers set document_id = v_doc, revision_id = (select current_revision_id from public.documents where id = v_doc), state = 'submitted', added_by = p_actor, note = app.j_text(p, 'note'), expires_on = coalesce(app.j_date(p, 'expires_on'), expires_on) where id = s.id returning * into s; perform app.close_inbox('staff_paper', s.id);
    for w in select x from app.people_with_role('MGT') x where x not in (p_actor, s.person_id) loop perform app.notify(w, 'action', 'A staff paper needs a check', s.ref, 'staff_paper', s.id, s.ref, 'verify', 'staff-paper:' || s.id::text || ':' || v_doc::text || ':' || w::text); end loop;
  else perform app.notify(s.person_id, 'action', 'A paper is missing in your staff file', s.title, 'staff_paper', s.id, s.ref, 'bring', 'staff-paper-need:' || s.id::text, app.report_cutoff(s.due_on)); end if;
  perform app.log_event(p_actor, 'VA02.PAPER', 'staff_paper', s.id, s.ref, null, null, s.state); return jsonb_build_object('paper_id', s.id, 'ref', s.ref);
end $$;

create or replace function app.op_staff_check(p_actor uuid, p jsonb)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare s public.staff_papers; v text := p ->> 'outcome';
begin
  perform app.require_fields(p, 'paper_id', 'outcome'); select * into s from public.staff_papers where id = app.j_uuid(p, 'paper_id') for update; if not found or not app.person_has_role(p_actor, 'MGT') then perform app.fail('not_found', 'This item is unavailable.'); end if;
  if p_actor in (s.person_id) or (s.state = 'submitted' and p_actor = s.added_by) then perform app.fail('authority_conflict', 'Another manager checks this paper.'); end if;
  if v = 'verified' then
    if s.state <> 'submitted' then perform app.fail('invalid_transition', 'There is no new paper to check.'); end if; perform app.require_fields(p, 'basis'); if app.j_date(p, 'expires_on') is not null and app.j_num(p, 'notice_days') is null then perform app.fail('missing_fields', 'State how many days before the end the reminder comes.'); end if;
    update public.staff_papers set state = 'verified', basis = btrim(p ->> 'basis'), valid_from = app.j_date(p, 'valid_from'), expires_on = app.j_date(p, 'expires_on'), notice_days = app.j_num(p, 'notice_days')::int, verified_by = p_actor, verified_at = now(), note = app.j_text(p, 'note') where id = s.id;
    if app.j_uuid(p, 'replaces_id') is not null then update public.staff_papers set state = 'replaced' where id = app.j_uuid(p, 'replaces_id') and person_id = s.person_id and state = 'verified'; perform app.resolve_exception_case('staff-expiry:' || (p ->> 'replaces_id'), p_actor, 'A new paper was checked.'); end if;
  elsif v in ('returned', 'not_needed') then perform app.require_fields(p, 'note'); if s.state not in ('submitted', 'missing', 'returned') then perform app.fail('invalid_transition', 'This paper is already checked.'); end if; update public.staff_papers set state = v, note = btrim(p ->> 'note'), verified_by = p_actor, verified_at = now() where id = s.id;
    if v = 'returned' then perform app.notify(s.person_id, 'action', 'A paper of your staff file was returned', p ->> 'note', 'staff_paper', s.id, s.ref, 'bring', 'staff-return:' || gen_random_uuid()::text); end if;
  else perform app.fail('invalid_input', 'Choose the result.'); end if;
  perform app.close_inbox('staff_paper', s.id, 'verify'); perform app.log_event(p_actor, 'VA02.CHECK', 'staff_paper', s.id, s.ref, null, s.state, v, null, app.j_text(p, 'note')); return jsonb_build_object('paper_id', s.id);
end $$;

create or replace function app.op_staff_profile(p_actor uuid, p jsonb)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare v_who uuid := app.j_uuid(p, 'person_id'); v_sup uuid := app.j_uuid(p, 'supervisor_id'); o public.office_staff;
begin
  perform app.require_fields(p, 'person_id', 'reason'); if not app.person_has_role(p_actor, 'MGT') or v_who = p_actor and v_sup is not null and not app.person_has_role(v_sup, 'MGT') then perform app.fail('forbidden', 'Management names the supervisor.'); end if; if not exists (select 1 from public.people where id = v_who and not is_service_account) then perform app.fail('not_found', 'This item is unavailable.'); end if;
  if v_sup is not null and (v_sup = v_who or not app.person_is_active(v_sup) or exists (select 1 from public.office_staff where person_id = v_sup and supervisor_id = v_who)) then perform app.fail('invalid_input', 'Choose another active employee as supervisor.'); end if; select * into o from public.office_staff where person_id = v_who;
  insert into public.office_staff (person_id, supervisor_id, location, starts_on, updated_by) values (v_who, v_sup, app.j_text(p, 'location'), app.j_date(p, 'starts_on'), p_actor) on conflict (person_id) do update set supervisor_id = excluded.supervisor_id, location = excluded.location, starts_on = coalesce(excluded.starts_on, public.office_staff.starts_on), updated_by = p_actor, updated_at = now();
  perform app.log_event(p_actor, 'VA02.PROFILE', 'person', v_who, null, null, null, null, null, p ->> 'reason', jsonb_build_object('supervisor_id', v_sup, 'was_supervisor_id', o.supervisor_id, 'location', app.j_text(p, 'location'))); return jsonb_build_object('person_id', v_who);
end $$;

create or replace function app.op_staff_correct(p_actor uuid, p jsonb)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare c public.office_cases; pe public.people; v_f text := p ->> 'field'; v_old text; v_req uuid;
begin
  perform app.require_fields(p, 'field', 'value', 'reason'); select * into pe from public.people where id = p_actor;
  if v_f not in ('full_name', 'phone', 'job_title', 'location', 'other') then perform app.fail('invalid_input', 'Choose what is wrong.'); end if;
  v_old := case v_f when 'full_name' then pe.full_name when 'phone' then pe.phone when 'job_title' then pe.job_title when 'location' then (select location from public.office_staff where person_id = p_actor) end;
  c := app.office_new(p_actor, 'correction', 'Correction asked by ' || pe.full_name, null, 'asked', jsonb_build_object('person_id', p_actor, 'private', jsonb_strip_nulls(jsonb_build_object('field', v_f, 'was', v_old, 'value', btrim(p ->> 'value'), 'reason', btrim(p ->> 'reason'))))); perform app.office_file(p_actor, c.id, app.j_uuid(p, 'document_id'), 'Evidence', true);
  v_req := app.open_approval(p_actor, 'VA02', 'office_case', c.id, c.ref, c.version, null, app.office_public(c), c.private, '[{"requirement": "MGT", "label": "Management", "seq": 1}]', null, array[p_actor]); return jsonb_build_object('case_id', c.id, 'ref', c.ref, 'request_id', v_req);
end $$;
