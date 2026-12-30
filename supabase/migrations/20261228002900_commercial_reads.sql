-- Volume 11, part 4: decisions, timers, access, screens' reads, project closing, reports, search.

-- ---------------------------------------------------------------------------------------------
-- What a decision does
-- ---------------------------------------------------------------------------------------------
create or replace function app.com_sign(r public.approval_requests, p_title text, p_facts jsonb)
returns uuid language sql security definer set search_path = '' as $$
  -- the signature is its own decision, after the technical and financial ones, by the person who holds that mandate
  select app.open_approval(r.requested_by, 'A09', r.subject_type, r.subject_id, r.subject_ref, r.subject_revision, r.project_id, p_title, p_facts, '[{"requirement":"SIGN","label":"Authorized signatory"}]'::jsonb, r.chain_id)
$$;

create or replace function app.com_decide(r public.approval_requests, p_actor uuid, p_outcome text, p_reason text)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare
  v_ok boolean := p_outcome = 'approve'; c public.com_contracts; a public.com_amendments; t public.com_terms; n public.com_notices; m public.com_measures; w public.com_values; g public.com_concessions; f public.com_offers; y public.com_replies; k public.com_certs; q public.com_receipts; s public.com_securities; e public.com_settlements; x record; v_state text; v_who uuid;
begin
  case r.subject_type
    when 'com_contract' then
      update public.com_contracts set state = case when v_ok then 'verified' else 'returned' end, verified_at = case when v_ok then now() end, version = version + case when v_ok then 0 else 1 end, decision_note = p_reason where id = r.subject_id returning * into c; v_state := c.state;
    when 'com_amendment' then
      select * into a from public.com_amendments where id = r.subject_id for update; select * into c from public.com_contracts where id = a.contract_id for update; v_state := case when v_ok then 'effective' else 'refused' end;
      update public.com_amendments set state = v_state where id = a.id;
      if v_ok then
        if a.value_change <> 0 or a.days_change <> 0 then insert into public.com_postings (contract_id, amount, days, source_type, source_id, reason, actor_id) values (c.id, a.value_change, a.days_change, 'com_amendment', a.id, 'Amendment ' || a.number, p_actor); end if;
        if a.days_change <> 0 then perform app.com_dates_moved(c.id, p_actor, a.days_change || ' days, amendment ' || a.number); end if;
      end if;
    when 'com_term' then
      select * into t from public.com_terms where id = r.subject_id; v_state := case when v_ok then 'verified' else 'returned' end;
      if v_ok and t.replaces_id is not null then
        update public.com_terms set state = 'replaced' where ref = t.ref and id <> t.id and state = 'verified';
        -- the change is not applied silently to a running deadline
        for x in update public.com_clocks set recheck = 'The obligation changed. Confirm which rule and starting time apply.' where contract_id = t.contract_id and term_id in (select id from public.com_terms where ref = t.ref and id <> t.id) and state in ('unverified', 'running') returning id, ref, owner_id loop
          perform app.notify(x.owner_id, 'alert', 'A contract rule changed under a running deadline', t.title, 'com_clock', x.id, x.ref, 'recheck', 'com-recheck:' || t.id::text || ':' || x.id::text); end loop;
      end if;
      update public.com_terms set state = v_state, decision_note = p_reason where id = t.id;
    when 'com_notice' then
      update public.com_notices set state = case when v_ok then 'signed' else 'returned' end, signed_by = case when v_ok then p_actor end, signed_at = case when v_ok then now() end, decision_note = p_reason where id = r.subject_id returning * into n; v_state := n.state;
      if v_ok then for v_who in select r.requested_by union select app.people_with_role('DOC', r.project_id) loop perform app.notify(v_who, 'action', 'Send a signed notice and record the proof', n.title, 'com_notice', n.id, n.ref, 'send', 'com-send:' || r.id::text || ':' || v_who::text, (select coalesce(due_at, earliest_at) from public.com_clocks where id = n.clock_id)); end loop; end if;
    when 'com_measure' then
      select * into m from public.com_measures where id = r.subject_id for update; if v_ok and app.measure_stale(m.id) then perform app.fail('stale_version', 'The approved quantities changed after this measurement. Measure again.'); end if;
      if v_ok then update public.com_measures set state = 'replaced' where variation_id = m.variation_id and state = 'checked'; end if; v_state := case when v_ok then 'checked' else 'returned' end;
      update public.com_measures set state = v_state, decision_note = p_reason, decided_at = now() where id = m.id;
      if v_ok then for x in select id from public.com_values where variation_id = m.variation_id and state in ('open', 'review', 'returned') loop update public.com_values set state = 'replaced' where id = x.id; perform app.close_approvals('com_value', x.id, null, 'invalidated', 'A new measurement was checked'); end loop; end if;
    when 'com_value' then
      select * into w from public.com_values where id = r.subject_id for update; if v_ok and app.measure_stale(w.measure_id) then perform app.fail('stale_version', 'The approved quantities changed after this valuation.'); end if;
      if v_ok then update public.com_concessions set state = 'replaced' where state = 'approved' and value_id in (select id from public.com_values where variation_id = w.variation_id and state = 'approved'); update public.com_values set state = 'replaced' where variation_id = w.variation_id and state = 'approved'; end if; v_state := case when v_ok then 'approved' else 'returned' end;
      update public.com_values set state = v_state, decision_note = p_reason, decided_at = now() where id = w.id;
    when 'com_concession' then
      select * into g from public.com_concessions where id = r.subject_id for update; if v_ok and g.expires_on < app.business_date() then perform app.fail('policy_hold', 'The last day of this concession has passed.'); end if; if v_ok and (select state from public.com_values where id = g.value_id) <> 'approved' then perform app.fail('stale_version', 'The value changed after this proposal.'); end if;
      if v_ok then update public.com_concessions set state = 'replaced' where value_id = g.value_id and state = 'approved'; end if; v_state := case when v_ok then 'approved' else 'refused' end; update public.com_concessions set state = v_state, decided_at = now() where id = g.id;
    when 'com_offer' then
      select * into f from public.com_offers where id = r.subject_id for update;
      if v_ok and f.variation_id is not null and (app.measure_stale((select measure_id from public.com_values where id = f.value_id)) or (select state from public.com_values where id = f.value_id) <> 'approved') then perform app.fail('stale_version', 'The value or quantities changed after this package was made.'); end if;
      if v_ok and f.concession_id is not null and not exists (select 1 from public.com_concessions where id = f.concession_id and state = 'approved' and expires_on >= app.business_date()) then perform app.fail('policy_hold', 'The concession is no longer approved. Finance must decide again.'); end if;
      v_state := case when not v_ok then 'returned' when r.action_code = 'A09' then 'signed' else 'signing' end; update public.com_offers set state = v_state, decision_note = p_reason where id = f.id;
      if v_ok and r.action_code <> 'A09' then perform app.com_sign(r, 'Sign and allow sending: ' || f.ref, app.offer_facts(f.id));
      elsif v_ok then for v_who in select r.requested_by union select app.people_with_role('DOC', r.project_id) loop perform app.notify(v_who, 'action', 'Send a signed submission and record the proof', f.contents, 'com_offer', f.id, f.ref, 'send', 'com-send:' || r.id::text || ':' || v_who::text); end loop; end if;
    when 'com_reply' then
      if v_ok then perform app.reply_apply(r.subject_id, p_actor); else update public.com_replies set state = 'returned', decision_note = p_reason where id = r.subject_id; end if; v_state := case when v_ok then 'applied' else 'returned' end;
    when 'com_permit' then
      if v_ok then perform app.permit_live(r.subject_id); else update public.com_permits set state = 'refused', end_note = p_reason where id = r.subject_id; end if; v_state := case when v_ok then 'active' else 'refused' end;
    when 'com_cert' then
      select * into k from public.com_certs where id = r.subject_id for update; v_state := case k.state when 'review' then case when v_ok then 'ready' else 'returned' end else case when v_ok then 'certified' else 'applied' end end;
      if k.state = 'checking' and v_ok and k.kind in ('interim', 'final') and k.prior_certified is distinct from (app.com_position(k.contract_id) ->> 'certified')::numeric then perform app.fail('stale_version', 'Another certificate was checked meanwhile. Record this one again.'); end if;
      update public.com_certs set state = v_state, decision_note = p_reason, certificate_no = case when v_state = 'applied' then null else certificate_no end where id = k.id; if v_state = 'certified' then perform app.cancel_timers('com_cert', k.id); end if;
      if v_state = 'certified' and k.certified_total < k.applied_total then perform app.notify((select pm_id from public.projects where id = r.project_id), 'action', 'Less was certified than applied for', k.certificate_no, 'com_cert', k.id, k.ref, 'short', 'com-short:' || k.id::text); end if;
    when 'com_receipt' then
      select * into q from public.com_receipts where id = r.subject_id for update; v_state := case when q.state = 'verified' or v_ok then 'verified' else 'refused' end; update public.com_receipts set state = v_state, note = coalesce(p_reason, note) where id = q.id;
      for x in select * from public.com_shares where receipt_id = q.id and state = 'review' loop perform 1 from public.com_certs where id = x.cert_id for update; if v_ok and x.amount > app.com_cert_open(x.cert_id) then perform app.fail('stale_version', 'The certificate has less open than this now.'); end if;
        update public.com_shares set state = case when v_ok then 'verified' else 'refused' end where id = x.id; if v_ok and app.com_cert_open(x.cert_id) = 0 then perform app.cancel_timers('com_cert', x.cert_id); perform app.close_inbox('com_cert', x.cert_id); end if; end loop;
    when 'com_security' then
      select * into s from public.com_securities where id = r.subject_id for update; v_state := case when s.state = 'closing' then case when v_ok then 'closed' else 'live' end when v_ok then 'live' else 'returned' end; update public.com_securities set state = v_state, decision_note = p_reason, review_reason = case when v_ok then null else review_reason end where id = s.id;
      perform app.cancel_timers('com_security', s.id); if v_state = 'live' then perform app.security_alarm(s.id); elsif v_state = 'closed' then perform app.close_inbox('com_security', s.id); end if;
    when 'com_settlement' then
      select * into e from public.com_settlements where id = r.subject_id for update; v_state := case when not v_ok then case when e.state = 'confirming' then 'signed' else 'refused' end when e.state = 'review' then 'signing' when e.state = 'signing' then 'signed' else 'effective' end;
      if v_state = 'effective' then perform app.settlement_apply(e.id, p_actor); else update public.com_settlements set state = v_state, decision_note = p_reason where id = e.id; end if; if v_state = 'signing' then perform app.com_sign(r, 'Sign the settlement ' || e.ref, app.settlement_facts(e.id)); end if;
    when 'com_final' then v_state := case when v_ok then 'approved' else 'returned' end; update public.com_finals set state = v_state, decision_note = p_reason where id = r.subject_id;
  end case;
  perform app.log_event(p_actor, r.action_code || '.DECIDED', r.subject_type, r.subject_id, r.subject_ref, r.project_id, null, v_state, r.subject_revision, p_reason, jsonb_build_object('outcome', p_outcome));
  if r.requested_by <> p_actor then perform app.notify(r.requested_by, case when v_ok then 'info' else 'action' end, case when v_ok then 'Approved: ' else 'Returned: ' end || r.title, coalesce(p_reason, ''), r.subject_type, r.subject_id, r.subject_ref, 'decided', 'com-decided:' || r.id::text); end if;
  return jsonb_build_object('id', r.subject_id, 'state', v_state);
end $$;

create or replace function app.security_alarm(p_id uuid)
returns void language plpgsql security definer set search_path = '' as $$
declare s public.com_securities; d date;
begin
  select * into s from public.com_securities where id = p_id; d := least(s.due_on, s.expires_on);
  -- an instrument that Volume 09 already renews has its one task there
  if d is null or s.renewal_id is not null then return; end if;
  perform app.set_timer('com_security', s.id, 'date', 'remind', greatest(((d - app.policy_int('commercial.security_days', 30))::timestamp + interval '8 hours') at time zone 'Africa/Addis_Ababa', now())); perform app.set_timer('com_security', s.id, 'date', 'overdue', app.buy_evening(d));
