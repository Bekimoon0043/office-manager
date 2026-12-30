-- Volume 11, part 3: valuation, concession, claims, submissions, answers, permission to work,
-- certificates, receipts, security, settlement and the final account (CM06 to CM16).

-- An offer that was replaced keeps what was accepted from it. Its open rest moves to the new revision.
create or replace view app.com_offer_sums as
  select f.contract_id, coalesce(f.variation_id, f.claim_id) subject_id, f.unit, f.id offer_id, l.id line_id, l.key,
    case when f.state in ('sent', 'answered') then l.offered else l.accepted end sought, l.accepted,
    case when f.state in ('sent', 'answered') then l.rejected else 0 end rejected, case when f.state in ('sent', 'answered') then l.withdrawn else 0 end withdrawn,
    case when f.state in ('sent', 'answered') then l.offered - l.accepted - l.rejected - l.withdrawn else 0 end undecided,
    case when f.state in ('sent', 'answered') and l.contested then l.rejected else 0 end contested
  from public.com_offers f join public.com_offer_lines l on l.offer_id = f.id where f.state in ('sent', 'answered', 'superseded');

create or replace function app.com_position(p_contract uuid)
returns jsonb language sql stable security definer set search_path = '' as $$
  with c as (select * from public.com_contracts where id = p_contract),
  p as (select coalesce(sum(amount) filter (where amount > 0), 0) additions, -coalesce(sum(amount) filter (where amount < 0), 0) omissions from public.com_postings where contract_id = p_contract),
  o as (select coalesce(sum(sought), 0) sought, coalesce(sum(accepted), 0) accepted, coalesce(sum(undecided), 0) undecided, coalesce(sum(rejected), 0) rejected, coalesce(sum(withdrawn), 0) withdrawn, coalesce(sum(contested), 0) contested from app.com_offer_sums where contract_id = p_contract and unit = 'money'),
  k as (select coalesce((select certified_total from public.com_certs where contract_id = p_contract and state = 'certified' and kind in ('interim', 'final') order by no desc limit 1), 0) certified,
          coalesce(sum(net + tax_amount), 0) payable, coalesce(sum(retention), 0) withheld, coalesce(sum(recovery), 0) recovered from public.com_certs where contract_id = p_contract and state = 'certified'),
  r as (select coalesce(sum(s.amount), 0) received, coalesce(sum(s.amount) filter (where x.kind = 'retention'), 0) retention_received, coalesce(sum(s.amount) filter (where x.kind = 'advance'), 0) advance_received from public.com_shares s join public.com_receipts t on t.id = s.receipt_id join public.com_certs x on x.id = s.cert_id where t.contract_id = p_contract and s.state = 'verified' and t.state = 'verified'),
  u as (select coalesce(sum(amount), 0) total from public.com_receipts where contract_id = p_contract and state = 'verified')
  select jsonb_build_object('currency', c.currency, 'tax_basis', c.tax_basis, 'original', c.original_value, 'additions', p.additions, 'omissions', p.omissions, 'current', c.original_value + p.additions - p.omissions,
      'sought', o.sought, 'accepted', o.accepted, 'undecided', o.undecided, 'rejected', o.rejected, 'withdrawn', o.withdrawn, 'contested', o.contested,
      'certified', k.certified, 'not_certified', c.original_value + p.additions - p.omissions - k.certified, 'payable', k.payable, 'received', r.received, 'unpaid', k.payable - r.received, 'unmatched', u.total - r.received, 'withheld', k.withheld, 'retention_open', k.withheld - r.retention_received, 'advance_open', r.advance_received - k.recovered)
    from c, p, o, k, r, u
$$;
create or replace function app.com_time(p_contract uuid)
returns jsonb language sql stable security definer set search_path = '' as $$
  select jsonb_build_object('completion_on', c.completion_on, 'days', coalesce((select sum(days) from public.com_postings where contract_id = c.id), 0), 'current_on', app.com_completion(c.id), 'sought', x.s, 'accepted', x.a, 'rejected', x.r, 'undecided', x.u)
    from public.com_contracts c, lateral (select coalesce(sum(sought), 0) s, coalesce(sum(accepted), 0) a, coalesce(sum(rejected), 0) r, coalesce(sum(undecided), 0) u from app.com_offer_sums where contract_id = c.id and unit = 'days') x where c.id = p_contract
$$;

create or replace function app.variation_get(p_id uuid, out v public.com_variations, out c public.com_contracts)
language plpgsql security definer set search_path = '' as $$
begin
  select * into v from public.com_variations where id = p_id for update; if v.id is null then perform app.fail('not_found', 'This item is unavailable.'); end if; c := app.com_get(v.contract_id); perform app.event_get(v.event_id, array['open']);
  if exists (select 1 from public.com_branches where id = v.branch_id and state = 'closed') then perform app.fail('invalid_transition', 'This change is closed.'); end if;
end $$;
create or replace function app.claim_get(p_id uuid, out k public.com_claims, out c public.com_contracts)
language plpgsql security definer set search_path = '' as $$
begin
  select * into k from public.com_claims where id = p_id for update; if k.id is null then perform app.fail('not_found', 'This claim is unavailable.'); end if; c := app.com_get(k.contract_id); if k.state <> 'open' then perform app.fail('invalid_transition', 'This claim is closed.'); end if; perform app.event_get(k.event_id, array['open']);
end $$;

-- The approved quantities moved after the change was measured
create or replace function app.measure_stale(p_measure uuid)
returns boolean language sql stable security definer set search_path = '' as $$
  select exists (select 1 from public.com_measure_lines m join public.com_measures x on x.id = m.measure_id where m.measure_id = p_measure and m.line_id is not null and app.com_quantity(m.line_id, x.variation_id) <> m.signed_quantity + m.earlier_quantity)
$$;

-- ---------------------------------------------------------------------------------------------
-- CM06 Valuation. An unknown rate blocks the submission; it is never zero.
-- ---------------------------------------------------------------------------------------------
create or replace function app.op_variation_value(p_actor uuid, p jsonb)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare z record; v public.com_variations; c public.com_contracts; m public.com_measures; w public.com_values; l public.com_measure_lines; s public.com_lines; x jsonb; y jsonb; v_doc uuid := app.j_uuid(p, 'document_id'); v_rate numeric; v_req uuid; v_basis text; v_old uuid;
begin
  perform app.require_fields(p, 'variation_id', 'effective_on', 'lines'); select * into z from app.variation_get(app.j_uuid(p, 'variation_id')); v := z.v; c := z.c;
  if not (app.person_manages_project(p_actor, c.project_id) or app.person_has_role(p_actor, 'MGT') or (app.stock_role(p_actor, 'ENG', c.project_id) and app.com_team(p_actor, c.project_id)) or app.stock_role(p_actor, 'ACC', c.project_id)) then perform app.fail('forbidden', 'The project owner, an engineer or the accountant of this project prepares the value.'); end if;
  select * into m from public.com_measures where variation_id = v.id and state = 'checked' order by revision desc limit 1; if not found then perform app.fail('policy_hold', 'The measurement is not checked yet.'); end if;
  if app.measure_stale(m.id) then perform app.fail('stale_version', 'The approved quantities changed after this measurement. Measure again.'); end if;
  perform app.com_doc(p_actor, v_doc, c.project_id, null);
  for v_old in select id from public.com_values where variation_id = v.id and state in ('open', 'review', 'returned') loop update public.com_values set state = 'replaced' where id = v_old; perform app.close_approvals('com_value', v_old, null, 'invalidated', 'A new valuation was recorded'); end loop;
  insert into public.com_values (variation_id, measure_id, revision, currency, tax_basis, effective_on, document_id, state, created_by) values (v.id, m.id, (select coalesce(max(revision), 0) + 1 from public.com_values where variation_id = v.id), c.currency, c.tax_basis, app.j_date(p, 'effective_on'), v_doc, 'open', p_actor) returning * into w;
  for x in select app.rows_of(p, 'lines') loop
    perform app.require_fields(x, 'measure_line_id', 'basis', 'source'); select * into l from public.com_measure_lines where id = app.j_uuid(x, 'measure_line_id') and measure_id = m.id; if not found then perform app.fail('invalid_input', 'Use the lines of the checked measurement.'); end if;
    v_basis := x ->> 'basis'; v_rate := null; s := null;
    -- the parts of a built-up rate come inside the line, or as one list for all lines
    if v_basis = 'resource' and not x ? 'parts' then x := x || jsonb_build_object('parts', (select coalesce(jsonb_agg(q - 'measure_line_id'), '[]'::jsonb) from app.rows_of(p, 'parts') q where app.j_uuid(q, 'measure_line_id') = l.id)); end if;
    if v_basis in ('existing', 'comparable') then
      select * into s from public.com_lines where id = coalesce(app.j_uuid(x, 'source_line_id'), case when v_basis = 'existing' then l.line_id end) and contract_id = c.id; if s.id is null or s.rate is null then perform app.fail('invalid_input', l.code || ': choose the contract line with the rate.'); end if;
      if app.normalize(s.unit) <> app.normalize(l.unit) then perform app.fail('invalid_input', l.code || ': the units are different.'); end if;
      if v_basis = 'existing' and s.id is distinct from l.line_id then perform app.fail('invalid_input', l.code || ': another line is a comparable rate, not the agreed one.'); end if;
      if v_basis = 'existing' and coalesce(app.j_num(x, 'adjustment'), 0) <> 0 then perform app.fail('invalid_input', l.code || ': an adjusted rate is a comparable rate.'); end if;
      v_rate := s.rate + coalesce(app.j_num(x, 'adjustment'), 0);
    elsif v_basis = 'new' then v_rate := app.j_num(x, 'rate'); if v_rate is null then perform app.fail('missing_fields', l.code || ': enter the rate, or mark it as not known.'); end if;
    elsif v_basis = 'resource' then
      select sum(round(app.j_num(q, 'quantity') * app.j_num(q, 'unit_cost'), 4)) into v_rate from jsonb_array_elements(coalesce(x -> 'parts', '[]'::jsonb)) q; if v_rate is null then perform app.fail('missing_fields', l.code || ': list labour, material and equipment for one unit.'); end if;
    elsif v_basis = 'unresolved' then perform app.require_fields(x, 'owner_id'); perform app.com_person(app.j_uuid(x, 'owner_id'), 'the one who finds the rate');
    else perform app.fail('invalid_input', 'Choose how the rate was found.'); end if;
    if v_rate < 0 then perform app.fail('invalid_input', l.code || ': a rate is not negative. The omitted quantity makes the credit.'); end if;
    insert into public.com_value_lines (value_id, measure_line_id, basis, source_line_id, base_rate, adjustment, rate, amount, parts, source, provisional, owner_id)
    values (w.id, l.id, v_basis, s.id, coalesce(s.rate, v_rate), coalesce(app.j_num(x, 'adjustment'), 0), v_rate, round(l.difference * v_rate, 2), coalesce(x -> 'parts', '[]'::jsonb), btrim(x ->> 'source'), app.j_bool(x, 'provisional') or coalesce(s.provisional, false), app.j_uuid(x, 'owner_id'));
    if v_basis = 'unresolved' and app.j_uuid(x, 'owner_id') <> p_actor then perform app.notify(app.j_uuid(x, 'owner_id'), 'action', 'Find a missing rate', l.code || ' ' || l.description, 'com_variation', v.id, v.ref, 'rate', 'com-rate:' || w.id::text || ':' || l.id::text); end if;
  end loop;
  if exists (select 1 from public.com_measure_lines a where a.measure_id = m.id and a.difference <> 0 and not exists (select 1 from public.com_value_lines b where b.value_id = w.id and b.measure_line_id = a.id)) then perform app.fail('missing_fields', 'Every changed line needs a value or an open mark.'); end if;
  update public.com_values set additions = coalesce((select sum(amount) from public.com_value_lines where value_id = w.id and amount > 0), 0), omissions = -coalesce((select sum(amount) from public.com_value_lines where value_id = w.id and amount < 0), 0), open_lines = (select count(*) from public.com_value_lines where value_id = w.id and rate is null) where id = w.id returning * into w;
  perform app.stock_link(p_actor, v_doc, 'com_value', w.id); perform app.close_inbox('com_variation', v.id, 'rate');
  if w.open_lines = 0 then
    update public.com_values set state = 'review' where id = w.id;
    v_req := app.open_approval(p_actor, 'CM06', 'com_value', w.id, v.ref, w.revision, c.project_id, 'Approve the value of ' || v.title, jsonb_build_object('Lines', (select string_agg(a.code || ' ' || a.description || ': ' || app.num_text(a.difference) || ' ' || a.unit || ' at ' || app.num_text(b.rate) || ' = ' || app.com_amount(b.amount, c.currency) || ' (' || replace(b.basis, '_', ' ') || ': ' || b.source || ')', E'\n' order by a.code) from public.com_value_lines b join public.com_measure_lines a on a.id = b.measure_line_id where b.value_id = w.id),
      'Additions', app.com_amount(w.additions, c.currency), 'Omissions, as credit', app.com_amount(w.omissions, c.currency), 'Change before any concession', app.com_amount(w.additions - w.omissions, c.currency), 'Tax', c.tax_basis), '[{"requirement":"TEC","label":"Scope and quantities"},{"requirement":"FIN","label":"Rates and credits"}]'::jsonb, v.event_id);
  end if;
  perform app.log_event(p_actor, 'CM06', 'com_variation', v.id, v.ref, c.project_id, null, case when w.open_lines = 0 then 'review' else 'open' end, w.revision, null, jsonb_build_object('open_rates', w.open_lines)); return jsonb_build_object('value_id', w.id, 'request_id', v_req, 'open_lines', w.open_lines);
end $$;

