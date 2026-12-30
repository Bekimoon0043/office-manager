-- 0014 Renewals: verified obligations, renewal cases and custody of originals
--      (Vol 09 p.9-10, p.13, p.16; actions A01 and A02; Vol 04 p.9)
--
-- Rules carried here
--   * The scheduler relies only on dates that a named, independent reviewer has verified.
--   * One case per obligation, verified date and occurrence type. A retry returns the same case.
--   * The work itself is one controlled task (Vol 03), so assignment, acknowledgment, holds,
--     handover, overdue escalation and the daily process report need no second engine.
--   * A filing receipt, a payment or a returned original never renews anything. Only A02 does.
--   * Money is not recorded here. The staff advance and expense ledger belongs to Volume 07.

insert into public.policy_settings (key, value, description, status, source_ref) values
  ('renewals.risk_days', '7'::jsonb, 'Calendar days before a renewal deadline when the escalation contact is told it is still unresolved.', 'proposed', 'Vol 09 p.9'),
  ('renewals.appointment_remind_minutes', '480'::jsonb, 'Working minutes before an office appointment when the processor is reminded.', 'proposed', 'Vol 09 p.10')
on conflict (key) do nothing;

-- ---------------------------------------------------------------------------------------------
-- Tables
-- ---------------------------------------------------------------------------------------------
create table public.renewals (
  id                 uuid primary key default gen_random_uuid(),
  company_id         uuid not null default app.company_id() references public.companies(id),
  ref                text not null unique,
  kind               text not null check (kind in ('license', 'permit', 'insurance', 'guarantee', 'submission', 'other')),
  title              text not null,
  issuing_office     text not null,
  site               text,
  project_id         uuid references public.projects(id),
  process_id         uuid not null references public.processes(id),
  processor_id       uuid not null references public.people(id),
  backup_id          uuid references public.people(id),
  verifier_id        uuid not null references public.people(id),
  escalation_id      uuid references public.people(id),       -- null = management
  fee_route          text,
  state              text not null default 'unverified' check (state in ('unverified', 'active', 'ended')),
  -- the verified basis. Null until a reviewer has verified a source revision.
  source_revision_id uuid,
  deadline           date,                                    -- earlier of filing deadline and expiry, or next review
  prepare_on         date,
  ended_at           timestamptz,
  ended_by           uuid references public.people(id),
  end_reason         text,
  created_by         uuid not null references public.people(id),
  created_at         timestamptz not null default now(),
  updated_at         timestamptz not null default now(),
  constraint renewals_people_ck check (verifier_id <> processor_id and verifier_id is distinct from backup_id
                                       and backup_id is distinct from processor_id)
);
create index renewals_prepare_idx on public.renewals (prepare_on) where state = 'active';
create index renewals_processor_idx on public.renewals (processor_id);
create index renewals_backup_idx on public.renewals (backup_id) where backup_id is not null;
create index renewals_verifier_idx on public.renewals (verifier_id);
create index renewals_project_idx on public.renewals (project_id) where project_id is not null;
create index renewals_process_idx on public.renewals (process_id);
create trigger renewals_touch before update on public.renewals
  for each row execute function app.touch_updated_at();

create table public.renewal_cases (
  id              uuid primary key default gen_random_uuid(),
  company_id      uuid not null default app.company_id() references public.companies(id),
  ref             text not null unique,
  renewal_id      uuid not null references public.renewals(id),
  occurrence      text not null default 'renewal' check (occurrence in ('renewal', 'review')),
  cycle_date      date not null,                      -- verified expiry, or the review date of a non-expiring instrument
  deadline        date not null,
  original_deadline date not null,
  state           text not null default 'open' check (state in ('open', 'filed', 'review', 'returned', 'renewed', 'ended')),
  opened_via      text not null check (opened_via in ('scheduler', 'manual')),
  opened_by       uuid not null references public.people(id),
  opened_at       timestamptz not null default now(),
  basis_revision_id uuid not null,
  task_id         uuid unique references public.tasks(id),   -- null while nobody is available to own it
  processor_id    uuid references public.people(id),
  verifier_id     uuid references public.people(id),
  next_check_at   timestamptz,
  fee_state       text not null default 'none' check (fee_state in ('none', 'open', 'settled')),
  fee_reference   text,
  original_item_id uuid references public.custody_items(id),
  custody_checked_at timestamptz,
  custody_checked_by uuid references public.people(id),
  custody_note    text,
  closed_at       timestamptz,
  unique (company_id, renewal_id, cycle_date, occurrence)
);
create unique index renewal_cases_one_open on public.renewal_cases (renewal_id) where state not in ('renewed', 'ended');
create index renewal_cases_processor_idx on public.renewal_cases (processor_id) where closed_at is null;
create index renewal_cases_verifier_idx on public.renewal_cases (verifier_id) where closed_at is null;

-- Every proposed source of the obligation, first entry, date correction or replacement. Rows
-- keep what was read from the paper. Only the state and the decision are ever added.
create table public.renewal_revisions (
  id               uuid primary key default gen_random_uuid(),
  renewal_id       uuid not null references public.renewals(id),
  revision_no      int not null,
  case_id          uuid references public.renewal_cases(id),   -- set for a replacement submitted under A02
  document_id      uuid references public.documents(id),
  document_revision_id uuid references public.document_revisions(id),
  entity_name      text,
  instrument_no    text,
  scope            text,
  effective_date   date,
  date_text        text,                                -- as printed on the source
  source_calendar  text not null default 'gregorian' check (source_calendar in ('gregorian', 'ethiopian', 'other')),
  time_zone        text not null default 'Africa/Addis_Ababa',
  non_expiring     boolean not null default false,
  applicability    text,                                -- why it does not expire
  expiry_date      date,
  filing_deadline  date,
  next_review_on   date,
  lead_days        int not null check (lead_days between 1 and 730),
  checklist        text,
  original_custody text check (original_custody in ('in_store', 'with_processor', 'kept_by_office', 'returned_and_replaced', 'electronic')),
  note             text,
  state            text not null check (state in ('incomplete', 'pending', 'verified', 'returned', 'superseded')),
  proposed_by      uuid not null references public.people(id),
  proposed_at      timestamptz not null default now(),
  decided_by       uuid references public.people(id),
  decided_at       timestamptz,
  decision_note    text,
  unique (renewal_id, revision_no)
);
create index renewal_revisions_case_idx on public.renewal_revisions (case_id) where case_id is not null;
create index renewal_revisions_document_idx on public.renewal_revisions (document_id) where document_id is not null;
create unique index renewal_revisions_one_open on public.renewal_revisions (renewal_id)
  where case_id is null and state in ('incomplete', 'pending');
alter table public.renewals add constraint renewals_source_fk
  foreign key (source_revision_id) references public.renewal_revisions(id);
alter table public.renewal_cases add constraint renewal_cases_basis_fk
  foreign key (basis_revision_id) references public.renewal_revisions(id);

-- Receipts from the issuing office. Append-only: a later filing never replaces an earlier one.
create table public.renewal_filings (
  id                uuid primary key default gen_random_uuid(),
  case_id           uuid not null references public.renewal_cases(id),
  application_ref   text not null,
  filed_on          date not null,
  document_id       uuid not null references public.documents(id),
  document_revision_id uuid not null references public.document_revisions(id),
  external_contact  text,
  required_response text,
  next_check_at     timestamptz not null,
  recorded_by       uuid not null references public.people(id),
  recorded_at       timestamptz not null default now()
);
create index renewal_filings_case_idx on public.renewal_filings (case_id);
create trigger renewal_filings_immutable before update or delete on public.renewal_filings
  for each row execute function app.block_mutation();

create table public.renewal_visits (
  id            uuid primary key default gen_random_uuid(),
  case_id       uuid not null references public.renewal_cases(id),
  office        text not null,
  purpose       text not null,
  scheduled_at  timestamptz not null,
  state         text not null default 'planned' check (state in ('planned', 'done', 'cancelled')),
  outcome       text check (outcome in ('submitted', 'collected', 'returned_for_correction', 'office_unavailable', 'further_appointment')),
  notes         text,
  document_id   uuid references public.documents(id),
  created_by    uuid not null references public.people(id),
  created_at    timestamptz not null default now(),
  recorded_by   uuid references public.people(id),
  recorded_at   timestamptz,
  constraint renewal_visits_outcome_ck check ((state = 'done') = (outcome is not null))
);
create index renewal_visits_case_idx on public.renewal_visits (case_id, scheduled_at);

-- Custody: who confirmed the movement and on what evidence (Vol 04 p.9)
alter table public.custody_movements
  add column evidence_document_id uuid references public.documents(id),
  add column renewal_case_id uuid references public.renewal_cases(id);
create index custody_movements_case_idx on public.custody_movements (renewal_case_id) where renewal_case_id is not null;

-- ---------------------------------------------------------------------------------------------
-- Who may see and manage
-- ---------------------------------------------------------------------------------------------
-- The people named on the obligation or on its open case. They may read its evidence.
create or replace function app.person_in_renewal(p_person uuid, p_renewal uuid)
returns boolean language sql stable security definer set search_path = '' as $$
  select exists (select 1 from public.renewals r where r.id = p_renewal
                   and p_person in (r.processor_id, r.backup_id, r.verifier_id))
      or exists (select 1 from public.renewal_cases c where c.renewal_id = p_renewal and c.closed_at is null
                   and p_person in (c.processor_id, c.verifier_id))
$$;

create or replace function app.person_leads_renewal(p_person uuid, p_renewal uuid)
returns boolean language sql stable security definer set search_path = '' as $$
  select app.person_has_role(p_person, 'MGT')
      or exists (select 1 from public.renewals r join public.processes pr on pr.id = r.process_id
                  where r.id = p_renewal and p_person in (pr.owner_id, pr.backup_id))
$$;

create or replace function app.person_can_read_renewal(p_person uuid, p_renewal uuid)
returns boolean language sql stable security definer set search_path = '' as $$
  select p_person is not null and (
         app.person_in_renewal(p_person, p_renewal) or app.person_leads_renewal(p_person, p_renewal)
      or app.person_has_role(p_person, 'PROC') or app.person_has_role(p_person, 'AUD')
      or exists (select 1 from public.renewals r where r.id = p_renewal and p_person in (r.created_by, r.escalation_id)))
$$;

create or replace function app.can_read_renewal(p_renewal uuid)
returns boolean language sql stable security definer set search_path = '' as $$
  select app.person_can_read_renewal(app.current_person_id(), p_renewal)
$$;

create or replace function app.can_read_renewal_case(p_case uuid)
returns boolean language sql stable security definer set search_path = '' as $$
  select exists (select 1 from public.renewal_cases c where c.id = p_case
                   and app.person_can_read_renewal(app.current_person_id(), c.renewal_id))
$$;

-- Same rules as migration 0003, plus: evidence attached to an obligation is readable by the
-- people named on it. A link by itself gives a processor, verifier or backup this record only.
create or replace function app.person_can_read_document(p_person uuid, p_document uuid)
returns boolean language plpgsql stable security definer set search_path = '' as $$
declare
  d public.documents;
  v_role text;
begin
  if p_person is null then return false; end if;
  select * into d from public.documents where id = p_document;
  if not found then return false; end if;
  if d.owner_id = p_person or d.created_by = p_person then return true; end if;
  if app.has_access_grant(p_person, d.access_class, d.project_id, d.id) then return true; end if;

  select coordinating_role into v_role from public.filing_classes where code = d.filing_class_code;
  if v_role in ('TEC', 'FIN') then
    if app.is_authority_holder(p_person, v_role, d.project_id) then return true; end if;
  elsif app.person_has_role(p_person, v_role, d.project_id) then
    return true;
  end if;

  if exists (select 1 from public.document_links l
              where l.document_id = d.id and l.entity_type = 'renewal' and app.person_in_renewal(p_person, l.entity_id)) then
    return true;
  end if;

  if d.access_class = 'TEAM' then
    if app.person_has_role(p_person, 'MGT') then return true; end if;
    if d.project_id is not null and app.person_is_project_member(p_person, d.project_id) then return true; end if;
    -- evidence linked to work the person owns or reviews must be readable by them
    return exists (
      select 1 from public.document_links l
       where l.document_id = d.id and l.entity_type = 'task' and app.person_can_read_task(p_person, l.entity_id));
  elsif d.access_class = 'COST' then
    return app.is_authority_holder(p_person, 'FIN', d.project_id)
        or app.person_has_role(p_person, 'ACC', d.project_id);
  else  -- LIMITED: named participants and designated managers only. No inherited team access.
    return app.person_has_role(p_person, 'MGT');
  end if;
end $$;

create or replace function app.person_is_active(p_person uuid)
returns boolean language sql stable security definer set search_path = '' as $$
  select exists (select 1 from public.people where id = p_person and status = 'active' and not is_service_account)
$$;

create or replace function app.renewal_check_people(p_processor uuid, p_backup uuid, p_verifier uuid, p_escalation uuid)
returns void language plpgsql stable security definer set search_path = '' as $$
begin
  if p_verifier in (p_processor, coalesce(p_backup, p_processor)) then
    perform app.fail('authority_conflict', 'The verifier must be independent of the processor and the backup.');
  end if;
  if p_backup = p_processor then perform app.fail('invalid_input', 'The backup must be a different person from the processor.'); end if;
  if not app.person_is_active(p_processor) or not app.person_has_role(p_processor, 'PROC') then
    perform app.fail('invalid_input', 'The processor must be an active employee who holds the external processor role.');
  end if;
  if p_backup is not null and (not app.person_is_active(p_backup) or not app.person_has_role(p_backup, 'PROC')) then
    perform app.fail('invalid_input', 'The backup must be an active employee who holds the external processor role.');
  end if;
  if not app.person_is_active(p_verifier) or not (app.person_has_role(p_verifier, 'REV') or app.person_has_role(p_verifier, 'MGT')) then
    perform app.fail('invalid_input', 'The verifier must be an active independent reviewer or a manager.');
  end if;
  if p_escalation is not null and not app.person_is_active(p_escalation) then
    perform app.fail('invalid_input', 'The escalation contact must be an active employee.');
  end if;
