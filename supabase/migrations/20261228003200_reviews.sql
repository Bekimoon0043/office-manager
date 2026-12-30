-- 0032 Volume 13, part 3: evidence of one person and the management review (R08, R09, VA25)
--
-- Rules carried here
--   * No total score and no ranking. Two rates answer two different questions and stay apart.
--   * Opening a review is not agreement, and neither is silence.
--   * A dispute that could change the outcome keeps the conclusion open.
--   * Only the employee, the assigned manager and the named challenge reviewer can see it. A change of the technical
--     or financial decision maker never passes this access on.

create or replace function app.can_read_review(p_person uuid, v public.reviews)
returns boolean language sql stable security definer set search_path = '' as $$
  select app.person_is_active(p_person) and (p_person = v.manager_id or (p_person = v.person_id and v.shared_at is not null))
$$;

-- R08. Every record of the period, how it was counted, and what is still open.
create or replace function app.evidence_pack(p_person uuid, p_from date, p_to date)
returns jsonb language plpgsql stable security definer set search_path = '' as $$
declare f timestamptz := app.report_cutoff(p_from - 1); z timestamptz := app.report_cutoff(p_to); v_rows jsonb; v jsonb;
begin
  select coalesce(jsonb_agg(to_jsonb(d) - 'person_id' || jsonb_build_object('project', (select ref from public.projects where id = d.project_id)) order by d.carried, d.due_at, d.ref), '[]'::jsonb) into v_rows from app.deliverables(p_person, f, z) d;
  select jsonb_build_object('due', count(*), 'excluded', count(*) filter (where c = 'excluded'), 'unresolved', count(*) filter (where c = 'unresolved'), 'eligible', count(*) filter (where c in ('on_time', 'late', 'missing')), 'on_time', count(*) filter (where c = 'on_time'), 'late', count(*) filter (where c = 'late'), 'missing', count(*) filter (where c = 'missing'),
      'submitted', count(*) filter (where c in ('on_time', 'late')), 'reviewed', count(*) filter (where c in ('on_time', 'late') and r in ('accepted', 'returned')), 'accepted_first', count(*) filter (where c in ('on_time', 'late') and r = 'accepted'), 'waiting_review', count(*) filter (where c in ('on_time', 'late') and r = 'waiting'),
      'blocked_minutes', coalesce(sum((x ->> 'blocked_minutes')::numeric), 0), 'holds_waiting', coalesce(sum((x ->> 'holds_waiting')::int), 0)) into v
    from jsonb_array_elements(v_rows) x, lateral (select x ->> 'class' c, x ->> 'first_review' r) y where not (x ->> 'carried')::boolean;
  v := v || jsonb_build_object('provisional', (v ->> 'unresolved')::int > 0, 'on_time_pct', case when (v ->> 'eligible')::int > 0 then round((v ->> 'on_time')::numeric * 100 / (v ->> 'eligible')::numeric, 2) end, 'first_pass_pct', case when (v ->> 'reviewed')::int > 0 then round((v ->> 'accepted_first')::numeric * 100 / (v ->> 'reviewed')::numeric, 2) end);
  return jsonb_build_object('period_from', p_from, 'period_to', p_to, 'cutoff_at', z, 'totals', v, 'rows', v_rows, 'carried', (select count(*) from jsonb_array_elements(v_rows) x where (x ->> 'carried')::boolean),
    'roles', (select coalesce(jsonb_agg(distinct r.name), '[]'::jsonb) from public.role_assignments a join public.roles r on r.code = a.role_code where a.person_id = p_person and a.valid_from <= z and coalesce(a.valid_until, z) >= f and coalesce(a.revoked_at, z) >= f),
    -- what this person decided for others. It never changes the delivery of those others.
    'decisions', (select jsonb_build_object('count', count(*) filter (where g.decided_by = p_person), 'hours', round(avg(app.working_minutes(null, g.opened_at, g.decided_at)) filter (where g.decided_by = p_person) / 60, 2), 'waiting', count(*) filter (where g.state in ('pending', 'held') and p_person in (select app.gate_candidates(g.id)))) from public.approval_gates g join public.approval_requests q on q.id = g.request_id
        where (g.decided_by = p_person and g.decided_at > f and g.decided_at <= z) or (g.state in ('pending', 'held') and q.state = 'open' and g.opened_at <= z)),
    'reviews_done', (select jsonb_build_object('count', count(*), 'hours', round(avg(app.working_minutes(t.calendar_id, s.submitted_at, s.decided_at)) / 60, 2)) from public.task_submissions s join public.tasks t on t.id = s.task_id where s.decided_by = p_person and s.decided_at > f and s.decided_at <= z));
end $$;

