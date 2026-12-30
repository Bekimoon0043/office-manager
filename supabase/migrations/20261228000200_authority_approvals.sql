-- 0002 Authority resolution and approval gates (Vol 02, Vol 03 p.6, Vol 15 p.5 and p.8)
--
-- Burook Mesfin normally holds TEC and Samuel Fissiha normally holds FIN. Management can reverse
-- them for the company, one project, one decision, or cover an absence (ACT.A06). Authority is
-- resolved on the server at the moment a decision is saved, never from what a screen showed.

-- ---------------------------------------------------------------------------------------------
-- Action catalogue (Vol 02 action matrices). Reference data only: it grants nothing by itself.
-- ---------------------------------------------------------------------------------------------
create table public.actions (
  code              text primary key,          -- P03, E05, A06 ... (ACT namespace)
  title             text not null,
  matrix            text not null,             -- projects, engineering, purchasing, stock, shared, lifecycle
  initiator         text not null,             -- as written in the matrix, e.g. 'PM / MGT'
  decision          text not null,             -- 'Direct', 'MGT', 'TEC + FIN', 'Auto' ...
  control           text not null,
  maker_may_decide  boolean not null default false,
  implemented       boolean not null default false,
  source_ref        text not null default 'Vol 02'
);

-- Who holds TEC or FIN, by scope. The company pair is the default. A project pair or a single
-- transaction override sits above it for its own scope and period only.
create table public.authority_assignments (
  id                  uuid primary key default gen_random_uuid(),
  company_id          uuid not null default app.company_id() references public.companies(id),
  authority           text not null check (authority in ('TEC', 'FIN')),
  scope_type          text not null check (scope_type in ('company', 'project', 'transaction')),
  project_id          uuid,
  gate_id             uuid,
  holder_id           uuid not null references public.people(id),
  valid_from          timestamptz not null default now(),
  valid_until         timestamptz,                     -- exclusive
  routing_change_id   uuid,
  closed_by_change_id uuid,
  created_at          timestamptz not null default now(),
  constraint authority_assignments_scope_ck check (
    (scope_type = 'company'     and project_id is null and gate_id is null) or
    (scope_type = 'project'     and project_id is not null and gate_id is null) or
    (scope_type = 'transaction' and gate_id is not null)
  )
);
create index authority_assignments_lookup_idx on public.authority_assignments (authority, scope_type, project_id, gate_id);
create index authority_assignments_holder_idx on public.authority_assignments (holder_id);
create index authority_assignments_change_idx on public.authority_assignments (routing_change_id);

-- Temporary cover for the resolved holder. Applied once. Delegates are never chained.
create table public.authority_covers (
  id                uuid primary key default gen_random_uuid(),
  authority         text not null check (authority in ('TEC', 'FIN')),
  scope_type        text not null check (scope_type in ('company', 'project')),
  project_id        uuid,
  covered_person_id uuid not null references public.people(id),
  cover_person_id   uuid not null references public.people(id),
  valid_from        timestamptz not null,
  valid_until       timestamptz not null,              -- exclusive
  routing_change_id uuid,
  created_at        timestamptz not null default now(),
  constraint authority_covers_people_ck check (covered_person_id <> cover_person_id),
  constraint authority_covers_period_ck check (valid_until > valid_from)
);
create index authority_covers_lookup_idx on public.authority_covers (authority, covered_person_id);
create index authority_covers_change_idx on public.authority_covers (routing_change_id);

-- ACT.A06 request. Both managers confirm the same revision before it takes effect.
create table public.routing_changes (
  id                uuid primary key default gen_random_uuid(),
  company_id        uuid not null default app.company_id() references public.companies(id),
  ref               text not null unique,
  mode              text not null check (mode in ('company_pair', 'project_pair', 'transaction', 'temporary_cover', 'revoke')),
  project_id        uuid,
  gate_id           uuid,
  authority         text check (authority in ('TEC', 'FIN')),
  tec_holder_id     uuid references public.people(id),
  fin_holder_id     uuid references public.people(id),
  holder_id         uuid references public.people(id),       -- alternate (transaction) or cover person
  covered_person_id uuid references public.people(id),
  target_change_id  uuid references public.routing_changes(id),
  starts_at         timestamptz not null,
  ends_at           timestamptz,
  reason            text not null,
  revision          int not null default 1,
  state             text not null default 'proposed'
                      check (state in ('proposed', 'confirmed', 'active', 'expired', 'revoked', 'rejected')),
  proposed_by       uuid not null references public.people(id),
  created_at        timestamptz not null default now(),
  confirmed_at      timestamptz,
  ended_at          timestamptz,
  constraint routing_changes_period_ck check (ends_at is null or ends_at > starts_at)
);
create index routing_changes_state_idx on public.routing_changes (state, starts_at);
create index routing_changes_project_idx on public.routing_changes (project_id) where project_id is not null;

-- ---------------------------------------------------------------------------------------------
-- Approval requests and gates (Vol 03 p.6). A request is bound to one subject revision. Each
-- gate is one required decision. One person can supply only one decision per request.
-- ---------------------------------------------------------------------------------------------
create table public.approval_requests (
  id                  uuid primary key default gen_random_uuid(),
  company_id          uuid not null default app.company_id() references public.companies(id),
  ref                 text not null unique,
  action_code         text not null references public.actions(code),
  subject_type        text not null,
  subject_id          uuid not null,
  subject_ref         text,
  subject_revision    int not null default 1,
  attempt             int not null,
  chain_id            uuid not null,              -- decision chain used for prior-participation checks
  project_id          uuid,
  title               text not null,              -- safe summary. Never contains amounts or personal data.
  payload             jsonb not null default '{}'::jsonb,
  excluded_person_ids uuid[] not null default '{}',
  state               text not null default 'open'
                        check (state in ('open', 'approved', 'returned', 'refused', 'cancelled', 'invalidated')),
  requested_by        uuid not null references public.people(id),
  requested_at        timestamptz not null default now(),
  closed_at           timestamptz,
  close_reason        text,
  unique (subject_type, subject_id, action_code, attempt)
);
create unique index approval_requests_one_open_key
  on public.approval_requests (subject_type, subject_id, action_code) where state = 'open';
create index approval_requests_state_idx on public.approval_requests (state, requested_at);
create index approval_requests_project_idx on public.approval_requests (project_id) where project_id is not null;
create index approval_requests_requester_idx on public.approval_requests (requested_by);
create index approval_requests_chain_idx on public.approval_requests (chain_id);

create table public.approval_gates (
  id                   uuid primary key default gen_random_uuid(),
  request_id           uuid not null references public.approval_requests(id),
  seq                  int not null default 1,     -- gates with the same seq decide in parallel
  requirement          text not null,              -- MGT, TEC, FIN, PM, REV, LEAD, SIGN ...
  slot                 int not null default 1,
  label                text,
  designated_person_id uuid references public.people(id),
  division_id          uuid references public.divisions(id),
  state                text not null default 'waiting'
                         check (state in ('waiting', 'pending', 'held', 'approved', 'returned', 'refused', 'cancelled')),
  hold_reason          text,
  opened_at            timestamptz,
  due_at               timestamptz,
  decided_by           uuid references public.people(id),
  decided_at           timestamptz,
  route_basis          text,                       -- company, project, transaction, designated, role, vacancy
  original_holder_id   uuid references public.people(id),
  reason               text,
  unique (request_id, seq, requirement, slot)
);
create index approval_gates_request_idx on public.approval_gates (request_id);
create index approval_gates_state_idx on public.approval_gates (state, requirement);
create index approval_gates_decider_idx on public.approval_gates (decided_by) where decided_by is not null;
create index approval_gates_designated_idx on public.approval_gates (designated_person_id) where designated_person_id is not null;

alter table public.authority_assignments
  add constraint authority_assignments_gate_fk foreign key (gate_id) references public.approval_gates(id),
  add constraint authority_assignments_change_fk foreign key (routing_change_id) references public.routing_changes(id),
  add constraint authority_assignments_closed_fk foreign key (closed_by_change_id) references public.routing_changes(id);
alter table public.authority_covers
  add constraint authority_covers_change_fk foreign key (routing_change_id) references public.routing_changes(id);
alter table public.routing_changes
  add constraint routing_changes_gate_fk foreign key (gate_id) references public.approval_gates(id);
alter table public.role_assignments
  add constraint role_assignments_request_fk foreign key (approval_request_id) references public.approval_requests(id);
alter table public.policy_setting_history
  add constraint policy_setting_history_request_fk foreign key (approval_request_id) references public.approval_requests(id);

