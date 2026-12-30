-- 0044 Volume 16, part 3: readiness, the decision of both managers, start, stop, follow-up, and what the screens read
--
-- Rules carried here
--   * Readiness is worked out from the records each time. A percentage or a target date never overrides an open point.
--   * Go needs both managers, no open point, and the exact evidence they looked at. One hold is a hold.
--   * Authority moves only for the named processes, at the start and not before.
--   * After a stop the named continuity register controls. The platform keeps what it has, nothing is overwritten.

-- The people who answer for a release or a part of it.
create or replace function app.ro_team(p_person uuid, p_release uuid)
returns boolean language sql stable security definer set search_path = '' as $$
  select app.person_has_role(p_person, 'MGT') or app.person_has_role(p_person, 'IT') or app.person_has_role(p_person, 'AUD')
    or exists (select 1 from public.ro_releases r where r.id = p_release and p_person in (r.coordinator_id, r.backup_id, r.support_id, r.support_backup_id, r.stopper_id, r.continuity_id))
    or exists (select 1 from public.ro_processes x where x.release_id = p_release and x.removed_at is null and p_person in (x.owner_id, x.backup_id))
    or exists (select 1 from public.ro_items i where i.release_id = p_release and p_person in (i.owner_id, i.checker_id))
    or exists (select 1 from public.ro_loads l where l.release_id = p_release and p_person in (l.owner_id, l.reviewer_id, l.custodian_id, l.created_by))
$$;
-- Testers, trainees and people who reported something also open the release. They see its state and their own part.
create or replace function app.ro_reads(p_person uuid, p_release uuid)
returns boolean language sql stable security definer set search_path = '' as $$
  select app.ro_team(p_person, p_release)
    or exists (select 1 from public.ro_runs u where u.release_id = p_release and p_person in (u.tester_id, u.reviewer_id))
    or exists (select 1 from public.ro_defects d where d.release_id = p_release and p_person in (d.owner_id, d.verifier_id, d.reported_by))
    or exists (select 1 from public.ro_trainees t where t.release_id = p_release and t.removed_at is null and t.person_id = p_person)
    or exists (select 1 from public.ro_days y where y.release_id = p_release and y.owner_id = p_person)
    or exists (select 1 from public.ro_recoveries c where c.release_id = p_release and p_person in (c.recorded_by, c.confirmer_id))
    or exists (select 1 from public.ro_stops s where s.release_id = p_release and s.recovery_id = p_person)
$$;
create or replace function app.ro_reads_defect(p_person uuid, d public.ro_defects)
returns boolean language sql stable security definer set search_path = '' as $$
  select app.ro_team(p_person, d.release_id) or coalesce(p_person in (d.owner_id, d.verifier_id, d.reported_by), false)
$$;

-- Where a test stands on the present revision.
create or replace function app.ro_test(p_item uuid, p_revision int)
returns text language sql stable security definer set search_path = '' as $$
  select coalesce((select case when u.revision <> p_revision then 'old' when u.review = 'open' then 'review' when u.review = 'returned' then 'returned' when u.outcome = 'pass' then 'passed' else u.outcome end
    from public.ro_runs u where u.item_id = p_item order by u.attempt desc limit 1), 'none')
$$;

-- The trial: consecutive working days up to the last recorded one, without an open difference.
create or replace function app.ro_trial(p_release uuid)
returns jsonb language plpgsql stable security definer set search_path = '' as $$
declare v_last date; d date; n int := 0; g int := 0; v_off int; v_open int; v_shows text[];
begin
  select max(on_date) into v_last from public.ro_days where release_id = p_release and app.is_working_day(on_date); d := v_last;
  while d is not null and g < 400 loop
    if app.is_working_day(d) then exit when not exists (select 1 from public.ro_days where release_id = p_release and on_date = d and (difference is null or resolved_at is not null)); n := n + 1; end if;
    d := d - 1; g := g + 1; end loop;
  select count(*) filter (where not app.is_working_day(on_date)), count(*) filter (where difference is not null and resolved_at is null) into v_off, v_open from public.ro_days where release_id = p_release;
  select coalesce(array_agg(distinct s), '{}') into v_shows from public.ro_days y, unnest(y.shows) s where y.release_id = p_release and (y.difference is null or y.resolved_at is not null);
  return jsonb_build_object('days', n, 'need', app.policy_int('rollout.trial_days', 5), 'off_days', v_off, 'open', v_open, 'shows', to_jsonb(v_shows));
end $$;

create or replace function app.ro_blocks(r public.ro_releases)
returns jsonb language plpgsql stable security definer set search_path = '' as $$
declare v jsonb := '{}'::jsonb; g record; b text[]; t jsonb := app.ro_trial(r.id); n int; x record; v_date timestamptz := app.ro_latest(r); c public.ro_recoveries;
  v_list text; v_included int; v_hard timestamptz := app.ro_deadline(r);
begin
  select count(*) into v_included from public.ro_processes where release_id = r.id and removed_at is null and included;
  for g in select i.*, k.kind from public.ro_items i join public.ro_catalogue k on k.code = i.code where i.release_id = r.id and k.kind = 'gate' order by i.code loop
    b := '{}';
    case g.code
      when 'G01' then
        if v_included = 0 then b := b || 'No process is named yet.'::text; end if;
        for x in select name from public.ro_processes where release_id = r.id and removed_at is null and not included and agreed_by is null order by name loop b := b || (x.name || ' is left out without the agreement of a manager.'); end loop;
        if r.starts_at is null then b := b || 'The start time is not set.'::text; end if;
        if r.restrictions is null then b := b || 'Known restrictions are not written down. Write "None" if there are none.'::text; end if;
        if r.stop_conditions is null then b := b || 'It is not written down what stops the release.'::text; end if;
      when 'G02' then
        for x in select name, app.person_is_active(owner_id) o, app.person_is_active(backup_id) k from public.ro_processes where release_id = r.id and removed_at is null and included order by name loop
          if not coalesce(x.o, false) then b := b || (x.name || ' has no active owner.'); end if; if not coalesce(x.k, false) then b := b || (x.name || ' has no active backup.'); end if; end loop;
        if not app.person_is_active(r.coordinator_id) or not app.person_is_active(r.backup_id) then b := b || 'The coordinator or the backup is not active.'::text; end if;
        select count(*) into n from app.people_with_role('MGT'); if n < 2 then b := b || 'Two active managers are needed.'::text; end if;
      when 'G03' then
        for x in select i.code, k.title, i.included, i.agreed_by, (select status from public.policy_settings where key = 'decision.BASE.' || i.code) s from public.ro_items i join public.ro_catalogue k on k.code = i.code where i.release_id = r.id and k.kind = 'policy' order by i.code loop
          if x.included and coalesce(x.s, 'open') <> 'confirmed' then b := b || (x.title || ' is not decided.'); elsif not x.included and x.agreed_by is null then b := b || (x.title || ' is left out without the agreement of a manager.'); end if; end loop;
      when 'G04' then
        for x in select i.id, k.title, i.included, i.agreed_by, i.state from public.ro_items i join public.ro_catalogue k on k.code = i.code where i.release_id = r.id and k.kind = 'batch' order by i.code loop
          if not x.included then if x.agreed_by is null then b := b || (x.title || ' is left out without the agreement of a manager.'); end if;
          elsif exists (select 1 from public.ro_loads where item_id = x.id and state in ('staging', 'signed')) then b := b || (x.title || ': an import is not finished.');
          elsif x.state <> 'checked' then b := b || (x.title || ': the sources are not confirmed.'); end if; end loop;
      when 'G06', 'G07' then
        for x in select i.code, k.title, i.included, i.agreed_by, app.ro_test(i.id, r.revision) s from public.ro_items i join public.ro_catalogue k on k.code = i.code where i.release_id = r.id and k.kind = case g.code when 'G06' then 'test' else 'exercise' end order by i.code loop
          if not x.included then if x.agreed_by is null then b := b || (x.title || ' is left out without the agreement of a manager.'); end if;
          elsif x.s <> 'passed' then b := b || (x.title || case x.s when 'none' then ' was not run.' when 'old' then ' was run on an earlier revision only.' when 'review' then ' waits for its review.' when 'returned' then ' came back from the review.' when 'fail' then ' failed.' else ' could not run.' end); end if; end loop;
      when 'G08' then
        for x in select * from public.ro_defects where release_id = r.id and state in ('open', 'fixed') order by severity, ref loop
          b := b || (x.ref || ' ' || x.title || case when x.state = 'fixed' then ' is not tested again.' when x.severity in ('S1', 'S2') then ' is open.' else ' has no decision.' end); end loop;
        for x in select ref, title from public.ro_defects where release_id = r.id and state = 'accepted' and accepted_until < app.business_date() loop b := b || (x.ref || ' ' || x.title || ': the accepted time is over.'); end loop;
      when 'G09' then
        if not exists (select 1 from public.ro_trainees where release_id = r.id and removed_at is null) then b := b || 'Nobody is listed for training.'::text; end if;
        for x in select e.id, app.person_name(e.person_id) who, coalesce((select z.passed from public.ro_training z where z.trainee_id = e.id order by z.id desc limit 1), false) ok from public.ro_trainees e where e.release_id = r.id and e.removed_at is null order by 2 loop if not x.ok then b := b || (x.who || ' has not passed an exercise.'); end if; end loop;
        for x in select part, bool_or(is_backup) k, bool_or(not is_backup) m from public.ro_trainees where release_id = r.id and removed_at is null group by part having not (bool_or(is_backup) and bool_or(not is_backup)) order by part loop
          b := b || ('Work of ' || case x.part when 'employee' then 'employees' when 'manager' then 'managers' when 'engineer' then 'engineers' when 'accountant' then 'the accountant' when 'processor' then 'the processor' when 'store' then 'the store' else 'support' end || case when x.k then ' has only a backup.' else ' has no backup.' end); end loop;
        if exists (select 1 from public.ro_processes z where z.release_id = r.id and z.removed_at is null and z.included and (not exists (select 1 from public.ro_trainees e where e.release_id = r.id and e.removed_at is null and e.person_id = z.owner_id) or not exists (select 1 from public.ro_trainees e where e.release_id = r.id and e.removed_at is null and e.person_id = z.backup_id))) then b := b || 'An owner or backup of a process is not on the training list.'::text; end if;
      when 'G10' then
        if (t ->> 'days')::int < (t ->> 'need')::int then b := b || ('Compared working days in a row: ' || (t ->> 'days') || ' of ' || (t ->> 'need') || '.'); end if;
        if (t ->> 'off_days')::int = 0 then b := b || 'No nonworking day was compared.'::text; end if;
        if (t ->> 'open')::int > 0 then b := b || ('Differences without an explanation: ' || (t ->> 'open') || '.'); end if;
        if not t -> 'shows' ? 'without_ai' then b := b || 'One correct cycle without AI is not shown.'::text; end if; if not t -> 'shows' ? 'phone' then b := b || 'One interrupted phone submission is not shown.'::text; end if; if not t -> 'shows' ? 'handover' then b := b || 'One handover to another owner is not shown.'::text; end if;
      when 'G11' then
        select * into c from public.ro_recoveries where release_id = r.id and state = 'confirmed' order by confirmed_at desc limit 1;
        if c.id is null then b := b || 'No recovery rehearsal is confirmed.'::text; else
          n := ceil(extract(epoch from c.incident_at - c.point_at) / 60)::int; if n > app.policy_int('rollout.loss_minutes', 15) then b := b || ('The rehearsal lost ' || n || ' minutes of work. The limit is ' || app.policy_int('rollout.loss_minutes', 15) || '.'); end if;
          n := ceil(extract(epoch from c.restored_at - c.incident_at) / 60)::int; if n > app.policy_int('rollout.recovery_minutes', 240) then b := b || ('The recovery took ' || n || ' minutes. The limit is ' || app.policy_int('rollout.recovery_minutes', 240) || '.'); end if; end if;
      when 'G12' then
        for x in select k.title from public.ro_items i join public.ro_catalogue k on k.code = i.code where i.release_id = r.id and i.code between 'CT01' and 'CT06' and (i.state <> 'checked' or i.done_revision <> r.revision) order by i.code loop b := b || (x.title || ' is not done and checked.'); end loop;
        select count(*) into n from public.ro_log where release_id = r.id and settled_at is null; if n > 0 then b := b || ('Entries of the continuity log that are not settled: ' || n || '.'); end if;
        if v_date is null then b := b || 'The latest safe time for the decision is not known. It needs the dates and a confirmed recovery rehearsal.'::text; elsif r.state in ('preparing', 'deciding', 'hold') and (v_hard < now() or (v_date < now() and not exists (select 1 from public.ro_decisions where release_id = r.id and outcome is null and opened_at <= v_date))) then b := b || 'The latest safe time for the decision has passed. Plan a new window.'::text; end if;
        if r.starts_at > v_hard then b := b || 'If the start fails, the earlier way of working cannot run again in time. Change the dates.'::text; end if;
      when 'G13' then
        if not coalesce(app.person_is_active(r.support_id), false) or not coalesce(app.person_is_active(r.support_backup_id), false) then b := b || 'Two active support people are not named.'::text; end if;
        if not coalesce(app.person_is_active(r.stopper_id), false) or not coalesce(app.person_is_active(r.continuity_id), false) then b := b || 'The person who may stop the release or the keeper of the log is not named.'::text; end if;
        if r.monitoring is null or r.next_review_at is null then b := b || 'Monitoring or the next review is not set.'::text; end if;
      else null; end case;
    if g.state <> 'checked' or g.done_revision <> r.revision then b := b || case g.state when 'done' then case when g.done_revision = r.revision then 'The evidence waits for its check.' else 'The evidence is from an earlier revision.' end when 'returned' then 'The evidence came back.' when 'checked' then 'The check is from an earlier revision.' else 'No evidence is recorded for this control.' end; end if;
    v := v || jsonb_build_object(g.code, to_jsonb(b));
  end loop;
  return v;