-- What differs between two packs. In normal mode a review or delivery that simply arrived later is no difference.
create or replace function app.pack_changes(a jsonb, b jsonb, p_strict boolean)
returns jsonb language sql immutable set search_path = '' as $$
  select coalesce(jsonb_agg(jsonb_build_object('ref', coalesce(o ->> 'ref', n ->> 'ref'), 'task_id', coalesce(o ->> 'task_id', n ->> 'task_id'), 'was', x.was, 'now', x.now) order by coalesce(o ->> 'ref', n ->> 'ref')), '[]'::jsonb)
    from jsonb_array_elements(a -> 'rows') o full join jsonb_array_elements(b -> 'rows') n on n ->> 'task_id' = o ->> 'task_id',
    lateral (select case when o is not null then jsonb_build_object('class', o -> 'class', 'due_at', o -> 'due_at', 'submitted_at', o -> 'submitted_at', 'first_review', o -> 'first_review', 'blocked_minutes', o -> 'blocked_minutes') end was, case when n is not null then jsonb_build_object('class', n -> 'class', 'due_at', n -> 'due_at', 'submitted_at', n -> 'submitted_at', 'first_review', n -> 'first_review', 'blocked_minutes', n -> 'blocked_minutes') end now) x
   where x.was is distinct from x.now and (p_strict or not (x.was is not null and x.now is not null and x.was -> 'due_at' = x.now -> 'due_at'
     and ((x.was ->> 'class' = 'missing' and x.now ->> 'class' = 'late') or (x.was -> 'class' = x.now -> 'class' and x.was -> 'submitted_at' = x.now -> 'submitted_at' and x.was -> 'blocked_minutes' = x.now -> 'blocked_minutes' and x.was ->> 'first_review' = 'waiting'))))
$$;

create or replace function app.review_edition(p_review uuid, p_actor uuid, p_reason text)
returns int language plpgsql security definer set search_path = '' as $$
declare v public.reviews; o jsonb; n jsonb; d jsonb;
begin
  select * into v from public.reviews where id = p_review for update; n := app.evidence_pack(v.person_id, v.period_from, v.period_to);
  select content into o from public.review_editions where review_id = v.id and edition = v.current_edition;
  if o is not null then d := app.pack_changes(o, n, true); if jsonb_array_length(d) = 0 then return v.current_edition; end if; end if;
  insert into public.review_editions (review_id, edition, content, reason, changes, created_by) values (v.id, v.current_edition + 1, n, p_reason, coalesce(d, '[]'::jsonb), p_actor);
  update public.reviews set current_edition = current_edition + 1 where id = v.id;
  return v.current_edition + 1;
end $$;

create or replace function app.review_lock(p jsonb, p_actor uuid)
returns public.reviews language plpgsql security definer set search_path = '' as $$
declare v public.reviews;
begin
  perform app.require_fields(p, 'review_id'); select * into v from public.reviews where id = app.j_uuid(p, 'review_id') for update;
  if not found or not app.can_read_review(p_actor, v) then perform app.fail('not_found', 'This item is unavailable.'); end if;
  return v;
end $$;

-- ---------------------------------------------------------------------------------------------
-- Before the period: the expected results
-- ---------------------------------------------------------------------------------------------
create or replace function app.op_review_standard(p_actor uuid, p jsonb)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare s public.review_standards; v_person uuid := app.j_uuid(p, 'person_id'); a date := app.j_date(p, 'period_from'); b date := app.j_date(p, 'period_to');
begin
  if not app.person_has_role(p_actor, 'MGT') then perform app.fail('forbidden', 'Management agrees the expected results.'); end if;
  perform app.require_fields(p, 'person_id', 'period_from', 'period_to', 'role_label', 'expectations', 'evidence');
  if v_person = p_actor then perform app.fail('authority_conflict', 'Another manager sets your expected results.'); end if;
  if not app.person_is_active(v_person) then perform app.fail('invalid_input', 'Choose an active employee.'); end if;
  if b < a or b < app.business_date() then perform app.fail('invalid_input', 'The period must end after today.'); end if;
  if exists (select 1 from public.reviews where person_id = v_person and period_from = a and period_to = b) then perform app.fail('invalid_transition', 'A review of this period already exists. Its criteria stay as they are.'); end if;
  update public.review_standards set replaced_at = now() where person_id = v_person and period_from = a and period_to = b and replaced_at is null;
  insert into public.review_standards (ref, person_id, period_from, period_to, role_label, expectations, evidence, context, set_by) values (app.next_ref('review_standard', 'LC-ES', 5), v_person, a, b, btrim(p ->> 'role_label'), btrim(p ->> 'expectations'), btrim(p ->> 'evidence'), app.j_text(p, 'context'), p_actor) returning * into s;
  perform app.notify(v_person, 'action', 'Your expected results are ready to read', s.ref, 'review_standard', s.id, s.ref, 'accept', 'review-standard:' || s.id::text);
  perform app.log_event(p_actor, 'VA25.STANDARD', 'review_standard', s.id, s.ref);
  return jsonb_build_object('standard_id', s.id, 'ref', s.ref, 'warning', case when a < app.business_date() then 'The period already started. The record shows that these results were set later.' end);
