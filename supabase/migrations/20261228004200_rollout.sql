-- 0042 Volume 16, part 1: releases, their checks, tests, defects, training, trial days, recovery and cutover
--
-- Rules carried here
--   * Two decisions stay apart: who holds the technical and financial duty today, and who may release. Both managers release.
--   * A change of scope or build starts a new revision. A result of an earlier revision counts only after an explicit review.
--   * Attempts are never overwritten. A failed attempt and its later repair both stay readable.
--   * Whoever did the work does not check it.
--   * No control can be skipped. A test, batch or policy that is outside the scope needs a reason, the route that continues
--     and a manager who agrees.
--   * The controlling source of each process is written down with the time it starts and ends.
--   * This module records and checks. It never releases a payment, a client letter or a record in another system.
--   * Tables are closed. People read through functions that check access each time.

insert into public.policy_settings (key, value, description, status, source_ref) values
  ('rollout.trial_days', '5', 'Consecutive working days of supervised comparison before a release.', 'proposed', 'Vol 16 p.16'),
  ('rollout.rehearsals', '2', 'Clean rehearsals of an import before it may be loaded.', 'proposed', 'Vol 16 p.8'),
  ('rollout.loss_minutes', '15', 'Most minutes of work that may be lost in a recovery.', 'proposed', 'Vol 16 p.18, Vol 15'),
  ('rollout.recovery_minutes', '240', 'Most minutes until the core system works again.', 'proposed', 'Vol 16 p.18, Vol 15') on conflict (key) do nothing;

-- ---------------------------------------------------------------------------------------------
-- What the specification asks for, one line each
-- ---------------------------------------------------------------------------------------------
create table public.ro_catalogue (
  code        text primary key check (code ~ '^(MB|TA|BA|CT|RV|G|D)[0-9]{2}$'),
  kind        text not null check (kind in ('batch', 'test', 'exercise', 'policy', 'cutover', 'follow', 'gate')),
  title       text not null,
  detail      text not null,                       -- what to do
  expect      text not null,                       -- what must be proven
  sort_order  int not null
);

insert into public.ro_catalogue (code, kind, title, detail, expect, sort_order) values
  ('MB01', 'batch', 'People', 'Management confirms current staff, aliases, roles and duty periods.', 'Unique people, active logins, conflicting grants.', 101),
  ('MB02', 'batch', 'Projects', 'The project manager lists opportunities, active accounts, closed cases and internal initiatives.', 'Count by phase and agreement status.', 102),
  ('MB03', 'batch', 'Documents', 'The file owner registers originals, revisions, recipients and physical locations.', 'File count, integrity, readability and revision links.', 103),
  ('MB04', 'batch', 'Work', 'Leads list assignments, open decisions, holds and pending follow-ups.', 'Open count by owner and next action.', 104),
  ('MB05', 'batch', 'Contracts', 'The project manager confirms obligations, deadlines, changes and claims.', 'Open notice dates and each disposition.', 105),
  ('MB06', 'batch', 'Finance', 'The accountant inventories open orders, advances, balances and postings.', 'Totals by currency, source and cutoff.', 106),
  ('MB07', 'batch', 'Stock', 'Store and engineers count stock, movements and allocations.', 'Quantity by item, location, unit and condition.', 107),
  ('MB08', 'batch', 'Assets', 'Holders confirm tools, equipment, transfer state and custody.', 'Distinct physical units and exceptions.', 108),
  ('MB09', 'batch', 'Office', 'The processor verifies licenses, policies and recurring duties.', 'One current occurrence per instrument and cycle.', 109),
  ('MB10', 'batch', 'Operations', 'Engineering leads verify schedules, logs, tests and accepted quantities.', 'Progress by baseline and outstanding holds.', 110),

  ('TA01', 'test', 'An employee starts a project', 'Start a project as an ordinary employee.', 'Pending request visible. No unauthorized activation.', 201),
  ('TA02', 'test', 'Agreement of another project', 'Use another project''s agreement.', 'The link is refused and the project stays pending.', 202),
  ('TA03', 'test', 'Conversion of an opportunity', 'Convert a valid opportunity.', 'One project ID and preserved proposal records.', 203),
  ('TA04', 'test', 'One confirmation for a change of duties', 'Confirm the change of duties with one manager only.', 'The earlier route stays effective.', 204),
  ('TA05', 'test', 'Change of duties for a limited scope', 'Activate and expire a scoped change of duties.', 'Only eligible pending actions move. Earlier decisions stay intact.', 205),
  ('TA06', 'test', 'Technical and financial approval by one person', 'Approve technically, then try to take the financial approval.', 'The second approval of the same order is refused.', 206),
  ('TA07', 'test', 'Drawing replaced during approval', 'Replace a drawing during approval.', 'The old decision is refused. The earlier issue is preserved.', 207),
  ('TA08', 'test', 'Interrupted save', 'Interrupt a save before it is complete.', 'No partial effect and no message leaves the system.', 208),
  ('TA09', 'test', 'Lost answer', 'Send again after a lost answer.', 'One receipt and one commitment.', 209),
  ('TA10', 'test', 'Same request with other contents', 'Use the same request key with a changed request.', 'The conflicting use is refused.', 210),
  ('TA11', 'test', 'Two requests for the same stock', 'Run two competing stock requests.', 'No allocation beyond seven free units.', 211),
  ('TA12', 'test', 'Accounting batch sent twice', 'Import the same accounting batch twice.', 'No duplicate posting or settlement.', 212),
  ('TA13', 'test', 'Incomplete file', 'Register an incomplete file transfer.', 'No available evidence until the checks pass.', 213),
  ('TA14', 'test', 'Access removed during phone use', 'Remove access while a phone synchronizes.', 'No restricted preview. Authorized drafts are kept.', 214),
  ('TA15', 'test', 'Renewal opened by hand', 'Repeat a manually opened renewal.', 'One case and a current reminder schedule.', 215),
  ('TA16', 'test', 'Reports without AI', 'Stop the AI service at the report cutoff.', 'Verified reports and urgent reminders continue.', 216),
  ('TA17', 'test', 'Event delivered more than once', 'Deliver an event more than once.', 'One durable Inbox item per recipient and stage.', 217),
  ('TA18', 'test', 'Late log', 'Receive a late log.', 'A linked edition. No backdated acceptance.', 218),
  ('TA19', 'test', 'Restricted price', 'Look for a restricted price through search or AI.', 'No unauthorized value, count or source preview.', 219),
  ('TA20', 'test', 'Missing agreement after a restore', 'Restore with a missing agreement file.', 'The affected decision is held until exact recovery.', 220),
  ('TA21', 'test', 'Payment after the restore point', 'Find an external payment made after the restore point.', 'It is reconciled before any repeat is considered.', 221),
  ('TA22', 'test', 'Expired route after a restore', 'Restore an expired management route.', 'Current authority applies before reopening.', 222),
  ('TA23', 'test', 'Full recovery', 'Rehearse a full system recovery.', 'Actual time, data loss and owner sign-off are recorded.', 223),
  ('TA24', 'test', 'Return to an earlier build', 'Roll back a release that already has new records.', 'Business history is preserved and migrated rows are reconciled.', 224),

  ('BA01', 'exercise', 'Lost bid', 'An employee initiates a potential project. Obtain management approval. File proposals, subcontractor offers, animation and pursuit expenses. Record the rejection.', 'Submitted revisions and cost history stay. Obsolete reminders stop. Execution and purchasing against an active contract stay unavailable.', 301),
  ('BA02', 'exercise', 'Conversion', 'Attempt conversion without an agreement, then with the other client''s file. Then attach the correct signed revision and obtain the verification.', 'Both invalid attempts are refused. One project ID and all proposal history stay after activation. Exactly one setup checklist opens.', 302),
  ('BA03', 'exercise', 'Direct and internal', 'Create an ongoing client job directly. Repeat without its agreement. Open an internal development case with the approved charter.', 'Only verified client work activates. The internal route uses its charter. No client delivery or bank authority is inferred.', 303),
  ('BA04', 'exercise', 'Engineering purchase', 'An engineer requests the item. TEC approves. FIN sets the sourcing conditions. The accountant registers offers. Remove Factory A and try again with only a duplicate.', 'A missing factory and a duplicate count both stop the award. A nonmatching model waits for technical assessment. Original offers and the instruction stay.', 304),
  ('BA05', 'exercise', 'Finance origin', 'Submit an office consumable from Finance, then a technical pump. Test the configured routes and the authorization for nontechnical receiving.', 'The office need reaches FIN directly. The recorded D03 rule applies to the pump. A nontechnical receiving exception requires the D05 decision.', 305),
  ('BA06', 'exercise', 'Scoped reversal', 'After the technical approval, collect both confirmations for the change of duties. Attempt the financial approval of that same order by the same manager.', 'The incompatible action is refused. A conflict-free alternate is resolved through policy. Unrelated projects keep their route.', 306),
  ('BA07', 'exercise', 'Existing asset', 'Count the machine, upload the tag twice and dispatch it to another site. Present a mismatched serial, then confirm the actual unit.', 'One asset and one open transfer. The mismatch prevents closure. The correct receipt confirms the holder. Finance keeps an unknown-cost case.', 307),
  ('BA08', 'exercise', 'Partial delivery', 'Receive 48 of 60. Hold six and accept 42. Reserve 35. Submit two simultaneous requests for five and three against seven free.', 'No more than seven free units can be allocated. The losing request gets the actual shortfall. Balances are verified by location and unit.', 308),
  ('BA09', 'exercise', 'Delivery and claims', 'Record 36 fitted and 35 accepted. Submit retest evidence. Obtain independent acceptance the next day. Link an instruction to separate time and cost outcomes.', 'Day one stays 60.25%. Day two becomes 61%. Review history, evidence and claims stay without duplicate progress or receipts.', 309),
  ('BA10', 'exercise', 'Renewal', 'Start a renewal by hand during a scheduler outage. Restart automation. Submit the application receipt, a wrong company reference and finally a verified replacement.', 'One case across the outage. Neither invalid file changes the expiry. The reviewer verifies the corrected instrument. Custody and the next reminder are recorded.', 310),
  ('BA11', 'exercise', 'Mobile report', 'Save a log on a phone at 16:30, interrupt the connection and restart the app. Reconnect at 18:12 after an 18:00 cutoff. Disable push on one device.', 'The original shows the missing log. A linked amendment keeps capture and receipt times. The Inbox stays available. No duplicate update or false acceptance.', 311),
  ('BA12', 'exercise', 'Reporting and review', 'Disable AI summaries. Prepare four active projects and nine processes. Suppress one report and leave one published report incomplete. Challenge a delay attributed to the wrong person.', 'Shows 12 of 13 published and 11 of 13 complete. Separate recovery owners are named. The challenge and the response stay. No automatic penalty.', 312),

  ('D01', 'policy', 'Task approval', 'Decide which work needs management approval.', 'A confirmed decision, or the boundary of what is left out.', 401),
  ('D02', 'policy', 'Purchase requests', 'Decide who may file a purchase request.', 'A confirmed decision, or the boundary of what is left out.', 402),
  ('D03', 'policy', 'Finance routing', 'Decide how technical needs of Finance are routed.', 'A confirmed decision, or the boundary of what is left out.', 403),
  ('D04', 'policy', 'Extra approvals', 'Decide when sourcing, award and payment approvals can be combined.', 'A confirmed decision, or the boundary of what is left out.', 404),
  ('D05', 'policy', 'Receiving', 'Decide who receives nontechnical goods.', 'A confirmed decision, or the boundary of what is left out.', 405),
  ('D06', 'policy', 'Change of management duties', 'Decide joint consent and coverage during absence.', 'A confirmed decision, or the boundary of what is left out.', 406),
  ('D07', 'policy', 'Activation', 'Decide the verification steps before a client project starts.', 'A confirmed decision, or the boundary of what is left out.', 407),

  ('CT01', 'cutover', 'Freeze scope and build', 'The coordinator freezes scope and build and confirms owners, current users, duties and backups.', 'Signed scope and working contact list.', 501),
  ('CT02', 'cutover', 'Verify restore and latest extract', 'IT verifies the restore evidence. Data owners compare the latest extract to the rehearsal.', 'A change in the source structure triggers a new validation.', 502),
  ('CT03', 'cutover', 'Confirm the window', 'Management confirms the window, the urgent-work route and the latest safe fallback time.', 'Employees are briefed and their acknowledgments recorded.', 503),
  ('CT04', 'cutover', 'Freeze the old records', 'Source owners freeze covered writes and open the numbered continuity log. IT records the recovery point.', 'If writes cannot be accounted for, stop.', 504),
  ('CT05', 'cutover', 'Load the final changes', 'The migration lead applies the final changes. Owners reconcile totals and late withdrawals.', 'No unexplained difference or missing critical document.', 505),
  ('CT06', 'cutover', 'Test the candidate', 'Test login, routing, file retrieval, one controlled update and its receipt. Check alert destinations.', 'Evidence tied to the candidate build and time.', 506),
  ('CT07', 'cutover', 'Go or hold', 'Both managers review all release checks and declare go or hold.', 'No transfer without a recorded decision.', 507),
  ('CT08', 'cutover', 'Transfer authority', 'IT enables only the approved processes. Owners verify which record controls.', 'Prior write channels are closed for transferred work.', 508),
  ('CT09', 'cutover', 'Check after one hour', 'The coordinator checks live cases, alerts and temporary entries with users.', 'Affected work stops on any critical discrepancy.', 509),

  ('RV01', 'follow', 'First daily cutoff', 'Confirm every active subject has a report or a visible failure. Verify the phone alert and evidence link with the intended user.', 'Reports and alerts confirmed.', 601),
  ('RV02', 'follow', 'Next working day', 'Check unresolved obligations, duplicate cases, queue age, access complaints and the first staff handover.', 'Unresolved points have an owner.', 602),
  ('RV03', 'follow', 'Day 3', 'Reconcile all pilot decisions to source evidence. Compare handling time and corrections with the earlier process.', 'Decisions match their evidence.', 603),
  ('RV04', 'follow', 'Day 5', 'Review material incidents and staff competence. Extend support if critical duties still depend on developers.', 'Support extended or ended.', 604),
  ('RV05', 'follow', 'Day 10', 'Management decides whether to continue, limit, reverse or expand the release.', 'A recorded decision with outstanding remedies and owners.', 605),

  ('G01', 'gate', 'Scope and authority', 'Name processes, exclusions, build, controlling source and effective time.', 'Every process says which record controls it and from when.', 701),
  ('G02', 'gate', 'People and permissions', 'Confirm active users, backups, revoked accounts and conflict checks.', 'Every process has two active people.', 702),
  ('G03', 'gate', 'Business policy', 'Record the seven open decisions, or the boundary for excluded workflows.', 'Each of the seven decisions is confirmed or left out with approval.', 703),
  ('G04', 'gate', 'Records moved in', 'Reconcile all applicable source dispositions, totals, crosswalks and exceptions.', 'Every batch is loaded and signed, or left out with approval.', 704),
  ('G05', 'gate', 'Files and custody', 'Verify critical originals, active revisions, access and physical custody.', 'Evidence of the originals and their places.', 705),
  ('G06', 'gate', 'Technical tests', 'Pass the 24 technical tests for the included features.', 'Each test passed on this revision, or is left out with approval.', 706),
  ('G07', 'gate', 'Employee acceptance', 'Evidence the 12 exercises for the declared release.', 'Each exercise passed on this revision, or is left out with approval.', 707),
  ('G08', 'gate', 'Problems', 'Close every critical and major problem in scope.', 'No open S1 or S2. Lesser problems have an owner and a decision.', 708),
  ('G09', 'gate', 'Training', 'Every essential participant and backup completes an exercise unaided.', 'Passed results on the work each person does.', 709),
  ('G10', 'gate', 'Parallel trial', 'Compare both ways of working day by day.', 'No unexplained duplicate, missing deadline or unresolved difference.', 710),
  ('G11', 'gate', 'Continuity', 'Demonstrate the restore, the external reconciliation and a timed fallback.', 'A confirmed rehearsal within the limits.', 711),
  ('G12', 'gate', 'Switch-over', 'Verify the final change import, freeze log, controlled checks and the safe decision deadline.', 'The first six steps are done and checked. No open entry in the continuity log.', 712),
  ('G13', 'gate', 'Support', 'Confirm the response team, escalation route, monitoring and next review.', 'Two support people, how it is watched and the next review date.', 713);

