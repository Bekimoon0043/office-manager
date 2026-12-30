-- Volume 06, part 4: decisions, separation of duties, timers, access rules, screens' reads.

-- ---------------------------------------------------------------------------------------------
-- What a decision does
-- ---------------------------------------------------------------------------------------------
create or replace function app.buy_decide(r public.approval_requests, p_actor uuid, p_outcome text, p_reason text)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare
  v_ok boolean := p_outcome = 'approve'; n public.buy_needs; q public.buy_requests; i public.buy_instructions; z public.buy_rounds; f public.buy_offers; o public.buy_orders; c public.buy_changes; s public.buy_inspections; h public.buy_charges; v public.buy_invoices;
  y public.buy_payments; a public.buy_advances; d public.buy_credits; k public.buy_cases; e public.buy_payees; v_text text; x record;
begin
  case r.subject_type
    when 'buy_payee' then
      if v_ok then
        select * into e from public.buy_payees where id = r.subject_id;
        update public.buy_payees set state = 'replaced' where supplier_id = e.supplier_id and state = 'verified';
        update public.buy_suppliers set payee_hold = null where id = e.supplier_id;
      end if;
      update public.buy_payees set state = case when v_ok then 'verified' else 'refused' end, decided_at = now() where id = r.subject_id returning * into e;
      perform app.log_event(p_actor, 'F13', 'buy_supplier', e.supplier_id, r.subject_ref, null, 'review', e.state, e.version, p_reason);
      if v_ok then for x in select id, ref, created_by from public.buy_payments where supplier_id = e.supplier_id and state = 'held' loop
        perform app.notify(x.created_by, 'action', 'A payment can be asked for again', 'The payment details were verified', 'buy_payment', x.id, x.ref, 'renew', 'buy-renew:' || x.id::text || ':' || e.id::text); end loop; end if;
    when 'buy_need' then
      select * into n from public.buy_needs where id = r.subject_id for update; select * into q from public.buy_requests where id = n.request_id;
      if v_ok then perform app.need_cleared(n.id, p_actor);
      else
        update public.buy_needs set state = 'returned', decision_note = p_reason where id = n.id;
        perform app.notify(q.requester_id, 'action', 'Correct a line of your request', n.description || ': ' || p_reason, 'buy_request', q.id, q.ref, 'correct', 'buy-correct:' || r.id::text);
      end if;
      update public.buy_needs set decision_note = p_reason where id = n.id;
      perform app.log_event(p_actor, 'F02', 'buy_need', n.id, n.ref, n.project_id, 'review', case when v_ok then 'cleared' else 'returned' end, n.version, p_reason);
    when 'buy_instruction' then
      select * into i from public.buy_instructions where id = r.subject_id; select * into z from public.buy_rounds where id = i.round_id;
      if v_ok then perform app.instruction_approve(i.id, p_actor); else update public.buy_instructions set state = 'returned', decided_at = now() where id = i.id; end if;
      perform app.log_event(p_actor, 'F03', 'buy_round', z.id, z.ref, z.project_id, null, case when v_ok then 'open' else 'returned' end, i.version, p_reason);
    when 'buy_offer' then
      select * into f from public.buy_offers where id = r.subject_id; select * into z from public.buy_rounds where id = f.round_id;
      update public.buy_offer_lines set tech_state = case when v_ok then tech_proposed else 'pending' end, tech_note = case when v_ok then tech_note else p_reason end, decided_by = p_actor, decided_at = now() where offer_id = f.id and tech_state = 'review';
      select * into i from public.buy_instructions where id = z.instruction_id;
      if v_ok then perform app.notify(i.accountant_id, 'info', 'The technical check of an offer is done', app.buy_supplier_name(f.supplier_id) || ', ' || z.title, 'buy_round', z.id, z.ref, 'assessed', 'buy-assessed:' || r.id::text); end if;
      perform app.log_event(p_actor, 'F05', 'buy_round', z.id, z.ref, z.project_id, null, null, f.revision_no, p_reason, jsonb_build_object('offer', f.ref, 'supplier', app.buy_supplier_name(f.supplier_id), 'outcome', p_outcome));
    when 'buy_order' then
      if r.action_code = 'F11' then
        if v_ok then perform app.order_finish(r.subject_id, p_actor); end if; return jsonb_build_object('order_id', r.subject_id);
      end if;
      if v_ok then return app.order_approve(r.subject_id, p_actor); end if;
      update public.buy_orders set state = 'returned', hold_reason = p_reason where id = r.subject_id returning * into o;
      perform app.log_event(p_actor, 'F06', 'buy_order', o.id, o.ref, o.project_id, 'review', 'returned', o.version, p_reason);
    when 'buy_change' then
      if v_ok then return app.change_apply(r.subject_id, p_actor); end if;
      update public.buy_changes set state = 'refused', decided_at = now() where id = r.subject_id returning * into c; select * into o from public.buy_orders where id = c.order_id;
      perform app.log_event(p_actor, case c.kind when 'cancel' then 'PR10' else 'PR09' end, 'buy_order', o.id, o.po_no, o.project_id, null, 'refused', o.version, p_reason, jsonb_build_object('change', c.ref));
    when 'buy_inspection' then
      update public.buy_inspections set state = case when v_ok then 'approved' else 'returned' end, decided_at = now() where id = r.subject_id returning * into s; select * into o from public.buy_orders where id = s.order_id;
      if v_ok and s.order_version <> o.version then perform app.fail('stale_version', 'The order changed after this inspection. Inspect against the current order.'); end if;
      perform app.notify(coalesce(o.coordinator_id, o.buyer_id), 'info', case when v_ok then 'A factory inspection was accepted' else 'A factory inspection was returned' end, s.lot, 'buy_order', o.id, o.po_no, 'factory', 'buy-factory:' || r.id::text);
      perform app.log_event(p_actor, 'PR13', 'buy_order', o.id, o.po_no, o.project_id, null, s.state, o.version, p_reason, jsonb_build_object('inspection', s.ref, 'passed', s.passed, 'failed', s.failed));
    when 'buy_charge' then
      if v_ok then perform app.charge_approve(r.subject_id, p_actor); else update public.buy_charges set state = 'returned', decided_at = now() where id = r.subject_id; end if;
      select * into h from public.buy_charges where id = r.subject_id;
      perform app.log_event(p_actor, 'F06.CHARGE', 'buy_shipment', h.shipment_id, h.ref, r.project_id, 'review', h.state, null, p_reason, jsonb_build_object('charge', h.kind, 'stage', h.stage));
    when 'buy_invoice' then
      if v_ok then perform app.invoice_matched(r.subject_id, p_actor); else update public.buy_invoices set state = case when matched_amount > 0 then 'matched' else 'registered' end, note = p_reason where id = r.subject_id; end if;
      select * into v from public.buy_invoices where id = r.subject_id;
      perform app.log_event(p_actor, 'F11.MATCH', case when v.order_id is null then 'buy_shipment' else 'buy_order' end, coalesce(v.order_id, (select shipment_id from public.buy_charges where id = v.charge_id)), v.ref, r.project_id, 'review', v.state, null, p_reason);
    when 'buy_payment' then
      select * into y from public.buy_payments where id = r.subject_id;
      perform 1 from public.buy_orders where id = y.order_id for update; perform 1 from public.buy_suppliers where id = y.supplier_id for update; select * into y from public.buy_payments where id = r.subject_id for update;
      select * into a from public.buy_advances where id = y.advance_id for update;
      if r.action_code = 'F08' then
        if v_ok then
          -- the amount, the order version and the bank details are checked again at the moment of approval
          if y.order_version is distinct from (select version from public.buy_orders where id = y.order_id) then perform app.fail('stale_version', 'The order changed after this payment was asked for.'); end if;
          v_text := app.payment_issue(y.id); if v_text is not null then perform app.fail('policy_hold', v_text); end if;
          update public.buy_payments set state = 'approved' where id = y.id;
          if a.id is not null then
            update public.buy_advances set state = 'approved' where id = a.id;
            if a.budget_id is not null then insert into public.buy_postings (budget_id, kind, amount, source_type, source_id, reason, actor_id) values (a.budget_id, 'commit', a.amount, 'buy_advance', a.id, 'Advance ' || a.ref || ' approved', p_actor); end if;
          end if;
          for x in select app.people_with_role('ACC', y.project_id) id loop perform app.notify(x.id, 'action', 'A payment is approved', 'Pay it in the bank, then record the bank reference', 'buy_payment', y.id, y.ref, 'record', 'buy-record:' || r.id::text || ':' || x.id::text); end loop;
        else
          update public.buy_payments set state = case when p_outcome = 'refuse' then 'cancelled' else 'returned' end, hold_reason = p_reason where id = y.id;
          if a.id is not null and p_outcome = 'refuse' then update public.buy_advances set state = 'refused' where id = a.id; end if;
        end if;
      else
        if v_ok then
          update public.buy_payments set state = 'paid', hold_reason = null where id = y.id;
          if y.invoice_id is not null then insert into public.buy_applications (invoice_id, payment_id, amount, created_by) values (y.invoice_id, y.id, y.amount, p_actor); end if;
          if a.id is not null then
            update public.buy_advances set state = 'open' where id = a.id;
            perform app.notify(a.holder_id, 'action', 'You received an advance', 'Settle it by ' || to_char(a.settle_by, 'DD Mon YYYY'), 'buy_payment', y.id, a.ref, 'settle', 'buy-settle:' || a.id::text, app.report_cutoff(a.settle_by));
            perform app.set_timer('buy_advance', a.id, 'settle', 'remind', ((a.settle_by - 1)::timestamp + interval '8 hours') at time zone 'Africa/Addis_Ababa'); perform app.set_timer('buy_advance', a.id, 'settle', 'overdue', app.buy_evening(a.settle_by));
          end if;
        else update public.buy_payments set state = 'unclear', hold_reason = p_reason where id = y.id; end if;
      end if;
      perform app.log_event(p_actor, r.action_code, 'buy_payment', y.id, y.ref, y.project_id, y.state, (select state from public.buy_payments where id = y.id), null, p_reason);
    when 'buy_credit' then
      update public.buy_credits set state = case when v_ok then 'verified' else 'refused' end where id = r.subject_id returning * into d; select * into o from public.buy_orders where id = d.order_id for update;
      if v_ok then
        if d.kind = 'refund' and (app.order_money(o.id) ->> 'left_to_pay')::numeric > greatest(o.total - (select coalesce(sum(amount), 0) from public.buy_credits where order_id = o.id and kind = 'credit' and state = 'verified'), 0) then perform app.fail('policy_hold', 'More would be returned than was paid.'); end if;
        if d.kind = 'credit' then
          perform app.order_commit(o.id, p_actor, 'buy_credit', d.id, 'Supplier credit ' || d.reference);
          insert into public.buy_postings (budget_id, kind, amount, order_id, source_type, source_id, reason, actor_id) select budget_id, 'recognise', sum(amount) filter (where kind = 'commit') - sum(amount) filter (where kind = 'recognise'), o.id, 'buy_credit', d.id, 'Supplier credit ' || d.reference, p_actor
            from public.buy_postings where order_id = o.id group by budget_id having sum(amount) filter (where kind = 'recognise') > coalesce(sum(amount) filter (where kind = 'commit'), 0);
          perform app.payment_recheck(o.id, p_actor, 'A supplier credit changed what is owed.');
          perform app.order_recover(o.id, p_actor);
        end if;
      end if;
      perform app.log_event(p_actor, 'F09.CREDIT', 'buy_order', o.id, o.po_no, o.project_id, 'review', d.state, null, p_reason, jsonb_build_object('kind', d.kind, 'reference', d.reference));
    when 'buy_case' then
      update public.buy_cases set state = case when v_ok then 'agreed' else 'open' end where id = r.subject_id returning * into k;
      perform app.notify(k.owner_id, 'action', case when v_ok then 'The settlement was agreed' else 'The settlement was not agreed' end, k.title, 'buy_case', k.id, k.ref, 'settle', 'buy-case-decided:' || r.id::text);
      perform app.log_event(p_actor, 'PR18', 'buy_case', k.id, k.ref, r.project_id, 'review', k.state, null, p_reason);
  end case;
  return jsonb_build_object('id', r.subject_id);
end $$;

-- Money held by a supplier without goods or credit against it always has one named owner.
create or replace function app.order_recover(p_order uuid, p_actor uuid)
returns void language plpgsql security definer set search_path = '' as $$
declare o public.buy_orders; m jsonb := app.order_money(p_order); v numeric := (app.order_money(p_order) ->> 'supplier_owes')::numeric;
begin
  select * into o from public.buy_orders where id = p_order;
  if v <= 0 or exists (select 1 from public.buy_cases where order_id = o.id and kind = 'recovery' and state <> 'closed') then return; end if;
  perform app.buy_open_case(p_actor, o.id, null, 'recovery', 'Recover the money still held by ' || app.buy_supplier_name(o.supplier_id), null, v, coalesce((select x from app.people_with_role('ACC', o.project_id) x order by (x = o.created_by) desc limit 1), o.created_by), null);
end $$;

alter function app.apply_approval(uuid, uuid) rename to apply_approval_stock;
create or replace function app.apply_approval(p_request uuid, p_actor uuid)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare r public.approval_requests; g text;
begin
  select * into r from public.approval_requests where id = p_request;
  if r.subject_type not like 'buy\_%' then return app.apply_approval_stock(p_request, p_actor); end if;
  select reason into g from public.approval_gates where request_id = r.id and decided_by = p_actor order by decided_at desc limit 1;
  return app.buy_decide(r, p_actor, 'approve', g);
end $$;

alter function app.apply_rejection(uuid, uuid, text, text, jsonb) rename to apply_rejection_stock;
create or replace function app.apply_rejection(p_request uuid, p_actor uuid, p_outcome text, p_reason text, p_extra jsonb)
returns void language plpgsql security definer set search_path = '' as $$
declare r public.approval_requests;
begin
  select * into r from public.approval_requests where id = p_request;
  if r.subject_type like 'buy\_%' then perform app.buy_decide(r, p_actor, p_outcome, p_reason); else perform app.apply_rejection_stock(p_request, p_actor, p_outcome, p_reason, p_extra); end if;
end $$;

-- ---------------------------------------------------------------------------------------------
-- One purchase, two different people for the technical and the financial side
-- ---------------------------------------------------------------------------------------------
create or replace function app.buy_order_of(p_type text, p_id uuid)
returns uuid language sql stable security definer set search_path = '' as $$
  select case p_type when 'buy_order' then p_id when 'buy_change' then (select order_id from public.buy_changes where id = p_id) when 'buy_inspection' then (select order_id from public.buy_inspections where id = p_id) when 'buy_invoice' then (select order_id from public.buy_invoices where id = p_id)
      when 'buy_payment' then (select order_id from public.buy_payments where id = p_id) when 'buy_credit' then (select order_id from public.buy_credits where id = p_id) when 'buy_case' then (select order_id from public.buy_cases where id = p_id)
      when 'buy_settlement' then (select coalesce(s.order_id, a.order_id) from public.buy_settlements s left join public.buy_advances a on a.id = s.advance_id where s.id = p_id) when 'buy_advance' then (select order_id from public.buy_advances where id = p_id) end
