-- 0043 Volume 16, part 2: moving existing records in
--
-- Rules carried here
--   * The extract never changes. A correction is kept beside the original value.
--   * Rows wait in a staging area. A row there updates nothing, reminds nobody and opens no case.
--   * Every source row is counted once: loaded, already on record, left out or held. A held row stops the batch.
--   * Similar spelling is no identity. A name counts only after a person confirmed whom or what it means.
--   * Loading uses the same operations, checks and permissions as a person at the screen.
--   * A rehearsal does the whole load and takes it back. Nothing stays, only what happened and how long it took.
--   * The source system and record key are stable. The same row again has no effect. A changed row waits for a person.
--   * A client agreement is never treated as verified here. A project arrives as a draft.

create table public.ro_loads (
  id             uuid primary key default gen_random_uuid(),
  ref            text not null unique,
  release_id     uuid not null references public.ro_releases(id),
  item_id        uuid not null references public.ro_items(id),       -- the batch MB01 to MB10
  target         text not null check (target in ('people', 'suppliers', 'projects', 'items', 'renewals', 'linked')),
  content        text not null check (content in ('opening', 'history', 'changes')),
  source_system  text not null,                                      -- company, register: the first part of the stable key
  location       text not null,                                      -- where the untouched source is kept
  document_id    uuid references public.documents(id),
  custodian_id   uuid not null references public.people(id),
  period_from    date,
  period_until   date,
  extracted_at   timestamptz not null,
  cutoff_at      timestamptz not null,
  last_event     text,                                               -- settles changes with the same time
  key_column     text not null,
  columns        text[] not null,
  mark           text not null,                                      -- fingerprint of the rows as received
  expected_rows  int not null check (expected_rows > 0),
  totals         jsonb not null default '[]'::jsonb,                 -- [{label, column, by, value, expected}]
  mapping        jsonb not null default '{}'::jsonb,                 -- field of the platform -> column of the source
  owner_id       uuid not null references public.people(id),         -- business owner of the records
  reviewer_id    uuid not null references public.people(id),
  state          text not null default 'staging' check (state in ('staging', 'signed', 'loaded', 'cancelled')),
  change_no      int not null default 1,
  sign_note      text,
  signed_at      timestamptz,
  restore_point  text,
  loaded_by      uuid references public.people(id),
  loaded_at      timestamptz,
  cancel_note    text,
  created_by     uuid not null references public.people(id),
  created_at     timestamptz not null default now(),
  constraint ro_loads_reviewer_ck check (reviewer_id not in (created_by, owner_id) and reviewer_id is distinct from loaded_by),
  constraint ro_loads_cutoff_ck check (cutoff_at <= extracted_at)
);
create index ro_loads_item_idx on public.ro_loads (item_id);
create index ro_loads_release_idx on public.ro_loads (release_id);
create index ro_loads_reviewer_idx on public.ro_loads (reviewer_id) where state = 'staging';

create table public.ro_rows (
  id          uuid primary key default gen_random_uuid(),
  load_id     uuid not null references public.ro_loads(id),
  line_no     int not null,
  record_key  text not null,
  raw         jsonb not null,
  mark        text not null,
  corrections jsonb not null default '{}'::jsonb,
  clean       jsonb,                                                 -- after mapping and correction
  state       text not null default 'new' check (state in ('new', 'ready', 'held', 'same', 'omitted', 'loaded')),
  problem     text,
  alike       jsonb,
  distinct_ok boolean not null default false,                        -- a person confirmed that it is not the similar record
  decided     text check (decided in ('match', 'omit', 'keep')),
  reason      text,
  settled_by  uuid references public.people(id),
  settled_at  timestamptz,
  target_type text,
  target_id   uuid,
  target_ref  text,
  unique (load_id, line_no)
);
create index ro_rows_state_idx on public.ro_rows (load_id, state);
create or replace function app.ro_row_fixed()
returns trigger language plpgsql set search_path = '' as $$
begin
  if tg_op = 'DELETE' or row(new.load_id, new.line_no, new.record_key, new.raw, new.mark) is distinct from row(old.load_id, old.line_no, old.record_key, old.raw, old.mark) then
    raise exception 'The extract cannot be changed.' using errcode = 'P0001', detail = 'immutable'; end if;
  return new;
end $$;
create trigger ro_rows_fixed before update or delete on public.ro_rows for each row execute function app.ro_row_fixed();

-- The stable key of everything that was loaded.
create table public.ro_keys (
  source_system text not null,
  record_key    text not null,
  mark          text not null,
  revision      int not null default 1,
  target_type   text not null,
  target_id     uuid not null,
  target_ref    text,
  row_id        uuid not null references public.ro_rows(id),
  updated_at    timestamptz not null default now(),
  primary key (source_system, record_key)
);

create table public.ro_tries (
  id          bigint generated always as identity primary key,
  load_id     uuid not null references public.ro_loads(id),
  change_no   int not null,
  made        int not null,
  failed      int not null,
  held        int not null,
  slowest_ms  int not null,
  slowest_line int,
  started_at  timestamptz not null,
  finished_at timestamptz not null,
  tried_by    uuid not null references public.people(id)
);
create index ro_tries_load_idx on public.ro_tries (load_id, id desc);
create trigger ro_tries_immutable before update or delete on public.ro_tries for each row execute function app.block_mutation();

-- What a name in an old register means here.
create table public.ro_aliases (
  id            uuid primary key default gen_random_uuid(),
  kind          text not null check (kind in ('person', 'division', 'record')),
  source_system text not null,
  value         text not null,
  norm          text not null,
  target_type   text not null,
  target_id     uuid not null,
  target_label  text not null,
  state         text not null default 'proposed' check (state in ('proposed', 'confirmed', 'refused')),
  load_id       uuid not null references public.ro_loads(id),
  proposed_by   uuid not null references public.people(id),
  proposed_at   timestamptz not null default now(),
  decided_by    uuid references public.people(id),
  decided_at    timestamptz,
  note          text,
  constraint ro_aliases_decided_ck check (decided_by is null or decided_by <> proposed_by)
);
create unique index ro_aliases_key on public.ro_aliases (kind, source_system, norm) where state <> 'refused';
create index ro_aliases_load_idx on public.ro_aliases (load_id);