-- ---------------------------------------------------------------------------------------------
-- Tables
-- ---------------------------------------------------------------------------------------------
create table public.ro_releases (
  id               uuid primary key default gen_random_uuid(),
  ref              text not null unique,
  title            text not null,
  scope            text not null,
  restrictions     text,
  stop_conditions  text,
  build            text not null,
  database_version text,
  configuration    text,
  dataset          text,
  revision         int not null default 1,
  coordinator_id   uuid not null references public.people(id),
  backup_id        uuid not null references public.people(id),
  support_id       uuid references public.people(id),
  support_backup_id uuid references public.people(id),
  stopper_id       uuid references public.people(id),       -- may stop affected work at once
  continuity_id    uuid references public.people(id),       -- keeps the numbered log
  monitoring       text,
  next_review_at   timestamptz,
  starts_at        timestamptz,                              -- T
  meeting_at       timestamptz,
  resume_by        timestamptz,                              -- when the old way of working must run again
  margin_minutes   int not null default 15 check (margin_minutes >= 0),
  state            text not null default 'preparing' check (state in ('preparing', 'deciding', 'hold', 'go', 'live', 'stopped', 'closed')),
  live_at          timestamptz,
  closed_at        timestamptz,
  close_note       text,
  created_by       uuid not null references public.people(id),
  created_at       timestamptz not null default now(),
  updated_at       timestamptz not null default now(),
  constraint ro_releases_backup_ck check (backup_id <> coordinator_id),
  constraint ro_releases_support_ck check (support_backup_id is null or support_backup_id is distinct from support_id)
);
create trigger ro_releases_touch before update on public.ro_releases for each row execute function app.touch_updated_at();

create table public.ro_processes (
  id           uuid primary key default gen_random_uuid(),
  release_id   uuid not null references public.ro_releases(id),
  name         text not null,
  included     boolean not null default true,
  owner_id     uuid references public.people(id),
  backup_id    uuid references public.people(id),
  old_source   text not null,
  new_source   text,
  reason       text,                                        -- why it is left out
  proposed_by  uuid not null references public.people(id),
  agreed_by    uuid references public.people(id),           -- a manager agrees that it is left out
  agreed_at    timestamptz,
  removed_at   timestamptz,
  created_at   timestamptz not null default now(),
  constraint ro_processes_backup_ck check (backup_id is null or backup_id is distinct from owner_id),
  constraint ro_processes_agreed_ck check (agreed_by is null or agreed_by <> proposed_by)
);
create unique index ro_processes_name_key on public.ro_processes (release_id, lower(name)) where removed_at is null;

-- Which record controls a process, and in which period.
create table public.ro_controls (
  id         uuid primary key default gen_random_uuid(),
  process    text not null,
  source     text not null,
  kind       text not null check (kind in ('before', 'platform', 'continuity')),
  release_id uuid not null references public.ro_releases(id),
  from_at    timestamptz not null,
  until_at   timestamptz,
  set_by     uuid not null references public.people(id),
  reason     text,
  constraint ro_controls_period_ck check (until_at is null or until_at >= from_at)
);
create unique index ro_controls_current_key on public.ro_controls (lower(process)) where until_at is null;
create index ro_controls_release_idx on public.ro_controls (release_id);

create table public.ro_items (
  id            uuid primary key default gen_random_uuid(),
  release_id    uuid not null references public.ro_releases(id),
  code          text not null references public.ro_catalogue(code),
  included      boolean not null default true,
  reason        text,
  route         text,                                       -- what continues instead
  excluded_by   uuid references public.people(id),
  agreed_by     uuid references public.people(id),
  agreed_at     timestamptz,
  owner_id      uuid references public.people(id),
  due_at        timestamptz,
  state         text not null default 'open' check (state in ('open', 'done', 'checked', 'returned')),
  evidence      text,
  document_id   uuid references public.documents(id),
  happened_at   timestamptz,
  done_by       uuid references public.people(id),
  done_at       timestamptz,
  done_revision int,
  checker_id    uuid references public.people(id),
  checked_at    timestamptz,
  check_note    text,
  choice        text check (choice in ('continue', 'limit', 'reverse', 'expand')),
  version       int not null default 1,
  unique (release_id, code),
  constraint ro_items_checker_ck check (checker_id is null or checker_id is distinct from done_by),
  constraint ro_items_agreed_ck check (agreed_by is null or agreed_by is distinct from excluded_by)
);
create index ro_items_owner_idx on public.ro_items (owner_id) where state in ('open', 'returned');
create index ro_items_checker_idx on public.ro_items (checker_id) where state = 'done';

create table public.ro_runs (
  id           uuid primary key default gen_random_uuid(),
  release_id   uuid not null references public.ro_releases(id),
  item_id      uuid not null references public.ro_items(id),
  attempt      int not null,
  revision     int not null,
  build        text not null,
  role_used    text not null,
  start_values text not null,
  action       text not null,
  actual       text not null,
  outcome      text not null check (outcome in ('pass', 'fail', 'blocked')),
  refusal      text,                                         -- the reason the system gave, for a test that must be refused
  no_trace     boolean not null default false,               -- no hidden entry or message was found after the refusal
  evidence     text not null,
  document_id  uuid references public.documents(id),
  carried_from uuid references public.ro_runs(id),           -- an earlier result that still holds
  tester_id    uuid not null references public.people(id),
  performed_at timestamptz not null,
  recorded_at  timestamptz not null default now(),
  reviewer_id  uuid not null references public.people(id),
  review       text not null default 'open' check (review in ('open', 'accepted', 'returned')),
  review_note  text,
  reviewed_at  timestamptz,
  unique (item_id, attempt),
  constraint ro_runs_reviewer_ck check (reviewer_id <> tester_id)
);
create index ro_runs_release_idx on public.ro_runs (release_id);
create index ro_runs_reviewer_idx on public.ro_runs (reviewer_id) where review = 'open';

create or replace function app.ro_run_fixed()
returns trigger language plpgsql set search_path = '' as $$
begin
  if tg_op = 'DELETE' or old.review <> 'open'
     or (to_jsonb(new) - array['review', 'review_note', 'reviewed_at']) <> (to_jsonb(old) - array['review', 'review_note', 'reviewed_at']) then
    raise exception 'A recorded attempt cannot be changed. Record a new attempt.' using errcode = 'P0001', detail = 'immutable';
  end if;
  return new;