end $$;

-- Attach a registered record as evidence. Returns the exact revision that is relied on.
create or replace function app.renewal_use_document(p_actor uuid, p_document uuid, p_renewal uuid, p_purpose text)
returns uuid language plpgsql security definer set search_path = '' as $$
declare d public.documents;
begin
  select * into d from public.documents where id = p_document;
  if not found or not app.person_can_read_document(p_actor, p_document) then
    perform app.fail('missing_evidence', 'The document is unavailable. Upload it before saving.');
  end if;
  -- linking opens the record to the people named on the obligation, so it follows the linking rule
  if not (coalesce(p_actor in (d.owner_id, d.created_by), false) or app.person_controls_document(p_actor, d.id)
          or d.filing_class_code = 'FILE.C02'
          or exists (select 1 from public.document_links l where l.document_id = d.id and l.entity_type = 'renewal' and l.entity_id = p_renewal)) then
    perform app.fail('forbidden', 'Only the record owner or a document controller can use this record as evidence here.');
  end if;
  if d.status <> 'active' or d.current_revision_id is null or not app.revision_is_evidence(d.current_revision_id) then
    perform app.fail('missing_evidence', 'The document has no readable registered file.');
  end if;
  insert into public.document_links (document_id, revision_id, entity_type, entity_id, purpose, created_by)
  values (d.id, d.current_revision_id, 'renewal', p_renewal, p_purpose, p_actor) on conflict do nothing;
  return d.current_revision_id;
end $$;

-- ---------------------------------------------------------------------------------------------
-- Source revisions and verification
-- ---------------------------------------------------------------------------------------------
create or replace function app.renewal_deadline(v public.renewal_revisions)
returns date language sql immutable set search_path = '' as $$
  select case when v.non_expiring then v.next_review_on else least(v.expiry_date, v.filing_deadline) end
$$;

create or replace function app.renewal_due_at(p_date date)
returns timestamptz language sql immutable set search_path = '' as $$
  select (p_date + time '17:00') at time zone 'Africa/Addis_Ababa'
$$;

create or replace function app.renewal_add_revision(
  p_actor uuid, p_renewal uuid, p_case uuid, p_document uuid, p_revision uuid, p_state text, p jsonb)
returns public.renewal_revisions language plpgsql security definer set search_path = '' as $$
declare v public.renewal_revisions; v_lead numeric := app.j_num(p, 'lead_days');
begin
  if v_lead is null or v_lead < 1 or v_lead > 730 or v_lead <> trunc(v_lead) then
    perform app.fail('invalid_input', 'Enter the preparation lead time in whole days, from 1 to 730.');
  end if;
  if coalesce(p ->> 'source_calendar', 'gregorian') not in ('gregorian', 'ethiopian', 'other') then
    perform app.fail('invalid_input', 'Unknown source calendar.');
  end if;
  insert into public.renewal_revisions (renewal_id, revision_no, case_id, document_id, document_revision_id, entity_name,
    instrument_no, scope, effective_date, date_text, source_calendar, non_expiring, applicability, expiry_date,
    filing_deadline, next_review_on, lead_days, checklist, original_custody, note, state, proposed_by)
  values (p_renewal, (select coalesce(max(revision_no), 0) + 1 from public.renewal_revisions where renewal_id = p_renewal),
    p_case, p_document, p_revision, app.j_text(p, 'entity_name'), app.j_text(p, 'instrument_no'), app.j_text(p, 'scope'),
    app.j_date(p, 'effective_date'), app.j_text(p, 'date_text'), coalesce(app.j_text(p, 'source_calendar'), 'gregorian'),
    app.j_bool(p, 'non_expiring'), app.j_text(p, 'applicability'),
    case when app.j_bool(p, 'non_expiring') then null else app.j_date(p, 'expiry_date') end,
    case when app.j_bool(p, 'non_expiring') then null else app.j_date(p, 'filing_deadline') end,
    case when app.j_bool(p, 'non_expiring') then app.j_date(p, 'next_review_on') end,
    v_lead::int, app.j_text(p, 'checklist'), app.j_text(p, 'original_custody'), app.j_text(p, 'note'), p_state, p_actor)
  returning * into v;
  if v.effective_date is not null and v.expiry_date is not null and v.effective_date >= v.expiry_date then
    perform app.fail('invalid_input', 'The effective date must be before the expiry date.');
  end if;
  return v;
end $$;

-- What is still missing before a reviewer can verify it. Nothing is inferred (test H03).
create or replace function app.renewal_missing(v public.renewal_revisions)
returns text language sql immutable set search_path = '' as $$
  select nullif(concat_ws(', ',
    case when v.document_id is null then 'source document' end,
    case when v.entity_name is null then 'name on the document' end,
    case when v.instrument_no is null then 'document number' end,
    case when not v.non_expiring and v.expiry_date is null then 'expiry date' end,
    case when not v.non_expiring and v.date_text is null then 'date as printed' end,
    case when v.non_expiring and v.applicability is null then 'reason it does not expire' end,
    case when v.non_expiring and v.next_review_on is null then 'next review date' end), '')
$$;

create or replace function app.renewal_route_revision(p_actor uuid, r public.renewals, v public.renewal_revisions)
returns void language plpgsql security definer set search_path = '' as $$
declare v_who uuid;
begin
  if v.state = 'incomplete' then
    perform app.notify(r.processor_id, 'action', 'An obligation is missing verified information', r.title, 'renewal', r.id, r.ref,
      'complete', 'renewal-complete:' || v.id::text);
    return;
  end if;
  if app.person_is_active(r.verifier_id) and r.verifier_id <> p_actor then
    perform app.notify(r.verifier_id, 'action', 'An obligation needs your verification', r.title, 'renewal', r.id, r.ref,
      'verify', 'renewal-verify:' || v.id::text || ':' || r.verifier_id::text);
  else
    for v_who in select x from app.people_with_role('MGT') x where x <> p_actor loop
      perform app.notify(v_who, 'action', 'An obligation needs your verification', r.title, 'renewal', r.id, r.ref,
        'verify', 'renewal-verify:' || v.id::text || ':' || v_who::text);
    end loop;
  end if;
end $$;

-- Register an obligation, complete it, or propose a corrected source. The verified basis stays
-- in force until the reviewer accepts the new one.
create or replace function app.op_renewal_save(p_actor uuid, p jsonb)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare
  r public.renewals; v public.renewal_revisions; v_old public.renewal_revisions;
  v_id uuid := app.j_uuid(p, 'renewal_id'); v_doc uuid := app.j_uuid(p, 'document_id'); v_rev uuid;
  v_new boolean := app.j_uuid(p, 'renewal_id') is null; v_process uuid; v_similar jsonb;
begin
  if v_new then
    select id into v_process from public.processes where code = 'RENEWALS';
    if not (app.person_has_role(p_actor, 'PROC') or app.person_has_role(p_actor, 'MGT')
            or exists (select 1 from public.processes where id = v_process and p_actor in (owner_id, backup_id))) then
      perform app.fail('forbidden', 'Only an external processor, the process owner or management can register an obligation.');
    end if;
    perform app.require_fields(p, 'kind', 'title', 'issuing_office', 'processor_id', 'verifier_id', 'lead_days');
    if p ->> 'kind' not in ('license', 'permit', 'insurance', 'guarantee', 'submission', 'other') then
      perform app.fail('invalid_input', 'Unknown obligation type.');
    end if;
    if app.j_uuid(p, 'project_id') is not null and not app.person_can_read_project(p_actor, app.j_uuid(p, 'project_id')) then
      perform app.fail('invalid_input', 'Choose a project you can access.');
    end if;
    perform app.renewal_check_people(app.j_uuid(p, 'processor_id'), app.j_uuid(p, 'backup_id'), app.j_uuid(p, 'verifier_id'),
      app.j_uuid(p, 'escalation_id'));
    select coalesce(jsonb_agg(jsonb_build_object('ref', o.ref, 'title', o.title, 'owner', app.person_name(o.processor_id))), '[]'::jsonb)
      into v_similar
      from public.renewals o
     where o.state <> 'ended' and app.person_can_read_renewal(p_actor, o.id)
       and (app.normalize(o.title) = app.normalize(p ->> 'title')
            or exists (select 1 from public.renewal_revisions x where x.renewal_id = o.id and x.instrument_no is not null
                         and app.normalize(x.instrument_no) = app.normalize(p ->> 'instrument_no')));
    if jsonb_array_length(v_similar) > 0 and not app.j_bool(p, 'confirm_not_duplicate') then
      return jsonb_build_object('status', 'similar_found', 'similar', v_similar);
    end if;
    insert into public.renewals (ref, kind, title, issuing_office, site, project_id, process_id, processor_id, backup_id,
      verifier_id, escalation_id, fee_route, created_by)
    values (app.next_ref('renewal', 'LC-LIC', 4), p ->> 'kind', btrim(p ->> 'title'), btrim(p ->> 'issuing_office'), app.j_text(p, 'site'),
      app.j_uuid(p, 'project_id'), v_process, app.j_uuid(p, 'processor_id'), app.j_uuid(p, 'backup_id'), app.j_uuid(p, 'verifier_id'),
      app.j_uuid(p, 'escalation_id'), app.j_text(p, 'fee_route'), p_actor)
    returning * into r;
    perform app.log_event(p_actor, 'RENEWAL.REGISTER', 'renewal', r.id, r.ref, r.project_id, null, 'unverified');
  else
    perform app.require_fields(p, 'lead_days');
    select * into r from public.renewals where id = v_id for update;
    if not found or not app.person_can_read_renewal(p_actor, v_id) then perform app.fail('not_found', 'This item is unavailable.'); end if;
    if r.state = 'ended' then perform app.fail('invalid_transition', 'This obligation has ended.'); end if;
    if not (app.person_has_role(p_actor, 'PROC') or app.person_leads_renewal(p_actor, r.id)) then
      perform app.fail('forbidden', 'Only an external processor, the process owner or management can change an obligation.');
    end if;
    select * into v_old from public.renewal_revisions where renewal_id = r.id and case_id is null and state in ('incomplete', 'pending');
    if found then
      update public.renewal_revisions set state = 'superseded' where id = v_old.id;
      perform app.close_inbox('renewal', r.id, 'verify');
      perform app.close_inbox('renewal', r.id, 'complete');
    end if;
    -- a correction without a new file keeps the document already on record
    v_doc := coalesce(v_doc, v_old.document_id, (select document_id from public.renewal_revisions where id = r.source_revision_id));
  end if;
  if v_doc is not null then v_rev := app.renewal_use_document(p_actor, v_doc, r.id, 'source'); end if;
  v := app.renewal_add_revision(p_actor, r.id, null, v_doc, v_rev, 'incomplete', p);
  if app.renewal_missing(v) is null then
    if app.renewal_deadline(v) - v.lead_days < date '2000-01-01' then perform app.fail('invalid_input', 'Check the expiry date.'); end if;
    update public.renewal_revisions set state = 'pending' where id = v.id returning * into v;
  end if;
  perform app.log_event(p_actor, 'RENEWAL.SOURCE', 'renewal', r.id, r.ref, r.project_id, null, null, v.revision_no, app.j_text(p, 'note'),
    jsonb_build_object('source_id', v.id, 'expiry_date', v.expiry_date, 'filing_deadline', v.filing_deadline,
      'next_review_on', v.next_review_on, 'missing', app.renewal_missing(v)));
  perform app.renewal_route_revision(p_actor, r, v);
  return jsonb_build_object('renewal_id', r.id, 'ref', r.ref, 'source_id', v.id, 'source_state', v.state,
    'warning', case when v.state = 'incomplete' then 'Still missing: ' || app.renewal_missing(v) || '. No reminder can rely on this obligation until it is complete and verified.' end);
end $$;

create or replace function app.renewal_can_verify(p_person uuid, r public.renewals, v public.renewal_revisions)
returns boolean language sql stable security definer set search_path = '' as $$
  select p_person <> v.proposed_by
     and not coalesce(p_person in (r.processor_id, coalesce(r.backup_id, r.processor_id)), false)
     and (p_person = r.verifier_id
          or (app.person_has_role(p_person, 'MGT') and (not app.person_is_active(r.verifier_id) or r.verifier_id = v.proposed_by)))
$$;

-- Put a verified source in force and move the preparation date with it.
create or replace function app.renewal_apply_source(p_renewal uuid, v public.renewal_revisions)
returns void language sql security definer set search_path = '' as $$
  update public.renewals
     set state = 'active', source_revision_id = v.id, deadline = app.renewal_deadline(v),
         prepare_on = app.renewal_deadline(v) - v.lead_days
   where id = p_renewal
$$;