-- ---------------------------------------------------------------------------------------------
-- Authority resolution (Vol 02 p.4 rule 4, Vol 15 p.5).
--   1. valid transaction override   2. project pair   3. company pair
--   then apply active temporary cover to the resulting holder, once.
-- A conflict or a missing holder is reported, never guessed.
-- ---------------------------------------------------------------------------------------------
create or replace function app.authority_lock()
returns void language sql set search_path = '' as $$
  select pg_advisory_xact_lock(hashtext('luxurycon.authority'))
$$;

create or replace function app.resolve_authority(
  p_authority text, p_project uuid, p_gate uuid default null, p_at timestamptz default now(),
  out holder_id uuid, out basis text, out original_holder_id uuid, out status text)
language plpgsql stable security definer set search_path = '' as $$
declare
  v_ids uuid[];
  v_covers uuid[];
begin
  status := 'vacant';
  -- 1. transaction override for this exact gate
  if p_gate is not null then
    select array_agg(a.holder_id) into v_ids from public.authority_assignments a
     where a.authority = p_authority and a.scope_type = 'transaction' and a.gate_id = p_gate
       and a.valid_from <= p_at and (a.valid_until is null or a.valid_until > p_at);
    if coalesce(array_length(v_ids, 1), 0) > 1 then status := 'conflict'; return; end if;
    if array_length(v_ids, 1) = 1 then holder_id := v_ids[1]; basis := 'transaction'; end if;
  end if;
  -- 2. project pair
  if holder_id is null and p_project is not null then
    select array_agg(a.holder_id) into v_ids from public.authority_assignments a
     where a.authority = p_authority and a.scope_type = 'project' and a.project_id = p_project
       and a.valid_from <= p_at and (a.valid_until is null or a.valid_until > p_at);
    if coalesce(array_length(v_ids, 1), 0) > 1 then status := 'conflict'; return; end if;
    if array_length(v_ids, 1) = 1 then holder_id := v_ids[1]; basis := 'project'; end if;
  end if;
  -- 3. company pair. A time-limited company instruction sits above the open-ended default and
  --    the default returns by itself when the period ends.
  if holder_id is null then
    select array_agg(a.holder_id) into v_ids from public.authority_assignments a
     where a.authority = p_authority and a.scope_type = 'company' and a.valid_until is not null
       and a.valid_from <= p_at and a.valid_until > p_at;
    if coalesce(array_length(v_ids, 1), 0) > 1 then status := 'conflict'; return; end if;
    if array_length(v_ids, 1) = 1 then
      holder_id := v_ids[1]; basis := 'company';
    else
      select array_agg(a.holder_id) into v_ids from public.authority_assignments a
       where a.authority = p_authority and a.scope_type = 'company' and a.valid_until is null
         and a.valid_from <= p_at;
      if coalesce(array_length(v_ids, 1), 0) > 1 then status := 'conflict'; return; end if;
      if array_length(v_ids, 1) = 1 then holder_id := v_ids[1]; basis := 'company'; end if;
    end if;
  end if;
  if holder_id is null then return; end if;
  -- temporary cover, applied once to the resolved holder
  select array_agg(c.cover_person_id) into v_covers from public.authority_covers c
   where c.authority = p_authority and c.covered_person_id = holder_id
     and c.valid_from <= p_at and c.valid_until > p_at
     and (c.scope_type = 'company' or (c.scope_type = 'project' and c.project_id = p_project));
  if coalesce(array_length(v_covers, 1), 0) > 1 then
    holder_id := null; status := 'conflict'; return;
  end if;
  if array_length(v_covers, 1) = 1 then
    original_holder_id := holder_id;
    holder_id := v_covers[1];
    basis := basis || '+cover';
  end if;
  if not exists (select 1 from public.people p where p.id = holder_id and p.status = 'active') then
    holder_id := null; status := 'vacant'; return;
  end if;
  status := 'ok';
end $$;

-- True when the person currently resolves as TEC or FIN for the company or the given project.
create or replace function app.is_authority_holder(p_person uuid, p_authority text, p_project uuid default null)
returns boolean language sql stable security definer set search_path = '' as $$
  select coalesce((select r.holder_id = p_person and r.status = 'ok'
                   from app.resolve_authority(p_authority, p_project, null, now()) r), false)
      or (p_project is not null and coalesce((select r.holder_id = p_person and r.status = 'ok'
                   from app.resolve_authority(p_authority, null, null, now()) r), false))
$$;

-- ---------------------------------------------------------------------------------------------
-- Gate eligibility. Used both to show a decision and, again, in the transaction that saves it.
-- ---------------------------------------------------------------------------------------------
create or replace function app.gate_check(
  p_gate uuid, p_person uuid,
  out ok boolean, out code text, out message text, out basis text, out original_holder_id uuid)
language plpgsql stable security definer set search_path = '' as $$
declare
  g public.approval_gates;
  r public.approval_requests;
  a public.actions;
  h record;
  v_pm uuid;
begin
  ok := false; code := 'forbidden';
  select * into g from public.approval_gates where id = p_gate;
  if not found then code := 'not_found'; message := 'This item is unavailable.'; return; end if;
  select * into r from public.approval_requests where id = g.request_id;
  select * into a from public.actions where actions.code = r.action_code;

  if r.state <> 'open' or g.state not in ('pending', 'held') then
    code := 'invalid_transition'; message := 'This decision is no longer open.'; return;
  end if;
  if not a.maker_may_decide and r.requested_by = p_person then
    message := 'You raised this request. An independent decision is required.'; return;
  end if;
  if p_person = any (r.excluded_person_ids) then
    message := 'You cannot decide a request about your own work or access.'; return;
  end if;
  -- One person supplies one decision per request, whatever roles they hold (Vol 02 p.4).
  if exists (select 1 from public.approval_gates og
              where og.request_id = r.id and og.id <> g.id and og.decided_by = p_person
                and og.state = 'approved') then
    code := 'authority_conflict';
    message := 'You already recorded a decision on this request. A different eligible person must decide.';
    return;
  end if;

  if g.requirement in ('TEC', 'FIN') then
    select * into h from app.resolve_authority(g.requirement, r.project_id, g.id, now());
    if h.status = 'conflict' then
      code := 'vacant_authority';
      message := 'Routing for this decision conflicts. Management must resolve the assignment.'; return;
    elsif h.status <> 'ok' then
      code := 'vacant_authority';
      message := 'No eligible holder is assigned for this decision. Management must assign one.'; return;
    elsif h.holder_id <> p_person then
      message := 'This decision is routed to another person.'; return;
    end if;
    -- Prior participation on the same decision chain under the other authority, including
    -- decisions made under an earlier role assignment (Vol 02 p.5, tests T02, Q07, L13).
    if exists (select 1 from public.approval_gates og
                 join public.approval_requests orq on orq.id = og.request_id
                where orq.chain_id = r.chain_id and og.decided_by = p_person and og.state = 'approved'
                  and og.requirement in ('TEC', 'FIN') and og.requirement <> g.requirement
                  and orq.state in ('open', 'approved')) then
      code := 'authority_conflict';
      message := 'You already approved the other side of this matter. The technical and financial decisions need two different people.';
      return;
    end if;
    ok := true; code := null; basis := h.basis; original_holder_id := h.original_holder_id; return;
  end if;

  if g.designated_person_id is not null then
    if g.designated_person_id = p_person then
      ok := true; code := null; basis := 'designated';
    else
      message := 'This review is assigned to another person.';
    end if;
    return;
  end if;

  if g.requirement = 'LEAD' then
    if app.person_has_role(p_person, 'LEAD', r.project_id, g.division_id) then
      ok := true; code := null; basis := 'role';
    elsif app.person_has_role(p_person, 'MGT')
          and not exists (select 1 from app.people_with_role('LEAD', r.project_id, g.division_id)) then
      ok := true; code := null; basis := 'vacancy';       -- vacant lead routes to management
    else
      message := 'This decision belongs to the receiving lead.';
    end if;
    return;
  end if;

  if g.requirement = 'PM' and r.project_id is not null then
    execute 'select pm_id from public.projects where id = $1' into v_pm using r.project_id;
    if v_pm = p_person then ok := true; code := null; basis := 'role'; return; end if;
  end if;

  if app.person_has_role(p_person, g.requirement, r.project_id) then
    ok := true; code := null; basis := 'role';
  else
    message := 'You do not hold the assignment required for this decision.';
  end if;
end $$;

-- People who can decide a gate right now.
create or replace function app.gate_candidates(p_gate uuid)
returns setof uuid language plpgsql stable security definer set search_path = '' as $$
declare
  g public.approval_gates;
  r public.approval_requests;
  h record;
  v_person uuid;
  v_pm uuid;
  c record;