-- What we expect it to cost us. Kept away from the technical side.
create or replace function app.op_variation_estimate(p_actor uuid, p jsonb)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare w public.com_values; z record; c public.com_contracts;
begin
  perform app.require_fields(p, 'value_id', 'amount', 'note'); select * into w from public.com_values where id = app.j_uuid(p, 'value_id') for update; if not found then perform app.fail('not_found', 'This item is unavailable.'); end if; select * into z from app.variation_get(w.variation_id); c := z.c;
  if not (app.is_authority_holder(p_actor, 'FIN', c.project_id) or app.stock_role(p_actor, 'ACC', c.project_id)) then perform app.fail('forbidden', 'The financial authority or the accountant enters the expected cost.'); end if;
  if app.j_num(p, 'amount') < 0 then perform app.fail('invalid_input', 'The cost cannot be negative.'); end if; if w.state = 'replaced' then perform app.fail('invalid_transition', 'Use the current valuation.'); end if;
  if exists (select 1 from public.com_concessions where value_id = w.id and state in ('review', 'approved')) then perform app.fail('policy_hold', 'A concession already uses this cost.'); end if;
  update public.com_values set est_cost = app.j_num(p, 'amount'), est_note = btrim(p ->> 'note'), est_by = p_actor where id = w.id;
  perform app.log_event(p_actor, 'CM06.COST', 'com_value', w.id, (z.v).ref, c.project_id, null, null, w.revision, p ->> 'note'); return jsonb_build_object('value_id', w.id);
end $$;

-- ---------------------------------------------------------------------------------------------
-- CM07 Concession. Finance proposes, management confirms. The measurement stays as it is.
-- ---------------------------------------------------------------------------------------------
create or replace function app.op_concession_save(p_actor uuid, p jsonb)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare w public.com_values; z record; c public.com_contracts; v public.com_variations; g public.com_concessions; v_ids uuid[]; v_w numeric[]; v_base numeric; v_amount numeric; v_parts numeric[]; v_left numeric; v_req uuid; i int; r record;
begin
  perform app.require_fields(p, 'value_id', 'kind', 'rationale', 'expires_on', 'line_ids'); select * into w from public.com_values where id = app.j_uuid(p, 'value_id') for update; if not found then perform app.fail('not_found', 'This item is unavailable.'); end if; select * into z from app.variation_get(w.variation_id); v := z.v; c := z.c;
  if not app.is_authority_holder(p_actor, 'FIN', c.project_id) then perform app.fail('forbidden', 'The financial authority proposes a concession.'); end if;
  if w.state <> 'approved' then perform app.fail('policy_hold', 'The full value is not approved yet.'); end if; if app.j_date(p, 'expires_on') < app.business_date() then perform app.fail('invalid_input', 'The last day is in the past.'); end if;
  select array_agg(l.id order by a.code), array_agg(l.amount order by a.code), sum(l.amount) into v_ids, v_w, v_base from public.com_value_lines l join public.com_measure_lines a on a.id = l.measure_line_id where l.value_id = w.id and l.id in (select x::uuid from jsonb_array_elements_text(p -> 'line_ids') x);
  if v_ids is null or cardinality(v_ids) <> (select count(distinct x) from jsonb_array_elements_text(p -> 'line_ids') x) then perform app.fail('invalid_input', 'Choose lines of this valuation.'); end if;
  if exists (select 1 from unnest(v_w) x where x <= 0) then perform app.fail('invalid_input', 'A concession applies to added work only. An omission stays a full credit.'); end if;
  if p ->> 'kind' = 'percent' then perform app.require_fields(p, 'percent'); if app.j_num(p, 'percent') <= 0 or app.j_num(p, 'percent') > 100 then perform app.fail('invalid_input', 'Enter a percentage up to 100.'); end if; v_amount := round(v_base * app.j_num(p, 'percent') / 100, 2); else perform app.require_fields(p, 'amount'); v_amount := round(app.j_num(p, 'amount'), 2); end if;
  if v_amount <= 0 or v_amount > v_base then perform app.fail('invalid_input', 'The concession must be between zero and the chosen lines.'); end if;
  v_left := w.additions - w.omissions - v_amount;
  for r in select id from public.com_concessions where value_id = w.id and state = 'review' loop update public.com_concessions set state = 'replaced' where id = r.id; perform app.close_approvals('com_concession', r.id, null, 'invalidated', 'A new concession was proposed'); end loop;
  insert into public.com_concessions (ref, value_id, kind, percent, base, amount, rationale, conditions, expires_on, partial_ok, disclose, below_cost, created_by)
  values (app.next_ref('com_concession', 'LC-CNC', 5), w.id, p ->> 'kind', case when p ->> 'kind' = 'percent' then app.j_num(p, 'percent') end, v_base, v_amount, btrim(p ->> 'rationale'), app.j_text(p, 'conditions'), app.j_date(p, 'expires_on'), app.j_bool(p, 'partial_ok'), coalesce(app.j_bool(p, 'disclose', true), true), coalesce(v_left < w.est_cost, false), p_actor) returning * into g;
  v_parts := app.split_amount(v_amount, v_w, 2); for i in 1 .. cardinality(v_ids) loop insert into public.com_concession_lines values (g.id, v_ids[i], v_parts[i]); end loop;
  v_req := app.open_approval(p_actor, 'CM07', 'com_concession', g.id, g.ref, 1, c.project_id, case when g.below_cost then 'Confirm a concession BELOW COST for ' else 'Confirm a concession for ' end || v.title, jsonb_build_object('Value before', app.com_amount(w.additions - w.omissions, c.currency), 'Concession', app.com_amount(v_amount, c.currency) || coalesce(', ' || app.num_text(g.percent) || '% of ' || app.com_amount(v_base, c.currency), ''), 'Offer', app.com_amount(v_left, c.currency), 'Expected cost', coalesce(app.com_amount(w.est_cost, c.currency), 'NOT RECORDED'), 'Left after cost', app.com_amount(v_left - w.est_cost, c.currency),
    'Below cost', case when g.below_cost then 'YES. Approve only if management accepts the loss.' end, 'Reason', g.rationale, 'Conditions', g.conditions, 'Last day', app.com_day(g.expires_on), 'If the client accepts a part', case when g.partial_ok then 'The concession holds for that part' else 'A new decision is needed' end), '[{"requirement":"MGT","label":"Management"}]'::jsonb, v.event_id);
  perform app.log_event(p_actor, 'CM07', 'com_concession', g.id, g.ref, c.project_id, null, 'review', null, null); return jsonb_build_object('concession_id', g.id, 'request_id', v_req, 'amount', v_amount);
end $$;

-- ---------------------------------------------------------------------------------------------
-- CM11 Time. Requested, determined and outstanding days stay apart.
-- ---------------------------------------------------------------------------------------------
create or replace function app.op_claim_time(p_actor uuid, p jsonb)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare z record; k public.com_claims; c public.com_contracts; a public.com_assessments; v_doc uuid := app.j_uuid(p, 'document_id'); v_other text;
begin
  perform app.require_fields(p, 'claim_id', 'cutoff_on', 'schedule', 'milestone', 'from_on', 'to_on', 'cause', 'local_days', 'requested_days', 'day_unit', 'method'); select * into z from app.claim_get(app.j_uuid(p, 'claim_id')); k := z.k; c := z.c; if k.kind <> 'time' then perform app.fail('invalid_input', 'This is not a time claim.'); end if;
  if not (app.person_manages_project(p_actor, c.project_id) or app.person_has_role(p_actor, 'MGT') or (app.stock_role(p_actor, 'ENG', c.project_id) and app.com_team(p_actor, c.project_id))) then perform app.fail('forbidden', 'The project owner or an engineer of this project assesses the time.'); end if;
  if app.j_date(p, 'to_on') < app.j_date(p, 'from_on') then perform app.fail('invalid_input', 'The delay ends before it starts.'); end if;
  perform app.com_doc(p_actor, v_doc, c.project_id, 'Attach the schedule analysis.');
  -- days of two delays in the same period are never added up by the platform
  select string_agg(distinct e.ref || ' ' || e.title, ', ') into v_other from public.com_claims o join public.com_events e on e.id = o.event_id join lateral (select * from public.com_assessments where claim_id = o.id order by no desc limit 1) x on true
    where o.kind = 'time' and o.id <> k.id and o.contract_id = c.id and daterange(x.from_on, x.to_on, '[]') && daterange(app.j_date(p, 'from_on'), app.j_date(p, 'to_on'), '[]');
  if v_other is not null and app.j_text(p, 'overlap_note') is null then perform app.fail('policy_hold', 'This period overlaps with ' || v_other || '. Explain how the days were separated.'); end if;
  if app.j_num(p, 'requested_days') <= 0 then perform app.fail('invalid_input', 'Enter the days asked for in all.'); end if;
  if app.j_num(p, 'requested_days') <> greatest(app.j_num(p, 'local_days') - coalesce(app.j_num(p, 'allowance_days'), 0) - coalesce(app.j_num(p, 'recovered_days'), 0), 0) and app.j_text(p, 'difference_note') is null then perform app.fail('missing_fields', 'The days asked for differ from the calculated effect. Explain the difference.'); end if;
  if app.j_num(p, 'requested_days') < (select coalesce(sum(accepted), 0) from app.com_offer_sums where subject_id = k.id) then perform app.fail('invalid_input', 'More days than this are already accepted.'); end if;
  insert into public.com_assessments (claim_id, no, cutoff_on, schedule, milestone, activity_id, from_on, to_on, cause, local_days, allowance_days, recovered_days, requested_days, day_unit, method, mitigation, overlap_note, difference_note, document_id, created_by)
  values (k.id, (select coalesce(max(no), 0) + 1 from public.com_assessments where claim_id = k.id), app.j_date(p, 'cutoff_on'), btrim(p ->> 'schedule'), btrim(p ->> 'milestone'), (select x.id from public.activities x join public.work_packages w on w.id = x.package_id where x.id = app.j_uuid(p, 'activity_id') and w.project_id = c.project_id), app.j_date(p, 'from_on'), app.j_date(p, 'to_on'), btrim(p ->> 'cause'), app.j_num(p, 'local_days')::int, coalesce(app.j_num(p, 'allowance_days'), 0)::int, coalesce(app.j_num(p, 'recovered_days'), 0)::int, app.j_num(p, 'requested_days')::int, p ->> 'day_unit', btrim(p ->> 'method'), app.j_text(p, 'mitigation'), app.j_text(p, 'overlap_note'), app.j_text(p, 'difference_note'), v_doc, p_actor) returning * into a;
  perform app.stock_link(p_actor, v_doc, 'com_claim', k.id);
  perform app.log_event(p_actor, 'CM11', 'com_claim', k.id, k.ref, c.project_id, null, null, a.no, null, jsonb_build_object('effect', a.impact_days, 'requested', a.requested_days, 'overlaps', v_other)); return jsonb_build_object('assessment_id', a.id, 'impact_days', a.impact_days);
end $$;

-- ---------------------------------------------------------------------------------------------
-- CM12 Cost. One supported cost is recovered once.
-- ---------------------------------------------------------------------------------------------
create or replace function app.op_source_save(p_actor uuid, p jsonb)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare s public.com_sources; v_pr uuid := app.j_uuid(p, 'project_id'); v_doc uuid := app.j_uuid(p, 'document_id'); x record;
begin
  perform app.require_fields(p, 'project_id', 'cost_group', 'what', 'record_no', 'from_on', 'to_on', 'stage', 'amount', 'currency'); if not app.stock_role(p_actor, 'ACC', v_pr) then perform app.fail('forbidden', 'The accountant records the cost sources.'); end if;
  select ref, what into x from public.com_sources where project_id = v_pr and lower(btrim(record_no)) = lower(btrim(p ->> 'record_no')) and lower(btrim(what)) = lower(btrim(p ->> 'what')); if found then perform app.fail('duplicate', 'This cost is already recorded as ' || x.ref || '.'); end if;
  if app.j_num(p, 'amount') <= 0 or app.j_date(p, 'to_on') < app.j_date(p, 'from_on') then perform app.fail('invalid_input', 'Check the amount and the dates.'); end if;
  perform app.com_doc(p_actor, v_doc, v_pr, 'Attach the record of this cost.');
  insert into public.com_sources (ref, project_id, cost_group, what, record_no, supplier, from_on, to_on, quantity, unit, stage, amount, currency, document_id, created_by) values (app.next_ref('com_source', 'LC-CS', 5), v_pr, p ->> 'cost_group', btrim(p ->> 'what'), btrim(p ->> 'record_no'), app.j_text(p, 'supplier'), app.j_date(p, 'from_on'), app.j_date(p, 'to_on'), app.j_num(p, 'quantity'), app.j_text(p, 'unit'), p ->> 'stage', round(app.j_num(p, 'amount'), 2), upper(btrim(p ->> 'currency')), v_doc, p_actor) returning * into s;
  perform app.stock_link(p_actor, v_doc, 'com_source', s.id); perform app.log_event(p_actor, 'CM12.SOURCE', 'com_source', s.id, s.ref, v_pr); return jsonb_build_object('source_id', s.id, 'ref', s.ref);
end $$;

create or replace function app.source_get(p_actor uuid, p_id uuid)
returns public.com_sources language plpgsql security definer set search_path = '' as $$
declare s public.com_sources;
begin select * into s from public.com_sources where id = p_id for update; if not found then perform app.fail('not_found', 'This cost is unavailable.'); end if; if not app.stock_role(p_actor, 'ACC', s.project_id) then perform app.fail('forbidden', 'The accountant records the cost sources.'); end if; return s; end $$;

