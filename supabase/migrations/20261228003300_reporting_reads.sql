-- 0033 Volume 13, part 4: what each reader sees (UI13), exports, inbox entries, catalogue and privileges
--
-- Access is checked when a row is read, not when it was collected. A frozen figure leaves out the rows its reader
-- may not open today, and says that it did.

alter table public.access_grants drop constraint if exists access_grants_access_class_check;
alter table public.access_grants add constraint access_grants_access_class_check check (access_class in ('COST', 'LIMITED', 'EXPORT'));
alter function app.op_access_grant(uuid, jsonb) rename to op_access_grant_core;
create or replace function app.op_access_grant(p_actor uuid, p jsonb)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare v_id uuid; v_person uuid := app.j_uuid(p, 'person_id');
begin
  if p ->> 'access_class' is distinct from 'EXPORT' or app.j_uuid(p, 'document_id') is not null then return app.op_access_grant_core(p_actor, p); end if;
  perform app.require_fields(p, 'person_id', 'purpose');
  if not app.person_has_role(p_actor, 'MGT') then perform app.fail('forbidden', 'Only management allows exports.'); end if;
  if v_person = p_actor then perform app.fail('forbidden', 'You cannot grant access to yourself.'); end if;
  if not app.person_is_active(v_person) then perform app.fail('invalid_input', 'Choose an active person.'); end if;
  insert into public.access_grants (person_id, access_class, project_id, purpose, valid_until, granted_by) values (v_person, 'EXPORT', app.j_uuid(p, 'project_id'), btrim(p ->> 'purpose'), app.j_ts(p, 'valid_until'), p_actor) returning id into v_id;
  perform app.log_event(p_actor, 'ACCESS.GRANT', 'person', v_person, null, app.j_uuid(p, 'project_id'), null, null, null, p ->> 'purpose', jsonb_build_object('grant_id', v_id, 'access_class', 'EXPORT'));
  return jsonb_build_object('grant_id', v_id);
end $$;

-- A paper attached to a dispute is open to the person who decides it.
alter function app.person_can_read_document(uuid, uuid) rename to person_can_read_document_contracts;
create or replace function app.person_can_read_document(p_person uuid, p_document uuid)
returns boolean language sql stable security definer set search_path = '' as $$
  select coalesce(app.person_can_read_document_contracts(p_person, p_document), false) or (app.person_is_active(p_person) and (exists (select 1 from public.review_challenges where document_id = p_document and reviewer_id = p_person) or exists (select 1 from public.report_corrections where document_id = p_document and reviewer_id = p_person)))
$$;

-- May this reader open the record behind a row?
create or replace function app.can_open(p_person uuid, p_kind text, p_id uuid, p_project uuid)
returns boolean language sql stable security definer set search_path = '' as $$
  select case p_kind when 'report' then app.person_can_read_report(p_person, p_id) when 'process' then app.person_can_read_process(p_person, p_id) when 'task' then app.person_can_read_task(p_person, p_id) when 'inspection' then app.person_can_read_project(p_person, p_project)
    when 'approval' then app.can_read_request(p_id) when 'buy_advance' then app.can_read_buy('buy_advance', p_id, p_person) when 'buy_case' then app.can_read_buy('buy_case', p_id, p_person) when 'com_offer' then app.can_read_com('com_offer', p_id, p_person) when 'com_event' then app.can_read_com('com_event', p_id, p_person)
    when 'renewal_case' then app.person_can_read_case(p_person, 'renewal_case', p_id) when 'stock_item' then case when p_project is null then app.stock_staff(p_person) else app.stock_staff(p_person) or app.person_can_read_project(p_person, p_project) end when 'stock_batch' then app.stock_staff(p_person) when 'stock_count' then app.stock_staff(p_person) else false end
$$;
create or replace function app.reads_all_reports(p_person uuid)
returns boolean language sql stable security definer set search_path = '' as $$ select app.person_has_role(p_person, 'MGT') or app.person_has_role(p_person, 'AUD') $$;
create or replace function app.runs_reports(p_person uuid)
returns boolean language sql stable security definer set search_path = '' as $$ select app.person_has_role(p_person, 'IT') or app.reads_all_reports(p_person) $$;
create or replace function app.may_export(p_person uuid, p_project uuid)
returns boolean language sql stable security definer set search_path = '' as $$ select app.person_has_role(p_person, 'MGT') or app.has_access_grant(p_person, 'EXPORT', p_project, null) $$;

create or replace function app.can_read_paper(p_person uuid, x public.report_papers)
returns boolean language sql stable security definer set search_path = '' as $$
  select app.person_is_active(p_person) and case x.family
    when 'R04' then app.reads_all_reports(p_person) or app.is_authority_holder(p_person, 'TEC', null) or app.is_authority_holder(p_person, 'FIN', null)
    when 'R05' then app.person_can_read_project(p_person, x.project_id) when 'R05M' then app.reads_all_reports(p_person) when 'R06' then app.buy_money(p_person, null)
    else app.reads_all_reports(p_person) or exists (select 1 from public.processes where is_active and p_person in (owner_id, backup_id)) end
$$;
create or replace function app.paper_for(p_person uuid, x public.report_papers)
returns jsonb language plpgsql stable security definer set search_path = '' as $$
declare v jsonb := x.content;
begin
  if x.family = 'R04' and not app.buy_money(p_person, null) then v := v || jsonb_build_object('rows', (select coalesce(jsonb_agg(y - 'amount' - 'currency' order by o), '[]'::jsonb) from jsonb_array_elements(v -> 'rows') with ordinality z(y, o))); end if;
  if x.family = 'R07' and not app.reads_all_reports(p_person) then
    v := jsonb_build_object('processes', (select coalesce(jsonb_agg(y), '[]'::jsonb) from jsonb_array_elements(v -> 'processes') y where app.person_can_read_process(p_person, (y ->> 'id')::uuid)),
      'renewals', (select coalesce(jsonb_agg(y), '[]'::jsonb) from jsonb_array_elements(v -> 'renewals') y where app.person_can_read_case(p_person, 'renewal_case', (y ->> 'id')::uuid)), 'unverified', (select coalesce(jsonb_agg(y), '[]'::jsonb) from jsonb_array_elements(v -> 'unverified') y where app.person_can_read_renewal(p_person, (y ->> 'id')::uuid)));
  end if;
  return v;
end $$;