$$;

create or replace function app.buy_rounds_of(p_type text, p_id uuid)
returns setof uuid language sql stable security definer set search_path = '' as $$
  select round_id from public.buy_round_lines where p_type = 'buy_need' and need_id = p_id
  union select round_id from public.buy_instructions where p_type = 'buy_instruction' and id = p_id
  union select round_id from public.buy_offers where p_type = 'buy_offer' and id = p_id
  union select o.round_id from public.buy_orders o where o.id = app.buy_order_of(p_type, p_id)
  union select o.round_id from public.buy_charges c join public.buy_lots b on b.shipment_id = c.shipment_id join public.buy_order_lines l on l.id = b.line_id join public.buy_orders o on o.id = l.order_id where p_type = 'buy_charge' and c.id = p_id
$$;

create or replace function app.buy_other_side(p_type text, p_id uuid, p_person uuid, p_authority text)
returns boolean language sql stable security definer set search_path = '' as $$
  with z as (select app.buy_rounds_of(p_type, p_id) id), o as (select id from public.buy_orders where round_id in (select id from z)),
  s as (select need_id id from public.buy_round_lines where round_id in (select id from z) union select id from public.buy_instructions where round_id in (select id from z) union select id from public.buy_offers where round_id in (select id from z) union select id from o
    union select id from public.buy_changes where order_id in (select id from o) union select id from public.buy_payments where order_id in (select id from o) union select id from public.buy_inspections where order_id in (select id from o) union select id from public.buy_cases where order_id in (select id from o) union select p_id)
  select exists (select 1 from public.approval_requests r join public.approval_gates g on g.request_id = r.id where r.subject_type like 'buy\_%' and r.subject_id in (select id from s) and r.state in ('open', 'approved') and g.state = 'approved' and g.decided_by = p_person and g.requirement in ('TEC', 'FIN') and g.requirement <> p_authority)
$$;

alter function app.gate_check(uuid, uuid) rename to gate_check_core;
create or replace function app.gate_check(p_gate uuid, p_person uuid, out ok boolean, out code text, out message text, out basis text, out original_holder_id uuid)
language plpgsql stable security definer set search_path = '' as $$
declare c record; g public.approval_gates; r public.approval_requests;
begin
  select * into c from app.gate_check_core(p_gate, p_person); ok := c.ok; code := c.code; message := c.message; basis := c.basis; original_holder_id := c.original_holder_id;
  if not c.ok then return; end if;
  select * into g from public.approval_gates where id = p_gate;
  if g.requirement not in ('TEC', 'FIN') then return; end if;
  select * into r from public.approval_requests where id = g.request_id;
  if r.subject_type like 'buy\_%' and app.buy_other_side(r.subject_type, r.subject_id, p_person, g.requirement) then
    ok := false; code := 'authority_conflict'; basis := null; original_holder_id := null; message := 'You already decided the other side of this purchase. The technical and financial decisions need two different people.';
  end if;
end $$;

-- ---------------------------------------------------------------------------------------------
-- Timers. Silence never approves, orders or pays anything.
-- ---------------------------------------------------------------------------------------------
alter function app.fire_timer(public.timers) rename to fire_timer_stock;
create or replace function app.fire_timer(tm public.timers)
returns void language plpgsql security definer set search_path = '' as $$
declare z public.buy_rounds; i public.buy_instructions; f public.buy_offers; o public.buy_orders; h public.buy_shipments; k public.buy_cases; a public.buy_advances; v_who uuid; v_key text := 'timer:' || tm.id::text;
begin
  case tm.subject_type
  when 'buy_round' then
    select * into z from public.buy_rounds where id = tm.subject_id; select * into i from public.buy_instructions where id = z.instruction_id;
    if tm.clock = 'emergency' then
      for v_who in select holder_id from app.resolve_authority('FIN', z.project_id) where status = 'ok' union select app.people_with_role('MGT') loop perform app.notify(v_who, 'reminder', 'Review an emergency purchase', z.title, 'buy_round', z.id, z.ref, 'emergency', v_key || ':' || v_who::text); end loop;
    elsif z.state = 'open' and exists (select 1 from public.buy_round_lines l where l.round_id = z.id and (app.round_line_counts(l.id) ->> 'eligible')::int < i.min_offers) then
      for v_who in select distinct x from unnest(array[i.accountant_id, i.backup_id, coalesce(i.escalate_to, (select holder_id from app.resolve_authority('FIN', z.project_id)))]) x where x is not null loop
        perform app.notify(v_who, 'escalation', 'Offers are missing past their date', z.title, 'buy_round', z.id, z.ref, 'offers-late', v_key || ':' || v_who::text, app.report_cutoff(i.respond_by)); end loop;
    end if;
  when 'buy_offer' then
    select * into f from public.buy_offers where id = tm.subject_id; select * into z from public.buy_rounds where id = f.round_id; select * into i from public.buy_instructions where id = z.instruction_id;
    if f.is_current and f.withdrawn_reason is null and z.state = 'open' then perform app.notify(i.accountant_id, 'reminder', 'An offer ends soon', app.buy_supplier_name(f.supplier_id) || ', valid until ' || to_char(f.expires_on, 'DD Mon YYYY'), 'buy_round', z.id, z.ref, 'expiry', v_key, app.report_cutoff(f.expires_on)); end if;
  when 'buy_order' then
    select * into o from public.buy_orders where id = tm.subject_id;
    if tm.clock = 'service' then
      if o.warranty_owner is not null then perform app.notify(o.warranty_owner, 'reminder', 'Service of bought goods is due', app.buy_supplier_name(o.supplier_id) || ', ' || o.po_no, 'buy_order', o.id, o.po_no, 'service', v_key, o.service_on::timestamptz); end if;
    elsif o.state in ('placed', 'held') then
      for v_who in select o.buyer_id union select app.people_with_role('ACC', o.project_id) loop perform app.notify(v_who, 'escalation', 'A supplier has not confirmed an order', app.buy_supplier_name(o.supplier_id) || ', ' || o.po_no, 'buy_order', o.id, o.po_no, 'answer', v_key || ':' || v_who::text); end loop;
    end if;
  when 'buy_shipment' then
    select * into h from public.buy_shipments where id = tm.subject_id;
    if h.state <> 'moving' then return; end if;
    if h.forecast_on >= app.business_date() then perform app.set_timer('buy_shipment', h.id, 'arrival', 'overdue', app.buy_evening(h.forecast_on)); return; end if;
    for v_who in select distinct x from unnest(array[h.coordinator_id, h.backup_id]) x where x is not null loop perform app.notify(v_who, 'escalation', 'A shipment is late', h.title, 'buy_shipment', h.id, h.ref, 'late', v_key || ':' || v_who::text, h.forecast_on::timestamptz); end loop;
  when 'buy_case' then
    select * into k from public.buy_cases where id = tm.subject_id;
    if k.state = 'closed' or k.due_on > app.business_date() then return; end if;
    for v_who in select k.owner_id union select app.people_with_role('MGT') loop perform app.notify(v_who, 'escalation', 'A supplier problem is past its date', k.title, 'buy_case', k.id, k.ref, 'late', v_key || ':' || v_who::text, k.due_on::timestamptz); end loop;
  when 'buy_advance' then
    select * into a from public.buy_advances where id = tm.subject_id;
    if a.state <> 'open' then return; end if;
    for v_who in select a.holder_id union select x from app.people_with_role('ACC', (select project_id from public.buy_orders where id = a.order_id)) x where tm.stage = 'overdue' loop
      perform app.notify(v_who, case when tm.stage = 'overdue' then 'escalation' else 'reminder' end, 'An advance must be settled', app.person_name(a.holder_id) || ', by ' || to_char(a.settle_by, 'DD Mon YYYY'), 'buy_payment', (select id from public.buy_payments where advance_id = a.id), a.ref, 'settle', v_key || ':' || v_who::text, app.report_cutoff(a.settle_by)); end loop;
  else perform app.fire_timer_stock(tm);
  end case;
end $$;

-- ---------------------------------------------------------------------------------------------
-- Who may read what. Prices go to the people of the money side and to the buyer of that order.
-- ---------------------------------------------------------------------------------------------
create or replace function app.can_read_buy(p_type text, p_id uuid, p_person uuid default null)
returns boolean language plpgsql stable security definer set search_path = '' as $$
declare m uuid := coalesce(p_person, app.current_person_id()); q public.buy_requests; o public.buy_orders; v uuid; w uuid;
begin
  if m is null or p_id is null then return false; end if;
  case p_type
    when 'buy_request' then select * into q from public.buy_requests where id = p_id; return found and (coalesce(m in (q.requester_id, q.receiver_id, q.alternate_id), false) or (q.state <> 'draft' and app.buy_team(m, q.project_id)) or app.buy_money(m, q.project_id));
    when 'buy_need' then return app.can_read_buy('buy_request', (select request_id from public.buy_needs where id = p_id), m);
    when 'buy_round' then select project_id, created_by into v, w from public.buy_rounds where id = p_id; return found and (m is not distinct from w or app.buy_team(m, v));
    when 'buy_offer' then return app.can_read_buy('buy_round', (select round_id from public.buy_offers where id = p_id), m);
    when 'buy_order' then select * into o from public.buy_orders where id = p_id; return found and (coalesce(m in (o.buyer_id, o.coordinator_id, o.backup_id, o.warranty_owner, o.created_by), false) or m = any (o.past_buyers) or (case when o.state in ('review', 'returned') then app.buy_money(m, o.project_id) else app.buy_team(m, o.project_id) end)
        or (o.po_no is not null and exists (select 1 from public.buy_allocations a join public.buy_order_lines l on l.id = a.line_id join public.buy_needs n on n.id = a.need_id join public.buy_requests x on x.id = n.request_id where l.order_id = o.id and x.requester_id = m)));
    when 'buy_inspection' then return app.can_read_buy('buy_order', (select order_id from public.buy_inspections where id = p_id), m);
    when 'buy_case' then select owner_id, order_id into v, w from public.buy_cases where id = p_id; return found and (m is not distinct from v or app.can_read_buy('buy_order', w, m));
    when 'buy_shipment' then return exists (select 1 from public.buy_shipments h where h.id = p_id and (coalesce(m in (h.coordinator_id, h.backup_id, h.processor_id, h.created_by), false) or app.buy_money(m, null))) or exists (select 1 from public.buy_lots b join public.buy_order_lines l on l.id = b.line_id where b.shipment_id = p_id and app.can_read_buy('buy_order', l.order_id, m));
    when 'buy_supplier' then return exists (select 1 from public.buy_suppliers where id = p_id) and (app.buy_money(m, null) or app.stock_role(m, 'BUY'));
    when 'buy_budget' then select project_id into v from public.buy_budgets where id = p_id; return found and app.buy_money(m, v);
    when 'buy_payment' then select project_id, person_id into v, w from public.buy_payments where id = p_id; return found and (m is not distinct from w or app.buy_money(m, v));
    when 'buy_settlement' then select person_id into w from public.buy_settlements where id = p_id; return found and (m is not distinct from w or app.buy_money(m, (select project_id from public.buy_orders where id = app.buy_order_of(p_type, p_id))));
    when 'buy_payee' then return exists (select 1 from public.buy_payees where id = p_id) and app.buy_money(m, null);
    when 'buy_charge' then return exists (select 1 from public.buy_charges where id = p_id) and app.buy_money(m, null);
    when 'buy_change', 'buy_invoice', 'buy_credit' then v := app.buy_order_of(p_type, p_id); return (v is not null or exists (select 1 from public.buy_invoices where id = p_id)) and app.buy_money(m, (select project_id from public.buy_orders where id = v));
    else return false;
  end case;
end $$;

-- An accountant files offers and invoices, a storekeeper delivery and return notes, a buyer the papers of their orders, in projects they are not members of.
alter function app.person_may_file(uuid, uuid) rename to person_may_file_quality;
create or replace function app.person_may_file(p_person uuid, p_project uuid)
returns boolean language sql stable security definer set search_path = '' as $$
  select app.person_may_file_quality(p_person, p_project) or app.stock_role(p_person, 'ACC', p_project)
      or app.stock_role(p_person, 'STORE', p_project)
      or (app.person_is_active(p_person) and exists (select 1 from public.buy_orders o where o.project_id = p_project and p_person in (o.buyer_id, o.coordinator_id, o.backup_id) and o.po_no is not null))
      -- whoever holds project money files the receipts for it
      or (app.person_is_active(p_person) and exists (select 1 from public.buy_advances a join public.buy_payments y on y.advance_id = a.id
            where a.holder_id = p_person and y.project_id = p_project and a.state = 'open'))
$$;

-- People who receive a purchasing paper as evidence can open it. Prices keep the rule above.
alter function app.person_can_read_document(uuid, uuid) rename to person_can_read_document_stock;
create or replace function app.person_can_read_document(p_person uuid, p_document uuid)
returns boolean language sql stable security definer set search_path = '' as $$
  select app.person_can_read_document_stock(p_person, p_document)
      or (p_person is not null and exists (select 1 from public.documents d join public.document_links l on l.document_id = d.id where d.id = p_document and l.entity_type like 'buy\_%'
            and case when l.entity_type = 'buy_extract' then app.can_read_buy('buy_offer', l.entity_id, p_person)          -- pages without prices
                     when d.access_class = 'TEAM' then app.can_read_buy(l.entity_type, l.entity_id, p_person)
                     when l.entity_type = 'buy_order' then app.buy_was_buyer(p_person, l.entity_id) or app.buy_money(p_person, d.project_id)
                     when l.entity_type = 'buy_shipment' then app.buy_money(p_person, d.project_id) or exists (select 1 from public.buy_shipments h where h.id = l.entity_id and p_person in (h.coordinator_id, h.backup_id, h.processor_id))
                     when l.entity_type in ('buy_payment', 'buy_settlement', 'buy_payee', 'buy_charge', 'buy_invoice', 'buy_credit', 'buy_budget') then app.can_read_buy(l.entity_type, l.entity_id, p_person)
                     else app.buy_money(p_person, d.project_id) end))
$$;