-- A cost that a change order already recovers
create or replace function app.op_source_use(p_actor uuid, p jsonb)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare s public.com_sources; z record;
begin
  perform app.require_fields(p, 'source_id', 'variation_id', 'amount'); s := app.source_get(p_actor, app.j_uuid(p, 'source_id')); select * into z from app.variation_get(app.j_uuid(p, 'variation_id'));
  if (z.c).project_id <> s.project_id or (z.c).currency <> s.currency then perform app.fail('invalid_input', 'The cost and the change need the same project and currency.'); end if;
  update public.com_allocations set released_at = now() where source_id = s.id and variation_id = (z.v).id and released_at is null;
  insert into public.com_allocations (source_id, variation_id, amount, note, created_by) values (s.id, (z.v).id, app.j_num(p, 'amount'), app.j_text(p, 'note'), p_actor);
  perform app.log_event(p_actor, 'CM12.USE', 'com_source', s.id, s.ref, s.project_id, null, null, null, p ->> 'note', jsonb_build_object('for', (z.v).ref)); return jsonb_build_object('source_id', s.id);
end $$;

-- A later supplier credit lowers what can be recovered and puts every affected claim back on somebody's desk.
create or replace function app.op_source_reduce(p_actor uuid, p jsonb)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare s public.com_sources; x record; v_doc uuid := app.j_uuid(p, 'document_id'); n int := 0;
begin
  perform app.require_fields(p, 'source_id', 'reduced', 'note'); s := app.source_get(p_actor, app.j_uuid(p, 'source_id')); if app.j_num(p, 'reduced') <= s.reduced or app.j_num(p, 'reduced') > s.amount then perform app.fail('invalid_input', 'Enter the credit in all. It is higher than before and not above the cost.'); end if;
  perform app.com_doc(p_actor, v_doc, s.project_id, 'Attach the credit note.'); perform app.stock_link(p_actor, v_doc, 'com_source', s.id);
  update public.com_sources set reduced = app.j_num(p, 'reduced'), reduce_note = btrim(p ->> 'note') where id = s.id;
  if (select coalesce(sum(amount), 0) from public.com_allocations where source_id = s.id and released_at is null) > s.amount - app.j_num(p, 'reduced') then
    for x in select coalesce(k.id, v.id) id, coalesce(k.ref, v.ref) ref, case when k.id is null then 'com_variation' else 'com_claim' end kind, b.owner_id from public.com_allocations a left join public.com_claims k on k.id = a.claim_id left join public.com_variations v on v.id = a.variation_id join public.com_branches b on b.id = coalesce(k.branch_id, v.branch_id) where a.source_id = s.id and a.released_at is null loop
      n := n + 1; perform app.notify(x.owner_id, 'alert', 'A supplier credit lowers a cost you recover', s.what || '. Correct the claim', x.kind, x.id, x.ref, 'credit', 'com-credit:' || s.id::text || ':' || x.id::text || ':' || app.num_text(app.j_num(p, 'reduced'))); end loop;
    perform app.raise_exception_case('commercial', 'com_source', s.id, s.ref, s.project_id, 'More of ' || s.what || ' is recovered than it cost after the supplier credit', 'Correct the claim or return the amount', 'com-over:' || s.id::text, null);
  end if;
  perform app.log_event(p_actor, 'CM12.CREDIT', 'com_source', s.id, s.ref, s.project_id, null, null, null, p ->> 'note', jsonb_build_object('affected', n)); return jsonb_build_object('source_id', s.id, 'affected', n);
end $$;

create or replace function app.op_claim_cost(p_actor uuid, p jsonb)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare z record; k public.com_claims; c public.com_contracts; s public.com_sources; x jsonb; v_free numeric; v_gross numeric := 0; v_ok numeric := 0;
begin
  perform app.require_fields(p, 'claim_id', 'lines'); select * into z from app.claim_get(app.j_uuid(p, 'claim_id')); k := z.k; c := z.c; if k.kind <> 'cost' then perform app.fail('invalid_input', 'This is not a cost claim.'); end if;
  if not app.stock_role(p_actor, 'ACC', c.project_id) then perform app.fail('forbidden', 'The accountant assembles the cost.'); end if;
  if exists (select 1 from public.com_offers where claim_id = k.id and state in ('review', 'signing', 'signed')) then perform app.fail('policy_hold', 'A submission of this claim is being decided.'); end if;
  delete from public.com_cost_lines where claim_id = k.id; update public.com_allocations set released_at = now() where claim_id = k.id and released_at is null;
  for x in select app.rows_of(p, 'lines') loop
    perform app.require_fields(x, 'source_id', 'amount', 'basis'); select * into s from public.com_sources where id = app.j_uuid(x, 'source_id') and project_id = c.project_id for update; if not found then perform app.fail('invalid_input', 'Choose recorded costs of this project.'); end if;
    if s.currency <> c.currency then perform app.fail('invalid_input', s.what || ' is in ' || s.currency || '. Record it in the contract currency with its rate paper.'); end if; if app.j_num(x, 'amount') > s.amount then perform app.fail('invalid_input', s.what || ' cost ' || app.com_amount(s.amount, s.currency) || ' only.'); end if;
    insert into public.com_cost_lines (claim_id, source_id, amount, basis) values (k.id, s.id, app.j_num(x, 'amount'), btrim(x ->> 'basis'));
    v_free := least(app.j_num(x, 'amount'), app.com_supported(s.id, k.id)); if v_free > 0 then insert into public.com_allocations (source_id, claim_id, amount, created_by) values (s.id, k.id, v_free, p_actor); end if;
    v_gross := v_gross + app.j_num(x, 'amount'); v_ok := v_ok + v_free;
  end loop;
  if not exists (select 1 from public.com_sources q join public.com_cost_lines l on l.source_id = q.id where l.claim_id = k.id and (select coalesce(sum(amount), 0) from public.com_allocations where source_id = q.id and released_at is null) > q.amount - q.reduced) then for s in select q.* from public.com_sources q join public.com_cost_lines l on l.source_id = q.id where l.claim_id = k.id loop perform app.resolve_exception_case('com-over:' || s.id::text, p_actor, 'The claim was corrected'); end loop; end if;
  perform app.log_event(p_actor, 'CM12', 'com_claim', k.id, k.ref, c.project_id, null, null, null, null, jsonb_build_object('lines', jsonb_array_length(p -> 'lines'), 'duplicates_removed', v_gross > v_ok)); return jsonb_build_object('claim_id', k.id, 'gross', v_gross, 'supported', v_ok);
end $$;

-- A demand of the other party. It is never taken off a receivable by itself.
create or replace function app.op_claim_against(p_actor uuid, p jsonb)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare e public.com_events; c public.com_contracts; k public.com_claims; v_doc uuid := app.j_uuid(p, 'document_id');
begin
  perform app.require_fields(p, 'event_id', 'title'); e := app.event_get(app.j_uuid(p, 'event_id'), array['open']); c := app.com_get(e.contract_id); perform app.com_lead(p_actor, c.project_id);
  if app.j_num(p, 'demanded') is null and app.j_num(p, 'demanded_days') is null then perform app.fail('missing_fields', 'Enter the amount or the days they ask for.'); end if;
  perform app.com_doc(p_actor, v_doc, c.project_id, 'Attach their claim.');
  insert into public.com_claims (ref, event_id, contract_id, kind, title, clause, demanded, demanded_days, document_id, created_by) values (app.next_ref('com_claim', 'LC-CLM', 5), e.id, c.id, 'against', btrim(p ->> 'title'), app.j_text(p, 'clause'), app.j_num(p, 'demanded'), app.j_num(p, 'demanded_days')::int, v_doc, p_actor) returning * into k;
  perform app.stock_link(p_actor, v_doc, 'com_claim', k.id); perform app.log_event(p_actor, 'CM12.AGAINST', 'com_claim', k.id, k.ref, c.project_id, null, 'open'); return jsonb_build_object('claim_id', k.id);
end $$;

create or replace function app.op_claim_answer(p_actor uuid, p jsonb)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare z record; k public.com_claims; c public.com_contracts; v_close boolean := app.j_bool(p, 'close'); v_doc uuid := app.j_uuid(p, 'document_id');
begin
  perform app.require_fields(p, 'claim_id', 'note'); select * into z from app.claim_get(app.j_uuid(p, 'claim_id')); k := z.k; c := z.c; if k.kind <> 'against' then perform app.fail('invalid_input', 'This is our own claim.'); end if;
  if v_close then
    if not app.is_authority_holder(p_actor, 'FIN', c.project_id) or k.created_by = p_actor then perform app.fail('forbidden', 'The financial authority closes a demand with the agreed result.'); end if; perform app.com_doc(p_actor, v_doc, c.project_id, 'Attach the agreed result.'); perform app.stock_link(p_actor, v_doc, 'com_claim', k.id);
    update public.com_claims set state = 'closed', outcome = btrim(p ->> 'note'), assessed = coalesce(app.j_num(p, 'assessed'), assessed) where id = k.id;
  else perform app.com_lead(p_actor, c.project_id); update public.com_claims set assessed = coalesce(app.j_num(p, 'assessed'), assessed), assessment = btrim(p ->> 'note') where id = k.id; end if;
  perform app.log_event(p_actor, 'CM12.ANSWER', 'com_claim', k.id, k.ref, c.project_id, 'open', case when v_close then 'closed' else 'open' end, null, p ->> 'note'); return jsonb_build_object('claim_id', k.id);
end $$;

-- ---------------------------------------------------------------------------------------------
-- CM08 Submission (E07, E08), then the separate signature (A09)
-- ---------------------------------------------------------------------------------------------
create or replace function app.op_submission_save(p_actor uuid, p jsonb)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare
  z record; v public.com_variations; k public.com_claims; c public.com_contracts; w public.com_values; g public.com_concessions; a public.com_assessments; f public.com_offers; v_doc uuid := app.j_uuid(p, 'document_id'); v_rev uuid; v_sub uuid; v_event uuid; v_req uuid; v_title text; r record;
  v_done numeric; v_full numeric; v_cut numeric; n int := 0; v_gates jsonb;
begin
  perform app.require_fields(p, 'respond_by', 'owner_id', 'contents');
  if app.j_uuid(p, 'variation_id') is not null then
    select * into z from app.variation_get(app.j_uuid(p, 'variation_id')); v := z.v; c := z.c; v_sub := v.id; v_event := v.event_id; v_title := v.title;
    select * into w from public.com_values where variation_id = v.id and state not in ('replaced') order by revision desc limit 1;
    if w.id is null or w.state <> 'approved' then perform app.fail('policy_hold', case when w.open_lines > 0 then 'A rate is still not known. Unknown is not zero.' else 'The value is not approved yet.' end); end if;
    if app.measure_stale(w.measure_id) or exists (select 1 from public.com_measures where variation_id = v.id and state in ('review', 'checked') and revision > (select revision from public.com_measures where id = w.measure_id)) then perform app.fail('stale_version', 'The quantities changed after this valuation. Value the change again.'); end if;
    if app.j_uuid(p, 'concession_id') is not null then
      select * into g from public.com_concessions where id = app.j_uuid(p, 'concession_id') and value_id = w.id; if g.id is null or g.state <> 'approved' then perform app.fail('policy_hold', 'This concession is not approved for the current value.'); end if;
      if g.expires_on < app.business_date() then perform app.fail('policy_hold', 'The approved concession ended on ' || app.com_day(g.expires_on) || '.'); end if;
    end if;
  else
    select * into z from app.claim_get(app.j_uuid(p, 'claim_id')); k := z.k; c := z.c; v_sub := k.id; v_event := k.event_id; v_title := k.title; if k.kind = 'against' then perform app.fail('invalid_input', 'This is a demand of the other party.'); end if;
    if k.kind = 'time' then select * into a from public.com_assessments where claim_id = k.id order by no desc limit 1; if a.id is null then perform app.fail('policy_hold', 'Assess the time first.'); end if; end if;
  end if;
  if not (app.person_manages_project(p_actor, c.project_id) or app.stock_role(p_actor, 'DOC', c.project_id) or app.person_has_role(p_actor, 'MGT') or (k.kind = 'cost' and app.stock_role(p_actor, 'ACC', c.project_id))) then perform app.fail('forbidden', 'The project owner or the document controller puts the submission together.'); end if;
  if exists (select 1 from public.com_offers where coalesce(variation_id, claim_id) = v_sub and state in ('review', 'signing', 'signed')) then perform app.fail('duplicate', 'A revision is already on its way. Withdraw it first.'); end if;
  if exists (select 1 from public.com_replies y join public.com_offers q on q.id = y.offer_id where coalesce(q.variation_id, q.claim_id) = v_sub and y.state = 'review') then perform app.fail('policy_hold', 'An answer of the client is being checked. Finish it first.'); end if;
  if app.j_date(p, 'respond_by') < app.business_date() or app.j_date(p, 'valid_until') < app.business_date() then perform app.fail('invalid_input', 'The dates are in the past.'); end if;
  v_rev := app.com_doc(p_actor, v_doc, c.project_id, 'Attach the exact package that will be sent.');
  insert into public.com_offers (ref, contract_id, event_id, variation_id, claim_id, revision, unit, value_id, concession_id, assessment_id, currency, offered, tax_percent, valid_until, respond_by, owner_id, document_id, revision_id, contents, created_by)
  values (app.next_ref('com_offer', 'LC-SUB', 5), c.id, v_event, v.id, k.id, (select coalesce(max(revision), 0) + 1 from public.com_offers where coalesce(variation_id, claim_id) = v_sub), case when k.kind = 'time' then 'days' else 'money' end, w.id, g.id, a.id, case when k.kind is distinct from 'time' then c.currency end, 0, app.j_num(p, 'tax_percent'), app.j_date(p, 'valid_until'), app.j_date(p, 'respond_by'), app.com_person(app.j_uuid(p, 'owner_id'), 'the owner of the answer'), v_doc, v_rev, btrim(p ->> 'contents'), p_actor) returning * into f;
  if v.id is not null then
    -- only what is not accepted yet is offered again
    for r in select m.key, m.id, m.code || ' ' || m.description label, m.difference, l.amount, coalesce(x.amount, 0) cut from public.com_value_lines l join public.com_measure_lines m on m.id = l.measure_line_id left join public.com_concession_lines x on x.value_line_id = l.id and x.concession_id = g.id where l.value_id = w.id and m.difference <> 0 order by m.code loop
      select coalesce(sum(q.accepted_quantity), 0), coalesce(sum(round(q.full_amount * q.accepted / nullif(q.offered, 0), 2)), 0), coalesce(sum(round(q.concession * q.accepted / nullif(q.offered, 0), 2)), 0) into v_done, v_full, v_cut from public.com_offer_lines q join public.com_offers o on o.id = q.offer_id where o.variation_id = v.id and q.key = r.key and q.accepted <> 0;
      if r.amount - v_full = 0 and r.difference - v_done = 0 and v_full <> 0 then continue; end if; n := n + 1;
      insert into public.com_offer_lines (offer_id, no, key, label, measure_line_id, quantity, full_amount, concession, offered) values (f.id, n, r.key, r.label, r.id, r.difference - v_done, r.amount - v_full, greatest(r.cut - v_cut, 0), r.amount - v_full - greatest(r.cut - v_cut, 0));
    end loop;
  elsif k.kind = 'time' then
    v_done := a.requested_days - (select coalesce(sum(accepted), 0) from app.com_offer_sums where subject_id = k.id); if v_done > 0 then n := 1; insert into public.com_offer_lines (offer_id, no, key, label, full_amount, offered) values (f.id, 1, 'days', a.milestone, v_done, v_done); end if;
  else
    for r in select l.source_id, s.what label, l.amount, coalesce((select sum(amount) from public.com_allocations where source_id = s.id and claim_id = k.id and released_at is null), 0) ok, s.amount - s.reduced ceiling, s.id from public.com_cost_lines l join public.com_sources s on s.id = l.source_id where l.claim_id = k.id order by s.ref loop
      if app.com_supported(r.id, k.id) < r.ok then perform app.fail('policy_hold', r.label || ' was lowered by a supplier credit or used elsewhere. Correct the claim first.'); end if;
      select coalesce(sum(accepted), 0) into v_done from app.com_offer_sums where subject_id = k.id and key = r.source_id::text; if r.ok - v_done <= 0 then continue; end if; n := n + 1;
      insert into public.com_offer_lines (offer_id, no, key, label, source_id, full_amount, offered) values (f.id, n, r.source_id::text, r.label, r.source_id, r.amount - v_done, r.ok - v_done);
    end loop;
  end if;
  if n = 0 then perform app.fail('policy_hold', 'Nothing is left to ask for.'); end if;
  update public.com_offers set (full_amount, concession, offered) = (select sum(full_amount), sum(concession), sum(offered) from public.com_offer_lines where offer_id = f.id) where id = f.id returning * into f;
  update public.com_offers set state = 'cancelled' where coalesce(variation_id, claim_id) = v_sub and state = 'returned';
  perform app.recipients_write(null, f.id, p, null); perform app.stock_link(p_actor, v_doc, 'com_offer', f.id);
  v_gates := case when v.id is not null then '[{"requirement":"TEC","label":"Scope, quantities and time"},{"requirement":"FIN","label":"Price and terms"}]' when k.kind = 'time' then '[{"requirement":"TEC","label":"Schedule and days"}]' else '[{"requirement":"FIN","label":"Cost and duplicates"}]' end::jsonb;
  v_req := app.open_approval(p_actor, case when v.id is null then 'E08' else 'E07' end, 'com_offer', f.id, f.ref, f.revision, c.project_id, 'Approve what goes to the client: ' || v_title, app.offer_facts(f.id), v_gates, v_event);
  perform app.log_event(p_actor, 'CM08', case when v.id is null then 'com_claim' else 'com_variation' end, v_sub, f.ref, c.project_id, null, 'review', f.revision); return jsonb_build_object('offer_id', f.id, 'ref', f.ref, 'request_id', v_req, 'offered', f.offered);