-- ---------------------------------------------------------------------------------------------
-- Reports home, one day at a time. A date without a run is an incident, not a quiet day.
-- ---------------------------------------------------------------------------------------------
create or replace function public.reports_home(p_date date default null)
returns jsonb language plpgsql stable security definer set search_path = '' as $$
declare m uuid := app.current_person_id(); v_today date := app.business_date(); v_all boolean; v_start date := coalesce((select min(app.business_date(created_at)) from public.companies), app.business_date()); v_last date; v_date date;
begin
  if m is null then perform app.fail('unauthenticated', 'Sign in with an active Luxurycon account.'); end if;
  v_all := app.runs_reports(m); v_last := case when now() >= app.report_cutoff(v_today) then v_today else v_today - 1 end; v_date := least(coalesce(p_date, v_last), v_today);
  return jsonb_build_object('date', v_date, 'today', v_today, 'cutoff_at', app.report_cutoff(v_date), 'publish_by', app.report_cutoff(v_date) + make_interval(mins => app.policy_int('reports.publish_minutes', 10)),
    -- before the cutoff: nothing is expected yet. After it without a run: absent. Without a check: unknown.
    'days', (select coalesce(jsonb_agg(jsonb_build_object('on', g.d::date, 'state', case when now() < app.report_cutoff(g.d::date) then 'open' when n.id is null then case when now() < app.report_cutoff(g.d::date) + make_interval(mins => app.policy_int('reports.publish_minutes', 10)) then 'running' else 'absent' end when c.business_date is null then 'unknown' else c.state end,
         'expected', case when v_all then coalesce(c.expected, n.expected_count) end, 'published', case when v_all then coalesce(c.published, n.produced_count) end, 'on_time', case when v_all then c.on_time end, 'complete', case when v_all then c.complete end, 'first_state', c.first_state) order by g.d desc), '[]'::jsonb)
       from generate_series(greatest(v_today - 13, v_start), v_today, interval '1 day') g(d) left join public.report_runs n on n.business_date = g.d::date left join public.report_checks c on c.business_date = g.d::date),
    'reports', (select coalesce(jsonb_agg(jsonb_build_object('id', r.id, 'scope', r.scope_type, 'case_type', r.case_type, 'ref', coalesce(p.ref, r.case_ref), 'title', coalesce(p.name, q.name, r.title), 'project_id', r.project_id, 'produced', r.produced, 'status', r.input_status, 'edition', r.current_edition, 'inclusion', r.inclusion, 'reviewer', app.person_name(r.reviewer_id), 'reviewed_at', r.reviewed_at,
          'mine_to_review', r.reviewed_at is null and r.produced and app.person_reviews_report(m, r), 'accepted', e.content -> 'progress' -> 'accepted_pct', 'planned', e.content -> 'progress' -> 'planned_pct', 'missing', e.missing_inputs, 'next', e.content -> 'next', 'stage', e.content -> 'scope' -> 'stage', 'state', e.content -> 'state', 'late', e.content -> 'late',
          'disputed', exists (select 1 from public.report_corrections k where k.report_id = r.id and k.state = 'open')) order by array_position(array['project', 'process', 'case'], r.scope_type), coalesce(p.ref, r.case_ref)), '[]'::jsonb)
       from public.reports r left join public.projects p on p.id = r.project_id left join public.processes q on q.id = r.process_id left join public.report_editions e on e.report_id = r.id and e.edition = r.current_edition where r.business_date = v_date and app.person_can_read_report(m, r.id)),
    'papers', (select coalesce(jsonb_agg(jsonb_build_object('id', x.id, 'family', x.family, 'on', x.business_date, 'from', x.period_from, 'edition', x.edition, 'project', p.ref, 'project_name', p.name, 'gap', x.content -> 'gap', 'gain', x.content -> 'gain', 'rows', case when x.family = 'R04' then jsonb_array_length(x.content -> 'rows') end) order by x.business_date desc, x.family, p.ref), '[]'::jsonb)
       from (select distinct on (family, subject, business_date) * from public.report_papers where business_date > v_today - case when family in ('R05', 'R05M') then 92 else 14 end order by family, subject, business_date, edition desc) x left join public.projects p on p.id = x.project_id where app.can_read_paper(m, x)),
    'can', jsonb_build_object('runs', v_all, 'restore', app.person_has_role(m, 'IT') or app.person_has_role(m, 'MGT'), 'money', app.buy_money(m, null), 'overview', app.reads_all_reports(m)));
end $$;

create or replace function public.get_report(p_id uuid, p_edition int default null)
returns jsonb language plpgsql stable security definer set search_path = '' as $$
declare m uuid := app.current_person_id(); r public.reports; n public.report_runs;
begin
  if m is null or not app.can_read_report(p_id) then return null; end if;
  select * into r from public.reports where id = p_id; select * into n from public.report_runs where id = r.run_id;
  return jsonb_build_object(
    'report', to_jsonb(r) - 'linked_projects' || jsonb_build_object('reviewer_name', app.person_name(r.reviewer_id), 'reviewed_by_name', app.person_name(r.reviewed_by), 'owner_name', app.person_name(r.owner_id), 'cutoff_at', n.cutoff_at, 'interval_from', n.interval_from, 'publish_by', n.publish_by, 'on_time', r.published_at <= n.publish_by,
      'scope_name', coalesce((select p.ref || ' ' || p.name from public.projects p where p.id = r.project_id), (select pr.name from public.processes pr where pr.id = r.process_id), r.case_ref || ' ' || r.title),
      'projects', (select coalesce(jsonb_agg(jsonb_build_object('id', p.id, 'ref', p.ref, 'name', p.name)), '[]'::jsonb) from public.projects p where p.id = any (r.linked_projects) and r.scope_type = 'case' and app.person_can_read_project(m, p.id))),
    'edition', (select to_jsonb(e) from public.report_editions e where e.report_id = r.id and e.edition = coalesce(p_edition, r.current_edition)),
    'editions', (select coalesce(jsonb_agg(jsonb_build_object('edition', e.edition, 'kind', e.kind, 'generated_at', e.generated_at, 'input_status', e.input_status, 'amendment_reason', e.amendment_reason, 'changed_fields', e.changed_fields) order by e.edition), '[]'::jsonb) from public.report_editions e where e.report_id = r.id),
    'corrections', (select coalesce(jsonb_agg(jsonb_build_object('id', k.id, 'ref', k.ref, 'fact', k.fact, 'was', k.published_value, 'now', k.corrected_value, 'state', k.state, 'reviewer', app.person_name(k.reviewer_id), 'edition', k.edition, 'new_edition', k.new_edition) order by k.raised_at), '[]'::jsonb) from public.report_corrections k where k.report_id = r.id),
    'neighbours', jsonb_build_object('before', (select q.id from public.reports q where q.business_date < r.business_date and (q.project_id = r.project_id or q.process_id = r.process_id or (q.case_type = r.case_type and q.case_id = r.case_id)) order by q.business_date desc limit 1),
      'after', (select q.id from public.reports q where q.business_date > r.business_date and (q.project_id = r.project_id or q.process_id = r.process_id or (q.case_type = r.case_type and q.case_id = r.case_id)) order by q.business_date limit 1)),
    'can', jsonb_build_object('review', r.produced and r.reviewed_at is null and (app.person_reviews_report(m, r) or app.person_has_role(m, 'MGT')), 'dispute', r.produced, 'export', r.produced and app.may_export(m, r.project_id)));
