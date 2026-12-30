-- Volume 11, part 2: contract record, obligations, deadlines, instructions, notices, measurement (CM01 to CM05).

create or replace function app.com_doc(p_actor uuid, p_doc uuid, p_project uuid, p_required text)
returns uuid language plpgsql stable security definer set search_path = '' as $$
declare v uuid := app.stock_evidence(p_actor, p_doc, p_required);
begin
  if p_doc is not null and (select project_id from public.documents where id = p_doc) is distinct from p_project then perform app.fail('invalid_input', 'The file belongs to another project.'); end if;
  return v;
end $$;

-- ---------------------------------------------------------------------------------------------
-- CM01 The contract record. The signed amounts are frozen once it is verified.
-- ---------------------------------------------------------------------------------------------
create or replace function app.op_contract_save(p_actor uuid, p jsonb)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare c public.com_contracts; pr public.projects; a public.project_agreements; v_id uuid := app.j_uuid(p, 'contract_id'); v_doc uuid := app.j_uuid(p, 'document_id'); v_rev uuid; v_kind text; x jsonb; v_pkg uuid; n int := 0;
begin
  if v_id is not null then c := app.com_get(v_id, array['draft', 'returned']); end if;
  perform app.require_fields(p, 'title', 'counterparty', 'number', 'signed_on', 'effective_on', 'currency', 'tax_basis', 'original_value');
  select * into pr from public.projects where id = coalesce(c.project_id, app.j_uuid(p, 'project_id')); if not found then perform app.fail('missing_fields', 'Choose the project.'); end if;
  perform app.com_lead(p_actor, pr.id); v_kind := coalesce(c.kind, p ->> 'kind');
  if pr.stage in ('draft', 'intake', 'pursuit', 'submitted', 'closed', 'unsuccessful') then perform app.fail('invalid_transition', 'A contract record follows a signed agreement of an active project.'); end if;
  if v_kind = 'client' and pr.entry_route = 'internal' then perform app.fail('invalid_input', 'An internal project has a charter, not a client contract. Record its real supplier or subcontracts only.'); end if;
  if v_kind = 'client' and c.id is null then
    select * into a from public.project_agreements where project_id = pr.id and state = 'verified';
    if exists (select 1 from public.com_contracts where project_id = pr.id and kind = 'client' and agreement_id = a.id) then a.id := null; end if;
  end if;
  v_doc := coalesce(v_doc, c.document_id, a.document_id);
  if v_doc = a.document_id then v_rev := a.revision_id; else v_rev := app.com_doc(p_actor, v_doc, pr.id, 'Attach the signed contract.'); end if;
  if app.j_num(p, 'original_value') < 0 then perform app.fail('invalid_input', 'The signed amount cannot be negative.'); end if;
  if c.id is null then
    if exists (select 1 from public.com_contracts where project_id = pr.id and kind = v_kind and lower(btrim(number)) = lower(btrim(p ->> 'number'))) then perform app.fail('duplicate', 'This contract is already recorded.'); end if;
    insert into public.com_contracts (ref, project_id, kind, agreement_id, title, counterparty, number, signed_on, effective_on, currency, tax_basis, original_value, document_id, revision_id, created_by)
    values (app.next_ref('com_contract', 'LC-CON', 4), pr.id, v_kind, a.id, btrim(p ->> 'title'), btrim(p ->> 'counterparty'), btrim(p ->> 'number'), app.j_date(p, 'signed_on'), app.j_date(p, 'effective_on'), upper(btrim(p ->> 'currency')), p ->> 'tax_basis', app.j_num(p, 'original_value'), v_doc, v_rev, p_actor) returning * into c;
  end if;
  update public.com_contracts set title = btrim(p ->> 'title'), counterparty = btrim(p ->> 'counterparty'), number = btrim(p ->> 'number'), signed_on = app.j_date(p, 'signed_on'), effective_on = app.j_date(p, 'effective_on'), currency = upper(btrim(p ->> 'currency')), tax_basis = p ->> 'tax_basis',
    original_value = app.j_num(p, 'original_value'), lines_note = app.j_text(p, 'lines_note'), completion_on = app.j_date(p, 'completion_on'), precedence = app.j_text(p, 'precedence'), unclear = app.j_text(p, 'unclear'), document_id = v_doc, revision_id = v_rev, state = 'draft', created_by = p_actor where id = c.id returning * into c;
  if p ? 'lines' then
    delete from public.com_lines where contract_id = c.id;
    for x in select app.rows_of(p, 'lines') loop
      n := n + 1; perform app.require_fields(x, 'code', 'description', 'unit', 'quantity');
      v_pkg := app.j_uuid(x, 'package_id'); if v_pkg is not null and not exists (select 1 from public.work_packages where id = v_pkg and project_id = pr.id) then perform app.fail('invalid_input', 'Choose a work package of this project.'); end if;
      if exists (select 1 from public.com_lines where contract_id = c.id and lower(btrim(code)) = lower(btrim(x ->> 'code'))) then perform app.fail('duplicate', 'Line ' || (x ->> 'code') || ' appears twice.'); end if;
      insert into public.com_lines (contract_id, code, description, location, package_id, unit, quantity, rate, amount, provisional)
      values (c.id, btrim(x ->> 'code'), btrim(x ->> 'description'), app.j_text(x, 'location'), v_pkg, btrim(x ->> 'unit'), app.j_num(x, 'quantity'), app.j_num(x, 'rate'), coalesce(app.j_num(x, 'amount'), round(app.j_num(x, 'quantity') * app.j_num(x, 'rate'), 2), 0), app.j_bool(x, 'provisional'));
    end loop;
  end if;
  perform app.stock_link(p_actor, v_doc, 'com_contract', c.id);
  perform app.log_event(p_actor, 'CM01.SAVE', 'com_contract', c.id, c.ref, pr.id, null, c.state, c.version, null, jsonb_build_object('lines', (select count(*) from public.com_lines where contract_id = c.id)));
  return jsonb_build_object('contract_id', c.id, 'ref', c.ref);
end $$;

create or replace function app.op_contract_submit(p_actor uuid, p jsonb)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare c public.com_contracts; v numeric; v_req uuid; n int;
begin
  perform app.require_fields(p, 'contract_id'); c := app.com_get(app.j_uuid(p, 'contract_id'), array['draft', 'returned']); perform app.com_lead(p_actor, c.project_id);
  select sum(amount), count(*) into v, n from public.com_lines where contract_id = c.id;
  if n > 0 and v <> c.original_value and c.lines_note is null then perform app.fail('policy_hold', 'The lines add up to ' || app.com_amount(v, c.currency) || ', not ' || app.com_amount(c.original_value, c.currency) || '. Correct them or explain the difference.'); end if;
  if c.agreement_id is not null and exists (select 1 from public.project_commercials a where a.project_id = c.project_id and (a.contract_value <> c.original_value or a.currency <> c.currency)) then perform app.fail('policy_hold', 'The signed amount differs from the verified agreement of the project.'); end if;
  update public.com_contracts set state = 'review' where id = c.id;
  v_req := app.open_approval(p_actor, 'CM01', 'com_contract', c.id, c.ref, c.version, c.project_id, 'Verify the contract record ' || c.ref, jsonb_build_object('Contract', c.title || ', ' || c.number, 'Other party', c.counterparty, 'Signed on', app.com_day(c.signed_on), 'Signed amount', app.com_amount(c.original_value, c.currency), 'Tax', c.tax_basis, 'Completion', app.com_day(c.completion_on), 'Priced lines', n, 'Difference explained', c.lines_note, 'Not clear', c.unclear),
    '[{"requirement":"TEC","label":"Scope and dates"},{"requirement":"FIN","label":"Amounts and terms"}]'::jsonb);
  return jsonb_build_object('contract_id', c.id, 'request_id', v_req);
end $$;

create or replace function app.op_mandate_save(p_actor uuid, p jsonb)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare c public.com_contracts; m public.com_mandates; v_doc uuid := app.j_uuid(p, 'document_id'); v_may text[]; v_who uuid;
begin
  perform app.require_fields(p, 'contract_id', 'organization', 'name', 'may', 'valid_from'); c := app.com_get(app.j_uuid(p, 'contract_id'), array['draft', 'review', 'returned', 'verified']); perform app.com_office(p_actor, c.project_id);
  select array_agg(distinct x) into v_may from jsonb_array_elements_text(p -> 'may') x;
  if not v_may <@ array['instruct', 'measure', 'price', 'time', 'certify', 'sign'] then perform app.fail('invalid_input', 'Choose what this person may do.'); end if;
  perform app.com_doc(p_actor, v_doc, c.project_id, 'Attach the paper that gives this authority.');
  insert into public.com_mandates (contract_id, organization, name, position, may, value_limit, scope_limit, valid_from, valid_until, document_id, created_by)
  values (c.id, btrim(p ->> 'organization'), btrim(p ->> 'name'), app.j_text(p, 'position'), v_may, app.j_num(p, 'value_limit'), app.j_text(p, 'scope_limit'), app.j_date(p, 'valid_from'), app.j_date(p, 'valid_until'), v_doc, p_actor) returning * into m;
  perform app.stock_link(p_actor, v_doc, 'com_contract', c.id);
  for v_who in select holder_id from app.resolve_authority('TEC', c.project_id) where status = 'ok' union select holder_id from app.resolve_authority('FIN', c.project_id) where status = 'ok' loop
    if v_who <> p_actor then perform app.notify(v_who, 'action', 'Check a representative of the other party', m.name || ', ' || m.organization, 'com_contract', c.id, c.ref, 'mandate:' || m.id::text, 'com-mandate:' || m.id::text || ':' || v_who::text); end if; end loop;
  perform app.log_event(p_actor, 'CM01.PERSON', 'com_contract', c.id, c.ref, c.project_id, null, 'recorded', null, null, jsonb_build_object('name', m.name, 'may', m.may));
  return jsonb_build_object('mandate_id', m.id);