-- ---------------------------------------------------------------------------------------------
-- What each kind of record needs
-- ---------------------------------------------------------------------------------------------
create or replace function app.ro_fields(p_target text)
returns jsonb language sql immutable set search_path = '' as $$
  select case p_target
    when 'people' then '[{"key":"full_name","label":"Full name","kind":"text","required":true},{"key":"employee_ref","label":"Employee number","kind":"text"},{"key":"email","label":"Email","kind":"text"},{"key":"phone","label":"Phone","kind":"text"},{"key":"job_title","label":"Job title","kind":"text"},{"key":"primary_division_id","label":"Division","kind":"division"}]'
    when 'suppliers' then '[{"key":"legal_name","label":"Registered name","kind":"text","required":true},{"key":"kind","label":"Kind of supplier","kind":"choice","required":true,"choices":["manufacturer","intermediary","trader","service","authority"]},{"key":"registration","label":"Registration number","kind":"text"},{"key":"trading_name","label":"Trading name","kind":"text"},{"key":"country","label":"Country","kind":"text"},{"key":"contact","label":"Contact","kind":"text"},{"key":"products","label":"Products","kind":"text"}]'
    when 'projects' then '[{"key":"name","label":"Project name","kind":"text","required":true},{"key":"entry_route","label":"How it started","kind":"choice","required":true,"choices":["potential","direct","internal"]},{"key":"purpose","label":"Purpose","kind":"text"},{"key":"lead_division_id","label":"Lead division","kind":"division"},{"key":"client_name","label":"Client","kind":"text"},{"key":"site_location","label":"Site","kind":"text"},{"key":"source","label":"Source of the job","kind":"text"},{"key":"external_contract_ref","label":"Contract number of the client","kind":"text"},{"key":"currency","label":"Currency","kind":"text"},{"key":"preliminary_value","label":"Estimated value","kind":"number"}]'
    when 'items' then '[{"key":"name","label":"Item name","kind":"text","required":true},{"key":"category","label":"Category","kind":"choice","required":true,"choices":["equipment","component","bulk","reel","consumable","tool","installed"]},{"key":"tracking","label":"Tracked by","kind":"choice","required":true,"choices":["quantity","lot","reel","serial"]},{"key":"unit","label":"Unit","kind":"text","required":true},{"key":"manufacturer","label":"Manufacturer","kind":"text"},{"key":"model","label":"Model","kind":"text"},{"key":"grade","label":"Grade","kind":"text"},{"key":"specification","label":"Specification","kind":"text"}]'
    when 'renewals' then '[{"key":"kind","label":"Kind of paper","kind":"choice","required":true,"choices":["license","permit","insurance","guarantee","submission","other"]},{"key":"title","label":"Title","kind":"text","required":true},{"key":"issuing_office","label":"Issuing office","kind":"text","required":true},{"key":"processor_id","label":"Processor","kind":"person","required":true},{"key":"verifier_id","label":"Person who verifies","kind":"person","required":true},{"key":"backup_id","label":"Backup","kind":"person"},{"key":"lead_days","label":"Days to prepare","kind":"number","required":true},{"key":"entity_name","label":"Name on the paper","kind":"text"},{"key":"instrument_no","label":"Number of the paper","kind":"text"},{"key":"scope","label":"What it covers","kind":"text"},{"key":"expiry_date","label":"Expiry date","kind":"date"},{"key":"date_text","label":"Date as printed","kind":"text"},{"key":"site","label":"Site","kind":"text"}]'
    else '[{"key":"platform_ref","label":"Number of the record here","kind":"record"},{"key":"label","label":"What it is","kind":"text"}]' end::jsonb
$$;

-- A record of the platform by its number.
create or replace function app.ro_find(p_actor uuid, p_ref text)
returns jsonb language plpgsql stable security definer set search_path = '' as $$
declare t text; v_id uuid; v_ref text := upper(btrim(p_ref)); v_map constant text[] := array['projects:project', 'documents:document', 'tasks:task', 'renewals:renewal', 'stock_items:stock_item', 'stock_batches:stock_batch', 'com_contracts:com_contract', 'com_clocks:com_clock', 'com_events:com_event', 'buy_orders:buy_order', 'buy_suppliers:buy_supplier', 'buy_advances:buy_advance', 'buy_invoices:buy_invoice', 'com_certs:com_cert', 'form_records:form_record', 'daily_logs:log', 'inspections:inspection', 'defects:defect', 'stock_counts:stock_count', 'office_cases:office_case', 'custody_items:custody'];
begin
  if v_ref is null or v_ref = '' then return null; end if;
  select id into v_id from public.people where upper(employee_ref) = v_ref; if v_id is not null then return jsonb_build_object('type', 'person', 'id', v_id, 'ref', v_ref); end if;
  foreach t in array v_map loop
    if exists (select 1 from information_schema.columns where table_schema = 'public' and table_name = split_part(t, ':', 1) and column_name = 'ref') then
      execute format('select id from public.%I where upper(ref) = $1', split_part(t, ':', 1)) into v_id using v_ref;
      if v_id is not null then
        if (split_part(t, ':', 2) = 'project' and not app.person_can_read_project(p_actor, v_id)) or (split_part(t, ':', 2) = 'document' and not app.person_can_read_document(p_actor, v_id)) then return null; end if;
        return jsonb_build_object('type', split_part(t, ':', 2), 'id', v_id, 'ref', v_ref); end if; end if;
  end loop;
  return null;
end $$;

create or replace function app.ro_sees_rows(p_person uuid, l public.ro_loads)
returns boolean language sql stable security definer set search_path = '' as $$
  select p_person in (l.created_by, l.owner_id, l.reviewer_id, l.custodian_id) or app.person_has_role(p_person, 'MGT')
$$;
create or replace function app.ro_load(p_actor uuid, p jsonb, p_states text[] default array['staging', 'signed'])
returns public.ro_loads language plpgsql security definer set search_path = '' as $$
declare l public.ro_loads; r public.ro_releases;
begin
  select * into l from public.ro_loads where id = app.j_uuid(p, 'load_id') for update;
  if not found or not app.ro_sees_rows(p_actor, l) then perform app.fail('not_found', 'This item is unavailable.'); end if;
  if not l.state = any (p_states) then perform app.fail('invalid_transition', case l.state when 'loaded' then 'These records are already loaded.' when 'cancelled' then 'This import was stopped.' else 'This is not possible at this stage of the import.' end); end if;
  r := app.ro_open(p_actor, jsonb_build_object('release_id', l.release_id));
  return l;
end $$;

-- Something in the staging area changed: a signature and earlier rehearsals no longer count.
create or replace function app.ro_load_changed(p_load uuid)
returns void language sql security definer set search_path = '' as $$
  update public.ro_loads set change_no = change_no + 1, state = 'staging', signed_at = null, sign_note = null where id = p_load