end $$;

create or replace function public.get_paper(p_id uuid)
returns jsonb language plpgsql stable security definer set search_path = '' as $$
declare m uuid := app.current_person_id(); x public.report_papers;
begin
  select * into x from public.report_papers where id = p_id; if m is null or x.id is null or not app.can_read_paper(m, x) then return null; end if;
  return jsonb_build_object('paper', to_jsonb(x) - 'content', 'content', app.paper_for(m, x), 'project', (select jsonb_build_object('id', id, 'ref', ref, 'name', name) from public.projects where id = x.project_id),
    'editions', (select jsonb_agg(jsonb_build_object('id', y.id, 'edition', y.edition, 'at', y.published_at, 'reason', y.amendment_reason) order by y.edition) from public.report_papers y where y.family = x.family and y.subject = x.subject and y.business_date = x.business_date),
    'earlier', (select jsonb_build_object('id', y.id, 'on', y.business_date) from public.report_papers y where y.family = x.family and y.subject = x.subject and y.business_date < x.business_date order by y.business_date desc, y.edition desc limit 1),
    'can_export', app.may_export(m, x.project_id));
end $$;

-- ---------------------------------------------------------------------------------------------
-- Figures. "original" uses what was frozen each day, "latest" the records as corrected since.
-- ---------------------------------------------------------------------------------------------
create or replace function app.figure(p_person uuid, d public.metric_definitions, p_from date, p_to date, p_basis text)
returns jsonb language plpgsql stable security definer set search_path = '' as $$
declare v_all jsonb; v_rows jsonb; v_last date; v_days int; v_values jsonb;
begin
  if d.kind = 'none' then return jsonb_build_object('values', '[]'::jsonb, 'rows', '[]'::jsonb, 'hidden', 0, 'state', 'unavailable', 'note', d.guard); end if;
  if p_basis = 'original' then
    select max(business_date), count(distinct business_date) into v_last, v_days from public.metric_observations where metric = d.id and version = d.version and business_date between p_from and p_to;
    select coalesce(jsonb_agg(r), '[]'::jsonb) into v_all from public.metric_observations o, jsonb_array_elements(o.sources) r where o.metric = d.id and o.version = d.version and o.business_date between p_from and p_to and (not d.is_balance or o.business_date = v_last);
    if v_days = 0 then return jsonb_build_object('values', '[]'::jsonb, 'rows', '[]'::jsonb, 'hidden', 0, 'state', 'unavailable', 'note', 'No figure was recorded in this period.'); end if;
    if exists (select 1 from public.metric_observations where metric = d.id and version = d.version and state = 'unavailable' and business_date between p_from and p_to and (not d.is_balance or business_date = v_last)) and jsonb_array_length(v_all) = 0 then return jsonb_build_object('values', '[]'::jsonb, 'rows', '[]'::jsonb, 'hidden', 0, 'state', 'unavailable', 'note', 'The source could not be read.'); end if;
  else
    select coalesce(jsonb_agg(to_jsonb(r)), '[]'::jsonb) into v_all from app.metric_rows(d.id, p_from, p_to, 'latest') r;
  end if;
  select coalesce(jsonb_agg(r order by r ->> 'ref', r ->> 'at'), '[]'::jsonb) into v_rows from jsonb_array_elements(v_all) r where app.can_open(p_person, r ->> 'kind', (r ->> 'id')::uuid, (r ->> 'project_id')::uuid);
  v_values := case when d.kind = 'each' then '[]'::jsonb else app.metric_total(d.kind, v_rows) end;
  return jsonb_build_object('values', v_values, 'rows', v_rows, 'hidden', jsonb_array_length(v_all) - jsonb_array_length(v_rows), 'days', v_days, 'last', v_last,
    'state', case when jsonb_array_length(v_rows) = 0 then 'none' when d.kind <> 'each' and not exists (select 1 from jsonb_array_elements(v_values) y where y ->> 'state' = 'ok') then 'none' else 'ok' end);
end $$;

create or replace function app.figure_period(p_from date, p_to date, out f date, out t date)
language plpgsql stable security definer set search_path = '' as $$
begin
  t := least(coalesce(p_to, app.business_date()), app.business_date()); f := least(coalesce(p_from, t - 6), t);
  if t - f > 92 then perform app.fail('invalid_input', 'Choose a period of at most three months.'); end if;
end $$;

create or replace function public.figures(p_from date default null, p_to date default null, p_basis text default 'latest')
returns jsonb language plpgsql stable security definer set search_path = '' as $$
declare m uuid := app.current_person_id(); d public.metric_definitions; v jsonb; r jsonb := '[]'::jsonb; f date; t date;
begin
  if m is null then perform app.fail('unauthenticated', 'Sign in with an active Luxurycon account.'); end if; select * into f, t from app.figure_period(p_from, p_to);
  for d in select x.* from (select distinct on (id) * from public.metric_definitions order by id, version desc) x order by position loop
    begin v := app.figure(m, d, f, t, case when p_basis = 'original' then 'original' else 'latest' end); exception when others then v := jsonb_build_object('values', '[]'::jsonb, 'rows', '[]'::jsonb, 'hidden', 0, 'state', 'unavailable', 'note', 'The source could not be read.'); end;
    r := r || jsonb_build_array(jsonb_build_object('id', d.id, 'name', d.name, 'unit', d.unit, 'kind', d.kind, 'balance', d.is_balance, 'values', v -> 'values', 'count', jsonb_array_length(v -> 'rows'), 'hidden', v -> 'hidden', 'state', v -> 'state', 'note', v -> 'note',
      'top', case when d.kind = 'each' then (select coalesce(jsonb_agg(y), '[]'::jsonb) from (select y from jsonb_array_elements(v -> 'rows') y order by y ->> 'state' = 'counted' desc, case d.id when 'K07' then -(y ->> 'num')::numeric when 'K13' then (y ->> 'num')::numeric end nulls last, y ->> 'ref' limit 3) z) end));
  end loop;
  return jsonb_build_object('from', f, 'to', t, 'basis', case when p_basis = 'original' then 'original' else 'latest' end, 'figures', r, 'read_at', now());