end $$;
create or replace function app.ro_open_points(b jsonb)
returns int language sql immutable set search_path = '' as $$ select coalesce(sum(jsonb_array_length(value)), 0)::int from jsonb_each(b) $$;

-- What the managers decide on. The same records always give the same text.
create or replace function app.ro_snapshot(r public.ro_releases)
returns jsonb language sql stable security definer set search_path = '' as $$
  select jsonb_build_object(
    'release', to_jsonb(r) - array['state', 'updated_at', 'live_at', 'closed_at', 'close_note'],
    'processes', (select coalesce(jsonb_agg(to_jsonb(x) - 'release_id' order by lower(x.name)), '[]'::jsonb) from public.ro_processes x where x.release_id = r.id and x.removed_at is null),
    'checks', (select jsonb_agg(jsonb_build_object('code', i.code, 'title', k.title, 'included', i.included, 'reason', i.reason, 'route', i.route, 'agreed_by', app.person_name(i.agreed_by), 'state', i.state, 'evidence', i.evidence, 'document_id', i.document_id, 'done_by', app.person_name(i.done_by), 'done_at', i.done_at, 'done_revision', i.done_revision, 'checked_by', case when i.state = 'checked' then app.person_name(i.checker_id) end, 'checked_at', i.checked_at,
        'result', case when k.kind in ('test', 'exercise') then (select jsonb_build_object('attempt', u.attempt, 'revision', u.revision, 'build', u.build, 'outcome', u.outcome, 'review', u.review, 'tester', app.person_name(u.tester_id), 'reviewer', app.person_name(u.reviewer_id), 'evidence', u.evidence) from public.ro_runs u where u.item_id = i.id order by u.attempt desc limit 1) end) order by i.code) from public.ro_items i join public.ro_catalogue k on k.code = i.code where i.release_id = r.id and i.code <> 'CT07'),
    'policies', (select jsonb_agg(jsonb_build_object('key', key, 'status', status, 'version', version) order by key) from public.policy_settings where key like 'decision.BASE.%'),
    'imports', (select coalesce(jsonb_agg(jsonb_build_object('ref', l.ref, 'state', l.state, 'rows', app.ro_counts(l.id), 'mark', l.mark, 'signed_by', case when l.signed_at is not null then app.person_name(l.reviewer_id) end, 'signed_at', l.signed_at) order by l.ref), '[]'::jsonb) from public.ro_loads l where l.release_id = r.id),
    'problems', (select coalesce(jsonb_agg(jsonb_build_object('ref', d.ref, 'title', d.title, 'severity', d.severity, 'state', d.state, 'owner', app.person_name(d.owner_id), 'workaround', d.workaround, 'until', d.accepted_until) order by d.ref), '[]'::jsonb) from public.ro_defects d where d.release_id = r.id),
    'training', (select coalesce(jsonb_agg(jsonb_build_object('person', app.person_name(e.person_id), 'part', e.part, 'backup', e.is_backup, 'passed', (select z.passed from public.ro_training z where z.trainee_id = e.id order by z.id desc limit 1)) order by e.id), '[]'::jsonb) from public.ro_trainees e where e.release_id = r.id and e.removed_at is null),
    'trial', app.ro_trial(r.id),
    'recoveries', (select coalesce(jsonb_agg(jsonb_build_object('incident_at', c.incident_at, 'point_at', c.point_at, 'restored_at', c.restored_at, 'fallback_minutes', c.fallback_minutes, 'state', c.state) order by c.recorded_at, c.id), '[]'::jsonb) from public.ro_recoveries c where c.release_id = r.id),
    'log', (select jsonb_build_object('entries', count(*), 'open', count(*) filter (where settled_at is null)) from public.ro_log where release_id = r.id),
    'latest_safe', app.ro_latest(r), 'open_points', app.ro_blocks(r))
$$;

-- After both said go, only the last log entries, trial days and trainings may be added. Anything else needs a new review.
create or replace function app.ro_moved(r public.ro_releases)
returns boolean language sql stable security definer set search_path = '' as $$
  select coalesce((select (d.snapshot - array['log', 'trial', 'training', 'open_points']) is distinct from (app.ro_snapshot(r) - array['log', 'trial', 'training', 'open_points']) from public.ro_decisions d where d.release_id = r.id and d.outcome = 'go' order by d.round desc limit 1), true)
$$;

-- ---------------------------------------------------------------------------------------------
-- The decision
-- ---------------------------------------------------------------------------------------------
create or replace function app.op_rollout_meeting(p_actor uuid, p jsonb)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare r public.ro_releases := app.ro_open(p_actor, p, array['preparing', 'hold', 'go']); v jsonb; d public.ro_decisions; m uuid; n int;
begin
  perform app.ro_lead(p_actor, r); if r.state = 'go' and not app.ro_moved(r) then perform app.fail('invalid_transition', 'Both managers already said go on this evidence.'); end if;
  if r.state = 'go' then perform app.ro_reconsider(p_actor, r, 'The evidence changed after the decision.'); end if;
  update public.ro_releases set state = 'deciding' where id = r.id returning * into r;
  v := app.ro_snapshot(r); n := app.ro_open_points(v -> 'open_points');
  insert into public.ro_decisions (release_id, round, revision, snapshot, mark, opened_by) values (r.id, (select coalesce(max(round), 0) + 1 from public.ro_decisions where release_id = r.id), r.revision, v, md5(v::text), p_actor) returning * into d;
  for m in select app.people_with_role('MGT') loop perform app.notify(m, 'decision', 'Decide go or hold', r.title || case when n > 0 then '. Open points: ' || n else '. No open point' end, 'ro_release', r.id, r.ref, 'decide', 'rollout-decide:' || d.id || ':' || m, app.ro_latest(r)); end loop;
  perform app.log_event(p_actor, 'ROLLOUT.MEETING', 'ro_release', r.id, r.ref, null, null, 'deciding', r.revision, null, jsonb_build_object('open_points', n, 'evidence', d.mark));
  return jsonb_build_object('decision_id', d.id, 'open_points', n);
end $$;

