-- Volume 17 EX06 and EX07: software products, exact builds, rollout groups, recovery; customers, seats, support.
-- Nothing here operates equipment and no credential is stored.

create table public.sw_products (
  id           uuid primary key default gen_random_uuid(),
  ref          text not null unique,                                   -- never changes, whatever the product is called
  name         text not null,
  purpose      text not null,
  lead_id      uuid not null references public.people(id),
  support_id   uuid not null references public.people(id),
  alternate_id uuid references public.people(id),
  data_classes text not null,
  environments text not null,
  components   text[] not null default '{}',
  stage        text not null default 'idea' check (stage in ('idea', 'discovery', 'prototype', 'trial', 'active', 'restricted', 'retired')),
  created_by   uuid not null references public.people(id),
  created_at   timestamptz not null default now(),
  updated_at   timestamptz not null default now(),
  constraint sw_products_two_ck check (alternate_id is distinct from lead_id)
);
create unique index sw_products_name_key on public.sw_products (lower(name));
create trigger sw_products_touch before update on public.sw_products for each row execute function app.touch_updated_at();
create table public.sw_names (
  id         uuid primary key default gen_random_uuid(),
  product_id uuid not null references public.sw_products(id),
  name       text not null,
  until_at   timestamptz not null default now(),
  changed_by uuid not null references public.people(id)
);
create index sw_names_product_idx on public.sw_names (product_id);
create table public.sw_stages (
  id         uuid primary key default gen_random_uuid(),
  product_id uuid not null references public.sw_products(id),
  from_stage text not null,
  to_stage   text not null,
  decided_on date not null,
  reason     text not null,
  decided_by uuid not null references public.people(id),
  recorded_at timestamptz not null default now()
);
create index sw_stages_product_idx on public.sw_stages (product_id);
create table public.sw_work (
  id           uuid primary key default gen_random_uuid(),
  ref          text not null unique,
  product_id   uuid not null references public.sw_products(id),
  kind         text not null check (kind in ('initiative', 'item')),
  parent_id    uuid references public.sw_work(id),
  title        text not null,
  problem      text not null,
  outcome      text not null,
  scope        text,
  priority     text not null default 'normal' check (priority in ('high', 'normal', 'low')),
  demand       text,                                                   -- customer impact, contract dates, evidence of demand
  effort       text,
  charter_id   uuid references public.projects(id),
  agreement_ref text,
  budget_owner_id uuid references public.people(id),
  starts_on    date,
  target_on    date,
  acceptance   text,
  depends_on_id uuid references public.sw_work(id),
  developer_id uuid references public.people(id),
  reviewer_id  uuid references public.people(id),
  build_id     uuid,
  document_id  uuid references public.documents(id),
  state        text not null default 'idea' check (state in ('idea', 'funded', 'doing', 'review', 'done', 'dropped')),
  note         text,
  created_by   uuid not null references public.people(id),
  created_at   timestamptz not null default now(),
  updated_at   timestamptz not null default now(),
  constraint sw_work_review_ck check (reviewer_id is distinct from developer_id or developer_id is null)
);
create index sw_work_product_idx on public.sw_work (product_id, state);
create index sw_work_parent_idx on public.sw_work (parent_id) where parent_id is not null;
create trigger sw_work_touch before update on public.sw_work for each row execute function app.touch_updated_at();
create table public.sw_builds (
  id          uuid primary key default gen_random_uuid(),
  ref         text not null unique,
  product_id  uuid not null references public.sw_products(id),
  version     text not null,
  source_revision text not null,
  artifact    text not null check (artifact ~ '^[0-9a-f]{64}$'),       -- SHA-256 of the exact installer
  artifact_no int not null default 1,
  environment text not null,
  components  text not null,
  tests       text not null,
  limitations text not null,
  untested    text,                                                    -- hardware links outside the release scope
  rollback_id uuid references public.sw_builds(id),
  rollback_note text,
  created_by  uuid not null references public.people(id),
  created_at  timestamptz not null default now(),
  unique (product_id, version)
);
alter table public.sw_work add constraint sw_work_build_fk foreign key (build_id) references public.sw_builds(id);
create table public.sw_artifacts (                                     -- every file this build ever had
  id        uuid primary key default gen_random_uuid(),
  build_id  uuid not null references public.sw_builds(id),
  no        int not null,
  artifact  text not null,
  reason    text,
  at        timestamptz not null default now(),
  by_id     uuid not null references public.people(id),
  unique (build_id, no)
);
create table public.sw_releases (
  id            uuid primary key default gen_random_uuid(),
  ref           text not null unique,
  product_id    uuid not null references public.sw_products(id),
  build_id      uuid not null references public.sw_builds(id),
  artifact      text not null,                                         -- the file that was assessed
  audience      text not null,
  changes       text not null,
  test_data     text not null,
  window_from   timestamptz not null,
  window_to     timestamptz not null,
  observe_until timestamptz not null,
  operator_id   uuid not null references public.people(id),
  reviewer_id   uuid not null references public.people(id),
  revision      int not null default 1,
  checks        jsonb,                                                 -- independent verification, one result per point
  checked_at    timestamptz,
  document_id   uuid references public.documents(id),
  state         text not null default 'draft' check (state in ('draft', 'review', 'returned', 'approved', 'reassess', 'paused', 'closed')),
  open_group    int not null default 1,
  note          text,
  created_by    uuid not null references public.people(id),
  created_at    timestamptz not null default now(),
  updated_at    timestamptz not null default now(),
  constraint sw_releases_window_ck check (window_to > window_from and observe_until >= window_to),
  constraint sw_releases_people_ck check (reviewer_id <> created_by)
);
create index sw_releases_product_idx on public.sw_releases (product_id);
create index sw_releases_build_idx on public.sw_releases (build_id);
create trigger sw_releases_touch before update on public.sw_releases for each row execute function app.touch_updated_at();

create table public.cu_customers (
  id           uuid primary key default gen_random_uuid(),
  ref          text not null unique,
  name         text not null,
  agreement_ref text not null,
  document_id  uuid references public.documents(id),
  contacts     jsonb not null default '[]'::jsonb,
  owner_id     uuid not null references public.people(id),
  assigned     uuid[] not null default '{}',                           -- the only other people who see this customer
  starts_on    date not null,
  ends_on      date check (ends_on >= starts_on),
  state        text not null default 'checking' check (state in ('checking', 'active', 'leaving', 'closed')),
  verified_by  uuid references public.people(id),
  verified_at  timestamptz,
  verified_note text,
  exit_on      date,
  exit_note    text,
  created_by   uuid not null references public.people(id),
  created_at   timestamptz not null default now(),
  updated_at   timestamptz not null default now()
);
create unique index cu_customers_name_key on public.cu_customers (lower(name)) where state <> 'closed';
create trigger cu_customers_touch before update on public.cu_customers for each row execute function app.touch_updated_at();
create table public.sw_targets (
  id          uuid primary key default gen_random_uuid(),
  release_id  uuid not null references public.sw_releases(id),
  group_no    int not null default 1 check (group_no > 0),
  name        text not null,                                           -- the device or installation
  customer_id uuid references public.cu_customers(id),
  unique (release_id, name)
);
create table public.sw_deployments (
  id         uuid primary key default gen_random_uuid(),
  target_id  uuid not null references public.sw_targets(id),
  attempt    int not null,
  artifact   text not null,
  outcome    text not null check (outcome in ('succeeded', 'failed')),
  version    text,
  report     text not null,
  blocks_reopening boolean not null default false,                     -- the user cannot open earlier work
  at         timestamptz not null,
  by_id      uuid not null references public.people(id),
  unique (target_id, attempt), constraint sw_deployments_block_ck check (not blocks_reopening or outcome = 'failed')
);
create trigger sw_deployments_immutable before update or delete on public.sw_deployments for each row execute function app.block_mutation();
create table public.sw_recoveries (
  id         uuid primary key default gen_random_uuid(),
  release_id uuid not null references public.sw_releases(id),
  target_id  uuid not null references public.sw_targets(id),
  build_id   uuid not null references public.sw_builds(id),
  files_kept boolean not null,
  reopened   boolean not null,
  opened_file text not null,
  confirmed_by text not null,
  note       text not null,
  at         timestamptz not null default now(),
  by_id      uuid not null references public.people(id)
);
create index sw_recoveries_release_idx on public.sw_recoveries (release_id);
create trigger sw_recoveries_immutable before update or delete on public.sw_recoveries for each row execute function app.block_mutation();
create table public.sw_groups (                                        -- expand or pause, each time a dated decision
  id         uuid primary key default gen_random_uuid(),
  release_id uuid not null references public.sw_releases(id),
  decision   text not null check (decision in ('expand', 'pause', 'resume', 'close')),
  group_no   int,
  figures    jsonb not null,
  reason     text not null,
  by_id      uuid not null references public.people(id),
  at         timestamptz not null default now()
);
create index sw_groups_release_idx on public.sw_groups (release_id);