end $$;

create or replace function public.get_figure(p_metric text, p_from date default null, p_to date default null, p_basis text default 'latest')
returns jsonb language plpgsql stable security definer set search_path = '' as $$
declare m uuid := app.current_person_id(); d public.metric_definitions; f date; t date; v_basis text := case when p_basis = 'original' then 'original' else 'latest' end;
begin
  if m is null then perform app.fail('unauthenticated', 'Sign in with an active Luxurycon account.'); end if; select * into f, t from app.figure_period(p_from, p_to);
  select * into d from public.metric_definitions where id = p_metric order by version desc limit 1; if not found then return null; end if;
  return jsonb_build_object('definition', to_jsonb(d), 'from', f, 'to', t, 'basis', v_basis, 'read_at', now(), 'figure', app.figure(m, d, f, t, v_basis), 'can_export', app.may_export(m, null),
    'history', case when d.kind in ('rate', 'mean', 'sum', 'count') and app.reads_all_reports(m) and d.unit <> 'money' then (select coalesce(jsonb_agg(jsonb_build_object('on', o.business_date, 'value', o.value, 'numerator', o.numerator, 'denominator', o.denominator) order by o.business_date), '[]'::jsonb) from public.metric_observations o where o.metric = d.id and o.version = d.version and o.business_date > t - 30 and o.business_date <= t) end);
end $$;

-- ---------------------------------------------------------------------------------------------
-- Corrections register, and the service page for the operator (no business content)
-- ---------------------------------------------------------------------------------------------
create or replace function public.report_corrections_page()
returns jsonb language plpgsql stable security definer set search_path = '' as $$
declare m uuid := app.current_person_id();
begin
  if m is null then perform app.fail('unauthenticated', 'Sign in with an active Luxurycon account.'); end if;
  return jsonb_build_object('disputes', (select coalesce(jsonb_agg(jsonb_build_object('id', k.id, 'ref', k.ref, 'fact', k.fact, 'was', k.published_value, 'now', k.corrected_value, 'state', k.state, 'raised_by', app.person_name(k.raised_by), 'raised_at', k.raised_at, 'reviewer', app.person_name(k.reviewer_id), 'due_at', k.due_at, 'report_date', r.business_date, 'subject', coalesce(p.ref, r.case_ref), 'mine', k.reviewer_id = m and k.state = 'open') order by k.state = 'open' desc, k.raised_at desc), '[]'::jsonb)
      from public.report_corrections k join public.reports r on r.id = k.report_id left join public.projects p on p.id = r.project_id where app.person_can_read_report(m, r.id)),
    'amendments', (select coalesce(jsonb_agg(y), '[]'::jsonb) from (select jsonb_build_object('report_id', r.id, 'edition', e.edition, 'subject', coalesce(p.ref, r.case_ref), 'title', coalesce(p.name, r.title, q.name), 'report_date', r.business_date, 'at', e.generated_at, 'reason', e.amendment_reason, 'changed', e.changed_fields) y from public.report_editions e join public.reports r on r.id = e.report_id left join public.projects p on p.id = r.project_id left join public.processes q on q.id = r.process_id where e.kind = 'amendment' and app.person_can_read_report(m, r.id) order by e.generated_at desc limit 60) z),
    'unreconciled', (select coalesce(jsonb_agg(jsonb_build_object('id', q.id, 'name', q.name, 'queue', x.v - 'items')), '[]'::jsonb) from public.processes q, lateral (select app.process_queue(q.id, now() - interval '1 day', now()) v) x where q.is_active and app.person_can_read_process(m, q.id) and not (x.v ->> 'reconciled')::boolean));
end $$;

create or replace function public.get_correction(p_id uuid)
returns jsonb language plpgsql stable security definer set search_path = '' as $$
declare m uuid := app.current_person_id(); k public.report_corrections; r public.reports;
begin
  select * into k from public.report_corrections where id = p_id; if m is null or k.id is null or not app.person_can_read_report(m, k.report_id) then return null; end if; select * into r from public.reports where id = k.report_id;
  return jsonb_build_object('correction', to_jsonb(k) || jsonb_build_object('raised_by_name', app.person_name(k.raised_by), 'reviewer_name', app.person_name(k.reviewer_id), 'decided_by_name', app.person_name(k.decided_by)),
    'report', jsonb_build_object('id', r.id, 'on', r.business_date, 'edition', r.current_edition, 'name', coalesce((select ref || ' ' || name from public.projects where id = r.project_id), (select name from public.processes where id = r.process_id), r.case_ref || ' ' || r.title)),
    'document', (select jsonb_build_object('id', id, 'title', title) from public.documents where id = k.document_id and app.person_can_read_document(m, id)),
    'can', jsonb_build_object('decide', k.state = 'open' and k.reviewer_id is not distinct from m and k.raised_by <> m, 'assign', k.state = 'open' and app.person_has_role(m, 'MGT')));
end $$;