end $$;
create trigger ro_runs_fixed before update or delete on public.ro_runs for each row execute function app.ro_run_fixed();

create table public.ro_defects (
  id             uuid primary key default gen_random_uuid(),
  ref            text not null unique,
  release_id     uuid not null references public.ro_releases(id),
  run_id         uuid references public.ro_runs(id),
  same_as_id     uuid references public.ro_defects(id),
  severity       text not null check (severity in ('S1', 'S2', 'S3', 'S4')),
  title          text not null,
  affected       text not null,
  role_used      text not null,
  expected       text not null,
  actual         text not null,
  impact         text not null,
  evidence       text,
  found_build    text not null,
  state          text not null default 'open' check (state in ('open', 'fixed', 'closed', 'accepted', 'joined')),
  owner_id       uuid not null references public.people(id),
  owned_by       uuid[] not null default '{}',                -- earlier owners: they never lower the class themselves
  next_review_at timestamptz not null,
  reported_by    uuid not null references public.people(id),
  reported_at    timestamptz not null default now(),
  fix_build      text,
  fix_note       text,
  recovered      text,                                       -- what was done with records already affected
  fixed_by       uuid references public.people(id),
  fixed_at       timestamptz,
  verifier_id    uuid references public.people(id),
  retest_note    text,
  closed_by      uuid references public.people(id),
  closed_at      timestamptz,
  workaround     text,
  accepted_by    uuid references public.people(id),
  accepted_until date,
  constraint ro_defects_verifier_ck check (verifier_id is null or verifier_id is distinct from fixed_by)
);
create index ro_defects_release_idx on public.ro_defects (release_id);
create index ro_defects_owner_idx on public.ro_defects (owner_id) where state = 'open';

create table public.ro_trainees (
  id          uuid primary key default gen_random_uuid(),
  release_id  uuid not null references public.ro_releases(id),
  person_id   uuid not null references public.people(id),
  part        text not null check (part in ('employee', 'manager', 'engineer', 'accountant', 'processor', 'store', 'support')),
  is_backup   boolean not null default false,
  added_by    uuid not null references public.people(id),
  removed_at  timestamptz,
  removed_note text
);
create unique index ro_trainees_key on public.ro_trainees (release_id, person_id, part) where removed_at is null;
create table public.ro_training (
  id          bigint generated always as identity primary key,
  trainee_id  uuid not null references public.ro_trainees(id),
  held_on     date not null,
  build       text not null,
  exercise    text not null,
  unaided     boolean not null,
  passed      boolean not null,
  gaps        text,
  retrain_on  date,
  observer_id uuid not null references public.people(id),
  recorded_at timestamptz not null default now(),
  constraint ro_training_passed_ck check (not passed or unaided)
);
create index ro_training_trainee_idx on public.ro_training (trainee_id, id desc);
create trigger ro_training_immutable before update or delete on public.ro_training for each row execute function app.block_mutation();

create table public.ro_days (
  id          uuid primary key default gen_random_uuid(),
  release_id  uuid not null references public.ro_releases(id),
  on_date     date not null,
  compared    text not null,                                -- case IDs, counts, amounts, quantities, decisions, deadlines
  difference  text,
  source      text,                                         -- the source event behind the difference
  owner_id    uuid references public.people(id),
  shows       text[] not null default '{}' check (shows <@ array['without_ai', 'phone', 'handover']),
  recorded_by uuid not null references public.people(id),
  recorded_at timestamptz not null default now(),
  resolution  text,
  resolved_by uuid references public.people(id),
  resolved_at timestamptz,
  unique (release_id, on_date)
);

create table public.ro_recoveries (
  id            uuid primary key default gen_random_uuid(),
  release_id    uuid not null references public.ro_releases(id),
  incident_at   timestamptz not null,
  point_at      timestamptz not null,
  restored_at   timestamptz not null,
  fallback_minutes int not null check (fallback_minutes > 0),  -- measured return to the earlier way of working
  manifest      text not null,
  external      text not null,
  unresolved    text,
  document_id   uuid references public.documents(id),
  recorded_by   uuid not null references public.people(id),
  recorded_at   timestamptz not null default now(),
  confirmer_id  uuid not null references public.people(id),
  state         text not null default 'open' check (state in ('open', 'confirmed', 'returned')),
  confirm_note  text,
  confirmed_at  timestamptz,
  constraint ro_recoveries_order_ck check (point_at <= incident_at and restored_at > incident_at),
  constraint ro_recoveries_confirmer_ck check (confirmer_id <> recorded_by)
);
create index ro_recoveries_release_idx on public.ro_recoveries (release_id);

-- Numbered activity while the old records are frozen or the platform is stopped.
create table public.ro_log (
  id            uuid primary key default gen_random_uuid(),
  release_id    uuid not null references public.ro_releases(id),
  no            int not null,
  phase         text not null check (phase in ('freeze', 'stop')),
  happened_at   timestamptz not null,
  what          text not null,
  authorizer_id uuid not null references public.people(id),
  external      boolean not null default false,             -- a bank, supplier, office or client is involved
  recorded_by   uuid not null references public.people(id),
  recorded_at   timestamptz not null default now(),
  settled_ref   text,                                       -- the record it was entered in, once
  proof         text,
  settled_by    uuid references public.people(id),
  settled_at    timestamptz,
  unique (release_id, no)
);

create table public.ro_stops (
  id            uuid primary key default gen_random_uuid(),
  release_id    uuid not null references public.ro_releases(id),
  stopped_at    timestamptz not null default now(),
  stopped_by    uuid not null references public.people(id),
  scope         text not null,
  consequence   text not null,
  register      text not null,                              -- the named continuity register
  recovery_id   uuid not null references public.people(id),
  reopened_at   timestamptz,
  reopened_by   uuid references public.people(id),
  checks        text,
  uncertainty   text
);
create unique index ro_stops_open_key on public.ro_stops (release_id) where reopened_at is null;

-- One meeting: the exact evidence both managers looked at.
create table public.ro_decisions (
  id          uuid primary key default gen_random_uuid(),
  release_id  uuid not null references public.ro_releases(id),
  round       int not null,
  revision    int not null,
  snapshot    jsonb not null,
  mark        text not null,                                -- fingerprint of the snapshot
  opened_by   uuid not null references public.people(id),
  opened_at   timestamptz not null default now(),
  outcome     text check (outcome in ('go', 'hold', 'void')),
  closed_at   timestamptz,
  close_note  text,
  unique (release_id, round)
);
create unique index ro_decisions_open_key on public.ro_decisions (release_id) where outcome is null;
create table public.ro_votes (
  decision_id uuid not null references public.ro_decisions(id),
  person_id   uuid not null references public.people(id),
  choice      text not null check (choice in ('go', 'hold')),
  duty        text not null,                                -- the duty this manager held at that moment
  note        text,
  at          timestamptz not null default now(),
  primary key (decision_id, person_id)
);
create trigger ro_votes_immutable before update or delete on public.ro_votes for each row execute function app.block_mutation();

-- ---------------------------------------------------------------------------------------------
-- Access and small helpers
-- ---------------------------------------------------------------------------------------------
create or replace function app.ro_leads(p_person uuid, r public.ro_releases)
returns boolean language sql stable security definer set search_path = '' as $$
  select p_person in (r.coordinator_id, r.backup_id) or app.person_has_role(p_person, 'MGT')
$$;

create or replace function app.ro_open(p_actor uuid, p jsonb, p_states text[] default array['preparing', 'deciding', 'hold', 'go'])
returns public.ro_releases language plpgsql security definer set search_path = '' as $$
declare r public.ro_releases;
begin
  select * into r from public.ro_releases where id = app.j_uuid(p, 'release_id') for update;
  if not found or not app.ro_reads(p_actor, r.id) then perform app.fail('not_found', 'This item is unavailable.'); end if;
  if not r.state = any (p_states) then
    perform app.fail('invalid_transition', case r.state when 'live' then 'This release is live. Prepare a new release for a change.' when 'stopped' then 'This release is stopped. Reopen it first.' when 'closed' then 'This release is closed.' else 'This is not possible at this stage of the release.' end);
  end if;
  return r;
end $$;

create or replace function app.ro_lead(p_actor uuid, r public.ro_releases)
returns void language plpgsql stable security definer set search_path = '' as $$
begin
  if not app.ro_leads(p_actor, r) then perform app.fail('forbidden', 'The release coordinator, the backup or a manager does this.'); end if;
end $$;

create or replace function app.ro_time(p jsonb, p_key text)
returns timestamptz language plpgsql stable security definer set search_path = '' as $$
declare v timestamptz := app.j_ts(p, p_key);
begin
  if v > now() + interval '5 minutes' then perform app.fail('invalid_input', 'The time is in the future.'); end if;
  return coalesce(v, now());
end $$;

create or replace function app.ro_other(p_actor uuid, p_person uuid, p_what text)
returns uuid language plpgsql stable security definer set search_path = '' as $$
begin
  perform app.eng_person(p_person, p_what);
  if p_person = p_actor then perform app.fail('forbidden', 'Choose another person as ' || p_what || '. Nobody checks their own work.'); end if;
  return p_person;
end $$;

-- After this moment the earlier way of working cannot run again in time. Unknown without a measured return.
create or replace function app.ro_deadline(r public.ro_releases)
returns timestamptz language sql stable security definer set search_path = '' as $$
  select r.resume_by - make_interval(mins => r.margin_minutes + (select fallback_minutes from public.ro_recoveries where release_id = r.id and state = 'confirmed' order by confirmed_at desc limit 1))
$$;

-- The latest moment for the decision (Vol 16 p.17): the earlier of that deadline and the planned meeting, so that the earlier way of working still runs in time.
create or replace function app.ro_latest(r public.ro_releases)
returns timestamptz language sql stable security definer set search_path = '' as $$
  select case when app.ro_deadline(r) is not null then least(app.ro_deadline(r), r.meeting_at) end
$$;

-- Dates of the switch-over steps follow the start time.
create or replace function app.ro_plan_dates(r public.ro_releases)
returns void language plpgsql security definer set search_path = '' as $$
declare d date := app.business_date(r.starts_at); n int := 5; g int := 0;
begin
  if r.starts_at is null then return; end if;
  while n > 0 and g < 60 loop d := d - 1; g := g + 1; if app.is_working_day(d) then n := n - 1; end if; end loop;
  update public.ro_items i set due_at = case i.code
      when 'CT01' then (d + (r.starts_at at time zone 'Africa/Addis_Ababa')::time) at time zone 'Africa/Addis_Ababa'
      when 'CT02' then r.starts_at - interval '2 days' when 'CT03' then r.starts_at - interval '1 day' when 'CT04' then r.starts_at - interval '2 hours'
      when 'CT05' then r.starts_at - interval '90 minutes' when 'CT06' then r.starts_at - interval '30 minutes' when 'CT07' then r.starts_at - interval '15 minutes'
      when 'CT08' then r.starts_at when 'CT09' then r.starts_at + interval '1 hour' end
   where i.release_id = r.id and i.code like 'CT%' and i.state in ('open', 'returned');
end $$;

-- A change of scope or build: a new revision, and an open or given decision no longer counts.
create or replace function app.ro_changed(p_actor uuid, r public.ro_releases, p_what text)
returns void language plpgsql security definer set search_path = '' as $$
begin
  update public.ro_releases set revision = revision + 1, state = 'preparing' where id = r.id;
  update public.ro_decisions set outcome = 'void', closed_at = now(), close_note = p_what where release_id = r.id and outcome is null;
  perform app.close_inbox('ro_release', r.id, 'decide');
  perform app.log_event(p_actor, 'ROLLOUT.CHANGE', 'ro_release', r.id, r.ref, null, r.state, 'preparing', r.revision + 1, p_what);