create table public.cu_plans (
  id            uuid primary key default gen_random_uuid(),
  ref           text not null unique,
  product_id    uuid not null references public.sw_products(id),
  name          text not null,
  revision      int not null,
  edition       text,
  basis         text not null check (basis in ('subscription', 'one_time', 'event_fee', 'commission')),
  price         numeric(18, 2) not null check (price >= 0),
  currency      text not null,
  grace_days    int not null default 0 check (grace_days >= 0),
  upgrade       text not null,
  cancellation  text not null,
  support       text not null,
  last_seat     text not null default 'pending' check (last_seat in ('pending', 'declined')), -- what happens to a request nobody has a seat for
  effective_from date not null,
  state         text not null default 'review' check (state in ('review', 'returned', 'approved', 'refused')),
  created_by    uuid not null references public.people(id),
  created_at    timestamptz not null default now(),
  decided_by    uuid references public.people(id),
  decided_at    timestamptz,
  unique (product_id, name, revision)
);
create table public.cu_entitlements (
  id          uuid primary key default gen_random_uuid(),
  ref         text not null unique,
  customer_id uuid not null references public.cu_customers(id),
  plan_id     uuid not null references public.cu_plans(id),
  seats       int not null check (seats > 0),
  starts_on   date not null,
  ends_on     date not null check (ends_on >= starts_on),
  state       text not null default 'review' check (state in ('review', 'returned', 'active', 'ended', 'refused')),
  replaces_id uuid references public.cu_entitlements(id),
  created_by  uuid not null references public.people(id),
  created_at  timestamptz not null default now(),
  decided_by  uuid references public.people(id),
  decided_at  timestamptz
);
create index cu_entitlements_customer_idx on public.cu_entitlements (customer_id);
create index cu_entitlements_plan_idx on public.cu_entitlements (plan_id);
create table public.cu_seats (
  id             uuid primary key default gen_random_uuid(),
  entitlement_id uuid not null references public.cu_entitlements(id),
  holder         text not null,
  holder_key     text not null,
  state          text not null check (state in ('active', 'pending', 'declined', 'released')),
  requested_at   timestamptz not null default now(),
  started_at     timestamptz,
  ended_at       timestamptz,
  end_reason     text,
  replaces_id    uuid references public.cu_seats(id),
  by_id          uuid not null references public.people(id)
);
create unique index cu_seats_one_holder on public.cu_seats (entitlement_id, holder_key) where state in ('active', 'pending');
create table public.cu_billing (
  id             uuid primary key default gen_random_uuid(),
  customer_id    uuid not null references public.cu_customers(id),
  entitlement_id uuid references public.cu_entitlements(id),
  invoice_ref    text not null,
  period         text not null,
  quantity       numeric(18, 4) not null check (quantity > 0),
  currency       text not null,
  amount         numeric(18, 2) not null check (amount >= 0),
  adjustment     numeric(18, 2) not null default 0,
  adjustment_note text,
  due_on         date not null,
  due_basis      text not null,
  recorded_by    uuid not null references public.people(id),
  recorded_at    timestamptz not null default now(),
  checked_by     uuid references public.people(id),
  checked_at     timestamptz,
  unique (customer_id, invoice_ref), constraint cu_billing_adjust_ck check (amount + adjustment >= 0)
);
create table public.cu_receipts (
  id          uuid primary key default gen_random_uuid(),
  billing_id  uuid not null references public.cu_billing(id),
  amount      numeric(18, 2) not null check (amount > 0),
  received_on date not null,
  reference   text not null,
  recorded_by uuid not null references public.people(id),
  recorded_at timestamptz not null default now(),
  unique (billing_id, reference)
);
create table public.cu_renewals (
  id             uuid primary key default gen_random_uuid(),
  entitlement_id uuid not null references public.cu_entitlements(id),
  ends_on        date not null,
  owner_id       uuid not null references public.people(id),
  proposal       text,
  outcome        text check (outcome in ('renewed', 'not_renewed')),
  new_end        date,
  document_id    uuid references public.documents(id),                 -- no paid right grows out of an unverified message
  note           text,
  decided_by     uuid references public.people(id),
  decided_at     timestamptz,
  created_at     timestamptz not null default now(),
  unique (entitlement_id, ends_on)
);
create table public.cu_incidents (
  id          uuid primary key default gen_random_uuid(),
  ref         text not null unique,
  product_id  uuid not null references public.sw_products(id),
  release_id  uuid references public.sw_releases(id),
  version     text not null,
  title       text not null,
  impact      text not null,
  major       boolean not null default false,
  started_at  timestamptz not null,
  owner_id    uuid not null references public.people(id),
  workaround  text not null,
  correction  text,
  fixed_at    timestamptz,
  state       text not null default 'open' check (state in ('open', 'fixed', 'closed')),
  created_by  uuid not null references public.people(id),
  created_at  timestamptz not null default now(),
  closed_by   uuid references public.people(id),
  closed_at   timestamptz
);
create index cu_incidents_open_idx on public.cu_incidents (product_id) where state <> 'closed';
create table public.cu_reports (                                       -- one case per customer. Never shown to another customer's staff
  id          uuid primary key default gen_random_uuid(),
  incident_id uuid not null references public.cu_incidents(id),
  customer_id uuid not null references public.cu_customers(id),
  reporter    text not null,
  channel     text not null,
  summary     text not null,
  owner_id    uuid not null references public.people(id),
  next_response_at timestamptz not null,
  state       text not null default 'open' check (state in ('open', 'recovered')),
  recovered_note text,
  recovered_at timestamptz,
  created_at  timestamptz not null default now(),
  unique (incident_id, customer_id)
);
create index cu_reports_customer_idx on public.cu_reports (customer_id);
create table public.cu_messages (
  id        uuid primary key default gen_random_uuid(),
  report_id uuid not null references public.cu_reports(id),
  body      text not null,
  by_id     uuid not null references public.people(id),
  at        timestamptz not null default now()
);
create index cu_messages_report_idx on public.cu_messages (report_id);

-- ---------------------------------------------------------------------------------------------
-- Product
-- ---------------------------------------------------------------------------------------------
create or replace function app.sw_product(p_id uuid)
returns public.sw_products language plpgsql security definer set search_path = '' as $$
declare s public.sw_products; begin select * into s from public.sw_products where id = p_id for update; if not found then perform app.fail('not_found', 'This item is unavailable.'); end if; return s; end $$;
create or replace function app.sw_leads(p_person uuid, s public.sw_products)
returns boolean language sql immutable set search_path = '' as $$ select coalesce(p_person in (s.lead_id, s.alternate_id), false) $$;
create or replace function app.op_software_product(p_actor uuid, p jsonb)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare s public.sw_products; v_old text;
begin
  perform app.require_fields(p, 'name', 'purpose', 'lead_id', 'support_id', 'data_classes', 'environments');
  if app.j_uuid(p, 'product_id') is not null then s := app.sw_product(app.j_uuid(p, 'product_id')); if not (app.sw_leads(p_actor, s) or app.person_has_role(p_actor, 'MGT')) then perform app.fail('forbidden', 'The product lead changes the product.'); end if;
  else perform app.ex_need(p_actor, 'EX06', p ->> 'name'); end if;
  perform app.eng_person(app.j_uuid(p, 'lead_id'), 'lead'); perform app.eng_person(app.j_uuid(p, 'support_id'), 'support owner');
  if exists (select 1 from public.sw_products where lower(name) = lower(btrim(p ->> 'name')) and id is distinct from s.id) then perform app.fail('duplicate', 'Another product has this name.'); end if;
  if s.id is null then
    insert into public.sw_products (ref, name, purpose, lead_id, support_id, alternate_id, data_classes, environments, components, created_by)
    values (app.next_ref('sw_product', 'LC-PRD', 4), btrim(p ->> 'name'), btrim(p ->> 'purpose'), app.j_uuid(p, 'lead_id'), app.j_uuid(p, 'support_id'), app.j_uuid(p, 'alternate_id'), btrim(p ->> 'data_classes'), btrim(p ->> 'environments'), app.stock_list(p, 'components'), p_actor) returning * into s;
  else
    if s.name <> btrim(p ->> 'name') then v_old := s.name; insert into public.sw_names (product_id, name, changed_by) values (s.id, s.name, p_actor); end if;
    update public.sw_products set name = btrim(p ->> 'name'), purpose = btrim(p ->> 'purpose'), lead_id = app.j_uuid(p, 'lead_id'), support_id = app.j_uuid(p, 'support_id'), alternate_id = app.j_uuid(p, 'alternate_id'), data_classes = btrim(p ->> 'data_classes'), environments = btrim(p ->> 'environments'), components = app.stock_list(p, 'components') where id = s.id;
  end if;
  perform app.log_event(p_actor, 'SW.PRODUCT', 'sw_product', s.id, s.ref, null, v_old, btrim(p ->> 'name')); return jsonb_build_object('product_id', s.id, 'ref', s.ref);
end $$;
create or replace function app.op_software_stage(p_actor uuid, p jsonb)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare s public.sw_products := app.sw_product(app.j_uuid(p, 'product_id')); v text := p ->> 'stage'; v_all text[] := array['idea', 'discovery', 'prototype', 'trial', 'active', 'restricted', 'retired'];
begin
  perform app.require_fields(p, 'stage', 'reason'); if not app.person_has_role(p_actor, 'MGT') then perform app.fail('forbidden', 'Management decides the stage of a product.'); end if;
  if array_position(v_all, v) is null or v = s.stage or not (array_position(v_all, v) = array_position(v_all, s.stage) + 1 or v = 'retired' or (s.stage = 'restricted' and v = 'active')) then perform app.fail('invalid_transition', 'That is not the next stage.'); end if;
  if v = 'retired' and exists (select 1 from public.cu_entitlements e join public.cu_plans q on q.id = e.plan_id where q.product_id = s.id and e.state = 'active') then perform app.fail('policy_hold', 'Customers still have rights to this product.'); end if;
  if v = 'active' and not exists (select 1 from public.sw_releases where product_id = s.id and state in ('approved', 'closed')) then perform app.fail('policy_hold', 'Active support needs an approved release.'); end if;
  if v <> 'retired' then perform app.ex_need(coalesce(case when app.ex_in(p_actor, 'EX06') then p_actor end, s.lead_id), 'EX06', s.name); end if;
  insert into public.sw_stages (product_id, from_stage, to_stage, decided_on, reason, decided_by) values (s.id, s.stage, v, coalesce(app.j_date(p, 'decided_on'), app.business_date()), btrim(p ->> 'reason'), p_actor); update public.sw_products set stage = v where id = s.id;
  perform app.log_event(p_actor, 'SW.STAGE', 'sw_product', s.id, s.ref, null, s.stage, v, null, p ->> 'reason'); return jsonb_build_object('product_id', s.id);