end $$;

create or replace function app.op_mandate_check(p_actor uuid, p jsonb)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare m public.com_mandates; c public.com_contracts; v text := p ->> 'result';
begin
  perform app.require_fields(p, 'mandate_id', 'result'); select * into m from public.com_mandates where id = app.j_uuid(p, 'mandate_id') for update; if not found then perform app.fail('not_found', 'This item is unavailable.'); end if;
  select * into c from public.com_contracts where id = m.contract_id;
  if v = 'ended' then
    perform app.com_office(p_actor, c.project_id); perform app.require_fields(p, 'note'); if m.state <> 'verified' then perform app.fail('invalid_transition', 'This authority is not in force.'); end if;
    update public.com_mandates set state = 'ended', valid_until = least(coalesce(valid_until, app.business_date()), greatest(app.business_date(), valid_from)), note = btrim(p ->> 'note') where id = m.id;
  else
    if v not in ('verified', 'refused') then perform app.fail('invalid_input', 'Choose the result.'); end if;
    if m.state <> 'recorded' then perform app.fail('invalid_transition', 'This was already checked.'); end if;
    if m.created_by = p_actor or not app.com_checker(p_actor, c.project_id) then perform app.fail('forbidden', 'Somebody else, a reviewer or an approver, checks the paper.'); end if;
    if v = 'refused' then perform app.require_fields(p, 'note'); end if;
    update public.com_mandates set state = v, checked_by = p_actor, checked_at = now(), note = app.j_text(p, 'note') where id = m.id; perform app.close_inbox('com_contract', c.id, 'mandate:' || m.id::text);
  end if;
  perform app.log_event(p_actor, 'CM01.PERSON_CHECK', 'com_contract', c.id, c.ref, c.project_id, m.state, v, null, p ->> 'note', jsonb_build_object('name', m.name));
  return jsonb_build_object('mandate_id', m.id);
end $$;

-- The right to do one thing on one day. Null means the person had it.
create or replace function app.com_may(p_mandate uuid, p_contract uuid, p_action text, p_on date, p_amount numeric default null)
returns text language plpgsql stable security definer set search_path = '' as $$
declare m public.com_mandates; w text := case p_action when 'instruct' then 'give instructions' when 'measure' then 'agree quantities' when 'price' then 'approve a price' when 'time' then 'approve time' when 'certify' then 'certify payment' else 'sign' end;
begin
  select * into m from public.com_mandates where id = p_mandate and contract_id = p_contract;
  if not found then return 'Choose who decided for the other party. Record their written authority first.'; end if;
  if m.state not in ('verified', 'ended') then return 'The authority of ' || m.name || ' is not verified yet.'; end if;
  if not (p_action = any (m.may)) then return m.name || ' has no recorded authority to ' || w || '.'; end if;
  if p_on < m.valid_from or p_on > m.valid_until then return 'The authority of ' || m.name || ' did not cover ' || app.com_day(p_on) || '.'; end if;
  if m.value_limit is not null and abs(p_amount) > m.value_limit then return 'This is above the limit of ' || m.name || '.'; end if;
  return null;
end $$;

-- A signed amendment. It counts once, however often the same paper is uploaded.
create or replace function app.op_contract_amend(p_actor uuid, p jsonb)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare c public.com_contracts; a public.com_amendments; v_doc uuid := app.j_uuid(p, 'document_id'); v_req uuid;
begin
  perform app.require_fields(p, 'contract_id', 'number', 'signed_on', 'effective_on', 'changes'); c := app.com_get(app.j_uuid(p, 'contract_id')); perform app.com_lead(p_actor, c.project_id);
  if exists (select 1 from public.com_amendments where contract_id = c.id and state <> 'refused' and lower(btrim(number)) = lower(btrim(p ->> 'number'))) then perform app.fail('duplicate', 'This amendment is already recorded. It is not counted twice.'); end if;
  perform app.com_doc(p_actor, v_doc, c.project_id, 'Attach the signed amendment.');
  insert into public.com_amendments (ref, contract_id, number, signed_on, effective_on, changes, value_change, days_change, document_id, created_by)
  values (app.next_ref('com_amendment', 'LC-AMD', 4), c.id, btrim(p ->> 'number'), app.j_date(p, 'signed_on'), app.j_date(p, 'effective_on'), btrim(p ->> 'changes'), coalesce(app.j_num(p, 'value_change'), 0), coalesce(app.j_num(p, 'days_change'), 0)::int, v_doc, p_actor) returning * into a;
  perform app.stock_link(p_actor, v_doc, 'com_contract', c.id);
  v_req := app.open_approval(p_actor, 'CM01', 'com_amendment', a.id, a.ref, 1, c.project_id, 'Verify amendment ' || a.number || ' of ' || c.ref, jsonb_build_object('Amendment', a.number, 'In force from', app.com_day(a.effective_on), 'What changes', a.changes, 'Added to the contract amount', app.com_amount(a.value_change, c.currency), 'Added days', a.days_change, 'Please check', 'The amount and days here are not already counted through an accepted change or claim.'),
    '[{"requirement":"TEC","label":"Scope and dates"},{"requirement":"FIN","label":"Amounts and terms"}]'::jsonb);
  return jsonb_build_object('amendment_id', a.id, 'request_id', v_req);
end $$;

-- A new completion date is a reason to look at guarantees and insurance. Their own dates never move by themselves.
create or replace function app.com_dates_moved(p_contract uuid, p_actor uuid, p_reason text)
returns void language plpgsql security definer set search_path = '' as $$
declare s record; c public.com_contracts; v_end date := app.com_completion(p_contract); v_who uuid; k uuid := gen_random_uuid();
begin
  select * into c from public.com_contracts where id = p_contract;
  for s in select x.*, y.project_id from public.com_securities x join public.com_contracts y on y.id = x.contract_id where y.project_id = c.project_id and x.state in ('review', 'live', 'returned') and x.kind <> 'service' loop
    update public.com_securities set review_reason = p_reason || case when s.expires_on < v_end then '. It ends on ' || app.com_day(s.expires_on) || ', before the new completion on ' || app.com_day(v_end) else '. New completion ' || coalesce(app.com_day(v_end), 'not recorded') end where id = s.id;
    for v_who in select s.owner_id union select holder_id from app.resolve_authority('FIN', c.project_id) where status = 'ok' loop
      perform app.notify(v_who, 'action', 'Check a guarantee or insurance: the project dates moved', s.title, 'com_security', s.id, s.ref, 'dates', 'com-dates:' || k::text || ':' || s.id::text || ':' || v_who::text); end loop;
  end loop;
  for v_who in select pm_id from public.projects where id = c.project_id union select holder_id from app.resolve_authority('FIN', c.project_id) where status = 'ok' loop
    perform app.notify(v_who, 'action', 'The approved completion date moved', c.title || ': check the schedule, rentals, subcontracts and notices', 'com_contract', c.id, c.ref, 'moved', 'com-moved:' || k::text || ':' || v_who::text); end loop;
end $$;

-- ---------------------------------------------------------------------------------------------
-- CM02 Obligations
-- ---------------------------------------------------------------------------------------------
create or replace function app.op_term_save(p_actor uuid, p jsonb)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare c public.com_contracts; t public.com_terms; o public.com_terms; v_id uuid := app.j_uuid(p, 'term_id'); v_req uuid; v_gates jsonb := '[]'::jsonb; v_unit text := app.j_text(p, 'interval_unit');
begin
  if v_id is not null then select * into o from public.com_terms where id = v_id for update; if not found then perform app.fail('not_found', 'This item is unavailable.'); end if; if o.state not in ('returned', 'verified') then perform app.fail('invalid_transition', 'This version is being checked or was replaced.'); end if; end if;
  c := app.com_get(coalesce(o.contract_id, app.j_uuid(p, 'contract_id')), array['draft', 'review', 'returned', 'verified']); perform app.com_lead(p_actor, c.project_id);
  perform app.require_fields(p, 'title', 'kind', 'party', 'clause', 'source_text', 'meaning', 'domain', 'owner_id', 'trigger_event');
  if v_unit is not null then
    if v_unit <> 'hours' then perform app.require_fields(p, 'interval_value', 'cutoff'); else perform app.require_fields(p, 'interval_value'); end if;
    if (v_unit = 'working_days' or coalesce(app.j_text(p, 'adjustment'), 'none') <> 'none') and (app.j_text(p, 'calendar_name') is null or jsonb_array_length(coalesce(p -> 'rest_days', '[]'::jsonb)) = 0) then perform app.fail('missing_fields', 'Name the calendar of the contract and its rest days. Our office hours are not used for a contract date.'); end if;
    if not exists (select 1 from pg_timezone_names where name = coalesce(app.j_text(p, 'time_zone'), 'Africa/Addis_Ababa')) then perform app.fail('invalid_input', 'The time zone is not known.'); end if;
  elsif app.j_num(p, 'interval_value') is not null then perform app.fail('missing_fields', 'Choose days, weeks, months or hours.'); end if;
  if o.state = 'returned' then update public.com_terms set state = 'replaced' where id = o.id; end if;
  insert into public.com_terms (ref, contract_id, kind, title, party, clause, page, language, source_text, meaning, domain, owner_id, backup_id, trigger_event, interval_value, interval_unit, include_first, cutoff, time_zone, calendar_name, rest_days, holidays, adjustment, lead_days, required_content, channel, address, copies, proof, replaces_id, version, created_by)
  values (coalesce(o.ref, app.next_ref('com_term', 'LC-OBL', 5)), c.id, p ->> 'kind', btrim(p ->> 'title'), p ->> 'party', btrim(p ->> 'clause'), app.j_text(p, 'page'), app.j_text(p, 'language'), btrim(p ->> 'source_text'), btrim(p ->> 'meaning'), p ->> 'domain', app.com_person(app.j_uuid(p, 'owner_id'), 'the owner'), app.j_uuid(p, 'backup_id'), btrim(p ->> 'trigger_event'),
    app.j_num(p, 'interval_value')::int, v_unit, app.j_bool(p, 'include_first'), app.j_text(p, 'cutoff')::time, coalesce(app.j_text(p, 'time_zone'), 'Africa/Addis_Ababa'), app.j_text(p, 'calendar_name'), coalesce((select array_agg(distinct x::int) from jsonb_array_elements_text(coalesce(p -> 'rest_days', '[]'::jsonb)) x), '{}'), coalesce((select array_agg(distinct x::date) from jsonb_array_elements_text(coalesce(p -> 'holidays', '[]'::jsonb)) x), '{}'), coalesce(app.j_text(p, 'adjustment'), 'none'),
    coalesce(app.j_num(p, 'lead_days'), 1)::int, app.j_text(p, 'required_content'), app.j_text(p, 'channel'), app.j_text(p, 'address'), app.j_text(p, 'copies'), coalesce(app.j_text(p, 'proof'), 'delivery'), o.id, coalesce(o.version, 0) + 1, p_actor) returning * into t;
  if t.domain in ('technical', 'both') then v_gates := v_gates || '[{"requirement":"TEC","label":"Scope and timing"}]'::jsonb; end if;
  if t.domain in ('financial', 'both') then v_gates := v_gates || '[{"requirement":"FIN","label":"Commercial terms"}]'::jsonb; end if;
  v_req := app.open_approval(p_actor, 'CM02', 'com_term', t.id, t.ref, t.version, c.project_id, 'Verify an obligation: ' || t.title, jsonb_build_object('Contract', c.title, 'Clause', t.clause || coalesce(', page ' || t.page, ''), 'Text of the contract', t.source_text, 'What it means', t.meaning, 'Time starts with', t.trigger_event, 'Time allowed', t.interval_value || ' ' || replace(t.interval_unit, '_', ' '), 'Starting day', case when t.interval_unit is null then null when t.include_first then 'Counts' else 'Does not count' end, 'Closes at', to_char(t.cutoff, 'HH24:MI') || ' ' || t.time_zone,
    'Calendar', t.calendar_name, 'If the last day is not a working day', nullif(replace(t.adjustment, '_', ' '), 'none'), 'Proof needed', t.proof), v_gates);
  return jsonb_build_object('term_id', t.id, 'request_id', v_req);
