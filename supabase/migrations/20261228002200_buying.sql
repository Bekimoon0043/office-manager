-- Volume 06, part 1: procurement records, budget postings, and the rules shared by every step.
--
-- One need keeps one permanent number from request to installed goods. Demand, sourcing, order,
-- shipment, inspection, payment and settlement are separate facts: paying never makes goods arrive.
-- Goods lines continue as deliveries of the stock module (Volume 08). Nothing is entered twice.

-- ---------------------------------------------------------------------------------------------
-- Suppliers and payment identities
-- ---------------------------------------------------------------------------------------------
create table public.buy_suppliers (
  id            uuid primary key default gen_random_uuid(),
  ref           text not null unique,
  party_id      uuid not null unique references public.parties(id),
  legal_name    text not null,
  trading_name  text,
  original_name text,                                        -- name and address in the original language
  kind          text not null check (kind in ('manufacturer', 'intermediary', 'trader', 'service', 'authority')),
  country       text,
  contact       text,                                        -- the established contact used for verification
  products      text,
  warranty_note text,
  related_to    uuid references public.buy_suppliers(id),    -- one group counts as one supplier
  payee_hold    text,                                        -- why payments wait. Set by a changed bank detail.
  is_active     boolean not null default true,
  created_by    uuid not null references public.people(id),
  created_at    timestamptz not null default now(),
  updated_at    timestamptz not null default now(),
  constraint buy_suppliers_related_ck check (related_to is null or related_to <> id)
);
create trigger buy_suppliers_touch before update on public.buy_suppliers for each row execute function app.touch_updated_at();

create table public.buy_payees (
  id             uuid primary key default gen_random_uuid(),
  supplier_id    uuid not null references public.buy_suppliers(id),
  version        int not null,
  beneficiary    text not null,
  bank           text not null,
  account        text not null,
  currency       text not null check (currency ~ '^[A-Z]{3}$'),
  confirmed_with text not null,                              -- who confirmed it, through which known contact
  document_id    uuid not null references public.documents(id),
  state          text not null default 'review' check (state in ('review', 'verified', 'refused', 'replaced')),
  created_by     uuid not null references public.people(id),
  created_at     timestamptz not null default now(),
  decided_at     timestamptz,
  unique (supplier_id, version)
);
create unique index buy_payees_one_live on public.buy_payees (supplier_id) where state = 'verified';

-- ---------------------------------------------------------------------------------------------
-- Budget lines. Postings are only added, never changed.
-- ---------------------------------------------------------------------------------------------
create table public.buy_budgets (
  id          uuid primary key default gen_random_uuid(),
  ref         text not null unique,
  project_id  uuid references public.projects(id),           -- null: a company cost centre
  package_id  uuid references public.work_packages(id),
  name        text not null,
  kind        text not null check (kind in ('project', 'pursuit', 'office')),
  currency    text not null check (currency ~ '^[A-Z]{3}$'),
  tax_basis   text not null check (tax_basis in ('included', 'excluded')),
  amount      numeric(18, 2) not null check (amount >= 0),
  state       text not null default 'active' check (state in ('active', 'closed')),
  version     int not null default 1,
  created_by  uuid not null references public.people(id),
  created_at  timestamptz not null default now(),
  constraint buy_budgets_scope_ck check ((kind = 'office') = (project_id is null))
);
create index buy_budgets_project_idx on public.buy_budgets (project_id) where project_id is not null;

create table public.buy_budget_versions (
  budget_id   uuid not null references public.buy_budgets(id),
  version     int not null,
  amount      numeric(18, 2) not null,
  reason      text not null,
  document_id uuid references public.documents(id),
  set_by      uuid not null references public.people(id),
  set_at      timestamptz not null default now(),
  primary key (budget_id, version)
);
create trigger buy_budget_versions_immutable before update or delete on public.buy_budget_versions for each row execute function app.block_mutation();

-- ---------------------------------------------------------------------------------------------
-- Requests and needs (F01, F02)
-- ---------------------------------------------------------------------------------------------
create table public.buy_requests (
  id            uuid primary key default gen_random_uuid(),
  ref           text not null unique,
  title         text not null,
  purpose       text not null,
  project_id    uuid references public.projects(id),         -- null: a company cost centre
  requester_id  uuid not null references public.people(id),
  location_id   uuid references public.stock_locations(id),  -- where the goods must arrive
  site_contact  text,
  access_note   text,
  receiver_id   uuid references public.people(id),
  alternate_id  uuid references public.people(id),
  state         text not null default 'draft' check (state in ('draft', 'sent')),
  created_at    timestamptz not null default now(),
  updated_at    timestamptz not null default now(),
  constraint buy_requests_receiver_ck check (alternate_id is null or alternate_id is distinct from receiver_id)
);
create index buy_requests_requester_idx on public.buy_requests (requester_id);
create index buy_requests_project_idx on public.buy_requests (project_id) where project_id is not null;
create trigger buy_requests_touch before update on public.buy_requests for each row execute function app.touch_updated_at();

create table public.buy_needs (
  id               uuid primary key default gen_random_uuid(),
  ref              text not null unique,                     -- the permanent requirement number
  request_id       uuid not null references public.buy_requests(id),
  project_id       uuid references public.projects(id),
  package_id       uuid references public.work_packages(id),
  budget_id        uuid references public.buy_budgets(id),
  kind             text not null default 'goods' check (kind in ('goods', 'service')),
  item_id          uuid references public.stock_items(id),
  description      text not null,
  specification    text not null,
  spec_document_id uuid references public.documents(id),
  spec_revision_id uuid references public.document_revisions(id),
  quantity         numeric(18, 4) not null check (quantity > 0),
  unit             text not null,
  boq_ref          text,
  boq_quantity     numeric(18, 4),
  beyond_reason    text,
  needed_on        date not null,
  latest_on        date,
  lead_days        int check (lead_days >= 0),
  priority         text not null default 'normal' check (priority in ('normal', 'urgent')),
  delay_effect     text,
  est_amount       numeric(18, 2),                           -- unknown stays null
  est_currency     text,
  suggested        text,
  sole_reason      text,
  overlap_reason   text,
  technical        boolean not null,
  routine_reason   text,
  state            text not null default 'draft' check (state in ('draft', 'review', 'returned', 'cleared', 'cancelled')),
  decision_note    text,
  cancel_reason    text,
  demand_id        uuid references public.stock_demands(id), -- the store's side of the same need (S07)
  stock_quantity   numeric(18, 4) not null default 0,        -- cost centre needs: covered from company stock
  stock_note       text,
  version          int not null default 1,
  created_at       timestamptz not null default now(),
  updated_at       timestamptz not null default now(),
  constraint buy_needs_route_ck check (technical or routine_reason is not null),
  constraint buy_needs_dates_ck check (latest_on is null or latest_on >= needed_on)
);
create index buy_needs_request_idx on public.buy_needs (request_id);
create index buy_needs_project_idx on public.buy_needs (project_id) where project_id is not null;
create index buy_needs_item_idx on public.buy_needs (item_id) where item_id is not null;
create index buy_needs_demand_idx on public.buy_needs (demand_id) where demand_id is not null;
create trigger buy_needs_touch before update on public.buy_needs for each row execute function app.touch_updated_at();