end $$;
-- An idea promises nothing. Management funds an initiative, the lead plans its items.
create or replace function app.op_software_work(p_actor uuid, p jsonb)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare w public.sw_work; s public.sw_products; v_kind text; q public.sw_work;
begin
  if app.j_uuid(p, 'work_id') is not null then select * into w from public.sw_work where id = app.j_uuid(p, 'work_id') for update; s := app.sw_product(w.product_id); v_kind := w.kind; if w.state not in ('idea', 'funded', 'doing') then perform app.fail('invalid_transition', 'This work is finished.'); end if; if not (app.sw_leads(p_actor, s) or (w.created_by = p_actor and w.state = 'idea')) then perform app.fail('forbidden', 'The product lead changes the plan.'); end if;
    if w.kind = 'initiative' and w.state <> 'idea' then perform app.fail('policy_hold', 'This initiative is funded as it stands. Propose a new one.'); end if;
  else s := app.sw_product(app.j_uuid(p, 'product_id')); v_kind := coalesce(app.j_text(p, 'kind'), 'item'); perform app.ex_need(p_actor, 'EX06', s.name); if s.stage = 'retired' then perform app.fail('invalid_transition', 'This product is retired.'); end if; end if;
  perform app.require_fields(p, 'title', 'problem', 'outcome'); if v_kind not in ('initiative', 'item') or coalesce(app.j_text(p, 'priority'), 'normal') not in ('high', 'normal', 'low') then perform app.fail('invalid_input', 'Choose the kind and the priority.'); end if;
  if v_kind = 'initiative' then perform app.require_fields(p, 'budget_owner_id', 'starts_on', 'target_on', 'acceptance', 'demand', 'effort'); if app.j_uuid(p, 'charter_id') is null and app.j_text(p, 'agreement_ref') is null then perform app.fail('missing_fields', 'Link the approved internal project or the verified client agreement.'); end if;
    if app.j_uuid(p, 'charter_id') is not null and not app.person_can_read_project(p_actor, app.j_uuid(p, 'charter_id')) then perform app.fail('not_found', 'This record is unavailable.'); end if; if app.j_date(p, 'target_on') < app.j_date(p, 'starts_on') then perform app.fail('invalid_input', 'The target is before the start.'); end if;
  else if app.j_uuid(p, 'parent_id') is not null and not exists (select 1 from public.sw_work where id = app.j_uuid(p, 'parent_id') and product_id = s.id and kind = 'initiative') then perform app.fail('invalid_input', 'Choose an initiative of this product.'); end if;
    if app.j_uuid(p, 'depends_on_id') is not null then select * into q from public.sw_work where id = app.j_uuid(p, 'depends_on_id') and product_id = s.id; if q.id is null or q.id = w.id or (w.id is not null and q.depends_on_id = w.id) then perform app.fail('invalid_input', 'Choose another item of this product that does not wait for this one.'); end if; end if;
    if app.j_uuid(p, 'developer_id') is not null and app.j_uuid(p, 'developer_id') = app.j_uuid(p, 'reviewer_id') then perform app.fail('invalid_input', 'Another person reviews the work.'); end if; if app.j_uuid(p, 'build_id') is not null and not exists (select 1 from public.sw_builds where id = app.j_uuid(p, 'build_id') and product_id = s.id) then perform app.fail('invalid_input', 'Choose a build of this product.'); end if; end if;
  if w.id is null then insert into public.sw_work (ref, product_id, kind, title, problem, outcome, created_by) values (app.next_ref('sw_work', 'LC-WRK', 5), s.id, v_kind, btrim(p ->> 'title'), btrim(p ->> 'problem'), btrim(p ->> 'outcome'), p_actor) returning * into w; end if;
  update public.sw_work set title = btrim(p ->> 'title'), problem = btrim(p ->> 'problem'), outcome = btrim(p ->> 'outcome'), scope = app.j_text(p, 'scope'), priority = coalesce(app.j_text(p, 'priority'), 'normal'), demand = app.j_text(p, 'demand'), effort = app.j_text(p, 'effort'), charter_id = app.j_uuid(p, 'charter_id'), agreement_ref = app.j_text(p, 'agreement_ref'), budget_owner_id = app.j_uuid(p, 'budget_owner_id'), parent_id = app.j_uuid(p, 'parent_id'),
    starts_on = app.j_date(p, 'starts_on'), target_on = app.j_date(p, 'target_on'), acceptance = app.j_text(p, 'acceptance'), depends_on_id = app.j_uuid(p, 'depends_on_id'), developer_id = app.j_uuid(p, 'developer_id'), reviewer_id = app.j_uuid(p, 'reviewer_id'), build_id = app.j_uuid(p, 'build_id') where id = w.id;
  perform app.log_event(p_actor, 'SW.WORK', 'sw_product', s.id, s.ref, null, null, w.state, null, null, jsonb_build_object('work', w.ref, 'title', p ->> 'title')); return jsonb_build_object('product_id', s.id, 'work_id', w.id);
end $$;
create or replace function app.op_software_move(p_actor uuid, p jsonb)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare w public.sw_work; s public.sw_products; v text := p ->> 'state'; v_lead boolean;
begin
  perform app.require_fields(p, 'work_id', 'state'); select * into w from public.sw_work where id = app.j_uuid(p, 'work_id') for update; s := app.sw_product(w.product_id); v_lead := app.sw_leads(p_actor, s);
  if v = 'funded' then
    if w.state <> 'idea' then perform app.fail('invalid_transition', 'This is already decided.'); end if;
    if w.kind = 'initiative' then if not app.person_has_role(p_actor, 'MGT') then perform app.fail('forbidden', 'Management chooses what to fund.'); end if; if w.created_by = p_actor then perform app.fail('forbidden', 'You proposed this. The other manager decides.'); end if;
    elsif not v_lead then perform app.fail('forbidden', 'The product lead plans an item.'); elsif w.parent_id is not null and (select state from public.sw_work where id = w.parent_id) in ('idea', 'dropped') then perform app.fail('policy_hold', 'Its initiative is not funded.'); end if;
  elsif v = 'doing' then if w.state <> 'funded' and w.state <> 'review' then perform app.fail('invalid_transition', 'This work is not planned yet.'); end if; if not (v_lead or w.developer_id = p_actor or (w.state = 'review' and w.reviewer_id = p_actor)) then perform app.fail('forbidden', 'The developer or the lead starts it.'); end if; if w.kind = 'item' and w.developer_id is null then perform app.fail('missing_fields', 'Name the developer first.'); end if;
    if w.depends_on_id is not null and (select state from public.sw_work where id = w.depends_on_id) <> 'done' then perform app.fail('policy_hold', 'It waits for other work: ' || (select title from public.sw_work where id = w.depends_on_id) || '.'); end if;
  elsif v = 'review' then if w.state <> 'doing' then perform app.fail('invalid_transition', 'This work is not in progress.'); end if; if not (v_lead or w.developer_id = p_actor) then perform app.fail('forbidden', 'The developer presents the work.'); end if; perform app.require_fields(p, 'note'); if w.kind = 'item' and w.reviewer_id is null then perform app.fail('missing_fields', 'Name the reviewer first.'); end if; perform app.stock_evidence(p_actor, app.j_uuid(p, 'document_id'));
  elsif v = 'done' then if w.state <> 'review' then perform app.fail('invalid_transition', 'This work was not presented.'); end if; if (w.kind = 'item' and w.reviewer_id is distinct from p_actor) or (w.kind = 'initiative' and (w.budget_owner_id is distinct from p_actor)) then perform app.fail('forbidden', case w.kind when 'item' then 'The reviewer accepts the work.' else 'The budget owner accepts the result.' end); end if;
    if w.kind = 'initiative' and exists (select 1 from public.sw_work where parent_id = w.id and state not in ('done', 'dropped')) then perform app.fail('policy_hold', 'Items of this initiative are still open.'); end if;
  elsif v = 'dropped' then perform app.require_fields(p, 'note'); if w.state in ('done', 'dropped') then perform app.fail('invalid_transition', 'This work is finished.'); end if; if not (v_lead or app.person_has_role(p_actor, 'MGT') or (w.created_by = p_actor and w.state = 'idea')) then perform app.fail('forbidden', 'The lead drops planned work.'); end if;
  else perform app.fail('invalid_input', 'Choose the next step.'); end if;
  update public.sw_work set state = v, note = coalesce(app.j_text(p, 'note'), note), document_id = coalesce(app.j_uuid(p, 'document_id'), document_id) where id = w.id;
  if v = 'funded' and w.developer_id is not null then perform app.notify(w.developer_id, 'action', 'Product work is planned for you', w.title, 'sw_product', s.id, w.ref, 'work:' || w.id::text, 'sw-work:' || w.id::text, w.target_on::timestamptz); end if;
  if v = 'review' then perform app.notify(coalesce(w.reviewer_id, w.budget_owner_id), 'action', 'Product work waits for your review', w.title, 'sw_product', s.id, w.ref, 'review:' || w.id::text, 'sw-review:' || w.id::text || ':' || extract(epoch from now())::text); end if;
  if v in ('done', 'dropped') then perform app.close_inbox('sw_product', s.id, 'work:' || w.id::text); end if; if w.state = 'review' then perform app.close_inbox('sw_product', s.id, 'review:' || w.id::text); end if;
  perform app.log_event(p_actor, 'SW.WORK', 'sw_product', s.id, s.ref, null, w.state, v, null, app.j_text(p, 'note'), jsonb_build_object('work', w.ref, 'title', w.title)); return jsonb_build_object('product_id', s.id, 'work_id', w.id);
end $$;

-- ---------------------------------------------------------------------------------------------
-- Build and release (X08, A10)
-- ---------------------------------------------------------------------------------------------
create or replace function app.op_software_build(p_actor uuid, p jsonb)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare s public.sw_products := app.sw_product(app.j_uuid(p, 'product_id')); b public.sw_builds; v_mark text := lower(btrim(coalesce(p ->> 'artifact', '')));
begin
  perform app.ex_need(p_actor, 'EX06', s.name); if not (app.stock_role(p_actor, 'DEV') or app.sw_leads(p_actor, s)) then perform app.fail('forbidden', 'A developer records a build.'); end if; perform app.require_fields(p, 'version', 'source_revision', 'artifact', 'environment', 'components', 'tests', 'limitations');
  if v_mark !~ '^[0-9a-f]{64}$' then perform app.fail('invalid_input', 'The file mark is the SHA-256 of the installer: 64 letters and digits.'); end if; if exists (select 1 from public.sw_builds where product_id = s.id and version = btrim(p ->> 'version')) then perform app.fail('duplicate', 'This version already exists.'); end if;
  if app.j_uuid(p, 'rollback_id') is not null then if not exists (select 1 from public.sw_builds where id = app.j_uuid(p, 'rollback_id') and product_id = s.id) then perform app.fail('invalid_input', 'Choose an earlier build of this product.'); end if; elsif app.j_text(p, 'rollback_note') is null then perform app.fail('missing_fields', 'State how a user goes back.'); end if;
  insert into public.sw_builds (ref, product_id, version, source_revision, artifact, environment, components, tests, limitations, untested, rollback_id, rollback_note, created_by) values (app.next_ref('sw_build', 'LC-BLD', 5), s.id, btrim(p ->> 'version'), btrim(p ->> 'source_revision'), v_mark, btrim(p ->> 'environment'), btrim(p ->> 'components'), btrim(p ->> 'tests'), btrim(p ->> 'limitations'), app.j_text(p, 'untested'), app.j_uuid(p, 'rollback_id'), app.j_text(p, 'rollback_note'), p_actor) returning * into b;
  insert into public.sw_artifacts (build_id, no, artifact, by_id) values (b.id, 1, v_mark, p_actor); perform app.log_event(p_actor, 'SW.BUILD', 'sw_product', s.id, s.ref, null, null, b.version, null, null, jsonb_build_object('build', b.ref, 'mark', left(v_mark, 12))); return jsonb_build_object('product_id', s.id, 'build_id', b.id);