end $$;

-- ---------------------------------------------------------------------------------------------
-- Deadlines. Without one verified starting time there is a risk date, not a deadline.
-- ---------------------------------------------------------------------------------------------
create or replace function app.clock_alarm(p_clock uuid)
returns void language plpgsql security definer set search_path = '' as $$
declare k public.com_clocks; t public.com_terms; v timestamptz;
begin
  select * into k from public.com_clocks where id = p_clock; select * into t from public.com_terms where id = k.term_id; perform app.cancel_timers('com_clock', k.id);
  v := coalesce(k.due_at, k.earliest_at); if k.state not in ('unverified', 'running') or v is null then return; end if;
  perform app.set_timer('com_clock', k.id, 'deadline', 'remind', greatest(v - make_interval(days => t.lead_days), now())); perform app.set_timer('com_clock', k.id, 'deadline', 'last', greatest(v - interval '24 hours', now())); perform app.set_timer('com_clock', k.id, 'deadline', 'overdue', v);
end $$;

create or replace function app.clock_doubt(p_clock uuid, p_actor uuid)
returns void language plpgsql security definer set search_path = '' as $$
declare k public.com_clocks; t public.com_terms; c public.com_contracts; v timestamptz; v_who uuid;
begin
  select * into k from public.com_clocks where id = p_clock; select * into t from public.com_terms where id = k.term_id; select * into c from public.com_contracts where id = k.contract_id;
  select min((app.com_due(t, x.at) ->> 'due_at')::timestamptz) into v from public.com_triggers x where x.clock_id = k.id;
  update public.com_clocks set state = 'unverified', earliest_at = v, due_at = null, trigger_id = null, basis = null, steps = '[]'::jsonb, verified_by = null, verified_at = null,
    earlier = case when k.due_at is null then earlier else earlier || jsonb_build_array(jsonb_build_object('due_at', k.due_at, 'steps', k.steps, 'basis', k.basis, 'replaced_at', now())) end where id = k.id;
  perform app.clock_alarm(k.id);
  for v_who in select x from app.people_with_role('REV', c.project_id) x union select holder_id from app.resolve_authority('TEC', c.project_id) where status = 'ok' union select pm_id from public.projects where id = c.project_id loop
    perform app.notify(v_who, 'alert', 'Verify a contract deadline', t.title || coalesce(': it may end on ' || to_char(v at time zone t.time_zone, 'DD Mon YYYY HH24:MI'), ': no starting date yet'), 'com_clock', k.id, k.ref, 'verify', 'com-clock:' || k.id::text || ':' || (select count(*) from public.com_triggers where clock_id = k.id) || ':' || v_who::text, v); end loop;
end $$;

create or replace function app.clock_get(p_id uuid)
returns public.com_clocks language plpgsql security definer set search_path = '' as $$
declare k public.com_clocks;
begin
  select * into k from public.com_clocks where id = p_id for update; if not found then perform app.fail('not_found', 'This deadline is unavailable.'); end if;
  if k.state not in ('unverified', 'running') then perform app.fail('invalid_transition', 'This deadline is finished.'); end if; return k;
end $$;

create or replace function app.trigger_add(p_actor uuid, p_clock uuid, p_project uuid, p jsonb)
returns void language plpgsql security definer set search_path = '' as $$
begin
  perform app.require_fields(p, 'at', 'basis'); if app.j_ts(p, 'at') > now() + interval '5 minutes' then perform app.fail('invalid_input', 'The starting time is still in the future.'); end if;
  perform app.com_doc(p_actor, app.j_uuid(p, 'document_id'), p_project, null);
  insert into public.com_triggers (clock_id, at, basis, document_id, recorded_by) values (p_clock, app.j_ts(p, 'at'), btrim(p ->> 'basis'), app.j_uuid(p, 'document_id'), p_actor); perform app.stock_link(p_actor, app.j_uuid(p, 'document_id'), 'com_clock', p_clock);
end $$;

create or replace function app.op_clock_start(p_actor uuid, p jsonb)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare t public.com_terms; c public.com_contracts; e public.com_events; k public.com_clocks;
begin
  perform app.require_fields(p, 'term_id'); select * into t from public.com_terms where id = app.j_uuid(p, 'term_id'); if not found then perform app.fail('not_found', 'This item is unavailable.'); end if;
  if t.state in ('replaced', 'returned') then perform app.fail('invalid_transition', 'Use the current version of this obligation.'); end if; if t.interval_unit is null then perform app.fail('invalid_input', 'This obligation has no time limit.'); end if;
  c := app.com_get(t.contract_id, array['review', 'returned', 'verified']); perform app.com_office(p_actor, c.project_id);
  if app.j_uuid(p, 'event_id') is not null then select * into e from public.com_events where id = app.j_uuid(p, 'event_id'); if e.id is null or e.project_id <> c.project_id or e.state = 'duplicate' then perform app.fail('invalid_input', 'Choose an event of this project.'); end if;
    if exists (select 1 from public.com_clocks where event_id = e.id and term_id = t.id and state <> 'ended') then perform app.fail('duplicate', 'This deadline already runs for the event. Add another starting time there.'); end if; end if;
  insert into public.com_clocks (ref, contract_id, term_id, event_id, owner_id, backup_id, created_by) values (app.next_ref('com_clock', 'LC-DL', 5), c.id, t.id, e.id, t.owner_id, t.backup_id, p_actor) returning * into k;
  if app.j_ts(p, 'at') is not null then perform app.trigger_add(p_actor, k.id, c.project_id, p); end if;
  if app.j_ts(p, 'second_at') is not null then perform app.trigger_add(p_actor, k.id, c.project_id, jsonb_build_object('at', p ->> 'second_at', 'basis', p ->> 'second_basis')); end if;
  perform app.clock_doubt(k.id, p_actor);
  perform app.log_event(p_actor, 'CM02.START', 'com_clock', k.id, k.ref, c.project_id, null, 'unverified', null, null, jsonb_build_object('obligation', t.title, 'event', e.ref));
  return jsonb_build_object('clock_id', k.id, 'ref', k.ref);
end $$;

create or replace function app.op_clock_trigger(p_actor uuid, p jsonb)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare k public.com_clocks := app.clock_get(app.j_uuid(p, 'clock_id')); v_pr uuid := (select project_id from public.com_contracts where id = k.contract_id);
begin
  if p_actor is distinct from k.owner_id and p_actor is distinct from k.backup_id then perform app.com_office(p_actor, v_pr); end if;
  perform app.trigger_add(p_actor, k.id, v_pr, p); perform app.clock_doubt(k.id, p_actor);
  perform app.log_event(p_actor, 'CM02.TRIGGER', 'com_clock', k.id, k.ref, v_pr, k.state, 'unverified', null, p ->> 'basis'); return jsonb_build_object('clock_id', k.id);
end $$;

