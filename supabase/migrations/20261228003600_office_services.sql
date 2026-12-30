-- 0036 Volume 09, part 3: letters, meetings, notices, travel, supplies, IT support, errands and regular duties
--
-- Rules carried here
--   * A letter is finished when delivery is proven, not when it was sent.
--   * Notes of a meeting assign nothing. Work starts after the chair confirms the minutes, and each lead still accepts it.
--   * Confirming receipt of a notice means "received". A new version keeps the earlier confirmations and asks again.
--   * One shared trip is one expense. Its shares add up to the exact amount.
--   * One case for one regular duty and period, also after the worker stood still.

-- ---------------------------------------------------------------------------------------------
-- Common steps
-- ---------------------------------------------------------------------------------------------
create or replace function app.op_office_note(p_actor uuid, p jsonb)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare c public.office_cases := app.office_get(p_actor, p); v_doc uuid := app.j_uuid(p, 'document_id'); v uuid; v_reach text := app.office_reach(p_actor, c);
begin
  perform app.require_fields(p, 'text'); if c.closed_at is not null then perform app.fail('invalid_transition', 'This case is closed.'); end if; if v_reach not in ('whole', 'own') then perform app.fail('forbidden', 'You can read only your part of this case.'); end if;
  perform app.office_file(p_actor, c.id, v_doc, coalesce(app.j_text(p, 'purpose'), 'Attachment'), c.kind in ('leave', 'hiring', 'probation', 'departure', 'onboarding', 'correction'));
  v := app.office_note(p_actor, c.id, 'note', p ->> 'text', '{}'::jsonb, v_doc); perform app.log_event(p_actor, 'OFFICE.NOTE', 'office_case', c.id, c.ref, c.project_id);
  if c.owner_id is distinct from p_actor then perform app.office_tell(c.owner_id, c, 'info', 'A new note on an office case', 'note:' || v::text); elsif c.requester_id is distinct from p_actor and c.kind in ('support', 'supplies', 'errand', 'travel') then perform app.office_tell(c.requester_id, c, 'info', 'A new note on your request', 'note:' || v::text); end if;
  return jsonb_build_object('case_id', c.id);
end $$;

-- A date moves with a reason. The old date stays in the history.
create or replace function app.op_office_due(p_actor uuid, p jsonb)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare c public.office_cases := app.office_get(p_actor, p); v timestamptz := app.j_ts(p, 'due_at');
begin
  perform app.require_fields(p, 'due_at', 'reason'); if c.closed_at is not null or c.kind not in ('letter_in', 'letter_out', 'support', 'errand', 'supplies', 'duty', 'onboarding') then perform app.fail('invalid_transition', 'This date is not changed here.'); end if; if not app.office_leads(p_actor, c) then perform app.fail('forbidden', 'The owner of the case or management changes the date.'); end if;
  if v <= now() then perform app.fail('invalid_input', 'The date must be in the future.'); end if;
  update public.office_cases set due_at = v, version = version + 1 where id = c.id; perform app.cancel_timers('office_case', c.id, array['due']); perform app.set_timer('office_case', c.id, 'due', 'overdue', v);
  perform app.log_event(p_actor, 'OFFICE.DUE', 'office_case', c.id, c.ref, c.project_id, null, null, null, p ->> 'reason', jsonb_build_object('from', c.due_at, 'to', v)); return jsonb_build_object('case_id', c.id);
end $$;

create or replace function app.op_office_cancel(p_actor uuid, p jsonb)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare c public.office_cases := app.office_get(p_actor, p); x record;
begin
  perform app.require_fields(p, 'reason'); if c.closed_at is not null then perform app.fail('invalid_transition', 'This case is closed.'); end if;
  if c.kind not in ('letter_in', 'letter_out', 'meeting', 'travel', 'supplies', 'support', 'errand', 'duty', 'correction') then perform app.fail('invalid_transition', 'This case has its own way to end.'); end if;
  if not (p_actor = c.requester_id or app.office_leads(p_actor, c)) then perform app.fail('forbidden', 'The person who asked, the owner or management cancels this.'); end if; if c.kind = 'duty' and not app.person_has_role(p_actor, 'MGT') and not exists (select 1 from public.processes where id = c.process_id and owner_id = p_actor and owner_id is distinct from c.owner_id) then perform app.fail('forbidden', 'The process owner or management releases a regular duty.'); end if;
  if c.kind = 'letter_out' and c.details ? 'sent_at' then perform app.fail('policy_hold', 'This letter was sent. Record what happened to it.'); end if; if c.kind = 'supplies' and c.details ? 'issue_id' then perform app.fail('policy_hold', 'Goods were handed out. Return them to the store.'); end if;
  if c.kind = 'errand' and exists (select 1 from public.office_trip_shares s join public.office_trips t on t.id = s.trip_id where s.case_id = c.id) and not app.j_bool(p, 'trips_done') then perform app.fail('policy_hold', 'Visits were made for this case. Confirm that their papers are filed.'); end if;
  perform app.close_approvals('office_case', c.id, null, 'cancelled', p ->> 'reason'); c := app.office_state(p_actor, c.id, 'cancelled', 'OFFICE.CANCEL', p ->> 'reason', 'Cancelled');
  if c.kind = 'meeting' then perform app.office_tell(a.person_id, c, 'alert', 'A meeting was cancelled', 'cancelled') from public.office_attendees a where a.case_id = c.id and a.person_id <> p_actor; else perform app.office_tell(z, c, 'info', 'An office case was cancelled', 'cancelled') from (select c.owner_id z union select c.requester_id) q where z is distinct from p_actor; end if;
  return jsonb_build_object('case_id', c.id);
end $$;

-- ---------------------------------------------------------------------------------------------
-- Letters received (VA15) and sent (VA14)
-- ---------------------------------------------------------------------------------------------
create or replace function app.op_letter_receive(p_actor uuid, p jsonb)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare c public.office_cases; v_owner uuid := app.j_uuid(p, 'owner_id'); v_at timestamptz := app.j_ts(p, 'received_at'); v_doc uuid := app.j_uuid(p, 'document_id'); v_dup text;
begin
  perform app.require_fields(p, 'sender', 'subject', 'received_at', 'channel', 'document_id'); if not (app.stock_role(p_actor, 'DOC') or app.person_has_role(p_actor, 'MGT') or app.stock_role(p_actor, 'PROC')) then perform app.fail('forbidden', 'Document control registers incoming mail.'); end if;
  if v_at > now() + interval '5 minutes' then perform app.fail('invalid_input', 'The time cannot be in the future.'); end if; perform app.stock_evidence(p_actor, v_doc, 'Attach the letter.');
  select ref into v_dup from public.office_cases where kind = 'letter_in' and state <> 'cancelled' and app.j_text(p, 'their_ref') is not null and lower(details ->> 'their_ref') = lower(btrim(p ->> 'their_ref')) and app.normalize(details ->> 'sender') = app.normalize(p ->> 'sender') limit 1;
  if v_dup is not null and not app.j_bool(p, 'not_same') then perform app.fail('duplicate', 'A letter with this reference is registered as ' || v_dup || '. Confirm if this is another letter.'); end if;
  if v_owner is not null then perform app.eng_person(v_owner, 'owner'); if app.j_uuid(p, 'project_id') is not null and not app.person_can_read_project(v_owner, app.j_uuid(p, 'project_id')) then perform app.fail('invalid_input', app.person_name(v_owner) || ' cannot open this project.'); end if; end if;
  c := app.office_new(p_actor, 'letter_in', p ->> 'subject', coalesce(v_owner, case when app.j_uuid(p, 'project_id') is not null then (select pm_id from public.projects where id = app.j_uuid(p, 'project_id')) end), 'open',
    jsonb_build_object('project_id', p ->> 'project_id', 'due_at', app.j_ts(p, 'answer_by'), 'details', jsonb_strip_nulls(jsonb_build_object('sender', btrim(p ->> 'sender'), 'their_ref', app.j_text(p, 'their_ref'), 'received_at', v_at, 'channel', p ->> 'channel', 'proposed_answer_by', app.j_ts(p, 'answer_by')))));
  perform app.office_file(p_actor, c.id, v_doc, 'Letter received'); if c.owner_id is distinct from p_actor then perform app.office_tell(c.owner_id, c, 'action', 'A letter was given to you. Check the route and the answer date', 'verify', c.due_at); end if;
  return jsonb_build_object('case_id', c.id, 'ref', c.ref);
end $$;

create or replace function app.op_letter_accept(p_actor uuid, p jsonb)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare c public.office_cases := app.office_get(p_actor, p, 'letter_in', array['open']); v timestamptz := app.j_ts(p, 'answer_by');
begin
  if p_actor is distinct from c.owner_id then perform app.fail('forbidden', 'The owner of the letter checks it.'); end if; if not app.j_bool(p, 'no_answer') and v is null then perform app.fail('missing_fields', 'Enter the answer date, or state that no answer is needed.'); end if; if app.j_bool(p, 'no_answer') then perform app.require_fields(p, 'reason'); end if;
  update public.office_cases set due_at = case when app.j_bool(p, 'no_answer') then null else v end, details = details || jsonb_strip_nulls(jsonb_build_object('checked_at', now(), 'no_answer', app.j_text(p, 'reason'))) where id = c.id; perform app.cancel_timers('office_case', c.id, array['due']); if v is not null and not app.j_bool(p, 'no_answer') then perform app.set_timer('office_case', c.id, 'due', 'overdue', v); end if;
  perform app.close_inbox('office_case', c.id, 'verify'); perform app.log_event(p_actor, 'VA15.CHECK', 'office_case', c.id, c.ref, c.project_id, null, null, null, app.j_text(p, 'reason'), jsonb_build_object('answer_by', v, 'proposed', c.due_at)); if app.j_bool(p, 'no_answer') then perform app.office_state(p_actor, c.id, 'done', 'VA15.CLOSE', p ->> 'reason', 'No answer needed'); end if;
  return jsonb_build_object('case_id', c.id);