create or replace function app.op_renewal_verify(p_actor uuid, p jsonb)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare r public.renewals; v public.renewal_revisions; c public.renewal_cases; t public.tasks; v_date date; v_opened jsonb;
begin
  perform app.require_fields(p, 'source_id', 'outcome', 'note');
  select x.* into r from public.renewals x join public.renewal_revisions s on s.renewal_id = x.id
   where s.id = app.j_uuid(p, 'source_id') for update of x;
  if not found or not app.person_can_read_renewal(p_actor, r.id) then perform app.fail('not_found', 'This item is unavailable.'); end if;
  select * into v from public.renewal_revisions where id = app.j_uuid(p, 'source_id') for update;
  if v.state <> 'pending' or v.case_id is not null then
    perform app.fail('stale_version', 'This entry is no longer waiting for verification. Refresh and review the current one.');
  end if;
  if not app.renewal_can_verify(p_actor, r, v) then
    perform app.fail('forbidden', 'Only the named verifier can confirm this obligation, and never their own entry.');
  end if;
  if p ->> 'outcome' not in ('verify', 'return') then perform app.fail('invalid_input', 'Choose verify or return.'); end if;
  perform app.close_inbox('renewal', r.id, 'verify');

  if p ->> 'outcome' = 'return' then
    update public.renewal_revisions set state = 'returned', decided_by = p_actor, decided_at = now(), decision_note = btrim(p ->> 'note') where id = v.id;
    perform app.log_event(p_actor, 'RENEWAL.RETURN', 'renewal', r.id, r.ref, r.project_id, null, null, v.revision_no, p ->> 'note');
    perform app.notify(v.proposed_by, 'action', 'An obligation was returned for correction', r.title, 'renewal', r.id, r.ref,
      'complete', 'renewal-returned:' || v.id::text);
    return jsonb_build_object('renewal_id', r.id, 'state', 'returned');
  end if;

  if not app.j_bool(p, 'source_checked') then
    perform app.fail('missing_fields', 'Confirm that you compared the entry with the official source.');
  end if;
  update public.renewal_revisions set state = 'verified', decided_by = p_actor, decided_at = now(), decision_note = btrim(p ->> 'note')
   where id = v.id returning * into v;
  perform app.renewal_apply_source(r.id, v);
  perform app.log_event(p_actor, 'RENEWAL.VERIFY', 'renewal', r.id, r.ref, r.project_id, r.state, 'active', v.revision_no, p ->> 'note',
    jsonb_build_object('source_id', v.id, 'prior_deadline', r.deadline, 'deadline', app.renewal_deadline(v),
      'prepare_on', app.renewal_deadline(v) - v.lead_days));

  -- A corrected date moves the open case. It never opens a second one (test H11).
  select * into c from public.renewal_cases where renewal_id = r.id and closed_at is null for update;
  if found then
    v_date := coalesce(v.expiry_date, v.next_review_on);
    if exists (select 1 from public.renewal_cases where renewal_id = r.id and id <> c.id and cycle_date = v_date
                 and occurrence = case when v.non_expiring then 'review' else 'renewal' end) then
      perform app.fail('invalid_input', 'An earlier case already covers this date. Check the corrected date.');
    end if;
    update public.renewal_cases set cycle_date = v_date, deadline = app.renewal_deadline(v), basis_revision_id = v.id,
           occurrence = case when v.non_expiring then 'review' else 'renewal' end where id = c.id returning * into c;
    if c.task_id is not null then
      select * into t from public.tasks where id = c.task_id for update;
      update public.tasks set due_at = app.renewal_due_at(c.deadline), version = version + 1 where id = t.id;
      perform app.task_set_delivery_timers(t.id, app.renewal_due_at(c.deadline), t.calendar_id);
      perform app.close_inbox('task', t.id, 'overdue');
      perform app.close_inbox('task', t.id, 'due');
      perform app.log_event(p_actor, 'DEADLINE.SET', 'task', t.id, t.ref, t.project_id, null, null, null,
        'The verified date of the obligation was corrected', jsonb_build_object('prior_due_at', t.due_at, 'due_at', app.renewal_due_at(c.deadline)));
    end if;
    perform app.renewal_set_deadline_timers(c);
    perform app.log_event(p_actor, 'A01.DATE_CORRECTED', 'renewal_case', c.id, c.ref, r.project_id, null, null, v.revision_no, p ->> 'note',
      jsonb_build_object('prior_deadline', r.deadline, 'deadline', c.deadline));
    if c.processor_id is not null then
      perform app.notify(c.processor_id, 'alert', 'A verified renewal date was corrected', r.title, 'renewal_case', c.id, c.ref,
        'date', 'renewal-date:' || v.id::text, app.renewal_due_at(c.deadline));
    end if;
  elsif app.renewal_deadline(v) - v.lead_days <= app.business_date() then
    v_opened := app.renewal_open_case(r.id, app.bot_id(), 'scheduler');
  end if;
  return jsonb_build_object('renewal_id', r.id, 'state', 'active', 'prepare_on', app.renewal_deadline(v) - v.lead_days,
    'case_id', coalesce(c.id::text, v_opened ->> 'case_id'));
end $$;

-- People and fee route. The next cycle uses them. An open case is handed over by W21.
create or replace function app.op_renewal_set_people(p_actor uuid, p jsonb)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare r public.renewals; v public.renewal_revisions;
begin
  perform app.require_fields(p, 'renewal_id', 'processor_id', 'verifier_id', 'reason');
  select * into r from public.renewals where id = app.j_uuid(p, 'renewal_id') for update;
  if not found or not app.person_can_read_renewal(p_actor, r.id) then perform app.fail('not_found', 'This item is unavailable.'); end if;
  if not app.person_leads_renewal(p_actor, r.id) then
    perform app.fail('forbidden', 'Only the process owner or management can name the responsible people.');
  end if;
  if r.state = 'ended' then perform app.fail('invalid_transition', 'This obligation has ended.'); end if;
  perform app.renewal_check_people(app.j_uuid(p, 'processor_id'), app.j_uuid(p, 'backup_id'), app.j_uuid(p, 'verifier_id'),
    app.j_uuid(p, 'escalation_id'));
  update public.renewals set processor_id = app.j_uuid(p, 'processor_id'), backup_id = app.j_uuid(p, 'backup_id'),
    verifier_id = app.j_uuid(p, 'verifier_id'), escalation_id = app.j_uuid(p, 'escalation_id'), fee_route = app.j_text(p, 'fee_route')
   where id = r.id;
  perform app.log_event(p_actor, 'RENEWAL.PEOPLE', 'renewal', r.id, r.ref, r.project_id, null, null, null, p ->> 'reason',
    jsonb_build_object('from', jsonb_build_object('processor_id', r.processor_id, 'backup_id', r.backup_id, 'verifier_id', r.verifier_id),
      'to', jsonb_build_object('processor_id', p ->> 'processor_id', 'backup_id', p ->> 'backup_id', 'verifier_id', p ->> 'verifier_id')));
  -- an entry still waiting for a decision goes to the people now named
  select * into v from public.renewal_revisions where renewal_id = r.id and case_id is null and state in ('incomplete', 'pending');
  if found then
    perform app.close_inbox('renewal', r.id, 'verify');
    perform app.close_inbox('renewal', r.id, 'complete');
    select * into r from public.renewals where id = r.id;
    perform app.renewal_route_revision(p_actor, r, v);
  end if;
  return jsonb_build_object('renewal_id', r.id);
end $$;

-- ---------------------------------------------------------------------------------------------
-- A01 Open the case
-- ---------------------------------------------------------------------------------------------
create or replace function app.renewal_set_deadline_timers(c public.renewal_cases)
returns void language plpgsql security definer set search_path = '' as $$
declare v_risk timestamptz := app.renewal_due_at(c.deadline) - make_interval(days => app.policy_int('renewals.risk_days', 7));
begin
  perform app.cancel_timers('renewal_case', c.id, array['deadline']);
  if v_risk > now() then perform app.set_timer('renewal_case', c.id, 'deadline', 'risk', v_risk); end if;
  perform app.set_timer('renewal_case', c.id, 'deadline', 'missed', ((c.deadline + 1)::timestamp at time zone 'Africa/Addis_Ababa'));
end $$;

-- The one controlled task behind a case. Created by the engine under the delegated P06 rule.
create or replace function app.renewal_create_task(p_case uuid, p_actor uuid, p_owner uuid)
returns uuid language plpgsql security definer set search_path = '' as $$
declare
  c public.renewal_cases; r public.renewals; v public.renewal_revisions; t public.tasks; v_id uuid := gen_random_uuid(); v_ref text; v_lead uuid;
begin
  select * into c from public.renewal_cases where id = p_case;
  select * into r from public.renewals where id = c.renewal_id;
  select * into v from public.renewal_revisions where id = c.basis_revision_id;
  v_ref := app.next_ref('task', 'LC-T', 6);
  insert into public.tasks (id, ref, kind, title, intended_result, process_id, creator_id, chain_id, acceptance_checklist, recurrence_key)
  values (v_id, v_ref, 'controlled', case c.occurrence when 'review' then 'Review: ' else 'Renew: ' end || r.title,
    case c.occurrence when 'review' then 'The obligation is confirmed or replaced and the next review is set.'
                      else 'A verified replacement is on record and the next cycle is scheduled.' end,
    r.process_id, p_actor, v_id,
    coalesce(v.checklist || E'\n', '') || 'Holder, number, scope, effective date and expiry match the replacement.', 'renewal:' || c.id::text);
  perform app.log_event(p_actor, 'W01', 'task', v_id, v_ref, null, null, 'draft', null, null, jsonb_build_object('renewal_case_id', c.id));
  select * into t from public.tasks where id = v_id;
  perform app.task_do_assign(t, p_actor, p_owner, c.verifier_id, null, null, app.renewal_due_at(c.deadline), null, null, 'W05',
    'Opened with ' || c.ref);
  -- late acknowledgment and overdue work escalate to a person, never to the service account
  select coalesce(r.escalation_id, pr.owner_id, (select min(x::text)::uuid from app.people_with_role('MGT') x where x <> p_owner))
    into v_lead from public.processes pr where pr.id = r.process_id;
  if not app.person_is_active(p_actor) and v_lead is distinct from p_owner then
    update public.tasks set assigner_id = v_lead where id = v_id;
  end if;
  update public.renewal_cases set task_id = v_id, processor_id = p_owner where id = c.id;
  return v_id;
end $$;

create or replace function app.renewal_missed(c public.renewal_cases, r public.renewals)
returns void language sql security definer set search_path = '' as $$
  select app.raise_exception_case('renewal_deadline_missed', 'renewal_case', c.id, c.ref, r.project_id,
    r.title || ' passed its deadline of ' || to_char(c.deadline, 'DD Mon YYYY') || ' without a verified renewal.',
    'Decide the action with the issuing office and record the evidence.', 'renewal-missed:' || c.id::text, r.escalation_id)
$$;

-- Open or retrieve the current cycle. Safe to call any number of times (test H07).
create or replace function app.renewal_open_case(p_renewal uuid, p_actor uuid, p_via text)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare r public.renewals; v public.renewal_revisions; c public.renewal_cases; v_owner uuid; v_verifier uuid; v_occ text; v_date date;
begin
  select * into r from public.renewals where id = p_renewal for update;
  if r.state <> 'active' then perform app.fail('policy_hold', 'This obligation is not verified. A case opens only from a verified date.'); end if;
  select * into v from public.renewal_revisions where id = r.source_revision_id;
  v_occ := case when v.non_expiring then 'review' else 'renewal' end;
  v_date := coalesce(v.expiry_date, v.next_review_on);
  select * into c from public.renewal_cases
   where renewal_id = r.id and (closed_at is null or (cycle_date = v_date and occurrence = v_occ))
   order by closed_at nulls first limit 1;
  if found then return jsonb_build_object('case_id', c.id, 'ref', c.ref, 'state', c.state, 'created', false); end if;

  if app.person_is_active(r.verifier_id) then v_verifier := r.verifier_id; end if;
  insert into public.renewal_cases (ref, renewal_id, occurrence, cycle_date, deadline, original_deadline, opened_via, opened_by,
    basis_revision_id, verifier_id, original_item_id)
  values (app.next_ref('renewal_case', 'LC-R', 6), r.id, v_occ, v_date, r.deadline, r.deadline, p_via, p_actor, v.id, v_verifier,
    (select ci.id from public.custody_items ci where ci.document_id = v.document_id and ci.kind = 'original' order by ci.created_at desc limit 1))
  returning * into c;
  perform app.log_event(p_actor, 'A01.OPEN', 'renewal_case', c.id, c.ref, r.project_id, null, 'open', v.revision_no, null,
    jsonb_build_object('renewal_id', r.id, 'cycle_date', v_date, 'deadline', c.deadline, 'via', p_via));

  -- The processor, else the authorised backup. Never a shared or vacant account (test H08).
  if app.person_is_active(r.processor_id) and app.person_has_role(r.processor_id, 'PROC') then v_owner := r.processor_id;
  elsif r.backup_id is not null and app.person_is_active(r.backup_id) and app.person_has_role(r.backup_id, 'PROC') then v_owner := r.backup_id;
  end if;
  if v_owner is null then
    perform app.raise_exception_case('renewal_uncovered', 'renewal_case', c.id, c.ref, r.project_id,
      'A renewal opened with no available processor or backup. The original deadline stays in force.',
      'Assign an eligible processor on the case.', 'renewal-owner:' || c.id::text, r.escalation_id);
  else
    perform app.renewal_create_task(c.id, p_actor, v_owner);
  end if;
  perform app.renewal_set_deadline_timers(c);
  if c.deadline < app.business_date() then perform app.renewal_missed(c, r); end if;
  return jsonb_build_object('case_id', c.id, 'ref', c.ref, 'state', 'open', 'created', true);
end $$;

create or replace function app.op_renewal_open(p_actor uuid, p jsonb)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare v_id uuid := app.j_uuid(p, 'renewal_id'); v jsonb;
begin
  perform app.require_fields(p, 'renewal_id');
  if not exists (select 1 from public.renewals where id = v_id) or not app.person_can_read_renewal(p_actor, v_id) then
    perform app.fail('not_found', 'This item is unavailable.');
  end if;
  if not (app.person_has_role(p_actor, 'PROC') or app.person_leads_renewal(p_actor, v_id)) then
    perform app.fail('forbidden', 'Only an external processor, the process owner or management can open a renewal case.');
  end if;
  v := app.renewal_open_case(v_id, p_actor, 'manual');
  if not (v ->> 'created')::boolean then
    perform app.log_event(p_actor, 'A01.RETRIEVE', 'renewal_case', (v ->> 'case_id')::uuid, v ->> 'ref');
  end if;
  return v;
end $$;

