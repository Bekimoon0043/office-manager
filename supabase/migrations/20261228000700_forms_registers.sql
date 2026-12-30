-- 0007 Form catalogue and registers (Vol 18)
--
-- The 168 form definitions and 15 registers are reference data loaded from the Volume 18
-- catalogue. Core forms are implemented by their own modules (projects, work, documents,
-- authority, reports). Every other enabled form is captured through one generic record table
-- with catalogue-driven fields, validation, review routing and register listing, so further
-- volumes can replace a generic form with a dedicated module without a schema rewrite.
--
-- A generic record is a controlled register entry. It has no stock, ledger or payment effect.

create table public.registers (
  code               text primary key,           -- RG01
  name               text not null,
  owner_role         text not null,
  additional_columns text,
  guard              text,
  native_path        text                         -- screen that shows the module-backed part of the register
);

create table public.form_definitions (
  id                text primary key,            -- P01
  code              text not null unique,        -- FORM.P01
  title             text not null,
  grp               text not null,
  volume            int,
  action_code       text,                        -- ACT reference from the catalogue (text only)
  filing_class_code text references public.filing_classes(code),
  initiator         text not null,
  review            text not null,
  control           text,
  fields            jsonb not null default '[]'::jsonb,
  checks            jsonb not null default '[]'::jsonb,
  optional          boolean not null default false,
  system_record     boolean not null default false,
  register_code     text references public.registers(code),
  template_page     int,
  entry_mode        text not null check (entry_mode in ('native', 'generic', 'system', 'disabled')),
  native_path       text,
  initiator_roles   text[] not null default '{}',     -- empty = any employee
  route             jsonb not null default '{"options": []}'::jsonb,
  access_class      text not null default 'TEAM' check (access_class in ('TEAM', 'COST', 'LIMITED')),
  needs_project     boolean not null default false
);
create index form_definitions_register_idx on public.form_definitions (register_code);

create table public.form_records (
  id                  uuid primary key default gen_random_uuid(),
  company_id          uuid not null default app.company_id() references public.companies(id),
  ref                 text not null unique,            -- LC-F-F01-000001
  form_id             text not null references public.form_definitions(id),
  project_id          uuid references public.projects(id),
  process_id          uuid references public.processes(id),
  data                jsonb not null default '{}'::jsonb,
  lines               jsonb not null default '[]'::jsonb,
  evidence            jsonb not null default '[]'::jsonb,     -- fixed [{document_id, revision_id}]
  notes               text,
  recorded_on         date not null default app.business_date(),
  owner_id            uuid not null references public.people(id),
  next_owner_id       uuid references public.people(id),
  follow_up_at        timestamptz,
  reviewer_id         uuid references public.people(id),
  route_choice        int,
  access_class        text not null check (access_class in ('TEAM', 'COST', 'LIMITED')),
  state               text not null default 'draft'
                        check (state in ('draft', 'submitted', 'recorded', 'approved', 'returned', 'refused', 'void')),
  revision            int not null default 1,
  approval_request_id uuid references public.approval_requests(id),
  void_reason         text,
  created_by          uuid not null references public.people(id),
  created_at          timestamptz not null default now(),
  updated_at          timestamptz not null default now(),
  submitted_at        timestamptz,
  decided_at          timestamptz,
  version             int not null default 1
);
create index form_records_form_idx on public.form_records (form_id, state);
create index form_records_project_idx on public.form_records (project_id) where project_id is not null;
create index form_records_process_idx on public.form_records (process_id) where process_id is not null;
create index form_records_owner_idx on public.form_records (owner_id);
create index form_records_next_owner_idx on public.form_records (next_owner_id) where next_owner_id is not null;
create trigger form_records_touch before update on public.form_records
  for each row execute function app.touch_updated_at();

