-- Volume 11, part 1: contract records, obligations, events, changes, claims, certificates and security.
--
-- One event keeps one permanent number. Notice, change, time and money are separate branches with their
-- own owner, decision and balance. A measured change, permission to work, an agreed price, a certified
-- amount and collected cash are different facts. Nothing here is accepted because nobody answered.

-- ---------------------------------------------------------------------------------------------
-- Contracts, representatives, priced lines
-- ---------------------------------------------------------------------------------------------
create table public.com_contracts (
  id             uuid primary key default gen_random_uuid(),
  ref            text not null unique,
  project_id     uuid not null references public.projects(id),
  kind           text not null check (kind in ('client', 'subcontract', 'supplier')),
  agreement_id   uuid references public.project_agreements(id),  -- the agreement that started the project
  title          text not null,
  counterparty   text not null,
  number         text not null,
  signed_on      date not null,
  effective_on   date not null,
  currency       text not null check (currency ~ '^[A-Z]{3}$'),
  tax_basis      text not null check (tax_basis in ('included', 'excluded')),
  original_value numeric(18, 2) not null check (original_value >= 0),
  lines_note     text,                                       -- why the priced lines do not add up to the signed amount
  completion_on  date,                                       -- as signed. Never overwritten.
  precedence     text,                                       -- order of the contract papers, as written in the contract
  unclear        text,                                       -- terms that still need a decision
  document_id    uuid not null references public.documents(id),
  revision_id    uuid not null references public.document_revisions(id),
  state          text not null default 'draft' check (state in ('draft', 'review', 'returned', 'verified', 'closed')),
  decision_note  text,
  version        int not null default 1,
  created_by     uuid not null references public.people(id),
  verified_at    timestamptz,
  closed_at      timestamptz,
  created_at     timestamptz not null default now(),
  updated_at     timestamptz not null default now(),
  constraint com_contracts_client_ck check (kind = 'client' or agreement_id is null)
);
create index com_contracts_project_idx on public.com_contracts (project_id);
create unique index com_contracts_number_key on public.com_contracts (project_id, kind, lower(btrim(number)));
create trigger com_contracts_touch before update on public.com_contracts for each row execute function app.touch_updated_at();

-- Who may act for the other party, and in what. Measuring is not approving a price.
create table public.com_mandates (
  id           uuid primary key default gen_random_uuid(),
  contract_id  uuid not null references public.com_contracts(id),
  organization text not null,
  name         text not null,
  position     text,
  may          text[] not null check (cardinality(may) > 0 and may <@ array['instruct', 'measure', 'price', 'time', 'certify', 'sign']),
  value_limit  numeric(18, 2) check (value_limit > 0),       -- in the contract currency
  scope_limit  text,
  valid_from   date not null,
  valid_until  date,
  document_id  uuid not null references public.documents(id),
  state        text not null default 'recorded' check (state in ('recorded', 'verified', 'refused', 'ended')),
  note         text,
  created_by   uuid not null references public.people(id),
  checked_by   uuid references public.people(id),
  checked_at   timestamptz,
  created_at   timestamptz not null default now(),
  constraint com_mandates_dates_ck check (valid_until is null or valid_until >= valid_from),
  constraint com_mandates_checker_ck check (checked_by is null or checked_by <> created_by)
);
create index com_mandates_contract_idx on public.com_mandates (contract_id);

create table public.com_lines (
  id           uuid primary key default gen_random_uuid(),
  contract_id  uuid not null references public.com_contracts(id),
  code         text not null,
  description  text not null,
  location     text,
  package_id   uuid references public.work_packages(id),
  unit         text not null,
  quantity     numeric(18, 4) not null check (quantity >= 0), -- as signed. Later changes are postings.
  rate         numeric(18, 4),
  amount       numeric(18, 2) not null default 0,
  provisional  boolean not null default false,
  replaces_id  uuid references public.com_lines(id),
  added_by     uuid,                                         -- the change that created this line
  created_at   timestamptz not null default now()
);
create unique index com_lines_code_key on public.com_lines (contract_id, lower(btrim(code)));

-- Every effective change of quantity, amount or days. Added once for each decision, never edited.
create table public.com_postings (
  id          bigint generated always as identity primary key,
  contract_id uuid not null references public.com_contracts(id),
  line_id     uuid references public.com_lines(id),
  quantity    numeric(18, 4) not null default 0,
  amount      numeric(18, 2) not null default 0,
  days        int not null default 0,
  event_id    uuid,
  origin_id   uuid,                                          -- the variation or claim
  source_type text not null,
  source_id   uuid not null,
  part        text not null default '',
  reason      text not null,
  actor_id    uuid not null references public.people(id),
  posted_at   timestamptz not null default now(),
  unique (source_type, source_id, part)
);
create index com_postings_contract_idx on public.com_postings (contract_id);
create index com_postings_line_idx on public.com_postings (line_id) where line_id is not null;
create trigger com_postings_immutable before update or delete on public.com_postings for each row execute function app.block_mutation();

create table public.com_amendments (
  id           uuid primary key default gen_random_uuid(),
  ref          text not null unique,
  contract_id  uuid not null references public.com_contracts(id),
  number       text not null,
  signed_on    date not null,
  effective_on date not null,
  changes      text not null,
  value_change numeric(18, 2) not null default 0,            -- only what no change or claim has added already
  days_change  int not null default 0,
  document_id  uuid not null references public.documents(id),
  state        text not null default 'review' check (state in ('review', 'effective', 'refused')),
  created_by   uuid not null references public.people(id),
  created_at   timestamptz not null default now()
);
create unique index com_amendments_number_key on public.com_amendments (contract_id, lower(btrim(number))) where state <> 'refused';