end $$;
-- A changed installer is a new thing to assess. Every release of this build stops being approved.
create or replace function app.op_software_artifact(p_actor uuid, p jsonb)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare b public.sw_builds; v_mark text := lower(btrim(coalesce(p ->> 'artifact', ''))); r public.sw_releases; s public.sw_products;
begin
  perform app.require_fields(p, 'build_id', 'artifact', 'reason'); select * into b from public.sw_builds where id = app.j_uuid(p, 'build_id') for update; if b.id is null then perform app.fail('not_found', 'This item is unavailable.'); end if; s := app.sw_product(b.product_id); if not (app.stock_role(p_actor, 'DEV') or app.sw_leads(p_actor, s)) then perform app.fail('forbidden', 'A developer records the changed file.'); end if;
  if v_mark !~ '^[0-9a-f]{64}$' or v_mark = b.artifact then perform app.fail('invalid_input', 'Enter the mark of the changed file.'); end if;
  update public.sw_builds set artifact = v_mark, artifact_no = artifact_no + 1 where id = b.id; insert into public.sw_artifacts (build_id, no, artifact, reason, by_id) values (b.id, b.artifact_no + 1, v_mark, btrim(p ->> 'reason'), p_actor);
  for r in select * from public.sw_releases where build_id = b.id and state in ('review', 'approved', 'paused') loop
    perform app.close_approvals('sw_release', r.id, null, 'invalidated', 'The installer changed.'); update public.sw_releases set state = 'reassess', note = 'The installer changed after it was assessed.', checks = null, checked_at = null where id = r.id;
    perform app.notify(r.created_by, 'action', 'A release must be assessed again', 'The installer changed.', 'sw_release', r.id, r.ref, 'reassess', 'sw-reassess:' || r.id::text || ':' || b.artifact_no::text); perform app.log_event(p_actor, 'SW.RELEASE', 'sw_release', r.id, r.ref, null, r.state, 'reassess', r.revision, p ->> 'reason'); end loop;
  perform app.log_event(p_actor, 'SW.BUILD', 'sw_product', s.id, s.ref, null, left(b.artifact, 12), left(v_mark, 12), null, p ->> 'reason', jsonb_build_object('build', b.ref)); return jsonb_build_object('product_id', s.id, 'build_id', b.id);
end $$;
create or replace function app.sw_release(p_id uuid)
returns public.sw_releases language plpgsql security definer set search_path = '' as $$
declare r public.sw_releases; begin select * into r from public.sw_releases where id = p_id for update; if not found then perform app.fail('not_found', 'This item is unavailable.'); end if; return r; end $$;
create or replace function app.op_software_release(p_actor uuid, p jsonb)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare r public.sw_releases; s public.sw_products; b public.sw_builds; x jsonb; n int := 0; v_group int;
begin
  if app.j_uuid(p, 'release_id') is not null then r := app.sw_release(app.j_uuid(p, 'release_id')); if r.state not in ('draft', 'returned', 'reassess') then perform app.fail('invalid_transition', 'This release can no longer be edited.'); end if; if r.created_by <> p_actor then perform app.fail('forbidden', 'The person who prepared the release edits it.'); end if; end if;
  perform app.require_fields(p, 'build_id', 'audience', 'changes', 'test_data', 'window_from', 'window_to', 'observe_until', 'operator_id', 'reviewer_id', 'targets'); select * into b from public.sw_builds where id = app.j_uuid(p, 'build_id'); if b.id is null then perform app.fail('invalid_input', 'Choose a build.'); end if; s := app.sw_product(b.product_id); perform app.ex_need(p_actor, 'EX06', s.name);
  if not (app.stock_role(p_actor, 'DEV') or app.sw_leads(p_actor, s)) then perform app.fail('forbidden', 'A developer prepares a release.'); end if; if app.j_ts(p, 'window_to') <= app.j_ts(p, 'window_from') or app.j_ts(p, 'observe_until') < app.j_ts(p, 'window_to') then perform app.fail('invalid_input', 'The window and the observation end must be in order.'); end if;
  if not app.stock_role(app.j_uuid(p, 'reviewer_id'), 'REV') or app.j_uuid(p, 'reviewer_id') in (p_actor, b.created_by) then perform app.fail('invalid_input', 'The reviewer must be independent and hold the reviewer role.'); end if; if not app.stock_role(app.j_uuid(p, 'operator_id'), 'IT') then perform app.fail('invalid_input', 'IT deploys a release.'); end if;
  if r.id is not null and r.build_id <> b.id and exists (select 1 from public.sw_targets t join public.sw_deployments d on d.target_id = t.id where t.release_id = r.id) then perform app.fail('policy_hold', 'Installations are recorded for this build. Prepare a new release.'); end if;
  if r.id is null then insert into public.sw_releases (ref, product_id, build_id, artifact, audience, changes, test_data, window_from, window_to, observe_until, operator_id, reviewer_id, created_by) values (app.next_ref('sw_release', 'LC-SRL', 4), s.id, b.id, b.artifact, btrim(p ->> 'audience'), btrim(p ->> 'changes'), btrim(p ->> 'test_data'), app.j_ts(p, 'window_from'), app.j_ts(p, 'window_to'), app.j_ts(p, 'observe_until'), app.j_uuid(p, 'operator_id'), app.j_uuid(p, 'reviewer_id'), p_actor) returning * into r;
  else update public.sw_releases set product_id = s.id, build_id = b.id, artifact = b.artifact, audience = btrim(p ->> 'audience'), changes = btrim(p ->> 'changes'), test_data = btrim(p ->> 'test_data'), window_from = app.j_ts(p, 'window_from'), window_to = app.j_ts(p, 'window_to'), observe_until = app.j_ts(p, 'observe_until'), operator_id = app.j_uuid(p, 'operator_id'), reviewer_id = app.j_uuid(p, 'reviewer_id'), checks = null, checked_at = null, document_id = null, revision = revision + 1 where id = r.id; end if;
  delete from public.sw_targets t where t.release_id = r.id and not exists (select 1 from public.sw_deployments where target_id = t.id);
  for x in select value from jsonb_array_elements(p -> 'targets') loop
    if app.j_text(x, 'name') is null then continue; end if; n := n + 1; v_group := coalesce(app.j_num(x, 'group_no')::int, 1); if app.j_uuid(x, 'customer_id') is not null and not app.cu_reads(p_actor, app.j_uuid(x, 'customer_id')) then perform app.fail('not_found', 'This customer is unavailable.'); end if;
    insert into public.sw_targets (release_id, group_no, name, customer_id) values (r.id, greatest(v_group, 1), btrim(x ->> 'name'), app.j_uuid(x, 'customer_id')) on conflict (release_id, name) do nothing; end loop;
  if n = 0 then perform app.fail('missing_fields', 'List the installations of the target group.'); end if;
  update public.sw_releases set state = case when state = 'reassess' then 'draft' else state end where id = r.id; perform app.close_inbox('sw_release', r.id, 'reassess'); perform app.notify(app.j_uuid(p, 'reviewer_id'), 'action', 'Check a build before its release', s.name || ' ' || b.version, 'sw_release', r.id, r.ref, 'verify', 'sw-verify:' || r.id::text || ':' || extract(epoch from now())::text);
  perform app.log_event(p_actor, 'SW.RELEASE', 'sw_release', r.id, r.ref, null, null, 'draft', r.revision, null, jsonb_build_object('build', b.ref, 'targets', n)); return jsonb_build_object('release_id', r.id, 'ref', r.ref);
end $$;
create or replace function app.sw_points()
returns text[] language sql immutable set search_path = '' as $$ select array['install', 'sample', 'saved', 'output', 'licence', 'recovery'] $$;
create or replace function app.op_software_verify(p_actor uuid, p jsonb)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare r public.sw_releases := app.sw_release(app.j_uuid(p, 'release_id')); k text; v jsonb := '{}'::jsonb; v_ok boolean := true;
begin
  if r.reviewer_id <> p_actor then perform app.fail('forbidden', 'The named reviewer checks the build.'); end if; if r.state not in ('draft', 'returned') then perform app.fail('invalid_transition', 'This release is not waiting for a check.'); end if;
  if r.artifact <> (select artifact from public.sw_builds where id = r.build_id) then perform app.fail('policy_hold', 'The installer changed. The release must be prepared again.'); end if; if lower(btrim(coalesce(p ->> 'artifact', ''))) <> r.artifact then perform app.fail('policy_hold', 'The file you tested is not the file of this release. Compare its SHA-256.'); end if;
  foreach k in array app.sw_points() loop if coalesce(p ->> k, '') not in ('pass', 'fail') then perform app.fail('missing_fields', 'Record a result for every point.'); end if; v := v || jsonb_build_object(k, p ->> k); v_ok := v_ok and p ->> k = 'pass'; end loop;
  perform app.require_fields(p, 'note'); perform app.stock_evidence(p_actor, app.j_uuid(p, 'document_id'), 'Attach the test record.');
  update public.sw_releases set checks = v || jsonb_build_object('note', btrim(p ->> 'note'), 'ok', v_ok), checked_at = now(), document_id = app.j_uuid(p, 'document_id'), state = case when v_ok then state else 'returned' end where id = r.id; perform app.stock_link(p_actor, app.j_uuid(p, 'document_id'), 'sw_release', r.id); perform app.close_inbox('sw_release', r.id, 'verify');
  perform app.notify(r.created_by, 'info', case when v_ok then 'The build passed the independent check' else 'The build did not pass the independent check' end, p ->> 'note', 'sw_release', r.id, r.ref, null, 'sw-verified:' || r.id::text || ':' || r.revision::text || ':' || extract(epoch from now())::text);
  perform app.log_event(p_actor, 'SW.VERIFY', 'sw_release', r.id, r.ref, null, null, case when v_ok then 'pass' else 'fail' end, r.revision, p ->> 'note', v); return jsonb_build_object('release_id', r.id);
end $$;
create or replace function app.op_software_submit(p_actor uuid, p jsonb)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare r public.sw_releases := app.sw_release(app.j_uuid(p, 'release_id')); s public.sw_products := app.sw_product(r.product_id); b public.sw_builds; v uuid; v_lead uuid;
begin
  select * into b from public.sw_builds where id = r.build_id; if r.created_by <> p_actor then perform app.fail('forbidden', 'The person who prepared the release sends it.'); end if; if r.state not in ('draft', 'returned') then perform app.fail('invalid_transition', 'This release was already sent.'); end if; perform app.ex_need(p_actor, 'EX06', s.name);
  if b.artifact <> r.artifact then perform app.fail('policy_hold', 'The installer changed. Prepare the release again.'); end if; if not coalesce((r.checks ->> 'ok')::boolean, false) then perform app.fail('policy_hold', 'The independent check has not passed.'); end if;
  v_lead := case when s.lead_id <> p_actor and s.lead_id <> r.reviewer_id then s.lead_id when s.alternate_id is distinct from p_actor and s.alternate_id is distinct from r.reviewer_id then s.alternate_id end; if v_lead is null then perform app.fail('policy_hold', 'No independent lead is available. Name an alternate for the product.'); end if;
  update public.sw_releases set state = 'review' where id = r.id;
  v := app.ex_ask(p_actor, 'A10', 'sw_release', r.id, r.ref, r.revision, null, 'Release ' || b.version || ' of ' || s.name, jsonb_build_object('reason', r.changes, 'basis', r.audience, 'mark', r.artifact), jsonb_build_array(jsonb_build_object('requirement', 'REV', 'designated', r.reviewer_id, 'label', 'Independent reviewer'), jsonb_build_object('requirement', 'LEAD', 'designated', v_lead, 'label', 'Product lead')));
  perform app.log_event(p_actor, 'SW.RELEASE', 'sw_release', r.id, r.ref, null, r.state, 'review', r.revision); return jsonb_build_object('release_id', r.id, 'request_id', v);