end $$;

alter function app.apply_approval(uuid, uuid) rename to apply_approval_buying;
create or replace function app.apply_approval(p_request uuid, p_actor uuid)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare r public.approval_requests; g text;
begin
  select * into r from public.approval_requests where id = p_request; if r.subject_type not like 'com\_%' then return app.apply_approval_buying(p_request, p_actor); end if;
  select reason into g from public.approval_gates where request_id = r.id and decided_by = p_actor order by decided_at desc limit 1; return app.com_decide(r, p_actor, 'approve', g);
end $$;
alter function app.apply_rejection(uuid, uuid, text, text, jsonb) rename to apply_rejection_buying;
create or replace function app.apply_rejection(p_request uuid, p_actor uuid, p_outcome text, p_reason text, p_extra jsonb)
returns void language plpgsql security definer set search_path = '' as $$
declare r public.approval_requests;
begin select * into r from public.approval_requests where id = p_request; if r.subject_type like 'com\_%' then perform app.com_decide(r, p_actor, p_outcome, p_reason); else perform app.apply_rejection_buying(p_request, p_actor, p_outcome, p_reason, p_extra); end if; end $$;

-- ---------------------------------------------------------------------------------------------
-- Timers. A missed deadline stays visible. Silence never accepts anything.
-- ---------------------------------------------------------------------------------------------
alter function app.fire_timer(public.timers) rename to fire_timer_buying;
create or replace function app.fire_timer(tm public.timers)
returns void language plpgsql security definer set search_path = '' as $$
declare k public.com_clocks; t public.com_terms; b public.com_branches; e public.com_events; f public.com_offers; w public.com_permits; c public.com_certs; s public.com_securities; v_pr uuid; v_who uuid; v_key text := 'timer:' || tm.id::text; v_late boolean := tm.stage = 'overdue'; v_kind text := case when tm.stage = 'overdue' then 'escalation' else 'reminder' end; v_at timestamptz;
begin
  case tm.subject_type
  when 'com_clock' then
    select * into k from public.com_clocks where id = tm.subject_id; if k.state not in ('unverified', 'running') then return; end if; select * into t from public.com_terms where id = k.term_id; select project_id into v_pr from public.com_contracts where id = k.contract_id; v_at := coalesce(k.due_at, k.earliest_at);
    for v_who in select k.owner_id union select k.backup_id where k.backup_id is not null union select pm_id from public.projects where id = v_pr and tm.stage <> 'remind' union select app.people_with_role('MGT') where tm.stage <> 'remind' loop
      perform app.notify(v_who, v_kind, case when v_late then 'A contract deadline passed. Check the effect now' when k.state = 'unverified' then 'A contract deadline is not verified and may end soon' else 'A contract deadline ends soon' end, t.title || ', ' || to_char(v_at at time zone t.time_zone, 'DD Mon YYYY HH24:MI'), 'com_clock', k.id, k.ref, tm.stage, v_key || ':' || v_who::text, v_at); end loop;
  when 'com_branch' then
    select * into b from public.com_branches where id = tm.subject_id; if b.state <> 'open' or b.next_check_on > app.business_date() then return; end if; select * into e from public.com_events where id = b.event_id;
    for v_who in select b.owner_id union select pm_id from public.projects where id = e.project_id loop perform app.notify(v_who, 'escalation', 'The next step on a contract event is late', e.title || ': ' || b.next_step, 'com_event', e.id, e.ref, 'branch:' || b.id::text, v_key || ':' || v_who::text, app.report_cutoff(b.next_check_on)); end loop;
  when 'com_offer' then
    select * into f from public.com_offers where id = tm.subject_id; if f.state not in ('sent', 'answered') then return; end if; select project_id into v_pr from public.com_contracts where id = f.contract_id;
    for v_who in select f.owner_id union select pm_id from public.projects where id = v_pr and v_late loop perform app.notify(v_who, v_kind, case when v_late then 'The client has not decided. Silence is not acceptance' else 'An answer of the client is expected' end, f.contents, 'com_offer', f.id, f.ref, 'answer', v_key || ':' || v_who::text, app.report_cutoff(f.respond_by)); end loop;
  when 'com_permit' then
    select * into w from public.com_permits where id = tm.subject_id; if w.state <> 'active' then return; end if; select x.project_id into v_pr from public.com_variations v join public.com_contracts x on x.id = v.contract_id where v.id = w.variation_id;
    if v_late then update public.com_permits set state = 'ended', end_note = 'The last day passed' where id = w.id; end if;
    for v_who in select w.owner_id union select pm_id from public.projects where id = v_pr loop perform app.notify(v_who, case when v_late then 'alert' else 'reminder' end, case when v_late then 'Stop: the permission for changed work ended' else 'Permission for changed work ends soon' end, w.scope || ', ' || w.location, 'com_permit', w.id, w.ref, 'expiry', v_key || ':' || v_who::text); end loop;
  when 'com_cert' then
    select * into c from public.com_certs where id = tm.subject_id; if c.state not in ('applied', 'certified') or (c.state = 'certified' and app.com_cert_open(c.id) <= 0) then return; end if; select project_id into v_pr from public.com_contracts where id = c.contract_id;
    for v_who in select pm_id from public.projects where id = v_pr union select app.people_with_role('ACC', v_pr) union select holder_id from app.resolve_authority('FIN', v_pr) where status = 'ok' and tm.clock = 'payment' loop perform app.notify(v_who, 'escalation', case when tm.clock = 'payment' then 'A client payment is late' else 'A payment application has no certificate yet' end, c.period, 'com_cert', c.id, c.ref, tm.clock, v_key || ':' || v_who::text, tm.fire_at); end loop;
  when 'com_security' then
    select * into s from public.com_securities where id = tm.subject_id; if s.state = 'closed' then return; end if; select project_id into v_pr from public.com_contracts where id = s.contract_id;
    for v_who in select s.owner_id union select holder_id from app.resolve_authority('FIN', v_pr) where status = 'ok' and v_late loop perform app.notify(v_who, v_kind, case when v_late then 'The date of a guarantee, retention or duty passed' else 'A guarantee, retention or duty needs action' end, s.title || ', ' || app.com_day(least(s.due_on, s.expires_on)), 'com_security', s.id, s.ref, 'date', v_key || ':' || v_who::text, app.report_cutoff(least(s.due_on, s.expires_on))); end loop;
  else perform app.fire_timer_buying(tm);
  end case;
end $$;

-- ---------------------------------------------------------------------------------------------
-- Who may read what
-- ---------------------------------------------------------------------------------------------
create or replace function app.com_contract_of(p_type text, p_id uuid)
returns uuid language sql stable security definer set search_path = '' as $$
  select case p_type when 'com_contract' then p_id when 'com_amendment' then (select contract_id from public.com_amendments where id = p_id) when 'com_term' then (select contract_id from public.com_terms where id = p_id) when 'com_clock' then (select contract_id from public.com_clocks where id = p_id) when 'com_notice' then (select contract_id from public.com_notices where id = p_id)
    when 'com_variation' then (select contract_id from public.com_variations where id = p_id) when 'com_measure' then (select v.contract_id from public.com_measures x join public.com_variations v on v.id = x.variation_id where x.id = p_id) when 'com_value' then (select v.contract_id from public.com_values x join public.com_variations v on v.id = x.variation_id where x.id = p_id)
    when 'com_concession' then (select v.contract_id from public.com_concessions g join public.com_values x on x.id = g.value_id join public.com_variations v on v.id = x.variation_id where g.id = p_id) when 'com_permit' then (select v.contract_id from public.com_permits x join public.com_variations v on v.id = x.variation_id where x.id = p_id)
    when 'com_offer' then (select contract_id from public.com_offers where id = p_id) when 'com_reply' then (select f.contract_id from public.com_replies y join public.com_offers f on f.id = y.offer_id where y.id = p_id) when 'com_claim' then (select contract_id from public.com_claims where id = p_id) when 'com_cert' then (select contract_id from public.com_certs where id = p_id)
    when 'com_receipt' then (select contract_id from public.com_receipts where id = p_id) when 'com_security' then (select contract_id from public.com_securities where id = p_id) when 'com_settlement' then (select contract_id from public.com_settlements where id = p_id) when 'com_final' then (select contract_id from public.com_finals where id = p_id) end
$$;

create or replace function app.can_read_com(p_type text, p_id uuid, p_person uuid default null)
returns boolean language plpgsql stable security definer set search_path = '' as $$
declare m uuid := coalesce(p_person, app.current_person_id()); v uuid; e public.com_events; v_days boolean;
begin
  if m is null or p_id is null then return false; end if;
  if p_type = 'com_event' then select * into e from public.com_events where id = p_id; return found and (e.logged_by = m or m is not distinct from e.owner_id or app.com_team(m, e.project_id) or app.person_works_on(m, e.project_id) or exists (select 1 from public.com_branches where event_id = e.id and owner_id = m)); end if;
  if p_type = 'com_source' then select project_id into v from public.com_sources where id = p_id; return found and app.com_money(m, v); end if;
  select project_id into v from public.com_contracts where id = app.com_contract_of(p_type, p_id); if not found then return false; end if;
  if p_type in ('com_contract', 'com_term', 'com_notice', 'com_variation', 'com_measure', 'com_permit') then return app.com_team(m, v) or (p_type = 'com_permit' and exists (select 1 from public.com_permits where id = p_id and owner_id = m)); end if;
  if p_type = 'com_clock' then return app.com_team(m, v) or exists (select 1 from public.com_clocks where id = p_id and m in (owner_id, backup_id)); end if;
  if p_type = 'com_concession' then return app.com_inner(m, v); end if;
  if p_type = 'com_security' then return app.com_money(m, v) or exists (select 1 from public.com_securities where id = p_id and owner_id = m); end if;
  if p_type in ('com_offer', 'com_reply', 'com_claim') then
    select case p_type when 'com_claim' then (select kind = 'time' from public.com_claims where id = p_id) else (select unit = 'days' from public.com_offers where id = coalesce((select offer_id from public.com_replies where id = p_id), p_id)) end into v_days;
    return app.com_money(m, v) or app.stock_role(m, 'DOC', v) or (v_days and app.com_team(m, v));
  end if;
  return app.com_money(m, v);
end $$;

alter function app.person_can_read_document(uuid, uuid) rename to person_can_read_document_buying;
create or replace function app.person_can_read_document(p_person uuid, p_document uuid)
returns boolean language sql stable security definer set search_path = '' as $$
  select app.person_can_read_document_buying(p_person, p_document)
      or (p_person is not null and exists (select 1 from public.documents d join public.document_links l on l.document_id = d.id where d.id = p_document and l.entity_type like 'com\_%'
            and case when d.access_class = 'TEAM' then app.can_read_com(l.entity_type, l.entity_id, p_person) when l.entity_type = 'com_event' then app.com_money(p_person, d.project_id) or exists (select 1 from public.com_events e where e.id = l.entity_id and p_person in (e.logged_by, e.owner_id))
                     when l.entity_type in ('com_offer', 'com_reply', 'com_claim', 'com_security', 'com_concession') then app.can_read_com(l.entity_type, l.entity_id, p_person) else app.com_money(p_person, d.project_id) end))
$$;

-- whoever works on a project files the proof of an instruction there
alter function app.person_may_file(uuid, uuid) rename to person_may_file_buying;
create or replace function app.person_may_file(p_person uuid, p_project uuid)
returns boolean language sql stable security definer set search_path = '' as $$ select app.person_may_file_buying(p_person, p_project) or app.stock_role(p_person, 'DOC', p_project) or app.is_authority_holder(p_person, 'FIN', p_project) or app.person_works_on(p_person, p_project) $$;

create or replace function app.com_request_readable(p_type text, p_id uuid, p_project uuid, p_person uuid)
returns boolean language sql stable security definer set search_path = '' as $$ select case when p_type in ('com_measure', 'com_notice', 'com_term') then app.com_team(p_person, p_project) else app.can_read_com(p_type, p_id, p_person) end $$;