-- Units of an open delivery promised to a need, besides the order lines written for it.
create table public.buy_inbound (
  id           uuid primary key default gen_random_uuid(),
  need_id      uuid not null references public.buy_needs(id),
  supply_id    uuid not null references public.stock_supplies(id),
  quantity     numeric(18, 4) not null check (quantity > 0),
  plan         text check (plan in ('expedite', 'transfer', 'resequence', 'replace')),
  plan_note    text,
  plan_by      uuid references public.people(id),
  released_at  timestamptz,
  created_by   uuid not null references public.people(id),
  created_at   timestamptz not null default now(),
  unique (need_id, supply_id)
);
create index buy_inbound_supply_idx on public.buy_inbound (supply_id) where released_at is null;

-- ---------------------------------------------------------------------------------------------
-- Sourcing (F03), offers (F04, F05)
-- ---------------------------------------------------------------------------------------------
create table public.buy_rounds (
  id             uuid primary key default gen_random_uuid(),
  ref            text not null unique,
  title          text not null,
  project_id     uuid references public.projects(id),
  state          text not null default 'draft' check (state in ('draft', 'review', 'open', 'awarded', 'cancelled')),
  instruction_id uuid,                                       -- the approved instruction in force
  close_reason   text,
  created_by     uuid not null references public.people(id),
  created_at     timestamptz not null default now(),
  updated_at     timestamptz not null default now()
);
create index buy_rounds_project_idx on public.buy_rounds (project_id) where project_id is not null;
create trigger buy_rounds_touch before update on public.buy_rounds for each row execute function app.touch_updated_at();

create table public.buy_round_lines (
  id         uuid primary key default gen_random_uuid(),
  round_id   uuid not null references public.buy_rounds(id),
  need_id    uuid not null references public.buy_needs(id),
  need_version int not null,
  quantity   numeric(18, 4) not null check (quantity > 0),
  unique (round_id, need_id)
);
create index buy_round_lines_need_idx on public.buy_round_lines (need_id);

create table public.buy_instructions (
  id               uuid primary key default gen_random_uuid(),
  round_id         uuid not null references public.buy_rounds(id),
  version          int not null,
  min_offers       int not null check (min_offers >= 1),     -- distinct suppliers for each line
  suppliers        jsonb not null default '[]'::jsonb,       -- [{supplier_id, rule: may|invite|offer}]
  partial_ok       boolean not null default false,
  alternatives_ok  boolean not null default false,
  currency         text not null check (currency ~ '^[A-Z]{3}$'),   -- comparison and budget currency
  rates            jsonb not null default '[]'::jsonb,       -- [{currency, rate, on, source}] comparison currency per unit
  tax_basis        text not null check (tax_basis in ('included', 'excluded')),
  delivery_point   text not null,
  terms            text,
  budget_basis     text not null,
  respond_by       date not null,
  compare_by       date,
  accountant_id    uuid not null references public.people(id),
  backup_id        uuid references public.people(id),
  escalate_to      uuid references public.people(id),
  exception_kind   text check (exception_kind in ('single_source', 'emergency', 'no_response', 'excused', 'other')),
  exception_reason text,
  review_on        date,                                     -- emergency purchases are reviewed afterwards
  state            text not null default 'review' check (state in ('review', 'approved', 'returned', 'replaced')),
  created_by       uuid not null references public.people(id),
  created_at       timestamptz not null default now(),
  decided_at       timestamptz,
  unique (round_id, version),
  constraint buy_instructions_backup_ck check (backup_id is null or backup_id <> accountant_id),
  constraint buy_instructions_exception_ck check (exception_kind is null or exception_reason is not null)
);
alter table public.buy_rounds add constraint buy_rounds_instruction_fk foreign key (instruction_id) references public.buy_instructions(id);

create table public.buy_invitations (
  round_id    uuid not null references public.buy_rounds(id),
  supplier_id uuid not null references public.buy_suppliers(id),
  invited_on  date,
  channel     text,
  invited_by  uuid references public.people(id),
  declined_on date,
  decline_note text,
  primary key (round_id, supplier_id)
);

create table public.buy_offers (
  id              uuid primary key default gen_random_uuid(),
  ref             text not null unique,
  round_id        uuid not null references public.buy_rounds(id),
  supplier_id     uuid not null references public.buy_suppliers(id),
  revision_no     int not null,
  is_current      boolean not null default true,
  withdrawn_reason text,
  quote_no        text not null,
  issued_on       date not null,
  expires_on      date,                                      -- unknown validity cannot be awarded
  currency        text not null check (currency ~ '^[A-Z]{3}$'),
  tax_basis       text not null check (tax_basis in ('included', 'excluded', 'unknown')),
  discount        numeric(18, 2) not null default 0 check (discount >= 0),
  costs           jsonb not null default '[]'::jsonb,        -- [{kind, status: included|known|estimate|unknown, amount, payee: supplier|other}]
  delivery_point  text,
  payment_terms   text,
  warranty        text,
  exclusions      text,
  arrives_on      date,
  date_basis      text check (date_basis in ('estimate', 'confirmed')),
  document_id     uuid not null references public.documents(id),
  revision_id     uuid not null references public.document_revisions(id),
  extract_id      uuid references public.documents(id),      -- technical pages without prices
  created_by      uuid not null references public.people(id),
  created_at      timestamptz not null default now(),
  unique (round_id, supplier_id, revision_no)
);
create unique index buy_offers_one_current on public.buy_offers (round_id, supplier_id) where is_current;

create table public.buy_offer_lines (
  id             uuid primary key default gen_random_uuid(),
  offer_id       uuid not null references public.buy_offers(id),
  round_line_id  uuid not null references public.buy_round_lines(id),
  model          text not null,
  substitute     boolean not null default false,
  units          numeric(18, 4) not null check (units > 0),          -- offered units
  unit_name      text not null,
  factor         numeric(18, 6) not null default 1 check (factor > 0),  -- our units in one offered unit
  pack           numeric(18, 4) not null default 1 check (pack > 0),    -- offered units per carton
  min_units      numeric(18, 4) not null default 0,
  unit_price     numeric(18, 4) not null check (unit_price >= 0),
  tech_state     text not null default 'pending' check (tech_state in ('pending', 'review', 'compliant', 'clarify', 'substitute', 'accepted', 'failed', 'not_needed')),
  tech_proposed  text check (tech_proposed in ('compliant', 'clarify', 'substitute', 'accepted', 'failed')),
  tech_note      text,
  tech_by        uuid references public.people(id),          -- the engineer
  decided_by     uuid references public.people(id),          -- the technical approver (F05)
  decided_at     timestamptz,
  unique (offer_id, round_line_id)
);
create index buy_offer_lines_round_line_idx on public.buy_offer_lines (round_line_id);