begin
  select * into g from public.approval_gates where id = p_gate;
  if not found then return; end if;
  select * into r from public.approval_requests where id = g.request_id;
  if g.requirement in ('TEC', 'FIN') then
    select * into h from app.resolve_authority(g.requirement, r.project_id, g.id, now());
    if h.status = 'ok' then
      select * into c from app.gate_check(p_gate, h.holder_id);
      if c.ok then return next h.holder_id; end if;
    end if;
    return;
  end if;
  if g.designated_person_id is not null then
    select * into c from app.gate_check(p_gate, g.designated_person_id);
    if c.ok then return next g.designated_person_id; end if;
    return;
  end if;
  -- gate_check decides. It is asked only about people whose assignments could pass it, not about the whole company.
  if g.requirement = 'PM' and r.project_id is not null then
    execute 'select pm_id from public.projects where id = $1' into v_pm using r.project_id;
  end if;
  for v_person in
    select p.id from public.people p
     where p.status = 'active' and not p.is_service_account
       and (p.id = v_pm or exists (
         select 1 from public.role_assignments ra
          where ra.person_id = p.id and ra.revoked_at is null
            and (ra.role_code = g.requirement or (g.requirement = 'LEAD' and ra.role_code = 'MGT'))))
  loop
    select * into c from app.gate_check(p_gate, v_person);
    if c.ok then return next v_person; end if;
  end loop;
end $$;

create or replace function app.i_can_decide_gate(p_gate uuid)
returns boolean language sql stable security definer set search_path = '' as $$
  select coalesce((select c.ok from app.gate_check(p_gate, app.current_person_id()) c), false)
$$;

-- Put a gate in front of the people who can decide it, or raise a management exception.
create or replace function app.notify_gate(p_gate uuid)
returns void language plpgsql security definer set search_path = '' as $$
declare
  g public.approval_gates;
  r public.approval_requests;
  h record;
  c record;
  v_person uuid;
  v_count int := 0;
begin
  select * into g from public.approval_gates where id = p_gate;
  select * into r from public.approval_requests where id = g.request_id;
  if r.state <> 'open' or g.state not in ('pending', 'held') then return; end if;

  if g.requirement in ('TEC', 'FIN') then
    select * into h from app.resolve_authority(g.requirement, r.project_id, g.id, now());
    if h.status = 'ok' then
      select * into c from app.gate_check(p_gate, h.holder_id);
      if not c.ok and c.code = 'authority_conflict' then
        update public.approval_gates set state = 'held', hold_reason = c.message where id = p_gate;
        perform app.raise_exception_case('authority_conflict', 'approval', r.id, r.ref, r.project_id,
          'A ' || g.requirement || ' decision is held because the routed approver already decided the other side.',
          'Both managers can authorise a one-off alternate for this decision (A06).', 'gate:' || p_gate::text);
        return;
      end if;
    end if;
  end if;

  for v_person in select app.gate_candidates(p_gate) loop
    v_count := v_count + 1;
    perform app.notify(v_person, 'decision', 'A decision is waiting for you', r.title,
      'approval', r.id, r.ref, 'gate:' || p_gate::text,
      'gate:' || p_gate::text || ':' || v_person::text, g.due_at);
  end loop;

  if v_count = 0 then
    perform app.raise_exception_case('vacant_authority', 'approval', r.id, r.ref, r.project_id,
      'No eligible ' || g.requirement || ' approver is available for a waiting decision.',
      'Assign an eligible holder or alternate. The decision is not released by timeout.',
      'gate:' || p_gate::text);
  else
    if g.state = 'held' then
      update public.approval_gates set state = 'pending', hold_reason = null where id = p_gate;
    end if;
    perform app.resolve_exception_case('gate:' || p_gate::text, null, 'An eligible approver is now assigned.');
  end if;
end $$;

-- Re-evaluate waiting TEC and FIN gates after a routing change takes effect or expires. Old
-- invitations are withdrawn so an obsolete link cannot be used (Vol 02 p.5, test T03).
create or replace function app.refresh_authority_gates()
returns void language plpgsql security definer set search_path = '' as $$
declare g record;
begin
  for g in
    select ag.id, ag.request_id, ag.state from public.approval_gates ag
      join public.approval_requests ar on ar.id = ag.request_id and ar.state = 'open'
     where ag.requirement in ('TEC', 'FIN') and ag.state in ('pending', 'held')
  loop
    perform app.close_inbox('approval', g.request_id, 'gate:' || g.id::text, null, 'withdrawn');
    -- make the withdrawn invitation re-issuable to whoever now holds the decision
    update public.inbox_items set delivery_key = delivery_key || ':withdrawn:' || id::text
     where subject_type = 'approval' and subject_id = g.request_id and state = 'withdrawn'
       and hint = 'gate:' || g.id::text and delivery_key not like '%:withdrawn:%';
    if g.state = 'held' then
      update public.approval_gates set state = 'pending', hold_reason = null where id = g.id;
    end if;
    perform app.notify_gate(g.id);
  end loop;
end $$;

-- ---------------------------------------------------------------------------------------------
-- Opening and deciding requests
-- ---------------------------------------------------------------------------------------------
-- p_gates: [{"requirement":"MGT","seq":1,"slot":1,"designated":uuid?,"division":uuid?,"label":text?}, ...]
create or replace function app.open_approval(
  p_actor uuid, p_action text, p_subject_type text, p_subject_id uuid, p_subject_ref text,
  p_subject_revision int, p_project uuid, p_title text, p_payload jsonb, p_gates jsonb,
  p_chain uuid default null, p_excluded uuid[] default '{}')
returns uuid language plpgsql security definer set search_path = '' as $$
declare
  v_id uuid := gen_random_uuid();
  v_attempt int;
  v_gate jsonb;
  v_min int;
  v_gate_id uuid;
  v_review_minutes int := app.policy_int('clocks.review_target_minutes', 480);
begin
  if exists (select 1 from public.approval_requests
              where subject_type = p_subject_type and subject_id = p_subject_id
                and action_code = p_action and state = 'open') then
    perform app.fail('invalid_transition', 'A request for this decision is already open.');
  end if;
  if jsonb_array_length(coalesce(p_gates, '[]'::jsonb)) = 0 then
    perform app.fail('invalid_input', 'A request needs at least one decision gate.');
  end if;
  select coalesce(max(attempt), 0) + 1 into v_attempt from public.approval_requests
   where subject_type = p_subject_type and subject_id = p_subject_id and action_code = p_action;

  insert into public.approval_requests (id, ref, action_code, subject_type, subject_id, subject_ref,
    subject_revision, attempt, chain_id, project_id, title, payload, excluded_person_ids, requested_by)
  values (v_id, app.next_ref('approval', 'LC-A', 6), p_action, p_subject_type, p_subject_id, p_subject_ref,
    coalesce(p_subject_revision, 1), v_attempt, coalesce(p_chain, v_id), p_project, p_title,
    coalesce(p_payload, '{}'::jsonb), coalesce(p_excluded, '{}'), p_actor);

  select min(coalesce((x ->> 'seq')::int, 1)) into v_min from jsonb_array_elements(p_gates) x;
  for v_gate in select value from jsonb_array_elements(p_gates) loop
    insert into public.approval_gates (request_id, seq, requirement, slot, label, designated_person_id,
      division_id, state, opened_at, due_at)
    values (v_id, coalesce((v_gate ->> 'seq')::int, 1), v_gate ->> 'requirement',
      coalesce((v_gate ->> 'slot')::int, 1), v_gate ->> 'label',
      nullif(v_gate ->> 'designated', '')::uuid, nullif(v_gate ->> 'division', '')::uuid,
      case when coalesce((v_gate ->> 'seq')::int, 1) = v_min then 'pending' else 'waiting' end,
      case when coalesce((v_gate ->> 'seq')::int, 1) = v_min then now() end,
      case when coalesce((v_gate ->> 'seq')::int, 1) = v_min
           then app.add_working_minutes(null, now(), v_review_minutes) end)
    returning id into v_gate_id;
  end loop;

  for v_gate_id in select id from public.approval_gates where request_id = v_id and state = 'pending' loop
    perform app.notify_gate(v_gate_id);
    perform app.set_timer('gate', v_gate_id, 'review', 'remind',
      app.add_working_minutes(null, now(), v_review_minutes));
    perform app.set_timer('gate', v_gate_id, 'review', 'escalate',
      app.add_working_minutes(null, now(), app.policy_int('clocks.review_escalate_minutes', 960)));
  end loop;

  perform app.log_event(p_actor, 'ACT.' || p_action || '.REQUEST', p_subject_type, p_subject_id, p_subject_ref,
    p_project, null, null, p_subject_revision, null,
    jsonb_build_object('request_id', v_id, 'attempt', v_attempt));
  return v_id;
end $$;

-- Close an open request without a decision (subject changed, withdrawn or cancelled).
create or replace function app.close_approvals(
  p_subject_type text, p_subject_id uuid, p_action text, p_state text, p_reason text)