end $$;

create or replace function app.offer_facts(p_offer uuid)
returns jsonb language sql stable security definer set search_path = '' as $$
  select jsonb_build_object('Contract', c.title || ', ' || c.number, 'Lines', (select string_agg(l.label || ': ' || case f.unit when 'days' then app.num_text(l.offered) || ' days' else app.com_amount(l.offered, f.currency) end, E'\n' order by l.no) from public.com_offer_lines l where l.offer_id = f.id), 'Before concession or duplicates', case when f.unit = 'money' and f.full_amount <> f.offered then app.com_amount(f.full_amount, f.currency) end, 'Concession', case when f.concession <> 0 then app.com_amount(f.concession, f.currency) end,
      'Asked for', case f.unit when 'days' then app.num_text(f.offered) || ' days' else app.com_amount(f.offered, f.currency) end, 'Tax', case when f.unit = 'money' then c.tax_basis || coalesce(', ' || app.num_text(f.tax_percent) || '% = ' || app.com_amount(round(f.offered * f.tax_percent / 100, 2), f.currency), '') end, 'Valid until', app.com_day(f.valid_until), 'Answer expected by', app.com_day(f.respond_by), 'To', (select string_agg(name || ' by ' || channel, '; ' order by name) from public.com_recipients where offer_id = f.id), 'Package', f.contents)
    from public.com_offers f join public.com_contracts c on c.id = f.contract_id where f.id = p_offer
$$;

create or replace function app.op_submission_cancel(p_actor uuid, p jsonb)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare f public.com_offers; v_pr uuid;
begin
  perform app.require_fields(p, 'offer_id', 'note'); select * into f from public.com_offers where id = app.j_uuid(p, 'offer_id') for update; if not found then perform app.fail('not_found', 'This item is unavailable.'); end if; select project_id into v_pr from public.com_contracts where id = f.contract_id; if f.created_by <> p_actor then perform app.com_lead(p_actor, v_pr); end if;
  if f.state not in ('review', 'returned', 'signing', 'signed') then perform app.fail('invalid_transition', 'It was already sent. Record a withdrawal instead.'); end if;
  update public.com_offers set state = 'cancelled', decision_note = btrim(p ->> 'note') where id = f.id; perform app.close_approvals('com_offer', f.id, null, 'cancelled', p ->> 'note'); perform app.log_event(p_actor, 'CM08.CANCEL', 'com_offer', f.id, f.ref, v_pr, f.state, 'cancelled', f.revision, p ->> 'note'); return jsonb_build_object('offer_id', f.id);
end $$;

create or replace function app.offer_sent(p_offer uuid, p_actor uuid, p_at timestamptz)
returns void language plpgsql security definer set search_path = '' as $$
declare f public.com_offers;
begin
  update public.com_offers set state = 'sent', sent_at = p_at where id = p_offer returning * into f;
  update public.com_offers set state = 'superseded' where coalesce(variation_id, claim_id) = coalesce(f.variation_id, f.claim_id) and id <> f.id and state in ('sent', 'answered');
  perform app.cancel_timers('com_offer', o.id) from public.com_offers o where coalesce(o.variation_id, o.claim_id) = coalesce(f.variation_id, f.claim_id) and o.state = 'superseded';
  perform app.set_timer('com_offer', f.id, 'answer', 'remind', greatest(((f.respond_by - 1)::timestamp + interval '8 hours') at time zone 'Africa/Addis_Ababa', now())); perform app.set_timer('com_offer', f.id, 'answer', 'overdue', app.buy_evening(f.respond_by));
end $$;

-- ---------------------------------------------------------------------------------------------
-- CM09 The answer of the client. A count, an email or a counteroffer is not a price approval.
-- ---------------------------------------------------------------------------------------------
create or replace function app.op_reply_save(p_actor uuid, p jsonb)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare f public.com_offers; c public.com_contracts; r public.com_replies; l public.com_offer_lines; g public.com_concessions; x jsonb; v_doc uuid := app.j_uuid(p, 'document_id'); v_why text; v_yes numeric := 0; v_req uuid; v_kind text := p ->> 'kind'; v_gates jsonb; v_left numeric; v_q numeric;
begin
  perform app.require_fields(p, 'offer_id', 'kind', 'reference', 'received_at', 'summary'); select * into f from public.com_offers where id = app.j_uuid(p, 'offer_id') for update; if not found then perform app.fail('not_found', 'This item is unavailable.'); end if; c := app.com_get(f.contract_id); perform app.com_lead(p_actor, c.project_id);
  if v_kind in ('decision', 'withdrawal') and not app.com_live_offer(f.state) then perform app.fail('stale_version', case when f.state = 'superseded' then 'A newer revision replaced this one. The answer must name the current revision.' else 'This submission was not sent.' end); end if; if f.sent_at is null then perform app.fail('invalid_transition', 'This submission was not sent.'); end if;
  if exists (select 1 from public.com_replies where offer_id = f.id and state <> 'returned' and lower(btrim(reference)) = lower(btrim(p ->> 'reference'))) then perform app.fail('duplicate', 'This answer is already recorded. It is not counted twice.'); end if;
  if app.j_ts(p, 'received_at') > now() + interval '5 minutes' or app.j_ts(p, 'received_at') < f.sent_at - interval '1 minute' then perform app.fail('invalid_input', 'The answer is dated before sending or in the future.'); end if;
  perform app.com_doc(p_actor, v_doc, c.project_id, 'Attach the answer.');
  if v_kind in ('decision', 'withdrawal') and exists (select 1 from public.com_replies where offer_id = f.id and state = 'review') then perform app.fail('policy_hold', 'Another answer is being checked.'); end if;
  insert into public.com_replies (ref, offer_id, kind, reference, received_at, mandate_id, summary, conditions, document_id, state, created_by) values (app.next_ref('com_reply', 'LC-ANS', 5), f.id, v_kind, btrim(p ->> 'reference'), app.j_ts(p, 'received_at'), app.j_uuid(p, 'mandate_id'), btrim(p ->> 'summary'), app.j_text(p, 'conditions'), v_doc, case when v_kind in ('decision', 'withdrawal') then 'review' else 'recorded' end, p_actor) returning * into r;
  perform app.stock_link(p_actor, v_doc, 'com_reply', r.id);
  if v_kind in ('decision', 'withdrawal') then
    if v_kind = 'decision' and r.conditions is not null and not app.j_bool(p, 'conditions_met') then perform app.fail('policy_hold', 'An acceptance with open conditions is a counteroffer. Record it as one, or confirm that the conditions are met.'); end if;
    for x in select app.rows_of(p, 'lines') loop
      select * into l from public.com_offer_lines where id = app.j_uuid(x, 'offer_line_id') and offer_id = f.id; if not found then perform app.fail('invalid_input', 'Use the lines of this submission.'); end if;
      if coalesce(app.j_num(x, 'accepted'), 0) = 0 and coalesce(app.j_num(x, 'rejected'), 0) = 0 and coalesce(app.j_num(x, 'withdrawn'), 0) = 0 then continue; end if;
      if v_kind = 'withdrawal' and coalesce(app.j_num(x, 'accepted'), 0) <> 0 then perform app.fail('invalid_input', 'A withdrawal accepts nothing.'); end if;
      v_left := l.offered - l.accepted - l.rejected - l.withdrawn;
      -- a refusal that was disputed can still be accepted or withdrawn later
      if l.contested then v_left := l.offered - l.accepted - l.withdrawn; end if;
      if exists (select 1 from unnest(array[app.j_num(x, 'accepted'), app.j_num(x, 'rejected'), app.j_num(x, 'withdrawn')]) q where q * sign(l.offered) < 0) or abs(coalesce(app.j_num(x, 'accepted'), 0) + coalesce(app.j_num(x, 'rejected'), 0) + coalesce(app.j_num(x, 'withdrawn'), 0)) > abs(v_left) then perform app.fail('invalid_input', l.label || ': only ' || app.num_text(v_left) || ' is still open.'); end if;
      v_q := app.j_num(x, 'quantity');
      if f.variation_id is not null and coalesce(app.j_num(x, 'accepted'), 0) <> 0 then
        if app.j_num(x, 'accepted') = l.offered then v_q := l.quantity; elsif v_q is null then perform app.fail('missing_fields', l.label || ': enter the accepted quantity too.'); end if;
        if v_q * sign(l.quantity) < 0 or abs(v_q + l.accepted_quantity) > abs(l.quantity) then perform app.fail('invalid_input', l.label || ': the accepted quantity is above the offer.'); end if;
      end if;
      insert into public.com_reply_lines values (r.id, l.id, coalesce(app.j_num(x, 'accepted'), 0), coalesce(app.j_num(x, 'rejected'), 0), coalesce(app.j_num(x, 'withdrawn'), 0), v_q, app.j_bool(x, 'contested')); v_yes := v_yes + coalesce(app.j_num(x, 'accepted'), 0);
    end loop;
    if not exists (select 1 from public.com_reply_lines where reply_id = r.id) then perform app.fail('missing_fields', 'Enter the result for at least one line.'); end if;
    if exists (select 1 from public.com_reply_lines where reply_id = r.id and accepted <> 0) then
      v_why := app.com_may(r.mandate_id, c.id, case f.unit when 'days' then 'time' else 'price' end, (r.received_at at time zone 'Africa/Addis_Ababa')::date, case when f.unit = 'money' then v_yes end); if v_why is not null then perform app.fail('policy_hold', v_why); end if;
      select * into g from public.com_concessions where id = f.concession_id;
      if g.id is not null and not g.partial_ok and exists (select 1 from public.com_offer_lines q left join public.com_reply_lines y on y.offer_line_id = q.id and y.reply_id = r.id where q.offer_id = f.id and q.accepted + coalesce(y.accepted, 0) <> q.offered) then perform app.fail('policy_hold', 'The concession holds only if the whole offer is accepted. Finance must decide again before a part is accepted.'); end if;
      if f.valid_until < (r.received_at at time zone 'Africa/Addis_Ababa')::date and not app.j_bool(p, 'late_ok') then perform app.fail('policy_hold', 'The offer ended on ' || app.com_day(f.valid_until) || '. Send a new revision.'); end if;
    end if;
    v_gates := case when f.unit = 'days' then '[{"requirement":"TEC","label":"Accepted time"}]' when f.claim_id is not null or v_kind = 'withdrawal' then '[{"requirement":"FIN","label":"Accepted amounts"}]' else '[{"requirement":"TEC","label":"Accepted scope"},{"requirement":"FIN","label":"Accepted amounts"}]' end::jsonb;
    v_req := app.open_approval(p_actor, 'CM09', 'com_reply', r.id, r.ref, 1, c.project_id, 'Check an answer of the client on ' || f.ref, jsonb_build_object('Their reference', r.reference, 'Decided by', (select name || ', ' || organization from public.com_mandates where id = r.mandate_id), 'What it says', r.summary, 'Conditions', r.conditions, 'Accepted', (select string_agg(q.label || ': ' || app.num_text(y.accepted), E'\n' order by q.no) from public.com_reply_lines y join public.com_offer_lines q on q.id = y.offer_line_id where y.reply_id = r.id and y.accepted <> 0), 'Rejected', (select string_agg(q.label || ': ' || app.num_text(y.rejected) || case when y.contested then ', we dispute this' else '' end, E'\n' order by q.no) from public.com_reply_lines y join public.com_offer_lines q on q.id = y.offer_line_id where y.reply_id = r.id and y.rejected <> 0),
      'Withdrawn', (select string_agg(q.label || ': ' || app.num_text(y.withdrawn), E'\n' order by q.no) from public.com_reply_lines y join public.com_offer_lines q on q.id = y.offer_line_id where y.reply_id = r.id and y.withdrawn <> 0)), v_gates, f.event_id);
  end if;
  if f.state = 'sent' then update public.com_offers set state = 'answered' where id = f.id; end if;
  perform app.log_event(p_actor, 'CM09', 'com_offer', f.id, f.ref, c.project_id, f.state, 'answered', f.revision, null, jsonb_build_object('kind', v_kind, 'reference', r.reference)); return jsonb_build_object('reply_id', r.id, 'request_id', v_req);
