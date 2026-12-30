-- 0038 Volume 14, part 1: assistance services, their settings, and the records they produce
--
-- Rules carried here
--   * Rules, drafts, reviews and decisions are different things. This module only prepares. Decisions stay in the approval workflow.
--   * Every service works, or states its manual path, with the language model switched off.
--   * No record leaves the company before IT proposed and management confirmed the provider and the permitted data classes.
--   * A suggestion never changes a business record. A named person settles each field, then the owning workflow records it.
--   * Every result keeps its source revision, rule version, template version and model.
--   * Tables are closed. People read through functions that check access each time.

insert into public.policy_settings (key, value, description, status, source_ref) values
  ('assist.review_minutes', '480', 'Working minutes to settle a received file or a prepared reading before management is told.', 'proposed', 'Vol 14 p.16'),
  ('assist.max_attempts', '5', 'Attempts of the language model before a reading goes to a person with its last error.', 'proposed', 'Vol 14 p.19, Vol 15'),
  ('assist.answer_days', '30', 'Days an answer stays readable by the person who asked. The records behind it are not affected.', 'proposed', 'Vol 14 p.18'),
  ('assist.sample_target', '100', 'Reviewed readings of one type before management compares accuracy and time saved.', 'proposed', 'Vol 14 AD14-05') on conflict (key) do nothing;

create table public.ai_services (
  code         text primary key check (code ~ '^AI[0-9]{2}$'),
  id           uuid not null unique default gen_random_uuid(),
  name         text not null,
  purpose      text not null,
  checkpoint   text not null,                        -- the person who settles the result
  manual_path  text not null,                        -- what people do while it is paused
  uses_model   boolean not null default false,
  owner_id     uuid references public.people(id),
  backup_id    uuid references public.people(id),
  state        text not null default 'running' check (state in ('running', 'paused')),
  pause_reason text,
  paused_by    uuid references public.people(id),
  paused_at    timestamptz,
  config_id    uuid,
  updated_at   timestamptz not null default now(),
  constraint ai_services_people_ck check (backup_id is null or backup_id is distinct from owner_id)
);
create trigger ai_services_touch before update on public.ai_services for each row execute function app.touch_updated_at();

-- One approved instruction text per version. A return to an earlier version names that version, nothing is rewritten.
create table public.ai_configs (
  id           uuid primary key default gen_random_uuid(),
  service_code text not null references public.ai_services(code),
  version      int not null,
  instructions text not null,
  change_note  text not null,
  state        text not null default 'proposed' check (state in ('proposed', 'approved', 'refused')),
  proposed_by  uuid references public.people(id),
  proposed_at  timestamptz not null default now(),
  decided_by   uuid references public.people(id),
  decided_at   timestamptz,
  decision_note text,
  unique (service_code, version),
  constraint ai_configs_decided_ck check (decided_by is null or decided_by is distinct from proposed_by)
);
alter table public.ai_services add constraint ai_services_config_fk foreign key (config_id) references public.ai_configs(id);

-- AD14-03: who may process which class of record, decided by IT and management together.
create table public.ai_providers (
  id           uuid primary key default gen_random_uuid(),
  provider     text not null,
  model        text not null,
  classes      text[] not null check (classes <@ array['TEAM', 'COST', 'LIMITED'] and cardinality(classes) > 0),
  services     text[] not null check (cardinality(services) > 0),
  location     text not null,
  retention    text not null,
  reuse        text not null,
  access_roles text not null,
  deletion     text not null,
  document_id  uuid references public.documents(id),
  state        text not null default 'proposed' check (state in ('proposed', 'approved', 'refused', 'ended')),
  proposed_by  uuid not null references public.people(id),
  proposed_at  timestamptz not null default now(),
  decided_by   uuid references public.people(id),
  decided_at   timestamptz,
  decision_note text,
  ended_at     timestamptz,
  constraint ai_providers_decided_ck check (decided_by is null or decided_by is distinct from proposed_by)
);
create unique index ai_providers_one_approved on public.ai_providers ((true)) where state = 'approved';

-- Received material before it is filed.
create table public.ai_intakes (
  id           uuid primary key default gen_random_uuid(),
  ref          text not null unique,
  submitted_by uuid not null references public.people(id),
  received_at  timestamptz not null default now(),
  channel      text not null,
  sender       text,                                  -- as the submitter reported it
  note         text,
  project_id   uuid references public.projects(id),   -- the context stated by the submitter
  kind_code    text,
  sensitive    boolean not null default false,
  state        text not null default 'review' check (state in ('review', 'returned', 'filed', 'same', 'withdrawn')),
  owner_id     uuid references public.people(id),
  due_at       timestamptz,
  hints        jsonb not null default '{}'::jsonb,     -- what the rules noticed. Suggestions only.
  question     text,
  same_as_id   uuid references public.ai_intakes(id),
  document_id  uuid references public.documents(id),
  revision_id  uuid references public.document_revisions(id),
  settled_by   uuid references public.people(id),
  settled_at   timestamptz,
  settle_note  text
);
create index ai_intakes_open_idx on public.ai_intakes (owner_id, due_at) where state in ('review', 'returned');
create index ai_intakes_sender_idx on public.ai_intakes (submitted_by, received_at desc);
create table public.ai_intake_files (
  intake_id uuid not null references public.ai_intakes(id),
  file_id   uuid not null unique references public.document_files(id),
  page_no   int not null,
  primary key (intake_id, page_no)
);