end $$;

create or replace function app.op_review_accept_standard(p_actor uuid, p jsonb)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare s public.review_standards;
begin
  perform app.require_fields(p, 'standard_id'); select * into s from public.review_standards where id = app.j_uuid(p, 'standard_id') for update;
  if not found or s.person_id <> p_actor or s.replaced_at is not null then perform app.fail('not_found', 'This item is unavailable.'); end if;
  if s.accepted_at is not null then perform app.fail('invalid_transition', 'You already confirmed this.'); end if;
  update public.review_standards set accepted_at = now(), comment = app.j_text(p, 'comment') where id = s.id; perform app.close_inbox('review_standard', s.id);
  if app.j_text(p, 'comment') is not null then perform app.notify(s.set_by, 'info', 'An employee commented on the expected results', s.ref, 'review_standard', s.id, s.ref, 'comment', 'review-standard-comment:' || s.id::text); end if;
  perform app.log_event(p_actor, 'VA25.STANDARD.READ', 'review_standard', s.id, s.ref);
  return jsonb_build_object('standard_id', s.id);
end $$;

-- ---------------------------------------------------------------------------------------------
-- The review
-- ---------------------------------------------------------------------------------------------
create or replace function app.op_review_prepare(p_actor uuid, p jsonb)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare v public.reviews; v_person uuid := app.j_uuid(p, 'person_id'); v_manager uuid := coalesce(app.j_uuid(p, 'manager_id'), p_actor); a date := app.j_date(p, 'period_from'); b date := app.j_date(p, 'period_to'); s public.review_standards;
begin
  perform app.require_fields(p, 'person_id', 'period_from', 'period_to');
  if not (app.person_has_role(p_actor, 'MGT') or app.person_has_role(p_actor, 'LEAD', null, (select primary_division_id from public.people where id = v_person))) then perform app.fail('forbidden', 'Management or the lead of the division starts a review.'); end if;
  if not app.person_has_role(v_manager, 'MGT') then perform app.fail('invalid_input', 'Choose the manager who will decide this review.'); end if;
  if v_person in (p_actor, v_manager) then perform app.fail('authority_conflict', 'Nobody reviews their own work.'); end if;
  if exists (select 1 from public.people where id = v_person and is_service_account) or not exists (select 1 from public.people where id = v_person) then perform app.fail('invalid_input', 'Choose an employee.'); end if;
  if b < a or now() < app.report_cutoff(b) then perform app.fail('invalid_input', 'The period must be over before its review starts.'); end if;
  if exists (select 1 from public.reviews where person_id = v_person and period_from = a and period_to = b) then perform app.fail('duplicate', 'A review of this period already exists.'); end if;
  select * into s from public.review_standards where person_id = v_person and replaced_at is null and period_from <= a and period_to >= b order by (period_from = a and period_to = b) desc, set_at desc limit 1;
  insert into public.reviews (ref, person_id, manager_id, period_from, period_to, standard_id, is_trial, prepared_by) values (app.next_ref('review', 'LC-RV', 5), v_person, v_manager, a, b, s.id, app.policy_bool('reports.reviews_trial', true), p_actor) returning * into v;
  perform app.review_edition(v.id, p_actor, 'Evidence of the period');
  if v_manager <> p_actor then perform app.notify(v_manager, 'action', 'A review is ready to check', v.ref, 'review', v.id, v.ref, 'manager', 'review-prepared:' || v.id::text); end if;
  perform app.log_event(p_actor, 'VA25.PREPARE', 'review', v.id, v.ref, null, null, 'prepared');
  return jsonb_build_object('review_id', v.id, 'ref', v.ref, 'warning', case when s.id is null then 'No expected results were agreed for this period. The review will say so.' end);
end $$;

