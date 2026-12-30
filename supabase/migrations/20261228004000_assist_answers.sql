-- 0040 Volume 14, part 3: answers from records, report explanations, the model queue, pages and privileges
--
-- Rules carried here
--   * An answer comes from the function that owns the figure. Access is checked before the lookup and again when it is read.
--   * What a person may not open is never hinted at: not by a count, a name, a choice or an error.
--   * An answer changes nothing. Where work follows from it, it names the form that a person submits.
--   * A report is published first. An explanation with one unsupported number is not shown.
--   * A lost connection repeats the same job, never a second one.

create or replace function app.ai_claim(p_kind text, p_text text, p_type text default null, p_id uuid default null, p_ref text default null)
returns jsonb language sql immutable set search_path = '' as $$ select jsonb_build_array(jsonb_strip_nulls(jsonb_build_object('kind', p_kind, 'text', p_text, 'type', p_type, 'id', p_id, 'ref', p_ref))) $$;

create or replace function app.ai_source_ok(p_person uuid, p_type text, p_id uuid, p_project uuid)
returns boolean language sql stable security definer set search_path = '' as $$
  select case when p_id is null then true when p_type = 'document' then app.person_can_read_document(p_person, p_id) when p_type = 'task' then app.person_can_read_task(p_person, p_id) when p_type like 'com\_%' then app.can_read_com(p_type, p_id, p_person)
    when p_type = 'renewal' then app.person_can_read_renewal(p_person, p_id) when p_type in ('project', 'project_stock', 'project_quality', 'project_purchasing') then app.person_can_read_project(p_person, p_id) or app.stock_reads(p_id) when p_type = 'stock_item' then app.stock_reads(p_project) when p_type = 'defect' then app.person_can_read_project(p_person, p_project) else true end
$$;

create or replace function app.ai_topic(p_q text)
returns text language sql immutable set search_path = '' as $$
  select case when p_q ~* '(swap|exchange|change|replace|make|appoint).*(manager|approver|authority|technical|financial)' or p_q ~* '(manager|approver).*(swap|exchange|reverse)' then 'authority' when p_q ~* '\m(order|buy|purchase|request)\M' then 'order' when p_q ~* '\mvar[- ]?\d|variation' then 'variation'
    when p_q ~* '(drawing|revision|which plan)' then 'drawing' when p_q ~* '(position|point|installed|\mncr\M|on hold)' then 'position' when p_q ~* '(stock|available|free|units?\M|in store|how many|do we have|enough)' then 'stock' when p_q ~* '(progress|percent|%|complete)' then 'progress'
    when p_q ~* '(deadline|expir|renew|due date|when must)' then 'deadline' when p_q ~* '(next|to do|waiting for me|my work)' then 'next' else 'search' end
$$;

-- The amounts of one item at the places of one project, from the stock register.
create or replace function app.ai_stock(p_project uuid, p_item uuid)
returns table (present numeric, accepted numeric, held numeric, reserved numeric, free numeric) language sql stable security definer set search_path = '' as $$
  select coalesce(sum(b.a + b.h), 0), coalesce(sum(b.a), 0), coalesce(sum(b.h), 0), coalesce(sum(b.r), 0), coalesce(sum(greatest(b.f, 0)), 0) from (select
      coalesce((select sum(x.quantity) from public.stock_balances x join public.stock_batches t on t.id = x.batch_id where t.item_id = p_item and x.location_id = l.id and x.status = 'accepted'), 0) a,
      coalesce((select sum(x.quantity) from public.stock_balances x join public.stock_batches t on t.id = x.batch_id where t.item_id = p_item and x.location_id = l.id and x.status in ('inspection', 'quarantine', 'rejected')), 0) h,
      coalesce((select sum(r.open_quantity) from public.stock_reservations r where r.item_id = p_item and r.location_id = l.id), 0) r, app.stock_free(p_item, l.id) f from public.stock_locations l where l.project_id = p_project) b
$$;

create or replace function app.op_assist_ask(p_actor uuid, p jsonb)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare
  q text := btrim(coalesce(p ->> 'question', '')); n text := coalesce(app.normalize(p ->> 'question'), ''); v_topic text := coalesce(app.j_text(p, 'topic'), app.ai_topic(p ->> 'question')); v_project uuid := app.j_uuid(p, 'project_id'); pr public.projects; c jsonb := '[]'::jsonb; v_state text := 'answered'; v_options jsonb;
  a public.ai_answers; r record; s record; v_item uuid := app.j_uuid(p, 'item_id'); v_need numeric := app.j_num(p, 'quantity'); v_code text := app.j_text(p, 'code'); v_ids uuid[]; v_n int; j jsonb;