-- What each kind of document must yield, and which workflow takes it from there.
create table public.ai_kinds (
  code       text primary key,
  label      text not null,
  service_code text not null references public.ai_services(code),
  role_code  text not null references public.roles(code),
  class_active text,
  class_proposal text,
  class_company text,
  fields     jsonb not null,
  next_step  text not null,
  next_path  text not null,
  link_types text[] not null default '{}',             -- records of the workflow that prove it took over
  sort_order int not null default 100
);
alter table public.ai_intakes add constraint ai_intakes_kind_fk foreign key (kind_code) references public.ai_kinds(code);

create table public.ai_jobs (
  id            uuid primary key default gen_random_uuid(),
  ref           text not null unique,
  retry_key     text not null,                          -- service + source + revision + purpose + template version
  service_code  text not null references public.ai_services(code),
  kind_code     text references public.ai_kinds(code),
  purpose       text not null check (purpose in ('read', 'explain')),
  document_id   uuid references public.documents(id),
  revision_id   uuid references public.document_revisions(id),
  edition_id    uuid references public.report_editions(id),
  project_id    uuid references public.projects(id),
  renewal_id    uuid references public.renewals(id),       -- the renewal this paper is meant for
  requested_by  uuid references public.people(id),
  owner_id      uuid references public.people(id),       -- settles the result
  due_at        timestamptz,
  state         text not null default 'received' check (state in ('received', 'review', 'returned', 'verified', 'applied', 'superseded', 'done', 'withheld')),
  mode          text not null default 'person' check (mode in ('person', 'model')),
  stage         text not null default 'received',        -- the last step that worked
  config_id     uuid references public.ai_configs(id),
  provider_id   uuid references public.ai_providers(id),
  model         text,
  rule_version  text not null,
  attempts      int not null default 0,
  next_try_at   timestamptz,
  lease         uuid,
  lease_until   timestamptz,
  error_kind    text,
  usage         jsonb,
  version       int not null default 1,
  recheck       text,                                    -- why it must be looked at again
  return_to     uuid references public.people(id),
  return_note   text,
  finish_note   text,
  receipt_type  text,
  receipt_id    uuid,
  receipt_note  text,
  created_at    timestamptz not null default now(),
  prepared_at   timestamptz,
  verified_at   timestamptz,
  verified_by   uuid references public.people(id),
  applied_at    timestamptz,
  updated_at    timestamptz not null default now(),
  constraint ai_jobs_source_ck check (num_nonnulls(revision_id, edition_id) = 1)
);
create unique index ai_jobs_retry_key on public.ai_jobs (retry_key) where state <> 'superseded';
create index ai_jobs_owner_idx on public.ai_jobs (owner_id, due_at) where state in ('received', 'review', 'returned', 'verified');
create index ai_jobs_queue_idx on public.ai_jobs (next_try_at) where state = 'received' and mode = 'model';
create index ai_jobs_document_idx on public.ai_jobs (document_id);
create index ai_jobs_config_idx on public.ai_jobs (config_id);
create trigger ai_jobs_touch before update on public.ai_jobs for each row execute function app.touch_updated_at();

create table public.ai_fields (
  id          uuid primary key default gen_random_uuid(),
  job_id      uuid not null references public.ai_jobs(id),
  row_no      int not null default 0,                    -- 0 = the document itself, 1.. = its lines
  key         text not null,
  original    text,                                      -- exactly as printed
  proposed    text,                                      -- as the service read it
  unit        text,
  page        int,
  doubt       text,                                      -- why it needs a person
  final       text,
  state       text not null default 'open' check (state in ('open', 'accepted', 'corrected', 'entered', 'unreadable')),
  version     int not null default 1,
  settled_by  uuid references public.people(id),
  settled_at  timestamptz,
  unique (job_id, row_no, key)
);

create table public.ai_reviews (
  id        bigint generated always as identity primary key,
  job_id    uuid not null references public.ai_jobs(id),
  field_id  uuid references public.ai_fields(id),
  person_id uuid references public.people(id),
  action    text not null,
  old_value text,
  new_value text,
  reason    text,
  at        timestamptz not null default now()
);
create index ai_reviews_job_idx on public.ai_reviews (job_id, id);
create trigger ai_reviews_immutable before update or delete on public.ai_reviews for each row execute function app.block_mutation();

create table public.ai_answers (
  id         uuid primary key default gen_random_uuid(),
  ref        text not null unique,
  person_id  uuid not null references public.people(id),
  project_id uuid references public.projects(id),
  topic      text not null,
  question   text not null,
  asked      jsonb not null default '{}'::jsonb,
  as_of      timestamptz not null default now(),
  claims     jsonb not null,
  state      text not null default 'answered' check (state in ('answered', 'choose', 'unknown', 'withdrawn')),
  wrong_note text,
  created_at timestamptz not null default now()
);
create index ai_answers_person_idx on public.ai_answers (person_id, created_at desc);