-- ---------------------------------------------------------------------------------------------
-- Access
-- ---------------------------------------------------------------------------------------------
create or replace function app.person_can_read_form_record(p_person uuid, p_record uuid)
returns boolean language plpgsql stable security definer set search_path = '' as $$
declare f public.form_records; d public.form_definitions; v_owner_role text;
begin
  if p_person is null then return false; end if;
  select * into f from public.form_records where id = p_record;
  if not found then return false; end if;
  if p_person in (f.created_by, f.owner_id) then return true; end if;
  if f.state = 'draft' then return false; end if;
  if p_person = f.reviewer_id or p_person = f.next_owner_id then return true; end if;
  if exists (select 1 from public.approval_requests r join public.approval_gates g on g.request_id = r.id
              where r.subject_type = 'form_record' and r.subject_id = f.id
                and (g.decided_by = p_person or g.designated_person_id = p_person
                     or (g.state in ('pending', 'held') and (select c.ok from app.gate_check(g.id, p_person) c)))) then
    return true;
  end if;
  if app.has_access_grant(p_person, f.access_class, f.project_id, null) then return true; end if;
  if f.access_class = 'COST' then
    return app.is_authority_holder(p_person, 'FIN', f.project_id) or app.person_has_role(p_person, 'ACC', f.project_id);
  elsif f.access_class = 'LIMITED' then
    return app.person_has_role(p_person, 'MGT');
  end if;
  -- TEAM
  if app.person_has_role(p_person, 'MGT') or app.person_has_role(p_person, 'AUD') then return true; end if;
  if f.project_id is not null and app.person_is_project_member(p_person, f.project_id) then return true; end if;
  if f.process_id is not null and app.person_can_read_process(p_person, f.process_id) then return true; end if;
  select * into d from public.form_definitions where id = f.form_id;
  select owner_role into v_owner_role from public.registers where code = d.register_code;
  if v_owner_role in ('TEC', 'FIN') then
    return app.is_authority_holder(p_person, v_owner_role, f.project_id);
  end if;
  return v_owner_role in (select code from public.roles) and v_owner_role <> 'EMP'
     and app.person_has_role(p_person, v_owner_role, f.project_id);
end $$;

create or replace function app.can_read_form_record(p_record uuid)
returns boolean language sql stable security definer set search_path = '' as $$
  select app.person_can_read_form_record(app.current_person_id(), p_record)
$$;

-- ---------------------------------------------------------------------------------------------
-- Field validation from the catalogue field rules (Vol 18 "field_rules")
-- ---------------------------------------------------------------------------------------------
create or replace function app.form_field_problem(p_field jsonb, p_value text)
returns text language plpgsql immutable set search_path = '' as $$
declare v_type text := p_field ->> 'type'; v_num numeric; v_label text := p_field ->> 'label';
begin
  if p_value is null or btrim(p_value) = '' then
    return case when (p_field ->> 'required')::boolean then v_label || ' is required' end;
  end if;
  begin
    case v_type
      when 'amount' then v_num := p_value::numeric; if v_num < 0 then return v_label || ' cannot be negative'; end if;
      when 'nonnegative' then v_num := p_value::numeric; if v_num < 0 then return v_label || ' cannot be negative'; end if;
      when 'signed_amount' then v_num := p_value::numeric;
      when 'positive' then v_num := p_value::numeric; if v_num <= 0 then return v_label || ' must be greater than zero'; end if;
      when 'percent' then v_num := p_value::numeric;
        if v_num < 0 or v_num > 100 then return v_label || ' must be between 0 and 100'; end if;
      when 'integer' then
        if p_value !~ '^[0-9]+$' then return v_label || ' must be a whole number of zero or more'; end if;
      when 'positive_integer' then
        if p_value !~ '^[0-9]+$' or p_value::numeric < 1 then return v_label || ' must be a whole number of at least 1'; end if;
      when 'currency' then
        if p_value !~ '^[A-Z]{3}$' then return v_label || ' must be a three-letter currency code'; end if;
      when 'date' then
        if p_value !~ '^\d{4}-\d{2}-\d{2}$' then return v_label || ' must be a date (YYYY-MM-DD)'; end if;
        perform p_value::date;
      when 'timestamp' then perform p_value::timestamptz;
      when 'choice' then
        if jsonb_array_length(coalesce(p_field -> 'choices', '[]'::jsonb)) > 0
           and not (p_field -> 'choices') ? p_value then
          return v_label || ' must be one of the listed options';
        end if;
      else null;
    end case;
  exception when others then
    return v_label || ' is not a valid ' || replace(v_type, '_', ' ');
  end;
  return null;
end $$;