end $$;

create or replace function app.op_letter_draft(p_actor uuid, p jsonb)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare c public.office_cases; v_id uuid := app.j_uuid(p, 'case_id'); v_doc uuid := app.j_uuid(p, 'document_id'); d jsonb; a public.office_cases; v_answer uuid := app.j_uuid(p, 'answers_id');
begin
  perform app.require_fields(p, 'recipient', 'subject', 'document_id'); perform app.stock_evidence(p_actor, v_doc, 'Attach the letter.');
  if v_answer is not null then select * into a from public.office_cases where id = v_answer and kind = 'letter_in'; if not found or app.office_reach(p_actor, a) is null then perform app.fail('not_found', 'This item is unavailable.'); end if; end if;
  d := jsonb_strip_nulls(jsonb_build_object('recipient', btrim(p ->> 'recipient'), 'address', app.j_text(p, 'address'), 'signature', app.j_bool(p, 'signature', true), 'answers_id', v_answer, 'draft_id', v_doc, 'draft_revision', (select current_revision_id from public.documents where id = v_doc)));
  if v_id is null then c := app.office_new(p_actor, 'letter_out', p ->> 'subject', p_actor, 'open', jsonb_build_object('project_id', coalesce(app.j_text(p, 'project_id'), a.project_id::text), 'due_at', coalesce(app.j_ts(p, 'due_at'), a.due_at), 'details', d));
  else c := app.office_get(p_actor, p, 'letter_out', array['open', 'returned']); if p_actor is distinct from c.owner_id or c.details ? 'approved_at' then perform app.fail('forbidden', 'Only the author changes a letter before it is released.'); end if; update public.office_cases set details = d, title = btrim(p ->> 'subject'), state = 'open', version = version + 1 where id = c.id returning * into c; end if;
  perform app.office_file(p_actor, c.id, v_doc, 'Draft'); return jsonb_build_object('case_id', c.id, 'ref', c.ref);
end $$;

create or replace function app.op_letter_submit(p_actor uuid, p jsonb)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare c public.office_cases := app.office_get(p_actor, p, 'letter_out', array['open']); g jsonb; v_req uuid;
begin
  if p_actor is distinct from c.owner_id or c.details ? 'approved_at' then perform app.fail('forbidden', 'Only the author sends the letter for release.'); end if;
  if (select current_revision_id from public.documents where id = (c.details ->> 'draft_id')::uuid) is distinct from (c.details ->> 'draft_revision')::uuid then perform app.fail('stale_version', 'The draft has a newer version. Choose it again.'); end if;
  g := case when (c.details ->> 'signature')::boolean then '[{"requirement": "SIGN", "label": "Authorized signatory", "seq": 1}]'::jsonb when c.project_id is not null and (select pm_id from public.projects where id = c.project_id) not in (p_actor) then jsonb_build_array(jsonb_build_object('requirement', 'PM', 'label', 'Project manager', 'seq', 1)) else jsonb_build_array(app.supervisor_gate(p_actor, p_actor)) end;
  c := app.office_state(p_actor, c.id, 'asked', 'VA14.SUBMIT'); v_req := app.open_approval(p_actor, 'VA14', 'office_case', c.id, c.ref, c.version, c.project_id, c.title, c.details, g); return jsonb_build_object('case_id', c.id, 'request_id', v_req);
end $$;

create or replace function app.op_letter_send(p_actor uuid, p jsonb)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare c public.office_cases := app.office_get(p_actor, p, 'letter_out', array['open', 'outside']); v_doc uuid := app.j_uuid(p, 'document_id'); v_at timestamptz := coalesce(app.j_ts(p, 'sent_at'), now());
begin
  perform app.require_fields(p, 'method'); if not (app.stock_role(p_actor, 'DOC') or (app.person_has_role(p_actor, 'MGT') and not exists (select 1 from app.people_with_role('DOC')))) then perform app.fail('forbidden', 'Document control sends letters.'); end if;
  if not c.details ? 'approved_at' then perform app.fail('policy_hold', 'This letter is not released yet.'); end if; if c.details ? 'sent_at' and not c.details ? 'failed_at' then perform app.fail('invalid_transition', 'This letter was already sent. Record what happened to it.'); end if; if v_at > now() + interval '5 minutes' or v_at < (c.details ->> 'approved_at')::timestamptz then perform app.fail('invalid_input', 'Enter the real time after the release.'); end if;
  if (c.details ->> 'signature')::boolean then perform app.stock_evidence(p_actor, v_doc, 'Attach the signed letter.'); end if; if v_doc is not null then perform app.office_file(p_actor, c.id, v_doc, 'Signed letter as sent'); end if;
  update public.office_cases set details = (details - 'failed_at') || jsonb_strip_nulls(jsonb_build_object('sent_at', v_at, 'method', btrim(p ->> 'method'), 'tracking', app.j_text(p, 'tracking'), 'sent_by', p_actor)) where id = c.id;
  perform app.office_note(p_actor, c.id, 'sent', 'Sent by ' || btrim(p ->> 'method'), jsonb_strip_nulls(jsonb_build_object('tracking', app.j_text(p, 'tracking'))), v_doc, v_at); c := app.office_state(p_actor, c.id, 'outside', 'VA14.SEND');
  if c.owner_id <> p_actor then perform app.office_tell(c.owner_id, c, 'info', 'Your letter was sent', 'sent'); end if; return jsonb_build_object('case_id', c.id);
end $$;

create or replace function app.op_letter_delivered(p_actor uuid, p jsonb)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare c public.office_cases := app.office_get(p_actor, p, 'letter_out', array['outside']); v_at timestamptz := app.j_ts(p, 'at'); a public.office_cases; v_ok boolean := app.j_bool(p, 'delivered');
begin
  perform app.require_fields(p, 'at', 'text'); if not (app.stock_role(p_actor, 'DOC') or p_actor = c.owner_id or app.person_has_role(p_actor, 'MGT')) then perform app.fail('forbidden', 'Document control or the author records the delivery.'); end if; if v_at < (c.details ->> 'sent_at')::timestamptz or v_at > now() + interval '5 minutes' then perform app.fail('invalid_input', 'Enter the real time after sending.'); end if;
  if v_ok then perform app.stock_evidence(p_actor, app.j_uuid(p, 'document_id'), 'Attach the proof of delivery. A sent message proves nothing about receipt.'); end if; perform app.office_file(p_actor, c.id, app.j_uuid(p, 'document_id'), case when v_ok then 'Proof of delivery' else 'Failed delivery' end); perform app.office_note(p_actor, c.id, case when v_ok then 'delivered' else 'failed' end, p ->> 'text', '{}'::jsonb, app.j_uuid(p, 'document_id'), v_at);
  if v_ok then update public.office_cases set details = details || jsonb_build_object('delivered_at', v_at) where id = c.id; c := app.office_state(p_actor, c.id, 'done', 'VA14.DELIVERED', null, 'Delivered');
    select * into a from public.office_cases where id = (c.details ->> 'answers_id')::uuid; if a.closed_at is null and a.id is not null then update public.office_cases set details = details || jsonb_build_object('answered_by', c.ref, 'answer_id', c.id) where id = a.id; perform app.office_state(p_actor, a.id, 'done', 'VA15.CLOSE', null, 'Answered with ' || c.ref); end if;
  else update public.office_cases set details = details || jsonb_build_object('failed_at', v_at) where id = c.id; c := app.office_state(p_actor, c.id, 'open', 'VA14.FAILED', p ->> 'text'); perform app.office_tell(x, c, 'action', 'A letter did not arrive. Send it again', 'send') from (select c.owner_id x union select y from app.people_with_role('DOC') y) q where x <> p_actor; end if;
  return jsonb_build_object('case_id', c.id);
end $$;

-- ---------------------------------------------------------------------------------------------
-- Meetings and minutes (VA11, VA12)
-- ---------------------------------------------------------------------------------------------
create table public.office_attendees (
  case_id   uuid not null references public.office_cases(id),
  person_id uuid not null references public.people(id),
  answer    text check (answer in ('yes', 'no')),
  note      text,
  answered_at timestamptz,
  present   boolean,
  primary key (case_id, person_id)
);
create index office_attendees_person_idx on public.office_attendees (person_id);