create table public.ai_explanations (
  id          uuid primary key default gen_random_uuid(),
  job_id      uuid not null unique references public.ai_jobs(id),
  report_id   uuid not null references public.reports(id),
  edition     int not null,
  texts       jsonb not null,                            -- {en, am}
  state       text not null check (state in ('published', 'withheld', 'withdrawn')),
  unsupported text[] not null default '{}',
  created_at  timestamptz not null default now(),
  withdrawn_by uuid references public.people(id),
  withdrawn_at timestamptz,
  reason      text
);
create index ai_explanations_report_idx on public.ai_explanations (report_id, edition);
create table public.ai_views (
  explanation_id uuid not null references public.ai_explanations(id),
  person_id      uuid not null references public.people(id),
  seen_at        timestamptz not null default now(),
  primary key (explanation_id, person_id)
);

-- Pilot measurements: time by hand against time with assistance, for the same document.
create table public.ai_samples (
  id           uuid primary key default gen_random_uuid(),
  job_id       uuid not null unique references public.ai_jobs(id),
  by_hand      numeric(8, 1) not null check (by_hand >= 0),
  preparing    numeric(8, 1) not null check (preparing >= 0),
  reviewing    numeric(8, 1) not null check (reviewing >= 0),
  correcting   numeric(8, 1) not null check (correcting >= 0),
  missed       int not null default 0 check (missed >= 0),
  unsupported  int not null default 0 check (unsupported >= 0),
  note         text,
  recorded_by  uuid not null references public.people(id),
  recorded_at  timestamptz not null default now()
);

-- ---------------------------------------------------------------------------------------------
-- The register (AI01 to AI12) and the kinds of document
-- ---------------------------------------------------------------------------------------------
insert into public.ai_services (code, name, purpose, checkpoint, manual_path, uses_model) values
  ('AI01', 'Receiving files', 'Keeps the original, gives a receipt, notices repeats and suggests where a file belongs.', 'Document control', 'Add the document with the normal form.', false),
  ('AI02', 'Reading documents', 'Prepares licence, permit and receipt fields for checking.', 'The owner of the receiving workflow', 'Open the file and type the fields.', true),
  ('AI03', 'Recurring work', 'Opens renewals and regular duties on their approved dates.', 'Process owner', 'Open the case by hand. Repeats are recognised.', false),
  ('AI04', 'Evidence check', 'Shows missing papers, differences and expired dates before a decision.', 'The reviewer of that step', 'Compare the papers by hand.', false),
  ('AI05', 'Letters and minutes', 'Prepares sender, reference, dates and instructions of a letter.', 'Document control, chair or signatory', 'Read the letter and register it by hand.', true),
  ('AI06', 'Supplier offers', 'Prepares offer lines and checks the arithmetic.', 'Accountant, then technical and financial approver', 'Enter the offer by hand.', true),
  ('AI07', 'Stock and equipment', 'Prepares delivery notes and equipment tags.', 'Storekeeper and engineer', 'Enter the delivery or tag by hand.', true),
  ('AI08', 'Site evidence', 'Prepares quantities and places from site records.', 'Project manager and reviewer', 'Enter the quantities by hand.', true),
  ('AI09', 'Contract notices', 'Points out possible notices and deadlines in client letters.', 'Contract owner and signatory', 'Read the letter for deadlines at once.', true),
  ('AI10', 'Answers from records', 'Answers questions from the records you may open, with a link to each source.', 'The person who asks', 'Search and open the record.', false),
  ('AI11', 'Report explanations', 'Explains a published report in a few sentences. Every number is compared with the report.', 'Project manager or process owner', 'Read the report. It never waits for an explanation.', true),
  ('AI12', 'Watching the services', 'Finds work that stands still and shows it to a person.', 'IT and process owner', 'Open the list of stopped work every day.', false);

insert into public.ai_configs (service_code, version, instructions, change_note, state, decided_at)
select code, 1, case when code = 'AI11'
  then 'Explain this published report in at most four short sentences for a reader who was not on site. Say what moved, what is late or missing, and what happens next. Use only the figures, dates and names in the report. Do not add up, round or estimate. Do not judge people. Write the same content in plain English and in Amharic. Use digits for every number.'
  else 'Copy the requested fields from the attached document. Give the text exactly as printed, the normalized value, and the page. Dates become YYYY-MM-DD only when the order of day and month and the calendar are certain. Otherwise leave the value empty and state the doubt. Never calculate a missing number, never guess, and never combine two values. If two values in the document contradict each other, copy both as printed and state the doubt.' end,
  'First version', 'approved', now() from public.ai_services;
update public.ai_services s set config_id = c.id from public.ai_configs c where c.service_code = s.code;