begin
  perform app.require_fields(p, 'question'); if not app.ai_on('AI10') then perform app.fail('policy_hold', 'Answers are paused. ' || (select manual_path from public.ai_services where code = 'AI10')); end if; if length(q) > 600 then perform app.fail('invalid_input', 'Ask in fewer words.'); end if;
  if v_topic not in ('authority', 'order', 'variation', 'drawing', 'position', 'stock', 'progress', 'deadline', 'next', 'search') then perform app.fail('invalid_input', 'Choose a subject.'); end if;
  if v_project is not null and not (app.person_can_read_project(p_actor, v_project) or app.stock_reads(v_project)) then perform app.fail('not_found', 'This item is unavailable.'); end if;
  -- the project is taken from the words only when exactly one readable project fits. Otherwise the person chooses among their own.
  if v_project is null and v_topic in ('order', 'variation', 'drawing', 'position', 'stock', 'progress') then
    select array_agg(x.id) into v_ids from public.projects x where x.ref is not null and (position(app.normalize(x.ref) in n) > 0 or (length(coalesce(app.normalize(x.name), '')) >= 5 and position(app.normalize(x.name) in n) > 0)) and (app.person_can_read_project(p_actor, x.id) or (v_topic in ('stock', 'order') and app.stock_reads(x.id)));
    if cardinality(v_ids) = 1 then v_project := v_ids[1]; else
      v_state := 'choose'; select coalesce(jsonb_agg(jsonb_build_object('field', 'project_id', 'id', x.id, 'label', x.ref || ' ' || x.name) order by x.ref desc), '[]'::jsonb) into v_options from public.projects x where x.ref is not null and x.stage not in ('closed', 'unsuccessful', 'terminated') and (app.person_can_read_project(p_actor, x.id) or (v_topic in ('stock', 'order') and app.stock_reads(x.id))); c := app.ai_claim('missing', 'Which project do you mean?'); end if;
  end if;
  if v_project is not null then select * into pr from public.projects where id = v_project; end if;

  if v_state = 'answered' then case v_topic
  when 'authority' then
    c := app.ai_claim('verified', 'Nothing was changed. A message cannot change who decides.') || app.ai_claim('proposal', 'Open "Who decides" and propose the change with its dates and reason. It counts only after both managers have confirmed it.', 'routing');
  when 'next' then
    select app.my_work_office() into j; v_n := 0;
    for r in select x from jsonb_array_elements(coalesce(j -> 'next', '[]'::jsonb)) x limit 5 loop v_n := v_n + 1; c := c || app.ai_claim('verified', (r.x ->> 'action') || ': ' || coalesce(r.x ->> 'title', '') || coalesce('. Due ' || case when length(r.x ->> 'due_at') = 10 then to_char((r.x ->> 'due_at')::date, 'DD Mon YYYY') else to_char((r.x ->> 'due_at')::timestamptz at time zone 'Africa/Addis_Ababa', 'DD Mon YYYY HH24:MI') end, ''), r.x ->> 'type', (r.x ->> 'id')::uuid, r.x ->> 'ref'); end loop;
    if v_n = 0 then c := app.ai_claim('verified', 'Nothing waits for you.'); end if;
  when 'progress' then
    j := app.project_progress(v_project);
    if j ->> 'status' = 'ok' then c := app.ai_claim('verified', 'Accepted progress is ' || app.ai_say((j ->> 'accepted_pct')::numeric) || '%.', 'project', v_project, pr.ref); else v_state := 'unknown'; c := app.ai_claim('missing', 'Progress cannot be stated. ' || (j ->> 'reason'), 'project', v_project, pr.ref); end if;
    for r in select w.id, w.code, w.name, w.unit, w.baseline_quantity b, w.accepted_quantity k, count(t.id) filter (where t.state in ('reported', 'verified')) f, count(t.id) filter (where t.state = 'accepted') t, count(t.id) t_all from public.work_packages w left join public.install_points t on t.package_id = w.id where w.project_id = v_project and w.state <> 'cancelled' group by w.id order by w.code loop
      if r.t_all > 0 then c := c || app.ai_claim('verified', r.code || ' ' || r.name || ': ' || (r.f + r.t) || ' fitted, ' || r.t || ' accepted.' || case when r.f > 0 then ' Fitted work counts only after it is accepted.' else '' end, 'project_quality', v_project, pr.ref);
      elsif r.b is not null then c := c || app.ai_claim('verified', r.code || ' ' || r.name || ': ' || app.ai_say(coalesce(r.k, 0)) || ' of ' || app.ai_say(r.b) || ' ' || coalesce(r.unit, '') || ' accepted.', 'project', v_project, pr.ref); end if; end loop;
    if pr.is_paused then c := c || app.ai_claim('observation', 'The project is paused: ' || coalesce(pr.pause_reason, 'no reason recorded') || '.', 'project', v_project, pr.ref); end if;
  when 'position' then
    v_code := coalesce(v_code, substring(q from '(?i)(?:position|point)\s+([A-Za-z0-9._-]*\d[A-Za-z0-9._-]*)')); select array_agg(t.id) into v_ids from public.install_points t where t.project_id = v_project and v_code is not null and (app.normalize(t.code) = app.normalize(v_code) or ltrim(substring(t.code from '\d+$'), '0') = ltrim(v_code, '0'));
    if v_ids is null then v_state := 'unknown'; c := app.ai_claim('missing', case when v_code is null then 'Write the number of the position, for example "position 17".' else 'No position ' || v_code || ' is on record in this project.' end, 'project_quality', v_project, pr.ref); else
      for r in select t.*, w.code pcode, w.name pname, z.installed_on, z.serial from public.install_points t join public.work_packages w on w.id = t.package_id left join public.installations z on z.id = t.installation_id where t.id = any (v_ids) order by t.code loop
        c := c || app.ai_claim('verified', r.code || ', ' || r.item || ' (' || r.pcode || ' ' || r.pname || '): ' || case r.state when 'open' then 'not installed yet' when 'reported' then 'installed, waits for the check' when 'failed' then 'the check failed' when 'verified' then 'checked, waits for acceptance' else 'accepted' end || coalesce(', installed ' || to_char(r.installed_on, 'DD Mon YYYY'), '') || '.', 'project_quality', v_project, pr.ref); v_n := 0;
        for s in select id, ref, title, state from public.defects where point_id = r.id and state not in ('closed', 'no_defect') loop v_n := v_n + 1; c := c || app.ai_claim('verified', 'It is on hold: ' || s.title || '.', 'defect', s.id, s.ref); end loop;
        if v_n > 0 then c := c || app.ai_claim('proposal', 'Work after this position waits until the defect is closed.', 'project_quality', v_project, pr.ref); end if; end loop; end if;
  when 'variation' then
    v_code := coalesce(v_code, substring(q from '(?i)(LC-[A-Z]+-[0-9-]+|VAR[- ]?[0-9]+)')); v_n := 0;
    for r in select v.*, t.currency from public.com_variations v join public.com_contracts t on t.id = v.contract_id where t.project_id = v_project and app.can_read_com('com_variation', v.id, p_actor) and (v_code is null or app.normalize(v.ref) = app.normalize(v_code) or ltrim(substring(v.ref from '\d+$'), '0') = ltrim(substring(v_code from '\d+$'), '0') or position(app.normalize(v_code) in coalesce(app.normalize(v.title), '')) > 0) order by v.created_at limit 6 loop v_n := v_n + 1;
      if app.com_money(p_actor, v_project) then
        select coalesce(sum(x.sought), 0) o, coalesce(sum(x.accepted), 0) k, coalesce(sum(x.undecided), 0) u, count(*) z into s from app.com_offer_sums x where x.subject_id = r.id and x.unit = 'money';
        c := c || app.ai_claim('verified', r.title || ': ' || case when s.z = 0 then 'no offer was sent to the client yet.' else 'offered ' || app.ai_say(s.o) || ', accepted ' || app.ai_say(s.k) || ', undecided ' || app.ai_say(s.u) || ' ' || r.currency || '.' end, 'com_variation', r.id, r.ref);
        if s.k <> 0 then c := c || app.ai_claim('verified', 'Accepted is not paid. ' || case when exists (select 1 from public.com_receipts x where x.contract_id = r.contract_id and x.state = 'verified') then 'Receipts are recorded for the whole contract. See which certificate they pay.' else 'No verified receipt is linked to this contract.' end, 'com_contract', r.contract_id, (select ref from public.com_contracts where id = r.contract_id)); end if;
      else c := c || app.ai_claim('verified', r.title || ' is on record.', 'com_variation', r.id, r.ref); end if; end loop;
    if v_n = 0 then v_state := 'unknown'; c := app.ai_claim('missing', 'I found no matching variation in the records you can open.'); end if;
  when 'drawing' then
    v_code := coalesce(v_code, substring(q from '(?i)(?:zone|area)\s+([A-Za-z0-9._-]+)')); v_n := 0;
    for r in select i.*, d.title, d.ref dref, v.label, (select case when x.acknowledged_at is not null then 'You confirmed its receipt.' else 'You have not confirmed its receipt yet.' end from public.document_issue_recipients x where x.issue_id = i.id and x.person_id = p_actor limit 1) mine from public.document_issues i join public.documents d on d.id = i.document_id join public.document_revisions v on v.id = i.revision_id
             where i.project_id = v_project and i.status = 'current' and (app.person_can_read_document(p_actor, d.id) or app.person_is_issue_recipient(p_actor, v.id)) and (v_code is null or i.zone is null or i.zone ~* ('\m' || regexp_replace(v_code, '([^A-Za-z0-9])', '\\\1', 'g') || '\M')) order by i.zone nulls last, d.title limit 8 loop v_n := v_n + 1;
      c := c || app.ai_claim('verified', r.title || ', version ' || r.label || ', released for ' || lower(r.purpose) || coalesce(', ' || r.zone, '') || '. ' || coalesce(r.mine, 'It was not sent to you.'), 'document', r.document_id, r.dref); end loop;
    if v_n = 0 then v_state := 'unknown'; c := app.ai_claim('missing', 'I found no released drawing for this place in the records you can open. Ask document control before you build.'); end if;
  when 'deadline' then v_n := 0;
    for r in select x.id, x.ref, x.title, x.deadline from public.renewals x where x.state = 'active' and x.deadline is not null and x.deadline <= app.business_date() + 60 and app.person_can_read_renewal(p_actor, x.id) and (v_project is null or x.project_id = v_project) order by x.deadline limit 6 loop v_n := v_n + 1; c := c || app.ai_claim('verified', r.title || ': ' || to_char(r.deadline, 'DD Mon YYYY') || case when r.deadline < app.business_date() then ' (late)' else '' end || '.', 'renewal', r.id, r.ref); end loop;
    for r in select k.id, k.ref, k.state, coalesce(k.due_at, k.earliest_at) d, t.project_id pj from public.com_clocks k join public.com_contracts t on t.id = k.contract_id where k.state in ('unverified', 'running') and coalesce(k.due_at, k.earliest_at) < now() + interval '60 days' and (v_project is null or t.project_id = v_project) and app.can_read_com('com_clock', k.id, p_actor) order by 4 limit 6 loop v_n := v_n + 1; c := c || app.ai_claim(case when r.state = 'running' then 'verified' else 'observation' end, 'Contract deadline: ' || to_char(r.d at time zone 'Africa/Addis_Ababa', 'DD Mon YYYY HH24:MI') || case when r.state = 'unverified' then '. Not verified yet. Treat it as real until the contract owner has checked it.' else '.' end, 'com_clock', r.id, r.ref); end loop;
    if v_n = 0 then v_state := 'unknown'; c := app.ai_claim('missing', 'I found no recorded deadline in the next 60 days in the records you can open.'); end if;
  when 'search' then v_n := 0;
    for r in select d.id, d.ref, d.title from public.documents d where d.status = 'active' and (v_project is null or d.project_id = v_project) and exists (select 1 from regexp_split_to_table(lower(q), '[^[:alnum:]]+') w where length(w) >= 4 and w not in ('what', 'where', 'when', 'which', 'does', 'have', 'show', 'find', 'about', 'with', 'from', 'this', 'that', 'there', 'project') and position(w in lower(d.title)) > 0) and app.person_can_read_document(p_actor, d.id) order by d.updated_at desc limit 8 loop v_n := v_n + 1; c := c || app.ai_claim('observation', r.title, 'document', r.id, r.ref); end loop;
    if v_n > 0 then c := app.ai_claim('missing', 'I cannot answer this from a register. These records have matching titles. Open them to check.') || c; else c := app.ai_claim('missing', 'I cannot verify an answer from the records you can open. Choose a subject, or ask the owner of the work.'); end if; v_state := 'unknown';
  else -- stock and order
    if not app.stock_reads(v_project) then v_state := 'unknown'; c := app.ai_claim('missing', 'I cannot verify this from the records you can open.'); else
      if v_item is null then select array_agg(distinct x.id) into v_ids from public.stock_items x where x.state <> 'retired' and (exists (select 1 from public.stock_demands d where d.item_id = x.id and d.project_id = v_project) or exists (select 1 from public.stock_balances b join public.stock_batches t on t.id = b.batch_id join public.stock_locations l on l.id = b.location_id where t.item_id = x.id and l.project_id = v_project and b.quantity > 0))
          and (position(app.normalize(x.name) in n) > 0 or position(app.normalize(x.ref) in n) > 0 or (x.model is not null and length(app.normalize(x.model)) >= 3 and position(app.normalize(x.model) in n) > 0) or exists (select 1 from unnest(x.aliases) y where length(app.normalize(y)) >= 3 and position(app.normalize(y) in n) > 0)); if cardinality(v_ids) = 1 then v_item := v_ids[1]; end if; end if;
      if v_item is null then v_state := 'choose'; c := app.ai_claim('missing', 'Which item do you mean?'); select coalesce(jsonb_agg(jsonb_build_object('field', 'item_id', 'id', x.id, 'label', x.name) order by x.name), '[]'::jsonb) into v_options from public.stock_items x where x.state <> 'retired' and (exists (select 1 from public.stock_demands d where d.item_id = x.id and d.project_id = v_project) or exists (select 1 from public.stock_balances b join public.stock_batches t on t.id = b.batch_id join public.stock_locations l on l.id = b.location_id where t.item_id = x.id and l.project_id = v_project and b.quantity > 0));
        if v_options = '[]'::jsonb then v_state := 'unknown'; c := app.ai_claim('missing', 'No stock is recorded at the places of this project.', 'project_stock', v_project, pr.ref); end if;
      else
        select * into r from public.stock_items where id = v_item; if not found then perform app.fail('not_found', 'This item is unavailable.'); end if; select * into s from app.ai_stock(v_project, v_item); v_need := coalesce(v_need, replace(substring(regexp_replace(q, '(?i)LC-[A-Z0-9-]+|PO-?\s*\d+', '', 'g') from '\m\d[\d,]*(?:\.\d+)?\M'), ',', '')::numeric);
        c := app.ai_claim('verified', r.name || ': ' || app.ai_say(s.present) || ' ' || r.unit || ' on site, ' || app.ai_say(s.accepted) || ' accepted, ' || app.ai_say(s.held) || ' on hold, ' || app.ai_say(s.reserved) || ' reserved, ' || app.ai_say(s.free) || ' free.', 'project_stock', v_project, pr.ref);
        if v_need is not null then c := c || app.ai_claim('verified', case when s.free >= v_need then app.ai_say(v_need) || ' are available.' else app.ai_say(v_need) || ' are needed and ' || app.ai_say(s.free) || ' are free: ' || app.ai_say(v_need - s.free) || ' short.' end, 'project_stock', v_project, pr.ref); end if;
        if s.held > 0 then c := c || app.ai_claim('observation', app.ai_say(s.held) || ' on hold cannot be used until an inspector accepts them.', 'project_stock', v_project, pr.ref); end if;
        if v_topic = 'order' or s.free < v_need then c := c || app.ai_claim('proposal', 'Nothing was reserved or ordered. ' || case when s.free < v_need then 'To buy ' || app.ai_say(v_need - s.free) || ', prepare a purchase request and send it yourself.' else 'Prepare a purchase request yourself if you still need more.' end, 'project_purchasing', v_project, pr.ref); end if;
      end if; end if;
  end case; end if;
  insert into public.ai_answers (ref, person_id, project_id, topic, question, asked, claims, state) values (app.next_ref('ai_answer', 'LC-AN', 6), p_actor, v_project, v_topic, q, jsonb_strip_nulls(jsonb_build_object('item_id', v_item, 'quantity', v_need, 'code', v_code, 'options', v_options)), c, v_state) returning * into a;
  return jsonb_build_object('answer_id', a.id, 'ref', a.ref, 'state', a.state);