$$;

create or replace function app.ro_number(p text)
returns numeric language plpgsql immutable set search_path = '' as $$
declare v text := replace(btrim(coalesce(p, '')), ' ', '');
begin
  if v ~ '^-?[0-9]{1,3}(,[0-9]{3})+(\.[0-9]+)?$' then v := replace(v, ',', ''); end if;
  if v ~ '^-?[0-9]+(\.[0-9]+)?$' then return v::numeric; end if;
  return null;
end $$;

-- Control totals: the sum of a column, whole or for one value of another column (for example one currency).
create or replace function app.ro_totals(l public.ro_loads)
returns jsonb language sql stable security definer set search_path = '' as $$
  select coalesce(jsonb_agg(t || jsonb_build_object('actual', q.s, 'unreadable', q.bad, 'ok', q.bad = 0 and q.s = (t ->> 'expected')::numeric) order by n), '[]'::jsonb)
    from jsonb_array_elements(l.totals) with ordinality z(t, n)
    cross join lateral (select coalesce(sum(app.ro_number(w.raw ->> (t ->> 'column'))), 0) s, count(*) filter (where nullif(btrim(w.raw ->> (t ->> 'column')), '') is not null and app.ro_number(w.raw ->> (t ->> 'column')) is null) bad
      from public.ro_rows w where w.load_id = l.id and (nullif(t ->> 'by', '') is null or btrim(w.raw ->> (t ->> 'by')) = btrim(t ->> 'value'))) q
$$;

create or replace function app.ro_counts(p_load uuid)
returns jsonb language sql stable security definer set search_path = '' as $$
  select jsonb_build_object('rows', count(*), 'loaded', count(*) filter (where state = 'loaded'), 'same', count(*) filter (where state = 'same'), 'omitted', count(*) filter (where state = 'omitted'), 'held', count(*) filter (where state = 'held'), 'ready', count(*) filter (where state = 'ready'), 'new', count(*) filter (where state = 'new')) from public.ro_rows where load_id = p_load
$$;

-- ---------------------------------------------------------------------------------------------
-- Checking the rows
-- ---------------------------------------------------------------------------------------------
-- Names are compared without case, spaces and signs. Letters of every script stay: two Amharic names are two names.
create or replace function app.ro_norm(p_text text)
returns text language sql immutable set search_path = '' as $$
  select coalesce(nullif(regexp_replace(lower(normalize(coalesce(p_text, ''), NFKC)), '[][[:space:]!-/:-@^_`{-~\\]+', '', 'g'), ''), nullif(btrim(p_text), ''))
$$;

create or replace function app.ro_examine(l public.ro_loads, p_actor uuid)
returns void language plpgsql security definer set search_path = '' as $$
declare w public.ro_rows; f jsonb; v_raw text; v_val jsonb; c jsonb; v_bad text[]; k public.ro_keys; a public.ro_aliases; v_id uuid; v_num numeric; v_date date; v_sim jsonb; v_t jsonb; v_text text;
  -- a double is never overlooked, but what it is stays with the people who may open it
  v_hidden constant jsonb := '{"type": "hidden", "id": "hidden", "ref": "", "title": "A record that you cannot open. Ask management."}';