end $$;

-- The accepted part reaches the contract once. Everything else keeps its own balance.
create or replace function app.accept_line(p_line uuid, p_actor uuid, p_accepted numeric, p_rejected numeric, p_withdrawn numeric, p_quantity numeric, p_contested boolean, p_source text, p_id uuid, p_reason text)
returns int language plpgsql security definer set search_path = '' as $$
declare l public.com_offer_lines; f public.com_offers; m public.com_measure_lines; v_line uuid; v_rate numeric;
begin
  select * into l from public.com_offer_lines where id = p_line for update; select * into f from public.com_offers where id = l.offer_id;
  if abs(l.accepted + p_accepted + l.withdrawn + p_withdrawn + case when l.contested then 0 else l.rejected end + p_rejected) > abs(l.offered) then perform app.fail('stale_version', 'Another decision changed ' || l.label || '. Check the answer again.'); end if;
  update public.com_offer_lines set accepted = accepted + p_accepted, withdrawn = withdrawn + p_withdrawn, accepted_quantity = accepted_quantity + coalesce(p_quantity, 0),
    rejected = case when contested then greatest(abs(rejected) - abs(p_accepted) - abs(p_withdrawn) - abs(p_rejected), 0) * sign(offered) else rejected end + p_rejected, contested = p_contested or (contested and abs(rejected) > abs(p_accepted) + abs(p_withdrawn) + abs(p_rejected)) where id = l.id;
  if p_accepted = 0 then return 0; end if;
  if f.variation_id is not null then
    select * into m from public.com_measure_lines where id = l.measure_line_id; v_line := m.line_id;
    if v_line is null then
      select rate into v_rate from public.com_value_lines where value_id = f.value_id and measure_line_id = m.id; select id into v_line from public.com_lines where contract_id = f.contract_id and lower(btrim(code)) = m.key;
      if v_line is null then insert into public.com_lines (contract_id, code, description, location, unit, quantity, rate, amount, replaces_id, added_by) values (f.contract_id, m.code, m.description, m.location, m.unit, 0, v_rate, 0, m.replaces_id, f.variation_id) returning id into v_line; end if;
    end if;
  end if;
  insert into public.com_postings (contract_id, line_id, quantity, amount, days, event_id, origin_id, source_type, source_id, part, reason, actor_id)
  values (f.contract_id, v_line, coalesce(p_quantity, 0), case when f.unit = 'money' then p_accepted else 0 end, case when f.unit = 'days' then p_accepted::int else 0 end, f.event_id, coalesce(f.variation_id, f.claim_id), p_source, p_id, l.id::text, p_reason, p_actor);
  return case when f.unit = 'days' then p_accepted::int else 0 end;
end $$;

create or replace function app.reply_apply(p_reply uuid, p_actor uuid)
returns void language plpgsql security definer set search_path = '' as $$
declare r public.com_replies; f public.com_offers; x record; v_days int := 0; v_why text;
begin
  select * into r from public.com_replies where id = p_reply for update; select * into f from public.com_offers where id = r.offer_id for update; perform 1 from public.com_contracts where id = f.contract_id for update;
  if not app.com_live_offer(f.state) then perform app.fail('stale_version', 'A newer revision replaced this submission.'); end if;
  if r.kind = 'decision' and exists (select 1 from public.com_reply_lines where reply_id = r.id and accepted <> 0) then v_why := app.com_may(r.mandate_id, f.contract_id, case f.unit when 'days' then 'time' else 'price' end, (r.received_at at time zone 'Africa/Addis_Ababa')::date); if v_why is not null then perform app.fail('policy_hold', v_why); end if; end if;
  if f.variation_id is not null and app.measure_stale((select measure_id from public.com_values where id = f.value_id)) then perform app.fail('stale_version', 'Another change moved the approved quantities. Measure and value this change again.'); end if;
  for x in select y.*, q.label from public.com_reply_lines y join public.com_offer_lines q on q.id = y.offer_line_id where y.reply_id = r.id order by q.no loop v_days := v_days + app.accept_line(x.offer_line_id, p_actor, x.accepted, x.rejected, x.withdrawn, x.quantity, x.contested, 'com_reply', r.id, 'Accepted by ' || r.reference); end loop;
  update public.com_replies set state = 'applied' where id = r.id;
  if not exists (select 1 from public.com_offer_lines where offer_id = f.id and accepted + rejected + withdrawn <> offered) then perform app.cancel_timers('com_offer', f.id); end if;
  if v_days <> 0 then perform app.com_dates_moved(f.contract_id, p_actor, v_days || ' days were approved, ' || r.reference); end if;
  perform app.log_event(p_actor, 'CM09.POST', 'com_offer', f.id, f.ref, (select project_id from public.com_contracts where id = f.contract_id), null, 'answered', f.revision, null, jsonb_build_object('answer', r.ref, 'lines', (select count(*) from public.com_reply_lines where reply_id = r.id), 'days', v_days));
end $$;

-- ---------------------------------------------------------------------------------------------
-- CM10 Permission to do the changed work, for named lines and places only
-- ---------------------------------------------------------------------------------------------
create or replace function app.op_work_permit(p_actor uuid, p jsonb)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare z record; v public.com_variations; c public.com_contracts; e public.com_events; b public.buy_budgets; w public.work_packages; t public.com_permits; m public.com_measures; v_doc uuid := app.j_uuid(p, 'document_id'); v_keys text[]; x text; v_req uuid; v_route text := p ->> 'route';
begin
  perform app.require_fields(p, 'variation_id', 'route', 'package_id', 'location', 'scope', 'budget_id', 'ceiling', 'expires_on', 'owner_id', 'keys'); select * into z from app.variation_get(app.j_uuid(p, 'variation_id')); v := z.v; c := z.c; perform app.com_lead(p_actor, c.project_id); select * into e from public.com_events where id = v.event_id;
  if not exists (select 1 from public.projects where id = c.project_id and stage in ('executing', 'testing', 'aftercare') and not is_paused) then perform app.fail('policy_hold', 'The project is not running. No work can be released.'); end if;
  select * into w from public.work_packages where id = app.j_uuid(p, 'package_id') and project_id = c.project_id; if w.id is null then perform app.fail('invalid_input', 'Choose a work package of this project.'); end if; if w.state <> 'released' then perform app.fail('policy_hold', w.code || ' is not released for work. A change does not replace that release.'); end if;
  select * into b from public.buy_budgets where id = app.j_uuid(p, 'budget_id') and project_id = c.project_id and state = 'active'; if b.id is null then perform app.fail('policy_hold', 'Set the cost budget for this work first.'); end if;
  if app.j_num(p, 'ceiling') <= 0 or app.j_num(p, 'ceiling') > (app.budget_figures(b.id) ->> 'available')::numeric then perform app.fail('policy_hold', 'The budget has not that much left.'); end if; if app.j_date(p, 'expires_on') < app.business_date() then perform app.fail('invalid_input', 'The last day is in the past.'); end if;
  select array_agg(distinct lower(btrim(q))) into v_keys from jsonb_array_elements_text(p -> 'keys') q; select * into m from public.com_measures where variation_id = v.id and state = 'checked' order by revision desc limit 1;
  foreach x in array v_keys loop
    if not exists (select 1 from public.com_measure_lines where measure_id = m.id and key = x) then perform app.fail('invalid_input', 'Choose measured lines of this change.'); end if;
    if v_route = 'agreed' and not exists (select 1 from public.com_offer_lines q join public.com_offers f on f.id = q.offer_id where f.variation_id = v.id and q.key = x and q.accepted <> 0) then perform app.fail('policy_hold', upper(x) || ' is not accepted by the client. Agreed quantities alone do not permit work.'); end if;
  end loop;
  perform app.com_doc(p_actor, v_doc, c.project_id, null);
  if v_route = 'price_open' then
    if not app.policy_bool('commercial.work_before_price', false) then perform app.fail('policy_hold', 'Work without an agreed price is not allowed. Management has not approved this route.'); end if;
    if e.instruction <> 'verified' then perform app.fail('policy_hold', 'The instruction is not verified.'); end if; perform app.require_fields(p, 'risk');
  elsif v_route <> 'agreed' then perform app.fail('invalid_input', 'Choose the basis for the work.'); end if;
  insert into public.com_permits (ref, variation_id, route, package_id, location, scope, budget_id, ceiling, currency, expires_on, owner_id, risk, document_id, state, created_by) values (app.next_ref('com_permit', 'LC-WRK', 5), v.id, v_route, w.id, btrim(p ->> 'location'), btrim(p ->> 'scope'), b.id, app.j_num(p, 'ceiling'), b.currency, app.j_date(p, 'expires_on'), app.com_person(app.j_uuid(p, 'owner_id'), 'the owner'), app.j_text(p, 'risk'), v_doc, case when v_route = 'agreed' then 'active' else 'review' end, p_actor) returning * into t;
  insert into public.com_permit_lines select t.id, q from unnest(v_keys) q; perform app.stock_link(p_actor, v_doc, 'com_permit', t.id);
  if v_route = 'agreed' then perform app.permit_live(t.id); else
    v_req := app.open_approval(p_actor, 'CM10', 'com_permit', t.id, t.ref, 1, c.project_id, 'Allow work before the price is agreed: ' || v.title, jsonb_build_object('Work', t.scope, 'Only in', t.location, 'Lines', array_to_string(v_keys, ', '), 'Cost limit', app.com_amount(t.ceiling, t.currency), 'Last day', app.com_day(t.expires_on), 'Owner', app.person_name(t.owner_id), 'Risk', t.risk), '[{"requirement":"FIN","label":"Cost limit"},{"requirement":"MGT","label":"Management"}]'::jsonb, v.event_id); end if;
  perform app.log_event(p_actor, 'CM10', 'com_permit', t.id, t.ref, c.project_id, null, t.state, null, null, jsonb_build_object('location', t.location, 'lines', v_keys)); return jsonb_build_object('permit_id', t.id, 'request_id', v_req);
end $$;
create or replace function app.permit_live(p_permit uuid)
returns void language plpgsql security definer set search_path = '' as $$
declare t public.com_permits;
begin
  update public.com_permits set state = 'active' where id = p_permit returning * into t; perform app.set_timer('com_permit', t.id, 'expiry', 'remind', greatest(((t.expires_on - 2)::timestamp + interval '8 hours') at time zone 'Africa/Addis_Ababa', now())); perform app.set_timer('com_permit', t.id, 'expiry', 'overdue', app.buy_evening(t.expires_on));
  perform app.notify(t.owner_id, 'action', 'Changed work may start', t.scope || '. Only in ' || t.location || ', until ' || app.com_day(t.expires_on), 'com_permit', t.id, t.ref, 'start', 'com-permit:' || t.id::text);
end $$;
create or replace function app.op_work_end(p_actor uuid, p jsonb)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare t public.com_permits; v_pr uuid;
begin
  perform app.require_fields(p, 'permit_id', 'note'); select * into t from public.com_permits where id = app.j_uuid(p, 'permit_id') for update; if not found then perform app.fail('not_found', 'This item is unavailable.'); end if; select c.project_id into v_pr from public.com_variations v join public.com_contracts c on c.id = v.contract_id where v.id = t.variation_id; perform app.com_lead(p_actor, v_pr); if t.state not in ('review', 'active') then perform app.fail('invalid_transition', 'This permission already ended.'); end if;
  update public.com_permits set state = 'ended', end_note = btrim(p ->> 'note') where id = t.id; perform app.close_approvals('com_permit', t.id, null, 'cancelled', p ->> 'note'); perform app.cancel_timers('com_permit', t.id); perform app.close_inbox('com_permit', t.id);
  if t.owner_id <> p_actor then perform app.notify(t.owner_id, 'alert', 'Stop: the permission for changed work ended', t.scope || ', ' || t.location, 'com_permit', t.id, t.ref, 'stop', 'com-stop:' || t.id::text); end if; perform app.log_event(p_actor, 'CM10.END', 'com_permit', t.id, t.ref, v_pr, t.state, 'ended', null, p ->> 'note'); return jsonb_build_object('permit_id', t.id);