-- Every due obligation, whatever was missed. One failing record never stops the others.
create or replace function app.renewal_tick(p_today date default null)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare v_today date := coalesce(p_today, app.business_date()); r record; v jsonb; v_opened int := 0; v_existing int := 0; v_failed int := 0;
begin
  for r in select id, ref, project_id, title from public.renewals where state = 'active' and prepare_on <= v_today order by prepare_on loop
    begin
      v := app.renewal_open_case(r.id, app.bot_id(), 'scheduler');
      if (v ->> 'created')::boolean then v_opened := v_opened + 1; else v_existing := v_existing + 1; end if;
    exception when others then
      v_failed := v_failed + 1;
      perform app.raise_exception_case('renewal_not_opened', 'renewal', r.id, r.ref, r.project_id,
        'A due renewal case could not be opened: ' || left(sqlerrm, 200), 'Open the case by hand from the obligation.', 'renewal-open:' || r.id::text);
    end;
  end loop;
  return jsonb_build_object('opened', v_opened, 'already_open', v_existing, 'failed', v_failed);
end $$;

-- ---------------------------------------------------------------------------------------------
-- The task and the case stay one piece of work
-- ---------------------------------------------------------------------------------------------
create or replace function app.renewal_guard_submission()
returns trigger language plpgsql security definer set search_path = '' as $$
begin
  if coalesce(current_setting('app.renewal_write', true), '') <> 'on'
     and exists (select 1 from public.renewal_cases where task_id = new.task_id) then
    perform app.fail('policy_hold', 'Submit the replacement document on the renewal case.');
  end if;
  return new;
end $$;
create trigger renewal_guard_submission before insert on public.task_submissions
  for each row execute function app.renewal_guard_submission();

create or replace function app.renewal_guard_task()
returns trigger language plpgsql security definer set search_path = '' as $$
declare c public.renewal_cases;
begin
  if coalesce(current_setting('app.renewal_write', true), '') = 'on' then return new; end if;
  select * into c from public.renewal_cases where task_id = new.id;
  if not found then return new; end if;
  if new.state is distinct from old.state and (new.state in ('cancelled', 'declined') or old.state = 'closed') then
    perform app.fail('policy_hold', 'This work belongs to a renewal case. Management ends the obligation, or corrects its source, on the renewal record.');
  end if;
  if new.owner_id is distinct from old.owner_id and not app.person_has_role(new.owner_id, 'PROC') then
    perform app.fail('invalid_input', 'The new owner must hold the external processor role.');
  end if;
  if new.reviewer_id is distinct from old.reviewer_id
     and not (app.person_has_role(new.reviewer_id, 'REV') or app.person_has_role(new.reviewer_id, 'MGT')) then
    perform app.fail('invalid_input', 'The verifier must be an independent reviewer or a manager.');
  end if;
  return new;
end $$;
create trigger renewal_guard_task before update of state, owner_id, reviewer_id on public.tasks
  for each row execute function app.renewal_guard_task();

-- A handover (W21) keeps the receipt, custody, appointments and case ID (test H12).
create or replace function app.renewal_follow_task()
returns trigger language plpgsql security definer set search_path = '' as $$
declare c public.renewal_cases;
begin
  update public.renewal_cases set processor_id = new.owner_id, verifier_id = new.reviewer_id
   where task_id = new.id and closed_at is null returning * into c;
  if found and new.owner_id is distinct from old.owner_id then
    perform app.close_inbox('renewal_case', c.id, null, old.owner_id, 'withdrawn');
    perform app.log_event(coalesce(app.current_actor(), app.bot_id()), 'RENEWAL.HANDOVER', 'renewal_case', c.id, c.ref, null, null, null, null, null,
      jsonb_build_object('from', old.owner_id, 'to', new.owner_id));
  end if;
  return null;
end $$;
create trigger renewal_follow_task after update of owner_id, reviewer_id on public.tasks
  for each row when (old.owner_id is distinct from new.owner_id or old.reviewer_id is distinct from new.reviewer_id)
  execute function app.renewal_follow_task();

-- ---------------------------------------------------------------------------------------------
-- Processing: assignment, filing, visits, fee link, exceptions
-- ---------------------------------------------------------------------------------------------
create or replace function app.renewal_lock_case(p_actor uuid, p_case uuid)
returns public.renewal_cases language plpgsql security definer set search_path = '' as $$
declare c public.renewal_cases;
begin
  -- the obligation is always locked first, so two commands cannot wait on each other
  perform 1 from public.renewals where id = (select renewal_id from public.renewal_cases where id = p_case) for update;
  select * into c from public.renewal_cases where id = p_case for update;
  if not found or not app.person_can_read_renewal(p_actor, c.renewal_id) then perform app.fail('not_found', 'This item is unavailable.'); end if;
  if c.closed_at is not null then perform app.fail('invalid_transition', 'This renewal case is closed.'); end if;
  return c;
end $$;

-- The processor works on an acknowledged assignment. Starting is recorded with the first action.
create or replace function app.renewal_working_task(p_actor uuid, c public.renewal_cases)
returns public.tasks language plpgsql security definer set search_path = '' as $$
declare t public.tasks;
begin
  if c.task_id is null or c.processor_id is distinct from p_actor then
    perform app.fail('forbidden', 'Only the assigned processor can record this step.');
  end if;
  t := app.task_lock(c.task_id);
  if t.state = 'assigned' then perform app.fail('invalid_transition', 'Accept the assignment first.'); end if;
  if t.state = 'ready' then
    if exists (select 1 from public.task_blockers where task_id = t.id and state = 'open') then
      perform app.fail('blocked_dependency', 'An open hold must be resolved before this work can start.');
    end if;
    update public.tasks set started_at = coalesce(started_at, now()) where id = t.id;
    perform app.task_transition(t, 'W07', 'active', p_actor);
    select * into t from public.tasks where id = t.id;
  end if;
  return t;
end $$;

create or replace function app.op_renewal_assign(p_actor uuid, p jsonb)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare c public.renewal_cases; v_owner uuid := app.j_uuid(p, 'processor_id'); v_task uuid;
begin
  perform app.require_fields(p, 'case_id', 'processor_id');
  c := app.renewal_lock_case(p_actor, app.j_uuid(p, 'case_id'));
  if not app.person_leads_renewal(p_actor, c.renewal_id) then
    perform app.fail('forbidden', 'Only the process owner or management can assign a processor.');
  end if;
  if c.task_id is not null then perform app.fail('invalid_transition', 'This case already has a processor. Hand it over instead.'); end if;
  if not app.person_is_active(v_owner) or not app.person_has_role(v_owner, 'PROC') then
    perform app.fail('invalid_input', 'The processor must be an active employee who holds the external processor role.');
  end if;
  if v_owner = c.verifier_id then perform app.fail('authority_conflict', 'The verifier cannot process the same case.'); end if;
  v_task := app.renewal_create_task(c.id, p_actor, v_owner);
  perform app.resolve_exception_case('renewal-owner:' || c.id::text, p_actor, 'A processor was assigned.');
  perform app.log_event(p_actor, 'RENEWAL.ASSIGN', 'renewal_case', c.id, c.ref, null, null, null, null, null, jsonb_build_object('processor_id', v_owner));
  return jsonb_build_object('case_id', c.id, 'task_id', v_task);
end $$;

create or replace function app.renewal_set_next_check(p_case uuid, p_at timestamptz)
returns void language plpgsql security definer set search_path = '' as $$
begin
  if p_at is null or p_at <= now() then perform app.fail('invalid_input', 'The next check must be in the future.'); end if;
  update public.renewal_cases set next_check_at = p_at where id = p_case;
  perform app.cancel_timers('renewal_case', p_case, array['follow_up']);
  perform app.close_inbox('renewal_case', p_case, 'follow_up');
  perform app.set_timer('renewal_case', p_case, 'follow_up', 'remind', p_at);
  perform app.set_timer('renewal_case', p_case, 'follow_up', 'escalate',
    app.add_working_minutes(null, p_at, app.policy_int('clocks.blocker_escalate_minutes', 120)));
end $$;

-- A receipt shows "Filed, awaiting decision". It changes no verified date (test H09).
create or replace function app.op_renewal_file(p_actor uuid, p jsonb)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare c public.renewal_cases; v_rev uuid; v_date date := coalesce(app.j_date(p, 'filed_on'), app.business_date());
begin
  perform app.require_fields(p, 'case_id', 'application_ref', 'document_id', 'next_check_at');
  c := app.renewal_lock_case(p_actor, app.j_uuid(p, 'case_id'));
  perform app.renewal_working_task(p_actor, c);
  if c.state = 'review' then perform app.fail('invalid_transition', 'A replacement is with the verifier. Wait for the decision.'); end if;
  if v_date > app.business_date() then perform app.fail('invalid_input', 'The filing date cannot be in the future.'); end if;
  v_rev := app.renewal_use_document(p_actor, app.j_uuid(p, 'document_id'), c.renewal_id, 'filing receipt');
  insert into public.renewal_filings (case_id, application_ref, filed_on, document_id, document_revision_id, external_contact,
    required_response, next_check_at, recorded_by)
  values (c.id, btrim(p ->> 'application_ref'), v_date, app.j_uuid(p, 'document_id'), v_rev, app.j_text(p, 'external_contact'),
    app.j_text(p, 'required_response'), app.j_ts(p, 'next_check_at'), p_actor);
  update public.renewal_cases set state = 'filed' where id = c.id;
  perform app.renewal_set_next_check(c.id, app.j_ts(p, 'next_check_at'));
  perform app.log_event(p_actor, 'RENEWAL.FILED', 'renewal_case', c.id, c.ref, null, c.state, 'filed', null, null,
    jsonb_build_object('application_ref', btrim(p ->> 'application_ref'), 'filed_on', v_date, 'document_id', p ->> 'document_id'));
  return jsonb_build_object('case_id', c.id, 'state', 'filed');
end $$;

create or replace function app.op_renewal_follow_up(p_actor uuid, p jsonb)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare c public.renewal_cases;
begin
  perform app.require_fields(p, 'case_id', 'update', 'next_check_at');
  c := app.renewal_lock_case(p_actor, app.j_uuid(p, 'case_id'));
  perform app.renewal_working_task(p_actor, c);
  perform app.renewal_set_next_check(c.id, app.j_ts(p, 'next_check_at'));
  perform app.log_event(p_actor, 'RENEWAL.FOLLOW_UP', 'renewal_case', c.id, c.ref, null, null, null, null, p ->> 'update',
    jsonb_build_object('next_check_at', app.j_ts(p, 'next_check_at')));
  return jsonb_build_object('case_id', c.id);
end $$;

create or replace function app.renewal_plan_visit(p_actor uuid, p_case uuid, p_office text, p_purpose text, p_at timestamptz)
returns uuid language plpgsql security definer set search_path = '' as $$
declare v_id uuid; v_remind timestamptz := p_at; v_min int := app.policy_int('renewals.appointment_remind_minutes', 480);
begin
  if p_at is null or p_at <= now() then perform app.fail('invalid_input', 'The appointment must be in the future.'); end if;
  insert into public.renewal_visits (case_id, office, purpose, scheduled_at, created_by)
  values (p_case, p_office, p_purpose, p_at, p_actor) returning id into v_id;
  for i in 1..240 loop
    exit when app.add_working_minutes(null, v_remind, v_min) <= p_at;
    v_remind := v_remind - interval '1 hour';
  end loop;
  perform app.set_timer('renewal_visit', v_id, 'appointment', 'remind', greatest(v_remind, now()));
  return v_id;
end $$;

create or replace function app.op_renewal_plan_visit(p_actor uuid, p jsonb)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare c public.renewal_cases; r public.renewals; v_id uuid;
begin
  perform app.require_fields(p, 'case_id', 'purpose', 'scheduled_at');
  c := app.renewal_lock_case(p_actor, app.j_uuid(p, 'case_id'));
  perform app.renewal_working_task(p_actor, c);
  select * into r from public.renewals where id = c.renewal_id;
  v_id := app.renewal_plan_visit(p_actor, c.id, coalesce(app.j_text(p, 'office'), r.issuing_office), btrim(p ->> 'purpose'), app.j_ts(p, 'scheduled_at'));
  perform app.log_event(p_actor, 'RENEWAL.VISIT_PLANNED', 'renewal_case', c.id, c.ref, null, null, null, null, p ->> 'purpose',
    jsonb_build_object('visit_id', v_id, 'scheduled_at', app.j_ts(p, 'scheduled_at')));
  return jsonb_build_object('case_id', c.id, 'visit_id', v_id);
end $$;

create or replace function app.op_renewal_record_visit(p_actor uuid, p jsonb)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare c public.renewal_cases; w public.renewal_visits; v_doc uuid := app.j_uuid(p, 'document_id'); v_next timestamptz := app.j_ts(p, 'next_appointment_at');
  v_id uuid;
begin
  perform app.require_fields(p, 'visit_id', 'outcome', 'notes');
  select * into w from public.renewal_visits where id = app.j_uuid(p, 'visit_id');
  if not found then perform app.fail('not_found', 'This item is unavailable.'); end if;
  c := app.renewal_lock_case(p_actor, w.case_id);
  select * into w from public.renewal_visits where id = w.id for update;
  if w.state <> 'planned' then perform app.fail('invalid_transition', 'This visit is already recorded.'); end if;
  perform app.renewal_working_task(p_actor, c);
  if p ->> 'outcome' not in ('submitted', 'collected', 'returned_for_correction', 'office_unavailable', 'further_appointment', 'cancelled') then
    perform app.fail('invalid_input', 'Unknown outcome.');
  end if;
  if p ->> 'outcome' = 'further_appointment' and v_next is null then
    perform app.fail('missing_fields', 'Enter the date and time of the further appointment.');
  end if;
  if v_doc is not null then perform app.renewal_use_document(p_actor, v_doc, c.renewal_id, 'visit evidence'); end if;
  update public.renewal_visits set state = case when p ->> 'outcome' = 'cancelled' then 'cancelled' else 'done' end,
         outcome = nullif(p ->> 'outcome', 'cancelled'), notes = btrim(p ->> 'notes'), document_id = v_doc, recorded_by = p_actor, recorded_at = now()
   where id = w.id;
  perform app.cancel_timers('renewal_visit', w.id);
  perform app.close_inbox('renewal_case', c.id, 'visit:' || w.id::text);
  perform app.log_event(p_actor, 'RENEWAL.VISIT', 'renewal_case', c.id, c.ref, null, null, null, null, p ->> 'notes',
    jsonb_build_object('visit_id', w.id, 'outcome', p ->> 'outcome'));
  if v_next is not null then
    v_id := app.renewal_plan_visit(p_actor, c.id, w.office, w.purpose, v_next);
    perform app.log_event(p_actor, 'RENEWAL.VISIT_PLANNED', 'renewal_case', c.id, c.ref, null, null, null, null, w.purpose,
      jsonb_build_object('visit_id', v_id, 'scheduled_at', v_next));
  end if;
  return jsonb_build_object('case_id', c.id, 'visit_id', w.id, 'next_visit_id', v_id);