insert into public.ai_kinds (code, label, service_code, role_code, class_active, class_proposal, class_company, fields, next_step, next_path, link_types, sort_order) values
  ('offer', 'Supplier offer', 'AI06', 'ACC', 'FILE.A30', 'FILE.P08', 'FILE.C05', '[{"key":"supplier","label":"Supplier","kind":"text","required":true},{"key":"factory","label":"Named factory","kind":"text"},{"key":"quote_no","label":"Offer number","kind":"text","required":true},{"key":"issued_on","label":"Date of the offer","kind":"date","required":true},{"key":"expires_on","label":"Valid until","kind":"date"},{"key":"currency","label":"Currency","kind":"currency","required":true},{"key":"tax_basis","label":"Tax, as stated","kind":"text"},{"key":"total","label":"Stated total","kind":"number","required":true},{"key":"model","label":"Model","kind":"text","required":true,"line":true},{"key":"quantity","label":"Quantity","kind":"number","required":true,"line":true},{"key":"unit","label":"Unit","kind":"text","line":true},{"key":"unit_price","label":"Unit price","kind":"number","required":true,"line":true}]', 'Register the offer in its purchase', '/purchasing', '{buy_offer}', 10),
  ('licence', 'Licence, permit or policy', 'AI02', 'PROC', 'FILE.A08', null, 'FILE.C02', '[{"key":"entity_name","label":"Name on the document","kind":"text","required":true},{"key":"instrument_no","label":"Document number","kind":"text","required":true},{"key":"office","label":"Issuing office","kind":"text"},{"key":"effective_date","label":"Valid from","kind":"date"},{"key":"expiry_date","label":"Expiry date","kind":"date","required":true},{"key":"scope","label":"Scope","kind":"text"}]', 'Send the new document for verification in its renewal', '/renewals', '{renewal,renewal_case}', 20),
  ('receipt', 'Filing receipt', 'AI02', 'PROC', 'FILE.A08', null, 'FILE.C02', '[{"key":"office","label":"Office","kind":"text","required":true},{"key":"application_ref","label":"Application number","kind":"text","required":true},{"key":"filed_on","label":"Filed on","kind":"date","required":true},{"key":"required_response","label":"What the office still asks for","kind":"text"}]', 'Record the filing in its renewal', '/renewals', '{renewal,renewal_case}', 30),
  ('letter', 'Letter', 'AI05', 'DOC', 'FILE.A06', 'FILE.P13', 'FILE.C08', '[{"key":"sender","label":"Sender","kind":"text","required":true},{"key":"their_ref","label":"Their reference","kind":"text"},{"key":"letter_date","label":"Date of the letter","kind":"date","required":true},{"key":"subject","label":"Subject","kind":"text","required":true},{"key":"instruction","label":"Instruction, word for word","kind":"text"},{"key":"answer_by","label":"Answer needed by","kind":"date"}]', 'Register the letter', '/office?view=letters', '{office_case}', 40),
  ('notes', 'Meeting notes', 'AI05', 'DOC', 'FILE.A06', 'FILE.P13', 'FILE.C08', '[{"key":"held_on","label":"Date of the meeting","kind":"date","required":true},{"key":"decisions","label":"Decisions","kind":"text"},{"key":"action","label":"Possible action","kind":"text","required":true,"line":true},{"key":"person","label":"Person named","kind":"text","line":true},{"key":"due","label":"Date named","kind":"date","line":true}]', 'Give the suggestions to the chair with the minutes', '/office?view=meetings', '{office_case}', 50),
  ('notice', 'Contract letter with a possible deadline', 'AI09', 'PM', 'FILE.A06', 'FILE.P13', null, '[{"key":"sender","label":"Sender","kind":"text","required":true},{"key":"their_ref","label":"Their reference","kind":"text"},{"key":"letter_date","label":"Date of the letter","kind":"date","required":true},{"key":"quote","label":"The words that matter, word for word","kind":"text","required":true},{"key":"deadline","label":"Possible deadline","kind":"date"}]', 'Record the event in the contract register', '/contracts', '{com_event,com_clock,com_notice}', 60),
  ('delivery', 'Delivery note', 'AI07', 'STORE', 'FILE.A35', null, 'FILE.C06', '[{"key":"supplier","label":"Supplier","kind":"text","required":true},{"key":"note_no","label":"Note number","kind":"text","required":true},{"key":"delivered_on","label":"Delivered on","kind":"date","required":true},{"key":"order_no","label":"Order number","kind":"text"},{"key":"item","label":"Item","kind":"text","required":true,"line":true},{"key":"quantity","label":"Quantity","kind":"number","required":true,"line":true},{"key":"unit","label":"Unit","kind":"text","line":true}]', 'Count the goods and record the receipt', '/stock', '{stock_batch,stock_receipt,stock_supply}', 70),
  ('tag', 'Equipment tag', 'AI07', 'STORE', 'FILE.A35', null, 'FILE.C06', '[{"key":"maker","label":"Maker","kind":"text"},{"key":"model","label":"Model","kind":"text"},{"key":"serial","label":"Serial number","kind":"text","required":true},{"key":"rating","label":"Rating","kind":"text"},{"key":"place","label":"Where it was seen","kind":"text"}]', 'Check the unit in the stock register', '/stock', '{stock_batch,stock_item,stock_receipt,stock_case}', 80),
  ('site', 'Site quantities', 'AI08', 'PM', 'FILE.A39', null, null, '[{"key":"observed_on","label":"Date on site","kind":"date","required":true},{"key":"location","label":"Place","kind":"text","required":true},{"key":"item","label":"Work","kind":"text","required":true,"line":true},{"key":"quantity","label":"Quantity","kind":"number","required":true,"line":true},{"key":"unit","label":"Unit","kind":"text","required":true,"line":true}]', 'Use it in the daily log or an inspection', '/projects', '{log,daily_log,inspection,installation,defect}', 90);