create or replace function app.op_review_share(p_actor uuid, p jsonb)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare v public.reviews := app.review_lock(p, p_actor);
begin
  if p_actor <> v.manager_id then perform app.fail('forbidden', 'Only the assigned manager shares this review.'); end if;
  if v.state not in ('prepared', 'reopened') then perform app.fail('invalid_transition', 'This review was already shared.'); end if;
  perform app.review_edition(v.id, p_actor, 'Latest evidence before sharing');
  update public.reviews set state = 'shared', shared_at = coalesce(shared_at, now()), respond_by = app.working_days_on(now(), app.policy_int('reports.review_response_days', 5)), received_at = null, stance = null, response = null, responded_at = null, discussed_at = null, discussion = null, disagreement = null where id = v.id returning * into v;
  perform app.close_inbox('review', v.id); perform app.notify(v.person_id, 'action', 'A review of your work is ready for you to check', v.ref, 'review', v.id, v.ref, 'employee', 'review-shared:' || v.id::text || ':' || v.current_edition::text, v.respond_by);
  perform app.log_event(p_actor, 'VA25.SHARE', 'review', v.id, v.ref, null, null, 'shared', v.current_edition);
  return jsonb_build_object('review_id', v.id);
end $$;

create or replace function app.op_review_open(p_actor uuid, p jsonb)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare v public.reviews := app.review_lock(p, p_actor);
begin
  if p_actor = v.person_id and v.opened_at is null then update public.reviews set opened_at = now() where id = v.id; perform app.log_event(p_actor, 'VA25.OPEN', 'review', v.id, v.ref); end if;
  return jsonb_build_object('review_id', v.id);
end $$;

create or replace function app.op_review_respond(p_actor uuid, p jsonb)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare v public.reviews := app.review_lock(p, p_actor);
begin
  if p_actor <> v.person_id then perform app.fail('forbidden', 'Only the employee answers.'); end if;
  if v.state not in ('shared', 'discussed') then perform app.fail('invalid_transition', 'This review is not open for an answer.'); end if;
  if app.j_text(p, 'stance') is not null and p ->> 'stance' not in ('agree', 'partly', 'disagree') then perform app.fail('invalid_input', 'Choose one of the answers.'); end if;
  if p ->> 'stance' in ('partly', 'disagree') and app.j_text(p, 'response') is null then perform app.fail('missing_fields', 'Describe what you see differently.'); end if;
  update public.reviews set received_at = coalesce(received_at, now()), stance = coalesce(app.j_text(p, 'stance'), stance), response = coalesce(app.j_text(p, 'response'), response), responded_at = case when app.j_text(p, 'stance') is not null or app.j_text(p, 'response') is not null then now() else responded_at end where id = v.id returning * into v;
  perform app.close_inbox('review', v.id, null, p_actor);
  if v.responded_at is not null then perform app.notify(v.manager_id, 'action', 'An employee answered a review', v.ref, 'review', v.id, v.ref, 'manager', 'review-answer:' || v.id::text || ':' || extract(epoch from v.responded_at)::bigint::text); end if;
  perform app.log_event(p_actor, 'VA25.RESPOND', 'review', v.id, v.ref, null, null, null, v.current_edition);
  return jsonb_build_object('review_id', v.id);
end $$;

-- Management may decide the dispute if it had no part in the disputed action. Otherwise it names somebody else.
create or replace function app.challenge_conflict(p_person uuid, p_task uuid, p_employee uuid)
returns boolean language sql stable security definer set search_path = '' as $$
  select p_person = p_employee or exists (select 1 from public.tasks t where t.id = p_task and p_person in (t.owner_id, t.reviewer_id, t.assigner_id, t.creator_id)) or exists (select 1 from public.task_submissions s where s.task_id = p_task and p_person in (s.submitted_by, s.decided_by))
$$;

