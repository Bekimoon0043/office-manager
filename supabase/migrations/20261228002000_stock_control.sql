-- Volume 08, part 3: counts, corrections, service, disposal, labels, value status, and the link to installed work.

-- ---------------------------------------------------------------------------------------------
-- S13 Service, repair and calibration
-- ---------------------------------------------------------------------------------------------
-- The one place of a unit: a store, a person (issue), a transfer, a repair or an installation.
create or replace function app.batch_position(p_batch uuid)
returns public.stock_balances language sql stable security definer set search_path = '' as $$
  select x.* from public.stock_balances x where x.batch_id = p_batch and x.quantity > 0 order by x.quantity desc, x.id limit 1
$$;

create or replace function app.op_service_request(p_actor uuid, p jsonb)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare b public.stock_batches; i public.stock_items; x public.stock_balances; k public.stock_issues; l public.stock_locations; s public.stock_services; v_kind text := coalesce(app.j_text(p, 'kind'), 'repair'); v_qty numeric := coalesce(app.j_num(p, 'quantity'), 1); v_project uuid; v_who uuid;
begin
  perform app.require_fields(p, 'batch_id', 'symptom');
  select * into b from public.stock_batches where id = app.j_uuid(p, 'batch_id') for update;
  if not found then perform app.fail('not_found', 'This item is unavailable.'); end if;
  select * into i from public.stock_items where id = b.item_id;
  if v_kind not in ('repair', 'service', 'calibration') then perform app.fail('invalid_input', 'Choose repair, service or calibration.'); end if;
  if i.tracking = 'serial' then x := app.batch_position(b.id); v_qty := 1;
  else select * into x from public.stock_balances where batch_id = b.id and location_id = app.j_uuid(p, 'location_id') and status in ('accepted', 'quarantine') and quantity >= v_qty order by status limit 1; end if;
  if x.id is null then perform app.fail('invalid_input', 'State where the unit is now.'); end if;
  if x.status = 'issued' then select * into k from public.stock_issues where id = x.link_id; end if;
  select * into l from public.stock_locations where id = coalesce(x.location_id, k.location_id);
  v_project := coalesce(k.project_id, l.project_id);
  if not (coalesce(k.holder_id = p_actor, false) or app.stock_keeps(p_actor, l.id) or app.stock_engineer(p_actor, v_project)) then perform app.fail('forbidden', 'The holder, the custodian or an engineer asks for service.'); end if;
  if v_kind = 'repair' and exists (select 1 from public.stock_services where batch_id = b.id and kind = 'repair' and state in ('open', 'away', 'back')) then perform app.fail('duplicate', 'A repair case is already open for this unit.'); end if;
  if x.status in ('transit', 'repair') then perform app.fail('invalid_transition', 'The unit is on its way. Record its arrival first.'); end if;
  insert into public.stock_services (ref, batch_id, kind, symptom, location_id, quantity, owner_id, requested_by)
  values (app.next_ref('stock_service', 'LC-SRV', 5), b.id, v_kind, btrim(p ->> 'symptom'), coalesce(x.location_id, k.location_id), v_qty, coalesce(l.custodian_id, p_actor), p_actor) returning * into s;
  -- a reported fault takes the unit out of use at once
  if v_kind = 'repair' and x.status = 'accepted' then
    perform app.stock_post(p_actor, b.id, v_qty, 'S13', 'accepted', x.location_id, null, 'quarantine', x.location_id, null, v_project, 'stock_service', s.id, null, null, s.symptom);
    perform app.stock_verify_free(i.id, x.location_id);
  end if;
  if s.owner_id <> p_actor then perform app.notify(s.owner_id, 'action', 'A unit needs attention', i.name || ': ' || s.symptom, 'stock_service', s.id, s.ref, 'handle', 'stock-service:' || s.id::text); end if;
  if v_kind = 'repair' then for v_who in select y from app.people_with_role('ENG', v_project) y where y <> p_actor loop
    perform app.notify(v_who, 'action', 'Decide repair or replacement', i.name || ': ' || s.symptom, 'stock_service', s.id, s.ref, 'review', 'stock-service-eng:' || s.id::text || ':' || v_who::text);
  end loop; end if;
  perform app.log_event(p_actor, 'S13.REQUEST', 'stock_service', s.id, s.ref, v_project, null, 'open', null, s.symptom, jsonb_build_object('batch', b.ref, 'kind', v_kind));
  return jsonb_build_object('service_id', s.id, 'ref', s.ref);
end $$;

create or replace function app.service_get(p_id uuid)
returns public.stock_services language plpgsql security definer set search_path = '' as $$
declare s public.stock_services;
begin
  select * into s from public.stock_services where id = p_id for update;
  if not found then perform app.fail('not_found', 'This item is unavailable.'); end if;
  return s;
end $$;

create or replace function app.op_service_review(p_actor uuid, p jsonb)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare s public.stock_services := app.service_get(app.j_uuid(p, 'service_id')); v_project uuid;
begin
  perform app.require_fields(p, 'review', 'warranty');
  select project_id into v_project from public.stock_locations where id = s.location_id;
  if not app.stock_engineer(p_actor, v_project) then perform app.fail('forbidden', 'An engineer decides between repair and replacement.'); end if;
  if s.state <> 'open' or p ->> 'review' not in ('repair', 'replace') then perform app.fail('invalid_transition', 'This case is not waiting for that decision.'); end if;
  if p ->> 'review' = 'replace' then perform app.require_fields(p, 'note'); end if;
  update public.stock_services set review = p ->> 'review', review_note = concat_ws(' ', 'Warranty: ' || btrim(p ->> 'warranty') || '.', app.j_text(p, 'note')), reviewed_by = p_actor,
    state = case when p ->> 'review' = 'replace' then 'closed' else state end, closed_at = case when p ->> 'review' = 'replace' then now() end where id = s.id;
  perform app.close_inbox('stock_service', s.id, 'review');
  if s.owner_id <> p_actor then perform app.notify(s.owner_id, 'action', case when p ->> 'review' = 'replace' then 'Not worth repairing. Propose its disposal' else 'Send the unit for repair' end, app.j_text(p, 'note'), 'stock_service', s.id, s.ref, 'handle', 'stock-service-next:' || s.id::text); end if;
  perform app.log_event(p_actor, 'S13.REVIEW', 'stock_service', s.id, s.ref, v_project, 'open', case when p ->> 'review' = 'replace' then 'closed' else 'open' end, null, app.j_text(p, 'note'), jsonb_build_object('review', p ->> 'review', 'warranty', p ->> 'warranty'));
  return jsonb_build_object('service_id', s.id);
end $$;

create or replace function app.op_service_send(p_actor uuid, p jsonb)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare s public.stock_services := app.service_get(app.j_uuid(p, 'service_id')); l public.stock_locations; v_from text;
begin
  perform app.require_fields(p, 'vendor', 'expected_on');
  l := app.stock_keeper(p_actor, s.location_id);
  if s.state <> 'open' then perform app.fail('invalid_transition', 'This unit is already away or settled.'); end if;
  if s.kind = 'repair' and s.review is distinct from 'repair' then perform app.fail('policy_hold', 'An engineer first decides between repair and replacement and checks the warranty.'); end if;
  if app.j_date(p, 'expected_on') < app.business_date() then perform app.fail('invalid_input', 'The expected return is in the past.'); end if;
  v_from := case when app.stock_balance(s.batch_id, 'quarantine', l.id) >= s.quantity then 'quarantine' when app.stock_balance(s.batch_id, 'accepted', l.id) >= s.quantity then 'accepted' end;
  if v_from is null then perform app.fail('policy_hold', 'The unit is not at ' || l.name || '. It must be returned there first.'); end if;
  perform app.stock_post(p_actor, s.batch_id, s.quantity, 'S13.SEND', v_from, l.id, null, 'repair', null, s.id, l.project_id, 'stock_service', s.id, null, null, btrim(p ->> 'vendor'));
  update public.stock_services set state = 'away', vendor = btrim(p ->> 'vendor'), expected_on = app.j_date(p, 'expected_on'), handled_by = p_actor where id = s.id;
  perform app.set_timer('stock_service', s.id, 'back', 'overdue', (app.j_date(p, 'expected_on')::timestamp + interval '32 hours') at time zone 'Africa/Addis_Ababa');
  perform app.log_event(p_actor, 'S13.SEND', 'stock_service', s.id, s.ref, l.project_id, 'open', 'away', null, p ->> 'vendor');
  return jsonb_build_object('service_id', s.id, 'state', 'away');
end $$;

create or replace function app.op_service_back(p_actor uuid, p jsonb)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare s public.stock_services := app.service_get(app.j_uuid(p, 'service_id')); l public.stock_locations; v_who uuid;
begin
  perform app.require_fields(p, 'work_done');
  l := app.stock_keeper(p_actor, coalesce(app.j_uuid(p, 'location_id'), s.location_id));
  if s.state not in ('open', 'away') then perform app.fail('invalid_transition', 'This unit is not away for service.'); end if;
  if s.state = 'away' then
    perform app.stock_post(p_actor, s.batch_id, s.quantity, 'S13.BACK', 'repair', null, s.id, 'quarantine', l.id, null, l.project_id, 'stock_service', s.id, null, null, btrim(p ->> 'work_done'));
  else
    if s.kind = 'repair' and s.review is distinct from 'repair' then perform app.fail('policy_hold', 'An engineer first decides between repair and replacement and checks the warranty.'); end if;
    if app.stock_balance(s.batch_id, 'accepted', l.id) + app.stock_balance(s.batch_id, 'quarantine', l.id) < s.quantity then perform app.fail('policy_hold', 'The unit is not at ' || l.name || '. It must be returned there first.'); end if;
    if app.stock_balance(s.batch_id, 'quarantine', l.id) < s.quantity then
      perform app.stock_post(p_actor, s.batch_id, s.quantity, 'S13', 'accepted', l.id, null, 'quarantine', l.id, null, l.project_id, 'stock_service', s.id, null, null, 'Waiting for the return test');
    end if;
  end if;
  update public.stock_services set state = 'back', location_id = l.id, work_done = btrim(p ->> 'work_done'), fee_reference = coalesce(app.j_text(p, 'fee_reference'), fee_reference), handled_by = p_actor where id = s.id;
  perform app.cancel_timers('stock_service', s.id); perform app.close_inbox('stock_service', s.id, 'handle');
  for v_who in select y from app.people_with_role('ENG', l.project_id) y where y <> p_actor loop
    perform app.notify(v_who, 'action', 'Test a unit before it is used again', p ->> 'work_done', 'stock_service', s.id, s.ref, 'test', 'stock-test:' || s.id::text || ':' || s.attempts || ':' || v_who::text);
  end loop;
  perform app.log_event(p_actor, 'S13.BACK', 'stock_service', s.id, s.ref, l.project_id, s.state, 'back', null, p ->> 'work_done', jsonb_build_object('fee_reference', p ->> 'fee_reference'));
  return jsonb_build_object('service_id', s.id, 'state', 'back');
end $$;