-- ---------------------------------------------------------------------------------------------
-- Helpers
-- ---------------------------------------------------------------------------------------------
create or replace function app.ai_rules()
returns text language sql immutable set search_path = '' as $$ select 'V14-1' $$;
create or replace function app.ai_on(p_service text)
returns boolean language sql stable security definer set search_path = '' as $$ select exists (select 1 from public.ai_services where code = p_service and state = 'running') $$;
create or replace function app.ai_admin(p_person uuid)
returns boolean language sql stable security definer set search_path = '' as $$ select app.person_is_active(p_person) and (app.person_has_role(p_person, 'IT') or app.person_has_role(p_person, 'MGT')) $$;
create or replace function app.ai_owns(p_person uuid, p_service text)
returns boolean language sql stable security definer set search_path = '' as $$ select app.person_is_active(p_person) and exists (select 1 from public.ai_services where code = p_service and p_person in (owner_id, backup_id)) $$;

-- The model may see this record only when the service runs and the confirmed decision names both the service and the class.
create or replace function app.ai_model_for(p_service text, p_class text)
returns uuid language sql stable security definer set search_path = '' as $$
  select v.id from public.ai_providers v join public.ai_services s on s.code = p_service
   where v.state = 'approved' and s.uses_model and s.state = 'running' and p_service = any (v.services) and p_class = any (v.classes)
$$;

create or replace function app.ai_say(n numeric)
returns text language sql immutable set search_path = '' as $$ select case when n is null then '' else rtrim(rtrim(to_char(n, 'FM999,999,999,999,990.9999'), '0'), '.') end $$;
create or replace function app.ai_role(p_role text, p_project uuid, p_document uuid default null)
returns uuid language sql stable security definer set search_path = '' as $$
  select coalesce(case when p_role = 'PM' then (select pm_id from public.projects where id = p_project and app.person_is_active(pm_id) and (p_document is null or app.person_can_read_document(pm_id, p_document))) end,
    (select x from app.people_with_role(p_role, p_project) x where case when p_document is not null then app.person_can_read_document(x, p_document) else p_project is null or app.person_can_read_project(x, p_project) end order by (select count(*) from public.ai_jobs j where j.owner_id = x and j.state in ('received', 'review')), x limit 1))
$$;

-- Working time from a start moment, in the company calendar.
create or replace function app.ai_due()
returns timestamptz language sql stable security definer set search_path = '' as $$ select app.add_working_minutes(null, now(), app.policy_int('assist.review_minutes', 480)) $$;

create or replace function app.can_read_intake(p_person uuid, i public.ai_intakes)
returns boolean language sql stable security definer set search_path = '' as $$
  select app.person_is_active(p_person) and i.id is not null and (p_person in (i.submitted_by, i.owner_id) or app.person_has_role(p_person, 'MGT') or (not i.sensitive and app.person_has_role(p_person, 'DOC')))
$$;
-- Settling a file is document control. Personal, bank and other sensitive papers go to management only.
create or replace function app.may_settle_intake(p_person uuid, i public.ai_intakes)
returns boolean language sql stable security definer set search_path = '' as $$
  select app.person_is_active(p_person) and (app.person_has_role(p_person, 'MGT') or (not i.sensitive and app.person_has_role(p_person, 'DOC')))
$$;
create or replace function app.can_read_job(p_person uuid, j public.ai_jobs)
returns boolean language sql stable security definer set search_path = '' as $$
  select app.person_is_active(p_person) and j.document_id is not null and app.person_can_read_document(p_person, j.document_id)
    and (p_person in (j.owner_id, j.requested_by, j.return_to) or app.person_has_role(p_person, 'MGT') or app.person_has_role(p_person, 'DOC', j.project_id) or app.ai_owns(p_person, j.service_code)
      or exists (select 1 from public.ai_kinds k where k.code = j.kind_code and app.person_has_role(p_person, k.role_code, j.project_id)))
$$;

create or replace function app.ai_note(p_job uuid, p_field uuid, p_person uuid, p_action text, p_old text default null, p_new text default null, p_reason text default null)
returns void language sql security definer set search_path = '' as $$
  insert into public.ai_reviews (job_id, field_id, person_id, action, old_value, new_value, reason) values (p_job, p_field, p_person, p_action, p_old, p_new, nullif(btrim(p_reason), ''))
$$;