create or replace function app.can_read_request(p_request uuid)
returns boolean language plpgsql stable security definer set search_path = '' as $$
declare r public.approval_requests; v_me uuid := app.current_person_id();
begin
  if v_me is null then return false; end if;
  select * into r from public.approval_requests where id = p_request;
  if not found then return false; end if;
  if r.requested_by = v_me or app.person_has_role(v_me, 'MGT') or app.person_has_role(v_me, 'AUD') then return true; end if;
  if exists (select 1 from public.approval_gates g where g.request_id = r.id
              and (g.decided_by = v_me or g.designated_person_id = v_me
                   or (g.state in ('pending', 'held') and (select c.ok from app.gate_check(g.id, v_me) c)))) then
    return true;
  end if;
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
    else case when r.subject_type in ('buy_need', 'buy_offer', 'buy_inspection') then app.can_read_buy(r.subject_type, r.subject_id) when r.subject_type like 'buy\_%' then app.buy_money(v_me, r.project_id) else false end end;
end $$;

-- ---------------------------------------------------------------------------------------------
-- Small pieces shared by the reads
-- ---------------------------------------------------------------------------------------------
create or replace function app.buy_project_name(p_id uuid)
returns text language sql stable security definer set search_path = '' as $$ select ref || ' ' || name from public.projects where id = p_id $$;

create or replace function app.history_of(p_ids uuid[])
returns jsonb language sql stable security definer set search_path = '' as $$
  select coalesce(jsonb_agg(x order by (x ->> 'seq')::bigint desc), '[]'::jsonb) from (select jsonb_build_object('seq', e.seq, 'at', e.occurred_at, 'actor', app.person_name(e.actor_id), 'action', e.action, 'from', e.from_state, 'to', e.to_state, 'revision', e.revision, 'reason', e.reason, 'role', e.effective_role, 'on_behalf_of', app.person_name(e.on_behalf_of), 'details', e.details) x
      from public.events e where e.subject_type like 'buy\_%' and e.subject_id = any (p_ids) order by e.seq desc limit 200) s
$$;

create or replace function app.last_approval(p_type text, p_id uuid, p_action text default null)
returns jsonb language plpgsql stable security definer set search_path = '' as $$
declare v uuid;
begin
  select id into v from public.approval_requests where subject_type = p_type and subject_id = p_id and (p_action is null or action_code = p_action) order by requested_at desc, attempt desc limit 1;
  return case when v is not null and app.can_read_request(v) then public.get_approval(v) end;
end $$;

create or replace function app.buy_me(p_project uuid default null)
returns jsonb language sql stable security definer set search_path = '' as $$
  select jsonb_build_object('id', m, 'accounts', app.stock_role(m, 'ACC', p_project), 'finance', app.is_authority_holder(m, 'FIN', p_project), 'buyer', app.stock_role(m, 'BUY', p_project), 'engineer', app.stock_role(m, 'ENG', p_project), 'reviewer', app.stock_role(m, 'REV', p_project), 'store', app.stock_role(m, 'STORE', p_project),
      'management', app.person_has_role(m, 'MGT'), 'money', app.buy_money(m, p_project), 'suppliers', app.buy_money(m, null) or app.stock_role(m, 'BUY'), 'owner', p_project is not null and app.person_manages_project(m, p_project)) from (select app.current_person_id() m) x
$$;

create or replace function app.need_brief(n public.buy_needs)
returns jsonb language sql stable security definer set search_path = '' as $$
  select jsonb_build_object('id', n.id, 'ref', n.ref, 'request_id', n.request_id, 'request_ref', q.ref, 'description', n.description, 'quantity', n.quantity, 'unit', n.unit, 'needed_on', n.needed_on, 'kind', n.kind, 'technical', n.technical, 'priority', n.priority, 'project_id', n.project_id, 'project', app.buy_project_name(n.project_id), 'requester', app.person_name(q.requester_id), 'figures', f, 'has_budget', n.budget_id is not null,
      'round_id', z.id, 'late', n.state = 'cleared' and ((f ->> 'late')::numeric > 0 or ((f ->> 'gap')::numeric > 0 and n.needed_on < app.business_date())),
      'state', case when n.state <> 'cleared' then n.state when (f ->> 'late_undecided')::numeric > 0 then 'at_risk' when (f ->> 'gap')::numeric > 0 and z.id is not null then 'sourcing' when (f ->> 'gap')::numeric > 0 then 'to_buy' when r.waiting then 'ordered' else 'covered' end)
    from public.buy_requests q, lateral (select app.need_figures(n.id) f) y, lateral (select exists (select 1 from public.buy_allocations a join public.buy_order_lines l on l.id = a.line_id join public.buy_orders o on o.id = l.order_id where a.need_id = n.id and a.quantity > 0 and app.order_live(o.state) and app.line_accepted(l) < l.quantity) waiting) r
      left join lateral (select x.id from public.buy_round_lines l join public.buy_rounds x on x.id = l.round_id where l.need_id = n.id and x.state in ('review', 'open') order by x.created_at desc limit 1) z on true where q.id = n.request_id
$$;

create or replace function app.round_brief(z public.buy_rounds)
returns jsonb language sql stable security definer set search_path = '' as $$
  select jsonb_build_object('id', z.id, 'ref', z.ref, 'title', z.title, 'state', case when z.state = 'review' and i.state = 'returned' then 'returned' else z.state end, 'project', app.buy_project_name(z.project_id), 'respond_by', i.respond_by, 'accountant', app.person_name(i.accountant_id), 'needed', i.min_offers, 'late', z.state = 'open' and i.respond_by < app.business_date(),
      'offers', (select count(*) from public.buy_offers where round_id = z.id and is_current and withdrawn_reason is null), 'fewest', (select min((app.round_line_counts(l.id) ->> 'eligible')::int) from public.buy_round_lines l where l.round_id = z.id), 'missing', case when z.state = 'open' then jsonb_array_length(app.round_missing(z.id)) else 0 end,
      'to_check', (select count(distinct f.id) from public.buy_offers f join public.buy_offer_lines l on l.offer_id = f.id where f.round_id = z.id and f.is_current and f.withdrawn_reason is null and l.tech_state = 'pending')) from (select 1) s left join lateral (select * from public.buy_instructions where round_id = z.id order by version desc limit 1) i on true
$$;

create or replace function app.order_brief(o public.buy_orders, p_me uuid)
returns jsonb language sql stable security definer set search_path = '' as $$
  select jsonb_build_object('id', o.id, 'ref', o.ref, 'po_no', o.po_no, 'supplier', app.buy_supplier_name(o.supplier_id), 'state', o.state, 'project', app.buy_project_name(o.project_id), 'project_id', o.project_id, 'buyer', app.person_name(o.buyer_id), 'buyer_id', o.buyer_id, 'promised_on', o.promised_on, 'expected_on', coalesce((select max(s.expected_on) from public.stock_supplies s join public.buy_order_lines l on l.supply_id = s.id where l.order_id = o.id), o.revised_on, o.promised_on),
      'currency', o.currency, 'total', case when app.buy_money(p_me, o.project_id) or app.buy_was_buyer(p_me, o.id) then o.total end, 'goods', (select string_agg(app.qty_text(l.quantity, l.unit) || ' ' || l.description, ', ' order by l.line_no) from public.buy_order_lines l where l.order_id = o.id and l.kind <> 'charge'), 'done', g.done, 'version', o.version,
      'late', o.state in ('approved', 'placed', 'confirmed', 'held') and not g.done and coalesce((select min(s.expected_on) from public.stock_supplies s join public.buy_order_lines l on l.supply_id = s.id where l.order_id = o.id and s.state = 'open' and app.line_accepted(l) < l.quantity), o.revised_on, o.promised_on) < app.business_date())
    from (select coalesce(bool_and(app.line_accepted(l) >= l.quantity), false) done from public.buy_order_lines l where l.order_id = o.id and l.kind <> 'charge') g
$$;

create or replace function app.shipment_brief(h public.buy_shipments)
returns jsonb language sql stable security definer set search_path = '' as $$
  select jsonb_build_object('id', h.id, 'ref', h.ref, 'title', h.title, 'state', h.state, 'mode', h.mode, 'origin', h.origin, 'destination', h.destination, 'planned_on', h.planned_on, 'forecast_on', h.forecast_on, 'arrived_on', h.arrived_on, 'coordinator', app.person_name(h.coordinator_id), 'carrier_ref', h.carrier_ref, 'late', h.state in ('planned', 'released', 'moving') and h.forecast_on < app.business_date(),
      'goods', (select string_agg(app.qty_text(b.q, l.unit) || ' ' || l.description, ', ' order by l.description) from (select line_id, sum(quantity) q from public.buy_lots where shipment_id = h.id group by 1) b join public.buy_order_lines l on l.id = b.line_id), 'papers_open', (select count(*) from public.buy_papers where shipment_id = h.id and state = 'open'))
$$;

create or replace function app.payment_brief(y public.buy_payments)
returns jsonb language sql stable security definer set search_path = '' as $$
  select jsonb_build_object('id', y.id, 'ref', y.ref, 'kind', y.kind, 'state', y.state, 'amount', y.amount, 'currency', y.currency, 'to', coalesce(app.buy_supplier_name(y.supplier_id), app.person_name(y.person_id)), 'reason', y.reason, 'hold_reason', y.hold_reason, 'paid_on', y.paid_on, 'bank_ref', y.bank_ref, 'project', app.buy_project_name(y.project_id), 'step', (select name from public.buy_terms where id = y.term_id),
      'order_id', y.order_id, 'order', (select po_no from public.buy_orders where id = y.order_id), 'created_at', y.created_at, 'unused', case when y.kind = 'supplier' then app.payment_unused(y.id) end,
      'advance', (select jsonb_build_object('id', a.id, 'ref', a.ref, 'state', a.state, 'balance', app.advance_balance(a.id), 'settle_by', a.settle_by, 'late', a.state = 'open' and a.settle_by < app.business_date()) from public.buy_advances a where a.id = y.advance_id))
$$;

create or replace function app.buy_case_brief(k public.buy_cases, p_me uuid)
returns jsonb language sql stable security definer set search_path = '' as $$
  select jsonb_build_object('id', k.id, 'ref', k.ref, 'kind', k.kind, 'title', k.title, 'state', k.state, 'owner', app.person_name(k.owner_id), 'due_on', k.due_on, 'late', k.state <> 'closed' and k.due_on < app.business_date(), 'quantity', k.quantity, 'remedy', k.remedy, 'order_id', o.id, 'order', o.po_no, 'supplier', app.buy_supplier_name(o.supplier_id), 'project', app.buy_project_name(o.project_id), 'currency', o.currency, 'opened_at', k.opened_at, 'next_contact', k.next_contact,
      'amount', case when app.buy_money(p_me, o.project_id) or app.buy_was_buyer(p_me, o.id) then k.amount end) from public.buy_orders o where o.id = k.order_id
$$;

create or replace function app.settlement_brief(s public.buy_settlements, p_me uuid)
returns jsonb language sql stable security definer set search_path = '' as $$
  select jsonb_build_object('id', s.id, 'ref', s.ref, 'kind', s.kind, 'state', s.state, 'amount', s.amount, 'currency', s.currency, 'category', s.category, 'supplier', s.supplier, 'receipt_no', s.receipt_no, 'spent_on', s.spent_on, 'method', s.method, 'original', s.original, 'person', app.person_name(s.person_id), 'quantity', s.quantity, 'line', (select description from public.buy_order_lines where id = s.line_id), 'unit', (select unit from public.buy_order_lines where id = s.line_id), 'note', s.prior_note,
      'decision_note', s.decision_note, 'decided_by', app.person_name(s.decided_by), 'document', app.doc_brief(s.document_id), 'payment_id', (select id from public.buy_payments where advance_id = s.advance_id), 'order_id', x.o, 'order', (select po_no from public.buy_orders where id = x.o), 'repaid', exists (select 1 from public.buy_payments where settlement_id = s.id and app.payment_live(state)),
      'can_check', s.state in ('reported', 'disputed') and s.person_id <> p_me and not app.buy_was_buyer(p_me, x.o) and (app.stock_role(p_me, 'REV', x.p) or (app.stock_role(p_me, 'ACC', x.p) and not app.stock_role(s.person_id, 'ACC', x.p)))) from (select o, (select project_id from public.buy_orders where id = o) p from (select app.buy_order_of('buy_settlement', s.id) o) w) x
$$;

create or replace function app.budget_brief(b public.buy_budgets)
returns jsonb language sql stable security definer set search_path = '' as $$
  select jsonb_build_object('id', b.id, 'ref', b.ref, 'name', b.name, 'kind', b.kind, 'project', app.buy_project_name(b.project_id), 'package', (select code || ' ' || name from public.work_packages where id = b.package_id), 'tax_basis', b.tax_basis, 'state', b.state, 'version', b.version) || app.budget_figures(b.id)
$$;

