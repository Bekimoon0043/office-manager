-- Volume 08, part 1: catalogue, places, physical units, the movement ledger and availability.
--
-- Rules carried here
--   * Balances come only from posted movements (stock_moves, append-only). A movement takes a
--     quantity out of one bucket and puts the same quantity into another in one row, so a
--     transfer can never be counted at both ends.
--   * No bucket can go below zero. The posting is refused as a whole.
--   * A physical unit (a batch, a reel or one serial-numbered asset) has one permanent record.
--     Moving it never changes its reference.
--   * Cost lives apart, in stock_valuations, and never changes a quantity.

-- ---------------------------------------------------------------------------------------------
-- Tables
-- ---------------------------------------------------------------------------------------------
create table public.stock_items (
  id                   uuid primary key default gen_random_uuid(),
  ref                  text not null unique,
  name                 text not null,
  category             text not null check (category in ('equipment', 'component', 'bulk', 'reel', 'consumable', 'tool', 'installed')),
  tracking             text not null check (tracking in ('quantity', 'lot', 'reel', 'serial')),
  unit                 text not null,
  whole_units          boolean not null default true,
  order_unit           text,
  order_ratio          numeric(18, 6) check (order_ratio > 0),          -- base units in one order unit
  pack_size            numeric(18, 4) check (pack_size > 0),
  manufacturer         text,
  model                text,
  grade                text,
  specification        text,
  aliases              text[] not null default '{}',
  technical            boolean not null default true,                   -- S05 by an engineer, otherwise S06
  needs_expiry         boolean not null default false,
  needs_calibration    boolean not null default false,
  needs_certificate    boolean not null default false,
  parts                text[] not null default '{}',                    -- controlled accessories of a kit
  reorder_at           numeric(18, 4) check (reorder_at >= 0),
  target               numeric(18, 4) check (target > 0),
  lead_days            int check (lead_days >= 0),
  alternative_of_id    uuid references public.stock_items(id),
  replaced_by_id       uuid references public.stock_items(id),
  document_id          uuid references public.documents(id),
  state                text not null default 'provisional' check (state in ('provisional', 'review', 'active', 'retired')),
  decision_note        text,
  retired_reason       text,
  created_by           uuid not null references public.people(id),
  created_at           timestamptz not null default now(),
  updated_at           timestamptz not null default now(),
  constraint stock_items_serial_ck check (tracking <> 'serial' or whole_units),
  constraint stock_items_reorder_ck check (target is null or reorder_at is null or target >= reorder_at)
);
create trigger stock_items_touch before update on public.stock_items for each row execute function app.touch_updated_at();

create table public.stock_locations (
  id           uuid primary key default gen_random_uuid(),
  ref          text not null unique,
  name         text not null,
  kind         text not null check (kind in ('store', 'office', 'workshop', 'site', 'vendor')),
  project_id   uuid references public.projects(id),
  address      text,
  custodian_id uuid not null references public.people(id),
  backup_id    uuid references public.people(id),
  is_active    boolean not null default true,
  created_by   uuid not null references public.people(id),
  created_at   timestamptz not null default now(),
  updated_at   timestamptz not null default now(),
  constraint stock_locations_backup_ck check (backup_id is null or backup_id <> custodian_id)
);
create unique index stock_locations_name_key on public.stock_locations (lower(name)) where is_active;
create index stock_locations_project_idx on public.stock_locations (project_id) where project_id is not null;
create trigger stock_locations_touch before update on public.stock_locations for each row execute function app.touch_updated_at();

-- An expected delivery. It carries the order reference until the purchasing module (Volume 06)
-- supplies it. No price is stored.
create table public.stock_supplies (
  id              uuid primary key default gen_random_uuid(),
  ref             text not null unique,
  item_id         uuid not null references public.stock_items(id),
  supplier        text not null,
  order_reference text not null,
  buyer_id        uuid not null references public.people(id),
  project_id      uuid references public.projects(id),
  package_id      uuid references public.work_packages(id),
  submittal_id    uuid references public.submittals(id),
  location_id     uuid not null references public.stock_locations(id),
  quantity        numeric(18, 4) not null check (quantity > 0),
  expected_on     date,
  state           text not null default 'open' check (state in ('open', 'closed')),
  close_reason    text,
  created_by      uuid not null references public.people(id),
  created_at      timestamptz not null default now(),
  updated_at      timestamptz not null default now()
);
create index stock_supplies_item_idx on public.stock_supplies (item_id);
create index stock_supplies_project_idx on public.stock_supplies (project_id) where project_id is not null;
create index stock_supplies_location_idx on public.stock_supplies (location_id);
create trigger stock_supplies_touch before update on public.stock_supplies for each row execute function app.touch_updated_at();

create table public.stock_receipts (
  id           uuid primary key default gen_random_uuid(),
  ref          text not null unique,
  supply_id    uuid not null references public.stock_supplies(id),
  location_id  uuid not null references public.stock_locations(id),
  quantity     numeric(18, 4) not null check (quantity > 0),
  arrived_at   timestamptz not null,
  replacement  boolean not null default false,                -- free replacement of returned goods
  damage       text,
  document_id  uuid references public.documents(id),
  received_by  uuid not null references public.people(id),
  recorded_at  timestamptz not null default now()
);
create index stock_receipts_supply_idx on public.stock_receipts (supply_id);
create trigger stock_receipts_immutable before update or delete on public.stock_receipts for each row execute function app.block_mutation();