begin
  for w in select * from public.ro_rows where load_id = l.id and decided is null and state <> 'loaded' order by line_no loop
    c := '{}'::jsonb; v_bad := '{}'; v_sim := null; v_t := null;
    if w.record_key = '' then v_bad := v_bad || 'The key of this row is empty.'::text; end if;
    if exists (select 1 from public.ro_rows o where o.load_id = l.id and o.record_key = w.record_key and o.id <> w.id and o.state <> 'omitted') then v_bad := v_bad || 'The same key stands on more than one row.'::text; end if;
    select * into k from public.ro_keys where source_system = l.source_system and record_key = w.record_key;
    if k.source_system is not null and k.mark = w.mark and cardinality(v_bad) = 0 then
      update public.ro_rows set state = 'same', problem = null, alike = null, target_type = k.target_type, target_id = k.target_id, target_ref = k.target_ref where id = w.id; continue; end if;
    if k.source_system is not null then
      select 'This record was loaded before and the source has changed: ' || coalesce(string_agg(x.key || ' was ' || coalesce(nullif(o.raw ->> x.key, ''), 'empty') || ', now ' || coalesce(nullif(x.value, ''), 'empty'), '; '), 'a column was added or removed') || '.' into v_text
        from jsonb_each_text(w.raw) x join public.ro_rows o on o.id = k.row_id where x.value is distinct from o.raw ->> x.key;
      update public.ro_rows set state = 'held', problem = v_text, alike = null, target_type = k.target_type, target_id = k.target_id, target_ref = k.target_ref where id = w.id; continue; end if;
    for f in select * from jsonb_array_elements(app.ro_fields(l.target)) loop
      v_raw := nullif(btrim(coalesce(w.corrections ->> (f ->> 'key'), case when l.mapping ->> (f ->> 'key') is not null then w.raw ->> (l.mapping ->> (f ->> 'key')) end)), ''); v_val := null;
      if v_raw is null then if coalesce((f ->> 'required')::boolean, false) then v_bad := v_bad || ((f ->> 'label') || ' is missing.'); end if; continue; end if;
      case f ->> 'kind'
        when 'number' then v_num := app.ro_number(v_raw); if v_num is null then v_bad := v_bad || ((f ->> 'label') || ': "' || v_raw || '" is not a number.'); else v_val := to_jsonb(v_num); end if;
        when 'date' then
          begin v_date := case when v_raw ~ '^\d{4}-\d{2}-\d{2}$' then v_raw::date when v_raw ~ '^\d{1,2}/\d{1,2}/\d{4}$' then make_date(split_part(v_raw, '/', 3)::int, split_part(v_raw, '/', 2)::int, split_part(v_raw, '/', 1)::int) end;
          exception when others then v_date := null; end;
          if v_date is null or v_date not between date '1990-01-01' and date '2100-01-01' then v_bad := v_bad || ((f ->> 'label') || ': "' || v_raw || '" is not a date like 2027-03-31 or 31/03/2027 in the Gregorian calendar.'); else v_val := to_jsonb(v_date); end if;
        when 'choice' then if f -> 'choices' ? lower(v_raw) then v_val := to_jsonb(lower(v_raw)); else v_bad := v_bad || ((f ->> 'label') || ': "' || v_raw || '" is not one of the choices.'); end if;
        when 'person' then
          select id into v_id from public.people where status = 'active' and (upper(employee_ref) = upper(v_raw) or lower(email) = lower(v_raw)); if v_id is null then select target_id into v_id from public.ro_aliases where kind = 'person' and source_system = l.source_system and norm = app.ro_norm(v_raw) and state = 'confirmed'; end if;
          if v_id is null then v_bad := v_bad || ((f ->> 'label') || ': nobody confirmed yet who "' || v_raw || '" is.'); else v_val := to_jsonb(v_id); end if;
        when 'division' then
          select id into v_id from public.divisions where upper(code) = upper(v_raw) or lower(name) = lower(v_raw); if v_id is null then select target_id into v_id from public.ro_aliases where kind = 'division' and source_system = l.source_system and norm = app.ro_norm(v_raw) and state = 'confirmed'; end if;
          if v_id is null then v_bad := v_bad || ((f ->> 'label') || ': nobody confirmed yet which division "' || v_raw || '" is.'); else v_val := to_jsonb(v_id); end if;
        when 'record' then
          v_t := app.ro_find(p_actor, v_raw);
          if v_t is null then select * into a from public.ro_aliases where kind = 'record' and source_system = l.source_system and norm = app.ro_norm(v_raw) and state = 'confirmed'; if a.id is not null then v_t := jsonb_build_object('type', a.target_type, 'id', a.target_id, 'ref', a.target_label); end if; end if;
          if v_t is null then v_bad := v_bad || ('There is no record "' || v_raw || '" here that you can open.'); else v_val := to_jsonb(v_raw); end if;
        else v_val := to_jsonb(v_raw); end case;
      if v_val is not null then c := c || jsonb_build_object(f ->> 'key', v_val); end if;
    end loop;
    if l.target = 'linked' and v_t is null and cardinality(v_bad) = 0 then v_bad := v_bad || 'Enter this record on its own page first. Then give its number here.'::text; end if;
    -- possible doubles: inside the file and on record. They wait until a person says what they are.
    if cardinality(v_bad) = 0 and not w.distinct_ok then
      v_sim := case l.target
        when 'people' then (select jsonb_agg(jsonb_build_object('type', 'person', 'id', x.id, 'ref', x.employee_ref, 'title', x.full_name)) from public.people x where app.ro_norm(x.full_name) = app.ro_norm(c ->> 'full_name') or lower(x.email) = lower(c ->> 'email') or upper(x.employee_ref) = upper(c ->> 'employee_ref'))
        when 'suppliers' then (select jsonb_agg(jsonb_build_object('type', 'buy_supplier', 'id', x.id, 'ref', x.ref, 'title', x.legal_name)) from public.buy_suppliers x where app.ro_norm(c ->> 'legal_name') in (app.ro_norm(x.legal_name), app.ro_norm(x.trading_name)))
        when 'projects' then (select jsonb_agg(case when app.person_can_read_project(p_actor, x.id) then jsonb_build_object('type', 'project', 'id', x.id, 'ref', coalesce(x.ref, 'Draft'), 'title', x.name) else v_hidden end) from public.projects x where app.ro_norm(x.name) = app.ro_norm(c ->> 'name'))
        when 'items' then (select jsonb_agg(jsonb_build_object('type', 'stock_item', 'id', x.id, 'ref', x.ref, 'title', x.name)) from public.stock_items x where x.state <> 'retired' and (app.ro_norm(x.name) = app.ro_norm(c ->> 'name') or (app.ro_norm(x.model) = app.ro_norm(c ->> 'model') and app.ro_norm(x.manufacturer) = app.ro_norm(c ->> 'manufacturer'))))
        when 'renewals' then (select jsonb_agg(case when app.person_can_read_renewal(p_actor, x.id) then jsonb_build_object('type', 'renewal', 'id', x.id, 'ref', x.ref, 'title', x.title) else v_hidden end) from public.renewals x where x.state <> 'ended' and (app.ro_norm(x.title) = app.ro_norm(c ->> 'title') or exists (select 1 from public.renewal_revisions v where v.renewal_id = x.id and app.ro_norm(v.instrument_no) = app.ro_norm(c ->> 'instrument_no')))) end;
      if v_sim is not null then v_bad := v_bad || 'A record like this is already here. Say if it is the same one.'::text; end if;
    end if;
    update public.ro_rows set clean = c, state = case when cardinality(v_bad) = 0 then 'ready' else 'held' end, problem = nullif(array_to_string(v_bad, ' '), ''), alike = v_sim, target_type = v_t ->> 'type', target_id = (v_t ->> 'id')::uuid, target_ref = v_t ->> 'ref' where id = w.id;
  end loop;
  -- two rows of the file that name the same thing
  if l.target <> 'linked' then
    update public.ro_rows u set state = 'held', problem = case when l.target = 'suppliers' and u.clean ->> 'registration' is not null then 'Another row has the same name. Compare the registration numbers. Finance decides if it is one company.' else 'Another row of this file has the same name. Say if it is the same one.' end
     where u.load_id = l.id and u.state = 'ready' and not u.distinct_ok and exists (select 1 from public.ro_rows o where o.load_id = l.id and o.id <> u.id and o.state in ('ready', 'held')
       and app.ro_norm(coalesce(o.clean ->> 'full_name', o.clean ->> 'legal_name', o.clean ->> 'title', o.clean ->> 'name')) = app.ro_norm(coalesce(u.clean ->> 'full_name', u.clean ->> 'legal_name', u.clean ->> 'title', u.clean ->> 'name')));
  end if;
end $$;