end $$;

-- Other dates, people or conditions: the managers decide again, but tests and evidence of this build still count.
create or replace function app.ro_reconsider(p_actor uuid, r public.ro_releases, p_what text)
returns void language plpgsql security definer set search_path = '' as $$
begin
  if r.state not in ('deciding', 'go', 'hold') then return; end if;
  update public.ro_releases set state = 'preparing' where id = r.id;
  update public.ro_decisions set outcome = 'void', closed_at = now(), close_note = p_what where release_id = r.id and outcome is null;
  update public.ro_items set state = 'open', evidence = null, done_by = null, done_at = null, done_revision = null, checker_id = null, checked_at = null, version = version + 1 where release_id = r.id and code = 'CT07' and state <> 'open';
  perform app.close_inbox('ro_release', r.id, 'decide'); perform app.close_inbox('ro_release', r.id, 'start');
end $$;

-- ---------------------------------------------------------------------------------------------
-- The release itself
-- ---------------------------------------------------------------------------------------------
create or replace function app.op_rollout_save(p_actor uuid, p jsonb)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare r public.ro_releases; b public.ro_releases; v_id uuid := app.j_uuid(p, 'release_id');
begin
  perform app.require_fields(p, 'title', 'scope', 'build', 'coordinator_id', 'backup_id');
  perform app.eng_person(app.j_uuid(p, 'coordinator_id'), 'coordinator'); perform app.eng_person(app.j_uuid(p, 'backup_id'), 'backup');
  if app.j_uuid(p, 'coordinator_id') = app.j_uuid(p, 'backup_id') then perform app.fail('invalid_input', 'The backup must be a different person from the coordinator.'); end if;
  if v_id is null then
    if not (app.person_has_role(p_actor, 'MGT') or app.person_has_role(p_actor, 'IT')) then perform app.fail('forbidden', 'IT or management prepares a release.'); end if;
    insert into public.ro_releases (ref, title, scope, build, coordinator_id, backup_id, created_by)
    values (app.next_ref('ro_release', 'LC-REL', 4), btrim(p ->> 'title'), btrim(p ->> 'scope'), btrim(p ->> 'build'), app.j_uuid(p, 'coordinator_id'), app.j_uuid(p, 'backup_id'), p_actor) returning * into r;
    insert into public.ro_items (release_id, code, owner_id) select r.id, code, r.coordinator_id from public.ro_catalogue;
    perform app.log_event(p_actor, 'ROLLOUT.OPEN', 'ro_release', r.id, r.ref, null, null, 'preparing', 1, null, jsonb_build_object('build', r.build));
    if r.coordinator_id <> p_actor then perform app.notify(r.coordinator_id, 'action', 'You coordinate a release', r.title, 'ro_release', r.id, r.ref, 'lead', 'rollout:' || r.id || ':lead:' || r.coordinator_id); end if;
  else
    r := app.ro_open(p_actor, p); perform app.ro_lead(p_actor, r); b := r;
  end if;
  update public.ro_releases set title = btrim(p ->> 'title'), scope = btrim(p ->> 'scope'), build = btrim(p ->> 'build'), coordinator_id = app.j_uuid(p, 'coordinator_id'), backup_id = app.j_uuid(p, 'backup_id'),
    restrictions = app.j_text(p, 'restrictions'), stop_conditions = app.j_text(p, 'stop_conditions'), database_version = app.j_text(p, 'database_version'), configuration = app.j_text(p, 'configuration'), dataset = app.j_text(p, 'dataset')
   where id = r.id returning * into r;
  if b.id is not null then
    if b.coordinator_id <> r.coordinator_id then update public.ro_items set owner_id = r.coordinator_id where release_id = r.id and owner_id = b.coordinator_id and state in ('open', 'returned'); end if;
    if row(b.build, b.scope, b.database_version, b.configuration, b.restrictions) is distinct from row(r.build, r.scope, r.database_version, r.configuration, r.restrictions) then
      perform app.require_fields(p, 'reason');
      perform app.ro_changed(p_actor, r, p ->> 'reason');
    else
      if row(b.title, b.stop_conditions, b.dataset, b.coordinator_id, b.backup_id) is distinct from row(r.title, r.stop_conditions, r.dataset, r.coordinator_id, r.backup_id) then perform app.ro_reconsider(p_actor, r, coalesce(app.j_text(p, 'reason'), 'The release was changed.')); end if;
      perform app.log_event(p_actor, 'ROLLOUT.SAVE', 'ro_release', r.id, r.ref, null, null, null, null, app.j_text(p, 'reason')); end if;
  end if;
  return jsonb_build_object('release_id', r.id, 'ref', r.ref);
end $$;

-- Start time, the safe deadline and the people who answer.
create or replace function app.op_rollout_plan(p_actor uuid, p jsonb)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare r public.ro_releases := app.ro_open(p_actor, p); v_margin numeric := coalesce(app.j_num(p, 'margin_minutes'), r.margin_minutes); v_before timestamptz := r.starts_at;
begin
  perform app.ro_lead(p_actor, r);
  perform app.require_fields(p, 'starts_at', 'meeting_at', 'resume_by', 'support_id', 'support_backup_id', 'stopper_id', 'continuity_id', 'monitoring', 'next_review_at');
  perform app.eng_person(app.j_uuid(p, 'support_id'), 'support contact'); perform app.eng_person(app.j_uuid(p, 'support_backup_id'), 'second support contact');
  perform app.eng_person(app.j_uuid(p, 'stopper_id'), 'person who may stop the release'); perform app.eng_person(app.j_uuid(p, 'continuity_id'), 'keeper of the continuity log');
  if app.j_uuid(p, 'support_id') = app.j_uuid(p, 'support_backup_id') then perform app.fail('invalid_input', 'Name two different support people.'); end if;
  if app.j_ts(p, 'starts_at') <= now() then perform app.fail('invalid_input', 'The start is in the past.'); end if;
  if app.j_ts(p, 'meeting_at') > app.j_ts(p, 'starts_at') then perform app.fail('invalid_input', 'The managers decide before the start.'); end if;
  if app.j_ts(p, 'resume_by') <= app.j_ts(p, 'meeting_at') then perform app.fail('invalid_input', 'The time by which the earlier way of working must run again comes after the decision.'); end if;
  if v_margin < 0 or v_margin <> trunc(v_margin) then perform app.fail('invalid_input', 'Enter the margin in whole minutes.'); end if;
  update public.ro_releases set starts_at = app.j_ts(p, 'starts_at'), meeting_at = app.j_ts(p, 'meeting_at'), resume_by = app.j_ts(p, 'resume_by'), margin_minutes = v_margin::int, support_id = app.j_uuid(p, 'support_id'), support_backup_id = app.j_uuid(p, 'support_backup_id'),
    stopper_id = app.j_uuid(p, 'stopper_id'), continuity_id = app.j_uuid(p, 'continuity_id'), monitoring = btrim(p ->> 'monitoring'), next_review_at = app.j_ts(p, 'next_review_at') where id = r.id returning * into r;
  if r.starts_at > app.ro_deadline(r) then perform app.fail('invalid_input', 'If this start fails, the earlier way of working cannot run again in time. Start by ' || to_char(app.ro_deadline(r) at time zone 'Africa/Addis_Ababa', 'DD Mon YYYY HH24:MI') || ' or let the earlier way start later.'); end if;
  -- the freeze, the last changes and the last test belong to one day. For another start they are done again
  if v_before is distinct from r.starts_at then update public.ro_items set state = 'open', evidence = null, document_id = null, happened_at = null, done_by = null, done_at = null, done_revision = null, checker_id = null, checked_at = null, check_note = null, version = version + 1 where release_id = r.id and code between 'CT03' and 'CT06' and state <> 'open'; end if;
  perform app.ro_plan_dates(r); perform app.ro_reconsider(p_actor, r, 'The dates or the people who answer changed.');
  perform app.log_event(p_actor, 'ROLLOUT.PLAN', 'ro_release', r.id, r.ref, null, null, null, null, null, jsonb_build_object('starts_at', r.starts_at));
  return jsonb_build_object('release_id', r.id, 'latest_safe', app.ro_latest(r));
end $$;

create or replace function app.op_rollout_process(p_actor uuid, p jsonb)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare r public.ro_releases := app.ro_open(p_actor, p); x public.ro_processes; v_id uuid := app.j_uuid(p, 'process_id'); v_in boolean := app.j_bool(p, 'included', true);
begin
  perform app.ro_lead(p_actor, r); perform app.require_fields(p, 'name', 'old_source');
  if v_in then
    perform app.require_fields(p, 'new_source', 'owner_id', 'backup_id'); perform app.eng_person(app.j_uuid(p, 'owner_id'), 'owner'); perform app.eng_person(app.j_uuid(p, 'backup_id'), 'backup');
    if app.j_uuid(p, 'owner_id') = app.j_uuid(p, 'backup_id') then perform app.fail('invalid_input', 'The backup must be a different person from the owner.'); end if;
    if exists (select 1 from public.ro_controls c where lower(c.process) = lower(btrim(p ->> 'name')) and c.until_at is null and c.kind = 'platform') then perform app.fail('duplicate', 'This process already runs on the platform.'); end if;
  else perform app.require_fields(p, 'reason'); end if;
  if exists (select 1 from public.ro_processes where release_id = r.id and lower(name) = lower(btrim(p ->> 'name')) and removed_at is null and id is distinct from v_id) then perform app.fail('duplicate', 'This process is already listed.'); end if;
  if v_id is not null then update public.ro_processes set removed_at = now() where id = v_id and release_id = r.id and removed_at is null; if not found then perform app.fail('not_found', 'This item is unavailable.'); end if; end if;
  insert into public.ro_processes (release_id, name, included, owner_id, backup_id, old_source, new_source, reason, proposed_by)
  values (r.id, btrim(p ->> 'name'), v_in, case when v_in then app.j_uuid(p, 'owner_id') end, case when v_in then app.j_uuid(p, 'backup_id') end, btrim(p ->> 'old_source'), case when v_in then btrim(p ->> 'new_source') end, case when not v_in then btrim(p ->> 'reason') end, p_actor) returning * into x;
  perform app.ro_changed(p_actor, r, case when v_in then 'In scope: ' else 'Outside the scope: ' end || x.name);
  return jsonb_build_object('process_id', x.id);
end $$;

create or replace function app.op_rollout_drop(p_actor uuid, p jsonb)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare r public.ro_releases := app.ro_open(p_actor, p); v text;
begin
  perform app.ro_lead(p_actor, r);
  update public.ro_processes set removed_at = now() where id = app.j_uuid(p, 'process_id') and release_id = r.id and removed_at is null returning name into v;
  if not found then perform app.fail('not_found', 'This item is unavailable.'); end if;
  perform app.ro_changed(p_actor, r, 'Removed from the list: ' || v);
  return '{}'::jsonb;
end $$;

-- ---------------------------------------------------------------------------------------------
-- Checks
-- ---------------------------------------------------------------------------------------------
create or replace function app.ro_item(p_actor uuid, p jsonb, r public.ro_releases)
returns public.ro_items language plpgsql security definer set search_path = '' as $$
declare i public.ro_items;
begin
  select * into i from public.ro_items where id = app.j_uuid(p, 'item_id') and release_id = r.id for update;
  if not found then perform app.fail('not_found', 'This item is unavailable.'); end if;
  if app.j_num(p, 'version') is not null and app.j_num(p, 'version') <> i.version then perform app.fail('stale_version', 'This was changed in the meantime. Look at it again.'); end if;
  return i;