create or replace function app.op_clock_verify(p_actor uuid, p jsonb)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare k public.com_clocks; x public.com_triggers; t public.com_terms; v jsonb; v_pr uuid;
begin
  perform app.require_fields(p, 'clock_id', 'trigger_id', 'basis'); k := app.clock_get(app.j_uuid(p, 'clock_id')); select project_id into v_pr from public.com_contracts where id = k.contract_id;
  select * into x from public.com_triggers where id = app.j_uuid(p, 'trigger_id') and clock_id = k.id; if not found then perform app.fail('invalid_input', 'Choose one of the recorded starting times.'); end if;
  if x.recorded_by = p_actor or not app.com_checker(p_actor, v_pr) then perform app.fail('forbidden', 'A reviewer or approver who did not record this time verifies the deadline.'); end if;
  -- an amended rule applies only after somebody confirmed it here
  select * into t from public.com_terms where id = k.term_id;
  while t.state = 'replaced' loop select * into t from public.com_terms z where z.replaces_id = t.id order by version desc limit 1; exit when t.id is null; end loop;
  if t.id is null or t.state <> 'verified' then perform app.fail('policy_hold', 'The obligation itself is not verified yet.'); end if;
  v := app.com_due(t, x.at);
  update public.com_clocks set earlier = case when due_at is null then earlier else earlier || jsonb_build_array(jsonb_build_object('due_at', due_at, 'steps', steps, 'basis', basis, 'replaced_at', now())) end, term_id = t.id, state = 'running', trigger_id = x.id, basis = btrim(p ->> 'basis'), due_at = (v ->> 'due_at')::timestamptz, steps = v -> 'steps', recheck = null, verified_by = p_actor, verified_at = now() where id = k.id returning * into k;
  perform app.close_inbox('com_clock', k.id); perform app.clock_alarm(k.id);
  perform app.notify(k.owner_id, 'action', 'A contract deadline is verified', t.title || ': ' || to_char(k.due_at at time zone t.time_zone, 'DD Mon YYYY HH24:MI'), 'com_clock', k.id, k.ref, 'run', 'com-run:' || k.id::text || ':' || jsonb_array_length(k.earlier), k.due_at);
  perform app.log_event(p_actor, 'CM02.VERIFY', 'com_clock', k.id, k.ref, v_pr, 'unverified', 'running', t.version, p ->> 'basis', v);
  return jsonb_build_object('clock_id', k.id, 'due_at', k.due_at);
end $$;

create or replace function app.clock_finish(p_clock uuid, p_actor uuid, p_at timestamptz, p_note text, p_doc uuid)
returns void language plpgsql security definer set search_path = '' as $$
declare k public.com_clocks;
begin
  update public.com_clocks set state = 'done', done_at = p_at, done_note = p_note, document_id = p_doc where id = p_clock and state in ('unverified', 'running') returning * into k; if not found then return; end if;
  perform app.cancel_timers('com_clock', k.id); perform app.close_inbox('com_clock', k.id);
  perform app.log_event(p_actor, 'CM02.DONE', 'com_clock', k.id, k.ref, (select project_id from public.com_contracts where id = k.contract_id), null, 'done', null, p_note, jsonb_build_object('at', p_at, 'late', p_at > k.due_at));
end $$;

create or replace function app.op_clock_done(p_actor uuid, p jsonb)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare k public.com_clocks; t public.com_terms; v_pr uuid; v_doc uuid := app.j_uuid(p, 'document_id');
begin
  perform app.require_fields(p, 'clock_id', 'done_at', 'note'); k := app.clock_get(app.j_uuid(p, 'clock_id')); select project_id into v_pr from public.com_contracts where id = k.contract_id; select * into t from public.com_terms where id = k.term_id;
  if p_actor is distinct from k.owner_id and p_actor is distinct from k.backup_id then perform app.com_lead(p_actor, v_pr); end if;
  if t.kind = 'notice' and t.party = 'us' then perform app.fail('policy_hold', 'A notice deadline is met by a notice with checked proof of service. Prepare it here.'); end if;
  if k.state = 'unverified' then perform app.fail('policy_hold', 'The deadline is not verified yet.'); end if;
  if app.j_ts(p, 'done_at') > now() + interval '5 minutes' then perform app.fail('invalid_input', 'This time is in the future.'); end if;
  perform app.com_doc(p_actor, v_doc, v_pr, 'Attach the proof.'); perform app.stock_link(p_actor, v_doc, 'com_clock', k.id); perform app.clock_finish(k.id, p_actor, app.j_ts(p, 'done_at'), btrim(p ->> 'note'), v_doc);
  return jsonb_build_object('clock_id', k.id);
end $$;

create or replace function app.op_clock_end(p_actor uuid, p jsonb)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare k public.com_clocks; v_pr uuid;
begin
  perform app.require_fields(p, 'clock_id', 'note'); k := app.clock_get(app.j_uuid(p, 'clock_id')); select project_id into v_pr from public.com_contracts where id = k.contract_id;
  if k.created_by = p_actor or not app.com_checker(p_actor, v_pr) then perform app.fail('forbidden', 'A reviewer or approver who did not start it decides that a deadline does not apply.'); end if;
  update public.com_clocks set state = 'ended', done_note = btrim(p ->> 'note') where id = k.id; perform app.cancel_timers('com_clock', k.id); perform app.close_inbox('com_clock', k.id);
  perform app.log_event(p_actor, 'CM02.END', 'com_clock', k.id, k.ref, v_pr, k.state, 'ended', null, p ->> 'note'); return jsonb_build_object('clock_id', k.id);
end $$;

-- ---------------------------------------------------------------------------------------------
-- CM03 (E06) Record an instruction or a delay. Anybody on the work can, also without a price or a clause.
-- ---------------------------------------------------------------------------------------------
create or replace function app.op_event_log(p_actor uuid, p jsonb)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare pr public.projects; e public.com_events; v_doc uuid := app.j_uuid(p, 'document_id'); v_tags text[]; v_who uuid; v_same jsonb; v_c uuid;
begin
  perform app.require_fields(p, 'project_id', 'title', 'request', 'person', 'channel', 'location', 'happened_at');
  select * into pr from public.projects where id = app.j_uuid(p, 'project_id');
  if pr.id is null or not (app.com_team(p_actor, pr.id) or app.person_works_on(p_actor, pr.id)) then perform app.fail('forbidden', 'You are not on this project. Ask its owner to record it.'); end if;
  -- a pause does not stop a contract, so a paused or terminated project still takes events
  if pr.stage in ('draft', 'intake', 'closed', 'unsuccessful') then perform app.fail('invalid_transition', 'This project has no running contract.'); end if;
  if app.j_ts(p, 'happened_at') > now() + interval '5 minutes' then perform app.fail('invalid_input', 'The event cannot be in the future.'); end if;
  if coalesce(app.j_ts(p, 'noticed_at'), app.j_ts(p, 'happened_at')) < app.j_ts(p, 'happened_at') then perform app.fail('invalid_input', 'It cannot be noticed before it happened.'); end if;
  perform app.com_doc(p_actor, v_doc, pr.id, null);
  select coalesce(array_agg(distinct x), '{}') into v_tags from jsonb_array_elements_text(coalesce(p -> 'tags', '[]'::jsonb)) x;
  if (select count(*) from public.com_contracts where project_id = pr.id and state = 'verified' and kind = 'client') = 1 then select id into v_c from public.com_contracts where project_id = pr.id and state = 'verified' and kind = 'client'; end if;
  insert into public.com_events (ref, project_id, contract_id, title, request, language, person, organization, channel, observers, location, happened_at, noticed_at, device_at, offline, fallback, logged_by, package_id, line_id, drawing, under_way, urgent, time_effect, cost_effect, tags, owner_id)
  values (app.next_ref('com_event', 'LC-EVT', 5), pr.id, v_c, btrim(p ->> 'title'), btrim(p ->> 'request'), app.j_text(p, 'language'), btrim(p ->> 'person'), app.j_text(p, 'organization'), p ->> 'channel', app.j_text(p, 'observers'), btrim(p ->> 'location'), app.j_ts(p, 'happened_at'), coalesce(app.j_ts(p, 'noticed_at'), app.j_ts(p, 'happened_at')), app.j_ts(p, 'device_at'), app.j_bool(p, 'offline'), app.j_text(p, 'fallback'), p_actor,
    (select id from public.work_packages where id = app.j_uuid(p, 'package_id') and project_id = pr.id), (select id from public.com_lines where id = app.j_uuid(p, 'line_id') and contract_id = v_c), app.j_text(p, 'drawing'), app.j_bool(p, 'under_way'), app.j_text(p, 'urgent'), coalesce(app.j_text(p, 'time_effect'), 'unknown'), coalesce(app.j_text(p, 'cost_effect'), 'unknown'), v_tags, pr.pm_id) returning * into e;
  perform app.stock_link(p_actor, v_doc, 'com_event', e.id);
  for v_who in select pr.pm_id where pr.pm_id is not null union select app.people_with_role('MGT') where pr.pm_id is null or e.urgent is not null loop
    perform app.notify(v_who, 'action', case when e.urgent is null then 'An instruction or delay was recorded' else 'Urgent: an instruction or delay was recorded' end, e.title || ', ' || e.location, 'com_event', e.id, e.ref, 'review', 'com-event:' || e.id::text || ':' || v_who::text); end loop;
  select coalesce(jsonb_agg(jsonb_build_object('id', x.id, 'ref', x.ref, 'title', x.title)), '[]'::jsonb) into v_same from public.com_events x where x.project_id = pr.id and x.id <> e.id and x.state <> 'duplicate' and app.normalize(x.location) = app.normalize(e.location) and app.normalize(x.person) = app.normalize(e.person) and abs(extract(epoch from x.happened_at - e.happened_at)) < 172800;
  perform app.log_event(p_actor, 'E06', 'com_event', e.id, e.ref, pr.id, null, 'new', null, null, jsonb_build_object('channel', e.channel, 'offline', e.offline, 'similar', jsonb_array_length(v_same)));
  return jsonb_build_object('event_id', e.id, 'ref', e.ref, 'similar', v_same);
end $$;

create or replace function app.event_get(p_id uuid, p_states text[] default array['new', 'open'])
returns public.com_events language plpgsql security definer set search_path = '' as $$
declare e public.com_events;
begin
  select * into e from public.com_events where id = p_id for update; if not found then perform app.fail('not_found', 'This event is unavailable.'); end if;
  if not e.state = any (p_states) then perform app.fail('invalid_transition', case e.state when 'closed' then 'This event is closed.' when 'duplicate' then 'This event was joined to another one.' else 'Review this event first.' end); end if; return e;