create or replace function app.op_service_verify(p_actor uuid, p jsonb)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare s public.stock_services := app.service_get(app.j_uuid(p, 'service_id')); l public.stock_locations; b public.stock_batches; c public.stock_schedules; v_doc uuid := app.j_uuid(p, 'document_id'); v_ok boolean := p ->> 'outcome' = 'pass'; v_why text; v_total numeric;
begin
  perform app.require_fields(p, 'outcome', 'test_result');
  if p ->> 'outcome' not in ('pass', 'fail') then perform app.fail('invalid_input', 'Choose passed or failed.'); end if;
  select * into l from public.stock_locations where id = s.location_id; select * into b from public.stock_batches where id = s.batch_id for update;
  if not (app.stock_engineer(p_actor, l.project_id) or app.stock_role(p_actor, 'REV', l.project_id)) then perform app.fail('forbidden', 'An engineer or a reviewer releases the unit.'); end if;
  if s.state <> 'back' then perform app.fail('invalid_transition', 'The unit is tested after it comes back from service.'); end if;
  if s.handled_by = p_actor then perform app.fail('authority_conflict', 'You handled this service. Someone else tests the result.'); end if;
  perform app.stock_evidence(p_actor, v_doc, case when v_ok then 'Attach the test record or certificate.' end);
  perform app.stock_link(p_actor, v_doc, 'stock_batch', b.id);
  if not v_ok then
    update public.stock_services set state = 'open', attempts = attempts + 1, test_result = btrim(p ->> 'test_result') where id = s.id;
    perform app.notify(s.owner_id, 'action', 'The return test failed. The unit stays on hold', p ->> 'test_result', 'stock_service', s.id, s.ref, 'handle', 'stock-test-failed:' || s.id::text || ':' || s.attempts);
  else
    if s.kind = 'calibration' then
      perform app.require_fields(p, 'calibrated_until');
      if app.j_date(p, 'calibrated_until') <= app.business_date() then perform app.fail('invalid_input', 'The certificate has already ended.'); end if;
      update public.stock_batches set calibrated_until = app.j_date(p, 'calibrated_until') where id = b.id returning * into b;
    end if;
    update public.stock_services set state = 'closed', attempts = attempts + 1, test_result = btrim(p ->> 'test_result'), verified_by = p_actor, closed_at = now() where id = s.id;
    update public.stock_cases set state = 'closed', resolution = 'Repaired and tested under ' || s.ref, closed_by = p_actor, closed_at = now() where batch_id = b.id and kind = 'damage' and state = 'open';
    if s.schedule_id is not null then
      select total into v_total from public.stock_readings where batch_id = b.id order by recorded_at desc, id desc limit 1;
      update public.stock_schedules set last_done_on = app.business_date(), next_on = case when kind = 'calibration' and s.kind = 'calibration' then b.calibrated_until when every_days is not null then app.business_date() + every_days end,
        next_reading = case when every_reading is not null then coalesce(v_total, 0) + every_reading end, is_active = (every_days is not null or every_reading is not null or kind = 'calibration') where id = s.schedule_id returning * into c;
      perform app.schedule_timer(c);
    end if;
    -- it is usable again only when nothing else holds it
    v_why := app.stock_hold_reason(b, coalesce(l.project_id, b.for_project_id), false);
    if v_why is null and exists (select 1 from public.stock_cases where batch_id = b.id and state = 'open' and kind = 'missing_part') then v_why := 'A part is still missing'; end if;
    if v_why is null and app.stock_balance(b.id, 'quarantine', l.id) >= s.quantity then
      perform app.stock_post(p_actor, b.id, s.quantity, 'S13', 'quarantine', l.id, null, 'accepted', l.id, null, l.project_id, 'stock_service', s.id, null, v_doc, btrim(p ->> 'test_result'));
      update public.stock_batches set condition = 'Serviceable' where id = b.id;
    end if;
    perform app.close_inbox('stock_service', s.id);
    perform app.notify(s.requested_by, 'info', case when v_why is null then 'The unit is ready for use' else 'The unit passed its test but stays on hold' end, coalesce(v_why, p ->> 'test_result'), 'stock_service', s.id, s.ref, 'done', 'stock-service-done:' || s.id::text);
  end if;
  perform app.close_inbox('stock_service', s.id, 'test');
  perform app.log_event(p_actor, 'S13', 'stock_service', s.id, s.ref, l.project_id, 'back', case when v_ok then 'closed' else 'open' end, null, p ->> 'test_result', jsonb_build_object('passed', v_ok, 'still_held', v_why));
  return jsonb_build_object('service_id', s.id, 'passed', v_ok, 'released', v_ok and v_why is null, 'held_by', v_why);
end $$;

create or replace function app.op_service_cancel(p_actor uuid, p jsonb)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare s public.stock_services := app.service_get(app.j_uuid(p, 'service_id'));
begin
  perform app.require_fields(p, 'reason');
  if not (app.stock_engineer(p_actor, (select project_id from public.stock_locations where id = s.location_id))) then perform app.fail('forbidden', 'An engineer confirms that no service is needed.'); end if;
  if s.state <> 'open' then perform app.fail('invalid_transition', 'The unit is away or already settled.'); end if;
  if s.schedule_id is not null then perform app.fail('policy_hold', 'This service is due by its instructions. End the schedule with a reason if it no longer applies.'); end if;
  update public.stock_services set state = 'cancelled', closed_at = now(), test_result = btrim(p ->> 'reason'), verified_by = p_actor where id = s.id;
  perform app.close_inbox('stock_service', s.id);
  perform app.log_event(p_actor, 'S13.CANCEL', 'stock_service', s.id, s.ref, null, 'open', 'cancelled', null, p ->> 'reason');
  return jsonb_build_object('service_id', s.id);
end $$;

-- The separate clocks of a unit
create or replace function app.schedule_timer(c public.stock_schedules)
returns void language plpgsql security definer set search_path = '' as $$
begin
  perform app.cancel_timers('stock_schedule', c.id);
  if c.is_active and c.next_on is not null then
    perform app.set_timer('stock_schedule', c.id, 'due', 'remind', greatest(((c.next_on - app.policy_int('stock.service_notice_days', 14))::timestamp + interval '8 hours') at time zone 'Africa/Addis_Ababa', now()));
  end if;
end $$;

create or replace function app.op_schedule_save(p_actor uuid, p jsonb)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare c public.stock_schedules; b public.stock_batches; v_rev uuid; v_total numeric;
begin
  perform app.require_fields(p, 'batch_id', 'kind', 'title', 'document_id', 'owner_id');
  select * into b from public.stock_batches where id = app.j_uuid(p, 'batch_id');
  if not found then perform app.fail('not_found', 'This item is unavailable.'); end if;
  if not app.stock_role(p_actor, 'ENG') and not app.is_authority_holder(p_actor, 'TEC') then perform app.fail('forbidden', 'An engineer enters service and life dates from the source document.'); end if;
  v_rev := app.stock_evidence(p_actor, app.j_uuid(p, 'document_id'), 'Attach the source: data sheet, certificate or agreement. An unknown value stays unknown.');
  if p ->> 'kind' not in ('service', 'calibration', 'warranty', 'client', 'life') then perform app.fail('invalid_input', 'Choose what the date is for.'); end if;
  if app.j_date(p, 'next_on') is null and app.j_num(p, 'next_reading') is null then perform app.fail('missing_fields', 'Enter the date, or the meter reading, stated in the source.'); end if;
  if app.j_num(p, 'next_reading') is not null and app.j_text(p, 'reading_unit') is null then perform app.fail('missing_fields', 'State the unit of the reading.'); end if;
  insert into public.stock_schedules (batch_id, kind, title, every_days, every_reading, reading_unit, next_on, next_reading, document_id, revision_id, source_page, owner_id, created_by)
  values (b.id, p ->> 'kind', btrim(p ->> 'title'), app.j_num(p, 'every_days')::int, app.j_num(p, 'every_reading'), app.j_text(p, 'reading_unit'), app.j_date(p, 'next_on'), app.j_num(p, 'next_reading'), app.j_uuid(p, 'document_id'), v_rev, app.j_text(p, 'source_page'),
    app.eng_person(app.j_uuid(p, 'owner_id'), 'responsible person'), p_actor) returning * into c;
  if c.kind = 'calibration' and c.next_on is not null then update public.stock_batches set calibrated_until = c.next_on where id = b.id; end if;
  perform app.stock_link(p_actor, c.document_id, 'stock_batch', b.id);
  perform app.schedule_timer(c);
  select total into v_total from public.stock_readings where batch_id = b.id order by recorded_at desc, id desc limit 1;
  if v_total >= c.next_reading then perform app.schedule_due(c.id); end if;
  perform app.log_event(p_actor, 'S13.SCHEDULE', 'stock_batch', b.id, b.ref, null, null, null, null, null, jsonb_build_object('kind', c.kind, 'title', c.title, 'next_on', c.next_on, 'next_reading', c.next_reading));
  return jsonb_build_object('schedule_id', c.id);
end $$;

create or replace function app.op_schedule_end(p_actor uuid, p jsonb)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare c public.stock_schedules; b public.stock_batches;
begin
  perform app.require_fields(p, 'schedule_id', 'reason');
  if not app.stock_role(p_actor, 'ENG') and not app.is_authority_holder(p_actor, 'TEC') then perform app.fail('forbidden', 'An engineer ends a schedule.'); end if;
  update public.stock_schedules set is_active = false where id = app.j_uuid(p, 'schedule_id') and is_active returning * into c;
  if c.id is null then perform app.fail('not_found', 'This item is unavailable.'); end if;
  select * into b from public.stock_batches where id = c.batch_id;
  update public.stock_services set state = 'cancelled', closed_at = now(), test_result = btrim(p ->> 'reason'), verified_by = p_actor where schedule_id = c.id and state = 'open';
  perform app.cancel_timers('stock_schedule', c.id); perform app.close_inbox('stock_batch', b.id, 'schedule:' || c.id::text);
  perform app.log_event(p_actor, 'S13.SCHEDULE_END', 'stock_batch', b.id, b.ref, null, null, null, null, p ->> 'reason', jsonb_build_object('title', c.title));
  return jsonb_build_object('schedule_id', c.id);
end $$;

-- One service case for each due occurrence. The original due date stays when it runs late.
create or replace function app.schedule_due(p_schedule uuid)
returns void language plpgsql security definer set search_path = '' as $$
declare c public.stock_schedules; b public.stock_batches; i public.stock_items; x public.stock_balances; v_loc uuid; s public.stock_services; v_due date;
begin
  select * into c from public.stock_schedules where id = p_schedule for update;
  if not found or not c.is_active then return; end if;
  select * into b from public.stock_batches where id = c.batch_id; select * into i from public.stock_items where id = b.item_id;
  x := app.batch_position(b.id);
  if x.id is null then return; end if;                                   -- no longer held
  v_due := coalesce(c.next_on, app.business_date());
  if c.kind in ('service', 'calibration') then
    if exists (select 1 from public.stock_services where schedule_id = c.id and state in ('open', 'away', 'back')) then return; end if;
    v_loc := coalesce(x.location_id, (select location_id from public.stock_issues where id = x.link_id), (select location_id from public.stock_services where id = x.link_id), (select to_location_id from public.stock_transfers where id = x.link_id));
    insert into public.stock_services (ref, batch_id, kind, symptom, schedule_id, due_on, location_id, owner_id, requested_by)
    values (app.next_ref('stock_service', 'LC-SRV', 5), b.id, c.kind, c.title, c.id, v_due, v_loc, c.owner_id, c.created_by) on conflict do nothing returning * into s;
    if s.id is not null then perform app.notify(c.owner_id, 'action', case c.kind when 'calibration' then 'Calibration is due' else 'Service is due' end, i.name || ' (' || b.ref || '): ' || c.title, 'stock_service', s.id, s.ref, 'handle', 'stock-due:' || c.id::text || ':' || v_due::text, v_due::timestamptz); end if;
  else
    perform app.notify(c.owner_id, 'action', case c.kind when 'warranty' then 'A supplier warranty is about to end' when 'client' then 'A duty to the client is due' else 'Review the operating life. This alone does not retire the unit' end,
      i.name || ' (' || b.ref || '): ' || c.title, 'stock_batch', b.id, b.ref, 'schedule:' || c.id::text, 'stock-due:' || c.id::text || ':' || v_due::text, v_due::timestamptz);
  end if;
end $$;