end $$;

-- ---------------------------------------------------------------------------------------------
-- CM13 Application, certificate, invoice, receipt
-- ---------------------------------------------------------------------------------------------
create or replace function app.cert_get(p_actor uuid, p_id uuid, out t public.com_certs, out c public.com_contracts)
language plpgsql security definer set search_path = '' as $$
begin
  select * into t from public.com_certs where id = p_id for update; if t.id is null then perform app.fail('not_found', 'This certificate is unavailable.'); end if; c := app.com_get(t.contract_id); if not app.stock_role(p_actor, 'ACC', c.project_id) then perform app.fail('forbidden', 'The accountant of this project does this.'); end if;
end $$;

create or replace function app.op_certificate_prepare(p_actor uuid, p jsonb)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare c public.com_contracts; t public.com_certs; k jsonb; x jsonb; l public.com_lines; v_doc uuid := app.j_uuid(p, 'document_id'); v_kind text := p ->> 'kind'; v_total numeric := app.j_num(p, 'applied_total'); v_prior numeric := 0; v_req uuid; v_last uuid;
begin
  perform app.require_fields(p, 'contract_id', 'kind', 'period', 'basis', 'applied_total'); c := app.com_get(app.j_uuid(p, 'contract_id'), array['verified'], 'client'); if not app.stock_role(p_actor, 'ACC', c.project_id) then perform app.fail('forbidden', 'The accountant of this project prepares an application.'); end if; k := app.com_position(c.id);
  if v_total <= 0 then perform app.fail('invalid_input', 'Enter the amount.'); end if; update public.com_certs set state = 'cancelled' where contract_id = c.id and state = 'returned' and kind = v_kind;
  if exists (select 1 from public.com_certs where contract_id = c.id and state in ('review', 'ready', 'applied', 'checking') and kind = v_kind) then perform app.fail('duplicate', 'An application of this kind is still open.'); end if;
  if v_kind in ('interim', 'final') then
    select applied_total, id into v_prior, v_last from public.com_certs where contract_id = c.id and kind in ('interim', 'final') and state <> 'cancelled' order by no desc limit 1; v_prior := coalesce(v_prior, 0);
    if v_total > (k ->> 'current')::numeric then perform app.fail('policy_hold', 'This is above the current contract amount. Changes that are not accepted are listed apart, not added.'); end if;
  elsif v_kind = 'retention' and v_total > (k ->> 'retention_open')::numeric - (select coalesce(sum(applied_total), 0) from public.com_certs where contract_id = c.id and kind = 'retention' and state in ('ready', 'applied', 'checking')) then perform app.fail('policy_hold', 'Only ' || app.com_amount((k ->> 'retention_open')::numeric, c.currency) || ' is withheld.'); end if;
  perform app.com_doc(p_actor, v_doc, c.project_id, 'Attach the application with its measurement.');
  insert into public.com_certs (ref, contract_id, no, kind, period, basis, not_included, applied_total, prior_applied, document_id, created_by) values (app.next_ref('com_cert', 'LC-PAY-APP', 4), c.id, (select coalesce(max(no), 0) + 1 from public.com_certs where contract_id = c.id), v_kind, btrim(p ->> 'period'), btrim(p ->> 'basis'), app.j_text(p, 'not_included'), v_total, v_prior, v_doc, p_actor) returning * into t;
  for x in select app.rows_of(p, 'lines') loop
    perform app.require_fields(x, 'line_id', 'quantity'); select * into l from public.com_lines where id = app.j_uuid(x, 'line_id') and contract_id = c.id; if not found then perform app.fail('invalid_input', 'Choose lines of this contract.'); end if;
    if app.j_num(x, 'quantity') > app.com_quantity(l.id) then perform app.fail('policy_hold', l.code || ': more than the approved quantity of ' || app.num_text(app.com_quantity(l.id)) || ' ' || l.unit || '.'); end if;
    insert into public.com_cert_lines values (t.id, l.id, app.j_num(x, 'quantity'), coalesce(app.j_num(x, 'amount'), round(app.j_num(x, 'quantity') * l.rate, 2), 0), coalesce((select amount from public.com_cert_lines where cert_id = v_last and line_id = l.id), 0));
  end loop;
  if exists (select 1 from public.com_cert_lines where cert_id = t.id) and (select sum(amount) from public.com_cert_lines where cert_id = t.id) <> v_total then perform app.fail('invalid_input', 'The lines add up to ' || app.com_amount((select sum(amount) from public.com_cert_lines where cert_id = t.id), c.currency) || ', not to the amount applied for.'); end if;
  perform app.stock_link(p_actor, v_doc, 'com_cert', t.id);
  v_req := app.open_approval(p_actor, 'CM13', 'com_cert', t.id, t.ref, t.no, c.project_id, 'Check a payment application for ' || c.title, jsonb_build_object('Period', t.period, 'Kind', t.kind, 'Basis', t.basis, 'Work done in all', app.com_amount(t.applied_total, c.currency), 'Applied before', app.com_amount(t.prior_applied, c.currency), 'New', app.com_amount(t.applied_total - t.prior_applied, c.currency), 'Not included', t.not_included), '[{"requirement":"PM","seq":1,"label":"Progress is right"},{"requirement":"FIN","seq":2,"label":"Amounts and terms"}]'::jsonb);
  return jsonb_build_object('cert_id', t.id, 'ref', t.ref, 'request_id', v_req);
end $$;

create or replace function app.op_certificate_sent(p_actor uuid, p jsonb)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare z record; t public.com_certs;
begin
  perform app.require_fields(p, 'cert_id', 'applied_on', 'reference', 'expected_on'); select * into z from app.cert_get(p_actor, app.j_uuid(p, 'cert_id')); t := z.t; if t.state <> 'ready' then perform app.fail('invalid_transition', 'This application is not approved for sending.'); end if; if app.j_date(p, 'applied_on') > app.business_date() then perform app.fail('invalid_input', 'The date is in the future.'); end if;
  update public.com_certs set state = 'applied', applied_on = app.j_date(p, 'applied_on'), applied_ref = btrim(p ->> 'reference') where id = t.id; perform app.set_timer('com_cert', t.id, 'answer', 'overdue', app.buy_evening(app.j_date(p, 'expected_on'))); perform app.log_event(p_actor, 'CM13.SENT', 'com_cert', t.id, t.ref, (z.c).project_id, 'ready', 'applied', null, null, jsonb_build_object('reference', p ->> 'reference')); return jsonb_build_object('cert_id', t.id);
end $$;

create or replace function app.op_certificate_record(p_actor uuid, p jsonb)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare z record; t public.com_certs; c public.com_contracts; k jsonb; v_doc uuid := app.j_uuid(p, 'document_id'); v_total numeric := app.j_num(p, 'certified_total'); v_prior numeric := 0; v_cut numeric; v_net numeric; v_why text; v_req uuid; v_ret numeric := coalesce(app.j_num(p, 'retention'), 0); v_rec numeric := coalesce(app.j_num(p, 'recovery'), 0);
begin
  perform app.require_fields(p, 'cert_id', 'certificate_no', 'certified_on', 'certified_total'); select * into z from app.cert_get(p_actor, app.j_uuid(p, 'cert_id')); t := z.t; c := z.c; k := app.com_position(c.id); if t.state <> 'applied' then perform app.fail('invalid_transition', 'Send the application first.'); end if;
  if app.j_date(p, 'certified_on') > app.business_date() or app.j_date(p, 'certified_on') < t.applied_on then perform app.fail('invalid_input', 'The certificate is dated before the application or in the future.'); end if;
  if exists (select 1 from public.com_certs where contract_id = c.id and lower(btrim(certificate_no)) = lower(btrim(p ->> 'certificate_no'))) then perform app.fail('duplicate', 'This certificate is already recorded.'); end if;
  v_why := app.com_may(app.j_uuid(p, 'mandate_id'), c.id, 'certify', app.j_date(p, 'certified_on')); if v_why is not null then perform app.fail('policy_hold', v_why); end if;
  if t.kind in ('interim', 'final') then v_prior := (k ->> 'certified')::numeric; if v_total > (k ->> 'current')::numeric then perform app.fail('policy_hold', 'The certificate is above the current contract amount.'); end if; elsif v_rec <> 0 or v_ret <> 0 then perform app.fail('invalid_input', 'Recovery and retention belong to a certificate for work.'); end if;
  if v_total < 0 or v_ret < 0 or v_rec < 0 or coalesce(app.j_num(p, 'tax_amount'), 0) < 0 then perform app.fail('invalid_input', 'Amounts are not negative here.'); end if; if v_rec > (k ->> 'advance_open')::numeric then perform app.fail('policy_hold', 'Only ' || app.com_amount((k ->> 'advance_open')::numeric, c.currency) || ' of the advance is still to recover.'); end if;
  if exists (select 1 from app.rows_of(p, 'deductions') x where app.j_num(x, 'amount') is null or app.j_num(x, 'amount') <= 0 or app.j_text(x, 'what') is null) then perform app.fail('missing_fields', 'Each deduction needs its reason and amount.'); end if;
  select coalesce(sum(app.j_num(x, 'amount')), 0) into v_cut from app.rows_of(p, 'deductions') x; v_net := v_total - v_prior - v_rec - v_ret - v_cut;
  perform app.com_doc(p_actor, v_doc, c.project_id, 'Attach the certificate.'); perform app.stock_link(p_actor, v_doc, 'com_cert', t.id);
  update public.com_certs set state = 'checking', certified_total = v_total, prior_certified = v_prior, recovery = v_rec, retention = v_ret, deductions = coalesce(p -> 'deductions', '[]'::jsonb), deducted = v_cut, tax_amount = coalesce(app.j_num(p, 'tax_amount'), 0), net = v_net, certificate_no = btrim(p ->> 'certificate_no'), certified_on = app.j_date(p, 'certified_on'), mandate_id = app.j_uuid(p, 'mandate_id'), certificate_document_id = v_doc where id = t.id returning * into t;
  v_req := app.open_approval(p_actor, 'CM13', 'com_cert', t.id, t.ref, t.no, c.project_id, 'Check certificate ' || t.certificate_no || ' of ' || c.title, jsonb_build_object('Certified in all', app.com_amount(v_total, c.currency), 'Certified before', app.com_amount(v_prior, c.currency), 'This certificate', app.com_amount(v_total - v_prior, c.currency), 'Advance recovered', app.com_amount(v_rec, c.currency), 'Retention', app.com_amount(v_ret, c.currency), 'Other deductions', app.com_amount(v_cut, c.currency), 'Net', app.com_amount(v_net, c.currency), 'Tax', app.com_amount(t.tax_amount, c.currency), 'Applied for', app.com_amount(t.applied_total, c.currency)), '[{"requirement":"FIN","label":"Certified amounts"}]'::jsonb);
  return jsonb_build_object('cert_id', t.id, 'net', v_net, 'request_id', v_req);
end $$;

create or replace function app.op_certificate_invoice(p_actor uuid, p jsonb)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare z record; t public.com_certs; v_doc uuid := app.j_uuid(p, 'document_id');
begin
  perform app.require_fields(p, 'cert_id', 'invoice_no', 'invoiced_on', 'due_on', 'due_basis'); select * into z from app.cert_get(p_actor, app.j_uuid(p, 'cert_id')); t := z.t; if t.state <> 'certified' or t.invoice_no is not null then perform app.fail('invalid_transition', case when t.invoice_no is null then 'The certificate is not checked yet.' else 'The invoice is already recorded.' end); end if; if t.net + t.tax_amount <= 0 then perform app.fail('invalid_input', 'Nothing is payable on this certificate.'); end if;
  if exists (select 1 from public.com_certs where lower(btrim(invoice_no)) = lower(btrim(p ->> 'invoice_no'))) then perform app.fail('duplicate', 'This invoice number is already used.'); end if; perform app.com_doc(p_actor, v_doc, (z.c).project_id, 'Attach the invoice.'); perform app.stock_link(p_actor, v_doc, 'com_cert', t.id);
  update public.com_certs set invoice_no = btrim(p ->> 'invoice_no'), invoiced_on = app.j_date(p, 'invoiced_on'), due_on = app.j_date(p, 'due_on'), due_basis = btrim(p ->> 'due_basis'), invoice_document_id = v_doc where id = t.id; perform app.set_timer('com_cert', t.id, 'payment', 'overdue', app.buy_evening(app.j_date(p, 'due_on'))); perform app.log_event(p_actor, 'CM13.INVOICE', 'com_cert', t.id, t.ref, (z.c).project_id, null, null, null, null, jsonb_build_object('invoice', p ->> 'invoice_no')); return jsonb_build_object('cert_id', t.id);
end $$;
create or replace function app.op_certificate_cancel(p_actor uuid, p jsonb)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare z record; t public.com_certs;
begin
  perform app.require_fields(p, 'cert_id', 'note'); select * into z from app.cert_get(p_actor, app.j_uuid(p, 'cert_id')); t := z.t; if t.state not in ('review', 'returned', 'ready', 'applied') then perform app.fail('invalid_transition', 'A certified amount is corrected by the next certificate.'); end if;
  update public.com_certs set state = 'cancelled', decision_note = btrim(p ->> 'note') where id = t.id; perform app.close_approvals('com_cert', t.id, null, 'cancelled', p ->> 'note'); perform app.cancel_timers('com_cert', t.id); perform app.log_event(p_actor, 'CM13.CANCEL', 'com_cert', t.id, t.ref, (z.c).project_id, t.state, 'cancelled', null, p ->> 'note'); return jsonb_build_object('cert_id', t.id);
end $$;