-- ---------------------------------------------------------------------------------------------
-- Commands
-- ---------------------------------------------------------------------------------------------
create or replace function app.op_rollout_import(p_actor uuid, p jsonb)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare r public.ro_releases := app.ro_open(p_actor, p); i public.ro_items; l public.ro_loads; v_rows jsonb := p -> 'rows'; v_n int; v_key text := app.j_text(p, 'key_column'); v_cols text[]; v_ok text[]; t jsonb; v_owner uuid := app.j_uuid(p, 'owner_id');
begin
  i := app.ro_item(p_actor, p, r); if app.ro_kind(i.code) <> 'batch' then perform app.fail('invalid_input', 'Choose one of the ten batches.'); end if;
  if not i.included then perform app.fail('policy_hold', 'These records are outside the scope of the release.'); end if;
  perform app.require_fields(p, 'target', 'content', 'source_system', 'location', 'custodian_id', 'extracted_at', 'cutoff_at', 'key_column', 'expected_rows', 'owner_id', 'reviewer_id', 'rows');
  if not (app.person_has_role(p_actor, 'IT') or app.ro_leads(p_actor, r) or p_actor = i.owner_id) then perform app.fail('forbidden', 'IT, the coordinator or the owner of these records starts an import.'); end if;
  v_ok := case i.code when 'MB01' then array['people'] when 'MB02' then array['projects', 'linked'] when 'MB06' then array['suppliers', 'linked'] when 'MB07' then array['items', 'linked'] when 'MB09' then array['renewals', 'linked'] else array['linked'] end;
  if not p ->> 'target' = any (v_ok) then perform app.fail('invalid_input', 'These records do not belong to this batch.'); end if;
  if p ->> 'content' not in ('opening', 'history', 'changes') then perform app.fail('invalid_input', 'Say if these are opening balances, history or later changes.'); end if;
  perform app.eng_person(app.j_uuid(p, 'custodian_id'), 'keeper of the source'); perform app.eng_person(v_owner, 'owner'); perform app.ro_other(p_actor, app.j_uuid(p, 'reviewer_id'), 'reviewer');
  if app.j_uuid(p, 'reviewer_id') = v_owner then perform app.fail('invalid_input', 'The reviewer is somebody other than the owner of the records.'); end if;
  if app.j_ts(p, 'extracted_at') > now() + interval '5 minutes' then perform app.fail('invalid_input', 'The time is in the future.'); end if;
  if app.j_ts(p, 'cutoff_at') > app.j_ts(p, 'extracted_at') then perform app.fail('invalid_input', 'The cutoff is not later than the extract.'); end if;
  if jsonb_typeof(v_rows) <> 'array' then perform app.fail('invalid_input', 'The file could not be read.'); end if;
  v_n := jsonb_array_length(v_rows); if v_n > 1000 then perform app.fail('invalid_input', 'One import holds at most 1,000 rows. Split the file.'); end if;
  if exists (select 1 from jsonb_array_elements(v_rows) x where jsonb_typeof(x) <> 'object') then perform app.fail('invalid_input', 'The file could not be read.'); end if;
  select array_agg(distinct k) into v_cols from jsonb_array_elements(v_rows) x, jsonb_object_keys(x) k;
  if not v_key = any (v_cols) then perform app.fail('invalid_input', 'Choose the column that holds the number of each record. The position of a row is no key.'); end if;
  if v_n <> app.j_num(p, 'expected_rows') then perform app.fail('policy_hold', 'The file has ' || v_n || ' rows but ' || app.num_text(app.j_num(p, 'expected_rows')) || ' were expected. Find the difference first.'); end if;
  for t in select * from jsonb_array_elements(coalesce(p -> 'totals', '[]'::jsonb)) loop
    if not coalesce(t ->> 'column', '') = any (v_cols) or app.ro_number(t ->> 'expected') is null or (nullif(t ->> 'by', '') is not null and (not t ->> 'by' = any (v_cols) or nullif(t ->> 'value', '') is null)) then perform app.fail('invalid_input', 'Check the control totals. Each needs a column of the file and an amount.'); end if; end loop;
  perform app.stock_evidence(p_actor, app.j_uuid(p, 'document_id'));
  insert into public.ro_loads (ref, release_id, item_id, target, content, source_system, location, document_id, custodian_id, period_from, period_until, extracted_at, cutoff_at, last_event, key_column, columns, mark, expected_rows, totals, owner_id, reviewer_id, created_by)
  values (app.next_ref('ro_load', 'LC-IMP', 5), r.id, i.id, p ->> 'target', p ->> 'content', btrim(p ->> 'source_system'), btrim(p ->> 'location'), app.j_uuid(p, 'document_id'), app.j_uuid(p, 'custodian_id'), app.j_date(p, 'period_from'), app.j_date(p, 'period_until'), app.j_ts(p, 'extracted_at'), app.j_ts(p, 'cutoff_at'), app.j_text(p, 'last_event'),
    v_key, v_cols, md5(v_rows::text), v_n, (select coalesce(jsonb_agg(x || jsonb_build_object('expected', app.ro_number(x ->> 'expected'))), '[]'::jsonb) from jsonb_array_elements(coalesce(p -> 'totals', '[]'::jsonb)) x), v_owner, app.j_uuid(p, 'reviewer_id'), p_actor) returning * into l;
  insert into public.ro_rows (load_id, line_no, record_key, raw, mark) select l.id, n, coalesce(btrim(x ->> v_key), ''), x, md5(x::text) from jsonb_array_elements(v_rows) with ordinality z(x, n);
  -- new work on a batch: an earlier confirmation that everything was moved no longer holds
  update public.ro_items set state = 'open', checked_at = null, version = version + 1 where id = i.id and state in ('done', 'checked');
  perform app.log_event(p_actor, 'ROLLOUT.IMPORT', 'ro_load', l.id, l.ref, null, null, 'staging', null, null, jsonb_build_object('batch', i.code, 'rows', v_n));
  return jsonb_build_object('load_id', l.id, 'ref', l.ref);
end $$;

create or replace function app.op_rollout_map(p_actor uuid, p jsonb)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare l public.ro_loads := app.ro_load(p_actor, p); v_map jsonb := '{}'::jsonb; f jsonb; v text;
begin
  if p_actor = l.reviewer_id then perform app.fail('forbidden', 'You review this import. Somebody else prepares it.'); end if;
  for f in select * from jsonb_array_elements(app.ro_fields(l.target)) loop
    v := nullif(btrim(p -> 'mapping' ->> (f ->> 'key')), '');
    if v is not null then if not v = any (l.columns) then perform app.fail('invalid_input', 'The file has no column "' || v || '".'); end if; v_map := v_map || jsonb_build_object(f ->> 'key', v);
    elsif coalesce((f ->> 'required')::boolean, false) then perform app.fail('missing_fields', 'Choose the column for ' || (f ->> 'label') || '.'); end if; end loop;
  update public.ro_loads set mapping = v_map where id = l.id returning * into l; perform app.ro_load_changed(l.id); perform app.ro_examine(l, p_actor);
  perform app.log_event(p_actor, 'ROLLOUT.MAP', 'ro_load', l.id, l.ref, null, null, null, null, null, v_map);
  return app.ro_counts(l.id);
end $$;