create or replace function app.form_problems(p_form text, p_data jsonb, p_strict boolean)
returns text[] language sql stable security definer set search_path = '' as $$
  select coalesce(array_agg(x.problem order by x.ord), '{}')
    from (select app.form_field_problem(
                   case when p_strict then f.value else f.value || '{"required": false}'::jsonb end,
                   p_data ->> (f.value ->> 'key')) as problem, f.ordinality as ord
            from public.form_definitions d, jsonb_array_elements(d.fields) with ordinality f
           where d.id = p_form) x
   where x.problem is not null
$$;

create or replace function app.person_may_initiate_form(p_person uuid, d public.form_definitions, p_project uuid, p_process uuid)
returns boolean language plpgsql stable security definer set search_path = '' as $$
declare v_role text;
begin
  if cardinality(d.initiator_roles) = 0 then return true; end if;
  foreach v_role in array d.initiator_roles loop
    if v_role = 'EMP' then return true; end if;
    if v_role = 'PM' and p_project is not null and app.person_manages_project(p_person, p_project) then return true; end if;
    if v_role in ('TEC', 'FIN') then
      if app.is_authority_holder(p_person, v_role, p_project) then return true; end if;
    elsif app.person_has_role(p_person, v_role, p_project) then
      return true;
    end if;
  end loop;
  -- management can always open a record for a duty whose post is not filled
  return app.person_has_role(p_person, 'MGT');
end $$;

-- ---------------------------------------------------------------------------------------------
-- Commands
-- ---------------------------------------------------------------------------------------------
create or replace function app.op_form_save(p_actor uuid, p jsonb)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare
  v_id uuid := app.j_uuid(p, 'record_id'); f public.form_records; d public.form_definitions;
  v_project uuid := app.j_uuid(p, 'project_id'); v_process uuid := app.j_uuid(p, 'process_id');
  v_data jsonb := coalesce(p -> 'data', '{}'::jsonb); v_problems text[]; v_ev jsonb; v_evidence jsonb := '[]'::jsonb;
  v_doc uuid; v_rev uuid;
begin
  if v_id is null then
    perform app.require_fields(p, 'form_id');
    select * into d from public.form_definitions where id = p ->> 'form_id';
    if not found then perform app.fail('not_found', 'Unknown form.'); end if;
  else
    select * into f from public.form_records where id = v_id for update;
    if not found or f.created_by is distinct from p_actor then perform app.fail('not_found', 'This item is unavailable.'); end if;
    if f.state not in ('draft', 'returned') then
      perform app.fail('invalid_transition', 'Only a draft or a returned record can be edited.');
    end if;
    if (p ->> 'expected_version')::int is distinct from f.version and p ? 'expected_version' then
      perform app.fail('stale_version', 'This record changed after you opened it.');
    end if;
    select * into d from public.form_definitions where id = f.form_id;
  end if;
  if d.entry_mode = 'native' then
    perform app.fail('invalid_input', 'This form has its own screen in the platform. Use that screen.');
  elsif d.entry_mode = 'system' then
    perform app.fail('forbidden', 'This record is produced by the platform itself.');
  elsif d.entry_mode = 'disabled' then
    perform app.fail('policy_hold', 'This optional form is not enabled.');
  end if;
  if v_project is not null and not app.person_can_read_project(p_actor, v_project) then
    perform app.fail('invalid_input', 'Choose a project you can access.');
  end if;
  if not app.person_may_initiate_form(p_actor, d, v_project, v_process) then
    perform app.fail('forbidden', 'This form is started by: ' || d.initiator || '.');
  end if;
  v_problems := app.form_problems(d.id, v_data, false);
  if cardinality(v_problems) > 0 then
    perform app.fail('invalid_input', array_to_string(v_problems, '. ') || '.');
  end if;
  for v_ev in select value from jsonb_array_elements(coalesce(p -> 'evidence', '[]'::jsonb)) loop
    v_doc := nullif(v_ev ->> 'document_id', '')::uuid;
    v_rev := coalesce(nullif(v_ev ->> 'revision_id', '')::uuid, (select current_revision_id from public.documents where id = v_doc));
    if v_doc is null or v_rev is null or not app.person_can_read_document(p_actor, v_doc)
       or not app.revision_is_evidence(v_rev) then
      perform app.fail('missing_evidence', 'Evidence must be a registered record with a readable file.');
    end if;
    v_evidence := v_evidence || jsonb_build_array(jsonb_build_object('document_id', v_doc, 'revision_id', v_rev));
  end loop;

  if v_id is null then
    v_id := gen_random_uuid();
    insert into public.form_records (id, ref, form_id, project_id, process_id, data, lines, evidence, notes, owner_id,
      next_owner_id, follow_up_at, access_class, created_by, recorded_on)
    values (v_id, app.next_ref('form:' || d.id, 'LC-F-' || d.id, 6), d.id, v_project, v_process, v_data,
      coalesce(p -> 'lines', '[]'::jsonb), v_evidence, app.j_text(p, 'notes'), p_actor, app.j_uuid(p, 'next_owner_id'),
      app.j_ts(p, 'follow_up_at'), d.access_class, p_actor, coalesce(app.j_date(p, 'recorded_on'), app.business_date()));
  else
    update public.form_records set project_id = v_project, process_id = v_process, data = v_data,
      lines = coalesce(p -> 'lines', '[]'::jsonb), evidence = v_evidence, notes = app.j_text(p, 'notes'),
      next_owner_id = app.j_uuid(p, 'next_owner_id'), follow_up_at = app.j_ts(p, 'follow_up_at'),
      recorded_on = coalesce(app.j_date(p, 'recorded_on'), recorded_on),
      state = 'draft', revision = case when f.state = 'returned' then f.revision + 1 else f.revision end,
      version = version + 1
    where id = v_id;
  end if;
  return (select jsonb_build_object('record_id', id, 'ref', ref, 'state', state, 'version', version)
            from public.form_records where id = v_id);