-- The physical thing: one batch, one reel or piece, or one serial-numbered asset.
create table public.stock_batches (
  id                uuid primary key default gen_random_uuid(),
  ref               text not null unique,
  item_id           uuid not null references public.stock_items(id),
  serial            text,
  no_serial_reason  text,
  lot_no            text,
  expires_on        date,
  calibrated_until  date,
  owner_kind        text not null check (owner_kind in ('company', 'client', 'lessor', 'supplier', 'unknown')),
  owner_name        text,
  for_project_id    uuid references public.projects(id),      -- goods of others: the only project that may use them
  owner_due_on      date,                                     -- hired or lent goods: when they must go back
  title_document_id uuid references public.documents(id),
  origin            text not null check (origin in ('opening', 'receipt', 'piece', 'recovered', 'found')),
  receipt_id        uuid references public.stock_receipts(id),
  supply_id         uuid references public.stock_supplies(id),
  parent_id         uuid references public.stock_batches(id),
  condition         text,
  bin               text,
  commissioned_on   date,
  created_by        uuid not null references public.people(id),
  created_at        timestamptz not null default now(),
  updated_at        timestamptz not null default now()
);
create unique index stock_batches_serial_key on public.stock_batches (item_id, lower(serial)) where serial is not null;
create index stock_batches_item_idx on public.stock_batches (item_id);
create index stock_batches_supply_idx on public.stock_batches (supply_id) where supply_id is not null;
create index stock_batches_parent_idx on public.stock_batches (parent_id) where parent_id is not null;
create index stock_batches_project_idx on public.stock_batches (for_project_id) where for_project_id is not null;
create trigger stock_batches_touch before update on public.stock_batches for each row execute function app.touch_updated_at();

-- What was needed (S07) and what the store set aside for it.
create table public.stock_demands (
  id            uuid primary key default gen_random_uuid(),
  ref           text not null unique,
  project_id    uuid not null references public.projects(id),
  package_id    uuid references public.work_packages(id),
  item_id       uuid not null references public.stock_items(id),
  quantity      numeric(18, 4) not null check (quantity > 0),
  one_piece     boolean not null default false,               -- a continuous length
  intended_use  text not null,
  needed_on     date not null,
  destination_id uuid references public.stock_locations(id),
  state         text not null default 'open' check (state in ('open', 'covered', 'closed', 'cancelled')),
  close_reason  text,
  requested_by  uuid not null references public.people(id),
  created_at    timestamptz not null default now(),
  updated_at    timestamptz not null default now()
);
create index stock_demands_project_idx on public.stock_demands (project_id);
create index stock_demands_item_idx on public.stock_demands (item_id) where state in ('open', 'covered');
create trigger stock_demands_touch before update on public.stock_demands for each row execute function app.touch_updated_at();

create table public.stock_reservations (
  id             uuid primary key default gen_random_uuid(),
  demand_id      uuid not null references public.stock_demands(id),
  item_id        uuid not null references public.stock_items(id),
  location_id    uuid not null references public.stock_locations(id),
  batch_id       uuid references public.stock_batches(id),
  quantity       numeric(18, 4) not null check (quantity > 0),
  open_quantity  numeric(18, 4) not null check (open_quantity >= 0),
  used_quantity  numeric(18, 4) not null default 0 check (used_quantity >= 0),   -- already issued from this claim
  confirmed_by   uuid not null references public.people(id),
  confirmed_at   timestamptz not null default now(),
  released_by    uuid references public.people(id),
  released_at    timestamptz,
  release_reason text,
  constraint stock_reservations_open_ck check (open_quantity + used_quantity <= quantity)
);
create index stock_reservations_open_idx on public.stock_reservations (item_id, location_id) where open_quantity > 0;
create index stock_reservations_demand_idx on public.stock_reservations (demand_id);

-- S13. A failed return test keeps the case open.
create table public.stock_services (
  id            uuid primary key default gen_random_uuid(),
  ref           text not null unique,
  batch_id      uuid not null references public.stock_batches(id),
  kind          text not null check (kind in ('repair', 'service', 'calibration')),
  symptom       text not null,
  schedule_id   uuid,
  due_on        date,                                         -- the original due date is kept when late
  location_id   uuid references public.stock_locations(id),   -- where the unit waits and comes back to
  quantity      numeric(18, 4) not null default 1 check (quantity > 0),
  vendor        text,
  expected_on   date,
  work_done     text,
  fee_reference text,                                         -- the finance record. Never an amount.
  attempts      int not null default 0,
  test_result   text,
  review        text check (review in ('repair', 'replace')),  -- an engineer's choice, with the warranty checked
  review_note   text,
  reviewed_by   uuid references public.people(id),
  state         text not null default 'open' check (state in ('open', 'away', 'back', 'closed', 'cancelled')),
  owner_id      uuid not null references public.people(id),
  requested_by  uuid not null references public.people(id),
  handled_by    uuid references public.people(id),
  verified_by   uuid references public.people(id),
  closed_at     timestamptz,
  created_at    timestamptz not null default now(),
  updated_at    timestamptz not null default now()
);
create unique index stock_services_one_repair on public.stock_services (batch_id) where kind = 'repair' and state in ('open', 'away', 'back');
create index stock_services_batch_idx on public.stock_services (batch_id);
create trigger stock_services_touch before update on public.stock_services for each row execute function app.touch_updated_at();