create or replace function app.can_read_request(p_request uuid)
returns boolean language plpgsql stable security definer set search_path = '' as $$
declare r public.approval_requests; v_me uuid := app.current_person_id();
begin
  if v_me is null then return false; end if;
  select * into r from public.approval_requests where id = p_request;
  if not found then return false; end if;
  if r.requested_by = v_me or app.person_has_role(v_me, 'MGT') or app.person_has_role(v_me, 'AUD') then return true; end if;
  if exists (select 1 from public.approval_gates g where g.request_id = r.id and (g.decided_by = v_me or g.designated_person_id = v_me or (g.state in ('pending', 'held') and (select c.ok from app.gate_check(g.id, v_me) c)))) then return true; end if;
  return case r.subject_type
    when 'project' then app.person_can_read_project(v_me, r.subject_id)
    when 'task' then app.person_can_read_task(v_me, r.subject_id)
    when 'document' then app.person_can_read_document(v_me, r.subject_id)
    when 'form_record' then app.person_can_read_form_record(v_me, r.subject_id)
    when 'submittal' then app.can_read_quality('submittal', r.subject_id, r.project_id)
    when 'defect' then app.can_read_quality('defect', r.subject_id, r.project_id)
    when 'handover_section' then app.person_can_read_project(v_me, r.project_id)
    when 'stock_item' then true
    when 'stock_transfer' then app.can_read_stock('transfer', r.subject_id)
    when 'stock_count' then app.can_read_stock('count', r.subject_id)
    when 'stock_adjustment' then app.can_read_stock('adjustment', r.subject_id)
    when 'stock_disposal' then app.can_read_stock('disposal', r.subject_id)
    else case when r.subject_type in ('buy_need', 'buy_offer', 'buy_inspection') then app.can_read_buy(r.subject_type, r.subject_id) when r.subject_type like 'buy\_%' then app.buy_money(v_me, r.project_id) when r.subject_type like 'com\_%' then app.com_request_readable(r.subject_type, r.subject_id, r.project_id, v_me) else false end end;
end $$;

-- ---------------------------------------------------------------------------------------------
-- Small pieces
-- ---------------------------------------------------------------------------------------------
create or replace function app.com_history(p_ids uuid[])
returns jsonb language sql stable security definer set search_path = '' as $$
  select coalesce(jsonb_agg(x order by (x ->> 'seq')::bigint desc), '[]'::jsonb) from (select jsonb_build_object('seq', e.seq, 'at', e.occurred_at, 'actor', app.person_name(e.actor_id), 'action', e.action, 'from', e.from_state, 'to', e.to_state, 'revision', e.revision, 'reason', e.reason, 'role', e.effective_role, 'on_behalf_of', app.person_name(e.on_behalf_of), 'details', e.details) x
      from public.events e where e.subject_type like 'com\_%' and e.subject_id = any (p_ids) and app.can_read_com(e.subject_type, e.subject_id) and (e.action <> 'CM06.COST' or app.com_inner(app.current_person_id(), e.project_id)) order by e.seq desc limit 200) s
$$;

create or replace function app.com_me(p_project uuid default null)
returns jsonb language sql stable security definer set search_path = '' as $$
  select jsonb_build_object('id', m, 'accounts', app.stock_role(m, 'ACC', p_project), 'finance', app.is_authority_holder(m, 'FIN', p_project), 'technical', app.is_authority_holder(m, 'TEC', p_project), 'engineer', app.stock_role(m, 'ENG', p_project), 'reviewer', app.stock_role(m, 'REV', p_project), 'control', app.stock_role(m, 'DOC', p_project), 'management', app.person_has_role(m, 'MGT'),
      'money', app.com_money(m, p_project), 'inner', app.com_inner(m, p_project), 'checker', app.com_checker(m, p_project), 'owner', p_project is not null and app.person_manages_project(m, p_project), 'lead', app.person_has_role(m, 'MGT') or (p_project is not null and app.person_manages_project(m, p_project))) from (select app.current_person_id() m) x
$$;

create or replace function app.clock_brief(k public.com_clocks)
returns jsonb language sql stable security definer set search_path = '' as $$
  select jsonb_build_object('id', k.id, 'ref', k.ref, 'title', t.title, 'kind', t.kind, 'party', t.party, 'clause', t.clause, 'state', k.state, 'due_at', k.due_at, 'earliest_at', k.earliest_at, 'time_zone', t.time_zone, 'owner', app.person_name(k.owner_id), 'recheck', k.recheck, 'event_id', k.event_id, 'event', (select ref || ' ' || title from public.com_events where id = k.event_id), 'contract_id', k.contract_id, 'project', app.buy_project_name(c.project_id), 'done_at', k.done_at, 'done_note', k.done_note,
      'missed', (k.state in ('unverified', 'running') and coalesce(k.due_at, k.earliest_at) < now()) or (k.state = 'done' and k.done_at > k.due_at)) from public.com_terms t, public.com_contracts c where t.id = k.term_id and c.id = k.contract_id
$$;
create or replace function app.event_brief(e public.com_events)
returns jsonb language sql stable security definer set search_path = '' as $$
  select jsonb_build_object('id', e.id, 'ref', e.ref, 'title', e.title, 'state', e.state, 'person', e.person, 'organization', e.organization, 'channel', e.channel, 'location', e.location, 'happened_at', e.happened_at, 'instruction', e.instruction, 'tags', e.tags, 'time_effect', e.time_effect, 'cost_effect', e.cost_effect, 'urgent', e.urgent, 'disputed', e.disputed, 'project', app.buy_project_name(e.project_id), 'project_id', e.project_id, 'owner', app.person_name(e.owner_id), 'offline', e.offline,
      'parts', (select coalesce(jsonb_agg(jsonb_build_object('kind', b.kind, 'state', b.state, 'owner', app.person_name(b.owner_id), 'next_check_on', b.next_check_on, 'late', b.state = 'open' and b.next_check_on < app.business_date()) order by b.created_at), '[]'::jsonb) from public.com_branches b where b.event_id = e.id),
      'deadline', (select app.clock_brief(k) from public.com_clocks k where k.event_id = e.id and k.state in ('unverified', 'running') order by coalesce(k.due_at, k.earliest_at) nulls first limit 1))
$$;
create or replace function app.recipients_of(p_notice uuid, p_offer uuid)
returns jsonb language sql stable security definer set search_path = '' as $$
  select coalesce(jsonb_agg(jsonb_build_object('id', r.id, 'name', r.name, 'address', r.address, 'channel', r.channel, 'required', r.required, 'proof', r.proof, 'proved_at', r.proved_at, 'checked_by', app.person_name(r.verified_by), 'check_note', r.check_note, 'provable', (select (app.recipient_proof(r)).id is not null), 'sender_id', (select (app.recipient_proof(r)).sent_by),
      'attempts', (select coalesce(jsonb_agg(jsonb_build_object('id', d.id, 'channel', d.channel, 'reference', d.reference, 'sent_at', d.sent_at, 'failed', d.failed, 'note', d.note, 'delivered_at', d.delivered_at, 'acknowledged_at', d.acknowledged_at, 'by', app.person_name(d.sent_by), 'document', app.doc_brief(d.document_id), 'proof', app.doc_brief(d.proof_document_id)) order by d.sent_at), '[]'::jsonb) from public.com_dispatches d where d.recipient_id = r.id)) order by r.required desc, r.name), '[]'::jsonb)
    from public.com_recipients r where r.notice_id = p_notice or r.offer_id = p_offer
$$;
create or replace function app.notice_brief(n public.com_notices)
returns jsonb language sql stable security definer set search_path = '' as $$
  select jsonb_build_object('id', n.id, 'ref', n.ref, 'title', n.title, 'kind', n.kind, 'state', n.state, 'served_at', n.served_at, 'signed_at', n.signed_at, 'event_id', n.event_id, 'waiting', (select count(*) from public.com_recipients where notice_id = n.id and required and verified_at is null), 'contract_id', n.contract_id, 'project', (select app.buy_project_name(project_id) from public.com_contracts where id = n.contract_id), 'deadline', (select coalesce(due_at, earliest_at) from public.com_clocks where id = n.clock_id and state in ('unverified', 'running')))
$$;
create or replace function app.offer_brief(f public.com_offers, p_money boolean)
returns jsonb language sql stable security definer set search_path = '' as $$
  select jsonb_build_object('id', f.id, 'ref', f.ref, 'revision', f.revision, 'state', f.state, 'unit', f.unit, 'respond_by', f.respond_by, 'late', f.state = 'sent' and f.respond_by < app.business_date(), 'sent_at', f.sent_at, 'owner', app.person_name(f.owner_id), 'subject_id', coalesce(f.variation_id, f.claim_id), 'title', coalesce((select title from public.com_variations where id = f.variation_id), (select title from public.com_claims where id = f.claim_id)), 'project', (select app.buy_project_name(project_id) from public.com_contracts where id = f.contract_id))
    || case when p_money or f.unit = 'days' then jsonb_build_object('currency', f.currency, 'full', f.full_amount, 'concession', f.concession, 'offered', f.offered, 'accepted', s.a, 'rejected', s.r, 'withdrawn', s.w, 'undecided', case when app.com_live_offer(f.state) then f.offered - s.a - s.r - s.w else 0 end) else '{}'::jsonb end
    from (select coalesce(sum(accepted), 0) a, coalesce(sum(rejected), 0) r, coalesce(sum(withdrawn), 0) w from public.com_offer_lines where offer_id = f.id) s
$$;
create or replace function app.cert_brief(t public.com_certs)
returns jsonb language sql stable security definer set search_path = '' as $$
  select jsonb_build_object('id', t.id, 'ref', t.ref, 'no', t.no, 'kind', t.kind, 'period', t.period, 'state', t.state, 'applied_total', t.applied_total, 'certified_total', t.certified_total, 'gross', t.certified_total - t.prior_certified, 'net', t.net, 'tax_amount', t.tax_amount, 'certificate_no', t.certificate_no, 'invoice_no', t.invoice_no, 'due_on', t.due_on, 'open', app.com_cert_open(t.id), 'late', t.state = 'certified' and t.due_on < app.business_date() and app.com_cert_open(t.id) > 0, 'currency', c.currency, 'contract_id', c.id, 'contract', c.title, 'project', app.buy_project_name(c.project_id)) from public.com_contracts c where c.id = t.contract_id
$$;
create or replace function app.security_brief(s public.com_securities)
returns jsonb language sql stable security definer set search_path = '' as $$
  select to_jsonb(s) - array['created_by', 'document_id', 'close_document_id'] || jsonb_build_object('owner', app.person_name(s.owner_id), 'created_by_id', s.created_by, 'document', app.doc_brief(s.document_id), 'close_document', app.doc_brief(s.close_document_id), 'late', s.state <> 'closed' and least(s.due_on, s.expires_on) < app.business_date(), 'project', (select app.buy_project_name(project_id) from public.com_contracts where id = s.contract_id), 'renewal', (select ref || ' ' || title from public.renewals where id = s.renewal_id), 'review', app.last_approval('com_security', s.id))
$$;
create or replace function app.contract_brief(c public.com_contracts, p_me uuid)
returns jsonb language sql stable security definer set search_path = '' as $$
  select jsonb_build_object('id', c.id, 'ref', c.ref, 'title', c.title, 'kind', c.kind, 'counterparty', c.counterparty, 'number', c.number, 'state', c.state, 'project_id', c.project_id, 'project', app.buy_project_name(c.project_id), 'signed_on', c.signed_on, 'time', app.com_time(c.id), 'events', (select count(*) from public.com_events where contract_id = c.id and state in ('new', 'open')), 'position', case when app.com_money(p_me, c.project_id) then app.com_position(c.id) end)