end $$;

create or replace function app.op_form_submit(p_actor uuid, p jsonb)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare
  f public.form_records; d public.form_definitions; v_problems text[]; v_options jsonb; v_option jsonb;
  v_choice int := coalesce((p ->> 'route_choice')::int, 0); v_reviewer uuid := app.j_uuid(p, 'reviewer_id');
  v_gates jsonb := '[]'::jsonb; g jsonb; v_slot int; v_request uuid; e jsonb;
begin
  perform app.require_fields(p, 'record_id');
  select * into f from public.form_records where id = app.j_uuid(p, 'record_id') for update;
  if not found or f.created_by is distinct from p_actor then perform app.fail('not_found', 'This item is unavailable.'); end if;
  if f.state <> 'draft' then perform app.fail('invalid_transition', 'Only a draft can be submitted.'); end if;
  select * into d from public.form_definitions where id = f.form_id;
  if d.entry_mode <> 'generic' then perform app.fail('policy_hold', 'This form cannot be submitted here.'); end if;
  if d.needs_project and f.project_id is null then
    perform app.fail('missing_fields', 'Missing required information: project.');
  end if;
  if f.project_id is null and f.process_id is null then
    perform app.fail('missing_fields', 'Missing required information: project or company process (scope).');
  end if;
  v_problems := app.form_problems(d.id, f.data, true);
  if cardinality(v_problems) > 0 then
    perform app.fail('missing_fields', array_to_string(v_problems, '. ') || '.');
  end if;
  if not app.person_may_initiate_form(p_actor, d, f.project_id, f.process_id) then
    perform app.fail('forbidden', 'This form is started by: ' || d.initiator || '.');
  end if;

  v_options := coalesce(d.route -> 'options', '[]'::jsonb);
  if jsonb_array_length(v_options) = 0 then
    -- "Direct" forms are recorded on submission
    update public.form_records set state = 'recorded', submitted_at = now(), decided_at = now(), version = version + 1
     where id = f.id;
    perform app.log_event(p_actor, 'FORM.' || d.id || '.RECORD', 'form_record', f.id, f.ref, f.project_id, 'draft', 'recorded', f.revision);
    if f.next_owner_id is not null then
      perform app.notify(f.next_owner_id, 'action', 'A record names you as the next owner', d.title, 'form_record', f.id, f.ref,
        'next', 'form-next:' || f.id::text || ':' || f.revision::text, f.follow_up_at);
    end if;
    return jsonb_build_object('record_id', f.id, 'ref', f.ref, 'state', 'recorded');
  end if;

  if v_choice < 0 or v_choice >= jsonb_array_length(v_options) then
    perform app.fail('invalid_input', 'Choose the review route that applies.');
  end if;
  v_option := v_options -> v_choice;
  for g in select value from jsonb_array_elements(v_option -> 'gates') loop
    select count(*) + 1 into v_slot from jsonb_array_elements(v_gates) x where x ->> 'requirement' = g ->> 'requirement';
    if (g ->> 'designated')::boolean then
      if v_reviewer is null or v_reviewer = p_actor
         or not exists (select 1 from public.people where id = v_reviewer and status = 'active' and not is_service_account) then
        perform app.fail('missing_fields', 'Name an independent reviewer (' || coalesce(g ->> 'label', 'reviewer') || ').');
      end if;
      v_gates := v_gates || jsonb_build_array(jsonb_build_object('requirement', 'REV', 'seq', 1, 'slot', v_slot,
        'designated', v_reviewer, 'label', g ->> 'label'));
    else
      if g ->> 'requirement' = 'PM' and f.project_id is null then
        perform app.fail('missing_fields', 'This review belongs to a project owner. Choose the project.');
      end if;
      v_gates := v_gates || jsonb_build_array(jsonb_build_object('requirement', g ->> 'requirement', 'seq', 1,
        'slot', v_slot, 'label', g ->> 'label'));
    end if;
  end loop;
  -- every evidence record must be frozen before review
  for e in select value from jsonb_array_elements(f.evidence) loop
    if not app.revision_is_evidence((e ->> 'revision_id')::uuid) then
      perform app.fail('missing_evidence', 'An evidence record is no longer available.');
    end if;
    insert into public.document_links (document_id, revision_id, entity_type, entity_id, purpose, created_by)
    values ((e ->> 'document_id')::uuid, (e ->> 'revision_id')::uuid, 'form_record', f.id, 'evidence', p_actor)
    on conflict do nothing;
  end loop;

  update public.form_records set state = 'submitted', submitted_at = now(), reviewer_id = v_reviewer,
         route_choice = v_choice, version = version + 1 where id = f.id;
  perform app.log_event(p_actor, 'FORM.' || d.id || '.SUBMIT', 'form_record', f.id, f.ref, f.project_id, 'draft', 'submitted', f.revision);
  v_request := app.open_approval(p_actor, 'FORM', 'form_record', f.id, f.ref, f.revision, f.project_id,
    d.code || ' ' || d.title || ' — ' || f.ref, jsonb_build_object('form_id', d.id), v_gates);
  update public.form_records set approval_request_id = v_request where id = f.id;
  return jsonb_build_object('record_id', f.id, 'ref', f.ref, 'state', 'submitted', 'request_id', v_request);