-- S08 to one person. What is still out is always the ledger balance linked to this row.
create table public.stock_issues (
  id             uuid primary key default gen_random_uuid(),
  ref            text not null unique,
  batch_id       uuid not null references public.stock_batches(id),
  location_id    uuid not null references public.stock_locations(id),
  quantity       numeric(18, 4) not null check (quantity > 0),
  purpose        text not null check (purpose in ('installation', 'consumption', 'loan', 'spares')),
  project_id     uuid references public.projects(id),
  package_id     uuid references public.work_packages(id),
  reservation_id uuid references public.stock_reservations(id),
  service_id     uuid references public.stock_services(id),
  holder_id      uuid not null references public.people(id),
  due_on         date,                                        -- the first promised return, never overwritten
  extended_to    date,
  condition      text,
  accurate_work  boolean not null default false,
  document_id    uuid references public.documents(id),
  note           text,
  issued_by      uuid not null references public.people(id),
  issued_at      timestamptz not null default now(),
  received_quantity numeric(18, 4),
  received_note  text,
  received_at    timestamptz
);
create index stock_issues_batch_idx on public.stock_issues (batch_id);
create index stock_issues_holder_idx on public.stock_issues (holder_id);
create index stock_issues_project_idx on public.stock_issues (project_id) where project_id is not null;

-- How issued goods were cleared: used, wasted or returned. Reported by one person, accepted by another.
create table public.stock_closings (
  id             uuid primary key default gen_random_uuid(),
  issue_id       uuid not null references public.stock_issues(id),
  kind           text not null check (kind in ('use', 'waste', 'return', 'client')),
  quantity       numeric(18, 4) not null check (quantity > 0),
  activity       text,
  happened_on    date not null,
  location_id    uuid references public.stock_locations(id),
  document_id    uuid references public.documents(id),
  note           text,
  state          text not null default 'reported' check (state in ('reported', 'accepted', 'refused')),
  good_quantity  numeric(18, 4),
  poor_quantity  numeric(18, 4),
  missing_parts  text[] not null default '{}',
  decision_note  text,
  reported_by    uuid not null references public.people(id),
  reported_at    timestamptz not null default now(),
  decided_by     uuid references public.people(id),
  decided_at     timestamptz
);
create index stock_closings_issue_idx on public.stock_closings (issue_id);

create table public.stock_transfers (
  id               uuid primary key default gen_random_uuid(),
  ref              text not null unique,
  from_location_id uuid not null references public.stock_locations(id),
  to_location_id   uuid not null references public.stock_locations(id),
  reason           text not null,
  expected_on      date not null,
  contact          text,
  state            text not null default 'requested' check (state in ('requested', 'authorized', 'sent', 'closed', 'cancelled')),
  close_reason     text,
  dispatch_note    text,
  document_id      uuid references public.documents(id),
  requested_by     uuid not null references public.people(id),
  sent_by          uuid references public.people(id),
  sent_at          timestamptz,
  closed_at        timestamptz,
  created_at       timestamptz not null default now(),
  constraint stock_transfers_ends_ck check (from_location_id <> to_location_id)
);
create index stock_transfers_from_idx on public.stock_transfers (from_location_id);
create index stock_transfers_to_idx on public.stock_transfers (to_location_id);

create table public.stock_transfer_lines (
  id             uuid primary key default gen_random_uuid(),
  transfer_id    uuid not null references public.stock_transfers(id),
  batch_id       uuid not null references public.stock_batches(id),
  reservation_id uuid references public.stock_reservations(id),
  quantity       numeric(18, 4) not null check (quantity > 0),
  good           numeric(18, 4) not null default 0,
  damaged        numeric(18, 4) not null default 0,
  returned       numeric(18, 4) not null default 0,
  written_off    numeric(18, 4) not null default 0,
  unique (transfer_id, batch_id),
  constraint stock_transfer_lines_sum_ck check (good + damaged + returned + written_off <= quantity)
);
create index stock_transfer_lines_batch_idx on public.stock_transfer_lines (batch_id);

-- Open questions about goods. Each keeps one named person until it is answered.
create table public.stock_cases (
  id          uuid primary key default gen_random_uuid(),
  ref         text not null unique,
  kind        text not null check (kind in ('missing', 'damage', 'missing_part', 'loss', 'wrong_place', 'conflict')),
  title       text not null,
  details     text,
  batch_id    uuid references public.stock_batches(id),
  location_id uuid references public.stock_locations(id),
  link_id     uuid,                                            -- issue or transfer
  project_id  uuid references public.projects(id),
  quantity    numeric(18, 4),
  owner_id    uuid not null references public.people(id),
  check_on    date not null,
  state       text not null default 'open' check (state in ('open', 'closed')),
  resolution  text,
  opened_by   uuid not null references public.people(id),
  opened_at   timestamptz not null default now(),
  closed_by   uuid references public.people(id),
  closed_at   timestamptz
);
create index stock_cases_open_idx on public.stock_cases (state, check_on);
create index stock_cases_batch_idx on public.stock_cases (batch_id) where batch_id is not null;

-- S02 / S03 / stocktaking
create table public.stock_counts (
  id           uuid primary key default gen_random_uuid(),
  ref          text not null unique,
  kind         text not null check (kind in ('opening', 'cycle')),
  name         text not null,
  cutoff_at    timestamptz not null,
  due_on       date not null,
  owner_id     uuid not null references public.people(id),
  reviewer_id  uuid not null references public.people(id),
  state        text not null default 'open' check (state in ('open', 'closed')),
  close_note   text,
  created_by   uuid not null references public.people(id),
  created_at   timestamptz not null default now(),
  closed_at    timestamptz,
  constraint stock_counts_people_ck check (owner_id <> reviewer_id)
);

create table public.stock_count_zones (
  id          uuid primary key default gen_random_uuid(),
  count_id    uuid not null references public.stock_counts(id),
  location_id uuid not null references public.stock_locations(id),
  name        text not null,
  counter_id  uuid not null references public.people(id),
  state       text not null default 'assigned' check (state in ('assigned', 'counted', 'empty', 'inaccessible')),
  note        text,
  declared_at timestamptz,
  unique (count_id, location_id, name)
);