-- ---------------------------------------------------------------------------------------------
-- Obligations and deadlines
-- ---------------------------------------------------------------------------------------------
create table public.com_terms (
  id             uuid primary key default gen_random_uuid(),
  ref            text not null,
  contract_id    uuid not null references public.com_contracts(id),
  kind           text not null check (kind in ('notice', 'deliverable', 'payment', 'review', 'security', 'other')),
  title          text not null,
  party          text not null check (party in ('us', 'them')),
  clause         text not null,
  page           text,
  language       text,
  source_text    text not null,
  meaning        text not null,
  domain         text not null check (domain in ('technical', 'financial', 'both')),
  owner_id       uuid not null references public.people(id), -- our employee, also when the other party must act
  backup_id      uuid references public.people(id),
  trigger_event  text not null,                              -- what starts the time: occurrence, awareness, receipt
  interval_value int check (interval_value between 0 and 3650),
  interval_unit  text check (interval_unit in ('calendar_days', 'working_days', 'weeks', 'months', 'hours')),
  include_first  boolean not null default false,
  cutoff         time,
  time_zone      text not null default 'Africa/Addis_Ababa',
  calendar_name  text,
  rest_days      int[] not null default '{}' check (rest_days <@ array[1, 2, 3, 4, 5, 6, 7]),
  holidays       date[] not null default '{}',
  adjustment     text not null default 'none' check (adjustment in ('none', 'next_working', 'previous_working')),
  lead_days      int not null default 1 check (lead_days between 0 and 365),
  required_content text,
  channel        text,
  address        text,
  copies         text,
  proof          text not null default 'delivery' check (proof in ('dispatch', 'delivery', 'acknowledgment')),
  replaces_id    uuid references public.com_terms(id),
  state          text not null default 'review' check (state in ('review', 'returned', 'verified', 'replaced')),
  decision_note  text,
  version        int not null default 1,
  created_by     uuid not null references public.people(id),
  created_at     timestamptz not null default now(),
  unique (ref, version),
  constraint com_terms_interval_ck check ((interval_value is null) = (interval_unit is null)),
  constraint com_terms_backup_ck check (backup_id is null or backup_id <> owner_id),
  -- a deadline needs explicit inputs. Office hours are never used for it.
  constraint com_terms_cutoff_ck check (interval_unit is null or interval_unit = 'hours' or cutoff is not null),
  constraint com_terms_calendar_ck check (calendar_name is not null or (coalesce(interval_unit, '') <> 'working_days' and adjustment = 'none'))
);
create index com_terms_contract_idx on public.com_terms (contract_id, state);

create table public.com_clocks (
  id          uuid primary key default gen_random_uuid(),
  ref         text not null unique,
  contract_id uuid not null references public.com_contracts(id),
  term_id     uuid not null references public.com_terms(id),
  event_id    uuid,
  owner_id    uuid not null references public.people(id),
  backup_id   uuid references public.people(id),
  state       text not null default 'unverified' check (state in ('unverified', 'running', 'done', 'ended')),
  trigger_id  uuid,
  basis       text,                                          -- why this trigger applies
  earliest_at timestamptz,                                   -- the first plausible deadline while it is unverified
  due_at      timestamptz,
  steps       jsonb not null default '[]'::jsonb,
  earlier     jsonb not null default '[]'::jsonb,            -- former calculations, never removed
  recheck     text,                                          -- an amendment touched the rule
  verified_by uuid references public.people(id),
  verified_at timestamptz,
  done_at     timestamptz,
  done_note   text,
  document_id uuid references public.documents(id),
  created_by  uuid not null references public.people(id),
  created_at  timestamptz not null default now(),
  updated_at  timestamptz not null default now()
);
create index com_clocks_contract_idx on public.com_clocks (contract_id);
create index com_clocks_open_idx on public.com_clocks (coalesce(due_at, earliest_at)) where state in ('unverified', 'running');
create index com_clocks_event_idx on public.com_clocks (event_id) where event_id is not null;
create trigger com_clocks_touch before update on public.com_clocks for each row execute function app.touch_updated_at();

create table public.com_triggers (
  id          uuid primary key default gen_random_uuid(),
  clock_id    uuid not null references public.com_clocks(id),
  at          timestamptz not null,
  basis       text not null,
  document_id uuid references public.documents(id),
  recorded_by uuid not null references public.people(id),
  recorded_at timestamptz not null default now()
);
create index com_triggers_clock_idx on public.com_triggers (clock_id);
alter table public.com_clocks add constraint com_clocks_trigger_fk foreign key (trigger_id) references public.com_triggers(id);

-- ---------------------------------------------------------------------------------------------
-- Events (E06) and their branches
-- ---------------------------------------------------------------------------------------------
create table public.com_events (
  id             uuid primary key default gen_random_uuid(),
  ref            text not null unique,
  project_id     uuid not null references public.projects(id),
  contract_id    uuid references public.com_contracts(id),
  title          text not null,
  request        text not null,                              -- exactly what was said, written or seen
  language       text,
  person         text not null,                              -- who said it
  organization   text,
  channel        text not null check (channel in ('spoken', 'phone', 'message', 'email', 'letter', 'drawing', 'meeting', 'observed')),
  observers      text,
  location       text not null,
  happened_at    timestamptz not null,
  noticed_at     timestamptz not null,
  device_at      timestamptz,                                -- the clock of the phone
  offline        boolean not null default false,
  fallback       text,                                       -- what was done while there was no connection
  logged_by      uuid not null references public.people(id),
  logged_at      timestamptz not null default now(),
  package_id     uuid references public.work_packages(id),
  line_id        uuid references public.com_lines(id),
  drawing        text,
  under_way      boolean not null default false,             -- the affected work is going on
  urgent         text,
  time_effect    text not null default 'unknown' check (time_effect in ('yes', 'no', 'unknown')),
  cost_effect    text not null default 'unknown' check (cost_effect in ('yes', 'no', 'unknown')),
  tags           text[] not null default '{}' check (tags <@ array['change', 'clarification', 'defect', 'delay', 'disruption', 'access', 'other']),
  instruction    text not null default 'unconfirmed' check (instruction in ('unconfirmed', 'requested', 'verified', 'none')),
  mandate_id     uuid references public.com_mandates(id),
  owner_id       uuid references public.people(id),
  duplicate_of   uuid references public.com_events(id),
  disputed       text,
  state          text not null default 'new' check (state in ('new', 'open', 'closed', 'duplicate')),
  close_note     text,
  closed_at      timestamptz,
  updated_at     timestamptz not null default now(),
  constraint com_events_duplicate_ck check ((state = 'duplicate') = (duplicate_of is not null) and duplicate_of is distinct from id)
);
create index com_events_project_idx on public.com_events (project_id, state);
create index com_events_contract_idx on public.com_events (contract_id) where contract_id is not null;
create trigger com_events_touch before update on public.com_events for each row execute function app.touch_updated_at();
alter table public.com_clocks add constraint com_clocks_event_fk foreign key (event_id) references public.com_events(id);
alter table public.com_postings add constraint com_postings_event_fk foreign key (event_id) references public.com_events(id);