create or replace function app.op_reading_record(p_actor uuid, p jsonb)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare b public.stock_batches; x public.stock_balances; o public.stock_readings; v numeric := app.j_num(p, 'reading'); v_reset boolean := app.j_bool(p, 'is_reset', false); v_total numeric; c record; v_on date := coalesce(app.j_date(p, 'read_on'), app.business_date());
begin
  perform app.require_fields(p, 'batch_id', 'reading', 'unit');
  select * into b from public.stock_batches where id = app.j_uuid(p, 'batch_id') for update;
  if not found then perform app.fail('not_found', 'This item is unavailable.'); end if;
  x := app.batch_position(b.id);
  if not (coalesce(app.stock_keeps(p_actor, x.location_id), false) or app.stock_role(p_actor, 'ENG') or exists (select 1 from public.stock_issues where id = x.link_id and holder_id = p_actor)) then perform app.fail('forbidden', 'The holder, the custodian or an engineer records a reading.'); end if;
  select * into o from public.stock_readings where batch_id = b.id order by recorded_at desc, id desc limit 1;
  if v < 0 or v_on > app.business_date() then perform app.fail('invalid_input', 'Check the reading and its date.'); end if;
  if o.id is not null then
    if o.unit <> btrim(p ->> 'unit') then perform app.fail('invalid_input', 'This meter is read in ' || o.unit || '.'); end if;
    if v_on < o.read_on then perform app.fail('invalid_input', 'A later reading from ' || to_char(o.read_on, 'DD Mon YYYY') || ' exists.'); end if;
    if v < o.reading and not v_reset then perform app.fail('policy_hold', 'The last reading was ' || app.num_text(o.reading) || '. A lower one is only possible after a recorded reset or meter change.'); end if;
  end if;
  if v_reset then perform app.require_fields(p, 'reason'); end if;
  v_total := case when o.id is null then v when v_reset then o.total + greatest(v - coalesce(app.j_num(p, 'reset_from'), 0), 0) else o.total + v - o.reading end;
  insert into public.stock_readings (batch_id, read_on, reading, total, unit, is_reset, reason, recorded_by) values (b.id, v_on, v, v_total, btrim(p ->> 'unit'), v_reset, app.j_text(p, 'reason'), p_actor);
  for c in select id from public.stock_schedules where batch_id = b.id and is_active and next_reading <= v_total loop perform app.schedule_due(c.id); end loop;
  perform app.log_event(p_actor, 'S13.READING', 'stock_batch', b.id, b.ref, null, null, null, null, app.j_text(p, 'reason'), jsonb_build_object('reading', v, 'total', v_total, 'reset', v_reset));
  return jsonb_build_object('batch_id', b.id, 'total', v_total);
end $$;

-- ---------------------------------------------------------------------------------------------
-- S02, S03 and S11 Counts and corrections
-- ---------------------------------------------------------------------------------------------
create or replace function app.count_get(p_id uuid, p_live boolean default true)
returns public.stock_counts language plpgsql security definer set search_path = '' as $$
declare c public.stock_counts;
begin
  select * into c from public.stock_counts where id = p_id for update;
  if not found then perform app.fail('not_found', 'This item is unavailable.'); end if;
  if p_live and c.state = 'closed' then perform app.fail('invalid_transition', 'This count is closed.'); end if;
  return c;
end $$;

create or replace function app.op_count_create(p_actor uuid, p jsonb)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare c public.stock_counts; v_owner uuid := coalesce(app.j_uuid(p, 'owner_id'), p_actor);
begin
  perform app.require_fields(p, 'kind', 'name', 'cutoff_at', 'due_on', 'reviewer_id');
  if p ->> 'kind' not in ('opening', 'cycle') then perform app.fail('invalid_input', 'Choose an opening count or a stocktake.'); end if;
  if not (app.person_has_role(p_actor, 'MGT') or (p ->> 'kind' = 'cycle' and (app.stock_role(p_actor, 'STORE') or app.stock_role(p_actor, 'REV')))) then perform app.fail('forbidden', 'Management starts an opening count. A custodian or a reviewer can start a stocktake.'); end if;
  if not app.stock_role(v_owner, 'STORE') then perform app.fail('invalid_input', 'The person in charge must hold the custodian role.'); end if;
  if not app.stock_role(app.j_uuid(p, 'reviewer_id'), 'REV') then perform app.fail('invalid_input', 'The independent checker must hold the reviewer role.'); end if;
  if v_owner = app.j_uuid(p, 'reviewer_id') then perform app.fail('invalid_input', 'The checker must be a different person.'); end if;
  if app.j_date(p, 'due_on') < app.business_date() then perform app.fail('invalid_input', 'The end date is in the past.'); end if;
  insert into public.stock_counts (ref, kind, name, cutoff_at, due_on, owner_id, reviewer_id, created_by)
  values (app.next_ref('stock_count', 'LC-CNT', 4), p ->> 'kind', btrim(p ->> 'name'), app.j_ts(p, 'cutoff_at'), app.j_date(p, 'due_on'), v_owner, app.j_uuid(p, 'reviewer_id'), p_actor) returning * into c;
  if v_owner <> p_actor then perform app.notify(v_owner, 'action', 'You run a stock count', c.name, 'stock_count', c.id, c.ref, 'run', 'stock-count:' || c.id::text, c.due_on::timestamptz); end if;
  perform app.log_event(p_actor, 'S02.CREATE', 'stock_count', c.id, c.ref, null, null, 'open', null, null, jsonb_build_object('cutoff', c.cutoff_at));
  return jsonb_build_object('count_id', c.id, 'ref', c.ref);
end $$;

create or replace function app.op_count_zone(p_actor uuid, p jsonb)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare c public.stock_counts := app.count_get(app.j_uuid(p, 'count_id')); l public.stock_locations; v_who uuid := app.j_uuid(p, 'counter_id'); z public.stock_count_zones;
begin
  perform app.require_fields(p, 'location_id', 'name', 'counter_id');
  if not coalesce(p_actor in (c.owner_id, c.created_by), false) then perform app.fail('forbidden', 'The person in charge of the count assigns the zones.'); end if;
  select * into l from public.stock_locations where id = app.j_uuid(p, 'location_id') and is_active;
  if not found then perform app.fail('invalid_input', 'Choose a registered place.'); end if;
  if not (app.stock_role(v_who, 'STORE') or app.stock_role(v_who, 'ENG')) then perform app.fail('invalid_input', 'A custodian or an engineer counts.'); end if;
  if v_who = c.reviewer_id then perform app.fail('invalid_input', 'The independent checker cannot be the first counter.'); end if;
  insert into public.stock_count_zones (count_id, location_id, name, counter_id) values (c.id, l.id, btrim(p ->> 'name'), v_who) on conflict (count_id, location_id, name) do nothing returning * into z;
  if z.id is null then perform app.fail('duplicate', 'This zone is already on the list.'); end if;
  perform app.notify(v_who, 'action', 'Count a stock zone', l.name || ', ' || z.name, 'stock_count', c.id, c.ref, 'zone:' || z.id::text, 'stock-zone:' || z.id::text, c.due_on::timestamptz);
  perform app.log_event(p_actor, 'S02.ZONE', 'stock_count', c.id, c.ref, l.project_id, null, null, null, null, jsonb_build_object('place', l.ref, 'zone', z.name, 'counter_id', v_who));
  return jsonb_build_object('zone_id', z.id);
end $$;

-- Two sightings of one serial number are both kept. Neither can be posted until a person decides.
create or replace function app.count_conflicts(p_line uuid)
returns text language sql stable security definer set search_path = '' as $$
  select string_agg(t, '. ') from public.stock_count_lines n join public.stock_count_zones z on z.id = n.zone_id, lateral (
    select 'Also counted at ' || l.name || ' (' || o.ref || ')' t from public.stock_count_lines o join public.stock_count_zones oz on oz.id = o.zone_id join public.stock_locations l on l.id = oz.location_id join public.stock_counts oc on oc.id = o.count_id
     where o.id <> n.id and o.state <> 'excluded' and oc.state = 'open' and o.serial is not null and lower(o.serial) = lower(n.serial) and o.quantity > 0 and n.quantity > 0 and (o.item_id is null or n.item_id is null or o.item_id = n.item_id)
    union all
    select 'Already registered as ' || b.ref from public.stock_batches b where n.batch_id is null and n.serial is not null and lower(b.serial) = lower(n.serial) and (n.item_id is null or b.item_id = n.item_id) and n.state <> 'posted'
    union all
    select b.ref || ' is recorded somewhere else' from public.stock_batches b join public.stock_items i on i.id = b.item_id where b.id = n.batch_id and i.tracking = 'serial' and n.quantity > 0
      and app.stock_place_at(b.id, z.location_id, n.observed_at) = 0 and exists (select 1 from public.stock_balances where batch_id = b.id and quantity > 0)) y where n.id = p_line
$$;

create or replace function app.op_count_line(p_actor uuid, p jsonb)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare z public.stock_count_zones; c public.stock_counts; b public.stock_batches; i public.stock_items; n public.stock_count_lines; l public.stock_locations; v_qty numeric := app.j_num(p, 'quantity'); v_owner text := coalesce(app.j_text(p, 'owner_kind'), 'unknown'); v_at timestamptz := coalesce(app.j_ts(p, 'observed_at'), now()); v text; o record; v_doc uuid := app.j_uuid(p, 'document_id');
begin
  perform app.require_fields(p, 'zone_id', 'condition');
  select * into z from public.stock_count_zones where id = app.j_uuid(p, 'zone_id') for update;
  if not found then perform app.fail('not_found', 'This item is unavailable.'); end if;
  c := app.count_get(z.count_id); select * into l from public.stock_locations where id = z.location_id;
  if z.counter_id is distinct from p_actor then perform app.fail('forbidden', app.person_name(z.counter_id) || ' counts this zone.'); end if;
  if z.state <> 'assigned' then perform app.fail('invalid_transition', 'This zone was already declared finished.'); end if;
  if v_qty is null then perform app.fail('missing_fields', 'Enter the number you counted. An empty field is not a zero.'); end if;
  if v_qty = 0 and not app.j_bool(p, 'confirm_zero', false) then perform app.fail('missing_fields', 'Confirm that you looked and found none.'); end if;
  if v_at > now() + interval '1 minute' then perform app.fail('invalid_input', 'The count cannot be in the future.'); end if;
  if app.j_uuid(p, 'batch_id') is not null then
    if c.kind = 'opening' then perform app.fail('policy_hold', 'This tag is already on the books. Count it in a stocktake, not in the opening count.'); end if;
    select * into b from public.stock_batches where id = app.j_uuid(p, 'batch_id'); select * into i from public.stock_items where id = b.item_id; v_owner := b.owner_kind;
    if b.id is null then perform app.fail('invalid_input', 'Choose a registered unit.'); end if;
  else
    select * into i from public.stock_items where id = app.j_uuid(p, 'item_id');
    if i.id is null and app.j_text(p, 'description') is null then perform app.fail('missing_fields', 'Choose the item, or describe what you see.'); end if;
  end if;
  if i.id is not null and v_qty > 0 then perform app.stock_check_quantity(i, v_qty); end if;
  if i.tracking = 'serial' and b.id is null then
    if v_qty <> 1 then perform app.fail('invalid_input', 'Record each serial-numbered unit on its own.'); end if;
    if app.j_text(p, 'serial') is null and app.j_text(p, 'no_serial_reason') is null then perform app.fail('missing_fields', 'Enter the serial number from the nameplate, or say why it cannot be read.'); end if;
  end if;
  if v_owner not in ('company', 'client', 'lessor', 'supplier', 'unknown') then perform app.fail('invalid_input', 'Choose the owner.'); end if;
  if b.id is null and v_owner in ('client', 'lessor', 'supplier') and app.j_text(p, 'owner_name') is null then perform app.fail('missing_fields', 'Name the owner of the goods.'); end if;
  if p ->> 'condition' not in ('serviceable', 'restricted', 'damaged', 'unknown', 'unconfirmed') then perform app.fail('invalid_input', 'Choose the condition.'); end if;
  if p ->> 'condition' in ('restricted', 'damaged') then perform app.require_fields(p, 'note'); end if;
  perform app.stock_evidence(p_actor, v_doc);
  if b.id is not null and exists (select 1 from public.stock_count_lines where zone_id = z.id and batch_id = b.id and state <> 'excluded') then perform app.fail('duplicate', b.ref || ' was already counted in this zone.'); end if;
  insert into public.stock_count_lines (ref, count_id, zone_id, batch_id, item_id, description, serial, no_serial_reason, lot_no, expires_on, quantity, observed_at, owner_kind, owner_name, for_project_id, condition, holder_id, bin, note, document_id, counted_by)
  values (app.next_ref('stock_line', 'LC-OBS', 6), c.id, z.id, b.id, i.id, coalesce(app.j_text(p, 'description'), i.name), coalesce(app.j_text(p, 'serial'), b.serial), app.j_text(p, 'no_serial_reason'), coalesce(app.j_text(p, 'lot_no'), b.lot_no), app.j_date(p, 'expires_on'), v_qty, v_at,
    v_owner, coalesce(app.j_text(p, 'owner_name'), b.owner_name), app.j_uuid(p, 'for_project_id'), p ->> 'condition', app.j_uuid(p, 'holder_id'), app.j_text(p, 'bin'), app.j_text(p, 'note'), v_doc, p_actor) returning * into n;
  v := app.count_conflicts(n.id);
  if v is not null then
    update public.stock_count_lines set conflict = v where id = n.id;
    for o in select x.id from public.stock_count_lines x join public.stock_counts xc on xc.id = x.count_id where xc.state = 'open' and x.id <> n.id and x.state <> 'excluded' and lower(x.serial) = lower(n.serial) loop
      update public.stock_count_lines set conflict = app.count_conflicts(o.id) where id = o.id and state = 'open';
    end loop;
    perform app.stock_open_case(p_actor, 'conflict', 'Serial ' || coalesce(n.serial, '') || ' was seen in two places', v, coalesce(b.id, (select id from public.stock_batches where lower(serial) = lower(n.serial) limit 1)), z.location_id, n.id, l.project_id, 1, c.owner_id);
  end if;
  perform app.log_event(p_actor, 'S02', 'stock_count', c.id, c.ref, l.project_id, null, null, null, null, jsonb_build_object('line', n.ref, 'conflict', v));
  return jsonb_build_object('line_id', n.id, 'ref', n.ref, 'conflict', v);