end $$;

-- ---------------------------------------------------------------------------------------------
-- Report explanations
-- ---------------------------------------------------------------------------------------------
create or replace function app.ai_numbers(p_text text)
returns text[] language sql immutable set search_path = '' as $$ select coalesce(array_agg(distinct trim_scale(replace(m[1], ',', '')::numeric)::text), '{}') from regexp_matches(coalesce(p_text, ''), '(\d[\d,]*(?:\.\d+)?)', 'g') m $$;

create or replace function app.ai_withdraw(p_actor uuid, x public.ai_explanations, p_reason text)
returns void language plpgsql security definer set search_path = '' as $$
declare v_on date; v_who uuid;
begin
  update public.ai_explanations set state = 'withdrawn', withdrawn_by = p_actor, withdrawn_at = now(), reason = btrim(p_reason) where id = x.id and state = 'published'; if not found then return; end if; select business_date into v_on from public.reports where id = x.report_id;
  for v_who in select person_id from public.ai_views where explanation_id = x.id union select owner_id from public.ai_services where code = 'AI11' and owner_id is not null loop perform app.notify(v_who, 'alert', 'A report explanation was wrong. Use the report itself', 'Report of ' || to_char(v_on, 'DD Mon YYYY') || ', edition ' || x.edition || '. The report did not change.', 'report', x.report_id, null, 'explanation', 'ai-withdrawn:' || x.id::text || ':' || v_who::text); end loop;
  perform app.log_event(p_actor, 'AI11.WITHDRAW', 'report', x.report_id, null, null, 'published', 'withdrawn', x.edition, p_reason, jsonb_build_object('readers', (select count(*) from public.ai_views where explanation_id = x.id)));
end $$;
create or replace function app.op_assist_show(p_actor uuid, p jsonb)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare x public.ai_explanations;
begin
  select * into x from public.ai_explanations where id = app.j_uuid(p, 'explanation_id'); if not found or not app.person_can_read_report(p_actor, x.report_id) or x.state <> 'published' then perform app.fail('not_found', 'This item is unavailable.'); end if;
  insert into public.ai_views (explanation_id, person_id) values (x.id, p_actor) on conflict do nothing; return jsonb_build_object('explanation_id', x.id);
end $$;
create or replace function app.op_assist_wrong(p_actor uuid, p jsonb)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare x public.ai_explanations; a public.ai_answers; v_owner uuid;
begin
  perform app.require_fields(p, 'reason');
  if app.j_uuid(p, 'answer_id') is not null then select * into a from public.ai_answers where id = app.j_uuid(p, 'answer_id') and person_id = p_actor for update; if not found then perform app.fail('not_found', 'This item is unavailable.'); end if; if a.state = 'withdrawn' then perform app.fail('invalid_transition', 'You already reported this answer.'); end if;
    update public.ai_answers set state = 'withdrawn', wrong_note = btrim(p ->> 'reason') where id = a.id; select coalesce(owner_id, (select y from app.people_with_role('IT') y limit 1)) into v_owner from public.ai_services where code = 'AI10';
    -- the owner sees the topic and the complaint, not the answer: it may hold records the owner cannot open
    if v_owner is not null then perform app.notify(v_owner, 'action', 'An answer was reported as wrong', p ->> 'reason', 'ai_service', (select id from public.ai_services where code = 'AI10'), 'AI10', 'wrong', 'ai-wrong-answer:' || a.id::text); end if;
    perform app.log_event(p_actor, 'AI10.WRONG', 'ai_answer', a.id, a.ref, a.project_id, a.state, 'withdrawn', null, p ->> 'reason'); return jsonb_build_object('answer_id', a.id); end if;
  select * into x from public.ai_explanations where id = app.j_uuid(p, 'explanation_id') for update; if not found or not app.person_can_read_report(p_actor, x.report_id) then perform app.fail('not_found', 'This item is unavailable.'); end if; if x.state <> 'published' then perform app.fail('invalid_transition', 'This explanation was already withdrawn.'); end if;
  perform app.ai_withdraw(p_actor, x, p ->> 'reason'); return jsonb_build_object('explanation_id', x.id);
end $$;

-- ---------------------------------------------------------------------------------------------
-- The queue of the language model. The worker asks for a job, and hands back fields or a fault.
-- ---------------------------------------------------------------------------------------------
create or replace function app.ai_tick()
returns jsonb language plpgsql security definer set search_path = '' as $$
declare e record; v_provider uuid; v_made int := 0; v_moved int := 0; j record;
begin
  delete from public.ai_answers where created_at < now() - make_interval(days => app.policy_int('assist.answer_days', 30));
  v_provider := app.ai_model_for('AI11', 'TEAM');
  if v_provider is not null then
    for e in select x.id, x.edition, x.report_id, r.project_id, s.config_id, c.version from public.report_editions x join public.reports r on r.id = x.report_id and r.current_edition = x.edition and r.produced and r.scope_type in ('project', 'process') cross join public.ai_services s join public.ai_configs c on c.id = s.config_id where s.code = 'AI11' and x.generated_at > now() - interval '24 hours' and not exists (select 1 from public.ai_jobs q where q.edition_id = x.id) limit 100 loop
      insert into public.ai_jobs (ref, retry_key, service_code, purpose, edition_id, project_id, state, mode, config_id, provider_id, model, rule_version, next_try_at) values (app.next_ref('ai_job', 'LC-DR', 6), concat_ws(':', 'AI11', e.id, 'explain', 'v' || e.version), 'AI11', 'explain', e.id, e.project_id, 'received', 'model', e.config_id, v_provider, (select model from public.ai_providers where id = v_provider), app.ai_rules(), now()); v_made := v_made + 1; end loop; end if;
  -- work that nobody picked up goes to its person. Without this the queue would hide it.
  if app.ai_on('AI12') then for j in select id from public.ai_jobs where state = 'received' and purpose = 'read' and (due_at < now() + interval '2 hours' or created_at < now() - interval '4 hours') loop perform app.ai_to_person(j.id, 'waiting'); v_moved := v_moved + 1; end loop; end if;
  return jsonb_build_object('explanations', v_made, 'to_people', v_moved);
end $$;

create or replace function public.worker_claim_ai(p_limit int default 5)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare j public.ai_jobs; v jsonb := '[]'::jsonb; v_class text; v_provider public.ai_providers; v_lease uuid;
begin
  perform set_config('app.actor_id', coalesce(app.bot_id()::text, ''), true);
  for j in select * from public.ai_jobs where state = 'received' and mode = 'model' and next_try_at <= now() and (lease_until is null or lease_until < now()) order by (kind_code = 'notice') desc nulls last, purpose = 'explain', due_at nulls last, created_at limit least(p_limit, 10) for update skip locked loop
    v_class := case when j.purpose = 'explain' then 'TEAM' else (select access_class from public.documents where id = j.document_id) end; select * into v_provider from public.ai_providers where id = app.ai_model_for(j.service_code, v_class);
    -- permission, class and access are read again now, not when the job was made
    if v_provider.id is null then if j.purpose = 'read' then perform app.ai_to_person(j.id, 'not_permitted'); else update public.ai_jobs set state = 'withheld', error_kind = 'not_permitted', next_try_at = null where id = j.id; end if; continue; end if;
    if j.purpose = 'read' and (j.owner_id is null or not app.person_can_read_document(j.owner_id, j.document_id)) then update public.ai_jobs set owner_id = null where id = j.id; perform app.ai_to_person(j.id, 'access'); continue; end if;
    v_lease := gen_random_uuid(); update public.ai_jobs set lease = v_lease, lease_until = now() + interval '15 minutes', attempts = attempts + 1, provider_id = v_provider.id, model = v_provider.model where id = j.id;
    v := v || jsonb_build_object('job_id', j.id, 'ref', j.ref, 'lease', v_lease, 'purpose', j.purpose, 'model', v_provider.model, 'instructions', (select instructions from public.ai_configs where id = j.config_id), 'kind', (select label from public.ai_kinds where code = j.kind_code),
      'fields', case when j.purpose = 'read' then (select jsonb_agg(jsonb_build_object('key', d.key, 'label', d.label, 'kind', d.kind, 'line', d.line) order by d.pos) from app.ai_defs(j.kind_code) d) end, 'files', case when j.purpose = 'read' then (select coalesce(jsonb_agg(jsonb_build_object('bucket', f.bucket, 'path', f.storage_path, 'mime_type', f.mime_type, 'size', f.size_bytes) order by f.file_index), '[]'::jsonb) from public.document_files f where f.revision_id = j.revision_id and f.state = 'registered') end,
      'report', case when j.purpose = 'explain' then (select x.content || jsonb_build_object('edition', x.edition, 'date', r.business_date, 'missing', x.missing_inputs) from public.report_editions x join public.reports r on r.id = x.report_id where x.id = j.edition_id) end); end loop;
  return v;