-- ---------------------------------------------------------------------------------------------
-- Orders (F06, F07), changes and the money terms
-- ---------------------------------------------------------------------------------------------
create table public.buy_orders (
  id               uuid primary key default gen_random_uuid(),
  ref              text not null unique,                     -- the award proposal
  po_no            text unique,                              -- given once, at approval
  round_id         uuid not null references public.buy_rounds(id),
  offer_id         uuid not null references public.buy_offers(id),
  supplier_id      uuid not null references public.buy_suppliers(id),
  project_id       uuid references public.projects(id),
  currency         text not null,
  tax_basis        text not null,
  budget_currency  text not null,
  rate             numeric(18, 8) not null check (rate > 0), -- budget currency for one unit of the order currency
  total            numeric(18, 2) not null default 0,
  rationale        text not null,
  surplus_reason   text,
  estimate_note    text,                                     -- unknown costs accepted as an estimate
  estimate_limit   numeric(18, 2),
  estimate_owner   uuid references public.people(id),
  delivery_point   text not null,
  delivery_term    text,                                     -- agreed term, named place and edition
  location_id      uuid references public.stock_locations(id),
  promised_on      date not null,                            -- the original agreed date is never overwritten
  revised_on       date,
  buyer_id         uuid not null references public.people(id),
  past_buyers      uuid[] not null default '{}',
  coordinator_id   uuid references public.people(id),
  backup_id        uuid references public.people(id),
  international    boolean not null default false,
  factory_check    boolean not null default false,           -- PR13 before anything ships
  needs_signature  boolean not null default false,
  state            text not null default 'review' check (state in ('review', 'returned', 'approved', 'placed', 'confirmed', 'held', 'closed', 'cancelled')),
  hold_reason      text,
  version          int not null default 1,
  sent_on          date, sent_channel text, sent_to text, sent_by uuid references public.people(id), sent_document_id uuid references public.documents(id), signed_by uuid references public.people(id),
  confirmed_on     date, confirm_ref text, confirm_document_id uuid references public.documents(id),
  warranty_owner   uuid references public.people(id),
  service_on       date,
  close_note       text,
  created_by       uuid not null references public.people(id),
  approved_at      timestamptz,
  closed_at        timestamptz,
  created_at       timestamptz not null default now(),
  updated_at       timestamptz not null default now(),
  constraint buy_orders_po_ck check (state in ('review', 'returned') or po_no is not null or state = 'cancelled')
);
create index buy_orders_project_idx on public.buy_orders (project_id) where project_id is not null;
create index buy_orders_supplier_idx on public.buy_orders (supplier_id);
create index buy_orders_round_idx on public.buy_orders (round_id);
create index buy_orders_buyer_idx on public.buy_orders (buyer_id);
create trigger buy_orders_touch before update on public.buy_orders for each row execute function app.touch_updated_at();

create table public.buy_order_lines (
  id             uuid primary key default gen_random_uuid(),
  order_id       uuid not null references public.buy_orders(id),
  line_no        int not null,
  kind           text not null check (kind in ('goods', 'service', 'charge')),
  offer_line_id  uuid references public.buy_offer_lines(id),
  item_id        uuid references public.stock_items(id),
  description    text not null,
  unit           text not null,
  quantity       numeric(18, 4) not null check (quantity >= 0),
  first_quantity numeric(18, 4) not null,                    -- as first approved
  unit_price     numeric(18, 6) not null,                    -- for one of our units
  total          numeric(18, 2) not null,
  supply_id      uuid unique references public.stock_supplies(id),
  unique (order_id, line_no)
);
create index buy_order_lines_offer_idx on public.buy_order_lines (offer_line_id) where offer_line_id is not null;

-- Which need each ordered unit serves. Units beyond the need are kept apart as surplus.
create table public.buy_allocations (
  id        uuid primary key default gen_random_uuid(),
  line_id   uuid not null references public.buy_order_lines(id),
  need_id   uuid references public.buy_needs(id),            -- null: surplus of a pack
  quantity  numeric(18, 4) not null check (quantity >= 0),
  plan      text check (plan in ('expedite', 'transfer', 'resequence', 'replace')),
  plan_note text,
  plan_by   uuid references public.people(id)
);
create unique index buy_allocations_key on public.buy_allocations (line_id, coalesce(need_id, '00000000-0000-0000-0000-000000000000'::uuid));
create index buy_allocations_need_idx on public.buy_allocations (need_id) where need_id is not null;

create or replace function app.buy_check_allocation()
returns trigger language plpgsql security definer set search_path = '' as $$
declare v_line uuid := case when tg_table_name = 'buy_order_lines' then coalesce(to_jsonb(new) ->> 'id', to_jsonb(old) ->> 'id') else coalesce(to_jsonb(new) ->> 'line_id', to_jsonb(old) ->> 'line_id') end::uuid; l public.buy_order_lines; v numeric;
begin
  select * into l from public.buy_order_lines where id = v_line;
  if not found or l.kind = 'charge' then return null; end if;
  select coalesce(sum(quantity), 0) into v from public.buy_allocations where line_id = v_line;
  if v <> l.quantity then raise exception 'Allocations of order line % add up to %, not %', l.line_no, v, l.quantity; end if;
  return null;
end $$;
create constraint trigger buy_allocations_sum after insert or update or delete on public.buy_allocations deferrable initially deferred for each row execute function app.buy_check_allocation();
create constraint trigger buy_order_lines_sum after insert or update on public.buy_order_lines deferrable initially deferred for each row execute function app.buy_check_allocation();

create table public.buy_terms (
  id        uuid primary key default gen_random_uuid(),
  order_id  uuid not null references public.buy_orders(id),
  no        int not null,
  name      text not null,
  kind      text not null check (kind in ('deposit', 'dispatch', 'receipt', 'other')),
  percent   numeric(9, 4) not null check (percent > 0 and percent <= 100),
  amount    numeric(18, 2) not null,
  condition text,                                            -- guarantee or safeguard that must be on file
  unique (order_id, no)
);

create table public.buy_changes (
  id          uuid primary key default gen_random_uuid(),
  ref         text not null unique,
  order_id    uuid not null references public.buy_orders(id),
  kind        text not null check (kind in ('amend', 'cancel')),
  reason      text not null,
  technical   boolean not null default false,
  proposed    jsonb not null,
  before      jsonb not null,
  retained    numeric(18, 2) not null default 0,             -- kept by the supplier after a cancellation
  document_id uuid references public.documents(id),
  state       text not null default 'review' check (state in ('review', 'approved', 'refused')),
  created_by  uuid not null references public.people(id),
  created_at  timestamptz not null default now(),
  decided_at  timestamptz
);
create unique index buy_changes_one_open on public.buy_changes (order_id) where state = 'review';