-- An intake reviewer opens the file before it is filed.
alter function app.can_read_file(uuid) rename to can_read_file_documents;
create or replace function app.can_read_file(p_file uuid)
returns boolean language sql stable security definer set search_path = '' as $$
  select app.can_read_file_documents(p_file) or exists (select 1 from public.ai_intake_files f join public.ai_intakes i on i.id = f.intake_id join public.document_files d on d.id = f.file_id
     where f.file_id = p_file and d.revision_id is null and d.state <> 'quarantined' and i.state in ('review', 'returned') and app.can_read_intake(app.current_person_id(), i))
$$;

drop policy document_files_read on public.document_files;
create policy document_files_read on public.document_files for select to authenticated using (app.can_read_file(id));

-- ---------------------------------------------------------------------------------------------
-- Running the services: owner, pause, restart, versions, provider decision
-- ---------------------------------------------------------------------------------------------
create or replace function app.ai_service_get(p jsonb)
returns public.ai_services language plpgsql security definer set search_path = '' as $$
declare s public.ai_services;
begin
  select * into s from public.ai_services where code = p ->> 'service' for update; if not found then perform app.fail('not_found', 'This item is unavailable.'); end if; return s;
end $$;

create or replace function app.op_assist_owner(p_actor uuid, p jsonb)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare s public.ai_services := app.ai_service_get(p); v_owner uuid := app.eng_person(app.j_uuid(p, 'owner_id'), 'owner'); v_backup uuid := app.j_uuid(p, 'backup_id');
begin
  if not app.person_has_role(p_actor, 'MGT') then perform app.fail('forbidden', 'Management names the owner of a service.'); end if;
  if v_backup is not null then perform app.eng_person(v_backup, 'backup'); if v_backup = v_owner then perform app.fail('invalid_input', 'The backup must be another person.'); end if; end if;
  update public.ai_services set owner_id = v_owner, backup_id = v_backup where code = s.code;
  perform app.log_event(p_actor, 'AI.OWNER', 'ai_service', s.id, s.code, null, null, null, null, null, jsonb_build_object('owner', app.person_name(v_owner), 'backup', app.person_name(v_backup)));
  perform app.notify(v_owner, 'info', 'You now own an assistance service', s.name, 'ai_service', s.id, s.code, 'owner', 'ai-owner:' || s.code || ':' || v_owner::text || ':' || app.business_date()::text); return jsonb_build_object('service', s.code);
end $$;

create or replace function app.ai_pause(p_actor uuid, s public.ai_services, p_reason text)
returns void language plpgsql security definer set search_path = '' as $$
declare v_who uuid;
begin
  if s.state = 'paused' then return; end if;
  update public.ai_services set state = 'paused', pause_reason = btrim(p_reason), paused_by = p_actor, paused_at = now() where code = s.code;
  -- readings that wait for the model go to their person now, so a pause never hides work
  perform app.ai_to_person(j.id, 'paused') from public.ai_jobs j where j.service_code = s.code and j.state = 'received' and j.purpose = 'read';
  update public.ai_jobs set state = 'withheld', error_kind = 'paused', lease = null, next_try_at = null where service_code = s.code and state = 'received' and purpose = 'explain';
  for v_who in select s.owner_id union select s.backup_id union select x from app.people_with_role('IT') x union select x from app.people_with_role('MGT') x loop
    if v_who is not null and v_who is distinct from p_actor then perform app.notify(v_who, 'alert', 'An assistance service is paused: ' || s.name, s.manual_path, 'ai_service', s.id, s.code, 'pause', 'ai-pause:' || s.code || ':' || extract(epoch from now())::bigint::text || ':' || v_who::text); end if; end loop;
  perform app.log_event(p_actor, 'AI.PAUSE', 'ai_service', s.id, s.code, null, 'running', 'paused', null, p_reason);
end $$;
create or replace function app.op_assist_pause(p_actor uuid, p jsonb)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare s public.ai_services := app.ai_service_get(p);
begin
  perform app.require_fields(p, 'reason'); if not (app.ai_admin(p_actor) or app.ai_owns(p_actor, s.code)) then perform app.fail('forbidden', 'IT, management or the owner of the service can pause it.'); end if;
  if s.state = 'paused' then perform app.fail('invalid_transition', 'This service is already paused.'); end if;
  perform app.ai_pause(p_actor, s, p ->> 'reason'); return jsonb_build_object('service', s.code);
end $$;
-- A restart is a decision by somebody who did not pause it. Stopping is quick, starting again is checked (AD14-06).
create or replace function app.op_assist_restart(p_actor uuid, p jsonb)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare s public.ai_services := app.ai_service_get(p);
begin
  perform app.require_fields(p, 'reason'); if not (app.person_has_role(p_actor, 'MGT') or app.ai_owns(p_actor, s.code)) then perform app.fail('forbidden', 'Management or the owner of the service restarts it.'); end if;
  if s.state <> 'paused' then perform app.fail('invalid_transition', 'This service is running.'); end if; if s.paused_by = p_actor then perform app.fail('authority_conflict', 'Another person must check the correction and restart the service.'); end if;
  update public.ai_services set state = 'running', pause_reason = null, paused_by = null, paused_at = null where code = s.code;
  perform app.log_event(p_actor, 'AI.RESTART', 'ai_service', s.id, s.code, null, 'paused', 'running', null, p ->> 'reason'); return jsonb_build_object('service', s.code);