create or replace function app.op_rollout_row(p_actor uuid, p jsonb)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare l public.ro_loads := app.ro_load(p_actor, p); w public.ro_rows; v_do text := p ->> 'choice'; v_t jsonb; v_new jsonb; v_key text;
begin
  if p_actor = l.reviewer_id then perform app.fail('forbidden', 'You review this import. Somebody else prepares it.'); end if;
  if l.mapping = '{}'::jsonb and l.target <> 'linked' then perform app.fail('invalid_transition', 'Say first what each column means.'); end if;
  perform app.require_fields(p, 'choice', 'reason');
  select * into w from public.ro_rows where id = app.j_uuid(p, 'row_id') and load_id = l.id for update; if not found then perform app.fail('not_found', 'This item is unavailable.'); end if;
  if w.state = 'same' and w.decided is null then perform app.fail('invalid_transition', 'This record is already here. Nothing needs to be done.'); end if;
  if l.target = 'suppliers' and v_do in ('different', 'match', 'omit') and not (app.stock_role(p_actor, 'ACC') or app.is_authority_holder(p_actor, 'FIN')) then perform app.fail('forbidden', 'Finance decides if two suppliers are one company.'); end if;
  if v_do = 'correct' then
    if w.record_key = '' then perform app.fail('policy_hold', 'Without a key this row cannot be followed. Give it a number in the source and import the file again.'); end if;
    v_new := w.corrections;
    for v_key in select x ->> 'key' from jsonb_array_elements(app.ro_fields(l.target)) x loop if nullif(btrim(p -> 'values' ->> v_key), '') is not null then v_new := v_new || jsonb_build_object(v_key, btrim(p -> 'values' ->> v_key)); end if; end loop;
    if v_new = w.corrections then perform app.fail('missing_fields', 'Enter at least one corrected value.'); end if;
    update public.ro_rows set corrections = v_new, decided = null where id = w.id;
  elsif v_do = 'different' then
    if w.alike is null and w.problem not like 'Another row%' then perform app.fail('invalid_transition', 'There is no similar record to compare with.'); end if;
    if l.target = 'suppliers' and nullif(btrim(coalesce(w.corrections ->> 'registration', w.raw ->> (l.mapping ->> 'registration'))), '') is null then perform app.fail('missing_fields', 'Two companies with the same name are told apart by their registration number. Add it first.'); end if;
    update public.ro_rows set distinct_ok = true, decided = null where id = w.id;
  elsif v_do = 'match' then
    v_t := app.ro_find(p_actor, p ->> 'ref'); if v_t is null then perform app.fail('invalid_input', 'There is no record with this number that you can open.'); end if;
    if l.target = 'linked' then update public.ro_rows set corrections = corrections || jsonb_build_object('platform_ref', upper(btrim(p ->> 'ref'))), decided = null where id = w.id;
    elsif v_t ->> 'type' <> (case l.target when 'people' then 'person' when 'suppliers' then 'buy_supplier' when 'projects' then 'project' when 'items' then 'stock_item' else 'renewal' end) then perform app.fail('invalid_input', 'This number belongs to another kind of record.');
    else update public.ro_rows set decided = 'match', state = 'same', problem = null, target_type = v_t ->> 'type', target_id = (v_t ->> 'id')::uuid, target_ref = v_t ->> 'ref' where id = w.id; end if;
  elsif v_do = 'keep' then
    if not exists (select 1 from public.ro_keys where source_system = l.source_system and record_key = w.record_key) then perform app.fail('invalid_transition', 'This record was not loaded before.'); end if;
    update public.ro_rows set decided = 'keep', state = 'same', problem = null where id = w.id;
  elsif v_do = 'omit' then update public.ro_rows set decided = 'omit', state = 'omitted', problem = null, target_type = null, target_id = null, target_ref = null where id = w.id;
  elsif v_do = 'again' then update public.ro_rows set decided = null, distinct_ok = false, corrections = '{}'::jsonb where id = w.id;
  else perform app.fail('invalid_input', 'Choose what happens with this row.'); end if;
  update public.ro_rows set reason = btrim(p ->> 'reason'), settled_by = p_actor, settled_at = now() where id = w.id;
  perform app.ro_load_changed(l.id); perform app.ro_examine(l, l.created_by);
  perform app.log_event(p_actor, 'ROLLOUT.ROW', 'ro_load', l.id, l.ref, null, w.state, (select state from public.ro_rows where id = w.id), null, p ->> 'reason', jsonb_build_object('line', w.line_no, 'choice', v_do));
  return app.ro_counts(l.id);
end $$;

create or replace function app.op_rollout_alias(p_actor uuid, p jsonb)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare l public.ro_loads := app.ro_load(p_actor, p); v_kind text := p ->> 'kind'; v_id uuid; v_type text; v_label text; v_t jsonb; v_norm text; a public.ro_aliases;
begin
  perform app.require_fields(p, 'kind', 'value'); v_norm := app.ro_norm(p ->> 'value');
  if v_kind = 'person' then v_id := app.eng_person(app.j_uuid(p, 'person_id'), 'person'); v_type := 'person'; v_label := app.person_name(v_id);
  elsif v_kind = 'division' then select id, name into v_id, v_label from public.divisions where id = app.j_uuid(p, 'division_id'); v_type := 'division';
  elsif v_kind = 'record' then v_t := app.ro_find(p_actor, p ->> 'ref'); v_id := (v_t ->> 'id')::uuid; v_type := v_t ->> 'type'; v_label := v_t ->> 'ref'; end if;
  if v_id is null then perform app.fail('invalid_input', 'Choose what this name means here.'); end if;
  if exists (select 1 from public.ro_aliases where kind = v_kind and source_system = l.source_system and norm = v_norm and state <> 'refused') then perform app.fail('duplicate', 'A meaning for this name is already recorded.'); end if;
  insert into public.ro_aliases (kind, source_system, value, norm, target_type, target_id, target_label, load_id, proposed_by) values (v_kind, l.source_system, btrim(p ->> 'value'), v_norm, v_type, v_id, v_label, l.id, p_actor) returning * into a;
  perform app.notify(case when l.owner_id = p_actor then l.reviewer_id else l.owner_id end, 'action', 'Confirm who or what a name means', '"' || a.value || '" as ' || a.target_label, 'ro_load', l.id, l.ref, 'alias', 'ro-alias:' || a.id);
  perform app.log_event(p_actor, 'ROLLOUT.ALIAS', 'ro_load', l.id, l.ref, null, null, 'proposed', null, null, jsonb_build_object('name', a.value, 'means', a.target_label));
  return jsonb_build_object('alias_id', a.id);
end $$;