returns void language plpgsql security definer set search_path = '' as $$
declare r record;
begin
  for r in select id from public.approval_requests
            where subject_type = p_subject_type and subject_id = p_subject_id and state = 'open'
              and (p_action is null or action_code = p_action)
  loop
    update public.approval_requests set state = p_state, closed_at = now(), close_reason = p_reason where id = r.id;
    update public.approval_gates set state = 'cancelled' where request_id = r.id and state in ('waiting', 'pending', 'held');
    perform app.close_inbox('approval', r.id, null, null, 'withdrawn');
    perform app.cancel_timers('gate', g.id) from public.approval_gates g where g.request_id = r.id;
    update public.exceptions set state = 'resolved', resolved_at = now(), resolution = 'Request closed: ' || p_reason
     where subject_type = 'approval' and subject_id = r.id and state = 'open';
  end loop;
end $$;

-- Effects of a completed request. Each owning module applies its own change in the same
-- transaction as the decision (Vol 15 p.7 step 5).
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
    else
      if r.subject_type = 'project' then
        perform app.project_apply_rejection(r, p_actor, p_outcome, p_reason);
      end if;
  end case;
end $$;

create or replace function app.gate_decide(
  p_actor uuid, p_gate uuid, p_expected_revision int, p_outcome text, p_reason text,
  p_extra jsonb default '{}'::jsonb)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare
  g public.approval_gates;
  r public.approval_requests;
  c record;
  h record;
  v_next int;
  v_gate_id uuid;
  v_effect jsonb := '{}'::jsonb;
  v_request_state text := 'open';
  v_review_minutes int := app.policy_int('clocks.review_target_minutes', 480);
begin
  perform app.authority_lock();          -- serialise decisions with routing changes (Vol 15 p.8)
  select * into g from public.approval_gates where id = p_gate for update;
  if not found then perform app.fail('not_found', 'This item is unavailable.'); end if;
  select * into r from public.approval_requests where id = g.request_id for update;

  if p_outcome not in ('approve', 'return', 'refuse') then
    perform app.fail('invalid_input', 'Choose approve, return or refuse.');
  end if;
  if p_expected_revision is not null and p_expected_revision <> r.subject_revision then
    perform app.fail('stale_version', 'The record changed after you opened it. Review the current revision before deciding.');
  end if;
  if p_outcome in ('return', 'refuse') and coalesce(btrim(p_reason), '') = '' then
    perform app.fail('missing_fields', 'A reason is required when returning or refusing.');
  end if;

  select * into c from app.gate_check(p_gate, p_actor);
  if not c.ok then
    -- The routed approver has a conflict of duty. Record the hold so it stays visible and
    -- cannot be bypassed, then stop (Vol 02 p.5 "When one person would approve twice").
    if c.code = 'authority_conflict' and g.requirement in ('TEC', 'FIN') and g.state = 'pending' then
      select * into h from app.resolve_authority(g.requirement, r.project_id, g.id, now());
      if h.status = 'ok' and h.holder_id = p_actor then
        update public.approval_gates set state = 'held', hold_reason = c.message where id = p_gate;
        perform app.close_inbox('approval', r.id, 'gate:' || p_gate::text, p_actor);
        perform app.raise_exception_case('authority_conflict', 'approval', r.id, r.ref, r.project_id,
          'A ' || g.requirement || ' decision is held because the routed approver already decided the other side.',
          'Both managers can authorise a one-off alternate for this decision (A06).', 'gate:' || p_gate::text);
        perform app.log_event(p_actor, 'GATE.HOLD', r.subject_type, r.subject_id, r.subject_ref, r.project_id,
          null, null, r.subject_revision, c.message,
          jsonb_build_object('request_id', r.id, 'gate_id', g.id, 'requirement', g.requirement));
        return jsonb_build_object('status', 'held', 'message', c.message, 'request_id', r.id, 'gate_id', g.id);
      end if;
    end if;
    perform app.fail(c.code, c.message);
  end if;

  update public.approval_gates
     set state = case p_outcome when 'approve' then 'approved' when 'return' then 'returned' else 'refused' end,
         hold_reason = null, decided_by = p_actor, decided_at = now(), route_basis = c.basis,
         original_holder_id = c.original_holder_id, reason = nullif(btrim(p_reason), '')
   where id = p_gate;
  perform app.close_inbox('approval', r.id, 'gate:' || p_gate::text);
  perform app.cancel_timers('gate', p_gate);
  perform app.resolve_exception_case('gate:' || p_gate::text, p_actor, 'Decision recorded.');

  perform app.log_event(p_actor, 'ACT.' || r.action_code || '.DECISION', r.subject_type, r.subject_id, r.subject_ref,
    r.project_id, null, null, r.subject_revision, p_reason,
    jsonb_build_object('request_id', r.id, 'request_ref', r.ref, 'gate_id', g.id, 'requirement', g.requirement,
      'outcome', p_outcome, 'route_basis', c.basis, 'attempt', r.attempt),
    g.requirement, c.original_holder_id);

  if p_outcome = 'approve' then
    -- facts recorded with an acceptance (for example the accepted quantity) travel with the request
    if coalesce(p_extra, '{}'::jsonb) <> '{}'::jsonb then
      update public.approval_requests
         set payload = payload || jsonb_build_object('accept', coalesce(payload -> 'accept', '{}'::jsonb) || p_extra)
       where id = r.id;
    end if;
    if exists (select 1 from public.approval_gates where request_id = r.id and seq = g.seq
                 and state in ('pending', 'held')) then
      v_request_state := 'open';                     -- a parallel decision is still outstanding
    else
      select min(seq) into v_next from public.approval_gates where request_id = r.id and state = 'waiting';
      if v_next is not null then
        for v_gate_id in
          update public.approval_gates set state = 'pending', opened_at = now(),
                 due_at = app.add_working_minutes(null, now(), v_review_minutes)
           where request_id = r.id and seq = v_next and state = 'waiting' returning id
        loop
          perform app.notify_gate(v_gate_id);
          perform app.set_timer('gate', v_gate_id, 'review', 'remind',
            app.add_working_minutes(null, now(), v_review_minutes));
          perform app.set_timer('gate', v_gate_id, 'review', 'escalate',
            app.add_working_minutes(null, now(), app.policy_int('clocks.review_escalate_minutes', 960)));
        end loop;
      else
        update public.approval_requests set state = 'approved', closed_at = now() where id = r.id;
        v_request_state := 'approved';
        v_effect := coalesce(app.apply_approval(r.id, p_actor), '{}'::jsonb);
        perform app.notify(r.requested_by, 'info', 'Your request was approved', r.title,
          r.subject_type, r.subject_id, r.subject_ref, 'outcome', 'request:' || r.id::text || ':approved');
      end if;
    end if;
  else
    v_request_state := case p_outcome when 'return' then 'returned' else 'refused' end;
    update public.approval_requests set state = v_request_state, closed_at = now(), close_reason = p_reason where id = r.id;
    update public.approval_gates set state = 'cancelled'
     where request_id = r.id and state in ('waiting', 'pending', 'held');
    perform app.close_inbox('approval', r.id, null, null, 'withdrawn');
    perform app.cancel_timers('gate', x.id) from public.approval_gates x where x.request_id = r.id;
    update public.exceptions set state = 'resolved', resolved_at = now(), resolved_by = p_actor,
           resolution = 'Request ' || v_request_state
     where subject_type = 'approval' and subject_id = r.id and state = 'open';
    perform app.apply_rejection(r.id, p_actor, p_outcome, p_reason, coalesce(p_extra, '{}'::jsonb));
    perform app.notify(r.requested_by, 'action',
      case p_outcome when 'return' then 'Your request was returned for correction' else 'Your request was refused' end,
      r.title, r.subject_type, r.subject_id, r.subject_ref, 'outcome',
      'request:' || r.id::text || ':' || v_request_state);
  end if;

  return jsonb_build_object('status', 'recorded', 'decision_ref', r.ref, 'gate_id', g.id, 'request_id', r.id,
    'request_state', v_request_state, 'recorded_at', now(), 'subject_type', r.subject_type,
    'subject_id', r.subject_id, 'effect', v_effect);
end $$;

create or replace function app.op_approval_decide(p_actor uuid, p jsonb)
returns jsonb language plpgsql security definer set search_path = '' as $$
begin
  perform app.require_fields(p, 'gate_id', 'outcome');
  return app.gate_decide(p_actor, app.j_uuid(p, 'gate_id'), (p ->> 'expected_revision')::int,
    p ->> 'outcome', p ->> 'reason', coalesce(p -> 'extra', '{}'::jsonb));
end $$;