-- Later facts are added beside the first record. Nothing is rewritten.
create table public.com_notes (
  id          uuid primary key default gen_random_uuid(),
  event_id    uuid not null references public.com_events(id),
  kind        text not null check (kind in ('fact', 'confirmation', 'correction', 'evidence')),
  happened_at timestamptz not null,
  source      text not null,
  body        text not null,
  document_id uuid references public.documents(id),
  author_id   uuid not null references public.people(id),
  entered_at  timestamptz not null default now()
);
create index com_notes_event_idx on public.com_notes (event_id, happened_at);
create trigger com_notes_immutable before update or delete on public.com_notes for each row execute function app.block_mutation();

create table public.com_branches (
  id            uuid primary key default gen_random_uuid(),
  event_id      uuid not null references public.com_events(id),
  kind          text not null check (kind in ('clarification', 'notice', 'variation', 'time', 'cost', 'supplier')),
  owner_id      uuid not null references public.people(id),
  next_step     text not null,
  next_check_on date not null,
  state         text not null default 'open' check (state in ('open', 'closed')),
  outcome       text,
  closed_by     uuid references public.people(id),
  closed_at     timestamptz,
  created_by    uuid not null references public.people(id),
  created_at    timestamptz not null default now(),
  unique (event_id, kind)
);
create index com_branches_owner_idx on public.com_branches (owner_id) where state = 'open';

-- ---------------------------------------------------------------------------------------------
-- Notices, recipients and proof of service
-- ---------------------------------------------------------------------------------------------
create table public.com_notices (
  id            uuid primary key default gen_random_uuid(),
  ref           text not null unique,
  contract_id   uuid not null references public.com_contracts(id),
  event_id      uuid references public.com_events(id),
  clock_id      uuid references public.com_clocks(id),
  kind          text not null check (kind in ('first', 'particulars', 'update', 'response', 'objection', 'final', 'confirmation')),
  title         text not null,
  facts         text not null,
  unknown       text,                                        -- what is not known yet
  revision      int not null default 1,
  document_id   uuid references public.documents(id),
  revision_id   uuid references public.document_revisions(id),
  state         text not null default 'draft' check (state in ('draft', 'review', 'returned', 'signed', 'served', 'cancelled')),
  decision_note text,
  signed_by     uuid references public.people(id),
  signed_at     timestamptz,
  served_at     timestamptz,
  created_by    uuid not null references public.people(id),
  created_at    timestamptz not null default now(),
  updated_at    timestamptz not null default now()
);
create index com_notices_contract_idx on public.com_notices (contract_id);
create index com_notices_event_idx on public.com_notices (event_id) where event_id is not null;
create index com_notices_clock_idx on public.com_notices (clock_id) where clock_id is not null;
create trigger com_notices_touch before update on public.com_notices for each row execute function app.touch_updated_at();

create table public.com_recipients (
  id          uuid primary key default gen_random_uuid(),
  notice_id   uuid references public.com_notices(id),
  offer_id    uuid,
  name        text not null,
  address     text not null,
  channel     text not null,
  required    boolean not null default true,
  proof       text not null default 'delivery' check (proof in ('dispatch', 'delivery', 'acknowledgment')),
  verified_by uuid references public.people(id),
  verified_at timestamptz,
  proved_at   timestamptz,                                   -- the time the evidence shows
  check_note  text,
  constraint com_recipients_for_ck check (num_nonnulls(notice_id, offer_id) = 1)
);
create index com_recipients_notice_idx on public.com_recipients (notice_id) where notice_id is not null;
create index com_recipients_offer_idx on public.com_recipients (offer_id) where offer_id is not null;

-- Every attempt is kept, also the ones that failed.
create table public.com_dispatches (
  id              uuid primary key default gen_random_uuid(),
  recipient_id    uuid not null references public.com_recipients(id),
  channel         text not null,
  reference       text not null,
  sent_at         timestamptz not null,
  failed          boolean not null default false,
  note            text,
  document_id     uuid references public.documents(id),
  delivered_at    timestamptz,
  acknowledged_at timestamptz,
  proof_document_id uuid references public.documents(id),
  sent_by         uuid not null references public.people(id),
  recorded_at     timestamptz not null default now(),
  constraint com_dispatches_times_ck check ((delivered_at is null or delivered_at >= sent_at) and (acknowledged_at is null or acknowledged_at >= sent_at))
);
create index com_dispatches_recipient_idx on public.com_dispatches (recipient_id);

-- ---------------------------------------------------------------------------------------------
-- Changed work: measurement, valuation, concession
-- ---------------------------------------------------------------------------------------------
create table public.com_variations (
  id          uuid primary key default gen_random_uuid(),
  ref         text not null unique,
  event_id    uuid not null unique references public.com_events(id),
  branch_id   uuid not null references public.com_branches(id),
  contract_id uuid not null references public.com_contracts(id),
  title       text not null,
  scope       text not null,
  created_by  uuid not null references public.people(id),
  created_at  timestamptz not null default now()
);
create index com_variations_contract_idx on public.com_variations (contract_id);

create table public.com_measures (
  id           uuid primary key default gen_random_uuid(),
  variation_id uuid not null references public.com_variations(id),
  revision     int not null,
  method       text not null,
  measured_on  date not null,
  participants text not null,
  exceptions   text,
  document_id  uuid not null references public.documents(id),
  revision_id  uuid not null references public.document_revisions(id),
  state        text not null default 'review' check (state in ('review', 'returned', 'checked', 'replaced')),
  decision_note text,
  created_by   uuid not null references public.people(id),
  created_at   timestamptz not null default now(),
  decided_at   timestamptz,
  unique (variation_id, revision)
);