end $$;

create or replace function app.op_assist_config(p_actor uuid, p jsonb)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare s public.ai_services := app.ai_service_get(p); c public.ai_configs; v_who uuid;
begin
  perform app.require_fields(p, 'instructions', 'change_note'); if not (app.person_has_role(p_actor, 'IT') or app.person_has_role(p_actor, 'DEV') or app.person_has_role(p_actor, 'MGT')) then perform app.fail('forbidden', 'IT prepares a new instruction.'); end if;
  if not s.uses_model then perform app.fail('invalid_input', 'This service follows fixed rules and has no instruction text.'); end if;
  if exists (select 1 from public.ai_configs where service_code = s.code and state = 'proposed') then perform app.fail('policy_hold', 'Another change of this service waits for a decision. Change one thing at a time.'); end if;
  insert into public.ai_configs (service_code, version, instructions, change_note, proposed_by) values (s.code, (select max(version) + 1 from public.ai_configs where service_code = s.code), btrim(p ->> 'instructions'), btrim(p ->> 'change_note'), p_actor) returning * into c;
  for v_who in select s.owner_id where s.owner_id is not null union select x from app.people_with_role('MGT') x where s.owner_id is null loop if v_who <> p_actor then perform app.notify(v_who, 'decision', 'Check a change to an assistance service', s.name, 'ai_service', s.id, s.code, 'config:' || c.id::text, 'ai-config:' || c.id::text || ':' || v_who::text); end if; end loop;
  perform app.log_event(p_actor, 'AI.CONFIG', 'ai_service', s.id, s.code, null, null, 'proposed', c.version, p ->> 'change_note'); return jsonb_build_object('config_id', c.id, 'version', c.version);
end $$;
create or replace function app.op_assist_approve(p_actor uuid, p jsonb)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare c public.ai_configs; v_ok boolean := app.j_bool(p, 'accept');
begin
  select * into c from public.ai_configs where id = app.j_uuid(p, 'config_id') for update; if not found or c.state <> 'proposed' then perform app.fail('not_found', 'This item is unavailable.'); end if;
  if not (app.person_has_role(p_actor, 'MGT') or app.ai_owns(p_actor, c.service_code)) then perform app.fail('forbidden', 'The owner of the service or management decides.'); end if; if c.proposed_by = p_actor then perform app.fail('authority_conflict', 'Another person must check your change.'); end if;
  if not v_ok then perform app.require_fields(p, 'note'); end if;
  update public.ai_configs set state = case when v_ok then 'approved' else 'refused' end, decided_by = p_actor, decided_at = now(), decision_note = app.j_text(p, 'note') where id = c.id;
  if v_ok then update public.ai_services set config_id = c.id where code = c.service_code; end if;
  update public.inbox_items set state = 'resolved', closed_at = now() where hint = 'config:' || c.id::text and state in ('open', 'read');
  perform app.log_event(p_actor, 'AI.CONFIG', 'ai_service', (select id from public.ai_services where code = c.service_code), c.service_code, null, 'proposed', case when v_ok then 'approved' else 'refused' end, c.version, app.j_text(p, 'note')); return jsonb_build_object('config_id', c.id);
end $$;

-- Back to an approved version. Everything the faulty version produced is found and sent back for a check.
create or replace function app.op_assist_rollback(p_actor uuid, p jsonb)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare s public.ai_services := app.ai_service_get(p); o public.ai_configs; c public.ai_configs; j public.ai_jobs; x public.ai_explanations; v_n int := 0;
begin
  perform app.require_fields(p, 'config_id', 'reason'); if not (app.ai_admin(p_actor) or app.ai_owns(p_actor, s.code)) then perform app.fail('forbidden', 'IT, management or the owner of the service returns to an earlier version.'); end if;
  select * into c from public.ai_configs where id = app.j_uuid(p, 'config_id') and service_code = s.code and state = 'approved'; if not found then perform app.fail('invalid_input', 'Choose an approved version.'); end if;
  if c.id = s.config_id then perform app.fail('invalid_transition', 'This version is already in use.'); end if; select * into o from public.ai_configs where id = s.config_id;
  update public.ai_services set config_id = c.id where code = s.code;
  for j in select * from public.ai_jobs where config_id = o.id and mode = 'model' and purpose = 'read' and state <> 'superseded' for update loop
    v_n := v_n + 1; perform app.ai_recheck(p_actor, j, 'Prepared with a version that was withdrawn: ' || btrim(p ->> 'reason')); end loop;
  for x in select e.* from public.ai_explanations e join public.ai_jobs q on q.id = e.job_id where q.config_id = o.id and e.state = 'published' loop v_n := v_n + 1; perform app.ai_withdraw(p_actor, x, p ->> 'reason'); end loop;
  update public.ai_jobs set state = 'withheld', error_kind = 'version', lease = null, next_try_at = null where config_id = o.id and purpose = 'explain' and state = 'received';
  perform app.log_event(p_actor, 'AI.ROLLBACK', 'ai_service', s.id, s.code, null, 'version ' || o.version, 'version ' || c.version, c.version, p ->> 'reason', jsonb_build_object('affected', v_n)); return jsonb_build_object('service', s.code, 'affected', v_n);