-- ---------------------------------------------------------------------------------------------
-- ACT.A06 Change routing
-- ---------------------------------------------------------------------------------------------
-- Pending decisions a proposed change would touch, with conflicts, shown before confirmation.
create or replace function app.routing_preview(p jsonb)
returns jsonb language plpgsql stable security definer set search_path = '' as $$
declare
  v_mode text := p ->> 'mode';
  v_project uuid := app.j_uuid(p, 'project_id');
  v_rows jsonb;
begin
  select coalesce(jsonb_agg(jsonb_build_object(
      'gate_id', g.id, 'request_ref', r.ref, 'title', r.title, 'requirement', g.requirement,
      'state', g.state, 'project_id', r.project_id,
      'current_holder', app.person_name((select x.holder_id from app.resolve_authority(g.requirement, r.project_id, g.id, now()) x)),
      'new_holder', app.person_name(case
          when v_mode in ('company_pair', 'project_pair') and g.requirement = 'TEC' then app.j_uuid(p, 'tec_holder_id')
          when v_mode in ('company_pair', 'project_pair') and g.requirement = 'FIN' then app.j_uuid(p, 'fin_holder_id')
          else app.j_uuid(p, 'holder_id') end),
      'conflict', exists (
          select 1 from public.approval_gates og join public.approval_requests orq on orq.id = og.request_id
           where orq.chain_id = r.chain_id and og.state = 'approved' and og.requirement in ('TEC', 'FIN')
             and og.requirement <> g.requirement and orq.state in ('open', 'approved')
             and og.decided_by = case
                when v_mode in ('company_pair', 'project_pair') and g.requirement = 'TEC' then app.j_uuid(p, 'tec_holder_id')
                when v_mode in ('company_pair', 'project_pair') and g.requirement = 'FIN' then app.j_uuid(p, 'fin_holder_id')
                else app.j_uuid(p, 'holder_id') end)
    ) order by r.requested_at), '[]'::jsonb)
    into v_rows
    from public.approval_gates g
    join public.approval_requests r on r.id = g.request_id and r.state = 'open'
   where g.requirement in ('TEC', 'FIN') and g.state in ('pending', 'held')
     and case v_mode
           when 'company_pair' then true
           when 'project_pair' then r.project_id = v_project
           when 'transaction' then g.id = app.j_uuid(p, 'gate_id')
           when 'temporary_cover' then g.requirement = p ->> 'authority'
                and (v_project is null or r.project_id = v_project)
           else false end;
  return jsonb_build_object('pending_decisions', v_rows);
end $$;

create or replace function app.op_routing_propose(p_actor uuid, p jsonb)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare
  v_mode text := p ->> 'mode';
  v_id uuid := gen_random_uuid();
  v_ref text;
  v_start timestamptz := coalesce(app.j_ts(p, 'starts_at'), now());
  v_end timestamptz := app.j_ts(p, 'ends_at');
  v_project uuid := app.j_uuid(p, 'project_id');
  v_gate uuid := app.j_uuid(p, 'gate_id');
  v_authority text := p ->> 'authority';
  v_tec uuid := app.j_uuid(p, 'tec_holder_id');
  v_fin uuid := app.j_uuid(p, 'fin_holder_id');
  v_holder uuid := app.j_uuid(p, 'holder_id');
  v_covered uuid := app.j_uuid(p, 'covered_person_id');
  v_target uuid := app.j_uuid(p, 'target_change_id');
  g public.approval_gates;
  r public.approval_requests;
  t public.routing_changes;
  v_request uuid;
  v_first_gate uuid;
  v_title text;
begin
  if not app.person_has_role(p_actor, 'MGT') then
    perform app.fail('forbidden', 'Only management can propose a routing change.');
  end if;
  perform app.require_fields(p, 'mode', 'reason');
  perform app.authority_lock();
  if v_end is not null and v_end <= v_start then
    perform app.fail('invalid_input', 'The end must be after the start.');
  end if;

  if v_mode in ('company_pair', 'project_pair') then
    perform app.require_fields(p, 'tec_holder_id', 'fin_holder_id');
    if v_tec = v_fin then
      perform app.fail('invalid_input', 'Technical and financial authority need two different people.');
    end if;
    if exists (select 1 from public.people where id in (v_tec, v_fin) and status <> 'active') then
      perform app.fail('invalid_input', 'Both holders must be active employees.');
    end if;
    if v_mode = 'project_pair' then
      perform app.require_fields(p, 'project_id');
      if exists (select 1 from public.authority_assignments a
                  where a.scope_type = 'project' and a.project_id = v_project
                    and (a.valid_until is null or a.valid_until > v_start)
                    and (v_end is null or a.valid_from < v_end)) then
        perform app.fail('invalid_input', 'This project already has a routing instruction for that period. Revoke it first.');
      end if;
      v_title := 'Change technical and financial routing for one project';
    else
      v_project := null;
      if v_end is not null and exists (select 1 from public.authority_assignments a
                  where a.scope_type = 'company' and a.valid_until is not null
                    and a.valid_until > v_start and a.valid_from < v_end) then
        perform app.fail('invalid_input', 'Another temporary company routing overlaps that period. Revoke it first.');
      end if;
      v_title := 'Change company technical and financial routing';
    end if;

  elsif v_mode = 'transaction' then
    perform app.require_fields(p, 'gate_id', 'holder_id');
    select * into g from public.approval_gates where id = v_gate;
    if not found or g.requirement not in ('TEC', 'FIN') or g.state not in ('pending', 'held') then
      perform app.fail('invalid_input', 'Choose a waiting technical or financial decision.');
    end if;
    select * into r from public.approval_requests where id = g.request_id;
    v_authority := g.requirement; v_project := r.project_id;
    if not exists (select 1 from public.people where id = v_holder and status = 'active' and not is_service_account) then
      perform app.fail('invalid_input', 'The alternate must be an active employee.');
    end if;
    -- The alternate must be free of conflicts on this decision chain (Vol 02 p.13 event 4).
    if v_holder = r.requested_by or v_holder = any (r.excluded_person_ids)
       or exists (select 1 from public.approval_gates og join public.approval_requests orq on orq.id = og.request_id
                   where orq.chain_id = r.chain_id and og.decided_by = v_holder and og.state = 'approved'
                     and orq.state in ('open', 'approved')
                     and (og.request_id = r.id or (og.requirement in ('TEC', 'FIN') and og.requirement <> g.requirement))) then
      perform app.fail('authority_conflict', 'The proposed alternate already acted on this matter and cannot decide it.');
    end if;
    if exists (select 1 from public.authority_assignments a where a.scope_type = 'transaction' and a.gate_id = v_gate
                 and (a.valid_until is null or a.valid_until > now())) then
      perform app.fail('invalid_input', 'This decision already has an alternate.');
    end if;
    v_title := 'Assign an alternate approver for one decision';

  elsif v_mode = 'temporary_cover' then
    perform app.require_fields(p, 'authority', 'covered_person_id', 'holder_id', 'ends_at');
    if v_authority not in ('TEC', 'FIN') then perform app.fail('invalid_input', 'Choose TEC or FIN.'); end if;
    if v_covered = v_holder then perform app.fail('invalid_input', 'A person cannot cover themselves.'); end if;
    if not exists (select 1 from public.people where id = v_holder and status = 'active' and not is_service_account) then
      perform app.fail('invalid_input', 'The cover must be an active employee.');
    end if;
    -- No overlapping cover for the same scope and role, and no chained delegates (Vol 02 p.5).
    if exists (select 1 from public.authority_covers c
                where c.authority = v_authority and c.valid_until > v_start and c.valid_from < v_end
                  and (c.covered_person_id in (v_covered, v_holder) or c.cover_person_id = v_covered)
                  and (c.scope_type = 'company' or v_project is null or c.project_id = v_project)) then
      perform app.fail('invalid_input', 'An overlapping cover already exists for this role, or the cover would be chained.');
    end if;
    v_title := 'Temporary cover for an approver';

  elsif v_mode = 'revoke' then
    perform app.require_fields(p, 'target_change_id');
    select * into t from public.routing_changes where id = v_target;
    if not found or t.state not in ('confirmed', 'active') then
      perform app.fail('invalid_input', 'Only a confirmed or active routing change can be revoked.');
    end if;
    v_project := t.project_id;
    v_title := 'Revoke a routing change';
  else
    perform app.fail('invalid_input', 'Unknown routing mode.');
  end if;

  v_ref := app.next_ref('routing_change', 'LC-RC', 5);
  insert into public.routing_changes (id, ref, mode, project_id, gate_id, authority, tec_holder_id, fin_holder_id,
    holder_id, covered_person_id, target_change_id, starts_at, ends_at, reason, proposed_by)
  values (v_id, v_ref, v_mode, v_project, v_gate, v_authority, v_tec, v_fin, v_holder, v_covered, v_target,
    v_start, v_end, btrim(p ->> 'reason'), p_actor);

  perform app.log_event(p_actor, 'A06.PROPOSE', 'routing_change', v_id, v_ref, v_project, null, 'proposed', 1,
    p ->> 'reason', jsonb_build_object('mode', v_mode));

  -- Two distinct management confirmations on the same revision. The proposer's confirmation is
  -- recorded as the first. The second manager is still required (test FT03).
  v_request := app.open_approval(p_actor, 'A06', 'routing_change', v_id, v_ref, 1, v_project, v_title,
    jsonb_build_object('mode', v_mode),
    jsonb_build_array(
      jsonb_build_object('requirement', 'MGT', 'seq', 1, 'slot', 1, 'label', 'First management confirmation'),
      jsonb_build_object('requirement', 'MGT', 'seq', 1, 'slot', 2, 'label', 'Second management confirmation')));
  select id into v_first_gate from public.approval_gates where request_id = v_request and slot = 1;
  perform app.gate_decide(p_actor, v_first_gate, 1, 'approve', 'Proposer confirmation');

  return jsonb_build_object('routing_change_id', v_id, 'ref', v_ref, 'request_id', v_request,
    'preview', app.routing_preview(p));