create or replace function public.report_service()
returns jsonb language plpgsql stable security definer set search_path = '' as $$
declare m uuid := app.current_person_id(); v_today date := app.business_date();
begin
  if m is null or not app.runs_reports(m) then return null; end if;
  return jsonb_build_object('runs', (select coalesce(jsonb_agg(jsonb_build_object('on', g.d::date, 'run_id', n.id, 'started_at', n.started_at, 'finished_at', n.finished_at, 'cutoff_at', coalesce(n.cutoff_at, app.report_cutoff(g.d::date)), 'expected', coalesce(c.expected, n.expected_count), 'published', coalesce(c.published, n.produced_count), 'on_time', c.on_time, 'complete', c.complete, 'checked_at', c.checked_at, 'first_state', c.first_state,
        'state', case when now() < app.report_cutoff(g.d::date) then 'open' when n.id is null then 'absent' when c.business_date is null then 'unknown' else c.state end) order by g.d desc), '[]'::jsonb) from generate_series(greatest(v_today - 30, coalesce((select min(app.business_date(created_at)) from public.companies), v_today)), v_today, interval '1 day') g(d) left join public.report_runs n on n.business_date = g.d::date left join public.report_checks c on c.business_date = g.d::date),
    'failed', (select coalesce(jsonb_agg(jsonb_build_object('id', r.id, 'on', r.business_date, 'scope', r.scope_type, 'ref', r.case_ref, 'error', r.failure) order by r.business_date desc, r.case_ref), '[]'::jsonb) from public.reports r where not r.produced and r.business_date > v_today - 31),
    'jobs', (select coalesce(jsonb_agg(jsonb_build_object('job', j.job, 'last_at', j.at, 'last_ok', j.ok, 'error', j.err)), '[]'::jsonb) from (select distinct on (job) job, started_at at, ok, details -> 'errors' err from public.job_runs where job in ('tick', 'check') order by job, started_at desc) j),
    'push', (select jsonb_build_object('waiting', count(*) filter (where state = 'queued'), 'failed', count(*) filter (where state = 'failed')) from public.notification_deliveries), 'can_restore', app.person_has_role(m, 'IT') or app.person_has_role(m, 'MGT'),
    'exporters', case when app.person_has_role(m, 'MGT') then (select coalesce(jsonb_agg(jsonb_build_object('id', g.id, 'person', app.person_name(g.person_id), 'project', (select ref from public.projects where id = g.project_id), 'purpose', g.purpose, 'until', g.valid_until) order by g.created_at desc), '[]'::jsonb) from public.access_grants g where g.access_class = 'EXPORT' and g.revoked_at is null and coalesce(g.valid_until, now()) >= now()) end);
end $$;

-- ---------------------------------------------------------------------------------------------
-- My results
-- ---------------------------------------------------------------------------------------------
create or replace function app.review_brief(v public.reviews, p_person uuid)
returns jsonb language sql stable security definer set search_path = '' as $$
  select jsonb_build_object('id', v.id, 'ref', v.ref, 'person', app.person_name(v.person_id), 'manager', app.person_name(v.manager_id), 'from', v.period_from, 'to', v.period_to, 'state', v.state, 'respond_by', v.respond_by, 'responded_at', v.responded_at, 'recheck', v.recheck_at is not null, 'next_review_on', v.next_review_on, 'open_challenges', (select count(*) from public.review_challenges where review_id = v.id and state = 'open'))
$$;
create or replace function public.my_results(p_from date default null, p_to date default null)
returns jsonb language plpgsql stable security definer set search_path = '' as $$
declare m uuid := app.current_person_id(); f date; t date; v_mgt boolean;
begin
  if m is null then perform app.fail('unauthenticated', 'Sign in with an active Luxurycon account.'); end if;
  select * into f, t from app.figure_period(coalesce(p_from, date_trunc('month', app.business_date())::date), p_to); v_mgt := app.person_has_role(m, 'MGT');
  return jsonb_build_object('from', f, 'to', t, 'evidence', app.evidence_pack(m, f, t), 'trial', app.policy_bool('reports.reviews_trial', true),
    'standards', (select coalesce(jsonb_agg(to_jsonb(s) || jsonb_build_object('person', app.person_name(s.person_id), 'set_by_name', app.person_name(s.set_by), 'mine', s.person_id = m, 'set_late', app.business_date(s.set_at) > s.period_from) order by s.period_to desc), '[]'::jsonb) from public.review_standards s where s.replaced_at is null and (s.person_id = m or s.set_by = m)),
    'own', (select coalesce(jsonb_agg(app.review_brief(v, m) order by v.period_to desc), '[]'::jsonb) from public.reviews v where v.person_id = m and v.shared_at is not null),
    'managed', (select coalesce(jsonb_agg(app.review_brief(v, m) order by v.state = 'finalized', v.period_to desc), '[]'::jsonb) from public.reviews v where v.manager_id = m),
    'to_decide', (select coalesce(jsonb_agg(jsonb_build_object('id', g.id, 'ref', g.ref, 'subject', g.subject, 'due_at', g.due_at) order by g.due_at), '[]'::jsonb) from public.review_challenges g where g.reviewer_id = m and g.state = 'open'),
    'unassigned', case when v_mgt then (select coalesce(jsonb_agg(jsonb_build_object('id', g.id, 'ref', g.ref, 'due_at', g.due_at)), '[]'::jsonb) from public.review_challenges g join public.reviews v on v.id = g.review_id where g.state = 'open' and v.person_id <> m and (g.reviewer_id is null or g.due_at < now())) else '[]'::jsonb end,
    'commitments', (select coalesce(jsonb_agg(jsonb_build_object('review_id', v.id, 'ref', v.ref, 'what', x ->> 'what', 'due_on', x ->> 'due_on') order by x ->> 'due_on'), '[]'::jsonb) from public.reviews v join lateral (select * from public.review_conclusions c where c.review_id = v.id order by c.no desc limit 1) c on true, jsonb_array_elements(c.commitments) x where v.state = 'finalized' and x ->> 'person_id' = m::text),
    'can', jsonb_build_object('standard', v_mgt, 'prepare', v_mgt or app.person_has_role(m, 'LEAD', null, (select primary_division_id from public.people where id = m)), 'lead_only', not v_mgt),
    'managers', (select coalesce(jsonb_agg(jsonb_build_object('id', x, 'name', app.person_name(x)) order by app.person_name(x)), '[]'::jsonb) from app.people_with_role('MGT') x));
end $$;