create or replace function app.op_meeting_save(p_actor uuid, p jsonb)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare c public.office_cases; v_id uuid := app.j_uuid(p, 'case_id'); v_at timestamptz := app.j_ts(p, 'at'); v_end timestamptz := app.j_ts(p, 'until'); v_chair uuid := app.j_uuid(p, 'chair_id'); v_who uuid; v_people uuid[]; d jsonb; v_warn text; v_moved boolean := false;
begin
  perform app.require_fields(p, 'title', 'at', 'until', 'chair_id', 'agenda'); if v_end <= v_at then perform app.fail('invalid_input', 'The end must be after the start.'); end if; if v_id is null and v_at < now() - interval '1 day' then perform app.fail('invalid_input', 'The time has passed.'); end if; perform app.eng_person(v_chair, 'chair');
  select array_agg(distinct x) into v_people from (select value::uuid x from jsonb_array_elements_text(coalesce(p -> 'people', '[]'::jsonb)) union select v_chair union select p_actor) q; if exists (select 1 from unnest(v_people) x where not app.person_is_active(x)) then perform app.fail('invalid_input', 'Choose active employees.'); end if;
  if app.j_uuid(p, 'project_id') is not null and exists (select 1 from unnest(v_people) x where not app.person_can_read_project(x, app.j_uuid(p, 'project_id'))) then perform app.fail('invalid_input', 'Somebody invited cannot open this project.'); end if;
  d := jsonb_strip_nulls(jsonb_build_object('at', v_at, 'until', v_end, 'place', app.j_text(p, 'place'), 'agenda', btrim(p ->> 'agenda'), 'chair_id', v_chair, 'guests', app.j_text(p, 'guests')));
  if v_id is null then c := app.office_new(p_actor, 'meeting', p ->> 'title', p_actor, 'open', jsonb_build_object('project_id', p ->> 'project_id', 'backup_id', v_chair, 'due_at', app.working_days_on(v_end, 1), 'details', d));
  else c := app.office_get(p_actor, p, 'meeting', array['open']); if not (p_actor = c.owner_id or app.person_has_role(p_actor, 'MGT')) then perform app.fail('forbidden', 'The organizer changes the meeting.'); end if; v_moved := c.details ->> 'at' is distinct from d ->> 'at' or c.details ->> 'place' is distinct from d ->> 'place';
    update public.office_cases set title = btrim(p ->> 'title'), details = d, backup_id = nullif(v_chair, owner_id), due_at = app.working_days_on(v_end, 1), version = version + 1 where id = c.id returning * into c; perform app.cancel_timers('office_case', c.id); perform app.set_timer('office_case', c.id, 'due', 'overdue', c.due_at); perform app.log_event(p_actor, 'VA11.CHANGE', 'office_case', c.id, c.ref, c.project_id, null, null, c.version); end if;
  delete from public.office_attendees where case_id = c.id and not person_id = any (v_people);
  foreach v_who in array v_people loop
    insert into public.office_attendees (case_id, person_id, answer, answered_at) values (c.id, v_who, case when v_who = p_actor then 'yes' end, case when v_who = p_actor then now() end) on conflict (case_id, person_id) do update set answer = case when v_moved and public.office_attendees.person_id <> p_actor then null else public.office_attendees.answer end;
    if v_who <> p_actor and (v_id is null or v_moved) then perform app.office_tell(v_who, c, 'action', case when v_moved then 'A meeting was moved. Answer again' else 'You are invited to a meeting' end, 'answer', v_at); end if; end loop;
  select string_agg(app.person_name(x), ', ') into v_warn from unnest(v_people) x where app.is_away(x, app.business_date(v_at)) or exists (select 1 from public.office_attendees a join public.office_cases o on o.id = a.case_id where a.person_id = x and o.id <> c.id and o.state = 'open' and a.answer is distinct from 'no' and (o.details ->> 'at')::timestamptz < v_end and (o.details ->> 'until')::timestamptz > v_at);
  return jsonb_build_object('case_id', c.id, 'ref', c.ref, 'warning', 'Not free at that time: ' || v_warn || '.');
end $$;

create or replace function app.op_meeting_answer(p_actor uuid, p jsonb)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare c public.office_cases := app.office_get(p_actor, p, 'meeting', array['open']); v text := p ->> 'answer';
begin
  perform app.require_fields(p, 'answer'); if v not in ('yes', 'no') then perform app.fail('invalid_input', 'Choose your answer.'); end if; if v = 'no' then perform app.require_fields(p, 'note'); end if; update public.office_attendees set answer = v, note = app.j_text(p, 'note'), answered_at = now() where case_id = c.id and person_id = p_actor; if not found then perform app.fail('forbidden', 'You are not invited.'); end if;
  perform app.close_inbox('office_case', c.id, 'answer', p_actor); if v = 'no' then perform app.office_tell(c.owner_id, c, 'info', app.person_name(p_actor) || ' cannot attend', 'declined'); end if; return jsonb_build_object('case_id', c.id);
end $$;

-- Notes and proposed actions. They bind nobody.
create or replace function app.op_minutes_save(p_actor uuid, p jsonb)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare c public.office_cases := app.office_get(p_actor, p, 'meeting', array['open', 'check']); x jsonb; v_actions jsonb := coalesce(p -> 'actions', '[]'::jsonb);
begin
  perform app.require_fields(p, 'decisions'); if not (p_actor in (c.owner_id, (c.details ->> 'chair_id')::uuid) or (app.stock_role(p_actor, 'DOC') and exists (select 1 from public.office_attendees where case_id = c.id and person_id = p_actor))) then perform app.fail('forbidden', 'The organizer, the chair or document control writes the minutes.'); end if; if (c.details ->> 'at')::timestamptz > now() then perform app.fail('invalid_transition', 'The meeting has not started yet.'); end if;
  for x in select value from jsonb_array_elements(v_actions) loop if app.j_text(x, 'title') is null or app.j_text(x, 'result') is null then perform app.fail('missing_fields', 'Every action needs a title and an expected result.'); end if; if app.j_uuid(x, 'person_id') is not null and not app.person_is_active(app.j_uuid(x, 'person_id')) then perform app.fail('invalid_input', 'Choose an active employee.'); end if; end loop;
  if p ? 'present' then update public.office_attendees set present = person_id::text in (select value from jsonb_array_elements_text(p -> 'present')) where case_id = c.id; end if; if app.j_uuid(p, 'document_id') is not null then perform app.office_file(p_actor, c.id, app.j_uuid(p, 'document_id'), 'Notes'); end if;
  perform app.office_note(p_actor, c.id, 'minutes', p ->> 'decisions', jsonb_build_object('actions', v_actions, 'open_points', app.j_text(p, 'open_points')), app.j_uuid(p, 'document_id')); c := app.office_state(p_actor, c.id, 'check', 'VA12.DRAFT');
  if (c.details ->> 'chair_id')::uuid <> p_actor then perform app.office_tell((c.details ->> 'chair_id')::uuid, c, 'decision', 'Check and confirm the minutes', 'confirm', c.due_at); end if; return jsonb_build_object('case_id', c.id);
end $$;

create or replace function app.op_minutes_confirm(p_actor uuid, p jsonb)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare c public.office_cases := app.office_get(p_actor, p, 'meeting', array['check']); n public.office_notes; x jsonb; t jsonb; v_list jsonb := '[]'::jsonb; v_div uuid;
begin
  if p_actor <> (c.details ->> 'chair_id')::uuid then perform app.fail('forbidden', 'Only the chair confirms the minutes.'); end if; select * into n from public.office_notes where case_id = c.id and kind = 'minutes' order by recorded_at desc, id desc limit 1; if n.id::text is distinct from p ->> 'minutes_id' then perform app.fail('stale_version', 'The minutes changed. Read them again.'); end if;
  if not app.j_bool(p, 'accept') then perform app.require_fields(p, 'reason'); c := app.office_state(p_actor, c.id, 'open', 'VA12.RETURN', p ->> 'reason'); perform app.office_tell(n.author_id, c, 'action', 'The minutes need a correction', 'minutes'); return jsonb_build_object('case_id', c.id); end if;
  -- each action becomes a request. The receiving lead accepts it, names the person and sets the date.
  for x in select value from jsonb_array_elements(n.data -> 'actions') loop
    v_div := coalesce(app.division_of(app.j_uuid(x, 'person_id')), c.division_id);
    t := app.op_task_save_draft(p_actor, jsonb_strip_nulls(jsonb_build_object('title', x ->> 'title', 'intended_result', x ->> 'result', 'description', 'From meeting ' || c.ref || '. ' || c.title || coalesce('. Proposed for ' || app.person_name(app.j_uuid(x, 'person_id')), ''), 'project_id', c.project_id, 'process_id', case when c.project_id is null then c.process_id end, 'receiving_division_id', v_div, 'requested_date', app.report_cutoff(app.j_date(x, 'due_on')), 'request_reason', 'Decided in meeting ' || c.ref)));
    perform app.op_task_request(p_actor, jsonb_build_object('task_id', t ->> 'task_id', 'confirm_not_duplicate', true)); v_list := v_list || jsonb_build_array(jsonb_build_object('task_id', t ->> 'task_id')); end loop;
  update public.office_cases set details = details || jsonb_build_object('minutes_id', n.id, 'tasks', v_list) where id = c.id; c := app.office_state(p_actor, c.id, 'done', 'VA12.CONFIRM', null, 'Minutes confirmed', jsonb_build_object('actions', jsonb_array_length(v_list)));
  perform app.office_tell(a.person_id, c, 'info', 'The minutes of a meeting are confirmed', 'minutes') from public.office_attendees a where a.case_id = c.id and a.person_id <> p_actor; return jsonb_build_object('case_id', c.id, 'tasks', v_list);
end $$;

-- ---------------------------------------------------------------------------------------------
-- Notices and company rules (VA13, VA27)
-- ---------------------------------------------------------------------------------------------
create table public.office_receipts (
  case_id   uuid not null references public.office_cases(id),
  person_id uuid not null references public.people(id),
  due_at    timestamptz,
  opened_at timestamptz,
  acknowledged_at timestamptz,
  question  text,
  asked_at  timestamptz,
  answer    text,
  answered_by uuid references public.people(id),
  withdrawn_at timestamptz,
  primary key (case_id, person_id)
);
create index office_receipts_person_idx on public.office_receipts (person_id) where acknowledged_at is null and withdrawn_at is null;

create or replace function app.notice_people(c public.office_cases)
returns setof uuid language sql stable security definer set search_path = '' as $$
  select p.id from public.people p where p.status = 'active' and not p.is_service_account and case c.details ->> 'audience' when 'all' then true when 'division' then p.primary_division_id = c.division_id else c.details -> 'people' ? p.id::text end
$$;