end $$;

create or replace function app.routing_apply(r public.approval_requests, p_actor uuid)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare
  c public.routing_changes;
  t public.routing_changes;
  v_start timestamptz;
  v_person uuid;
begin
  select * into c from public.routing_changes where id = r.subject_id for update;
  v_start := greatest(c.starts_at, now());

  if c.mode = 'company_pair' then
    if c.ends_at is null then
      -- a permanent change replaces the open-ended default. The earlier rows stay as history.
      update public.authority_assignments
         set valid_until = greatest(v_start, valid_from), closed_by_change_id = c.id
       where scope_type = 'company' and valid_until is null;
    end if;
    insert into public.authority_assignments (authority, scope_type, holder_id, valid_from, valid_until, routing_change_id)
    values ('TEC', 'company', c.tec_holder_id, v_start, c.ends_at, c.id),
           ('FIN', 'company', c.fin_holder_id, v_start, c.ends_at, c.id);
  elsif c.mode = 'project_pair' then
    insert into public.authority_assignments (authority, scope_type, project_id, holder_id, valid_from, valid_until, routing_change_id)
    values ('TEC', 'project', c.project_id, c.tec_holder_id, v_start, c.ends_at, c.id),
           ('FIN', 'project', c.project_id, c.fin_holder_id, v_start, c.ends_at, c.id);
  elsif c.mode = 'transaction' then
    insert into public.authority_assignments (authority, scope_type, project_id, gate_id, holder_id, valid_from, valid_until, routing_change_id)
    values (c.authority, 'transaction', c.project_id, c.gate_id, c.holder_id, v_start, c.ends_at, c.id);
  elsif c.mode = 'temporary_cover' then
    insert into public.authority_covers (authority, scope_type, project_id, covered_person_id, cover_person_id,
      valid_from, valid_until, routing_change_id)
    values (c.authority, case when c.project_id is null then 'company' else 'project' end, c.project_id,
      c.covered_person_id, c.holder_id, v_start, c.ends_at, c.id);
  elsif c.mode = 'revoke' then
    select * into t from public.routing_changes where id = c.target_change_id for update;
    update public.authority_assignments
       set valid_until = greatest(now(), valid_from)
     where routing_change_id = t.id and (valid_until is null or valid_until > now());
    update public.authority_covers
       set valid_until = greatest(now(), valid_from + interval '1 microsecond')
     where routing_change_id = t.id and valid_until > now();
    -- restore the default that a permanent company change had replaced
    insert into public.authority_assignments (authority, scope_type, holder_id, valid_from, routing_change_id)
    select a.authority, 'company', a.holder_id, now(), c.id
      from public.authority_assignments a where a.closed_by_change_id = t.id;
    update public.routing_changes set state = 'revoked', ended_at = now() where id = t.id;
    perform app.log_event(p_actor, 'A06.REVOKED', 'routing_change', t.id, t.ref, t.project_id, t.state, 'revoked',
      t.revision, c.reason, jsonb_build_object('by_change', c.ref));
  end if;

  update public.routing_changes
     set state = case when c.mode = 'revoke' then 'expired'
                      when v_start <= now() then 'active' else 'confirmed' end,
         confirmed_at = now(),
         ended_at = case when c.mode = 'revoke' then now() end
   where id = c.id;
  perform app.log_event(p_actor, 'A06.CONFIRMED', 'routing_change', c.id, c.ref, c.project_id, 'proposed',
    case when v_start <= now() then 'active' else 'confirmed' end, c.revision, c.reason,
    jsonb_build_object('mode', c.mode, 'starts_at', v_start, 'ends_at', c.ends_at));

  if v_start <= now() then
    perform app.refresh_authority_gates();
  end if;
  for v_person in
    select distinct x from unnest(array[c.tec_holder_id, c.fin_holder_id, c.holder_id, c.covered_person_id]) x
     where x is not null
  loop
    perform app.notify(v_person, 'info', 'Approval routing changed', 'A routing change that involves you was confirmed.',
      'routing_change', c.id, c.ref, 'routing', 'routing:' || c.id::text || ':confirmed:' || v_person::text);
  end loop;
  return jsonb_build_object('routing_change_id', c.id, 'effective_from', v_start);
end $$;

-- Called by the scheduler: activate confirmed changes at their start and expire them at their end.
create or replace function app.routing_tick()
returns int language plpgsql security definer set search_path = '' as $$
declare c record; v_count int := 0; v_person uuid;
begin
  perform app.authority_lock();
  for c in select * from public.routing_changes where state = 'confirmed' and starts_at <= now() loop
    update public.routing_changes set state = 'active' where id = c.id;
    perform app.log_event(app.bot_id(), 'A06.ACTIVE', 'routing_change', c.id, c.ref, c.project_id, 'confirmed', 'active', c.revision);
    v_count := v_count + 1;
  end loop;
  for c in select * from public.routing_changes
            where state in ('confirmed', 'active') and ends_at is not null and ends_at <= now() loop
    update public.routing_changes set state = 'expired', ended_at = now() where id = c.id;
    perform app.log_event(app.bot_id(), 'A06.EXPIRED', 'routing_change', c.id, c.ref, c.project_id, c.state, 'expired', c.revision);
    for v_person in
      select distinct x from unnest(array[c.tec_holder_id, c.fin_holder_id, c.holder_id, c.covered_person_id]) x
       where x is not null
    loop
      perform app.notify(v_person, 'info', 'Approval routing returned to the previous assignment',
        'A time-limited routing change that involves you has ended.',
        'routing_change', c.id, c.ref, 'routing', 'routing:' || c.id::text || ':expired:' || v_person::text);
    end loop;
    v_count := v_count + 1;
  end loop;
  if v_count > 0 then
    perform app.refresh_authority_gates();
  end if;
  return v_count;
end $$;

-- ---------------------------------------------------------------------------------------------
-- ACT.A05 Grant access / ACT.A07 Revoke access
-- ---------------------------------------------------------------------------------------------
create or replace function app.op_role_request_grant(p_actor uuid, p jsonb)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare
  v_person uuid := app.j_uuid(p, 'person_id');
  v_role text := p ->> 'role_code';
  v_scope text := coalesce(p ->> 'scope_type', 'company');
  v_division uuid := app.j_uuid(p, 'division_id');
  v_project uuid := app.j_uuid(p, 'project_id');
  v_process uuid := app.j_uuid(p, 'process_id');
  v_pm uuid; v_lead_division uuid; v_project_ref text;
  v_request uuid; v_allowed boolean := false; v_name text;