end $$;

create or replace function app.op_event_add(p_actor uuid, p jsonb)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare e public.com_events; v_doc uuid := app.j_uuid(p, 'document_id');
begin
  perform app.require_fields(p, 'event_id', 'kind', 'happened_at', 'source', 'body'); e := app.event_get(app.j_uuid(p, 'event_id'), array['new', 'open', 'closed', 'duplicate']);
  if not (app.com_team(p_actor, e.project_id) or app.person_works_on(p_actor, e.project_id) or e.logged_by = p_actor) then perform app.fail('forbidden', 'You are not on this project.'); end if;
  if app.j_ts(p, 'happened_at') > now() + interval '5 minutes' then perform app.fail('invalid_input', 'This time is in the future.'); end if;
  perform app.com_doc(p_actor, v_doc, e.project_id, null);
  insert into public.com_notes (event_id, kind, happened_at, source, body, document_id, author_id) values (e.id, p ->> 'kind', app.j_ts(p, 'happened_at'), btrim(p ->> 'source'), btrim(p ->> 'body'), v_doc, p_actor); perform app.stock_link(p_actor, v_doc, 'com_event', e.id);
  if e.disputed is not null and v_doc is not null then insert into public.document_holds (document_id, reason, placed_by) values (v_doc, 'Dispute on ' || e.ref, p_actor); end if;
  if e.owner_id is distinct from p_actor then perform app.notify(e.owner_id, 'info', 'A fact was added to an event', e.title, 'com_event', e.id, e.ref, 'fact', 'com-note:' || e.id::text || ':' || (select count(*) from public.com_notes where event_id = e.id)); end if;
  perform app.log_event(p_actor, 'E06.ADD', 'com_event', e.id, e.ref, e.project_id, null, null, null, null, jsonb_build_object('kind', p ->> 'kind')); return jsonb_build_object('event_id', e.id);
end $$;

-- The project owner corrects the classification. The first observation stays as it was written.
create or replace function app.op_event_review(p_actor uuid, p jsonb)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare e public.com_events; c public.com_contracts; v_ins text := p ->> 'instruction'; v_m uuid := app.j_uuid(p, 'mandate_id'); v_why text; v_tags text[]; b record;
begin
  perform app.require_fields(p, 'event_id', 'contract_id', 'tags', 'instruction', 'owner_id', 'time_effect', 'cost_effect'); e := app.event_get(app.j_uuid(p, 'event_id')); perform app.com_lead(p_actor, e.project_id);
  select * into c from public.com_contracts where id = app.j_uuid(p, 'contract_id') and project_id = e.project_id; if not found then perform app.fail('invalid_input', 'Choose a contract of this project.'); end if;
  if c.id is distinct from e.contract_id and exists (select 1 from public.com_branches where event_id = e.id and kind in ('variation', 'time', 'cost')) then perform app.fail('policy_hold', 'Work on this event already uses the other contract.'); end if;
  if v_ins not in ('unconfirmed', 'requested', 'verified', 'none') then perform app.fail('invalid_input', 'Choose the state of the instruction.'); end if;
  if v_ins = 'verified' then
    v_why := app.com_may(v_m, c.id, 'instruct', (e.happened_at at time zone 'Africa/Addis_Ababa')::date);
    if v_why is not null then perform app.fail('policy_hold', v_why || ' Ask for a written confirmation meanwhile.'); end if;
    if e.channel in ('spoken', 'phone', 'observed') and not exists (select 1 from public.com_notes where event_id = e.id and kind = 'confirmation') then perform app.fail('missing_evidence', 'A spoken instruction needs its written confirmation. Add it to the event first.'); end if;
  end if;
  select array_agg(distinct x) into v_tags from jsonb_array_elements_text(p -> 'tags') x;
  update public.com_events set contract_id = c.id, tags = v_tags, instruction = v_ins, mandate_id = case when v_ins = 'verified' then v_m end, owner_id = app.com_person(app.j_uuid(p, 'owner_id'), 'the owner'), time_effect = p ->> 'time_effect', cost_effect = p ->> 'cost_effect', urgent = app.j_text(p, 'urgent'), under_way = app.j_bool(p, 'under_way'),
    package_id = coalesce((select id from public.work_packages where id = app.j_uuid(p, 'package_id') and project_id = e.project_id), package_id), line_id = coalesce((select id from public.com_lines where id = app.j_uuid(p, 'line_id') and contract_id = c.id), line_id), drawing = coalesce(app.j_text(p, 'drawing'), drawing), state = 'open' where id = e.id;
  perform app.close_inbox('com_event', e.id, 'review');
  perform app.log_event(p_actor, 'CM03', 'com_event', e.id, e.ref, e.project_id, e.state, 'open', null, app.j_text(p, 'note'), jsonb_build_object('tags', v_tags, 'tags_before', e.tags, 'instruction', v_ins)); return jsonb_build_object('event_id', e.id);
end $$;

create or replace function app.op_event_join(p_actor uuid, p jsonb)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare e public.com_events; o public.com_events;
begin
  perform app.require_fields(p, 'event_id', 'same_as', 'note'); e := app.event_get(app.j_uuid(p, 'event_id')); perform app.com_lead(p_actor, e.project_id);
  select * into o from public.com_events where id = app.j_uuid(p, 'same_as') and project_id = e.project_id and state <> 'duplicate'; if o.id is null or o.id = e.id then perform app.fail('invalid_input', 'Choose the other event of this project.'); end if;
  if exists (select 1 from public.com_branches where event_id = e.id) or exists (select 1 from public.com_clocks where event_id = e.id and state in ('unverified', 'running')) or exists (select 1 from public.com_notices where event_id = e.id and state <> 'cancelled') then perform app.fail('policy_hold', 'Work already depends on this event. Join the other one to it.'); end if;
  update public.com_events set state = 'duplicate', duplicate_of = o.id, close_note = btrim(p ->> 'note') where id = e.id; perform app.close_inbox('com_event', e.id);
  perform app.log_event(p_actor, 'CM03.JOIN', 'com_event', e.id, e.ref, e.project_id, e.state, 'duplicate', null, p ->> 'note', jsonb_build_object('same_as', o.ref)); return jsonb_build_object('event_id', o.id);
end $$;

create or replace function app.op_event_branch(p_actor uuid, p jsonb)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare e public.com_events; c public.com_contracts; b public.com_branches; v_kind text := p ->> 'kind'; v_id uuid;
begin
  perform app.require_fields(p, 'event_id', 'kind', 'owner_id', 'next_step', 'next_check_on'); e := app.event_get(app.j_uuid(p, 'event_id'), array['open']); perform app.com_lead(p_actor, e.project_id);
  if exists (select 1 from public.com_branches where event_id = e.id and kind = v_kind) then perform app.fail('duplicate', 'This part is already open for the event.'); end if;
  c := app.com_get(e.contract_id, case when v_kind in ('variation', 'time', 'cost') then array['verified'] else array['draft', 'review', 'returned', 'verified'] end, case when v_kind in ('variation', 'time', 'cost') then 'client' end);
  if app.j_date(p, 'next_check_on') < app.business_date() then perform app.fail('invalid_input', 'The next check is in the past.'); end if;
  insert into public.com_branches (event_id, kind, owner_id, next_step, next_check_on, created_by) values (e.id, v_kind, app.com_person(app.j_uuid(p, 'owner_id'), 'the owner'), btrim(p ->> 'next_step'), app.j_date(p, 'next_check_on'), p_actor) returning * into b;
  if v_kind = 'variation' then insert into public.com_variations (ref, event_id, branch_id, contract_id, title, scope, created_by) values (app.next_ref('com_variation', 'LC-VAR', 5), e.id, b.id, c.id, e.title, coalesce(app.j_text(p, 'scope'), e.request), p_actor) returning id into v_id;
  elsif v_kind in ('time', 'cost') then insert into public.com_claims (ref, event_id, branch_id, contract_id, kind, title, clause, created_by) values (app.next_ref('com_claim', 'LC-CLM', 5), e.id, b.id, c.id, v_kind, e.title, app.j_text(p, 'clause'), p_actor) returning id into v_id; end if;
  perform app.set_timer('com_branch', b.id, 'check', 'overdue', app.buy_evening(b.next_check_on));
  if b.owner_id <> p_actor then perform app.notify(b.owner_id, 'action', 'A part of a contract event is yours', e.title || ': ' || b.next_step, 'com_event', e.id, e.ref, 'branch:' || b.id::text, 'com-branch:' || b.id::text || ':0', app.report_cutoff(b.next_check_on)); end if;
  perform app.log_event(p_actor, 'CM03.BRANCH', 'com_event', e.id, e.ref, e.project_id, null, null, null, null, jsonb_build_object('part', v_kind, 'owner', app.person_name(b.owner_id))); return jsonb_build_object('branch_id', b.id, 'id', v_id, 'event_id', e.id);
end $$;