end $$;

-- Only a reference to the finance record. Settling it renews nothing (Vol 09 p.16).
create or replace function app.op_renewal_link_fee(p_actor uuid, p jsonb)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare c public.renewal_cases; v_settle boolean := app.j_bool(p, 'settled');
begin
  perform app.require_fields(p, 'case_id', 'fee_reference');
  -- finance settles a fee after the renewal as well, so a renewed case stays open to this step only
  select * into c from public.renewal_cases where id = app.j_uuid(p, 'case_id') for update;
  if not found or not (app.person_can_read_renewal(p_actor, c.renewal_id) or app.person_has_role(p_actor, 'ACC')
                       or app.is_authority_holder(p_actor, 'FIN')) then
    perform app.fail('not_found', 'This item is unavailable.');
  end if;
  if v_settle then
    if not (app.person_has_role(p_actor, 'ACC') or app.is_authority_holder(p_actor, 'FIN')) or p_actor = c.processor_id then
      perform app.fail('forbidden', 'Only the accountant or the financial authority can record the settlement.');
    end if;
  elsif c.processor_id is distinct from p_actor and not app.person_leads_renewal(p_actor, c.renewal_id) then
    perform app.fail('forbidden', 'Only the assigned processor or the process owner can link the fee record.');
  end if;
  update public.renewal_cases set fee_reference = btrim(p ->> 'fee_reference'), fee_state = case when v_settle then 'settled' else 'open' end where id = c.id;
  perform app.log_event(p_actor, case when v_settle then 'RENEWAL.FEE_SETTLED' else 'RENEWAL.FEE' end, 'renewal_case', c.id, c.ref, null,
    null, null, null, null, jsonb_build_object('fee_reference', btrim(p ->> 'fee_reference')));
  return jsonb_build_object('case_id', c.id);
end $$;

create or replace function app.op_renewal_report_problem(p_actor uuid, p jsonb)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare r public.renewals; c public.renewal_cases; v_kind text := p ->> 'problem';
begin
  perform app.require_fields(p, 'renewal_id', 'problem', 'explanation');
  select * into r from public.renewals where id = app.j_uuid(p, 'renewal_id');
  if not found or not app.person_can_read_renewal(p_actor, r.id) then perform app.fail('not_found', 'This item is unavailable.'); end if;
  if r.state = 'ended' then perform app.fail('invalid_transition', 'This obligation has ended.'); end if;
  if v_kind not in ('refused', 'nonrenewal', 'not_applicable', 'missing_original') then perform app.fail('invalid_input', 'Unknown problem.'); end if;
  if not (app.person_in_renewal(p_actor, r.id) or app.person_leads_renewal(p_actor, r.id)) then
    perform app.fail('forbidden', 'Only the people named on this obligation can report a problem.');
  end if;
  select * into c from public.renewal_cases where renewal_id = r.id and closed_at is null;
  perform app.raise_exception_case('renewal_' || v_kind, case when c.id is null then 'renewal' else 'renewal_case' end, coalesce(c.id, r.id),
    coalesce(c.ref, r.ref), r.project_id, r.title || ': ' || btrim(p ->> 'explanation'),
    'Decide the action. End the obligation only with a recorded reason.', 'renewal-' || v_kind || ':' || coalesce(c.id, r.id)::text, r.escalation_id);
  perform app.log_event(p_actor, 'RENEWAL.PROBLEM', case when c.id is null then 'renewal' else 'renewal_case' end, coalesce(c.id, r.id),
    coalesce(c.ref, r.ref), r.project_id, null, null, null, p ->> 'explanation', jsonb_build_object('problem', v_kind));
  return jsonb_build_object('renewal_id', r.id);
end $$;

-- ---------------------------------------------------------------------------------------------
-- A02 Submit the replacement for independent verification
-- ---------------------------------------------------------------------------------------------
create or replace function app.op_renewal_submit(p_actor uuid, p jsonb)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare
  c public.renewal_cases; r public.renewals; t public.tasks; b public.renewal_revisions; v public.renewal_revisions;
  v_rev uuid; v_sub uuid := gen_random_uuid(); v_no int; v_request uuid; v_gate jsonb; v_missing text; v_data jsonb;
begin
  perform app.require_fields(p, 'case_id', 'document_id', 'original_custody');
  c := app.renewal_lock_case(p_actor, app.j_uuid(p, 'case_id'));
  if c.state = 'review' then perform app.fail('invalid_transition', 'A replacement is already with the verifier.'); end if;
  select * into r from public.renewals where id = c.renewal_id;
  select * into b from public.renewal_revisions where id = c.basis_revision_id;
  if p ->> 'original_custody' not in ('in_store', 'with_processor', 'kept_by_office', 'returned_and_replaced', 'electronic') then
    perform app.fail('invalid_input', 'State where the original is.');
  end if;
  t := app.renewal_working_task(p_actor, c);
  if t.state = 'correction' then
    perform app.op_task_revise(p_actor, jsonb_build_object('task_id', t.id));
    select * into t from public.tasks where id = t.id;
  end if;
  if t.state <> 'active' then perform app.fail('invalid_transition', 'Resume the work before submitting the replacement.'); end if;

  v_rev := app.renewal_use_document(p_actor, app.j_uuid(p, 'document_id'), r.id, 'replacement');
  v_data := p || jsonb_build_object('lead_days', coalesce(app.j_num(p, 'lead_days'), b.lead_days),
    'checklist', coalesce(app.j_text(p, 'checklist'), b.checklist));
  v := app.renewal_add_revision(p_actor, r.id, c.id, app.j_uuid(p, 'document_id'), v_rev, 'pending', v_data);
  v_missing := app.renewal_missing(v);
  if v_missing is not null then perform app.fail('missing_fields', 'Missing required information: ' || v_missing || '.'); end if;
  if app.renewal_deadline(v) <= c.cycle_date then
    perform app.fail('invalid_input', 'The new date must be later than the current one (' || to_char(c.cycle_date, 'DD Mon YYYY')
      || '). A filing receipt or an old copy is not a replacement.');
  end if;

  v_no := t.submission_no + 1;
  update public.tasks set submission_no = v_no, submitted_at = now(), correction_due_at = null where id = t.id;
  perform set_config('app.renewal_write', 'on', true);
  insert into public.task_submissions (id, task_id, revision_no, cycle, summary, evidence, submitted_by)
  values (v_sub, t.id, v_no, t.cycle, coalesce(app.j_text(p, 'note'), 'Replacement ' || v.instrument_no),
    jsonb_build_array(jsonb_build_object('document_id', v.document_id, 'revision_id', v_rev)), p_actor);
  perform set_config('app.renewal_write', '', true);
  t.submission_no := v_no;
  perform app.task_transition(t, 'W11', 'review', p_actor, null, jsonb_build_object('submission_id', v_sub, 'revision', v_no));
  -- the named verifier decides. When that person has left, management does.
  v_gate := case when c.verifier_id is not null and app.person_is_active(c.verifier_id) and c.verifier_id <> p_actor
    then jsonb_build_object('requirement', 'REV', 'seq', 1, 'designated', c.verifier_id, 'label', 'Independent verification')
    else jsonb_build_object('requirement', 'MGT', 'seq', 1, 'label', 'Independent verification (no verifier available)') end;
  v_request := app.open_approval(p_actor, 'A02', 'renewal_case', c.id, c.ref, v.revision_no, r.project_id, 'Verify the renewal: ' || r.title,
    jsonb_build_object('submission_id', v_sub, 'source_id', v.id), jsonb_build_array(v_gate), t.chain_id, array[p_actor]);
  update public.task_submissions set approval_request_id = v_request where id = v_sub;
  update public.renewal_cases set state = 'review' where id = c.id;
  perform app.cancel_timers('renewal_case', c.id, array['follow_up']);
  perform app.close_inbox('task', t.id, 'correction');
  perform app.log_event(p_actor, 'A02.SUBMIT', 'renewal_case', c.id, c.ref, r.project_id, c.state, 'review', v.revision_no, app.j_text(p, 'note'),
    jsonb_build_object('source_id', v.id, 'document_id', v.document_id, 'proposed_expiry', v.expiry_date));
  return jsonb_build_object('case_id', c.id, 'state', 'review', 'request_id', v_request, 'source_id', v.id);
end $$;

-- Verified outcome, next cycle and closure in one transaction.
create or replace function app.renewal_apply_accept(p_request public.approval_requests, p_actor uuid)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare c public.renewal_cases; r public.renewals; v public.renewal_revisions; q public.approval_requests := p_request;
  v_extra jsonb := coalesce(p_request.payload -> 'accept', '{}'::jsonb); v_doc uuid;
begin
  c := app.renewal_lock_case(p_actor, p_request.subject_id);
  select * into r from public.renewals where id = c.renewal_id;
  select * into v from public.renewal_revisions where id = app.j_uuid(p_request.payload, 'source_id') for update;
  if c.state <> 'review' or v.state <> 'pending' then
    perform app.fail('stale_version', 'This review is no longer current. Refresh and review the latest replacement.');
  end if;
  if not app.j_bool(v_extra, 'correct_holder') then
    perform app.fail('missing_fields', 'Confirm the correct holder. If the holder, number or scope is wrong, return the replacement with the reason.');
  end if;
  if app.renewal_deadline(v) <= c.cycle_date then
    perform app.fail('invalid_input', 'The replacement does not extend the verified date. Return it.');
  end if;
  update public.renewal_revisions set state = 'verified', decided_by = p_actor, decided_at = now(),
         decision_note = (select g.reason from public.approval_gates g where g.request_id = p_request.id and g.decided_by = p_actor limit 1)
   where id = v.id returning * into v;
  perform app.renewal_apply_source(r.id, v);
  -- a correction still waiting against the old instrument no longer applies
  update public.renewal_revisions set state = 'superseded' where renewal_id = r.id and case_id is null and state in ('incomplete', 'pending');
  perform app.close_inbox('renewal', r.id);
  update public.renewal_cases set state = 'renewed', closed_at = now() where id = c.id;
  perform app.cancel_timers('renewal_case', c.id);
  perform app.cancel_timers('renewal_visit', w.id) from public.renewal_visits w where w.case_id = c.id and w.state = 'planned';
  update public.renewal_visits set state = 'cancelled', notes = 'The renewal was verified', recorded_at = now() where case_id = c.id and state = 'planned';
  perform app.close_inbox('renewal_case', c.id);
  update public.exceptions set state = 'resolved', resolved_at = now(), resolved_by = p_actor, resolution = 'The renewal was verified.'
   where subject_type = 'renewal_case' and subject_id = c.id and state = 'open' and kind <> 'renewal_missing_original';
  q.subject_id := c.task_id;
  perform app.task_apply_accept(q, p_actor);
  perform app.log_event(p_actor, 'A02.CLOSE', 'renewal_case', c.id, c.ref, r.project_id, 'review', 'renewed', v.revision_no, v.decision_note,
    jsonb_build_object('prior_deadline', r.deadline, 'deadline', app.renewal_deadline(v), 'prepare_on', app.renewal_deadline(v) - v.lead_days));
  perform app.log_event(p_actor, 'RENEWAL.RENEWED', 'renewal', r.id, r.ref, r.project_id, null, null, v.revision_no, null,
    jsonb_build_object('case_id', c.id, 'expiry_date', v.expiry_date, 'prepare_on', app.renewal_deadline(v) - v.lead_days));
  -- the paper trail is checked separately by document control and stays visible until it is
  if v.original_custody <> 'electronic' then
    for v_doc in select x from app.people_with_role('DOC') x union select x from app.people_with_role('MGT') x
                  where not exists (select 1 from app.people_with_role('DOC')) loop
      perform app.notify(v_doc, 'action', 'Confirm where the originals are', c.ref, 'renewal_case', c.id, c.ref, 'custody',
        'renewal-custody:' || c.id::text || ':' || v_doc::text);
    end loop;
  end if;
  return jsonb_build_object('case_id', c.id, 'state', 'renewed', 'next_preparation', app.renewal_deadline(v) - v.lead_days);
end $$;

create or replace function app.renewal_apply_rejection(p_request public.approval_requests, p_actor uuid, p_outcome text, p_reason text, p_extra jsonb)
returns void language plpgsql security definer set search_path = '' as $$
declare c public.renewal_cases; q public.approval_requests := p_request;
begin
  if p_outcome = 'refuse' then
    perform app.fail('invalid_transition', 'Return the replacement with the reason. Only management can end the obligation.');
  end if;
  c := app.renewal_lock_case(p_actor, p_request.subject_id);
  update public.renewal_revisions set state = 'returned', decided_by = p_actor, decided_at = now(), decision_note = p_reason
   where id = app.j_uuid(p_request.payload, 'source_id') and state = 'pending';
  update public.renewal_cases set state = 'returned' where id = c.id;
  q.subject_id := c.task_id;
  perform app.task_apply_rejection(q, p_actor, p_outcome, p_reason, p_extra);
  perform app.log_event(p_actor, 'A02.RETURN', 'renewal_case', c.id, c.ref, p_request.project_id, 'review', 'returned', p_request.subject_revision, p_reason);