create or replace function app.op_rollout_vote(p_actor uuid, p jsonb)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare r public.ro_releases := app.ro_open(p_actor, p, array['deciding']); d public.ro_decisions; v_go boolean := p ->> 'choice' = 'go'; n int; v_first uuid; v_duty text; v_snap jsonb;
begin
  if not app.person_has_role(p_actor, 'MGT') then perform app.fail('forbidden', 'Only the managers decide on a release.'); end if;
  if coalesce(p ->> 'choice', '') not in ('go', 'hold') then perform app.fail('missing_fields', 'Choose go or hold.'); end if;
  select * into d from public.ro_decisions where release_id = r.id and outcome is null for update;
  if d.id is distinct from app.j_uuid(p, 'decision_id') then perform app.fail('stale_version', 'A newer review is open. Look at it first.'); end if;
  if exists (select 1 from public.ro_votes where decision_id = d.id and person_id = p_actor) then perform app.fail('duplicate', 'You already decided.'); end if;
  if v_go then
    v_snap := app.ro_snapshot(r);
    n := app.ro_open_points(v_snap -> 'open_points'); if n > 0 then perform app.fail('policy_hold', 'Go is not possible while points are open: ' || n || '. Choose hold and assign the work.'); end if;
    if md5(v_snap::text) <> d.mark then perform app.fail('stale_version', 'The evidence changed after this review was opened. Hold it, then open a new review.'); end if;
  else perform app.require_fields(p, 'note'); end if;
  v_duty := coalesce(nullif(concat_ws(' and ', case when app.is_authority_holder(p_actor, 'TEC') then 'Technical' end, case when app.is_authority_holder(p_actor, 'FIN') then 'Financial' end), ''), 'Management');
  insert into public.ro_votes (decision_id, person_id, choice, duty, note) values (d.id, p_actor, p ->> 'choice', v_duty, app.j_text(p, 'note')); perform app.close_inbox('ro_release', r.id, 'decide', p_actor);
  perform app.log_event(p_actor, 'ROLLOUT.VOTE', 'ro_release', r.id, r.ref, null, 'deciding', p ->> 'choice', d.revision, app.j_text(p, 'note'), jsonb_build_object('evidence', d.mark), v_duty);
  if not v_go then
    update public.ro_decisions set outcome = 'hold', closed_at = now(), close_note = p ->> 'note' where id = d.id; update public.ro_releases set state = 'hold' where id = r.id; perform app.close_inbox('ro_release', r.id, 'decide');
    perform app.notify(r.coordinator_id, 'action', 'The release is on hold', p ->> 'note', 'ro_release', r.id, r.ref, 'mine', 'rollout-hold:' || d.id);
    return jsonb_build_object('outcome', 'hold'); end if;
  select count(*) into n from public.ro_votes v where v.decision_id = d.id and v.choice = 'go' and app.person_has_role(v.person_id, 'MGT'); if n < 2 then return jsonb_build_object('outcome', null); end if;
  select person_id into v_first from public.ro_votes where decision_id = d.id and person_id <> p_actor order by at limit 1;
  update public.ro_decisions set outcome = 'go', closed_at = now() where id = d.id; update public.ro_releases set state = 'go' where id = r.id;
  update public.ro_items set state = 'checked', evidence = 'Decision ' || d.round || ' of ' || r.ref, done_by = v_first, done_at = now(), happened_at = now(), done_revision = r.revision, checker_id = p_actor, checked_at = now(), version = version + 1 where release_id = r.id and code = 'CT07';
  perform app.notify(r.coordinator_id, 'action', 'Both managers said go', 'Start ' || r.title || ' at the planned time', 'ro_release', r.id, r.ref, 'start', 'rollout-go:' || d.id, r.starts_at);
  return jsonb_build_object('outcome', 'go');
end $$;

-- ---------------------------------------------------------------------------------------------
-- Start, stop, reopen, close
-- ---------------------------------------------------------------------------------------------
create or replace function app.ro_tell(r public.ro_releases, p_kind text, p_title text, p_body text, p_hint text, p_key text)
returns void language plpgsql security definer set search_path = '' as $$
declare m uuid;
begin
  for m in select x from app.people_with_role('MGT') x union select y from unnest(array[r.coordinator_id, r.backup_id, r.support_id, r.support_backup_id, r.stopper_id, r.continuity_id]) y where y is not null
    union select z from public.ro_processes q, unnest(array[q.owner_id, q.backup_id]) z where q.release_id = r.id and q.removed_at is null and z is not null
    union select e.person_id from public.ro_trainees e where e.release_id = r.id and e.removed_at is null loop
    perform app.notify(m, p_kind, p_title, p_body, 'ro_release', r.id, r.ref, p_hint, p_key || ':' || m); end loop;
end $$;

create or replace function app.op_rollout_start(p_actor uuid, p jsonb)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare r public.ro_releases := app.ro_open(p_actor, p, array['go']); v_blocks jsonb; x public.ro_processes; v_who uuid; v_today date := app.business_date(); v_base date := app.business_date(); v_last timestamptz;
begin
  -- days off do not count: after a start on Sunday the next working day is Monday
  for x in 1..14 loop exit when app.is_working_day(v_base); v_base := v_base - 1; end loop;
  if not (app.person_has_role(p_actor, 'IT') or app.ro_leads(p_actor, r)) then perform app.fail('forbidden', 'IT or the coordinator starts the release.'); end if;
  if now() < r.starts_at then perform app.fail('policy_hold', 'The managers agreed on a later start.'); end if;
  select r.resume_by - make_interval(mins => r.margin_minutes + fallback_minutes) into v_last from public.ro_recoveries where release_id = r.id and state = 'confirmed' order by confirmed_at desc limit 1;
  if v_last is null or now() > v_last then perform app.fail('policy_hold', 'It is too late to return to the earlier way of working in time. Plan a new window.'); end if;
  v_blocks := app.ro_blocks(r); if app.ro_open_points(v_blocks) > 0 then perform app.fail('policy_hold', 'Something changed after the decision: ' || (select value ->> 0 from jsonb_each(v_blocks) where jsonb_array_length(value) > 0 order by key limit 1)); end if;
  if app.ro_moved(r) then perform app.fail('stale_version', 'The evidence changed after both managers said go. Ask them for a new decision.'); end if;
  perform app.require_fields(p, 'evidence', 'checker_id'); v_who := app.ro_other(p_actor, app.j_uuid(p, 'checker_id'), 'person who verifies the register');
  for x in select * from public.ro_processes where release_id = r.id and removed_at is null and included loop
    if exists (select 1 from public.ro_controls where lower(process) = lower(x.name) and until_at is null) then update public.ro_controls set until_at = now() where lower(process) = lower(x.name) and until_at is null;
    else insert into public.ro_controls (process, source, kind, release_id, from_at, until_at, set_by) values (x.name, x.old_source, 'before', r.id, r.created_at, now(), p_actor); end if;
    insert into public.ro_controls (process, source, kind, release_id, from_at, set_by, reason) values (x.name, x.new_source, 'platform', r.id, now(), p_actor, 'Decision of both managers'); end loop;
  update public.ro_releases set state = 'live', live_at = now() where id = r.id returning * into r;
  update public.ro_items set state = 'done', evidence = btrim(p ->> 'evidence'), done_by = p_actor, done_at = now(), happened_at = now(), done_revision = r.revision, checker_id = v_who, version = version + 1 where release_id = r.id and code = 'CT08';
  update public.ro_items set due_at = case code when 'CT09' then now() + interval '1 hour' when 'RV01' then case when now() < app.report_cutoff(v_today) then app.report_cutoff(v_today) else app.report_cutoff(v_today + 1) end
      when 'RV02' then app.report_cutoff(app.add_working_days(v_base, 1)) when 'RV03' then app.report_cutoff(app.add_working_days(v_base, 3)) when 'RV04' then app.report_cutoff(app.add_working_days(v_base, 5)) when 'RV05' then app.report_cutoff(app.add_working_days(v_base, 10)) end where release_id = r.id and (code = 'CT09' or code like 'RV%');
  perform app.close_inbox('ro_release', r.id, 'start');
  perform app.notify(v_who, 'action', 'A release check waits for you', 'Verify which record controls each process', 'ro_release', r.id, r.ref, 'check:CT08', 'rollout-start-check:' || r.id);
  perform app.ro_tell(r, 'alert', 'Work moved to the platform', (select string_agg(name, ', ' order by name) from public.ro_processes where release_id = r.id and removed_at is null and included) || '. Do not use the earlier record for new entries.', 'live', 'rollout-live:' || r.id);
  perform app.log_event(p_actor, 'ROLLOUT.START', 'ro_release', r.id, r.ref, null, 'go', 'live', r.revision);
  return '{}'::jsonb;
end $$;

create or replace function app.op_rollout_stop(p_actor uuid, p jsonb)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare r public.ro_releases := app.ro_open(p_actor, p, array['live']); s public.ro_stops; c public.ro_controls;
begin
  if not (p_actor in (r.stopper_id, r.support_id, r.support_backup_id) or app.ro_leads(p_actor, r)) then perform app.fail('forbidden', 'The named person, support, the coordinator or a manager stops the release.'); end if;
  perform app.require_fields(p, 'scope', 'consequence', 'register', 'recovery_id'); perform app.eng_person(app.j_uuid(p, 'recovery_id'), 'person who leads the recovery');
  insert into public.ro_stops (release_id, stopped_by, scope, consequence, register, recovery_id) values (r.id, p_actor, btrim(p ->> 'scope'), btrim(p ->> 'consequence'), btrim(p ->> 'register'), app.j_uuid(p, 'recovery_id')) returning * into s;
  for c in select * from public.ro_controls where release_id = r.id and until_at is null and kind = 'platform' for update loop
    update public.ro_controls set until_at = now() where id = c.id; insert into public.ro_controls (process, source, kind, release_id, from_at, set_by, reason) values (c.process, s.register, 'continuity', r.id, now(), p_actor, s.scope); end loop;
  update public.ro_releases set state = 'stopped' where id = r.id;
  perform app.ro_tell(r, 'alert', 'Stop: use the continuity register', s.scope || '. Write new work in: ' || s.register, 'stopped', 'rollout-stop:' || s.id);
  perform app.raise_exception_case('rollout_stop', 'ro_release', r.id, r.ref, null, r.title || ' is stopped.', 'Recover, settle every entry of the continuity register, then let a manager reopen it.', 'rollout-stop:' || r.id, s.recovery_id);
  perform app.log_event(p_actor, 'ROLLOUT.STOP', 'ro_release', r.id, r.ref, null, 'live', 'stopped', null, s.scope);
  return jsonb_build_object('stop_id', s.id);