end $$;

create or replace function app.ro_kind(p_code text)
returns text language sql stable security definer set search_path = '' as $$ select kind from public.ro_catalogue where code = p_code $$;

create or replace function app.op_rollout_assign(p_actor uuid, p jsonb)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare r public.ro_releases := app.ro_open(p_actor, p, array['preparing', 'deciding', 'hold', 'go', 'live']); v_who uuid; v_n int; v_codes text[];
begin
  perform app.ro_lead(p_actor, r); perform app.require_fields(p, 'owner_id', 'codes'); v_who := app.eng_person(app.j_uuid(p, 'owner_id'), 'owner');
  select array_agg(x) into v_codes from jsonb_array_elements_text(p -> 'codes') x;
  update public.ro_items set owner_id = v_who, due_at = case when code like 'CT%' then due_at else coalesce(app.j_ts(p, 'due_at'), due_at) end, version = version + 1 where release_id = r.id and code = any (v_codes) and state in ('open', 'returned'); get diagnostics v_n = row_count;
  if v_n = 0 then perform app.fail('invalid_transition', 'These checks are already done.'); end if;
  if v_who <> p_actor then perform app.notify(v_who, 'action', case when v_n = 1 then 'A release check is yours' else 'Release checks are yours' end, r.title, 'ro_release', r.id, r.ref, 'mine', 'rollout:' || r.id || ':own:' || v_who || ':' || md5(v_codes::text)); end if;
  perform app.log_event(p_actor, 'ROLLOUT.ASSIGN', 'ro_release', r.id, r.ref, null, null, null, null, null, jsonb_build_object('checks', v_codes, 'owner', app.person_name(v_who)));
  return jsonb_build_object('assigned', v_n);
end $$;

-- Outside the scope. A release control, a step of the switch-over and a later review cannot be left out.
create or replace function app.op_rollout_leave_out(p_actor uuid, p jsonb)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare r public.ro_releases := app.ro_open(p_actor, p); i public.ro_items := app.ro_item(p_actor, p, r);
begin
  perform app.ro_lead(p_actor, r); perform app.require_fields(p, 'reason', 'route');
  if app.ro_kind(i.code) not in ('batch', 'test', 'exercise', 'policy') then perform app.fail('policy_hold', 'This control cannot be skipped.'); end if;
  if not i.included then perform app.fail('invalid_transition', 'This is already outside the scope.'); end if;
  update public.ro_items set included = false, reason = btrim(p ->> 'reason'), route = btrim(p ->> 'route'), excluded_by = p_actor, agreed_by = null, agreed_at = null, version = version + 1 where id = i.id;
  perform app.ro_changed(p_actor, r, i.code || ' left out: ' || btrim(p ->> 'reason'));
  return '{}'::jsonb;
end $$;

create or replace function app.op_rollout_include(p_actor uuid, p jsonb)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare r public.ro_releases := app.ro_open(p_actor, p); i public.ro_items := app.ro_item(p_actor, p, r);
begin
  perform app.ro_lead(p_actor, r); if i.included then perform app.fail('invalid_transition', 'This is already in the scope.'); end if;
  update public.ro_items set included = true, reason = null, route = null, excluded_by = null, agreed_by = null, agreed_at = null, version = version + 1 where id = i.id;
  perform app.ro_changed(p_actor, r, i.code || ' is in the scope again');
  return '{}'::jsonb;
end $$;

-- A manager agrees with what is left out: a check, or a whole process.
create or replace function app.op_rollout_agree(p_actor uuid, p jsonb)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare r public.ro_releases := app.ro_open(p_actor, p); i public.ro_items; x public.ro_processes;
begin
  if not app.person_has_role(p_actor, 'MGT') then perform app.fail('forbidden', 'A manager agrees with what is left out.'); end if;
  if app.j_uuid(p, 'process_id') is not null then
    select * into x from public.ro_processes where id = app.j_uuid(p, 'process_id') and release_id = r.id and removed_at is null and not included for update;
    if not found then perform app.fail('not_found', 'This item is unavailable.'); end if;
    if x.proposed_by = p_actor then perform app.fail('forbidden', 'You proposed this. The other manager agrees.'); end if;
    update public.ro_processes set agreed_by = p_actor, agreed_at = now() where id = x.id;
    perform app.log_event(p_actor, 'ROLLOUT.AGREE', 'ro_release', r.id, r.ref, null, null, null, null, x.reason, jsonb_build_object('left_out', x.name));
  else
    i := app.ro_item(p_actor, p, r);
    if i.included then perform app.fail('invalid_transition', 'This is in the scope.'); end if;
    if i.excluded_by = p_actor then perform app.fail('forbidden', 'You proposed this. The other manager agrees.'); end if;
    update public.ro_items set agreed_by = p_actor, agreed_at = now(), version = version + 1 where id = i.id;
    perform app.log_event(p_actor, 'ROLLOUT.AGREE', 'ro_release', r.id, r.ref, null, null, null, null, i.reason, jsonb_build_object('left_out', i.code));
  end if;
  return '{}'::jsonb;
end $$;

-- Evidence for a control, a step of the switch-over or a later review.
create or replace function app.op_rollout_done(p_actor uuid, p jsonb)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare r public.ro_releases := app.ro_open(p_actor, p, array['preparing', 'deciding', 'hold', 'go', 'live']); i public.ro_items := app.ro_item(p_actor, p, r); v_kind text := app.ro_kind(i.code); v_who uuid; v_when timestamptz := app.ro_time(p, 'happened_at'); v_before text;
begin
  if not (i.owner_id = p_actor or app.ro_leads(p_actor, r) or (i.code = 'CT08' and app.person_has_role(p_actor, 'IT'))) then perform app.fail('forbidden', 'The owner of this check does this.'); end if;
  if v_kind not in ('gate', 'cutover', 'follow', 'batch') then perform app.fail('invalid_input', 'This one is proven by a test or a policy decision.'); end if;
  if not i.included then perform app.fail('policy_hold', 'This is outside the scope.'); end if;
  if v_kind = 'batch' and exists (select 1 from public.ro_loads where item_id = i.id and state in ('staging', 'signed')) then perform app.fail('policy_hold', 'An import of these records is not finished yet.'); end if;
  -- the start records CT08. When its check came back or the checker left, it is recorded again
  if i.code = 'CT07' or (i.code = 'CT08' and not (r.state = 'live' and (i.state = 'returned' or (i.state = 'done' and not coalesce(app.person_is_active(i.checker_id), false))))) then perform app.fail('invalid_transition', 'The decision and the start of the release record this step.'); end if;
  if (v_kind = 'follow' or i.code = 'CT09') and r.state <> 'live' then perform app.fail('invalid_transition', 'This follows after the release has started.'); end if;
  if v_kind = 'cutover' and i.code < 'CT07' then
    if r.starts_at is null then perform app.fail('policy_hold', 'Set the start time first.'); end if;
    select min(code) into v_before from public.ro_items where release_id = r.id and code like 'CT%' and code < i.code and (state <> 'checked' or done_revision <> r.revision);
    if v_before is not null then perform app.fail('policy_hold', 'An earlier step is not done and checked yet: ' || (select title from public.ro_catalogue where code = v_before) || '.'); end if;
  end if;
  if i.state = 'checked' and i.done_revision = r.revision then perform app.fail('invalid_transition', 'This is already checked.'); end if;
  perform app.require_fields(p, 'evidence', 'checker_id'); v_who := app.ro_other(p_actor, app.j_uuid(p, 'checker_id'), 'checker');
  if i.code = 'RV05' then
    if not app.person_has_role(p_actor, 'MGT') or not app.person_has_role(v_who, 'MGT') then perform app.fail('forbidden', 'Both managers decide how the release continues.'); end if;
    if coalesce(p ->> 'choice', '') not in ('continue', 'limit', 'reverse', 'expand') then perform app.fail('missing_fields', 'Choose how the release continues.'); end if;
  end if;
  perform app.stock_evidence(p_actor, app.j_uuid(p, 'document_id'));
  update public.ro_items set state = 'done', evidence = btrim(p ->> 'evidence'), document_id = app.j_uuid(p, 'document_id'), happened_at = v_when, done_by = p_actor, done_at = now(), done_revision = r.revision, checker_id = v_who, checked_at = null, check_note = null,
    choice = case when i.code = 'RV05' then p ->> 'choice' end, version = version + 1 where id = i.id;
  perform app.notify(v_who, 'action', 'A release check waits for you', (select title from public.ro_catalogue where code = i.code), 'ro_release', r.id, r.ref, 'check:' || i.code, 'rollout:' || i.id || ':check:' || (i.version + 1));
  perform app.log_event(p_actor, 'ROLLOUT.DONE', 'ro_release', r.id, r.ref, null, i.state, 'done', r.revision, null, jsonb_build_object('check', i.code));
  return '{}'::jsonb;
end $$;

create or replace function app.op_rollout_check(p_actor uuid, p jsonb)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare r public.ro_releases := app.ro_open(p_actor, p, array['preparing', 'deciding', 'hold', 'go', 'live']); i public.ro_items := app.ro_item(p_actor, p, r); v_ok boolean := app.j_bool(p, 'accept');
begin
  if i.state <> 'done' then perform app.fail('invalid_transition', 'Nothing waits for a check here.'); end if;
  if i.done_by = p_actor then perform app.fail('forbidden', 'You recorded this. Another person checks it.'); end if;
  if i.checker_id <> p_actor then perform app.fail('forbidden', app.person_name(i.checker_id) || ' checks this.'); end if;
  if not v_ok then perform app.require_fields(p, 'note'); end if;
  if v_ok and i.done_revision <> r.revision and app.ro_kind(i.code) in ('gate', 'cutover') then perform app.fail('stale_version', 'The release changed after this was recorded. Send it back.'); end if;
  update public.ro_items set state = case when v_ok then 'checked' else 'returned' end, checked_at = now(), check_note = app.j_text(p, 'note'), version = version + 1 where id = i.id;
  perform app.close_inbox('ro_release', r.id, 'check:' || i.code);
  if not v_ok then perform app.notify(coalesce(i.owner_id, i.done_by), 'action', 'A release check came back', app.j_text(p, 'note'), 'ro_release', r.id, r.ref, 'mine', 'rollout:' || i.id || ':back:' || (i.version + 1)); end if;
  perform app.log_event(p_actor, 'ROLLOUT.CHECK', 'ro_release', r.id, r.ref, null, 'done', case when v_ok then 'checked' else 'returned' end, r.revision, app.j_text(p, 'note'), jsonb_build_object('check', i.code));
  return '{}'::jsonb;
end $$;