-- ---------------------------------------------------------------------------------------------
-- Screens
-- ---------------------------------------------------------------------------------------------
create or replace function public.buying_overview(p_view text default 'now')
returns jsonb language plpgsql stable security definer set search_path = '' as $$
declare m uuid := app.current_person_id(); me jsonb := app.buy_me(); v jsonb;
begin
  if m is null then return null; end if;
  v := jsonb_build_object('me', me, 'today', app.business_date());
  if p_view = 'now' then
    return v || jsonb_build_object(
      'needs', (select coalesce(jsonb_agg(x order by x ->> 'needed_on'), '[]'::jsonb) from (select app.need_brief(n) x from public.buy_needs n where n.state in ('returned', 'cleared', 'review') and app.can_read_buy('buy_need', n.id)) z where x ->> 'state' in ('to_buy', 'at_risk', 'returned', 'review')),
      'rounds', (select coalesce(jsonb_agg(app.round_brief(z) order by z.created_at), '[]'::jsonb) from public.buy_rounds z where z.state in ('open', 'review') and app.can_read_buy('buy_round', z.id)),
      'orders', (select coalesce(jsonb_agg(app.order_brief(o, m) order by o.promised_on), '[]'::jsonb) from public.buy_orders o where o.state in ('review', 'returned', 'approved', 'placed', 'held', 'confirmed') and app.can_read_buy('buy_order', o.id)),
      'shipments', (select coalesce(jsonb_agg(app.shipment_brief(h) order by h.forecast_on), '[]'::jsonb) from public.buy_shipments h where h.state in ('planned', 'released', 'moving', 'arrived') and app.can_read_buy('buy_shipment', h.id)),
      'payments', (select coalesce(jsonb_agg(app.payment_brief(y) order by y.created_at), '[]'::jsonb) from public.buy_payments y where (y.state in ('returned', 'approved', 'held', 'unclear') or (y.state = 'paid' and exists (select 1 from public.buy_advances a where a.id = y.advance_id and a.state = 'open'))) and app.can_read_buy('buy_payment', y.id)),
      'checks', (select coalesce(jsonb_agg(x), '[]'::jsonb) from (select app.settlement_brief(s, m) x from public.buy_settlements s where s.state in ('reported', 'disputed') order by s.created_at) z where (x ->> 'can_check')::boolean),
      'cases', (select coalesce(jsonb_agg(app.buy_case_brief(k, m) order by k.due_on), '[]'::jsonb) from public.buy_cases k where k.state <> 'closed' and app.can_read_buy('buy_case', k.id)));
  elsif p_view = 'requests' then
    return v || jsonb_build_object('requests', (select coalesce(jsonb_agg(jsonb_build_object('id', q.id, 'ref', q.ref, 'title', q.title, 'state', q.state, 'project', app.buy_project_name(q.project_id), 'requester', app.person_name(q.requester_id), 'mine', q.requester_id = m, 'created_at', q.created_at, 'lines', (select coalesce(jsonb_agg(app.need_brief(n) order by n.ref), '[]'::jsonb) from public.buy_needs n where n.request_id = q.id)) order by q.created_at desc), '[]'::jsonb) from public.buy_requests q where app.can_read_buy('buy_request', q.id)));
  elsif p_view = 'sourcing' then
    return v || jsonb_build_object('rounds', (select coalesce(jsonb_agg(app.round_brief(z) order by (z.state in ('open', 'review')) desc, z.created_at desc), '[]'::jsonb) from public.buy_rounds z where app.can_read_buy('buy_round', z.id)));
  elsif p_view = 'orders' then
    return v || jsonb_build_object('orders', (select coalesce(jsonb_agg(app.order_brief(o, m) order by (o.state in ('closed', 'cancelled')), o.promised_on), '[]'::jsonb) from public.buy_orders o where app.can_read_buy('buy_order', o.id)), 'cases', (select coalesce(jsonb_agg(app.buy_case_brief(k, m) order by (k.state = 'closed'), k.due_on), '[]'::jsonb) from public.buy_cases k where app.can_read_buy('buy_case', k.id)));
  elsif p_view = 'shipments' then
    return v || jsonb_build_object('shipments', (select coalesce(jsonb_agg(app.shipment_brief(h) order by (h.state in ('closed', 'cancelled')), h.forecast_on), '[]'::jsonb) from public.buy_shipments h where app.can_read_buy('buy_shipment', h.id)));
  elsif p_view = 'money' then
    -- currencies are never added together
    return v || jsonb_build_object('payments', (select coalesce(jsonb_agg(app.payment_brief(y) order by (y.state in ('paid', 'cancelled')), y.created_at desc), '[]'::jsonb) from public.buy_payments y where app.can_read_buy('buy_payment', y.id)),
      'settlements', (select coalesce(jsonb_agg(app.settlement_brief(s, m) order by s.created_at desc), '[]'::jsonb) from public.buy_settlements s where app.can_read_buy('buy_settlement', s.id)),
      'invoices', case when (me ->> 'money')::boolean then (select coalesce(jsonb_agg(app.invoice_brief(i) order by (i.state = 'matched' and i.matched_amount >= i.amount or i.state = 'cancelled'), i.issued_on), '[]'::jsonb) from public.buy_invoices i where app.can_read_buy('buy_invoice', i.id)) else '[]'::jsonb end,
      'budgets', (select coalesce(jsonb_agg(app.budget_brief(b) order by b.state, b.ref), '[]'::jsonb) from public.buy_budgets b where app.can_read_buy('buy_budget', b.id)));
  elsif p_view = 'suppliers' then
    if not (me ->> 'suppliers')::boolean then return v || '{"suppliers": []}'::jsonb; end if;
    return v || jsonb_build_object('suppliers', (select coalesce(jsonb_agg(jsonb_build_object('id', s.id, 'ref', s.ref, 'name', app.buy_supplier_name(s.id), 'legal_name', s.legal_name, 'kind', s.kind, 'country', s.country, 'products', s.products, 'is_active', s.is_active, 'payee', case when s.payee_hold is not null then 'held' when exists (select 1 from public.buy_payees where supplier_id = s.id and state = 'verified') then 'verified' when exists (select 1 from public.buy_payees where supplier_id = s.id and state = 'review') then 'review' else 'missing' end,
        'orders', (select count(*) from public.buy_orders o where o.supplier_id = s.id and app.order_live(o.state)), 'problems', (select count(*) from public.buy_cases k join public.buy_orders o on o.id = k.order_id where o.supplier_id = s.id and k.state <> 'closed')) order by s.is_active desc, s.legal_name), '[]'::jsonb) from public.buy_suppliers s));
  end if;
  return v;
end $$;

create or replace function app.invoice_brief(i public.buy_invoices)
returns jsonb language sql stable security definer set search_path = '' as $$
  select jsonb_build_object('id', i.id, 'ref', i.ref, 'number', i.number, 'supplier', app.buy_supplier_name(i.supplier_id), 'issued_on', i.issued_on, 'due_on', i.due_on, 'currency', i.currency, 'amount', i.amount, 'matched', i.matched_amount, 'open', app.invoice_open(i.id), 'state', i.state, 'note', i.note, 'order_id', i.order_id, 'order', (select po_no from public.buy_orders where id = i.order_id), 'shipment_id', (select shipment_id from public.buy_charges where id = i.charge_id), 'charge', (select description from public.buy_charges where id = i.charge_id),
      'duplicate_of', (select jsonb_build_object('ref', d.ref, 'number', d.number, 'order_id', d.order_id) from public.buy_invoices d where d.id = i.duplicate_of), 'document', app.doc_brief(i.document_id), 'created_by_id', i.created_by,
      'lines', (select coalesce(jsonb_agg(jsonb_build_object('what', l.description, 'unit', l.unit, 'quantity', x.quantity, 'amount', x.amount, 'matched_quantity', x.matched_quantity, 'matched_amount', x.matched_amount) order by l.line_no), '[]'::jsonb) from public.buy_invoice_lines x join public.buy_order_lines l on l.id = x.line_id where x.invoice_id = i.id),
      'applied', (select coalesce(jsonb_agg(jsonb_build_object('source', coalesce(y.ref, c.ref), 'amount', a.amount) order by a.created_at), '[]'::jsonb) from public.buy_applications a left join public.buy_payments y on y.id = a.payment_id left join public.buy_credits c on c.id = a.credit_id where a.invoice_id = i.id))
$$;

create or replace function public.buying_choices(p_kind text, p_a uuid default null)
returns jsonb language plpgsql stable security definer set search_path = '' as $$
declare m uuid := app.current_person_id(); v_money boolean := app.buy_money(app.current_person_id(), p_a);
begin
  if m is null then return '[]'::jsonb; end if;
  return coalesce(case p_kind
    when 'suppliers' then (select jsonb_agg(jsonb_build_object('value', id, 'label', app.buy_supplier_name(id) || ' (' || ref || ')') order by legal_name) from public.buy_suppliers where is_active and (app.buy_money(m, null) or app.stock_role(m, 'BUY') or app.stock_role(m, 'PM')))
    when 'budgets' then (select jsonb_agg(jsonb_build_object('value', id, 'label', ref || ' ' || name || ' (' || currency || ')') order by ref) from public.buy_budgets where state = 'active' and project_id is not distinct from p_a and (p_a is null or app.can_read_project(p_a) or v_money))
    when 'budget_lines' then case when v_money then (select jsonb_agg(jsonb_build_object('value', b.id, 'label', b.ref || ' ' || b.name || coalesce(', ' || (select ref from public.projects where id = b.project_id), '') || ' (' || b.currency || ')') order by b.ref) from public.buy_budgets b where b.state = 'active' and app.buy_money(m, b.project_id)) end
    when 'buyers' then (select jsonb_agg(jsonb_build_object('value', p.id, 'label', p.full_name) order by p.full_name) from public.people p where app.stock_role(p.id, 'BUY', p_a) or app.stock_role(p.id, 'ACC', p_a))
    when 'holders' then (select jsonb_agg(jsonb_build_object('value', p.id, 'label', p.full_name) order by p.full_name) from public.people p where app.stock_role(p.id, 'BUY') or app.stock_role(p.id, 'ACC') or app.stock_role(p.id, 'PROC'))
    when 'accountants' then (select jsonb_agg(jsonb_build_object('value', p.id, 'label', p.full_name) order by p.full_name) from public.people p where app.stock_role(p.id, 'ACC', p_a))
    when 'reviewers' then (select jsonb_agg(jsonb_build_object('value', p.id, 'label', p.full_name) order by p.full_name) from public.people p where app.stock_role(p.id, 'REV', p_a) and p.id <> m)
    when 'signers' then (select jsonb_agg(jsonb_build_object('value', p.id, 'label', p.full_name) order by p.full_name) from public.people p where app.person_has_role(p.id, 'SIGN'))
    when 'people' then (select jsonb_agg(jsonb_build_object('value', p.id, 'label', p.full_name) order by p.full_name) from public.people p where app.person_is_active(p.id))
    when 'places' then (select jsonb_agg(jsonb_build_object('value', l.id, 'label', l.name) order by (l.project_id is null), l.name) from public.stock_locations l where l.is_active and (l.project_id is null or l.project_id = p_a))
    when 'packages' then (select jsonb_agg(jsonb_build_object('value', w.id, 'label', w.code || ' ' || w.name) order by w.code) from public.work_packages w where w.project_id = p_a and w.state <> 'cancelled' and (app.can_read_project(p_a) or v_money))
    when 'items' then (select jsonb_agg(jsonb_build_object('value', id, 'label', name || coalesce(' ' || model, '') || ' (' || ref || ', ' || unit || ')') order by name) from public.stock_items where state <> 'retired')
    -- cleared needs with something left to buy
    when 'needs' then (select jsonb_agg(jsonb_build_object('value', n.id, 'label', n.description || ', ' || app.qty_text((x.f ->> 'gap')::numeric, n.unit) || ', needed ' || to_char(n.needed_on, 'DD Mon') || ' (' || n.ref || ')') order by n.needed_on) from public.buy_needs n, lateral (select app.need_figures(n.id) f) x where n.state = 'cleared' and n.project_id is not distinct from p_a and (x.f ->> 'gap')::numeric > 0 and app.can_read_buy('buy_need', n.id)
        and not exists (select 1 from public.buy_round_lines l join public.buy_rounds z on z.id = l.round_id where l.need_id = n.id and z.state in ('review', 'open')))
    -- order lines whose units are not on a shipment yet
    when 'shippable' then (select jsonb_agg(jsonb_build_object('value', l.id, 'label', o.po_no || ' ' || app.buy_supplier_name(o.supplier_id) || ': ' || l.description || ', ' || app.qty_text(l.quantity - x.q, l.unit) || ' left') order by o.po_no, l.line_no) from public.buy_order_lines l join public.buy_orders o on o.id = l.order_id, lateral (select coalesce(sum(b.quantity), 0) q from public.buy_lots b join public.buy_shipments h on h.id = b.shipment_id where b.line_id = l.id and h.state <> 'cancelled' and h.id is distinct from p_a and not b.replacement) x
        where l.kind = 'goods' and o.state in ('placed', 'confirmed') and app.can_read_buy('buy_order', o.id) and app.line_accepted(l) < l.quantity)
    end, '[]'::jsonb);
end $$;

create or replace function public.get_buy_request(p_id uuid)
returns jsonb language plpgsql stable security definer set search_path = '' as $$
declare q public.buy_requests; m uuid := app.current_person_id(); me jsonb; v_mine boolean; v_own boolean;
begin
  if not app.can_read_buy('buy_request', p_id) then return null; end if;
  select * into q from public.buy_requests where id = p_id; me := app.buy_me(q.project_id); v_mine := q.requester_id = m;
  v_own := v_mine or (me ->> 'owner')::boolean or (q.project_id is null and (me ->> 'management')::boolean);
  return jsonb_build_object('me', me, 'request', to_jsonb(q) || jsonb_build_object('requester', app.person_name(q.requester_id), 'project', app.buy_project_name(q.project_id), 'project_open', q.project_id is not null and app.can_read_project(q.project_id), 'place', (select name from public.stock_locations where id = q.location_id), 'receiver', app.person_name(q.receiver_id), 'alternate', app.person_name(q.alternate_id)),
    'lines', (select coalesce(jsonb_agg((to_jsonb(n) - case when (me ->> 'money')::boolean or v_mine then '{}'::text[] else array['est_amount', 'est_currency'] end) || (app.need_brief(n) || jsonb_build_object('stage', n.state)) || jsonb_build_object('item_ref', (select ref from public.stock_items where id = n.item_id), 'demand', (select jsonb_build_object('id', id, 'ref', ref) from public.stock_demands where id = n.demand_id), 'spec', app.doc_brief(n.spec_document_id, n.spec_revision_id), 'package', (select code || ' ' || name from public.work_packages where id = n.package_id), 'budget', (select ref || ' ' || name from public.buy_budgets where id = n.budget_id),
        'approval', case when n.state in ('review', 'returned') then app.last_approval('buy_need', n.id) end,
        'orders', (select coalesce(jsonb_agg(jsonb_build_object('order_id', o.id, 'po_no', o.po_no, 'state', o.state, 'supplier', app.buy_supplier_name(o.supplier_id), 'supply_id', l.supply_id, 'quantity', a.quantity, 'expected_on', s.expected_on, 'late', app.supply_late(l.supply_id, n.needed_on, a.quantity), 'plan', a.plan, 'plan_note', a.plan_note, 'accepted', app.line_accepted(l), 'readable', app.can_read_buy('buy_order', o.id)) order by o.po_no), '[]'::jsonb) from public.buy_allocations a join public.buy_order_lines l on l.id = a.line_id join public.buy_orders o on o.id = l.order_id left join public.stock_supplies s on s.id = l.supply_id where a.need_id = n.id and a.quantity > 0 and app.order_live(o.state)),
        'inbound', (select coalesce(jsonb_agg(jsonb_build_object('supply_id', s.id, 'ref', s.ref, 'supplier', s.supplier, 'quantity', b.quantity, 'expected_on', s.expected_on, 'late', app.supply_late(s.id, n.needed_on, b.quantity), 'plan', b.plan, 'plan_note', b.plan_note, 'readable', app.can_read_stock('supply', s.id))), '[]'::jsonb) from public.buy_inbound b join public.stock_supplies s on s.id = b.supply_id where b.need_id = n.id and b.released_at is null),
        'inbound_options', case when n.state = 'cleared' and n.item_id is not null then (select coalesce(jsonb_agg(jsonb_build_object('value', s.id, 'label', s.supplier || ', ' || app.qty_text(app.supply_unclaimed(s.id), n.unit) || ', expected ' || to_char(s.expected_on, 'DD Mon'))), '[]'::jsonb) from public.stock_supplies s where s.item_id = n.item_id and s.state = 'open' and (s.project_id is null or s.project_id = n.project_id) and s.expected_on between app.business_date() and n.needed_on and app.supply_unclaimed(s.id) > 0
              and not exists (select 1 from public.buy_order_lines l join public.buy_allocations a on a.line_id = l.id where l.supply_id = s.id and a.need_id = n.id)) else '[]'::jsonb end,
        'free_stock', case when n.item_id is not null then (select coalesce(sum(app.stock_free(n.item_id, l.id)), 0) from public.stock_locations l where l.is_active and l.project_id is null) end) order by n.ref), '[]'::jsonb) from public.buy_needs n where n.request_id = q.id),
    'history', app.history_of(array[q.id] || array(select id from public.buy_needs where request_id = q.id)),
    'can', jsonb_build_object('edit', v_mine, 'cancel', v_own, 'source', (me ->> 'accounts')::boolean or (me ->> 'owner')::boolean, 'budget', (me ->> 'accounts')::boolean or (me ->> 'finance')::boolean, 'cover', (me ->> 'store')::boolean, 'inbound', (me ->> 'store')::boolean or (me ->> 'owner')::boolean, 'plan', (me ->> 'owner')::boolean or (me ->> 'management')::boolean));