end $$;

create or replace function app.form_apply_approval(r public.approval_requests, p_actor uuid)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare f public.form_records;
begin
  select * into f from public.form_records where id = r.subject_id for update;
  if f.state <> 'submitted' or f.revision <> r.subject_revision then
    perform app.fail('stale_version', 'This record changed after it was submitted. Review the current revision.');
  end if;
  update public.form_records set state = 'approved', decided_at = now(), version = version + 1 where id = f.id;
  perform app.log_event(p_actor, 'FORM.' || f.form_id || '.APPROVED', 'form_record', f.id, f.ref, f.project_id,
    'submitted', 'approved', f.revision, null, jsonb_build_object('request_id', r.id));
  if f.next_owner_id is not null then
    perform app.notify(f.next_owner_id, 'action', 'An approved record names you as the next owner', r.title,
      'form_record', f.id, f.ref, 'next', 'form-next:' || f.id::text || ':' || f.revision::text, f.follow_up_at);
  end if;
  return jsonb_build_object('record_id', f.id, 'state', 'approved');
end $$;

create or replace function app.form_apply_rejection(r public.approval_requests, p_actor uuid, p_outcome text, p_reason text)
returns void language plpgsql security definer set search_path = '' as $$
declare f public.form_records; v_state text := case p_outcome when 'return' then 'returned' else 'refused' end;
begin
  select * into f from public.form_records where id = r.subject_id for update;
  update public.form_records set state = v_state, decided_at = now(), version = version + 1 where id = f.id;
  perform app.log_event(p_actor, 'FORM.' || f.form_id || '.' || upper(v_state), 'form_record', f.id, f.ref, f.project_id,
    'submitted', v_state, f.revision, p_reason, jsonb_build_object('request_id', r.id));
