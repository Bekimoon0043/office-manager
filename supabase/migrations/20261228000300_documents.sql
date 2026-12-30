-- 0003 Document and records management (Vol 04, module M03)
--
-- One controlled document has permanent links to its revisions. A revision is frozen content.
-- Approvals bind to one revision. An issue records exactly what was sent, to whom and why.
-- Review status, distribution status and retention status are kept apart (Vol 04 p.5).

-- Filing catalogue (Vol 04 appendices A-F: 16 proposal, 68 active-project and 15 company classes).
create table public.filing_classes (
  code              text primary key,            -- FILE.A22
  short_code        text not null unique,        -- A22
  label             text not null,
  contents          text not null,
  coordinating_role text not null,               -- suggested coordinating role. Never an approval right.
  access_class      text not null check (access_class in ('TEAM', 'COST', 'LIMITED')),
  scope_kind        text not null check (scope_kind in ('proposal', 'active', 'company')),
  project_view      text                         -- one of the seven project views of Vol 01 p.9
);

create table public.documents (
  id                  uuid primary key default gen_random_uuid(),
  company_id          uuid not null default app.company_id() references public.companies(id),
  ref                 text not null unique,                  -- LC-D-00004271, never renumbered
  title               text not null,
  filing_class_code   text not null references public.filing_classes(code),
  project_id          uuid,
  process_id          uuid references public.processes(id),
  owner_id            uuid not null references public.people(id),
  kind                text not null check (kind in ('incoming', 'authored')),
  originating_party   text,
  external_ref        text,                                  -- sender's reference; explicit 'unknown' allowed
  access_class        text not null check (access_class in ('TEAM', 'COST', 'LIMITED')),
  status              text not null default 'active' check (status in ('active', 'archived')),
  current_revision_id uuid,
  received_at         timestamptz,
  created_by          uuid not null references public.people(id),
  created_at          timestamptz not null default now(),
  updated_at          timestamptz not null default now(),
  version             int not null default 1
);
create index documents_project_idx on public.documents (project_id, filing_class_code) where project_id is not null;
create index documents_class_idx on public.documents (filing_class_code);
create index documents_owner_idx on public.documents (owner_id);
create index documents_process_idx on public.documents (process_id) where process_id is not null;
create trigger documents_touch before update on public.documents
  for each row execute function app.touch_updated_at();

create table public.document_revisions (
  id              uuid primary key default gen_random_uuid(),
  document_id     uuid not null references public.documents(id),
  rev_no          int,                               -- allocated when frozen: R00, R01 ... never reused
  label           text not null default 'DRAFT',
  source_revision text,                              -- the supplier's or client's own revision label
  predecessor_id  uuid references public.document_revisions(id),
  change_reason   text,
  author_id       uuid not null references public.people(id),
  state           text not null default 'draft'
                    check (state in ('draft', 'registered', 'submitted', 'approved', 'returned', 'refused')),
  approved_use    text,
  frozen_at       timestamptz,
  decided_at      timestamptz,
  created_at      timestamptz not null default now(),
  unique (document_id, rev_no)
);
create index document_revisions_document_idx on public.document_revisions (document_id, rev_no);
create index document_revisions_author_idx on public.document_revisions (author_id);
create unique index document_revisions_one_draft_key on public.document_revisions (document_id) where state = 'draft';

alter table public.documents
  add constraint documents_current_revision_fk foreign key (current_revision_id) references public.document_revisions(id);

-- Original uploaded bytes. A file is not evidence until its transfer is confirmed (Vol 15 p.6).
create table public.document_files (
  id                uuid primary key default gen_random_uuid(),
  revision_id       uuid references public.document_revisions(id),
  bucket            text not null default 'documents',
  storage_path      text not null unique,
  original_filename text not null,
  size_bytes        bigint,
  mime_type         text,
  sha256            text,
  file_index        int not null default 1,
  uploaded_by       uuid not null references public.people(id),
  state             text not null default 'pending' check (state in ('pending', 'registered', 'quarantined')),
  created_at        timestamptz not null default now(),
  registered_at     timestamptz
);
create index document_files_revision_idx on public.document_files (revision_id);
create index document_files_uploader_idx on public.document_files (uploaded_by) where state = 'pending';

-- A registered file is permanent for every database role: its stored object, name and checksum
-- never change and the row is never deleted (Vol 15: no overwrite, no silent removal).
create or replace function app.protect_registered_file()
returns trigger language plpgsql set search_path = '' as $$
begin
  if tg_op = 'DELETE' then
    if old.state <> 'pending' then
      raise exception 'A registered file cannot be deleted.' using errcode = 'P0001', detail = 'immutable';
    end if;
    return old;
  end if;
  if old.state <> 'pending'
     and (new.bucket, new.storage_path, new.original_filename, new.size_bytes, new.sha256, new.revision_id, new.uploaded_by)
         is distinct from
         (old.bucket, old.storage_path, old.original_filename, old.size_bytes, old.sha256, old.revision_id, old.uploaded_by) then
    raise exception 'A registered file cannot be changed.' using errcode = 'P0001', detail = 'immutable';
  end if;
  return new;
end $$;
create trigger document_files_protect before update or delete on public.document_files
  for each row execute function app.protect_registered_file();
create trigger documents_no_delete before delete on public.documents
  for each row execute function app.block_mutation();
create trigger document_revisions_no_delete before delete on public.document_revisions
  for each row execute function app.block_mutation();

-- Business link: the same registered revision can appear under a project, task, decision or report.
create table public.document_links (
  id          uuid primary key default gen_random_uuid(),
  document_id uuid not null references public.documents(id),
  revision_id uuid references public.document_revisions(id),     -- fixed revision for evidence; null = live link
  entity_type text not null,
  entity_id   uuid not null,
  purpose     text not null default 'evidence',
  created_by  uuid not null references public.people(id),
  created_at  timestamptz not null default now()
);
create unique index document_links_key on public.document_links
  (document_id, coalesce(revision_id, '00000000-0000-0000-0000-000000000000'::uuid), entity_type, entity_id, purpose);
create index document_links_entity_idx on public.document_links (entity_type, entity_id);

-- Issue: an exact revision released for a purpose and location to named recipients.
create table public.document_issues (
  id               uuid primary key default gen_random_uuid(),
  ref              text not null unique,                 -- LC-I-2026-000318
  document_id      uuid not null references public.documents(id),
  revision_id      uuid not null references public.document_revisions(id),
  project_id       uuid,
  purpose          text not null,
  zone             text,
  work_package_id  uuid,
  channel          text not null,
  export_name      text not null,                        -- frozen file name used for this issue
  issuer_id        uuid not null references public.people(id),
  issued_at        timestamptz not null default now(),
  status           text not null default 'current' check (status in ('current', 'superseded', 'withdrawn')),
  superseded_by_id uuid references public.document_issues(id),
  status_reason    text,
  status_changed_at timestamptz,
  status_changed_by uuid references public.people(id)
);
create index document_issues_document_idx on public.document_issues (document_id, status);
create index document_issues_project_idx on public.document_issues (project_id, status) where project_id is not null;
create index document_issues_revision_idx on public.document_issues (revision_id);