end $$;
create or replace function app.decide_sw_release(q public.approval_requests, p_actor uuid, p_outcome text, p_reason text)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare r public.sw_releases := app.sw_release(q.subject_id);
begin
  if p_outcome = 'approve' and (r.artifact <> q.payload ->> 'mark' or r.artifact <> (select artifact from public.sw_builds where id = r.build_id)) then perform app.fail('policy_hold', 'The installer changed after the check. It must be assessed again.'); end if;
  update public.sw_releases set state = case p_outcome when 'approve' then 'approved' when 'return' then 'returned' else 'closed' end, note = p_reason where id = r.id;
  if p_outcome = 'approve' then perform app.notify(r.operator_id, 'action', 'A release is ready to install', r.audience, 'sw_release', r.id, r.ref, 'deploy', 'sw-deploy:' || r.id::text || ':' || r.revision::text, r.window_from); end if;
  perform app.log_event(p_actor, 'SW.RELEASE', 'sw_release', r.id, r.ref, null, 'review', p_outcome, r.revision, p_reason); return jsonb_build_object('release_id', r.id);
end $$;
-- completed / planned and succeeded / attempted, both from the latest state of each installation
create or replace function app.sw_figures(p_release uuid)
returns jsonb language sql stable security definer set search_path = '' as $$
  with t as (select t.id, t.group_no, d.outcome, d.blocks_reopening, exists (select 1 from public.sw_recoveries c where c.target_id = t.id and c.files_kept and c.reopened and c.at >= d.at) recovered
    from public.sw_targets t left join lateral (select * from public.sw_deployments where target_id = t.id order by attempt desc limit 1) d on true where t.release_id = p_release)
  select jsonb_build_object('planned', count(*), 'succeeded', count(*) filter (where outcome = 'succeeded'), 'failed', count(*) filter (where outcome = 'failed'), 'pending', count(*) filter (where outcome is null), 'attempted', count(outcome), 'blocking', count(*) filter (where blocks_reopening and not recovered)) from t
$$;
create or replace function app.op_software_deploy(p_actor uuid, p jsonb)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare t public.sw_targets; r public.sw_releases; b public.sw_builds; v_at timestamptz := coalesce(app.j_ts(p, 'at'), now()); v_no int; v_block boolean := app.j_bool(p, 'blocks_reopening'); s public.sw_products;
begin
  perform app.require_fields(p, 'target_id', 'outcome', 'report', 'artifact'); select * into t from public.sw_targets where id = app.j_uuid(p, 'target_id') for update; r := app.sw_release(t.release_id); s := app.sw_product(r.product_id); select * into b from public.sw_builds where id = r.build_id;
  if r.operator_id <> p_actor then perform app.fail('forbidden', 'The named operator installs the release.'); end if; if r.state <> 'approved' then perform app.fail('policy_hold', case r.state when 'paused' then 'The release is paused.' when 'reassess' then 'The installer changed and must be assessed again.' else 'This release is not approved.' end); end if; perform app.ex_need(p_actor, 'EX06', s.name);
  if lower(btrim(p ->> 'artifact')) <> r.artifact or b.artifact <> r.artifact then perform app.fail('policy_hold', 'This is not the approved file. Compare its SHA-256.'); end if; if t.group_no > r.open_group then perform app.fail('policy_hold', 'This group is not released yet.'); end if;
  if v_at < r.window_from or v_at > r.window_to or v_at > now() + interval '5 minutes' then perform app.fail('policy_hold', 'This is outside the approved installation window.'); end if; if p ->> 'outcome' not in ('succeeded', 'failed') then perform app.fail('invalid_input', 'Choose succeeded or failed.'); end if; if p ->> 'outcome' = 'succeeded' then perform app.require_fields(p, 'version'); v_block := false; end if;
  if (select outcome from public.sw_deployments where target_id = t.id order by attempt desc limit 1) = 'succeeded' then perform app.fail('duplicate', 'This installation already succeeded.'); end if; select coalesce(max(attempt), 0) + 1 into v_no from public.sw_deployments where target_id = t.id;
  insert into public.sw_deployments (target_id, attempt, artifact, outcome, version, report, blocks_reopening, at, by_id) values (t.id, v_no, r.artifact, p ->> 'outcome', app.j_text(p, 'version'), btrim(p ->> 'report'), v_block, v_at, p_actor);
  if v_block then update public.sw_releases set state = 'paused', note = 'A user cannot open earlier work after the installation.' where id = r.id; insert into public.sw_groups (release_id, decision, figures, reason, by_id) values (r.id, 'pause', app.sw_figures(r.id), 'A user cannot open earlier work after the installation.', p_actor);
    perform app.raise_exception_case('release_failed', 'sw_release', r.id, r.ref, null, 'Release ' || r.ref || ' is paused. A user cannot open earlier work.', 'Restore the earlier build and check that the work opens.', 'sw-block:' || r.id::text, s.lead_id); end if;
  if p ->> 'outcome' = 'failed' then perform app.notify(s.lead_id, 'alert', 'An installation failed', t.name || ': ' || (p ->> 'report'), 'sw_release', r.id, r.ref, null, 'sw-failed:' || t.id::text || ':' || v_no::text); end if;
  perform app.log_event(p_actor, 'SW.DEPLOY', 'sw_release', r.id, r.ref, null, null, p ->> 'outcome', r.revision, p ->> 'report', jsonb_build_object('installation', t.name, 'attempt', v_no) || app.sw_figures(r.id)); return jsonb_build_object('release_id', r.id) || app.sw_figures(r.id);
end $$;
create or replace function app.op_software_recover(p_actor uuid, p jsonb)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare t public.sw_targets; r public.sw_releases; b public.sw_builds; v_ok boolean := app.j_bool(p, 'files_kept') and app.j_bool(p, 'reopened');
begin
  perform app.require_fields(p, 'target_id', 'build_id', 'opened_file', 'confirmed_by', 'note'); select * into t from public.sw_targets where id = app.j_uuid(p, 'target_id') for update; r := app.sw_release(t.release_id); if r.operator_id <> p_actor and not app.stock_role(p_actor, 'IT') then perform app.fail('forbidden', 'IT restores an earlier build.'); end if;
  if not exists (select 1 from public.sw_deployments where target_id = t.id) then perform app.fail('invalid_transition', 'Nothing was installed there.'); end if; select * into b from public.sw_builds where id = app.j_uuid(p, 'build_id') and product_id = r.product_id and id <> r.build_id;
  if b.id is null or not exists (select 1 from public.sw_releases where build_id = b.id and artifact = b.artifact and state in ('approved', 'paused', 'closed') and checks is not null) then perform app.fail('policy_hold', 'Only an earlier approved build can be restored.'); end if;
  insert into public.sw_recoveries (release_id, target_id, build_id, files_kept, reopened, opened_file, confirmed_by, note, by_id) values (r.id, t.id, b.id, app.j_bool(p, 'files_kept'), app.j_bool(p, 'reopened'), btrim(p ->> 'opened_file'), btrim(p ->> 'confirmed_by'), btrim(p ->> 'note'), p_actor);
  if not v_ok then perform app.ex_halt('EX06', p_actor, 'A release could not be recovered (' || r.ref || ').', 'sw_release', r.id, r.ref); elsif (app.sw_figures(r.id) ->> 'blocking')::int = 0 then perform app.resolve_exception_case('sw-block:' || r.id::text, p_actor, 'The earlier build is restored and the work opens.'); end if;
  perform app.log_event(p_actor, 'SW.RECOVER', 'sw_release', r.id, r.ref, null, null, case when v_ok then 'restored' else 'not restored' end, r.revision, p ->> 'note', jsonb_build_object('installation', t.name, 'build', b.version)); return jsonb_build_object('release_id', r.id);
end $$;
create or replace function app.op_software_group(p_actor uuid, p jsonb)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare r public.sw_releases := app.sw_release(app.j_uuid(p, 'release_id')); s public.sw_products := app.sw_product(r.product_id); v text := p ->> 'decision'; f jsonb := app.sw_figures(r.id); v_next int;
begin
  perform app.require_fields(p, 'decision', 'reason'); if not app.sw_leads(p_actor, s) then perform app.fail('forbidden', 'The product lead decides the next group.'); end if; if r.state not in ('approved', 'paused') then perform app.fail('invalid_transition', 'This release is not running.'); end if;
  if v in ('expand', 'resume') then
    if (f ->> 'blocking')::int > 0 then perform app.fail('policy_hold', 'A user still cannot open earlier work. Restore the earlier build first.'); end if; if exists (select 1 from public.cu_incidents where release_id = r.id and major and state = 'open') then perform app.fail('policy_hold', 'A major incident of this release is open.'); end if; perform app.ex_need(p_actor, 'EX06', s.name);
    if v = 'expand' then if r.state <> 'approved' then perform app.fail('invalid_transition', 'The release is paused.'); end if; select min(group_no) into v_next from public.sw_targets where release_id = r.id and group_no > r.open_group; if v_next is null then perform app.fail('invalid_transition', 'There is no further group.'); end if; if exists (select 1 from public.sw_targets t where t.release_id = r.id and t.group_no <= r.open_group and not exists (select 1 from public.sw_deployments where target_id = t.id)) then perform app.fail('policy_hold', 'Installations of the current group are still pending.'); end if; else v_next := r.open_group; end if;
    update public.sw_releases set open_group = v_next, state = 'approved' where id = r.id;
  elsif v = 'pause' then update public.sw_releases set state = 'paused' where id = r.id;
  elsif v = 'close' then if (f ->> 'blocking')::int > 0 then perform app.fail('policy_hold', 'A user still cannot open earlier work.'); end if; update public.sw_releases set state = 'closed' where id = r.id; perform app.close_inbox('sw_release', r.id);
  else perform app.fail('invalid_input', 'Choose expand, pause, continue or close.'); end if;
  insert into public.sw_groups (release_id, decision, group_no, figures, reason, by_id) values (r.id, v, v_next, f, btrim(p ->> 'reason'), p_actor); perform app.log_event(p_actor, 'SW.GROUP', 'sw_release', r.id, r.ref, null, r.state, v, r.revision, p ->> 'reason', f); return jsonb_build_object('release_id', r.id);
end $$;