create or replace function app.op_review_challenge(p_actor uuid, p jsonb)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare v public.reviews := app.review_lock(p, p_actor); g public.review_challenges; v_task uuid := app.j_uuid(p, 'task_id'); r jsonb; v_who uuid;
begin
  if p_actor <> v.person_id then perform app.fail('forbidden', 'Only the employee challenges a record of their review.'); end if;
  if v.state not in ('shared', 'discussed', 'finalized') then perform app.fail('invalid_transition', 'This review cannot be challenged now.'); end if;
  perform app.require_fields(p, 'explanation');
  if v_task is not null then
    select x into r from public.review_editions e, jsonb_array_elements(e.content -> 'rows') x where e.review_id = v.id and e.edition = v.current_edition and (x ->> 'task_id')::uuid = v_task;
    if r is null then perform app.fail('invalid_input', 'Choose a record from this review.'); end if;
    if exists (select 1 from public.review_challenges where review_id = v.id and task_id = v_task and state = 'open') then perform app.fail('duplicate', 'This record is already challenged.'); end if;
  elsif app.j_text(p, 'subject') is null then perform app.fail('missing_fields', 'Name the record or the point you challenge.'); end if;
  if app.j_uuid(p, 'document_id') is not null and not app.person_can_read_document(p_actor, app.j_uuid(p, 'document_id')) then perform app.fail('not_found', 'This document is unavailable.'); end if;
  select x into v_who from app.people_with_role('MGT') x where not app.challenge_conflict(x, v_task, v.person_id) order by (x = v.manager_id), x limit 1;
  insert into public.review_challenges (ref, review_id, edition, task_id, subject, explanation, document_id, raised_by, reviewer_id, due_at)
  values (app.next_ref('review_challenge', 'LC-CH', 5), v.id, v.current_edition, v_task, coalesce(r ->> 'ref' || ' ' || (r ->> 'title'), app.j_text(p, 'subject')), btrim(p ->> 'explanation'), app.j_uuid(p, 'document_id'), p_actor, v_who, app.working_days_on(now(), app.policy_int('reports.check_response_days', 3))) returning * into g;
  if v_who is null then perform app.raise_exception_case('review_dispute', 'review_challenge', g.id, g.ref, null, 'A disputed review has no independent reviewer.', 'Name an independent reviewer for ' || g.ref || '.', 'review-dispute:' || g.id::text);
  else perform app.notify(v_who, 'action', 'A disputed record needs an independent decision', g.ref, 'review_challenge', g.id, g.ref, 'decide', 'review-challenge:' || g.id::text, g.due_at); end if;
  if v_who is distinct from v.manager_id then perform app.notify(v.manager_id, 'info', 'A record in a review was challenged', v.ref, 'review', v.id, v.ref, 'challenged', 'review-challenged:' || g.id::text); end if;
  perform app.log_event(p_actor, 'VA25.CHALLENGE', 'review', v.id, v.ref, null, null, null, v.current_edition, null, jsonb_build_object('challenge', g.ref));
  return jsonb_build_object('challenge_id', g.id, 'ref', g.ref);
end $$;

create or replace function app.op_review_assign_reviewer(p_actor uuid, p jsonb)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare g public.review_challenges; v public.reviews; w uuid := app.j_uuid(p, 'reviewer_id');
begin
  perform app.require_fields(p, 'challenge_id', 'reviewer_id', 'reason');
  if not app.person_has_role(p_actor, 'MGT') then perform app.fail('forbidden', 'Management names the independent reviewer.'); end if;
  select * into g from public.review_challenges where id = app.j_uuid(p, 'challenge_id') for update; if not found or g.state <> 'open' then perform app.fail('not_found', 'This item is unavailable.'); end if;
  select * into v from public.reviews where id = g.review_id; if p_actor = v.person_id then perform app.fail('authority_conflict', 'You cannot choose who decides your own dispute.'); end if;
  if not app.person_is_active(w) or app.challenge_conflict(w, g.task_id, v.person_id) then perform app.fail('authority_conflict', 'Choose somebody who had no part in the disputed work.'); end if;
  update public.review_challenges set reviewer_id = w where id = g.id; perform app.close_inbox('review_challenge', g.id); perform app.resolve_exception_case('review-dispute:' || g.id::text, p_actor, 'An independent reviewer was named.');
  perform app.notify(w, 'action', 'A disputed record needs an independent decision', g.ref, 'review_challenge', g.id, g.ref, 'decide', 'review-challenge:' || g.id::text || ':' || w::text, g.due_at);
  perform app.log_event(p_actor, 'VA25.REVIEWER', 'review', v.id, v.ref, null, null, null, null, p ->> 'reason', jsonb_build_object('challenge', g.ref));
  return jsonb_build_object('challenge_id', g.id);
end $$;