end $$;

create or replace function app.count_line_get(p_id uuid)
returns public.stock_count_lines language plpgsql security definer set search_path = '' as $$
declare n public.stock_count_lines;
begin
  select * into n from public.stock_count_lines where id = p_id for update;
  if not found then perform app.fail('not_found', 'This item is unavailable.'); end if;
  if n.state <> 'open' then perform app.fail('invalid_transition', case n.state when 'posted' then 'This line is posted. A later correction is a separate adjustment.' when 'review' then 'This line is with the reviewers.' else 'This line was set aside.' end); end if;
  return n;
end $$;

-- An untagged object is matched to the catalogue before it can be opened.
create or replace function app.op_count_identify(p_actor uuid, p jsonb)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare n public.stock_count_lines := app.count_line_get(app.j_uuid(p, 'line_id')); c public.stock_counts := app.count_get(n.count_id); i public.stock_items;
begin
  perform app.require_fields(p, 'item_id');
  if not coalesce(p_actor in (c.owner_id, n.counted_by), false) and not app.stock_role(p_actor, 'ENG') then perform app.fail('forbidden', 'The counter, the person in charge or an engineer identifies the item.'); end if;
  if n.batch_id is not null then perform app.fail('invalid_transition', 'This line is a registered unit.'); end if;
  select * into i from public.stock_items where id = app.j_uuid(p, 'item_id') and state <> 'retired';
  if not found then perform app.fail('invalid_input', 'Choose an item in use.'); end if;
  if i.tracking = 'serial' and n.quantity <> 1 then perform app.fail('invalid_input', 'Record each serial-numbered unit on its own.'); end if;
  if i.tracking = 'serial' and coalesce(app.j_text(p, 'serial'), n.serial, n.no_serial_reason, app.j_text(p, 'no_serial_reason')) is null then perform app.fail('missing_fields', 'Enter the serial number, or say why it cannot be read.'); end if;
  update public.stock_count_lines set item_id = i.id, serial = coalesce(serial, app.j_text(p, 'serial')), no_serial_reason = coalesce(no_serial_reason, app.j_text(p, 'no_serial_reason')) where id = n.id;
  update public.stock_count_lines set conflict = app.count_conflicts(id) where id = n.id;
  perform app.log_event(p_actor, 'S02.IDENTIFY', 'stock_count', c.id, c.ref, null, null, null, null, null, jsonb_build_object('line', n.ref, 'item', i.ref));
  return jsonb_build_object('line_id', n.id);
end $$;

create or replace function app.op_count_moved(p_actor uuid, p jsonb)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare n public.stock_count_lines := app.count_line_get(app.j_uuid(p, 'line_id')); c public.stock_counts := app.count_get(n.count_id); v_at timestamptz := app.j_ts(p, 'moved_at');
begin
  perform app.require_fields(p, 'direction', 'quantity', 'moved_at', 'note');
  if not coalesce(p_actor in (c.owner_id, n.counted_by), false) then perform app.fail('forbidden', 'The counter or the person in charge logs a movement.'); end if;
  if c.kind <> 'opening' then perform app.fail('invalid_transition', 'Record the real issue or transfer. The stocktake follows the recorded movements.'); end if;
  if p ->> 'direction' not in ('out', 'in') or coalesce(app.j_num(p, 'quantity'), 0) <= 0 then perform app.fail('invalid_input', 'State what went in or out and how many.'); end if;
  if v_at <= least(c.cutoff_at, n.observed_at) or v_at > greatest(c.cutoff_at, n.observed_at) then perform app.fail('invalid_input', 'Only movements between the cutoff and the count change the result.'); end if;
  if p ->> 'direction' = 'out' then perform app.eng_person(app.j_uuid(p, 'holder_id'), 'person who took it'); end if;
  insert into public.stock_count_moves (line_id, direction, quantity, moved_at, holder_id, project_id, note, recorded_by) values (n.id, p ->> 'direction', app.j_num(p, 'quantity'), v_at, app.j_uuid(p, 'holder_id'), app.j_uuid(p, 'project_id'), btrim(p ->> 'note'), p_actor);
  perform app.log_event(p_actor, 'S02.MOVEMENT', 'stock_count', c.id, c.ref, null, null, null, null, p ->> 'note', jsonb_build_object('line', n.ref, 'direction', p ->> 'direction', 'quantity', app.j_num(p, 'quantity')));
  return jsonb_build_object('line_id', n.id, 'at_cutoff', app.line_at_cutoff(n.id));
end $$;

-- The verified count brought back to the cutoff.
create or replace function app.line_at_cutoff(p_line uuid)
returns numeric language sql stable security definer set search_path = '' as $$
  select coalesce(n.recount, n.quantity) + coalesce((select sum(case when (m.direction = 'out') = (n.observed_at > c.cutoff_at) then m.quantity else -m.quantity end) from public.stock_count_moves m where m.line_id = n.id), 0)
    from public.stock_count_lines n join public.stock_counts c on c.id = n.count_id where n.id = p_line
$$;

create or replace function app.op_count_declare(p_actor uuid, p jsonb)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare z public.stock_count_zones; c public.stock_counts; v_n int; v text := p ->> 'state';
begin
  perform app.require_fields(p, 'zone_id', 'state');
  select * into z from public.stock_count_zones where id = app.j_uuid(p, 'zone_id') for update;
  if not found then perform app.fail('not_found', 'This item is unavailable.'); end if;
  c := app.count_get(z.count_id);
  if p_actor <> z.counter_id then perform app.fail('forbidden', app.person_name(z.counter_id) || ' declares this zone.'); end if;
  if z.state <> 'assigned' and not (z.state = 'inaccessible' and v <> 'inaccessible') then perform app.fail('invalid_transition', 'This zone was already declared.'); end if;
  select count(*) into v_n from public.stock_count_lines where zone_id = z.id and state <> 'excluded';
  if v = 'counted' and v_n = 0 then perform app.fail('policy_hold', 'Nothing was recorded here. Declare it empty only if you looked and it is.');
  elsif v = 'empty' and v_n > 0 then perform app.fail('policy_hold', 'Goods were recorded in this zone.');
  elsif v = 'inaccessible' then perform app.require_fields(p, 'note');
  elsif v = 'assigned' and z.state = 'inaccessible' then null;
  elsif v not in ('counted', 'empty') then perform app.fail('invalid_input', 'Choose counted, empty or not accessible.'); end if;
  update public.stock_count_zones set state = v, note = app.j_text(p, 'note'), declared_at = now() where id = z.id;
  perform app.close_inbox('stock_count', c.id, 'zone:' || z.id::text);
  if v <> 'assigned' and c.owner_id <> p_actor then perform app.notify(c.owner_id, 'info', 'A zone was declared', z.name, 'stock_count', c.id, c.ref, 'declared', 'stock-declared:' || z.id::text || ':' || v); end if;
  perform app.log_event(p_actor, 'S02.DECLARE', 'stock_count', c.id, c.ref, null, z.state, v, null, app.j_text(p, 'note'), jsonb_build_object('zone', z.name));
  return jsonb_build_object('zone_id', z.id, 'state', v);
end $$;

create or replace function app.op_count_recount(p_actor uuid, p jsonb)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare n public.stock_count_lines := app.count_line_get(app.j_uuid(p, 'line_id')); c public.stock_counts := app.count_get(n.count_id); i public.stock_items; v numeric := app.j_num(p, 'quantity');
begin
  perform app.require_fields(p, 'note');
  if v is null then perform app.fail('missing_fields', 'Enter the number you counted.'); end if;
  if p_actor = n.counted_by then perform app.fail('authority_conflict', 'You made the first count. Someone else counts again.'); end if;
  if not (p_actor = c.reviewer_id or app.stock_role(p_actor, 'REV') or app.stock_role(p_actor, 'STORE') or app.stock_role(p_actor, 'ENG')) then perform app.fail('forbidden', 'A reviewer or another counter counts again.'); end if;
  select * into i from public.stock_items where id = n.item_id;
  if v < 0 or (i.tracking = 'serial' and v > 1) or (i.whole_units and v <> trunc(v)) then perform app.fail('invalid_input', 'Check the number.'); end if;
  update public.stock_count_lines set recount = v, recount_by = p_actor, recount_at = now(), recount_note = btrim(p ->> 'note') where id = n.id;
  perform app.log_event(p_actor, 'S02.RECOUNT', 'stock_count', c.id, c.ref, null, null, null, null, p ->> 'note', jsonb_build_object('line', n.ref, 'first', n.quantity, 'second', v));
  return jsonb_build_object('line_id', n.id);
end $$;

create or replace function app.op_count_exclude(p_actor uuid, p jsonb)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare n public.stock_count_lines := app.count_line_get(app.j_uuid(p, 'line_id')); c public.stock_counts := app.count_get(n.count_id); o record;
begin
  perform app.require_fields(p, 'reason', 'follow_up_id', 'review_on');
  if not coalesce(p_actor in (c.owner_id, c.reviewer_id), false) then perform app.fail('forbidden', 'The person in charge or the independent checker sets a line aside.'); end if;
  update public.stock_count_lines set state = 'excluded', exclude_reason = btrim(p ->> 'reason'), follow_up_id = app.eng_person(app.j_uuid(p, 'follow_up_id'), 'person who follows it up'), review_on = app.j_date(p, 'review_on') where id = n.id;
  for o in select id from public.stock_count_lines where state = 'open' and conflict is not null and lower(serial) = lower(n.serial) loop update public.stock_count_lines set conflict = app.count_conflicts(o.id) where id = o.id; end loop;
  if app.j_uuid(p, 'follow_up_id') <> p_actor then perform app.notify(app.j_uuid(p, 'follow_up_id'), 'action', 'Settle a line left out of the count', n.description || ': ' || (p ->> 'reason'), 'stock_count', c.id, c.ref, 'line:' || n.id::text, 'stock-line:' || n.id::text, app.j_ts(p, 'review_on')); end if;
  perform app.log_event(p_actor, 'S02.EXCLUDE', 'stock_count', c.id, c.ref, null, 'open', 'excluded', null, p ->> 'reason', jsonb_build_object('line', n.ref));
  return jsonb_build_object('line_id', n.id);
end $$;