-- One line per required party. One acknowledgment never clears another recipient (test R10).
create table public.document_issue_recipients (
  id                  uuid primary key default gen_random_uuid(),
  issue_id            uuid not null references public.document_issues(id),
  person_id           uuid references public.people(id),
  external_name       text,
  external_contact    text,
  ack_required        boolean not null default true,
  dispatched_at       timestamptz not null default now(),
  delivery_evidence   text,
  acknowledged_at     timestamptz,
  acknowledged_by     uuid references public.people(id),
  ack_evidence        text,
  recall_state        text not null default 'none' check (recall_state in ('none', 'pending', 'confirmed')),
  recall_method       text,
  recall_confirmed_at timestamptz,
  recall_confirmed_by uuid references public.people(id),
  constraint document_issue_recipients_party_ck check (person_id is not null or external_name is not null)
);
create index document_issue_recipients_issue_idx on public.document_issue_recipients (issue_id);
create index document_issue_recipients_person_idx on public.document_issue_recipients (person_id) where person_id is not null;
create unique index document_issue_recipients_person_key on public.document_issue_recipients (issue_id, person_id)
  where person_id is not null;

-- Preservation holds are independent. Releasing one never deletes anything (D11, D12).
create table public.document_holds (
  id             uuid primary key default gen_random_uuid(),
  document_id    uuid not null references public.documents(id),
  reason         text not null,
  placed_by      uuid not null references public.people(id),
  placed_at      timestamptz not null default now(),
  released_by    uuid references public.people(id),
  released_at    timestamptz,
  release_reason text
);
create index document_holds_document_idx on public.document_holds (document_id) where released_at is null;

-- Separately granted access to COST and LIMITED material (Vol 02 p.6, Vol 04 p.7).
create table public.access_grants (
  id           uuid primary key default gen_random_uuid(),
  person_id    uuid not null references public.people(id),
  access_class text not null check (access_class in ('COST', 'LIMITED')),
  project_id   uuid,
  document_id  uuid references public.documents(id),
  purpose      text not null,
  valid_from   timestamptz not null default now(),
  valid_until  timestamptz,
  granted_by   uuid not null references public.people(id),
  revoked_at   timestamptz,
  revoked_by   uuid references public.people(id),
  created_at   timestamptz not null default now(),
  constraint access_grants_self_ck check (person_id <> granted_by)
);
create index access_grants_person_idx on public.access_grants (person_id, access_class);
create index access_grants_document_idx on public.access_grants (document_id) where document_id is not null;
create index access_grants_project_idx on public.access_grants (project_id) where project_id is not null;

-- Physical originals and numbered prints (Vol 04 p.9). The register exists from the first
-- release so that custody history never has to be migrated. Screens follow in a later volume.
create table public.custody_items (
  id               uuid primary key default gen_random_uuid(),
  ref              text not null unique,               -- LC-O-000392
  document_id      uuid not null references public.documents(id),
  revision_id      uuid references public.document_revisions(id),
  kind             text not null default 'original' check (kind in ('original', 'numbered_print')),
  description      text,
  originals_count  int,
  page_count       int,
  condition        text,
  storage_location text,
  custodian_id     uuid references public.people(id),
  holder_id        uuid references public.people(id),
  external_holder  text,
  status           text not null default 'in_store'
                     check (status in ('in_store', 'checked_out', 'in_transfer', 'external', 'lost')),
  expected_return  timestamptz,
  created_by       uuid not null references public.people(id),
  created_at       timestamptz not null default now(),
  updated_at       timestamptz not null default now()
);
create index custody_items_document_idx on public.custody_items (document_id);
create index custody_items_holder_idx on public.custody_items (holder_id) where holder_id is not null;

create table public.custody_movements (
  id              bigint generated always as identity primary key,
  item_id         uuid not null references public.custody_items(id),
  action          text not null check (action in ('deposit', 'scan', 'check_out', 'transfer', 'return', 'loss')),
  from_holder_id  uuid references public.people(id),
  to_holder_id    uuid references public.people(id),
  external_party  text,
  purpose         text,
  condition       text,
  expected_return timestamptz,
  notes           text,
  recorded_by     uuid not null references public.people(id),
  occurred_at     timestamptz not null default now()
);
create index custody_movements_item_idx on public.custody_movements (item_id, occurred_at);
create trigger custody_movements_immutable before update or delete on public.custody_movements
  for each row execute function app.block_mutation();

-- ---------------------------------------------------------------------------------------------
-- Access rules (Vol 04 p.7). A project assignment does not unlock every record linked to it.
-- ---------------------------------------------------------------------------------------------
create or replace function app.has_access_grant(p_person uuid, p_class text, p_project uuid, p_document uuid)
returns boolean language sql stable security definer set search_path = '' as $$
  select exists (
    select 1 from public.access_grants g
     where g.person_id = p_person and g.revoked_at is null
       and g.valid_from <= now() and (g.valid_until is null or g.valid_until > now())
       and ((g.document_id is not null and g.document_id = p_document)
         or (g.document_id is null and g.access_class = p_class
             and (g.project_id is null or g.project_id = p_project))))
$$;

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

create or replace function app.person_is_issue_recipient(p_person uuid, p_revision uuid)
returns boolean language sql stable security definer set search_path = '' as $$
  select exists (
    select 1 from public.document_issue_recipients r
      join public.document_issues i on i.id = r.issue_id
     where r.person_id = p_person and i.revision_id = p_revision)
$$;

-- Drafts and rejected revisions stay with authors and reviewers (Vol 02 p.6).
create or replace function app.person_can_read_revision(p_person uuid, p_revision uuid)
returns boolean language plpgsql stable security definer set search_path = '' as $$
declare
  v public.document_revisions;
  d public.documents;
  v_role text;
begin
  if p_person is null then return false; end if;
  select * into v from public.document_revisions where id = p_revision;
  if not found then return false; end if;
  if app.person_is_issue_recipient(p_person, p_revision) then return true; end if;   -- ISSUE class
  if not app.person_can_read_document(p_person, v.document_id) then
    -- a reviewer routed to this exact revision can read it even without wider access
    return exists (
      select 1 from public.approval_requests r join public.approval_gates g on g.request_id = r.id
       where r.subject_type = 'document' and r.subject_id = v.document_id
         and (r.payload ->> 'revision_id')::uuid = p_revision
         and (g.decided_by = p_person or g.designated_person_id = p_person
              or (g.state in ('pending', 'held') and (select c.ok from app.gate_check(g.id, p_person) c))));
  end if;
  if v.state in ('registered', 'approved') then return true; end if;
  select * into d from public.documents where id = v.document_id;
  if v.author_id = p_person or d.owner_id = p_person then return true; end if;
  select coordinating_role into v_role from public.filing_classes where code = d.filing_class_code;
  if v_role not in ('TEC', 'FIN') and app.person_has_role(p_person, v_role, d.project_id) then return true; end if;
  return exists (
    select 1 from public.approval_requests r join public.approval_gates g on g.request_id = r.id
     where r.subject_type = 'document' and r.subject_id = v.document_id
       and (r.payload ->> 'revision_id')::uuid = p_revision
       and (g.decided_by = p_person or g.designated_person_id = p_person
            or (g.state in ('pending', 'held') and (select c.ok from app.gate_check(g.id, p_person) c))));