$$;
create or replace function app.permit_brief(t public.com_permits, p_money boolean)
returns jsonb language sql stable security definer set search_path = '' as $$
  select jsonb_build_object('id', t.id, 'ref', t.ref, 'variation_id', t.variation_id, 'route', t.route, 'state', t.state, 'package', (select code || ' ' || name from public.work_packages where id = t.package_id), 'location', t.location, 'scope', t.scope, 'expires_on', t.expires_on, 'owner', app.person_name(t.owner_id), 'risk', t.risk, 'end_note', t.end_note, 'lines', (select coalesce(jsonb_agg(upper(key) order by key), '[]'::jsonb) from public.com_permit_lines where permit_id = t.id), 'project', (select app.buy_project_name(c.project_id) from public.com_variations v join public.com_contracts c on c.id = v.contract_id where v.id = t.variation_id))
    || case when p_money then jsonb_build_object('ceiling', t.ceiling, 'currency', t.currency, 'budget', (select ref || ' ' || name from public.buy_budgets where id = t.budget_id)) else '{}'::jsonb end
$$;

-- ---------------------------------------------------------------------------------------------
-- Screens
-- ---------------------------------------------------------------------------------------------
create or replace function public.contracts_overview(p_view text default 'now')
returns jsonb language plpgsql stable security definer set search_path = '' as $$
declare m uuid := app.current_person_id(); v jsonb;
begin
  if m is null then return null; end if; v := jsonb_build_object('me', app.com_me(), 'today', app.business_date());
  if p_view = 'now' then return v || jsonb_build_object(
    'clocks', (select coalesce(jsonb_agg(app.clock_brief(k) order by coalesce(k.due_at, k.earliest_at) nulls first), '[]'::jsonb) from public.com_clocks k where k.state in ('unverified', 'running') and app.can_read_com('com_clock', k.id)),
    'events', (select coalesce(jsonb_agg(app.event_brief(e) order by (e.urgent is not null) desc, e.happened_at), '[]'::jsonb) from public.com_events e where e.state = 'new' and app.can_read_com('com_event', e.id)),
    'notices', (select coalesce(jsonb_agg(app.notice_brief(n) order by n.created_at), '[]'::jsonb) from public.com_notices n where n.state not in ('served', 'cancelled') and app.can_read_com('com_notice', n.id)),
    'offers', (select coalesce(jsonb_agg(app.offer_brief(f, app.com_money(m, c.project_id)) order by f.respond_by), '[]'::jsonb) from public.com_offers f join public.com_contracts c on c.id = f.contract_id where (f.state in ('review', 'returned', 'signing', 'signed', 'sent') or (f.state = 'answered' and exists (select 1 from public.com_offer_lines where offer_id = f.id and accepted + rejected + withdrawn <> offered))) and app.can_read_com('com_offer', f.id)),
    'permits', (select coalesce(jsonb_agg(app.permit_brief(t, false) order by t.expires_on), '[]'::jsonb) from public.com_permits t where t.state = 'active' and app.can_read_com('com_permit', t.id)),
    'certs', (select coalesce(jsonb_agg(app.cert_brief(t) order by t.due_on nulls first), '[]'::jsonb) from public.com_certs t where (t.state in ('review', 'returned', 'ready', 'applied', 'checking') or app.com_cert_open(t.id) > 0) and app.can_read_com('com_cert', t.id)),
    'securities', (select coalesce(jsonb_agg(app.security_brief(s) order by least(s.due_on, s.expires_on)), '[]'::jsonb) from public.com_securities s where s.state <> 'closed' and (s.review_reason is not null or s.state <> 'live' or least(s.due_on, s.expires_on) <= app.business_date() + app.policy_int('commercial.security_days', 30)) and app.can_read_com('com_security', s.id)));
  elsif p_view = 'events' then return v || jsonb_build_object('events', (select coalesce(jsonb_agg(app.event_brief(e) order by (e.state in ('closed', 'duplicate')), e.happened_at desc), '[]'::jsonb) from public.com_events e where app.can_read_com('com_event', e.id)));
  elsif p_view = 'contracts' then return v || jsonb_build_object('contracts', (select coalesce(jsonb_agg(app.contract_brief(c, m) order by (c.state = 'closed'), c.ref), '[]'::jsonb) from public.com_contracts c where app.can_read_com('com_contract', c.id)));
  elsif p_view = 'money' then return v || jsonb_build_object('contracts', (select coalesce(jsonb_agg(app.contract_brief(c, m) order by c.ref), '[]'::jsonb) from public.com_contracts c where c.state = 'verified' and app.com_money(m, c.project_id)), 'certs', (select coalesce(jsonb_agg(app.cert_brief(t) order by t.created_at desc), '[]'::jsonb) from public.com_certs t where t.state <> 'cancelled' and app.can_read_com('com_cert', t.id)), 'securities', (select coalesce(jsonb_agg(app.security_brief(s) order by (s.state = 'closed'), least(s.due_on, s.expires_on)), '[]'::jsonb) from public.com_securities s where app.can_read_com('com_security', s.id)));
  end if; return v;
end $$;

create or replace function public.get_com_contract(p_id uuid)
returns jsonb language plpgsql stable security definer set search_path = '' as $$
declare c public.com_contracts; m uuid := app.current_person_id(); me jsonb; v_money boolean; v_ok boolean;
begin
  if not app.can_read_com('com_contract', p_id) then return null; end if; select * into c from public.com_contracts where id = p_id; me := app.com_me(c.project_id); v_money := (me ->> 'money')::boolean; v_ok := c.state = 'verified';
  return jsonb_build_object('me', me, 'today', app.business_date(), 'contract', to_jsonb(c) - array['original_value', 'lines_note', 'document_id', 'revision_id'] || jsonb_build_object('project', app.buy_project_name(c.project_id), 'created_by_name', app.person_name(c.created_by)) || case when v_money then jsonb_build_object('original_value', c.original_value, 'lines_note', c.lines_note, 'document_id', c.document_id, 'document', app.doc_brief(c.document_id)) else '{}'::jsonb end,
    'time', app.com_time(c.id), 'position', case when v_money then app.com_position(c.id) end,
    'lines', (select coalesce(jsonb_agg(jsonb_build_object('id', l.id, 'code', l.code, 'description', l.description, 'location', l.location, 'package_id', l.package_id, 'package', (select code from public.work_packages where id = l.package_id), 'unit', l.unit, 'signed', l.quantity, 'current', app.com_quantity(l.id), 'provisional', l.provisional, 'added', l.added_by is not null) || case when v_money then jsonb_build_object('rate', l.rate, 'signed_amount', l.amount, 'amount', app.com_line_value(l.id)) else '{}'::jsonb end order by l.code), '[]'::jsonb) from public.com_lines l where l.contract_id = c.id),
    'people', (select coalesce(jsonb_agg(to_jsonb(x) - array['value_limit', 'document_id'] || jsonb_build_object('document', app.doc_brief(x.document_id), 'checked', app.person_name(x.checked_by), 'created_by_id', x.created_by) || case when v_money then jsonb_build_object('value_limit', x.value_limit) else '{}'::jsonb end order by (x.state = 'ended'), x.name), '[]'::jsonb) from public.com_mandates x where x.contract_id = c.id),
    'amendments', (select coalesce(jsonb_agg(to_jsonb(x) - array['value_change', 'document_id'] || jsonb_build_object('document', app.doc_brief(x.document_id)) || case when v_money then jsonb_build_object('value_change', x.value_change, 'review', app.last_approval('com_amendment', x.id)) else '{}'::jsonb end order by x.signed_on), '[]'::jsonb) from public.com_amendments x where x.contract_id = c.id),
    'terms', (select coalesce(jsonb_agg(to_jsonb(t) || jsonb_build_object('owner', app.person_name(t.owner_id), 'backup', app.person_name(t.backup_id), 'review', case when t.state = 'review' then app.last_approval('com_term', t.id) end) order by t.title), '[]'::jsonb) from public.com_terms t where t.contract_id = c.id and t.state <> 'replaced'),
    'clocks', (select coalesce(jsonb_agg(app.clock_brief(k) order by (k.state in ('done', 'ended')), coalesce(k.due_at, k.earliest_at) nulls first), '[]'::jsonb) from public.com_clocks k where k.contract_id = c.id),
    'events', (select coalesce(jsonb_agg(app.event_brief(e) order by (e.state in ('closed', 'duplicate')), e.happened_at desc), '[]'::jsonb) from public.com_events e where e.contract_id = c.id), 'notices', (select coalesce(jsonb_agg(app.notice_brief(n) order by n.created_at desc), '[]'::jsonb) from public.com_notices n where n.contract_id = c.id),
    'certs', case when v_money then (select coalesce(jsonb_agg(app.cert_brief(t) order by t.no), '[]'::jsonb) from public.com_certs t where t.contract_id = c.id) else '[]'::jsonb end,
    'receipts', case when v_money then (select coalesce(jsonb_agg(to_jsonb(r) || jsonb_build_object('document', app.doc_brief(r.document_id), 'shares', (select coalesce(jsonb_agg(jsonb_build_object('certificate', coalesce(t.certificate_no, t.ref), 'amount', s.amount, 'state', s.state)), '[]'::jsonb) from public.com_shares s join public.com_certs t on t.id = s.cert_id where s.receipt_id = r.id), 'free', r.amount - (select coalesce(sum(amount), 0) from public.com_shares where receipt_id = r.id and state <> 'refused'), 'review', case when r.state = 'review' or exists (select 1 from public.com_shares where receipt_id = r.id and state = 'review') then app.last_approval('com_receipt', r.id) end) order by r.received_on desc), '[]'::jsonb) from public.com_receipts r where r.contract_id = c.id) else '[]'::jsonb end,
    'securities', (select coalesce(jsonb_agg(app.security_brief(s) order by (s.state = 'closed'), least(s.due_on, s.expires_on)), '[]'::jsonb) from public.com_securities s where s.contract_id = c.id and app.can_read_com('com_security', s.id)),
    'sources', case when v_money then (select coalesce(jsonb_agg(to_jsonb(s) || jsonb_build_object('document', app.doc_brief(s.document_id), 'used', (select coalesce(jsonb_agg(jsonb_build_object('ref', coalesce(k.ref, v.ref), 'amount', a.amount)), '[]'::jsonb) from public.com_allocations a left join public.com_claims k on k.id = a.claim_id left join public.com_variations v on v.id = a.variation_id where a.source_id = s.id and a.released_at is null), 'free', app.com_supported(s.id, null)) order by s.ref), '[]'::jsonb) from public.com_sources s where s.project_id = c.project_id) else '[]'::jsonb end,
    'settlements', case when v_money then (select coalesce(jsonb_agg(to_jsonb(s) || jsonb_build_object('document', app.doc_brief(s.document_id), 'signed_document', app.doc_brief(s.signed_document_id), 'review', app.last_approval('com_settlement', s.id), 'facts', app.settlement_facts(s.id)) order by s.created_at desc), '[]'::jsonb) from public.com_settlements s where s.contract_id = c.id) else '[]'::jsonb end,
    'finals', case when v_money then (select coalesce(jsonb_agg(to_jsonb(f) || jsonb_build_object('document', app.doc_brief(f.document_id), 'review', app.last_approval('com_final', f.id)) order by f.created_at desc), '[]'::jsonb) from public.com_finals f where f.contract_id = c.id) else '[]'::jsonb end,
    'blockers', case when v_money then to_jsonb(app.contract_blockers(c.id)) else '[]'::jsonb end, 'review', app.last_approval('com_contract', c.id), 'history', app.com_history(array[c.id] || array(select id from public.com_amendments where contract_id = c.id) || array(select id from public.com_securities where contract_id = c.id) || array(select id from public.com_receipts where contract_id = c.id) || array(select id from public.com_settlements where contract_id = c.id) || array(select id from public.com_finals where contract_id = c.id)),
    'can', jsonb_build_object('edit', c.state in ('draft', 'returned') and (me ->> 'lead')::boolean, 'person', c.state <> 'closed' and ((me ->> 'lead')::boolean or (me ->> 'control')::boolean), 'term', c.state <> 'closed' and (me ->> 'lead')::boolean, 'clock', c.state in ('review', 'returned', 'verified') and ((me ->> 'lead')::boolean or (me ->> 'control')::boolean), 'amend', v_ok and (me ->> 'lead')::boolean, 'apply', v_ok and c.kind = 'client' and (me ->> 'accounts')::boolean, 'security', v_ok and ((me ->> 'accounts')::boolean or (me ->> 'owner')::boolean), 'settle', v_ok and (me ->> 'lead')::boolean, 'final', v_ok and c.kind = 'client' and ((me ->> 'accounts')::boolean or (me ->> 'owner')::boolean), 'close', v_ok and (me ->> 'lead')::boolean));