end $$;

create or replace function public.worker_ai_fail(p_job uuid, p_lease uuid, p_kind text, p_permanent boolean default false, p_usage jsonb default null)
returns void language plpgsql security definer set search_path = '' as $$
declare j public.ai_jobs; v_wait int[] := array[1, 5, 30, 120];
begin
  perform set_config('app.actor_id', coalesce(app.bot_id()::text, ''), true); select * into j from public.ai_jobs where id = p_job for update; if j.id is null or j.lease is distinct from p_lease or j.state <> 'received' then return; end if;
  update public.ai_jobs set lease = null, lease_until = null, error_kind = left(p_kind, 40), usage = coalesce(p_usage, usage), next_try_at = now() + make_interval(mins => v_wait[least(attempts, 4)]) where id = j.id;
  if p_kind in ('sign_in', 'billing', 'configuration') then perform app.raise_exception_case('ai_model', 'ai_service', (select id from public.ai_services where code = 'AI12'), 'AI12', null, 'The language model cannot be reached. People continue by hand.', 'IT checks the key, the account and the model name.', 'ai-model', (select x from app.people_with_role('IT') x limit 1)); end if;
  if p_permanent or j.attempts >= app.policy_int('assist.max_attempts', 5) then if j.purpose = 'read' then perform app.ai_to_person(j.id, left(p_kind, 40)); else update public.ai_jobs set state = 'withheld', next_try_at = null where id = j.id; end if; end if;
end $$;

create or replace function public.worker_ai_result(p_job uuid, p_lease uuid, p_result jsonb, p_usage jsonb default null)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare j public.ai_jobs; x jsonb; d record; v jsonb; v_row int; v_doubt text; v_bad text[]; v_known text[]; e public.report_editions; v_first boolean;
begin
  perform set_config('app.actor_id', coalesce(app.bot_id()::text, ''), true); select * into j from public.ai_jobs where id = p_job for update; if j.id is null or j.lease is distinct from p_lease or j.state <> 'received' then return jsonb_build_object('state', 'ignored'); end if;
  if j.purpose = 'explain' then
    select * into e from public.report_editions where id = j.edition_id; if app.j_text(p_result, 'en') is null or app.j_text(p_result, 'am') is null or (select count(*) from jsonb_object_keys(p_result)) <> 2 then perform public.worker_ai_fail(p_job, p_lease, 'format', false, p_usage); return jsonb_build_object('state', 'rejected'); end if;
    v_known := app.ai_numbers(e.content::text || ' ' || e.edition || ' ' || (select to_char(business_date, 'YYYY MM DD') from public.reports where id = e.report_id) || ' ' || jsonb_array_length(e.missing_inputs)); select array_agg(n) into v_bad from unnest(app.ai_numbers((p_result ->> 'en') || ' ' || (p_result ->> 'am'))) n where not n = any (v_known);
    insert into public.ai_explanations (job_id, report_id, edition, texts, state, unsupported) values (j.id, e.report_id, e.edition, jsonb_build_object('en', left(p_result ->> 'en', 2000), 'am', left(p_result ->> 'am', 2000)), case when v_bad is null then 'published' else 'withheld' end, coalesce(v_bad, '{}')) on conflict (job_id) do nothing;
    update public.ai_jobs set state = case when v_bad is null then 'done' else 'withheld' end, stage = 'prepared', error_kind = case when v_bad is not null then 'unsupported_number' end, prepared_at = now(), usage = p_usage, lease = null, lease_until = null, next_try_at = null where id = j.id; perform app.resolve_exception_case('ai-model', app.bot_id(), 'The language model answers again.'); return jsonb_build_object('state', case when v_bad is null then 'published' else 'withheld' end);
  end if;
  -- one unknown field makes the whole answer invalid. Nothing in a document can add a field, a person or an action.
  if jsonb_typeof(p_result -> 'fields') is distinct from 'array' or jsonb_array_length(p_result -> 'fields') > 2000 or exists (select 1 from jsonb_object_keys(p_result) k where k <> 'fields') or exists (select 1 from jsonb_array_elements(p_result -> 'fields') y where jsonb_typeof(y) <> 'object'
       or coalesce(y ->> 'row', '') !~ '^\d{1,3}$' or not exists (select 1 from app.ai_defs(j.kind_code) k where k.key = y ->> 'key' and k.line = ((y ->> 'row')::int > 0)) or exists (select 1 from jsonb_object_keys(y) k where k not in ('key', 'row', 'original', 'value', 'unit', 'page', 'doubt'))) then
    perform public.worker_ai_fail(p_job, p_lease, 'format', false, p_usage); return jsonb_build_object('state', 'rejected'); end if;
  for x in select value from jsonb_array_elements(p_result -> 'fields') loop
    v_row := (x ->> 'row')::int; select * into d from app.ai_defs(j.kind_code) k where k.key = x ->> 'key'; continue when app.j_text(x, 'original') is null and app.j_text(x, 'value') is null and app.j_text(x, 'doubt') is null; perform app.ai_lines(j.id, j.kind_code, v_row);
    v := app.ai_value(d.kind, coalesce(app.j_text(x, 'value'), app.j_text(x, 'original')));
    -- the printed text decides: a clean looking date from an ambiguous print stays in doubt
    if d.kind = 'date' and app.j_text(x, 'original') is not null and app.ai_value('date', x ->> 'original') ->> 'doubt' like 'Day and month%' then v := app.ai_value('date', x ->> 'original'); end if;
    v_doubt := coalesce(app.j_text(x, 'doubt'), v ->> 'doubt', case when app.j_text(x, 'original') is null or x ->> 'page' is null then 'The place in the document is not shown. Find it before you accept.' end);
    update public.ai_fields set original = left(x ->> 'original', 2000), proposed = left(v ->> 'value', 2000), unit = left(app.j_text(x, 'unit'), 40), page = case when x ->> 'page' ~ '^\d{1,4}$' then (x ->> 'page')::int end, doubt = left(v_doubt, 400) where job_id = j.id and row_no = v_row and key = d.key and state = 'open'; end loop;
  v_first := j.kind_code <> 'notice'; update public.ai_jobs set state = 'review', stage = 'prepared', prepared_at = now(), usage = p_usage, error_kind = null, lease = null, lease_until = null, next_try_at = null, version = version + 1 where id = j.id;
  perform app.ai_note(j.id, null, app.bot_id(), 'prepared'); if v_first then perform app.ai_tell(j.id); end if; perform app.resolve_exception_case('ai-model', app.bot_id(), 'The language model answers again.');
  perform app.log_event(app.bot_id(), 'AI.PREPARED', 'ai_job', j.id, j.ref, j.project_id, 'received', 'review', null, null, jsonb_build_object('model', j.model)); return jsonb_build_object('state', 'review');
end $$;

alter function app.fire_timer(public.timers) rename to fire_timer_office;
create or replace function app.fire_timer(tm public.timers)
returns void language plpgsql security definer set search_path = '' as $$
declare i public.ai_intakes; j public.ai_jobs; v_who uuid; v_ref text; v_id uuid; v_project uuid; v_list uuid[]; v_text text;
begin
  if tm.subject_type not in ('ai_intake', 'ai_job') then perform app.fire_timer_office(tm); return; end if;
  if tm.subject_type = 'ai_intake' then select * into i from public.ai_intakes where id = tm.subject_id; if i.id is null or i.state not in ('review', 'returned') then return; end if; v_ref := i.ref; v_id := i.id; v_list := array[case when i.state = 'returned' then i.submitted_by end, i.owner_id]; v_text := 'A received file is not settled yet';
  else select * into j from public.ai_jobs where id = tm.subject_id; if j.id is null or j.state not in ('received', 'review', 'returned', 'verified') then return; end if; v_ref := j.ref; v_id := j.id; v_project := j.project_id; v_list := array[case when j.state = 'returned' then j.return_to end, j.owner_id, (select owner_id from public.ai_services where code = j.service_code)]; v_text := case when j.state = 'verified' then 'A checked document waits for its next step' else 'A document is not checked yet' end; end if;
  for v_who in select x from unnest(v_list) x where x is not null union select x from app.people_with_role('MGT') x loop perform app.notify(v_who, case when v_who = any (v_list) then 'reminder' else 'escalation' end, v_text, v_ref, tm.subject_type, v_id, v_ref, 'late', 'timer:' || tm.id::text || ':' || v_who::text, tm.fire_at); end loop;
end $$;