-- ---------------------------------------------------------------------------------------------
-- Tests and exercises
-- ---------------------------------------------------------------------------------------------
create or replace function app.op_rollout_attempt(p_actor uuid, p jsonb)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare r public.ro_releases := app.ro_open(p_actor, p); i public.ro_items := app.ro_item(p_actor, p, r); x public.ro_runs; v_who uuid;
begin
  if app.ro_kind(i.code) not in ('test', 'exercise') then perform app.fail('invalid_input', 'This is not a test.'); end if;
  if not i.included then perform app.fail('policy_hold', 'This test is outside the scope.'); end if;
  perform app.require_fields(p, 'role_used', 'start_values', 'action', 'actual', 'outcome', 'evidence', 'reviewer_id');
  if p ->> 'outcome' not in ('pass', 'fail', 'blocked') then perform app.fail('invalid_input', 'Choose passed, failed or could not run.'); end if;
  if app.j_bool(p, 'refused') and p ->> 'outcome' = 'pass' and (app.j_text(p, 'refusal') is null or not app.j_bool(p, 'no_trace')) then
    perform app.fail('missing_fields', 'For a refused action, write the reason the system gave and confirm that no entry or message was left behind. An error of the application is no proof.'); end if;
  v_who := app.ro_other(p_actor, app.j_uuid(p, 'reviewer_id'), 'reviewer'); perform app.stock_evidence(p_actor, app.j_uuid(p, 'document_id'));
  insert into public.ro_runs (release_id, item_id, attempt, revision, build, role_used, start_values, action, actual, outcome, refusal, no_trace, evidence, document_id, tester_id, performed_at, reviewer_id)
  values (r.id, i.id, (select coalesce(max(attempt), 0) + 1 from public.ro_runs where item_id = i.id), r.revision, r.build, btrim(p ->> 'role_used'), btrim(p ->> 'start_values'), btrim(p ->> 'action'), btrim(p ->> 'actual'), p ->> 'outcome', case when app.j_bool(p, 'refused') then app.j_text(p, 'refusal') end, app.j_bool(p, 'refused') and app.j_bool(p, 'no_trace'), btrim(p ->> 'evidence'), app.j_uuid(p, 'document_id'), p_actor, app.ro_time(p, 'performed_at'), v_who) returning * into x;
  perform app.notify(v_who, 'action', 'A test result waits for you', (select title from public.ro_catalogue where code = i.code), 'ro_item', i.id, i.code, 'review', 'rollout-run:' || x.id);
  perform app.log_event(p_actor, 'ROLLOUT.TEST', 'ro_item', i.id, i.code, null, null, x.outcome, x.revision, null, jsonb_build_object('attempt', x.attempt, 'build', x.build));
  return jsonb_build_object('run_id', x.id, 'attempt', x.attempt);
end $$;

-- An earlier accepted result still holds after a change. The person who says so gives the reason, another one reviews it.
create or replace function app.op_rollout_carry(p_actor uuid, p jsonb)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare r public.ro_releases := app.ro_open(p_actor, p); o public.ro_runs; x public.ro_runs; v_who uuid; v_code text;
begin
  perform app.require_fields(p, 'run_id', 'reason', 'reviewer_id');
  select * into o from public.ro_runs where id = app.j_uuid(p, 'run_id') and release_id = r.id; if not found then perform app.fail('not_found', 'This item is unavailable.'); end if;
  if o.outcome <> 'pass' or o.review <> 'accepted' then perform app.fail('policy_hold', 'Only an accepted passed result can be used again.'); end if;
  if o.revision = r.revision then perform app.fail('invalid_transition', 'This result already belongs to the present revision.'); end if;
  if exists (select 1 from public.ro_runs where item_id = o.item_id and attempt > o.attempt) then perform app.fail('policy_hold', 'There is a later attempt. Use the latest one.'); end if;
  v_who := app.ro_other(p_actor, app.j_uuid(p, 'reviewer_id'), 'reviewer');
  insert into public.ro_runs (release_id, item_id, attempt, revision, build, role_used, start_values, action, actual, outcome, refusal, no_trace, evidence, document_id, carried_from, tester_id, performed_at, reviewer_id)
  values (r.id, o.item_id, o.attempt + 1, r.revision, r.build, o.role_used, o.start_values, 'Not run again. ' || btrim(p ->> 'reason'), o.actual, 'pass', o.refusal, o.no_trace, o.evidence, o.document_id, o.id, p_actor, now(), v_who) returning * into x;
  select code into v_code from public.ro_items where id = x.item_id;
  perform app.notify(v_who, 'action', 'A test result waits for you', 'An earlier result is used again', 'ro_item', x.item_id, v_code, 'review', 'rollout-run:' || x.id);
  perform app.log_event(p_actor, 'ROLLOUT.CARRY', 'ro_item', x.item_id, v_code, null, null, 'pass', x.revision, p ->> 'reason');
  return jsonb_build_object('run_id', x.id);
end $$;

create or replace function app.op_rollout_review(p_actor uuid, p jsonb)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare r public.ro_releases := app.ro_open(p_actor, p); x public.ro_runs; v_ok boolean := app.j_bool(p, 'accept'); v_code text;
begin
  select * into x from public.ro_runs where id = app.j_uuid(p, 'run_id') and release_id = r.id for update; if not found then perform app.fail('not_found', 'This item is unavailable.'); end if;
  if x.review <> 'open' then perform app.fail('invalid_transition', 'This result is already reviewed.'); end if;
  if x.reviewer_id <> p_actor then perform app.fail('forbidden', app.person_name(x.reviewer_id) || ' reviews this result.'); end if;
  if not v_ok then perform app.require_fields(p, 'note'); end if;
  update public.ro_runs set review = case when v_ok then 'accepted' else 'returned' end, review_note = app.j_text(p, 'note'), reviewed_at = now() where id = x.id;
  select code into v_code from public.ro_items where id = x.item_id; perform app.close_inbox('ro_item', x.item_id, 'review', p_actor);
  if not v_ok then perform app.notify(x.tester_id, 'action', 'A test result came back', app.j_text(p, 'note'), 'ro_item', x.item_id, v_code, 'again', 'rollout-run-back:' || x.id); end if;
  perform app.log_event(p_actor, 'ROLLOUT.REVIEW', 'ro_item', x.item_id, v_code, null, 'open', case when v_ok then 'accepted' else 'returned' end, x.revision, app.j_text(p, 'note'), jsonb_build_object('attempt', x.attempt));
  return '{}'::jsonb;
end $$;

-- ---------------------------------------------------------------------------------------------
-- Problems found
-- ---------------------------------------------------------------------------------------------
create or replace function app.ro_defect(p_actor uuid, p jsonb, p_states text[])
returns public.ro_defects language plpgsql security definer set search_path = '' as $$
declare d public.ro_defects; v_state text;
begin
  -- the release first: a decision or a start waits until this is done
  select state into v_state from public.ro_releases where id = (select release_id from public.ro_defects where id = app.j_uuid(p, 'defect_id')) for update;
  select * into d from public.ro_defects where id = app.j_uuid(p, 'defect_id') for update;
  if not found or not app.ro_reads_defect(p_actor, d) then perform app.fail('not_found', 'This item is unavailable.'); end if;
  if not d.state = any (p_states) then perform app.fail('invalid_transition', 'This is not possible at this stage of the problem.'); end if;
  if v_state = 'closed' then perform app.fail('invalid_transition', 'This release is closed.'); end if;
  return d;
end $$;

create or replace function app.op_rollout_defect(p_actor uuid, p jsonb)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare r public.ro_releases := app.ro_open(p_actor, p, array['preparing', 'deciding', 'hold', 'go', 'live', 'stopped']); d public.ro_defects; m uuid; v_run uuid := app.j_uuid(p, 'run_id');
begin
  perform app.require_fields(p, 'severity', 'title', 'affected', 'role_used', 'expected', 'actual', 'impact', 'owner_id', 'next_review_at');
  if p ->> 'severity' not in ('S1', 'S2', 'S3', 'S4') then perform app.fail('invalid_input', 'Choose how severe it is.'); end if;
  perform app.eng_person(app.j_uuid(p, 'owner_id'), 'owner'); if app.j_ts(p, 'next_review_at') <= now() then perform app.fail('invalid_input', 'The next review is in the past.'); end if;
  if v_run is not null and not exists (select 1 from public.ro_runs where id = v_run and release_id = r.id) then perform app.fail('invalid_input', 'Choose an attempt of this release.'); end if;
  insert into public.ro_defects (ref, release_id, run_id, severity, title, affected, role_used, expected, actual, impact, evidence, found_build, owner_id, next_review_at, reported_by)
  values (app.next_ref('ro_defect', 'LC-PRB', 4), r.id, v_run, p ->> 'severity', btrim(p ->> 'title'), btrim(p ->> 'affected'), btrim(p ->> 'role_used'), btrim(p ->> 'expected'), btrim(p ->> 'actual'), btrim(p ->> 'impact'), app.j_text(p, 'evidence'), r.build, app.j_uuid(p, 'owner_id'), app.j_ts(p, 'next_review_at'), p_actor) returning * into d;
  if d.owner_id <> p_actor then perform app.notify(d.owner_id, 'action', 'A problem of the release is yours', d.title, 'ro_defect', d.id, d.ref, 'own', 'ro-defect:' || d.id || ':own', d.next_review_at); end if;
  if d.severity = 'S1' then for m in select x from app.people_with_role('MGT') x union select r.stopper_id where r.stopper_id is not null loop
    perform app.notify(m, 'escalation', 'A critical problem was found', d.title || '. Stop the affected work and keep the evidence.', 'ro_defect', d.id, d.ref, 'critical', 'ro-defect:' || d.id || ':s1:' || m); end loop; end if;
  perform app.log_event(p_actor, 'ROLLOUT.PROBLEM', 'ro_defect', d.id, d.ref, null, null, 'open', r.revision, null, jsonb_build_object('severity', d.severity));
  return jsonb_build_object('defect_id', d.id, 'ref', d.ref);
end $$;

create or replace function app.op_rollout_fix(p_actor uuid, p jsonb)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare d public.ro_defects := app.ro_defect(p_actor, p, array['open', 'accepted']); v_who uuid;
begin
  if d.owner_id <> p_actor then perform app.fail('forbidden', app.person_name(d.owner_id) || ' owns this problem.'); end if;
  perform app.require_fields(p, 'fix_build', 'fix_note', 'recovered', 'verifier_id'); v_who := app.ro_other(p_actor, app.j_uuid(p, 'verifier_id'), 'person who tests it again');
  update public.ro_defects set state = 'fixed', fix_build = btrim(p ->> 'fix_build'), fix_note = btrim(p ->> 'fix_note'), recovered = btrim(p ->> 'recovered'), fixed_by = p_actor, fixed_at = now(), verifier_id = v_who where id = d.id;
  perform app.notify(v_who, 'action', 'Test a repaired problem again', d.title, 'ro_defect', d.id, d.ref, 'retest', 'ro-defect:' || d.id || ':retest:' || extract(epoch from now())::bigint);
  perform app.log_event(p_actor, 'ROLLOUT.FIX', 'ro_defect', d.id, d.ref, null, d.state, 'fixed', null, p ->> 'fix_note', jsonb_build_object('build', p ->> 'fix_build'));
  return '{}'::jsonb;
end $$;