-- One observation of one physical object or measured batch, as seen.
create table public.stock_count_lines (
  id             uuid primary key default gen_random_uuid(),
  ref            text not null unique,
  count_id       uuid not null references public.stock_counts(id),
  zone_id        uuid not null references public.stock_count_zones(id),
  batch_id       uuid references public.stock_batches(id),
  item_id        uuid references public.stock_items(id),
  description    text not null,
  serial         text,
  no_serial_reason text,
  lot_no         text,
  expires_on     date,
  quantity       numeric(18, 4) not null check (quantity >= 0),
  observed_at    timestamptz not null,
  owner_kind     text not null check (owner_kind in ('company', 'client', 'lessor', 'supplier', 'unknown')),
  owner_name     text,
  for_project_id uuid references public.projects(id),
  condition      text not null check (condition in ('serviceable', 'restricted', 'damaged', 'unknown', 'unconfirmed')),
  holder_id      uuid references public.people(id),
  bin            text,
  note           text,
  document_id    uuid references public.documents(id),
  recount        numeric(18, 4) check (recount >= 0),
  recount_by     uuid references public.people(id),
  recount_at     timestamptz,
  recount_note   text,
  conflict       text,
  state          text not null default 'open' check (state in ('open', 'review', 'posted', 'excluded')),
  exclude_reason text,
  follow_up_id   uuid references public.people(id),            -- unresolved lines stay with a name and a date
  review_on      date,
  counted_by     uuid not null references public.people(id),
  recorded_at    timestamptz not null default now()
);
create index stock_count_lines_count_idx on public.stock_count_lines (count_id);
create index stock_count_lines_zone_idx on public.stock_count_lines (zone_id);
create index stock_count_lines_serial_idx on public.stock_count_lines (lower(serial)) where serial is not null;
create unique index stock_count_lines_batch_key on public.stock_count_lines (count_id, zone_id, batch_id) where batch_id is not null and state <> 'excluded';

-- Permitted movements between the cutoff and the observation of an opening count.
create table public.stock_count_moves (
  id          uuid primary key default gen_random_uuid(),
  line_id     uuid not null references public.stock_count_lines(id),
  direction   text not null check (direction in ('out', 'in')),
  quantity    numeric(18, 4) not null check (quantity > 0),
  moved_at    timestamptz not null,
  holder_id   uuid references public.people(id),
  project_id  uuid references public.projects(id),
  note        text not null,
  recorded_by uuid not null references public.people(id),
  recorded_at timestamptz not null default now(),
  constraint stock_count_moves_holder_ck check (direction = 'in' or holder_id is not null)
);
create index stock_count_moves_line_idx on public.stock_count_moves (line_id);

-- S11
create table public.stock_adjustments (
  id            uuid primary key default gen_random_uuid(),
  ref           text not null unique,
  line_id       uuid references public.stock_count_lines(id),
  case_id       uuid references public.stock_cases(id),
  batch_id      uuid references public.stock_batches(id),
  item_id       uuid not null references public.stock_items(id),
  location_id   uuid references public.stock_locations(id),
  bucket        text not null check (bucket in ('accepted', 'quarantine', 'rejected', 'inspection', 'transit', 'issued', 'repair')),
  link_id       uuid,
  difference    numeric(18, 4) not null check (difference <> 0),
  cause         text not null,
  corrective    text not null,
  document_id   uuid not null references public.documents(id),
  state         text not null default 'review' check (state in ('review', 'posted', 'returned')),
  created_by    uuid not null references public.people(id),
  created_at    timestamptz not null default now(),
  decided_at    timestamptz
);
create unique index stock_adjustments_line_key on public.stock_adjustments (line_id) where line_id is not null and state <> 'returned';

-- S12
create table public.stock_disposals (
  id            uuid primary key default gen_random_uuid(),
  ref           text not null unique,
  batch_id      uuid not null references public.stock_batches(id),
  location_id   uuid not null references public.stock_locations(id),
  bucket        text not null check (bucket in ('quarantine', 'rejected')),
  quantity      numeric(18, 4) not null check (quantity > 0),
  method        text not null check (method in ('sale', 'scrap', 'donation', 'destruction')),
  reason        text not null,
  condition     text not null,
  document_id   uuid not null references public.documents(id),
  state         text not null default 'review' check (state in ('review', 'approved', 'done', 'returned')),
  recipient     text,
  released_on   date,
  proof_id      uuid references public.documents(id),
  proceeds_ref  text,
  created_by    uuid not null references public.people(id),
  created_at    timestamptz not null default now(),
  released_by   uuid references public.people(id)
);
create unique index stock_disposals_open_key on public.stock_disposals (batch_id, location_id) where state in ('review', 'approved');

-- The label carries a readable reference and this opaque token. A replaced token stays known.
create table public.stock_labels (
  id          uuid primary key default gen_random_uuid(),
  batch_id    uuid not null references public.stock_batches(id),
  token       text not null unique default replace(gen_random_uuid()::text, '-', ''),
  reason      text,
  printed_by  uuid not null references public.people(id),
  printed_at  timestamptz not null default now(),
  retired_at  timestamptz
);
create unique index stock_labels_active_key on public.stock_labels (batch_id) where retired_at is null;