create table public.com_measure_lines (
  id          uuid primary key default gen_random_uuid(),
  measure_id  uuid not null references public.com_measures(id),
  key         text not null,                                 -- the contract line, or the code of a new item
  line_id     uuid references public.com_lines(id),
  code        text not null,
  description text not null,
  unit        text not null,
  location    text,
  replaces_id uuid references public.com_lines(id),
  signed_quantity numeric(18, 4) not null default 0,
  earlier_quantity numeric(18, 4) not null default 0,        -- approved before this change
  quantity    numeric(18, 4) not null check (quantity >= 0), -- needed in all, as measured
  requested_quantity numeric(18, 4),
  joint_quantity numeric(18, 4),                             -- recorded together with the other party
  difference  numeric(18, 4) generated always as (quantity - signed_quantity - earlier_quantity) stored,
  note        text,
  unique (measure_id, key)
);

create table public.com_values (
  id            uuid primary key default gen_random_uuid(),
  variation_id  uuid not null references public.com_variations(id),
  measure_id    uuid not null references public.com_measures(id),
  revision      int not null,
  currency      text not null,
  tax_basis     text not null,
  additions     numeric(18, 2) not null default 0,
  omissions     numeric(18, 2) not null default 0,           -- shown as a positive amount
  open_lines    int not null default 0,                      -- lines whose rate is not known. Unknown is not zero.
  effective_on  date not null,
  document_id   uuid references public.documents(id),
  est_cost      numeric(18, 2),
  est_note      text,
  est_by        uuid references public.people(id),
  state         text not null check (state in ('open', 'review', 'returned', 'approved', 'replaced')),
  decision_note text,
  created_by    uuid not null references public.people(id),
  created_at    timestamptz not null default now(),
  decided_at    timestamptz,
  unique (variation_id, revision)
);

create table public.com_value_lines (
  id              uuid primary key default gen_random_uuid(),
  value_id        uuid not null references public.com_values(id),
  measure_line_id uuid not null references public.com_measure_lines(id),
  basis           text not null check (basis in ('existing', 'comparable', 'new', 'resource', 'unresolved')),
  source_line_id  uuid references public.com_lines(id),
  base_rate       numeric(18, 4),
  adjustment      numeric(18, 4) not null default 0,
  rate            numeric(18, 4),
  amount          numeric(18, 2),
  parts           jsonb not null default '[]'::jsonb,        -- [{group, what, quantity, unit_cost}] for one unit
  source          text not null,
  provisional     boolean not null default false,
  owner_id        uuid references public.people(id),         -- who finds the missing rate
  unique (value_id, measure_line_id)
);

create table public.com_concessions (
  id          uuid primary key default gen_random_uuid(),
  ref         text not null unique,
  value_id    uuid not null references public.com_values(id),
  kind        text not null check (kind in ('percent', 'fixed')),
  percent     numeric(9, 4) check (percent > 0 and percent <= 100),
  base        numeric(18, 2) not null check (base > 0),
  amount      numeric(18, 2) not null check (amount > 0),
  rationale   text not null,
  conditions  text,
  expires_on  date not null,
  partial_ok  boolean not null default false,                -- it also holds if the client accepts a part
  disclose    boolean not null default true,                 -- the client sees the full value and the concession
  below_cost  boolean not null default false,
  state       text not null default 'review' check (state in ('review', 'approved', 'refused', 'replaced')),
  created_by  uuid not null references public.people(id),
  created_at  timestamptz not null default now(),
  decided_at  timestamptz,
  constraint com_concessions_kind_ck check ((kind = 'percent') = (percent is not null)),
  constraint com_concessions_amount_ck check (amount <= base)
);
create index com_concessions_value_idx on public.com_concessions (value_id);
create table public.com_concession_lines (
  concession_id uuid not null references public.com_concessions(id),
  value_line_id uuid not null references public.com_value_lines(id),
  amount        numeric(18, 2) not null check (amount >= 0),
  primary key (concession_id, value_line_id)
);

-- ---------------------------------------------------------------------------------------------
-- Time and cost claims
-- ---------------------------------------------------------------------------------------------
create table public.com_claims (
  id          uuid primary key default gen_random_uuid(),
  ref         text not null unique,
  event_id    uuid not null references public.com_events(id),
  branch_id   uuid references public.com_branches(id),
  contract_id uuid not null references public.com_contracts(id),
  kind        text not null check (kind in ('time', 'cost', 'against')),   -- against: asked from us
  title       text not null,
  clause      text,
  -- demands of the other party. A forecast exposure is never taken off a receivable.
  demanded    numeric(18, 2),
  demanded_days int,
  assessed    numeric(18, 2),
  assessment  text,
  document_id uuid references public.documents(id),
  state       text not null default 'open' check (state in ('open', 'closed')),
  outcome     text,
  created_by  uuid not null references public.people(id),
  created_at  timestamptz not null default now()
);
create unique index com_claims_one_kind on public.com_claims (event_id, kind) where kind <> 'against';
create index com_claims_contract_idx on public.com_claims (contract_id);

create table public.com_assessments (
  id             uuid primary key default gen_random_uuid(),
  claim_id       uuid not null references public.com_claims(id),
  no             int not null,
  cutoff_on      date not null,
  schedule       text not null,                              -- the approved programme and its revision
  milestone      text not null,
  activity_id    uuid references public.activities(id),
  from_on        date not null,
  to_on          date not null,
  cause          text not null,
  local_days     int not null check (local_days >= 0),
  allowance_days int not null default 0 check (allowance_days >= 0),
  recovered_days int not null default 0 check (recovered_days >= 0),
  impact_days    int generated always as (greatest(local_days - allowance_days - recovered_days, 0)) stored,
  requested_days int not null check (requested_days > 0),    -- in all, not since the last update
  day_unit       text not null check (day_unit in ('calendar', 'working')),
  method         text not null,
  mitigation     text,
  overlap_note   text,
  difference_note text,
  document_id    uuid not null references public.documents(id),
  created_by     uuid not null references public.people(id),
  created_at     timestamptz not null default now(),
  unique (claim_id, no),
  constraint com_assessments_dates_ck check (to_on >= from_on)
);