end $$;

-- DOC states where the old and the new originals are. This never decides the renewal.
create or replace function app.op_renewal_confirm_custody(p_actor uuid, p jsonb)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare c public.renewal_cases;
begin
  perform app.require_fields(p, 'case_id', 'disposition');
  select * into c from public.renewal_cases where id = app.j_uuid(p, 'case_id') for update;
  if not found or not app.person_confirms_custody(p_actor, c) then
    perform app.fail('forbidden', 'Only document control can confirm the originals, or management where nobody holds that role.');
  end if;
  if c.state <> 'renewed' or c.custody_checked_at is not null then
    perform app.fail('invalid_transition', 'The originals are confirmed once, after the renewal is verified.');
  end if;
  update public.renewal_cases set custody_checked_at = now(), custody_checked_by = p_actor, custody_note = btrim(p ->> 'disposition') where id = c.id;
  perform app.close_inbox('renewal_case', c.id, 'custody');
  perform app.log_event(p_actor, 'RENEWAL.CUSTODY', 'renewal_case', c.id, c.ref, null, null, null, null, p ->> 'disposition');
  return jsonb_build_object('case_id', c.id);
end $$;

create or replace function app.person_confirms_custody(p_person uuid, c public.renewal_cases)
returns boolean language sql stable security definer set search_path = '' as $$
  select p_person is distinct from c.processor_id
     and (app.person_has_role(p_person, 'DOC')
          or (app.person_has_role(p_person, 'MGT') and not exists (select 1 from app.people_with_role('DOC') x where x <> c.processor_id)))
$$;

-- The recurrence ends only by a recorded management decision.
create or replace function app.op_renewal_end(p_actor uuid, p jsonb)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare r public.renewals; c public.renewal_cases; t public.tasks; v_doc uuid := app.j_uuid(p, 'document_id');
begin
  perform app.require_fields(p, 'renewal_id', 'reason');
  select * into r from public.renewals where id = app.j_uuid(p, 'renewal_id') for update;
  if not found or not app.person_can_read_renewal(p_actor, r.id) then perform app.fail('not_found', 'This item is unavailable.'); end if;
  if not app.person_has_role(p_actor, 'MGT') then perform app.fail('forbidden', 'Only management can end an obligation.'); end if;
  if r.state = 'ended' then perform app.fail('invalid_transition', 'This obligation has already ended.'); end if;
  if v_doc is not null then perform app.renewal_use_document(p_actor, v_doc, r.id, 'end decision'); end if;
  select * into c from public.renewal_cases where renewal_id = r.id and closed_at is null for update;
  if found then
    update public.renewal_cases set state = 'ended', closed_at = now() where id = c.id;
    perform app.close_approvals('renewal_case', c.id, null, 'cancelled', 'The obligation ended');
    perform app.cancel_timers('renewal_case', c.id);
    perform app.cancel_timers('renewal_visit', w.id) from public.renewal_visits w where w.case_id = c.id;
    update public.renewal_visits set state = 'cancelled', notes = 'The obligation ended', recorded_at = now() where case_id = c.id and state = 'planned';
    perform app.close_inbox('renewal_case', c.id);
    if c.task_id is not null then
      select * into t from public.tasks where id = c.task_id for update;
      perform set_config('app.renewal_write', 'on', true);
      update public.tasks set outcome_reason = btrim(p ->> 'reason'), closed_at = now() where id = t.id;
      perform app.task_transition(t, 'W19', 'cancelled', p_actor, p ->> 'reason');
      perform set_config('app.renewal_write', '', true);
      update public.task_submissions set state = 'withdrawn' where task_id = t.id and state = 'submitted';
      perform app.cancel_timers('task', t.id);
      perform app.cancel_timers('blocker', b.id) from public.task_blockers b where b.task_id = t.id and b.state = 'open';
      perform app.close_inbox('task', t.id);
      perform app.notify(t.owner_id, 'info', 'Work assigned to you was cancelled', t.title, 'task', t.id, t.ref, 'outcome', 'task-cancelled:' || t.id::text);
    end if;
    perform app.log_event(p_actor, 'RENEWAL.CASE_ENDED', 'renewal_case', c.id, c.ref, r.project_id, c.state, 'ended', null, p ->> 'reason');
  end if;
  update public.renewal_revisions set state = 'superseded' where renewal_id = r.id and state in ('incomplete', 'pending');
  update public.renewals set state = 'ended', ended_at = now(), ended_by = p_actor, end_reason = btrim(p ->> 'reason') where id = r.id;
  perform app.close_inbox('renewal', r.id);
  update public.exceptions set state = 'resolved', resolved_at = now(), resolved_by = p_actor, resolution = 'The obligation ended: ' || btrim(p ->> 'reason')
   where state = 'open' and ((subject_type = 'renewal' and subject_id = r.id) or (subject_type = 'renewal_case' and subject_id = c.id));
  perform app.log_event(p_actor, 'RENEWAL.END', 'renewal', r.id, r.ref, r.project_id, r.state, 'ended', null, p ->> 'reason',
    jsonb_build_object('document_id', v_doc));
  return jsonb_build_object('renewal_id', r.id, 'state', 'ended');
end $$;

-- ---------------------------------------------------------------------------------------------
-- Custody of originals (Vol 04 p.9). One item, one holder, every movement kept.
-- ---------------------------------------------------------------------------------------------
create or replace function app.op_custody_deposit(p_actor uuid, p jsonb)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare v_id uuid; v_ref text; d public.documents; v_n numeric := coalesce(app.j_num(p, 'originals_count'), 1); v_pages numeric := app.j_num(p, 'page_count');
begin
  perform app.require_fields(p, 'document_id', 'storage_location', 'condition');
  select * into d from public.documents where id = app.j_uuid(p, 'document_id');
  if not found or not app.person_can_read_document(p_actor, d.id) then
    -- a document controller administers originals without gaining the content of a limited record
    if d.id is null or not app.person_has_role(p_actor, 'DOC', d.project_id) then perform app.fail('not_found', 'This item is unavailable.'); end if;
  end if;
  if not (app.person_has_role(p_actor, 'DOC', d.project_id) or app.person_has_role(p_actor, 'PROC') or app.person_has_role(p_actor, 'MGT')) then
    perform app.fail('forbidden', 'Only document control, an external processor or management can deposit an original.');
  end if;
  if v_n < 1 or v_n <> trunc(v_n) or v_pages < 1 or v_pages <> trunc(v_pages) then perform app.fail('invalid_input', 'Enter whole numbers of originals and pages.'); end if;
  v_ref := app.next_ref('custody', 'LC-O', 6);
  insert into public.custody_items (ref, document_id, revision_id, description, originals_count, page_count, condition, storage_location,
    custodian_id, created_by)
  values (v_ref, d.id, d.current_revision_id, app.j_text(p, 'description'), v_n::int, v_pages::int, btrim(p ->> 'condition'),
    btrim(p ->> 'storage_location'), coalesce(app.j_uuid(p, 'custodian_id'), p_actor), p_actor) returning id into v_id;
  insert into public.custody_movements (item_id, action, purpose, condition, notes, recorded_by)
  values (v_id, 'deposit', 'Deposit', btrim(p ->> 'condition'), app.j_text(p, 'notes'), p_actor);
  update public.renewal_cases c set original_item_id = v_id from public.renewal_revisions s
   where c.basis_revision_id = s.id and s.document_id = d.id and c.closed_at is null and c.original_item_id is null;
  perform app.log_event(p_actor, 'CUSTODY.DEPOSIT', 'custody', v_id, v_ref, d.project_id, null, 'in_store', null, null, jsonb_build_object('document_id', d.id));
  return jsonb_build_object('item_id', v_id, 'ref', v_ref);
end $$;

create or replace function app.custody_actions(p_person uuid, i public.custody_items)
returns text[] language sql stable security definer set search_path = '' as $$
  select array_remove(array[
    case when i.status = 'in_store' and k.keeper then 'check_out' end,
    case when i.status = 'checked_out' and (k.keeper or i.holder_id = p_person) then 'transfer' end,
    case when i.status in ('checked_out', 'external', 'lost') and k.keeper then 'return' end,
    case when i.status = 'external' and i.expected_return is not null and k.follow then 'transfer' end,
    case when i.status <> 'lost' and (k.keeper or i.holder_id = p_person) then 'loss' end], null)
  from (select p_person = i.custodian_id or app.person_has_role(p_person, 'DOC') or app.person_has_role(p_person, 'MGT') as keeper,
               p_person in (i.custodian_id, i.holder_id) or app.person_has_role(p_person, 'DOC') or app.person_has_role(p_person, 'MGT') as follow) k
$$;

create or replace function app.op_custody_move(p_actor uuid, p jsonb)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare
  i public.custody_items; c public.renewal_cases; v_action text := p ->> 'action'; v_to uuid := app.j_uuid(p, 'to_holder_id');
  v_party text := app.j_text(p, 'external_party'); v_due timestamptz := app.j_ts(p, 'expected_return'); v_doc uuid := app.j_uuid(p, 'document_id');
  v_kept boolean := app.j_bool(p, 'kept_permanently'); v_status text;
begin
  perform app.require_fields(p, 'item_id', 'action');
  select * into i from public.custody_items where id = app.j_uuid(p, 'item_id') for update;
  if not found then perform app.fail('not_found', 'This item is unavailable.'); end if;
  if not (v_action = any (app.custody_actions(p_actor, i))) then
    perform app.fail('forbidden', 'This movement is not available to you for an original in its current place.');
  end if;
  select * into c from public.renewal_cases where original_item_id = i.id order by closed_at desc nulls first limit 1;
  if v_doc is not null and not app.person_can_read_document(p_actor, v_doc) then perform app.fail('missing_evidence', 'The receipt is unavailable. Upload it first.'); end if;

  if v_action = 'check_out' then
    if v_to is null or app.j_text(p, 'purpose') is null or v_due is null then
      perform app.fail('missing_fields', 'Name who takes the original, the purpose and the expected return.');
    end if;
    if not app.person_is_active(v_to) then perform app.fail('invalid_input', 'The holder must be an active employee.'); end if;
    v_status := 'checked_out'; v_party := null;
  elsif v_action = 'transfer' then
    if v_party is not null then
      if v_doc is null then perform app.fail('missing_evidence', 'Attach the receipt from the office that keeps the original.'); end if;
      if v_due is null and not v_kept then perform app.fail('missing_fields', 'Enter the expected return, or state that the office keeps it.'); end if;
      v_status := 'external'; v_to := i.holder_id;                          -- the employee stays responsible
      if v_kept then v_due := null; end if;
    elsif v_to is not null then
      if not app.person_is_active(v_to) or v_to = i.holder_id then perform app.fail('invalid_input', 'Choose another active employee.'); end if;
      v_status := 'checked_out'; v_due := coalesce(v_due, i.expected_return);
    else
      perform app.fail('missing_fields', 'Name the office or the employee who receives the original.');
    end if;
  elsif v_action = 'return' then
    if app.j_text(p, 'condition') is null then perform app.fail('missing_fields', 'Record the condition and page count seen on return.'); end if;
    v_status := 'in_store'; v_to := null; v_due := null; v_party := null;
  else
    if app.j_text(p, 'notes') is null then perform app.fail('missing_fields', 'Record the last known location and what was done to find it.'); end if;
    v_status := 'lost'; v_to := i.holder_id; v_due := i.expected_return; v_party := i.external_holder;
    perform app.raise_exception_case('original_lost', 'custody', i.id, i.ref, null, 'An original was reported lost.',
      'Decide the recovery steps and record the outcome.', 'custody-lost:' || i.id::text);
  end if;
  if v_due is not null and v_action in ('check_out', 'transfer') and v_due <= now() then
    perform app.fail('invalid_input', 'The expected return must be in the future.');
  end if;

  update public.custody_items set status = v_status, holder_id = v_to, external_holder = v_party, expected_return = v_due,
    condition = coalesce(app.j_text(p, 'condition'), condition),
    storage_location = case when v_action = 'return' then coalesce(app.j_text(p, 'storage_location'), storage_location) else storage_location end
   where id = i.id;
  insert into public.custody_movements (item_id, action, from_holder_id, to_holder_id, external_party, purpose, condition, expected_return, notes,
    evidence_document_id, renewal_case_id, recorded_by)
  values (i.id, v_action, i.holder_id, v_to, v_party, app.j_text(p, 'purpose'), app.j_text(p, 'condition'), v_due, app.j_text(p, 'notes'),
    v_doc, c.id, p_actor);
  if v_action = 'return' then perform app.resolve_exception_case('custody-lost:' || i.id::text, p_actor, 'The original was returned.'); end if;
  perform app.cancel_timers('custody', i.id);
  perform app.close_inbox('custody', i.id);
  if v_due is not null then perform app.set_timer('custody', i.id, 'return', 'overdue', v_due); end if;
  if v_to is not null and v_to <> p_actor and v_status = 'checked_out' then
    perform app.notify(v_to, 'info', 'An original is now in your care', i.ref, 'custody', i.id, i.ref, 'holder',
      'custody-holder:' || i.id::text || ':' || (select max(id) from public.custody_movements where item_id = i.id)::text, v_due);
  end if;
  perform app.log_event(p_actor, 'CUSTODY.' || upper(v_action), 'custody', i.id, i.ref, null, i.status, v_status, null, app.j_text(p, 'notes'),
    jsonb_build_object('to_holder_id', v_to, 'external_party', v_party, 'expected_return', v_due, 'kept_permanently', v_kept));
  return jsonb_build_object('item_id', i.id, 'status', v_status);
end $$;