-- Independent clocks of one asset (p.12). None is derived from another.
create table public.stock_schedules (
  id             uuid primary key default gen_random_uuid(),
  batch_id       uuid not null references public.stock_batches(id),
  kind           text not null check (kind in ('service', 'calibration', 'warranty', 'client', 'life')),
  title          text not null,
  every_days     int check (every_days > 0),
  every_reading  numeric(18, 2) check (every_reading > 0),
  reading_unit   text,
  next_on        date,
  next_reading   numeric(18, 2),
  document_id    uuid not null references public.documents(id),
  revision_id    uuid references public.document_revisions(id),
  source_page    text,
  owner_id       uuid not null references public.people(id),
  last_done_on   date,
  is_active      boolean not null default true,
  created_by     uuid not null references public.people(id),
  created_at     timestamptz not null default now(),
  constraint stock_schedules_trigger_ck check (next_on is not null or next_reading is not null),
  constraint stock_schedules_unit_ck check (next_reading is null or reading_unit is not null)
);
create index stock_schedules_batch_idx on public.stock_schedules (batch_id);
alter table public.stock_services add constraint stock_services_schedule_fk foreign key (schedule_id) references public.stock_schedules(id);
create unique index stock_services_occurrence_key on public.stock_services (schedule_id, due_on) where schedule_id is not null and state <> 'cancelled';

create table public.stock_readings (
  id          uuid primary key default gen_random_uuid(),
  batch_id    uuid not null references public.stock_batches(id),
  read_on     date not null,
  reading     numeric(18, 2) not null check (reading >= 0),
  total       numeric(18, 2) not null,                         -- use since the start, across meter changes
  unit        text not null,
  is_reset    boolean not null default false,
  reason      text,
  recorded_by uuid not null references public.people(id),
  recorded_at timestamptz not null default now(),
  constraint stock_readings_reset_ck check (not is_reset or reason is not null)
);
create index stock_readings_batch_idx on public.stock_readings (batch_id, recorded_at desc);
create trigger stock_readings_immutable before update or delete on public.stock_readings for each row execute function app.block_mutation();

-- Restricted to Finance and management. A missing cost stays empty: it is never written as zero.
create table public.stock_valuations (
  id          uuid primary key default gen_random_uuid(),
  batch_id    uuid not null references public.stock_batches(id),
  version     int not null,
  status      text not null check (status in ('verified', 'provisional', 'pending', 'outside')),
  amount      numeric(18, 2) check (amount > 0),
  currency    text,
  basis       text,
  valued_on   date,
  document_id uuid references public.documents(id),
  account_ref text,
  recorded_by uuid not null references public.people(id),
  recorded_at timestamptz not null default now(),
  unique (batch_id, version),
  constraint stock_valuations_amount_ck check ((status in ('verified', 'provisional')) = (amount is not null and currency is not null))
);
create trigger stock_valuations_immutable before update or delete on public.stock_valuations for each row execute function app.block_mutation();

-- ---------------------------------------------------------------------------------------------
-- The ledger
-- ---------------------------------------------------------------------------------------------
create table public.stock_moves (
  id               bigint generated always as identity primary key,
  batch_id         uuid not null references public.stock_batches(id),
  quantity         numeric(18, 4) not null check (quantity > 0),
  action           text not null,
  from_status      text not null,
  from_location_id uuid references public.stock_locations(id),
  from_link_id     uuid,
  to_status        text not null,
  to_location_id   uuid references public.stock_locations(id),
  to_link_id       uuid,
  project_id       uuid references public.projects(id),
  source_type      text,
  source_id        uuid,
  occurred_at      timestamptz not null,
  posted_at        timestamptz not null default now(),
  actor_id         uuid not null references public.people(id),
  document_id      uuid references public.documents(id),
  note             text,
  command_id       uuid,
  constraint stock_moves_change_ck check ((from_status, from_location_id, from_link_id) is distinct from (to_status, to_location_id, to_link_id))
);
create index stock_moves_batch_idx on public.stock_moves (batch_id, occurred_at);
create index stock_moves_project_idx on public.stock_moves (project_id, occurred_at) where project_id is not null;
create index stock_moves_from_idx on public.stock_moves (from_location_id) where from_location_id is not null;
create index stock_moves_to_idx on public.stock_moves (to_location_id) where to_location_id is not null;
create trigger stock_moves_immutable before update or delete on public.stock_moves for each row execute function app.block_mutation();

create table public.stock_balances (
  id          bigint generated always as identity primary key,
  batch_id    uuid not null references public.stock_batches(id),
  status      text not null,
  location_id uuid references public.stock_locations(id),
  link_id     uuid,
  quantity    numeric(18, 4) not null default 0,
  constraint stock_balances_not_negative check (quantity >= 0),
  constraint stock_balances_place_key unique nulls not distinct (batch_id, status, location_id, link_id)
);
create index stock_balances_location_idx on public.stock_balances (location_id) where quantity > 0;
create index stock_balances_link_idx on public.stock_balances (link_id) where link_id is not null and quantity > 0;

-- Inside the company's custody. Every other word is a boundary: supplier, opening, found, used,
-- waste, client, owner, disposed, lost, split.
create or replace function app.stock_inside(p_status text)
returns boolean language sql immutable set search_path = '' as $$
  select p_status in ('inspection', 'accepted', 'quarantine', 'rejected', 'transit', 'issued', 'repair', 'installed')
$$;
create or replace function app.stock_at_place(p_status text)
returns boolean language sql immutable set search_path = '' as $$
  select p_status in ('inspection', 'accepted', 'quarantine', 'rejected')
$$;

create or replace function app.stock_apply_move()
returns trigger language plpgsql security definer set search_path = '' as $$
declare v_rows int;
begin
  if app.stock_inside(new.from_status) then
    update public.stock_balances set quantity = quantity - new.quantity
     where batch_id = new.batch_id and status = new.from_status and location_id is not distinct from new.from_location_id and link_id is not distinct from new.from_link_id
       and quantity >= new.quantity;
    get diagnostics v_rows = row_count;
    if v_rows = 0 then perform app.fail('stale_version', 'That quantity is no longer there. Reload to see the current balance.'); end if;
  end if;
  if app.stock_inside(new.to_status) then
    insert into public.stock_balances (batch_id, status, location_id, link_id, quantity) values (new.batch_id, new.to_status, new.to_location_id, new.to_link_id, new.quantity)
    on conflict on constraint stock_balances_place_key do update set quantity = public.stock_balances.quantity + excluded.quantity;
  end if;
  return null;