create or replace function app.op_count_submit(p_actor uuid, p jsonb)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare c public.stock_counts := app.count_get(app.j_uuid(p, 'count_id')); v_ids uuid[]; v_bad text; v_req uuid; n record;
begin
  if c.kind <> 'opening' then perform app.fail('invalid_transition', 'A stocktake is settled by adjustments, not by an opening.'); end if;
  if p_actor <> c.owner_id then perform app.fail('forbidden', app.person_name(c.owner_id) || ' submits this count.'); end if;
  if exists (select 1 from public.stock_count_lines where count_id = c.id and state = 'review') then perform app.fail('duplicate', 'A batch of this count is already waiting for its decision.'); end if;
  select coalesce(array_agg(x.id), '{}') into v_ids from public.stock_count_lines x join public.stock_count_zones z on z.id = x.zone_id where x.count_id = c.id and x.state = 'open' and z.state = 'counted' and x.conflict is null and x.item_id is not null;
  if v_ids = '{}' then perform app.fail('policy_hold', 'No line is ready. Finish the zones, match every object to an item and settle the conflicts.'); end if;
  for n in select x.*, i.name, z.location_id, i.needs_expiry, i.tracking from public.stock_count_lines x join public.stock_items i on i.id = x.item_id join public.stock_count_zones z on z.id = x.zone_id where x.id = any (v_ids) loop
    if app.line_at_cutoff(n.id) < 0 then v_bad := concat_ws(', ', v_bad, n.ref || ' is below zero at the cutoff'); end if;
    if n.tracking = 'lot' and n.lot_no is null then v_bad := concat_ws(', ', v_bad, n.ref || ' has no lot number'); end if;
    if n.needs_expiry and n.expires_on is null then v_bad := concat_ws(', ', v_bad, n.ref || ' has no expiry date'); end if;
    -- the same goods are never opened twice
    if n.tracking <> 'serial' and exists (select 1 from public.stock_moves m join public.stock_batches b on b.id = m.batch_id left join public.stock_count_lines ol on ol.id = m.source_id
        where m.to_location_id = n.location_id and b.item_id = n.item_id and b.lot_no is not distinct from n.lot_no and m.from_status in ('opening', 'supplier') and ol.count_id is distinct from c.id and m.occurred_at <= n.observed_at) then
      v_bad := concat_ws(', ', v_bad, n.ref || ': ' || n.name || ' is already on the books there. Use a stocktake');
    end if;
  end loop;
  if v_bad is not null then perform app.fail('policy_hold', 'Not ready: ' || v_bad || '.'); end if;
  update public.stock_count_lines set state = 'review' where id = any (v_ids);
  v_req := app.open_approval(p_actor, 'S03', 'stock_count', c.id, c.ref, 1, null, 'Opening stock: ' || c.name || ', ' || cardinality(v_ids) || ' line(s)', jsonb_build_object('line_ids', to_jsonb(v_ids)),
    jsonb_build_array(jsonb_build_object('requirement', 'REV', 'designated', c.reviewer_id, 'label', 'Physical count'), jsonb_build_object('requirement', 'ACC', 'label', 'Value status. Unknown cost stays unknown')),
    null, (select array_agg(distinct x.counted_by) from public.stock_count_lines x where x.id = any (v_ids)));
  return jsonb_build_object('count_id', c.id, 'request_id', v_req, 'lines', cardinality(v_ids));
end $$;

create or replace function app.count_apply(r public.approval_requests, p_actor uuid, p_outcome text, p_reason text)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare c public.stock_counts; n record; i public.stock_items; b public.stock_batches; m record; k public.stock_issues; v numeric; v_to text; v_n int := 0; v_who uuid; v_missing int := 0; v_open int := 0;
begin
  select * into c from public.stock_counts where id = r.subject_id for update;
  if p_outcome <> 'approve' then
    update public.stock_count_lines set state = 'open' where count_id = c.id and state = 'review';
    perform app.notify(c.owner_id, 'action', 'The opening count was returned', p_reason, 'stock_count', c.id, c.ref, 'run', 'stock-count-back:' || r.id::text);
    return jsonb_build_object('count_id', c.id);
  end if;
  for n in select x.*, z.location_id, l.project_id as place_project, l.name as place from public.stock_count_lines x join public.stock_count_zones z on z.id = x.zone_id join public.stock_locations l on l.id = z.location_id
            where x.count_id = c.id and x.state = 'review' order by x.ref for update of x loop
    select * into i from public.stock_items where id = n.item_id;
    v := app.line_at_cutoff(n.id);
    update public.stock_count_lines set state = 'posted' where id = n.id;
    v_n := v_n + 1;
    if v = 0 and not exists (select 1 from public.stock_count_moves where line_id = n.id) then continue; end if;       -- a confirmed zero opens nothing
    b := app.stock_new_batch(p_actor, i, 'opening', jsonb_build_object('serial', n.serial, 'no_serial_reason', n.no_serial_reason, 'lot_no', n.lot_no, 'expires_on', n.expires_on, 'owner_kind', n.owner_kind, 'owner_name', n.owner_name, 'for_project_id', n.for_project_id, 'condition', coalesce(n.note, n.condition), 'bin', n.bin));
    update public.stock_count_lines set batch_id = b.id where id = n.id;
    perform app.stock_link(n.counted_by, n.document_id, 'stock_batch', b.id);
    -- technical goods wait for an engineer. So does everything damaged, unconfirmed or of unknown ownership.
    v_to := case when n.condition = 'serviceable' and not i.technical and i.state = 'active' and n.owner_kind = 'company' and not i.needs_certificate then 'accepted' else 'quarantine' end;
    if v > 0 then
      if n.holder_id is not null then
        insert into public.stock_issues (ref, batch_id, location_id, quantity, purpose, project_id, holder_id, condition, note, issued_by, issued_at, received_quantity, received_at)
        values (app.next_ref('stock_issue', 'LC-ISS', 5), b.id, n.location_id, v, 'loan', coalesce(n.for_project_id, n.place_project), n.holder_id, n.condition, 'Held at the opening count ' || c.ref, r.requested_by, c.cutoff_at, v, n.observed_at) returning * into k;
        perform app.stock_post(p_actor, b.id, v, 'S03', 'opening', null, null, 'issued', null, k.id, k.project_id, 'stock_count_line', n.id, c.cutoff_at, n.document_id, n.ref);
        perform app.notify(n.holder_id, 'info', 'You are recorded as the holder of company goods', i.name, 'stock_issue', k.id, k.ref, 'held', 'stock-opening-held:' || k.id::text);
      else perform app.stock_post(p_actor, b.id, v, 'S03', 'opening', null, null, v_to, n.location_id, null, n.place_project, 'stock_count_line', n.id, c.cutoff_at, n.document_id, n.ref); end if;
      if v_to = 'quarantine' and n.holder_id is null then v_open := v_open + 1; end if;
    end if;
    -- what moved after the cutoff is replayed once, at the time it happened
    for m in select * from public.stock_count_moves where line_id = n.id and moved_at > c.cutoff_at order by moved_at, id loop
      if m.direction = 'in' then perform app.stock_post(p_actor, b.id, m.quantity, 'S03.REPLAY', 'found', null, null, v_to, n.location_id, null, n.place_project, 'stock_count_line', n.id, m.moved_at, null, m.note);
      else
        insert into public.stock_issues (ref, batch_id, location_id, quantity, purpose, project_id, holder_id, condition, note, issued_by, issued_at, received_quantity, received_at)
        values (app.next_ref('stock_issue', 'LC-ISS', 5), b.id, n.location_id, m.quantity, case when i.category in ('bulk', 'reel', 'consumable', 'component') then 'consumption' else 'loan' end, coalesce(m.project_id, n.place_project), m.holder_id, n.condition, m.note, m.recorded_by, m.moved_at, m.quantity, m.moved_at) returning * into k;
        perform app.stock_post(p_actor, b.id, m.quantity, 'S03.REPLAY', v_to, n.location_id, null, 'issued', null, k.id, k.project_id, 'stock_count_line', n.id, m.moved_at, null, m.note);
      end if;
    end loop;
    if b.owner_kind in ('company', 'unknown') then v_missing := v_missing + 1; end if;
  end loop;
  if v_missing > 0 then for v_who in select x from app.people_with_role('ACC') x loop
    perform app.notify(v_who, 'action', 'Find the cost of opened stock', v_missing || ' line(s) of ' || c.name || ' have no verified cost', 'stock_count', c.id, c.ref, 'value', 'stock-value:' || r.id::text || ':' || v_who::text);
  end loop; end if;
  if v_open > 0 then for v_who in select x from app.people_with_role('ENG') x loop
    perform app.notify(v_who, 'action', 'Check opened stock before it is used', v_open || ' line(s) of ' || c.name || ' are on hold', 'stock_count', c.id, c.ref, 'check', 'stock-check:' || r.id::text || ':' || v_who::text);
  end loop; end if;
  perform app.notify(c.owner_id, 'info', 'The opening stock was posted', c.name, 'stock_count', c.id, c.ref, 'posted', 'stock-posted:' || r.id::text);
  perform app.log_event(p_actor, 'S03', 'stock_count', c.id, c.ref, null, 'review', 'posted', null, null, jsonb_build_object('lines', v_n));
  return jsonb_build_object('count_id', c.id, 'lines', v_n);
end $$;

-- Verified count less the ledger at the moment of the count. It is worked out live, so a real
-- movement recorded late corrects the difference before anything is adjusted.
create or replace function app.line_variance(p_line uuid)
returns numeric language sql stable security definer set search_path = '' as $$
  select case when n.batch_id is null then coalesce(n.recount, n.quantity)
    else (select sum(coalesce(o.recount, o.quantity)) from public.stock_count_lines o join public.stock_count_zones oz on oz.id = o.zone_id where o.count_id = n.count_id and o.batch_id = n.batch_id and oz.location_id = z.location_id and o.state <> 'excluded')
       - app.stock_place_at(n.batch_id, z.location_id, n.observed_at) end
    from public.stock_count_lines n join public.stock_count_zones z on z.id = n.zone_id where n.id = p_line
$$;

create or replace function app.op_count_close(p_actor uuid, p jsonb)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare c public.stock_counts := app.count_get(app.j_uuid(p, 'count_id')); v text;
begin
  if not coalesce(p_actor in (c.owner_id, c.created_by), false) then perform app.fail('forbidden', 'The person in charge closes the count.'); end if;
  if not exists (select 1 from public.stock_count_zones where count_id = c.id) then perform app.fail('policy_hold', 'No zone was assigned.'); end if;
  select string_agg(name, ', ') into v from public.stock_count_zones where count_id = c.id and state = 'assigned';
  if v is not null then perform app.fail('policy_hold', 'Not counted yet: ' || v || '. An unvisited zone is not an empty zone.'); end if;
  if exists (select 1 from public.stock_count_zones where count_id = c.id and state = 'inaccessible') then perform app.require_fields(p, 'note'); end if;
  if c.kind = 'opening' and exists (select 1 from public.stock_count_lines where count_id = c.id and state in ('open', 'review')) then perform app.fail('policy_hold', 'Some lines are neither posted nor set aside with a person and a date.'); end if;
  if c.kind = 'cycle' then
    select string_agg(ref, ', ') into v from public.stock_count_lines where count_id = c.id and state = 'open' and (conflict is not null or app.line_variance(id) <> 0);
    if v is not null then perform app.fail('policy_hold', 'Differences are still open: ' || v || '.'); end if;
    update public.stock_count_lines set state = 'posted' where count_id = c.id and state = 'open';
  end if;
  update public.stock_counts set state = 'closed', close_note = app.j_text(p, 'note'), closed_at = now() where id = c.id;
  perform app.close_inbox('stock_count', c.id, 'run');
  perform app.log_event(p_actor, 'S02.CLOSE', 'stock_count', c.id, c.ref, null, 'open', 'closed', null, app.j_text(p, 'note'));
  return jsonb_build_object('count_id', c.id, 'state', 'closed');
end $$;

create or replace function app.op_adjust_submit(p_actor uuid, p jsonb)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare n public.stock_count_lines; z public.stock_count_zones; q public.stock_cases; a public.stock_adjustments; b public.stock_batches; k public.stock_issues; t public.stock_transfers; s public.stock_services; l public.stock_locations; i public.stock_items;
  v numeric; v_bucket text; v_link uuid; v_out uuid[] := '{}'; v_qty numeric; v_req uuid; v_loc uuid;