-- ---------------------------------------------------------------------------------------------
-- Approval engine, timers and scheduler
-- ---------------------------------------------------------------------------------------------
-- Modules added after the first release answer for their own actions here, ahead of the core.
alter function app.apply_approval(uuid, uuid) rename to apply_approval_core;
create or replace function app.apply_approval(p_request uuid, p_actor uuid)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare r public.approval_requests;
begin
  select * into r from public.approval_requests where id = p_request;
  if r.action_code = 'A02' and r.subject_type = 'renewal_case' then return app.renewal_apply_accept(r, p_actor); end if;
  return app.apply_approval_core(p_request, p_actor);
end $$;

alter function app.apply_rejection(uuid, uuid, text, text, jsonb) rename to apply_rejection_core;
create or replace function app.apply_rejection(p_request uuid, p_actor uuid, p_outcome text, p_reason text, p_extra jsonb)
returns void language plpgsql security definer set search_path = '' as $$
declare r public.approval_requests;
begin
  select * into r from public.approval_requests where id = p_request;
  if r.action_code = 'A02' and r.subject_type = 'renewal_case' then
    perform app.renewal_apply_rejection(r, p_actor, p_outcome, p_reason, p_extra); return;
  end if;
  perform app.apply_rejection_core(p_request, p_actor, p_outcome, p_reason, p_extra);
end $$;

alter function app.fire_timer(public.timers) rename to fire_timer_core;
create or replace function app.fire_timer(tm public.timers)
returns void language plpgsql security definer set search_path = '' as $$
declare c public.renewal_cases; r public.renewals; w public.renewal_visits; i public.custody_items; v_who uuid; v_key text := 'timer:' || tm.id::text;
begin
  if tm.subject_type = 'renewal_visit' then
    select * into w from public.renewal_visits where id = tm.subject_id;
    if not found or w.state <> 'planned' then return; end if;
    select * into c from public.renewal_cases where id = w.case_id;
    perform app.notify(c.processor_id, 'reminder', 'You have an office appointment', w.purpose, 'renewal_case', c.id, c.ref,
      'visit:' || w.id::text, v_key, w.scheduled_at);
  elsif tm.subject_type = 'renewal_case' then
    select * into c from public.renewal_cases where id = tm.subject_id;
    if not found or c.closed_at is not null then return; end if;
    select * into r from public.renewals where id = c.renewal_id;
    if tm.clock = 'follow_up' and tm.stage = 'remind' then
      perform app.notify(c.processor_id, 'reminder', 'A filed renewal is due for a check', r.title, 'renewal_case', c.id, c.ref, 'follow_up', v_key);
      return;
    end if;
    if tm.clock = 'deadline' and tm.stage = 'missed' then perform app.renewal_missed(c, r); return; end if;
    for v_who in select r.escalation_id where app.person_is_active(r.escalation_id)
                 union select x from app.people_with_role('MGT') x where not app.person_is_active(r.escalation_id) loop
      perform app.notify(v_who, 'escalation', case tm.clock when 'follow_up' then 'A filed renewal has no follow-up'
        else 'A renewal is unresolved close to its deadline' end, r.title, 'renewal_case', c.id, c.ref,
        tm.clock || '-escalation', v_key || ':' || v_who::text, app.renewal_due_at(c.deadline));
    end loop;
  elsif tm.subject_type = 'custody' then
    select * into i from public.custody_items where id = tm.subject_id;
    if not found or i.status not in ('checked_out', 'external') or i.expected_return is null or i.expected_return > now() then return; end if;
    for v_who in select distinct x from unnest(array[i.holder_id, i.custodian_id]) x where x is not null loop
      perform app.notify(v_who, 'alert', 'An original is overdue for return', i.ref, 'custody', i.id, i.ref, 'overdue', v_key || ':' || v_who::text, i.expected_return);
    end loop;
  else
    perform app.fire_timer_core(tm);
  end if;
end $$;

create or replace function public.worker_tick()
returns jsonb language plpgsql security definer set search_path = '' as $$
declare
  v_run bigint; v_details jsonb := '{}'::jsonb; v_date date; v_today date := app.business_date();
  v_routing int; v_timers int; v_closed int := 0; v_reports jsonb := '[]'::jsonb; v_renewals jsonb; t record;
begin
  insert into public.job_runs (job) values ('tick') returning id into v_run;
  begin
    perform set_config('app.actor_id', coalesce(app.bot_id()::text, ''), true);
    v_routing := app.routing_tick();
    v_renewals := app.renewal_tick();
    v_timers := app.fire_due_timers();
    for t in select id from public.tasks where state = 'approved' loop
      if app.task_try_close(t.id, app.bot_id()) then v_closed := v_closed + 1; end if;
    end loop;
    -- catch up missed days after an outage, oldest first. Existing runs are skipped.
    for v_date in select d::date from generate_series(v_today - 7, v_today, interval '1 day') d loop
      if now() >= app.report_cutoff(v_date)
         and v_date >= coalesce((select min(app.business_date(created_at)) from public.companies), v_today)
         and not exists (select 1 from public.report_runs where business_date = v_date) then
        v_reports := v_reports || jsonb_build_array(app.generate_daily_reports(v_date));
      end if;
    end loop;
    v_details := jsonb_build_object('routing_changes', v_routing, 'timers_fired', v_timers,
      'tasks_closed', v_closed, 'reports', v_reports, 'renewals', v_renewals);
    update public.job_runs set finished_at = now(), ok = true, details = v_details where id = v_run;
  exception when others then
    update public.job_runs set finished_at = now(), ok = false,
           details = jsonb_build_object('error', left(sqlerrm, 500)) where id = v_run;
    v_details := jsonb_build_object('error', left(sqlerrm, 500));
  end;
  return v_details || jsonb_build_object('run_id', v_run);
end $$;

-- ---------------------------------------------------------------------------------------------
-- Reads
-- ---------------------------------------------------------------------------------------------
create or replace function app.renewal_case_brief(c public.renewal_cases)
returns jsonb language sql stable security definer set search_path = '' as $$
  select jsonb_build_object('id', c.id, 'ref', c.ref, 'state', c.state, 'occurrence', c.occurrence, 'cycle_date', c.cycle_date, 'deadline', c.deadline,
    'processor', app.person_name(c.processor_id), 'verifier', app.person_name(c.verifier_id), 'opened_at', c.opened_at, 'closed_at', c.closed_at,
    'task_state', (select t.state from public.tasks t where t.id = c.task_id), 'next_check_at', c.next_check_at,
    'custody_open', c.state = 'renewed' and c.custody_checked_at is null
      and exists (select 1 from public.renewal_revisions v where v.case_id = c.id and v.state = 'verified' and v.original_custody <> 'electronic'),
    'fee_open', c.fee_state = 'open')
$$;

-- The upcoming-due list. It reads the verified dates directly, so it stays right when the
-- scheduler has stopped.
create or replace function public.renewals_overview()
returns jsonb language plpgsql stable security definer set search_path = '' as $$
declare v_me uuid := app.current_person_id(); v_today date := app.business_date();
begin
  if v_me is null then perform app.fail('unauthenticated', 'Sign in with an active Luxurycon account.'); end if;
  return jsonb_build_object(
    'today', v_today, 'eligible', app.renewal_eligible(),
    'can_register', app.person_has_role(v_me, 'PROC') or app.person_has_role(v_me, 'MGT')
      or exists (select 1 from public.processes where code = 'RENEWALS' and v_me in (owner_id, backup_id)),
    'items', (select coalesce(jsonb_agg(jsonb_build_object('id', r.id, 'ref', r.ref, 'kind', r.kind, 'title', r.title, 'issuing_office', r.issuing_office,
        'state', r.state, 'deadline', r.deadline, 'expiry_date', v.expiry_date, 'non_expiring', coalesce(v.non_expiring, false), 'prepare_on', r.prepare_on,
        'days_left', r.deadline - v_today, 'processor', app.person_name(r.processor_id),
        'uncovered', c.id is not null and c.processor_id is null,
        'source_state', (select x.state from public.renewal_revisions x where x.renewal_id = r.id and x.case_id is null order by x.revision_no desc limit 1),
        'case', case when c.id is not null then app.renewal_case_brief(c) end)
        order by r.state = 'ended', r.deadline nulls first, r.ref), '[]'::jsonb)
      from public.renewals r left join public.renewal_revisions v on v.id = r.source_revision_id
      left join public.renewal_cases c on c.renewal_id = r.id and c.closed_at is null
     where app.person_can_read_renewal(v_me, r.id)));
end $$;

-- Who can be named, for the forms
create or replace function app.renewal_eligible()
returns jsonb language sql stable security definer set search_path = '' as $$
  select jsonb_build_object(
    'processors', (select coalesce(jsonb_agg(jsonb_build_object('value', x, 'label', app.person_name(x)) order by app.person_name(x)), '[]'::jsonb)
                     from app.people_with_role('PROC') x),
    'verifiers', (select coalesce(jsonb_agg(jsonb_build_object('value', x, 'label', app.person_name(x)) order by app.person_name(x)), '[]'::jsonb)
                    from (select x from app.people_with_role('REV') x union select x from app.people_with_role('MGT') x) y))
$$;

create or replace function app.person_settles_fee(p_person uuid, c public.renewal_cases)
returns boolean language sql stable security definer set search_path = '' as $$
  select c.fee_state = 'open' and p_person is distinct from c.processor_id
     and (app.person_has_role(p_person, 'ACC') or app.is_authority_holder(p_person, 'FIN'))
$$;

create or replace function app.renewal_revision_view(v public.renewal_revisions)
returns jsonb language sql stable security definer set search_path = '' as $$
  select to_jsonb(v) || jsonb_build_object('missing', app.renewal_missing(v), 'proposed_by_name', app.person_name(v.proposed_by),
    'decided_by_name', app.person_name(v.decided_by),
    'document', (select jsonb_build_object('id', d.id, 'ref', d.ref, 'title', d.title) from public.documents d where d.id = v.document_id))
$$;

create or replace function public.get_renewal(p_id uuid)
returns jsonb language plpgsql stable security definer set search_path = '' as $$
declare v_me uuid := app.current_person_id(); r public.renewals; v public.renewal_revisions; v_lead boolean; v_open boolean;
begin
  select * into r from public.renewals where id = p_id;
  if not found or not app.person_can_read_renewal(v_me, p_id) then return null; end if;
  select * into v from public.renewal_revisions where renewal_id = r.id and case_id is null and state in ('incomplete', 'pending');
  v_lead := app.person_leads_renewal(v_me, r.id);
  v_open := r.state <> 'ended';
  return jsonb_build_object(
    'renewal', to_jsonb(r) || jsonb_build_object('processor_name', app.person_name(r.processor_id), 'backup_name', app.person_name(r.backup_id),
      'verifier_name', app.person_name(r.verifier_id), 'escalation_name', app.person_name(r.escalation_id), 'ended_by_name', app.person_name(r.ended_by),
      'days_left', r.deadline - app.business_date(),
      'project', (select jsonb_build_object('id', p.id, 'ref', p.ref, 'name', p.name) from public.projects p
                   where p.id = r.project_id and app.person_can_read_project(v_me, p.id))),
    'verified', (select app.renewal_revision_view(x) from public.renewal_revisions x where x.id = r.source_revision_id),
    'open_source', case when v.id is not null then app.renewal_revision_view(v) end,
    'sources', (select coalesce(jsonb_agg(app.renewal_revision_view(x) order by x.revision_no desc), '[]'::jsonb) from public.renewal_revisions x where x.renewal_id = r.id),
    'cases', (select coalesce(jsonb_agg(app.renewal_case_brief(c) order by c.opened_at desc), '[]'::jsonb) from public.renewal_cases c where c.renewal_id = r.id),
    'originals', app.custody_view(v_me, (select array_agg(distinct x.document_id) from public.renewal_revisions x where x.renewal_id = r.id and x.document_id is not null)),
    'history', app.history('renewal', r.id), 'eligible', app.renewal_eligible(),
    'can', jsonb_build_object(
      'edit', v_open and (v_lead or app.person_has_role(v_me, 'PROC')),
      'verify', v_open and v.state = 'pending' and app.renewal_can_verify(v_me, r, v),
      'open_case', r.state = 'active' and (v_lead or app.person_has_role(v_me, 'PROC'))
        and not exists (select 1 from public.renewal_cases c where c.renewal_id = r.id and c.closed_at is null),
      'set_people', v_open and v_lead,
      'deposit', v_open and (app.person_has_role(v_me, 'PROC') or app.person_has_role(v_me, 'DOC') or app.person_has_role(v_me, 'MGT')),
      'report_problem', v_open and (v_lead or app.person_in_renewal(v_me, r.id)),
      'end', v_open and app.person_has_role(v_me, 'MGT')));
end $$;

create or replace function app.custody_view(p_person uuid, p_documents uuid[])
returns jsonb language sql stable security definer set search_path = '' as $$
  select coalesce(jsonb_agg(jsonb_build_object('id', i.id, 'ref', i.ref, 'title', d.title, 'document_id', d.id, 'status', i.status, 'holder', app.person_name(i.holder_id),
    'external_holder', i.external_holder, 'custodian', app.person_name(i.custodian_id), 'storage_location', i.storage_location, 'condition', i.condition,
    'originals_count', i.originals_count, 'page_count', i.page_count,
    'expected_return', i.expected_return, 'overdue', i.status in ('checked_out', 'external') and i.expected_return < now(), 'actions', app.custody_actions(p_person, i),
    'movements', (select coalesce(jsonb_agg(jsonb_build_object('id', m.id, 'action', m.action, 'at', m.occurred_at, 'by', app.person_name(m.recorded_by),
        'to', coalesce(m.external_party, app.person_name(m.to_holder_id)), 'purpose', m.purpose, 'condition', m.condition, 'notes', m.notes,
        'expected_return', m.expected_return, 'evidence_document_id', m.evidence_document_id) order by m.id desc), '[]'::jsonb)
        from public.custody_movements m where m.item_id = i.id)) order by i.created_at desc), '[]'::jsonb)
  from public.custody_items i join public.documents d on d.id = i.document_id where i.document_id = any (p_documents)