-- Another person tests the repair, for example when the first one left.
create or replace function app.op_rollout_tester(p_actor uuid, p jsonb)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare d public.ro_defects := app.ro_defect(p_actor, p, array['fixed']); r public.ro_releases; v_who uuid := app.j_uuid(p, 'verifier_id');
begin
  select * into r from public.ro_releases where id = d.release_id; if not (p_actor = d.owner_id or app.ro_leads(p_actor, r)) then perform app.fail('forbidden', 'The owner, the coordinator or a manager does this.'); end if;
  perform app.require_fields(p, 'verifier_id', 'reason'); perform app.eng_person(v_who, 'person who tests it again');
  if v_who = d.fixed_by then perform app.fail('forbidden', 'Nobody tests their own repair.'); end if;
  if v_who = d.verifier_id then perform app.fail('invalid_input', 'This person already tests it.'); end if;
  update public.ro_defects set verifier_id = v_who where id = d.id; perform app.close_inbox('ro_defect', d.id, 'retest');
  perform app.notify(v_who, 'action', 'Test a repaired problem again', d.title, 'ro_defect', d.id, d.ref, 'retest', 'ro-defect:' || d.id || ':retest:' || v_who || ':' || extract(epoch from now())::bigint);
  perform app.log_event(p_actor, 'ROLLOUT.TESTER', 'ro_defect', d.id, d.ref, null, null, null, null, p ->> 'reason', jsonb_build_object('tester', app.person_name(v_who)));
  return '{}'::jsonb;
end $$;

-- A repair that was installed while the release is in use or stopped. Only the build named in a recorded repair; the retest by another person follows.
create or replace function app.op_rollout_install(p_actor uuid, p jsonb)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare d public.ro_defects := app.ro_defect(p_actor, p, array['fixed']); r public.ro_releases;
begin
  select * into r from public.ro_releases where id = d.release_id;
  if not (app.person_has_role(p_actor, 'IT') or app.ro_leads(p_actor, r)) then perform app.fail('forbidden', 'IT or the coordinator records an installed repair.'); end if;
  if r.state not in ('live', 'stopped') then perform app.fail('invalid_transition', 'Before the start, change the software version of the release. Its tests are then run again.'); end if;
  if d.fix_build = r.build then perform app.fail('invalid_transition', 'The release already names this version.'); end if;
  perform app.require_fields(p, 'reason'); update public.ro_releases set build = d.fix_build where id = r.id;
  perform app.log_event(p_actor, 'ROLLOUT.INSTALL', 'ro_release', r.id, r.ref, null, r.build, d.fix_build, null, p ->> 'reason', jsonb_build_object('problem', d.ref));
  return '{}'::jsonb;
end $$;

create or replace function app.op_rollout_retest(p_actor uuid, p jsonb)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare d public.ro_defects := app.ro_defect(p_actor, p, array['fixed']); v_ok boolean := app.j_bool(p, 'accept'); r public.ro_releases;
begin
  if d.verifier_id <> p_actor or d.fixed_by = p_actor then perform app.fail('forbidden', app.person_name(d.verifier_id) || ' tests this again.'); end if;
  perform app.require_fields(p, 'note'); select * into r from public.ro_releases where id = d.release_id;
  if v_ok and not (app.j_bool(p, 'original') and app.j_bool(p, 'neighbour') and app.j_bool(p, 'denied')) then perform app.fail('missing_fields', 'Run the original path, a neighboring one and an attempt without permission. Then confirm all three.'); end if;
  if v_ok and d.fix_build <> r.build then perform app.fail('policy_hold', 'The repair is in build ' || d.fix_build || ' but the release still names ' || r.build || '.'); end if;
  update public.ro_defects set state = case when v_ok then 'closed' else 'open' end, retest_note = btrim(p ->> 'note'), closed_by = case when v_ok then p_actor end, closed_at = case when v_ok then now() end where id = d.id;
  perform app.close_inbox('ro_defect', d.id);
  if not v_ok then perform app.notify(d.owner_id, 'action', 'A repair did not hold', d.title, 'ro_defect', d.id, d.ref, 'own', 'ro-defect:' || d.id || ':again:' || extract(epoch from now())::bigint); end if;
  perform app.log_event(p_actor, 'ROLLOUT.RETEST', 'ro_defect', d.id, d.ref, null, 'fixed', case when v_ok then 'closed' else 'open' end, null, p ->> 'note');
  return '{}'::jsonb;
end $$;

create or replace function app.op_rollout_accept_risk(p_actor uuid, p jsonb)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare d public.ro_defects := app.ro_defect(p_actor, p, array['open', 'accepted']); v_until date := app.j_date(p, 'until');
begin
  if not app.person_has_role(p_actor, 'MGT') then perform app.fail('forbidden', 'Management accepts a remaining risk.'); end if;
  if d.severity in ('S1', 'S2') then perform app.fail('policy_hold', 'A critical or major problem is repaired and tested again. It cannot be accepted.'); end if;
  if d.owner_id = p_actor or p_actor = any (d.owned_by) then perform app.fail('forbidden', 'You own or owned this problem. The other manager decides.'); end if;
  perform app.require_fields(p, 'workaround', 'until'); if v_until <= app.business_date() then perform app.fail('invalid_input', 'Choose a later end date.'); end if;
  update public.ro_defects set state = 'accepted', workaround = btrim(p ->> 'workaround'), accepted_by = p_actor, accepted_until = v_until where id = d.id;
  perform app.log_event(p_actor, 'ROLLOUT.ACCEPT', 'ro_defect', d.id, d.ref, null, d.state, 'accepted', null, p ->> 'workaround', jsonb_build_object('until', v_until));
  return '{}'::jsonb;
end $$;

-- A new class for a problem needs a reason. The less severe direction is decided by somebody other than the owner.
create or replace function app.op_rollout_regrade(p_actor uuid, p jsonb)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare d public.ro_defects := app.ro_defect(p_actor, p, array['open', 'fixed', 'accepted']); r public.ro_releases; v text := p ->> 'severity';
begin
  perform app.require_fields(p, 'severity', 'reason', 'owner_id', 'next_review_at'); select * into r from public.ro_releases where id = d.release_id;
  if v not in ('S1', 'S2', 'S3', 'S4') then perform app.fail('invalid_input', 'Choose how severe it is.'); end if;
  if not (app.ro_leads(p_actor, r) or p_actor = d.owner_id) then perform app.fail('forbidden', 'The owner, the coordinator or a manager does this.'); end if;
  if v > d.severity and (p_actor in (d.owner_id, d.reported_by) or p_actor = any (d.owned_by) or not app.person_has_role(p_actor, 'MGT')) then perform app.fail('forbidden', 'A manager who neither reported nor owned the problem decides that it is less severe.'); end if;
  perform app.eng_person(app.j_uuid(p, 'owner_id'), 'owner'); if app.j_ts(p, 'next_review_at') <= now() then perform app.fail('invalid_input', 'The next review is in the past.'); end if;
  update public.ro_defects set severity = v, owner_id = app.j_uuid(p, 'owner_id'), owned_by = case when app.j_uuid(p, 'owner_id') <> d.owner_id then array_append(d.owned_by, d.owner_id) else d.owned_by end, next_review_at = app.j_ts(p, 'next_review_at'), state = case when state = 'accepted' and v in ('S1', 'S2') then 'open' else state end where id = d.id;
  if app.j_uuid(p, 'owner_id') <> d.owner_id then perform app.notify(app.j_uuid(p, 'owner_id'), 'action', 'A problem of the release is yours', d.title, 'ro_defect', d.id, d.ref, 'own', 'ro-defect:' || d.id || ':own:' || (p ->> 'owner_id')); end if;
  perform app.log_event(p_actor, 'ROLLOUT.REGRADE', 'ro_defect', d.id, d.ref, null, d.severity, v, null, p ->> 'reason');
  return '{}'::jsonb;
end $$;

create or replace function app.op_rollout_same(p_actor uuid, p jsonb)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare d public.ro_defects := app.ro_defect(p_actor, p, array['open']); o public.ro_defects; r public.ro_releases;
begin
  select * into r from public.ro_releases where id = d.release_id; perform app.ro_lead(p_actor, r);
  select * into o from public.ro_defects where id = app.j_uuid(p, 'same_as_id') and release_id = d.release_id and state <> 'joined'; if not found or o.id = d.id then perform app.fail('invalid_input', 'Choose the problem this belongs to.'); end if;
  if d.severity < o.severity then perform app.fail('policy_hold', 'The other problem is recorded as less severe. Correct its class first.'); end if;
  if o.state in ('closed', 'accepted') then perform app.fail('policy_hold', 'The other problem is already settled. This is a new observation.'); end if;
  update public.ro_defects set state = 'joined', same_as_id = o.id, closed_by = p_actor, closed_at = now() where id = d.id; perform app.close_inbox('ro_defect', d.id);
  perform app.log_event(p_actor, 'ROLLOUT.SAME', 'ro_defect', d.id, d.ref, null, 'open', 'joined', null, null, jsonb_build_object('same_as', o.ref));
  return jsonb_build_object('defect_id', o.id);
end $$;

-- ---------------------------------------------------------------------------------------------
-- Training, trial days, recovery
-- ---------------------------------------------------------------------------------------------
create or replace function app.op_rollout_trainee(p_actor uuid, p jsonb)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare r public.ro_releases := app.ro_open(p_actor, p); v uuid;
begin
  perform app.ro_lead(p_actor, r); perform app.require_fields(p, 'person_id', 'part'); perform app.eng_person(app.j_uuid(p, 'person_id'), 'participant');
  if exists (select 1 from public.ro_trainees where release_id = r.id and person_id = app.j_uuid(p, 'person_id') and part = p ->> 'part' and removed_at is null) then perform app.fail('duplicate', 'This person is already listed for that work.'); end if;
  if p ->> 'part' not in ('employee', 'manager', 'engineer', 'accountant', 'processor', 'store', 'support') then perform app.fail('invalid_input', 'Choose the kind of work.'); end if;
  insert into public.ro_trainees (release_id, person_id, part, is_backup, added_by) values (r.id, app.j_uuid(p, 'person_id'), p ->> 'part', app.j_bool(p, 'is_backup'), p_actor) returning id into v;
  if app.j_uuid(p, 'person_id') <> p_actor then perform app.notify(app.j_uuid(p, 'person_id'), 'alert', 'You learn the new way of working', r.title || '. You try one example yourself. The result is not used in your performance review.', 'ro_release', r.id, r.ref, 'training', 'ro-trainee:' || v); end if;
  perform app.log_event(p_actor, 'ROLLOUT.TRAINEE', 'ro_release', r.id, r.ref, null, null, null, null, null, jsonb_build_object('person', app.person_name(app.j_uuid(p, 'person_id')), 'part', p ->> 'part'));
  return jsonb_build_object('trainee_id', v);
end $$;

create or replace function app.op_rollout_untrain(p_actor uuid, p jsonb)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare r public.ro_releases := app.ro_open(p_actor, p); v uuid;
begin
  perform app.ro_lead(p_actor, r); perform app.require_fields(p, 'reason');
  update public.ro_trainees set removed_at = now(), removed_note = btrim(p ->> 'reason') where id = app.j_uuid(p, 'trainee_id') and release_id = r.id and removed_at is null returning person_id into v; if not found then perform app.fail('not_found', 'This item is unavailable.'); end if;
  perform app.log_event(p_actor, 'ROLLOUT.UNTRAIN', 'ro_release', r.id, r.ref, null, null, null, null, p ->> 'reason', jsonb_build_object('person', app.person_name(v)));
  return '{}'::jsonb;
end $$;