create or replace function app.op_review_decide_challenge(p_actor uuid, p jsonb)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare g public.review_challenges; v public.reviews; v_no int; v_effect text := coalesce(app.j_text(p, 'effect'), 'none');
begin
  perform app.require_fields(p, 'challenge_id', 'outcome', 'note');
  select * into g from public.review_challenges where id = app.j_uuid(p, 'challenge_id') for update; if not found or g.reviewer_id is distinct from p_actor then perform app.fail('not_found', 'This item is unavailable.'); end if;
  if g.state <> 'open' then perform app.fail('invalid_transition', 'This challenge was already decided.'); end if;
  select * into v from public.reviews where id = g.review_id for update; if app.challenge_conflict(p_actor, g.task_id, v.person_id) then perform app.fail('authority_conflict', 'You took part in the disputed work. Management names another reviewer.'); end if;
  if p ->> 'outcome' not in ('upheld', 'partly', 'declined') or v_effect not in ('none', 'exclude') then perform app.fail('invalid_input', 'Choose one of the outcomes.'); end if;
  if v_effect = 'exclude' and (g.task_id is null or p ->> 'outcome' = 'declined') then perform app.fail('invalid_input', 'Only an upheld challenge about one record takes that record out of the count.'); end if;
  update public.review_challenges set state = p ->> 'outcome', effect = v_effect, decision_note = btrim(p ->> 'note'), source_ref = app.j_text(p, 'source_ref'), decided_by = p_actor, decided_at = now() where id = g.id;
  v_no := app.review_edition(v.id, p_actor, 'Challenge ' || g.ref || ' was decided');
  perform app.close_inbox('review_challenge', g.id);
  if p ->> 'outcome' <> 'declined' and v.state = 'finalized' then update public.reviews set recheck_at = now(), recheck_reason = jsonb_build_array(jsonb_build_object('ref', g.ref, 'now', jsonb_build_object('note', 'A challenge was upheld after the conclusion'))) where id = v.id; perform app.notify(v.manager_id, 'action', 'A finished review needs a second look', v.ref, 'review', v.id, v.ref, 'recheck', 'review-recheck:' || v.id::text || ':' || v_no::text); end if;
  perform app.notify(v.person_id, 'info', 'Your challenge was decided', v.ref, 'review', v.id, v.ref, 'outcome', 'review-challenge-done:' || g.id::text); if p_actor <> v.manager_id then perform app.notify(v.manager_id, 'action', 'A challenge in a review was decided', v.ref, 'review', v.id, v.ref, 'manager', 'review-challenge-manager:' || g.id::text); end if;
  perform app.log_event(p_actor, 'VA25.DECIDE', 'review', v.id, v.ref, null, null, p ->> 'outcome', v_no, null, jsonb_build_object('challenge', g.ref));
  return jsonb_build_object('challenge_id', g.id, 'edition', v_no);
end $$;

create or replace function app.op_review_refresh(p_actor uuid, p jsonb)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare v public.reviews := app.review_lock(p, p_actor); v_no int;
begin
  if p_actor <> v.manager_id then perform app.fail('forbidden', 'Only the assigned manager updates the evidence.'); end if;
  if v.state = 'finalized' then perform app.fail('invalid_transition', 'Reopen the review first. The earlier conclusion stays on record.'); end if;
  v_no := app.review_edition(v.id, p_actor, coalesce(app.j_text(p, 'reason'), 'The records changed'));
  if v_no > v.current_edition and v.shared_at is not null then perform app.notify(v.person_id, 'action', 'The evidence in your review changed', v.ref, 'review', v.id, v.ref, 'employee', 'review-changed:' || v.id::text || ':' || v_no::text); end if;
  if v_no > v.current_edition then perform app.log_event(p_actor, 'VA25.REFRESH', 'review', v.id, v.ref, null, null, null, v_no); end if;
  return jsonb_build_object('review_id', v.id, 'edition', v_no, 'warning', case when v_no = v.current_edition then 'Nothing changed since the last edition.' end);
end $$;

create or replace function app.op_review_discuss(p_actor uuid, p jsonb)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare v public.reviews := app.review_lock(p, p_actor);
begin
  if p_actor <> v.manager_id then perform app.fail('forbidden', 'The assigned manager records the discussion.'); end if;
  if v.state not in ('shared', 'discussed') then perform app.fail('invalid_transition', 'Share the review before the discussion.'); end if;
  perform app.require_fields(p, 'discussion');
  if v.responded_at is null and now() < v.respond_by and not app.j_bool(p, 'employee_present', false) then perform app.fail('policy_hold', 'The employee still has time to answer. Confirm that the discussion took place together.'); end if;
  if v.stance in ('partly', 'disagree') and app.j_text(p, 'disagreement') is null then perform app.fail('missing_fields', 'The employee disagrees. Record what stays disputed, in their sense.'); end if;
  update public.reviews set state = 'discussed', discussed_at = now(), discussion = btrim(p ->> 'discussion'), disagreement = app.j_text(p, 'disagreement') where id = v.id;
  perform app.notify(v.person_id, 'info', 'The discussion of your review was recorded', v.ref, 'review', v.id, v.ref, 'discussed', 'review-discussed:' || v.id::text || ':' || extract(epoch from now())::bigint::text);
  perform app.log_event(p_actor, 'VA25.DISCUSS', 'review', v.id, v.ref, null, v.state, 'discussed', v.current_edition);
  return jsonb_build_object('review_id', v.id);
end $$;