begin
  perform app.require_fields(p, 'cause', 'corrective');
  perform app.stock_evidence(p_actor, app.j_uuid(p, 'document_id'), 'Attach the evidence of the difference.');
  if app.j_uuid(p, 'line_id') is not null then
    n := app.count_line_get(app.j_uuid(p, 'line_id')); perform app.count_get(n.count_id);
    if (select kind from public.stock_counts where id = n.count_id) <> 'cycle' then perform app.fail('invalid_transition', 'An opening line is posted, not adjusted.'); end if;
    select * into z from public.stock_count_zones where id = n.zone_id; v_loc := z.location_id;
    if n.conflict is not null then perform app.fail('policy_hold', 'Settle first: ' || n.conflict || '.'); end if;
    if n.recount is null then perform app.fail('policy_hold', 'A second, independent count comes first.'); end if;
    if n.item_id is null then perform app.fail('policy_hold', 'Match the object to an item first.'); end if;
    v := app.line_variance(n.id);
    if v = 0 then perform app.fail('policy_hold', 'The count now agrees with the records. Nothing is left to adjust.'); end if;
    select * into b from public.stock_batches where id = n.batch_id;
    if exists (select 1 from public.stock_adjustments x join public.stock_count_lines y on y.id = x.line_id join public.stock_count_zones yz on yz.id = y.zone_id where y.count_id = n.count_id and y.batch_id = n.batch_id and yz.location_id = z.location_id and x.state = 'review') then perform app.fail('duplicate', 'An adjustment for this difference is already waiting.'); end if;
    v_bucket := case when v > 0 then 'quarantine' else coalesce(app.j_text(p, 'bucket'), 'accepted') end;
    if v < 0 and (v_bucket not in ('inspection', 'accepted', 'quarantine', 'rejected') or app.stock_balance(b.id, v_bucket, v_loc) < -v) then perform app.fail('invalid_input', 'Choose the balance that is short. It must hold at least the missing quantity.'); end if;
    v_out := array[n.counted_by];
  else
    select * into q from public.stock_cases where id = app.j_uuid(p, 'case_id') and state = 'open' for update;
    if not found or q.kind not in ('missing', 'loss') then perform app.fail('invalid_input', 'Choose a count difference or an open loss.'); end if;
    v_qty := coalesce(app.j_num(p, 'quantity'), q.quantity, 1); v_loc := q.location_id;
    select * into b from public.stock_batches where id = coalesce(q.batch_id, app.j_uuid(p, 'batch_id'));
    if not found then perform app.fail('missing_fields', 'Choose the missing goods.'); end if;
    select * into k from public.stock_issues where id = q.link_id; select * into t from public.stock_transfers where id = q.link_id; select * into s from public.stock_services where batch_id = b.id and state = 'away' limit 1;
    if k.id is not null then v_link := k.id; v_bucket := case when q.kind = 'missing' then 'transit' else 'issued' end; v_out := array[k.holder_id];
    elsif t.id is not null then v_link := t.id; v_bucket := 'transit'; v_out := array[t.sent_by];
    elsif s.id is not null then v_link := s.id; v_bucket := 'repair';
    else v_bucket := coalesce(app.j_text(p, 'bucket'), (select status from public.stock_balances where batch_id = b.id and location_id = v_loc and quantity >= v_qty order by status limit 1)); end if;
    if app.stock_balance(b.id, v_bucket, case when v_link is null then v_loc end, v_link) < v_qty or v_qty <= 0 then perform app.fail('invalid_input', 'Fewer units than this are unaccounted for.'); end if;
    v := -v_qty;
  end if;
  l := app.stock_keeper(p_actor, v_loc);
  if p_actor = any (v_out) and q.id is not null and k.id is not null then perform app.fail('authority_conflict', 'You held these goods. Another custodian submits the correction.'); end if;
  select * into i from public.stock_items where id = coalesce(b.item_id, n.item_id);
  insert into public.stock_adjustments (ref, line_id, case_id, batch_id, item_id, location_id, bucket, link_id, difference, cause, corrective, document_id, created_by)
  values (app.next_ref('stock_adjustment', 'LC-ADJ', 5), n.id, q.id, b.id, i.id, v_loc, v_bucket, v_link, v, btrim(p ->> 'cause'), btrim(p ->> 'corrective'), app.j_uuid(p, 'document_id'), p_actor) returning * into a;
  if n.id is not null then update public.stock_count_lines set state = 'review' where id = n.id; end if;
  v_req := app.open_approval(p_actor, 'S11', 'stock_adjustment', a.id, a.ref, 1, l.project_id, 'Adjust ' || i.name || ' at ' || l.name || ' by ' || case when v > 0 then '+' else '' end || app.qty_text(v, i.unit), jsonb_build_object('cause', a.cause, 'corrective', a.corrective),
    jsonb_build_array(jsonb_build_object('requirement', 'REV', 'label', 'Count, cause and evidence'), jsonb_build_object('requirement', 'FIN', 'label', 'Value status and correction')), null, v_out);
  return jsonb_build_object('adjustment_id', a.id, 'ref', a.ref, 'request_id', v_req, 'difference', v);
end $$;

create or replace function app.adjust_apply(r public.approval_requests, p_actor uuid, p_outcome text, p_reason text)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare a public.stock_adjustments; b public.stock_batches; n public.stock_count_lines; i public.stock_items; l public.stock_locations; v_at timestamptz; v_who uuid; k public.stock_issues;
begin
  select * into a from public.stock_adjustments where id = r.subject_id for update;
  if p_outcome <> 'approve' then
    update public.stock_adjustments set state = 'returned', decided_at = now() where id = a.id;
    update public.stock_count_lines set state = 'open' where id = a.line_id;
    perform app.notify(a.created_by, 'action', 'The adjustment was not approved', p_reason, 'stock_adjustment', a.id, a.ref, 'returned', 'stock-adjust-no:' || a.id::text);
    return jsonb_build_object('adjustment_id', a.id);
  end if;
  select * into i from public.stock_items where id = a.item_id; select * into l from public.stock_locations where id = a.location_id; select * into b from public.stock_batches where id = a.batch_id;
  if a.line_id is not null then
    select * into n from public.stock_count_lines where id = a.line_id for update;
    if app.line_variance(n.id) <> a.difference then perform app.fail('stale_version', 'Movements recorded since then changed the difference to ' || app.num_text(app.line_variance(n.id)) || '. Return the adjustment so it can be corrected.'); end if;
    v_at := n.observed_at;
  end if;
  if a.difference > 0 then
    if b.id is null then
      b := app.stock_new_batch(p_actor, i, 'found', jsonb_build_object('serial', n.serial, 'no_serial_reason', n.no_serial_reason, 'lot_no', n.lot_no, 'expires_on', n.expires_on, 'owner_kind', n.owner_kind, 'owner_name', n.owner_name, 'for_project_id', n.for_project_id, 'condition', coalesce(n.note, n.condition), 'bin', n.bin));
      update public.stock_adjustments set batch_id = b.id where id = a.id; update public.stock_count_lines set batch_id = b.id where id = n.id;
    end if;
    perform app.stock_post(p_actor, b.id, a.difference, 'S11', 'found', null, null, 'quarantine', l.id, null, l.project_id, 'stock_adjustment', a.id, v_at, a.document_id, a.cause);
  else
    if app.stock_balance(b.id, a.bucket, case when a.link_id is null then l.id end, a.link_id) < -a.difference then perform app.fail('stale_version', 'Those units have moved since then. Return the adjustment so it can be corrected.'); end if;
    perform app.stock_post(p_actor, b.id, -a.difference, 'S11', a.bucket, case when a.link_id is null then l.id end, a.link_id, 'lost', null, null, l.project_id, 'stock_adjustment', a.id, v_at, a.document_id, a.cause);
    if a.link_id is not null then
      update public.stock_transfer_lines set written_off = written_off - a.difference where transfer_id = a.link_id and batch_id = b.id;
      if exists (select 1 from public.stock_transfers where id = a.link_id) then perform app.transfer_settle(a.link_id, p_actor); end if;
      select * into k from public.stock_issues where id = a.link_id;
      if k.id is not null and app.issue_out(k.id) + app.issue_out(k.id, 'transit') = 0 then perform app.cancel_timers('stock_issue', k.id); perform app.close_inbox('stock_issue', k.id); end if;
      update public.stock_services set state = 'closed', closed_at = now(), test_result = 'Lost: ' || a.cause where id = a.link_id;
    end if;
    perform app.stock_verify_free(i.id, l.id);
  end if;
  update public.stock_adjustments set state = 'posted', decided_at = now() where id = a.id;
  update public.stock_count_lines set state = 'posted' where id = a.line_id;
  update public.stock_cases set state = 'closed', resolution = 'Corrected under ' || a.ref, closed_by = p_actor, closed_at = now() where id = a.case_id and state = 'open';
  perform app.close_inbox('stock_case', a.case_id) where a.case_id is not null;
  -- the project owner and accounts learn of it. Nobody is charged by this record.
  for v_who in select pm_id from public.projects where id = l.project_id and pm_id is not null union select x from app.people_with_role('ACC') x loop
    perform app.notify(v_who, 'info', 'Stock was corrected', r.title, 'stock_adjustment', a.id, a.ref, 'posted', 'stock-adjusted:' || a.id::text || ':' || v_who::text);
  end loop;
  perform app.log_event(p_actor, 'S11', 'stock_adjustment', a.id, a.ref, l.project_id, 'review', 'posted', null, a.cause, jsonb_build_object('difference', a.difference, 'batch', b.ref));
  return jsonb_build_object('adjustment_id', a.id);
end $$;

-- ---------------------------------------------------------------------------------------------
-- Discrepancies seen by anyone
-- ---------------------------------------------------------------------------------------------
create or replace function app.op_case_open(p_actor uuid, p jsonb)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare b public.stock_batches; i public.stock_items; x public.stock_balances; v_loc uuid; k public.stock_issues; v_id uuid; l public.stock_locations; v_seen uuid := app.j_uuid(p, 'seen_at_id');
begin
  perform app.require_fields(p, 'batch_id', 'kind', 'note');
  if p ->> 'kind' not in ('damage', 'missing_part', 'loss', 'wrong_place') then perform app.fail('invalid_input', 'Choose what is wrong.'); end if;
  select * into b from public.stock_batches where id = app.j_uuid(p, 'batch_id');
  if not found then perform app.fail('not_found', 'This item is unavailable.'); end if;
  select * into i from public.stock_items where id = b.item_id;
  if i.tracking = 'serial' then x := app.batch_position(b.id);
  else select * into x from public.stock_balances where batch_id = b.id and quantity > 0 and location_id = app.j_uuid(p, 'location_id') limit 1; if x.id is null then x := app.batch_position(b.id); end if; end if;
  if x.id is null then perform app.fail('invalid_transition', 'This unit is no longer in our care.'); end if;
  if x.status = 'issued' then select * into k from public.stock_issues where id = x.link_id; end if;
  v_loc := coalesce(x.location_id, k.location_id, (select location_id from public.stock_services where id = x.link_id), (select from_location_id from public.stock_transfers where id = x.link_id));
  select * into l from public.stock_locations where id = v_loc;
  if p ->> 'kind' = 'wrong_place' then
    perform app.require_fields(p, 'seen_at_id');
    -- a sighting never moves anything. It only asks a person to look.
    if v_seen = x.location_id then
      perform app.log_event(p_actor, 'STOCK.SEEN', 'stock_batch', b.id, b.ref, l.project_id, null, null, null, p ->> 'note', jsonb_build_object('place', l.ref));
      return jsonb_build_object('batch_id', b.id, 'as_recorded', true);
    end if;
  end if;
  if exists (select 1 from public.stock_cases where batch_id = b.id and kind = p ->> 'kind' and state = 'open') then perform app.fail('duplicate', 'This is already being looked at.'); end if;
  v_id := app.stock_open_case(p_actor, p ->> 'kind', case p ->> 'kind' when 'damage' then 'Damage reported: ' when 'missing_part' then 'A part is missing: ' when 'loss' then 'Reported lost: ' else 'Seen at ' || coalesce((select name from public.stock_locations where id = v_seen), 'another place') || ': ' end || i.name || ' (' || b.ref || ')',
    p ->> 'note', b.id, v_loc, coalesce(k.id, case when x.status = 'transit' then x.link_id end), coalesce(k.project_id, l.project_id), app.j_num(p, 'quantity'), coalesce(l.custodian_id, p_actor));
  return jsonb_build_object('case_id', v_id);
end $$;