begin
  perform app.require_fields(p, 'person_id', 'role_code', 'reason');
  if not exists (select 1 from public.roles where code = v_role and not is_service) then
    perform app.fail('invalid_input', 'This role cannot be granted.');
  end if;
  -- TEC and FIN are routed through A06 only. A05 can never create a parallel approver (Vol 02 p.12).
  if v_role in ('TEC', 'FIN') then
    perform app.fail('forbidden', 'Technical and financial authority is assigned through a routing change (A06), not a role grant.');
  end if;
  if v_role = 'SIGN' and app.j_text(p, 'mandate_ref') is null then
    perform app.fail('missing_fields', 'A signatory role needs a recorded mandate reference and its limits.');
  end if;
  select full_name into v_name from public.people where id = v_person and status in ('pending', 'active') and not is_service_account;
  if not found then perform app.fail('invalid_input', 'Choose an employee.'); end if;

  if v_scope = 'project' then
    perform app.require_fields(p, 'project_id');
    execute 'select pm_id, lead_division_id, ref from public.projects where id = $1'
      into v_pm, v_lead_division, v_project_ref using v_project;
  end if;

  if app.person_has_role(p_actor, 'MGT') then
    v_allowed := true;
  elsif v_scope = 'division' and app.person_has_role(p_actor, 'LEAD', null, v_division) then
    v_allowed := true;
  elsif v_scope = 'project' and (v_pm = p_actor or app.person_has_role(p_actor, 'LEAD', null, v_lead_division)) then
    v_allowed := true;
  end if;
  if not v_allowed then
    perform app.fail('forbidden', 'Only management, the division lead or the project owner can request this assignment.');
  end if;
  if v_role in ('MGT', 'IT', 'AUD', 'SIGN') and v_scope <> 'company' then
    perform app.fail('invalid_input', 'This role is granted at company scope.');
  end if;

  -- The beneficiary can never decide their own grant (block self-grant).
  v_request := app.open_approval(p_actor, 'A05', 'person', v_person, null, 1, v_project,
    'Grant role ' || v_role || ' (' || v_scope || ' scope)',
    p || jsonb_build_object('scope_type', v_scope),
    jsonb_build_array(jsonb_build_object('requirement', 'MGT', 'seq', 1)),
    null, array[v_person]);
  return jsonb_build_object('request_id', v_request);
end $$;

create or replace function app.role_apply_grant(r public.approval_requests, p_actor uuid)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare v_id uuid; p jsonb := r.payload;
begin
  insert into public.role_assignments (person_id, role_code, scope_type, division_id, project_id, process_id,
    duties, exclusions, mandate_ref, backup_person_id, valid_from, valid_until, granted_by, approval_request_id)
  values (app.j_uuid(p, 'person_id'), p ->> 'role_code', p ->> 'scope_type', app.j_uuid(p, 'division_id'),
    app.j_uuid(p, 'project_id'), app.j_uuid(p, 'process_id'), app.j_text(p, 'duties'), app.j_text(p, 'exclusions'),
    app.j_text(p, 'mandate_ref'), app.j_uuid(p, 'backup_person_id'),
    coalesce(app.j_ts(p, 'valid_from'), now()), app.j_ts(p, 'valid_until'), p_actor, r.id)
  returning id into v_id;
  perform app.log_event(p_actor, 'A05.GRANT', 'person', r.subject_id, null, r.project_id, null, null, null,
    p ->> 'reason', jsonb_build_object('role_assignment_id', v_id, 'role', p ->> 'role_code',
      'scope_type', p ->> 'scope_type', 'requested_by', r.requested_by));
  perform app.notify(app.j_uuid(p, 'person_id'), 'info', 'A role assignment was approved for you',
    'Role ' || (p ->> 'role_code') || ' is now active within its scope.', 'person', r.subject_id, null,
    'role', 'role:' || v_id::text);
  return jsonb_build_object('role_assignment_id', v_id);
end $$;

-- Work that loses its owner goes to management as a visible exception, never to a vacant queue.
create or replace function app.flag_orphaned_work(p_person uuid, p_actor uuid)
returns int language plpgsql security definer set search_path = '' as $$
declare t record; v_count int := 0;
begin
  for t in execute
    'select id, ref, project_id from public.tasks
      where owner_id = $1 and state in (''assigned'', ''ready'', ''active'', ''blocked'', ''correction'')' using p_person
  loop
    perform app.raise_exception_case('unowned_work', 'task', t.id, t.ref, t.project_id,
      'Open work lost its owner and needs reassignment. The original deadline is unchanged.',
      'Transfer the task to an eligible employee.', 'task-owner:' || t.id::text);
    v_count := v_count + 1;
  end loop;
  return v_count;
end $$;

create or replace function app.op_role_revoke(p_actor uuid, p jsonb)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare ra public.role_assignments;
begin
  perform app.require_fields(p, 'role_assignment_id', 'reason');
  if not app.person_has_role(p_actor, 'MGT') then
    perform app.fail('forbidden', 'Only management can revoke access.');
  end if;
  select * into ra from public.role_assignments where id = app.j_uuid(p, 'role_assignment_id') for update;
  if not found or ra.revoked_at is not null then
    perform app.fail('not_found', 'This assignment is not active.');
  end if;
  if ra.role_code = 'MGT' and ra.person_id = p_actor then
    perform app.fail('forbidden', 'A manager cannot remove their own management role.');
  end if;
  update public.role_assignments set revoked_at = now(), revoked_by = p_actor, revoke_reason = btrim(p ->> 'reason')
   where id = ra.id;
  perform app.log_event(p_actor, 'A07.REVOKE', 'person', ra.person_id, null, ra.project_id, null, null, null,
    p ->> 'reason', jsonb_build_object('role_assignment_id', ra.id, 'role', ra.role_code, 'scope_type', ra.scope_type));
  perform app.notify(ra.person_id, 'info', 'A role assignment ended',
    'Role ' || ra.role_code || ' is no longer active for you.', 'person', ra.person_id, null, 'role',
    'role-revoked:' || ra.id::text);
  return jsonb_build_object('role_assignment_id', ra.id);
end $$;

-- ---------------------------------------------------------------------------------------------
-- People (FORM.VA01 Registration, joiner / leaver, Vol 02 p.7)
-- ---------------------------------------------------------------------------------------------
create or replace function app.op_person_save(p_actor uuid, p jsonb)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare v_id uuid := app.j_uuid(p, 'person_id'); v_ref text; v_before text;
begin
  if not app.person_has_role(p_actor, 'MGT') then
    perform app.fail('forbidden', 'Only management can register or change an employee record.');
  end if;
  perform app.require_fields(p, 'full_name');
  if app.j_text(p, 'email') is not null and exists (
       select 1 from public.people where lower(email) = lower(app.j_text(p, 'email')) and id is distinct from v_id) then
    perform app.fail('invalid_input', 'Another employee record already uses this email address.');
  end if;
  if v_id is null then
    v_ref := coalesce(app.j_text(p, 'employee_ref'), app.next_ref('employee', 'LC-E', 4));
    if exists (select 1 from public.people where employee_ref = v_ref) then
      perform app.fail('invalid_input', 'This employee reference is already in use.');
    end if;
    insert into public.people (employee_ref, full_name, email, phone, job_title, primary_division_id, status, created_by)
    values (v_ref, btrim(p ->> 'full_name'), lower(app.j_text(p, 'email')), app.j_text(p, 'phone'),
      app.j_text(p, 'job_title'), app.j_uuid(p, 'primary_division_id'), 'pending', p_actor)
    returning id into v_id;
    perform app.log_event(p_actor, 'VA01.REGISTER', 'person', v_id, v_ref, null, null, 'pending');
  else
    select status into v_before from public.people where id = v_id for update;
    if not found then perform app.fail('not_found', 'This item is unavailable.'); end if;
    update public.people
       set full_name = btrim(p ->> 'full_name'), email = lower(app.j_text(p, 'email')), phone = app.j_text(p, 'phone'),
           job_title = app.j_text(p, 'job_title'), primary_division_id = app.j_uuid(p, 'primary_division_id')
     where id = v_id returning employee_ref into v_ref;
    perform app.log_event(p_actor, 'PERSON.UPDATE', 'person', v_id, v_ref);
  end if;
  return jsonb_build_object('person_id', v_id, 'employee_ref', v_ref);
end $$;

create or replace function app.op_person_set_status(p_actor uuid, p jsonb)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare pe public.people; v_status text := p ->> 'status'; v_orphans int := 0;
begin
  perform app.require_fields(p, 'person_id', 'status');
  if not app.person_has_role(p_actor, 'MGT') then
    perform app.fail('forbidden', 'Only management can change an employee status.');
  end if;
  if v_status not in ('active', 'suspended', 'departed') then
    perform app.fail('invalid_input', 'Unknown status.');
  end if;
  select * into pe from public.people where id = app.j_uuid(p, 'person_id') for update;
  if not found or pe.is_service_account then perform app.fail('not_found', 'This item is unavailable.'); end if;
  if pe.id = p_actor and v_status <> 'active' then
    perform app.fail('forbidden', 'You cannot deactivate your own account.');
  end if;
  if v_status <> 'active' and coalesce(btrim(p ->> 'reason'), '') = '' then
    perform app.fail('missing_fields', 'A reason is required.');
  end if;
  update public.people set status = v_status,
         deactivated_at = case when v_status = 'active' then null else now() end
   where id = pe.id;
  if v_status <> 'active' then
    -- Access ends with the status. Open work becomes a visible management exception.
    v_orphans := app.flag_orphaned_work(pe.id, p_actor);
    update public.inbox_items set state = 'withdrawn', closed_at = now()
     where recipient_id = pe.id and state in ('open', 'read');
    perform app.refresh_authority_gates();
  end if;
  perform app.log_event(p_actor, 'PERSON.STATUS', 'person', pe.id, pe.employee_ref, null, pe.status, v_status, null,
    p ->> 'reason', jsonb_build_object('open_work_flagged', v_orphans));
  return jsonb_build_object('person_id', pe.id, 'status', v_status, 'open_work_flagged', v_orphans);