end $$;
create trigger stock_moves_apply after insert on public.stock_moves for each row execute function app.stock_apply_move();

create or replace function app.stock_check_quantity(i public.stock_items, p_quantity numeric)
returns numeric language plpgsql immutable set search_path = '' as $$
begin
  if p_quantity is null or p_quantity <= 0 then perform app.fail('invalid_input', 'The quantity must be greater than zero.'); end if;
  if i.whole_units and p_quantity <> trunc(p_quantity) then perform app.fail('invalid_input', i.name || ' is counted in whole units.'); end if;
  return p_quantity;
end $$;

-- The only writer of the ledger. The batch row is locked first, so two people cannot take the same units.
create or replace function app.stock_post(
  p_actor uuid, p_batch uuid, p_quantity numeric, p_action text,
  p_from text, p_from_location uuid, p_from_link uuid, p_to text, p_to_location uuid, p_to_link uuid,
  p_project uuid, p_source_type text, p_source_id uuid, p_at timestamptz default null, p_document uuid default null, p_note text default null)
returns void language plpgsql security definer set search_path = '' as $$
declare b public.stock_batches; i public.stock_items;
begin
  select * into b from public.stock_batches where id = p_batch for update;
  select * into i from public.stock_items where id = b.item_id;
  perform app.stock_check_quantity(i, p_quantity);
  if p_at > now() + interval '1 minute' then perform app.fail('invalid_input', 'A movement cannot be dated in the future.'); end if;
  if i.tracking = 'serial' and (p_quantity <> 1
     or (not app.stock_inside(p_from) and exists (select 1 from public.stock_balances where batch_id = b.id and quantity > 0))) then
    perform app.fail('invalid_input', 'A serial-numbered unit moves as one unit and has one position.');
  end if;
  insert into public.stock_moves (batch_id, quantity, action, from_status, from_location_id, from_link_id, to_status, to_location_id, to_link_id, project_id,
    source_type, source_id, occurred_at, actor_id, document_id, note, command_id)
  values (b.id, p_quantity, p_action, p_from, p_from_location, p_from_link, p_to, p_to_location, p_to_link, p_project,
    p_source_type, p_source_id, coalesce(p_at, now()), p_actor, p_document, p_note, nullif(current_setting('app.command_id', true), '')::uuid);
end $$;

-- ---------------------------------------------------------------------------------------------
-- People
-- ---------------------------------------------------------------------------------------------
-- Holds the role for this project, or for the whole company. Company stock accepts any scope of the role.
-- 1 piece, 5 pieces, 5 m
create or replace function app.qty_text(p numeric, p_unit text)
returns text language sql immutable set search_path = '' as $$
  select app.num_text(p) || ' ' || case when abs(p) = 1 then p_unit when p_unit = 'box' then 'boxes'
    when p_unit in ('piece', 'set', 'roll', 'bag', 'pair', 'pack', 'bottle', 'can', 'sheet', 'length', 'unit') then p_unit || 's' else p_unit end
$$;

create or replace function app.stock_role(p_person uuid, p_role text, p_project uuid default null)
returns boolean language sql stable security definer set search_path = '' as $$
  select app.person_is_active(p_person) and (app.person_has_role(p_person, p_role, p_project, (select primary_division_id from public.people where id = p_person))
      or (p_project is null and exists (select 1 from public.role_assignments r where r.person_id = p_person and r.role_code = p_role and r.revoked_at is null
            and r.valid_from <= now() and (r.valid_until is null or r.valid_until > now()))))
$$;

create or replace function app.stock_staff(p_person uuid)
returns boolean language sql stable security definer set search_path = '' as $$
  select app.person_is_active(p_person) and (exists (select 1 from public.role_assignments r where r.person_id = p_person and r.role_code in ('STORE', 'ENG', 'REV', 'ACC', 'MGT', 'AUD')
            and r.revoked_at is null and r.valid_from <= now() and (r.valid_until is null or r.valid_until > now()))
      or app.is_authority_holder(p_person, 'FIN') or app.is_authority_holder(p_person, 'TEC')
      or exists (select 1 from public.projects where pm_id = p_person and stage not in ('closed', 'cancelled')))
$$;

create or replace function app.stock_finance(p_person uuid)
returns boolean language sql stable security definer set search_path = '' as $$
  select app.stock_role(p_person, 'ACC') or app.is_authority_holder(p_person, 'FIN') or app.person_has_role(p_person, 'MGT')
$$;

-- The accountable custodian of a place, or the named backup, while they hold the STORE role for it.
create or replace function app.stock_keeps(p_person uuid, p_location uuid)
returns boolean language sql stable security definer set search_path = '' as $$
  select exists (select 1 from public.stock_locations l where l.id = p_location and l.is_active and p_person in (l.custodian_id, l.backup_id) and app.stock_role(p_person, 'STORE', l.project_id))
$$;

create or replace function app.stock_keeper(p_actor uuid, p_location uuid)
returns public.stock_locations language plpgsql stable security definer set search_path = '' as $$
declare l public.stock_locations;
begin
  select * into l from public.stock_locations where id = p_location;
  if not found then perform app.fail('not_found', 'Choose a registered place.'); end if;
  if not l.is_active then perform app.fail('invalid_transition', l.name || ' is closed.'); end if;
  if not app.stock_keeps(p_actor, l.id) then
    perform app.fail('forbidden', 'Only the custodian of ' || l.name || ' (' || app.person_name(l.custodian_id) || ') or the named backup can do this.');
  end if;
  return l;