create or replace function app.op_case_close(p_actor uuid, p jsonb)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare q public.stock_cases;
begin
  perform app.require_fields(p, 'case_id', 'resolution');
  select * into q from public.stock_cases where id = app.j_uuid(p, 'case_id') for update;
  if not found then perform app.fail('not_found', 'This item is unavailable.'); end if;
  if q.state <> 'open' then perform app.fail('invalid_transition', 'This question is already settled.'); end if;
  if not (p_actor = q.owner_id or app.person_has_role(p_actor, 'MGT') or app.stock_keeps(p_actor, q.location_id) or app.stock_role(p_actor, 'REV')) then perform app.fail('forbidden', app.person_name(q.owner_id) || ' follows this up.'); end if;
  if q.kind = 'missing' and q.link_id is not null and app.issue_out(q.link_id, 'transit') > 0 then perform app.fail('policy_hold', app.num_text(app.issue_out(q.link_id, 'transit')) || ' unit(s) are still on the way. Record where they are, or submit the loss for approval.'); end if;
  if q.kind = 'loss' and exists (select 1 from public.stock_issues where id = q.link_id and holder_id = p_actor) then perform app.fail('authority_conflict', 'You held these goods. Someone else confirms that they were found.'); end if;
  if q.kind = 'conflict' and exists (select 1 from public.stock_count_lines where id = q.link_id and state = 'open' and app.count_conflicts(id) is not null) then perform app.fail('policy_hold', 'Set aside the wrong observation in the count first.'); end if;
  if exists (select 1 from public.stock_adjustments where case_id = q.id and state = 'review') then perform app.fail('policy_hold', 'The loss is waiting for its decision.'); end if;
  update public.stock_cases set state = 'closed', resolution = btrim(p ->> 'resolution'), closed_by = p_actor, closed_at = now() where id = q.id;
  perform app.close_inbox('stock_case', q.id); perform app.cancel_timers('stock_case', q.id);
  perform app.log_event(p_actor, 'STOCK.CASE_CLOSE', 'stock_case', q.id, q.ref, q.project_id, 'open', 'closed', null, p ->> 'resolution');
  return jsonb_build_object('case_id', q.id);
end $$;

create or replace function app.op_case_assign(p_actor uuid, p jsonb)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare q public.stock_cases;
begin
  perform app.require_fields(p, 'case_id', 'owner_id', 'check_on', 'reason');
  select * into q from public.stock_cases where id = app.j_uuid(p, 'case_id') and state = 'open' for update;
  if not found then perform app.fail('not_found', 'This item is unavailable.'); end if;
  if not (p_actor = q.owner_id or app.person_has_role(p_actor, 'MGT') or app.stock_keeps(p_actor, q.location_id)) then perform app.fail('forbidden', app.person_name(q.owner_id) || ' follows this up.'); end if;
  if app.j_date(p, 'check_on') < app.business_date() then perform app.fail('invalid_input', 'The date is in the past.'); end if;
  update public.stock_cases set owner_id = app.eng_person(app.j_uuid(p, 'owner_id'), 'responsible person'), check_on = app.j_date(p, 'check_on') where id = q.id returning * into q;
  perform app.close_inbox('stock_case', q.id); perform app.cancel_timers('stock_case', q.id);
  perform app.set_timer('stock_case', q.id, 'check', 'overdue', (q.check_on + 1)::timestamp at time zone 'Africa/Addis_Ababa');
  if q.owner_id <> p_actor then perform app.notify(q.owner_id, 'action', 'A stock discrepancy needs an answer', q.title, 'stock_case', q.id, q.ref, 'owner', 'stock-case:' || q.id::text || ':' || gen_random_uuid()::text, q.check_on::timestamptz); end if;
  perform app.log_event(p_actor, 'STOCK.CASE_ASSIGN', 'stock_case', q.id, q.ref, q.project_id, null, null, null, p ->> 'reason', jsonb_build_object('owner_id', q.owner_id, 'check_on', q.check_on));
  return jsonb_build_object('case_id', q.id);
end $$;

-- ---------------------------------------------------------------------------------------------
-- S12 Disposal, and goods going back to their owner
-- ---------------------------------------------------------------------------------------------
create or replace function app.op_disposal_submit(p_actor uuid, p jsonb)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare b public.stock_batches; i public.stock_items; l public.stock_locations; d public.stock_disposals; v_req uuid; v_bucket text := coalesce(app.j_text(p, 'bucket'), 'quarantine');
begin
  perform app.require_fields(p, 'batch_id', 'location_id', 'quantity', 'method', 'reason', 'condition');
  l := app.stock_keeper(p_actor, app.j_uuid(p, 'location_id'));
  select * into b from public.stock_batches where id = app.j_uuid(p, 'batch_id') for update; select * into i from public.stock_items where id = b.item_id;
  if b.id is null then perform app.fail('not_found', 'This item is unavailable.'); end if;
  if b.owner_kind <> 'company' then perform app.fail('policy_hold', case when b.owner_kind = 'unknown' then 'The owner is not known. Settle that first.' else 'These goods belong to ' || b.owner_name || '. They go back to the owner.' end); end if;
  if v_bucket not in ('quarantine', 'rejected') then perform app.fail('policy_hold', 'Put the goods on hold first.'); end if;
  if p ->> 'method' not in ('sale', 'scrap', 'donation', 'destruction') then perform app.fail('invalid_input', 'Choose the method.'); end if;
  perform app.stock_check_quantity(i, app.j_num(p, 'quantity'));
  if app.j_num(p, 'quantity') > app.stock_balance(b.id, v_bucket, l.id) then perform app.fail('invalid_input', 'Only goods on hold or rejected at ' || l.name || ' can be disposed of. There are ' || app.num_text(app.stock_balance(b.id, v_bucket, l.id)) || '.'); end if;
  if exists (select 1 from public.stock_disposals where batch_id = b.id and location_id = l.id and state in ('review', 'approved')) then perform app.fail('duplicate', 'A disposal of these goods is already open.'); end if;
  perform app.stock_evidence(p_actor, app.j_uuid(p, 'document_id'), 'Attach photos or the condition report.');
  insert into public.stock_disposals (ref, batch_id, location_id, bucket, quantity, method, reason, condition, document_id, created_by)
  values (app.next_ref('stock_disposal', 'LC-DSP', 5), b.id, l.id, v_bucket, app.j_num(p, 'quantity'), p ->> 'method', btrim(p ->> 'reason'), btrim(p ->> 'condition'), app.j_uuid(p, 'document_id'), p_actor) returning * into d;
  v_req := app.open_approval(p_actor, 'S12', 'stock_disposal', d.id, d.ref, 1, l.project_id, 'Dispose of ' || app.qty_text(d.quantity, i.unit) || ' ' || i.name || ' (' || b.ref || ')', jsonb_build_object('method', d.method, 'reason', d.reason, 'condition', d.condition,
      'value_status', (select status from public.stock_valuations where batch_id = b.id order by version desc limit 1)),
    jsonb_build_array(jsonb_build_object('requirement', 'MGT', 'label', 'Management decision'), jsonb_build_object('requirement', 'FIN', 'label', 'Value treatment')));
  return jsonb_build_object('disposal_id', d.id, 'ref', d.ref, 'request_id', v_req);
end $$;

create or replace function app.disposal_apply(r public.approval_requests, p_actor uuid, p_outcome text, p_reason text)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare d public.stock_disposals;
begin
  update public.stock_disposals set state = case when p_outcome = 'approve' then 'approved' else 'returned' end where id = r.subject_id returning * into d;
  perform app.notify(d.created_by, 'action', case when p_outcome = 'approve' then 'The disposal is approved. Record the release' else 'The disposal was not approved' end, coalesce(p_reason, r.title), 'stock_disposal', d.id, d.ref, 'release', 'stock-disposal:' || r.id::text);
  perform app.log_event(p_actor, 'S12', 'stock_disposal', d.id, d.ref, r.project_id, 'review', d.state, null, p_reason);
  return jsonb_build_object('disposal_id', d.id);
end $$;

create or replace function app.op_disposal_release(p_actor uuid, p jsonb)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare d public.stock_disposals; l public.stock_locations; b public.stock_batches; x jsonb; i public.stock_items; n public.stock_batches; v_on date := coalesce(app.j_date(p, 'released_on'), app.business_date());
begin
  perform app.require_fields(p, 'disposal_id', 'recipient');
  select * into d from public.stock_disposals where id = app.j_uuid(p, 'disposal_id') for update;
  if not found then perform app.fail('not_found', 'This item is unavailable.'); end if;
  if d.state <> 'approved' then perform app.fail('policy_hold', 'Management and finance approve a disposal before anything leaves.'); end if;
  l := app.stock_keeper(p_actor, d.location_id); select * into b from public.stock_batches where id = d.batch_id;
  if v_on > app.business_date() then perform app.fail('invalid_input', 'The release cannot be in the future.'); end if;
  perform app.stock_evidence(p_actor, app.j_uuid(p, 'document_id'), 'Attach the proof of release or destruction.');
  perform app.stock_post(p_actor, b.id, d.quantity, 'S12', d.bucket, l.id, null, 'disposed', null, null, l.project_id, 'stock_disposal', d.id, null, app.j_uuid(p, 'document_id'), btrim(p ->> 'recipient'));
  -- recovered parts are new stock with a link to the parent, and they wait for inspection
  for x in select value from jsonb_array_elements(case jsonb_typeof(p -> 'recovered') when 'array' then p -> 'recovered' else '[]'::jsonb end) loop
    if app.j_uuid(x, 'item_id') is null and app.j_num(x, 'quantity') is null then continue; end if;
    select * into i from public.stock_items where id = app.j_uuid(x, 'item_id') and state <> 'retired';
    if not found then perform app.fail('invalid_input', 'Choose the item of each recovered part.'); end if;
    n := app.stock_new_batch(p_actor, i, 'recovered', jsonb_build_object('parent_id', b.id, 'serial', x ->> 'serial', 'no_serial_reason', coalesce(app.j_text(x, 'no_serial_reason'), 'Recovered from ' || b.ref), 'lot_no', coalesce(app.j_text(x, 'lot_no'), b.lot_no), 'expires_on', b.expires_on, 'condition', 'Recovered from ' || b.ref));
    perform app.stock_post(p_actor, n.id, app.j_num(x, 'quantity'), 'S12.RECOVER', 'split', null, null, 'quarantine', l.id, null, l.project_id, 'stock_disposal', d.id, null, null, b.ref);
  end loop;
  update public.stock_disposals set state = 'done', recipient = btrim(p ->> 'recipient'), released_on = v_on, proof_id = app.j_uuid(p, 'document_id'), proceeds_ref = app.j_text(p, 'proceeds_ref'), released_by = p_actor where id = d.id;
  update public.stock_labels set retired_at = now() where batch_id = b.id and retired_at is null and not exists (select 1 from public.stock_balances where batch_id = b.id and quantity > 0);
  perform app.close_inbox('stock_disposal', d.id);
  perform app.log_event(p_actor, 'S12.RELEASE', 'stock_disposal', d.id, d.ref, l.project_id, 'approved', 'done', null, p ->> 'recipient', jsonb_build_object('proceeds_ref', p ->> 'proceeds_ref'));
  return jsonb_build_object('disposal_id', d.id, 'state', 'done');
end $$;

create or replace function app.op_stock_handback(p_actor uuid, p jsonb)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare b public.stock_batches; l public.stock_locations; v_bucket text := coalesce(app.j_text(p, 'bucket'), 'accepted');
begin
  perform app.require_fields(p, 'batch_id', 'location_id', 'quantity', 'recipient');
  l := app.stock_keeper(p_actor, app.j_uuid(p, 'location_id')); select * into b from public.stock_batches where id = app.j_uuid(p, 'batch_id');
  if b.id is null then perform app.fail('not_found', 'This item is unavailable.'); end if;
  if b.owner_kind not in ('client', 'lessor', 'supplier') then perform app.fail('invalid_input', 'Only goods of a named owner are handed back.'); end if;
  if v_bucket not in ('accepted', 'quarantine', 'rejected', 'inspection') or app.j_num(p, 'quantity') > app.stock_balance(b.id, v_bucket, l.id) then perform app.fail('invalid_input', 'Fewer units than this are there.'); end if;
  perform app.stock_evidence(p_actor, app.j_uuid(p, 'document_id'), 'Attach the receipt signed by the owner.');
  perform app.stock_post(p_actor, b.id, app.j_num(p, 'quantity'), 'HANDBACK', v_bucket, l.id, null, 'owner', null, null, coalesce(l.project_id, b.for_project_id), 'stock_batch', b.id, null, app.j_uuid(p, 'document_id'), concat_ws('. ', btrim(p ->> 'recipient'), app.j_text(p, 'note')));
  perform app.stock_link(p_actor, app.j_uuid(p, 'document_id'), 'stock_batch', b.id);
  if not exists (select 1 from public.stock_balances where batch_id = b.id and quantity > 0) then perform app.cancel_timers('stock_batch', b.id); perform app.close_inbox('stock_batch', b.id); end if;
  perform app.log_event(p_actor, 'STOCK.HANDBACK', 'stock_batch', b.id, b.ref, l.project_id, null, null, null, app.j_text(p, 'note'), jsonb_build_object('quantity', app.j_num(p, 'quantity'), 'recipient', p ->> 'recipient'));
  return jsonb_build_object('batch_id', b.id);