-- Same tick as before, with this module and the switch for recurring work in it. Reminders have no switch.
create or replace function public.worker_tick()
returns jsonb language plpgsql security definer set search_path = '' as $$
declare v_run bigint; v_details jsonb := '{}'::jsonb; v_date date; v_today date := app.business_date(); v_routing int; v_timers int; v_closed int := 0; v_reports jsonb := '[]'::jsonb; v_renewals jsonb := '{"paused": true}'::jsonb; v_office jsonb := '{"paused": true}'::jsonb; v_assist jsonb; t record;
begin
  insert into public.job_runs (job) values ('tick') returning id into v_run;
  begin
    perform set_config('app.actor_id', coalesce(app.bot_id()::text, ''), true); v_routing := app.routing_tick();
    if app.ai_on('AI03') then
      begin v_office := app.office_tick();
      exception when others then v_office := jsonb_build_object('error', left(sqlerrm, 300)); perform app.raise_exception_case('office_worker', 'worker', null, 'OFFICE', null, 'The office part of the automatic run failed.', 'IT checks the last run. ' || left(sqlerrm, 200), 'office-worker'); end;
      if not v_office ? 'error' then perform app.resolve_exception_case('office-worker', null, 'The automatic run works again.'); end if; v_renewals := app.renewal_tick(); end if;
    v_timers := app.fire_due_timers();
    for t in select id from public.tasks where state = 'approved' loop if app.task_try_close(t.id, app.bot_id()) then v_closed := v_closed + 1; end if; end loop;
    -- catch up missed days after an outage, oldest first. Existing runs are skipped.
    for v_date in select d::date from generate_series(v_today - 7, v_today, interval '1 day') d loop
      if now() >= app.report_cutoff(v_date) and v_date >= coalesce((select min(app.business_date(created_at)) from public.companies), v_today) and not exists (select 1 from public.report_runs where business_date = v_date) then v_reports := v_reports || jsonb_build_array(app.generate_daily_reports(v_date)); end if; end loop;
    -- last, and on its own: explanations and suggestions can fail without touching reminders or reports
    begin v_assist := app.ai_tick();
    exception when others then v_assist := jsonb_build_object('error', left(sqlerrm, 300)); perform app.raise_exception_case('ai_worker', 'worker', null, 'ASSIST', null, 'The assistance part of the automatic run failed.', 'IT checks the last run. ' || left(sqlerrm, 200), 'ai-worker'); end;
    if not v_assist ? 'error' then perform app.resolve_exception_case('ai-worker', null, 'The automatic run works again.'); end if;
    v_details := jsonb_build_object('routing_changes', v_routing, 'timers_fired', v_timers, 'tasks_closed', v_closed, 'reports', v_reports, 'renewals', v_renewals, 'office', v_office, 'assist', v_assist); update public.job_runs set finished_at = now(), ok = true, details = v_details where id = v_run;
  exception when others then
    update public.job_runs set finished_at = now(), ok = false, details = jsonb_build_object('error', left(sqlerrm, 500)) where id = v_run;
    v_details := jsonb_build_object('error', left(sqlerrm, 500));
  end;
  return v_details || jsonb_build_object('run_id', v_run);
end $$;

-- ---------------------------------------------------------------------------------------------
-- What waits for one person, and search
-- ---------------------------------------------------------------------------------------------
create or replace function app.ai_next(m uuid)
returns table (rank int, type text, id uuid, ref text, title text, action text, due_at timestamptz, since timestamptz) language sql stable security definer set search_path = '' as $$
  select 13, 'ai_intake', i.id, i.ref, case when i.sensitive then 'Personal or sensitive paper' else coalesce((select min(d.original_filename) from public.ai_intake_files f join public.document_files d on d.id = f.file_id where f.intake_id = i.id), i.ref) end, 'Decide where a received file belongs', i.due_at, i.received_at from public.ai_intakes i where i.state = 'review' and i.owner_id = m
  union all select 11, 'ai_intake', i.id, i.ref, i.question, 'Answer a question about a file you sent', i.due_at, i.received_at from public.ai_intakes i where i.state = 'returned' and i.submitted_by = m
  union all select case when j.kind_code = 'notice' then 3 else 13 end, 'ai_job', j.id, j.ref, d.title, case when j.kind_code = 'notice' and j.state <> 'verified' then 'Read a letter for a contract deadline' when j.state = 'verified' then k.next_step else 'Check the details of a document' end, j.due_at, j.created_at from public.ai_jobs j join public.documents d on d.id = j.document_id join public.ai_kinds k on k.code = j.kind_code where j.owner_id = m and (j.state in ('review', 'verified') or (j.state = 'received' and j.kind_code = 'notice')) and app.person_can_read_document(m, d.id)
  union all select 10, 'ai_job', j.id, j.ref, j.return_note, 'Correct a document', j.due_at, j.created_at from public.ai_jobs j where j.state = 'returned' and j.return_to = m and app.person_can_read_document(m, j.document_id)
  union all select 9, 'ai_job', j.id, j.ref, j.recheck, 'Check a used document again', j.due_at, j.created_at from public.ai_jobs j where j.state = 'applied' and j.recheck is not null and j.owner_id = m and app.person_can_read_document(m, j.document_id)
  union all select 14, 'ai_provider', v.id, v.provider, v.model, 'Decide if a language model may read records', null, v.proposed_at from public.ai_providers v where v.state = 'proposed' and v.proposed_by <> m and app.person_has_role(m, 'MGT')
  union all select 15, 'ai_service', s.id, s.code, s.name, 'Check a changed instruction', null, c.proposed_at from public.ai_configs c join public.ai_services s on s.code = c.service_code where c.state = 'proposed' and c.proposed_by is distinct from m and (s.owner_id = m or (s.owner_id is null and app.person_has_role(m, 'MGT')))
$$;
alter function public.my_work() set schema app;
alter function app.my_work() rename to my_work_office;
create or replace function public.my_work()
returns jsonb language plpgsql stable security definer set search_path = '' as $$
declare v jsonb := app.my_work_office(); m uuid := app.current_person_id(); v_more jsonb;
begin
  if m is null then return v; end if;
  select coalesce(jsonb_agg(jsonb_build_object('kind', 'assist', 'rank', n.rank, 'type', n.type, 'id', n.id, 'ref', n.ref, 'title', n.title, 'action', n.action, 'due_at', n.due_at, 'since', n.since, 'overdue', n.due_at < now())), '[]'::jsonb) into v_more from app.ai_next(m) n; if jsonb_array_length(v_more) = 0 then return v; end if;
  return v || jsonb_build_object('next', (select coalesce(jsonb_agg(x order by (x ->> 'rank')::int, x ->> 'due_at' nulls last), '[]'::jsonb) from jsonb_array_elements((v -> 'next') || v_more) x));
end $$;

alter function public.search(text) set schema app;
alter function app.search(text) rename to search_office;
create or replace function public.search(p_q text)
returns jsonb language plpgsql stable security definer set search_path = '' as $$
declare v jsonb := app.search_office(p_q); m uuid := app.current_person_id(); l text := '%' || replace(replace(btrim(coalesce(p_q, '')), '%', ''), '_', '') || '%';
begin
  return v || jsonb_build_object('assist', case when m is null or length(btrim(coalesce(p_q, ''))) < 2 then '[]'::jsonb else (select coalesce(jsonb_agg(x), '[]'::jsonb) from (
    select jsonb_build_object('type', 'ai_intake', 'id', i.id, 'ref', i.ref, 'title', (select min(d.original_filename) from public.ai_intake_files f join public.document_files d on d.id = f.file_id where f.intake_id = i.id), 'state', i.state) x from public.ai_intakes i where app.can_read_intake(m, i) and (i.ref ilike l or i.sender ilike l or exists (select 1 from public.ai_intake_files f join public.document_files d on d.id = f.file_id where f.intake_id = i.id and d.original_filename ilike l))
    union all select jsonb_build_object('type', 'ai_job', 'id', j.id, 'ref', j.ref, 'title', d.title, 'state', j.state) from public.ai_jobs j join public.documents d on d.id = j.document_id where j.state <> 'superseded' and j.ref ilike l and app.can_read_job(m, j) limit 20) q) end);
end $$;

-- ---------------------------------------------------------------------------------------------
-- Pages
-- ---------------------------------------------------------------------------------------------
create or replace function app.ai_job_row(j public.ai_jobs)
returns jsonb language sql stable security definer set search_path = '' as $$
  select jsonb_build_object('type', 'ai_job', 'id', j.id, 'ref', j.ref, 'title', d.title, 'kind', k.label, 'state', j.state, 'project', (select ref from public.projects where id = j.project_id), 'open', (select count(*) from public.ai_fields f join app.ai_defs(j.kind_code) z on z.key = f.key where f.job_id = j.id and f.state = 'open' and (f.proposed is not null or f.doubt is not null or (z.required and (f.row_no = 0 or (f.row_no = 1 and not exists (select 1 from public.ai_fields y where y.job_id = j.id and y.row_no > 0 and y.final is not null)))))),
    'why', case when j.state = 'returned' then j.return_note when j.recheck is not null then j.recheck when j.state = 'verified' then k.next_step when j.state = 'received' then 'Being prepared' else (select f.doubt from public.ai_fields f where f.job_id = j.id and f.state = 'open' and f.doubt is not null order by f.row_no, f.id limit 1) end, 'due_at', j.due_at, 'late', j.due_at < now() and j.state in ('received', 'review', 'returned', 'verified'), 'holder', app.person_name(case when j.state = 'returned' then j.return_to else j.owner_id end), 'urgent', j.kind_code = 'notice')
  from public.documents d, public.ai_kinds k where d.id = j.document_id and k.code = j.kind_code
$$;
create or replace function app.ai_intake_row(i public.ai_intakes)
returns jsonb language sql stable security definer set search_path = '' as $$
  select jsonb_build_object('type', 'ai_intake', 'id', i.id, 'ref', i.ref, 'title', (select min(d.original_filename) || case when count(*) > 1 then ' and ' || count(*) - 1 || ' more' else '' end from public.ai_intake_files f join public.document_files d on d.id = f.file_id where f.intake_id = i.id), 'kind', (select label from public.ai_kinds where code = coalesce(i.kind_code, i.hints ->> 'kind')), 'state', i.state, 'project', (select ref from public.projects where id = i.project_id), 'received_at', i.received_at, 'open', null,
    'why', case when i.state = 'returned' then i.question when jsonb_array_length(coalesce(i.hints -> 'same', '[]'::jsonb)) > 0 then 'An identical file is on record' when (i.hints ->> 'conflict')::boolean then 'The stated project and the file disagree' when jsonb_array_length(coalesce(i.hints -> 'projects', '[]'::jsonb)) > 1 then 'More than one project is possible' when i.sensitive then 'Personal or sensitive' else 'Choose its place' end,
    'due_at', i.due_at, 'late', i.due_at < now(), 'holder', app.person_name(case when i.state = 'returned' then i.submitted_by else i.owner_id end), 'urgent', false)