end $$;

create or replace function public.get_com_event(p_id uuid)
returns jsonb language plpgsql stable security definer set search_path = '' as $$
declare e public.com_events; m uuid := app.current_person_id(); me jsonb; v_lead boolean; v_money boolean; v_live boolean;
begin
  if not app.can_read_com('com_event', p_id) then return null; end if; select * into e from public.com_events where id = p_id; me := app.com_me(e.project_id); v_lead := (me ->> 'lead')::boolean; v_money := (me ->> 'money')::boolean; v_live := e.state = 'open';
  return jsonb_build_object('me', me, 'today', app.business_date(), 'event', to_jsonb(e) || app.event_brief(e) || jsonb_build_object('logged_by_name', app.person_name(e.logged_by), 'contract', (select ref || ' ' || title from public.com_contracts where id = e.contract_id), 'contract_open', app.can_read_com('com_contract', e.contract_id), 'package', (select code || ' ' || name from public.work_packages where id = e.package_id), 'line', (select code || ' ' || description from public.com_lines where id = e.line_id), 'mandate', (select name || ', ' || organization from public.com_mandates where id = e.mandate_id), 'same_as', (select jsonb_build_object('id', id, 'ref', ref, 'title', title) from public.com_events where id = e.duplicate_of)),
    'documents', (select coalesce(jsonb_agg(distinct app.doc_brief(l.document_id)), '[]'::jsonb) from public.document_links l where l.entity_type = 'com_event' and l.entity_id = e.id),
    'notes', (select coalesce(jsonb_agg(jsonb_build_object('id', n.id, 'kind', n.kind, 'happened_at', n.happened_at, 'source', n.source, 'body', n.body, 'author', app.person_name(n.author_id), 'entered_at', n.entered_at, 'document', app.doc_brief(n.document_id)) order by n.happened_at), '[]'::jsonb) from public.com_notes n where n.event_id = e.id),
    'parts', (select coalesce(jsonb_agg(jsonb_build_object('id', b.id, 'kind', b.kind, 'state', b.state, 'owner_id', b.owner_id, 'owner', app.person_name(b.owner_id), 'next_step', b.next_step, 'next_check_on', b.next_check_on, 'late', b.state = 'open' and b.next_check_on < app.business_date(), 'outcome', b.outcome, 'blockers', to_jsonb(app.branch_blockers(b.id)), 'variation_id', (select id from public.com_variations where branch_id = b.id), 'claim', (select jsonb_build_object('id', k.id, 'ref', k.ref, 'open', app.can_read_com('com_claim', k.id)) from public.com_claims k where k.branch_id = b.id)) order by b.created_at), '[]'::jsonb) from public.com_branches b where b.event_id = e.id),
    'clocks', (select coalesce(jsonb_agg(app.clock_brief(k) order by k.created_at), '[]'::jsonb) from public.com_clocks k where k.event_id = e.id), 'notices', (select coalesce(jsonb_agg(app.notice_brief(n) order by n.created_at), '[]'::jsonb) from public.com_notices n where n.event_id = e.id),
    'permits', (select coalesce(jsonb_agg(app.permit_brief(t, v_money) order by t.created_at), '[]'::jsonb) from public.com_permits t join public.com_variations v on v.id = t.variation_id where v.event_id = e.id),
    'against', case when v_money then (select coalesce(jsonb_agg(to_jsonb(k) || jsonb_build_object('document', app.doc_brief(k.document_id), 'currency', (select currency from public.com_contracts where id = k.contract_id)) order by k.created_at), '[]'::jsonb) from public.com_claims k where k.event_id = e.id and k.kind = 'against') else '[]'::jsonb end,
    'similar', case when v_lead and e.state in ('new', 'open') then (select coalesce(jsonb_agg(jsonb_build_object('id', x.id, 'ref', x.ref, 'title', x.title, 'location', x.location)), '[]'::jsonb) from public.com_events x where x.project_id = e.project_id and x.id <> e.id and x.state <> 'duplicate' and app.normalize(x.location) = app.normalize(e.location) and app.normalize(x.person) = app.normalize(e.person) and abs(extract(epoch from x.happened_at - e.happened_at)) < 172800) else '[]'::jsonb end,
    'history', app.com_history(array[e.id]), 'can', jsonb_build_object('add', true, 'review', e.state in ('new', 'open') and v_lead, 'join', e.state in ('new', 'open') and v_lead, 'part', v_live and v_lead, 'clock', v_live and e.contract_id is not null and (v_lead or (me ->> 'control')::boolean), 'notice', v_live and e.contract_id is not null and (v_lead or (me ->> 'control')::boolean), 'dispute', v_live and v_lead and e.disputed is null, 'against', v_live and v_lead, 'close', v_live and v_lead));
end $$;

create or replace function public.get_com_clock(p_id uuid)
returns jsonb language plpgsql stable security definer set search_path = '' as $$
declare k public.com_clocks; t public.com_terms; m uuid := app.current_person_id(); me jsonb; v_pr uuid; v_live boolean;
begin
  if not app.can_read_com('com_clock', p_id) then return null; end if; select * into k from public.com_clocks where id = p_id; select * into t from public.com_terms where id = k.term_id; select project_id into v_pr from public.com_contracts where id = k.contract_id; me := app.com_me(v_pr); v_live := k.state in ('unverified', 'running');
  return jsonb_build_object('me', me, 'clock', to_jsonb(k) || app.clock_brief(k) || jsonb_build_object('project_id', v_pr, 'contract', (select ref || ' ' || title from public.com_contracts where id = k.contract_id), 'verified_by_name', app.person_name(k.verified_by), 'backup', app.person_name(k.backup_id), 'document', app.doc_brief(k.document_id)), 'term', to_jsonb(t),
    'triggers', (select coalesce(jsonb_agg(jsonb_build_object('id', x.id, 'at', x.at, 'basis', x.basis, 'by', app.person_name(x.recorded_by), 'by_id', x.recorded_by, 'document', app.doc_brief(x.document_id), 'due', app.com_due(t, x.at), 'chosen', x.id = k.trigger_id) order by x.at), '[]'::jsonb) from public.com_triggers x where x.clock_id = k.id),
    'notices', (select coalesce(jsonb_agg(app.notice_brief(n) order by n.created_at), '[]'::jsonb) from public.com_notices n where n.clock_id = k.id), 'history', app.com_history(array[k.id]),
    'can', jsonb_build_object('trigger', v_live and (coalesce(m in (k.owner_id, k.backup_id), false) or (me ->> 'lead')::boolean or (me ->> 'control')::boolean), 'verify', v_live and (me ->> 'checker')::boolean, 'done', k.state = 'running' and (t.kind <> 'notice' or t.party = 'them') and (coalesce(m in (k.owner_id, k.backup_id), false) or (me ->> 'lead')::boolean), 'end', v_live and (me ->> 'checker')::boolean and k.created_by <> m, 'notice', v_live and t.kind = 'notice' and t.party = 'us' and ((me ->> 'lead')::boolean or (me ->> 'control')::boolean)));
end $$;

create or replace function public.get_com_notice(p_id uuid)
returns jsonb language plpgsql stable security definer set search_path = '' as $$
declare n public.com_notices; m uuid := app.current_person_id(); me jsonb; v_pr uuid; v_office boolean;
begin
  if not app.can_read_com('com_notice', p_id) then return null; end if; select * into n from public.com_notices where id = p_id; select project_id into v_pr from public.com_contracts where id = n.contract_id; me := app.com_me(v_pr); v_office := (me ->> 'lead')::boolean or (me ->> 'control')::boolean;
  return jsonb_build_object('me', me, 'notice', to_jsonb(n) || app.notice_brief(n) || jsonb_build_object('project_id', v_pr, 'document', app.doc_brief(n.document_id), 'signed_by_name', app.person_name(n.signed_by), 'created_by_name', app.person_name(n.created_by), 'contract', (select ref || ' ' || title from public.com_contracts where id = n.contract_id), 'event', (select ref || ' ' || title from public.com_events where id = n.event_id), 'clock', (select app.clock_brief(k) from public.com_clocks k where k.id = n.clock_id)), 'recipients', app.recipients_of(n.id, null), 'review', app.last_approval('com_notice', n.id), 'history', app.com_history(array[n.id]),
    'can', jsonb_build_object('edit', n.state in ('draft', 'returned') and v_office, 'submit', n.state = 'draft' and v_office, 'send', n.state in ('signed', 'served') and v_office, 'check', n.state = 'signed' and (me ->> 'checker')::boolean, 'cancel', n.state not in ('served', 'cancelled') and (me ->> 'lead')::boolean));
end $$;

create or replace function app.offer_full(f public.com_offers, p_money boolean)
returns jsonb language sql stable security definer set search_path = '' as $$
  select app.offer_brief(f, p_money) || case when not p_money and f.unit <> 'days' then '{}'::jsonb else jsonb_build_object('contents', f.contents, 'valid_until', f.valid_until, 'tax_percent', f.tax_percent, 'decision_note', f.decision_note, 'created_by_id', f.created_by, 'document', app.doc_brief(f.document_id), 'recipients', app.recipients_of(null, f.id), 'review', app.last_approval('com_offer', f.id),
      'lines', (select coalesce(jsonb_agg(jsonb_build_object('id', l.id, 'key', l.key, 'label', l.label, 'quantity', l.quantity, 'full', l.full_amount, 'concession', l.concession, 'offered', l.offered, 'accepted', l.accepted, 'rejected', l.rejected, 'withdrawn', l.withdrawn, 'contested', l.contested, 'undecided', l.offered - l.accepted - l.rejected - l.withdrawn) order by l.no), '[]'::jsonb) from public.com_offer_lines l where l.offer_id = f.id),
      'replies', (select coalesce(jsonb_agg(jsonb_build_object('id', y.id, 'ref', y.ref, 'kind', y.kind, 'reference', y.reference, 'received_at', y.received_at, 'summary', y.summary, 'conditions', y.conditions, 'state', y.state, 'decision_note', y.decision_note, 'person', (select name || ', ' || organization from public.com_mandates where id = y.mandate_id), 'document', app.doc_brief(y.document_id), 'review', case when y.state = 'review' then app.last_approval('com_reply', y.id) end) order by y.received_at desc), '[]'::jsonb) from public.com_replies y where y.offer_id = f.id)) end
$$;