end $$;

-- ---------------------------------------------------------------------------------------------
-- Owner, value, labels and small facts about a unit
-- ---------------------------------------------------------------------------------------------
create or replace function app.op_stock_owner(p_actor uuid, p jsonb)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare b public.stock_batches; v_kind text := p ->> 'owner_kind'; v public.stock_valuations;
begin
  perform app.require_fields(p, 'batch_id', 'owner_kind', 'reason');
  if not (app.person_has_role(p_actor, 'MGT') or app.stock_role(p_actor, 'REV') or app.stock_role(p_actor, 'ACC')) then perform app.fail('forbidden', 'Management, a reviewer or accounts confirms the owner.'); end if;
  select * into b from public.stock_batches where id = app.j_uuid(p, 'batch_id') for update;
  if not found then perform app.fail('not_found', 'This item is unavailable.'); end if;
  if v_kind not in ('company', 'client', 'lessor', 'supplier') then perform app.fail('invalid_input', 'Choose the owner.'); end if;
  if v_kind <> 'company' then perform app.require_fields(p, 'owner_name'); end if;
  perform app.stock_evidence(p_actor, app.j_uuid(p, 'document_id'), 'Attach the proof of ownership.');
  update public.stock_batches set owner_kind = v_kind, owner_name = case when v_kind <> 'company' then app.j_text(p, 'owner_name') end, for_project_id = case when v_kind <> 'company' then app.j_uuid(p, 'for_project_id') end, owner_due_on = case when v_kind <> 'company' then app.j_date(p, 'owner_due_on') end, title_document_id = app.j_uuid(p, 'document_id') where id = b.id;
  select * into v from public.stock_valuations where batch_id = b.id order by version desc limit 1;
  if (v.status = 'outside') <> (v_kind <> 'company') then insert into public.stock_valuations (batch_id, version, status, basis, recorded_by) values (b.id, v.version + 1, case when v_kind = 'company' then 'pending' else 'outside' end, 'Owner confirmed', p_actor); end if;
  perform app.stock_link(p_actor, app.j_uuid(p, 'document_id'), 'stock_batch', b.id);
  perform app.log_event(p_actor, 'STOCK.OWNER', 'stock_batch', b.id, b.ref, null, b.owner_kind, v_kind, null, p ->> 'reason');
  return jsonb_build_object('batch_id', b.id);
end $$;

create or replace function app.op_stock_value(p_actor uuid, p jsonb)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare b public.stock_batches; v public.stock_valuations; v_status text := p ->> 'status'; v_new boolean;
begin
  perform app.require_fields(p, 'batch_id', 'status');
  if not (app.stock_role(p_actor, 'ACC') or app.is_authority_holder(p_actor, 'FIN')) then perform app.fail('forbidden', 'Accounts records the value.'); end if;
  select * into b from public.stock_batches where id = app.j_uuid(p, 'batch_id') for update;
  if not found then perform app.fail('not_found', 'This item is unavailable.'); end if;
  if v_status not in ('verified', 'provisional', 'pending') then perform app.fail('invalid_input', 'Choose the value status.'); end if;
  if b.owner_kind <> 'company' then perform app.fail('policy_hold', 'Only company goods have a company value.'); end if;
  if v_status in ('verified', 'provisional') then
    perform app.require_fields(p, 'amount', 'currency', 'basis', 'valued_on');
    if app.j_num(p, 'amount') <= 0 then perform app.fail('invalid_input', 'An unknown cost stays empty. It is never zero.'); end if;
  end if;
  perform app.stock_evidence(p_actor, app.j_uuid(p, 'document_id'), case when v_status = 'verified' then 'Attach the invoice or source of the amount.' end);
  select * into v from public.stock_valuations where batch_id = b.id order by version desc limit 1;
  insert into public.stock_valuations (batch_id, version, status, amount, currency, basis, valued_on, document_id, account_ref, recorded_by)
  values (b.id, v.version + 1, v_status, case when v_status <> 'pending' then app.j_num(p, 'amount') end, case when v_status <> 'pending' then upper(app.j_text(p, 'currency')) end, app.j_text(p, 'basis'), app.j_date(p, 'valued_on'), app.j_uuid(p, 'document_id'), app.j_text(p, 'account_ref'), p_actor);
  -- the amount itself never enters the shared activity history
  perform app.log_event(p_actor, 'STOCK.VALUE', 'stock_batch', b.id, b.ref, null, v.status, v_status);
  return jsonb_build_object('batch_id', b.id, 'version', v.version + 1);
end $$;

create or replace function app.op_stock_label(p_actor uuid, p jsonb)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare b public.stock_batches; v public.stock_labels; o public.stock_labels; x public.stock_balances;
begin
  perform app.require_fields(p, 'batch_id');
  select * into b from public.stock_batches where id = app.j_uuid(p, 'batch_id') for update;
  if not found then perform app.fail('not_found', 'This item is unavailable.'); end if;
  x := app.batch_position(b.id);
  if not (app.stock_role(p_actor, 'STORE') or app.stock_role(p_actor, 'REV')) then perform app.fail('forbidden', 'A custodian prints labels.'); end if;
  if x.id is null then perform app.fail('invalid_transition', 'This unit is no longer in our care.'); end if;
  select * into o from public.stock_labels where batch_id = b.id and retired_at is null;
  if o.id is not null then perform app.require_fields(p, 'reason'); update public.stock_labels set retired_at = now() where id = o.id; end if;
  insert into public.stock_labels (batch_id, reason, printed_by) values (b.id, app.j_text(p, 'reason'), p_actor) returning * into v;
  perform app.log_event(p_actor, 'STOCK.LABEL', 'stock_batch', b.id, b.ref, null, null, null, null, app.j_text(p, 'reason'), jsonb_build_object('replaced', o.id is not null));
  return jsonb_build_object('batch_id', b.id, 'label_id', v.id, 'token', v.token);
end $$;

create or replace function app.op_stock_describe(p_actor uuid, p jsonb)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare b public.stock_batches; x public.stock_balances; v_on date := app.j_date(p, 'commissioned_on');
begin
  perform app.require_fields(p, 'batch_id');
  select * into b from public.stock_batches where id = app.j_uuid(p, 'batch_id') for update;
  if not found then perform app.fail('not_found', 'This item is unavailable.'); end if;
  x := app.batch_position(b.id);
  if v_on is not null and v_on is distinct from b.commissioned_on then
    if not app.stock_role(p_actor, 'ENG') then perform app.fail('forbidden', 'An engineer records the commissioning date.'); end if;
    if v_on > app.business_date() then perform app.fail('invalid_input', 'The date is in the future.'); end if;
    perform app.stock_evidence(p_actor, app.j_uuid(p, 'document_id'), 'Attach the commissioning record. A purchase date does not prove it.');
    update public.stock_batches set commissioned_on = v_on where id = b.id;
    perform app.stock_link(p_actor, app.j_uuid(p, 'document_id'), 'stock_batch', b.id);
  end if;
  if p ? 'bin' and app.j_text(p, 'bin') is distinct from b.bin then
    if not coalesce(app.stock_keeps(p_actor, x.location_id), false) then perform app.fail('forbidden', 'The custodian records the shelf.'); end if;
    update public.stock_batches set bin = app.j_text(p, 'bin') where id = b.id;
  end if;
  perform app.log_event(p_actor, 'STOCK.DESCRIBE', 'stock_batch', b.id, b.ref, null, null, null, null, null, jsonb_build_object('bin', p ->> 'bin', 'commissioned_on', v_on));
  return jsonb_build_object('batch_id', b.id);
end $$;

-- ---------------------------------------------------------------------------------------------
-- S09 Installed positions draw on goods issued to a person
-- ---------------------------------------------------------------------------------------------
alter function app.op_install_record(uuid, jsonb) rename to op_install_record_core;
create or replace function app.op_install_record(p_actor uuid, p jsonb)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare k public.stock_issues; b public.stock_batches; f public.work_fronts; v_n int; v jsonb; v_sub uuid; v_bad text; q jsonb := p;
begin
  if app.j_uuid(p, 'stock_issue_id') is null then return app.op_install_record_core(p_actor, p); end if;
  select * into f from public.work_fronts where id = app.j_uuid(p, 'front_id');
  select * into k from public.stock_issues where id = app.j_uuid(p, 'stock_issue_id') for update;
  if k.id is null or f.id is null or k.project_id is distinct from f.project_id or k.purpose <> 'installation' then perform app.fail('invalid_input', 'Choose goods issued for installation on this project.'); end if;
  if app.j_uuid(p, 'lot_id') is not null then perform app.fail('invalid_input', 'Choose the workshop lot or the store issue, not both.'); end if;
  select * into b from public.stock_batches where id = k.batch_id;
  select count(distinct x) into v_n from jsonb_array_elements_text(case jsonb_typeof(p -> 'point_ids') when 'array' then p -> 'point_ids' else '[]'::jsonb end) x where x <> '';
  if v_n > app.issue_left(k.id) then perform app.fail('policy_hold', 'Only ' || app.num_text(app.issue_left(k.id)) || ' of these goods are still with ' || app.person_name(k.holder_id) || '.'); end if;
  if b.serial is not null then q := q || jsonb_build_object('serials', jsonb_build_array(b.serial)); end if;
  select submittal_id into v_sub from public.stock_supplies where id = b.supply_id;
  select string_agg(n.code, ', ' order by n.code) into v_bad from public.install_points n where n.id::text in (select x from jsonb_array_elements_text(p -> 'point_ids') x) and n.submittal_id is not null and n.submittal_id is distinct from v_sub;
  if v_bad is not null then perform app.fail('policy_hold', 'Position ' || v_bad || ' needs the approved model. These goods were not received as that model.'); end if;
  perform set_config('app.stock_issue', k.id::text, true);
  v := app.op_install_record_core(p_actor, q);
  perform set_config('app.stock_issue', '', true);
  return v;
end $$;

-- the fitted unit remembers the issue it came from
create or replace function app.installation_stock()
returns trigger language plpgsql security definer set search_path = '' as $$
begin
  if tg_op = 'INSERT' then
    new.stock_issue_id := coalesce(new.stock_issue_id, nullif(current_setting('app.stock_issue', true), '')::uuid);
    return new;
  end if;
  if new.stock_issue_id is null then return new; end if;
  -- verified: issued goods become installed goods, once
  if new.verified_at is not null and old.verified_at is null and new.stock_posted_at is null then
    perform app.stock_post(app.current_actor(), k.batch_id, 1, 'S09', 'issued', null, k.id, 'installed', null, k.id, k.project_id, 'installation', new.id, null, new.document_id, null) from public.stock_issues k where k.id = new.stock_issue_id;
    new.stock_posted_at := now();
  end if;
  -- taken out again: the unit is back with the holder of the issue and has to be returned
  if new.removed_at is not null and old.removed_at is null and new.stock_posted_at is not null then
    perform app.stock_post(app.current_actor(), k.batch_id, 1, 'S09.REMOVE', 'installed', null, k.id, 'issued', null, k.id, k.project_id, 'installation', new.id, null, null, new.removal_reason) from public.stock_issues k where k.id = new.stock_issue_id;
  end if;
  return new;
end $$;
create trigger installations_stock before insert or update on public.installations for each row execute function app.installation_stock();