end $$;

create or replace function public.get_buy_round(p_id uuid)
returns jsonb language plpgsql stable security definer set search_path = '' as $$
declare z public.buy_rounds; i public.buy_instructions; w public.buy_instructions; me jsonb; m uuid := app.current_person_id(); v_money boolean; v_acc boolean;
begin
  if not app.can_read_buy('buy_round', p_id) then return null; end if;
  select * into z from public.buy_rounds where id = p_id; me := app.buy_me(z.project_id); v_money := (me ->> 'money')::boolean; v_acc := (me ->> 'accounts')::boolean;
  select * into i from public.buy_instructions where id = z.instruction_id; select * into w from public.buy_instructions where round_id = z.id order by version desc limit 1;
  return jsonb_build_object('me', me, 'round', to_jsonb(z) || app.round_brief(z) || jsonb_build_object('created_by_name', app.person_name(z.created_by), 'project_open', z.project_id is not null and app.can_read_project(z.project_id)),
    'instruction', app.instruction_json(coalesce(i, w)), 'proposed', case when w.id is distinct from i.id then app.instruction_json(w) end, 'review', case when w.state in ('review', 'returned') then app.last_approval('buy_instruction', w.id) end, 'missing', case when i.id is not null then app.round_missing(z.id) else '[]'::jsonb end,
    'lines', (select coalesce(jsonb_agg(jsonb_build_object('id', l.id, 'need_id', n.id, 'need_ref', n.ref, 'request_id', n.request_id, 'description', n.description, 'specification', n.specification, 'quantity', l.quantity, 'unit', n.unit, 'needed_on', n.needed_on, 'technical', n.technical, 'gap', app.need_figures(n.id) -> 'gap', 'changed', n.version <> l.need_version or n.state <> 'cleared', 'counts', app.round_line_counts(l.id), 'spec', app.doc_brief(n.spec_document_id, n.spec_revision_id)) order by n.ref), '[]'::jsonb) from public.buy_round_lines l join public.buy_needs n on n.id = l.need_id where l.round_id = z.id),
    'invited', (select coalesce(jsonb_agg(jsonb_build_object('supplier_id', v.supplier_id, 'supplier', app.buy_supplier_name(v.supplier_id), 'rule', (select x ->> 'rule' from jsonb_array_elements(i.suppliers) x where x ->> 'supplier_id' = v.supplier_id::text), 'invited_on', v.invited_on, 'channel', v.channel, 'declined_on', v.declined_on, 'decline_note', v.decline_note, 'offered', exists (select 1 from public.buy_offers f where f.round_id = z.id and f.supplier_id = v.supplier_id)) order by app.buy_supplier_name(v.supplier_id)), '[]'::jsonb) from public.buy_invitations v where v.round_id = z.id),
    'offers', (select coalesce(jsonb_agg(jsonb_build_object('id', f.id, 'ref', f.ref, 'supplier_id', f.supplier_id, 'supplier', app.buy_supplier_name(f.supplier_id), 'revision_no', f.revision_no, 'is_current', f.is_current, 'withdrawn_reason', f.withdrawn_reason, 'quote_no', f.quote_no, 'issued_on', f.issued_on, 'expires_on', f.expires_on, 'expired', f.expires_on is null or f.expires_on < app.business_date(), 'arrives_on', f.arrives_on, 'date_basis', f.date_basis, 'warranty', f.warranty, 'exclusions', f.exclusions, 'extract', app.doc_brief(f.extract_id), 'assessable', f.extract_id is not null or app.person_can_read_document(m, f.document_id),
        'document', case when v_money then app.doc_brief(f.document_id) end, 'currency', f.currency, 'tax_basis', f.tax_basis, 'discount', case when v_money then f.discount end, 'costs', case when v_money then f.costs end, 'payment_terms', case when v_money then f.payment_terms end, 'delivery_point', f.delivery_point, 'comparison', case when v_money and i.id is not null then app.offer_compare(f, i) end, 'review', app.last_approval('buy_offer', f.id),
        'lines', (select jsonb_agg(jsonb_build_object('id', l.id, 'round_line_id', l.round_line_id, 'model', l.model, 'substitute', l.substitute, 'units', l.units, 'unit_name', l.unit_name, 'factor', l.factor, 'pack', l.pack, 'min_units', l.min_units, 'unit_price', case when v_money then l.unit_price end, 'tech_state', l.tech_state, 'tech_note', l.tech_note, 'tech_by', app.person_name(l.tech_by), 'decided_by', app.person_name(l.decided_by), 'eligible', i.id is not null and app.offer_ok(f, l),
            'need', n.description, 'unit', n.unit, 'must_buy', app.offer_units(l, r.quantity) * l.factor, 'asked', r.quantity) order by n.ref) from public.buy_offer_lines l join public.buy_round_lines r on r.id = l.round_line_id join public.buy_needs n on n.id = r.need_id where l.offer_id = f.id)) order by f.is_current desc, app.buy_supplier_name(f.supplier_id), f.revision_no desc), '[]'::jsonb) from public.buy_offers f where f.round_id = z.id),
    'orders', (select coalesce(jsonb_agg(app.order_brief(o, m) order by o.created_at), '[]'::jsonb) from public.buy_orders o where o.round_id = z.id and app.can_read_buy('buy_order', o.id)), 'place_id', (select min(q.location_id::text) from public.buy_round_lines l join public.buy_needs n on n.id = l.need_id join public.buy_requests q on q.id = n.request_id where l.round_id = z.id),
    'history', app.history_of(array[z.id]), 'can', jsonb_build_object('instruct', w.state <> 'review' and z.state in ('open', 'review') and (v_acc or (me ->> 'owner')::boolean), 'adjust', w.state = 'review' and (me ->> 'finance')::boolean, 'offers', z.state = 'open' and v_acc, 'assess', z.state = 'open' and (me ->> 'engineer')::boolean, 'award', z.state = 'open' and v_acc, 'cancel', z.state in ('open', 'review') and (v_acc or (me ->> 'owner')::boolean or (me ->> 'finance')::boolean)));
end $$;

create or replace function app.instruction_json(i public.buy_instructions)
returns jsonb language sql stable security definer set search_path = '' as $$
  select case when i.id is not null then to_jsonb(i) || jsonb_build_object('accountant', app.person_name(i.accountant_id), 'backup', app.person_name(i.backup_id), 'escalate', app.person_name(i.escalate_to), 'suppliers', (select coalesce(jsonb_agg(x || jsonb_build_object('supplier', app.buy_supplier_name((x ->> 'supplier_id')::uuid))), '[]'::jsonb) from jsonb_array_elements(i.suppliers) x)) end
$$;

-- One offer in the comparison currency, for the quantities asked, with whole packs. Unknown costs are never zero.
create or replace function app.offer_compare(f public.buy_offers, i public.buy_instructions)
returns jsonb language sql stable security definer set search_path = '' as $$
  with l as (select sum(round(app.offer_units(l, r.quantity) * l.unit_price, 2)) goods, count(*) n, bool_and(l.units * l.factor >= r.quantity) complete from public.buy_offer_lines l join public.buy_round_lines r on r.id = l.round_line_id where l.offer_id = f.id),
  c as (select coalesce(sum((x ->> 'amount')::numeric) filter (where x ->> 'status' in ('known', 'estimate')), 0) extra, bool_or(x ->> 'status' = 'estimate') est, string_agg(x ->> 'kind', ', ') filter (where x ->> 'status' = 'unknown') unknown from jsonb_array_elements(f.costs) x),
  t as (select l.goods - f.discount + c.extra as own, app.round_rate(i, f.currency) rate, l.n, l.complete, c.est, c.unknown, l.goods, c.extra from l, c)
  select jsonb_build_object('goods', goods, 'extra', extra, 'total', own, 'currency', f.currency, 'rate', rate, 'compare_currency', i.currency, 'compare_total', round(own * rate, 2), 'estimated', coalesce(est, false), 'unknown', unknown, 'all_lines', n = (select count(*) from public.buy_round_lines where round_id = f.round_id), 'full_quantity', complete, 'tax_matches', f.tax_basis = i.tax_basis) from t
$$;

create or replace function public.get_buy_order(p_id uuid)
returns jsonb language plpgsql stable security definer set search_path = '' as $$
declare o public.buy_orders; m uuid := app.current_person_id(); me jsonb; v_money boolean; v_price boolean; v_acc boolean; v_run boolean; v_coord boolean; v_need date;
begin
  if not app.can_read_buy('buy_order', p_id) then return null; end if;
  select * into o from public.buy_orders where id = p_id; me := app.buy_me(o.project_id); v_money := (me ->> 'money')::boolean; v_price := v_money or app.buy_was_buyer(m, o.id); v_acc := (me ->> 'accounts')::boolean; v_run := o.state in ('approved', 'placed', 'confirmed', 'held'); v_coord := coalesce(m in (o.coordinator_id, o.backup_id, o.buyer_id), false) or m = o.buyer_id or v_acc;
  select min(n.needed_on) into v_need from public.buy_allocations a join public.buy_order_lines l on l.id = a.line_id join public.buy_needs n on n.id = a.need_id where l.order_id = o.id and a.quantity > 0;
  return jsonb_build_object('me', me, 'order', (to_jsonb(o) - array['total', 'estimate_note', 'estimate_limit', 'rate']) || app.order_brief(o, m) || jsonb_build_object('sees_price', v_price, 'needed_on', v_need, 'rate', case when v_price then o.rate end, 'estimate_note', case when v_price then o.estimate_note end, 'estimate_limit', case when v_price then o.estimate_limit end, 'estimate_owner_name', app.person_name(o.estimate_owner), 'coordinator', app.person_name(o.coordinator_id), 'backup', app.person_name(o.backup_id), 'created_by_name', app.person_name(o.created_by), 'signed_by_name', app.person_name(o.signed_by), 'warranty_owner_name', app.person_name(o.warranty_owner),
      'place', (select name from public.stock_locations where id = o.location_id), 'project_open', o.project_id is not null and app.can_read_project(o.project_id), 'round_ref', (select ref from public.buy_rounds where id = o.round_id), 'round_open', app.can_read_buy('buy_round', o.round_id), 'supplier_open', app.can_read_buy('buy_supplier', o.supplier_id), 'sent_document', app.doc_brief(o.sent_document_id), 'confirm_document', app.doc_brief(o.confirm_document_id), 'past_buyer_names', app.people_names(o.past_buyers)),
    'lines', (select coalesce(jsonb_agg(jsonb_build_object('id', l.id, 'line_no', l.line_no, 'kind', l.kind, 'description', l.description, 'unit', l.unit, 'quantity', l.quantity, 'first_quantity', l.first_quantity, 'unit_price', case when v_price then l.unit_price end, 'total', case when v_price then l.total end, 'accepted', app.line_accepted(l), 'supply_id', l.supply_id, 'supply_open', app.can_read_stock('supply', l.supply_id), 'totals', (select app.supply_totals(s) from public.stock_supplies s where s.id = l.supply_id), 'expected_on', (select expected_on from public.stock_supplies where id = l.supply_id), 'passed', app.line_passed(l.id), 'floor', app.line_floor(l),
        'acceptances', (select coalesce(jsonb_agg(jsonb_build_object('quantity', a.quantity, 'period', a.period, 'deliverable', a.deliverable, 'by', app.person_name(a.accepted_by), 'at', a.accepted_at, 'document', app.doc_brief(a.document_id)) order by a.accepted_at), '[]'::jsonb) from public.buy_acceptances a where a.line_id = l.id),
        'needs', (select coalesce(jsonb_agg(jsonb_build_object('need', n.ref, 'request_id', n.request_id, 'readable', app.can_read_buy('buy_need', n.id), 'quantity', a.quantity, 'needed_on', n.needed_on) order by n.ref nulls last), '[]'::jsonb) from public.buy_allocations a left join public.buy_needs n on n.id = a.need_id where a.line_id = l.id and a.quantity > 0)) order by l.line_no), '[]'::jsonb) from public.buy_order_lines l where l.order_id = o.id and (v_price or l.kind <> 'charge')),
    'money', case when v_price then app.order_money(o.id) end, 'terms', case when v_price then (select coalesce(jsonb_agg(to_jsonb(t) || jsonb_build_object('used', (select coalesce(sum(amount), 0) from public.buy_payments where term_id = t.id and app.payment_live(state)), 'paid', (select coalesce(sum(amount), 0) from public.buy_payments where term_id = t.id and state = 'paid')) order by t.no), '[]'::jsonb) from public.buy_terms t where t.order_id = o.id) end,
    'issues', case when v_money and o.state in ('review', 'returned') then app.order_issues(o.id) else '[]'::jsonb end, 'blockers', case when v_money and o.state = 'confirmed' then app.order_blockers(o.id) else '[]'::jsonb end, 'landed', case when v_money and exists (select 1 from public.buy_shares x join public.buy_order_lines l on l.id = x.line_id where l.order_id = o.id) then app.landed(o.id) end,
    'budgets', case when v_money then (select coalesce(jsonb_agg(app.budget_brief(b)), '[]'::jsonb) from public.buy_budgets b where b.id in (select budget_id from app.order_weights(o.id))) else '[]'::jsonb end,
    'review', app.last_approval('buy_order', o.id), 'changes', case when v_price then (select coalesce(jsonb_agg(to_jsonb(c) || jsonb_build_object('created_by_name', app.person_name(c.created_by), 'document', app.doc_brief(c.document_id), 'review', case when c.state = 'review' then app.last_approval('buy_change', c.id) end) order by c.created_at desc), '[]'::jsonb) from public.buy_changes c where c.order_id = o.id)
      -- the owner of the scope decides on a stop without being on the money side
      else (select coalesce(jsonb_agg(jsonb_build_object('id', c.id, 'ref', c.ref, 'kind', c.kind, 'state', c.state, 'reason', c.reason, 'technical', c.technical, 'created_at', c.created_at, 'created_by_name', app.person_name(c.created_by), 'review', case when c.state = 'review' then app.last_approval('buy_change', c.id) end) order by c.created_at desc), '[]'::jsonb) from public.buy_changes c where c.order_id = o.id and c.kind = 'cancel' and (me ->> 'owner')::boolean) end,
    'steps', app.step_schedule(o.id, null, v_need), 'inspections', (select coalesce(jsonb_agg(to_jsonb(i) || jsonb_build_object('line', l.description, 'unit', l.unit, 'inspector', app.person_name(i.inspector_id), 'document', app.doc_brief(i.document_id), 'old', i.order_version <> o.version, 'review', case when i.state = 'review' then app.last_approval('buy_inspection', i.id) end) order by i.created_at desc), '[]'::jsonb) from public.buy_inspections i join public.buy_order_lines l on l.id = i.line_id where i.order_id = o.id),
    'shipments', (select coalesce(jsonb_agg(app.shipment_brief(h) order by h.forecast_on), '[]'::jsonb) from public.buy_shipments h where h.id in (select b.shipment_id from public.buy_lots b join public.buy_order_lines l on l.id = b.line_id where l.order_id = o.id)),
    'invoices', case when v_money then (select coalesce(jsonb_agg(app.invoice_brief(i) || jsonb_build_object('review', case when i.state = 'review' then app.last_approval('buy_invoice', i.id) end) order by i.created_at), '[]'::jsonb) from public.buy_invoices i where i.order_id = o.id) else '[]'::jsonb end,
    'payments', (select coalesce(jsonb_agg(app.payment_brief(y) order by y.created_at), '[]'::jsonb) from public.buy_payments y where y.order_id = o.id and app.can_read_buy('buy_payment', y.id)), 'settlements', (select coalesce(jsonb_agg(app.settlement_brief(s, m) order by s.created_at), '[]'::jsonb) from public.buy_settlements s where app.buy_order_of('buy_settlement', s.id) = o.id and app.can_read_buy('buy_settlement', s.id)),
    'credits', case when v_money then (select coalesce(jsonb_agg(to_jsonb(d) || jsonb_build_object('document', app.doc_brief(d.document_id), 'review', case when d.state = 'review' then app.last_approval('buy_credit', d.id) end, 'unused', case when d.kind = 'credit' and d.state = 'verified' then d.amount - coalesce((select sum(amount) from public.buy_applications where credit_id = d.id), 0) end) order by d.created_at), '[]'::jsonb) from public.buy_credits d where d.order_id = o.id) else '[]'::jsonb end,
    'cases', (select coalesce(jsonb_agg(app.buy_case_brief(k, m) order by (k.state = 'closed'), k.due_on), '[]'::jsonb) from public.buy_cases k where k.order_id = o.id), 'history', app.history_of(array[o.id]),
    'can', jsonb_build_object('fix', o.state = 'returned' and v_acc, 'withdraw', o.state in ('review', 'returned') and o.created_by = m, 'place', o.state = 'approved' and m = o.buyer_id, 'assign', v_run and (v_acc or (me ->> 'finance')::boolean), 'answer', o.state in ('placed', 'held') and (m = o.buyer_id or v_acc), 'change', v_run and v_acc, 'stop', v_run and (v_acc or (me ->> 'owner')::boolean), 'plan', v_run and v_coord, 'inspect', o.state in ('placed', 'confirmed') and (me ->> 'engineer')::boolean and not app.buy_was_buyer(m, o.id),
      'ship', o.state in ('placed', 'confirmed') and (v_acc or (me ->> 'buyer')::boolean), 'accept', o.state in ('placed', 'confirmed') and not app.buy_was_buyer(m, o.id) and ((me ->> 'engineer')::boolean or (me ->> 'owner')::boolean or o.project_id is null), 'money', v_acc and o.state in ('placed', 'confirmed', 'held'), 'credit', v_acc and o.po_no is not null, 'clear', (me ->> 'reviewer')::boolean or (me ->> 'finance')::boolean, 'claim', o.po_no is not null, 'claim_back', app.buy_was_buyer(m, o.id) and o.state in ('placed', 'confirmed'), 'close', o.state = 'confirmed' and v_acc));
