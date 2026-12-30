-- 0031 Volume 13, part 2: figures K01-K18, the evidence of one person, and the summary papers
--      (R04 management brief, R05 weekly and monthly review, R06 money and supply, R07 office work)
--
-- Rules carried here
--   * A figure is always the sum of rows that can be opened. Rates add numerators and denominators first.
--   * No eligible record gives no rate. A source that does not exist is named, never shown as zero.
--   * Different currencies and units are never added together.
--   * Waiting for a reviewer, a confirmed hold and a late delivery stay three separate facts.

create table public.metric_definitions (
  id          text not null,
  version     int not null default 1,
  position    int not null,
  name        text not null,
  calculation text not null,
  source      text not null,
  guard       text not null,
  owner       text not null,                     -- who confirms the underlying records
  kind        text not null check (kind in ('rate', 'mean', 'sum', 'count', 'each', 'none')),
  unit        text not null,
  is_balance  boolean not null,                  -- a balance uses the last day of a period, a movement adds the days
  valid_from  date not null default '2026-01-01',
  primary key (id, version)
);
insert into public.metric_definitions (id, position, name, calculation, source, guard, owner, kind, unit, is_balance) values
  ('K01', 1, 'Reports published on time', 'Expected reports published by the target time, divided by all expected reports.', 'Expected list and first publication.', 'A repeated run counts once.', 'Platform operator', 'rate', '%', false),
  ('K02', 2, 'Complete reports', 'Expected reports with every required input settled and every source readable, divided by all expected reports.', 'Daily reports.', 'A missing report and an input still under review are not complete.', 'Project and process owners', 'rate', '%', false),
  ('K03', 3, 'Inputs received in time', 'Required daily updates received by the cutoff, divided by the updates due.', 'Daily logs.', 'Days that are not working days and paused projects are left out.', 'Project owners', 'rate', '%', false),
  ('K04', 4, 'Open cases at the end', 'Opening + new + reopened + moved in - closed - declined - cancelled - moved out.', 'Case history of each process.', 'A case that moves between processes does not change the company total.', 'Process owners', 'sum', 'cases', true),
  ('K05', 5, 'Overdue work', 'Open items past their due time, divided by open items that have a due time.', 'Tasks and cases.', 'Items without a due time are listed apart.', 'Work leads', 'rate', '%', true),
  ('K06', 6, 'Accepted progress', 'Approved weight of each package times its accepted share, added up.', 'Approved plan and accepted work.', 'Weights must total 100. Projects are never averaged.', 'Project owners', 'each', '%', true),
  ('K07', 7, 'Behind plan', 'Planned share minus accepted share at the same cutoff, in percentage points.', 'Approved plan and accepted work.', 'A positive figure means behind plan.', 'Project owners', 'each', 'points', true),
  ('K08', 8, 'Passed the first inspection', 'Units accepted at their first inspection, divided by units with a finished first inspection.', 'Inspections.', 'A numbered position is one unit, otherwise one inspection is. Passing a repeat never adds to this figure.', 'Independent reviewers', 'rate', '%', false),
  ('K09', 9, 'Time to decide', 'Working time from ready for decision to the decision, on average.', 'Decision history.', 'Decisions still waiting are listed with their age and are not in the average.', 'Decision makers', 'mean', 'working hours', false),
  ('K10', 10, 'Cash below reserve', 'Reserve minus the forecast closing cash, when positive.', 'Cash plan of the Finance volume.', 'The Finance volume is not part of this platform yet, so there is no cash figure.', 'Finance', 'none', 'money', true),
  ('K11', 11, 'Staff advances not settled', 'Issued minus verified expenses and confirmed returns.', 'Advance ledger.', 'A negative balance needs a check. Currencies stay apart.', 'Finance', 'sum', 'money', true),
  ('K12', 12, 'Offers waiting for the client', 'Offered lines still without an answer, with the open part of a split line.', 'Variation and claim offers.', 'Rejected and withdrawn parts are left out. Payment is a separate fact.', 'Finance and contract owner', 'sum', 'money', true),
  ('K13', 13, 'Free stock', 'Accepted usable stock minus active reservations, for each item and place.', 'Stock register.', 'Held stock is left out first. Units are never added together.', 'Store', 'each', 'units', true),
  ('K14', 14, 'Assets seen in a count', 'Numbered company assets seen in the period, divided by the numbered assets the company should have.', 'Stock counts.', 'Newly found assets are listed apart until they are matched.', 'Store and holders', 'rate', '%', true),
  ('K15', 15, 'Follow-ups overdue', 'Open obligations whose follow-up time has passed.', 'Renewals, holds, supplier problems and contract events.', 'Obligations without a follow-up date are listed apart.', 'Case owners', 'count', 'cases', true),
  ('K16', 16, 'Delivered on time', 'Work due in the period with a first valid submission by its due time, divided by the work due.', 'Assignment and submission history.', 'Work with an unsettled question is listed apart. Reviewer time is never held against the delivery.', 'Work leads', 'rate', '%', false),
  ('K17', 17, 'Accepted at the first review', 'Work accepted at its first review, divided by work with a finished first review.', 'Submission history.', 'Work still waiting for its review is not a failure.', 'Independent reviewers', 'rate', '%', false),
  ('K18', 18, 'Confirmed blocked time', 'Working time covered by confirmed holds. Overlap counts once and breaks are left out.', 'Holds on tasks.', 'A blocked hour never moves a due time by itself.', 'Work leads', 'sum', 'working hours', false);

create table public.metric_observations (
  id            uuid primary key default gen_random_uuid(),
  business_date date not null,
  metric        text not null,
  version       int not null,
  unit          text not null,
  numerator     numeric,
  denominator   numeric,
  value         numeric,
  missing       int not null default 0,          -- rows known but outside the figure
  state         text not null check (state in ('ok', 'none', 'unavailable')),
  sources       jsonb not null,                  -- the rows behind the figure, as they stood
  observed_at   timestamptz not null default now(),
  foreign key (metric, version) references public.metric_definitions (id, version),
  unique (business_date, metric, version, unit)
);
create trigger metric_observations_immutable before update or delete on public.metric_observations for each row execute function app.block_mutation();

-- Summary papers: one original per family, subject and date. Amendments follow the last edition.
create table public.report_papers (
  id               uuid primary key default gen_random_uuid(),
  family           text not null check (family in ('R04', 'R05', 'R05M', 'R06', 'R07')),
  subject          text not null default 'company',
  project_id       uuid references public.projects(id),
  business_date    date not null,
  period_from      date not null,
  cutoff_at        timestamptz not null,
  edition          int not null,
  kind             text not null check (kind in ('original', 'amendment')),
  content          jsonb not null,
  amendment_reason text,
  rule_version     text not null,
  published_at     timestamptz not null default now(),
  unique (family, subject, business_date, edition),
  constraint report_papers_first_ck check ((edition = 1) = (kind = 'original'))
);
create index report_papers_project_idx on public.report_papers (project_id, business_date desc) where project_id is not null;
create trigger report_papers_immutable before update or delete on public.report_papers for each row execute function app.block_mutation();

-- ---------------------------------------------------------------------------------------------
-- Deliverables of a period (R08, K16-K18). One controlled task is one deliverable.
-- ---------------------------------------------------------------------------------------------
create or replace function app.task_holder_at(p_task uuid, p_at timestamptz, out person uuid, out since timestamptz)
language sql stable security definer set search_path = '' as $$
  select coalesce(x.p, (select coalesce((select (e.details ->> 'from_owner')::uuid from public.events e where e.subject_type = 'task' and e.subject_id = t.id and e.action = 'W21' order by e.seq limit 1), t.owner_id))), coalesce(x.at, t.assigned_at, t.created_at)
    from public.tasks t left join lateral (select coalesce(e.details ->> 'to_owner', e.details ->> 'owner_id')::uuid p, e.occurred_at at from public.events e where e.subject_type = 'task' and e.subject_id = t.id and e.to_state = 'assigned' and (e.details ? 'to_owner' or e.details ? 'owner_id') and e.occurred_at <= p_at order by e.seq desc limit 1) x on true where t.id = p_task