create or replace function app.op_review_finalize(p_actor uuid, p jsonb)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare v public.reviews := app.review_lock(p, p_actor); e jsonb; c jsonb := coalesce(p -> 'commitments', '[]'::jsonb); x jsonb; v_out jsonb := '[]'::jsonb; v_no int; v_next date := app.j_date(p, 'next_review_on'); v_mgt boolean := false; v_emp boolean := false; w uuid;
begin
  if p_actor <> v.manager_id or not app.person_has_role(p_actor, 'MGT') then perform app.fail('forbidden', 'Only the assigned manager concludes this review.'); end if;
  if v.state <> 'discussed' then perform app.fail('invalid_transition', 'Record the discussion first.'); end if;
  perform app.require_fields(p, 'achieved', 'gaps', 'dependencies', 'support', 'next_objective', 'next_review_on');
  if exists (select 1 from public.review_challenges where review_id = v.id and state = 'open') then perform app.fail('policy_hold', 'A challenge is still open. The conclusion waits for its decision.'); end if;
  select content into e from public.review_editions where review_id = v.id and edition = v.current_edition;
  if jsonb_array_length(app.pack_changes(e, app.evidence_pack(v.person_id, v.period_from, v.period_to), true)) > 0 then perform app.fail('stale_version', 'The records changed since this edition. Update the evidence and show it to the employee first.'); end if;
  if (e -> 'totals' ->> 'unresolved')::int > 0 then perform app.fail('policy_hold', 'The ownership of a record is still disputed. Settle it first.'); end if;
  if v_next <= app.business_date() then perform app.fail('invalid_input', 'The next review must be in the future.'); end if;
  if jsonb_typeof(c) <> 'array' then perform app.fail('invalid_input', 'The commitments are not readable.'); end if;
  for x in select value from jsonb_array_elements(c) loop
    w := app.j_uuid(x, 'person_id');
    if w is null or app.j_text(x, 'what') is null or app.j_date(x, 'due_on') is null then perform app.fail('missing_fields', 'Every commitment needs a person, an action and a date.'); end if;
    if not app.person_is_active(w) then perform app.fail('invalid_input', 'Choose active people for the commitments.'); end if;
    if w = v.person_id then v_emp := true; else v_mgt := true; end if;
    v_out := v_out || jsonb_build_array(jsonb_build_object('person_id', w, 'person', app.person_name(w), 'what', app.j_text(x, 'what'), 'due_on', app.j_date(x, 'due_on')));
  end loop;
  if not (v_emp and v_mgt) then perform app.fail('missing_fields', 'Record at least one commitment of the employee and one of management.'); end if;
  select coalesce(max(no), 0) + 1 into v_no from public.review_conclusions where review_id = v.id;
  insert into public.review_conclusions (review_id, no, edition, achieved, gaps, dependencies, support, next_objective, commitments, next_review_on, is_trial, decided_by)
  values (v.id, v_no, v.current_edition, btrim(p ->> 'achieved'), btrim(p ->> 'gaps'), btrim(p ->> 'dependencies'), btrim(p ->> 'support'), btrim(p ->> 'next_objective'), v_out, v_next, v.is_trial, p_actor);
  update public.reviews set state = 'finalized', finalized_at = now(), next_review_on = v_next, recheck_at = null, recheck_reason = null where id = v.id;
  perform app.close_inbox('review', v.id); perform app.notify(v.person_id, 'info', 'Your review is finished', v.ref, 'review', v.id, v.ref, 'finished', 'review-finished:' || v.id::text || ':' || v_no::text);
  perform app.log_event(p_actor, 'VA25.FINALIZE', 'review', v.id, v.ref, null, 'discussed', 'finalized', v.current_edition);
  return jsonb_build_object('review_id', v.id);
end $$;

create or replace function app.op_review_reopen(p_actor uuid, p jsonb)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare v public.reviews := app.review_lock(p, p_actor);
begin
  perform app.require_fields(p, 'reason'); if p_actor <> v.manager_id then perform app.fail('forbidden', 'Only the assigned manager reopens this review.'); end if;
  if v.state <> 'finalized' then perform app.fail('invalid_transition', 'Only a finished review can be reopened.'); end if;
  update public.reviews set state = 'reopened', finalized_at = null, recheck_at = null, recheck_reason = null where id = v.id;
  perform app.review_edition(v.id, p_actor, 'Reopened: ' || btrim(p ->> 'reason')); perform app.close_inbox('review', v.id);
  perform app.notify(v.person_id, 'info', 'Your review was reopened', v.ref, 'review', v.id, v.ref, 'reopened', 'review-reopened:' || v.id::text || ':' || extract(epoch from now())::bigint::text);
  perform app.log_event(p_actor, 'VA25.REOPEN', 'review', v.id, v.ref, null, 'finalized', 'reopened', v.current_edition);
  return jsonb_build_object('review_id', v.id);
end $$;