-- ---------------------------------------------------------------------------------------------
-- Factory, shipment, clearance and landed cost
-- ---------------------------------------------------------------------------------------------
create table public.buy_steps (
  id           uuid primary key default gen_random_uuid(),
  order_id     uuid references public.buy_orders(id),
  shipment_id  uuid,
  no           int not null,
  name         text not null,
  kind         text not null check (kind in ('sample', 'production', 'inspection', 'packing', 'collection', 'transport', 'documents', 'clearance', 'inland', 'other')),
  days         int check (days >= 0),
  working_days boolean not null default false,
  beside       boolean not null default false,               -- runs beside the step before it
  planned_on   date,                                         -- first promise, kept
  forecast_on  date,
  actual_on    date,
  reported_quantity numeric(18, 4),                          -- as told by the supplier, not verified
  carrier_ref  text,
  note         text,
  document_id  uuid references public.documents(id),
  updated_by   uuid references public.people(id),
  updated_at   timestamptz not null default now(),
  constraint buy_steps_owner_ck check (num_nonnulls(order_id, shipment_id) = 1)
);
create index buy_steps_order_idx on public.buy_steps (order_id) where order_id is not null;
create index buy_steps_shipment_idx on public.buy_steps (shipment_id) where shipment_id is not null;

create table public.buy_inspections (
  id           uuid primary key default gen_random_uuid(),
  ref          text not null unique,
  order_id     uuid not null references public.buy_orders(id),
  line_id      uuid not null references public.buy_order_lines(id),
  order_version int not null,
  lot          text not null,
  passed       numeric(18, 4) not null check (passed >= 0),
  failed       numeric(18, 4) not null default 0 check (failed >= 0),
  test_note    text not null,
  retest_of    uuid references public.buy_inspections(id),
  document_id  uuid not null references public.documents(id),
  state        text not null default 'review' check (state in ('review', 'approved', 'returned')),
  inspector_id uuid not null references public.people(id),
  created_at   timestamptz not null default now(),
  decided_at   timestamptz,
  constraint buy_inspections_some_ck check (passed + failed > 0)
);
create index buy_inspections_line_idx on public.buy_inspections (line_id);

create table public.buy_shipments (
  id             uuid primary key default gen_random_uuid(),
  ref            text not null unique,
  title          text not null,
  mode           text not null check (mode in ('road', 'sea', 'air', 'courier', 'mixed')),
  forwarder      text,
  origin         text not null,
  destination    text not null,
  carrier_ref    text,
  coordinator_id uuid not null references public.people(id),
  backup_id      uuid references public.people(id),
  processor_id   uuid references public.people(id),
  planned_on     date not null,                              -- first planned arrival, kept
  forecast_on    date not null,
  arrived_on     date,
  state          text not null default 'planned' check (state in ('planned', 'released', 'moving', 'arrived', 'closed', 'cancelled')),
  release_note   text,
  released_by    uuid references public.people(id),
  dispatched_on  date,
  created_by     uuid not null references public.people(id),
  created_at     timestamptz not null default now(),
  updated_at     timestamptz not null default now(),
  constraint buy_shipments_backup_ck check (backup_id is null or backup_id <> coordinator_id)
);
create trigger buy_shipments_touch before update on public.buy_shipments for each row execute function app.touch_updated_at();
alter table public.buy_steps add constraint buy_steps_shipment_fk foreign key (shipment_id) references public.buy_shipments(id);

create table public.buy_lots (
  id          uuid primary key default gen_random_uuid(),
  shipment_id uuid not null references public.buy_shipments(id),
  line_id     uuid not null references public.buy_order_lines(id),
  quantity    numeric(18, 4) not null check (quantity > 0),
  replacement boolean not null default false,                -- free replacement of rejected units
  marks       text not null,
  packages    numeric(18, 4) check (packages > 0),
  net_kg      numeric(18, 4) check (net_kg > 0),
  gross_kg    numeric(18, 4) check (gross_kg > 0),
  volume_m3   numeric(18, 6) check (volume_m3 > 0),
  handling    text,
  unique (shipment_id, line_id, marks)
);
create index buy_lots_line_idx on public.buy_lots (line_id);

create table public.buy_papers (
  id          uuid primary key default gen_random_uuid(),
  shipment_id uuid not null references public.buy_shipments(id),
  name        text not null,
  source      text,                                          -- who says it is required, and since when
  effective_on date,
  state       text not null default 'open' check (state in ('open', 'verified', 'not_required')),
  document_id uuid references public.documents(id),
  note        text,
  checked_by  uuid references public.people(id),
  checked_at  timestamptz,
  unique (shipment_id, name)
);

create table public.buy_charges (
  id           uuid primary key default gen_random_uuid(),
  ref          text not null unique,
  shipment_id  uuid not null references public.buy_shipments(id),
  kind         text not null check (kind in ('freight', 'insurance', 'assessment', 'clearance', 'handling', 'inland', 'tax', 'other')),
  description  text not null,
  supplier_id  uuid references public.buy_suppliers(id),     -- who is paid. Never the factory order.
  stage        text not null check (stage in ('estimate', 'forecast', 'actual')),
  amount       numeric(18, 2) not null check (amount >= 0),
  currency     text not null check (currency ~ '^[A-Z]{3}$'),
  rate         numeric(18, 8) not null check (rate > 0),
  rate_on      date not null,
  rate_source  text not null,
  recoverable  numeric(18, 2) not null default 0 check (recoverable >= 0),  -- confirmed by Finance
  basis        text not null check (basis in ('weight', 'volume', 'value', 'packages', 'direct')),
  line_id      uuid references public.buy_order_lines(id),   -- direct charges only
  override_reason text,
  replaces_id  uuid references public.buy_charges(id),
  document_id  uuid references public.documents(id),
  state        text not null default 'review' check (state in ('review', 'approved', 'returned', 'replaced')),
  created_by   uuid not null references public.people(id),
  created_at   timestamptz not null default now(),
  decided_at   timestamptz,
  constraint buy_charges_recoverable_ck check (recoverable <= amount),
  constraint buy_charges_direct_ck check ((basis = 'direct') = (line_id is not null))
);
create index buy_charges_shipment_idx on public.buy_charges (shipment_id);

create table public.buy_shares (
  charge_id uuid not null references public.buy_charges(id),
  line_id   uuid not null references public.buy_order_lines(id),
  measure   numeric(24, 8) not null,
  amount    numeric(18, 2) not null,                         -- in the budget currency
  primary key (charge_id, line_id)
);
create index buy_shares_line_idx on public.buy_shares (line_id);

-- Verified completion of services. Never a stock entry.
create table public.buy_acceptances (
  id          uuid primary key default gen_random_uuid(),
  line_id     uuid not null references public.buy_order_lines(id),
  quantity    numeric(18, 4) not null check (quantity > 0),
  period      text not null,
  deliverable text not null,
  document_id uuid not null references public.documents(id),
  accepted_by uuid not null references public.people(id),
  accepted_at timestamptz not null default now()
);
create index buy_acceptances_line_idx on public.buy_acceptances (line_id);