create or replace function app.op_rollout_alias_decide(p_actor uuid, p jsonb)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare l public.ro_loads := app.ro_load(p_actor, p); a public.ro_aliases; v_ok boolean := app.j_bool(p, 'accept');
begin
  select * into a from public.ro_aliases where id = app.j_uuid(p, 'alias_id') and load_id = l.id for update; if not found or a.state <> 'proposed' then perform app.fail('not_found', 'This item is unavailable.'); end if;
  if a.proposed_by = p_actor then perform app.fail('forbidden', 'You proposed this. Another person confirms it.'); end if;
  if not (p_actor in (l.owner_id, l.reviewer_id) or app.person_has_role(p_actor, 'MGT')) then perform app.fail('forbidden', 'The owner or the reviewer of these records confirms a name.'); end if;
  if not v_ok then perform app.require_fields(p, 'note'); end if;
  update public.ro_aliases set state = case when v_ok then 'confirmed' else 'refused' end, decided_by = p_actor, decided_at = now(), note = app.j_text(p, 'note') where id = a.id;
  if not exists (select 1 from public.ro_aliases where load_id = l.id and state = 'proposed') then perform app.close_inbox('ro_load', l.id, 'alias'); end if;
  if v_ok and l.mapping <> '{}'::jsonb then perform app.ro_load_changed(l.id); perform app.ro_examine(l, l.created_by); end if;
  perform app.log_event(p_actor, 'ROLLOUT.NAME', 'ro_load', l.id, l.ref, null, 'proposed', case when v_ok then 'confirmed' else 'refused' end, null, app.j_text(p, 'note'), jsonb_build_object('name', a.value, 'means', a.target_label));
  return app.ro_counts(l.id);
end $$;

-- One row through the ordinary operation, with the rights of the person who loads.
create or replace function app.ro_put(p_actor uuid, l public.ro_loads, w public.ro_rows)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare v jsonb; c jsonb := w.clean;
begin
  case l.target
    when 'people' then v := app.op_person_save(p_actor, c); return jsonb_build_object('type', 'person', 'id', v ->> 'person_id', 'ref', v ->> 'employee_ref');
    when 'suppliers' then
      if c ->> 'registration' is not null then c := c || jsonb_build_object('contact', concat_ws('. ', c ->> 'contact', 'Registration ' || (c ->> 'registration'))); end if;
      -- two companies with one name: the number stays in the name so that nobody mixes them up
      if w.distinct_ok then c := c || jsonb_build_object('original_name', c ->> 'legal_name', 'legal_name', (c ->> 'legal_name') || ' (registration ' || (c ->> 'registration') || ')'); end if;
      v := app.op_supplier_save(p_actor, c - 'registration'); return jsonb_build_object('type', 'buy_supplier', 'id', v ->> 'supplier_id', 'ref', v ->> 'ref');
    when 'projects' then v := app.op_project_save_draft(p_actor, c); return jsonb_build_object('type', 'project', 'id', v ->> 'project_id', 'ref', 'Draft');
    when 'items' then v := app.op_item_save(p_actor, c); return jsonb_build_object('type', 'stock_item', 'id', v ->> 'item_id', 'ref', v ->> 'ref');
    when 'renewals' then v := app.op_renewal_save(p_actor, c || jsonb_build_object('confirm_not_duplicate', w.distinct_ok, 'note', 'Moved in from ' || l.source_system || ', record ' || w.record_key));
      if v ->> 'status' = 'similar_found' then perform app.fail('duplicate', 'A renewal like this is already here.'); end if; return jsonb_build_object('type', 'renewal', 'id', v ->> 'renewal_id', 'ref', v ->> 'ref');
    else return jsonb_build_object('type', w.target_type, 'id', w.target_id, 'ref', w.target_ref); end case;
end $$;

-- The whole load. A rehearsal, and a load in which one row fails, is taken back completely.
create or replace function app.ro_run_load(p_actor uuid, l public.ro_loads, p_final boolean)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare w public.ro_rows; v jsonb; v_made int := 0; v_fail jsonb := '[]'::jsonb; v_start timestamptz := clock_timestamp(); v_t timestamptz; v_ms int; v_slow int := 0; v_line int; v_msg text; v_code text; f jsonb; v_held int;
begin
  begin
    for w in select * from public.ro_rows where load_id = l.id and state = 'ready' order by line_no loop
      v_t := clock_timestamp();
      begin
        v := app.ro_put(p_actor, l, w);
        update public.ro_rows set state = 'loaded', target_type = v ->> 'type', target_id = (v ->> 'id')::uuid, target_ref = v ->> 'ref' where id = w.id;
        insert into public.ro_keys (source_system, record_key, mark, target_type, target_id, target_ref, row_id) values (l.source_system, w.record_key, w.mark, v ->> 'type', (v ->> 'id')::uuid, v ->> 'ref', w.id);
        v_made := v_made + 1;
      exception when others then
        get stacked diagnostics v_msg = message_text, v_code = pg_exception_detail;
        v_fail := v_fail || jsonb_build_object('id', w.id, 'line', w.line_no, 'code', v_code, 'message', case when sqlstate = 'P0001' then v_msg else 'The platform could not store this row: ' || v_msg end);
      end;
      v_ms := (extract(epoch from clock_timestamp() - v_t) * 1000)::int; if v_ms >= v_slow then v_slow := v_ms; v_line := w.line_no; end if;
    end loop;
    if not p_final or jsonb_array_length(v_fail) > 0 then raise exception 'take back' using errcode = 'RO001'; end if;
  exception when sqlstate 'RO001' then null;
  end;
  if jsonb_array_length(v_fail) > 0 and v_made = 0 and not exists (select 1 from jsonb_array_elements(v_fail) x where x ->> 'code' is distinct from 'forbidden') then perform app.fail('forbidden', (v_fail -> 0 ->> 'message') || ' This person starts the rehearsal and the load.'); end if;
  for f in select * from jsonb_array_elements(v_fail) loop update public.ro_rows set state = 'held', problem = f ->> 'message' where id = (f ->> 'id')::uuid; end loop;
  if jsonb_array_length(v_fail) > 0 then perform app.ro_load_changed(l.id); end if;
  select count(*) into v_held from public.ro_rows where load_id = l.id and state in ('held', 'new');
  if not p_final then insert into public.ro_tries (load_id, change_no, made, failed, held, slowest_ms, slowest_line, started_at, finished_at, tried_by) values (l.id, l.change_no, v_made, jsonb_array_length(v_fail), v_held, v_slow, v_line, v_start, clock_timestamp(), p_actor); end if;
  return jsonb_build_object('made', v_made, 'failed', jsonb_array_length(v_fail), 'held', v_held);
end $$;