-- One supported cost. Its parts may be recovered once only.
create table public.com_sources (
  id          uuid primary key default gen_random_uuid(),
  ref         text not null unique,
  project_id  uuid not null references public.projects(id),
  cost_group  text not null check (cost_group in ('labor', 'equipment', 'materials', 'overhead', 'acceleration', 'subcontract', 'other')),
  what        text not null,
  record_no   text not null,                                 -- the number of the invoice, time sheet or issue
  supplier    text,
  from_on     date not null,
  to_on       date not null,
  quantity    numeric(18, 4),
  unit        text,
  stage       text not null check (stage in ('actual', 'forecast')),
  amount      numeric(18, 2) not null check (amount > 0),
  currency    text not null check (currency ~ '^[A-Z]{3}$'),
  reduced     numeric(18, 2) not null default 0 check (reduced >= 0),   -- later supplier credits
  reduce_note text,
  document_id uuid not null references public.documents(id),
  created_by  uuid not null references public.people(id),
  created_at  timestamptz not null default now(),
  constraint com_sources_reduced_ck check (reduced <= amount),
  constraint com_sources_dates_ck check (to_on >= from_on)
);
create index com_sources_project_idx on public.com_sources (project_id);
create unique index com_sources_record_key on public.com_sources (project_id, lower(btrim(record_no)), lower(btrim(what)));

create table public.com_allocations (
  id           uuid primary key default gen_random_uuid(),
  source_id    uuid not null references public.com_sources(id),
  variation_id uuid references public.com_variations(id),
  claim_id     uuid references public.com_claims(id),
  amount       numeric(18, 2) not null check (amount > 0),
  note         text,
  released_at  timestamptz,
  created_by   uuid not null references public.people(id),
  created_at   timestamptz not null default now(),
  constraint com_allocations_for_ck check (num_nonnulls(variation_id, claim_id) = 1)
);
create unique index com_allocations_live on public.com_allocations (source_id, coalesce(variation_id, claim_id)) where released_at is null;

create table public.com_cost_lines (
  id        uuid primary key default gen_random_uuid(),
  claim_id  uuid not null references public.com_claims(id),
  source_id uuid not null references public.com_sources(id),
  amount    numeric(18, 2) not null check (amount > 0),      -- gross, before duplicates are taken out
  basis     text not null,
  unique (claim_id, source_id)
);

-- ---------------------------------------------------------------------------------------------
-- What was sent to the client, and each answer
-- ---------------------------------------------------------------------------------------------
create table public.com_offers (
  id            uuid primary key default gen_random_uuid(),
  ref           text not null unique,
  contract_id   uuid not null references public.com_contracts(id),
  event_id      uuid not null references public.com_events(id),
  variation_id  uuid references public.com_variations(id),
  claim_id      uuid references public.com_claims(id),
  revision      int not null,
  unit          text not null check (unit in ('money', 'days')),
  value_id      uuid references public.com_values(id),
  concession_id uuid references public.com_concessions(id),
  assessment_id uuid references public.com_assessments(id),
  currency      text,
  full_amount   numeric(18, 2) not null default 0,           -- before the concession
  concession    numeric(18, 2) not null default 0,
  offered       numeric(18, 2) not null,
  tax_percent   numeric(9, 4) check (tax_percent >= 0),
  valid_until   date,
  respond_by    date not null,
  owner_id      uuid not null references public.people(id),  -- follows the answer
  document_id   uuid not null references public.documents(id),
  revision_id   uuid not null references public.document_revisions(id),
  contents      text not null,                               -- the fixed list of what the package holds
  state         text not null default 'review' check (state in ('review', 'returned', 'signing', 'signed', 'sent', 'answered', 'superseded', 'cancelled')),
  decision_note text,
  sent_at       timestamptz,
  created_by    uuid not null references public.people(id),
  created_at    timestamptz not null default now(),
  constraint com_offers_for_ck check (num_nonnulls(variation_id, claim_id) = 1)
);
create unique index com_offers_revision_key on public.com_offers (coalesce(variation_id, claim_id), revision);
create index com_offers_contract_idx on public.com_offers (contract_id);
alter table public.com_recipients add constraint com_recipients_offer_fk foreign key (offer_id) references public.com_offers(id);

create table public.com_offer_lines (
  id              uuid primary key default gen_random_uuid(),
  offer_id        uuid not null references public.com_offers(id),
  no              int not null,
  key             text not null,
  label           text not null,
  measure_line_id uuid references public.com_measure_lines(id),
  source_id       uuid references public.com_sources(id),
  quantity        numeric(18, 4),
  full_amount     numeric(18, 2) not null default 0,
  concession      numeric(18, 2) not null default 0,
  offered         numeric(18, 2) not null,                   -- money, or days
  accepted        numeric(18, 2) not null default 0,
  rejected        numeric(18, 2) not null default 0,
  withdrawn       numeric(18, 2) not null default 0,
  accepted_quantity numeric(18, 4) not null default 0,
  contested       boolean not null default false,            -- we do not agree with the rejected part
  unique (offer_id, key),
  -- accepted, rejected, withdrawn and undecided always add up to what was offered
  constraint com_offer_lines_balance_ck check (accepted * sign(offered) >= 0 and rejected * sign(offered) >= 0 and withdrawn * sign(offered) >= 0 and abs(accepted + rejected + withdrawn) <= abs(offered))
);

create table public.com_replies (
  id          uuid primary key default gen_random_uuid(),
  ref         text not null unique,
  offer_id    uuid not null references public.com_offers(id),
  kind        text not null check (kind in ('question', 'measurement', 'counteroffer', 'decision', 'withdrawal')),
  reference   text not null,
  received_at timestamptz not null,
  mandate_id  uuid references public.com_mandates(id),
  summary     text not null,
  conditions  text,
  document_id uuid not null references public.documents(id),
  state       text not null default 'recorded' check (state in ('recorded', 'review', 'applied', 'returned')),
  decision_note text,
  created_by  uuid not null references public.people(id),
  created_at  timestamptz not null default now()
);
create unique index com_replies_reference_key on public.com_replies (offer_id, lower(btrim(reference))) where state <> 'returned';
create table public.com_reply_lines (
  reply_id      uuid not null references public.com_replies(id),
  offer_line_id uuid not null references public.com_offer_lines(id),
  accepted      numeric(18, 2) not null default 0,
  rejected      numeric(18, 2) not null default 0,
  withdrawn     numeric(18, 2) not null default 0,
  quantity      numeric(18, 4),
  contested     boolean not null default false,
  primary key (reply_id, offer_line_id)
);