-- ---------------------------------------------------------------------------------------------
-- Invoices, payments, employee money, credits
-- ---------------------------------------------------------------------------------------------
create table public.buy_invoices (
  id            uuid primary key default gen_random_uuid(),
  ref           text not null unique,
  supplier_id   uuid not null references public.buy_suppliers(id),
  order_id      uuid references public.buy_orders(id),
  charge_id     uuid references public.buy_charges(id),
  number        text not null,
  issued_on     date not null,
  due_on        date,
  currency      text not null check (currency ~ '^[A-Z]{3}$'),
  amount        numeric(18, 2) not null check (amount > 0),
  document_id   uuid not null references public.documents(id),
  duplicate_of  uuid references public.buy_invoices(id),
  matched_amount numeric(18, 2) not null default 0,
  state         text not null default 'registered' check (state in ('registered', 'held', 'review', 'matched', 'cancelled')),
  note          text,
  created_by    uuid not null references public.people(id),
  created_at    timestamptz not null default now(),
  constraint buy_invoices_for_ck check (num_nonnulls(order_id, charge_id) = 1)
);
create index buy_invoices_supplier_idx on public.buy_invoices (supplier_id);
create index buy_invoices_order_idx on public.buy_invoices (order_id) where order_id is not null;

create table public.buy_invoice_lines (
  invoice_id uuid not null references public.buy_invoices(id),
  line_id    uuid not null references public.buy_order_lines(id),
  quantity   numeric(18, 4) not null check (quantity > 0),
  amount     numeric(18, 2) not null check (amount >= 0),
  matched_quantity numeric(18, 4) not null default 0,
  matched_amount   numeric(18, 2) not null default 0,
  primary key (invoice_id, line_id)
);
create index buy_invoice_lines_line_idx on public.buy_invoice_lines (line_id);

-- Money given to an employee. Not a supplier deposit.
create table public.buy_advances (
  id          uuid primary key default gen_random_uuid(),
  ref         text not null unique,
  holder_id   uuid not null references public.people(id),
  order_id    uuid references public.buy_orders(id),
  budget_id   uuid references public.buy_budgets(id),        -- processing duties without an order
  purpose     text not null,
  currency    text not null,
  amount      numeric(18, 2) not null check (amount > 0),
  settle_by   date not null,
  state       text not null default 'review' check (state in ('review', 'refused', 'approved', 'open', 'settled')),
  created_at  timestamptz not null default now(),
  constraint buy_advances_for_ck check (num_nonnulls(order_id, budget_id) = 1)
);
create index buy_advances_holder_idx on public.buy_advances (holder_id);
create index buy_advances_order_idx on public.buy_advances (order_id) where order_id is not null;

-- What the employee spent or gave back. It counts only after an independent check (F10).
create table public.buy_settlements (
  id           uuid primary key default gen_random_uuid(),
  ref          text not null unique,
  kind         text not null check (kind in ('expense', 'cash', 'claim')),
  advance_id   uuid references public.buy_advances(id),
  order_id     uuid references public.buy_orders(id),
  person_id    uuid not null references public.people(id),
  amount       numeric(18, 2) not null check (amount > 0),
  currency     text not null,
  category     text,
  supplier     text,
  receipt_no   text,
  spent_on     date not null,
  method       text,
  original     boolean not null default true,                -- the original receipt is held
  line_id      uuid references public.buy_order_lines(id),
  quantity     numeric(18, 4),
  prior_note   text,                                         -- claims: the earlier authorization
  document_id  uuid not null references public.documents(id),
  state        text not null default 'reported' check (state in ('reported', 'verified', 'disputed', 'refused')),
  decision_note text,
  decided_by   uuid references public.people(id),
  decided_at   timestamptz,
  created_at   timestamptz not null default now(),
  constraint buy_settlements_for_ck check ((kind = 'claim') = (advance_id is null))
);
create index buy_settlements_advance_idx on public.buy_settlements (advance_id) where advance_id is not null;
create index buy_settlements_order_idx on public.buy_settlements (order_id) where order_id is not null;

create table public.buy_payments (
  id            uuid primary key default gen_random_uuid(),
  ref           text not null unique,
  kind          text not null check (kind in ('supplier', 'charge', 'advance', 'claim')),
  order_id      uuid references public.buy_orders(id),
  term_id       uuid references public.buy_terms(id),
  invoice_id    uuid references public.buy_invoices(id),
  charge_id     uuid references public.buy_charges(id),
  advance_id    uuid references public.buy_advances(id),
  settlement_id uuid references public.buy_settlements(id),
  supplier_id   uuid references public.buy_suppliers(id),
  payee_id      uuid references public.buy_payees(id),
  person_id     uuid references public.people(id),
  project_id    uuid references public.projects(id),
  amount        numeric(18, 2) not null check (amount > 0),
  currency      text not null,
  reason        text not null,
  order_version int,
  document_id   uuid references public.documents(id),
  state         text not null default 'review' check (state in ('review', 'returned', 'approved', 'held', 'unclear', 'reported', 'paid', 'cancelled')),
  hold_reason   text,
  paid_on       date, bank_ref text, fee numeric(18, 2), proof_document_id uuid references public.documents(id),
  reported_by   uuid references public.people(id),
  created_by    uuid not null references public.people(id),
  created_at    timestamptz not null default now(),
  updated_at    timestamptz not null default now()
);
create index buy_payments_order_idx on public.buy_payments (order_id) where order_id is not null;
create index buy_payments_supplier_idx on public.buy_payments (supplier_id) where supplier_id is not null;
create index buy_payments_state_idx on public.buy_payments (state);
create trigger buy_payments_touch before update on public.buy_payments for each row execute function app.touch_updated_at();

create table public.buy_cases (
  id          uuid primary key default gen_random_uuid(),
  ref         text not null unique,
  order_id    uuid not null references public.buy_orders(id),
  line_id     uuid references public.buy_order_lines(id),
  shipment_id uuid references public.buy_shipments(id),
  kind        text not null check (kind in ('shortage', 'rejected', 'excess', 'damage', 'delay', 'difference', 'recovery', 'other')),
  title       text not null,
  quantity    numeric(18, 4),
  amount      numeric(18, 2),
  owner_id    uuid not null references public.people(id),
  due_on      date not null,
  next_contact text,
  remedy      text check (remedy in ('replacement', 'return', 'concession', 'credit', 'refund', 'cancellation', 'none')),
  remedy_note text,
  document_id uuid references public.documents(id),
  state       text not null default 'open' check (state in ('open', 'review', 'agreed', 'closed')),
  resolution  text,
  opened_by   uuid not null references public.people(id),
  opened_at   timestamptz not null default now(),
  closed_by   uuid references public.people(id),
  closed_at   timestamptz
);
create index buy_cases_order_idx on public.buy_cases (order_id);

-- A credit lowers what is owed. A refund is cash coming back for a credit already given.
create table public.buy_credits (
  id          uuid primary key default gen_random_uuid(),
  ref         text not null unique,
  order_id    uuid not null references public.buy_orders(id),
  case_id     uuid references public.buy_cases(id),
  kind        text not null check (kind in ('credit', 'refund')),
  amount      numeric(18, 2) not null check (amount > 0),
  currency    text not null,
  reference   text not null,
  dated_on    date not null,
  document_id uuid not null references public.documents(id),
  state       text not null default 'review' check (state in ('review', 'verified', 'refused')),
  created_by  uuid not null references public.people(id),
  created_at  timestamptz not null default now()
);
create index buy_credits_order_idx on public.buy_credits (order_id);