create or replace function app.op_memo_save(p_actor uuid, p jsonb)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare c public.office_cases; o public.office_cases; v_type text := p ->> 'type'; v_doc uuid := app.j_uuid(p, 'document_id'); v_issuer uuid := coalesce(app.j_uuid(p, 'issuer_id'), p_actor); v_aud text := p ->> 'audience'; d jsonb; v_req uuid; g jsonb; v_id uuid := app.j_uuid(p, 'case_id');
begin
  perform app.require_fields(p, 'type', 'title', 'summary', 'audience', 'document_id'); if v_type not in ('memo', 'policy') or v_aud not in ('all', 'division', 'people') then perform app.fail('invalid_input', 'Choose the kind and who receives it.'); end if; if not (app.stock_role(p_actor, 'DOC') or app.person_has_role(p_actor, 'MGT') or app.stock_role(p_actor, 'LEAD')) then perform app.fail('forbidden', 'Document control, a lead or management prepares a notice.'); end if;
  if not (app.person_has_role(v_issuer, 'MGT') or app.stock_role(v_issuer, 'LEAD')) then perform app.fail('invalid_input', 'A lead or a manager issues a notice.'); end if; if v_aud = 'division' and app.j_uuid(p, 'division_id') is null then perform app.fail('missing_fields', 'Choose the division.'); end if; if v_aud = 'people' and jsonb_array_length(coalesce(p -> 'people', '[]'::jsonb)) = 0 then perform app.fail('missing_fields', 'Choose the people.'); end if;
  if v_aud = 'all' and not app.person_has_role(v_issuer, 'MGT') then perform app.fail('invalid_input', 'A manager issues a notice to everybody.'); end if;
  perform app.stock_evidence(p_actor, v_doc, 'Attach the approved text.'); if exists (select 1 from public.documents where id = v_doc and access_class = 'LIMITED') then perform app.fail('policy_hold', 'This record is private. File the text of a notice under company policies or office records.'); end if;
  if app.j_uuid(p, 'replaces_id') is not null then select * into o from public.office_cases where id = app.j_uuid(p, 'replaces_id') and kind = 'notice' and state in ('open', 'done') and not details ? 'replaced_by'; if not found or app.office_reach(p_actor, o) is null then perform app.fail('invalid_input', 'Choose the notice in force.'); end if; end if;
  d := jsonb_strip_nulls(jsonb_build_object('type', v_type, 'summary', btrim(p ->> 'summary'), 'audience', v_aud, 'people', case when v_aud = 'people' then p -> 'people' end, 'issuer_id', v_issuer, 'document_id', v_doc, 'revision_id', (select current_revision_id from public.documents where id = v_doc), 'effective_on', app.j_date(p, 'effective_on'), 'confirm_by', app.j_date(p, 'confirm_by'), 'replaces_id', o.id, 'ask_again', app.j_bool(p, 'ask_again', true)));
  if v_id is null then c := app.office_new(p_actor, 'notice', p ->> 'title', v_issuer, 'asked', jsonb_build_object('division_id', p ->> 'division_id', 'details', d)); else c := app.office_get(p_actor, p, 'notice', array['returned']); if p_actor <> c.requester_id then perform app.fail('forbidden', 'Only the author corrects this.'); end if; update public.office_cases set title = btrim(p ->> 'title'), details = d, division_id = app.j_uuid(p, 'division_id'), owner_id = v_issuer where id = c.id; c := app.office_state(p_actor, c.id, 'asked', 'VA13.SUBMIT'); end if;
  perform app.office_file(p_actor, c.id, v_doc, 'Text');
  if v_type = 'policy' then g := '[{"requirement": "MGT", "label": "Management", "seq": 1}]'; elsif v_issuer <> p_actor then g := jsonb_build_array(jsonb_build_object('requirement', 'LEAD', 'label', 'Issuer', 'designated', v_issuer, 'seq', 1)); else return app.notice_publish(p_actor, c.id); end if;
  v_req := app.open_approval(p_actor, case v_type when 'policy' then 'VA27' else 'VA13' end, 'office_case', c.id, c.ref, c.version, null, c.title, d, g); return jsonb_build_object('case_id', c.id, 'ref', c.ref, 'request_id', v_req);
end $$;

create or replace function app.notice_publish(p_actor uuid, p_case uuid)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare c public.office_cases; o public.office_cases; v_due timestamptz; v_who uuid; v_seen boolean; v_ask boolean;
begin
  select * into c from public.office_cases where id = p_case for update; if (select current_revision_id from public.documents where id = (c.details ->> 'document_id')::uuid) is distinct from (c.details ->> 'revision_id')::uuid then perform app.fail('stale_version', 'The text has a newer version than the one submitted. Return it and submit the new version.'); end if;
  v_due := coalesce(app.report_cutoff((c.details ->> 'confirm_by')::date), app.working_days_on(now(), app.policy_int('office.notice_days', 5))); select * into o from public.office_cases where id = (c.details ->> 'replaces_id')::uuid for update; v_ask := (c.details ->> 'ask_again')::boolean;
  if o.id is not null and o.details ? 'replaced_by' then perform app.fail('stale_version', 'Another version replaced this notice in the meantime.'); end if;
  update public.office_cases set details = details || jsonb_build_object('published_at', now()), due_at = v_due where id = c.id; perform app.set_timer('office_case', c.id, 'due', 'overdue', v_due); c := app.office_state(p_actor, c.id, 'open', 'VA13.PUBLISH');
  for v_who in select app.notice_people(c) loop
    v_seen := o.id is not null and not v_ask and exists (select 1 from public.office_receipts where case_id = o.id and person_id = v_who and acknowledged_at is not null); if v_seen then continue; end if;
    insert into public.office_receipts (case_id, person_id, due_at, acknowledged_at, opened_at) values (c.id, v_who, v_due, case when v_who = p_actor then now() end, case when v_who = p_actor then now() end); if v_who <> p_actor then perform app.office_tell(v_who, c, 'action', case when o.id is not null then 'A company rule changed. Read the new version' else 'Read a notice and confirm that you received it' end, 'receive', v_due); end if; end loop;
  if o.id is not null then -- earlier confirmations stay as they are
    update public.office_receipts set withdrawn_at = now() where case_id = o.id and acknowledged_at is null and withdrawn_at is null; update public.office_cases set details = details || jsonb_build_object('replaced_by', c.id, 'replaced_ref', c.ref) where id = o.id; perform app.close_inbox('office_case', o.id);
    if o.closed_at is null then perform app.office_state(p_actor, o.id, 'done', 'VA13.REPLACED', null, 'Replaced by ' || c.ref); else perform app.log_event(p_actor, 'VA13.REPLACED', 'office_case', o.id, o.ref); end if; end if;
  perform app.notice_try_close(c.id); return jsonb_build_object('case_id', c.id, 'ref', c.ref);
end $$;
create or replace function app.notice_try_close(p_case uuid)
returns void language plpgsql security definer set search_path = '' as $$
begin if exists (select 1 from public.office_cases where id = p_case and state = 'open' and details ? 'published_at') and not exists (select 1 from public.office_receipts r join public.people p on p.id = r.person_id where r.case_id = p_case and r.acknowledged_at is null and r.withdrawn_at is null and p.status = 'active') then perform app.office_state(coalesce(app.current_actor(), app.bot_id()), p_case, 'done', 'VA13.CLOSE', null, 'Everybody confirmed'); end if; end $$;

create or replace function app.op_memo_receive(p_actor uuid, p jsonb)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare c public.office_cases := app.office_get(p_actor, p, 'notice'); r public.office_receipts;
begin
  select * into r from public.office_receipts where case_id = c.id and person_id = p_actor for update; if not found or r.withdrawn_at is not null then perform app.fail('invalid_transition', 'Nothing is asked from you here.'); end if;
  if app.j_text(p, 'question') is not null then update public.office_receipts set question = btrim(p ->> 'question'), asked_at = now(), answer = null, opened_at = coalesce(opened_at, now()) where case_id = c.id and person_id = p_actor; perform app.office_tell(c.owner_id, c, 'action', 'A question about a notice', 'question:' || p_actor::text); return jsonb_build_object('case_id', c.id); end if;
  if r.acknowledged_at is not null then return jsonb_build_object('case_id', c.id); end if; if not app.j_bool(p, 'received') then perform app.fail('missing_fields', 'Confirm that you received and read it.'); end if;
  update public.office_receipts set acknowledged_at = now(), opened_at = coalesce(opened_at, now()) where case_id = c.id and person_id = p_actor; perform app.close_inbox('office_case', c.id, 'receive', p_actor); perform app.log_event(p_actor, 'VA13.RECEIVED', 'office_case', c.id, c.ref); perform app.notice_try_close(c.id); return jsonb_build_object('case_id', c.id);
end $$;
create or replace function app.op_memo_reply(p_actor uuid, p jsonb)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare c public.office_cases := app.office_get(p_actor, p, 'notice');
begin
  perform app.require_fields(p, 'person_id', 'answer'); if not app.office_leads(p_actor, c) then perform app.fail('forbidden', 'The issuer answers.'); end if; update public.office_receipts set answer = btrim(p ->> 'answer'), answered_by = p_actor where case_id = c.id and person_id = app.j_uuid(p, 'person_id') and question is not null; if not found then perform app.fail('not_found', 'There is no question.'); end if;
  perform app.close_inbox('office_case', c.id, 'question:' || (p ->> 'person_id')); perform app.notify(app.j_uuid(p, 'person_id'), 'info', 'Your question was answered', c.title, 'office_case', c.id, c.ref, 'answer', 'notice-answer:' || gen_random_uuid()::text); return jsonb_build_object('case_id', c.id);
end $$;
create or replace function app.op_memo_close(p_actor uuid, p jsonb)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare c public.office_cases := app.office_get(p_actor, p, 'notice', array['open']); v int;
begin
  perform app.require_fields(p, 'reason'); if not app.office_leads(p_actor, c) then perform app.fail('forbidden', 'The issuer closes the notice.'); end if; select count(*) into v from public.office_receipts where case_id = c.id and acknowledged_at is null and withdrawn_at is null;
  perform app.office_state(p_actor, c.id, 'done', 'VA13.CLOSE', p ->> 'reason', v || ' not confirmed'); return jsonb_build_object('case_id', c.id);
end $$;