create or replace function app.op_rollout_train(p_actor uuid, p jsonb)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare r public.ro_releases := app.ro_open(p_actor, p, array['preparing', 'deciding', 'hold', 'go', 'live']); t public.ro_trainees; v_ok boolean := app.j_bool(p, 'passed');
begin
  select * into t from public.ro_trainees where id = app.j_uuid(p, 'trainee_id') and release_id = r.id and removed_at is null; if not found then perform app.fail('not_found', 'This item is unavailable.'); end if;
  if t.person_id = p_actor then perform app.fail('forbidden', 'Another person observes your exercise.'); end if;
  perform app.require_fields(p, 'held_on', 'exercise'); if app.j_date(p, 'held_on') > app.business_date() then perform app.fail('invalid_input', 'The date is in the future.'); end if;
  if v_ok and not app.j_bool(p, 'unaided') then perform app.fail('policy_hold', 'Attendance is no proof. The person completes a second example without help.'); end if;
  if not v_ok then perform app.require_fields(p, 'gaps', 'retrain_on'); end if;
  insert into public.ro_training (trainee_id, held_on, build, exercise, unaided, passed, gaps, retrain_on, observer_id) values (t.id, app.j_date(p, 'held_on'), r.build, btrim(p ->> 'exercise'), app.j_bool(p, 'unaided'), v_ok, app.j_text(p, 'gaps'), case when not v_ok then app.j_date(p, 'retrain_on') end, p_actor);
  -- training mistakes are never employee performance (Vol 16 p.19): the result stays inside this module
  perform app.log_event(p_actor, 'ROLLOUT.TRAIN', 'ro_release', r.id, r.ref, null, null, null, null, null, jsonb_build_object('person', app.person_name(t.person_id)));
  return '{}'::jsonb;
end $$;

create or replace function app.op_rollout_day(p_actor uuid, p jsonb)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare r public.ro_releases := app.ro_open(p_actor, p); v uuid; v_on date := app.j_date(p, 'on_date'); v_diff text := app.j_text(p, 'difference'); v_shows text[];
begin
  if not app.ro_team(p_actor, r.id) then perform app.fail('forbidden', 'The people who answer for the release or one of its processes compare the days.'); end if;
  perform app.require_fields(p, 'on_date', 'compared'); if v_on > app.business_date() then perform app.fail('invalid_input', 'The date is in the future.'); end if;
  if v_diff is not null then perform app.require_fields(p, 'source', 'owner_id'); perform app.eng_person(app.j_uuid(p, 'owner_id'), 'owner'); end if;
  if exists (select 1 from public.ro_days where release_id = r.id and on_date = v_on) then perform app.fail('duplicate', 'This day is already compared.'); end if;
  select coalesce(array_agg(x), '{}') into v_shows from jsonb_array_elements_text(coalesce(p -> 'shows', '[]'::jsonb)) x; if not v_shows <@ array['without_ai', 'phone', 'handover'] then perform app.fail('invalid_input', 'Choose what this day has shown.'); end if;
  insert into public.ro_days (release_id, on_date, compared, difference, source, owner_id, shows, recorded_by) values (r.id, v_on, btrim(p ->> 'compared'), v_diff, case when v_diff is not null then app.j_text(p, 'source') end, case when v_diff is not null then app.j_uuid(p, 'owner_id') end, v_shows, p_actor) returning id into v;
  if v_diff is not null then perform app.notify(app.j_uuid(p, 'owner_id'), 'action', 'Explain a difference of the trial', v_diff, 'ro_release', r.id, r.ref, 'difference', 'rollout-day:' || v); end if;
  perform app.log_event(p_actor, 'ROLLOUT.DAY', 'ro_release', r.id, r.ref, null, null, null, null, v_diff, jsonb_build_object('on', v_on));
  return jsonb_build_object('day_id', v);
end $$;

create or replace function app.op_rollout_explain(p_actor uuid, p jsonb)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare r public.ro_releases := app.ro_open(p_actor, p); d public.ro_days;
begin
  perform app.require_fields(p, 'resolution'); select * into d from public.ro_days where id = app.j_uuid(p, 'day_id') and release_id = r.id for update; if not found then perform app.fail('not_found', 'This item is unavailable.'); end if;
  if d.difference is null or d.resolved_at is not null then perform app.fail('invalid_transition', 'There is no open difference on this day.'); end if;
  if not (p_actor = d.owner_id or app.ro_leads(p_actor, r)) then perform app.fail('forbidden', app.person_name(d.owner_id) || ' explains this difference.'); end if;
  update public.ro_days set resolution = btrim(p ->> 'resolution'), resolved_by = p_actor, resolved_at = now() where id = d.id;
  perform app.log_event(p_actor, 'ROLLOUT.EXPLAIN', 'ro_release', r.id, r.ref, null, null, null, null, p ->> 'resolution', jsonb_build_object('on', d.on_date));
  return '{}'::jsonb;
end $$;

create or replace function app.op_rollout_recovery(p_actor uuid, p jsonb)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare r public.ro_releases := app.ro_open(p_actor, p, array['preparing', 'deciding', 'hold', 'go', 'live', 'stopped']); v uuid; v_who uuid; v_min numeric := app.j_num(p, 'fallback_minutes');
begin
  if not (app.person_has_role(p_actor, 'IT') or app.ro_leads(p_actor, r)) then perform app.fail('forbidden', 'IT or the coordinator records a recovery.'); end if;
  perform app.require_fields(p, 'incident_at', 'point_at', 'restored_at', 'fallback_minutes', 'manifest', 'external', 'confirmer_id'); v_who := app.ro_other(p_actor, app.j_uuid(p, 'confirmer_id'), 'business owner');
  if app.j_ts(p, 'restored_at') > now() then perform app.fail('invalid_input', 'The time is in the future.'); end if;
  if app.j_ts(p, 'point_at') > app.j_ts(p, 'incident_at') or app.j_ts(p, 'restored_at') <= app.j_ts(p, 'incident_at') then perform app.fail('invalid_input', 'The recovery point comes before the interruption, and the service works again after it.'); end if;
  if v_min <= 0 or v_min <> trunc(v_min) then perform app.fail('invalid_input', 'Enter the measured minutes as a whole number.'); end if;
  perform app.stock_evidence(p_actor, app.j_uuid(p, 'document_id'));
  insert into public.ro_recoveries (release_id, incident_at, point_at, restored_at, fallback_minutes, manifest, external, unresolved, document_id, recorded_by, confirmer_id) values (r.id, app.j_ts(p, 'incident_at'), app.j_ts(p, 'point_at'), app.j_ts(p, 'restored_at'), v_min::int, btrim(p ->> 'manifest'), btrim(p ->> 'external'), app.j_text(p, 'unresolved'), app.j_uuid(p, 'document_id'), p_actor, v_who) returning id into v;
  perform app.notify(v_who, 'action', 'Confirm that recovered records are usable', r.title, 'ro_release', r.id, r.ref, 'recovery', 'rollout-recovery:' || v);
  perform app.log_event(p_actor, 'ROLLOUT.RECOVERY', 'ro_release', r.id, r.ref);
  return jsonb_build_object('recovery_id', v);
end $$;

create or replace function app.op_rollout_confirm(p_actor uuid, p jsonb)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare r public.ro_releases := app.ro_open(p_actor, p, array['preparing', 'deciding', 'hold', 'go', 'live', 'stopped']); c public.ro_recoveries; v_ok boolean := app.j_bool(p, 'accept');
begin
  select * into c from public.ro_recoveries where id = app.j_uuid(p, 'recovery_id') and release_id = r.id for update; if not found then perform app.fail('not_found', 'This item is unavailable.'); end if;
  if c.state <> 'open' then perform app.fail('invalid_transition', 'This recovery is already settled.'); end if;
  if c.confirmer_id <> p_actor then perform app.fail('forbidden', app.person_name(c.confirmer_id) || ' confirms this.'); end if;
  if v_ok and c.unresolved is not null then perform app.fail('policy_hold', 'Something is still unresolved. Send it back or record a new rehearsal.'); end if;
  perform app.require_fields(p, 'note');
  update public.ro_recoveries set state = case when v_ok then 'confirmed' else 'returned' end, confirm_note = btrim(p ->> 'note'), confirmed_at = now() where id = c.id; perform app.close_inbox('ro_release', r.id, 'recovery', p_actor);
  if not v_ok then perform app.notify(c.recorded_by, 'action', 'A recovery was not confirmed', p ->> 'note', 'ro_release', r.id, r.ref, 'mine', 'rollout-recovery-back:' || c.id); end if;
  perform app.log_event(p_actor, 'ROLLOUT.CONFIRM', 'ro_release', r.id, r.ref, null, 'open', case when v_ok then 'confirmed' else 'returned' end, null, p ->> 'note');
  return '{}'::jsonb;
end $$;

-- ---------------------------------------------------------------------------------------------
-- The numbered log while the old records are frozen or the platform is stopped
-- ---------------------------------------------------------------------------------------------
create or replace function app.op_rollout_log(p_actor uuid, p jsonb)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare r public.ro_releases := app.ro_open(p_actor, p, array['preparing', 'deciding', 'hold', 'go', 'live', 'stopped']); v_no int;
begin
  perform app.require_fields(p, 'happened_at', 'what', 'authorizer_id'); perform app.eng_person(app.j_uuid(p, 'authorizer_id'), 'person who authorized it');
  if not (p_actor in (r.continuity_id, r.stopper_id) or app.ro_leads(p_actor, r) or exists (select 1 from public.ro_processes where release_id = r.id and removed_at is null and p_actor in (owner_id, backup_id))) then perform app.fail('forbidden', 'The keeper of the log or an owner of a process writes here.'); end if;
  insert into public.ro_log (release_id, no, phase, happened_at, what, authorizer_id, external, recorded_by) values (r.id, (select coalesce(max(no), 0) + 1 from public.ro_log where release_id = r.id), case when r.state = 'stopped' then 'stop' else 'freeze' end, app.ro_time(p, 'happened_at'), btrim(p ->> 'what'), app.j_uuid(p, 'authorizer_id'), app.j_bool(p, 'external'), p_actor) returning no into v_no;
  perform app.log_event(p_actor, 'ROLLOUT.LOG', 'ro_release', r.id, r.ref, null, null, null, null, null, jsonb_build_object('number', v_no));
  return jsonb_build_object('no', v_no);
end $$;

create or replace function app.op_rollout_settle(p_actor uuid, p jsonb)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare r public.ro_releases := app.ro_open(p_actor, p, array['preparing', 'deciding', 'hold', 'go', 'live', 'stopped']); l public.ro_log;
begin
  select * into l from public.ro_log where id = app.j_uuid(p, 'log_id') and release_id = r.id for update; if not found then perform app.fail('not_found', 'This item is unavailable.'); end if;
  if l.settled_at is not null then perform app.fail('invalid_transition', 'This entry is already settled.'); end if;
  if not (p_actor in (r.continuity_id, r.stopper_id) or app.ro_leads(p_actor, r) or exists (select 1 from public.ro_processes where release_id = r.id and removed_at is null and p_actor in (owner_id, backup_id))) then perform app.fail('forbidden', 'The keeper of the log or an owner of a process settles an entry.'); end if;
  perform app.require_fields(p, 'settled_ref'); if l.external then perform app.require_fields(p, 'proof'); if l.recorded_by = p_actor then perform app.fail('forbidden', 'Another person checks the proof of the bank, supplier, office or client.'); end if; end if;
  update public.ro_log set settled_ref = btrim(p ->> 'settled_ref'), proof = app.j_text(p, 'proof'), settled_by = p_actor, settled_at = now() where id = l.id;
  perform app.log_event(p_actor, 'ROLLOUT.SETTLE', 'ro_release', r.id, r.ref, null, null, null, null, null, jsonb_build_object('number', l.no, 'record', p ->> 'settled_ref'));
  return '{}'::jsonb;
end $$;