-- Which cash or credit settles which invoice. An earlier deposit is used here, never paid again.
create table public.buy_applications (
  id         uuid primary key default gen_random_uuid(),
  invoice_id uuid not null references public.buy_invoices(id),
  payment_id uuid references public.buy_payments(id),
  credit_id  uuid references public.buy_credits(id),
  amount     numeric(18, 2) not null check (amount > 0),
  created_by uuid not null references public.people(id),
  created_at timestamptz not null default now(),
  constraint buy_applications_source_ck check (num_nonnulls(payment_id, credit_id) = 1)
);
create index buy_applications_invoice_idx on public.buy_applications (invoice_id);
create index buy_applications_payment_idx on public.buy_applications (payment_id) where payment_id is not null;

create table public.buy_postings (
  id          bigint generated always as identity primary key,
  budget_id   uuid not null references public.buy_budgets(id),
  kind        text not null check (kind in ('commit', 'recognise')),
  amount      numeric(18, 2) not null,                       -- signed, in the budget currency
  order_id    uuid references public.buy_orders(id),
  source_type text not null,
  source_id   uuid not null,
  reason      text not null,
  actor_id    uuid not null references public.people(id),
  posted_at   timestamptz not null default now()
);
create index buy_postings_budget_idx on public.buy_postings (budget_id);
create index buy_postings_order_idx on public.buy_postings (order_id) where order_id is not null;
create index buy_postings_source_idx on public.buy_postings (source_type, source_id);
create trigger buy_postings_immutable before update or delete on public.buy_postings for each row execute function app.block_mutation();

-- Units that arrived for a need stay reserved for it.
alter table public.stock_reservations add column supply_id uuid references public.stock_supplies(id);
create index stock_reservations_supply_idx on public.stock_reservations (supply_id) where supply_id is not null;

-- ---------------------------------------------------------------------------------------------
-- People
-- ---------------------------------------------------------------------------------------------
-- Prices, balances and offers (Vol 02 p.6): Finance, the accountants, management and the independent reviewers.
create or replace function app.buy_money(p_person uuid, p_project uuid)
returns boolean language sql stable security definer set search_path = '' as $$
  select app.person_is_active(p_person) and (app.stock_role(p_person, 'ACC', p_project) or app.stock_role(p_person, 'REV', p_project) or app.is_authority_holder(p_person, 'FIN', p_project)
      or app.person_has_role(p_person, 'MGT') or app.person_has_role(p_person, 'AUD'))
$$;

create or replace function app.buy_team(p_person uuid, p_project uuid)
returns boolean language sql stable security definer set search_path = '' as $$
  select app.person_is_active(p_person) and (app.buy_money(p_person, p_project) or (p_project is not null and app.person_can_read_project(p_person, p_project))
      or app.stock_role(p_person, 'STORE', p_project) or app.stock_role(p_person, 'ENG', p_project) or app.is_authority_holder(p_person, 'TEC', p_project))
$$;

create or replace function app.buy_accountant(p_actor uuid, p_project uuid)
returns void language plpgsql stable security definer set search_path = '' as $$
begin
  if not app.stock_role(p_actor, 'ACC', p_project) then perform app.fail('forbidden', 'An accountant assigned to this work does this.'); end if;
end $$;

-- People who bought on this order, now or before. A later change of role does not remove the conflict.
create or replace function app.buy_was_buyer(p_person uuid, p_order uuid)
returns boolean language sql stable security definer set search_path = '' as $$
  select exists (select 1 from public.buy_orders o where o.id = p_order and (o.buyer_id = p_person or o.sent_by = p_person or p_person = any (o.past_buyers)))
$$;

create or replace function app.buy_supplier_name(p_id uuid)
returns text language sql stable security definer set search_path = '' as $$ select coalesce(trading_name, legal_name) from public.buy_suppliers where id = p_id $$;

create or replace function app.buy_evening(p_day date)
returns timestamptz language sql immutable set search_path = '' as $$ select (p_day::timestamp + interval '32 hours') at time zone 'Africa/Addis_Ababa' $$;

-- ---------------------------------------------------------------------------------------------
-- Sums
-- ---------------------------------------------------------------------------------------------
-- Shares of an amount that add up to it exactly. The rest goes to the largest fractions, ties by position.
create or replace function app.split_amount(p_total numeric, p_weights numeric[], p_digits int default 2)
returns numeric[] language plpgsql immutable set search_path = '' as $$
declare v_sum numeric; v_step numeric := power(10::numeric, -p_digits); v_out numeric[]; v_left int; v_abs numeric := abs(p_total);
begin
  select sum(w) into v_sum from unnest(p_weights) w;
  if exists (select 1 from unnest(p_weights) w where w is null or w < 0) or coalesce(v_sum, 0) <= 0 then perform app.fail('invalid_input', 'The amount cannot be shared. A measure is missing or the measures add up to zero.'); end if;
  with e as (select o, v_abs * w / v_sum x from unnest(p_weights) with ordinality z(w, o)), f as (select o, trunc(x, p_digits) b, x - trunc(x, p_digits) r from e),
  g as (select round((v_abs - sum(b)) / v_step)::int n from f), h as (select o, b, row_number() over (order by r desc, o) k from f)
  select array_agg((b + case when k <= (select n from g) then v_step else 0 end) * sign(p_total) order by o) into v_out from h;
  return v_out;
end $$;

-- What a budget line has, has promised and still has.
create or replace function app.budget_figures(p_budget uuid)
returns jsonb language sql stable security definer set search_path = '' as $$
  select jsonb_build_object('amount', b.amount, 'currency', b.currency, 'exposure', x.c, 'recognised', x.r, 'open', x.c - x.r, 'available', b.amount - x.c)
    from public.buy_budgets b, lateral (select coalesce(sum(amount) filter (where kind = 'commit'), 0) c, coalesce(sum(amount) filter (where kind = 'recognise'), 0) r from public.buy_postings where budget_id = b.id) x where b.id = p_budget
$$;

-- Accepted units of an order line: inspected goods, or verified service.
create or replace function app.line_accepted(l public.buy_order_lines)
returns numeric language sql stable security definer set search_path = '' as $$
  select case l.kind when 'goods' then coalesce((select (app.supply_totals(s) ->> 'accepted')::numeric from public.stock_supplies s where s.id = l.supply_id), 0)
      when 'service' then coalesce((select sum(quantity) from public.buy_acceptances where line_id = l.id), 0)
      else (select case when bool_and(app.line_accepted(x) >= x.quantity) then l.quantity else 0 end from public.buy_order_lines x where x.order_id = l.order_id and x.kind <> 'charge') end
$$;

create or replace function app.order_live(p_state text)
returns boolean language sql immutable set search_path = '' as $$ select p_state in ('approved', 'placed', 'confirmed', 'held', 'closed') $$;