create or replace function public.get_com_variation(p_id uuid)
returns jsonb language plpgsql stable security definer set search_path = '' as $$
declare v public.com_variations; c public.com_contracts; m uuid := app.current_person_id(); me jsonb; v_money boolean; v_inner boolean; v_live boolean; ms public.com_measures; w public.com_values; v_offers boolean;
begin
  if not app.can_read_com('com_variation', p_id) then return null; end if; select * into v from public.com_variations where id = p_id; select * into c from public.com_contracts where id = v.contract_id; me := app.com_me(c.project_id); v_money := (me ->> 'money')::boolean; v_inner := (me ->> 'inner')::boolean; v_offers := v_money or (me ->> 'control')::boolean;
  v_live := exists (select 1 from public.com_branches where id = v.branch_id and state = 'open') and c.state = 'verified'; select * into ms from public.com_measures where variation_id = v.id order by revision desc limit 1; select * into w from public.com_values where variation_id = v.id and state <> 'replaced' order by revision desc limit 1;
  return jsonb_build_object('me', me, 'today', app.business_date(), 'variation', to_jsonb(v) || jsonb_build_object('project_id', c.project_id, 'project', app.buy_project_name(c.project_id), 'contract', c.ref || ' ' || c.title, 'currency', c.currency, 'tax_basis', c.tax_basis, 'event', (select ref || ' ' || title from public.com_events where id = v.event_id), 'instruction', (select instruction from public.com_events where id = v.event_id), 'open', v_live),
    'measures', (select coalesce(jsonb_agg(to_jsonb(x) || jsonb_build_object('by', app.person_name(x.created_by), 'document', app.doc_brief(x.document_id), 'stale', x.state in ('review', 'checked') and app.measure_stale(x.id), 'review', case when x.id = ms.id then app.last_approval('com_measure', x.id) end, 'lines', (select coalesce(jsonb_agg(to_jsonb(l) || jsonb_build_object('replaces', (select code from public.com_lines where id = l.replaces_id)) order by l.code), '[]'::jsonb) from public.com_measure_lines l where l.measure_id = x.id)) order by x.revision desc), '[]'::jsonb) from public.com_measures x where x.variation_id = v.id),
    'values', case when v_money then (select coalesce(jsonb_agg(to_jsonb(x) - array['est_cost', 'est_note', 'est_by'] || jsonb_build_object('by', app.person_name(x.created_by), 'document', app.doc_brief(x.document_id), 'review', case when x.id = w.id then app.last_approval('com_value', x.id) end, 'lines', (select coalesce(jsonb_agg(to_jsonb(l) || jsonb_build_object('code', a.code, 'description', a.description, 'unit', a.unit, 'difference', a.difference, 'source_code', (select code from public.com_lines where id = l.source_line_id), 'owner', app.person_name(l.owner_id)) order by a.code), '[]'::jsonb) from public.com_value_lines l join public.com_measure_lines a on a.id = l.measure_line_id where l.value_id = x.id))
      || case when v_inner then jsonb_build_object('est_cost', x.est_cost, 'est_note', x.est_note, 'est_by', app.person_name(x.est_by)) else '{}'::jsonb end order by x.revision desc), '[]'::jsonb) from public.com_values x where x.variation_id = v.id) else '[]'::jsonb end,
    'concessions', case when v_inner then (select coalesce(jsonb_agg(to_jsonb(g) || jsonb_build_object('by', app.person_name(g.created_by), 'review', app.last_approval('com_concession', g.id), 'left', x.additions - x.omissions - g.amount, 'lines', (select coalesce(jsonb_agg(jsonb_build_object('code', a.code, 'amount', q.amount) order by a.code), '[]'::jsonb) from public.com_concession_lines q join public.com_value_lines l on l.id = q.value_line_id join public.com_measure_lines a on a.id = l.measure_line_id where q.concession_id = g.id)) order by g.created_at desc), '[]'::jsonb) from public.com_concessions g join public.com_values x on x.id = g.value_id where x.variation_id = v.id) else '[]'::jsonb end,
    -- the project owner needs the approved figure to put the package together, not its reasons
    'usable', case when v_offers then (select coalesce(jsonb_agg(jsonb_build_object('value', g.id, 'label', g.ref || ', ' || app.com_amount(g.amount, c.currency) || ', until ' || app.com_day(g.expires_on))), '[]'::jsonb) from public.com_concessions g where g.value_id = w.id and g.state = 'approved' and g.expires_on >= app.business_date()) else '[]'::jsonb end,
    'offers', (select coalesce(jsonb_agg(app.offer_full(f, v_offers) order by f.revision desc), '[]'::jsonb) from public.com_offers f where f.variation_id = v.id), 'permits', (select coalesce(jsonb_agg(app.permit_brief(t, v_money) || case when v_money and t.route = 'price_open' then jsonb_build_object('review', app.last_approval('com_permit', t.id)) else '{}'::jsonb end order by t.created_at desc), '[]'::jsonb) from public.com_permits t where t.variation_id = v.id),
    'accepted', (select coalesce(jsonb_agg(distinct q.key), '[]'::jsonb) from public.com_offer_lines q join public.com_offers f on f.id = q.offer_id where f.variation_id = v.id and q.accepted <> 0),
    'history', app.com_history(array[v.id] || array(select app.com_ids_of(v.event_id) except select v.event_id)), 'price_open', app.policy_bool('commercial.work_before_price', false),
    'can', jsonb_build_object('measure', v_live and (me ->> 'engineer')::boolean, 'value', v_live and ms.state = 'checked' and v_money and ((me ->> 'lead')::boolean or (me ->> 'engineer')::boolean or (me ->> 'accounts')::boolean), 'estimate', v_live and w.id is not null and ((me ->> 'finance')::boolean or (me ->> 'accounts')::boolean), 'concede', v_live and w.state = 'approved' and (me ->> 'finance')::boolean, 'submit', v_live and w.state = 'approved' and ((me ->> 'lead')::boolean or (me ->> 'control')::boolean), 'send', (me ->> 'lead')::boolean or (me ->> 'control')::boolean, 'reply', (me ->> 'lead')::boolean, 'permit', v_live and (me ->> 'lead')::boolean and ms.id is not null, 'source', v_live and (me ->> 'accounts')::boolean));
end $$;

create or replace function public.get_com_claim(p_id uuid)
returns jsonb language plpgsql stable security definer set search_path = '' as $$
declare k public.com_claims; c public.com_contracts; m uuid := app.current_person_id(); me jsonb; v_live boolean; v_money boolean;
begin
  if not app.can_read_com('com_claim', p_id) then return null; end if; select * into k from public.com_claims where id = p_id; select * into c from public.com_contracts where id = k.contract_id; me := app.com_me(c.project_id); v_money := (me ->> 'money')::boolean; v_live := k.state = 'open' and c.state = 'verified';
  return jsonb_build_object('me', me, 'today', app.business_date(), 'claim', to_jsonb(k) || jsonb_build_object('project_id', c.project_id, 'project', app.buy_project_name(c.project_id), 'contract', c.ref || ' ' || c.title, 'currency', c.currency, 'event', (select ref || ' ' || title from public.com_events where id = k.event_id), 'document', app.doc_brief(k.document_id)),
    'totals', case when k.kind = 'time' or v_money then (select jsonb_build_object('asked', coalesce(sum(sought), 0), 'accepted', coalesce(sum(accepted), 0), 'rejected', coalesce(sum(rejected), 0), 'withdrawn', coalesce(sum(withdrawn), 0), 'undecided', coalesce(sum(undecided), 0)) from app.com_offer_sums where subject_id = k.id) end,
    'assessments', (select coalesce(jsonb_agg(to_jsonb(a) || jsonb_build_object('by', app.person_name(a.created_by), 'document', app.doc_brief(a.document_id)) order by a.no desc), '[]'::jsonb) from public.com_assessments a where a.claim_id = k.id),
    'costs', case when v_money then (select coalesce(jsonb_agg(jsonb_build_object('source_id', s.id, 'ref', s.ref, 'what', s.what, 'group', s.cost_group, 'record_no', s.record_no, 'cost', s.amount, 'reduced', s.reduced, 'stage', s.stage, 'gross', l.amount, 'basis', l.basis, 'document', app.doc_brief(s.document_id), 'supported', least(l.amount, app.com_supported(s.id, k.id)), 'elsewhere', (select coalesce(jsonb_agg(jsonb_build_object('ref', coalesce(o.ref, v.ref), 'amount', a.amount)), '[]'::jsonb) from public.com_allocations a left join public.com_claims o on o.id = a.claim_id left join public.com_variations v on v.id = a.variation_id where a.source_id = s.id and a.released_at is null and a.claim_id is distinct from k.id)) order by s.ref), '[]'::jsonb) from public.com_cost_lines l join public.com_sources s on s.id = l.source_id where l.claim_id = k.id) else '[]'::jsonb end,
    'offers', (select coalesce(jsonb_agg(app.offer_full(f, v_money or (me ->> 'control')::boolean) order by f.revision desc), '[]'::jsonb) from public.com_offers f where f.claim_id = k.id), 'history', app.com_history(array[k.id] || array(select id from public.com_offers where claim_id = k.id)),
    'can', jsonb_build_object('assess', v_live and k.kind = 'time' and ((me ->> 'lead')::boolean or (me ->> 'engineer')::boolean), 'cost', v_live and k.kind = 'cost' and (me ->> 'accounts')::boolean, 'submit', v_live and k.kind <> 'against' and ((me ->> 'lead')::boolean or (me ->> 'control')::boolean or (k.kind = 'cost' and (me ->> 'accounts')::boolean)), 'send', (me ->> 'lead')::boolean or (me ->> 'control')::boolean, 'reply', (me ->> 'lead')::boolean, 'answer', v_live and k.kind = 'against' and (me ->> 'lead')::boolean, 'finish', v_live and k.kind = 'against' and (me ->> 'finance')::boolean and k.created_by <> m));
end $$;

create or replace function public.get_com_cert(p_id uuid)
returns jsonb language plpgsql stable security definer set search_path = '' as $$
declare t public.com_certs; c public.com_contracts; me jsonb; v_acc boolean;
begin
  if not app.can_read_com('com_cert', p_id) then return null; end if; select * into t from public.com_certs where id = p_id; select * into c from public.com_contracts where id = t.contract_id; me := app.com_me(c.project_id); v_acc := (me ->> 'accounts')::boolean and c.state = 'verified';
  return jsonb_build_object('me', me, 'today', app.business_date(), 'cert', to_jsonb(t) || app.cert_brief(t) || jsonb_build_object('project_id', c.project_id, 'document', app.doc_brief(t.document_id), 'certificate', app.doc_brief(t.certificate_document_id), 'invoice', app.doc_brief(t.invoice_document_id), 'certified_by', (select name || ', ' || organization from public.com_mandates where id = t.mandate_id)), 'position', app.com_position(c.id),
    'lines', (select coalesce(jsonb_agg(jsonb_build_object('code', l.code, 'description', l.description, 'unit', l.unit, 'quantity', x.quantity, 'amount', x.amount, 'prior', x.prior) order by l.code), '[]'::jsonb) from public.com_cert_lines x join public.com_lines l on l.id = x.line_id where x.cert_id = t.id),
    'received', (select coalesce(jsonb_agg(jsonb_build_object('ref', r.ref, 'bank_ref', r.bank_ref, 'received_on', r.received_on, 'amount', s.amount, 'state', case when r.state = 'reversed' then 'reversed' else s.state end) order by r.received_on), '[]'::jsonb) from public.com_shares s join public.com_receipts r on r.id = s.receipt_id where s.cert_id = t.id),
    'review', app.last_approval('com_cert', t.id), 'history', app.com_history(array[t.id]), 'can', jsonb_build_object('sent', t.state = 'ready' and v_acc, 'record', t.state = 'applied' and v_acc, 'invoice', t.state = 'certified' and t.invoice_no is null and t.net + t.tax_amount > 0 and v_acc, 'cancel', t.state in ('review', 'returned', 'ready', 'applied') and v_acc, 'receipt', t.state = 'certified' and app.com_cert_open(t.id) > 0 and v_acc));
end $$;

create or replace function public.com_page(p_type text, p_id uuid)
returns jsonb language plpgsql stable security definer set search_path = '' as $$
declare t text := p_type; i uuid := p_id; o uuid;
begin
  if app.current_person_id() is null then return null; end if;
  if t = 'com_reply' then select offer_id into i from public.com_replies where id = p_id; t := 'com_offer'; end if;
  if t = 'com_offer' then select coalesce(variation_id, claim_id), claim_id into i, o from public.com_offers where id = i; t := case when o is null then 'com_variation' else 'com_claim' end; end if;
  if t = 'com_concession' then select x.variation_id into i from public.com_concessions g join public.com_values x on x.id = g.value_id where g.id = p_id; t := 'com_variation'; end if;
  if t = 'com_measure' then select variation_id into i from public.com_measures where id = p_id; t := 'com_variation'; elsif t = 'com_value' then select variation_id into i from public.com_values where id = p_id; t := 'com_variation'; elsif t = 'com_permit' then select variation_id into i from public.com_permits where id = p_id; t := 'com_variation'; end if;
  if t = 'com_claim' and exists (select 1 from public.com_claims where id = i and kind = 'against') then select event_id into i from public.com_claims where id = i; t := 'com_event'; end if;
  if t = 'com_source' then select id into i from public.com_contracts where project_id = (select project_id from public.com_sources where id = p_id) and kind = 'client' limit 1; t := 'com_contract'; elsif t in ('com_amendment', 'com_term', 'com_receipt', 'com_security', 'com_settlement', 'com_final') then i := app.com_contract_of(t, p_id); t := 'com_contract'; end if;
  return case when app.can_read_com(t, i) then jsonb_build_object('type', t, 'id', i, 'from', p_type) end;