-- ---------------------------------------------------------------------------------------------
-- Customers
-- ---------------------------------------------------------------------------------------------
create or replace function app.cu_reads(p_person uuid, p_customer uuid)
returns boolean language sql stable security definer set search_path = '' as $$ select app.person_is_active(p_person) and exists (select 1 from public.cu_customers c where c.id = p_customer and (p_person = c.owner_id or p_person = any (c.assigned) or app.person_has_role(p_person, 'MGT'))) $$;
create or replace function app.cu_customer(p_actor uuid, p_id uuid)
returns public.cu_customers language plpgsql security definer set search_path = '' as $$
declare c public.cu_customers; begin select * into c from public.cu_customers where id = p_id for update; if c.id is null or not app.cu_reads(p_actor, c.id) then perform app.fail('not_found', 'This item is unavailable.'); end if; return c; end $$;
create or replace function app.op_customer_save(p_actor uuid, p jsonb)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare c public.cu_customers; v_people uuid[] := app.ex_uuids(p, 'assigned'); v jsonb; w uuid;
begin
  perform app.require_fields(p, 'name', 'agreement_ref', 'owner_id', 'starts_on', 'contacts'); if app.j_uuid(p, 'customer_id') is not null then c := app.cu_customer(p_actor, app.j_uuid(p, 'customer_id')); if c.owner_id <> p_actor and not app.person_has_role(p_actor, 'MGT') then perform app.fail('forbidden', 'The owner of the customer changes this.'); end if; if c.state = 'closed' then perform app.fail('invalid_transition', 'This customer is closed.'); end if; else perform app.ex_need(p_actor, 'EX07'); end if;
  if app.j_date(p, 'ends_on') < app.j_date(p, 'starts_on') then perform app.fail('invalid_input', 'The end is before the start.'); end if; foreach w in array v_people || app.j_uuid(p, 'owner_id') loop perform app.eng_person(w, 'support person'); if not app.ex_in(w, 'EX07') then perform app.fail('invalid_input', app.person_name(w) || ' is not part of the approved group.'); end if; end loop; perform app.stock_evidence(p_actor, app.j_uuid(p, 'document_id'));
  select coalesce(jsonb_agg(jsonb_build_object('name', btrim(x ->> 'name'), 'role', app.j_text(x, 'role'), 'route', app.j_text(x, 'route'))), '[]'::jsonb) into v from jsonb_array_elements(p -> 'contacts') x where app.j_text(x, 'name') is not null; if v = '[]'::jsonb then perform app.fail('missing_fields', 'Name a permitted contact.'); end if;
  if exists (select 1 from public.cu_customers where lower(name) = lower(btrim(p ->> 'name')) and state <> 'closed' and id is distinct from c.id) then perform app.fail('duplicate', 'This customer may already exist. Ask the product lead.'); end if;
  if c.id is null then insert into public.cu_customers (ref, name, agreement_ref, document_id, contacts, owner_id, assigned, starts_on, ends_on, created_by) values (app.next_ref('cu_customer', 'LC-CUS', 4), btrim(p ->> 'name'), btrim(p ->> 'agreement_ref'), app.j_uuid(p, 'document_id'), v, app.j_uuid(p, 'owner_id'), v_people, app.j_date(p, 'starts_on'), app.j_date(p, 'ends_on'), p_actor) returning * into c;
  else update public.cu_customers set name = btrim(p ->> 'name'), agreement_ref = btrim(p ->> 'agreement_ref'), document_id = coalesce(app.j_uuid(p, 'document_id'), document_id), contacts = v, owner_id = app.j_uuid(p, 'owner_id'), assigned = v_people, starts_on = app.j_date(p, 'starts_on'), ends_on = app.j_date(p, 'ends_on'),
      state = case when state = 'active' and (name, agreement_ref) is distinct from (btrim(p ->> 'name'), btrim(p ->> 'agreement_ref')) then 'checking' else state end where id = c.id; end if;
  perform app.log_event(p_actor, 'CU.SAVE', 'cu_customer', c.id, c.ref, null, null, 'saved'); return jsonb_build_object('customer_id', c.id, 'ref', c.ref);
end $$;
create or replace function app.op_customer_verify(p_actor uuid, p jsonb)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare c public.cu_customers := app.cu_customer(p_actor, app.j_uuid(p, 'customer_id'));
begin
  perform app.require_fields(p, 'note'); if c.state <> 'checking' then perform app.fail('invalid_transition', 'This customer is already checked.'); end if; if c.created_by = p_actor then perform app.fail('forbidden', 'You entered this customer. Another person checks the organization.'); end if;
  update public.cu_customers set state = 'active', verified_by = p_actor, verified_at = now(), verified_note = btrim(p ->> 'note') where id = c.id; perform app.log_event(p_actor, 'CU.VERIFY', 'cu_customer', c.id, c.ref, null, 'checking', 'active', null, p ->> 'note'); return jsonb_build_object('customer_id', c.id);
end $$;
create or replace function app.op_customer_plan(p_actor uuid, p jsonb)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare s public.sw_products := app.sw_product(app.j_uuid(p, 'product_id')); q public.cu_plans; v uuid;
begin
  perform app.ex_need(p_actor, 'EX07'); if not (app.sw_leads(p_actor, s) or p_actor = s.support_id) then perform app.fail('forbidden', 'The product lead or support owner proposes a plan.'); end if; perform app.require_fields(p, 'name', 'basis', 'price', 'currency', 'upgrade', 'cancellation', 'support', 'effective_from');
  if p ->> 'basis' not in ('subscription', 'one_time', 'event_fee', 'commission') or app.j_num(p, 'price') < 0 then perform app.fail('invalid_input', 'Choose a billing basis and a price of zero or more.'); end if; if exists (select 1 from public.cu_plans where product_id = s.id and lower(name) = lower(btrim(p ->> 'name')) and state = 'review') then perform app.fail('duplicate', 'A revision of this plan is waiting for a decision.'); end if;
  insert into public.cu_plans (ref, product_id, name, revision, edition, basis, price, currency, grace_days, upgrade, cancellation, support, last_seat, effective_from, created_by)
  values (app.next_ref('cu_plan', 'LC-PLN', 4), s.id, coalesce((select name from public.cu_plans where product_id = s.id and lower(name) = lower(btrim(p ->> 'name')) limit 1), btrim(p ->> 'name')), coalesce((select max(revision) from public.cu_plans where product_id = s.id and lower(name) = lower(btrim(p ->> 'name'))), 0) + 1, app.j_text(p, 'edition'), p ->> 'basis', app.j_num(p, 'price'), btrim(p ->> 'currency'), coalesce(app.j_num(p, 'grace_days')::int, 0), btrim(p ->> 'upgrade'), btrim(p ->> 'cancellation'), btrim(p ->> 'support'), coalesce(app.j_text(p, 'last_seat'), 'pending'), app.j_date(p, 'effective_from'), p_actor) returning * into q;
  v := app.ex_ask(p_actor, 'EXP', 'cu_plan', q.id, q.ref, q.revision, null, 'Plan ' || q.name || ' of ' || s.name || ', revision ' || q.revision, jsonb_build_object('basis', q.support, 'reason', q.cancellation, 'amount', q.price, 'currency', q.currency), '[{"requirement":"MGT","label":"Price and terms"}]'::jsonb);
  perform app.log_event(p_actor, 'CU.PLAN', 'sw_product', s.id, s.ref, null, null, 'review', q.revision, null, jsonb_build_object('plan', q.ref)); return jsonb_build_object('product_id', s.id, 'plan_id', q.id, 'request_id', v);
end $$;
create or replace function app.decide_cu_plan(r public.approval_requests, p_actor uuid, p_outcome text, p_reason text)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare q public.cu_plans;
begin update public.cu_plans set state = case p_outcome when 'approve' then 'approved' when 'return' then 'returned' else 'refused' end, decided_by = p_actor, decided_at = now() where id = r.subject_id returning * into q; perform app.log_event(p_actor, 'CU.PLAN', 'sw_product', q.product_id, (select ref from public.sw_products where id = q.product_id), null, 'review', p_outcome, q.revision, p_reason, jsonb_build_object('plan', q.ref)); return jsonb_build_object('plan_id', q.id); end $$;
create or replace function app.op_customer_entitle(p_actor uuid, p jsonb)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare c public.cu_customers := app.cu_customer(p_actor, app.j_uuid(p, 'customer_id')); q public.cu_plans; s public.sw_products; e public.cu_entitlements; v_lead uuid; v uuid; v_old uuid := app.j_uuid(p, 'replaces_id');
begin
  perform app.require_fields(p, 'plan_id', 'seats', 'starts_on', 'ends_on'); perform app.ex_need(p_actor, 'EX07'); if c.state <> 'active' then perform app.fail('policy_hold', 'Check the organization first.'); end if; select * into q from public.cu_plans where id = app.j_uuid(p, 'plan_id'); if q.state is distinct from 'approved' or q.effective_from > app.j_date(p, 'starts_on') then perform app.fail('policy_hold', 'Choose an approved plan that is in force on the start date.'); end if; select * into s from public.sw_products where id = q.product_id;
  if app.j_num(p, 'seats') < 1 or app.j_num(p, 'seats') <> trunc(app.j_num(p, 'seats')) or app.j_date(p, 'ends_on') < app.j_date(p, 'starts_on') then perform app.fail('invalid_input', 'Enter whole seats and dates in order.'); end if; if app.j_date(p, 'starts_on') < c.starts_on or app.j_date(p, 'ends_on') > coalesce(c.ends_on, 'infinity'::date) then perform app.fail('policy_hold', 'The dates are outside the agreement of this customer.'); end if;
  if v_old is not null then select * into e from public.cu_entitlements where id = v_old and customer_id = c.id and state = 'active'; if e.id is null then perform app.fail('invalid_input', 'Choose a current entitlement of this customer.'); end if; if (select count(*) from public.cu_seats where entitlement_id = e.id and state = 'active') > app.j_num(p, 'seats') then perform app.fail('policy_hold', 'More seats are in use than the new plan has.'); end if; end if;
  v_lead := case when s.lead_id <> p_actor then s.lead_id else s.alternate_id end; if v_lead is null then perform app.fail('policy_hold', 'No independent lead is available. Name an alternate for the product.'); end if;
  insert into public.cu_entitlements (ref, customer_id, plan_id, seats, starts_on, ends_on, replaces_id, created_by) values (app.next_ref('cu_entitlement', 'LC-ENT', 4), c.id, q.id, app.j_num(p, 'seats')::int, app.j_date(p, 'starts_on'), app.j_date(p, 'ends_on'), v_old, p_actor) returning * into e;
  -- the decider may not be assigned to this customer, so the request names the product and not the customer
  v := app.ex_ask(p_actor, 'EXN', 'cu_entitlement', e.id, e.ref, 1, null, e.seats || ' seats of ' || s.name || ', ' || q.name || ' for ' || c.ref, '{}'::jsonb, jsonb_build_array(jsonb_build_object('requirement', 'LEAD', 'designated', v_lead, 'label', 'Authorized lead')));
  perform app.log_event(p_actor, 'CU.ENTITLE', 'cu_customer', c.id, c.ref, null, null, 'review', null, null, jsonb_build_object('entitlement', e.ref, 'seats', e.seats)); return jsonb_build_object('customer_id', c.id, 'entitlement_id', e.id, 'request_id', v);