-- ---------------------------------------------------------------------------------------------
-- Travel (VA23)
-- ---------------------------------------------------------------------------------------------
create table public.office_travel_money (
  case_id    uuid not null references public.office_cases(id),
  advance_id uuid references public.buy_advances(id),
  settlement_id uuid references public.buy_settlements(id),
  linked_by  uuid references public.people(id),
  linked_at  timestamptz not null default now(),
  check (num_nonnulls(advance_id, settlement_id) = 1)
);
create unique index office_travel_money_advance_key on public.office_travel_money (advance_id) where advance_id is not null;
create unique index office_travel_money_settlement_key on public.office_travel_money (settlement_id) where settlement_id is not null;
create index office_travel_money_case_idx on public.office_travel_money (case_id);

create or replace function app.op_travel_request(p_actor uuid, p jsonb)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare c public.office_cases; v_id uuid := app.j_uuid(p, 'case_id'); v_cost numeric := coalesce(app.j_num(p, 'cost'), 0); d jsonb; g jsonb; v_req uuid; a date := app.j_date(p, 'starts_on'); b date := app.j_date(p, 'ends_on');
begin
  perform app.require_fields(p, 'destination', 'purpose', 'starts_on', 'ends_on', 'itinerary', 'result'); if b < a then perform app.fail('invalid_input', 'The last day is before the first day.'); end if; if v_id is null and a < app.business_date() then perform app.fail('invalid_input', 'The first day has passed.'); end if; if v_cost < 0 then perform app.fail('invalid_input', 'The cost cannot be negative.'); end if; if v_cost > 0 then perform app.require_fields(p, 'currency', 'cost_basis'); end if;
  if app.leave_overlap(p_actor, null, a, b, 'full', null, null, true) is not null then perform app.fail('duplicate', 'You have approved leave on these dates.'); end if;
  d := jsonb_strip_nulls(jsonb_build_object('destination', btrim(p ->> 'destination'), 'purpose', btrim(p ->> 'purpose'), 'starts_on', a, 'ends_on', b, 'itinerary', btrim(p ->> 'itinerary'), 'result', btrim(p ->> 'result'), 'cost', v_cost, 'currency', upper(app.j_text(p, 'currency')), 'cost_basis', app.j_text(p, 'cost_basis'), 'advance', app.j_bool(p, 'advance')));
  if v_id is null then c := app.office_new(p_actor, 'travel', 'Trip to ' || btrim(p ->> 'destination'), p_actor, 'asked', jsonb_build_object('person_id', p_actor, 'project_id', p ->> 'project_id', 'due_at', app.working_days_on(app.report_cutoff(b), 3), 'details', d));
  else c := app.office_get(p_actor, p, 'travel', array['returned']); if c.person_id <> p_actor then perform app.fail('forbidden', 'Only the traveller corrects this request.'); end if; update public.office_cases set details = d, title = 'Trip to ' || btrim(p ->> 'destination'), due_at = app.working_days_on(app.report_cutoff(b), 3) where id = c.id; perform app.cancel_timers('office_case', c.id); c := app.office_state(p_actor, c.id, 'asked', 'VA23.REQUEST'); perform app.set_timer('office_case', c.id, 'due', 'overdue', c.due_at); end if;
  g := jsonb_build_array(app.supervisor_gate(p_actor, p_actor)); if v_cost > 0 then g := g || '[{"requirement": "FIN", "label": "Financial approval", "seq": 2}]'; end if;
  v_req := app.open_approval(p_actor, 'VA23', 'office_case', c.id, c.ref, c.version, c.project_id, c.title, d, g); return jsonb_build_object('case_id', c.id, 'ref', c.ref, 'request_id', v_req);
end $$;

create or replace function app.op_travel_report(p_actor uuid, p jsonb)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare c public.office_cases := app.office_get(p_actor, p, 'travel', array['open']);
begin
  perform app.require_fields(p, 'text', 'reached'); if p_actor <> c.person_id then perform app.fail('forbidden', 'The traveller reports the result.'); end if; if (c.details ->> 'starts_on')::date > app.business_date() then perform app.fail('invalid_transition', 'The trip has not started yet.'); end if;
  perform app.office_file(p_actor, c.id, app.j_uuid(p, 'document_id'), 'Trip report'); perform app.office_note(p_actor, c.id, 'result', p ->> 'text', jsonb_build_object('reached', p ->> 'reached', 'no_cost', app.j_bool(p, 'no_cost')), app.j_uuid(p, 'document_id')); update public.office_cases set details = details || jsonb_build_object('reported_at', now(), 'reached', p ->> 'reached', 'no_cost', app.j_bool(p, 'no_cost')) where id = c.id; c := app.office_state(p_actor, c.id, 'check', 'VA23.REPORT');
  perform app.office_tell(x, c, 'action', 'A trip is reported. Check the result and the money', 'settle') from (select app.supervisor_of(c.person_id) x union select y from app.people_with_role('ACC') y where (c.details ->> 'cost')::numeric > 0) q where x <> p_actor; return jsonb_build_object('case_id', c.id);
end $$;
create or replace function app.op_travel_money(p_actor uuid, p jsonb)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare c public.office_cases := app.office_get(p_actor, p, 'travel', array['open', 'check']); v_a uuid := coalesce(app.j_uuid(p, 'advance_id'), case when p ->> 'money' like 'a:%' then substr(p ->> 'money', 3)::uuid end); v_s uuid := coalesce(app.j_uuid(p, 'settlement_id'), case when p ->> 'money' like 's:%' then substr(p ->> 'money', 3)::uuid end); -- the form offers both in one list
begin
  if num_nonnulls(v_a, v_s) <> 1 then perform app.fail('missing_fields', 'Choose an advance or an expense.'); end if; if not (p_actor = c.person_id or app.stock_role(p_actor, 'ACC')) then perform app.fail('forbidden', 'The traveller or an accountant links the money.'); end if;
  if v_a is not null and not exists (select 1 from public.buy_advances where id = v_a and holder_id = c.person_id) or v_s is not null and not exists (select 1 from public.buy_settlements where id = v_s and person_id = c.person_id and advance_id is null) then perform app.fail('invalid_input', 'Choose money of this traveller.'); end if; if exists (select 1 from public.office_travel_money where advance_id = v_a or settlement_id = v_s) then perform app.fail('duplicate', 'This is already linked to a trip.'); end if;
  insert into public.office_travel_money (case_id, advance_id, settlement_id, linked_by) values (c.id, v_a, v_s, p_actor); perform app.log_event(p_actor, 'VA23.MONEY', 'office_case', c.id, c.ref, c.project_id); return jsonb_build_object('case_id', c.id);
end $$;
create or replace function app.op_travel_close(p_actor uuid, p jsonb)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare c public.office_cases := app.office_get(p_actor, p, 'travel', array['check']); v_cost boolean := (c.details ->> 'cost')::numeric > 0; v_open text;
begin
  if p_actor = c.person_id or not (app.supervises(p_actor, c.person_id) or app.stock_role(p_actor, 'ACC')) then perform app.fail('forbidden', 'The supervisor or an accountant closes a trip.'); end if;
  select string_agg(x, ', ') into v_open from (select a.ref || ', ' || a.currency || ' ' || to_char(app.advance_balance(a.id), 'FM999,999,999,990.00') || ' open' x from public.office_travel_money m join public.buy_advances a on a.id = m.advance_id where m.case_id = c.id and a.state = 'open' union all select s.ref || ' not checked' from public.office_travel_money m join public.buy_settlements s on s.id = m.settlement_id where m.case_id = c.id and s.state in ('reported', 'disputed')) q;
  if v_open is not null then perform app.fail('policy_hold', 'The money is not settled: ' || v_open || '.'); end if; if v_cost and not exists (select 1 from public.office_travel_money where case_id = c.id) and not (c.details ->> 'no_cost')::boolean then perform app.fail('policy_hold', 'Link the advance or the expenses of this trip first.'); end if;
  perform app.office_state(p_actor, c.id, 'done', 'VA23.CLOSE', app.j_text(p, 'note'), case c.details ->> 'reached' when 'yes' then 'Result reached' when 'partly' then 'Result partly reached' else 'Result not reached' end); return jsonb_build_object('case_id', c.id);
end $$;

-- ---------------------------------------------------------------------------------------------
-- Office supplies (VA20). Stock and purchases keep their own records.
-- ---------------------------------------------------------------------------------------------
create or replace function app.op_supplies_ask(p_actor uuid, p jsonb)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare c public.office_cases; i public.stock_items; v_qty numeric := app.j_num(p, 'quantity'); v_owner uuid;
begin
  perform app.require_fields(p, 'quantity', 'purpose', 'needed_on'); if v_qty <= 0 then perform app.fail('invalid_input', 'The quantity must be greater than zero.'); end if; if app.j_uuid(p, 'item_id') is null then perform app.require_fields(p, 'description', 'unit'); else select * into i from public.stock_items where id = app.j_uuid(p, 'item_id') and state in ('active', 'provisional'); if not found then perform app.fail('invalid_input', 'Choose an item in use.'); end if; perform app.stock_check_quantity(i, v_qty); end if;
  if app.j_date(p, 'needed_on') < app.business_date() then perform app.fail('invalid_input', 'The date has passed.'); end if; select x into v_owner from app.people_with_role('STORE') x where x <> p_actor order by app.is_away(x), x limit 1;
  c := app.office_new(p_actor, 'supplies', app.qty_text(v_qty, coalesce(i.unit, app.j_text(p, 'unit'))) || ' ' || coalesce(i.name, app.j_text(p, 'description')), v_owner, 'open', jsonb_build_object('due_at', app.report_cutoff(app.j_date(p, 'needed_on')), 'details', jsonb_strip_nulls(jsonb_build_object('item_id', i.id, 'description', coalesce(i.name, app.j_text(p, 'description')), 'unit', coalesce(i.unit, app.j_text(p, 'unit')), 'quantity', v_qty, 'purpose', btrim(p ->> 'purpose')))));
  perform app.office_tell(c.owner_id, c, 'action', 'Somebody needs office supplies', 'supply', c.due_at); return jsonb_build_object('case_id', c.id, 'ref', c.ref);