create or replace function app.op_branch_update(p_actor uuid, p jsonb)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare b public.com_branches; e public.com_events; v_owner uuid;
begin
  perform app.require_fields(p, 'branch_id', 'next_step', 'next_check_on'); select * into b from public.com_branches where id = app.j_uuid(p, 'branch_id') for update; if not found then perform app.fail('not_found', 'This item is unavailable.'); end if; select * into e from public.com_events where id = b.event_id;
  if b.state <> 'open' then perform app.fail('invalid_transition', 'This part is closed.'); end if; if p_actor <> b.owner_id then perform app.com_lead(p_actor, e.project_id); end if;
  v_owner := coalesce(app.j_uuid(p, 'owner_id'), b.owner_id); if v_owner <> b.owner_id then perform app.com_lead(p_actor, e.project_id); v_owner := app.com_person(v_owner, 'the owner'); end if;
  if app.j_date(p, 'next_check_on') < app.business_date() then perform app.fail('invalid_input', 'The next check is in the past.'); end if;
  update public.com_branches set owner_id = v_owner, next_step = btrim(p ->> 'next_step'), next_check_on = app.j_date(p, 'next_check_on') where id = b.id returning * into b;
  perform app.cancel_timers('com_branch', b.id); perform app.set_timer('com_branch', b.id, 'check', 'overdue', app.buy_evening(b.next_check_on)); perform app.close_inbox('com_event', e.id, 'branch:' || b.id::text);
  if b.owner_id <> p_actor then perform app.notify(b.owner_id, 'action', 'A part of a contract event is yours', e.title || ': ' || b.next_step, 'com_event', e.id, e.ref, 'branch:' || b.id::text, 'com-branch:' || b.id::text || ':' || extract(epoch from clock_timestamp())::text, app.report_cutoff(b.next_check_on)); end if;
  perform app.log_event(p_actor, 'CM03.NEXT', 'com_event', e.id, e.ref, e.project_id, null, null, null, null, jsonb_build_object('part', b.kind, 'next', b.next_step, 'on', b.next_check_on, 'owner', app.person_name(b.owner_id))); return jsonb_build_object('branch_id', b.id);
end $$;

-- What still keeps one part open. The other parts of the same event do not matter here.
create or replace function app.branch_blockers(p_branch uuid)
returns text[] language plpgsql stable security definer set search_path = '' as $$
declare b public.com_branches; v text[] := '{}'; v_id uuid; n numeric;
begin
  select * into b from public.com_branches where id = p_branch;
  if b.kind = 'notice' then
    if exists (select 1 from public.com_notices where event_id = b.event_id and state not in ('served', 'cancelled')) then v := v || 'A notice has no checked proof of service'::text; end if;
    if exists (select 1 from public.com_clocks k join public.com_terms t on t.id = k.term_id where k.event_id = b.event_id and t.kind = 'notice' and k.state in ('unverified', 'running')) then v := v || 'A notice deadline still runs'::text; end if;
  elsif b.kind in ('variation', 'time', 'cost') then
    select id into v_id from public.com_variations where branch_id = b.id union all select id from public.com_claims where branch_id = b.id;
    if exists (select 1 from public.com_offers where coalesce(variation_id, claim_id) = v_id and state in ('review', 'returned', 'signing', 'signed')) then v := v || 'A submission is not sent yet'::text; end if;
    if exists (select 1 from public.com_offers f join public.com_offer_lines l on l.offer_id = f.id where coalesce(f.variation_id, f.claim_id) = v_id and app.com_live_offer(f.state) and l.accepted + l.rejected + l.withdrawn <> l.offered) then v := v || 'A part is not decided'::text; end if;
    if exists (select 1 from public.com_offers f join public.com_offer_lines l on l.offer_id = f.id where coalesce(f.variation_id, f.claim_id) = v_id and app.com_live_offer(f.state) and l.contested and l.rejected <> 0) then v := v || 'A rejected part is disputed'::text; end if;
    if exists (select 1 from public.com_replies r join public.com_offers f on f.id = r.offer_id where coalesce(f.variation_id, f.claim_id) = v_id and r.state = 'review') then v := v || 'An answer waits for review'::text; end if;
    if exists (select 1 from public.com_permits where variation_id = v_id and state in ('review', 'active') and route = 'price_open') then v := v || 'Work runs without an agreed price'::text; end if;
  end if;
  return v;
end $$;

create or replace function app.op_branch_close(p_actor uuid, p jsonb)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare b public.com_branches; e public.com_events; v text[];
begin
  perform app.require_fields(p, 'branch_id', 'outcome'); select * into b from public.com_branches where id = app.j_uuid(p, 'branch_id') for update; if not found then perform app.fail('not_found', 'This item is unavailable.'); end if; select * into e from public.com_events where id = b.event_id;
  if b.state <> 'open' then perform app.fail('invalid_transition', 'This part is closed.'); end if; perform app.com_lead(p_actor, e.project_id);
  v := app.branch_blockers(b.id); if cardinality(v) > 0 then perform app.fail('policy_hold', array_to_string(v, '. ') || '.'); end if;
  update public.com_branches set state = 'closed', outcome = btrim(p ->> 'outcome'), closed_by = p_actor, closed_at = now() where id = b.id; update public.com_claims set state = 'closed', outcome = btrim(p ->> 'outcome') where branch_id = b.id;
  perform app.cancel_timers('com_branch', b.id); perform app.close_inbox('com_event', e.id, 'branch:' || b.id::text);
  perform app.log_event(p_actor, 'CM03.PART_CLOSE', 'com_event', e.id, e.ref, e.project_id, null, null, null, p ->> 'outcome', jsonb_build_object('part', b.kind)); return jsonb_build_object('branch_id', b.id);
end $$;

create or replace function app.op_event_close(p_actor uuid, p jsonb)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare e public.com_events;
begin
  perform app.require_fields(p, 'event_id', 'note'); e := app.event_get(app.j_uuid(p, 'event_id'), array['open']); perform app.com_lead(p_actor, e.project_id);
  if exists (select 1 from public.com_branches where event_id = e.id and state = 'open') then perform app.fail('policy_hold', 'Some parts of this event are still open.'); end if;
  if exists (select 1 from public.com_clocks where event_id = e.id and state in ('unverified', 'running')) then perform app.fail('policy_hold', 'A deadline of this event still runs.'); end if;
  if exists (select 1 from public.com_notices where event_id = e.id and state not in ('served', 'cancelled')) then perform app.fail('policy_hold', 'A notice of this event is not finished.'); end if;
  if e.disputed is not null and not app.j_bool(p, 'dispute_settled') then perform app.fail('policy_hold', 'This event is in dispute. Confirm that it is settled.'); end if;
  if exists (select 1 from public.com_claims where event_id = e.id and state = 'open') then perform app.fail('policy_hold', 'A demand of the other party is still open.'); end if;
  update public.com_events set state = 'closed', close_note = btrim(p ->> 'note'), closed_at = now() where id = e.id; perform app.close_inbox('com_event', e.id);
  perform app.log_event(p_actor, 'CM03.CLOSE', 'com_event', e.id, e.ref, e.project_id, 'open', 'closed', null, p ->> 'note'); return jsonb_build_object('event_id', e.id);
end $$;

-- A dispute preserves every linked paper (D11). Lifting a hold later is a separate decision.
create or replace function app.op_event_dispute(p_actor uuid, p jsonb)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare e public.com_events; v_n int; v_who uuid := app.j_uuid(p, 'reviewer_id');
begin
  perform app.require_fields(p, 'event_id', 'issue', 'procedure', 'reviewer_id'); e := app.event_get(app.j_uuid(p, 'event_id'), array['open']); perform app.com_lead(p_actor, e.project_id); perform app.com_person(v_who, 'the reviewer');
  if e.disputed is not null then perform app.fail('invalid_transition', 'The dispute is already recorded.'); end if;
  update public.com_events set disputed = btrim(p ->> 'issue') || '. Procedure: ' || btrim(p ->> 'procedure') || '. Reviewer: ' || app.person_name(v_who) where id = e.id;
  insert into public.document_holds (document_id, reason, placed_by) select distinct l.document_id, 'Dispute on ' || e.ref, p_actor from public.document_links l where l.entity_type like 'com\_%' and l.entity_id in (select app.com_ids_of(e.id)); get diagnostics v_n = row_count;
  perform app.notify(v_who, 'action', 'A dispute needs your review', e.title, 'com_event', e.id, e.ref, 'dispute', 'com-dispute:' || e.id::text);
  perform app.log_event(p_actor, 'CM09.DISPUTE', 'com_event', e.id, e.ref, e.project_id, null, null, null, p ->> 'issue', jsonb_build_object('papers_kept', v_n)); return jsonb_build_object('event_id', e.id, 'papers_kept', v_n);
end $$;

create or replace function app.com_ids_of(p_event uuid)
returns setof uuid language sql stable security definer set search_path = '' as $$
  with v as (select id from public.com_variations where event_id = p_event), k as (select id from public.com_claims where event_id = p_event), f as (select id from public.com_offers where event_id = p_event)
  select p_event union select id from v union select id from k union select id from f union select id from public.com_notices where event_id = p_event union select id from public.com_clocks where event_id = p_event union select id from public.com_measures where variation_id in (select id from v)
    union select id from public.com_values where variation_id in (select id from v) union select id from public.com_permits where variation_id in (select id from v) union select id from public.com_replies where offer_id in (select id from f) union select source_id from public.com_cost_lines where claim_id in (select id from k)
$$;

-- ---------------------------------------------------------------------------------------------
-- CM04 Notices (E08). Prepared, signed, sent, delivered and checked are separate facts.
-- ---------------------------------------------------------------------------------------------
create or replace function app.recipients_write(p_notice uuid, p_offer uuid, p jsonb, t public.com_terms)
returns void language plpgsql security definer set search_path = '' as $$
declare x jsonb; n int := 0;
begin
  delete from public.com_recipients where notice_id = p_notice or offer_id = p_offer;
  for x in select app.rows_of(p, 'recipients') loop
    perform app.require_fields(x, 'name', 'address', 'channel');
    insert into public.com_recipients (notice_id, offer_id, name, address, channel, required, proof) values (p_notice, p_offer, btrim(x ->> 'name'), btrim(x ->> 'address'), btrim(x ->> 'channel'), not app.j_bool(x, 'copy_only'), coalesce(app.j_text(x, 'proof'), t.proof, 'delivery')); if not app.j_bool(x, 'copy_only') then n := n + 1; end if;
  end loop;
  if n = 0 then perform app.fail('missing_fields', 'Add at least one recipient who must receive it.'); end if;
end $$;