-- F12 Money that arrived. Only the bank proof makes it cash, and Finance checks it.
create or replace function app.shares_write(p_receipt uuid, p_actor uuid, p jsonb)
returns void language plpgsql security definer set search_path = '' as $$
declare r public.com_receipts; x jsonb; t public.com_certs;
begin
  select * into r from public.com_receipts where id = p_receipt;
  for x in select app.rows_of(p, 'shares') loop
    perform app.require_fields(x, 'cert_id', 'amount'); select * into t from public.com_certs where id = app.j_uuid(x, 'cert_id') and contract_id = r.contract_id for update; if t.id is null or t.state <> 'certified' then perform app.fail('invalid_input', 'Choose a checked certificate of this contract.'); end if;
    if app.j_num(x, 'amount') <= 0 or app.j_num(x, 'amount') > app.com_cert_open(t.id) - (select coalesce(sum(amount), 0) from public.com_shares where cert_id = t.id and state = 'review') then perform app.fail('invalid_input', 'Certificate ' || t.certificate_no || ' has only ' || app.com_amount(app.com_cert_open(t.id), r.currency) || ' open.'); end if;
    insert into public.com_shares (receipt_id, cert_id, amount, created_by) values (r.id, t.id, app.j_num(x, 'amount'), p_actor);
  end loop;
  if (select coalesce(sum(amount), 0) from public.com_shares where receipt_id = r.id and state <> 'refused') > r.amount then perform app.fail('invalid_input', 'More is assigned than was received.'); end if;
end $$;
create or replace function app.receipt_ask(p_receipt uuid, p_actor uuid)
returns uuid language plpgsql security definer set search_path = '' as $$
declare r public.com_receipts; c public.com_contracts;
begin
  select * into r from public.com_receipts where id = p_receipt; select * into c from public.com_contracts where id = r.contract_id;
  return app.open_approval(p_actor, 'F12', 'com_receipt', r.id, r.ref, (select count(*)::int + 1 from public.approval_requests where subject_type = 'com_receipt' and subject_id = r.id), c.project_id, 'Verify money received for ' || c.title, jsonb_build_object('Amount', app.com_amount(r.amount, r.currency), 'From', r.payer, 'Received on', app.com_day(r.received_on), 'Bank reference', r.bank_ref, 'For', (select string_agg(coalesce(t.certificate_no, t.ref) || ': ' || app.com_amount(s.amount, r.currency), E'\n') from public.com_shares s join public.com_certs t on t.id = s.cert_id where s.receipt_id = r.id and s.state <> 'refused'), 'Not assigned', app.com_amount(r.amount - (select coalesce(sum(amount), 0) from public.com_shares where receipt_id = r.id and state <> 'refused'), r.currency)), '[{"requirement":"FIN","label":"Bank proof and certificates"}]'::jsonb);
end $$;
create or replace function app.op_receipt_record(p_actor uuid, p jsonb)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare c public.com_contracts; r public.com_receipts; v_doc uuid := app.j_uuid(p, 'document_id');
begin
  perform app.require_fields(p, 'contract_id', 'amount', 'received_on', 'bank_ref', 'payer'); c := app.com_get(app.j_uuid(p, 'contract_id'), array['verified'], 'client'); if not app.stock_role(p_actor, 'ACC', c.project_id) then perform app.fail('forbidden', 'The accountant records money received.'); end if;
  if exists (select 1 from public.com_receipts where state <> 'refused' and lower(btrim(bank_ref)) = lower(btrim(p ->> 'bank_ref'))) then perform app.fail('duplicate', 'This bank reference is already recorded.'); end if; if app.j_num(p, 'amount') <= 0 or app.j_date(p, 'received_on') > app.business_date() then perform app.fail('invalid_input', 'Check the amount and the date.'); end if;
  perform app.com_doc(p_actor, v_doc, c.project_id, 'Attach the bank proof.');
  insert into public.com_receipts (ref, contract_id, amount, currency, received_on, bank_ref, payer, document_id, created_by) values (app.next_ref('com_receipt', 'LC-RCP', 5), c.id, round(app.j_num(p, 'amount'), 2), c.currency, app.j_date(p, 'received_on'), btrim(p ->> 'bank_ref'), btrim(p ->> 'payer'), v_doc, p_actor) returning * into r;
  perform app.shares_write(r.id, p_actor, p); perform app.stock_link(p_actor, v_doc, 'com_receipt', r.id); return jsonb_build_object('receipt_id', r.id, 'request_id', app.receipt_ask(r.id, p_actor));
end $$;
create or replace function app.op_receipt_assign(p_actor uuid, p jsonb)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare r public.com_receipts; c public.com_contracts;
begin
  perform app.require_fields(p, 'receipt_id', 'shares'); select * into r from public.com_receipts where id = app.j_uuid(p, 'receipt_id') for update; if not found then perform app.fail('not_found', 'This receipt is unavailable.'); end if; c := app.com_get(r.contract_id); if not app.stock_role(p_actor, 'ACC', c.project_id) then perform app.fail('forbidden', 'The accountant assigns money received.'); end if;
  if r.state <> 'verified' or exists (select 1 from public.com_shares where receipt_id = r.id and state = 'review') then perform app.fail('invalid_transition', 'This receipt waits for a check.'); end if; perform app.shares_write(r.id, p_actor, p); return jsonb_build_object('receipt_id', r.id, 'request_id', app.receipt_ask(r.id, p_actor));
end $$;
create or replace function app.op_receipt_return(p_actor uuid, p jsonb)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare r public.com_receipts; c public.com_contracts; v_doc uuid := app.j_uuid(p, 'document_id'); x record;
begin
  perform app.require_fields(p, 'receipt_id', 'note'); select * into r from public.com_receipts where id = app.j_uuid(p, 'receipt_id') for update; if not found then perform app.fail('not_found', 'This receipt is unavailable.'); end if; c := app.com_get(r.contract_id); if not app.is_authority_holder(p_actor, 'FIN', c.project_id) then perform app.fail('forbidden', 'The financial authority records a returned payment.'); end if; if r.state <> 'verified' then perform app.fail('invalid_transition', 'This receipt is not verified.'); end if;
  perform app.com_doc(p_actor, v_doc, c.project_id, 'Attach the bank message.'); perform app.stock_link(p_actor, v_doc, 'com_receipt', r.id); update public.com_receipts set state = 'reversed', note = btrim(p ->> 'note') where id = r.id;
  for x in select t.id, t.due_on from public.com_shares s join public.com_certs t on t.id = s.cert_id where s.receipt_id = r.id and s.state = 'verified' loop perform app.set_timer('com_cert', x.id, 'payment', 'overdue', greatest(app.buy_evening(coalesce(x.due_on, app.business_date())), now())); end loop;
  perform app.notify(r.created_by, 'action', 'A client payment was returned', 'Its certificates are open again', 'com_receipt', r.id, r.ref, 'returned', 'com-back:' || r.id::text); perform app.log_event(p_actor, 'F12.RETURN', 'com_receipt', r.id, r.ref, c.project_id, 'verified', 'reversed', null, p ->> 'note'); return jsonb_build_object('receipt_id', r.id);
end $$;

-- ---------------------------------------------------------------------------------------------
-- CM14 Security and later duties. Cash in the bank is a different fact.
-- ---------------------------------------------------------------------------------------------
create or replace function app.op_security_save(p_actor uuid, p jsonb)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare s public.com_securities; c public.com_contracts; v_id uuid := app.j_uuid(p, 'security_id'); v_doc uuid := app.j_uuid(p, 'document_id'); v_req uuid; v_kind text; v_old date;
begin
  if v_id is not null then select * into s from public.com_securities where id = v_id for update; if not found then perform app.fail('not_found', 'This item is unavailable.'); end if; if s.state not in ('live', 'returned') then perform app.fail('invalid_transition', 'This item is being checked or is closed.'); end if; v_old := s.expires_on; end if;
  c := app.com_get(coalesce(s.contract_id, app.j_uuid(p, 'contract_id'))); if not (app.stock_role(p_actor, 'ACC', c.project_id) or app.person_manages_project(p_actor, c.project_id)) then perform app.fail('forbidden', 'The accountant or the project owner registers this.'); end if;
  perform app.require_fields(p, 'title', 'condition', 'owner_id'); v_kind := coalesce(s.kind, p ->> 'kind'); if v_kind not in ('retention', 'service') then perform app.require_fields(p, 'number', 'issuer', 'expires_on'); end if; if v_kind = 'service' or v_kind = 'retention' then perform app.require_fields(p, 'due_on'); end if;
  if v_kind = 'retention' and app.j_num(p, 'amount') is null then perform app.fail('missing_fields', 'Enter the amount of this part.'); end if;
  if v_kind = 'retention' and app.j_num(p, 'amount') + (select coalesce(sum(amount), 0) from public.com_securities where contract_id = c.id and kind = 'retention' and state <> 'closed' and id is distinct from s.id) > (app.com_position(c.id) ->> 'retention_open')::numeric then perform app.fail('policy_hold', 'This is more than the client withholds.'); end if;
  if v_kind not in ('retention', 'service') or v_doc is not null then perform app.com_doc(p_actor, coalesce(v_doc, s.document_id), c.project_id, 'Attach the original paper.'); end if;
  if s.id is null then insert into public.com_securities (ref, contract_id, kind, title, number, issuer, expires_on, condition, owner_id, created_by) values (app.next_ref('com_security', 'LC-SEC', 4), c.id, v_kind, btrim(p ->> 'title'), app.j_text(p, 'number'), app.j_text(p, 'issuer'), app.j_date(p, 'expires_on'), btrim(p ->> 'condition'), app.com_person(app.j_uuid(p, 'owner_id'), 'the owner'), p_actor) returning * into s; end if;
  update public.com_securities set title = btrim(p ->> 'title'), number = app.j_text(p, 'number'), issuer = app.j_text(p, 'issuer'), beneficiary = app.j_text(p, 'beneficiary'), amount = app.j_num(p, 'amount'), currency = coalesce(upper(app.j_text(p, 'currency')), c.currency), effective_on = app.j_date(p, 'effective_on'), expires_on = app.j_date(p, 'expires_on'), condition = btrim(p ->> 'condition'), due_on = app.j_date(p, 'due_on'), owner_id = app.com_person(app.j_uuid(p, 'owner_id'), 'the owner'), renewal_id = (select id from public.renewals where id = coalesce(app.j_uuid(p, 'renewal_id'), s.renewal_id) and (project_id is null or project_id = c.project_id)), document_id = coalesce(v_doc, document_id), state = 'review' where id = s.id returning * into s;
  perform app.stock_link(p_actor, v_doc, 'com_security', s.id);
  v_req := app.open_approval(p_actor, 'CM14', 'com_security', s.id, s.ref, (select count(*)::int + 1 from public.approval_requests where subject_type = 'com_security' and subject_id = s.id), c.project_id, 'Verify ' || replace(s.kind, '_', ' ') || ': ' || s.title, jsonb_build_object('Number', s.number, 'Issued by', s.issuer, 'In favour of', s.beneficiary, 'Amount', app.com_amount(s.amount, s.currency), 'Ends on', app.com_day(s.expires_on), 'Ended before on', case when v_old is distinct from s.expires_on then app.com_day(v_old) end, 'Next date', app.com_day(s.due_on), 'Released when', s.condition), case when s.kind = 'service' then '[{"requirement":"TEC","label":"Service duty"}]' else '[{"requirement":"FIN","label":"Terms and dates"}]' end::jsonb);
  return jsonb_build_object('security_id', s.id, 'request_id', v_req);
end $$;
create or replace function app.op_security_keep(p_actor uuid, p jsonb)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare s public.com_securities; v_pr uuid;
begin
  perform app.require_fields(p, 'security_id', 'note'); select * into s from public.com_securities where id = app.j_uuid(p, 'security_id') for update; if not found then perform app.fail('not_found', 'This item is unavailable.'); end if; select project_id into v_pr from public.com_contracts where id = s.contract_id; if not app.is_authority_holder(p_actor, 'FIN', v_pr) then perform app.fail('forbidden', 'The financial authority confirms that it still covers the work.'); end if;
  if s.review_reason is null then perform app.fail('invalid_transition', 'Nothing waits for a check here.'); end if; update public.com_securities set review_reason = null where id = s.id; perform app.close_inbox('com_security', s.id, 'dates'); perform app.log_event(p_actor, 'CM14.CHECK', 'com_security', s.id, s.ref, v_pr, null, null, null, p ->> 'note'); return jsonb_build_object('security_id', s.id);
end $$;
create or replace function app.op_security_close(p_actor uuid, p jsonb)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare s public.com_securities; c public.com_contracts; v_doc uuid := app.j_uuid(p, 'document_id'); v_req uuid; v_kind text := p ->> 'result';
begin
  perform app.require_fields(p, 'security_id', 'result', 'note'); select * into s from public.com_securities where id = app.j_uuid(p, 'security_id') for update; if not found then perform app.fail('not_found', 'This item is unavailable.'); end if; select * into c from public.com_contracts where id = s.contract_id; if not (app.stock_role(p_actor, 'ACC', c.project_id) or app.person_manages_project(p_actor, c.project_id)) then perform app.fail('forbidden', 'The accountant or the project owner does this.'); end if; if s.state <> 'live' then perform app.fail('invalid_transition', 'This item is not in force.'); end if;
  if (s.kind = 'service') <> (v_kind = 'completed') then perform app.fail('invalid_input', case when s.kind = 'service' then 'A service duty ends when it is completed.' else 'Choose released, returned, discharged or called.' end); end if;
  if s.kind = 'retention' and (app.com_position(c.id) ->> 'retention_open')::numeric > (select coalesce(sum(amount), 0) from public.com_securities where contract_id = c.id and kind = 'retention' and state in ('live', 'review', 'returned') and id <> s.id) then perform app.fail('policy_hold', 'This retention is not paid yet. A sent application is not a payment.'); end if;
  perform app.com_doc(p_actor, v_doc, c.project_id, 'Attach the release, return or completion paper.'); perform app.stock_link(p_actor, v_doc, 'com_security', s.id); update public.com_securities set state = 'closing', close_kind = v_kind, close_note = btrim(p ->> 'note'), close_document_id = v_doc where id = s.id;
  v_req := app.open_approval(p_actor, 'CM14', 'com_security', s.id, s.ref, (select count(*)::int + 1 from public.approval_requests where subject_type = 'com_security' and subject_id = s.id), c.project_id, 'Confirm the end of ' || s.title, jsonb_build_object('Result', v_kind, 'Explanation', p ->> 'note', 'Amount', app.com_amount(s.amount, s.currency)), case when s.kind = 'service' then '[{"requirement":"TEC","label":"Service completed"}]' else '[{"requirement":"FIN","label":"Paper and result"}]' end::jsonb); return jsonb_build_object('security_id', s.id, 'request_id', v_req);