end $$;

create or replace function app.op_rollout_reopen(p_actor uuid, p jsonb)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare r public.ro_releases := app.ro_open(p_actor, p, array['stopped']); n int; c public.ro_controls; v_source text;
begin
  if not app.person_has_role(p_actor, 'MGT') then perform app.fail('forbidden', 'A manager reopens a stopped release.'); end if;
  select count(*) into n from public.ro_log where release_id = r.id and settled_at is null; if n > 0 then perform app.fail('policy_hold', 'Entries of the continuity register that are not settled: ' || n || '. An uncertain payment or letter is never repeated before its result is known.'); end if;
  if exists (select 1 from public.ro_defects where release_id = r.id and severity = 'S1' and state in ('open', 'fixed')) then perform app.fail('policy_hold', 'A critical problem is still open.'); end if;
  perform app.require_fields(p, 'checks', 'uncertainty');
  if not (app.j_bool(p, 'records') and app.j_bool(p, 'people') and app.j_bool(p, 'messages')) then perform app.fail('missing_fields', 'Confirm the records, the people with their duties, and the waiting messages.'); end if;
  update public.ro_stops set reopened_at = now(), reopened_by = p_actor, checks = btrim(p ->> 'checks'), uncertainty = btrim(p ->> 'uncertainty') where release_id = r.id and reopened_at is null;
  for c in select * from public.ro_controls where release_id = r.id and until_at is null and kind = 'continuity' for update loop
    select source into v_source from public.ro_controls where release_id = r.id and lower(process) = lower(c.process) and kind = 'platform' order by from_at desc limit 1;
    update public.ro_controls set until_at = now() where id = c.id; insert into public.ro_controls (process, source, kind, release_id, from_at, set_by, reason) values (c.process, v_source, 'platform', r.id, now(), p_actor, 'Reopened after a stop'); end loop;
  update public.ro_releases set state = 'live' where id = r.id; perform app.resolve_exception_case('rollout-stop:' || r.id, p_actor, 'Reopened. ' || (p ->> 'checks')); perform app.close_inbox('ro_release', r.id, 'stopped');
  perform app.ro_tell(r, 'alert', 'The platform is in use again', 'New work goes into the platform. The continuity register is closed.', 'reopened', 'rollout-reopen:' || r.id || ':' || extract(epoch from now())::bigint);
  perform app.log_event(p_actor, 'ROLLOUT.REOPEN', 'ro_release', r.id, r.ref, null, 'stopped', 'live', null, p ->> 'checks');
  return '{}'::jsonb;
end $$;

create or replace function app.op_rollout_close(p_actor uuid, p jsonb)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare r public.ro_releases := app.ro_open(p_actor, p, array['preparing', 'deciding', 'hold', 'go', 'live', 'stopped']); i public.ro_items; c public.ro_controls; v_back boolean := false;
begin
  perform app.require_fields(p, 'note');
  if r.state = 'live' then
    if not app.person_has_role(p_actor, 'MGT') then perform app.fail('forbidden', 'A manager closes a live release.'); end if;
    if exists (select 1 from public.ro_items where release_id = r.id and (code like 'RV%' or code in ('CT08', 'CT09')) and state <> 'checked') then perform app.fail('policy_hold', 'A review after the start is not done and checked.'); end if;
    if exists (select 1 from public.ro_defects where release_id = r.id and state in ('open', 'fixed')) then perform app.fail('policy_hold', 'A problem is still open.'); end if;
    if exists (select 1 from public.ro_log where release_id = r.id and settled_at is null) then perform app.fail('policy_hold', 'An entry of the continuity log is not settled.'); end if;
    select * into i from public.ro_items where release_id = r.id and code = 'RV05';
    v_back := i.choice = 'reverse';
  elsif r.state = 'stopped' then
    -- the stop becomes final: the work stays with the earlier record
    if not app.person_has_role(p_actor, 'MGT') then perform app.fail('forbidden', 'A manager closes a stopped release.'); end if;
    if exists (select 1 from public.ro_log where release_id = r.id and settled_at is null) then perform app.fail('policy_hold', 'An entry of the continuity log is not settled.'); end if;
    v_back := true; update public.ro_stops set reopened_at = now(), reopened_by = p_actor, checks = 'Not reopened. ' || btrim(p ->> 'note') where release_id = r.id and reopened_at is null; perform app.resolve_exception_case('rollout-stop:' || r.id, p_actor, 'Work moved back.');
  else
    perform app.ro_lead(p_actor, r); if exists (select 1 from public.ro_loads where release_id = r.id and state in ('staging', 'signed')) then perform app.fail('policy_hold', 'Stop the open imports first.'); end if;
    if exists (select 1 from public.ro_log where release_id = r.id and settled_at is null) then perform app.fail('policy_hold', 'An entry of the continuity log is not settled.'); end if;
    update public.ro_decisions set outcome = 'void', closed_at = now(), close_note = p ->> 'note' where release_id = r.id and outcome is null;
  end if;
  perform app.close_inbox('ro_release', r.id);
  if v_back then
    perform app.require_fields(p, 'register');
    for c in select * from public.ro_controls where release_id = r.id and until_at is null for update loop update public.ro_controls set until_at = now() where id = c.id; insert into public.ro_controls (process, source, kind, release_id, from_at, set_by, reason) values (c.process, btrim(p ->> 'register'), 'before', r.id, now(), p_actor, p ->> 'note'); end loop;
    perform app.ro_tell(r, 'alert', 'Work moved back', 'Use this record from now on: ' || (p ->> 'register'), 'back', 'rollout-back:' || r.id);
  end if;
  update public.ro_releases set state = 'closed', closed_at = now(), close_note = btrim(p ->> 'note') where id = r.id; perform app.resolve_exception_case('rollout-owner:' || r.id, p_actor, 'The release is closed.');
  perform app.log_event(p_actor, 'ROLLOUT.CLOSE', 'ro_release', r.id, r.ref, null, r.state, 'closed', null, p ->> 'note');
  return '{}'::jsonb;
end $$;

-- ---------------------------------------------------------------------------------------------
-- The automatic run: missing owners, late steps, risks whose time is over
-- ---------------------------------------------------------------------------------------------
create or replace function app.ro_tick()
returns jsonb language plpgsql security definer set search_path = '' as $$
declare r public.ro_releases; i record; d public.ro_defects; n int; v_late int := 0; m uuid; v_day text := app.business_date()::text;
begin
  for r in select * from public.ro_releases where state <> 'closed' loop
    select count(*) into n from public.ro_items where release_id = r.id and included and state in ('open', 'returned') and not coalesce(app.person_is_active(owner_id), false);
    n := n + (select count(*) from public.ro_processes where release_id = r.id and removed_at is null and included and not (coalesce(app.person_is_active(owner_id), false) and coalesce(app.person_is_active(backup_id), false)));
    if n > 0 then perform app.raise_exception_case('rollout_owner', 'ro_release', r.id, r.ref, null, 'Checks or processes of ' || r.title || ' have no active owner.', 'Name an owner. The dates stay as they are.', 'rollout-owner:' || r.id);
    else perform app.resolve_exception_case('rollout-owner:' || r.id, null, 'Every check has an active owner.'); end if;
    for i in select x.*, k.title, k.kind from public.ro_items x join public.ro_catalogue k on k.code = x.code where x.release_id = r.id and x.included and x.due_at < now() and (x.state in ('open', 'returned', 'done')) and (k.kind not in ('test', 'exercise') or app.ro_test(x.id, r.revision) <> 'passed') and (k.kind <> 'follow' or r.state in ('live', 'stopped')) and k.kind <> 'policy' loop
      v_late := v_late + 1; perform app.notify(case when i.state = 'done' then i.checker_id else i.owner_id end, 'reminder', 'A release check is late', i.title, 'ro_release', r.id, r.ref, 'late', 'ro-late:' || i.id || ':' || v_day, i.due_at);
      if i.kind = 'follow' then for m in select app.people_with_role('MGT') loop perform app.notify(m, 'escalation', 'A review after the start is late', i.title, 'ro_release', r.id, r.ref, 'late', 'ro-late-m:' || i.id || ':' || v_day || ':' || m, i.due_at); end loop; end if; end loop;
    for d in select * from public.ro_defects where release_id = r.id and state = 'accepted' and accepted_until < app.business_date() for update loop
      update public.ro_defects set state = 'open' where id = d.id; perform app.log_event(app.bot_id(), 'ROLLOUT.EXPIRED', 'ro_defect', d.id, d.ref, null, 'accepted', 'open');
      perform app.notify(d.owner_id, 'action', 'The accepted time of a problem is over', d.title, 'ro_defect', d.id, d.ref, 'own', 'ro-expired:' || d.id || ':' || d.accepted_until); end loop;
    for d in select * from public.ro_defects where release_id = r.id and state in ('open', 'fixed') and next_review_at < now() loop
      perform app.notify(case when d.state = 'fixed' then d.verifier_id else d.owner_id end, 'reminder', 'A problem of the release is due for review', d.title, 'ro_defect', d.id, d.ref, 'late', 'ro-defect-late:' || d.id || ':' || v_day, d.next_review_at); end loop;
  end loop;
  return jsonb_build_object('late', v_late);
end $$;