create or replace function public.get_review(p_id uuid)
returns jsonb language plpgsql stable security definer set search_path = '' as $$
declare m uuid := app.current_person_id(); v public.reviews; e public.review_editions; v_mgr boolean; v_changed jsonb := '[]'::jsonb;
begin
  select * into v from public.reviews where id = p_id; if m is null or v.id is null or not app.can_read_review(m, v) then return null; end if;
  select * into e from public.review_editions where review_id = v.id and edition = v.current_edition; v_mgr := m = v.manager_id;
  if v.state <> 'finalized' then v_changed := app.pack_changes(e.content, app.evidence_pack(v.person_id, v.period_from, v.period_to), true); end if;
  return jsonb_build_object('review', to_jsonb(v) - 'recheck_reason' || jsonb_build_object('person', app.person_name(v.person_id), 'manager', app.person_name(v.manager_id), 'recheck_reason', case when v_mgr then v.recheck_reason end), 'edition', to_jsonb(e), 'changed_since', jsonb_array_length(v_changed),
    'editions', (select jsonb_agg(jsonb_build_object('edition', edition, 'at', created_at, 'reason', reason, 'changes', changes) order by edition) from public.review_editions where review_id = v.id),
    'standard', (select to_jsonb(s) || jsonb_build_object('set_by_name', app.person_name(s.set_by), 'set_late', app.business_date(s.set_at) > s.period_from) from public.review_standards s where s.id = v.standard_id),
    'challenges', (select coalesce(jsonb_agg(to_jsonb(g) || jsonb_build_object('reviewer', app.person_name(g.reviewer_id), 'decided_by_name', app.person_name(g.decided_by)) order by g.raised_at), '[]'::jsonb) from public.review_challenges g where g.review_id = v.id),
    'conclusions', (select coalesce(jsonb_agg(to_jsonb(c) || jsonb_build_object('decided_by_name', app.person_name(c.decided_by)) order by c.no desc), '[]'::jsonb) from public.review_conclusions c where c.review_id = v.id),
    'can', jsonb_build_object('manage', v_mgr, 'answer', m = v.person_id and v.state in ('shared', 'discussed'), 'challenge', m = v.person_id and v.state in ('shared', 'discussed', 'finalized'), 'export', m = v.person_id),
    'managers', case when v_mgr then (select coalesce(jsonb_agg(jsonb_build_object('id', x, 'name', app.person_name(x))), '[]'::jsonb) from app.people_with_role('MGT') x where x not in (v.manager_id, v.person_id)) end);
end $$;

-- The challenge reviewer sees the disputed record and both accounts, not the review.
create or replace function public.get_review_challenge(p_id uuid)
returns jsonb language plpgsql stable security definer set search_path = '' as $$
declare m uuid := app.current_person_id(); g public.review_challenges; v public.reviews; v_who boolean; v_assign boolean;
begin
  select * into g from public.review_challenges where id = p_id; select * into v from public.reviews where id = g.review_id; if m is null or g.id is null then return null; end if;
  v_who := app.person_is_active(m) and m is not distinct from g.reviewer_id; v_assign := g.state = 'open' and m <> v.person_id and app.person_has_role(m, 'MGT') and (g.reviewer_id is null or g.due_at < now() or m is not distinct from g.reviewer_id);
  if not (v_who or v_assign or app.can_read_review(m, v)) then return null; end if;
  if not v_who and not app.can_read_review(m, v) then return jsonb_build_object('challenge', jsonb_build_object('id', g.id, 'ref', g.ref, 'state', g.state, 'due_at', g.due_at, 'reviewer', app.person_name(g.reviewer_id)), 'can', jsonb_build_object('decide', false, 'assign', v_assign)); end if;
  return jsonb_build_object('challenge', to_jsonb(g) || jsonb_build_object('person', app.person_name(v.person_id), 'reviewer', app.person_name(g.reviewer_id), 'decided_by_name', app.person_name(g.decided_by)), 'review_id', case when app.can_read_review(m, v) then v.id end,
    'record', (select x from public.review_editions e, jsonb_array_elements(e.content -> 'rows') x where e.review_id = v.id and e.edition = g.edition and (x ->> 'task_id')::uuid = g.task_id),
    'document', (select jsonb_build_object('id', id, 'title', title) from public.documents where id = g.document_id and app.person_can_read_document(m, id)),
    'can', jsonb_build_object('decide', v_who and g.state = 'open' and not app.challenge_conflict(m, g.task_id, v.person_id), 'assign', v_assign));
end $$;

-- ---------------------------------------------------------------------------------------------
-- Exports: recorded first, then downloaded within minutes, with the access checked again
-- ---------------------------------------------------------------------------------------------
create or replace function app.export_allowed(p_person uuid, x public.report_exports)
returns boolean language plpgsql stable security definer set search_path = '' as $$
declare r public.reports; y public.report_papers; v public.reviews;
begin
  if not app.person_is_active(p_person) or x.person_id <> p_person then return false; end if;
  case x.kind
    when 'report' then select * into r from public.reports where id = (x.params ->> 'id')::uuid; return r.id is not null and app.person_can_read_report(p_person, r.id) and app.may_export(p_person, r.project_id);
    when 'paper' then select * into y from public.report_papers where id = (x.params ->> 'id')::uuid; return y.id is not null and app.can_read_paper(p_person, y) and app.may_export(p_person, y.project_id);
    when 'figure' then return app.may_export(p_person, null);
    -- personal evidence leaves the platform only with the person it is about
    else select * into v from public.reviews where id = (x.params ->> 'id')::uuid; return (x.params ->> 'id' is null) or (v.person_id = p_person and v.shared_at is not null);
  end case;
end $$;

create or replace function app.op_report_export(p_actor uuid, p jsonb)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare x public.report_exports; v_subject text; v jsonb;
begin
  perform app.require_fields(p, 'kind'); if p ->> 'kind' not in ('report', 'paper', 'figure', 'evidence') then perform app.fail('invalid_input', 'Choose what to export.'); end if;
  v := jsonb_strip_nulls(jsonb_build_object('id', app.j_uuid(p, 'id'), 'edition', (p ->> 'edition')::int, 'metric', app.j_text(p, 'metric'), 'from', app.j_date(p, 'from'), 'to', app.j_date(p, 'to'), 'basis', coalesce(app.j_text(p, 'basis'), 'latest')));
  if p ->> 'kind' in ('report', 'paper') and not v ? 'id' then perform app.fail('missing_fields', 'Choose what to export.'); end if;
  v_subject := case p ->> 'kind' when 'report' then (select coalesce((select ref from public.projects where id = r.project_id), r.case_ref) || ' ' || r.business_date from public.reports r where r.id = (v ->> 'id')::uuid) when 'paper' then (select family || ' ' || business_date || ' edition ' || edition from public.report_papers where id = (v ->> 'id')::uuid)
    when 'figure' then (select id || ' ' || name from public.metric_definitions where id = v ->> 'metric' order by version desc limit 1) else coalesce((select ref from public.reviews where id = (v ->> 'id')::uuid), 'Own evidence') end;
  x.kind := p ->> 'kind'; x.params := v; x.person_id := p_actor;
  if v_subject is null or not app.export_allowed(p_actor, x) then perform app.fail('forbidden', 'You need permission from management to export this.'); end if;
  insert into public.report_exports (kind, params, subject, person_id) values (x.kind, v, v_subject, p_actor) returning * into x;
  perform app.log_event(p_actor, 'REPORT.EXPORT', 'report_export', x.id, null, null, null, null, (v ->> 'edition')::int, null, jsonb_build_object('kind', x.kind, 'subject', case when x.kind = 'evidence' then null else v_subject end, 'basis', v ->> 'basis'));
  return jsonb_build_object('export_id', x.id);