create or replace function app.op_rollout_rehearse(p_actor uuid, p jsonb)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare l public.ro_loads := app.ro_load(p_actor, p, array['staging']); v jsonb;
begin
  if p_actor = l.reviewer_id then perform app.fail('forbidden', 'You review this import. Somebody else loads it.'); end if;
  if not exists (select 1 from public.ro_rows where load_id = l.id and state in ('ready', 'same', 'omitted')) then perform app.fail('policy_hold', 'No row is ready yet.'); end if;
  v := app.ro_run_load(p_actor, l, false);
  perform app.log_event(p_actor, 'ROLLOUT.REHEARSE', 'ro_load', l.id, l.ref, null, null, null, null, null, v);
  return v;
end $$;

create or replace function app.ro_load_blocks(l public.ro_loads)
returns text[] language plpgsql stable security definer set search_path = '' as $$
declare v text[] := '{}'; c jsonb := app.ro_counts(l.id); n int; v_need int := app.policy_int('rollout.rehearsals', 2);
begin
  if l.mapping = '{}'::jsonb and l.target <> 'linked' then v := v || 'The columns have no meaning yet.'::text; end if;
  n := (c ->> 'held')::int + (c ->> 'new')::int; if n > 0 then v := v || (n || case when n = 1 then ' row is held.' else ' rows are held.' end); end if;
  if exists (select 1 from jsonb_array_elements(app.ro_totals(l)) t where not (t ->> 'ok')::boolean) then v := v || 'A control total does not match.'::text; end if;
  if exists (select 1 from public.ro_aliases where load_id = l.id and state = 'proposed') then v := v || 'A name waits for confirmation.'::text; end if;
  select count(*) into n from public.ro_tries where load_id = l.id and change_no = l.change_no and failed = 0 and held = 0; if n < v_need then v := v || ('Clean rehearsals: ' || n || ' of ' || v_need || '.'); end if;
  return v;
end $$;

create or replace function app.op_rollout_sign(p_actor uuid, p jsonb)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare l public.ro_loads := app.ro_load(p_actor, p, array['staging']); v text[];
begin
  if p_actor <> l.reviewer_id then perform app.fail('forbidden', app.person_name(l.reviewer_id) || ' reviews this import.'); end if;
  if not app.j_bool(p, 'accept') then
    perform app.require_fields(p, 'note'); perform app.notify(l.created_by, 'action', 'An import came back', p ->> 'note', 'ro_load', l.id, l.ref, 'back', 'ro-load-back:' || l.id || ':' || l.change_no); perform app.ro_load_changed(l.id);
    perform app.log_event(p_actor, 'ROLLOUT.SIGN', 'ro_load', l.id, l.ref, null, 'staging', 'returned', null, p ->> 'note'); return '{}'::jsonb; end if;
  v := app.ro_load_blocks(l); if cardinality(v) > 0 then perform app.fail('policy_hold', array_to_string(v, ' ')); end if;
  if not (app.j_bool(p, 'parents') and app.j_bool(p, 'access') and app.j_bool(p, 'left_out')) then perform app.fail('missing_fields', 'Confirm the relations, the access and the rows that are left out. A matching count is not enough.'); end if;
  perform app.require_fields(p, 'note');
  update public.ro_loads set state = 'signed', sign_note = btrim(p ->> 'note'), signed_at = now() where id = l.id;
  perform app.notify(l.created_by, 'action', 'An import is signed and can be loaded', null, 'ro_load', l.id, l.ref, 'load', 'ro-load-signed:' || l.id || ':' || l.change_no);
  perform app.log_event(p_actor, 'ROLLOUT.SIGN', 'ro_load', l.id, l.ref, null, 'staging', 'signed', null, p ->> 'note', app.ro_counts(l.id));
  return '{}'::jsonb;
end $$;

create or replace function app.op_rollout_load(p_actor uuid, p jsonb)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare l public.ro_loads := app.ro_load(p_actor, p, array['signed']); v jsonb;
begin
  if p_actor = l.reviewer_id then perform app.fail('forbidden', 'You reviewed this import. Somebody else loads it.'); end if;
  perform app.require_fields(p, 'restore_point');
  v := app.ro_run_load(p_actor, l, true);
  if (v ->> 'failed')::int > 0 then return v || jsonb_build_object('warning', 'Nothing was loaded. ' || (v ->> 'failed') || case when (v ->> 'failed')::int = 1 then ' row was refused and is held now.' else ' rows were refused and are held now.' end, 'not_done', true); end if;
  -- a changed source that a person has judged counts as the known state from now on
  update public.ro_keys k set mark = w.mark, revision = k.revision + 1, row_id = w.id, updated_at = now() from public.ro_rows w where w.load_id = l.id and w.decided = 'keep' and k.source_system = l.source_system and k.record_key = w.record_key;
  insert into public.ro_keys (source_system, record_key, mark, target_type, target_id, target_ref, row_id) select l.source_system, w.record_key, w.mark, w.target_type, w.target_id, w.target_ref, w.id from public.ro_rows w where w.load_id = l.id and w.decided = 'match' and w.record_key <> '' on conflict (source_system, record_key) do nothing;
  update public.ro_loads set state = 'loaded', loaded_by = p_actor, loaded_at = now(), restore_point = btrim(p ->> 'restore_point') where id = l.id; perform app.close_inbox('ro_load', l.id);
  perform app.log_event(p_actor, 'ROLLOUT.LOAD', 'ro_load', l.id, l.ref, null, 'signed', 'loaded', null, null, app.ro_counts(l.id));
  return v;
end $$;

create or replace function app.op_rollout_stop_import(p_actor uuid, p jsonb)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare l public.ro_loads := app.ro_load(p_actor, p); r public.ro_releases;
begin
  select * into r from public.ro_releases where id = l.release_id; if not (p_actor = l.created_by or app.ro_leads(p_actor, r)) then perform app.fail('forbidden', 'The person who started it or the coordinator stops an import.'); end if;
  perform app.require_fields(p, 'reason'); update public.ro_loads set state = 'cancelled', cancel_note = btrim(p ->> 'reason') where id = l.id;
  update public.ro_aliases set state = 'refused', decided_by = p_actor, decided_at = now(), note = 'The import was stopped.' where load_id = l.id and state = 'proposed'; perform app.close_inbox('ro_load', l.id);
  perform app.log_event(p_actor, 'ROLLOUT.STOP_IMPORT', 'ro_load', l.id, l.ref, null, l.state, 'cancelled', null, p ->> 'reason');
  return '{}'::jsonb;
end $$;