end $$;
create or replace function app.op_supplies_give(p_actor uuid, p jsonb)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare c public.office_cases := app.office_get(p_actor, p, 'supplies', array['open', 'outside']); v jsonb;
begin
  if app.j_text(p, 'from') is not null then p := p || jsonb_build_object('location_id', split_part(p ->> 'from', ':', 1), 'batch_id', split_part(p ->> 'from', ':', 2)); end if; -- place and lot in one choice
  if not app.stock_role(p_actor, 'STORE') then perform app.fail('forbidden', 'The store hands out supplies.'); end if; if c.details ? 'issue_id' then perform app.fail('invalid_transition', 'These goods were already handed out.'); end if;
  if c.details ? 'item_id' and not exists (select 1 from public.stock_batches where id = app.j_uuid(p, 'batch_id') and item_id = (c.details ->> 'item_id')::uuid) and app.j_text(p, 'note') is null then perform app.fail('missing_fields', 'This is another item. Say why it serves the need.'); end if;
  v := app.op_issue_send(p_actor, jsonb_build_object('location_id', p ->> 'location_id', 'batch_id', p ->> 'batch_id', 'quantity', p ->> 'quantity', 'purpose', coalesce(app.j_text(p, 'purpose'), 'consumption'), 'due_on', p ->> 'due_on', 'holder_id', c.requester_id, 'accurate_work', false, 'note', app.j_text(p, 'note')));
  update public.office_cases set details = details || jsonb_build_object('issue_id', v ->> 'issue_id') where id = c.id; c := app.office_state(p_actor, c.id, 'check', 'VA20.GIVE'); perform app.office_tell(c.requester_id, c, 'action', 'Your supplies are ready. Confirm what you received', 'receive'); return jsonb_build_object('case_id', c.id, 'issue_id', v ->> 'issue_id');
end $$;
create or replace function app.op_supplies_buy(p_actor uuid, p jsonb)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare c public.office_cases := app.office_get(p_actor, p, 'supplies', array['open']); v jsonb;
begin
  if not app.stock_role(p_actor, 'STORE') then perform app.fail('forbidden', 'The store confirms that something must be bought.'); end if; if c.details ? 'request_id' then perform app.fail('duplicate', 'A purchase was already requested.'); end if;
  v := app.op_request_save(p_actor, jsonb_strip_nulls(jsonb_build_object('title', c.title, 'purpose', c.ref || ': ' || (c.details ->> 'purpose'), 'item_id', c.details ->> 'item_id', 'description', c.details ->> 'description', 'specification', coalesce(app.j_text(p, 'specification'), c.details ->> 'description'), 'unit', c.details ->> 'unit', 'quantity', coalesce(app.j_text(p, 'quantity'), c.details ->> 'quantity'), 'needed_on', app.business_date(greatest(c.due_at, now())), 'technical', false, 'routine_reason', 'Office supplies', 'location_id', p ->> 'location_id')));
  update public.office_cases set details = details || jsonb_build_object('request_id', v ->> 'request_id', 'request_ref', v ->> 'ref') where id = c.id; c := app.office_state(p_actor, c.id, 'outside', 'VA20.BUY'); perform app.office_tell(c.requester_id, c, 'info', 'Your supplies must be bought first', 'buy'); return jsonb_build_object('case_id', c.id, 'request_id', v ->> 'request_id');
end $$;
create or replace function app.op_supplies_receive(p_actor uuid, p jsonb)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare c public.office_cases := app.office_get(p_actor, p, 'supplies', array['check']); v jsonb;
begin
  perform app.require_fields(p, 'quantity'); if p_actor <> c.requester_id then perform app.fail('forbidden', 'The person who asked confirms the receipt.'); end if; v := app.op_issue_receive(p_actor, jsonb_build_object('issue_id', c.details ->> 'issue_id', 'quantity', p ->> 'quantity', 'note', app.j_text(p, 'note')));
  if (v ->> 'not_received')::numeric = 0 then perform app.office_state(p_actor, c.id, 'done', 'VA20.RECEIVED', null, 'Received'); else perform app.office_tell(c.owner_id, c, 'action', 'Supplies are missing', 'missing'); end if; return jsonb_build_object('case_id', c.id);
end $$;

-- ---------------------------------------------------------------------------------------------
-- IT support
-- ---------------------------------------------------------------------------------------------
create or replace function app.op_support_ask(p_actor uuid, p jsonb)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare c public.office_cases; v_owner uuid; v_stop boolean := app.j_bool(p, 'stops_work');
begin
  perform app.require_fields(p, 'subject', 'text', 'type'); if p ->> 'type' not in ('device', 'program', 'login', 'network', 'security', 'other') then perform app.fail('invalid_input', 'Choose the kind of problem.'); end if; select x into v_owner from app.people_with_role('IT') x where x <> p_actor order by app.is_away(x), x limit 1; if v_owner is null and app.person_has_role(p_actor, 'IT') then v_owner := p_actor; end if;
  c := app.office_new(p_actor, 'support', p ->> 'subject', v_owner, 'open', jsonb_build_object('due_at', app.add_working_minutes(null, now(), case when v_stop or p ->> 'type' = 'security' then 240 else 1440 end), 'details', jsonb_build_object('type', p ->> 'type', 'text', btrim(p ->> 'text'), 'stops_work', v_stop))); perform app.office_file(p_actor, c.id, app.j_uuid(p, 'document_id'), 'Picture or file');
  perform app.office_tell(c.owner_id, c, case when p ->> 'type' = 'security' then 'alert' else 'action' end, case when p ->> 'type' = 'security' then 'A security problem was reported' when v_stop then 'Somebody cannot work. Help is needed' else 'A new IT request' end, 'owner', c.due_at);
  if p ->> 'type' = 'security' then perform app.office_tell(x, c, 'alert', 'A security problem was reported', 'security') from app.people_with_role('MGT') x where x <> p_actor and x is distinct from c.owner_id; end if; return jsonb_build_object('case_id', c.id, 'ref', c.ref);
end $$;
create or replace function app.op_support_step(p_actor uuid, p jsonb)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare c public.office_cases := app.office_get(p_actor, p, 'support', array['open', 'outside']); v text := p ->> 'state';
begin
  perform app.require_fields(p, 'state', 'text'); if not (app.person_has_role(p_actor, 'IT') or p_actor = c.owner_id) then perform app.fail('forbidden', 'IT works on this request.'); end if; if v not in ('open', 'outside', 'check') then perform app.fail('invalid_input', 'Choose the next step.'); end if; if v = 'outside' then perform app.require_fields(p, 'next_check_at', 'waiting_for'); end if;
  perform app.office_note(p_actor, c.id, case v when 'check' then 'solution' else 'step' end, p ->> 'text', jsonb_strip_nulls(jsonb_build_object('waiting_for', app.j_text(p, 'waiting_for')))); update public.office_cases set next_check_at = case when v = 'outside' then app.j_ts(p, 'next_check_at') end, details = (details - 'waiting_for') || jsonb_strip_nulls(jsonb_build_object('waiting_for', app.j_text(p, 'waiting_for'))) where id = c.id; c := app.office_state(p_actor, c.id, v, 'IT.STEP');
  if v = 'outside' then perform app.set_timer('office_case', c.id, 'check', 'remind', c.next_check_at); end if; if v = 'check' and c.requester_id <> p_actor then perform app.office_tell(c.requester_id, c, 'action', 'IT solved your request. Check it', 'confirm'); elsif v = 'check' then perform app.office_state(p_actor, c.id, 'done', 'IT.CLOSE', null, 'Solved'); end if; return jsonb_build_object('case_id', c.id);
end $$;
create or replace function app.op_support_confirm(p_actor uuid, p jsonb)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare c public.office_cases := app.office_get(p_actor, p, 'support', array['check']);
begin
  if p_actor <> c.requester_id and not app.person_has_role(p_actor, 'MGT') then perform app.fail('forbidden', 'The person who asked confirms the solution.'); end if;
  if app.j_bool(p, 'works') then perform app.office_state(p_actor, c.id, 'done', 'IT.CLOSE', null, 'Solved'); else perform app.require_fields(p, 'text'); perform app.office_note(p_actor, c.id, 'note', p ->> 'text'); c := app.office_state(p_actor, c.id, 'open', 'IT.BACK', p ->> 'text'); perform app.office_tell(c.owner_id, c, 'action', 'The problem is still there', 'owner'); end if; return jsonb_build_object('case_id', c.id);
end $$;

-- ---------------------------------------------------------------------------------------------
-- Errands to outside offices, with trips that serve several cases
-- ---------------------------------------------------------------------------------------------
create table public.office_trips (
  id         uuid primary key default gen_random_uuid(),
  ref        text not null unique,
  person_id  uuid not null references public.people(id),
  at         timestamptz not null,
  office     text not null,
  settlement_id uuid unique references public.buy_settlements(id),   -- the one expense
  created_at timestamptz not null default now()
);
create table public.office_trip_shares (
  trip_id    uuid not null references public.office_trips(id),
  case_id    uuid references public.office_cases(id),
  renewal_case_id uuid references public.renewal_cases(id),
  outcome    text not null,
  weight     numeric not null default 1 check (weight > 0),
  amount     numeric(18, 2) not null default 0,
  check (num_nonnulls(case_id, renewal_case_id) = 1)
);
create unique index office_trip_shares_case_key on public.office_trip_shares (trip_id, coalesce(case_id, renewal_case_id));
create index office_trip_shares_office_idx on public.office_trip_shares (case_id) where case_id is not null;
create index office_trip_shares_renewal_idx on public.office_trip_shares (renewal_case_id) where renewal_case_id is not null;