end $$;

create or replace function public.get_export(p_id uuid)
returns jsonb language plpgsql stable security definer set search_path = '' as $$
declare m uuid := app.current_person_id(); x public.report_exports; v jsonb; v_rows jsonb; v_head jsonb;
begin
  select * into x from public.report_exports where id = p_id; if m is null or x.id is null or x.expires_at < now() or not app.export_allowed(m, x) then return null; end if;
  v_head := jsonb_build_object('Subject', x.subject, 'Exported by', app.person_name(m), 'Exported at', to_char(now() at time zone 'Africa/Addis_Ababa', 'YYYY-MM-DD HH24:MI'), 'Label', case when x.kind = 'evidence' then 'Personal and confidential' else 'Luxurycon internal' end);
  case x.kind
    when 'report' then v := public.get_report((x.params ->> 'id')::uuid, (x.params ->> 'edition')::int);
      v_head := v_head || jsonb_build_object('Edition', v -> 'edition' ->> 'edition', 'Cutoff', to_char((v -> 'edition' ->> 'cutoff_at')::timestamptz at time zone 'Africa/Addis_Ababa', 'YYYY-MM-DD HH24:MI'), 'Input', v -> 'edition' ->> 'input_status', 'Accepted progress %', v -> 'edition' -> 'content' -> 'progress' ->> 'accepted_pct', 'Planned %', v -> 'edition' -> 'content' -> 'progress' ->> 'planned_pct');
      v_rows := coalesce(v -> 'edition' -> 'content' -> 'progress' -> 'packages', v -> 'edition' -> 'content' -> 'backlog' -> 'items', v -> 'edition' -> 'content' -> 'activity');
    when 'paper' then v := public.get_paper((x.params ->> 'id')::uuid); v_head := v_head || jsonb_build_object('Edition', v -> 'paper' ->> 'edition', 'Period', (v -> 'paper' ->> 'period_from') || ' to ' || (v -> 'paper' ->> 'business_date'));
      v := v -> 'content'; v_rows := case when v ? 'rows' then v -> 'rows' when v ? 'packages' then v -> 'packages' when v ? 'projects' then v -> 'projects' when jsonb_typeof(v -> 'out') = 'array' then (v -> 'out') || case when jsonb_typeof(v -> 'in') = 'array' then v -> 'in' else '[]'::jsonb end
        else (select coalesce(jsonb_agg((y - 'queue') || ((y -> 'queue') - 'items' - 'movements')), '[]'::jsonb) from jsonb_array_elements(v -> 'processes') y) end;
    when 'figure' then v := public.get_figure(x.params ->> 'metric', (x.params ->> 'from')::date, (x.params ->> 'to')::date, x.params ->> 'basis'); v_rows := v -> 'figure' -> 'rows';
      v_head := v_head || jsonb_build_object('Period', (v ->> 'from') || ' to ' || (v ->> 'to'), 'Basis', case v ->> 'basis' when 'original' then 'As published' else 'Latest corrected records' end, 'Calculation', v -> 'definition' ->> 'calculation', 'Result', (select string_agg(coalesce(y ->> 'value', 'none') || ' ' || (y ->> 'unit'), ', ') from jsonb_array_elements(v -> 'figure' -> 'values') y));
    else v := case when x.params ? 'id' then public.get_review((x.params ->> 'id')::uuid) -> 'edition' -> 'content' else app.evidence_pack(m, (x.params ->> 'from')::date, (x.params ->> 'to')::date) end;
      v_head := v_head || jsonb_build_object('Period', (v ->> 'period_from') || ' to ' || (v ->> 'period_to')); v_rows := (select coalesce(jsonb_agg(y - 'due_changes' - 'holds' - 'holders'), '[]'::jsonb) from jsonb_array_elements(v -> 'rows') y);
  end case;
  return jsonb_build_object('head', v_head, 'rows', coalesce(v_rows, '[]'::jsonb), 'name', 'luxurycon-' || x.kind || '-' || to_char(x.created_at, 'YYYYMMDD-HH24MI'));
end $$;

-- The task page: which past holds this reader may check, and where a case may move
alter function public.get_task(uuid) set schema app;
alter function app.get_task(uuid) rename to get_task_core;
create or replace function public.get_task(p_id uuid)
returns jsonb language plpgsql stable security definer set search_path = '' as $$
declare v jsonb := app.get_task_core(p_id); m uuid := app.current_person_id(); t public.tasks;
begin
  if v is null then return null; end if; select * into t from public.tasks where id = p_id;
  return v || jsonb_build_object('blockers', (select coalesce(jsonb_agg(y || jsonb_build_object('checked_state', b.checked_state, 'checked_by_name', app.person_name(b.checked_by), 'checked_note', b.checked_note, 'checked_from', b.checked_from, 'checked_to', b.checked_to,
      'can_check', b.state <> 'open' and b.checked_state = 'waiting' and t.kind = 'controlled' and m is distinct from b.raised_by and m is distinct from t.owner_id and (app.person_leads_task(m, t) or m is not distinct from t.reviewer_id)) order by o), '[]'::jsonb) from jsonb_array_elements(v -> 'blockers') with ordinality z(y, o) join public.task_blockers b on b.id = (y ->> 'id')::uuid),
    'move_to', case when t.kind = 'controlled' and t.process_id is not null and t.state not in ('draft', 'closed', 'declined', 'cancelled') and app.person_leads_task(m, t) and not exists (select 1 from public.renewal_cases where task_id = t.id) then (select jsonb_agg(jsonb_build_object('value', q.id, 'label', q.name) order by q.name) from public.processes q where q.is_active and q.id <> t.process_id and q.code <> 'RENEWALS') end);
end $$;