$$;
-- The due time in force at a moment, for the first delivery. A later extension never rewrites it.
create or replace function app.task_due_at(p_task uuid, p_at timestamptz)
returns timestamptz language sql stable security definer set search_path = '' as $$
  select case when t.cycle = 1 and p_at >= now() then t.due_at else coalesce((select coalesce(e.details ->> 'due_at', e.details ->> 'requested_due_at')::timestamptz from public.events e where e.subject_type = 'task' and e.subject_id = t.id and e.occurred_at <= p_at and (e.action in ('DEADLINE.SET', 'DEADLINE.APPROVE') or (e.to_state = 'assigned' and e.details ? 'due_at'))
      and e.seq < coalesce((select min(seq) from public.events where subject_type = 'task' and subject_id = t.id and action = 'W20'), 9223372036854775807) and coalesce(e.details ->> 'due_at', e.details ->> 'requested_due_at') is not null order by e.seq desc limit 1), t.original_due_at, t.due_at) end from public.tasks t where t.id = p_task
$$;

create or replace function app.deliverables(p_person uuid, p_from timestamptz, p_to timestamptz)
returns table (task_id uuid, ref text, title text, project_id uuid, person_id uuid, held_from timestamptz, original_due_at timestamptz, due_at timestamptz, due_changes jsonb, submitted_at timestamptz, class text, why text, carried boolean, first_review text, review_note text, decided_at timestamptz, reviewer text,
  work_minutes numeric, blocked_minutes numeric, review_minutes numeric, holds_waiting int, holds jsonb, holders jsonb)
language sql stable security definer set search_path = '' as $$
  with b as (
    select t.*, s.submitted_at s_at, s.state s_state, s.decided_at s_decided, s.decision_reason s_reason, s.decided_by s_by, app.task_due_at(t.id, coalesce(s.submitted_at, now())) d
      from public.tasks t left join lateral (select * from public.task_submissions x where x.task_id = t.id and x.state not in ('withdrawn', 'invalidated') and btrim(x.summary) <> '' and (not t.evidence_required or jsonb_array_length(x.evidence) > 0) order by x.revision_no limit 1) s on true
     where t.kind = 'controlled' and t.assigned_at is not null and (p_person is null or t.owner_id = p_person or exists (select 1 from public.events e where e.subject_type = 'task' and e.subject_id = t.id and p_person::text in (e.details ->> 'owner_id', e.details ->> 'to_owner', e.details ->> 'from_owner')))
  ), h as (
    select b.*, z.person hp, z.since hs, (select min(e.occurred_at) from public.events e where e.subject_type = 'task' and e.subject_id = b.id and e.to_state in ('cancelled', 'declined')) gone
      from b, lateral app.task_holder_at(b.id, least(b.d, b.s_at)) z where b.d is not null and b.d <= least(p_to, now()) and (b.d > p_from or b.s_at is null or b.s_at > p_from)
  ), c as (
    select h.*, k.excluded, k.open_ref, app.working_ranges(h.calendar_id, h.hs, coalesce(h.s_at, least(p_to, now()))) w,
           coalesce((select range_agg(tstzrange(x.checked_from, x.checked_to)) from public.task_blockers x where x.task_id = h.id and x.checked_state = 'confirmed'), '{}'::tstzmultirange) held
      from h left join lateral (select max(g.decision_note) filter (where g.effect = 'exclude') excluded, max(g.ref) filter (where g.state = 'open') open_ref from public.review_challenges g join public.reviews v on v.id = g.review_id where g.task_id = h.id and v.person_id = h.hp) k on true
     where (p_person is null or h.hp = p_person) and (h.d > p_from or h.gone is null or h.gone > p_from)
  )
  select c.id, c.ref, c.title, c.project_id, c.hp, c.hs, c.original_due_at, c.d,
    (select coalesce(jsonb_agg(jsonb_build_object('at', e.occurred_at, 'by', app.person_name(e.actor_id), 'from', e.details ->> 'prior_due_at', 'to', coalesce(e.details ->> 'due_at', e.details ->> 'requested_due_at'), 'reason', e.reason, 'after_due', e.occurred_at > (e.details ->> 'prior_due_at')::timestamptz) order by e.seq), '[]'::jsonb) from public.events e where e.subject_type = 'task' and e.subject_id = c.id and e.action in ('DEADLINE.SET', 'DEADLINE.APPROVE')),
    c.s_at,
    case when c.excluded is not null or (c.gone <= c.d and c.s_at is null) then 'excluded' when c.dispute_reason is not null or c.open_ref is not null then 'unresolved' when c.s_at <= c.d then 'on_time' when c.s_at is not null then 'late' else 'missing' end,
    case when c.excluded is not null then 'Decided after a challenge: ' || c.excluded when c.gone <= c.d and c.s_at is null then 'Cancelled before it was due' when c.dispute_reason is not null then 'Ownership is disputed: ' || c.dispute_reason when c.open_ref is not null then 'Challenged in ' || c.open_ref end,
    c.d <= p_from, case when c.s_at is null then null when c.s_state = 'accepted' then 'accepted' when c.s_state in ('returned', 'refused') then 'returned' else 'waiting' end, c.s_reason, c.s_decided, coalesce(app.person_name(c.s_by), app.person_name(c.reviewer_id)),
    app.range_minutes(c.w), app.range_minutes(c.w * c.held), case when c.s_at is not null then app.working_minutes(c.calendar_id, c.s_at, coalesce(c.s_decided, least(p_to, now()))) end,
    (select count(*)::int from public.task_blockers x where x.task_id = c.id and x.checked_state = 'waiting'),
    (select coalesce(jsonb_agg(jsonb_build_object('id', x.id, 'impact', x.impact, 'reason', x.reason_code, 'from', coalesce(x.checked_from, x.raised_at), 'to', coalesce(x.checked_to, x.resolved_at), 'state', x.checked_state, 'checked_by', app.person_name(x.checked_by), 'note', x.checked_note) order by x.raised_at), '[]'::jsonb) from public.task_blockers x where x.task_id = c.id),
    (select coalesce(jsonb_agg(jsonb_build_object('person', app.person_name(coalesce(e.details ->> 'to_owner', e.details ->> 'owner_id')::uuid), 'from', e.occurred_at) order by e.seq), '[]'::jsonb) from public.events e where e.subject_type = 'task' and e.subject_id = c.id and e.to_state = 'assigned' and (e.details ? 'to_owner' or e.details ? 'owner_id'))
    from c
$$;