$$;

create or replace function public.assist_home()
returns jsonb language plpgsql stable security definer set search_path = '' as $$
declare m uuid := app.current_person_id(); v_all boolean;
begin
  if m is null then return null; end if; v_all := app.person_has_role(m, 'MGT');
  return jsonb_build_object('rows', (select coalesce(jsonb_agg(x || jsonb_build_object('mine', mine) order by (x ->> 'urgent')::boolean desc, mine desc, x ->> 'due_at' nulls first), '[]'::jsonb) from (
      select app.ai_job_row(j) x, m = case when j.state = 'returned' then j.return_to else j.owner_id end mine from public.ai_jobs j where j.purpose = 'read' and (j.state in ('received', 'review', 'returned', 'verified') or (j.state = 'applied' and j.recheck is not null)) and app.can_read_job(m, j)
      union all select app.ai_intake_row(i), m = case when i.state = 'returned' then i.submitted_by else i.owner_id end from public.ai_intakes i where i.state in ('review', 'returned') and app.can_read_intake(m, i) and (app.may_settle_intake(m, i) or (i.state = 'returned' and i.submitted_by = m))) q),
    'sent', (select coalesce(jsonb_agg(app.ai_intake_row(i) || jsonb_build_object('result', case when i.state in ('filed', 'same') then (select ref from public.documents where id = i.document_id) end) order by i.received_at desc), '[]'::jsonb) from (select * from public.ai_intakes where submitted_by = m order by received_at desc limit 20) i),
    'done', (select coalesce(jsonb_agg(app.ai_job_row(j) order by j.updated_at desc), '[]'::jsonb) from (select * from public.ai_jobs j where j.purpose = 'read' and j.state = 'applied' and j.recheck is null and (m in (j.owner_id, j.verified_by) or v_all) and app.can_read_job(m, j) order by j.updated_at desc limit 20) j),
    'kinds', (select jsonb_agg(jsonb_build_object('code', code, 'label', label) order by sort_order) from public.ai_kinds), 'paused', (select coalesce(jsonb_agg(jsonb_build_object('code', code, 'name', name, 'manual', manual_path) order by code), '[]'::jsonb) from public.ai_services where state = 'paused'),
    'can', jsonb_build_object('settle', v_all or app.person_has_role(m, 'DOC'), 'run', app.ai_admin(m) or exists (select 1 from public.ai_services where m in (owner_id, backup_id))));
end $$;

-- the projects a person may file into, by number and name. Document control files for every project without opening each one.
create or replace function app.ai_places(p_person uuid)
returns jsonb language sql stable security definer set search_path = '' as $$
  select coalesce(jsonb_agg(jsonb_build_object('value', p.id, 'label', concat_ws(' ', p.ref, p.name), 'stage', p.stage) order by p.updated_at desc), '[]'::jsonb) from public.projects p where p.stage not in ('draft', 'closed', 'unsuccessful') and app.person_may_file(p_person, p.id)
$$;

create or replace function public.get_intake(p_id uuid)
returns jsonb language plpgsql stable security definer set search_path = '' as $$
declare m uuid := app.current_person_id(); i public.ai_intakes; v_settle boolean; v_open boolean;
begin
  select * into i from public.ai_intakes where id = p_id; if m is null or not app.can_read_intake(m, i) then return null; end if; v_settle := app.may_settle_intake(m, i); v_open := i.state in ('review', 'returned');
  return jsonb_build_object('intake', to_jsonb(i) - array['hints', 'owner_id', 'submitted_by', 'settled_by'] || jsonb_build_object('submitted_by', app.person_name(i.submitted_by), 'owner', app.person_name(i.owner_id), 'settled_by', app.person_name(i.settled_by), 'kind', (select label from public.ai_kinds where code = i.kind_code), 'project', (select ref || ' ' || name from public.projects where id = i.project_id)),
    'files', (select coalesce(jsonb_agg(jsonb_build_object('id', d.id, 'name', d.original_filename, 'size', d.size_bytes, 'mime', d.mime_type, 'page', f.page_no) order by f.page_no), '[]'::jsonb) from public.ai_intake_files f join public.document_files d on d.id = f.file_id where f.intake_id = i.id and (v_open or app.can_read_file(d.id))),
    'result', case when i.document_id is not null then app.doc_brief(i.document_id) end, 'next', case when v_open then app.ai_intake_row(i) ->> 'why' end,
    -- what the rules noticed is for the person who settles it. A sender never learns about records they cannot open.
    'hints', case when v_settle and v_open then jsonb_build_object('projects', (select coalesce(jsonb_agg(jsonb_build_object('id', p.id, 'label', p.ref || ' ' || p.name) order by p.ref), '[]'::jsonb) from public.projects p where coalesce(i.hints -> 'projects', '[]'::jsonb) ? p.id::text and (app.person_can_read_project(m, p.id) or app.person_may_file(m, p.id))), 'conflict', coalesce((i.hints ->> 'conflict')::boolean, false), 'kind', i.hints ->> 'kind', 'private', coalesce((i.hints ->> 'private')::boolean, false),
      'same', (select coalesce(jsonb_agg(app.doc_brief(d.id)), '[]'::jsonb) from public.documents d where coalesce(i.hints -> 'same', '[]'::jsonb) ? d.id::text and app.person_can_read_document(m, d.id)), 'same_hidden', exists (select 1 from public.documents d where coalesce(i.hints -> 'same', '[]'::jsonb) ? d.id::text and not app.person_can_read_document(m, d.id)), 'older', (select coalesce(jsonb_agg(app.doc_brief(d.id)), '[]'::jsonb) from public.documents d where coalesce(i.hints -> 'older', '[]'::jsonb) ? d.id::text and app.person_can_read_document(m, d.id)),
      'twice', (select coalesce(jsonb_agg(jsonb_build_object('id', x.id, 'ref', x.ref)), '[]'::jsonb) from public.ai_intakes x where coalesce(i.hints -> 'twice', '[]'::jsonb) ? x.id::text and x.state in ('review', 'returned') and app.can_read_intake(m, x))) end,
    'kinds', (select jsonb_agg(jsonb_build_object('code', code, 'label', label, 'active', class_active, 'proposal', class_proposal, 'company', class_company) order by sort_order) from public.ai_kinds),
    'places', case when v_settle and v_open then app.ai_places(m) else '[]'::jsonb end, 'can', jsonb_build_object('settle', v_settle and v_open, 'answer', i.state = 'returned' and i.submitted_by = m, 'discard', v_open and (v_settle or i.submitted_by = m)), 'history', app.history('ai_intake', i.id));
end $$;

create or replace function public.get_reading(p_id uuid)
returns jsonb language plpgsql stable security definer set search_path = '' as $$
declare m uuid := app.current_person_id(); j public.ai_jobs; k public.ai_kinds; v_may boolean;
begin
  select * into j from public.ai_jobs where id = p_id and purpose = 'read'; if m is null or j.id is null or not app.can_read_job(m, j) then return null; end if; select * into k from public.ai_kinds where code = j.kind_code; v_may := app.may_review_job(m, j);
  return jsonb_build_object('job', jsonb_build_object('id', j.id, 'ref', j.ref, 'kind', k.code, 'kind_label', k.label, 'state', j.state, 'mode', j.mode, 'version', j.version, 'due_at', j.due_at, 'owner', app.person_name(j.owner_id), 'owner_id', j.owner_id, 'error', j.error_kind, 'recheck', j.recheck, 'return_to', app.person_name(j.return_to), 'return_note', j.return_note, 'finish_note', j.finish_note, 'created_at', j.created_at, 'verified_at', j.verified_at, 'verified_by', app.person_name(j.verified_by), 'project_id', j.project_id, 'renewal_id', j.renewal_id,
      'receipt', case when j.state = 'applied' then jsonb_build_object('type', j.receipt_type, 'id', j.receipt_id, 'note', j.receipt_note, 'at', j.applied_at) end, 'made_with', jsonb_build_object('service', j.service_code, 'rules', j.rule_version, 'version', (select version from public.ai_configs where id = j.config_id), 'model', case when j.stage <> 'received' and j.usage is not null then j.model end)),
    'document', app.doc_brief(j.document_id, j.revision_id) || jsonb_build_object('current', (select current_revision_id = j.revision_id from public.documents where id = j.document_id)), 'files', (select coalesce(jsonb_agg(jsonb_build_object('id', f.id, 'name', f.original_filename, 'size', f.size_bytes, 'mime', f.mime_type) order by f.file_index), '[]'::jsonb) from public.document_files f where f.revision_id = j.revision_id and f.state = 'registered' and app.can_read_file(f.id)),
    'next', jsonb_build_object('step', k.next_step, 'path', case when k.code in ('licence', 'receipt') and j.renewal_id is not null then '/renewals/' || j.renewal_id when k.code = 'site' and app.person_can_read_project(m, j.project_id) then '/projects/' || j.project_id when k.code = 'offer' and app.person_can_read_project(m, j.project_id) then '/projects/' || j.project_id || '/purchasing' when k.code = 'notice' and app.person_can_read_project(m, j.project_id) then '/projects/' || j.project_id || '/contracts' else k.next_path end),
    'fields', (select coalesce(jsonb_agg(jsonb_build_object('id', f.id, 'row', f.row_no, 'key', f.key, 'label', d.label, 'kind', d.kind, 'required', d.required, 'original', f.original, 'proposed', f.proposed, 'unit', f.unit, 'page', f.page, 'doubt', f.doubt, 'final', f.final, 'state', f.state, 'version', f.version, 'by', app.person_name(f.settled_by), 'at', f.settled_at) order by f.row_no, d.pos), '[]'::jsonb) from public.ai_fields f join app.ai_defs(j.kind_code) d on d.key = f.key where f.job_id = j.id),
    'checks', case when j.state in ('review', 'returned', 'verified', 'applied') then app.ai_checks(j) else '[]'::jsonb end, 'has_lines', exists (select 1 from app.ai_defs(j.kind_code) where line),
    -- a neutral acknowledgment. It promises nothing. A person sends it through the letter workflow.
    'reply', case when k.code in ('letter', 'notice') and j.state in ('verified', 'applied') then (select 'We received your letter' || coalesce(' ' || max(f.final) filter (where f.key = 'their_ref'), '') || coalesce(' dated ' || to_char(max(f.final) filter (where f.key = 'letter_date')::date, 'DD Month YYYY'), '') || coalesce(' about "' || max(f.final) filter (where f.key = 'subject') || '"', '') || '. We are studying it and will answer separately. This confirmation of receipt does not accept any claim, price, change of work or change of time.' from public.ai_fields f where f.job_id = j.id and f.row_no = 0) end,
    'reviews', (select coalesce(jsonb_agg(jsonb_build_object('at', r.at, 'by', coalesce(app.person_name(r.person_id), 'System'), 'action', r.action, 'field', (select d.label from public.ai_fields f join app.ai_defs(j.kind_code) d on d.key = f.key where f.id = r.field_id), 'old', r.old_value, 'new', r.new_value, 'reason', r.reason) order by r.id desc), '[]'::jsonb) from public.ai_reviews r where r.job_id = j.id), 'timed', exists (select 1 from public.ai_samples where job_id = j.id),
    'can', jsonb_build_object('review', v_may and j.state = 'review', 'manual', j.state = 'received', 'retry', j.state = 'review' and v_may and not exists (select 1 from public.ai_fields where job_id = j.id and (state <> 'open' or proposed is not null)) and app.ai_model_for(j.service_code, (select access_class from public.documents where id = j.document_id)) is not null, 'return', v_may and j.state in ('review', 'verified'), 'pass', v_may and j.state in ('received', 'review', 'verified'), 'answer', j.state = 'returned' and (m = j.return_to or v_may), 'close', v_may and j.state = 'verified', 'recheck', v_may and j.state = 'applied' and j.recheck is not null, 'time', v_may and j.state in ('verified', 'applied') and not exists (select 1 from public.ai_samples where job_id = j.id)));