create or replace function app.op_errand_ask(p_actor uuid, p jsonb)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare c public.office_cases; v_owner uuid := app.j_uuid(p, 'owner_id');
begin
  perform app.require_fields(p, 'office', 'subject', 'result', 'due_on'); if v_owner is not null and not app.stock_role(v_owner, 'PROC') then perform app.fail('invalid_input', app.person_name(v_owner) || ' does not hold the role this needs.'); end if; if v_owner is null then select x into v_owner from app.people_with_role('PROC') x order by app.is_away(x), (select count(*) from public.office_cases k where k.kind = 'errand' and k.owner_id = x and k.closed_at is null), x limit 1; end if; if app.j_date(p, 'due_on') < app.business_date() then perform app.fail('invalid_input', 'The date has passed.'); end if;
  c := app.office_new(p_actor, 'errand', p ->> 'subject', v_owner, 'open', jsonb_build_object('project_id', p ->> 'project_id', 'due_at', app.report_cutoff(app.j_date(p, 'due_on')), 'details', jsonb_strip_nulls(jsonb_build_object('office', btrim(p ->> 'office'), 'result', btrim(p ->> 'result'), 'bring', app.j_text(p, 'bring'), 'limit', app.j_num(p, 'limit'), 'currency', upper(coalesce(app.j_text(p, 'currency'), 'ETB')))))); perform app.office_file(p_actor, c.id, app.j_uuid(p, 'document_id'), 'Paper for the office');
  if c.owner_id is distinct from p_actor then perform app.office_tell(c.owner_id, c, 'action', 'A visit to an outside office is needed', 'owner', c.due_at); end if; return jsonb_build_object('case_id', c.id, 'ref', c.ref);
end $$;

-- A visit is one record, whatever number of cases it served.
create or replace function app.op_errand_visit(p_actor uuid, p jsonb)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare t public.office_trips; x jsonb; c public.office_cases; k public.renewal_cases; v_list jsonb := coalesce(p -> 'cases', '[]'::jsonb); v jsonb; v_amount numeric := coalesce(app.j_num(p, 'amount'), 0); v_w numeric[]; v_s numeric[]; i int := 0; v_doc uuid := app.j_uuid(p, 'document_id'); v_at timestamptz := app.j_ts(p, 'at'); v_seen uuid[] := '{}'; v_id uuid;
begin
  perform app.require_fields(p, 'office', 'at'); if jsonb_array_length(v_list) = 0 then perform app.fail('missing_fields', 'Choose the cases this visit served.'); end if; if v_at > now() + interval '5 minutes' then perform app.fail('invalid_input', 'The time cannot be in the future.'); end if; if not app.stock_role(p_actor, 'PROC') then perform app.fail('forbidden', 'The processor who made the visit records it.'); end if;
  insert into public.office_trips (ref, person_id, at, office) values (app.next_ref('office_trip', 'LC-VS', 5), p_actor, v_at, btrim(p ->> 'office')) returning * into t;
  for x in select value from jsonb_array_elements(v_list) loop
    perform app.require_fields(x, 'case_id', 'outcome'); v_id := app.j_uuid(x, 'case_id'); if v_id = any (v_seen) then perform app.fail('duplicate', 'A case is listed twice.'); end if; v_seen := v_seen || v_id; select * into c from public.office_cases where id = v_id and kind = 'errand' for update;
    if c.id is not null then if app.office_reach(p_actor, c) is null or c.owner_id is distinct from p_actor and c.backup_id is distinct from p_actor then perform app.fail('not_found', 'This item is unavailable.'); end if; if c.closed_at is not null then perform app.fail('invalid_transition', c.ref || ' is closed.'); end if;
      insert into public.office_trip_shares (trip_id, case_id, outcome, weight) values (t.id, c.id, btrim(x ->> 'outcome'), coalesce(app.j_num(x, 'weight'), 1)); perform app.office_note(p_actor, c.id, 'visit', x ->> 'outcome', jsonb_strip_nulls(jsonb_build_object('trip', t.ref, 'office', t.office, 'next_check_at', app.j_ts(x, 'next_check_at'))), v_doc, v_at); if v_doc is not null then perform app.office_file(p_actor, c.id, v_doc, 'Paper from the visit'); end if;
      if app.j_ts(x, 'next_check_at') is not null then update public.office_cases set next_check_at = app.j_ts(x, 'next_check_at') where id = c.id; perform app.cancel_timers('office_case', c.id, array['check']); perform app.set_timer('office_case', c.id, 'check', 'remind', app.j_ts(x, 'next_check_at')); end if; perform app.office_state(p_actor, c.id, 'outside', 'ERRAND.VISIT');
    else select * into k from public.renewal_cases where id = v_id; if not found or p_actor is distinct from k.processor_id then perform app.fail('not_found', 'This item is unavailable.'); end if; insert into public.office_trip_shares (trip_id, renewal_case_id, outcome, weight) values (t.id, k.id, btrim(x ->> 'outcome'), coalesce(app.j_num(x, 'weight'), 1)); perform app.log_event(p_actor, 'ERRAND.VISIT', 'renewal_case', k.id, k.ref, null, null, null, null, x ->> 'outcome', jsonb_build_object('trip', t.ref)); end if; end loop;
  if v_amount > 0 then
    -- the shares of one receipt always add up to that receipt
    v := case when app.j_uuid(p, 'advance_id') is not null then app.op_advance_spend(p_actor, p || jsonb_build_object('category', 'transport', 'spent_on', app.business_date(v_at))) else app.trip_claim(p_actor, p || jsonb_build_object('category', 'transport', 'spent_on', app.business_date(v_at))) end; update public.office_trips set settlement_id = (v ->> 'settlement_id')::uuid where id = t.id;
    select array_agg(weight order by coalesce(case_id, renewal_case_id)) into v_w from public.office_trip_shares where trip_id = t.id; v_s := app.split_amount(v_amount, v_w); for v_id in select coalesce(case_id, renewal_case_id) from public.office_trip_shares where trip_id = t.id order by 1 loop i := i + 1; update public.office_trip_shares set amount = v_s[i] where trip_id = t.id and coalesce(case_id, renewal_case_id) = v_id; end loop; end if;
  perform app.log_event(p_actor, 'ERRAND.TRIP', 'office_trip', t.id, t.ref, null, null, null, null, null, jsonb_build_object('cases', jsonb_array_length(v_list), 'amount', v_amount));
  return jsonb_build_object('trip_id', t.id, 'ref', t.ref, 'settlement_id', v ->> 'settlement_id');
end $$;
-- An own-money expense without an order. The accountant checks it like every other claim.
create or replace function app.trip_claim(p_actor uuid, p jsonb)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare s public.buy_settlements; a public.buy_advances;
begin
  a.currency := upper(coalesce(app.j_text(p, 'currency'), 'ETB')); s := app.spend_write(p_actor, p, 'claim', a, null); return jsonb_build_object('settlement_id', s.id);
end $$;

create or replace function app.op_errand_extra(p_actor uuid, p jsonb)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare c public.office_cases := app.office_get(p_actor, p, 'errand', array['open', 'outside']); v_req uuid;
begin
  perform app.require_fields(p, 'amount', 'reason'); if p_actor is distinct from c.owner_id then perform app.fail('forbidden', 'The processor asks for the extra cost.'); end if; if app.j_num(p, 'amount') <= 0 then perform app.fail('invalid_input', 'The amount must be greater than zero.'); end if;
  v_req := app.open_approval(p_actor, 'VA21', 'office_case', c.id, c.ref, c.version, c.project_id, 'Extra cost: ' || c.title, jsonb_build_object('amount', app.j_num(p, 'amount'), 'currency', c.details ->> 'currency', 'limit', c.details -> 'limit', 'note', btrim(p ->> 'reason')), '[{"requirement": "FIN", "label": "Financial approval", "seq": 1}]'); return jsonb_build_object('case_id', c.id, 'request_id', v_req);
end $$;
create or replace function app.op_errand_done(p_actor uuid, p jsonb)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare c public.office_cases := app.office_get(p_actor, p, 'errand', array['open', 'outside', 'check']);
begin
  if c.state = 'check' then if p_actor <> c.requester_id and not app.person_has_role(p_actor, 'MGT') then perform app.fail('forbidden', 'The person who asked confirms the result.'); end if; if app.j_bool(p, 'accept') then perform app.office_state(p_actor, c.id, 'done', 'ERRAND.CLOSE', null, 'Result confirmed'); else perform app.require_fields(p, 'text'); perform app.office_note(p_actor, c.id, 'note', p ->> 'text'); c := app.office_state(p_actor, c.id, 'open', 'ERRAND.BACK', p ->> 'text'); perform app.office_tell(c.owner_id, c, 'action', 'The result is not complete', 'owner'); end if; return jsonb_build_object('case_id', c.id); end if;
  perform app.require_fields(p, 'text', 'document_id'); if p_actor is distinct from c.owner_id then perform app.fail('forbidden', 'The processor reports the result.'); end if; perform app.stock_evidence(p_actor, app.j_uuid(p, 'document_id'), 'Attach the paper that shows the result.'); perform app.office_file(p_actor, c.id, app.j_uuid(p, 'document_id'), 'Result'); perform app.office_note(p_actor, c.id, 'solution', p ->> 'text', '{}'::jsonb, app.j_uuid(p, 'document_id'));
  c := app.office_state(p_actor, c.id, 'check', 'ERRAND.RESULT'); if c.requester_id = p_actor then perform app.office_state(p_actor, c.id, 'done', 'ERRAND.CLOSE', null, 'Done'); else perform app.office_tell(c.requester_id, c, 'action', 'A visit brought a result. Check it', 'confirm'); end if; return jsonb_build_object('case_id', c.id);
end $$;