end $$;

create or replace function app.can_read_document(p_document uuid)
returns boolean language sql stable security definer set search_path = '' as $$
  select app.person_can_read_document(app.current_person_id(), p_document)
      or exists (select 1 from public.document_issue_recipients r
                   join public.document_issues i on i.id = r.issue_id
                  where i.document_id = p_document and r.person_id = app.current_person_id())
      or exists (select 1 from public.document_revisions v
                  where v.document_id = p_document and app.person_can_read_revision(app.current_person_id(), v.id))
$$;

create or replace function app.can_read_revision(p_revision uuid)
returns boolean language sql stable security definer set search_path = '' as $$
  select app.person_can_read_revision(app.current_person_id(), p_revision)
$$;

create or replace function app.can_read_file(p_file uuid)
returns boolean language sql stable security definer set search_path = '' as $$
  select exists (
    select 1 from public.document_files f
     where f.id = p_file
       and ((f.revision_id is not null and f.state = 'registered'
             and app.person_can_read_revision(app.current_person_id(), f.revision_id))
         or (f.uploaded_by = app.current_person_id() and f.state <> 'quarantined')))
$$;

-- May this person issue, withdraw or administer distribution of the document?
create or replace function app.person_controls_document(p_person uuid, p_document uuid)
returns boolean language plpgsql stable security definer set search_path = '' as $$
declare d public.documents; v_pm uuid;
begin
  select * into d from public.documents where id = p_document;
  if not found then return false; end if;
  if app.person_has_role(p_person, 'DOC', d.project_id) then return true; end if;
  if d.project_id is not null then
    execute 'select pm_id from public.projects where id = $1' into v_pm using d.project_id;
    return v_pm = p_person;
  end if;
  return d.owner_id = p_person;      -- company record: the accountable record owner
end $$;

-- A revision counts as evidence only when frozen and its files are confirmed.
create or replace function app.revision_is_evidence(p_revision uuid)
returns boolean language sql stable security definer set search_path = '' as $$
  select exists (
    select 1 from public.document_revisions v
     where v.id = p_revision and v.state in ('registered', 'submitted', 'approved')
       and exists (select 1 from public.document_files f where f.revision_id = v.id and f.state = 'registered'))
$$;

create or replace function app.project_has_evidence(p_project uuid, p_class text)
returns boolean language sql stable security definer set search_path = '' as $$
  select exists (
    select 1 from public.documents d
      join public.document_revisions v on v.document_id = d.id
     where d.project_id = p_project and d.filing_class_code = p_class and d.status = 'active'
       and v.state in ('registered', 'approved')
       and exists (select 1 from public.document_files f where f.revision_id = v.id and f.state = 'registered'))
$$;

create or replace function app.rev_label(p_rev_no int)
returns text language sql immutable set search_path = '' as $$
  select 'R' || lpad(p_rev_no::text, 2, '0')
$$;

-- ---------------------------------------------------------------------------------------------
-- Commands
-- ---------------------------------------------------------------------------------------------
-- API04: open a restricted upload session for one object.
create or replace function app.op_document_begin_upload(p_actor uuid, p jsonb)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare
  v_id uuid := gen_random_uuid();
  v_name text := regexp_replace(coalesce(app.j_text(p, 'filename'), ''), '[^A-Za-z0-9._-]+', '_', 'g');
  v_size bigint := (p ->> 'size_bytes')::bigint;
  v_max bigint := app.policy_int('documents.max_upload_mb', 50)::bigint * 1024 * 1024;
  v_path text;
begin
  perform app.require_fields(p, 'filename');
  if v_name = '' or v_name = '_' then v_name := 'file'; end if;
  if v_size is not null and v_size > v_max then
    perform app.fail('invalid_input', 'This file is larger than the permitted upload size.');
  end if;
  v_path := v_id::text || '/' || left(v_name, 180);
  insert into public.document_files (id, storage_path, original_filename, size_bytes, mime_type, sha256, uploaded_by)
  values (v_id, v_path, left(p ->> 'filename', 255), v_size, app.j_text(p, 'mime_type'), app.j_text(p, 'sha256'), p_actor);
  return jsonb_build_object('file_id', v_id, 'bucket', 'documents', 'path', v_path);
end $$;

-- API05: bind confirmed uploads to a revision. An object that never arrived is not evidence.
create or replace function app.attach_files(p_actor uuid, p_revision uuid, p_file_ids jsonb)
returns int language plpgsql security definer set search_path = '' as $$
declare
  v_file public.document_files;
  v_id uuid;
  v_index int;
  v_count int := 0;