end $$;

create or replace function public.document_readings(p_document uuid)
returns jsonb language plpgsql stable security definer set search_path = '' as $$
declare m uuid := app.current_person_id();
begin
  if m is null or not app.person_can_read_document(m, p_document) then return null; end if;
  return jsonb_build_object('rows', (select coalesce(jsonb_agg(app.ai_job_row(j) order by j.created_at desc), '[]'::jsonb) from public.ai_jobs j where j.document_id = p_document and j.state <> 'superseded' and app.can_read_job(m, j)), 'kinds', (select jsonb_agg(jsonb_build_object('code', code, 'label', label) order by sort_order) from public.ai_kinds),
    'can_read', exists (select 1 from public.documents d where d.id = p_document and d.kind = 'incoming' and d.status = 'active' and app.revision_is_evidence(d.current_revision_id)), 'misfiled', exists (select 1 from public.exceptions where dedupe_key = 'misfiled:' || p_document::text and state = 'open'), 'can_move', app.person_has_role(m, 'DOC') or app.person_has_role(m, 'MGT'),
    'places', case when app.person_has_role(m, 'DOC') or app.person_has_role(m, 'MGT') then app.ai_places(m) else '[]'::jsonb end);
end $$;

create or replace function public.my_answers()
returns jsonb language sql stable security definer set search_path = '' as $$
  select coalesce(jsonb_agg(jsonb_build_object('id', a.id, 'question', a.question, 'at', a.as_of, 'state', a.state) order by a.created_at desc), '[]'::jsonb) from (select * from public.ai_answers where person_id = app.current_person_id() order by created_at desc limit 30) a
$$;
create or replace function public.get_answer(p_id uuid)
returns jsonb language plpgsql stable security definer set search_path = '' as $$
declare m uuid := app.current_person_id(); a public.ai_answers; v_ok boolean;
begin
  select * into a from public.ai_answers where id = p_id and person_id = m; if a.id is null then return null; end if;
  -- access as it is now, not as it was when the question was asked
  v_ok := (a.project_id is null or app.person_can_read_project(m, a.project_id) or app.stock_reads(a.project_id)) and not exists (select 1 from jsonb_array_elements(a.claims) c where not app.ai_source_ok(m, c ->> 'type', (c ->> 'id')::uuid, a.project_id));
  if not v_ok then return jsonb_build_object('id', a.id, 'question', a.question, 'as_of', a.as_of, 'state', 'closed', 'claims', '[]'::jsonb); end if;
  return jsonb_build_object('id', a.id, 'ref', a.ref, 'question', a.question, 'topic', a.topic, 'as_of', a.as_of, 'state', a.state, 'claims', case when a.state = 'withdrawn' then '[]'::jsonb else a.claims end, 'project', (select jsonb_build_object('id', id, 'ref', ref, 'name', name) from public.projects where id = a.project_id), 'asked', a.asked - 'options',
    'options', (select coalesce(jsonb_agg(o), '[]'::jsonb) from jsonb_array_elements(coalesce(a.asked -> 'options', '[]'::jsonb)) o where o ->> 'field' <> 'project_id' or app.person_can_read_project(m, (o ->> 'id')::uuid) or app.stock_reads((o ->> 'id')::uuid)));
end $$;

create or replace function public.report_explanation(p_report uuid, p_edition int)
returns jsonb language plpgsql stable security definer set search_path = '' as $$
declare m uuid := app.current_person_id(); x public.ai_explanations; v_seen boolean;
begin
  if m is null or not app.person_can_read_report(m, p_report) then return null; end if; select * into x from public.ai_explanations where report_id = p_report and edition = p_edition order by created_at desc limit 1; if x.id is null then return null; end if;
  v_seen := exists (select 1 from public.ai_views where explanation_id = x.id and person_id = m);
  return jsonb_build_object('id', x.id, 'state', x.state, 'seen', v_seen, 'texts', case when v_seen and x.state = 'published' then x.texts end, 'made_at', x.created_at, 'reason', case when v_seen then x.reason end, 'latest', (select current_edition from public.reports where id = p_report));
end $$;

-- Differences between the offers of one purchase. It lifts no rule: the purchase itself still decides what is missing.
create or replace function public.offer_checks(p_round uuid)
returns jsonb language plpgsql stable security definer set search_path = '' as $$
declare m uuid := app.current_person_id(); z public.buy_rounds; v jsonb := '[]'::jsonb; f record; v_sum numeric; v_read numeric; v_total numeric; t text;
begin
  select * into z from public.buy_rounds where id = p_round; if m is null or z.id is null or not app.can_read_buy('buy_round', z.id, m) or not app.buy_money(m, z.project_id) then return null; end if; if not app.ai_on('AI04') then return jsonb_build_object('paused', true, 'rows', v); end if;
  for f in select o.*, app.buy_supplier_name(o.supplier_id) sname from public.buy_offers o where o.round_id = z.id and o.is_current and o.withdrawn_reason is null order by o.created_at loop
    select sum(l.units * l.unit_price) into v_sum from public.buy_offer_lines l where l.offer_id = f.id; t := null; v_total := null;
    select (app.ai_value('number', x.final) ->> 'value')::numeric into v_total from public.ai_jobs j join public.ai_fields x on x.job_id = j.id and x.key = 'total' where j.document_id = f.document_id and j.revision_id = f.revision_id and j.state in ('verified', 'applied') order by j.created_at desc limit 1;
    if v_total is not null and v_total <> v_sum - f.discount and v_total <> v_sum then v := v || jsonb_build_object('state', 'differs', 'offer', f.sname, 'text', 'The paper states ' || app.ai_say(v_total) || ', the lines give ' || app.ai_say(v_sum) || ' ' || f.currency || '. Difference ' || app.ai_say(abs(v_sum - v_total)) || '. Ask for a corrected offer.');
    elsif v_total is not null then v := v || jsonb_build_object('state', 'ok', 'offer', f.sname, 'text', 'The lines match the total on the paper.'); else v := v || jsonb_build_object('state', 'note', 'offer', f.sname, 'text', 'The total on the paper was not checked.'); end if;
    select string_agg(l.model || ' for ' || n.description, ', ') into t from public.buy_offer_lines l join public.buy_round_lines r on r.id = l.round_line_id join public.buy_needs n on n.id = r.need_id where l.offer_id = f.id and l.substitute; if t is not null then v := v || jsonb_build_object('state', 'differs', 'offer', f.sname, 'text', 'Another model is offered: ' || t || '. An engineer decides if it is acceptable.'); end if;
    select string_agg(n.description || ' (' || app.ai_say(l.units * l.factor) || ' instead of ' || app.ai_say(r.quantity) || ')', ', ') into t from public.buy_offer_lines l join public.buy_round_lines r on r.id = l.round_line_id join public.buy_needs n on n.id = r.need_id where l.offer_id = f.id and l.units * l.factor < r.quantity; if t is not null then v := v || jsonb_build_object('state', 'differs', 'offer', f.sname, 'text', 'Less is offered than needed: ' || t || '.'); end if;
    select string_agg(c ->> 'kind', ', ') into t from jsonb_array_elements(f.costs) c where c ->> 'status' = 'unknown'; if t is not null then v := v || jsonb_build_object('state', 'gap', 'offer', f.sname, 'text', 'These costs are unknown, not zero: ' || t || '.'); end if;
    if f.expires_on is null then v := v || jsonb_build_object('state', 'gap', 'offer', f.sname, 'text', 'No end date is stated.'); elsif f.expires_on < app.business_date() then v := v || jsonb_build_object('state', 'gap', 'offer', f.sname, 'text', 'The offer has expired.'); end if; end loop;
  return jsonb_build_object('paused', false, 'rows', v);