end $$;
create or replace function app.decide_cu_entitlement(r public.approval_requests, p_actor uuid, p_outcome text, p_reason text)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare e public.cu_entitlements;
begin
  select * into e from public.cu_entitlements where id = r.subject_id for update;
  if p_outcome = 'approve' and e.replaces_id is not null then
    if (select count(*) from public.cu_seats where entitlement_id = e.replaces_id and state = 'active') > e.seats then perform app.fail('policy_hold', 'More seats are in use now than the new plan has.'); end if;
    update public.cu_entitlements set state = 'ended' where id = e.replaces_id;
    insert into public.cu_seats (entitlement_id, holder, holder_key, state, started_at, replaces_id, by_id) select e.id, holder, holder_key, 'active', now(), id, p_actor from public.cu_seats where entitlement_id = e.replaces_id and state = 'active';
    update public.cu_seats set state = 'released', ended_at = now(), end_reason = 'Moved to ' || e.ref where entitlement_id = e.replaces_id and state in ('active', 'pending'); end if;
  update public.cu_entitlements set state = case p_outcome when 'approve' then 'active' when 'return' then 'returned' else 'refused' end, decided_by = p_actor, decided_at = now() where id = e.id;
  perform app.log_event(p_actor, 'CU.ENTITLE', 'cu_customer', e.customer_id, (select ref from public.cu_customers where id = e.customer_id), null, 'review', p_outcome, null, p_reason, jsonb_build_object('entitlement', e.ref)); return jsonb_build_object('entitlement_id', e.id);
end $$;
-- Capacity is checked under the lock of the entitlement. A repeated request returns the first answer.
create or replace function app.op_customer_seat(p_actor uuid, p jsonb)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare e public.cu_entitlements; c public.cu_customers; a public.cu_seats; v_key text; v_used int; q public.cu_plans;
begin
  perform app.require_fields(p, 'entitlement_id', 'holder'); select * into e from public.cu_entitlements where id = app.j_uuid(p, 'entitlement_id') for update; c := app.cu_customer(p_actor, e.customer_id); v_key := app.normalize(p ->> 'holder'); select * into q from public.cu_plans where id = e.plan_id;
  select * into a from public.cu_seats where entitlement_id = e.id and holder_key = v_key and state = 'active'; if a.id is not null then return jsonb_build_object('customer_id', c.id, 'seat_id', a.id, 'state', a.state, 'repeated', true); end if;
  perform app.ex_need(p_actor, 'EX07'); if c.state <> 'active' then perform app.fail('policy_hold', 'This customer is not active.'); end if; if e.state <> 'active' or app.business_date() not between e.starts_on and e.ends_on + q.grace_days then perform app.fail('policy_hold', 'This entitlement is not in force today.'); end if;
  select count(*) into v_used from public.cu_seats where entitlement_id = e.id and state = 'active'; select * into a from public.cu_seats where entitlement_id = e.id and holder_key = v_key and state = 'pending';
  if v_used >= e.seats then if a.id is null then insert into public.cu_seats (entitlement_id, holder, holder_key, state, by_id) values (e.id, btrim(p ->> 'holder'), v_key, q.last_seat, p_actor) returning * into a; end if;
  elsif a.id is not null then update public.cu_seats set state = 'active', started_at = now() where id = a.id returning * into a; else insert into public.cu_seats (entitlement_id, holder, holder_key, state, started_at, by_id) values (e.id, btrim(p ->> 'holder'), v_key, 'active', now(), p_actor) returning * into a; end if;
  perform app.log_event(p_actor, 'CU.SEAT', 'cu_customer', c.id, c.ref, null, null, a.state, null, null, jsonb_build_object('entitlement', e.ref, 'seat', a.id)); return jsonb_build_object('customer_id', c.id, 'seat_id', a.id, 'state', a.state, 'repeated', false, 'left', greatest(e.seats - v_used - case when a.state = 'active' then 1 else 0 end, 0));
end $$;
create or replace function app.op_customer_release(p_actor uuid, p jsonb)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare a public.cu_seats; e public.cu_entitlements; c public.cu_customers; r jsonb;
begin
  perform app.require_fields(p, 'seat_id', 'reason'); select * into e from public.cu_entitlements where id = (select entitlement_id from public.cu_seats where id = app.j_uuid(p, 'seat_id')) for update; c := app.cu_customer(p_actor, e.customer_id); select * into a from public.cu_seats where id = app.j_uuid(p, 'seat_id') for update; if a.state not in ('active', 'pending') then perform app.fail('invalid_transition', 'This seat is already free.'); end if;
  update public.cu_seats set state = 'released', ended_at = now(), end_reason = btrim(p ->> 'reason') where id = a.id; if app.j_text(p, 'holder') is not null then r := app.op_customer_seat(p_actor, jsonb_build_object('entitlement_id', e.id, 'holder', p ->> 'holder')); update public.cu_seats set replaces_id = a.id where id = (r ->> 'seat_id')::uuid and replaces_id is null and not (r ->> 'repeated')::boolean; end if;
  perform app.log_event(p_actor, 'CU.SEAT', 'cu_customer', c.id, c.ref, null, a.state, 'released', null, p ->> 'reason', jsonb_build_object('entitlement', e.ref, 'seat', a.id)); return jsonb_build_object('customer_id', c.id) || coalesce(r, '{}'::jsonb);
end $$;
create or replace function app.op_customer_bill(p_actor uuid, p jsonb)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare c public.cu_customers; b public.cu_billing; v_fin boolean := app.is_authority_holder(p_actor, 'FIN');
begin
  if app.j_uuid(p, 'billing_id') is not null then
    select * into b from public.cu_billing where id = app.j_uuid(p, 'billing_id') for update; select * into c from public.cu_customers where id = b.customer_id; if c.id is null or not (v_fin or app.cu_reads(p_actor, c.id)) then perform app.fail('not_found', 'This item is unavailable.'); end if;
    if app.j_num(p, 'received') is not null then if not (app.stock_role(p_actor, 'ACC') or v_fin) then perform app.fail('forbidden', 'Accounts records a receipt.'); end if; perform app.require_fields(p, 'received_on', 'reference'); if app.j_num(p, 'received') <= 0 or app.j_num(p, 'received') + coalesce((select sum(amount) from public.cu_receipts where billing_id = b.id), 0) > b.amount + b.adjustment then perform app.fail('invalid_input', 'This is more than the open balance.'); end if;
      insert into public.cu_receipts (billing_id, amount, received_on, reference, recorded_by) values (b.id, app.j_num(p, 'received'), app.j_date(p, 'received_on'), btrim(p ->> 'reference'), p_actor);
    else if not v_fin then perform app.fail('forbidden', 'Finance compares the invoice with its source.'); end if; if b.recorded_by = p_actor or b.checked_at is not null then perform app.fail('forbidden', 'Another person already recorded or must check this invoice.'); end if; update public.cu_billing set checked_by = p_actor, checked_at = now() where id = b.id; end if;
  else c := app.cu_customer(p_actor, app.j_uuid(p, 'customer_id')); if not app.stock_role(p_actor, 'ACC') then perform app.fail('forbidden', 'Accounts records an invoice.'); end if; perform app.require_fields(p, 'invoice_ref', 'period', 'quantity', 'currency', 'amount', 'due_on', 'due_basis'); if coalesce(app.j_num(p, 'adjustment'), 0) <> 0 then perform app.require_fields(p, 'adjustment_note'); end if; if app.j_num(p, 'amount') + coalesce(app.j_num(p, 'adjustment'), 0) < 0 or app.j_num(p, 'quantity') <= 0 then perform app.fail('invalid_input', 'Check the amounts.'); end if;
    if app.j_uuid(p, 'entitlement_id') is not null and not exists (select 1 from public.cu_entitlements where id = app.j_uuid(p, 'entitlement_id') and customer_id = c.id) then perform app.fail('invalid_input', 'Choose an entitlement of this customer.'); end if; if exists (select 1 from public.cu_billing where customer_id = c.id and invoice_ref = btrim(p ->> 'invoice_ref')) then perform app.fail('duplicate', 'This invoice is already recorded.'); end if;
    insert into public.cu_billing (customer_id, entitlement_id, invoice_ref, period, quantity, currency, amount, adjustment, adjustment_note, due_on, due_basis, recorded_by) values (c.id, app.j_uuid(p, 'entitlement_id'), btrim(p ->> 'invoice_ref'), btrim(p ->> 'period'), app.j_num(p, 'quantity'), btrim(p ->> 'currency'), app.j_num(p, 'amount'), coalesce(app.j_num(p, 'adjustment'), 0), app.j_text(p, 'adjustment_note'), app.j_date(p, 'due_on'), btrim(p ->> 'due_basis'), p_actor) returning * into b; end if;
  perform app.log_event(p_actor, 'CU.BILL', 'cu_customer', c.id, c.ref, null, null, case when app.j_num(p, 'received') is not null then 'received' when app.j_uuid(p, 'billing_id') is not null then 'checked' else 'invoiced' end, null, null, jsonb_build_object('invoice', b.invoice_ref)); return jsonb_build_object('customer_id', c.id, 'billing_id', b.id);
end $$;
create or replace function app.op_customer_renew(p_actor uuid, p jsonb)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare e public.cu_entitlements; c public.cu_customers; n public.cu_renewals; v text := app.j_text(p, 'outcome');
begin
  select * into e from public.cu_entitlements where id = app.j_uuid(p, 'entitlement_id') for update; if e.id is null then perform app.fail('not_found', 'This item is unavailable.'); end if; c := app.cu_customer(p_actor, e.customer_id); if e.state <> 'active' then perform app.fail('invalid_transition', 'This entitlement is not active.'); end if;
  insert into public.cu_renewals (entitlement_id, ends_on, owner_id) values (e.id, e.ends_on, c.owner_id) on conflict (entitlement_id, ends_on) do nothing; select * into n from public.cu_renewals where entitlement_id = e.id and ends_on = e.ends_on for update; if n.outcome is not null then perform app.fail('invalid_transition', 'This renewal is decided.'); end if;
  if v is null then perform app.require_fields(p, 'proposal'); update public.cu_renewals set proposal = btrim(p ->> 'proposal'), owner_id = coalesce(app.j_uuid(p, 'owner_id'), owner_id) where id = n.id;
  else
    if v not in ('renewed', 'not_renewed') then perform app.fail('invalid_input', 'Choose the outcome.'); end if; perform app.require_fields(p, 'note');
    if v = 'renewed' then perform app.require_fields(p, 'new_end'); if app.j_date(p, 'new_end') <= e.ends_on then perform app.fail('invalid_input', 'The new end must be later.'); end if; perform app.stock_evidence(p_actor, app.j_uuid(p, 'document_id'), 'Attach the confirmed renewal. A message alone extends nothing.'); perform app.ex_need(p_actor, 'EX07'); if app.j_date(p, 'new_end') > coalesce(c.ends_on, 'infinity'::date) then perform app.fail('policy_hold', 'The agreement of this customer ends earlier.'); end if;
      update public.cu_entitlements set ends_on = app.j_date(p, 'new_end') where id = e.id; perform app.stock_link(p_actor, app.j_uuid(p, 'document_id'), 'cu_customer', c.id); end if;
    update public.cu_renewals set outcome = v, new_end = app.j_date(p, 'new_end'), document_id = app.j_uuid(p, 'document_id'), note = btrim(p ->> 'note'), decided_by = p_actor, decided_at = now() where id = n.id; perform app.close_inbox('cu_customer', c.id, 'renew:' || e.id::text); end if;
  perform app.log_event(p_actor, 'CU.RENEW', 'cu_customer', c.id, c.ref, null, null, coalesce(v, 'proposed'), null, app.j_text(p, 'note'), jsonb_build_object('entitlement', e.ref)); return jsonb_build_object('customer_id', c.id);