end $$;

create or replace function public.get_buy_shipment(p_id uuid)
returns jsonb language plpgsql stable security definer set search_path = '' as $$
declare h public.buy_shipments; m uuid := app.current_person_id(); me jsonb := app.buy_me(); v_work boolean; v_money boolean;
begin
  if not app.can_read_buy('buy_shipment', p_id) then return null; end if;
  select * into h from public.buy_shipments where id = p_id; v_money := (me ->> 'money')::boolean; v_work := coalesce(m in (h.coordinator_id, h.backup_id, h.processor_id, h.created_by), false) or m in (h.coordinator_id, h.created_by) or (me ->> 'accounts')::boolean;
  return jsonb_build_object('me', me, 'shipment', to_jsonb(h) || app.shipment_brief(h) || jsonb_build_object('backup', app.person_name(h.backup_id), 'processor', app.person_name(h.processor_id), 'released_by_name', app.person_name(h.released_by)),
    'lots', (select coalesce(jsonb_agg(to_jsonb(b) || jsonb_build_object('what', l.description, 'unit', l.unit, 'order_id', o.id, 'po_no', o.po_no, 'supplier', app.buy_supplier_name(o.supplier_id), 'order_open', app.can_read_buy('buy_order', o.id), 'supply_id', l.supply_id, 'supply_open', app.can_read_stock('supply', l.supply_id), 'totals', (select app.supply_totals(s) from public.stock_supplies s where s.id = l.supply_id), 'factory_check', o.factory_check, 'passed', app.line_passed(l.id)) order by o.po_no, l.line_no, b.marks), '[]'::jsonb) from public.buy_lots b join public.buy_order_lines l on l.id = b.line_id join public.buy_orders o on o.id = l.order_id where b.shipment_id = h.id),
    'steps', app.step_schedule(null, h.id, h.planned_on), 'papers', (select coalesce(jsonb_agg(to_jsonb(y) || jsonb_build_object('document', app.doc_brief(y.document_id), 'checked_by_name', app.person_name(y.checked_by)) order by y.name), '[]'::jsonb) from public.buy_papers y where y.shipment_id = h.id),
    'charges', case when v_money then (select coalesce(jsonb_agg(to_jsonb(c) || jsonb_build_object('supplier', app.buy_supplier_name(c.supplier_id), 'document', app.doc_brief(c.document_id), 'replaces', (select ref from public.buy_charges where id = c.replaces_id), 'review', case when c.state = 'review' then app.last_approval('buy_charge', c.id) end, 'requested', (select coalesce(sum(amount), 0) from public.buy_payments where charge_id = c.id and app.payment_live(state)),
        'shares', (select coalesce(jsonb_agg(jsonb_build_object('what', l.description, 'amount', x.amount) order by l.line_no), '[]'::jsonb) from public.buy_shares x join public.buy_order_lines l on l.id = x.line_id where x.charge_id = c.id)) order by (c.state = 'replaced'), c.created_at), '[]'::jsonb) from public.buy_charges c where c.shipment_id = h.id) end,
    'landed', case when v_money then app.landed(null, h.id) end, 'invoices', case when v_money then (select coalesce(jsonb_agg(app.invoice_brief(i) || jsonb_build_object('review', case when i.state = 'review' then app.last_approval('buy_invoice', i.id) end)), '[]'::jsonb) from public.buy_invoices i join public.buy_charges c on c.id = i.charge_id where c.shipment_id = h.id) else '[]'::jsonb end,
    'payments', (select coalesce(jsonb_agg(app.payment_brief(y) order by y.created_at), '[]'::jsonb) from public.buy_payments y join public.buy_charges c on c.id = y.charge_id where c.shipment_id = h.id and app.can_read_buy('buy_payment', y.id)), 'cases', (select coalesce(jsonb_agg(app.buy_case_brief(k, m)), '[]'::jsonb) from public.buy_cases k where k.shipment_id = h.id and app.can_read_buy('buy_case', k.id)),
    'history', app.history_of(array[h.id]), 'can', jsonb_build_object('work', v_work and h.state not in ('closed', 'cancelled'), 'edit', v_work and h.state = 'planned', 'release', h.state = 'planned' and coalesce(m in (h.coordinator_id, coalesce(h.backup_id, h.coordinator_id)), false), 'dispatch', v_work and h.state = 'released', 'arrive', v_work and h.state = 'moving', 'end', v_work and h.state in ('planned', 'released', 'arrived'), 'money', (me ->> 'accounts')::boolean and h.state <> 'cancelled', 'clear', (me ->> 'reviewer')::boolean or (me ->> 'finance')::boolean));
end $$;

create or replace function public.get_buy_supplier(p_id uuid)
returns jsonb language plpgsql stable security definer set search_path = '' as $$
declare s public.buy_suppliers; m uuid := app.current_person_id(); me jsonb := app.buy_me(); v_money boolean := (app.buy_me() ->> 'money')::boolean;
begin
  if not app.can_read_buy('buy_supplier', p_id) then return null; end if;
  select * into s from public.buy_suppliers where id = p_id;
  return jsonb_build_object('me', me, 'supplier', to_jsonb(s) || jsonb_build_object('name', app.buy_supplier_name(s.id), 'related', app.buy_supplier_name(s.related_to)),
    'payees', case when v_money then (select coalesce(jsonb_agg(to_jsonb(y) || jsonb_build_object('document', app.doc_brief(y.document_id), 'created_by_name', app.person_name(y.created_by), 'review', case when y.state = 'review' then app.last_approval('buy_payee', y.id) end) order by y.version desc), '[]'::jsonb) from public.buy_payees y where y.supplier_id = s.id) end,
    'orders', (select coalesce(jsonb_agg(app.order_brief(o, m) order by o.created_at desc), '[]'::jsonb) from public.buy_orders o where o.supplier_id = s.id and app.can_read_buy('buy_order', o.id)), 'cases', (select coalesce(jsonb_agg(app.buy_case_brief(k, m) order by (k.state = 'closed'), k.due_on), '[]'::jsonb) from public.buy_cases k join public.buy_orders o on o.id = k.order_id where o.supplier_id = s.id and app.can_read_buy('buy_case', k.id)),
    -- facts only, no score
    'record', (select jsonb_build_object('closed', count(*) filter (where o.state = 'closed'), 'lines', count(l.id), 'late', count(l.id) filter (where exists (select 1 from public.stock_receipts r where r.supply_id = l.supply_id and (r.arrived_at at time zone 'Africa/Addis_Ababa')::date > o.promised_on))) from public.buy_orders o left join public.buy_order_lines l on l.order_id = o.id and l.kind = 'goods' where o.supplier_id = s.id and app.order_live(o.state)),
    'history', app.history_of(array[s.id]), 'can', jsonb_build_object('edit', (me ->> 'accounts')::boolean or (me ->> 'finance')::boolean, 'payee', (me ->> 'accounts')::boolean and not exists (select 1 from public.buy_payees where supplier_id = s.id and state = 'review')));
end $$;

create or replace function public.get_buy_budget(p_id uuid)
returns jsonb language plpgsql stable security definer set search_path = '' as $$
declare b public.buy_budgets;
begin
  if not app.can_read_buy('buy_budget', p_id) then return null; end if;
  select * into b from public.buy_budgets where id = p_id;
  return jsonb_build_object('me', app.buy_me(b.project_id), 'budget', to_jsonb(b) || app.budget_brief(b), 'versions', (select jsonb_agg(to_jsonb(v) || jsonb_build_object('set_by_name', app.person_name(v.set_by), 'document', app.doc_brief(v.document_id)) order by v.version desc) from public.buy_budget_versions v where v.budget_id = b.id),
    'postings', (select coalesce(jsonb_agg(z), '[]'::jsonb) from (select p.id, p.kind, p.amount, p.reason, p.posted_at, app.person_name(p.actor_id) actor, p.order_id, (select po_no from public.buy_orders where id = p.order_id) as order from public.buy_postings p where p.budget_id = b.id order by p.id desc limit 200) z), 'can', jsonb_build_object('set', app.is_authority_holder(app.current_person_id(), 'FIN', b.project_id)));
end $$;

create or replace function public.get_buy_payment(p_id uuid)
returns jsonb language plpgsql stable security definer set search_path = '' as $$
declare y public.buy_payments; a public.buy_advances; m uuid := app.current_person_id(); me jsonb; v_acc boolean;
begin
  if not app.can_read_buy('buy_payment', p_id) then return null; end if;
  select * into y from public.buy_payments where id = p_id; select * into a from public.buy_advances where id = y.advance_id; me := app.buy_me(y.project_id); v_acc := (me ->> 'accounts')::boolean;
  return jsonb_build_object('me', me, 'payment', to_jsonb(y) || app.payment_brief(y) || jsonb_build_object('created_by_name', app.person_name(y.created_by), 'reported_by_name', app.person_name(y.reported_by), 'document', app.doc_brief(y.document_id), 'proof', app.doc_brief(y.proof_document_id), 'invoice', (select number from public.buy_invoices where id = y.invoice_id), 'shipment_id', (select shipment_id from public.buy_charges where id = y.charge_id), 'charge', (select description from public.buy_charges where id = y.charge_id), 'order_open', app.can_read_buy('buy_order', y.order_id)),
    'payee', case when (me ->> 'money')::boolean then (select jsonb_build_object('beneficiary', beneficiary, 'bank', bank, 'account', account, 'currency', currency, 'state', state) from public.buy_payees where id = y.payee_id) end,
    'advance', case when a.id is not null then to_jsonb(a) || jsonb_build_object('holder', app.person_name(a.holder_id), 'balance', app.advance_balance(a.id), 'waiting', (select coalesce(sum(amount), 0) from public.buy_settlements where advance_id = a.id and state in ('reported', 'disputed'))) end,
    'settlements', (select coalesce(jsonb_agg(app.settlement_brief(s, m) order by s.created_at), '[]'::jsonb) from public.buy_settlements s where s.advance_id = a.id or s.id = y.settlement_id), 'lines', (select coalesce(jsonb_agg(jsonb_build_object('value', l.id, 'label', l.description || ', ' || app.qty_text(l.quantity, l.unit)) order by l.line_no), '[]'::jsonb) from public.buy_order_lines l where l.order_id = y.order_id and l.kind <> 'charge'),
    'review', app.last_approval('buy_payment', y.id, 'F08'), 'check', app.last_approval('buy_payment', y.id, 'F09'), 'history', app.history_of(array[y.id, a.id]),
    'can', jsonb_build_object('again', y.state in ('returned', 'held') and v_acc, 'record', y.state in ('approved', 'unclear') and v_acc, 'unclear', y.state = 'approved' and v_acc, 'cancel', y.state in ('review', 'returned', 'approved', 'held', 'unclear') and (v_acc or (me ->> 'finance')::boolean), 'settle', coalesce(a.state = 'open' and a.holder_id = m, false)));
end $$;