-- ---------------------------------------------------------------------------------------------
-- The rows behind every figure
-- ---------------------------------------------------------------------------------------------
create or replace function app.metric_rows(p_metric text, p_from date, p_to date, p_basis text default 'original')
returns table (kind text, id uuid, ref text, title text, project_id uuid, num numeric, den numeric, unit text, state text, note text, at timestamptz)
language plpgsql stable security definer set search_path = '' as $$
declare f timestamptz := app.report_cutoff(p_from - 1); z timestamptz := least(app.report_cutoff(p_to), now()); v_unit text := (select d.unit from public.metric_definitions d where d.id = p_metric order by version desc limit 1);
begin
  case p_metric
  when 'K01', 'K02', 'K03' then
    return query select 'report', r.id, r.case_ref, coalesce(r.title, (select p.name from public.projects p where p.id = r.project_id), (select q.name from public.processes q where q.id = r.process_id)), coalesce(r.project_id, r.linked_projects[1]), x.n::int::numeric, 1::numeric, v_unit, case when x.n then 'counted' else 'missed' end,
        case when not r.produced then 'Not published' when p_metric = 'K01' and not x.n then 'Published after the target' when p_metric <> 'K01' and not x.n then case x.st when 'pending_review' then 'Input is waiting for review' when 'unavailable' then 'A source could not be read' else 'Input missing' end end, app.report_cutoff(r.business_date)
      from public.reports r join public.report_runs n on n.id = r.run_id, lateral (select case when p_basis = 'original' then (select e.input_status from public.report_editions e where e.report_id = r.id and e.edition = 1) else r.input_status end st) y,
        lateral (select y.st, coalesce(case p_metric when 'K01' then r.published_at <= n.publish_by when 'K02' then y.st in ('complete', 'no_activity_confirmed', 'not_required') else (select e.input_status from public.report_editions e where e.report_id = r.id and e.edition = 1) <> 'update_missing' end, false) n) x
     where r.business_date between p_from and p_to and (p_metric <> 'K03' or jsonb_array_length(r.expected_inputs) > 0);
  when 'K04' then
    return query select 'process', q.id, q.code, q.name, null::uuid, (v.x ->> 'closing')::numeric, null::numeric, v_unit, case when (v.x ->> 'reconciled')::boolean then 'counted' else 'unresolved' end,
        (v.x ->> 'opening') || ' open at the start, ' || (v.x ->> 'new') || ' new, ' || (v.x ->> 'reopened') || ' reopened, ' || (v.x ->> 'inbound') || ' moved in, ' || ((v.x ->> 'closed')::int + (v.x ->> 'declined')::int + (v.x ->> 'cancelled')::int) || ' finished, ' || (v.x ->> 'outbound') || ' moved out', null::timestamptz
      from public.processes q, lateral (select app.process_queue(q.id, f, z) x) v where q.is_active;
  when 'K05' then
    return query select 'task', t.id, t.ref, t.title, t.project_id, (t.due_at < z)::int::numeric, case when t.due_at is null then 0 else 1 end::numeric, v_unit, case when t.due_at is null then 'undated' when t.due_at < z then 'counted' else 'missed' end, case when t.due_at is null then 'No due time' when t.due_at < z then 'Overdue' else 'Not due yet' end, t.due_at
      from public.tasks t where t.kind = 'controlled' and t.state in ('assigned', 'ready', 'active', 'blocked', 'correction');
  when 'K06', 'K07' then
    return query select distinct on (r.project_id) 'report', r.id, p.ref, p.name, r.project_id, case when p_metric = 'K06' then (e.content -> 'progress' ->> 'accepted_pct')::numeric else (e.content -> 'progress' ->> 'planned_pct')::numeric - (e.content -> 'progress' ->> 'accepted_pct')::numeric end, null::numeric, v_unit,
        case when e.content -> 'progress' ->> 'accepted_pct' is null or (p_metric = 'K07' and e.content -> 'progress' ->> 'planned_pct' is null) then 'unavailable' else 'counted' end, coalesce(e.content -> 'progress' ->> 'reason', case when p_metric = 'K07' and e.content -> 'progress' ->> 'planned_pct' is null then 'The plan has no dates' end, 'Plan revision ' || (e.content -> 'progress' ->> 'baseline_revision')), e.cutoff_at
      from public.reports r join public.projects p on p.id = r.project_id join public.report_editions e on e.report_id = r.id and e.edition = case when p_basis = 'original' then 1 else r.current_edition end
     where r.business_date between p_from and p_to and e.content -> 'scope' ->> 'stage' in ('mobilizing', 'executing', 'testing', 'aftercare') order by r.project_id, r.business_date desc;
  when 'K08' then
    return query select 'inspection', i.id, i.ref, coalesce(q.title, i.criterion), i.project_id, case when cardinality(coalesce(i.point_ids, '{}')) > 0 then cardinality(coalesce(i.accepted_point_ids, '{}')) else (i.result = 'accepted')::int end::numeric, greatest(cardinality(coalesce(i.point_ids, '{}')), 1)::numeric, v_unit, case when i.result = 'accepted' then 'counted' else 'missed' end, i.decision_note, i.decided_at
      from public.inspections i left join public.quality_points q on q.id = i.quality_point_id where i.state = 'resolved' and i.result <> 'not_performed' and i.prior_id is null and i.retest_of_id is null and i.decided_at > f and i.decided_at <= z;
  when 'K09' then
    return query select 'approval', r.id, r.ref, r.title, r.project_id, round(app.working_minutes(null, g.opened_at, least(coalesce(g.decided_at, z), z)) / 60, 2), case when g.decided_at <= z then 1 else 0 end::numeric, v_unit, case when g.decided_at <= z then 'counted' else 'waiting' end, g.label || case when g.decided_at <= z then ', ' || coalesce(app.person_name(g.decided_by), '') else ', still waiting' end, g.opened_at
      from public.approval_gates g join public.approval_requests r on r.id = g.request_id where g.opened_at <= z and ((g.decided_at > f and g.decided_at <= z) or (g.decided_at is null and g.state in ('pending', 'held') and r.state = 'open'));
  when 'K11' then
    return query select 'buy_advance', a.id, a.ref, a.purpose, coalesce((select o.project_id from public.buy_orders o where o.id = a.order_id), (select b.project_id from public.buy_budgets b where b.id = a.budget_id)), app.advance_balance(a.id), null::numeric, a.currency, case when app.advance_balance(a.id) < 0 then 'unresolved' else 'counted' end, app.person_name(a.holder_id) || case when a.settle_by < p_to then ', overdue' else '' end, a.settle_by::timestamptz
      from public.buy_advances a where a.state = 'open' and app.advance_balance(a.id) <> 0;
  when 'K12' then
    return query select 'com_offer', o.id, o.ref, o.contents, c.project_id, sum(l.offered - l.accepted - l.rejected - l.withdrawn), null::numeric, o.currency, 'counted', case when o.respond_by < p_to then 'The answer is overdue' end, o.respond_by::timestamptz
      from public.com_offers o join public.com_contracts c on c.id = o.contract_id join public.com_offer_lines l on l.offer_id = o.id where o.state in ('sent', 'answered') and o.unit = 'money' group by o.id, c.project_id having sum(l.offered - l.accepted - l.rejected - l.withdrawn) <> 0;
  when 'K13' then
    return query select 'stock_item', i.id, i.ref, i.name || ', ' || l.name, l.project_id, app.stock_free(i.id, l.id), null::numeric, i.unit, case when app.stock_free(i.id, l.id) < 0 then 'unresolved' else 'counted' end, case when app.stock_free(i.id, l.id) < 0 then 'More is reserved than usable' end, null::timestamptz
      from public.stock_items i, public.stock_locations l where exists (select 1 from public.stock_balances x join public.stock_batches b on b.id = x.batch_id where b.item_id = i.id and x.location_id = l.id and x.quantity > 0) or exists (select 1 from public.stock_reservations r where r.item_id = i.id and r.location_id = l.id and r.open_quantity > 0);
  when 'K14' then
    return query select 'stock_batch', b.id, b.ref, i.name || coalesce(', ' || b.serial, ''), null::uuid, (s.at is not null)::int::numeric, 1::numeric, v_unit, case when s.at is not null then 'counted' else 'missed' end, case when s.at is null then 'Not seen in the period' end, s.at
      from public.stock_batches b join public.stock_items i on i.id = b.item_id left join lateral (select max(c.observed_at) at from public.stock_count_lines c where c.batch_id = b.id and c.state <> 'excluded' and c.quantity > 0 and c.observed_at > f and c.observed_at <= z) s on true
     where i.tracking = 'serial' and b.owner_kind = 'company' and exists (select 1 from public.stock_balances x where x.batch_id = b.id and x.quantity > 0 and x.status not in ('supplier', 'disposed', 'waste', 'used'))
       and exists (select 1 from public.stock_counts c where c.created_at <= z and c.cutoff_at > f - interval '1 year')
    union all select 'stock_count', c.count_id, c.ref, coalesce(c.description, c.serial, 'Asset found'), null::uuid, 0::numeric, 0::numeric, v_unit, 'unresolved', 'Found and not matched yet', c.observed_at from public.stock_count_lines c where c.batch_id is null and c.state = 'open' and c.observed_at > f and c.observed_at <= z;
  when 'K15' then
    return query select y.k, y.i, y.r, y.t, y.p, case when y.a < z then 1 else 0 end::numeric, null::numeric, v_unit, case when y.a is null then 'undated' when y.a < z then 'counted' else 'missed' end, y.w || case when y.a is null then ', no follow-up date' else '' end, y.a from (
      select 'renewal_case' k, c.id i, c.ref r, n.title t, n.project_id p, c.next_check_at a, coalesce(app.person_name(c.processor_id), 'No owner') w from public.renewal_cases c join public.renewals n on n.id = c.renewal_id where c.closed_at is null
      union all select 'task', t.id, t.ref, t.title, t.project_id, b.next_check_at, app.person_name(b.follow_up_owner_id) from public.task_blockers b join public.tasks t on t.id = b.task_id where b.state = 'open' and t.kind = 'controlled'
      union all select 'buy_case', c.id, c.ref, c.title, o.project_id, c.due_on::timestamptz + interval '1 day', app.person_name(c.owner_id) from public.buy_cases c left join public.buy_orders o on o.id = c.order_id where c.closed_at is null
      union all select 'com_event', e.id, e.ref, e.title, e.project_id, b.next_check_on::timestamptz + interval '1 day', app.person_name(b.owner_id) from public.com_branches b join public.com_events e on e.id = b.event_id where b.state = 'open') y;
  when 'K16', 'K17', 'K18' then
    return query select 'task', d.task_id, d.ref, d.title, d.project_id,
        case p_metric when 'K16' then (d.class = 'on_time')::int when 'K17' then (d.first_review = 'accepted')::int else round(d.blocked_minutes / 60, 2) end::numeric,
        case p_metric when 'K16' then (d.class in ('on_time', 'late', 'missing'))::int when 'K17' then (d.first_review in ('accepted', 'returned') and d.class not in ('excluded', 'unresolved'))::int end::numeric, v_unit,
        case when d.class in ('excluded', 'unresolved') then d.class when p_metric = 'K16' then case when d.class = 'on_time' then 'counted' else 'missed' end when p_metric = 'K17' then case d.first_review when 'accepted' then 'counted' when 'returned' then 'missed' else 'waiting' end else 'counted' end,
        case when d.class in ('excluded', 'unresolved') then d.why when p_metric = 'K16' then case d.class when 'late' then 'Delivered late' when 'missing' then 'Not delivered' end when p_metric = 'K17' then case d.first_review when 'waiting' then 'Waiting for the review' when 'returned' then d.review_note end end, d.due_at
      from app.deliverables(null, f, z) d where not d.carried and (p_metric <> 'K17' or d.submitted_at is not null) and (p_metric <> 'K18' or d.blocked_minutes > 0);
  else return;
  end case;