end $$;

-- Link a login to a person. Only the server (service role) may call this, after management
-- registered the employee. A login without an active person record has no access at all.
create or replace function public.admin_link_person(p_person uuid, p_auth_user uuid, p_actor uuid default null)
returns void language plpgsql security definer set search_path = '' as $$
declare v_ref text;
begin
  if exists (select 1 from public.people where auth_user_id = p_auth_user and id <> p_person) then
    raise exception 'This login is already linked to another person.' using errcode = 'P0001', detail = 'invalid_input';
  end if;
  update public.people
     set auth_user_id = p_auth_user,
         email = coalesce((select u.email from auth.users u where u.id = p_auth_user), email)
   where id = p_person and not is_service_account
   returning employee_ref into v_ref;
  if not found then
    raise exception 'Unknown person.' using errcode = 'P0001', detail = 'not_found';
  end if;
  perform app.log_event(coalesce(p_actor, app.bot_id()), 'PERSON.LOGIN_LINKED', 'person', p_person, v_ref);
end $$;

-- ---------------------------------------------------------------------------------------------
-- ACT.A11 Change policy: both managers confirm. The prior configuration is preserved.
-- ---------------------------------------------------------------------------------------------
create or replace function app.op_policy_propose(p_actor uuid, p jsonb)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare s public.policy_settings; v_request uuid; v_gate uuid; v_is_mgt boolean;
begin
  perform app.require_fields(p, 'key', 'reason');
  if p -> 'value' is null then perform app.fail('missing_fields', 'Missing required information: value.'); end if;
  v_is_mgt := app.person_has_role(p_actor, 'MGT');
  if not (v_is_mgt or app.person_has_role(p_actor, 'IT')) then
    perform app.fail('forbidden', 'Only management or the platform operator can propose a policy change.');
  end if;
  select * into s from public.policy_settings where key = p ->> 'key';
  if not found then perform app.fail('not_found', 'Unknown policy setting.'); end if;
  if jsonb_typeof(p -> 'value') <> jsonb_typeof(s.value) then
    perform app.fail('invalid_input', 'The new value must have the same type as the current value.');
  end if;
  v_request := app.open_approval(p_actor, 'A11', 'policy', md5(s.key)::uuid, s.key, s.version, null,
    'Change policy setting ' || s.key,
    jsonb_build_object('key', s.key, 'value', p -> 'value', 'prior_value', s.value, 'reason', p ->> 'reason',
      'status', coalesce(p ->> 'status', 'confirmed')),
    jsonb_build_array(
      jsonb_build_object('requirement', 'MGT', 'seq', 1, 'slot', 1, 'label', 'First management confirmation'),
      jsonb_build_object('requirement', 'MGT', 'seq', 1, 'slot', 2, 'label', 'Second management confirmation')));
  if v_is_mgt then
    select id into v_gate from public.approval_gates where request_id = v_request and slot = 1;
    perform app.gate_decide(p_actor, v_gate, s.version, 'approve', 'Proposer confirmation');
  end if;
  return jsonb_build_object('request_id', v_request);
end $$;

create or replace function app.policy_apply(r public.approval_requests, p_actor uuid)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare s public.policy_settings;
begin
  select * into s from public.policy_settings where key = r.payload ->> 'key' for update;
  if s.version <> r.subject_revision then
    perform app.fail('stale_version', 'This setting changed after the proposal was made. Propose the change again.');
  end if;
  insert into public.policy_setting_history (key, version, value, status, changed_by, approval_request_id, reason)
  values (s.key, s.version, s.value, s.status, p_actor, r.id, r.payload ->> 'reason');
  update public.policy_settings
     set value = r.payload -> 'value', status = coalesce(r.payload ->> 'status', 'confirmed'),
         version = s.version + 1, updated_by = p_actor, updated_at = now()
   where key = s.key;
  perform app.log_event(p_actor, 'A11.POLICY', 'policy', r.subject_id, s.key, null, null, null, s.version + 1,
    r.payload ->> 'reason', jsonb_build_object('prior', s.value, 'new', r.payload -> 'value'));
  return jsonb_build_object('key', s.key, 'version', s.version + 1);
end $$;

-- ---------------------------------------------------------------------------------------------
-- Exceptions and inbox housekeeping
-- ---------------------------------------------------------------------------------------------
create or replace function app.op_exception_resolve(p_actor uuid, p jsonb)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare e public.exceptions;
begin
  perform app.require_fields(p, 'exception_id', 'resolution');
  select * into e from public.exceptions where id = app.j_uuid(p, 'exception_id') for update;
  if not found or e.state <> 'open' then perform app.fail('not_found', 'This item is unavailable.'); end if;
  if not (app.person_has_role(p_actor, 'MGT') or e.owner_id is not distinct from p_actor) then
    perform app.fail('forbidden', 'Only management or the named exception owner can close this exception.');
  end if;
  -- Authority exceptions close only when the underlying decision is resolved, never by hand.
  if e.kind in ('authority_conflict', 'vacant_authority') then
    perform app.fail('policy_hold', 'This exception closes when an eligible approver decides. Assign an alternate through a routing change.');
  end if;
  update public.exceptions set state = 'resolved', resolved_at = now(), resolved_by = p_actor,
         resolution = btrim(p ->> 'resolution') where id = e.id;
  return jsonb_build_object('exception_id', e.id);
end $$;

create or replace function app.op_exception_assign(p_actor uuid, p jsonb)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare e public.exceptions;
begin
  perform app.require_fields(p, 'exception_id', 'owner_id');
  if not app.person_has_role(p_actor, 'MGT') then
    perform app.fail('forbidden', 'Only management can name an exception owner.');
  end if;
  select * into e from public.exceptions where id = app.j_uuid(p, 'exception_id') for update;
  if not found or e.state <> 'open' then perform app.fail('not_found', 'This item is unavailable.'); end if;
  update public.exceptions set owner_id = app.j_uuid(p, 'owner_id') where id = e.id;
  perform app.notify(app.j_uuid(p, 'owner_id'), 'action', 'An exception was assigned to you', e.summary,
    e.subject_type, e.subject_id, e.subject_ref, 'exception', 'exception-owner:' || e.id::text || ':' || (p ->> 'owner_id'));
  return jsonb_build_object('exception_id', e.id);
end $$;

create or replace function app.op_inbox_mark(p_actor uuid, p jsonb)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare v_count int;
begin
  -- Marking read never approves or completes anything (Vol 12 p.17).
  update public.inbox_items
     set state = case when kind in ('info', 'reminder', 'escalation', 'alert') and coalesce(p ->> 'state', 'read') = 'resolved'
                      then 'resolved' else 'read' end,
         read_at = coalesce(read_at, now()),
         closed_at = case when kind in ('info', 'reminder', 'escalation', 'alert') and coalesce(p ->> 'state', 'read') = 'resolved'
                      then now() else closed_at end
   where recipient_id = p_actor and state in ('open', 'read')
     and (p -> 'ids' is null or id in (select (x #>> '{}')::uuid from jsonb_array_elements(p -> 'ids') x));
  get diagnostics v_count = row_count;
  return jsonb_build_object('updated', v_count);
end $$;

create or replace function app.op_push_subscribe(p_actor uuid, p jsonb)
returns jsonb language plpgsql security definer set search_path = '' as $$
begin
  perform app.require_fields(p, 'endpoint', 'p256dh', 'auth');
  insert into public.push_subscriptions (person_id, endpoint, p256dh, auth_secret, user_agent, last_seen_at)
  values (p_actor, p ->> 'endpoint', p ->> 'p256dh', p ->> 'auth', p ->> 'user_agent', now())
  on conflict (endpoint) do update
     set person_id = excluded.person_id, p256dh = excluded.p256dh, auth_secret = excluded.auth_secret,
         user_agent = excluded.user_agent, last_seen_at = now(), revoked_at = null;
  return '{}'::jsonb;
end $$;

create or replace function app.op_push_unsubscribe(p_actor uuid, p jsonb)
returns jsonb language plpgsql security definer set search_path = '' as $$
begin
  update public.push_subscriptions set revoked_at = now()
   where person_id = p_actor and revoked_at is null
     and (app.j_text(p, 'endpoint') is null or endpoint = p ->> 'endpoint');
  return '{}'::jsonb;
end $$;