create or replace function public.get_buy_case(p_id uuid)
returns jsonb language plpgsql stable security definer set search_path = '' as $$
declare k public.buy_cases; o public.buy_orders; l public.buy_order_lines; m uuid := app.current_person_id(); me jsonb; v_own boolean;
begin
  if not app.can_read_buy('buy_case', p_id) then return null; end if;
  select * into k from public.buy_cases where id = p_id; select * into o from public.buy_orders where id = k.order_id; select * into l from public.buy_order_lines where id = k.line_id; me := app.buy_me(o.project_id); v_own := m in (k.owner_id, o.buyer_id) or (me ->> 'accounts')::boolean;
  return jsonb_build_object('me', me, 'case', (to_jsonb(k) - 'amount') || app.buy_case_brief(k, m) || jsonb_build_object('project_id', o.project_id, 'opened_by_name', app.person_name(k.opened_by), 'closed_by_name', app.person_name(k.closed_by), 'document', app.doc_brief(k.document_id), 'line', l.description, 'unit', l.unit, 'supply_id', l.supply_id, 'supply_open', app.can_read_stock('supply', l.supply_id), 'totals', (select app.supply_totals(s) from public.stock_supplies s where s.id = l.supply_id), 'order_open', app.can_read_buy('buy_order', o.id), 'shipment', (select jsonb_build_object('id', id, 'ref', ref) from public.buy_shipments where id = k.shipment_id)),
    'owed', case when app.buy_money(m, o.project_id) then app.order_money(o.id) -> 'supplier_owes' end, 'credits', case when app.buy_money(m, o.project_id) then (select coalesce(jsonb_agg(jsonb_build_object('ref', ref, 'kind', kind, 'amount', amount, 'currency', currency, 'state', state, 'reference', reference)), '[]'::jsonb) from public.buy_credits where case_id = k.id) else '[]'::jsonb end,
    'review', app.last_approval('buy_case', k.id), 'history', app.history_of(array[k.id]), 'can', jsonb_build_object('settle', k.state in ('open', 'agreed') and v_own, 'close', k.state in ('open', 'agreed') and v_own, 'credit', k.state <> 'closed' and (me ->> 'accounts')::boolean));
end $$;

-- From a decision or a message to the page that shows it.
create or replace function public.buy_page(p_type text, p_id uuid)
returns jsonb language plpgsql stable security definer set search_path = '' as $$
declare t text := p_type; i uuid := p_id;
begin
  if app.current_person_id() is null then return null; end if;
  case p_type
    when 'buy_need' then t := 'buy_request'; select request_id into i from public.buy_needs where id = p_id;
    when 'buy_instruction' then t := 'buy_round'; select round_id into i from public.buy_instructions where id = p_id;
    when 'buy_offer' then t := 'buy_round'; select round_id into i from public.buy_offers where id = p_id;
    when 'buy_change', 'buy_inspection', 'buy_credit' then t := 'buy_order'; i := app.buy_order_of(p_type, p_id);
    when 'buy_charge' then t := 'buy_shipment'; select shipment_id into i from public.buy_charges where id = p_id;
    when 'buy_payee' then t := 'buy_supplier'; select supplier_id into i from public.buy_payees where id = p_id;
    when 'buy_advance' then t := 'buy_payment'; select id into i from public.buy_payments where advance_id = p_id;
    when 'buy_invoice' then i := app.buy_order_of(p_type, p_id); t := 'buy_order'; if i is null then t := 'buy_shipment'; select c.shipment_id into i from public.buy_invoices v join public.buy_charges c on c.id = v.charge_id where v.id = p_id; end if;
    when 'buy_settlement' then t := 'buy_payment'; select y.id into i from public.buy_settlements s join public.buy_payments y on y.advance_id = s.advance_id where s.id = p_id; if i is null then t := 'buy_order'; i := app.buy_order_of(p_type, p_id); end if;
    else null;
  end case;
  return case when app.can_read_buy(t, i) then jsonb_build_object('type', t, 'id', i) end;
end $$;

-- ---------------------------------------------------------------------------------------------
-- One project
-- ---------------------------------------------------------------------------------------------
create or replace function app.buy_blockers(p_project uuid)
returns jsonb language sql stable security definer set search_path = '' as $$
  select coalesce(jsonb_agg(jsonb_build_object('text', t, 'type', ty, 'id', i)), '[]'::jsonb) from (
    select 'Order ' || coalesce(o.po_no, o.ref) || ' from ' || app.buy_supplier_name(o.supplier_id) || ' is open' t, 'buy_order' ty, o.id i from public.buy_orders o where o.project_id = p_project and o.state not in ('closed', 'cancelled')
    union all select k.title || ' (' || k.ref || ')', 'buy_case', k.id from public.buy_cases k join public.buy_orders o on o.id = k.order_id where o.project_id = p_project and k.state <> 'closed'
    union all select case y.kind when 'advance' then 'Advance of ' || app.person_name(y.person_id) else 'Payment ' || y.ref end || ' is not finished', 'buy_payment', y.id from public.buy_payments y left join public.buy_advances a on a.id = y.advance_id where y.project_id = p_project and (y.state not in ('paid', 'cancelled') or a.state = 'open')
    union all select n.description || ' (' || n.ref || ') is still to be bought', 'buy_request', n.request_id from public.buy_needs n where n.project_id = p_project and n.state in ('review', 'cleared') and (app.need_figures(n.id) ->> 'gap')::numeric > 0
    union all select 'Offers are still asked for: ' || z.title, 'buy_round', z.id from public.buy_rounds z where z.project_id = p_project and z.state in ('review', 'open')) x
$$;

alter function app.op_project_request_close(uuid, jsonb) rename to op_project_request_close_stock;
create or replace function app.op_project_request_close(p_actor uuid, p jsonb)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare v jsonb := app.buy_blockers(app.j_uuid(p, 'project_id'));
begin
  if app.person_manages_project(p_actor, app.j_uuid(p, 'project_id')) and jsonb_array_length(v) > 0 then
    perform app.fail('policy_hold', 'Purchases of this project are not settled. ' || (select string_agg(x ->> 'text', '. ') from (select x from jsonb_array_elements(v) x limit 5) z) || case when jsonb_array_length(v) > 5 then '. And ' || jsonb_array_length(v) - 5 || ' more' else '' end || '.');
  end if;
  return app.op_project_request_close_stock(p_actor, p);
end $$;

create or replace function public.get_project_buying(p_project uuid)
returns jsonb language plpgsql stable security definer set search_path = '' as $$
declare pr public.projects; m uuid := app.current_person_id(); me jsonb;
begin
  if m is null or not app.buy_team(m, p_project) then return null; end if;
  select * into pr from public.projects where id = p_project; if not found then return null; end if; me := app.buy_me(pr.id);
  return jsonb_build_object('me', me, 'project', jsonb_build_object('id', pr.id, 'ref', pr.ref, 'name', pr.name, 'stage', pr.stage, 'is_paused', pr.is_paused), 'needs', (select coalesce(jsonb_agg(app.need_brief(n) order by n.needed_on, n.ref), '[]'::jsonb) from public.buy_needs n where n.project_id = pr.id and n.state <> 'cancelled' and app.can_read_buy('buy_need', n.id)),
    'rounds', (select coalesce(jsonb_agg(app.round_brief(z) order by z.created_at desc), '[]'::jsonb) from public.buy_rounds z where z.project_id = pr.id), 'orders', (select coalesce(jsonb_agg(app.order_brief(o, m) order by (o.state in ('closed', 'cancelled')), o.promised_on), '[]'::jsonb) from public.buy_orders o where o.project_id = pr.id and app.can_read_buy('buy_order', o.id)),
    'shipments', (select coalesce(jsonb_agg(app.shipment_brief(h) order by h.forecast_on), '[]'::jsonb) from public.buy_shipments h where h.state <> 'cancelled' and exists (select 1 from public.buy_lots b join public.buy_order_lines l on l.id = b.line_id join public.buy_orders o on o.id = l.order_id where b.shipment_id = h.id and o.project_id = pr.id)),
    'cases', (select coalesce(jsonb_agg(app.buy_case_brief(k, m) order by k.due_on), '[]'::jsonb) from public.buy_cases k join public.buy_orders o on o.id = k.order_id where o.project_id = pr.id and k.state <> 'closed'), 'budgets', (select coalesce(jsonb_agg(app.budget_brief(b) order by b.ref), '[]'::jsonb) from public.buy_budgets b where b.project_id = pr.id and app.can_read_buy('buy_budget', b.id)),
    'blockers', (select coalesce(jsonb_agg(x || jsonb_build_object('open', app.can_read_buy(x ->> 'type', (x ->> 'id')::uuid))), '[]'::jsonb) from jsonb_array_elements(app.buy_blockers(pr.id)) x where (me ->> 'money')::boolean or x ->> 'type' <> 'buy_payment'),
    'can', jsonb_build_object('ask', app.person_works_on(m, pr.id) and not pr.is_paused and pr.stage in ('pursuit', 'submitted', 'awarded', 'mobilizing', 'executing', 'testing', 'aftercare'), 'source', (me ->> 'accounts')::boolean or (me ->> 'owner')::boolean, 'budget', (me ->> 'finance')::boolean));
end $$;

-- The store's own pages know when a delivery or request belongs to a purchase.
alter function public.get_stock_supply(uuid) set schema app;
alter function app.get_stock_supply(uuid) rename to get_stock_supply_stock;
create or replace function public.get_stock_supply(p_id uuid)
returns jsonb language plpgsql stable security definer set search_path = '' as $$
declare v jsonb := app.get_stock_supply_stock(p_id); o public.buy_orders; m uuid := app.current_person_id();
begin
  select x.* into o from public.buy_orders x join public.buy_order_lines l on l.order_id = x.id where l.supply_id = p_id;
  if v is null or o.id is null then return v; end if;
  return v || jsonb_build_object('order', jsonb_build_object('id', o.id, 'po_no', o.po_no, 'readable', app.can_read_buy('buy_order', o.id)), 'can', (v -> 'can') || '{"edit": false, "close": false}'::jsonb || case when app.buy_was_buyer(m, o.id) then '{"receive": false, "inspect": false, "is_buyer": true}'::jsonb else '{}'::jsonb end);
end $$;

alter function public.get_stock_demand(uuid) set schema app;
alter function app.get_stock_demand(uuid) rename to get_stock_demand_stock;
create or replace function public.get_stock_demand(p_id uuid)
returns jsonb language plpgsql stable security definer set search_path = '' as $$
declare v jsonb := app.get_stock_demand_stock(p_id); n public.buy_needs;
begin
  select * into n from public.buy_needs where demand_id = p_id and state = 'cleared';
  if v is null or n.id is null then return v; end if;
  return v || jsonb_build_object('need', jsonb_build_object('request_id', n.request_id, 'ref', n.ref, 'readable', app.can_read_buy('buy_need', n.id)), 'can', (v -> 'can') || '{"cancel": false}'::jsonb);
end $$;

-- ---------------------------------------------------------------------------------------------
-- Daily reports, home, search
-- ---------------------------------------------------------------------------------------------
create or replace function app.buying_report(p_project uuid, p_from timestamptz, p_cutoff timestamptz)
returns jsonb language sql stable security definer set search_path = '' as $$
  select jsonb_build_object(
    'done', (select coalesce(jsonb_agg(jsonb_build_object('action', e.action, 'ref', e.subject_ref, 'by', app.person_name(e.actor_id), 'at', e.occurred_at) order by e.seq), '[]'::jsonb) from public.events e where e.subject_type in ('buy_order', 'buy_round', 'buy_need', 'buy_case') and e.occurred_at > p_from and e.occurred_at <= p_cutoff and e.project_id is not distinct from p_project and e.action in ('F01', 'F02', 'F03', 'F04', 'F05', 'F07', 'PR09', 'PR10', 'PR13', 'PR18.OPEN', 'PR18.CLOSE', 'F11') or (e.action = 'F06' and e.to_state = 'approved' and e.subject_type = 'buy_order' and e.occurred_at > p_from and e.occurred_at <= p_cutoff and e.project_id is not distinct from p_project)),
    'to_buy', (select coalesce(jsonb_agg(jsonb_build_object('ref', n.ref, 'item', n.description, 'unit', n.unit, 'gap', f -> 'gap', 'late', f -> 'late_undecided', 'needed_on', n.needed_on) order by n.needed_on), '[]'::jsonb) from public.buy_needs n, lateral (select app.need_figures(n.id) f) x where n.project_id is not distinct from p_project and n.state = 'cleared' and n.created_at <= p_cutoff and ((f ->> 'gap')::numeric > 0 or (f ->> 'late_undecided')::numeric > 0)),
    'orders', (select coalesce(jsonb_agg(x - array['total', 'currency']), '[]'::jsonb) from (select app.order_brief(o, null) x from public.buy_orders o where o.project_id is not distinct from p_project and o.approved_at <= p_cutoff and o.state in ('approved', 'placed', 'held', 'confirmed') order by o.promised_on) z where not (x ->> 'done')::boolean),
    'cases', (select coalesce(jsonb_agg(app.buy_case_brief(k, null) order by k.due_on), '[]'::jsonb) from public.buy_cases k join public.buy_orders o on o.id = k.order_id where o.project_id is not distinct from p_project and k.opened_at <= p_cutoff and (k.closed_at is null or k.closed_at > p_cutoff)))
$$;
alter function app.build_project_report(uuid, date, timestamptz) rename to build_project_report_stock;
create or replace function app.build_project_report(p_project uuid, p_date date, p_cutoff timestamptz)
returns jsonb language sql stable security definer set search_path = '' as $$ select app.build_project_report_stock(p_project, p_date, p_cutoff) || jsonb_build_object('buying', app.buying_report(p_project, p_cutoff - interval '1 day', p_cutoff)) $$;
alter function app.build_process_report(uuid, date, timestamptz) rename to build_process_report_stock;
create or replace function app.build_process_report(p_process uuid, p_date date, p_cutoff timestamptz)
returns jsonb language sql stable security definer set search_path = '' as $$ select app.build_process_report_stock(p_process, p_date, p_cutoff) || case when exists (select 1 from public.processes where id = p_process and code = 'SUPPLIES') then jsonb_build_object('buying', app.buying_report(null, p_cutoff - interval '1 day', p_cutoff)) else '{}'::jsonb end $$;