-- ---------------------------------------------------------------------------------------------
-- Regular duties (VA30)
-- ---------------------------------------------------------------------------------------------
create table public.office_schedules (
  id         uuid primary key default gen_random_uuid(),
  ref        text not null unique,
  title      text not null,
  process_id uuid not null references public.processes(id),
  owner_id   uuid not null references public.people(id),
  backup_id  uuid references public.people(id),
  steps      text not null,
  every      text not null check (every in ('week', 'month', 'quarter', 'year')),
  day        int not null check (day between 1 and 31),   -- weekday 1 to 7, or day of the month
  month      int check (month between 1 and 12),
  notice_days int not null default 0 check (notice_days between 0 and 60),
  needs_paper boolean not null default false,
  starts_on  date not null,
  ends_on    date,
  state      text not null default 'proposed' check (state in ('proposed', 'active', 'stopped')),
  created_by uuid references public.people(id),
  decided_by uuid references public.people(id),
  decided_at timestamptz,
  created_at timestamptz not null default now(),
  check (every <> 'week' or day <= 7)
);

create or replace function app.schedule_dates(s public.office_schedules, a date, b date)
returns setof date language sql stable security definer set search_path = '' as $$
  select d from (
    select x::date d from generate_series(a, b, interval '1 day') x where s.every = 'week' and extract(isodow from x) = s.day
    union all select (m + (least(s.day, extract(day from m + interval '1 month' - interval '1 day')::int) - 1) * interval '1 day')::date from generate_series(date_trunc('month', a::timestamp), b, interval '1 month') m
      where s.every = 'month' or (s.every = 'quarter' and (extract(month from m)::int - coalesce(s.month, 1)) % 3 = 0) or (s.every = 'year' and extract(month from m) = coalesce(s.month, 1))) q where d between greatest(a, s.starts_on) and least(b, coalesce(s.ends_on, b))
$$;

create or replace function app.op_duty_plan(p_actor uuid, p jsonb)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare s public.office_schedules; r public.processes; v_ok boolean;
begin
  perform app.require_fields(p, 'title', 'process_id', 'owner_id', 'steps', 'every', 'day'); select * into r from public.processes where id = app.j_uuid(p, 'process_id') and is_active; if not found then perform app.fail('invalid_input', 'Choose an active process.'); end if;
  if not (app.person_has_role(p_actor, 'MGT') or p_actor in (r.owner_id, r.backup_id)) then perform app.fail('forbidden', 'The process owner or management plans regular duties.'); end if; perform app.eng_person(app.j_uuid(p, 'owner_id'), 'owner'); if app.j_uuid(p, 'backup_id') is not null then perform app.eng_person(app.j_uuid(p, 'backup_id'), 'backup'); end if; if p ->> 'every' not in ('week', 'month', 'quarter', 'year') or app.j_num(p, 'day') not between 1 and (case when p ->> 'every' = 'week' then 7 else 31 end) then perform app.fail('invalid_input', 'Choose how often and on which day.'); end if;
  v_ok := app.person_has_role(p_actor, 'MGT') or p_actor = r.owner_id;
  insert into public.office_schedules (ref, title, process_id, owner_id, backup_id, steps, every, day, month, notice_days, needs_paper, starts_on, ends_on, state, created_by, decided_by, decided_at) values (app.next_ref('office_schedule', 'LC-RS', 4), btrim(p ->> 'title'), r.id, app.j_uuid(p, 'owner_id'), nullif(app.j_uuid(p, 'backup_id'), app.j_uuid(p, 'owner_id')), btrim(p ->> 'steps'), p ->> 'every', app.j_num(p, 'day')::int, app.j_num(p, 'month')::int, coalesce(app.j_num(p, 'notice_days')::int, 0), app.j_bool(p, 'needs_paper'), coalesce(app.j_date(p, 'starts_on'), app.business_date()), app.j_date(p, 'ends_on'), case when v_ok then 'active' else 'proposed' end, p_actor, case when v_ok then p_actor end, case when v_ok then now() end) returning * into s;
  if not v_ok then perform app.notify(coalesce(r.owner_id, x), 'decision', 'Confirm a regular duty', s.title, 'office_schedule', s.id, s.ref, 'confirm', 'schedule:' || s.id::text || ':' || x::text) from app.people_with_role('MGT') x where r.owner_id is null or x = (select min(y::text)::uuid from app.people_with_role('MGT') y); end if;
  perform app.log_event(p_actor, 'VA30.PLAN', 'office_schedule', s.id, s.ref, null, null, s.state); return jsonb_build_object('schedule_id', s.id, 'ref', s.ref);
end $$;
create or replace function app.op_duty_set(p_actor uuid, p jsonb)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare s public.office_schedules; r public.processes; v text := p ->> 'state';
begin
  perform app.require_fields(p, 'schedule_id', 'state', 'reason'); select * into s from public.office_schedules where id = app.j_uuid(p, 'schedule_id') for update; if not found then perform app.fail('not_found', 'This item is unavailable.'); end if; select * into r from public.processes where id = s.process_id; if not (app.person_has_role(p_actor, 'MGT') or p_actor = r.owner_id) then perform app.fail('forbidden', 'The process owner or management decides this.'); end if;
  if v = 'owner' then perform app.require_fields(p, 'owner_id'); perform app.eng_person(app.j_uuid(p, 'owner_id'), 'owner'); update public.office_schedules set owner_id = app.j_uuid(p, 'owner_id'), backup_id = nullif(backup_id, app.j_uuid(p, 'owner_id')) where id = s.id; elsif v in ('active', 'stopped') then update public.office_schedules set state = v, decided_by = p_actor, decided_at = now(), starts_on = case when v = 'active' and s.state = 'stopped' then app.business_date() else starts_on end where id = s.id; perform app.close_inbox('office_schedule', s.id); else perform app.fail('invalid_input', 'Choose the change.'); end if;
  perform app.log_event(p_actor, 'VA30.SET', 'office_schedule', s.id, s.ref, null, s.state, v, null, p ->> 'reason'); return jsonb_build_object('schedule_id', s.id);
end $$;

create or replace function app.schedule_tick()
returns int language plpgsql security definer set search_path = '' as $$
declare s public.office_schedules; d date; c public.office_cases; v_today date := app.business_date(); v_key text; n int := 0; v_owner uuid; v_from date;
begin
  for s in select * from public.office_schedules where state = 'active' loop
    -- everything since the last known occurrence is made up, however long the worker stood still
    select max((details ->> 'planned_on')::date) + 1 into v_from from public.office_cases where occurrence like 'schedule:' || s.id::text || ':%';
    for d in select app.schedule_dates(s, coalesce(v_from, s.starts_on), v_today + s.notice_days) loop
      v_key := 'schedule:' || s.id::text || ':' || d::text; if exists (select 1 from public.office_cases where occurrence = v_key) then continue; end if;
      v_owner := case when app.person_is_active(s.owner_id) and not app.is_away(s.owner_id, d) then s.owner_id when app.person_is_active(s.backup_id) and not app.is_away(s.backup_id, d) then s.backup_id when app.person_is_active(s.owner_id) then s.owner_id end;
      c := app.office_new(app.bot_id(), 'duty', s.title || ', ' || to_char(d, 'DD Mon YYYY'), v_owner, 'open', jsonb_build_object('process_id', s.process_id, 'backup_id', s.backup_id, 'due_at', app.report_cutoff(d), 'occurrence', v_key, 'details', jsonb_build_object('schedule_id', s.id, 'planned_on', d, 'steps', s.steps, 'needs_paper', s.needs_paper))); perform app.office_tell(v_owner, c, 'action', 'A regular duty is due', 'do', c.due_at); n := n + 1; end loop; end loop;
  return n;
end $$;
create or replace function app.op_duty_done(p_actor uuid, p jsonb)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare c public.office_cases := app.office_get(p_actor, p, 'duty', array['open', 'check']); r public.processes;
begin
  select * into r from public.processes where id = c.process_id;
  if c.state = 'check' then if not (app.person_has_role(p_actor, 'MGT') or p_actor in (r.owner_id, r.backup_id)) or exists (select 1 from public.office_notes where case_id = c.id and kind = 'solution' and author_id = p_actor and recorded_at = (select max(recorded_at) from public.office_notes where case_id = c.id and kind = 'solution')) then perform app.fail('forbidden', 'The process owner confirms the result, not the person who did it.'); end if;
    if app.j_bool(p, 'accept') then perform app.office_state(p_actor, c.id, 'done', 'VA30.CLOSE', null, 'Done'); else perform app.require_fields(p, 'text'); perform app.office_note(p_actor, c.id, 'note', p ->> 'text'); c := app.office_state(p_actor, c.id, 'open', 'VA30.BACK', p ->> 'text'); perform app.office_tell(c.owner_id, c, 'action', 'A regular duty is not complete', 'do'); end if; return jsonb_build_object('case_id', c.id); end if;
  perform app.require_fields(p, 'text'); if p_actor is distinct from c.owner_id and p_actor is distinct from c.backup_id then perform app.fail('forbidden', 'The person responsible reports the result.'); end if; if (c.details ->> 'needs_paper')::boolean then perform app.stock_evidence(p_actor, app.j_uuid(p, 'document_id'), 'Attach the proof.'); end if; perform app.office_file(p_actor, c.id, app.j_uuid(p, 'document_id'), 'Proof'); perform app.office_note(p_actor, c.id, 'solution', p ->> 'text', '{}'::jsonb, app.j_uuid(p, 'document_id'));
  c := app.office_state(p_actor, c.id, 'check', 'VA30.RESULT'); if p_actor = r.owner_id then perform app.office_state(p_actor, c.id, 'done', 'VA30.CLOSE', null, 'Done'); elsif r.owner_id is not null then perform app.office_tell(r.owner_id, c, 'action', 'Confirm a regular duty', 'confirm'); else perform app.office_tell(x, c, 'action', 'Confirm a regular duty', 'confirm') from app.people_with_role('MGT') x; end if; return jsonb_build_object('case_id', c.id);
end $$;