-- ---------------------------------------------------------------------------------------------
-- My work
-- ---------------------------------------------------------------------------------------------
alter function public.my_work() set schema app;
alter function app.my_work() rename to my_work_contracts;
create or replace function public.my_work()
returns jsonb language plpgsql stable security definer set search_path = '' as $$
declare v jsonb := app.my_work_contracts(); m uuid := app.current_person_id(); v_more jsonb; v_today date := app.business_date();
begin
  if m is null then return v; end if;
  select coalesce(jsonb_agg(x), '[]'::jsonb) into v_more from (
    select jsonb_build_object('rank', 7, 'type', 'report_correction', 'id', k.id, 'ref', k.ref, 'title', k.fact, 'action', 'Decide a disputed fact in a report', 'due_at', k.due_at) x from public.report_corrections k where k.state = 'open' and k.reviewer_id = m and app.person_can_read_report(m, k.report_id)
    union all select jsonb_build_object('rank', 7, 'type', 'review_challenge', 'id', g.id, 'ref', g.ref, 'title', 'Disputed record', 'action', 'Decide a challenge', 'due_at', g.due_at) from public.review_challenges g where g.state = 'open' and g.reviewer_id = m
    union all select jsonb_build_object('rank', 9, 'type', 'review', 'id', r.id, 'ref', r.ref, 'title', 'Review of your work', 'action', 'Check the evidence and answer', 'due_at', r.respond_by) from public.reviews r where r.person_id = m and r.state = 'shared' and r.responded_at is null
    union all select jsonb_build_object('rank', 12, 'type', 'review', 'id', r.id, 'ref', r.ref, 'title', 'Review of an employee', 'action', case when r.recheck_at is not null then 'Look at changed evidence' when r.state in ('prepared', 'reopened') then 'Check and share the review' when r.state = 'shared' then 'Hold and record the discussion' else 'Write the conclusion' end, 'since', r.prepared_at)
      from public.reviews r where r.manager_id = m and ((r.state in ('prepared', 'reopened', 'discussed') and not exists (select 1 from public.review_challenges where review_id = r.id and state = 'open')) or (r.state = 'shared' and (r.responded_at is not null or r.respond_by < now())) or r.recheck_at is not null)
    union all select jsonb_build_object('rank', 16, 'type', 'review_standard', 'id', s.id, 'ref', s.ref, 'title', 'Your expected results', 'action', 'Read and confirm', 'since', s.set_at) from public.review_standards s where s.person_id = m and s.accepted_at is null and s.replaced_at is null and s.period_to >= v_today
    union all select jsonb_build_object('rank', 17, 'type', 'review', 'id', r.id, 'ref', r.ref, 'title', x ->> 'what', 'action', 'Keep a commitment from a review', 'due_at', x ->> 'due_on') from public.reviews r join lateral (select * from public.review_conclusions c where c.review_id = r.id order by c.no desc limit 1) c on true, jsonb_array_elements(c.commitments) x where r.state = 'finalized' and app.can_read_review(m, r) and x ->> 'person_id' = m::text and (x ->> 'due_on')::date between v_today - 7 and v_today + 7
    union all select jsonb_build_object('rank', 22, 'type', 'task', 'id', t.id, 'ref', t.ref, 'title', b.impact, 'action', 'Check a past hold', 'since', b.resolved_at) from public.task_blockers b join public.tasks t on t.id = b.task_id where b.state <> 'open' and b.checked_state = 'waiting' and b.resolved_at > now() - interval '45 days' and t.kind = 'controlled' and t.reviewer_id = m and b.raised_by <> m and t.owner_id is distinct from m
    union all select jsonb_build_object('rank', 2, 'type', 'report_run', 'id', r.id, 'ref', r.case_ref, 'title', to_char(r.business_date, 'DD Mon'), 'action', 'Restore a daily report') from public.reports r where not r.produced and r.business_date > v_today - 8 and app.person_has_role(m, 'IT')) q;
  if jsonb_array_length(v_more) = 0 then return v; end if;
  return v || jsonb_build_object('next', (select coalesce(jsonb_agg(x order by (x ->> 'rank')::int, x ->> 'due_at' nulls last), '[]'::jsonb) from (select y x from jsonb_array_elements(v -> 'next') y union all select y || '{"kind": "reporting"}'::jsonb || case when (y ->> 'due_at')::timestamptz < case when length(y ->> 'due_at') = 10 then v_today::timestamptz else now() end then '{"overdue": true}'::jsonb else '{}'::jsonb end from jsonb_array_elements(v_more) y) z));
end $$;

-- ---------------------------------------------------------------------------------------------
-- Catalogue, row level security and privileges
-- ---------------------------------------------------------------------------------------------
insert into public.actions (code, title, matrix, initiator, decision, control, maker_may_decide, implemented, source_ref) values
  ('R03', 'Check daily run', 'reports', 'BOT', 'IT', 'Compare the expected list with the published reports. An absent run is an incident.', false, true, 'Vol 13 R03'),
  ('R10', 'Correct a report', 'reports', 'Any reader', 'Named reviewer', 'Keep the original. Add an edition that names the difference and the verified source.', false, true, 'Vol 13 R10'),
  ('VA25', 'Performance review', 'reports', 'LEAD / MGT', 'MGT', 'Agree the results before the period. Keep the evidence private. No total score.', false, true, 'Vol 13 VA25') on conflict (code) do nothing;
update public.actions set implemented = true where code = 'A03';
update public.form_definitions set entry_mode = 'native', native_path = case when id = 'VA25' then '/results' else '/reports' end where id in ('A03', 'VA10', 'VA25');

do $$
declare t text; f record;
begin
  foreach t in array array['report_checks', 'package_history', 'report_corrections', 'metric_definitions', 'metric_observations', 'report_papers', 'review_standards', 'reviews', 'review_editions', 'review_conclusions', 'review_challenges', 'report_exports'] loop
    execute format('alter table public.%I enable row level security', t); execute format('revoke all on public.%I from public, anon, authenticated, service_role', t); execute format('grant select on public.%I to service_role', t);
  end loop;
  for f in select p.oid::regprocedure as sig from pg_proc p join pg_namespace n on n.oid = p.pronamespace where n.nspname in ('app', 'public')
              and (p.proacl is null or exists (select 1 from aclexplode(p.proacl) a where a.grantee = 0) or (n.nspname = 'app' and (p.proname like '%\_contracts' or p.proname like '%\_core' or p.proname = 'build_process_report_buying'))) loop
    execute 'revoke all on function ' || f.sig || ' from public, anon, authenticated, service_role';
  end loop;
  for f in select p.oid::regprocedure as sig from pg_proc p join pg_namespace n on n.oid = p.pronamespace where n.nspname = 'public' and p.proname in ('reports_home', 'get_report', 'get_paper', 'figures', 'get_figure', 'report_corrections_page', 'get_correction', 'report_service', 'my_results', 'get_review', 'get_review_challenge', 'get_export', 'get_task', 'my_work') loop
    execute 'grant execute on function ' || f.sig || ' to authenticated';
  end loop;
  grant execute on function public.worker_check() to service_role;
end $$;