end $$;

-- One figure from its rows. Different units give different results.
create or replace function app.metric_total(p_kind text, p_rows jsonb)
returns jsonb language sql immutable set search_path = '' as $$
  select coalesce(jsonb_agg(jsonb_build_object('unit', unit, 'numerator', n, 'denominator', d, 'value', v, 'missing', m, 'state', case when v is null then 'none' else 'ok' end) order by unit), '[]'::jsonb) from (
    select unit, m, case when p_kind in ('rate', 'mean') then sum_n when p_kind in ('sum', 'count') and c > 0 then sum_n end n, case when p_kind in ('rate', 'mean') then sum_d end d,
           case when p_kind = 'rate' and sum_d > 0 then round(sum_n * 100 / sum_d, 4) when p_kind = 'mean' and sum_d > 0 then round(sum_n / sum_d, 4) when p_kind in ('sum', 'count') and c > 0 then sum_n end v
      from (select x ->> 'unit' unit, count(*) c, coalesce(sum((x ->> 'num')::numeric) filter (where p_kind in ('sum', 'count') or ((x ->> 'den')::numeric > 0 and x ->> 'state' in ('counted', 'missed'))), 0) sum_n, coalesce(sum((x ->> 'den')::numeric) filter (where x ->> 'state' in ('counted', 'missed')), 0) sum_d,
              count(*) filter (where x ->> 'state' in ('undated', 'waiting', 'unresolved', 'unavailable')) m from jsonb_array_elements(p_rows) x group by 1) y) z
$$;

create or replace function app.observe_day(p_date date)
returns void language plpgsql security definer set search_path = '' as $$
declare d record; v_rows jsonb; x jsonb; v_state text;
begin
  for d in select distinct on (id) * from public.metric_definitions where valid_from <= p_date order by id, version desc loop
    if exists (select 1 from public.metric_observations where business_date = p_date and metric = d.id) then continue; end if;
    v_state := case when d.kind = 'none' then 'unavailable' end;
    begin
      select coalesce(jsonb_agg(to_jsonb(r) order by r.ref), '[]'::jsonb) into v_rows from app.metric_rows(d.id, p_date, p_date) r;
    exception when others then v_rows := '[]'::jsonb; v_state := 'unavailable'; end;
    if d.kind = 'each' or jsonb_array_length(v_rows) = 0 or v_state is not null then
      insert into public.metric_observations (business_date, metric, version, unit, state, missing, sources) values (p_date, d.id, d.version, d.unit, coalesce(v_state, case when jsonb_array_length(v_rows) = 0 then 'none' else 'ok' end), (select count(*) from jsonb_array_elements(v_rows) y where y ->> 'state' in ('unavailable', 'unresolved')), v_rows);
    else
      for x in select value from jsonb_array_elements(app.metric_total(d.kind, v_rows)) loop
        insert into public.metric_observations (business_date, metric, version, unit, numerator, denominator, value, missing, state, sources)
        values (p_date, d.id, d.version, x ->> 'unit', (x ->> 'numerator')::numeric, (x ->> 'denominator')::numeric, (x ->> 'value')::numeric, (x ->> 'missing')::int, x ->> 'state', (select jsonb_agg(y) from jsonb_array_elements(v_rows) y where y ->> 'unit' = x ->> 'unit'));
      end loop;
    end if;
  end loop;
end $$;