end $$;
-- X10. The incident describes the product. What a customer said stays in that customer's own case.
create or replace function app.op_customer_incident(p_actor uuid, p jsonb)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare i public.cu_incidents; s public.sw_products; r public.sw_releases;
begin
  if app.j_uuid(p, 'incident_id') is null then
    s := app.sw_product(app.j_uuid(p, 'product_id')); perform app.ex_need(p_actor, 'EX07'); perform app.require_fields(p, 'version', 'title', 'impact', 'started_at', 'workaround'); if app.j_ts(p, 'started_at') > now() then perform app.fail('invalid_input', 'The start is in the future.'); end if;
    if app.j_uuid(p, 'release_id') is not null then select * into r from public.sw_releases where id = app.j_uuid(p, 'release_id') and product_id = s.id; if r.id is null then perform app.fail('invalid_input', 'Choose a release of this product.'); end if; end if;
    insert into public.cu_incidents (ref, product_id, release_id, version, title, impact, major, started_at, owner_id, workaround, created_by) values (app.next_ref('cu_incident', 'LC-PIN', 5), s.id, r.id, btrim(p ->> 'version'), btrim(p ->> 'title'), btrim(p ->> 'impact'), app.j_bool(p, 'major'), app.j_ts(p, 'started_at'), coalesce(app.eng_person(app.j_uuid(p, 'owner_id'), 'owner'), s.support_id), btrim(p ->> 'workaround'), p_actor) returning * into i;
    perform app.notify(i.owner_id, 'action', case when i.major then 'A major product incident is yours' else 'A product incident is yours' end, i.title, 'cu_incident', i.id, i.ref, 'fix', 'cu-incident:' || i.id::text); if i.major then perform app.notify(s.lead_id, 'alert', 'A major product incident is open', i.title, 'cu_incident', i.id, i.ref, null, 'cu-incident-lead:' || i.id::text); end if;
    perform app.log_event(p_actor, 'CU.INCIDENT', 'cu_incident', i.id, i.ref, null, null, 'open', null, i.impact); return jsonb_build_object('incident_id', i.id, 'ref', i.ref);
  end if;
  select * into i from public.cu_incidents where id = app.j_uuid(p, 'incident_id') for update; select * into s from public.sw_products where id = i.product_id; if i.id is null then perform app.fail('not_found', 'This item is unavailable.'); end if;
  if p ->> 'step' = 'fixed' then if i.owner_id <> p_actor then perform app.fail('forbidden', 'The owner records the correction.'); end if; if i.state <> 'open' then perform app.fail('invalid_transition', 'This incident is not open.'); end if; perform app.require_fields(p, 'correction'); update public.cu_incidents set state = 'fixed', correction = btrim(p ->> 'correction'), fixed_at = now() where id = i.id;
  elsif p ->> 'step' = 'reopen' then if i.state <> 'fixed' then perform app.fail('invalid_transition', 'This incident is not marked as fixed.'); end if; perform app.require_fields(p, 'note'); if not (app.sw_leads(p_actor, s) or p_actor in (i.owner_id, s.support_id)) then perform app.fail('forbidden', 'The support owner opens it again.'); end if; update public.cu_incidents set state = 'open', fixed_at = null where id = i.id;
  elsif p ->> 'step' = 'close' then if not app.sw_leads(p_actor, s) or i.owner_id = p_actor then perform app.fail('forbidden', 'The product owner closes an incident somebody else corrected.'); end if; if i.state <> 'fixed' then perform app.fail('invalid_transition', 'The correction is not recorded.'); end if;
    if exists (select 1 from public.cu_reports where incident_id = i.id and state = 'open') then perform app.fail('policy_hold', (select count(*) from public.cu_reports where incident_id = i.id and state = 'open') || ' customers have not confirmed that it works again.'); end if; update public.cu_incidents set state = 'closed', closed_by = p_actor, closed_at = now() where id = i.id; perform app.close_inbox('cu_incident', i.id);
  else perform app.fail('invalid_input', 'Choose the next step.'); end if;
  perform app.log_event(p_actor, 'CU.INCIDENT', 'cu_incident', i.id, i.ref, null, i.state, p ->> 'step', null, coalesce(app.j_text(p, 'correction'), app.j_text(p, 'note'))); return jsonb_build_object('incident_id', i.id);
end $$;
create or replace function app.op_customer_report(p_actor uuid, p jsonb)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare i public.cu_incidents; c public.cu_customers; r public.cu_reports;
begin
  if app.j_uuid(p, 'report_id') is not null then
    select * into r from public.cu_reports where id = app.j_uuid(p, 'report_id') for update; c := app.cu_customer(p_actor, r.customer_id); perform app.require_fields(p, 'body'); insert into public.cu_messages (report_id, body, by_id) values (r.id, btrim(p ->> 'body'), p_actor); if app.j_ts(p, 'next_response_at') is not null then update public.cu_reports set next_response_at = app.j_ts(p, 'next_response_at') where id = r.id; end if;
    if app.j_bool(p, 'recovered') then if (select state from public.cu_incidents where id = r.incident_id) = 'open' then perform app.fail('policy_hold', 'The correction is not recorded yet.'); end if; update public.cu_reports set state = 'recovered', recovered_note = btrim(p ->> 'body'), recovered_at = now() where id = r.id; perform app.close_inbox('cu_customer', c.id, 'report:' || r.id::text); end if;
    perform app.log_event(p_actor, 'CU.REPORT', 'cu_customer', c.id, c.ref, null, r.state, case when app.j_bool(p, 'recovered') then 'recovered' else 'answered' end); return jsonb_build_object('customer_id', c.id, 'incident_id', r.incident_id);
  end if;
  perform app.require_fields(p, 'incident_id', 'customer_id', 'reporter', 'channel', 'summary', 'next_response_at'); c := app.cu_customer(p_actor, app.j_uuid(p, 'customer_id')); select * into i from public.cu_incidents where id = app.j_uuid(p, 'incident_id'); if i.id is null or i.state = 'closed' then perform app.fail('invalid_input', 'Choose an open incident.'); end if;
  if not exists (select 1 from public.cu_entitlements e join public.cu_plans q on q.id = e.plan_id where e.customer_id = c.id and q.product_id = i.product_id and e.state in ('active', 'ended')) then perform app.fail('policy_hold', 'This customer does not use the product.'); end if; if exists (select 1 from public.cu_reports where incident_id = i.id and customer_id = c.id) then perform app.fail('duplicate', 'This customer already has a case in the incident.'); end if;
  insert into public.cu_reports (incident_id, customer_id, reporter, channel, summary, owner_id, next_response_at) values (i.id, c.id, btrim(p ->> 'reporter'), btrim(p ->> 'channel'), btrim(p ->> 'summary'), coalesce(app.j_uuid(p, 'owner_id'), c.owner_id), app.j_ts(p, 'next_response_at')) returning * into r; if not app.cu_reads(r.owner_id, c.id) then perform app.fail('invalid_input', 'This person is not assigned to the customer.'); end if;
  perform app.notify(r.owner_id, 'action', 'A customer waits for an answer', r.summary, 'cu_customer', c.id, i.ref, 'report:' || r.id::text, 'cu-report:' || r.id::text, r.next_response_at); perform app.log_event(p_actor, 'CU.REPORT', 'cu_customer', c.id, c.ref, null, null, 'open', null, null, jsonb_build_object('incident', i.ref)); return jsonb_build_object('customer_id', c.id, 'incident_id', i.id, 'report_id', r.id);
end $$;
create or replace function app.cu_exit_blocks(p_customer uuid)
returns text[] language sql stable security definer set search_path = '' as $$
  select coalesce(array_agg(t), '{}') from (select count(*) || ' seats are still in use' t from public.cu_seats a join public.cu_entitlements e on e.id = a.entitlement_id where e.customer_id = p_customer and a.state in ('active', 'pending') having count(*) > 0
    union all select 'Invoice ' || b.invoice_ref || ' has an open balance' from public.cu_billing b where b.customer_id = p_customer and b.amount + b.adjustment > coalesce((select sum(amount) from public.cu_receipts where billing_id = b.id), 0)
    union all select 'A support case is open' where exists (select 1 from public.cu_reports where customer_id = p_customer and state = 'open')) z
$$;
create or replace function app.op_customer_exit(p_actor uuid, p jsonb)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare c public.cu_customers := app.cu_customer(p_actor, app.j_uuid(p, 'customer_id')); b text[];
begin
  perform app.require_fields(p, 'note'); if c.state in ('checking', 'active') then if c.owner_id <> p_actor and not app.person_has_role(p_actor, 'MGT') then perform app.fail('forbidden', 'The owner starts the exit.'); end if; perform app.require_fields(p, 'exit_on'); update public.cu_customers set state = 'leaving', exit_on = app.j_date(p, 'exit_on'), exit_note = btrim(p ->> 'note') where id = c.id;
  elsif c.state = 'leaving' then if not app.person_has_role(p_actor, 'MGT') then perform app.fail('forbidden', 'Management closes a customer after reviewing what is open.'); end if; b := app.cu_exit_blocks(c.id); if cardinality(b) > 0 then perform app.fail('policy_hold', array_to_string(b, '. ') || '.'); end if; if c.exit_on > app.business_date() then perform app.fail('policy_hold', 'The end date is not reached.'); end if;
    update public.cu_entitlements set state = 'ended' where customer_id = c.id and state = 'active'; update public.cu_customers set state = 'closed', exit_note = concat_ws(E'\n', exit_note, btrim(p ->> 'note')) where id = c.id; perform app.close_inbox('cu_customer', c.id);
  else perform app.fail('invalid_transition', 'This customer is closed.'); end if;
  perform app.log_event(p_actor, 'CU.EXIT', 'cu_customer', c.id, c.ref, null, c.state, case c.state when 'leaving' then 'closed' else 'leaving' end, null, p ->> 'note'); return jsonb_build_object('customer_id', c.id);
end $$;