end $$;

create or replace function public.contract_choices(p_kind text, p_a uuid default null)
returns jsonb language plpgsql stable security definer set search_path = '' as $$
declare m uuid := app.current_person_id(); v_pr uuid := coalesce((select project_id from public.com_contracts where id = p_a), p_a);
begin
  if m is null then return '[]'::jsonb; end if;
  return coalesce(case p_kind
    when 'projects' then (select jsonb_agg(jsonb_build_object('value', id, 'label', ref || ' ' || name) order by ref) from public.projects where stage not in ('draft', 'intake', 'closed', 'unsuccessful') and (app.com_team(m, id) or app.person_works_on(m, id)))
    when 'owned' then (select jsonb_agg(jsonb_build_object('value', id, 'label', ref || ' ' || name) order by ref) from public.projects where stage not in ('draft', 'intake', 'pursuit', 'submitted', 'closed', 'unsuccessful') and (app.person_has_role(m, 'MGT') or app.person_manages_project(m, id)))
    else case when not (app.com_team(m, v_pr) or app.person_works_on(m, v_pr)) then null else case p_kind
      when 'contracts' then (select jsonb_agg(jsonb_build_object('value', id, 'label', ref || ' ' || title || ' (' || kind || ')') order by (kind <> 'client'), ref) from public.com_contracts where project_id = v_pr and state <> 'closed')
      when 'lines' then (select jsonb_agg(jsonb_build_object('value', id, 'label', code || ' ' || description || ' (' || unit || ')') order by code) from public.com_lines where contract_id = p_a)
      when 'packages' then (select jsonb_agg(jsonb_build_object('value', id, 'label', code || ' ' || name) order by code) from public.work_packages where project_id = v_pr and state <> 'cancelled')
      when 'activities' then (select jsonb_agg(jsonb_build_object('value', a.id, 'label', a.name) order by a.name) from public.activities a join public.work_packages w on w.id = a.package_id where w.project_id = v_pr)
      when 'terms' then (select jsonb_agg(jsonb_build_object('value', id, 'label', title || ' (clause ' || clause || ')') order by title) from public.com_terms where contract_id = p_a and state in ('review', 'verified') and interval_unit is not null)
      when 'mandates' then (select jsonb_agg(jsonb_build_object('value', id, 'label', name || ', ' || organization || ' (' || array_to_string(may, ', ') || ')') order by name) from public.com_mandates where contract_id = p_a and state in ('verified', 'ended'))
      when 'events' then (select jsonb_agg(jsonb_build_object('value', id, 'label', ref || ' ' || title) order by ref desc) from public.com_events where project_id = v_pr and state in ('new', 'open'))
      when 'renewals' then (select jsonb_agg(jsonb_build_object('value', id, 'label', ref || ' ' || title) order by ref) from public.renewals where kind in ('guarantee', 'insurance') and state <> 'ended' and (project_id is null or project_id = v_pr) and app.com_money(m, v_pr))
      when 'sources' then (select jsonb_agg(jsonb_build_object('value', id, 'label', what || ', ' || app.com_amount(amount, currency) || ' (' || ref || ')') order by ref) from public.com_sources where project_id = v_pr and app.com_money(m, v_pr))
      when 'certs' then (select jsonb_agg(jsonb_build_object('value', t.id, 'label', t.certificate_no || ', ' || app.com_amount(app.com_cert_open(t.id), c.currency) || ' open') order by t.no) from public.com_certs t join public.com_contracts c on c.id = t.contract_id where t.contract_id = p_a and t.state = 'certified' and app.com_cert_open(t.id) > 0 and app.com_money(m, v_pr))
      when 'open_lines' then (select jsonb_agg(jsonb_build_object('value', l.id, 'label', f.ref || ' ' || l.label || ', ' || case f.unit when 'days' then app.num_text(l.offered - l.accepted - l.withdrawn) || ' days' else app.com_amount(l.offered - l.accepted - l.withdrawn, f.currency) end) order by f.ref, l.no) from public.com_offer_lines l join public.com_offers f on f.id = l.offer_id where f.contract_id = p_a and app.com_live_offer(f.state) and l.offered - l.accepted - l.withdrawn <> 0 and app.com_money(m, v_pr))
      when 'budgets' then (select jsonb_agg(jsonb_build_object('value', id, 'label', ref || ' ' || name || ' (' || currency || ')') order by ref) from public.buy_budgets where project_id = v_pr and state = 'active')
    end end end, '[]'::jsonb);
end $$;

-- ---------------------------------------------------------------------------------------------
-- One project
-- ---------------------------------------------------------------------------------------------
create or replace function app.com_blockers(p_project uuid)
returns text[] language sql stable security definer set search_path = '' as $$
  select coalesce(array_agg(b), '{}') from (select unnest(app.contract_blockers(c.id)) b from public.com_contracts c where c.project_id = p_project union all select count(*) || ' contract events are not reviewed' from public.com_events where project_id = p_project and contract_id is null and state in ('new', 'open') having count(*) > 0) x
$$;
alter function app.op_project_request_close(uuid, jsonb) rename to op_project_request_close_buying;
create or replace function app.op_project_request_close(p_actor uuid, p jsonb)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare v text[] := app.com_blockers(app.j_uuid(p, 'project_id'));
begin
  if app.person_manages_project(p_actor, app.j_uuid(p, 'project_id')) and cardinality(v) > 0 then perform app.fail('policy_hold', 'The contract is not settled. ' || array_to_string(v[1:5], '. ') || case when cardinality(v) > 5 then '. And ' || cardinality(v) - 5 || ' more' else '' end || '.'); end if;
  return app.op_project_request_close_buying(p_actor, p);
end $$;

create or replace function public.get_project_contracts(p_project uuid)
returns jsonb language plpgsql stable security definer set search_path = '' as $$
declare pr public.projects; m uuid := app.current_person_id(); me jsonb; v_money boolean;
begin
  if m is null or not (app.com_team(m, p_project) or app.person_works_on(m, p_project)) then return null; end if; select * into pr from public.projects where id = p_project; if not found then return null; end if; me := app.com_me(pr.id); v_money := (me ->> 'money')::boolean;
  return jsonb_build_object('me', me, 'project', jsonb_build_object('id', pr.id, 'ref', pr.ref, 'name', pr.name, 'stage', pr.stage), 'contracts', (select coalesce(jsonb_agg(app.contract_brief(c, m) order by (c.kind <> 'client'), c.ref), '[]'::jsonb) from public.com_contracts c where c.project_id = pr.id and app.can_read_com('com_contract', c.id)),
    'events', (select coalesce(jsonb_agg(app.event_brief(e) order by (e.state in ('closed', 'duplicate')), e.happened_at desc), '[]'::jsonb) from public.com_events e where e.project_id = pr.id and app.can_read_com('com_event', e.id)), 'permits', (select coalesce(jsonb_agg(app.permit_brief(t, v_money) order by t.expires_on), '[]'::jsonb) from public.com_permits t join public.com_variations v on v.id = t.variation_id join public.com_contracts c on c.id = v.contract_id where c.project_id = pr.id and t.state = 'active'),
    'blockers', case when v_money then to_jsonb(app.com_blockers(pr.id)) else '[]'::jsonb end, 'can', jsonb_build_object('log', pr.stage not in ('draft', 'intake', 'closed', 'unsuccessful'), 'contract', (me ->> 'lead')::boolean and pr.stage not in ('draft', 'intake', 'pursuit', 'submitted', 'closed', 'unsuccessful')));
end $$;

-- ---------------------------------------------------------------------------------------------
-- Reports, home, search. The report counts events once and carries no amounts.
-- ---------------------------------------------------------------------------------------------
create or replace function app.contracts_report(p_project uuid, p_from timestamptz, p_cutoff timestamptz)
returns jsonb language sql stable security definer set search_path = '' as $$
  select jsonb_build_object('open_events', (select count(*) from public.com_events where project_id = p_project and logged_at <= p_cutoff and state in ('new', 'open')), 'open_parts', (select count(*) from public.com_branches b join public.com_events e on e.id = b.event_id where e.project_id = p_project and b.created_at <= p_cutoff and b.state = 'open'),
    'recorded', (select coalesce(jsonb_agg(jsonb_build_object('ref', ref, 'title', title, 'person', person, 'location', location, 'instruction', instruction, 'by', app.person_name(logged_by)) order by logged_at), '[]'::jsonb) from public.com_events where project_id = p_project and logged_at > p_from and logged_at <= p_cutoff),
    'deadlines', (select coalesce(jsonb_agg(app.clock_brief(k) - array['contract_id', 'event_id', 'project'] order by coalesce(k.due_at, k.earliest_at) nulls first), '[]'::jsonb) from public.com_clocks k join public.com_contracts c on c.id = k.contract_id where c.project_id = p_project and k.state in ('unverified', 'running') and k.created_at <= p_cutoff),
    'notices', (select coalesce(jsonb_agg(jsonb_build_object('ref', n.ref, 'title', n.title, 'state', n.state, 'waiting', (select count(*) from public.com_recipients where notice_id = n.id and required and verified_at is null)) order by n.created_at), '[]'::jsonb) from public.com_notices n join public.com_contracts c on c.id = n.contract_id where c.project_id = p_project and n.created_at <= p_cutoff and n.state not in ('served', 'cancelled')),
    'work', (select coalesce(jsonb_agg(app.permit_brief(t, false) - array['project', 'risk', 'end_note'] order by t.expires_on), '[]'::jsonb) from public.com_permits t join public.com_variations v on v.id = t.variation_id join public.com_contracts c on c.id = v.contract_id where c.project_id = p_project and t.state = 'active'))
$$;
alter function app.build_project_report(uuid, date, timestamptz) rename to build_project_report_buying;
create or replace function app.build_project_report(p_project uuid, p_date date, p_cutoff timestamptz)
returns jsonb language sql stable security definer set search_path = '' as $$ select app.build_project_report_buying(p_project, p_date, p_cutoff) || jsonb_build_object('contracts', app.contracts_report(p_project, p_cutoff - interval '1 day', p_cutoff)) $$;