end $$;

create or replace function app.stock_engineer(p_person uuid, p_project uuid)
returns boolean language sql stable security definer set search_path = '' as $$
  select app.stock_role(p_person, 'ENG', p_project) or app.is_authority_holder(p_person, 'TEC', p_project)
$$;

-- A readable record with a fixed revision and a file, from any project or the company file.
create or replace function app.stock_evidence(p_actor uuid, p_document uuid, p_required text default null)
returns uuid language plpgsql stable security definer set search_path = '' as $$
declare d public.documents;
begin
  if p_document is null then
    if p_required is not null then perform app.fail('missing_evidence', p_required); end if;
    return null;
  end if;
  select * into d from public.documents where id = p_document;
  if not found or not app.person_can_read_document(p_actor, p_document) then perform app.fail('not_found', 'This record is unavailable.'); end if;
  if d.current_revision_id is null or not app.revision_is_evidence(d.current_revision_id) then
    perform app.fail('missing_evidence', 'The record needs a registered or approved revision with a readable file.');
  end if;
  return d.current_revision_id;
end $$;

create or replace function app.stock_link(p_actor uuid, p_document uuid, p_type text, p_id uuid)
returns void language sql security definer set search_path = '' as $$
  select app.eng_link(p_actor, p_document, (select current_revision_id from public.documents where id = p_document), p_type, p_id) where p_document is not null
$$;

-- ---------------------------------------------------------------------------------------------
-- What may be used, and what is free
-- ---------------------------------------------------------------------------------------------
-- Why accepted goods still cannot be released. Null means nothing stands in the way.
create or replace function app.stock_hold_reason(b public.stock_batches, p_project uuid default null, p_accurate boolean default true)
returns text language sql stable security definer set search_path = '' as $$
  select case
    when i.state = 'provisional' or i.state = 'review' then 'The item is not identified and approved yet'
    when b.owner_kind = 'unknown' then 'The owner is not known'
    when b.owner_kind <> 'company' and (b.for_project_id is null or b.for_project_id is distinct from p_project) then
      'It belongs to ' || coalesce(b.owner_name, 'someone else') || coalesce(' and is only for ' || (select ref from public.projects where id = b.for_project_id), ' and has no authorised project')
    when b.expires_on < app.business_date() then 'It expired on ' || to_char(b.expires_on, 'DD Mon YYYY')
    when i.needs_expiry and b.expires_on is null then 'No expiry date is recorded'
    when p_accurate and i.needs_calibration and b.calibrated_until is null then 'No valid calibration is recorded'
    when p_accurate and i.needs_calibration and b.calibrated_until < app.business_date() then 'Its calibration ended on ' || to_char(b.calibrated_until, 'DD Mon YYYY')
    when exists (select 1 from public.stock_services s where s.batch_id = b.id and s.state in ('open', 'away', 'back') and i.tracking = 'serial' and (s.kind = 'repair' or s.state <> 'open')) then 'A repair or service case is open'
    when i.tracking = 'serial' and exists (select 1 from public.stock_cases c where c.batch_id = b.id and c.state = 'open' and c.kind in ('damage', 'loss', 'conflict')) then 'A discrepancy on this unit is open'
    end from public.stock_items i where i.id = b.item_id
$$;

create or replace function app.stock_balance(p_batch uuid, p_status text, p_location uuid, p_link uuid default null)
returns numeric language sql stable security definer set search_path = '' as $$
  select coalesce((select quantity from public.stock_balances where batch_id = p_batch and status = p_status and location_id is not distinct from p_location and link_id is not distinct from p_link), 0)
$$;

-- Accepted, serviceable company goods in one place, less every active claim once. Expected
-- deliveries never count. It may be negative, and then it is shown as an integrity problem.
create or replace function app.stock_free(p_item uuid, p_location uuid)
returns numeric language sql stable security definer set search_path = '' as $$
  select coalesce((select sum(x.quantity) from public.stock_balances x join public.stock_batches b on b.id = x.batch_id
                    where b.item_id = p_item and x.location_id = p_location and x.status = 'accepted' and app.stock_hold_reason(b, null, false) is null), 0)
       - coalesce((select sum(r.open_quantity) from public.stock_reservations r left join public.stock_batches b on b.id = r.batch_id
                    where r.item_id = p_item and r.location_id = p_location and r.open_quantity > 0 and (r.batch_id is null or b.owner_kind = 'company')), 0)
       - coalesce((select sum(l.quantity) from public.stock_transfer_lines l join public.stock_transfers t on t.id = l.transfer_id join public.stock_batches b on b.id = l.batch_id
                    where b.item_id = p_item and b.owner_kind = 'company' and t.from_location_id = p_location and t.state = 'authorized' and l.reservation_id is null), 0)
$$;

-- Free quantity of one physical batch: its own balance less claims pinned to it, and never more than the item has free.
create or replace function app.stock_batch_free(p_batch uuid, p_location uuid)
returns numeric language sql stable security definer set search_path = '' as $$
  select least(app.stock_balance(b.id, 'accepted', p_location)
      - coalesce((select sum(open_quantity) from public.stock_reservations where batch_id = b.id and location_id = p_location and open_quantity > 0), 0)
      - coalesce((select sum(l.quantity) from public.stock_transfer_lines l join public.stock_transfers t on t.id = l.transfer_id where l.batch_id = b.id and t.from_location_id = p_location and t.state = 'authorized' and l.reservation_id is null), 0),
      case when b.owner_kind = 'company' then app.stock_free(b.item_id, p_location) end) from public.stock_batches b where b.id = p_batch
$$;