end $$;

-- A record is never deleted. A mistake is voided with a reason and stays in the register.
create or replace function app.op_form_void(p_actor uuid, p jsonb)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare f public.form_records;
begin
  perform app.require_fields(p, 'record_id', 'reason');
  select * into f from public.form_records where id = app.j_uuid(p, 'record_id') for update;
  if not found or not app.person_can_read_form_record(p_actor, f.id) then
    perform app.fail('not_found', 'This item is unavailable.');
  end if;
  if f.state = 'void' then perform app.fail('invalid_transition', 'This record is already void.'); end if;
  if f.state in ('approved', 'recorded', 'refused') then
    if not app.person_has_role(p_actor, 'MGT') then
      perform app.fail('forbidden', 'Only management can void a recorded or decided record.');
    end if;
  elsif f.created_by is distinct from p_actor then
    perform app.fail('forbidden', 'Only the author can withdraw this record.');
  end if;
  update public.form_records set state = 'void', void_reason = btrim(p ->> 'reason'), version = version + 1 where id = f.id;
  perform app.close_approvals('form_record', f.id, null, 'cancelled', 'Record voided');
  perform app.log_event(p_actor, 'FORM.' || f.form_id || '.VOID', 'form_record', f.id, f.ref, f.project_id, f.state, 'void',
    f.revision, p ->> 'reason');
  return jsonb_build_object('record_id', f.id, 'state', 'void');
end $$;

-- Route the generic FORM action through the approval engine of migration 0002.
create or replace function app.apply_approval(p_request uuid, p_actor uuid)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare r public.approval_requests;
begin
  select * into r from public.approval_requests where id = p_request;
  case r.action_code
    when 'A05' then return app.role_apply_grant(r, p_actor);
    when 'A06' then return app.routing_apply(r, p_actor);
    when 'A11' then return app.policy_apply(r, p_actor);
    when 'P02' then return app.project_apply_pursuit(r, p_actor);
    when 'P03' then return app.project_apply_activation(r, p_actor);
    when 'P04' then return app.project_apply_internal(r, p_actor);
    when 'P10' then return app.project_apply_baseline(r, p_actor);
    when 'P11' then return app.project_apply_stop(r, p_actor);
    when 'P12' then return app.project_apply_close(r, p_actor);
    when 'E05' then return app.project_apply_offer(r, p_actor);
    when 'E12' then return app.project_apply_handover(r, p_actor);
    when 'G15' then return app.project_apply_terminate(r, p_actor);
    when 'PAUSE' then return app.project_apply_pause(r, p_actor);
    when 'P09' then return app.task_apply_accept(r, p_actor);
    when 'E03' then return app.document_apply_approval(r, p_actor);
    when 'D05' then return app.document_apply_approval(r, p_actor);
    when 'FORM' then return app.form_apply_approval(r, p_actor);
    else return '{}'::jsonb;
  end case;
end $$;

create or replace function app.apply_rejection(p_request uuid, p_actor uuid, p_outcome text, p_reason text, p_extra jsonb)
returns void language plpgsql security definer set search_path = '' as $$
declare r public.approval_requests;
begin
  select * into r from public.approval_requests where id = p_request;
  case r.action_code
    when 'A06' then
      update public.routing_changes set state = 'rejected', ended_at = now() where id = r.subject_id;
    when 'P09' then perform app.task_apply_rejection(r, p_actor, p_outcome, p_reason, p_extra);
    when 'E03' then perform app.document_apply_rejection(r, p_actor, p_outcome, p_reason);
    when 'D05' then perform app.document_apply_rejection(r, p_actor, p_outcome, p_reason);
    when 'FORM' then perform app.form_apply_rejection(r, p_actor, p_outcome, p_reason);
    else
      if r.subject_type = 'project' then
        perform app.project_apply_rejection(r, p_actor, p_outcome, p_reason);
      end if;
  end case;
end $$;