-- ---------------------------------------------------------------------------------------------
-- Permission to do changed work
-- ---------------------------------------------------------------------------------------------
create table public.com_permits (
  id           uuid primary key default gen_random_uuid(),
  ref          text not null unique,
  variation_id uuid not null references public.com_variations(id),
  route        text not null check (route in ('agreed', 'price_open')),
  package_id   uuid not null references public.work_packages(id),
  location     text not null,
  scope        text not null,
  budget_id    uuid not null references public.buy_budgets(id),
  ceiling      numeric(18, 2) not null check (ceiling > 0),
  currency     text not null,
  expires_on   date not null,
  owner_id     uuid not null references public.people(id),
  risk         text,
  document_id  uuid references public.documents(id),
  state        text not null default 'review' check (state in ('review', 'active', 'refused', 'ended')),
  end_note     text,
  created_by   uuid not null references public.people(id),
  created_at   timestamptz not null default now()
);
create index com_permits_variation_idx on public.com_permits (variation_id);
create table public.com_permit_lines (
  permit_id uuid not null references public.com_permits(id),
  key       text not null,
  primary key (permit_id, key)
);

-- ---------------------------------------------------------------------------------------------
-- Applications, certificates and receipts
-- ---------------------------------------------------------------------------------------------
create table public.com_certs (
  id              uuid primary key default gen_random_uuid(),
  ref             text not null unique,
  contract_id     uuid not null references public.com_contracts(id),
  no              int not null,
  kind            text not null check (kind in ('advance', 'interim', 'final', 'retention', 'reimbursement')),
  period          text not null,
  basis           text not null,
  not_included    text,                                      -- disputed or unapproved work, shown apart
  applied_total   numeric(18, 2) not null,                   -- cumulative for interim and final
  prior_applied   numeric(18, 2) not null default 0,
  document_id     uuid not null references public.documents(id),
  applied_on      date,
  applied_ref     text,
  certified_total numeric(18, 2),
  prior_certified numeric(18, 2),
  recovery        numeric(18, 2) not null default 0 check (recovery >= 0),     -- of the advance
  retention       numeric(18, 2) not null default 0 check (retention >= 0),
  deductions      jsonb not null default '[]'::jsonb,        -- [{what, amount}]
  deducted        numeric(18, 2) not null default 0 check (deducted >= 0),
  tax_amount      numeric(18, 2) not null default 0 check (tax_amount >= 0),
  net             numeric(18, 2),                            -- current gross less recovery, retention and deductions
  certificate_no  text,
  certified_on    date,
  mandate_id      uuid references public.com_mandates(id),
  certificate_document_id uuid references public.documents(id),
  invoice_no      text,
  invoiced_on     date,
  due_on          date,
  due_basis       text,
  invoice_document_id uuid references public.documents(id),
  state           text not null default 'review' check (state in ('review', 'returned', 'ready', 'applied', 'checking', 'certified', 'cancelled')),
  decision_note   text,
  created_by      uuid not null references public.people(id),
  created_at      timestamptz not null default now(),
  unique (contract_id, no)
);
create unique index com_certs_certificate_key on public.com_certs (contract_id, lower(btrim(certificate_no))) where certificate_no is not null;
create unique index com_certs_invoice_key on public.com_certs (lower(btrim(invoice_no))) where invoice_no is not null;
create table public.com_cert_lines (
  cert_id  uuid not null references public.com_certs(id),
  line_id  uuid not null references public.com_lines(id),
  quantity numeric(18, 4) not null check (quantity >= 0),    -- done in all
  amount   numeric(18, 2) not null,                          -- in all
  prior    numeric(18, 2) not null default 0,
  primary key (cert_id, line_id)
);

create table public.com_receipts (
  id          uuid primary key default gen_random_uuid(),
  ref         text not null unique,
  contract_id uuid not null references public.com_contracts(id),
  amount      numeric(18, 2) not null check (amount > 0),
  currency    text not null,
  received_on date not null,
  bank_ref    text not null,
  payer       text not null,
  document_id uuid not null references public.documents(id),
  state       text not null default 'review' check (state in ('review', 'verified', 'refused', 'reversed')),
  note        text,
  created_by  uuid not null references public.people(id),
  created_at  timestamptz not null default now()
);
create unique index com_receipts_bank_key on public.com_receipts (lower(btrim(bank_ref))) where state <> 'refused';
create index com_receipts_contract_idx on public.com_receipts (contract_id);
create table public.com_shares (
  id         uuid primary key default gen_random_uuid(),
  receipt_id uuid not null references public.com_receipts(id),
  cert_id    uuid not null references public.com_certs(id),
  amount     numeric(18, 2) not null check (amount > 0),
  state      text not null default 'review' check (state in ('review', 'verified', 'refused')),
  created_by uuid not null references public.people(id),
  created_at timestamptz not null default now()
);
create index com_shares_receipt_idx on public.com_shares (receipt_id);
create index com_shares_cert_idx on public.com_shares (cert_id);

-- ---------------------------------------------------------------------------------------------
-- Retention, guarantees, insurance and service duties
-- ---------------------------------------------------------------------------------------------
create table public.com_securities (
  id            uuid primary key default gen_random_uuid(),
  ref           text not null unique,
  contract_id   uuid not null references public.com_contracts(id),
  kind          text not null check (kind in ('retention', 'advance_guarantee', 'performance_guarantee', 'insurance', 'service')),
  title         text not null,
  number        text,
  issuer        text,
  beneficiary   text,
  amount        numeric(18, 2) check (amount > 0),
  currency      text check (currency ~ '^[A-Z]{3}$'),
  effective_on  date,
  expires_on    date,
  condition     text not null,                               -- what releases, reduces or ends it
  due_on        date,
  owner_id      uuid not null references public.people(id),
  renewal_id    uuid references public.renewals(id),         -- one task for one expiry (Volume 09)
  document_id   uuid references public.documents(id),
  review_reason text,                                        -- the project dates moved. The instrument did not.
  state         text not null default 'review' check (state in ('review', 'returned', 'live', 'closing', 'closed')),
  close_kind    text check (close_kind in ('released', 'returned', 'discharged', 'completed', 'called')),
  close_note    text,
  close_document_id uuid references public.documents(id),
  decision_note text,
  created_by    uuid not null references public.people(id),
  created_at    timestamptz not null default now(),
  constraint com_securities_instrument_ck check (kind in ('retention', 'service') or (number is not null and issuer is not null and expires_on is not null))
);
create index com_securities_contract_idx on public.com_securities (contract_id);