end $$;

create or replace function app.op_assist_provider(p_actor uuid, p jsonb)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare v public.ai_providers; v_classes text[]; v_services text[]; v_who uuid; v_doc uuid := app.j_uuid(p, 'document_id');
begin
  perform app.require_fields(p, 'provider', 'model', 'classes', 'services', 'location', 'retention', 'reuse', 'access_roles', 'deletion'); if not app.person_has_role(p_actor, 'IT') then perform app.fail('forbidden', 'IT proposes the provider. Management decides.'); end if;
  select array_agg(distinct x) into v_classes from jsonb_array_elements_text(p -> 'classes') x; select array_agg(distinct x) into v_services from jsonb_array_elements_text(p -> 'services') x;
  if v_classes is null or not v_classes <@ array['TEAM', 'COST', 'LIMITED'] then perform app.fail('invalid_input', 'Choose the permitted data classes.'); end if;
  if v_services is null or exists (select 1 from unnest(v_services) x where not exists (select 1 from public.ai_services where code = x and uses_model)) then perform app.fail('invalid_input', 'Choose services that use a language model.'); end if;
  if v_doc is not null then perform app.stock_evidence(p_actor, v_doc); end if; if exists (select 1 from public.ai_providers where state = 'proposed') then perform app.fail('policy_hold', 'Another proposal waits for a decision.'); end if;
  insert into public.ai_providers (provider, model, classes, services, location, retention, reuse, access_roles, deletion, document_id, proposed_by)
  values (btrim(p ->> 'provider'), btrim(p ->> 'model'), v_classes, v_services, btrim(p ->> 'location'), btrim(p ->> 'retention'), btrim(p ->> 'reuse'), btrim(p ->> 'access_roles'), btrim(p ->> 'deletion'), v_doc, p_actor) returning * into v;
  for v_who in select x from app.people_with_role('MGT') x where x <> p_actor loop perform app.notify(v_who, 'decision', 'Decide if a language model may read company records', v.provider || ', ' || array_to_string(v.classes, ', '), 'ai_provider', v.id, v.provider, 'provider', 'ai-provider:' || v.id::text || ':' || v_who::text); end loop;
  perform app.log_event(p_actor, 'AI.PROVIDER', 'ai_provider', v.id, v.provider, null, null, 'proposed', null, null, to_jsonb(v) - 'id'); return jsonb_build_object('provider_id', v.id);
end $$;
create or replace function app.op_assist_decide(p_actor uuid, p jsonb)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare v public.ai_providers; v_ok boolean := app.j_bool(p, 'accept');
begin
  select * into v from public.ai_providers where id = app.j_uuid(p, 'provider_id') for update; if not found or v.state <> 'proposed' then perform app.fail('not_found', 'This item is unavailable.'); end if;
  if not app.person_has_role(p_actor, 'MGT') then perform app.fail('forbidden', 'Management decides.'); end if; if v.proposed_by = p_actor then perform app.fail('authority_conflict', 'Another manager must decide on your proposal.'); end if; if not v_ok then perform app.require_fields(p, 'note'); end if;
  if v_ok then update public.ai_providers set state = 'ended', ended_at = now() where state = 'approved'; end if;
  update public.ai_providers set state = case when v_ok then 'approved' else 'refused' end, decided_by = p_actor, decided_at = now(), decision_note = app.j_text(p, 'note') where id = v.id;
  perform app.close_inbox('ai_provider', v.id, 'provider'); perform app.log_event(p_actor, 'AI.PROVIDER', 'ai_provider', v.id, v.provider, null, 'proposed', case when v_ok then 'approved' else 'refused' end, null, app.j_text(p, 'note')); return jsonb_build_object('provider_id', v.id);
end $$;
create or replace function app.op_assist_stop(p_actor uuid, p jsonb)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare v public.ai_providers;
begin
  perform app.require_fields(p, 'reason'); if not app.ai_admin(p_actor) then perform app.fail('forbidden', 'IT or management ends the use of the model.'); end if;
  update public.ai_providers set state = 'ended', ended_at = now() where state = 'approved' returning * into v; if v.id is null then perform app.fail('invalid_transition', 'No language model is in use.'); end if;
  perform app.ai_to_person(j.id, 'provider') from public.ai_jobs j where j.state = 'received' and j.purpose = 'read'; update public.ai_jobs set state = 'withheld', error_kind = 'provider', lease = null, next_try_at = null where state = 'received' and purpose = 'explain';
  perform app.log_event(p_actor, 'AI.PROVIDER', 'ai_provider', v.id, v.provider, null, 'approved', 'ended', null, p ->> 'reason'); return jsonb_build_object('provider_id', v.id);
end $$;