create or replace function app.op_review_keep(p_actor uuid, p jsonb)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare v public.reviews := app.review_lock(p, p_actor);
begin
  perform app.require_fields(p, 'reason'); if p_actor <> v.manager_id or v.recheck_at is null then perform app.fail('invalid_transition', 'There is nothing to look at again.'); end if;
  -- the changed evidence is kept as an edition, so the same change is not raised twice
  perform app.review_edition(v.id, p_actor, 'Checked, the conclusion stays: ' || btrim(p ->> 'reason')); update public.reviews set recheck_at = null, recheck_reason = null where id = v.id; perform app.close_inbox('review', v.id);
  perform app.notify(v.person_id, 'info', 'Management checked your finished review again', v.ref, 'review', v.id, v.ref, 'kept', 'review-kept:' || v.id::text || ':' || extract(epoch from now())::bigint::text);
  perform app.log_event(p_actor, 'VA25.KEEP', 'review', v.id, v.ref, null, null, null, v.current_edition);
  return jsonb_build_object('review_id', v.id);
end $$;

create or replace function app.op_review_set_manager(p_actor uuid, p jsonb)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare v public.reviews; w uuid := app.j_uuid(p, 'manager_id');
begin
  perform app.require_fields(p, 'review_id', 'manager_id', 'reason'); select * into v from public.reviews where id = app.j_uuid(p, 'review_id') for update;
  if not found or p_actor = v.person_id or not app.person_has_role(p_actor, 'MGT') then perform app.fail('not_found', 'This item is unavailable.'); end if;
  -- the assigned manager hands it over. If that manager has left, another manager takes the decision.
  if p_actor <> v.manager_id and app.person_has_role(v.manager_id, 'MGT') then perform app.fail('forbidden', 'The assigned manager hands this review over.'); end if;
  if w = v.person_id or not app.person_has_role(w, 'MGT') then perform app.fail('invalid_input', 'Choose another manager.'); end if;
  update public.reviews set manager_id = w where id = v.id; perform app.close_inbox('review', v.id, null, v.manager_id);
  perform app.notify(w, 'action', 'A review was handed to you', v.ref, 'review', v.id, v.ref, 'manager', 'review-manager:' || v.id::text || ':' || w::text); perform app.notify(v.person_id, 'info', 'Your review has another manager', v.ref, 'review', v.id, v.ref, 'manager-changed', 'review-manager-changed:' || v.id::text || ':' || w::text);
  perform app.log_event(p_actor, 'VA25.MANAGER', 'review', v.id, v.ref, null, null, null, null, p ->> 'reason', jsonb_build_object('from', v.manager_id, 'to', w));
  return jsonb_build_object('review_id', v.id);
end $$;

-- Response times, late decisions, and conclusions whose evidence changed (RT24)
create or replace function app.review_watch()
returns void language plpgsql security definer set search_path = '' as $$
declare v public.reviews; g public.review_challenges; k public.report_corrections; e jsonb; d jsonb;
begin
  for v in select * from public.reviews where state = 'shared' and respond_by < now() and responded_at is null loop
    perform app.notify(v.person_id, 'reminder', 'Your answer to a review is due', v.ref, 'review', v.id, v.ref, 'employee', 'review-late:' || v.id::text || ':' || v.current_edition::text);
    perform app.notify(v.manager_id, 'reminder', 'An employee has not answered a review', v.ref, 'review', v.id, v.ref, 'manager', 'review-late-manager:' || v.id::text || ':' || v.current_edition::text);
  end loop;
  for g in select * from public.review_challenges where state = 'open' and due_at < now() and reviewer_id is not null loop perform app.raise_exception_case('review_dispute', 'review_challenge', g.id, g.ref, null, 'The decision on a disputed review is late.', 'Remind the reviewer or name another one.', 'review-dispute:' || g.id::text); end loop;
  for k in select * from public.report_corrections where state = 'open' and due_at < now() and reviewer_id is not null loop perform app.raise_exception_case('report_dispute', 'report_correction', k.id, k.ref, null, 'The decision on a report correction is late.', 'Remind the reviewer or name another one.', 'report-dispute:' || k.id::text); end loop;
  for v in select * from public.reviews where state = 'finalized' and recheck_at is null and finalized_at > now() - interval '1 year' loop
    select content into e from public.review_editions where review_id = v.id and edition = v.current_edition;
    d := app.pack_changes(e, app.evidence_pack(v.person_id, v.period_from, v.period_to), false);
    if jsonb_array_length(d) > 0 then
      update public.reviews set recheck_at = now(), recheck_reason = d where id = v.id;
      perform app.notify(v.manager_id, 'action', 'A finished review needs a second look', v.ref, 'review', v.id, v.ref, 'recheck', 'review-recheck:' || v.id::text || ':' || extract(epoch from now())::bigint::text);
      perform app.log_event(app.bot_id(), 'VA25.RECHECK', 'review', v.id, v.ref, null, null, null, v.current_edition);
    end if;
  end loop;
end $$;