create or replace function app.op_notice_save(p_actor uuid, p jsonb)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare n public.com_notices; c public.com_contracts; e public.com_events; k public.com_clocks; t public.com_terms; v_id uuid := app.j_uuid(p, 'notice_id'); v_doc uuid := app.j_uuid(p, 'document_id'); v_rev uuid;
begin
  if v_id is not null then select * into n from public.com_notices where id = v_id for update; if not found then perform app.fail('not_found', 'This item is unavailable.'); end if; if n.state not in ('draft', 'returned') then perform app.fail('invalid_transition', 'This revision is fixed. Prepare a new notice.'); end if; end if;
  perform app.require_fields(p, 'kind', 'title', 'facts');
  select * into k from public.com_clocks where id = coalesce(n.clock_id, app.j_uuid(p, 'clock_id')); select * into t from public.com_terms where id = k.term_id; select * into e from public.com_events where id = coalesce(n.event_id, k.event_id, app.j_uuid(p, 'event_id'));
  c := app.com_get(coalesce(n.contract_id, k.contract_id, e.contract_id, app.j_uuid(p, 'contract_id')), array['review', 'returned', 'verified']); perform app.com_office(p_actor, c.project_id);
  if e.state in ('duplicate', 'closed') then perform app.fail('invalid_transition', 'This event is not open.'); end if;
  if n.id is null then insert into public.com_notices (ref, contract_id, event_id, clock_id, kind, title, facts, created_by) values (app.next_ref('com_notice', 'LC-NOT', 5), c.id, e.id, k.id, p ->> 'kind', btrim(p ->> 'title'), btrim(p ->> 'facts'), p_actor) returning * into n; end if;
  v_rev := app.com_doc(p_actor, v_doc, c.project_id, null);
  update public.com_notices set kind = p ->> 'kind', title = btrim(p ->> 'title'), facts = btrim(p ->> 'facts'), unknown = app.j_text(p, 'unknown'), document_id = coalesce(v_doc, document_id), revision_id = coalesce(v_rev, revision_id), revision = revision + case when state = 'returned' then 1 else 0 end, state = 'draft', created_by = p_actor where id = n.id returning * into n;
  if p ? 'recipients' then perform app.recipients_write(n.id, null, p, t); end if; perform app.stock_link(p_actor, v_doc, 'com_notice', n.id);
  perform app.log_event(p_actor, 'CM04.SAVE', 'com_notice', n.id, n.ref, c.project_id, null, 'draft', n.revision); return jsonb_build_object('notice_id', n.id, 'ref', n.ref);
end $$;

create or replace function app.op_notice_submit(p_actor uuid, p jsonb)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare n public.com_notices; c public.com_contracts; k public.com_clocks; t public.com_terms; v_req uuid;
begin
  perform app.require_fields(p, 'notice_id'); select * into n from public.com_notices where id = app.j_uuid(p, 'notice_id') for update; if not found then perform app.fail('not_found', 'This item is unavailable.'); end if; c := app.com_get(n.contract_id); perform app.com_office(p_actor, c.project_id);
  if n.state <> 'draft' then perform app.fail('invalid_transition', 'This notice is not a draft.'); end if;
  if n.document_id is null then perform app.fail('missing_evidence', 'Attach the exact text that will be sent.'); end if;
  if not exists (select 1 from public.com_recipients where notice_id = n.id and required) then perform app.fail('missing_fields', 'Add the recipients.'); end if;
  select * into k from public.com_clocks where id = n.clock_id; select * into t from public.com_terms where id = k.term_id;
  update public.com_notices set state = 'review', revision_id = app.com_doc(p_actor, document_id, c.project_id, 'Attach the text.') where id = n.id;
  v_req := app.open_approval(p_actor, 'E08', 'com_notice', n.id, n.ref, n.revision, c.project_id, 'Sign a notice: ' || n.title, jsonb_build_object('Contract', c.title || ', ' || c.number, 'To', (select string_agg(name || ' by ' || channel, '; ' order by name) from public.com_recipients where notice_id = n.id and required), 'Clause', t.clause, 'Facts', n.facts, 'Not known yet', n.unknown,
    'Deadline', case when k.id is null then 'No recorded deadline' when k.due_at is null then 'NOT VERIFIED. It may end on ' || to_char(k.earliest_at at time zone t.time_zone, 'DD Mon YYYY HH24:MI') else to_char(k.due_at at time zone t.time_zone, 'DD Mon YYYY HH24:MI') end), '[{"requirement":"SIGN","label":"Authorized signatory"}]'::jsonb, coalesce(n.event_id, n.id));
  return jsonb_build_object('notice_id', n.id, 'request_id', v_req);
end $$;

create or replace function app.op_notice_cancel(p_actor uuid, p jsonb)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare n public.com_notices; v_pr uuid;
begin
  perform app.require_fields(p, 'notice_id', 'note'); select * into n from public.com_notices where id = app.j_uuid(p, 'notice_id') for update; if not found then perform app.fail('not_found', 'This item is unavailable.'); end if; select project_id into v_pr from public.com_contracts where id = n.contract_id; perform app.com_lead(p_actor, v_pr);
  if n.state in ('served', 'cancelled') or exists (select 1 from public.com_dispatches d join public.com_recipients r on r.id = d.recipient_id where r.notice_id = n.id and not d.failed) then perform app.fail('invalid_transition', 'A notice that was sent cannot be cancelled. Send a correction.'); end if;
  update public.com_notices set state = 'cancelled', decision_note = btrim(p ->> 'note') where id = n.id; perform app.close_approvals('com_notice', n.id, null, 'cancelled', p ->> 'note');
  perform app.log_event(p_actor, 'CM04.CANCEL', 'com_notice', n.id, n.ref, v_pr, n.state, 'cancelled', null, p ->> 'note'); return jsonb_build_object('notice_id', n.id);
end $$;

-- Sending and proof, the same for a notice and for a submission.
create or replace function app.recipient_of(p_id uuid, out r public.com_recipients, out n public.com_notices, out f public.com_offers, out c public.com_contracts)
language plpgsql security definer set search_path = '' as $$
begin
  select * into r from public.com_recipients where id = p_id for update; if r.id is null then perform app.fail('not_found', 'This item is unavailable.'); end if;
  select * into n from public.com_notices where id = r.notice_id for update; select * into f from public.com_offers where id = r.offer_id for update; select * into c from public.com_contracts where id = coalesce(n.contract_id, f.contract_id);
end $$;

create or replace function app.op_proof_send(p_actor uuid, p jsonb)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare z record; r public.com_recipients; n public.com_notices; f public.com_offers; c public.com_contracts; d public.com_dispatches; v_doc uuid := app.j_uuid(p, 'document_id'); v_failed boolean := p ->> 'result' = 'failed'; v_at timestamptz := app.j_ts(p, 'sent_at'); g public.com_concessions;
begin
  perform app.require_fields(p, 'recipient_id', 'channel', 'reference', 'sent_at', 'result'); select * into z from app.recipient_of(app.j_uuid(p, 'recipient_id')); r := z.r; n := z.n; f := z.f; c := z.c; perform app.com_office(p_actor, c.project_id);
  if (n.id is not null and n.state <> 'signed' and n.state <> 'served') or (f.id is not null and f.state not in ('signed', 'sent', 'answered')) then perform app.fail('policy_hold', 'It is not signed for sending. A draft does not count as sent.'); end if;
  if v_at > now() + interval '5 minutes' or v_at < coalesce(n.signed_at, f.created_at) - interval '1 minute' then perform app.fail('invalid_input', 'Enter the real sending time, after the signature.'); end if;
  if v_failed then perform app.require_fields(p, 'note'); end if; perform app.com_doc(p_actor, v_doc, c.project_id, null);
  if f.id is not null and not v_failed then
    select * into g from public.com_concessions where id = f.concession_id;
    if f.state = 'signed' and g.id is not null and g.expires_on < (v_at at time zone 'Africa/Addis_Ababa')::date then perform app.fail('policy_hold', 'The approved concession ended on ' || app.com_day(g.expires_on) || '. Finance must decide again.'); end if;
    if f.state = 'signed' and f.valid_until < (v_at at time zone 'Africa/Addis_Ababa')::date then perform app.fail('policy_hold', 'This offer is no longer valid.'); end if;
  end if;
  insert into public.com_dispatches (recipient_id, channel, reference, sent_at, failed, note, document_id, sent_by) values (r.id, btrim(p ->> 'channel'), btrim(p ->> 'reference'), v_at, v_failed, app.j_text(p, 'note'), v_doc, p_actor) returning * into d;
  perform app.stock_link(p_actor, v_doc, case when n.id is null then 'com_offer' else 'com_notice' end, coalesce(n.id, f.id));
  if f.id is not null and f.state = 'signed' and not v_failed then perform app.offer_sent(f.id, p_actor, v_at); end if;
  if v_failed and r.required then perform app.notify((select pm_id from public.projects where id = c.project_id), 'alert', 'Sending to a required recipient failed', r.name || ', by ' || d.channel, case when n.id is null then 'com_offer' else 'com_notice' end, coalesce(n.id, f.id), coalesce(n.ref, f.ref), 'failed', 'com-failed:' || d.id::text); end if;
  perform app.log_event(p_actor, 'CM04.SEND', case when n.id is null then 'com_offer' else 'com_notice' end, coalesce(n.id, f.id), coalesce(n.ref, f.ref), c.project_id, null, case when v_failed then 'failed' else 'sent' end, null, p ->> 'note', jsonb_build_object('to', r.name, 'by', d.channel, 'at', v_at, 'other_channel', app.normalize(d.channel) is distinct from app.normalize(r.channel))); return jsonb_build_object('dispatch_id', d.id);
end $$;