-- ---------------------------------------------------------------------------------------------
-- Settlements and the final account
-- ---------------------------------------------------------------------------------------------
create table public.com_settlements (
  id            uuid primary key default gen_random_uuid(),
  ref           text not null unique,
  contract_id   uuid not null references public.com_contracts(id),
  title         text not null,
  included      text not null,
  excluded      text not null,
  payment_terms text not null,
  conditions    text,
  document_id   uuid not null references public.documents(id),
  state         text not null default 'review' check (state in ('review', 'signing', 'signed', 'confirming', 'effective', 'refused')),
  signed_document_id uuid references public.documents(id),
  mandate_id    uuid references public.com_mandates(id),
  decision_note text,
  created_by    uuid not null references public.people(id),
  created_at    timestamptz not null default now()
);
create index com_settlements_contract_idx on public.com_settlements (contract_id);
create table public.com_settlement_lines (
  settlement_id uuid not null references public.com_settlements(id),
  offer_line_id uuid not null references public.com_offer_lines(id),
  accepted      numeric(18, 2) not null,
  primary key (settlement_id, offer_line_id)
);

create table public.com_finals (
  id           uuid primary key default gen_random_uuid(),
  ref          text not null unique,
  contract_id  uuid not null references public.com_contracts(id),
  cutoff_on    date not null,
  figures      jsonb not null,                               -- as reconciled on that day
  note         text not null,
  suppliers    text not null,
  document_id  uuid not null references public.documents(id),
  state        text not null default 'review' check (state in ('review', 'returned', 'approved')),
  decision_note text,
  created_by   uuid not null references public.people(id),
  created_at   timestamptz not null default now()
);
create index com_finals_contract_idx on public.com_finals (contract_id);

-- ---------------------------------------------------------------------------------------------
-- People
-- ---------------------------------------------------------------------------------------------
-- Prices, offers, certificates: the project owner, Finance, accountants, management, independent reviewers, signatories.
create or replace function app.com_money(p_person uuid, p_project uuid)
returns boolean language sql stable security definer set search_path = '' as $$
  select app.buy_money(p_person, p_project) or (app.person_is_active(p_person) and (app.person_has_role(p_person, 'SIGN') or app.person_manages_project(p_person, p_project) or app.person_can_read_commercial(p_person, p_project)))
$$;
-- Expected cost, contribution and the reasons of a concession: Finance, accountants and management only.
create or replace function app.com_inner(p_person uuid, p_project uuid)
returns boolean language sql stable security definer set search_path = '' as $$
  select app.person_is_active(p_person) and (app.is_authority_holder(p_person, 'FIN', p_project) or app.stock_role(p_person, 'ACC', p_project) or app.person_has_role(p_person, 'MGT') or app.person_has_role(p_person, 'AUD') or app.has_access_grant(p_person, 'COST', p_project, null))
$$;
create or replace function app.com_team(p_person uuid, p_project uuid)
returns boolean language sql stable security definer set search_path = '' as $$
  select app.person_is_active(p_person) and (app.person_can_read_project(p_person, p_project) or app.com_money(p_person, p_project) or app.stock_role(p_person, 'DOC', p_project) or app.is_authority_holder(p_person, 'TEC', p_project))
$$;
create or replace function app.com_lead(p_actor uuid, p_project uuid)
returns void language plpgsql stable security definer set search_path = '' as $$
begin if not (app.person_manages_project(p_actor, p_project) or app.person_has_role(p_actor, 'MGT')) then perform app.fail('forbidden', 'The project owner or management does this.'); end if; end $$;
create or replace function app.com_office(p_actor uuid, p_project uuid)
returns void language plpgsql stable security definer set search_path = '' as $$
begin if not (app.person_manages_project(p_actor, p_project) or app.person_has_role(p_actor, 'MGT') or app.stock_role(p_actor, 'DOC', p_project)) then perform app.fail('forbidden', 'The project owner or the document controller does this.'); end if; end $$;
-- Checks a source, a trigger or a proof. Never their own entry.
create or replace function app.com_checker(p_person uuid, p_project uuid)
returns boolean language sql stable security definer set search_path = '' as $$
  select app.stock_role(p_person, 'REV', p_project) or app.is_authority_holder(p_person, 'TEC', p_project) or app.is_authority_holder(p_person, 'FIN', p_project)
$$;
create or replace function app.com_person(p_id uuid, p_what text)
returns uuid language plpgsql stable security definer set search_path = '' as $$
begin if p_id is null or not app.person_is_active(p_id) or p_id = app.bot_id() then perform app.fail('invalid_input', 'Choose an active employee as ' || p_what || '.'); end if; return p_id; end $$;

create or replace function app.com_get(p_id uuid, p_states text[] default array['verified'], p_kind text default null)
returns public.com_contracts language plpgsql security definer set search_path = '' as $$
declare c public.com_contracts;
begin
  select * into c from public.com_contracts where id = p_id for update; if not found then perform app.fail('not_found', 'This contract is unavailable.'); end if;
  if not c.state = any (p_states) then perform app.fail('invalid_transition', case c.state when 'closed' then 'This contract is closed.' when 'verified' then 'The contract record is verified. A signed amendment changes it.' else 'The contract record is not verified yet.' end); end if;
  if p_kind is not null and c.kind <> p_kind then perform app.fail('invalid_input', 'This belongs to a contract with a client.'); end if;
  return c;
end $$;