end $$;

-- ---------------------------------------------------------------------------------------------
-- CM15 Settlement. Only the named lines are settled; the rest stays open.
-- ---------------------------------------------------------------------------------------------
create or replace function app.op_settle_propose(p_actor uuid, p jsonb)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare c public.com_contracts; s public.com_settlements; l record; x jsonb; v_doc uuid := app.j_uuid(p, 'document_id'); v_req uuid;
begin
  perform app.require_fields(p, 'contract_id', 'title', 'included', 'excluded', 'payment_terms', 'lines'); c := app.com_get(app.j_uuid(p, 'contract_id')); perform app.com_lead(p_actor, c.project_id); perform app.com_doc(p_actor, v_doc, c.project_id, 'Attach the proposed settlement.');
  insert into public.com_settlements (ref, contract_id, title, included, excluded, payment_terms, conditions, document_id, created_by) values (app.next_ref('com_settlement', 'LC-SET', 4), c.id, btrim(p ->> 'title'), btrim(p ->> 'included'), btrim(p ->> 'excluded'), btrim(p ->> 'payment_terms'), app.j_text(p, 'conditions'), v_doc, p_actor) returning * into s;
  for x in select app.rows_of(p, 'lines') loop
    select q.*, f.unit, f.state fstate, f.contract_id cid into l from public.com_offer_lines q join public.com_offers f on f.id = q.offer_id where q.id = app.j_uuid(x, 'offer_line_id'); if l.id is null or l.cid <> c.id or not app.com_live_offer(l.fstate) then perform app.fail('invalid_input', 'Choose open lines of this contract.'); end if;
    if app.j_num(x, 'accepted') is null or app.j_num(x, 'accepted') * sign(l.offered) < 0 or abs(app.j_num(x, 'accepted')) > abs(l.offered - l.accepted - l.withdrawn) then perform app.fail('invalid_input', l.label || ': only ' || app.num_text(l.offered - l.accepted - l.withdrawn) || ' can still be settled.'); end if;
    if exists (select 1 from public.com_settlement_lines a join public.com_settlements b on b.id = a.settlement_id where a.offer_line_id = l.id and b.state not in ('refused', 'effective') and b.id <> s.id) then perform app.fail('duplicate', l.label || ' is already part of another settlement.'); end if; insert into public.com_settlement_lines values (s.id, l.id, app.j_num(x, 'accepted'));
  end loop;
  perform app.stock_link(p_actor, v_doc, 'com_settlement', s.id);
  v_req := app.open_approval(p_actor, 'CM15', 'com_settlement', s.id, s.ref, 1, c.project_id, 'Decide a settlement: ' || s.title, app.settlement_facts(s.id), '[{"requirement":"MGT","label":"Management"}]'::jsonb); return jsonb_build_object('settlement_id', s.id, 'request_id', v_req);
end $$;
create or replace function app.settlement_facts(p_id uuid)
returns jsonb language sql stable security definer set search_path = '' as $$
  select jsonb_build_object('Included', s.included, 'Left out and still open', s.excluded, 'Lines', (select string_agg(q.label || ': ' || case f.unit when 'days' then app.num_text(l.accepted) || ' of ' || app.num_text(q.offered - q.accepted - q.withdrawn) || ' days' else app.com_amount(l.accepted, f.currency) || ' of ' || app.com_amount(q.offered - q.accepted - q.withdrawn, f.currency) end, E'\n') from public.com_settlement_lines l join public.com_offer_lines q on q.id = l.offer_line_id join public.com_offers f on f.id = q.offer_id where l.settlement_id = s.id), 'Payment', s.payment_terms, 'Conditions', s.conditions) from public.com_settlements s where s.id = p_id
$$;
create or replace function app.op_settle_signed(p_actor uuid, p jsonb)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare s public.com_settlements; c public.com_contracts; v_doc uuid := app.j_uuid(p, 'document_id'); v_why text; v_req uuid;
begin
  perform app.require_fields(p, 'settlement_id', 'signed_on'); select * into s from public.com_settlements where id = app.j_uuid(p, 'settlement_id') for update; if not found then perform app.fail('not_found', 'This settlement is unavailable.'); end if; c := app.com_get(s.contract_id); perform app.com_office(p_actor, c.project_id); if s.state <> 'signed' then perform app.fail('invalid_transition', 'Our own signature is still missing.'); end if;
  v_why := app.com_may(app.j_uuid(p, 'mandate_id'), c.id, 'sign', app.j_date(p, 'signed_on')); if v_why is not null then perform app.fail('policy_hold', v_why); end if; if s.conditions is not null and not app.j_bool(p, 'conditions_met') then perform app.fail('policy_hold', 'The conditions of the settlement are not confirmed as met.'); end if;
  perform app.com_doc(p_actor, v_doc, c.project_id, 'Attach the settlement signed by both sides.'); perform app.stock_link(p_actor, v_doc, 'com_settlement', s.id); update public.com_settlements set state = 'confirming', signed_document_id = v_doc, mandate_id = app.j_uuid(p, 'mandate_id') where id = s.id;
  v_req := app.open_approval(p_actor, 'CM15', 'com_settlement', s.id, s.ref, 2, c.project_id, 'Check the signed settlement: ' || s.title, app.settlement_facts(s.id), '[{"requirement":"TEC","label":"Scope and time"},{"requirement":"FIN","label":"Amounts"}]'::jsonb); return jsonb_build_object('settlement_id', s.id, 'request_id', v_req);
end $$;
create or replace function app.settlement_apply(p_id uuid, p_actor uuid)
returns void language plpgsql security definer set search_path = '' as $$
declare s public.com_settlements; x record; v_days int := 0;
begin
  select * into s from public.com_settlements where id = p_id for update; perform 1 from public.com_contracts where id = s.contract_id for update;
  for x in select l.accepted agreed, q.* from public.com_settlement_lines l join public.com_offer_lines q on q.id = l.offer_line_id where l.settlement_id = s.id order by q.no loop
    -- what was agreed is accepted, the rest of exactly these lines is given up
    if x.rejected <> 0 then update public.com_offer_lines set rejected = 0, contested = false where id = x.id; end if;
    v_days := v_days + app.accept_line(x.id, p_actor, x.agreed, 0, x.offered - x.accepted - x.withdrawn - x.agreed, case when x.quantity is not null and x.agreed <> 0 then x.quantity - x.accepted_quantity end, false, 'com_settlement', s.id, 'Settlement ' || s.ref);
  end loop; update public.com_settlements set state = 'effective' where id = s.id; if v_days <> 0 then perform app.com_dates_moved(s.contract_id, p_actor, v_days || ' days were agreed in ' || s.ref); end if;
end $$;

-- ---------------------------------------------------------------------------------------------
-- CM16 Final account and closing
-- ---------------------------------------------------------------------------------------------
create or replace function app.contract_blockers(p_contract uuid, p_final boolean default true)
returns text[] language plpgsql stable security definer set search_path = '' as $$
declare c public.com_contracts; k jsonb := app.com_position(p_contract); v text[] := '{}'; n int; m text;
begin
  select * into c from public.com_contracts where id = p_contract; m := c.ref || ': ';
  if c.state in ('draft', 'review', 'returned') then return array[m || 'the contract record is not verified']; end if; if c.state = 'closed' then return v; end if;
  select count(*) into n from public.com_events where contract_id = c.id and state in ('new', 'open'); if n > 0 then v := v || (m || n || ' contract events are open'); end if;
  select count(*) into n from public.com_clocks where contract_id = c.id and state in ('unverified', 'running'); if n > 0 then v := v || (m || n || ' deadlines still run'); end if;
  select count(*) into n from public.com_notices where contract_id = c.id and state not in ('served', 'cancelled'); if n > 0 then v := v || (m || n || ' notices are not finished'); end if;
  if (k ->> 'undecided')::numeric <> 0 or (k ->> 'contested')::numeric <> 0 or (app.com_time(c.id) ->> 'undecided')::numeric <> 0 then v := v || (m || 'amounts or days asked for are not decided'); end if;
  select count(*) into n from public.com_certs where contract_id = c.id and state in ('review', 'returned', 'ready', 'applied', 'checking'); if n > 0 then v := v || (m || n || ' payment applications are open'); end if;
  if (k ->> 'unpaid')::numeric <> 0 then v := v || (m || 'certified money is not received'); end if; if (k ->> 'unmatched')::numeric <> 0 then v := v || (m || 'received money is not assigned'); end if; if (k ->> 'advance_open')::numeric <> 0 then v := v || (m || 'the advance is not fully recovered'); end if;
  if c.kind = 'client' and (k ->> 'not_certified')::numeric <> 0 then v := v || (m || 'the certified total differs from the contract amount'); end if;
  if exists (select 1 from public.com_receipts where contract_id = c.id and state = 'review') or exists (select 1 from public.com_amendments where contract_id = c.id and state = 'review') or exists (select 1 from public.com_settlements where contract_id = c.id and state not in ('effective', 'refused')) then v := v || (m || 'a decision is still open'); end if;
  -- later duties may outlive the project. They need a verified record and an owner, not an end.
  if (k ->> 'retention_open')::numeric > (select coalesce(sum(amount), 0) from public.com_securities where contract_id = c.id and kind = 'retention' and state = 'live') then v := v || (m || 'the withheld money has no release plan with an owner'); end if;
  if exists (select 1 from public.com_securities where contract_id = c.id and state in ('review', 'returned', 'closing')) then v := v || (m || 'a guarantee, insurance or service duty is not verified'); end if; if exists (select 1 from public.com_securities where contract_id = c.id and state = 'live' and review_reason is not null) then v := v || (m || 'a guarantee or insurance needs a check after the dates moved'); end if;
  if p_final and c.kind = 'client' and not exists (select 1 from public.com_finals where contract_id = c.id and state = 'approved' and figures -> 'current' = k -> 'current' and figures -> 'certified' = k -> 'certified') then v := v || (m || 'there is no approved final account for the present figures'); end if;
  return v;
end $$;

create or replace function app.op_account_prepare(p_actor uuid, p jsonb)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare c public.com_contracts; f public.com_finals; v text[]; v_doc uuid := app.j_uuid(p, 'document_id'); v_req uuid; k jsonb;
begin
  perform app.require_fields(p, 'contract_id', 'note', 'suppliers'); c := app.com_get(app.j_uuid(p, 'contract_id'), array['verified'], 'client'); if not (app.stock_role(p_actor, 'ACC', c.project_id) or app.person_manages_project(p_actor, c.project_id)) then perform app.fail('forbidden', 'The accountant or the project owner prepares the final account.'); end if;
  if exists (select 1 from public.com_finals where contract_id = c.id and state = 'review') then perform app.fail('duplicate', 'A final account is already being checked.'); end if; v := app.contract_blockers(c.id, false); if cardinality(v) > 0 then perform app.fail('policy_hold', array_to_string(v, '. ') || '.'); end if;
  perform app.com_doc(p_actor, v_doc, c.project_id, 'Attach the final account.'); k := app.com_position(c.id); insert into public.com_finals (ref, contract_id, cutoff_on, figures, note, suppliers, document_id, created_by) values (app.next_ref('com_final', 'LC-FIN', 4), c.id, app.business_date(), k, btrim(p ->> 'note'), btrim(p ->> 'suppliers'), v_doc, p_actor) returning * into f; perform app.stock_link(p_actor, v_doc, 'com_final', f.id);
  v_req := app.open_approval(p_actor, 'CM16', 'com_final', f.id, f.ref, 1, c.project_id, 'Approve the final account of ' || c.title, jsonb_build_object('Signed amount', app.com_amount(c.original_value, c.currency), 'Additions', app.com_amount((k ->> 'additions')::numeric, c.currency), 'Omissions', app.com_amount((k ->> 'omissions')::numeric, c.currency), 'Final amount', app.com_amount((k ->> 'current')::numeric, c.currency), 'Certified', app.com_amount((k ->> 'certified')::numeric, c.currency), 'Received', app.com_amount((k ->> 'received')::numeric, c.currency), 'Still withheld', app.com_amount((k ->> 'retention_open')::numeric, c.currency), 'Suppliers', f.suppliers, 'Explanation', f.note), '[{"requirement":"TEC","label":"Scope and duties"},{"requirement":"FIN","label":"Figures"}]'::jsonb); return jsonb_build_object('final_id', f.id, 'request_id', v_req);
end $$;
create or replace function app.op_contract_close(p_actor uuid, p jsonb)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare c public.com_contracts; v text[];
begin
  perform app.require_fields(p, 'contract_id', 'note'); c := app.com_get(app.j_uuid(p, 'contract_id')); perform app.com_lead(p_actor, c.project_id); v := app.contract_blockers(c.id); if cardinality(v) > 0 then perform app.fail('policy_hold', array_to_string(v, '. ') || '.'); end if;
  if exists (select 1 from public.com_securities where contract_id = c.id and state = 'live') then perform app.fail('policy_hold', 'Retention, guarantees or service duties still run. The contract stays open until they end.'); end if; update public.com_contracts set state = 'closed', closed_at = now() where id = c.id; perform app.log_event(p_actor, 'CM16.CLOSE', 'com_contract', c.id, c.ref, c.project_id, 'verified', 'closed', null, p ->> 'note'); return jsonb_build_object('contract_id', c.id);
end $$;