-- Goods physically in one place at a past moment, by the time things happened.
create or replace function app.stock_place_at(p_batch uuid, p_location uuid, p_at timestamptz)
returns numeric language sql stable security definer set search_path = '' as $$
  select coalesce(sum(case when app.stock_at_place(m.to_status) and m.to_location_id = p_location then m.quantity else 0 end)
                - sum(case when app.stock_at_place(m.from_status) and m.from_location_id = p_location then m.quantity else 0 end), 0)
    from public.stock_moves m where m.batch_id = p_batch and m.occurred_at <= p_at
$$;

create or replace function app.stock_verify_free(p_item uuid, p_location uuid)
returns void language plpgsql security definer set search_path = '' as $$
declare v numeric; i public.stock_items; l public.stock_locations; v_key text := 'stock-free:' || p_item::text || ':' || p_location::text;
begin
  if p_location is null then return; end if;
  v := app.stock_free(p_item, p_location);
  if v < 0 then
    select * into i from public.stock_items where id = p_item; select * into l from public.stock_locations where id = p_location;
    perform app.raise_exception_case('stock_overclaimed', 'stock_item', i.id, i.ref, l.project_id, 'More of ' || i.name || ' is reserved at ' || l.name || ' than is available: short by ' || app.qty_text(-v, i.unit) || '.',
      'Release or move a reservation. Nothing more is issued from there until the numbers agree.', v_key, l.custodian_id);
  else
    perform app.resolve_exception_case(v_key, app.current_actor(), 'The claims fit the stock again.');
  end if;
end $$;

create or replace function app.stock_new_batch(p_actor uuid, i public.stock_items, p_origin text, p jsonb)
returns public.stock_batches language plpgsql security definer set search_path = '' as $$
declare b public.stock_batches; v_serial text := app.j_text(p, 'serial'); v_hit text;
begin
  if i.tracking = 'serial' and v_serial is null and app.j_text(p, 'no_serial_reason') is null then
    perform app.fail('missing_fields', 'Enter the serial number, or say why there is none. Never invent one.');
  end if;
  if i.tracking <> 'serial' then v_serial := null; end if;
  if i.tracking = 'lot' and app.j_text(p, 'lot_no') is null then perform app.fail('missing_fields', i.name || ' is tracked by lot. Enter the lot number.'); end if;
  if i.needs_expiry and app.j_date(p, 'expires_on') is null then perform app.fail('missing_fields', i.name || ' needs an expiry date.'); end if;
  select ref into v_hit from public.stock_batches where item_id = i.id and lower(serial) = lower(v_serial);
  if v_hit is not null then perform app.fail('duplicate', 'Serial ' || v_serial || ' is already registered as ' || v_hit || '.'); end if;
  insert into public.stock_batches (ref, item_id, serial, no_serial_reason, lot_no, expires_on, owner_kind, owner_name, for_project_id, owner_due_on, origin, receipt_id, supply_id, parent_id, condition, bin, created_by)
  values (case when i.tracking = 'serial' then app.next_ref('asset', 'LC-AST', 6) else app.next_ref('batch', 'LC-STK', 6) end, i.id, v_serial, case when v_serial is null and i.tracking = 'serial' then app.j_text(p, 'no_serial_reason') end,
    app.j_text(p, 'lot_no'), app.j_date(p, 'expires_on'), coalesce(p ->> 'owner_kind', 'company'), app.j_text(p, 'owner_name'), app.j_uuid(p, 'for_project_id'), app.j_date(p, 'owner_due_on'), p_origin,
    app.j_uuid(p, 'receipt_id'), app.j_uuid(p, 'supply_id'), app.j_uuid(p, 'parent_id'), app.j_text(p, 'condition'), app.j_text(p, 'bin'), p_actor) returning * into b;
  if b.owner_due_on is not null then
    perform app.set_timer('stock_batch', b.id, 'owner', 'remind', ((b.owner_due_on - app.policy_int('stock.service_notice_days', 14))::timestamp + interval '8 hours') at time zone 'Africa/Addis_Ababa');
    perform app.set_timer('stock_batch', b.id, 'owner', 'overdue', (b.owner_due_on::timestamp + interval '32 hours') at time zone 'Africa/Addis_Ababa');
  end if;
  insert into public.stock_valuations (batch_id, version, status, recorded_by) values (b.id, 1, case when b.owner_kind in ('company', 'unknown') then 'pending' else 'outside' end, p_actor);
  return b;
end $$;

create or replace function app.stock_open_case(p_actor uuid, p_kind text, p_title text, p_details text, p_batch uuid, p_location uuid, p_link uuid, p_project uuid, p_quantity numeric, p_owner uuid)
returns uuid language plpgsql security definer set search_path = '' as $$
declare c public.stock_cases;
begin
  insert into public.stock_cases (ref, kind, title, details, batch_id, location_id, link_id, project_id, quantity, owner_id, check_on, opened_by)
  values (app.next_ref('stock_case', 'LC-SD', 5), p_kind, p_title, p_details, p_batch, p_location, p_link, p_project, p_quantity, p_owner,
    app.add_working_days(app.business_date(), app.policy_int('stock.case_check_days', 2)), p_actor) returning * into c;
  perform app.notify(c.owner_id, 'action', 'A stock discrepancy needs an answer', c.title, 'stock_case', c.id, c.ref, 'owner', 'stock-case:' || c.id::text);
  perform app.set_timer('stock_case', c.id, 'check', 'overdue', (c.check_on + 1)::timestamp at time zone 'Africa/Addis_Ababa');
  perform app.log_event(p_actor, 'STOCK.CASE', 'stock_case', c.id, c.ref, p_project, null, 'open', null, null, jsonb_build_object('kind', p_kind, 'quantity', p_quantity));
  return c.id;
end $$;