-- Units of one claim that will come too late and are not here yet.
create or replace function app.supply_late(p_supply uuid, p_need_on date, p_quantity numeric)
returns numeric language sql stable security definer set search_path = '' as $$
  select coalesce((select case when s.state = 'open' and (s.expected_on is null or s.expected_on > p_need_on or s.expected_on < app.business_date()) then least(p_quantity, (app.supply_totals(s) ->> 'still_needed')::numeric) else 0 end from public.stock_supplies s where s.id = p_supply), 0)
$$;

-- The quantity check of page 5. Late units keep covering the need until somebody decides to replace them.
create or replace function app.need_figures(p_need uuid)
returns jsonb language sql stable security definer set search_path = '' as $$
  with n as (select * from public.buy_needs where id = p_need),
  a as (select a.quantity q, l.supply_id, a.plan, case when l.supply_id is null then 0 else app.supply_late(l.supply_id, n.needed_on, a.quantity) end late
          from n join public.buy_allocations a on a.need_id = n.id join public.buy_order_lines l on l.id = a.line_id join public.buy_orders o on o.id = l.order_id where app.order_live(o.state) and a.quantity > 0
        ),
  i as (select b.quantity q, b.supply_id, b.plan, app.supply_late(b.supply_id, n.needed_on, b.quantity) late from n join public.buy_inbound b on b.need_id = n.id where b.released_at is null),
  c as (select coalesce((select sum(q) from a), 0) ordered, coalesce((select sum(q) from i), 0) inbound, coalesce((select sum(late) from (select * from a union all select * from i) z), 0) late,
          coalesce((select sum(late) from (select * from a union all select * from i) z where plan = 'replace'), 0) replaced, coalesce((select sum(late) from (select * from a union all select * from i) z where plan is null), 0) undecided),
  s as (select case when n.demand_id is null then n.stock_quantity else app.demand_covered(n.demand_id)
            - coalesce((select sum(r.open_quantity + r.used_quantity) from public.stock_reservations r where r.demand_id = n.demand_id and r.supply_id is not null), 0) end stock from n)
  select jsonb_build_object('needed', n.quantity, 'from_stock', s.stock, 'inbound', c.inbound, 'ordered', c.ordered, 'late', c.late, 'late_undecided', c.undecided, 'gap', greatest(n.quantity - s.stock - c.ordered - c.inbound + c.replaced, 0),
      'gap_in_time', greatest(n.quantity - s.stock - c.ordered - c.inbound + c.late, 0), 'as_of', now()) from n, c, s
$$;

-- Free units of an open delivery that no need has claimed.
create or replace function app.supply_unclaimed(p_supply uuid)
returns numeric language sql stable security definer set search_path = '' as $$
  select greatest((app.supply_totals(s) ->> 'still_needed')::numeric - greatest(coalesce((select sum(a.quantity) from public.buy_allocations a join public.buy_order_lines l on l.id = a.line_id where l.supply_id = s.id and a.need_id is not null), 0)
      + coalesce((select sum(quantity) from public.buy_inbound where supply_id = s.id and released_at is null), 0) - coalesce((select sum(quantity) from public.stock_reservations where supply_id = s.id), 0), 0), 0) from public.stock_supplies s where s.id = p_supply
$$;

-- ---------------------------------------------------------------------------------------------
-- Offers compared on the same basis
-- ---------------------------------------------------------------------------------------------
create or replace function app.round_rate(i public.buy_instructions, p_currency text)
returns numeric language sql stable set search_path = '' as $$
  select case when p_currency = i.currency then 1 else (select (r ->> 'rate')::numeric from jsonb_array_elements(i.rates) r where r ->> 'currency' = p_currency limit 1) end
$$;

-- What really has to be bought for a quantity, with whole packs and the minimum order.
create or replace function app.offer_units(l public.buy_offer_lines, p_quantity numeric)
returns numeric language sql immutable set search_path = '' as $$ select ceil(greatest(p_quantity / l.factor, l.min_units) / l.pack) * l.pack $$;

create or replace function app.offer_ok(f public.buy_offers, l public.buy_offer_lines)
returns boolean language sql stable security definer set search_path = '' as $$
  select f.is_current and f.withdrawn_reason is null and coalesce(f.expires_on >= app.business_date(), false) and l.tech_state in ('compliant', 'accepted', 'not_needed')
     and exists (select 1 from public.buy_round_lines r join public.buy_rounds z on z.id = r.round_id join public.buy_instructions i on i.id = z.instruction_id where r.id = l.round_line_id and (i.partial_ok or l.units * l.factor >= r.quantity) and f.tax_basis = i.tax_basis)
$$;

-- Invited, responded, complete and eligible suppliers for one line. Related companies count once.
create or replace function app.round_line_counts(p_line uuid)
returns jsonb language sql stable security definer set search_path = '' as $$
  select jsonb_build_object('invited', (select count(*) from public.buy_invitations v where v.round_id = r.round_id and v.invited_on is not null),
      'responded', (select count(distinct f.supplier_id) from public.buy_offers f join public.buy_offer_lines l on l.offer_id = f.id where l.round_line_id = r.id),
      'complete', (select count(distinct f.supplier_id) from public.buy_offers f join public.buy_offer_lines l on l.offer_id = f.id where l.round_line_id = r.id and f.is_current and f.withdrawn_reason is null and l.units * l.factor >= r.quantity and not exists (select 1 from jsonb_array_elements(f.costs) c where c ->> 'status' = 'unknown')),
      'eligible', (select count(distinct coalesce(s.related_to, s.id)) from public.buy_offers f join public.buy_offer_lines l on l.offer_id = f.id join public.buy_suppliers s on s.id = f.supplier_id where l.round_line_id = r.id and app.offer_ok(f, l)),
      'needed', (select i.min_offers from public.buy_rounds z join public.buy_instructions i on i.id = z.instruction_id where z.id = r.round_id)) from public.buy_round_lines r where r.id = p_line
$$;

-- Named suppliers whose condition is not met. An empty list lets the award go on.
create or replace function app.round_missing(p_round uuid)
returns jsonb language sql stable security definer set search_path = '' as $$
  select coalesce(jsonb_agg(jsonb_build_object('supplier_id', s.id, 'supplier', app.buy_supplier_name(s.id), 'rule', x ->> 'rule', 'declined', v.declined_on is not null)), '[]'::jsonb)
    from public.buy_rounds z join public.buy_instructions i on i.id = z.instruction_id cross join jsonb_array_elements(i.suppliers) x join public.buy_suppliers s on s.id = (x ->> 'supplier_id')::uuid
    left join public.buy_invitations v on v.round_id = z.id and v.supplier_id = s.id
   where z.id = p_round and ((x ->> 'rule' = 'invite' and v.invited_on is null)
      or (x ->> 'rule' = 'offer' and not exists (select 1 from public.buy_offers f join public.buy_offer_lines l on l.offer_id = f.id where f.round_id = z.id and f.supplier_id = s.id and app.offer_ok(f, l))))
$$;