end $$;

create or replace function app.ai_figures()
returns jsonb language sql stable security definer set search_path = '' as $$
  -- only fields the model proposed count. Unanswered fields lower the coverage, corrected ones the accuracy.
  with f as (select j.service_code, j.kind_code, count(*) total, count(*) filter (where x.first is not null) proposed, count(*) filter (where x.first is not null and x.state in ('accepted', 'corrected', 'unreadable')) reviewed, count(*) filter (where x.first is not null and x.state = 'accepted') correct, count(distinct j.id) papers
      from public.ai_jobs j join (select y.*, y.proposed first from public.ai_fields y) x on x.job_id = j.id join app.ai_defs(j.kind_code) d on d.key = x.key where j.purpose = 'read' and j.usage is not null and j.state in ('verified', 'applied') and (x.proposed is not null or x.final is not null) group by 1, 2),
  t as (select j.kind_code, count(*) n, sum(s.by_hand) hand, sum(s.preparing + s.reviewing + s.correcting) assisted, sum(s.missed) missed, sum(s.unsupported) unsupported from public.ai_samples s join public.ai_jobs j on j.id = s.job_id group by 1)
  select coalesce(jsonb_agg(jsonb_build_object('kind', k.label, 'papers', coalesce(f.papers, 0), 'fields', f.total, 'proposed', f.proposed, 'reviewed', f.reviewed, 'correct', f.correct, 'coverage', case when f.total > 0 then round(100.0 * f.proposed / f.total, 2) end, 'accuracy', case when f.reviewed > 0 then round(100.0 * f.correct / f.reviewed, 2) end, 'timed', coalesce(t.n, 0), 'hand', t.hand, 'assisted', t.assisted, 'saved', t.hand - t.assisted, 'missed', t.missed, 'unsupported', t.unsupported) order by k.sort_order), '[]'::jsonb) from public.ai_kinds k left join f on f.kind_code = k.code left join t on t.kind_code = k.code where f.papers > 0 or t.n > 0
$$;

create or replace function public.assist_setup()
returns jsonb language plpgsql stable security definer set search_path = '' as $$
declare m uuid := app.current_person_id(); v_mgt boolean; v_it boolean;
begin
  if m is null or not (app.ai_admin(m) or exists (select 1 from public.ai_services where m in (owner_id, backup_id))) then return null; end if; v_mgt := app.person_has_role(m, 'MGT'); v_it := app.person_has_role(m, 'IT');
  return jsonb_build_object('services', (select jsonb_agg(jsonb_build_object('code', s.code, 'name', s.name, 'purpose', s.purpose, 'checkpoint', s.checkpoint, 'manual', s.manual_path, 'uses_model', s.uses_model, 'owner', app.person_name(s.owner_id), 'backup', app.person_name(s.backup_id), 'owner_id', s.owner_id, 'backup_id', s.backup_id, 'state', s.state, 'reason', s.pause_reason, 'paused_by', app.person_name(s.paused_by), 'paused_at', s.paused_at, 'model_on', app.ai_model_for(s.code, 'TEAM') is not null or app.ai_model_for(s.code, 'COST') is not null or app.ai_model_for(s.code, 'LIMITED') is not null,
        'open', (select count(*) from public.ai_jobs j where j.service_code = s.code and j.state in ('received', 'review', 'returned')), 'can_pause', s.state = 'running' and (v_mgt or v_it or m in (s.owner_id, s.backup_id)), 'can_restart', s.state = 'paused' and s.paused_by is distinct from m and (v_mgt or m in (s.owner_id, s.backup_id)),
        'configs', case when s.uses_model then (select jsonb_agg(jsonb_build_object('id', c.id, 'version', c.version, 'text', c.instructions, 'note', c.change_note, 'state', c.state, 'by', app.person_name(c.proposed_by), 'at', c.proposed_at, 'decided_by', app.person_name(c.decided_by), 'current', c.id = s.config_id, 'can_decide', c.state = 'proposed' and c.proposed_by is distinct from m and (v_mgt or m in (s.owner_id, s.backup_id))) order by c.version desc) from public.ai_configs c where c.service_code = s.code) else '[]'::jsonb end) order by s.code) from public.ai_services s),
    'providers', (select coalesce(jsonb_agg(to_jsonb(v) - array['proposed_by', 'decided_by'] || jsonb_build_object('proposed_by', app.person_name(v.proposed_by), 'decided_by', app.person_name(v.decided_by), 'can_decide', v.state = 'proposed' and v_mgt and v.proposed_by <> m) order by v.proposed_at desc), '[]'::jsonb) from public.ai_providers v),
    'figures', app.ai_figures(), 'target', app.policy_int('assist.sample_target', 100), 'can', jsonb_build_object('manage', v_mgt, 'it', v_it, 'config', v_mgt or v_it or app.person_has_role(m, 'DEV')));
end $$;

-- Work that stands still. IT sees the number and the fault, never the paper.
create or replace function public.assist_recovery()
returns jsonb language plpgsql stable security definer set search_path = '' as $$
declare m uuid := app.current_person_id();
begin
  if m is null or not (app.ai_admin(m) or exists (select 1 from public.ai_services where m in (owner_id, backup_id))) then return null; end if;
  return jsonb_build_object('jobs', (select coalesce(jsonb_agg(jsonb_build_object('id', j.id, 'ref', j.ref, 'service', s.name, 'subject', case when app.can_read_job(m, j) then (select title from public.documents where id = j.document_id) end, 'open', app.can_read_job(m, j), 'purpose', j.purpose, 'stage', j.stage, 'state', j.state, 'error', j.error_kind, 'attempts', j.attempts, 'next_try_at', j.next_try_at, 'due_at', j.due_at, 'owner', app.person_name(j.owner_id), 'since', j.created_at) order by j.due_at nulls last), '[]'::jsonb) from public.ai_jobs j join public.ai_services s on s.code = j.service_code
        where j.state = 'received' or -- a decision to work by hand is no fault, and withheld explanations have their own list
          (j.error_kind not in ('provider', 'not_permitted', 'by_hand', 'version', 'unsupported_number') and j.state in ('review', 'withheld') and j.updated_at > now() - interval '7 days') or (j.state in ('review', 'returned', 'verified') and j.due_at < now())),
    'intakes', (select coalesce(jsonb_agg(jsonb_build_object('id', i.id, 'ref', i.ref, 'open', app.can_read_intake(m, i), 'due_at', i.due_at, 'owner', app.person_name(i.owner_id)) order by i.due_at), '[]'::jsonb) from public.ai_intakes i where i.state in ('review', 'returned') and i.due_at < now()),
    'withheld', (select coalesce(jsonb_agg(jsonb_build_object('id', x.id, 'report_id', x.report_id, 'on', r.business_date, 'edition', x.edition, 'state', x.state, 'numbers', cardinality(x.unsupported), 'reason', x.reason, 'readers', (select count(*) from public.ai_views where explanation_id = x.id), 'open', app.person_can_read_report(m, x.report_id)) order by x.created_at desc), '[]'::jsonb) from public.ai_explanations x join public.reports r on r.id = x.report_id where x.state <> 'published' and x.created_at > now() - interval '30 days'),
    'runs', (select coalesce(jsonb_agg(jsonb_build_object('job', q.job, 'at', q.started_at, 'ok', q.ok, 'late', q.started_at < now() - interval '30 minutes')), '[]'::jsonb) from (select distinct on (job) job, started_at, ok from public.job_runs where job in ('tick', 'check') order by job, started_at desc) q),
    'missed', (select coalesce(jsonb_agg(jsonb_build_object('on', c.business_date, 'state', c.state) order by c.business_date desc), '[]'::jsonb) from (select distinct on (business_date) business_date, state from public.report_checks where business_date > app.business_date() - 14 order by business_date, checked_at desc) c where c.state <> 'ok'));
end $$;

-- ---------------------------------------------------------------------------------------------
-- Catalogue, row level security and privileges
-- ---------------------------------------------------------------------------------------------
update public.form_definitions set entry_mode = 'native', native_path = '/assist' where id = 'VA29';
do $$
declare t text; f record;
begin
  foreach t in array array['ai_services', 'ai_configs', 'ai_providers', 'ai_intakes', 'ai_intake_files', 'ai_kinds', 'ai_jobs', 'ai_fields', 'ai_reviews', 'ai_answers', 'ai_explanations', 'ai_views', 'ai_samples'] loop
    execute format('alter table public.%I enable row level security', t); execute format('revoke all on public.%I from public, anon, authenticated, service_role', t); execute format('grant select on public.%I to service_role', t); end loop;
  for f in select p.oid::regprocedure as sig from pg_proc p join pg_namespace n on n.oid = p.pronamespace where n.nspname in ('app', 'public')
              and (p.proacl is null or exists (select 1 from aclexplode(p.proacl) a where a.grantee = 0) or (n.nspname = 'app' and p.proname in ('can_read_file_documents', 'attach_files_own', 'fire_timer_office', 'my_work_office', 'search_office'))) loop
    execute 'revoke all on function ' || f.sig || ' from public, anon, authenticated, service_role'; end loop;
  for f in select p.oid::regprocedure as sig from pg_proc p join pg_namespace n on n.oid = p.pronamespace where n.nspname = 'public' and p.proname in ('assist_home', 'get_intake', 'get_reading', 'document_readings', 'my_answers', 'get_answer', 'report_explanation', 'offer_checks', 'assist_setup', 'assist_recovery', 'my_work', 'search') loop
    execute 'grant execute on function ' || f.sig || ' to authenticated'; end loop;
  grant execute on function app.can_read_file(uuid) to authenticated;
  grant execute on function public.worker_tick(), public.worker_claim_ai(int), public.worker_ai_result(uuid, uuid, jsonb, jsonb), public.worker_ai_fail(uuid, uuid, text, boolean, jsonb) to service_role;
end $$;