begin
  select coalesce(max(file_index), 0) into v_index from public.document_files where revision_id = p_revision;
  for v_id in select (x #>> '{}')::uuid from jsonb_array_elements(coalesce(p_file_ids, '[]'::jsonb)) x loop
    select * into v_file from public.document_files where id = v_id for update;
    if not found or v_file.uploaded_by is distinct from p_actor or v_file.state <> 'pending' or v_file.revision_id is not null then
      perform app.fail('invalid_input', 'An attachment is unavailable. Upload it again.');
    end if;
    if not exists (select 1 from storage.objects o where o.bucket_id = v_file.bucket and o.name = v_file.storage_path) then
      perform app.fail('missing_evidence', 'An attachment has not finished uploading. Wait for the upload, then submit again.');
    end if;
    v_index := v_index + 1;
    update public.document_files
       set revision_id = p_revision, state = 'registered', registered_at = now(), file_index = v_index
     where id = v_id;
    v_count := v_count + 1;
  end loop;
  return v_count;
end $$;

-- D01 Register (FORM.T05). Any employee can submit relevant material within their scope.
-- Who may add a record to a project. A later module widens it to its named reviewers.
create or replace function app.person_may_file(p_person uuid, p_project uuid)
returns boolean language plpgsql stable security definer set search_path = '' as $$
begin
  return app.person_can_read_project(p_person, p_project);
end $$;

create or replace function app.op_document_register(p_actor uuid, p jsonb)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare
  fc public.filing_classes;
  v_project uuid := app.j_uuid(p, 'project_id');
  v_process uuid := app.j_uuid(p, 'process_id');
  v_kind text := coalesce(p ->> 'kind', 'incoming');
  v_access text;
  v_doc uuid := gen_random_uuid();
  v_rev uuid := gen_random_uuid();
  v_ref text;
  v_files int;
  v_link jsonb := p -> 'link';
begin
  perform app.require_fields(p, 'title', 'filing_class');
  select * into fc from public.filing_classes
   where code = p ->> 'filing_class' or short_code = p ->> 'filing_class';
  if not found then perform app.fail('invalid_input', 'Choose a filing class.'); end if;
  if v_kind not in ('incoming', 'authored') then perform app.fail('invalid_input', 'Unknown document kind.'); end if;

  if fc.scope_kind in ('proposal', 'active') then
    if v_project is null then
      perform app.fail('missing_fields', 'This filing class belongs to a project. Choose the project.');
    end if;
    if not app.person_may_file(p_actor, v_project) then
      perform app.fail('forbidden', 'You cannot file records in this project.');
    end if;
  elsif v_project is not null and not app.person_can_read_project(p_actor, v_project) then
    -- a company record (charter, requirements, release) may be filed against an internal project
    perform app.fail('forbidden', 'You cannot file records in this project.');
  end if;

  -- The class gives the starting access. A filer may only narrow it (Vol 04 p.7).
  v_access := coalesce(app.j_text(p, 'access_class'), fc.access_class);
  if v_access not in ('TEAM', 'COST', 'LIMITED')
     or (fc.access_class = 'COST' and v_access = 'TEAM')
     or (fc.access_class = 'LIMITED' and v_access <> 'LIMITED') then
    perform app.fail('invalid_input', 'Access can be narrowed but not widened beyond the filing class.');
  end if;

  if v_kind = 'incoming' and jsonb_array_length(coalesce(p -> 'file_ids', '[]'::jsonb)) = 0 then
    perform app.fail('missing_fields', 'Attach the received file.');
  end if;

  v_ref := app.next_ref('document', 'LC-D', 8);
  insert into public.documents (id, ref, title, filing_class_code, project_id, process_id, owner_id, kind,
    originating_party, external_ref, access_class, received_at, created_by)
  values (v_doc, v_ref, btrim(p ->> 'title'), fc.code, v_project, v_process,
    coalesce(app.j_uuid(p, 'owner_id'), p_actor), v_kind, app.j_text(p, 'originating_party'),
    app.j_text(p, 'external_ref'), v_access,
    case when v_kind = 'incoming' then coalesce(app.j_ts(p, 'received_at'), now()) end, p_actor);

  if v_kind = 'incoming' then
    insert into public.document_revisions (id, document_id, rev_no, label, source_revision, author_id, state, frozen_at)
    values (v_rev, v_doc, 0, 'R00', app.j_text(p, 'source_revision'), p_actor, 'registered', now());
    update public.documents set current_revision_id = v_rev where id = v_doc;
  else
    insert into public.document_revisions (id, document_id, source_revision, author_id, state)
    values (v_rev, v_doc, app.j_text(p, 'source_revision'), p_actor, 'draft');
  end if;
  v_files := app.attach_files(p_actor, v_rev, p -> 'file_ids');

  if v_link is not null and jsonb_typeof(v_link) = 'object' then
    insert into public.document_links (document_id, revision_id, entity_type, entity_id, purpose, created_by)
    values (v_doc, v_rev, v_link ->> 'entity_type', (v_link ->> 'entity_id')::uuid,
      coalesce(v_link ->> 'purpose', 'evidence'), p_actor)
    on conflict do nothing;
  end if;

  perform app.log_event(p_actor, 'D01', 'document', v_doc, v_ref, v_project, null,
    case when v_kind = 'incoming' then 'registered' else 'draft' end, 0, null,
    jsonb_build_object('filing_class', fc.code, 'access_class', v_access, 'kind', v_kind, 'files', v_files,
      'revision_id', v_rev));
  return jsonb_build_object('document_id', v_doc, 'ref', v_ref, 'revision_id', v_rev, 'files', v_files);
end $$;

-- D04 Revise: open a working successor. Earlier content is never overwritten.
create or replace function app.op_document_new_revision(p_actor uuid, p jsonb)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare
  d public.documents;
  v_rev uuid := gen_random_uuid();
  v_prev uuid;
  v_no int;
  v_files int;
begin
  perform app.require_fields(p, 'document_id', 'change_reason');
  select * into d from public.documents where id = app.j_uuid(p, 'document_id') for update;
  if not found or not app.person_can_read_document(p_actor, d.id) then
    perform app.fail('not_found', 'This item is unavailable.');
  end if;
  if d.status <> 'active' then perform app.fail('invalid_transition', 'This record is archived.'); end if;
  select id into v_prev from public.document_revisions
   where document_id = d.id and rev_no is not null order by rev_no desc limit 1;

  if d.kind = 'incoming' then
    -- a newly received version from the sender: frozen on registration
    if jsonb_array_length(coalesce(p -> 'file_ids', '[]'::jsonb)) = 0 then
      perform app.fail('missing_fields', 'Attach the received file.');
    end if;
    select coalesce(max(rev_no), -1) + 1 into v_no from public.document_revisions where document_id = d.id;
    insert into public.document_revisions (id, document_id, rev_no, label, source_revision, predecessor_id,
      change_reason, author_id, state, frozen_at)
    values (v_rev, d.id, v_no, app.rev_label(v_no), app.j_text(p, 'source_revision'), v_prev,
      btrim(p ->> 'change_reason'), p_actor, 'registered', now());
    update public.documents set current_revision_id = v_rev, version = version + 1 where id = d.id;
  else
    if not (d.owner_id is not distinct from p_actor or app.person_is_project_member(p_actor, d.project_id)
            or app.person_controls_document(p_actor, d.id)) then
      perform app.fail('forbidden', 'Only the record owner or the working team can open a new revision.');
    end if;
    if exists (select 1 from public.document_revisions where document_id = d.id and state = 'draft') then
      perform app.fail('invalid_transition', 'A working revision is already open for this document.');
    end if;
    if exists (select 1 from public.document_revisions where document_id = d.id and state = 'submitted') then
      perform app.fail('invalid_transition', 'A revision is under review. Wait for the decision.');
    end if;
    insert into public.document_revisions (id, document_id, source_revision, predecessor_id, change_reason, author_id, state)
    values (v_rev, d.id, app.j_text(p, 'source_revision'), v_prev, btrim(p ->> 'change_reason'), p_actor, 'draft');
    update public.documents set version = version + 1 where id = d.id;
  end if;
  v_files := app.attach_files(p_actor, v_rev, p -> 'file_ids');
  perform app.log_event(p_actor, 'D04', 'document', d.id, d.ref, d.project_id, null, null, v_no,
    p ->> 'change_reason', jsonb_build_object('revision_id', v_rev, 'predecessor_id', v_prev, 'files', v_files));
  return jsonb_build_object('document_id', d.id, 'revision_id', v_rev, 'files', v_files);
end $$;

create or replace function app.op_document_add_files(p_actor uuid, p jsonb)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare v public.document_revisions; v_files int;
begin
  perform app.require_fields(p, 'revision_id', 'file_ids');
  select * into v from public.document_revisions where id = app.j_uuid(p, 'revision_id') for update;
  if not found or v.author_id is distinct from p_actor then perform app.fail('not_found', 'This item is unavailable.'); end if;
  if v.state <> 'draft' then
    perform app.fail('invalid_transition', 'This revision is frozen. Open a new revision to change its files.');
  end if;
  v_files := app.attach_files(p_actor, v.id, p -> 'file_ids');
  return jsonb_build_object('revision_id', v.id, 'files', v_files);
end $$;

-- D02 Submit: freeze the files and the revision, then route to the eligible reviewers.
-- Routes: check (independent REV), check_release (E02 REV then E03 TEC), tec, fin, tec_fin, mgt.
create or replace function app.op_document_submit(p_actor uuid, p jsonb)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare
  v public.document_revisions;
  d public.documents;
  v_route text := coalesce(p ->> 'route', 'check');
  v_reviewer uuid := app.j_uuid(p, 'reviewer_id');
  v_no int;
  v_gates jsonb;
  v_action text := 'D05';
  v_request uuid;
begin
  perform app.require_fields(p, 'revision_id');
  select * into v from public.document_revisions where id = app.j_uuid(p, 'revision_id') for update;
  if not found then perform app.fail('not_found', 'This item is unavailable.'); end if;
  select * into d from public.documents where id = v.document_id for update;
  if not (v.author_id is not distinct from p_actor or d.owner_id is not distinct from p_actor) then
    perform app.fail('forbidden', 'Only the author or record owner can submit this revision.');
  end if;
  if v.state <> 'draft' then perform app.fail('invalid_transition', 'This revision was already submitted.'); end if;
  if not exists (select 1 from public.document_files where revision_id = v.id and state = 'registered') then
    perform app.fail('missing_evidence', 'Attach at least one file before submitting.');
  end if;

  if v_route in ('check', 'check_release') then
    if v_reviewer is null then perform app.fail('missing_fields', 'Name the independent checker.'); end if;
    if v_reviewer = v.author_id or v_reviewer = p_actor then
      perform app.fail('authority_conflict', 'The checker must be independent of the author.');
    end if;
    if not exists (select 1 from public.people where id = v_reviewer and status = 'active' and not is_service_account) then
      perform app.fail('invalid_input', 'The checker must be an active employee.');
    end if;
  end if;
  v_gates := case v_route
    when 'check' then jsonb_build_array(
      jsonb_build_object('requirement', 'REV', 'seq', 1, 'designated', v_reviewer, 'label', 'Independent check'))
    when 'check_release' then jsonb_build_array(
      jsonb_build_object('requirement', 'REV', 'seq', 1, 'designated', v_reviewer, 'label', 'E02 Independent check'),
      jsonb_build_object('requirement', 'TEC', 'seq', 2, 'label', 'E03 Technical release'))
    when 'tec' then jsonb_build_array(jsonb_build_object('requirement', 'TEC', 'seq', 1, 'label', 'Technical decision'))
    when 'fin' then jsonb_build_array(jsonb_build_object('requirement', 'FIN', 'seq', 1, 'label', 'Financial decision'))
    when 'tec_fin' then jsonb_build_array(
      jsonb_build_object('requirement', 'TEC', 'seq', 1, 'label', 'Technical decision'),
      jsonb_build_object('requirement', 'FIN', 'seq', 1, 'label', 'Financial decision'))
    when 'mgt' then jsonb_build_array(jsonb_build_object('requirement', 'MGT', 'seq', 1, 'label', 'Management decision'))
    else null end;
  if v_gates is null then perform app.fail('invalid_input', 'Unknown review route.'); end if;
  if v_route = 'check_release' then v_action := 'E03'; end if;

  select coalesce(max(rev_no), -1) + 1 into v_no from public.document_revisions where document_id = d.id;
  update public.document_revisions
     set rev_no = v_no, label = app.rev_label(v_no), state = 'submitted', frozen_at = now(),
         approved_use = app.j_text(p, 'approved_use')
   where id = v.id;
  update public.documents set version = version + 1 where id = d.id;

  v_request := app.open_approval(p_actor, v_action, 'document', d.id, d.ref, v_no, d.project_id,
    'Review document ' || d.ref || ' ' || app.rev_label(v_no),
    jsonb_build_object('revision_id', v.id, 'route', v_route, 'approved_use', app.j_text(p, 'approved_use')),
    v_gates, null, array[v.author_id]);
  perform app.log_event(p_actor, 'D02', 'document', d.id, d.ref, d.project_id, 'draft', 'submitted', v_no, null,
    jsonb_build_object('revision_id', v.id, 'route', v_route, 'request_id', v_request));
  return jsonb_build_object('document_id', d.id, 'revision_id', v.id, 'label', app.rev_label(v_no), 'request_id', v_request);
end $$;

-- D05 Approve: all gates passed on the same revision.
create or replace function app.document_apply_approval(r public.approval_requests, p_actor uuid)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare v public.document_revisions; d public.documents; v_person uuid;
begin
  select * into v from public.document_revisions where id = (r.payload ->> 'revision_id')::uuid for update;
  select * into d from public.documents where id = v.document_id for update;
  if v.state <> 'submitted' or v.rev_no <> r.subject_revision then
    perform app.fail('stale_version', 'This revision is no longer the one under review.');
  end if;
  update public.document_revisions set state = 'approved', decided_at = now() where id = v.id;
  update public.documents set current_revision_id = v.id, version = version + 1 where id = d.id;
  perform app.log_event(p_actor, 'D05', 'document', d.id, d.ref, d.project_id, 'submitted', 'approved', v.rev_no, null,
    jsonb_build_object('revision_id', v.id, 'request_id', r.id, 'approved_use', v.approved_use));
  -- The approved revision is not yet issued. Tell the people who can issue it (E04).
  for v_person in select app.people_with_role('DOC', d.project_id) loop
    perform app.notify(v_person, 'action', 'An approved revision is ready to issue', d.ref || ' ' || v.label,
      'document', d.id, d.ref, 'issue:' || v.id::text, 'issue-ready:' || v.id::text || ':' || v_person::text);
  end loop;
  perform app.notify(v.author_id, 'info', 'Your document revision was approved', d.ref || ' ' || v.label,
    'document', d.id, d.ref, 'outcome', 'revision:' || v.id::text || ':approved');
  return jsonb_build_object('document_id', d.id, 'revision_id', v.id);
end $$;

-- D03 Return / W17 refuse: the snapshot is kept and can never be issued (test R06).
create or replace function app.document_apply_rejection(r public.approval_requests, p_actor uuid, p_outcome text, p_reason text)
returns void language plpgsql security definer set search_path = '' as $$
declare v public.document_revisions; d public.documents;
begin
  select * into v from public.document_revisions where id = (r.payload ->> 'revision_id')::uuid for update;
  select * into d from public.documents where id = v.document_id;
  update public.document_revisions
     set state = case p_outcome when 'return' then 'returned' else 'refused' end, decided_at = now()
   where id = v.id;
  perform app.log_event(p_actor, case p_outcome when 'return' then 'D03' else 'W17' end, 'document', d.id, d.ref,
    d.project_id, 'submitted', case p_outcome when 'return' then 'returned' else 'refused' end, v.rev_no, p_reason,
    jsonb_build_object('revision_id', v.id, 'request_id', r.id));
  perform app.notify(v.author_id, 'action', 'Your document revision was returned', d.ref || ' ' || v.label,
    'document', d.id, d.ref, 'revise', 'revision:' || v.id::text || ':' || p_outcome);
end $$;

-- D06 Issue (ACT.E04) and D08 Replace. DOC or the project owner issues an approved revision.
create or replace function app.op_document_issue(p_actor uuid, p jsonb)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare
  v public.document_revisions;
  d public.documents;
  fc public.filing_classes;
  v_issue uuid := gen_random_uuid();
  v_ref text;
  v_export text;
  v_scope text;
  v_rec jsonb;
  v_person uuid;
  v_old record;
  v_replaced int := 0;
  v_rows int := 0;
  v_purpose text := btrim(p ->> 'purpose');
  v_zone text := app.j_text(p, 'zone');
  v_package uuid := app.j_uuid(p, 'work_package_id');
begin
  perform app.require_fields(p, 'revision_id', 'purpose', 'channel', 'recipients');
  select * into v from public.document_revisions where id = app.j_uuid(p, 'revision_id');
  if not found then perform app.fail('not_found', 'This item is unavailable.'); end if;
  select * into d from public.documents where id = v.document_id for update;
  select * into fc from public.filing_classes where code = d.filing_class_code;
  if not app.person_controls_document(p_actor, d.id) then
    perform app.fail('forbidden', 'Only the document controller or project owner can issue this record.');
  end if;
  -- Only an approved (or verified incoming) revision can be issued. A returned one is blocked.
  if v.state not in ('approved', 'registered') then
    perform app.fail('invalid_transition', 'Revision ' || v.label || ' is ' || v.state || ' and cannot be issued.');
  end if;
  if d.status <> 'active' then perform app.fail('invalid_transition', 'This record is archived.'); end if;

  v_ref := app.next_ref('issue', 'LC-I', 6, true);
  if d.project_id is not null then
    execute 'select ref from public.projects where id = $1' into v_scope using d.project_id;
  end if;
  v_export := coalesce(v_scope, 'LC') || '_' || fc.short_code || '_'
    || left(regexp_replace(btrim(d.title), '[^A-Za-z0-9]+', '-', 'g'), 60) || '_' || d.ref || '_' || v.label;

  insert into public.document_issues (id, ref, document_id, revision_id, project_id, purpose, zone,
    work_package_id, channel, export_name, issuer_id)
  values (v_issue, v_ref, d.id, v.id, d.project_id, v_purpose, v_zone, v_package, btrim(p ->> 'channel'), v_export, p_actor);

  for v_rec in select value from jsonb_array_elements(p -> 'recipients') loop
    v_person := nullif(v_rec ->> 'person_id', '')::uuid;
    if v_person is null and coalesce(btrim(v_rec ->> 'external_name'), '') = '' then
      perform app.fail('invalid_input', 'Each recipient needs a person or an external name.');
    end if;
    insert into public.document_issue_recipients (issue_id, person_id, external_name, external_contact,
      ack_required, delivery_evidence)
    values (v_issue, v_person, nullif(btrim(v_rec ->> 'external_name'), ''), nullif(btrim(v_rec ->> 'external_contact'), ''),
      coalesce((v_rec ->> 'ack_required')::boolean, true), nullif(btrim(v_rec ->> 'delivery_evidence'), ''))
    on conflict do nothing;
    get diagnostics v_rows = row_count;
    if v_person is not null and v_rows > 0 then
      perform app.notify(v_person, 'action', 'A document was issued to you', 'Open it and acknowledge receipt.',
        'document', d.id, d.ref, 'ack:' || v_issue::text, 'issue:' || v_issue::text || ':' || v_person::text);
    end if;
  end loop;

  -- D08: supersede the earlier issue for the same use in the same operation and start recall.
  for v_old in
    select i.id, i.ref from public.document_issues i
     where i.document_id = d.id and i.status = 'current' and i.id <> v_issue
       and i.purpose = v_purpose and coalesce(i.zone, '') = coalesce(v_zone, '')
       and coalesce(i.work_package_id, '00000000-0000-0000-0000-000000000000'::uuid)
           = coalesce(v_package, '00000000-0000-0000-0000-000000000000'::uuid)
  loop
    update public.document_issues
       set status = 'superseded', superseded_by_id = v_issue, status_changed_at = now(), status_changed_by = p_actor,
           status_reason = 'Replaced by ' || v_ref
     where id = v_old.id;
    update public.document_issue_recipients set recall_state = 'pending' where issue_id = v_old.id;
    perform app.notify(rr.person_id, 'alert', 'A document you hold was replaced',
      'Stop using the earlier copy. Confirm it was returned, marked or destroyed.', 'document', d.id, d.ref,
      'recall:' || v_old.id::text, 'recall:' || v_old.id::text || ':' || rr.person_id::text)
      from public.document_issue_recipients rr where rr.issue_id = v_old.id and rr.person_id is not null;
    perform app.log_event(p_actor, 'D08', 'document', d.id, d.ref, d.project_id, 'current', 'superseded', v.rev_no, null,
      jsonb_build_object('issue_id', v_old.id, 'issue_ref', v_old.ref, 'replaced_by', v_ref));
    v_replaced := v_replaced + 1;
  end loop;

  perform app.close_inbox('document', d.id, 'issue:' || v.id::text);
  perform app.log_event(p_actor, 'D06', 'document', d.id, d.ref, d.project_id, null, 'current', v.rev_no, null,
    jsonb_build_object('issue_id', v_issue, 'issue_ref', v_ref, 'revision_id', v.id, 'purpose', v_purpose,
      'zone', v_zone, 'export_name', v_export, 'replaced_issues', v_replaced));
  return jsonb_build_object('issue_id', v_issue, 'ref', v_ref, 'export_name', v_export, 'replaced_issues', v_replaced);
end $$;

-- D07 Acknowledge: receipt by the named recipient. Receipt is not acceptance.
create or replace function app.op_document_acknowledge(p_actor uuid, p jsonb)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare rc public.document_issue_recipients; i public.document_issues; d public.documents;
begin
  perform app.require_fields(p, 'recipient_id');
  select * into rc from public.document_issue_recipients where id = app.j_uuid(p, 'recipient_id') for update;
  if not found then perform app.fail('not_found', 'This item is unavailable.'); end if;
  select * into i from public.document_issues where id = rc.issue_id;
  select * into d from public.documents where id = i.document_id;
  if rc.person_id is not null then
    if rc.person_id is distinct from p_actor then
      perform app.fail('forbidden', 'Only the named recipient can acknowledge this issue.');
    end if;
  else
    -- external party: the issuer records verified receipt evidence
    if not app.person_controls_document(p_actor, d.id) then
      perform app.fail('forbidden', 'Only the document controller can record an external receipt.');
    end if;
    perform app.require_fields(p, 'evidence');
  end if;
  if rc.acknowledged_at is not null then
    return jsonb_build_object('recipient_id', rc.id, 'acknowledged_at', rc.acknowledged_at, 'already', true);
  end if;
  update public.document_issue_recipients
     set acknowledged_at = now(), acknowledged_by = p_actor, ack_evidence = app.j_text(p, 'evidence')
   where id = rc.id;
  perform app.close_inbox('document', d.id, 'ack:' || i.id::text, rc.person_id);
  perform app.log_event(p_actor, 'D07', 'document', d.id, d.ref, d.project_id, null, null, null, null,
    jsonb_build_object('issue_id', i.id, 'issue_ref', i.ref, 'recipient_id', rc.id));
  return jsonb_build_object('recipient_id', rc.id, 'acknowledged_at', now());
end $$;

-- Recall confirmation for one earlier recipient or numbered copy (Vol 04 p.6 step 5).
create or replace function app.op_document_confirm_recall(p_actor uuid, p jsonb)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare rc public.document_issue_recipients; i public.document_issues; d public.documents;
begin
  perform app.require_fields(p, 'recipient_id', 'method');
  select * into rc from public.document_issue_recipients where id = app.j_uuid(p, 'recipient_id') for update;
  if not found or rc.recall_state <> 'pending' then perform app.fail('not_found', 'No recall is outstanding for this copy.'); end if;
  select * into i from public.document_issues where id = rc.issue_id;
  select * into d from public.documents where id = i.document_id;
  if not (rc.person_id is not distinct from p_actor or app.person_controls_document(p_actor, d.id)) then
    perform app.fail('forbidden', 'Only the recipient or the document controller can confirm this recall.');
  end if;
  update public.document_issue_recipients
     set recall_state = 'confirmed', recall_method = btrim(p ->> 'method'), recall_confirmed_at = now(),
         recall_confirmed_by = p_actor
   where id = rc.id;
  perform app.close_inbox('document', d.id, 'recall:' || i.id::text, rc.person_id);
  perform app.log_event(p_actor, 'D08.RECALL', 'document', d.id, d.ref, d.project_id, null, null, null, p ->> 'method',
    jsonb_build_object('issue_id', i.id, 'issue_ref', i.ref, 'recipient_id', rc.id));
  return jsonb_build_object('recipient_id', rc.id);
end $$;

-- D09 Withdraw: remove an issue from active use even when no replacement exists (test R08).
create or replace function app.op_document_withdraw_issue(p_actor uuid, p jsonb)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare i public.document_issues; d public.documents; v_person uuid;
begin
  perform app.require_fields(p, 'issue_id', 'reason');
  select * into i from public.document_issues where id = app.j_uuid(p, 'issue_id') for update;
  if not found then perform app.fail('not_found', 'This item is unavailable.'); end if;
  select * into d from public.documents where id = i.document_id;
  if not (app.person_controls_document(p_actor, d.id) or app.person_has_role(p_actor, 'MGT')
          or app.is_authority_holder(p_actor, 'TEC', d.project_id)) then
    perform app.fail('forbidden', 'Only the issuer, technical authority or management can withdraw an issue.');
  end if;
  if i.status <> 'current' then perform app.fail('invalid_transition', 'This issue is not in active use.'); end if;
  update public.document_issues
     set status = 'withdrawn', status_reason = btrim(p ->> 'reason'), status_changed_at = now(), status_changed_by = p_actor
   where id = i.id;
  update public.document_issue_recipients set recall_state = 'pending' where issue_id = i.id;
  for v_person in select person_id from public.document_issue_recipients where issue_id = i.id and person_id is not null loop
    perform app.notify(v_person, 'alert', 'A document you hold was withdrawn',
      'Stop using it. There may be no current release.', 'document', d.id, d.ref, 'recall:' || i.id::text,
      'withdrawn:' || i.id::text || ':' || v_person::text);
  end loop;
  perform app.log_event(p_actor, 'D09', 'document', d.id, d.ref, d.project_id, 'current', 'withdrawn', null,
    p ->> 'reason', jsonb_build_object('issue_id', i.id, 'issue_ref', i.ref));
  return jsonb_build_object('issue_id', i.id);
end $$;

-- D10 Archive / D11 Hold / D12 Release hold. Nothing is deleted by any of them.
create or replace function app.op_document_archive(p_actor uuid, p jsonb)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare d public.documents;
begin
  perform app.require_fields(p, 'document_id');
  select * into d from public.documents where id = app.j_uuid(p, 'document_id') for update;
  if not found then perform app.fail('not_found', 'This item is unavailable.'); end if;
  if not (d.owner_id is not distinct from p_actor or app.person_controls_document(p_actor, d.id)) then
    perform app.fail('forbidden', 'Only the record owner or document controller can archive this record.');
  end if;
  if d.status = 'archived' then perform app.fail('invalid_transition', 'This record is already archived.'); end if;
  if exists (select 1 from public.document_issues where document_id = d.id and status = 'current') then
    perform app.fail('invalid_transition', 'Withdraw or replace the current issue before archiving this record.');
  end if;
  update public.documents set status = 'archived', version = version + 1 where id = d.id;
  perform app.log_event(p_actor, 'D10', 'document', d.id, d.ref, d.project_id, 'active', 'archived', null, p ->> 'reason');
  return jsonb_build_object('document_id', d.id);
end $$;

create or replace function app.op_document_hold(p_actor uuid, p jsonb)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare d public.documents; v_id uuid;
begin
  perform app.require_fields(p, 'document_id', 'reason');
  if not (app.person_has_role(p_actor, 'MGT') or app.person_has_role(p_actor, 'DOC')) then
    perform app.fail('forbidden', 'Only management or the company document controller can place a preservation hold.');
  end if;
  select * into d from public.documents where id = app.j_uuid(p, 'document_id');
  if not found then perform app.fail('not_found', 'This item is unavailable.'); end if;
  insert into public.document_holds (document_id, reason, placed_by) values (d.id, btrim(p ->> 'reason'), p_actor)
  returning id into v_id;
  perform app.log_event(p_actor, 'D11', 'document', d.id, d.ref, d.project_id, null, null, null, p ->> 'reason',
    jsonb_build_object('hold_id', v_id));
  return jsonb_build_object('hold_id', v_id);
end $$;

create or replace function app.op_document_release_hold(p_actor uuid, p jsonb)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare h public.document_holds; d public.documents;
begin
  perform app.require_fields(p, 'hold_id', 'reason');
  if not app.person_has_role(p_actor, 'MGT') then
    perform app.fail('forbidden', 'Only management can release a preservation hold.');
  end if;
  select * into h from public.document_holds where id = app.j_uuid(p, 'hold_id') for update;
  if not found or h.released_at is not null then perform app.fail('not_found', 'This hold is not active.'); end if;
  select * into d from public.documents where id = h.document_id;
  update public.document_holds set released_by = p_actor, released_at = now(), release_reason = btrim(p ->> 'reason')
   where id = h.id;
  perform app.log_event(p_actor, 'D12', 'document', d.id, d.ref, d.project_id, null, null, null, p ->> 'reason',
    jsonb_build_object('hold_id', h.id,
      'remaining_holds', (select count(*) from public.document_holds where document_id = d.id and released_at is null)));
  return jsonb_build_object('hold_id', h.id);
end $$;

-- Audited move to another filing class. The permanent ID and every issued record stay intact (test R16).
create or replace function app.op_document_reclassify(p_actor uuid, p jsonb)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare d public.documents; fc public.filing_classes; v_access text;
begin
  perform app.require_fields(p, 'document_id', 'filing_class', 'reason');
  select * into d from public.documents where id = app.j_uuid(p, 'document_id') for update;
  if not found then perform app.fail('not_found', 'This item is unavailable.'); end if;
  if not (d.owner_id is not distinct from p_actor or app.person_controls_document(p_actor, d.id) or app.person_has_role(p_actor, 'MGT')) then
    perform app.fail('forbidden', 'Only the record owner, document controller or management can refile this record.');
  end if;
  select * into fc from public.filing_classes where code = p ->> 'filing_class' or short_code = p ->> 'filing_class';
  if not found then perform app.fail('invalid_input', 'Choose a filing class.'); end if;
  if (fc.scope_kind = 'company') <> (d.project_id is null) then
    perform app.fail('invalid_input', 'A project record stays in project classes and a company record in company classes.');
  end if;
  v_access := coalesce(app.j_text(p, 'access_class'), fc.access_class);
  if (fc.access_class = 'COST' and v_access = 'TEAM') or (fc.access_class = 'LIMITED' and v_access <> 'LIMITED') then
    perform app.fail('invalid_input', 'Access can be narrowed but not widened beyond the filing class.');
  end if;
  update public.documents set filing_class_code = fc.code, access_class = v_access, version = version + 1 where id = d.id;
  perform app.log_event(p_actor, 'D.RECLASSIFY', 'document', d.id, d.ref, d.project_id, d.filing_class_code, fc.code, null,
    p ->> 'reason', jsonb_build_object('access_before', d.access_class, 'access_after', v_access));
  perform app.notify(d.owner_id, 'info', 'A record you own was refiled', d.ref, 'document', d.id, d.ref, 'refile',
    'refile:' || d.id::text || ':' || (d.version + 1)::text);
  return jsonb_build_object('document_id', d.id);
end $$;

create or replace function app.op_document_link(p_actor uuid, p jsonb)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare v_rev uuid := app.j_uuid(p, 'revision_id'); v_doc uuid := app.j_uuid(p, 'document_id');
begin
  perform app.require_fields(p, 'document_id', 'entity_type', 'entity_id');
  if not app.person_can_read_document(p_actor, v_doc) then perform app.fail('not_found', 'This item is unavailable.'); end if;
  if v_rev is not null and not exists (select 1 from public.document_revisions where id = v_rev and document_id = v_doc) then
    perform app.fail('invalid_input', 'The revision does not belong to this document.');
  end if;
  insert into public.document_links (document_id, revision_id, entity_type, entity_id, purpose, created_by)
  values (v_doc, v_rev, p ->> 'entity_type', app.j_uuid(p, 'entity_id'), coalesce(app.j_text(p, 'purpose'), 'reference'), p_actor)
  on conflict do nothing;
  return jsonb_build_object('document_id', v_doc);
end $$;

-- Separately granted access to COST or LIMITED material. The beneficiary cannot grant it to themselves.
create or replace function app.op_access_grant(p_actor uuid, p jsonb)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare
  v_person uuid := app.j_uuid(p, 'person_id');
  v_doc uuid := app.j_uuid(p, 'document_id');
  v_class text := p ->> 'access_class';
  d public.documents;
  v_id uuid;
begin
  perform app.require_fields(p, 'person_id', 'purpose');
  if v_person = p_actor then perform app.fail('forbidden', 'You cannot grant access to yourself.'); end if;
  if v_doc is not null then
    select * into d from public.documents where id = v_doc;
    if not found then perform app.fail('not_found', 'This item is unavailable.'); end if;
    if not (app.person_has_role(p_actor, 'MGT') or d.owner_id is not distinct from p_actor) then
      perform app.fail('forbidden', 'Only management or the record owner can name a participant for this record.');
    end if;
    v_class := case when d.access_class = 'TEAM' then 'LIMITED' else d.access_class end;
  else
    if not app.person_has_role(p_actor, 'MGT') then
      perform app.fail('forbidden', 'Only management can grant access to a class of restricted records.');
    end if;
    if v_class not in ('COST', 'LIMITED') then perform app.fail('invalid_input', 'Choose COST or LIMITED.'); end if;
  end if;
  insert into public.access_grants (person_id, access_class, project_id, document_id, purpose, valid_until, granted_by)
  values (v_person, v_class, app.j_uuid(p, 'project_id'), v_doc, btrim(p ->> 'purpose'), app.j_ts(p, 'valid_until'), p_actor)
  returning id into v_id;
  perform app.log_event(p_actor, 'ACCESS.GRANT', 'person', v_person, null, app.j_uuid(p, 'project_id'), null, null, null,
    p ->> 'purpose', jsonb_build_object('grant_id', v_id, 'access_class', v_class, 'document_id', v_doc));
  return jsonb_build_object('grant_id', v_id);
end $$;

create or replace function app.op_access_revoke(p_actor uuid, p jsonb)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare g public.access_grants;
begin
  perform app.require_fields(p, 'grant_id');
  select * into g from public.access_grants where id = app.j_uuid(p, 'grant_id') for update;
  if not found or g.revoked_at is not null then perform app.fail('not_found', 'This grant is not active.'); end if;
  if not (app.person_has_role(p_actor, 'MGT') or g.granted_by is not distinct from p_actor) then
    perform app.fail('forbidden', 'Only management or the grantor can end this access.');
  end if;
  update public.access_grants set revoked_at = now(), revoked_by = p_actor where id = g.id;
  perform app.log_event(p_actor, 'ACCESS.REVOKE', 'person', g.person_id, null, g.project_id, null, null, null, null,
    jsonb_build_object('grant_id', g.id));
  return jsonb_build_object('grant_id', g.id);
end $$;

-- Retrieve: recheck entitlement on every open and record access to restricted material (Vol 15 p.6).
create or replace function public.open_file(p_file uuid)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare
  f public.document_files;
  v public.document_revisions;
  d public.documents;
  v_person uuid := app.current_person_id();
begin
  if v_person is null or not app.can_read_file(p_file) then
    return jsonb_build_object('ok', false, 'code', 'not_found', 'message', 'This item is unavailable.');
  end if;
  select * into f from public.document_files where id = p_file;
  if f.revision_id is not null then
    select * into v from public.document_revisions where id = f.revision_id;
    select * into d from public.documents where id = v.document_id;
    if d.access_class in ('COST', 'LIMITED') then
      perform app.log_event(v_person, 'FILE.OPEN', 'document', d.id, d.ref, d.project_id, null, null, v.rev_no, null,
        jsonb_build_object('file_id', f.id));
    end if;
  end if;
  return jsonb_build_object('ok', true, 'bucket', f.bucket, 'path', f.storage_path, 'filename', f.original_filename,
    'mime_type', f.mime_type);
end $$;