alter function public.my_work() set schema app;
alter function app.my_work() rename to my_work_stock;
create or replace function public.my_work()
returns jsonb language plpgsql stable security definer set search_path = '' as $$
declare v jsonb := app.my_work_stock(); m uuid := app.current_person_id(); v_more jsonb; v_today date := app.business_date();
begin
  if m is null then return v; end if;
  select coalesce(jsonb_agg(x), '[]'::jsonb) into v_more from (
    select n as x from jsonb_array_elements(v -> 'next') n
    union all select jsonb_build_object('kind', 'buying', 'rank', 22, 'type', 'buy_request', 'id', q.id, 'ref', q.ref, 'title', n.description, 'action', 'Correct your request', 'due_at', n.needed_on) from public.buy_needs n join public.buy_requests q on q.id = n.request_id where n.state = 'returned' and q.requester_id = m
    union all select jsonb_build_object('kind', 'buying', 'rank', case when (b ->> 'late')::boolean then 9 else 20 end, 'type', 'buy_request', 'id', b ->> 'request_id', 'ref', b ->> 'request_ref', 'title', (b ->> 'description') || ', ' || app.num_text((b -> 'figures' ->> 'gap')::numeric) || ' ' || (b ->> 'unit'), 'action', 'Ask for offers', 'due_at', b ->> 'needed_on') from (select app.need_brief(n) b from public.buy_needs n where n.state = 'cleared' and app.stock_role(m, 'ACC', n.project_id)) z where b ->> 'state' = 'to_buy'
    union all select jsonb_build_object('kind', 'buying', 'rank', 8, 'type', 'buy_request', 'id', b ->> 'request_id', 'ref', b ->> 'request_ref', 'title', b ->> 'description', 'action', 'Decide about goods that come too late', 'due_at', b ->> 'needed_on') from (select app.need_brief(n) b from public.buy_needs n where n.state = 'cleared' and m = (select pm_id from public.projects where id = n.project_id)) z where b ->> 'state' = 'at_risk'
    union all select jsonb_build_object('kind', 'buying', 'rank', 19, 'type', 'buy_round', 'id', z.id, 'ref', z.ref, 'title', z.title, 'action', case when i.respond_by < v_today then 'Compare the offers' else 'Collect offers' end, 'due_at', i.respond_by) from public.buy_rounds z join public.buy_instructions i on i.id = z.instruction_id where z.state = 'open' and m in (i.accountant_id, i.backup_id) and not exists (select 1 from public.buy_orders where round_id = z.id and state = 'review')
    union all select jsonb_build_object('kind', 'buying', 'rank', 17, 'type', 'buy_round', 'id', z.id, 'ref', z.ref, 'title', app.buy_supplier_name(f.supplier_id) || ', ' || z.title, 'action', 'Check an offer against the specification', 'since', f.created_at) from public.buy_offers f join public.buy_rounds z on z.id = f.round_id where z.state = 'open' and f.is_current and f.withdrawn_reason is null and exists (select 1 from public.buy_offer_lines where offer_id = f.id and tech_state = 'pending') and app.stock_role(m, 'ENG', z.project_id)
    union all select jsonb_build_object('kind', 'buying', 'rank', case when o.state = 'approved' then 12 when o.state = 'held' then 10 else 26 end, 'type', 'buy_order', 'id', o.id, 'ref', coalesce(o.po_no, o.ref), 'title', app.buy_supplier_name(o.supplier_id), 'action', case o.state when 'approved' then 'Place this order' when 'held' then 'Settle what the supplier changed' when 'returned' then 'Correct the order proposal' else 'Get the supplier''s confirmation' end, 'since', o.approved_at)
      from public.buy_orders o where (o.buyer_id = m and o.state in ('approved', 'placed')) or (o.state = 'returned' and o.created_by = m) or (o.state = 'held' and app.stock_role(m, 'ACC', o.project_id))
    union all select jsonb_build_object('kind', 'buying', 'rank', case when h.forecast_on < v_today then 9 else 24 end, 'type', 'buy_shipment', 'id', h.id, 'ref', h.ref, 'title', h.title, 'action', case h.state when 'planned' then 'Release the shipment' when 'released' then 'Record when the goods leave' when 'moving' then 'Follow the shipment' else 'Finish the shipment papers' end, 'due_at', h.forecast_on) from public.buy_shipments h where h.state in ('planned', 'released', 'moving', 'arrived') and h.coordinator_id = m
    union all select jsonb_build_object('kind', 'buying', 'rank', case when y.state in ('unclear', 'held') then 7 else 14 end, 'type', 'buy_payment', 'id', y.id, 'ref', y.ref, 'title', coalesce(app.buy_supplier_name(y.supplier_id), app.person_name(y.person_id)), 'action', case y.state when 'approved' then 'Pay it and record the bank reference' when 'unclear' then 'Find out what the bank did' else 'Correct a payment request' end, 'since', y.updated_at) from public.buy_payments y where y.state in ('approved', 'unclear', 'held', 'returned') and app.stock_role(m, 'ACC', y.project_id)
    union all select jsonb_build_object('kind', 'buying', 'rank', case when a.settle_by < v_today then 6 else 16 end, 'type', 'buy_payment', 'id', y.id, 'ref', a.ref, 'title', a.purpose, 'action', 'Settle your advance', 'due_at', a.settle_by) from public.buy_advances a join public.buy_payments y on y.advance_id = a.id where a.state = 'open' and a.holder_id = m and app.advance_balance(a.id) > coalesce((select sum(amount) from public.buy_settlements where advance_id = a.id and state = 'reported'), 0)
    union all select jsonb_build_object('kind', 'buying', 'rank', 15, 'type', 'buy_settlement', 'id', b ->> 'id', 'ref', b ->> 'ref', 'title', b ->> 'person', 'action', case when b ->> 'kind' = 'cash' then 'Confirm returned cash' else 'Check an expense' end) from (select app.settlement_brief(s, m) b from public.buy_settlements s where s.state = 'reported') z where (b ->> 'can_check')::boolean
    union all select jsonb_build_object('kind', 'buying', 'rank', 13, 'type', 'buy_invoice', 'id', i.id, 'ref', i.ref, 'title', app.buy_supplier_name(i.supplier_id) || ', ' || i.number, 'action', 'Decide whether this invoice is a duplicate') from public.buy_invoices i where i.state = 'held' and i.created_by <> m and app.stock_role(m, 'REV', (select project_id from public.buy_orders where id = i.order_id))
    union all select jsonb_build_object('kind', 'buying', 'rank', case when k.due_on < v_today then 8 else 21 end, 'type', 'buy_case', 'id', k.id, 'ref', k.ref, 'title', k.title, 'action', 'Settle a supplier problem', 'due_at', k.due_on) from public.buy_cases k where k.owner_id = m and k.state in ('open', 'agreed')) z;
  return v || jsonb_build_object('next', (select coalesce(jsonb_agg(x order by (x ->> 'rank')::int, x ->> 'due_at' nulls last), '[]'::jsonb) from (select case when y ->> 'kind' = 'buying' and (y ->> 'due_at')::date < v_today then y || '{"overdue": true}'::jsonb else y end x from jsonb_array_elements(v_more) y) z));
end $$;

alter function public.search(text) set schema app;
alter function app.search(text) rename to search_stock;
create or replace function public.search(p_q text)
returns jsonb language plpgsql stable security definer set search_path = '' as $$
declare v jsonb := app.search_stock(p_q); m uuid := app.current_person_id(); l text := '%' || replace(replace(btrim(coalesce(p_q, '')), '%', ''), '_', '') || '%';
begin
  return v || jsonb_build_object('buying', case when m is null or length(btrim(coalesce(p_q, ''))) < 2 then '[]'::jsonb else (select coalesce(jsonb_agg(jsonb_build_object('type', z.t, 'id', z.id, 'ref', z.ref, 'title', z.title, 'state', z.state)), '[]'::jsonb) from (
    select * from (select 'buy_request' t, q.id, q.ref, q.title, q.state from public.buy_requests q where (q.ref ilike l or q.title ilike l or exists (select 1 from public.buy_needs n where n.request_id = q.id and (n.ref ilike l or n.description ilike l))) and app.can_read_buy('buy_request', q.id) limit 12) a
    union all select * from (select 'buy_round', z.id, z.ref, z.title, z.state from public.buy_rounds z where (z.ref ilike l or z.title ilike l) and app.can_read_buy('buy_round', z.id) limit 12) a
    union all select * from (select 'buy_order', o.id, coalesce(o.po_no, o.ref), app.buy_supplier_name(o.supplier_id), o.state from public.buy_orders o join public.buy_suppliers s on s.id = o.supplier_id where (o.ref ilike l or o.po_no ilike l or s.legal_name ilike l or s.trading_name ilike l) and app.can_read_buy('buy_order', o.id) limit 12) a
    union all select 'buy_shipment', h.id, h.ref, h.title, h.state from public.buy_shipments h where (h.ref ilike l or h.title ilike l or h.carrier_ref ilike l) and app.can_read_buy('buy_shipment', h.id)
    union all select 'buy_supplier', s.id, s.ref, s.legal_name, case when s.is_active then 'active' else 'closed' end from public.buy_suppliers s where (s.ref ilike l or s.legal_name ilike l or s.trading_name ilike l) and app.can_read_buy('buy_supplier', s.id)
    union all select 'buy_payment', y.id, y.ref, y.reason, y.state from public.buy_payments y where (y.ref ilike l or y.bank_ref ilike l) and app.can_read_buy('buy_payment', y.id)
    union all select 'buy_case', k.id, k.ref, k.title, k.state from public.buy_cases k where (k.ref ilike l or k.title ilike l) and app.can_read_buy('buy_case', k.id)
    union all select case when i.order_id is null then 'buy_shipment' else 'buy_order' end, coalesce(i.order_id, (select shipment_id from public.buy_charges where id = i.charge_id)), i.ref, 'Invoice ' || i.number || ', ' || app.buy_supplier_name(i.supplier_id), i.state from public.buy_invoices i where (i.ref ilike l or i.number ilike l) and app.can_read_buy('buy_invoice', i.id)) z) end);
end $$;

-- The budget postings against the orders. Empty when everything agrees.
create or replace function app.buying_integrity()
returns table (order_id uuid, budget numeric, posted numeric) language sql stable security definer set search_path = '' as $$
  select o.id, round((o.total - coalesce((select sum(amount) from public.buy_credits c where c.order_id = o.id and c.kind = 'credit' and c.state = 'verified'), 0)) * o.rate, 2), coalesce((select sum(p.amount) from public.buy_postings p where p.order_id = o.id and p.kind = 'commit' and p.source_type <> 'buy_payment'), 0) from public.buy_orders o where app.order_live(o.state) and o.state <> 'closed'
     and round((o.total - coalesce((select sum(amount) from public.buy_credits c where c.order_id = o.id and c.kind = 'credit' and c.state = 'verified'), 0)) * o.rate, 2) <> coalesce((select sum(p.amount) from public.buy_postings p where p.order_id = o.id and p.kind = 'commit' and p.source_type <> 'buy_payment'), 0)
$$;

-- ---------------------------------------------------------------------------------------------
-- Settings and catalogue
-- ---------------------------------------------------------------------------------------------
insert into public.policy_settings (key, value, description, status, source_ref) values
  ('buying.amount_rule', '"all_to_fin"', 'Who approves an order or payment. "all_to_fin": every amount goes to the financial approver. "ceiling": above the limit of buying.fin_ceiling management also decides.', 'proposed', 'Vol 06, decision PC01'),
  ('buying.fin_ceiling', '{}', 'Limit per currency for the financial approver alone, for example {"ETB": 500000}. Used only with the rule "ceiling". A currency without a limit is held.', 'open', 'Vol 06, decision PC01'),
  ('buying.linked_days', '30', 'Orders to the same supplier for the same project within these days are added together before the limit is checked.', 'proposed', 'Vol 06, decision PC01'),
  ('buying.block_overdue_advance', 'true', 'An employee with an overdue advance receives no new one.', 'proposed', 'Vol 06 p.14'),
  ('buying.answer_days', '3', 'Working days for a supplier to confirm an order before it is escalated.', 'proposed', 'Vol 06 p.9'),
  ('buying.case_days', '5', 'Working days to settle a supplier problem when no other date is given.', 'proposed', 'Vol 06 p.12'),
  ('buying.shipment_papers', '["Commercial invoice", "Packing list", "Transport document", "Certificate of origin"]', 'Papers listed when a sea or air shipment is planned. Confirm the current requirement with the customs agent for each shipment.', 'proposed', 'Vol 06 p.11');
insert into public.actions (code, title, matrix, initiator, decision, control, maker_may_decide, implemented, source_ref) values
  ('PR10', 'Stop order', 'purchasing', 'ACC / PM', 'FIN + PM', 'State the retained amount and evidence. Open a recovery case for money still held by the supplier.', false, true, 'Vol 06 PR10'),
  ('PR13', 'Factory inspection', 'purchasing', 'ENG', 'TEC / REV', 'Inspect against the current order version. The buyer does not inspect.', false, true, 'Vol 06 PR13'),
  ('PR18', 'Supplier settlement', 'purchasing', 'ACC / BUY', 'FIN, with TEC for a concession', 'Attach the supplier''s answer. Keep the case open until goods or money are settled.', false, true, 'Vol 06 PR18');
update public.form_definitions set entry_mode = 'native', native_path = '/purchasing' where id in ('F01', 'F02', 'F03', 'F04', 'F05', 'F06', 'F07', 'F08', 'F09', 'F10', 'F11', 'F13');
update public.actions set implemented = true where code in ('F01', 'F02', 'F03', 'F04', 'F05', 'F06', 'F07', 'F08', 'F09', 'F10', 'F11', 'F13');

-- ---------------------------------------------------------------------------------------------
-- Row level security and privileges. The tables hold prices beside open facts, so signed-in people
-- read them only through the functions above, which leave the prices out for everybody else.
-- ---------------------------------------------------------------------------------------------
do $$
declare t text; f record;
begin
  for t in select tablename from pg_tables where schemaname = 'public' and tablename like 'buy\_%' loop
    execute format('alter table public.%I enable row level security', t); execute format('revoke all on public.%I from public, anon, authenticated, service_role', t); execute format('grant select on public.%I to service_role', t);
  end loop;
  for f in select p.oid::regprocedure as sig from pg_proc p join pg_namespace n on n.oid = p.pronamespace where n.nspname in ('app', 'public')
              and (p.proacl is null or exists (select 1 from aclexplode(p.proacl) a where a.grantee = 0) or (n.nspname = 'app' and p.proname in ('my_work_stock', 'search_stock', 'get_stock_supply_stock', 'get_stock_demand_stock', 'gate_check_core', 'person_may_file_quality', 'person_can_read_document_stock', 'build_project_report_stock', 'build_process_report_stock', 'op_project_request_close_stock'))) loop
    execute 'revoke all on function ' || f.sig || ' from public, anon, authenticated, service_role';
  end loop;
  for f in select p.oid::regprocedure as sig from pg_proc p join pg_namespace n on n.oid = p.pronamespace where n.nspname = 'public' and p.proname in ('buying_overview', 'buying_choices', 'buy_page', 'get_buy_request', 'get_buy_round', 'get_buy_order', 'get_buy_shipment', 'get_buy_supplier', 'get_buy_budget', 'get_buy_payment', 'get_buy_case', 'get_project_buying', 'get_stock_supply', 'get_stock_demand', 'my_work', 'search') loop
    execute 'grant execute on function ' || f.sig || ' to authenticated';
  end loop;
end $$;