-- ---------------------------------------------------------------------------------------------
-- Money of one order
-- ---------------------------------------------------------------------------------------------
create or replace function app.order_money(p_order uuid)
returns jsonb language sql stable security definer set search_path = '' as $$
  with o as (select * from public.buy_orders where id = p_order),
  p as (select coalesce(sum(amount) filter (where state = 'paid'), 0) paid, coalesce(sum(amount) filter (where state in ('approved', 'held', 'unclear', 'reported')), 0) approved, coalesce(sum(amount) filter (where state = 'review'), 0) asked,
          coalesce(sum(amount) filter (where state = 'paid' and exists (select 1 from public.buy_terms t where t.id = buy_payments.term_id and t.kind = 'deposit')), 0) deposits from public.buy_payments where order_id = p_order and kind = 'supplier'),
  c as (select coalesce(sum(amount) filter (where kind = 'credit' and state = 'verified'), 0) credits, coalesce(sum(amount) filter (where kind = 'refund' and state = 'verified'), 0) refunds from public.buy_credits where order_id = p_order),
  e as (select coalesce(sum(s.amount) filter (where s.state = 'verified'), 0) bought from public.buy_settlements s where s.order_id = p_order and s.kind in ('expense', 'claim') and s.category = 'goods'),
  v as (select coalesce(sum(case when l.quantity = 0 then 0 else round(l.total * least(app.line_accepted(l) / l.quantity, 1), 2) end), 0) accepted from public.buy_order_lines l where l.order_id = p_order),
  i as (select coalesce(sum(amount), 0) invoiced, coalesce(sum(matched_amount), 0) matched from public.buy_invoices where order_id = p_order and state <> 'cancelled')
  select jsonb_build_object('currency', o.currency, 'total', o.total, 'paid', p.paid, 'deposits', p.deposits, 'approved_unpaid', p.approved, 'asked', p.asked, 'credits', c.credits, 'refunds', c.refunds, 'bought', e.bought, 'accepted_value', v.accepted, 'invoiced', i.invoiced, 'matched', i.matched,
      'left_to_pay', o.total - c.credits - e.bought - p.paid - p.approved + c.refunds, 'supplier_owes', greatest(p.paid + e.bought - c.refunds - (o.total - c.credits), 0),
      'paid_not_accepted', greatest(p.paid + e.bought - c.refunds - v.accepted, 0)) from o, p, c, e, v, i
$$;

create or replace function app.advance_balance(p_advance uuid)
returns numeric language sql stable security definer set search_path = '' as $$
  select case when a.state in ('open', 'settled') then a.amount - coalesce((select sum(amount) from public.buy_settlements where advance_id = a.id and state = 'verified'), 0) else 0 end from public.buy_advances a where a.id = p_advance
$$;

-- Bring the postings of an order to its present total. Repeating it changes nothing.
create or replace function app.order_weights(p_order uuid)
returns table (budget_id uuid, weight numeric) language sql stable security definer set search_path = '' as $$
  with a as (select n.budget_id, sum(x.quantity * l.unit_price) w, count(*) c from public.buy_order_lines l join public.buy_allocations x on x.line_id = l.id join public.buy_needs n on n.id = x.need_id where l.order_id = p_order and l.kind <> 'charge' group by 1)
  select a.budget_id, case when (select sum(w) from a) > 0 then a.w else a.c end from a order by a.budget_id
$$;

create or replace function app.order_commit(p_order uuid, p_actor uuid, p_source_type text, p_source uuid, p_reason text)
returns void language plpgsql security definer set search_path = '' as $$
declare o public.buy_orders; v_ids uuid[]; v_w numeric[]; v_parts numeric[]; v_have numeric; k int;
begin
  select * into o from public.buy_orders where id = p_order;
  select array_agg(budget_id), array_agg(weight) into v_ids, v_w from app.order_weights(p_order);
  v_parts := app.split_amount(round((o.total - coalesce((select sum(amount) from public.buy_credits where order_id = o.id and kind = 'credit' and state = 'verified'), 0)) * o.rate, 2), v_w);
  for k in 1 .. cardinality(v_ids) loop
    select coalesce(sum(amount), 0) into v_have from public.buy_postings where order_id = p_order and budget_id = v_ids[k] and kind = 'commit' and source_type <> 'buy_payment';
    if v_parts[k] <> v_have then insert into public.buy_postings (budget_id, kind, amount, order_id, source_type, source_id, reason, actor_id) values (v_ids[k], 'commit', v_parts[k] - v_have, p_order, p_source_type, p_source, p_reason, p_actor); end if;
  end loop;
end $$;

create or replace function app.order_recognise(p_order uuid, p_amount numeric, p_actor uuid, p_source_type text, p_source uuid, p_reason text)
returns void language plpgsql security definer set search_path = '' as $$
declare v_rate numeric; v_ids uuid[]; v_w numeric[]; v_parts numeric[]; k int;
begin
  if p_amount = 0 then return; end if;
  select rate into v_rate from public.buy_orders where id = p_order;
  select array_agg(budget_id), array_agg(weight) into v_ids, v_w from app.order_weights(p_order);
  v_parts := app.split_amount(round(p_amount * v_rate, 2), v_w);
  for k in 1 .. cardinality(v_ids) loop
    if v_parts[k] <> 0 then insert into public.buy_postings (budget_id, kind, amount, order_id, source_type, source_id, reason, actor_id) values (v_ids[k], 'recognise', v_parts[k], p_order, p_source_type, p_source, p_reason, p_actor); end if;
  end loop;
end $$;

-- A case with one named owner. The same trouble opens one case only.
create or replace function app.buy_open_case(p_actor uuid, p_order uuid, p_line uuid, p_kind text, p_title text, p_quantity numeric, p_amount numeric, p_owner uuid, p_due date, p_shipment uuid default null, p_contact text default null, p_document uuid default null)
returns public.buy_cases language plpgsql security definer set search_path = '' as $$
declare c public.buy_cases; o public.buy_orders;
begin
  select * into o from public.buy_orders where id = p_order;
  insert into public.buy_cases (ref, order_id, line_id, shipment_id, kind, title, quantity, amount, owner_id, due_on, next_contact, document_id, opened_by)
  values (app.next_ref('buy_case', 'LC-CLM', 5), p_order, p_line, p_shipment, p_kind, p_title, p_quantity, p_amount, p_owner, coalesce(p_due, app.add_working_days(app.business_date(), app.policy_int('buying.case_days', 5))), p_contact, p_document, p_actor) returning * into c;
  perform app.notify(c.owner_id, 'action', 'A supplier problem needs you', c.title, 'buy_case', c.id, c.ref, 'settle', 'buy-case:' || c.id::text, app.report_cutoff(c.due_on));
  perform app.set_timer('buy_case', c.id, 'due', 'overdue', app.buy_evening(c.due_on));
  perform app.log_event(p_actor, 'PR18.OPEN', 'buy_case', c.id, c.ref, o.project_id, null, 'open', null, c.title, jsonb_build_object('kind', c.kind, 'quantity', c.quantity));
  return c;
end $$;