alter function public.worker_tick() set schema app;
alter function app.worker_tick() rename to worker_tick_assist;
create or replace function public.worker_tick()
returns jsonb language plpgsql security definer set search_path = '' as $$
declare v jsonb := app.worker_tick_assist(); x jsonb;
begin
  -- on its own: a fault here never touches reminders or reports
  begin x := app.ro_tick();
  exception when others then x := jsonb_build_object('error', left(sqlerrm, 300)); perform app.raise_exception_case('rollout_worker', 'worker', null, 'ROLLOUT', null, 'The rollout part of the automatic run failed.', 'IT checks the last run. ' || left(sqlerrm, 200), 'rollout-worker'); end;
  if not x ? 'error' then perform app.resolve_exception_case('rollout-worker', null, 'The automatic run works again.'); end if;
  return v || jsonb_build_object('rollout', x);
end $$;

-- ---------------------------------------------------------------------------------------------
-- What waits for one person, and search
-- ---------------------------------------------------------------------------------------------
create or replace function app.ro_next(m uuid)
returns table (rank int, type text, id uuid, ref text, title text, action text, due_at timestamptz, since timestamptz) language sql stable security definer set search_path = '' as $$
  with r as (select * from public.ro_releases where state <> 'closed')
  select 1, 'ro_release', r.id, r.ref, r.title, 'Recover a stopped release', null::timestamptz, s.stopped_at from r join public.ro_stops s on s.release_id = r.id and s.reopened_at is null where s.recovery_id = m
  union all select 2, 'ro_release', r.id, r.ref, r.title, 'Decide go or hold', app.ro_latest(r.*::public.ro_releases), d.opened_at from r join public.ro_decisions d on d.release_id = r.id and d.outcome is null where app.person_has_role(m, 'MGT') and not exists (select 1 from public.ro_votes where decision_id = d.id and person_id = m)
  union all select 4, 'ro_release', r.id, r.ref, r.title, 'Start the release', r.starts_at, r.updated_at from r where r.state = 'go' and r.coordinator_id = m
  union all select case when d.severity in ('S1', 'S2') then 4 else 14 end, 'ro_defect', d.id, d.ref, d.title, case d.state when 'fixed' then 'Test a repair again' else 'Repair a problem of the release' end, d.next_review_at, d.reported_at from public.ro_defects d join r on r.id = d.release_id where (d.state = 'open' and d.owner_id = m) or (d.state = 'fixed' and d.verifier_id = m)
  union all select 13, 'ro_load', l.id, l.ref, k.title, 'Review records before they are loaded', null, l.created_at from public.ro_loads l join r on r.id = l.release_id join public.ro_items i on i.id = l.item_id join public.ro_catalogue k on k.code = i.code where l.state = 'staging' and l.reviewer_id = m and cardinality(app.ro_load_blocks(l)) = 0
  union all select 15, 'ro_load', l.id, l.ref, k.title, case l.state when 'signed' then 'Load the signed records' else 'Prepare the records' end, null, l.created_at from public.ro_loads l join r on r.id = l.release_id join public.ro_items i on i.id = l.item_id join public.ro_catalogue k on k.code = i.code where l.created_by = m and (l.state = 'signed' or (l.state = 'staging' and cardinality(app.ro_load_blocks(l)) > 0))
  union all select 13, 'ro_load', l.id, l.ref, k.title, 'Confirm who or what a name means', null, min(a.proposed_at) from public.ro_loads l join r on r.id = l.release_id join public.ro_items i on i.id = l.item_id join public.ro_catalogue k on k.code = i.code join public.ro_aliases a on a.load_id = l.id and a.state = 'proposed' and a.proposed_by <> m where l.state = 'staging' and (l.owner_id = m or (l.reviewer_id = m and l.owner_id = a.proposed_by)) group by l.id, l.ref, k.title
  union all select 13, 'ro_item', i.id, r.ref, k.title, 'Review a test result', null, u.recorded_at from public.ro_runs u join r on r.id = u.release_id join public.ro_items i on i.id = u.item_id join public.ro_catalogue k on k.code = i.code where u.review = 'open' and u.reviewer_id = m
  union all select 13, 'ro_release', r.id, r.ref, r.title, 'Check release evidence: ' || count(*), min(i.due_at), min(i.done_at) from public.ro_items i join r on r.id = i.release_id where i.state = 'done' and i.checker_id = m and r.state <> 'stopped' group by r.id, r.ref, r.title
  union all select 13, 'ro_release', r.id, r.ref, r.title, 'Confirm a recovery rehearsal', null, c.recorded_at from public.ro_recoveries c join r on r.id = c.release_id where c.state = 'open' and c.confirmer_id = m
  union all select 14, 'ro_release', r.id, r.ref, r.title, 'Explain a difference of the trial', null, y.recorded_at from public.ro_days y join r on r.id = y.release_id where y.difference is not null and y.resolved_at is null and y.owner_id = m and r.state in ('preparing', 'deciding', 'hold', 'go')
  union all select 16, 'ro_release', r.id, r.ref, r.title, 'Agree with what is left out', null, r.updated_at from r where r.state in ('preparing', 'hold') and app.person_has_role(m, 'MGT') and (exists (select 1 from public.ro_items i where i.release_id = r.id and not i.included and i.agreed_by is null and i.excluded_by <> m) or exists (select 1 from public.ro_processes x where x.release_id = r.id and x.removed_at is null and not x.included and x.agreed_by is null and x.proposed_by <> m))
  -- the own checks of one release are one line: there can be more than fifty
  union all select 18, 'ro_release', r.id, r.ref, r.title, 'Prepare the release: ' || count(*) || case when count(*) = 1 then ' check' else ' checks' end, min(i.due_at), min(r.created_at) from public.ro_items i join r on r.id = i.release_id join public.ro_catalogue k on k.code = i.code
    where i.included and i.owner_id = m and k.kind <> 'policy' and case when k.kind in ('test', 'exercise') then r.state in ('preparing', 'hold') and app.ro_test(i.id, r.revision) not in ('passed', 'review') when k.kind = 'follow' or i.code = 'CT09' then r.state = 'live' and i.state in ('open', 'returned') when i.code = 'CT07' then false when i.code = 'CT08' then r.state = 'live' and i.state = 'returned' else r.state in ('preparing', 'hold') and i.state in ('open', 'returned') end group by r.id, r.ref, r.title
$$;
alter function public.my_work() set schema app;
alter function app.my_work() rename to my_work_assist;
create or replace function public.my_work()
returns jsonb language plpgsql stable security definer set search_path = '' as $$
declare v jsonb := app.my_work_assist(); m uuid := app.current_person_id(); v_more jsonb;
begin
  if m is null then return v; end if;
  select coalesce(jsonb_agg(jsonb_build_object('kind', 'rollout', 'rank', n.rank, 'type', n.type, 'id', n.id, 'ref', n.ref, 'title', n.title, 'action', n.action, 'due_at', n.due_at, 'since', n.since, 'overdue', n.due_at < now())), '[]'::jsonb) into v_more from app.ro_next(m) n; if jsonb_array_length(v_more) = 0 then return v; end if;
  return v || jsonb_build_object('next', (select coalesce(jsonb_agg(x order by (x ->> 'rank')::int, x ->> 'due_at' nulls last), '[]'::jsonb) from jsonb_array_elements((v -> 'next') || v_more) x));
end $$;

alter function public.search(text) set schema app;
alter function app.search(text) rename to search_assist;
create or replace function public.search(p_q text)
returns jsonb language plpgsql stable security definer set search_path = '' as $$
declare v jsonb := app.search_assist(p_q); m uuid := app.current_person_id(); l text := '%' || replace(replace(btrim(coalesce(p_q, '')), '%', ''), '_', '') || '%';
begin
  return v || jsonb_build_object('rollout', case when m is null or length(btrim(coalesce(p_q, ''))) < 2 then '[]'::jsonb else (select coalesce(jsonb_agg(x), '[]'::jsonb) from (
    select jsonb_build_object('type', 'ro_release', 'id', r.id, 'ref', r.ref, 'title', r.title, 'state', r.state) x from public.ro_releases r where app.ro_reads(m, r.id) and (r.ref ilike l or r.title ilike l)
    union all select jsonb_build_object('type', 'ro_defect', 'id', d.id, 'ref', d.ref, 'title', d.title, 'state', d.state) from public.ro_defects d where app.ro_reads_defect(m, d) and (d.ref ilike l or d.title ilike l)
    union all select jsonb_build_object('type', 'ro_load', 'id', q.id, 'ref', q.ref, 'title', q.source_system, 'state', q.state) from public.ro_loads q where app.ro_sees_rows(m, q) and (q.ref ilike l or q.source_system ilike l) limit 20) z) end);
end $$;

-- ---------------------------------------------------------------------------------------------
-- Pages
-- ---------------------------------------------------------------------------------------------
-- Which record controls each process now. Every employee needs to know this.
create or replace function public.record_controls()
returns jsonb language sql stable security definer set search_path = '' as $$
  select case when app.current_person_id() is null then '[]'::jsonb else (select coalesce(jsonb_agg(jsonb_build_object('process', c.process, 'source', c.source, 'kind', c.kind, 'from_at', c.from_at, 'release', r.ref) order by lower(c.process)), '[]'::jsonb) from public.ro_controls c join public.ro_releases r on r.id = c.release_id where c.until_at is null) end
$$;

-- The menu shows the module to everybody who takes part in an open release.
create or replace function public.rollout_mine()
returns boolean language sql stable security definer set search_path = '' as $$
  select app.current_person_id() is not null and exists (select 1 from public.ro_releases r where r.state <> 'closed' and app.ro_reads(app.current_person_id(), r.id))
$$;