create or replace function app.com_amount(p numeric, p_currency text)
returns text language sql immutable set search_path = '' as $$ select p_currency || ' ' || to_char(p, 'FM999,999,999,990.00') $$;
create or replace function app.com_day(p date)
returns text language sql immutable set search_path = '' as $$ select to_char(p, 'DD Mon YYYY') $$;

-- ---------------------------------------------------------------------------------------------
-- The date engine. Every input comes from the verified term, never from office hours.
-- ---------------------------------------------------------------------------------------------
create or replace function app.com_works(t public.com_terms, p_day date)
returns boolean language sql immutable set search_path = '' as $$ select not (extract(isodow from p_day)::int = any (t.rest_days)) and not (p_day = any (t.holidays)) $$;

create or replace function app.com_due(t public.com_terms, p_at timestamptz)
returns jsonb language plpgsql stable set search_path = '' as $$
declare v_start date := (p_at at time zone t.time_zone)::date; d date; v_due timestamptz; s text[]; k int := 0; n int := t.interval_value; g int := 0;
begin
  if n is null then return null; end if;
  s := array['Started ' || to_char(p_at at time zone t.time_zone, 'DD Mon YYYY HH24:MI') || ', ' || t.time_zone];
  if t.interval_unit = 'hours' then
    v_due := p_at + make_interval(hours => n); s := s || (n || ' hours counted without a break');
  else
    d := v_start;
    if t.interval_unit = 'months' then
      d := (v_start + make_interval(months => n))::date; if t.include_first and n > 0 then d := d - 1; end if;
    elsif n > 0 then
      if t.interval_unit = 'weeks' then n := n * 7; end if;
      if not t.include_first then d := d + 1; end if;
      s := s || ('First counted day ' || to_char(d, 'DD Mon YYYY') || case when t.include_first then ', the starting day counts' else ', the starting day does not count' end);
      if t.interval_unit = 'working_days' then
        if cardinality(array(select distinct x from unnest(t.rest_days) x)) >= 7 then perform app.fail('invalid_input', 'The calendar has no working day.'); end if;
        loop
          if app.com_works(t, d) then k := k + 1; end if; exit when k = n; d := d + 1; g := g + 1;
          if g > 20000 then perform app.fail('invalid_input', 'The calendar has no working day.'); end if;
        end loop;
      else d := d + n - 1; end if;
    end if;
    s := s || (t.interval_value || ' ' || replace(t.interval_unit, '_', ' ') || ' end on ' || to_char(d, 'DD Mon YYYY') || case when t.interval_unit = 'working_days' then ', calendar ' || t.calendar_name else '' end);
    if t.adjustment <> 'none' and not app.com_works(t, d) then
      while not app.com_works(t, d) and g < 20000 loop d := d + case t.adjustment when 'next_working' then 1 else -1 end; g := g + 1; end loop;
      s := s || ('Moved to the ' || case t.adjustment when 'next_working' then 'next' else 'last' end || ' working day, ' || to_char(d, 'DD Mon YYYY'));
    end if;
    v_due := (d + t.cutoff) at time zone t.time_zone; s := s || ('Closes at ' || to_char(t.cutoff, 'HH24:MI') || ' local time');
  end if;
  return jsonb_build_object('due_at', v_due, 'target_at', v_due - make_interval(days => t.lead_days), 'steps', to_jsonb(s), 'term', t.ref, 'term_version', t.version);
end $$;

-- ---------------------------------------------------------------------------------------------
-- Sums
-- ---------------------------------------------------------------------------------------------
-- Approved quantity of a line. A change is measured against what stood before it, so its own part is left out.
create or replace function app.com_quantity(p_line uuid, p_without uuid default null)
returns numeric language sql stable security definer set search_path = '' as $$
  select l.quantity + coalesce((select sum(p.quantity) from public.com_postings p where p.line_id = l.id and (p_without is null or p.origin_id is distinct from p_without)), 0) from public.com_lines l where l.id = p_line
$$;
create or replace function app.com_line_value(p_line uuid)
returns numeric language sql stable security definer set search_path = '' as $$
  select l.amount + coalesce((select sum(p.amount) from public.com_postings p where p.line_id = l.id), 0) from public.com_lines l where l.id = p_line
$$;
create or replace function app.com_completion(p_contract uuid)
returns date language sql stable security definer set search_path = '' as $$
  select completion_on + coalesce((select sum(days) from public.com_postings where contract_id = p_contract), 0)::int from public.com_contracts where id = p_contract
$$;
-- Offers that count. A replaced revision never counts beside the one that replaced it.
create or replace function app.com_live_offer(p_state text)
returns boolean language sql immutable set search_path = '' as $$ select p_state in ('sent', 'answered') $$;

create or replace function app.com_cert_open(p_cert uuid)
returns numeric language sql stable security definer set search_path = '' as $$
  select case when c.state = 'certified' then c.net + c.tax_amount - coalesce((select sum(s.amount) from public.com_shares s join public.com_receipts r on r.id = s.receipt_id where s.cert_id = c.id and s.state = 'verified' and r.state = 'verified'), 0) else 0 end from public.com_certs c where c.id = p_cert
$$;

-- What a source can still support for one use, after every other use of it.
create or replace function app.com_supported(p_source uuid, p_for uuid)
returns numeric language sql stable security definer set search_path = '' as $$
  select greatest(s.amount - s.reduced - coalesce((select sum(a.amount) from public.com_allocations a where a.source_id = s.id and a.released_at is null and coalesce(a.variation_id, a.claim_id) is distinct from p_for), 0), 0) from public.com_sources s where s.id = p_source
$$;

create or replace function app.com_check_allocation()
returns trigger language plpgsql security definer set search_path = '' as $$
declare s public.com_sources; v numeric;
begin
  select * into s from public.com_sources where id = new.source_id for update;
  select coalesce(sum(amount), 0) into v from public.com_allocations where source_id = s.id and released_at is null;
  if new.released_at is null and v > s.amount - s.reduced then perform app.fail('policy_hold', 'Only ' || app.com_amount(greatest(s.amount - s.reduced - v + new.amount, 0), s.currency) || ' of ' || s.what || ' is free. The rest is already recovered elsewhere.'); end if;
  return null;
end $$;
create trigger com_allocations_limit after insert on public.com_allocations for each row execute function app.com_check_allocation();