-- ---------------------------------------------------------------------------------------------
-- R04 Management brief. Coverage first, then what needs a decision, with a person and a date.
-- ---------------------------------------------------------------------------------------------
create or replace function app.brief_report(p_none uuid, p_from timestamptz, p_cutoff timestamptz)
returns jsonb language sql stable security definer set search_path = '' as $$
  with d as (select app.business_date(p_cutoff) as day),
  gates as (select g.*, q.ref, q.title, q.project_id, q.id qid, (select app.people_names(array_agg(x)) from app.gate_candidates(g.id) x) who from public.approval_gates g join public.approval_requests q on q.id = g.request_id and q.state = 'open' where g.state in ('pending', 'held') and g.opened_at <= p_cutoff),
  rows as (
    select 'coverage' grp, 'report' type, r.id, r.case_ref ref, coalesce(r.title, (select name from public.projects where id = r.project_id), (select name from public.processes where id = r.process_id)) title, r.project_id, case when not r.produced then 'The report could not be produced' when r.input_status = 'unavailable' then 'A source could not be read' else 'Missing: ' || (select string_agg(x #>> '{}', ', ') from public.report_editions e, jsonb_array_elements(e.missing_inputs) x where e.report_id = r.id and e.edition = r.current_edition) end why,
           case when r.produced and r.input_status <> 'unavailable' then app.person_name(r.reviewer_id) else coalesce((select app.people_names(array_agg(x)) from app.people_with_role('IT') x), 'Platform operator') end holder, case when r.produced and r.input_status <> 'unavailable' then 'Obtain what is missing' else 'Restore the report' end action, null::timestamptz due, null::numeric amount, null::text currency
      from public.reports r, d where r.business_date = d.day and (not r.produced or r.input_status in ('update_missing', 'unavailable'))
    union all select 'urgent', 'com_clock', k.id, k.ref, t.title, c.project_id, case when k.state = 'unverified' then 'The deadline is not verified, the earliest possible time counts' when coalesce(k.due_at, k.earliest_at) < p_cutoff then 'The deadline has passed' else 'The deadline is close' end, app.person_name(k.owner_id), 'Meet the contract deadline', coalesce(k.due_at, k.earliest_at), null, null
      from public.com_clocks k join public.com_terms t on t.id = k.term_id join public.com_contracts c on c.id = k.contract_id where k.state in ('unverified', 'running') and k.created_at <= p_cutoff and coalesce(k.due_at, k.earliest_at, p_cutoff) < p_cutoff + make_interval(days => greatest(t.lead_days, 1))
    union all select 'urgent', 'com_notice', n.id, n.ref, n.title, c.project_id, 'Proof of delivery is not checked for ' || (select count(*) from public.com_recipients x where x.notice_id = n.id and x.required and x.verified_at is null) || ' recipient(s)', app.person_name(n.created_by), 'Complete the proof of delivery', (select coalesce(k.due_at, k.earliest_at) from public.com_clocks k where k.id = n.clock_id), null, null
      from public.com_notices n join public.com_contracts c on c.id = n.contract_id where n.state = 'signed' and exists (select 1 from public.com_recipients x where x.notice_id = n.id and x.required and x.verified_at is null)
    union all select 'urgent', 'renewal_case', k.id, k.ref, r.title, r.project_id, 'The renewal deadline is close', coalesce(app.person_name(k.processor_id), 'No owner'), 'Finish the renewal', k.deadline::timestamptz, null, null from public.renewal_cases k join public.renewals r on r.id = k.renewal_id, d where k.closed_at is null and k.state <> 'renewed' and k.deadline <= d.day + app.policy_int('renewals.risk_days', 7)
    union all select case when g.requirement = 'FIN' then 'finance' when g.requirement = 'TEC' then 'technical' else 'other' end, 'approval', g.qid, g.ref, g.title, g.project_id, coalesce(g.hold_reason, case when g.due_at < p_cutoff then 'The decision is past its review time' else 'Waiting for a decision' end), g.who, case when g.who is null then 'Name an alternate decision maker' else 'Decide' end, g.due_at, null, null from gates g
    union all select 'technical', 'task', t.id, t.ref, t.title, t.project_id, 'On hold: ' || b.impact, app.person_name(b.follow_up_owner_id), 'Remove the hold', b.next_check_at, null, null from public.task_blockers b join public.tasks t on t.id = b.task_id where b.state = 'open' and t.kind = 'controlled' and b.raised_at <= p_cutoff and b.next_check_at < p_cutoff
    union all select 'technical', 'defect', x.id, x.ref, x.title, x.project_id, 'Urgent defect', app.person_name(x.lead_id), 'Contain and correct it', null, null, null from public.defects x where x.urgent and x.closed_at is null and x.reported_at <= p_cutoff
    union all select 'finance', 'buy_advance', a.id, a.ref, a.purpose, null, 'The advance is not settled in time', app.person_name(a.holder_id), 'Settle the advance', a.settle_by::timestamptz, app.advance_balance(a.id), a.currency from public.buy_advances a, d where a.state = 'open' and a.settle_by < d.day and app.advance_balance(a.id) <> 0
    union all select 'finance', 'com_cert', k.id, k.ref, c.title || ', ' || k.period, c.project_id, 'The client payment is overdue', app.person_name(k.created_by), 'Collect the payment', k.due_on::timestamptz, app.com_cert_open(k.id), c.currency from public.com_certs k join public.com_contracts c on c.id = k.contract_id, d where k.state = 'certified' and k.due_on < d.day and app.com_cert_open(k.id) > 0
    union all select 'supply', 'buy_order', o.id, coalesce(o.po_no, o.ref), app.order_brief(o, null) ->> 'goods', o.project_id, 'The delivery is late', app.person_name(o.buyer_id), 'Get a new date or decide on a replacement', (app.order_brief(o, null) ->> 'expected_on')::timestamptz, null, null from public.buy_orders o where o.state in ('approved', 'placed', 'confirmed', 'held') and (app.order_brief(o, null) ->> 'late')::boolean
    union all select 'supply', 'stock_item', x.id, x.ref, x.title, x.project_id, 'More is reserved than usable', (select app.people_names(array_agg(y)) from app.people_with_role('STORE') y), 'Compare the reservations with the stock', null, null, null from d, app.metric_rows('K13', d.day, d.day) x where x.state = 'unresolved'
    union all select 'commercial', 'com_offer', x.id, x.ref, x.title, x.project_id, coalesce(x.note, 'Waiting for the answer of the client'), (select app.person_name(o.owner_id) from public.com_offers o where o.id = x.id), 'Follow up the open lines', x.at, x.num, x.unit from d, app.metric_rows('K12', d.day, d.day) x
    union all select 'project', 'project', p.id, p.ref, p.name, p.id, 'Paused: ' || coalesce(p.pause_reason, ''), 'Management', 'Resume it or decide its future', p.pause_review_date::timestamptz, null, null from public.projects p, d where p.is_paused and p.pause_review_date <= d.day and p.stage not in ('closed', 'unsuccessful', 'terminated')
    union all select 'project', 'report', r.id, p.ref, p.name, p.id, 'Behind plan by ' || app.num_text(-(e.content -> 'progress' ->> 'variance_points')::numeric) || ' points', app.person_name(p.pm_id), 'Record the recovery plan', null, null, null from public.reports r join public.projects p on p.id = r.project_id join public.report_editions e on e.report_id = r.id and e.edition = r.current_edition, d where r.business_date = d.day and (e.content -> 'progress' ->> 'variance_points')::numeric < 0
    union all select 'other', coalesce(x.subject_type, 'exception'), coalesce(x.subject_id, x.id), x.subject_ref, x.summary, x.project_id, 'Needs a management decision', coalesce(app.person_name(x.owner_id), 'Management'), coalesce(x.action_needed, 'Resolve it'), null, null, null from public.exceptions x where x.state = 'open' and x.kind <> 'report_gap' and x.opened_at <= p_cutoff
  )
  select jsonb_build_object('tec', (select app.person_name(h.holder_id) from app.resolve_authority('TEC', null) h), 'fin', (select app.person_name(h.holder_id) from app.resolve_authority('FIN', null) h),
    'coverage', (select jsonb_build_object('expected', c.expected, 'published', c.published, 'on_time', c.on_time, 'complete', c.complete, 'state', c.state) from public.report_checks c, d where c.business_date = d.day),
    'rows', (select coalesce(jsonb_agg(jsonb_build_object('group', r.grp, 'type', r.type, 'id', r.id, 'ref', r.ref, 'title', r.title, 'project', (select ref from public.projects where id = r.project_id), 'why', r.why, 'holder', r.holder, 'action', r.action, 'due_at', r.due, 'late', r.due < p_cutoff, 'amount', r.amount, 'currency', r.currency)
        order by array_position(array['coverage', 'urgent', 'technical', 'finance', 'supply', 'commercial', 'project', 'other'], r.grp), r.due nulls last, r.ref), '[]'::jsonb) from rows r))
$$;

-- ---------------------------------------------------------------------------------------------
-- R05 Weekly review of one project, from the daily editions, against the plan of each moment
-- ---------------------------------------------------------------------------------------------
create or replace function app.delivery_report(p_project uuid, p_from timestamptz, p_cutoff timestamptz)
returns jsonb language plpgsql stable security definer set search_path = '' as $$
declare a jsonb; b jsonb; v_a date; v_b date; v_first date := app.business_date(p_from) + 1; v_last date := app.business_date(p_cutoff); p public.projects; v_old jsonb; v_replan numeric; bl record;
begin
  select * into p from public.projects where id = p_project;
  select r.business_date, e.content into v_a, a from public.reports r join public.report_editions e on e.report_id = r.id and e.edition = r.current_edition where r.project_id = p_project and r.business_date < v_first and r.business_date >= v_first - 7 order by r.business_date desc limit 1;
  select r.business_date, e.content into v_b, b from public.reports r join public.report_editions e on e.report_id = r.id and e.edition = r.current_edition where r.project_id = p_project and r.business_date between v_first and v_last order by r.business_date desc limit 1;
  select x.* into bl from public.project_baselines x where x.project_id = p_project and x.created_at > p_from and x.created_at <= p_cutoff and x.revision > 1 order by x.revision desc limit 1;
  if bl.id is not null and a -> 'progress' ->> 'baseline_revision' is not null then
    -- what the plan of last week would have asked for on the same day: the difference is caused by replanning
    select snapshot into v_old from public.project_baselines where project_id = p_project and revision = (a -> 'progress' ->> 'baseline_revision')::int;
    select case when count(*) filter (where x ->> 'planned_start' is null or x ->> 'planned_finish' is null) = 0 then round(sum((x ->> 'weight')::numeric * least(greatest((v_b - (x ->> 'planned_start')::date + 1)::numeric / greatest((x ->> 'planned_finish')::date - (x ->> 'planned_start')::date + 1, 1), 0), 1)), 2) end into v_replan from jsonb_array_elements(v_old) x;
  end if;
  return jsonb_build_object('project', jsonb_build_object('id', p.id, 'ref', p.ref, 'name', p.name, 'stage', p.stage, 'owner', app.person_name(p.pm_id), 'division', (select code from public.divisions where id = p.lead_division_id)),
    'start', case when a is not null then jsonb_build_object('on', v_a, 'accepted', a -> 'progress' -> 'accepted_pct', 'planned', a -> 'progress' -> 'planned_pct', 'baseline', a -> 'progress' -> 'baseline_revision') end,
    'end', case when b is not null then jsonb_build_object('on', v_b, 'accepted', b -> 'progress' -> 'accepted_pct', 'planned', b -> 'progress' -> 'planned_pct', 'baseline', b -> 'progress' -> 'baseline_revision', 'reason', b -> 'progress' -> 'reason') end,
    'gain', (b -> 'progress' ->> 'accepted_pct')::numeric - (a -> 'progress' ->> 'accepted_pct')::numeric, 'gap', (b -> 'progress' ->> 'planned_pct')::numeric - (b -> 'progress' ->> 'accepted_pct')::numeric, 'gap_before', (a -> 'progress' ->> 'planned_pct')::numeric - (a -> 'progress' ->> 'accepted_pct')::numeric,
    'replanned', case when bl.id is not null then jsonb_build_object('revision', bl.revision, 'at', bl.created_at, 'reason', bl.reason, 'by', app.person_name(bl.created_by), 'old_plan', v_replan, 'effect', (b -> 'progress' ->> 'planned_pct')::numeric - v_replan) end,
    'packages', (select coalesce(jsonb_agg(jsonb_build_object('code', y ->> 'code', 'name', y ->> 'name', 'owner', y ->> 'owner', 'weight', y -> 'weight', 'unit', y ->> 'unit', 'baseline_quantity', y -> 'baseline_quantity', 'before', x -> 'accepted_quantity', 'now', y -> 'accepted_quantity', 'points_before', x -> 'points', 'points_now', y -> 'points') order by y ->> 'code'), '[]'::jsonb) from jsonb_array_elements(b -> 'progress' -> 'packages') y left join jsonb_array_elements(a -> 'progress' -> 'packages') x on x ->> 'code' = y ->> 'code'),
    'days', (select coalesce(jsonb_agg(jsonb_build_object('on', g.d::date, 'report_id', r.id, 'state', case when r.id is null then 'absent' when not r.produced then 'failed' else r.input_status end) order by g.d), '[]'::jsonb) from generate_series(v_first, v_last, interval '1 day') g(d) left join public.reports r on r.project_id = p_project and r.business_date = g.d::date),
    'holds', (select coalesce(jsonb_agg(jsonb_build_object('type', 'task', 'id', t.id, 'ref', t.ref, 'title', t.title, 'why', x.impact, 'holder', app.person_name(x.follow_up_owner_id), 'due_at', x.next_check_at) order by x.next_check_at), '[]'::jsonb) from public.task_blockers x join public.tasks t on t.id = x.task_id where t.project_id = p_project and x.raised_at <= p_cutoff and (x.resolved_at is null or x.resolved_at > p_cutoff)),
    'delays', (select coalesce(jsonb_agg(jsonb_build_object('ref', x.ref, 'reason', x.reason, 'action', x.recovery_action, 'owner', app.person_name(x.owner_id), 'before', x.prior_finish, 'now', x.forecast_finish) order by x.recorded_at), '[]'::jsonb) from public.activity_delays x where x.project_id = p_project and x.recorded_at > p_from and x.recorded_at <= p_cutoff),
    'next', (select coalesce(jsonb_agg(x), '[]'::jsonb) from (select jsonb_build_object('type', 'task', 'id', t.id, 'ref', t.ref, 'title', t.title, 'holder', app.person_name(t.owner_id), 'due_at', t.due_at, 'late', t.due_at < p_cutoff) x from public.tasks t where t.project_id = p_project and t.kind = 'controlled' and t.state in ('assigned', 'ready', 'active', 'blocked', 'correction') and t.due_at < p_cutoff + interval '7 days' order by t.due_at limit 30) y));
end $$;

-- R05 monthly: like is compared with like. Proposals stay out of execution, and no projects are averaged.
create or replace function app.month_report(p_none uuid, p_from timestamptz, p_cutoff timestamptz)
returns jsonb language plpgsql stable security definer set search_path = '' as $$
declare v_first date := app.business_date(p_from) + 1; v_last date := app.business_date(p_cutoff); v_run int; v_rates jsonb;
begin
  select count(*) into v_run from public.report_runs where business_date between v_first and v_last;
  select coalesce(jsonb_agg(jsonb_build_object('metric', x.metric, 'name', d.name, 'unit', x.unit, 'kind', d.kind, 'numerator', x.n, 'denominator', x.d, 'value', case when d.is_balance then x.last when d.kind = 'rate' and x.d > 0 then round(x.n * 100 / x.d, 2) when d.kind = 'mean' and x.d > 0 then round(x.n / x.d, 2) when d.kind in ('sum', 'count') then x.n end) order by d.position), '[]'::jsonb) into v_rates
    from (select metric, unit, max(version) version, sum(numerator) n, sum(denominator) d, (array_agg(value order by business_date desc))[1] last from public.metric_observations where business_date between v_first and v_last group by 1, 2) x join public.metric_definitions d on d.id = x.metric and d.version = x.version where d.kind not in ('each', 'none') and d.id not in ('K11', 'K12');
  return jsonb_build_object('days', jsonb_build_object('expected', v_last - v_first + 1, 'with_run', v_run, 'absent', (select coalesce(jsonb_agg(g.d::date order by g.d), '[]'::jsonb) from generate_series(v_first, v_last, interval '1 day') g(d) where not exists (select 1 from public.report_runs where business_date = g.d::date))),
    'changes', (select coalesce(jsonb_agg(jsonb_build_object('project_id', p.id, 'ref', p.ref, 'name', p.name, 'division', (select code from public.divisions where id = p.lead_division_id), 'what', z.what, 'on', app.business_date(z.at)) order by z.what, z.at), '[]'::jsonb) from public.projects p, lateral (values ('started', p.activated_at), ('finished', case when p.stage = 'closed' then p.closed_at end), ('paused', case when p.is_paused then p.paused_at end)) z(what, at) where z.at > p_from and z.at <= p_cutoff),
    'projects', (select coalesce(jsonb_agg(jsonb_build_object('project_id', p.id, 'ref', p.ref, 'name', p.name, 'division', (select code from public.divisions where id = p.lead_division_id), 'accepted', e.content -> 'progress' -> 'accepted_pct', 'planned', e.content -> 'progress' -> 'planned_pct', 'gap', (e.content -> 'progress' ->> 'planned_pct')::numeric - (e.content -> 'progress' ->> 'accepted_pct')::numeric, 'reason', e.content -> 'progress' -> 'reason', 'baseline', e.content -> 'progress' -> 'baseline_revision',
         'gain', (e.content -> 'progress' ->> 'accepted_pct')::numeric - s.v, 'paused', p.is_paused) order by (e.content -> 'progress' ->> 'planned_pct')::numeric - (e.content -> 'progress' ->> 'accepted_pct')::numeric desc nulls last, p.ref), '[]'::jsonb)
       from public.projects p join lateral (select r.id, r.current_edition from public.reports r where r.project_id = p.id and r.produced and r.business_date between v_first and v_last order by r.business_date desc limit 1) r on true join public.report_editions e on e.report_id = r.id and e.edition = r.current_edition
         left join lateral (select (f.content -> 'progress' ->> 'accepted_pct')::numeric v from public.reports q join public.report_editions f on f.report_id = q.id and f.edition = q.current_edition where q.project_id = p.id and q.business_date < v_first order by q.business_date desc limit 1) s on true
      where e.content -> 'scope' ->> 'stage' in ('mobilizing', 'executing', 'testing', 'aftercare')),
    -- a converted opportunity keeps its project ID, so it cannot win twice
    'proposals', (select jsonb_build_object('won', count(*) filter (where e.to_state = 'awarded'), 'lost', count(*) filter (where e.to_state = 'unsuccessful' and p.outcome = 'lost'), 'withdrawn', count(*) filter (where e.to_state = 'unsuccessful' and p.outcome is distinct from 'lost'), 'pending', (select count(*) from public.projects where entry_route = 'potential' and stage in ('pursuit', 'submitted'))) from public.events e join public.projects p on p.id = e.subject_id where e.subject_type = 'project' and e.to_state in ('awarded', 'unsuccessful') and e.from_state is distinct from e.to_state and p.entry_route = 'potential' and e.occurred_at > p_from and e.occurred_at <= p_cutoff),
    'figures', v_rates);
end $$;

-- ---------------------------------------------------------------------------------------------
-- R06 Money and supply. Each part reads its own source and says when it could not.
-- ---------------------------------------------------------------------------------------------
create or replace function app.money_out(p_none uuid, p_from timestamptz, p_cutoff timestamptz)
returns jsonb language sql stable security definer set search_path = '' as $$
  select coalesce(jsonb_agg(jsonb_build_object('type', type, 'id', id, 'ref', ref, 'title', title, 'why', why, 'amount', amount, 'currency', currency, 'due_at', due, 'late', due < app.business_date(p_cutoff)) order by why, due nulls last, ref), '[]'::jsonb) from (
    select 'buy_advance' type, a.id, a.ref, app.person_name(a.holder_id) || ', ' || a.purpose title, case when app.advance_balance(a.id) < 0 then 'Advance with a negative balance' else 'Advance not settled' end why, app.advance_balance(a.id) amount, a.currency, a.settle_by due from public.buy_advances a where a.state = 'open' and app.advance_balance(a.id) <> 0
    union all select 'buy_settlement', s.id, s.ref, app.person_name(s.person_id) || ', ' || coalesce(s.supplier, s.category, s.kind), 'Expense or return not checked', s.amount, s.currency, null from public.buy_settlements s where s.state = 'reported'
    union all select 'buy_invoice', i.id, i.ref, i.number, case when i.duplicate_of is not null then 'Possible duplicate invoice' else 'Invoice without a matching delivery or order' end, i.amount, i.currency, i.due_on from public.buy_invoices i where i.state in ('registered', 'held', 'review')
    union all select 'buy_payment', y.id, y.ref, coalesce(app.buy_supplier_name(y.supplier_id), app.person_name(y.person_id), y.reason), case y.state when 'unclear' then 'Bank result unclear' when 'reported' then 'Paid, proof not checked' else 'Payment on hold' end, y.amount, y.currency, null from public.buy_payments y where y.state in ('unclear', 'reported', 'held')
    union all select 'buy_budget', b.id, b.ref, b.name, 'Committed more than the budget', -(app.budget_figures(b.id) ->> 'available')::numeric, b.currency, null from public.buy_budgets b where b.state = 'approved' and (app.budget_figures(b.id) ->> 'available')::numeric < 0) z
$$;
create or replace function app.money_in(p_none uuid, p_from timestamptz, p_cutoff timestamptz)
returns jsonb language sql stable security definer set search_path = '' as $$
  select coalesce(jsonb_agg(jsonb_build_object('type', type, 'id', id, 'ref', ref, 'title', title, 'why', why, 'amount', amount, 'currency', currency, 'due_at', due, 'late', due < app.business_date(p_cutoff)) order by why, due nulls last, ref), '[]'::jsonb) from (
    select 'com_cert' type, k.id, k.ref, c.title || ', ' || k.period title, 'Certified and not paid' why, app.com_cert_open(k.id) amount, c.currency, k.due_on due from public.com_certs k join public.com_contracts c on c.id = k.contract_id where k.state = 'certified' and app.com_cert_open(k.id) > 0
    union all select 'com_receipt', r.id, r.ref, r.payer, 'Received and not assigned to a certificate', r.amount - coalesce(s.a, 0), r.currency, null from public.com_receipts r left join lateral (select sum(amount) a from public.com_shares where receipt_id = r.id and state <> 'refused') s on true where r.state in ('review', 'verified') and r.amount > coalesce(s.a, 0)
    union all select 'com_security', x.id, x.ref, x.title, case x.kind when 'retention' then 'Retention, due only when its condition is met' else 'Guarantee or security in force' end, x.amount, x.currency, coalesce(x.due_on, x.expires_on) from public.com_securities x where x.state = 'live' and x.amount is not null
    union all select 'com_offer', m.id, m.ref, m.title, 'Offered, no answer yet', m.num, m.unit, m.at::date from app.metric_rows('K12', app.business_date(p_cutoff), app.business_date(p_cutoff)) m) z
$$;
create or replace function app.money_weeks(p_none uuid, p_from timestamptz, p_cutoff timestamptz)
returns jsonb language sql stable security definer set search_path = '' as $$
  with d as (select app.business_date(p_cutoff) as day), x as (
    select 'in' way, c.currency, k.due_on due, app.com_cert_open(k.id) amount from public.com_certs k join public.com_contracts c on c.id = k.contract_id where k.state = 'certified' and app.com_cert_open(k.id) > 0
    union all select 'out', i.currency, i.due_on, i.matched_amount - coalesce((select sum(amount) from public.buy_applications where invoice_id = i.id), 0) from public.buy_invoices i where i.state = 'matched' and i.matched_amount > coalesce((select sum(amount) from public.buy_applications where invoice_id = i.id), 0)),
  w as (select way, currency, case when due is null then -2 when due < d.day then -1 else (due - d.day) / 7 end week, amount from x, d)
  select jsonb_build_object('currencies', (select coalesce(jsonb_agg(jsonb_build_object('currency', c, 'weeks', (select jsonb_agg(jsonb_build_object('week', g, 'from', d.day + g * 7, 'in', coalesce((select sum(amount) from w where currency = c and way = 'in' and week = g), 0), 'out', coalesce((select sum(amount) from w where currency = c and way = 'out' and week = g), 0)) order by g) from generate_series(0, 12) g, d),
      'overdue_in', coalesce((select sum(amount) from w where currency = c and way = 'in' and week = -1), 0), 'overdue_out', coalesce((select sum(amount) from w where currency = c and way = 'out' and week = -1), 0), 'undated_in', coalesce((select sum(amount) from w where currency = c and way = 'in' and week = -2), 0), 'undated_out', coalesce((select sum(amount) from w where currency = c and way = 'out' and week = -2), 0)) order by c), '[]'::jsonb) from (select distinct currency c from w) q))
$$;
create or replace function app.supply_state(p_none uuid, p_from timestamptz, p_cutoff timestamptz)
returns jsonb language sql stable security definer set search_path = '' as $$
  select jsonb_build_object('orders', (select coalesce(jsonb_agg(jsonb_build_object('type', 'buy_order', 'id', o.id, 'ref', coalesce(o.po_no, o.ref), 'title', b ->> 'goods', 'holder', b ->> 'buyer', 'project', b ->> 'project', 'due_at', b ->> 'expected_on', 'late', (b ->> 'late')::boolean) order by b ->> 'expected_on'), '[]'::jsonb) from public.buy_orders o, lateral (select app.order_brief(o, null) b) x where o.state in ('approved', 'placed', 'confirmed', 'held') and not (b ->> 'done')::boolean),
    'stock', (select coalesce(jsonb_agg(jsonb_build_object('type', 'stock_item', 'id', i.id, 'ref', i.ref, 'title', i.name, 'place', l.name, 'unit', i.unit, 'accepted', y.a, 'held', y.h, 'reserved', y.r, 'free', y.f) order by y.f, i.name), '[]'::jsonb) from public.stock_items i, public.stock_locations l,
        lateral (select coalesce(sum(x.quantity) filter (where x.status = 'accepted'), 0) a, coalesce(sum(x.quantity) filter (where x.status in ('inspection', 'quarantine')), 0) h, coalesce((select sum(open_quantity) from public.stock_reservations r where r.item_id = i.id and r.location_id = l.id), 0) r, app.stock_free(i.id, l.id) f from public.stock_balances x join public.stock_batches b on b.id = x.batch_id where b.item_id = i.id and x.location_id = l.id) y where y.h > 0 or y.r > 0 or y.f < 0))
$$;
create or replace function app.money_report(p_none uuid, p_from timestamptz, p_cutoff timestamptz)
returns jsonb language plpgsql stable security definer set search_path = '' as $$
declare k text; fn text; v jsonb; r jsonb := '{}'::jsonb; v_last date;
begin
  for k, fn in values ('out', 'money_out'), ('in', 'money_in'), ('weeks', 'money_weeks'), ('supply', 'supply_state') loop
    v := app.safe_section(fn, null, p_from, p_cutoff);
    if jsonb_typeof(v) = 'object' and v ? 'unavailable' then
      select max(business_date) into v_last from public.report_papers where family = 'R06' and not coalesce(content -> k ? 'unavailable', false) and business_date <= app.business_date(p_cutoff);
      v := v || jsonb_build_object('last_good', v_last);
    end if;
    r := r || jsonb_build_object(k, v);
  end loop;
  return r || jsonb_build_object('cash', jsonb_build_object('unavailable', true, 'reason', 'The opening cash and the reserve belong to the Finance volume, which is not part of this platform yet.'));
end $$;

-- ---------------------------------------------------------------------------------------------
-- R07 Office work: every process, its movement and the cases that need a date or a person
-- ---------------------------------------------------------------------------------------------
create or replace function app.office_report(p_none uuid, p_from timestamptz, p_cutoff timestamptz)
returns jsonb language sql stable security definer set search_path = '' as $$
  select jsonb_build_object('processes', (select coalesce(jsonb_agg(jsonb_build_object('id', p.id, 'code', p.code, 'name', p.name, 'owner', app.person_name(p.owner_id), 'queue', app.process_queue(p.id, p_from, p_cutoff)) order by p.name), '[]'::jsonb) from public.processes p where p.is_active),
    'renewals', (select coalesce(jsonb_agg(jsonb_build_object('type', 'renewal_case', 'id', c.id, 'ref', c.ref, 'title', r.title, 'process_id', r.process_id, 'holder', app.person_name(c.processor_id), 'deadline', c.deadline, 'due_at', c.next_check_at, 'late', c.next_check_at < p_cutoff, 'state', c.state) order by c.deadline), '[]'::jsonb) from public.renewal_cases c join public.renewals r on r.id = c.renewal_id where c.closed_at is null),
    'unverified', (select coalesce(jsonb_agg(jsonb_build_object('type', 'renewal', 'id', r.id, 'ref', r.ref, 'title', r.title, 'process_id', r.process_id, 'holder', app.person_name(r.verifier_id)) order by r.ref), '[]'::jsonb) from public.renewals r where r.state = 'unverified'))
$$;

-- ---------------------------------------------------------------------------------------------
-- Publication of papers
-- ---------------------------------------------------------------------------------------------
create or replace function app.publish_paper(p_family text, p_project uuid, p_date date, p_from date, p_reason text default null)
returns uuid language plpgsql security definer set search_path = '' as $$
declare v_subject text := coalesce('project:' || p_project::text, 'company'); l public.report_papers; v jsonb; v_id uuid; v_cutoff timestamptz := app.report_cutoff(p_date); v_fn text := case p_family when 'R04' then 'brief_report' when 'R05' then 'delivery_report' when 'R05M' then 'month_report' when 'R06' then 'money_report' else 'office_report' end; v_who uuid;
begin
  perform pg_advisory_xact_lock(hashtext('paper:' || p_family || v_subject || p_date::text));
  select * into l from public.report_papers where family = p_family and subject = v_subject and business_date = p_date order by edition desc limit 1;
  if l.id is not null and p_reason is null then return l.id; end if;    -- a retry returns the original
  execute format('select app.%I($1, $2, $3)', v_fn) into v using p_project, app.report_cutoff(p_from - 1), v_cutoff;
  -- balances cannot be read back in time: a paper produced late says so
  if now() > v_cutoff + interval '2 hours' then v := v || jsonb_build_object('produced_late', true); end if;
  if l.id is not null and v = l.content then return l.id; end if;
  insert into public.report_papers (family, subject, project_id, business_date, period_from, cutoff_at, edition, kind, content, amendment_reason, rule_version)
  values (p_family, v_subject, p_project, p_date, p_from, v_cutoff, coalesce(l.edition, 0) + 1, case when l.id is null then 'original' else 'amendment' end, v, p_reason, app.policy_text('platform.policy_version', '1')) returning id into v_id;
  if p_family = 'R04' then
    for v_who in select app.people_with_role('MGT') loop perform app.notify(v_who, case when jsonb_array_length(v -> 'rows') > 0 then 'alert' else 'info' end, 'The management brief is ready', p_date::text, 'report_paper', v_id, p_date::text, 'brief', 'paper:' || v_id::text || ':' || v_who::text); end loop;
  elsif p_family = 'R05' then
    perform app.notify((select pm_id from public.projects where id = p_project), 'info', case when l.id is null then 'The weekly review is ready' else 'The weekly review was amended' end, (select ref from public.projects where id = p_project), 'report_paper', v_id, null, 'weekly', 'paper:' || v_id::text);
  end if;
  return v_id;
end $$;

-- An amended day changes the weekly review that contains it.
create or replace function app.papers_outdated(r public.reports, p_edition int, p_reason text)
returns void language plpgsql security definer set search_path = '' as $$
declare w record;
begin
  if r.project_id is null then return; end if;
  for w in select distinct business_date, period_from from public.report_papers where family = 'R05' and project_id = r.project_id and r.business_date between period_from and business_date loop
    perform app.publish_paper('R05', r.project_id, w.business_date, w.period_from, 'Daily report of ' || to_char(r.business_date, 'DD Mon') || ' was amended: ' || p_reason);
  end loop;
end $$;

-- After the check: figures, the brief, money and supply, office work. On the last day of the week or month the reviews too.
create or replace function app.publish_day_papers(p_date date)
returns void language plpgsql security definer set search_path = '' as $$
declare p record; v_who uuid;
begin
  perform app.observe_day(p_date);
  perform app.publish_paper('R04', null, p_date, p_date); perform app.publish_paper('R06', null, p_date, p_date); perform app.publish_paper('R07', null, p_date, p_date);
  if extract(isodow from p_date)::int = app.policy_int('reports.week_end_day', 5) then
    for p in select distinct r.project_id from public.reports r join public.report_editions e on e.report_id = r.id and e.edition = r.current_edition where r.project_id is not null and r.business_date between p_date - 6 and p_date and e.content -> 'scope' ->> 'stage' in ('mobilizing', 'executing', 'testing', 'aftercare') loop perform app.publish_paper('R05', p.project_id, p_date, p_date - 6); end loop;
  end if;
  if p_date = (date_trunc('month', p_date) + interval '1 month - 1 day')::date then perform app.publish_paper('R05M', null, p_date, date_trunc('month', p_date)::date); end if;
end $$;

-- ---------------------------------------------------------------------------------------------
-- Worker entry point, apart from the main run. Each step fails alone and is recorded.
-- ---------------------------------------------------------------------------------------------
create or replace function public.worker_check()
returns jsonb language plpgsql security definer set search_path = '' as $$
declare v_date date; v_today date := app.business_date(); v_start date := coalesce((select min(app.business_date(created_at)) from public.companies), app.business_date()); v_run bigint; v_state text; r jsonb := '[]'::jsonb; v_errors jsonb := '[]'::jsonb; v_wait interval := make_interval(mins => app.policy_int('reports.check_minutes', 15));
begin
  insert into public.job_runs (job) values ('check') returning id into v_run;
  perform set_config('app.actor_id', coalesce(app.bot_id()::text, ''), true);
  for v_date in select g::date from generate_series(greatest(v_today - 7, v_start), v_today, interval '1 day') g where now() >= app.report_cutoff(g::date) + v_wait loop
    begin
      if not exists (select 1 from public.report_checks where business_date = v_date and state = 'ok') then v_state := app.check_daily_run(v_date); r := r || jsonb_build_array(jsonb_build_object('date', v_date, 'state', v_state)); end if;
    exception when others then v_errors := v_errors || jsonb_build_array(v_date::text || ' check: ' || left(sqlerrm, 200)); end;
    begin
      if exists (select 1 from public.report_runs where business_date = v_date) and not exists (select 1 from public.report_papers where family = 'R07' and business_date = v_date) then perform app.publish_day_papers(v_date); end if;
    exception when others then v_errors := v_errors || jsonb_build_array(v_date::text || ' papers: ' || left(sqlerrm, 200)); end;
  end loop;
  begin perform app.review_watch(); exception when others then v_errors := v_errors || jsonb_build_array('reviews: ' || left(sqlerrm, 200)); end;
  update public.job_runs set finished_at = now(), ok = jsonb_array_length(v_errors) = 0, details = jsonb_build_object('checks', r, 'errors', v_errors) where id = v_run;
  if jsonb_array_length(v_errors) > 0 then perform app.raise_exception_case('report_summary', null, null, v_today::text, null, 'A summary report could not be produced.', 'The platform operator reads the last error under Report service.', 'report-summary');
  else perform app.resolve_exception_case('report-summary', app.bot_id(), 'The summaries are produced again.'); end if;
  return jsonb_build_object('run_id', v_run, 'checks', r) || case when jsonb_array_length(v_errors) > 0 then jsonb_build_object('error', v_errors) else '{}'::jsonb end;
end $$;

-- Where the database offers its own clock, the check also runs from there, so it still works when the worker is down.
do $$ begin
  if exists (select 1 from pg_available_extensions where name = 'pg_cron') then
    create extension if not exists pg_cron;
    perform cron.schedule('luxurycon-report-check', '*/15 * * * *', 'select public.worker_check()');
  end if;
exception when others then raise notice 'The database clock is not available: %. The worker runs the check.', sqlerrm;
end $$;