-- Evidence of a release is open to the people who record it, check it or answer for the release.
create index ro_items_document on public.ro_items (document_id) where document_id is not null;
create index ro_runs_document on public.ro_runs (document_id) where document_id is not null;
create index ro_recoveries_document on public.ro_recoveries (document_id) where document_id is not null;
create index ro_loads_document on public.ro_loads (document_id) where document_id is not null;
alter function app.person_can_read_document(uuid, uuid) rename to person_can_read_document_office;
create or replace function app.person_can_read_document(p_person uuid, p_document uuid)
returns boolean language sql stable security definer set search_path = '' as $$
  select coalesce(app.person_can_read_document_office(p_person, p_document), false) or (app.person_is_active(p_person) and (
       exists (select 1 from public.ro_items i join public.ro_releases r on r.id = i.release_id where i.document_id = p_document and (p_person in (i.done_by, i.checker_id) or app.ro_leads(p_person, r)))
    or exists (select 1 from public.ro_runs u join public.ro_releases r on r.id = u.release_id where u.document_id = p_document and (p_person in (u.tester_id, u.reviewer_id) or app.ro_leads(p_person, r)))
    or exists (select 1 from public.ro_recoveries c join public.ro_releases r on r.id = c.release_id where c.document_id = p_document and (p_person in (c.recorded_by, c.confirmer_id) or app.ro_leads(p_person, r)))
    or exists (select 1 from public.ro_loads l where l.document_id = p_document and app.ro_sees_rows(p_person, l))))
$$;

create or replace function public.rollout_home()
returns jsonb language plpgsql stable security definer set search_path = '' as $$
declare m uuid := app.current_person_id();
begin
  if m is null then return null; end if;
  return jsonb_build_object('releases', (select coalesce(jsonb_agg(jsonb_build_object('id', r.id, 'ref', r.ref, 'title', r.title, 'state', r.state, 'build', r.build, 'starts_at', r.starts_at, 'live_at', r.live_at, 'coordinator', app.person_name(r.coordinator_id), 'open_points', case when r.state in ('preparing', 'deciding', 'hold', 'go') then app.ro_open_points(app.ro_blocks(r)) end) order by r.state = 'closed', r.created_at desc), '[]'::jsonb) from public.ro_releases r where app.ro_reads(m, r.id)),
    'can_open', app.person_has_role(m, 'MGT') or app.person_has_role(m, 'IT'));
end $$;

create or replace function app.ro_doc(p_person uuid, p_document uuid)
returns jsonb language sql stable security definer set search_path = '' as $$
  select jsonb_build_object('id', d.id, 'ref', d.ref, 'title', case when app.person_can_read_document(p_person, d.id) then d.title end, 'readable', app.person_can_read_document(p_person, d.id), 'revision_id', case when app.person_can_read_document(p_person, d.id) then d.current_revision_id end, 'label', null) from public.documents d where d.id = p_document
$$;

create or replace function app.ro_item_row(m uuid, i public.ro_items, r public.ro_releases)
returns jsonb language sql stable security definer set search_path = '' as $$
  select jsonb_build_object('id', i.id, 'code', i.code, 'kind', k.kind, 'title', k.title, 'detail', k.detail, 'expect', k.expect, 'included', i.included, 'reason', i.reason, 'route', i.route, 'excluded_by', app.person_name(i.excluded_by), 'agreed_by', app.person_name(i.agreed_by), 'owner', app.person_name(i.owner_id), 'owner_id', i.owner_id, 'due_at', i.due_at, 'version', i.version,
    'state', case when k.kind in ('test', 'exercise') then app.ro_test(i.id, r.revision) when k.kind = 'policy' then coalesce((select case when status = 'confirmed' then 'checked' else 'open' end from public.policy_settings where key = 'decision.BASE.' || i.code), 'open') when k.kind in ('gate', 'cutover') and i.state = 'checked' and i.done_revision <> r.revision then 'old' else i.state end,
    'evidence', i.evidence, 'document', app.ro_doc(m, i.document_id), 'happened_at', i.happened_at, 'done_by', app.person_name(i.done_by), 'done_at', i.done_at, 'checker', app.person_name(i.checker_id), 'checked_at', i.checked_at, 'check_note', i.check_note, 'choice', i.choice,
    'attempts', case when k.kind in ('test', 'exercise') then (select count(*) from public.ro_runs where item_id = i.id) end,
    'can', jsonb_build_object('done', case when k.kind = 'follow' or i.code = 'CT09' then r.state = 'live' when i.code = 'CT08' then r.state = 'live' and (i.state = 'returned' or (i.state = 'done' and not coalesce(app.person_is_active(i.checker_id), false))) when k.kind in ('gate', 'batch', 'cutover') and i.code <> 'CT07' then r.state in ('preparing', 'hold') else false end and i.included and (i.owner_id = m or app.ro_leads(m, r) or (i.code = 'CT08' and app.person_has_role(m, 'IT'))) and not (i.state = 'checked' and (k.kind in ('batch', 'follow') or i.done_revision = r.revision)),
      'check', i.state = 'done' and i.checker_id = m and r.state in ('preparing', 'deciding', 'hold', 'go', 'live'), 'leave_out', i.included and k.kind in ('batch', 'test', 'exercise', 'policy') and app.ro_leads(m, r) and r.state in ('preparing', 'hold'), 'include', not i.included and app.ro_leads(m, r) and r.state in ('preparing', 'hold'),
      'agree', not i.included and i.agreed_by is null and i.excluded_by <> m and app.person_has_role(m, 'MGT') and r.state in ('preparing', 'hold')))
    from public.ro_catalogue k where k.code = i.code
$$;

create or replace function app.ro_defect_row(d public.ro_defects)
returns jsonb language sql stable security definer set search_path = '' as $$
  select jsonb_build_object('id', d.id, 'ref', d.ref, 'title', d.title, 'severity', d.severity, 'state', d.state, 'holder', case when d.state = 'open' then app.person_name(d.owner_id) when d.state = 'fixed' then app.person_name(d.verifier_id) end, 'next_review_at', d.next_review_at, 'until', d.accepted_until)
$$;
create or replace function app.ro_load_row(m uuid, l public.ro_loads)
returns jsonb language sql stable security definer set search_path = '' as $$
  select jsonb_build_object('id', l.id, 'ref', l.ref, 'batch', k.title, 'code', k.code, 'source', l.source_system, 'state', l.state, 'content', l.content, 'counts', app.ro_counts(l.id), 'owner', app.person_name(l.owner_id), 'reviewer', app.person_name(l.reviewer_id), 'open', app.ro_sees_rows(m, l), 'at', l.created_at) from public.ro_items i join public.ro_catalogue k on k.code = i.code where i.id = l.item_id
$$;