$$;

-- Originals the caller holds, keeps or controls, or whose record they may open.
create or replace function public.custody_register()
returns jsonb language sql stable security definer set search_path = '' as $$
  select app.custody_view(app.current_person_id(), (select array_agg(distinct i.document_id) from public.custody_items i where app.can_read_custody(i.id)))
$$;

create or replace function public.get_renewal_case(p_id uuid)
returns jsonb language plpgsql stable security definer set search_path = '' as $$
declare
  v_me uuid := app.current_person_id(); c public.renewal_cases; r public.renewals; b public.renewal_revisions; t public.tasks;
  v_owner boolean; v_lead boolean; v_open boolean; v_working boolean; v_confirm boolean; v_full boolean; v_request uuid; v_text text; v_holder text;
begin
  select * into c from public.renewal_cases where id = p_id;
  if not found then return null; end if;
  v_confirm := c.state = 'renewed' and c.custody_checked_at is null and app.person_confirms_custody(v_me, c);
  -- document control confirms the originals, and finance settles the fee, from the case facts alone
  v_full := app.person_can_read_renewal(v_me, c.renewal_id);
  if not v_full and not v_confirm and not app.person_settles_fee(v_me, c) then return null; end if;
  select * into r from public.renewals where id = c.renewal_id;
  select * into b from public.renewal_revisions where id = c.basis_revision_id;
  select * into t from public.tasks where id = c.task_id;
  v_owner := c.processor_id = v_me; v_lead := app.person_leads_renewal(v_me, r.id); v_open := c.closed_at is null;
  v_working := v_open and v_owner and t.state in ('ready', 'active', 'correction');
  select q.id into v_request from public.approval_requests q where q.subject_type = 'renewal_case' and q.subject_id = c.id order by q.requested_at desc limit 1;
  v_holder := app.person_name(c.processor_id);
  if c.state = 'renewed' then
    v_text := case when c.custody_checked_at is null and (app.renewal_case_brief(c) ->> 'custody_open')::boolean then 'Renewed. Document control still confirms where the originals are.'
                   when c.fee_state = 'open' then 'Renewed. The fee record is still open with finance.' else 'Renewed and complete.' end;
    v_holder := null;
  elsif c.state = 'ended' then v_text := 'The obligation ended. No renewal is needed.'; v_holder := null;
  elsif c.task_id is null then v_text := 'Nobody is available to process this. Assign a processor. The deadline has not moved.';
    v_holder := coalesce(app.person_name(r.escalation_id), app.people_names((select array_agg(x) from app.people_with_role('MGT') x)));
  elsif c.state = 'review' then v_text := 'The verifier compares the replacement with the current record.';
    v_holder := (select app.people_names(array_agg(x)) from public.approval_gates g, lateral app.gate_candidates(g.id) x where g.request_id = v_request and g.state in ('pending', 'held'));
  elsif t.state = 'assigned' then v_text := 'The processor accepts the assignment.';
  elsif t.state = 'blocked' then v_text := 'On hold. The hold must be cleared before the work continues.';
  elsif c.state = 'returned' then v_text := 'Correct the replacement and submit it again. The current expiry has not changed.';
  elsif c.state = 'filed' then v_text := 'Filed, awaiting decision. Follow up with the office and submit the replacement when it is issued.';
  else v_text := 'Prepare the checklist and file with the issuing office.'; end if;
  return jsonb_build_object(
    'case', to_jsonb(c) || app.renewal_case_brief(c) || jsonb_build_object('opened_by_name', app.person_name(c.opened_by),
      'custody_checked_by_name', app.person_name(c.custody_checked_by), 'days_left', case when v_open then c.deadline - app.business_date() end),
    'renewal', jsonb_build_object('id', r.id, 'ref', r.ref, 'title', r.title, 'kind', r.kind, 'issuing_office', r.issuing_office, 'fee_route', r.fee_route,
      'backup_id', r.backup_id, 'backup_name', app.person_name(r.backup_id), 'escalation_name', app.person_name(r.escalation_id)),
    'task', case when t.id is not null then jsonb_build_object('id', t.id, 'ref', t.ref, 'state', t.state, 'version', t.version, 'due_at', t.due_at,
      'correction_due_at', t.correction_due_at, 'overdue', v_open and t.due_at < now()) end,
    'next', jsonb_build_object('text', v_text, 'holder_names', v_holder),
    'basis', case when v_full then app.renewal_revision_view(b) end,
    'replacements', (select coalesce(jsonb_agg(app.renewal_revision_view(x) order by x.revision_no desc), '[]'::jsonb) from public.renewal_revisions x where x.case_id = c.id and v_full),
    'filings', (select coalesce(jsonb_agg(to_jsonb(f) || jsonb_build_object('recorded_by_name', app.person_name(f.recorded_by)) order by f.recorded_at desc), '[]'::jsonb)
                  from public.renewal_filings f where f.case_id = c.id and v_full),
    'visits', (select coalesce(jsonb_agg(to_jsonb(w) || jsonb_build_object('recorded_by_name', app.person_name(w.recorded_by)) order by w.scheduled_at desc), '[]'::jsonb)
                 from public.renewal_visits w where w.case_id = c.id and v_full),
    'eligible', app.renewal_eligible(),
    'originals', app.custody_view(v_me, (select array_agg(distinct x.document_id) from public.renewal_revisions x
                   where (v_full or v_confirm) and x.document_id is not null and (x.id = c.basis_revision_id or (x.case_id = c.id and x.state = 'verified')))),
    'review', case when v_full and v_request is not null then public.get_approval(v_request) end,
    'history', case when v_full then app.history('renewal_case', c.id) else '[]'::jsonb end,
    'can', jsonb_build_object(
      'acknowledge', v_open and v_owner and t.state = 'assigned',
      'work', v_working and c.state <> 'review',
      'visit', v_working and c.state <> 'review',
      'block', v_open and v_owner and t.state in ('ready', 'active'),
      'handover', v_open and t.id is not null and t.state in ('assigned', 'ready', 'active', 'blocked', 'correction') and v_lead,
      'assign', v_open and c.task_id is null and v_lead,
      'link_fee', v_open and (v_owner or v_lead),
      'settle_fee', app.person_settles_fee(v_me, c),
      'confirm_custody', v_confirm and (app.renewal_case_brief(c) ->> 'custody_open')::boolean,
      'report_problem', v_open and (v_lead or app.person_in_renewal(v_me, r.id))));
end $$;

-- Home and search keep their first-release definitions. Later modules add their own rows here.
alter function public.my_work() set schema app;
alter function app.my_work() rename to my_work_core;
create or replace function public.my_work()
returns jsonb language plpgsql stable security definer set search_path = '' as $$
declare v jsonb := app.my_work_core(); v_me uuid := app.current_person_id(); v_more jsonb;
begin
  select coalesce(jsonb_agg(x), '[]'::jsonb) into v_more from (
    -- a renewal task opens its case, where every step is recorded
    select case when c.id is null then n else n || jsonb_build_object('type', 'renewal_case', 'kind', 'renewal', 'id', c.id, 'ref', c.ref,
             'action', case when n ->> 'state' = 'assigned' then 'Accept the assignment' when n ->> 'state' = 'correction' then 'Correct the replacement'
                            when n ->> 'state' = 'blocked' then 'On hold' when c.state = 'filed' then 'Follow up with the office' else 'Prepare and file' end) end as x
      from jsonb_array_elements(v -> 'next') n
      left join public.renewal_cases c on n ->> 'type' = 'task' and n ->> 'kind' = 'task' and c.task_id = (n ->> 'id')::uuid
    union all
    select jsonb_build_object('kind', 'renewal', 'rank', case when s.state = 'pending' then 18 else 34 end, 'type', 'renewal', 'id', r.id, 'ref', r.ref, 'title', r.title,
             'action', case when s.state = 'pending' then 'Verify the source and dates' when s.state = 'returned' then 'Correct the entry' else 'Complete the missing information' end,
             'detail', case when s.state = 'returned' then s.decision_note else app.renewal_missing(s) end, 'since', s.proposed_at)
      from public.renewals r
      join lateral (select z.* from public.renewal_revisions z where z.renewal_id = r.id and z.case_id is null order by z.revision_no desc limit 1) s on true
     where r.state <> 'ended'
       and ((s.state = 'pending' and app.renewal_can_verify(v_me, r, s))
         or (s.state = 'incomplete' and r.processor_id = v_me) or (s.state = 'returned' and s.proposed_by = v_me))
    union all
    select jsonb_build_object('kind', 'renewal', 'rank', 48, 'type', 'renewal_case', 'id', c.id, 'ref', c.ref, 'title', r.title,
             'action', 'Confirm where the originals are', 'since', c.closed_at)
      from public.renewal_cases c join public.renewals r on r.id = c.renewal_id
     where c.state = 'renewed' and c.custody_checked_at is null and app.person_confirms_custody(v_me, c)
       and (app.renewal_case_brief(c) ->> 'custody_open')::boolean
    union all
    select jsonb_build_object('kind', 'renewal', 'rank', 49, 'type', 'renewal_case', 'id', c.id, 'ref', c.ref, 'title', r.title,
             'action', 'Record the fee settlement', 'detail', c.fee_reference)
      from public.renewal_cases c join public.renewals r on r.id = c.renewal_id
     where app.person_settles_fee(v_me, c)) z;
  return v || jsonb_build_object('next', (select coalesce(jsonb_agg(x order by (x ->> 'rank')::int, x ->> 'due_at' nulls last), '[]'::jsonb)
                                            from jsonb_array_elements(v_more) x));
end $$;

alter function public.search(text) set schema app;
alter function app.search(text) rename to search_core;
create or replace function public.search(p_q text)
returns jsonb language plpgsql stable security definer set search_path = '' as $$
declare v jsonb := app.search_core(p_q); v_me uuid := app.current_person_id(); v_like text := '%' || replace(replace(btrim(coalesce(p_q, '')), '%', ''), '_', '') || '%';
begin
  return v || jsonb_build_object('renewals', case when length(btrim(coalesce(p_q, ''))) < 2 then '[]'::jsonb else
    (select coalesce(jsonb_agg(x), '[]'::jsonb) from (
      select jsonb_build_object('id', r.id, 'ref', r.ref, 'title', r.title, 'issuing_office', r.issuing_office, 'deadline', r.deadline) x
        from public.renewals r left join public.renewal_revisions s on s.id = r.source_revision_id
       where (r.title ilike v_like or r.ref ilike v_like or r.issuing_office ilike v_like or s.instrument_no ilike v_like)
         and app.person_can_read_renewal(v_me, r.id) order by r.updated_at desc limit 20) q) end);
end $$;

-- ---------------------------------------------------------------------------------------------
-- Catalogue: these forms are now worked on their own screens
-- ---------------------------------------------------------------------------------------------
update public.form_definitions set entry_mode = 'native', native_path = '/renewals' where id in ('A01', 'A02', 'VA17', 'VA18', 'VA19');
update public.actions set implemented = true where code in ('A01', 'A02');

-- ---------------------------------------------------------------------------------------------
-- Row level security and privileges
-- ---------------------------------------------------------------------------------------------
alter table public.renewals enable row level security;
alter table public.renewal_cases enable row level security;
alter table public.renewal_revisions enable row level security;
alter table public.renewal_filings enable row level security;
alter table public.renewal_visits enable row level security;
create policy renewals_read on public.renewals for select to authenticated using (app.can_read_renewal(id));
create policy renewal_cases_read on public.renewal_cases for select to authenticated using (app.can_read_renewal(renewal_id));
create policy renewal_revisions_read on public.renewal_revisions for select to authenticated using (app.can_read_renewal(renewal_id));
create policy renewal_filings_read on public.renewal_filings for select to authenticated using (app.can_read_renewal_case(case_id));
create policy renewal_visits_read on public.renewal_visits for select to authenticated using (app.can_read_renewal_case(case_id));

revoke all on public.renewals, public.renewal_cases, public.renewal_revisions, public.renewal_filings, public.renewal_visits
  from public, anon, authenticated, service_role;
grant select on public.renewals, public.renewal_cases, public.renewal_revisions, public.renewal_filings, public.renewal_visits
  to authenticated, service_role;

-- New functions arrive closed. Only the reads below and the two policy helpers are opened.
do $$
declare f record;
begin
  for f in select p.oid::regprocedure as sig from pg_proc p join pg_namespace n on n.oid = p.pronamespace
            where (n.nspname = 'app' and (p.proname like 'renewal%' or p.proname like 'op_renewal%' or p.proname like 'op_custody%' or p.proname like 'custody_%'
                     or p.proname in ('person_in_renewal', 'person_leads_renewal', 'person_can_read_renewal', 'can_read_renewal', 'can_read_renewal_case',
                       'person_is_active', 'person_confirms_custody', 'person_settles_fee', 'apply_approval', 'apply_approval_core', 'apply_rejection', 'apply_rejection_core',
                       'fire_timer', 'fire_timer_core', 'my_work_core', 'search_core')))
               or (n.nspname = 'public' and p.proname in ('renewals_overview', 'get_renewal', 'get_renewal_case', 'custody_register', 'my_work', 'search')) loop
    execute 'revoke all on function ' || f.sig || ' from public, anon, authenticated, service_role';
  end loop;
end $$;
grant execute on function app.can_read_renewal(uuid) to authenticated;
grant execute on function app.can_read_renewal_case(uuid) to authenticated;
grant execute on function public.renewals_overview() to authenticated;
grant execute on function public.get_renewal(uuid) to authenticated;
grant execute on function public.get_renewal_case(uuid) to authenticated;
grant execute on function public.custody_register() to authenticated;
grant execute on function public.my_work() to authenticated;
grant execute on function public.search(text) to authenticated;