create or replace function app.op_proof_record(p_actor uuid, p jsonb)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare d public.com_dispatches; z record; v_doc uuid := app.j_uuid(p, 'document_id'); c public.com_contracts; n public.com_notices; f public.com_offers;
begin
  perform app.require_fields(p, 'dispatch_id'); select * into d from public.com_dispatches where id = app.j_uuid(p, 'dispatch_id') for update; if not found then perform app.fail('not_found', 'This item is unavailable.'); end if; select * into z from app.recipient_of(d.recipient_id); c := z.c; n := z.n; f := z.f;
  if p_actor <> d.sent_by then perform app.com_office(p_actor, c.project_id); end if; if d.failed then perform app.fail('invalid_transition', 'This attempt failed.'); end if;
  if app.j_ts(p, 'delivered_at') is null and app.j_ts(p, 'acknowledged_at') is null then perform app.fail('missing_fields', 'Enter the time of delivery or of the acknowledgment.'); end if;
  if greatest(app.j_ts(p, 'delivered_at'), app.j_ts(p, 'acknowledged_at')) > now() + interval '5 minutes' or least(app.j_ts(p, 'delivered_at'), app.j_ts(p, 'acknowledged_at')) < d.sent_at then perform app.fail('invalid_input', 'The proof is dated before sending or in the future.'); end if;
  perform app.com_doc(p_actor, v_doc, c.project_id, 'Attach the proof.');
  update public.com_dispatches set delivered_at = coalesce(app.j_ts(p, 'delivered_at'), delivered_at), acknowledged_at = coalesce(app.j_ts(p, 'acknowledged_at'), acknowledged_at), proof_document_id = v_doc where id = d.id;
  perform app.stock_link(p_actor, v_doc, case when n.id is null then 'com_offer' else 'com_notice' end, coalesce(n.id, f.id)); perform app.log_event(p_actor, 'CM04.PROOF', case when n.id is null then 'com_offer' else 'com_notice' end, coalesce(n.id, f.id), coalesce(n.ref, f.ref), c.project_id); return jsonb_build_object('dispatch_id', d.id);
end $$;

-- The attempt whose evidence meets the rule for this recipient. Another channel does not replace the required one.
create or replace function app.recipient_proof(r public.com_recipients)
returns public.com_dispatches language sql stable security definer set search_path = '' as $$
  select d from public.com_dispatches d where d.recipient_id = r.id and not d.failed and app.normalize(d.channel) = app.normalize(r.channel) and case r.proof when 'dispatch' then d.document_id is not null or d.proof_document_id is not null when 'delivery' then d.delivered_at is not null and d.proof_document_id is not null else d.acknowledged_at is not null and d.proof_document_id is not null end
   order by case r.proof when 'dispatch' then d.sent_at when 'delivery' then d.delivered_at else d.acknowledged_at end limit 1
$$;

create or replace function app.op_proof_check(p_actor uuid, p jsonb)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare z record; r public.com_recipients; n public.com_notices; f public.com_offers; c public.com_contracts; d public.com_dispatches; v_at timestamptz;
begin
  perform app.require_fields(p, 'recipient_id', 'note'); select * into z from app.recipient_of(app.j_uuid(p, 'recipient_id')); r := z.r; n := z.n; f := z.f; c := z.c; select * into d from app.recipient_proof(r);
  if r.verified_at is not null then perform app.fail('invalid_transition', 'This proof was already checked.'); end if;
  if d.id is null then perform app.fail('missing_evidence', 'The recorded evidence does not meet the rule: ' || r.proof || ' by ' || r.channel || '.'); end if;
  if d.sent_by = p_actor or not app.com_checker(p_actor, c.project_id) then perform app.fail('forbidden', 'A reviewer or approver who did not send it checks the proof.'); end if;
  v_at := case r.proof when 'dispatch' then d.sent_at when 'delivery' then d.delivered_at else d.acknowledged_at end;
  update public.com_recipients set verified_by = p_actor, verified_at = now(), proved_at = v_at, check_note = btrim(p ->> 'note') where id = r.id;
  if n.id is not null and not exists (select 1 from public.com_recipients where notice_id = n.id and required and verified_at is null) then
    select max(proved_at) into v_at from public.com_recipients where notice_id = n.id and required;
    update public.com_notices set state = 'served', served_at = v_at where id = n.id; perform app.close_inbox('com_notice', n.id);
    if n.clock_id is not null then perform app.clock_finish(n.clock_id, p_actor, v_at, 'Notice ' || n.ref || ' served', n.document_id); end if;
  end if;
  perform app.log_event(p_actor, 'CM04.CHECK', case when n.id is null then 'com_offer' else 'com_notice' end, coalesce(n.id, f.id), coalesce(n.ref, f.ref), c.project_id, null, 'verified', null, p ->> 'note', jsonb_build_object('recipient', r.name, 'proved_at', r.proved_at)); return jsonb_build_object('recipient_id', r.id);
end $$;

-- ---------------------------------------------------------------------------------------------
-- CM05 Measurement against what was approved before this change
-- ---------------------------------------------------------------------------------------------
create or replace function app.op_variation_measure(p_actor uuid, p jsonb)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare v public.com_variations; c public.com_contracts; e public.com_events; m public.com_measures; l public.com_lines; x jsonb; v_doc uuid := app.j_uuid(p, 'document_id'); v_rev uuid; v_req uuid; v_code text;
begin
  perform app.require_fields(p, 'variation_id', 'method', 'measured_on', 'participants', 'lines'); select * into v from public.com_variations where id = app.j_uuid(p, 'variation_id') for update; if not found then perform app.fail('not_found', 'This item is unavailable.'); end if;
  c := app.com_get(v.contract_id); e := app.event_get(v.event_id, array['open']);
  if not (app.stock_role(p_actor, 'ENG', c.project_id) and app.com_team(p_actor, c.project_id)) then perform app.fail('forbidden', 'An engineer of this project measures the change.'); end if;
  if exists (select 1 from public.com_branches where id = v.branch_id and state = 'closed') then perform app.fail('invalid_transition', 'This change is closed.'); end if;
  if app.j_date(p, 'measured_on') > app.business_date() then perform app.fail('invalid_input', 'The measurement cannot be in the future.'); end if;
  v_rev := app.com_doc(p_actor, v_doc, c.project_id, 'Attach the measurement sheet or marked drawing.');
  update public.com_measures set state = 'replaced' where variation_id = v.id and state in ('review', 'returned');
  for m in select * from public.com_measures where variation_id = v.id loop perform app.close_approvals('com_measure', m.id, null, 'invalidated', 'A new measurement was recorded'); end loop;
  insert into public.com_measures (variation_id, revision, method, measured_on, participants, exceptions, document_id, revision_id, created_by) values (v.id, (select coalesce(max(revision), 0) + 1 from public.com_measures where variation_id = v.id), btrim(p ->> 'method'), app.j_date(p, 'measured_on'), btrim(p ->> 'participants'), app.j_text(p, 'exceptions'), v_doc, v_rev, p_actor) returning * into m;
  for x in select app.rows_of(p, 'lines') loop
    perform app.require_fields(x, 'quantity'); l := null;
    if app.j_uuid(x, 'line_id') is not null then
      select * into l from public.com_lines where id = app.j_uuid(x, 'line_id') and contract_id = c.id; if not found then perform app.fail('invalid_input', 'Choose a line of this contract.'); end if;
      if app.j_text(x, 'unit') is not null and app.normalize(x ->> 'unit') <> app.normalize(l.unit) then perform app.fail('invalid_input', l.code || ' is measured in ' || l.unit || '. Another unit needs a new item.'); end if;
    else
      perform app.require_fields(x, 'code', 'description', 'unit');
      select * into l from public.com_lines where contract_id = c.id and lower(btrim(code)) = lower(btrim(x ->> 'code'));
      -- an item this same change created earlier is measured again from the start
      if l.id is not null and l.added_by is distinct from v.id then perform app.fail('duplicate', 'Code ' || l.code || ' exists already. Choose that line, or give the new item its own code.'); end if;
    end if;
    v_code := coalesce(l.code, btrim(x ->> 'code'));
    if exists (select 1 from public.com_measure_lines where measure_id = m.id and key = lower(v_code)) then perform app.fail('duplicate', v_code || ' appears twice.'); end if;
    insert into public.com_measure_lines (measure_id, key, line_id, code, description, unit, location, replaces_id, signed_quantity, earlier_quantity, quantity, requested_quantity, joint_quantity, note)
    values (m.id, lower(v_code), l.id, v_code, coalesce(l.description, btrim(x ->> 'description')), coalesce(l.unit, btrim(x ->> 'unit')), coalesce(app.j_text(x, 'location'), l.location), (select id from public.com_lines where id = app.j_uuid(x, 'replaces_id') and contract_id = c.id),
      coalesce(l.quantity, 0), coalesce(app.com_quantity(l.id, v.id) - l.quantity, 0), app.j_num(x, 'quantity'), app.j_num(x, 'requested_quantity'), app.j_num(x, 'joint_quantity'), app.j_text(x, 'note'));
  end loop;
  if not exists (select 1 from public.com_measure_lines where measure_id = m.id and difference <> 0) then perform app.fail('invalid_input', 'Nothing differs from the approved quantities.'); end if;
  perform app.stock_link(p_actor, v_doc, 'com_measure', m.id);
  v_req := app.open_approval(p_actor, 'CM05', 'com_measure', m.id, v.ref, m.revision, c.project_id, 'Check the measurement of ' || v.title, jsonb_build_object('Method', m.method, 'Measured on', app.com_day(m.measured_on), 'With', m.participants, 'Lines', (select string_agg(code || ' ' || description || ': ' || app.num_text(signed_quantity + earlier_quantity) || ' approved, ' || app.num_text(quantity) || ' measured, difference ' || app.num_text(difference) || ' ' || unit, E'\n' order by code) from public.com_measure_lines where measure_id = m.id), 'Exceptions', m.exceptions),
    '[{"requirement":"REV","label":"Independent reviewer"}]'::jsonb, v.event_id);
  perform app.log_event(p_actor, 'CM05', 'com_variation', v.id, v.ref, c.project_id, null, 'review', m.revision); return jsonb_build_object('measure_id', m.id, 'request_id', v_req);
end $$;