create or replace function public.get_release(p_id uuid)
returns jsonb language plpgsql stable security definer set search_path = '' as $$
declare m uuid := app.current_person_id(); r public.ro_releases; v_lead boolean; v_mgt boolean; v_open boolean; v_it boolean; d public.ro_decisions; v_owner boolean; v_team boolean; v_blocks jsonb;
begin
  select * into r from public.ro_releases where id = p_id; if m is null or r.id is null or not app.ro_reads(m, r.id) then return null; end if;
  v_lead := app.ro_leads(m, r); v_mgt := app.person_has_role(m, 'MGT'); v_it := app.person_has_role(m, 'IT'); v_team := app.ro_team(m, r.id); v_open := r.state in ('preparing', 'hold');
  v_owner := exists (select 1 from public.ro_processes where release_id = r.id and removed_at is null and m in (owner_id, backup_id));
  select * into d from public.ro_decisions where release_id = r.id and outcome is null;
  v_blocks := app.ro_blocks(r);
  -- who has not passed yet is not for everybody
  if not (v_lead or v_it or app.person_has_role(m, 'AUD')) and jsonb_array_length(v_blocks -> 'G09') > 0 then v_blocks := v_blocks || '{"G09": ["The training is not complete."]}'::jsonb; end if;
  if not v_team and jsonb_array_length(v_blocks -> 'G08') > 0 then v_blocks := v_blocks || '{"G08": ["A problem is not settled."]}'::jsonb; end if;
  return jsonb_build_object(
    'release', to_jsonb(r) || jsonb_build_object('coordinator', app.person_name(r.coordinator_id), 'backup', app.person_name(r.backup_id), 'support', app.person_name(r.support_id), 'support_backup', app.person_name(r.support_backup_id), 'stopper', app.person_name(r.stopper_id), 'continuity', app.person_name(r.continuity_id), 'latest_safe', app.ro_latest(r)),
    'blocks', v_blocks, 'team', v_team,
    'items', (select coalesce(jsonb_agg(app.ro_item_row(m, i, r) order by k.sort_order), '[]'::jsonb) from public.ro_items i join public.ro_catalogue k on k.code = i.code where i.release_id = r.id),
    'processes', (select coalesce(jsonb_agg(jsonb_build_object('id', x.id, 'name', x.name, 'included', x.included, 'owner', app.person_name(x.owner_id), 'backup', app.person_name(x.backup_id), 'owner_id', x.owner_id, 'backup_id', x.backup_id, 'old_source', x.old_source, 'new_source', x.new_source, 'reason', x.reason, 'proposed_by', app.person_name(x.proposed_by), 'agreed_by', app.person_name(x.agreed_by), 'can_agree', v_open and v_mgt and not x.included and x.agreed_by is null and x.proposed_by <> m) order by not x.included, lower(x.name)), '[]'::jsonb) from public.ro_processes x where x.release_id = r.id and x.removed_at is null),
    'controls', (select coalesce(jsonb_agg(jsonb_build_object('process', c.process, 'source', c.source, 'kind', c.kind, 'from_at', c.from_at, 'until_at', c.until_at, 'by', app.person_name(c.set_by), 'reason', c.reason) order by lower(c.process), c.from_at desc), '[]'::jsonb) from public.ro_controls c where c.release_id = r.id),
    'loads', (select coalesce(jsonb_agg(app.ro_load_row(m, l) order by l.state in ('loaded', 'cancelled'), l.created_at desc), '[]'::jsonb) from public.ro_loads l where l.release_id = r.id and v_team),
    'defects', (select coalesce(jsonb_agg(app.ro_defect_row(x) order by x.state in ('closed', 'joined'), x.severity, x.ref), '[]'::jsonb) from public.ro_defects x where x.release_id = r.id and app.ro_reads_defect(m, x)),
    -- a training result is seen by the person, the observer and the people who answer for the release
    'trainees', (select coalesce(jsonb_agg(jsonb_build_object('id', e.id, 'person', app.person_name(e.person_id), 'part', e.part, 'is_backup', e.is_backup, 'mine', e.person_id = m, 'results', (select coalesce(jsonb_agg(jsonb_build_object('on', z.held_on, 'exercise', z.exercise, 'unaided', z.unaided, 'passed', z.passed, 'gaps', z.gaps, 'retrain_on', z.retrain_on, 'observer', app.person_name(z.observer_id), 'build', z.build) order by z.id desc), '[]'::jsonb) from public.ro_training z where z.trainee_id = e.id)) order by e.part, e.is_backup, app.person_name(e.person_id)), '[]'::jsonb) from public.ro_trainees e where e.release_id = r.id and e.removed_at is null and (v_lead or v_it or app.person_has_role(m, 'AUD') or e.person_id = m or exists (select 1 from public.ro_training z where z.trainee_id = e.id and z.observer_id = m))),
    'days', (select coalesce(jsonb_agg(jsonb_build_object('id', y.id, 'on', y.on_date, 'working', app.is_working_day(y.on_date), 'compared', y.compared, 'difference', y.difference, 'source', y.source, 'owner', app.person_name(y.owner_id), 'shows', y.shows, 'by', app.person_name(y.recorded_by), 'resolution', y.resolution, 'resolved_by', app.person_name(y.resolved_by), 'can_explain', y.difference is not null and y.resolved_at is null and (y.owner_id = m or v_lead) and r.state in ('preparing', 'deciding', 'hold', 'go')) order by y.on_date desc), '[]'::jsonb) from public.ro_days y where y.release_id = r.id and (v_team or y.owner_id = m)),
    'trial', app.ro_trial(r.id),
    'recoveries', (select coalesce(jsonb_agg(jsonb_build_object('id', c.id, 'incident_at', c.incident_at, 'point_at', c.point_at, 'restored_at', c.restored_at, 'lost', ceil(extract(epoch from c.incident_at - c.point_at) / 60), 'down', ceil(extract(epoch from c.restored_at - c.incident_at) / 60), 'fallback', c.fallback_minutes, 'manifest', c.manifest, 'external', c.external, 'unresolved', c.unresolved, 'document', app.ro_doc(m, c.document_id), 'by', app.person_name(c.recorded_by), 'confirmer', app.person_name(c.confirmer_id), 'state', c.state, 'note', c.confirm_note, 'can_confirm', c.state = 'open' and c.confirmer_id = m and r.state <> 'closed') order by c.recorded_at desc), '[]'::jsonb) from public.ro_recoveries c where c.release_id = r.id and (v_team or m in (c.recorded_by, c.confirmer_id))),
    'limits', jsonb_build_object('lost', app.policy_int('rollout.loss_minutes', 15), 'down', app.policy_int('rollout.recovery_minutes', 240)),
    'log', (select coalesce(jsonb_agg(jsonb_build_object('id', g.id, 'no', g.no, 'phase', g.phase, 'at', g.happened_at, 'what', g.what, 'authorizer', app.person_name(g.authorizer_id), 'external', g.external, 'by', app.person_name(g.recorded_by), 'record', g.settled_ref, 'proof', g.proof, 'settled_by', app.person_name(g.settled_by), 'settled_at', g.settled_at, 'own', g.recorded_by = m) order by g.no desc), '[]'::jsonb) from public.ro_log g where g.release_id = r.id and v_team),
    'stops', (select coalesce(jsonb_agg(jsonb_build_object('id', s.id, 'stopped_at', s.stopped_at, 'by', app.person_name(s.stopped_by), 'scope', s.scope, 'consequence', s.consequence, 'register', s.register, 'recovery', app.person_name(s.recovery_id), 'reopened_at', s.reopened_at, 'reopened_by', app.person_name(s.reopened_by), 'checks', s.checks, 'uncertainty', s.uncertainty) order by s.stopped_at desc), '[]'::jsonb) from public.ro_stops s where s.release_id = r.id),
    'decisions', (select coalesce(jsonb_agg(jsonb_build_object('id', q.id, 'round', q.round, 'revision', q.revision, 'mark', left(q.mark, 12), 'opened_by', app.person_name(q.opened_by), 'opened_at', q.opened_at, 'outcome', q.outcome, 'closed_at', q.closed_at, 'note', q.close_note, 'open_points', app.ro_open_points(q.snapshot -> 'open_points'), 'votes', (select coalesce(jsonb_agg(jsonb_build_object('person', app.person_name(v.person_id), 'choice', v.choice, 'duty', v.duty, 'note', v.note, 'at', v.at) order by v.at), '[]'::jsonb) from public.ro_votes v where v.decision_id = q.id)) order by q.round desc), '[]'::jsonb) from public.ro_decisions q where q.release_id = r.id and v_team),
    'can', jsonb_build_object('lead', v_lead, 'edit', v_lead and r.state in ('preparing', 'hold', 'go'), 'attempt', r.state in ('preparing', 'hold'), 'import', r.state in ('preparing', 'hold', 'go') and (v_it or v_lead or exists (select 1 from public.ro_items i join public.ro_catalogue k on k.code = i.code where i.release_id = r.id and k.kind = 'batch' and i.owner_id = m)), 'meeting', v_lead and (v_open or (r.state = 'go' and app.ro_moved(r))), 'vote', d.id is not null and v_mgt and not exists (select 1 from public.ro_votes where decision_id = d.id and person_id = m), 'start', r.state = 'go' and (v_it or v_lead), 'stop', r.state = 'live' and (v_lead or m in (r.stopper_id, r.support_id, r.support_backup_id)),
      'reopen', r.state = 'stopped' and v_mgt, 'close', (r.state in ('live', 'stopped') and v_mgt) or (r.state in ('preparing', 'deciding', 'hold', 'go') and v_lead), 'defect', r.state <> 'closed', 'recovery', r.state <> 'closed' and (v_it or v_lead), 'log', r.state <> 'closed' and (v_lead or v_owner or m in (r.continuity_id, r.stopper_id)), 'evidence', v_lead or v_it or app.person_has_role(m, 'AUD'), 'day', v_team and r.state in ('preparing', 'hold', 'go'), 'train', r.state not in ('closed', 'stopped')),
    'evidence_changed', (d.id is not null and md5(app.ro_snapshot(r)::text) <> d.mark) or (r.state = 'go' and app.ro_moved(r)),
    'history', case when v_team then app.history('ro_release', r.id, 60) else '[]'::jsonb end);
end $$;

create or replace function public.get_release_item(p_id uuid)
returns jsonb language plpgsql stable security definer set search_path = '' as $$
declare m uuid := app.current_person_id(); i public.ro_items; r public.ro_releases;
begin
  select * into i from public.ro_items where id = p_id; if m is null or i.id is null or not app.ro_reads(m, i.release_id) then return null; end if; select * into r from public.ro_releases where id = i.release_id;
  return jsonb_build_object('release', jsonb_build_object('id', r.id, 'ref', r.ref, 'title', r.title, 'revision', r.revision, 'build', r.build, 'state', r.state), 'item', app.ro_item_row(m, i, r),
    'runs', (select coalesce(jsonb_agg(jsonb_build_object('id', u.id, 'attempt', u.attempt, 'revision', u.revision, 'build', u.build, 'role', u.role_used, 'start', u.start_values, 'action', u.action, 'actual', u.actual, 'outcome', u.outcome, 'refusal', u.refusal, 'evidence', u.evidence, 'document', app.ro_doc(m, u.document_id), 'carried', u.carried_from is not null, 'tester', app.person_name(u.tester_id), 'at', u.performed_at, 'reviewer', app.person_name(u.reviewer_id), 'review', u.review, 'note', u.review_note, 'reviewed_at', u.reviewed_at, 'can_review', u.review = 'open' and u.reviewer_id = m and r.state in ('preparing', 'deciding', 'hold', 'go'), 'defects', (select coalesce(jsonb_agg(app.ro_defect_row(d) order by d.ref), '[]'::jsonb) from public.ro_defects d where d.run_id = u.id and app.ro_reads_defect(m, d))) order by u.attempt desc), '[]'::jsonb) from public.ro_runs u where u.item_id = i.id),
    'loads', (select coalesce(jsonb_agg(app.ro_load_row(m, l) order by l.created_at desc), '[]'::jsonb) from public.ro_loads l where l.item_id = i.id and app.ro_team(m, r.id)),
    'can', jsonb_build_object('attempt', r.state in ('preparing', 'hold') and i.included, 'import', r.state in ('preparing', 'hold', 'go') and i.included and (app.person_has_role(m, 'IT') or app.ro_leads(m, r) or i.owner_id = m), 'defect', r.state <> 'closed'), 'history', app.history('ro_item', i.id));
end $$;