alter function public.my_work() set schema app;
alter function app.my_work() rename to my_work_buying;
create or replace function public.my_work()
returns jsonb language plpgsql stable security definer set search_path = '' as $$
declare v jsonb := app.my_work_buying(); m uuid := app.current_person_id(); v_more jsonb; v_today date := app.business_date();
begin
  if m is null then return v; end if;
  select coalesce(jsonb_agg(x), '[]'::jsonb) into v_more from (
    select jsonb_build_object('rank', case when e.urgent is null then 10 else 3 end, 'type', 'com_event', 'id', e.id, 'ref', e.ref, 'title', e.title, 'action', 'Review an instruction or delay', 'since', e.logged_at) x from public.com_events e where e.state = 'new' and e.owner_id = m
    union all select jsonb_build_object('rank', 2, 'type', 'com_clock', 'id', k.id, 'ref', k.ref, 'title', t.title, 'action', 'Verify a contract deadline', 'due_at', k.earliest_at) from public.com_clocks k join public.com_terms t on t.id = k.term_id join public.com_contracts c on c.id = k.contract_id where (k.state = 'unverified' or (k.state = 'running' and k.recheck is not null)) and app.com_checker(m, c.project_id) and exists (select 1 from public.com_triggers where clock_id = k.id and recorded_by <> m)
    union all select jsonb_build_object('rank', case when coalesce(k.due_at, k.earliest_at) < now() then 1 when coalesce(k.due_at, k.earliest_at) - make_interval(days => t.lead_days) < now() then 4 else 23 end, 'type', 'com_clock', 'id', k.id, 'ref', k.ref, 'title', t.title, 'action', case when coalesce(k.due_at, k.earliest_at) < now() then 'A contract deadline passed' when not exists (select 1 from public.com_triggers where clock_id = k.id) then 'Record when the time started' else 'Meet a contract deadline' end, 'due_at', coalesce(k.due_at, k.earliest_at)) from public.com_clocks k join public.com_terms t on t.id = k.term_id where k.state in ('unverified', 'running') and k.owner_id = m
    union all select jsonb_build_object('rank', case when b.next_check_on < v_today then 9 else 21 end, 'type', 'com_event', 'id', e.id, 'ref', e.ref, 'title', e.title, 'action', b.next_step, 'due_at', b.next_check_on) from public.com_branches b join public.com_events e on e.id = b.event_id where b.state = 'open' and b.owner_id = m and b.next_check_on <= v_today + 7
    union all select jsonb_build_object('rank', 5, 'type', 'com_notice', 'id', n.id, 'ref', n.ref, 'title', n.title, 'action', case n.state when 'signed' then 'Send the notice and record the proof' when 'returned' then 'Correct a notice' else 'Finish a notice' end, 'since', n.updated_at) from public.com_notices n where n.state in ('draft', 'returned', 'signed') and n.created_by = m
    union all select jsonb_build_object('rank', 6, 'type', 'com_notice', 'id', n.id, 'ref', n.ref, 'title', r.name || ', ' || n.title, 'action', 'Check a proof of service', 'since', n.signed_at) from public.com_recipients r join public.com_notices n on n.id = r.notice_id join public.com_contracts c on c.id = n.contract_id, lateral (select (app.recipient_proof(r)).*) d where n.state = 'signed' and r.verified_at is null and d.id is not null and d.sent_by <> m and app.com_checker(m, c.project_id)
    union all select jsonb_build_object('rank', case when f.state = 'signed' then 7 when f.respond_by < v_today then 9 else 25 end, 'type', 'com_offer', 'id', f.id, 'ref', f.ref, 'title', f.contents, 'action', case f.state when 'signed' then 'Send the submission' when 'returned' then 'Correct a submission' else 'Follow the answer of the client' end, 'due_at', case when f.state = 'sent' then f.respond_by end) from public.com_offers f where (f.state in ('returned', 'signed') and f.created_by = m) or (f.state = 'sent' and f.owner_id = m)
    union all select jsonb_build_object('rank', 13, 'type', 'com_variation', 'id', w.variation_id, 'ref', v.ref, 'title', a.code || ' ' || a.description, 'action', 'Find a missing rate', 'since', w.created_at) from public.com_value_lines l join public.com_values w on w.id = l.value_id join public.com_variations v on v.id = w.variation_id join public.com_measure_lines a on a.id = l.measure_line_id where w.state = 'open' and l.rate is null and l.owner_id = m
    union all select jsonb_build_object('rank', case when t.due_on < v_today then 8 else 18 end, 'type', 'com_cert', 'id', t.id, 'ref', t.ref, 'title', c.title || ', ' || t.period, 'action', case when t.state = 'ready' then 'Send the payment application' when t.state = 'returned' then 'Correct a payment application' when t.state = 'applied' then 'Get the certificate' when t.invoice_no is null then 'Send the invoice' else 'Collect a client payment' end, 'due_at', t.due_on) from public.com_certs t join public.com_contracts c on c.id = t.contract_id where (t.state in ('returned', 'ready', 'applied') or app.com_cert_open(t.id) > 0) and app.stock_role(m, 'ACC', c.project_id)
    union all select jsonb_build_object('rank', case when s.review_reason is not null or least(s.due_on, s.expires_on) < v_today then 7 else 20 end, 'type', 'com_security', 'id', s.id, 'ref', s.ref, 'title', s.title, 'action', case when s.state = 'returned' then 'Correct a guarantee or duty' when s.review_reason is not null then 'Check it against the new project dates' else 'Act on a guarantee, retention or duty' end, 'due_at', least(s.due_on, s.expires_on)) from public.com_securities s where s.owner_id = m and s.renewal_id is null and (s.state = 'returned' or (s.state = 'live' and (s.review_reason is not null or least(s.due_on, s.expires_on) <= v_today + app.policy_int('commercial.security_days', 30))))) z;
  return v || jsonb_build_object('next', (select coalesce(jsonb_agg(x order by (x ->> 'rank')::int, x ->> 'due_at' nulls last), '[]'::jsonb) from (select y x from jsonb_array_elements(v -> 'next') y union all select y || '{"kind": "contracts"}'::jsonb || case when (y ->> 'due_at')::timestamptz < case when length(y ->> 'due_at') = 10 then v_today::timestamptz else now() end then '{"overdue": true}'::jsonb else '{}'::jsonb end from jsonb_array_elements(v_more) y) z));
end $$;

alter function public.search(text) set schema app;
alter function app.search(text) rename to search_buying;
create or replace function public.search(p_q text)
returns jsonb language plpgsql stable security definer set search_path = '' as $$
declare v jsonb := app.search_buying(p_q); m uuid := app.current_person_id(); l text := '%' || replace(replace(btrim(coalesce(p_q, '')), '%', ''), '_', '') || '%';
begin
  return v || jsonb_build_object('contracts', case when m is null or length(btrim(coalesce(p_q, ''))) < 2 then '[]'::jsonb else (select coalesce(jsonb_agg(jsonb_build_object('type', z.t, 'id', z.id, 'ref', z.ref, 'title', z.title, 'state', z.state)), '[]'::jsonb) from (
    select 'com_contract' t, c.id, c.ref, c.title, c.state from public.com_contracts c where c.ref ilike l or c.title ilike l or c.number ilike l or c.counterparty ilike l
    union all select 'com_event', e.id, e.ref, e.title, e.state from public.com_events e where e.ref ilike l or e.title ilike l or e.request ilike l or e.location ilike l
    union all select 'com_notice', n.id, n.ref, n.title, n.state from public.com_notices n where n.ref ilike l or n.title ilike l
    union all select 'com_variation', x.id, x.ref, x.title, null from public.com_variations x where x.ref ilike l or x.title ilike l
    union all select 'com_claim', k.id, k.ref, k.title, k.state from public.com_claims k where k.ref ilike l or k.title ilike l
    union all select 'com_offer', f.id, f.ref, f.contents, f.state from public.com_offers f where f.ref ilike l
    union all select 'com_concession', g.id, g.ref, 'Concession', g.state from public.com_concessions g where g.ref ilike l or g.rationale ilike l
    union all select 'com_cert', t.id, t.ref, coalesce(t.certificate_no, t.period), t.state from public.com_certs t where t.ref ilike l or t.certificate_no ilike l or t.invoice_no ilike l
    union all select 'com_receipt', r.id, r.ref, r.payer, r.state from public.com_receipts r where r.ref ilike l or r.bank_ref ilike l
    union all select 'com_security', s.id, s.ref, s.title, s.state from public.com_securities s where s.ref ilike l or s.title ilike l or s.number ilike l) z where app.can_read_com(z.t, z.id)) end);
end $$;

-- Contract totals against their sources. Empty when everything agrees.
create or replace function app.commercial_integrity()
returns table (what text, id uuid, expected numeric, found numeric) language sql stable security definer set search_path = '' as $$
  select 'accepted', l.id, l.accepted, p.x from public.com_offer_lines l join public.com_offers f on f.id = l.offer_id, lateral (select coalesce(sum(case when f.unit = 'days' then days else amount end), 0) x from public.com_postings where part = l.id::text) p where l.accepted <> p.x
  union all select 'source', s.id, s.amount - s.reduced, a.x from public.com_sources s, lateral (select coalesce(sum(amount), 0) x from public.com_allocations where source_id = s.id and released_at is null) a where a.x > s.amount - s.reduced
  union all select 'receipt', r.id, r.amount, a.x from public.com_receipts r, lateral (select coalesce(sum(amount), 0) x from public.com_shares where receipt_id = r.id and state <> 'refused') a where a.x > r.amount
$$;

-- ---------------------------------------------------------------------------------------------
-- Settings and catalogue
-- ---------------------------------------------------------------------------------------------
insert into public.policy_settings (key, value, description, status, source_ref) values
  ('commercial.work_before_price', 'false', 'Allow changed work to start before the client agreed the price, within a cost limit approved by finance and management. Off until management approves the rule.', 'open', 'Vol 11 CM10'),
  ('commercial.security_days', '30', 'Days before a guarantee, retention or service date when its owner is reminded.', 'proposed', 'Vol 11 CM14');
insert into public.actions (code, title, matrix, initiator, decision, control, maker_may_decide, implemented, source_ref) values
  ('CM01', 'Verify contract record', 'contracts', 'PM', 'TEC + FIN', 'Compare with the signed paper. The signed amount and dates are never overwritten.', false, true, 'Vol 11 CM01'),
  ('CM02', 'Verify obligation', 'contracts', 'PM', 'TEC / FIN', 'Cite clause and page. State when the time starts, the calendar and the proof needed.', false, true, 'Vol 11 CM02'),
  ('CM05', 'Check measurement', 'contracts', 'ENG', 'REV', 'Compare with the quantities approved before this change.', false, true, 'Vol 11 CM05'),
  ('CM06', 'Approve value', 'contracts', 'PM / ENG', 'TEC + FIN', 'An unknown rate is not zero. An omission is a credit.', false, true, 'Vol 11 CM06'),
  ('CM07', 'Confirm concession', 'contracts', 'FIN', 'MGT', 'State the lines, reason, limit, last day and the effect on the expected cost.', false, true, 'Vol 11 CM07'),
  ('CM09', 'Check client answer', 'contracts', 'PM', 'TEC + FIN', 'Check the person, the exact revision, each line and all conditions.', false, true, 'Vol 11 CM09'),
  ('CM10', 'Work before price', 'contracts', 'PM', 'FIN + MGT', 'Only named lines, places, cost limit and last day.', false, true, 'Vol 11 CM10'),
  ('CM13', 'Application and certificate', 'contracts', 'ACC', 'PM, then FIN', 'Cumulative certificates count the difference. Deductions keep their own names.', false, true, 'Vol 11 CM13'),
  ('CM14', 'Verify security', 'contracts', 'ACC / PM', 'FIN / TEC', 'A sent application is not a payment. A project date does not change a guarantee.', false, true, 'Vol 11 CM14'),
  ('CM15', 'Settle', 'contracts', 'PM', 'MGT, SIGN, then TEC + FIN', 'State what is included and what stays open.', false, true, 'Vol 11 CM15'),
  ('CM16', 'Final account', 'contracts', 'ACC / PM', 'TEC + FIN', 'Reconcile contract, changes, certificates, money, retention and suppliers.', false, true, 'Vol 11 CM16');
update public.actions set implemented = true where code in ('E06', 'E07', 'E08', 'A09', 'F12');
update public.form_definitions set entry_mode = 'native', native_path = '/contracts' where id in ('C01', 'C02', 'C03', 'C04', 'C05', 'C06', 'E06', 'E07', 'E08', 'F12', 'L07', 'L09', 'A09');

-- ---------------------------------------------------------------------------------------------
-- Row level security and privileges, as for purchases
-- ---------------------------------------------------------------------------------------------
revoke all on app.com_offer_sums from public, anon, authenticated, service_role;
do $$
declare t text; f record;
begin
  for t in select tablename from pg_tables where schemaname = 'public' and tablename like 'com\_%' loop
    execute format('alter table public.%I enable row level security', t); execute format('revoke all on public.%I from public, anon, authenticated, service_role', t); execute format('grant select on public.%I to service_role', t);
  end loop;
  for f in select p.oid::regprocedure as sig from pg_proc p join pg_namespace n on n.oid = p.pronamespace where n.nspname in ('app', 'public')
              and (p.proacl is null or exists (select 1 from aclexplode(p.proacl) a where a.grantee = 0) or (n.nspname = 'app' and p.proname like '%\_buying')) loop
    execute 'revoke all on function ' || f.sig || ' from public, anon, authenticated, service_role';
  end loop;
  for f in select p.oid::regprocedure as sig from pg_proc p join pg_namespace n on n.oid = p.pronamespace where n.nspname = 'public' and p.proname in ('contracts_overview', 'contract_choices', 'com_page', 'get_com_contract', 'get_com_event', 'get_com_clock', 'get_com_notice', 'get_com_variation', 'get_com_claim', 'get_com_cert', 'get_project_contracts', 'my_work', 'search') loop
    execute 'grant execute on function ' || f.sig || ' to authenticated';
  end loop;
end $$;