create or replace function public.get_release_defect(p_id uuid)
returns jsonb language plpgsql stable security definer set search_path = '' as $$
declare m uuid := app.current_person_id(); d public.ro_defects; r public.ro_releases; v_live boolean;
begin
  select * into d from public.ro_defects where id = p_id; if m is null or d.id is null or not app.ro_reads_defect(m, d) then return null; end if; select * into r from public.ro_releases where id = d.release_id; v_live := r.state <> 'closed';
  return jsonb_build_object('defect', to_jsonb(d) || jsonb_build_object('owner', app.person_name(d.owner_id), 'reporter', app.person_name(d.reported_by), 'fixer', app.person_name(d.fixed_by), 'verifier', app.person_name(d.verifier_id), 'closer', app.person_name(d.closed_by), 'acceptor', app.person_name(d.accepted_by), 'same_as', (select jsonb_build_object('id', o.id, 'ref', o.ref) from public.ro_defects o where o.id = d.same_as_id)),
    'release', jsonb_build_object('id', r.id, 'ref', r.ref, 'title', r.title, 'build', r.build, 'state', r.state), 'test', (select jsonb_build_object('id', i.id, 'title', k.title, 'attempt', u.attempt) from public.ro_runs u join public.ro_items i on i.id = u.item_id join public.ro_catalogue k on k.code = i.code where u.id = d.run_id),
    'joined', (select coalesce(jsonb_agg(app.ro_defect_row(x) order by x.ref), '[]'::jsonb) from public.ro_defects x where x.same_as_id = d.id), 'others', (select coalesce(jsonb_agg(jsonb_build_object('value', x.id, 'label', x.ref || ' ' || x.title) order by x.ref), '[]'::jsonb) from public.ro_defects x where x.release_id = r.id and x.id <> d.id and x.state in ('open', 'fixed')),
    'can', jsonb_build_object('fix', v_live and d.state in ('open', 'accepted') and d.owner_id = m, 'retest', v_live and d.state = 'fixed' and d.verifier_id = m, 'accept', v_live and d.state = 'open' and d.severity in ('S3', 'S4') and app.person_has_role(m, 'MGT') and d.owner_id <> m and not m = any (d.owned_by), 'tester', v_live and d.state = 'fixed' and (d.owner_id = m or app.ro_leads(m, r)), 'install', r.state in ('live', 'stopped') and d.state = 'fixed' and d.fix_build <> r.build and (app.person_has_role(m, 'IT') or app.ro_leads(m, r)), 'regrade', v_live and d.state in ('open', 'fixed', 'accepted') and (d.owner_id = m or app.ro_leads(m, r)), 'join', v_live and d.state = 'open' and app.ro_leads(m, r)), 'history', app.history('ro_defect', d.id));
end $$;

-- A link is shown only to somebody whose own access opens the record.
create or replace function app.ro_opens(p_type text, p_id text)
returns boolean language plpgsql stable security definer set search_path = '' as $$
declare m uuid := app.current_person_id(); v uuid;
begin
  if p_type is null or p_type = 'hidden' or p_id is null then return false; end if; v := p_id::uuid;
  return coalesce(case when p_type = 'person' then app.person_has_role(m, 'MGT') or app.person_has_role(m, 'IT') when p_type = 'project' then app.can_read_project(v) when p_type = 'document' then app.can_read_document(v) when p_type = 'task' then app.can_read_task(v)
    when p_type = 'renewal' then app.can_read_renewal(v) when p_type = 'stock_item' then m is not null when p_type like 'stock%' then app.can_read_stock(replace(p_type, 'stock_', ''), v) when p_type like 'buy%' then app.can_read_buy(p_type, v) when p_type like 'com%' then app.can_read_com(p_type, v)
    when p_type = 'form_record' then app.can_read_form_record(v) when p_type = 'log' then app.can_read_log(v) when p_type = 'office_case' then app.can_read_office(m, v) when p_type = 'custody' then app.can_read_custody(v) end, false);
end $$;

create or replace function public.get_import(p_id uuid, p_state text default null, p_page int default 1)
returns jsonb language plpgsql stable security definer set search_path = '' as $$
declare m uuid := app.current_person_id(); l public.ro_loads; r public.ro_releases; v_live boolean; v_work boolean;
begin
  select * into l from public.ro_loads where id = p_id; if m is null or l.id is null or not app.ro_sees_rows(m, l) then return null; end if; select * into r from public.ro_releases where id = l.release_id;
  v_live := r.state in ('preparing', 'deciding', 'hold', 'go'); v_work := v_live and m <> l.reviewer_id;
  return jsonb_build_object('load', to_jsonb(l) || jsonb_build_object('owner', app.person_name(l.owner_id), 'reviewer', app.person_name(l.reviewer_id), 'custodian', app.person_name(l.custodian_id), 'creator', app.person_name(l.created_by), 'loader', app.person_name(l.loaded_by), 'document', app.ro_doc(m, l.document_id), 'batch', (select k.title from public.ro_items i join public.ro_catalogue k on k.code = i.code where i.id = l.item_id)),
    'release', jsonb_build_object('id', r.id, 'ref', r.ref, 'title', r.title), 'fields', app.ro_fields(l.target), 'counts', app.ro_counts(l.id), 'totals', app.ro_totals(l), 'blocks', case when l.state = 'staging' then to_jsonb(app.ro_load_blocks(l)) else '[]'::jsonb end,
    'rows', (select coalesce(jsonb_agg(jsonb_build_object('id', w.id, 'line', w.line_no, 'key', w.record_key, 'raw', w.raw, 'corrections', w.corrections, 'state', w.state, 'problem', w.problem, 'similar', (select jsonb_agg(a || jsonb_build_object('open', app.ro_opens(a ->> 'type', a ->> 'id'))) from jsonb_array_elements(case when jsonb_typeof(w.alike) = 'array' then w.alike end) a), 'open', app.ro_opens(w.target_type, w.target_id::text), 'decided', w.decided, 'reason', w.reason, 'by', app.person_name(w.settled_by), 'target_type', w.target_type, 'target_id', w.target_id, 'target_ref', w.target_ref, 'known', exists (select 1 from public.ro_keys k where k.source_system = l.source_system and k.record_key = w.record_key) and l.state <> 'loaded') order by w.line_no), '[]'::jsonb)
        from (select * from public.ro_rows where load_id = l.id and (p_state is null or state = p_state) order by line_no limit 50 offset (greatest(coalesce(p_page, 1), 1) - 1) * 50) w),
    'matching', (select count(*) from public.ro_rows where load_id = l.id and (p_state is null or state = p_state)),
    'aliases', (select coalesce(jsonb_agg(jsonb_build_object('id', a.id, 'kind', a.kind, 'value', a.value, 'label', a.target_label, 'state', a.state, 'by', app.person_name(a.proposed_by), 'decided_by', app.person_name(a.decided_by), 'note', a.note, 'can_decide', v_live and l.state in ('staging', 'signed') and a.load_id = l.id and a.state = 'proposed' and a.proposed_by <> m and (m in (l.owner_id, l.reviewer_id) or app.person_has_role(m, 'MGT'))) order by a.state <> 'proposed', a.proposed_at desc), '[]'::jsonb) from public.ro_aliases a where a.source_system = l.source_system),
    'tries', (select coalesce(jsonb_agg(jsonb_build_object('id', t.id, 'made', t.made, 'failed', t.failed, 'held', t.held, 'at', t.started_at, 'ms', (extract(epoch from t.finished_at - t.started_at) * 1000)::int, 'slowest_ms', t.slowest_ms, 'slowest_line', t.slowest_line, 'by', app.person_name(t.tried_by), 'counts', t.change_no = l.change_no and t.failed = 0 and t.held = 0) order by t.id desc), '[]'::jsonb) from public.ro_tries t where t.load_id = l.id),
    'need', app.policy_int('rollout.rehearsals', 2),
    'can', jsonb_build_object('work', v_work and l.state in ('staging', 'signed'), 'settle', v_work and (l.target <> 'suppliers' or app.stock_role(m, 'ACC') or app.is_authority_holder(m, 'FIN')), 'rehearse', v_work and l.state = 'staging' and exists (select 1 from public.ro_rows where load_id = l.id and state in ('ready', 'same', 'omitted')), 'sign', v_live and l.state = 'staging' and m = l.reviewer_id, 'load', v_work and l.state = 'signed', 'stop', v_live and l.state in ('staging', 'signed') and (m = l.created_by or app.ro_leads(m, r))), 'history', app.history('ro_load', l.id));
end $$;

-- The exact evidence of one meeting, to keep with the signed outcome.
create or replace function public.release_evidence(p_decision uuid)
returns jsonb language plpgsql stable security definer set search_path = '' as $$
declare m uuid := app.current_person_id(); d public.ro_decisions;
begin
  select * into d from public.ro_decisions where id = p_decision; if m is null or d.id is null or not (app.ro_leads(m, (select r from public.ro_releases r where r.id = d.release_id)) or app.person_has_role(m, 'IT') or app.person_has_role(m, 'AUD')) then return null; end if;
  return jsonb_build_object('round', d.round, 'revision', d.revision, 'opened_at', d.opened_at, 'outcome', d.outcome, 'mark', d.mark, 'evidence', d.snapshot, 'votes', (select coalesce(jsonb_agg(jsonb_build_object('person', app.person_name(v.person_id), 'choice', v.choice, 'duty', v.duty, 'note', v.note, 'at', v.at) order by v.at), '[]'::jsonb) from public.ro_votes v where v.decision_id = d.id));
end $$;

-- ---------------------------------------------------------------------------------------------
-- Catalogue, row level security and privileges
-- ---------------------------------------------------------------------------------------------
update public.form_definitions set entry_mode = 'native', native_path = '/rollout' where id in ('U05', 'U06', 'U07', 'U08');
do $$
declare t text; f record;
begin
  for t in select c.relname from pg_class c join pg_namespace n on n.oid = c.relnamespace where n.nspname = 'public' and c.relkind = 'r' and c.relname like 'ro\_%' loop
    execute format('alter table public.%I enable row level security', t); execute format('revoke all on public.%I from public, anon, authenticated, service_role', t); execute format('grant select on public.%I to service_role', t); end loop;
  for f in select p.oid::regprocedure as sig from pg_proc p join pg_namespace n on n.oid = p.pronamespace where n.nspname in ('app', 'public')
              and (p.proacl is null or exists (select 1 from aclexplode(p.proacl) a where a.grantee = 0) or (n.nspname = 'app' and p.proname in ('worker_tick_assist', 'my_work_assist', 'search_assist', 'person_can_read_document_office'))) loop
    execute 'revoke all on function ' || f.sig || ' from public, anon, authenticated, service_role'; end loop;
  for f in select p.oid::regprocedure as sig from pg_proc p join pg_namespace n on n.oid = p.pronamespace where n.nspname = 'public' and p.proname in ('record_controls', 'rollout_home', 'rollout_mine', 'get_release', 'get_release_item', 'get_release_defect', 'get_import', 'release_evidence', 'my_work', 'search') loop
    execute 'grant execute on function ' || f.sig || ' to authenticated'; end loop;
  grant execute on function public.worker_tick() to service_role;
end $$;
