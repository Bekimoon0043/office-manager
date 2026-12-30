-- 0039 Volume 14, part 2: receiving files, reading documents, review of each field
--
-- Rules carried here
--   * A receipt is given at once. Being received is not being filed, and being filed is not being approved.
--   * A file name is weak evidence. Two possible projects, or a conflict, are settled by a person with a reason.
--   * The same file twice gives two receipts and one record.
--   * Every field keeps the printed text beside the value. A doubtful date is never turned into a deadline.
--   * There is no "approve all". A finished reading only opens the next step of the owning workflow.

-- ---------------------------------------------------------------------------------------------
-- Receiving
-- ---------------------------------------------------------------------------------------------
create or replace function app.ai_hints(i public.ai_intakes)
returns jsonb language plpgsql stable security definer set search_path = '' as $$
declare v_text text; v_norm text; v_projects jsonb; v_same jsonb; v_twice jsonb; v_older jsonb; v_kind text; v_private boolean;
begin
  select concat_ws(' ', i.sender, i.note, string_agg(d.original_filename, ' ')) into v_text from public.ai_intake_files f join public.document_files d on d.id = f.file_id where f.intake_id = i.id;
  v_norm := coalesce(app.normalize(v_text), '');
  select coalesce(jsonb_agg(distinct p.id), '[]'::jsonb) into v_projects from public.projects p where p.stage not in ('draft', 'terminated', 'unsuccessful') and p.ref is not null
     and (position(app.normalize(p.ref) in v_norm) > 0 or (length(coalesce(app.normalize(p.name), '')) >= 6 and position(app.normalize(p.name) in v_norm) > 0) or (length(coalesce(app.normalize(p.client_name), '')) >= 6 and position(app.normalize(p.client_name) in v_norm) > 0)
       or (length(coalesce(app.normalize(p.external_contract_ref), '')) >= 4 and position(app.normalize(p.external_contract_ref) in v_norm) > 0));
  select coalesce(jsonb_agg(distinct v.document_id), '[]'::jsonb) into v_same from public.ai_intake_files f join public.document_files d on d.id = f.file_id join public.document_files o on o.sha256 = d.sha256 and o.id <> d.id and o.state = 'registered' and o.size_bytes is not distinct from d.size_bytes join public.document_revisions v on v.id = o.revision_id where f.intake_id = i.id and d.sha256 is not null;
  select coalesce(jsonb_agg(distinct g.intake_id), '[]'::jsonb) into v_twice from public.ai_intake_files f join public.document_files d on d.id = f.file_id join public.document_files o on o.sha256 = d.sha256 and o.id <> d.id join public.ai_intake_files g on g.file_id = o.id join public.ai_intakes q on q.id = g.intake_id where f.intake_id = i.id and q.id <> i.id and q.state in ('review', 'returned') and d.sha256 is not null;
  -- the same name with other contents may be a newer version. The person compares the contents.
  select coalesce(jsonb_agg(distinct v.document_id), '[]'::jsonb) into v_older from public.ai_intake_files f join public.document_files d on d.id = f.file_id join public.document_files o on lower(o.original_filename) = lower(d.original_filename) and o.id <> d.id and o.state = 'registered' and o.sha256 is distinct from d.sha256 join public.document_revisions v on v.id = o.revision_id where f.intake_id = i.id;
  v_kind := case when v_text ~* '(proforma|quotation|quote|\moffer)' then 'offer' when v_text ~* '(licen[cs]e|permit|insurance|policy)' then 'licence' when v_text ~* 'delivery' then 'delivery' when v_text ~* 'receipt' then 'receipt' when v_text ~* '(minutes|meeting)' then 'notes' when v_text ~* '(notice|claim)' then 'notice' when v_text ~* 'letter' then 'letter' when v_text ~* '(\mtag\M|nameplate|serial)' then 'tag' end;
  v_private := v_text ~* '(salary|payroll|passport|medical|sick|\mid card|bank account|bank details|employment contract|birth|marriage)';
  return jsonb_strip_nulls(jsonb_build_object('projects', v_projects, 'same', v_same, 'twice', v_twice, 'older', v_older, 'kind', v_kind, 'private', v_private,
    'conflict', i.project_id is not null and jsonb_array_length(v_projects) > 0 and not v_projects ? i.project_id::text));
end $$;

create or replace function app.ai_intake_owner(i public.ai_intakes)
returns uuid language sql stable security definer set search_path = '' as $$
  select x from (select x, 1 o from app.people_with_role('DOC') x where not i.sensitive union all select x, 2 from app.people_with_role('MGT') x) q order by o, x = i.submitted_by, x limit 1
$$;

create or replace function app.ai_intake_route(p_id uuid)
returns public.ai_intakes language plpgsql security definer set search_path = '' as $$
declare i public.ai_intakes; v_hints jsonb;
begin
  select * into i from public.ai_intakes where id = p_id; v_hints := case when app.ai_on('AI01') then app.ai_hints(i) else '{}'::jsonb end;
  -- a paper that looks personal is closed at once. Management can open it again, nobody has to ask for the protection.
  if (v_hints ->> 'private')::boolean and not i.sensitive then update public.ai_intakes set sensitive = true where id = i.id returning * into i; end if;
  update public.ai_intakes set hints = v_hints, state = 'review', owner_id = app.ai_intake_owner(i), due_at = app.ai_due() where id = i.id returning * into i;
  perform app.cancel_timers('ai_intake', i.id); perform app.set_timer('ai_intake', i.id, 'settle', 'overdue', i.due_at);
  if i.owner_id is not null then perform app.notify(i.owner_id, 'action', 'A received file waits for you', case when i.sensitive then 'Personal or sensitive' else 'Check where it belongs' end, 'ai_intake', i.id, i.ref, 'settle', 'intake:' || i.id::text || ':' || extract(epoch from i.due_at)::bigint::text, i.due_at); end if;
  return i;
end $$;

create or replace function app.ai_intake_files(p_actor uuid, p_intake uuid, p_files jsonb)
returns int language plpgsql security definer set search_path = '' as $$
declare x uuid; d public.document_files; n int; v_new int := 0;
begin
  select coalesce(max(page_no), 0) into n from public.ai_intake_files where intake_id = p_intake;
  for x in select value::uuid from jsonb_array_elements_text(coalesce(p_files, '[]'::jsonb)) loop
    select * into d from public.document_files where id = x for update;
    if not found or d.uploaded_by is distinct from p_actor or d.state <> 'pending' or d.revision_id is not null or exists (select 1 from public.ai_intake_files where file_id = x) then perform app.fail('invalid_input', 'An attachment is unavailable. Upload it again.'); end if;
    if not exists (select 1 from storage.objects o where o.bucket_id = d.bucket and o.name = d.storage_path) then perform app.fail('missing_evidence', 'An attachment has not finished uploading. Wait for the upload, then submit again.'); end if;
    n := n + 1; v_new := v_new + 1; insert into public.ai_intake_files (intake_id, file_id, page_no) values (p_intake, x, n); end loop;
  return v_new;
end $$;

create or replace function app.op_assist_send(p_actor uuid, p jsonb)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare i public.ai_intakes; v_project uuid := app.j_uuid(p, 'project_id');
begin
  perform app.require_fields(p, 'channel', 'file_ids'); if v_project is not null and not app.person_can_read_project(p_actor, v_project) then perform app.fail('not_found', 'This item is unavailable.'); end if;
  if app.j_text(p, 'kind_code') is not null and not exists (select 1 from public.ai_kinds where code = p ->> 'kind_code') then perform app.fail('invalid_input', 'Choose the kind of document.'); end if;
  insert into public.ai_intakes (ref, submitted_by, channel, sender, note, project_id, kind_code, sensitive) values (app.next_ref('intake', 'LC-RF', 6), p_actor, btrim(p ->> 'channel'), app.j_text(p, 'sender'), app.j_text(p, 'note'), v_project, app.j_text(p, 'kind_code'), app.j_bool(p, 'sensitive')) returning * into i;
  if app.ai_intake_files(p_actor, i.id, p -> 'file_ids') = 0 then perform app.fail('missing_fields', 'Attach the file.'); end if;
  i := app.ai_intake_route(i.id); perform app.log_event(p_actor, 'AI01.RECEIVE', 'ai_intake', i.id, i.ref, i.project_id, null, 'review', null, null, jsonb_build_object('channel', i.channel, 'files', (select count(*) from public.ai_intake_files where intake_id = i.id)));
  return jsonb_build_object('intake_id', i.id, 'ref', i.ref, 'state', i.state);
end $$;

create or replace function app.ai_intake_get(p_actor uuid, p jsonb, p_states text[], p_settle boolean default true)
returns public.ai_intakes language plpgsql security definer set search_path = '' as $$
declare i public.ai_intakes;
begin
  select * into i from public.ai_intakes where id = app.j_uuid(p, 'intake_id') for update; if not found or not app.can_read_intake(p_actor, i) then perform app.fail('not_found', 'This item is unavailable.'); end if;
  if p_settle and not app.may_settle_intake(p_actor, i) then perform app.fail('forbidden', case when i.sensitive then 'Management settles a personal or sensitive paper.' else 'Document control decides where a file belongs.' end); end if;
  if not i.state = any (p_states) then perform app.fail('invalid_transition', 'This file is already settled.'); end if; return i;
end $$;
create or replace function app.ai_intake_close(p_actor uuid, i public.ai_intakes, p_state text, p_doc uuid, p_note text)
returns void language plpgsql security definer set search_path = '' as $$
begin
  update public.ai_intakes set state = p_state, document_id = p_doc, revision_id = (select current_revision_id from public.documents where id = p_doc), settled_by = p_actor, settled_at = now(), settle_note = nullif(btrim(p_note), ''), due_at = null, question = null where id = i.id;
  perform app.cancel_timers('ai_intake', i.id); perform app.close_inbox('ai_intake', i.id); perform app.resolve_exception_case('intake:' || i.id::text, p_actor, 'The file was settled.');
  perform app.log_event(p_actor, 'AI01.' || upper(p_state), 'ai_intake', i.id, i.ref, i.project_id, i.state, p_state, null, p_note, jsonb_build_object('document_id', p_doc));
  if i.submitted_by <> p_actor then perform app.notify(i.submitted_by, 'info', case p_state when 'filed' then 'Your file is filed' when 'same' then 'Your file was already on record' else 'Your file was not kept' end, i.ref, 'ai_intake', i.id, i.ref, 'result', 'intake-result:' || i.id::text); end if;
end $$;

-- Files that wait here belong to the intake. Nobody attaches them elsewhere, and the settler attaches them on behalf of the sender.
alter function app.attach_files(uuid, uuid, jsonb) rename to attach_files_own;
create or replace function app.attach_files(p_actor uuid, p_revision uuid, p_file_ids jsonb)
returns int language plpgsql security definer set search_path = '' as $$
declare i public.ai_intakes; v_held int; v_all int := jsonb_array_length(coalesce(p_file_ids, '[]'::jsonb));
begin
  select count(*) into v_held from public.ai_intake_files where file_id::text in (select jsonb_array_elements_text(coalesce(p_file_ids, '[]'::jsonb))); if v_held = 0 then return app.attach_files_own(p_actor, p_revision, p_file_ids); end if;
  select q.* into i from public.ai_intakes q join public.ai_intake_files f on f.intake_id = q.id where f.file_id::text in (select jsonb_array_elements_text(p_file_ids)) limit 1;
  if v_held <> v_all or current_setting('app.intake', true) is distinct from i.id::text then perform app.fail('policy_hold', 'This file waits in ' || i.ref || '. Settle it there.'); end if;
  return app.attach_files_own(i.submitted_by, p_revision, p_file_ids);
end $$;

create or replace function app.op_assist_file(p_actor uuid, p jsonb)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare i public.ai_intakes := app.ai_intake_get(p_actor, p, array['review', 'returned']); r jsonb; v_files jsonb; v_doc uuid := app.j_uuid(p, 'document_id'); v_project uuid := app.j_uuid(p, 'project_id'); d public.documents; v_job jsonb; v_kind text := coalesce(app.j_text(p, 'kind_code'), i.kind_code); v_guess jsonb := coalesce(i.hints -> 'projects', '[]'::jsonb); u public.document_files;
begin
  if jsonb_array_length(coalesce(i.hints -> 'same', '[]'::jsonb)) > 0 and app.j_text(p, 'reason') is null then perform app.fail('duplicate', 'An identical file is already on record. Link it to that record, or say why a second record is needed.'); end if;
  if v_doc is not null then
    select * into d from public.documents where id = v_doc; if not found or not app.person_can_read_document(p_actor, v_doc) then perform app.fail('not_found', 'This record is unavailable.'); end if; if d.kind <> 'incoming' then perform app.fail('invalid_input', 'Our own drafts get a new version from their author.'); end if; v_project := d.project_id;
  end if;
  if (coalesce((i.hints ->> 'conflict')::boolean, false) or jsonb_array_length(v_guess) > 1 or (i.project_id is not null and i.project_id is distinct from v_project)) and app.j_text(p, 'reason') is null then perform app.fail('missing_fields', 'More than one project is possible, or the details disagree. Say why you chose this place.'); end if;
  select jsonb_agg(file_id order by page_no) into v_files from public.ai_intake_files where intake_id = i.id; perform set_config('app.intake', i.id::text, true);
  if v_doc is not null then
    perform app.require_fields(p, 'change_reason'); r := app.op_document_new_revision(p_actor, jsonb_build_object('document_id', v_doc, 'change_reason', p ->> 'change_reason', 'source_revision', p ->> 'source_revision', 'file_ids', v_files));
  else
    perform app.require_fields(p, 'title', 'filing_class');
    r := app.op_document_register(p_actor, jsonb_strip_nulls(jsonb_build_object('title', p ->> 'title', 'filing_class', p ->> 'filing_class', 'project_id', v_project, 'owner_id', coalesce(app.j_text(p, 'owner_id'), p_actor::text), 'kind', 'incoming', 'originating_party', coalesce(app.j_text(p, 'originating_party'), i.sender), 'external_ref', app.j_text(p, 'external_ref'), 'source_revision', app.j_text(p, 'source_revision'), 'received_at', i.received_at, 'access_class', case when i.sensitive then 'LIMITED' else app.j_text(p, 'access_class') end, 'file_ids', v_files)));
    v_doc := (r ->> 'document_id')::uuid;
  end if;
  perform set_config('app.intake', '', true); update public.ai_intakes set project_id = v_project where id = i.id returning * into i; perform app.ai_intake_close(p_actor, i, 'filed', v_doc, p ->> 'reason');
  if v_kind is not null and not app.j_bool(p, 'no_reading') and (select kind from public.documents where id = v_doc) = 'incoming' then v_job := app.ai_start(p_actor, v_doc, v_kind, null, null); end if;
  return jsonb_strip_nulls(jsonb_build_object('intake_id', i.id, 'document_id', v_doc, 'ref', (select ref from public.documents where id = v_doc), 'job_id', v_job ->> 'job_id'));
end $$;

create or replace function app.op_assist_same(p_actor uuid, p jsonb)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare i public.ai_intakes := app.ai_intake_get(p_actor, p, array['review', 'returned']); v_doc uuid := app.j_uuid(p, 'document_id');
begin
  perform app.require_fields(p, 'document_id'); if not app.person_can_read_document(p_actor, v_doc) then perform app.fail('not_found', 'This record is unavailable.'); end if;
  if not coalesce(i.hints -> 'same', '[]'::jsonb) ? v_doc::text then perform app.require_fields(p, 'reason'); end if;
  perform app.ai_intake_close(p_actor, i, 'same', v_doc, coalesce(app.j_text(p, 'reason'), 'The files are identical.')); return jsonb_build_object('intake_id', i.id, 'document_id', v_doc);
end $$;
create or replace function app.op_assist_ask_sender(p_actor uuid, p jsonb)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare i public.ai_intakes := app.ai_intake_get(p_actor, p, array['review']); v_due timestamptz := app.report_cutoff(app.j_date(p, 'due_on'));
begin
  perform app.require_fields(p, 'question', 'due_on'); if v_due < now() then perform app.fail('invalid_input', 'The date must be in the future.'); end if;
  update public.ai_intakes set state = 'returned', question = btrim(p ->> 'question'), due_at = v_due where id = i.id; perform app.cancel_timers('ai_intake', i.id); perform app.set_timer('ai_intake', i.id, 'settle', 'overdue', v_due); perform app.close_inbox('ai_intake', i.id, 'settle');
  perform app.notify(i.submitted_by, 'action', 'A question about the file you sent', p ->> 'question', 'ai_intake', i.id, i.ref, 'answer', 'intake-ask:' || i.id::text || ':' || extract(epoch from now())::bigint::text, v_due); perform app.log_event(p_actor, 'AI01.ASK', 'ai_intake', i.id, i.ref, i.project_id, 'review', 'returned', null, p ->> 'question'); return jsonb_build_object('intake_id', i.id);
end $$;
create or replace function app.op_assist_answer_file(p_actor uuid, p jsonb)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare i public.ai_intakes := app.ai_intake_get(p_actor, p, array['returned'], false); v_project uuid := app.j_uuid(p, 'project_id');
begin
  if p_actor <> i.submitted_by then perform app.fail('forbidden', 'The person who sent the file answers.'); end if; perform app.require_fields(p, 'text'); if v_project is not null and not app.person_can_read_project(p_actor, v_project) then perform app.fail('not_found', 'This item is unavailable.'); end if;
  perform app.ai_intake_files(p_actor, i.id, p -> 'file_ids'); update public.ai_intakes set note = concat_ws(E'\n', note, btrim(p ->> 'text')), project_id = coalesce(v_project, project_id), question = null where id = i.id;
  perform app.close_inbox('ai_intake', i.id, 'answer'); perform app.log_event(p_actor, 'AI01.ANSWER', 'ai_intake', i.id, i.ref, i.project_id, 'returned', 'review', null, p ->> 'text'); i := app.ai_intake_route(i.id); return jsonb_build_object('intake_id', i.id);
end $$;
create or replace function app.op_assist_discard(p_actor uuid, p jsonb)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare i public.ai_intakes := app.ai_intake_get(p_actor, p, array['review', 'returned'], (select submitted_by from public.ai_intakes where id = app.j_uuid(p, 'intake_id')) is distinct from p_actor);
begin perform app.require_fields(p, 'reason'); perform app.ai_intake_close(p_actor, i, 'withdrawn', null, p ->> 'reason'); return jsonb_build_object('intake_id', i.id); end $$;

-- A record in the wrong project: closed first, traced, then corrected by document control or management.
create or replace function app.op_assist_misfiled(p_actor uuid, p jsonb)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare d public.documents; v_seen jsonb; v_could jsonb; v_owner uuid;
begin
  perform app.require_fields(p, 'document_id', 'reason'); select * into d from public.documents where id = app.j_uuid(p, 'document_id') for update; if not found or not app.person_can_read_document(p_actor, d.id) then perform app.fail('not_found', 'This record is unavailable.'); end if;
  if exists (select 1 from public.exceptions where dedupe_key = 'misfiled:' || d.id::text and state = 'open') then perform app.fail('duplicate', 'This record is already closed and waits for its correction.'); end if;
  select coalesce(jsonb_agg(distinct app.person_name(x)), '[]'::jsonb) into v_seen from (select actor_id x from public.events where action = 'FILE.OPEN' and subject_id = d.id union select r.person_id from public.document_issue_recipients r join public.document_issues q on q.id = r.issue_id where q.document_id = d.id) q where x is not null;
  -- opening an ordinary project file is not logged, so everybody who could open it is named as well
  select coalesce(jsonb_agg(app.person_name(id) order by app.person_name(id)), '[]'::jsonb) into v_could from public.people where app.person_is_active(id) and app.person_can_read_document(id, d.id);
  update public.documents set access_class = 'LIMITED', version = version + 1 where id = d.id; select x into v_owner from app.people_with_role('DOC') x where x <> p_actor limit 1;
  perform app.log_event(p_actor, 'D.MISFILED', 'document', d.id, d.ref, d.project_id, d.access_class, 'LIMITED', null, p ->> 'reason', jsonb_build_object('recipients', v_seen, 'could_open', v_could));
  perform app.raise_exception_case('misfiled', 'document', d.id, d.ref, d.project_id, 'A record may be in the wrong place. It is closed until it is checked.', 'Document control or management moves it, or opens it again. People who received it, opened it or could open it are listed in its history.', 'misfiled:' || d.id::text, v_owner);
  if v_owner is not null then perform app.notify(v_owner, 'action', 'Check a record that may be in the wrong place', d.ref, 'document', d.id, d.ref, 'misfiled', 'misfiled:' || d.id::text || ':' || (d.version + 1)::text); end if;
  return jsonb_build_object('document_id', d.id, 'recipients', v_seen, 'could_open', v_could);
end $$;
create or replace function app.op_assist_move(p_actor uuid, p jsonb)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare d public.documents; fc public.filing_classes; v_project uuid := app.j_uuid(p, 'project_id'); v_access text;
begin
  perform app.require_fields(p, 'document_id', 'filing_class', 'reason'); select * into d from public.documents where id = app.j_uuid(p, 'document_id') for update; if not found then perform app.fail('not_found', 'This record is unavailable.'); end if;
  if not (app.person_has_role(p_actor, 'MGT') or app.person_has_role(p_actor, 'DOC')) then perform app.fail('forbidden', 'Document control or management corrects the place of a record.'); end if;
  if not exists (select 1 from public.exceptions where dedupe_key = 'misfiled:' || d.id::text and state = 'open') then perform app.fail('invalid_transition', 'Report the record as misplaced first. That closes it and traces who received it.'); end if;
  select * into fc from public.filing_classes where code = p ->> 'filing_class' or short_code = p ->> 'filing_class'; if not found then perform app.fail('invalid_input', 'Choose a filing class.'); end if;
  if (fc.scope_kind = 'company') <> (v_project is null) then perform app.fail('invalid_input', 'A project record stays in project classes and a company record in company classes.'); end if; if v_project is not null and not app.person_may_file(p_actor, v_project) then perform app.fail('forbidden', 'You cannot file records in this project.'); end if;
  if v_project is distinct from d.project_id and exists (select 1 from public.document_issues where document_id = d.id and status = 'current') then perform app.fail('policy_hold', 'This record is issued for use. Withdraw the issue first, so that the holders are told.'); end if;
  v_access := coalesce(app.j_text(p, 'access_class'), fc.access_class); if v_access not in ('TEAM', 'COST', 'LIMITED') or (fc.access_class = 'COST' and v_access = 'TEAM') or (fc.access_class = 'LIMITED' and v_access <> 'LIMITED') then perform app.fail('invalid_input', 'Access can be narrowed but not widened beyond the filing class.'); end if;
  update public.documents set project_id = v_project, filing_class_code = fc.code, access_class = v_access, version = version + 1 where id = d.id;
  -- open readings went to people of the old place
  update public.ai_jobs set state = 'superseded', recheck = 'The record was moved.' where document_id = d.id and state in ('received', 'review', 'returned', 'verified');
  perform app.close_inbox('ai_job', j.id) from public.ai_jobs j where j.document_id = d.id and j.state = 'superseded';
  perform app.log_event(p_actor, 'D.MOVE', 'document', d.id, d.ref, v_project, (select ref from public.projects where id = d.project_id), (select ref from public.projects where id = v_project), null, p ->> 'reason', jsonb_build_object('class_before', d.filing_class_code, 'class_after', fc.code));
  perform app.resolve_exception_case('misfiled:' || d.id::text, p_actor, btrim(p ->> 'reason')); perform app.close_inbox('document', d.id, 'misfiled'); return jsonb_build_object('document_id', d.id);
end $$;

-- ---------------------------------------------------------------------------------------------
-- Reading a filed document
-- ---------------------------------------------------------------------------------------------
-- Turns printed text into a value only when there is one possible meaning.
create or replace function app.ai_value(p_kind text, p_text text)
returns jsonb language plpgsql immutable set search_path = '' as $$
declare t text := btrim(coalesce(p_text, '')); m text[]; a int; b int; d date;
begin
  if t = '' then return jsonb_build_object('doubt', 'Nothing was read.'); end if;
  if p_kind = 'date' then
    if t ~ '^\d{4}-\d{2}-\d{2}$' then begin d := t::date; return jsonb_build_object('value', d); exception when others then return jsonb_build_object('doubt', 'This date does not exist.'); end; end if;
    m := regexp_match(t, '^(\d{1,2})[./ -](\d{1,2})[./ -](\d{4})$'); if m is null then return jsonb_build_object('doubt', 'Check the date and the calendar.'); end if;
    a := m[1]::int; b := m[2]::int; if a <= 12 and b <= 12 and a <> b then return jsonb_build_object('doubt', 'Day and month can be read both ways. Check the date order and the calendar.'); end if;
    begin d := make_date(m[3]::int, case when a > 12 then b else a end, case when a > 12 then a else b end); return jsonb_build_object('value', d); exception when others then return jsonb_build_object('doubt', 'This date does not exist.'); end;
  elsif p_kind = 'number' then
    t := replace(replace(t, ',', ''), ' ', ''); if t ~ '^-?\d+(\.\d+)?$' then return jsonb_build_object('value', app.num_text(t::numeric)); end if; return jsonb_build_object('doubt', 'Check the number.');
  elsif p_kind = 'currency' then
    t := upper(t); t := case when t in ('BIRR', 'BR') then 'ETB' when t = '$' then '' else t end; if t ~ '^[A-Z]{3}$' then return jsonb_build_object('value', t); end if; return jsonb_build_object('doubt', 'Enter the three letters of the currency.');
  end if;
  return jsonb_build_object('value', t);
end $$;

create or replace function app.ai_defs(p_kind text)
returns table (key text, label text, kind text, required boolean, line boolean, pos bigint) language sql stable security definer set search_path = '' as $$
  select x ->> 'key', x ->> 'label', x ->> 'kind', coalesce((x ->> 'required')::boolean, false), coalesce((x ->> 'line')::boolean, false), o from public.ai_kinds k, jsonb_array_elements(k.fields) with ordinality z(x, o) where k.code = p_kind
$$;

create or replace function app.ai_tell(p_job uuid)
returns void language plpgsql security definer set search_path = '' as $$
declare j public.ai_jobs; k public.ai_kinds;
begin
  select * into j from public.ai_jobs where id = p_job; select * into k from public.ai_kinds where code = j.kind_code;
  perform app.cancel_timers('ai_job', j.id); perform app.set_timer('ai_job', j.id, 'settle', 'overdue', j.due_at);
  if j.owner_id is null then perform app.raise_exception_case('ai_owner', 'ai_job', j.id, j.ref, j.project_id, 'Nobody is named to check a document: ' || k.label, 'Name a person with the role ' || k.role_code || ', then pass the document on.', 'ai-owner:' || j.id::text); return; end if;
  perform app.notify(j.owner_id, case when j.kind_code = 'notice' then 'alert' else 'action' end, case when j.kind_code = 'notice' then 'A client letter may contain a deadline. Read it today' else 'Check the details of a document' end, k.label, 'ai_job', j.id, j.ref, 'review', 'ai-job:' || j.id::text || ':' || j.version::text || ':' || j.owner_id::text, j.due_at);
end $$;

create or replace function app.ai_lines(p_job uuid, p_kind text, p_row int)
returns void language sql security definer set search_path = '' as $$ insert into public.ai_fields (job_id, row_no, key) select p_job, p_row, f.key from app.ai_defs(p_kind) f where f.line = (p_row > 0) on conflict do nothing $$;

create or replace function app.ai_start(p_actor uuid, p_document uuid, p_kind text, p_owner uuid, p_renewal uuid)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare d public.documents; k public.ai_kinds; s public.ai_services; c public.ai_configs; j public.ai_jobs; v_key text; v_provider uuid; v_owner uuid; o public.ai_jobs;
begin
  select * into d from public.documents where id = p_document; select * into k from public.ai_kinds where code = p_kind; if k.code is null then perform app.fail('invalid_input', 'Choose the kind of document.'); end if;
  if d.current_revision_id is null or not app.revision_is_evidence(d.current_revision_id) then perform app.fail('missing_evidence', 'The record needs a registered file.'); end if;
  select * into s from public.ai_services where code = k.service_code; select * into c from public.ai_configs where id = s.config_id;
  v_key := concat_ws(':', s.code, d.current_revision_id, 'read', k.code, 'v' || c.version); perform pg_advisory_xact_lock(hashtextextended(v_key, 0));
  select * into j from public.ai_jobs where retry_key = v_key and state <> 'superseded'; if found then return jsonb_build_object('job_id', j.id, 'ref', j.ref, 'existing', true); end if;
  for o in select * from public.ai_jobs where document_id = d.id and kind_code = k.code and state in ('received', 'review', 'returned', 'verified') loop update public.ai_jobs set state = 'superseded', lease = null where id = o.id; perform app.cancel_timers('ai_job', o.id); perform app.close_inbox('ai_job', o.id); perform app.ai_note(o.id, null, p_actor, 'replaced'); end loop;
  v_provider := app.ai_model_for(s.code, d.access_class); v_owner := p_owner;
  if v_owner is null or not app.person_can_read_document(v_owner, d.id) then v_owner := coalesce(app.ai_role(k.role_code, d.project_id, d.id), app.ai_role('PM', d.project_id, d.id)); if v_owner is null then v_owner := case when p_actor is not null and app.person_is_active(p_actor) and app.person_can_read_document(p_actor, d.id) then p_actor end; end if; end if;
  insert into public.ai_jobs (ref, retry_key, service_code, kind_code, purpose, document_id, revision_id, project_id, renewal_id, requested_by, owner_id, due_at, state, mode, stage, config_id, provider_id, model, rule_version, next_try_at, prepared_at)
  values (app.next_ref('ai_job', 'LC-DR', 6), v_key, s.code, k.code, 'read', d.id, d.current_revision_id, d.project_id, p_renewal, p_actor, v_owner, case when k.code = 'notice' then app.report_cutoff(app.business_date() + case when now() > app.report_cutoff(app.business_date()) - interval '1 hour' then 1 else 0 end) else app.ai_due() end,
    case when v_provider is null then 'review' else 'received' end, case when v_provider is null then 'person' else 'model' end, case when v_provider is null then 'prepared' else 'received' end, c.id, v_provider, (select model from public.ai_providers where id = v_provider), app.ai_rules(), case when v_provider is not null then now() end, case when v_provider is null then now() end) returning * into j;
  perform app.ai_lines(j.id, k.code, 0); perform app.ai_lines(j.id, k.code, 1); perform app.log_event(p_actor, 'AI.READ', 'ai_job', j.id, j.ref, j.project_id, null, j.state, null, null, jsonb_build_object('document', d.ref, 'kind', k.label, 'version', c.version));
  -- a possible contract deadline never waits for the service
  if j.state = 'review' or k.code = 'notice' then perform app.ai_tell(j.id); end if; return jsonb_build_object('job_id', j.id, 'ref', j.ref);
end $$;

create or replace function app.op_assist_read(p_actor uuid, p jsonb)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare v_doc uuid := app.j_uuid(p, 'document_id'); v_renewal uuid := app.j_uuid(p, 'renewal_id');
begin
  perform app.require_fields(p, 'document_id', 'kind_code'); if not app.person_can_read_document(p_actor, v_doc) then perform app.fail('not_found', 'This record is unavailable.'); end if;
  if v_renewal is not null and not app.person_can_read_renewal(p_actor, v_renewal) then perform app.fail('not_found', 'This item is unavailable.'); end if; if app.j_uuid(p, 'owner_id') is not null and not app.person_can_read_document(app.j_uuid(p, 'owner_id'), v_doc) then perform app.fail('invalid_input', 'This person cannot open the record.'); end if;
  return app.ai_start(p_actor, v_doc, p ->> 'kind_code', app.j_uuid(p, 'owner_id'), v_renewal);
end $$;

create or replace function app.ai_to_person(p_job uuid, p_why text)
returns void language plpgsql security definer set search_path = '' as $$
begin
  update public.ai_jobs set state = 'review', mode = 'person', error_kind = p_why, lease = null, lease_until = null, next_try_at = null, prepared_at = now(), version = version + 1 where id = p_job and state = 'received'; if found then perform app.ai_note(p_job, null, null, 'to_person', null, null, p_why); perform app.ai_tell(p_job); end if;
end $$;

-- What the rules found. stop = cannot be finished, differs = needs a written reason, note = good to know.
create or replace function app.ai_checks(j public.ai_jobs)
returns jsonb language plpgsql stable security definer set search_path = '' as $$
declare v jsonb := '[]'::jsonb; f jsonb; r record; v_sum numeric; v_lines int; v_part int; n numeric; t text; r_name text; r_ref text; v_renewal uuid;
begin
  if not app.ai_on('AI04') then return jsonb_build_array(jsonb_build_object('state', 'note', 'text', 'The automatic comparison is paused. Compare the values yourself.')); end if;
  select coalesce(jsonb_object_agg(key, coalesce(final, case when state = 'open' then proposed end)), '{}'::jsonb) into f from public.ai_fields where job_id = j.id and row_no = 0;
  if j.kind_code = 'offer' then
    -- quantity times price, against the stated total. Both values stay as printed.
    select count(*), count(*) filter (where q is null or p is null), sum(q * p) into v_lines, v_part, v_sum from (select x.row_no, max(case when x.key = 'quantity' then app.ai_num(x) end) q, max(case when x.key = 'unit_price' then app.ai_num(x) end) p from public.ai_fields x where x.job_id = j.id and x.row_no > 0 group by x.row_no having bool_or(coalesce(x.final, case when x.state = 'open' then x.proposed end) is not null)) z;
    n := (app.ai_value('number', f ->> 'total') ->> 'value')::numeric;
    if v_lines > 0 and v_part = 0 and n is not null then
      if n = v_sum then v := v || jsonb_build_object('state', 'ok', 'text', 'The lines add up to the stated total: ' || app.ai_say(n) || '.');
      else v := v || jsonb_build_object('state', 'differs', 'text', 'The lines add up to ' || app.ai_say(v_sum) || ', but the offer states ' || app.ai_say(n) || '. The difference is ' || app.ai_say(abs(v_sum - n)) || '. Keep both values and ask the supplier for a correction.'); end if;
    else v := v || jsonb_build_object('state', 'note', 'text', 'The total cannot be compared yet. A quantity, a price or the total is missing.'); end if;
    if f ->> 'factory' is null then v := v || jsonb_build_object('state', 'note', 'text', 'No factory is named. The purchase rule for named factories is checked in the purchase and is not lifted here.'); end if;
    if f ->> 'expires_on' is null then v := v || jsonb_build_object('state', 'note', 'text', 'No end date is stated. Validity is unknown.'); end if; if f ->> 'tax_basis' is null then v := v || jsonb_build_object('state', 'note', 'text', 'Tax is not stated. It stays unknown.'); end if;
    for r in select q.ref from public.ai_jobs q join public.ai_fields a on a.job_id = q.id and a.key = 'quote_no' join public.ai_fields b on b.job_id = q.id and b.key = 'supplier' where q.kind_code = 'offer' and q.id <> j.id and q.document_id <> j.document_id and q.state in ('verified', 'applied') and app.normalize(a.final) = app.normalize(f ->> 'quote_no') and app.normalize(b.final) = app.normalize(f ->> 'supplier')
             union select o.ref from public.buy_offers o join public.buy_suppliers s on s.id = o.supplier_id where o.document_id <> j.document_id and app.normalize(o.quote_no) = app.normalize(f ->> 'quote_no') and app.normalize(f ->> 'supplier') in (app.normalize(s.legal_name), app.normalize(s.trading_name)) loop
      v := v || jsonb_build_object('state', 'differs', 'text', 'This offer number of the same supplier is already on record as ' || r.ref || '. It is one offer, not two.'); end loop;
  elsif j.kind_code = 'licence' then
    v_renewal := coalesce(j.renewal_id, (select x.renewal_id from public.renewal_revisions x where app.normalize(x.instrument_no) = app.normalize(f ->> 'instrument_no') order by x.proposed_at desc limit 1));
    if v_renewal is null then v := v || jsonb_build_object('state', 'note', 'text', 'No renewal has this document number. Choose the right renewal in the next step.');
    else select q.ref, x.entity_name into r_ref, r_name from public.renewals q left join public.renewal_revisions x on x.renewal_id = q.id and x.state in ('verified', 'superseded') where q.id = v_renewal order by (x.state = 'verified') desc nulls last, x.revision_no desc limit 1;
      if r_name is not null and f ->> 'entity_name' is not null and app.normalize(r_name) is distinct from app.normalize(f ->> 'entity_name') then v := v || jsonb_build_object('state', 'stop', 'key', 'entity_name', 'text', 'The document names ' || (f ->> 'entity_name') || '. The renewal ' || r_ref || ' belongs to ' || r_name || '. Return it for correction. The expiry date on record does not change.');
      elsif r_name is not null and f ->> 'entity_name' is not null then v := v || jsonb_build_object('state', 'ok', 'text', 'The name matches the renewal ' || r_ref || '.'); end if; end if;
    t := app.ai_value('date', f ->> 'expiry_date') ->> 'value'; if t is not null and t::date < app.business_date() then v := v || jsonb_build_object('state', 'differs', 'text', 'This document has already expired.'); end if;
    if t is not null and t::date <= (app.ai_value('date', f ->> 'effective_date') ->> 'value')::date then v := v || jsonb_build_object('state', 'stop', 'key', 'expiry_date', 'text', 'The document ends before it starts.'); end if;
  elsif j.kind_code = 'receipt' then v := v || jsonb_build_object('state', 'note', 'text', 'A receipt proves that papers were handed in. The renewal stays open and its expiry date does not change.');
  elsif j.kind_code = 'notice' then v := v || jsonb_build_object('state', 'note', 'text', 'This is a possible notice only. The contract owner checks the clause and the date before it counts.');
  elsif j.kind_code = 'letter' then v := v || jsonb_build_object('state', 'note', 'text', 'A letter changes no scope, price or date by itself. Those need their own decision.');
  elsif j.kind_code = 'notes' then v := v || jsonb_build_object('state', 'note', 'text', 'These are suggestions. They become tasks only when the chair confirms the minutes.');
  elsif j.kind_code = 'site' then v := v || jsonb_build_object('state', 'note', 'text', 'Fitted is not accepted. Progress changes only with an accepted inspection.');
  elsif j.kind_code = 'tag' then
    if exists (select 1 from public.ai_fields where job_id = j.id and key = 'serial' and state = 'unreadable') then v := v || jsonb_build_object('state', 'note', 'text', 'The serial number cannot be read. Keep the unit apart as a temporary observation until somebody checks it.'); end if;
    for r in select b.ref, i.name from public.stock_batches b join public.stock_items i on i.id = b.item_id where app.normalize(b.serial) = app.normalize(f ->> 'serial') loop v := v || jsonb_build_object('state', 'differs', 'text', 'This serial number is already on record: ' || r.ref || ', ' || r.name || '. The storekeeper compares the unit.'); end loop;
  end if;
  if j.recheck is not null then v := jsonb_build_array(jsonb_build_object('state', 'note', 'text', j.recheck)) || v; end if; return v;
end $$;
create or replace function app.ai_num(x public.ai_fields)
returns numeric language sql stable security definer set search_path = '' as $$ select (app.ai_value('number', coalesce(x.final, case when x.state = 'open' then x.proposed end)) ->> 'value')::numeric $$;

create or replace function app.ai_job_get(p_actor uuid, p jsonb, p_states text[])
returns public.ai_jobs language plpgsql security definer set search_path = '' as $$
declare j public.ai_jobs;
begin
  select * into j from public.ai_jobs where id = app.j_uuid(p, 'job_id') for update; if not found or not app.can_read_job(p_actor, j) then perform app.fail('not_found', 'This item is unavailable.'); end if;
  if j.state = 'superseded' then perform app.fail('stale_version', 'A newer version of this document replaced this reading.'); end if; if not j.state = any (p_states) then perform app.fail('invalid_transition', 'This step is already done.'); end if; return j;
end $$;
create or replace function app.may_review_job(p_actor uuid, j public.ai_jobs)
returns boolean language sql stable security definer set search_path = '' as $$ select p_actor = j.owner_id or (j.owner_id is null and app.can_read_job(p_actor, j)) or app.person_has_role(p_actor, 'MGT') or app.ai_owns(p_actor, j.service_code) $$;

-- Each field is settled one by one, with its own version. A late phone never overwrites: both values stay in the history.
create or replace function app.op_assist_field(p_actor uuid, p jsonb)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare j public.ai_jobs := app.ai_job_get(p_actor, p, array['review']); x jsonb; f public.ai_fields; k record; v_val jsonb; v text; v_state text; v_clash jsonb := '[]'::jsonb; v_n int := 0;
begin
  if not app.may_review_job(p_actor, j) then perform app.fail('forbidden', 'The person who checks this document settles its details.'); end if; if jsonb_typeof(p -> 'fields') is distinct from 'array' or jsonb_array_length(p -> 'fields') = 0 then perform app.fail('missing_fields', 'Enter or confirm at least one detail.'); end if;
  if j.owner_id is null then update public.ai_jobs set owner_id = p_actor where id = j.id; perform app.resolve_exception_case('ai-owner:' || j.id::text, p_actor, 'Somebody took the document.'); end if;
  for x in select value from jsonb_array_elements(p -> 'fields') loop
    select * into f from public.ai_fields where id = app.j_uuid(x, 'id') and job_id = j.id for update; if not found then perform app.fail('invalid_input', 'This detail does not belong to the document.'); end if; select * into k from app.ai_defs(j.kind_code) d where d.key = f.key;
    if exists (select 1 from jsonb_object_keys(x) y where y not in ('id', 'version', 'value', 'unreadable', 'reason', 'original', 'unit', 'page')) then perform app.fail('invalid_input', 'Unknown entry.'); end if;
    if app.j_bool(x, 'unreadable') then v := null; v_state := 'unreadable'; else
      v_val := app.ai_value(k.kind, x ->> 'value'); v := v_val ->> 'value'; if v is null then perform app.fail('invalid_input', k.label || ': ' || (v_val ->> 'doubt')); end if;
      v_state := case when f.proposed is null then 'entered' when f.proposed = v and f.doubt is null then 'accepted' when f.proposed = v and app.j_text(x, 'reason') is not null then 'accepted' else 'corrected' end; end if;
    if (x ->> 'version')::int is distinct from f.version then
      if f.final is not distinct from v and f.state <> 'open' then continue; end if;
      perform app.ai_note(j.id, f.id, p_actor, 'conflict', f.final, v, x ->> 'reason'); v_clash := v_clash || jsonb_build_object('field_id', f.id, 'label', k.label, 'theirs', f.final, 'by', app.person_name(f.settled_by), 'at', f.settled_at, 'yours', v); continue; end if;
    if f.state <> 'open' and f.final is not distinct from v and (f.state = 'unreadable') = (v_state = 'unreadable') then continue; end if;
    if (v_state = 'corrected' or v_state = 'unreadable' or f.state <> 'open') and app.j_text(x, 'reason') is null then perform app.fail('missing_fields', k.label || case when v_state = 'unreadable' then ': say what cannot be read.' else ': say why the value differs.' end); end if;
    if f.doubt is not null and app.j_text(x, 'reason') is null then perform app.fail('missing_fields', k.label || ': ' || f.doubt || ' Write how you checked it.'); end if;
    update public.ai_fields set final = v, state = v_state, original = coalesce(app.j_text(x, 'original'), original), unit = coalesce(app.j_text(x, 'unit'), unit), page = coalesce((x ->> 'page')::int, page), version = version + 1, settled_by = p_actor, settled_at = now() where id = f.id;
    perform app.ai_note(j.id, f.id, p_actor, v_state, coalesce(f.final, f.proposed), v, x ->> 'reason'); v_n := v_n + 1; end loop;
  if v_n > 0 then update public.ai_jobs set version = version + 1 where id = j.id; end if;
  return jsonb_build_object('job_id', j.id, 'saved', v_n, 'conflicts', v_clash) || case when jsonb_array_length(v_clash) > 0 then jsonb_build_object('warning', 'Somebody changed ' || (v_clash -> 0 ->> 'label') || ' before you. Their value: ' || coalesce(v_clash -> 0 ->> 'theirs', 'cannot be read') || '. Your value: ' || coalesce(v_clash -> 0 ->> 'yours', 'cannot be read') || '. Both are kept. Compare them and save again if needed.') else '{}'::jsonb end;
end $$;
create or replace function app.op_assist_line(p_actor uuid, p jsonb)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare j public.ai_jobs := app.ai_job_get(p_actor, p, array['review']); v_row int := (p ->> 'drop')::int; f public.ai_fields;
begin
  if not app.may_review_job(p_actor, j) then perform app.fail('forbidden', 'The person who checks this document settles its details.'); end if; if not exists (select 1 from app.ai_defs(j.kind_code) where line) then perform app.fail('invalid_input', 'This document has no lines.'); end if;
  if v_row is null then perform app.ai_lines(j.id, j.kind_code, (select coalesce(max(row_no), 0) + 1 from public.ai_fields where job_id = j.id)); perform app.ai_note(j.id, null, p_actor, 'line_added');
  else perform app.require_fields(p, 'reason'); for f in select * from public.ai_fields where job_id = j.id and row_no = v_row and v_row > 0 for update loop update public.ai_fields set state = 'unreadable', final = null, version = version + 1, settled_by = p_actor, settled_at = now() where id = f.id; perform app.ai_note(j.id, f.id, p_actor, 'line_dropped', coalesce(f.final, f.proposed), null, p ->> 'reason'); end loop; end if;
  update public.ai_jobs set version = version + 1 where id = j.id; return jsonb_build_object('job_id', j.id);
end $$;

create or replace function app.ai_receipt(p_job uuid, p_type text, p_id uuid, p_note text, p_actor uuid)
returns void language plpgsql security definer set search_path = '' as $$
declare j public.ai_jobs;
begin
  update public.ai_jobs set state = 'applied', stage = 'applied', applied_at = now(), receipt_type = p_type, receipt_id = p_id, receipt_note = nullif(btrim(p_note), '') where id = p_job and state = 'verified' returning * into j; if not found then return; end if;
  perform app.cancel_timers('ai_job', j.id); perform app.close_inbox('ai_job', j.id); perform app.log_event(p_actor, 'AI.APPLIED', 'ai_job', j.id, j.ref, j.project_id, 'verified', 'applied', null, p_note, jsonb_build_object('record_type', p_type, 'record_id', p_id));
end $$;
-- The owning workflow took the document over. Its own record is the receipt.
create or replace function app.ai_taken_over()
returns trigger language plpgsql security definer set search_path = '' as $$
declare v_type text; v_id uuid; j uuid;
begin
  if tg_table_name = 'office_files' then v_type := 'office_case'; v_id := new.case_id; else v_type := new.entity_type; v_id := new.entity_id; end if;
  for j in select q.id from public.ai_jobs q join public.ai_kinds k on k.code = q.kind_code where q.document_id = new.document_id and q.state = 'verified' and v_type = any (k.link_types) loop perform app.ai_receipt(j, v_type, v_id, null, app.current_actor()); end loop; return new;
end $$;
create trigger ai_links_taken_over after insert on public.document_links for each row execute function app.ai_taken_over();
create trigger ai_office_taken_over after insert on public.office_files for each row execute function app.ai_taken_over();

create or replace function app.op_assist_finish(p_actor uuid, p jsonb)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare j public.ai_jobs := app.ai_job_get(p_actor, p, array['review']); k public.ai_kinds; v_open text; v_checks jsonb; l record;
begin
  if not app.may_review_job(p_actor, j) then perform app.fail('forbidden', 'The person who checks this document finishes it.'); end if; if app.j_text(p, 'version') is not null and (p ->> 'version')::int <> j.version then perform app.fail('stale_version', 'Somebody changed a detail meanwhile. Look at it again.'); end if;
  if (select current_revision_id from public.documents where id = j.document_id) is distinct from j.revision_id then perform app.fail('stale_version', 'The document has a newer version.'); end if; select * into k from public.ai_kinds where code = j.kind_code;
  select string_agg(distinct d.label, ', ') into v_open from public.ai_fields f join app.ai_defs(j.kind_code) d on d.key = f.key where f.job_id = j.id and f.state = 'open' and (f.proposed is not null or f.doubt is not null or (d.required and (f.row_no = 0 or (f.row_no = 1 and not exists (select 1 from public.ai_fields y where y.job_id = j.id and y.row_no > 0 and y.final is not null)) or exists (select 1 from public.ai_fields y where y.job_id = j.id and y.row_no = f.row_no and y.final is not null))));
  if v_open is not null then perform app.fail('missing_fields', 'Settle these details first: ' || v_open || '.'); end if;
  select string_agg(distinct d.label, ', ') into v_open from public.ai_fields f join app.ai_defs(j.kind_code) d on d.key = f.key where f.job_id = j.id and f.state = 'unreadable' and d.required and k.code <> 'tag' and (f.row_no = 0 or exists (select 1 from public.ai_fields y where y.job_id = j.id and y.row_no = f.row_no and y.final is not null));
  if v_open is not null then perform app.fail('missing_evidence', 'These details cannot be read: ' || v_open || '. Return the document for a better copy.'); end if;
  v_checks := app.ai_checks(j); if exists (select 1 from jsonb_array_elements(v_checks) x where x ->> 'state' = 'stop') then perform app.fail('policy_hold', (select x ->> 'text' from jsonb_array_elements(v_checks) x where x ->> 'state' = 'stop' limit 1)); end if;
  if exists (select 1 from jsonb_array_elements(v_checks) x where x ->> 'state' = 'differs') and app.j_text(p, 'note') is null then perform app.fail('missing_fields', 'Something differs. Write what you found and what happens next.'); end if;
  update public.ai_jobs set state = 'verified', stage = 'verified', verified_at = now(), verified_by = p_actor, finish_note = app.j_text(p, 'note'), recheck = null, version = version + 1 where id = j.id returning * into j;
  perform app.close_inbox('ai_job', j.id); perform app.cancel_timers('ai_job', j.id); perform app.set_timer('ai_job', j.id, 'settle', 'overdue', app.ai_due()); update public.ai_jobs set due_at = app.ai_due() where id = j.id;
  perform app.ai_note(j.id, null, p_actor, 'finished', null, null, p ->> 'note'); perform app.log_event(p_actor, 'AI.VERIFIED', 'ai_job', j.id, j.ref, j.project_id, 'review', 'verified', null, p ->> 'note');
  select x.t, x.i into l from (select entity_type t, entity_id i, created_at c from public.document_links where document_id = j.document_id and revision_id = j.revision_id and entity_type = any (k.link_types) union all select 'office_case', case_id, added_at from public.office_files where document_id = j.document_id and revision_id = j.revision_id and 'office_case' = any (k.link_types)) x order by x.c desc limit 1;
  if l.i is not null then perform app.ai_receipt(j.id, l.t, l.i, null, p_actor); end if;
  return jsonb_build_object('job_id', j.id, 'next', k.next_step, 'state', case when l.i is not null then 'applied' else 'verified' end);
end $$;

create or replace function app.op_assist_close(p_actor uuid, p jsonb)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare j public.ai_jobs := app.ai_job_get(p_actor, p, array['verified']);
begin perform app.require_fields(p, 'note'); if not app.may_review_job(p_actor, j) then perform app.fail('forbidden', 'The person who checked this document closes it.'); end if; perform app.ai_receipt(j.id, 'none', null, p ->> 'note', p_actor); return jsonb_build_object('job_id', j.id); end $$;

-- One correction task: the exact problem, the person and the date. Nothing else on record changes.
create or replace function app.op_assist_return(p_actor uuid, p jsonb)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare j public.ai_jobs := app.ai_job_get(p_actor, p, array['review', 'verified']); v_who uuid := app.eng_person(app.j_uuid(p, 'person_id'), 'person'); v_due timestamptz := app.report_cutoff(app.j_date(p, 'due_on'));
begin
  perform app.require_fields(p, 'problem', 'due_on'); if not app.may_review_job(p_actor, j) then perform app.fail('forbidden', 'The person who checks this document returns it.'); end if; if v_due < now() then perform app.fail('invalid_input', 'The date must be in the future.'); end if;
  if not app.person_can_read_document(v_who, j.document_id) then perform app.fail('invalid_input', app.person_name(v_who) || ' cannot open this document.'); end if;
  update public.ai_jobs set state = 'returned', return_to = v_who, return_note = btrim(p ->> 'problem'), due_at = v_due, version = version + 1 where id = j.id; perform app.close_inbox('ai_job', j.id); perform app.cancel_timers('ai_job', j.id); perform app.set_timer('ai_job', j.id, 'settle', 'overdue', v_due);
  perform app.notify(v_who, 'action', 'Correct a document', p ->> 'problem', 'ai_job', j.id, j.ref, 'correct', 'ai-return:' || j.id::text || ':' || (j.version + 1)::text, v_due); perform app.ai_note(j.id, null, p_actor, 'returned', null, app.person_name(v_who), p ->> 'problem');
  perform app.log_event(p_actor, 'AI.RETURN', 'ai_job', j.id, j.ref, j.project_id, j.state, 'returned', null, p ->> 'problem', jsonb_build_object('person', app.person_name(v_who), 'due', v_due)); return jsonb_build_object('job_id', j.id);
end $$;
create or replace function app.op_assist_resume(p_actor uuid, p jsonb)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare j public.ai_jobs := app.ai_job_get(p_actor, p, array['returned']);
begin
  perform app.require_fields(p, 'text'); if p_actor is distinct from j.return_to and not app.may_review_job(p_actor, j) then perform app.fail('forbidden', 'The person who corrects the document answers.'); end if;
  update public.ai_jobs set state = 'review', due_at = app.ai_due(), version = version + 1 where id = j.id; perform app.close_inbox('ai_job', j.id); perform app.ai_note(j.id, null, p_actor, 'answered', null, null, p ->> 'text'); perform app.ai_tell(j.id);
  perform app.log_event(p_actor, 'AI.ANSWER', 'ai_job', j.id, j.ref, j.project_id, 'returned', 'review', null, p ->> 'text'); return jsonb_build_object('job_id', j.id);
end $$;
create or replace function app.op_assist_pass(p_actor uuid, p jsonb)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare j public.ai_jobs := app.ai_job_get(p_actor, p, array['received', 'review', 'verified']); v_who uuid := app.eng_person(app.j_uuid(p, 'person_id'), 'person');
begin
  perform app.require_fields(p, 'reason'); if not app.may_review_job(p_actor, j) then perform app.fail('forbidden', 'The person who checks this document passes it on.'); end if; if not app.person_can_read_document(v_who, j.document_id) then perform app.fail('invalid_input', app.person_name(v_who) || ' cannot open this document.'); end if; if v_who = j.owner_id then perform app.fail('invalid_input', 'This person already has it.'); end if;
  update public.ai_jobs set owner_id = v_who, version = version + 1 where id = j.id; perform app.close_inbox('ai_job', j.id); perform app.ai_note(j.id, null, p_actor, 'passed', app.person_name(j.owner_id), app.person_name(v_who), p ->> 'reason'); perform app.resolve_exception_case('ai-owner:' || j.id::text, p_actor, 'A person was named.'); perform app.ai_tell(j.id);
  perform app.log_event(p_actor, 'AI.PASS', 'ai_job', j.id, j.ref, j.project_id, null, null, null, p ->> 'reason', jsonb_build_object('person', app.person_name(v_who))); return jsonb_build_object('job_id', j.id);
end $$;
-- The person does not wait for the service, or tries it again after a fault.
create or replace function app.op_assist_manual(p_actor uuid, p jsonb)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare j public.ai_jobs := app.ai_job_get(p_actor, p, array['received']);
begin perform app.ai_to_person(j.id, 'by_hand'); perform app.log_event(p_actor, 'AI.MANUAL', 'ai_job', j.id, j.ref, j.project_id, 'received', 'review'); return jsonb_build_object('job_id', j.id); end $$;
create or replace function app.op_assist_retry(p_actor uuid, p jsonb)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare j public.ai_jobs := app.ai_job_get(p_actor, p, array['review']); v uuid;
begin
  if not (app.may_review_job(p_actor, j) or app.ai_admin(p_actor)) then perform app.fail('forbidden', 'The person who checks this document tries again.'); end if; if exists (select 1 from public.ai_fields where job_id = j.id and state <> 'open') then perform app.fail('invalid_transition', 'Somebody already settled details. Continue by hand.'); end if;
  v := app.ai_model_for(j.service_code, (select access_class from public.documents where id = j.document_id)); if v is null then perform app.fail('policy_hold', 'No language model may read this document. Fill in the details by hand.'); end if;
  update public.ai_jobs set state = 'received', mode = 'model', stage = 'received', provider_id = v, model = (select model from public.ai_providers where id = v), attempts = 0, error_kind = null, next_try_at = now(), version = version + 1 where id = j.id; perform app.close_inbox('ai_job', j.id); perform app.ai_note(j.id, null, p_actor, 'retry'); return jsonb_build_object('job_id', j.id);
end $$;

-- Something that was already checked or used must be looked at again.
create or replace function app.ai_recheck(p_actor uuid, j public.ai_jobs, p_reason text)
returns void language plpgsql security definer set search_path = '' as $$
declare v_who uuid;
begin
  if j.state = 'received' then update public.ai_jobs set state = 'superseded', lease = null where id = j.id; perform app.ai_start(j.requested_by, j.document_id, j.kind_code, j.owner_id, j.renewal_id); return; end if;
  update public.ai_jobs set recheck = p_reason, version = version + 1, state = case when j.state = 'applied' then 'applied' else 'review' end, due_at = app.ai_due() where id = j.id; perform app.ai_note(j.id, null, p_actor, 'recheck', null, null, p_reason);
  if j.state <> 'applied' then update public.ai_fields set state = 'open', doubt = 'Prepared with a withdrawn version.', proposed = coalesce(final, proposed), final = null, version = version + 1 where job_id = j.id and coalesce(final, proposed) is not null; end if;
  for v_who in select distinct x from unnest(array[j.owner_id, j.verified_by]) x where x is not null loop perform app.notify(v_who, 'alert', case when j.state = 'applied' then 'Check a record again. Its preparation was faulty' else 'Check the details of a document again' end, p_reason, 'ai_job', j.id, j.ref, 'recheck', 'ai-recheck:' || j.id::text || ':' || (j.version + 1)::text || ':' || v_who::text, app.ai_due()); end loop;
  perform app.log_event(p_actor, 'AI.RECHECK', 'ai_job', j.id, j.ref, j.project_id, null, null, null, p_reason);
end $$;
create or replace function app.op_assist_rechecked(p_actor uuid, p jsonb)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare j public.ai_jobs := app.ai_job_get(p_actor, p, array['applied']); v_ok boolean := app.j_bool(p, 'correct');
begin
  perform app.require_fields(p, 'note'); if j.recheck is null then perform app.fail('invalid_transition', 'No new check is open.'); end if; if not app.may_review_job(p_actor, j) then perform app.fail('forbidden', 'The person who checked this document checks it again.'); end if;
  update public.ai_jobs set recheck = null, version = version + 1 where id = j.id; perform app.close_inbox('ai_job', j.id); perform app.ai_note(j.id, null, p_actor, case when v_ok then 'confirmed' else 'found_wrong' end, null, null, p ->> 'note');
  if not v_ok then perform app.raise_exception_case('ai_wrong', 'ai_job', j.id, j.ref, j.project_id, 'A record was made from wrong details.', 'Correct the record in its own workflow. ' || (p ->> 'note'), 'ai-wrong:' || j.id::text, j.owner_id); end if;
  perform app.log_event(p_actor, 'AI.RECHECKED', 'ai_job', j.id, j.ref, j.project_id, null, case when v_ok then 'correct' else 'wrong' end, null, p ->> 'note'); return jsonb_build_object('job_id', j.id);
end $$;

-- A newer version of a document replaces open readings. A used one is only pointed out.
create or replace function app.ai_new_revision()
returns trigger language plpgsql security definer set search_path = '' as $$
declare j public.ai_jobs;
begin
  for j in select * from public.ai_jobs where document_id = new.id and revision_id is distinct from new.current_revision_id and state in ('received', 'review', 'returned', 'verified', 'applied') loop
    if j.state = 'applied' then if j.owner_id is not null then perform app.notify(j.owner_id, 'alert', 'A document you used has a newer version', new.ref, 'ai_job', j.id, j.ref, 'newer', 'ai-newer:' || j.id::text || ':' || new.current_revision_id::text); end if;
    else update public.ai_jobs set state = 'superseded', lease = null where id = j.id; perform app.cancel_timers('ai_job', j.id); perform app.close_inbox('ai_job', j.id); perform app.ai_note(j.id, null, app.current_actor(), 'replaced'); end if; end loop;
  return new;
end $$;
create trigger ai_documents_revision after update of current_revision_id on public.documents for each row when (old.current_revision_id is not null and new.current_revision_id is distinct from old.current_revision_id) execute function app.ai_new_revision();
-- the files of the new version are attached a moment later, so the new reading starts with them
create or replace function app.ai_revision_filed()
returns trigger language plpgsql security definer set search_path = '' as $$
declare o public.ai_jobs; v_doc uuid;
begin
  select document_id into v_doc from public.document_revisions where id = new.revision_id;
  for o in select distinct on (kind_code) * from public.ai_jobs q where q.document_id = v_doc and q.purpose = 'read' and q.revision_id <> new.revision_id and q.state = 'superseded' and not exists (select 1 from public.ai_jobs z where z.document_id = v_doc and z.kind_code = q.kind_code and z.revision_id = new.revision_id) and exists (select 1 from public.documents d where d.id = v_doc and d.current_revision_id = new.revision_id) order by kind_code, created_at desc loop perform app.ai_start(o.requested_by, v_doc, o.kind_code, o.owner_id, o.renewal_id); end loop;
  return new;
end $$;
create trigger ai_files_revision after update of state on public.document_files for each row when (new.state = 'registered' and old.state = 'pending') execute function app.ai_revision_filed();

create or replace function app.op_assist_sample(p_actor uuid, p jsonb)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare j public.ai_jobs := app.ai_job_get(p_actor, p, array['verified', 'applied']);
begin
  perform app.require_fields(p, 'by_hand', 'preparing', 'reviewing', 'correcting'); if not app.may_review_job(p_actor, j) then perform app.fail('forbidden', 'The person who checked this document records the time.'); end if;
  insert into public.ai_samples (job_id, by_hand, preparing, reviewing, correcting, missed, unsupported, note, recorded_by) values (j.id, app.j_num(p, 'by_hand'), app.j_num(p, 'preparing'), app.j_num(p, 'reviewing'), app.j_num(p, 'correcting'), coalesce(app.j_num(p, 'missed'), 0)::int, coalesce(app.j_num(p, 'unsupported'), 0)::int, app.j_text(p, 'note'), p_actor) on conflict (job_id) do nothing;
  if not found then perform app.fail('duplicate', 'The time for this document is already recorded.'); end if; return jsonb_build_object('job_id', j.id);
end $$;

-- A wrong result. A disclosure, a decision, a double commitment or a lost deadline stops the service at once.
create or replace function app.op_assist_report(p_actor uuid, p jsonb)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare s public.ai_services := app.ai_service_get(p); v_kind text := p ->> 'kind'; v_stop boolean;
begin
  perform app.require_fields(p, 'kind', 'text'); if v_kind not in ('disclosure', 'decision', 'duplicate', 'deadline', 'other') then perform app.fail('invalid_input', 'Choose what went wrong.'); end if; v_stop := v_kind <> 'other';
  perform app.log_event(p_actor, 'AI.REPORT', 'ai_service', s.id, s.code, null, null, v_kind, null, p ->> 'text'); if v_stop then perform app.ai_pause(p_actor, s, btrim(p ->> 'text')); end if;
  perform app.raise_exception_case('ai_result', 'ai_service', s.id, s.code, null, 'A wrong result was reported: ' || s.name, case when v_stop then 'The service is paused. Find the cause, correct what was affected, then let another person restart it.' else 'The owner of the service checks it.' end, 'ai-report:' || s.code || ':' || extract(epoch from now())::bigint::text, s.owner_id);
  return jsonb_build_object('service', s.code, 'paused', v_stop);
end $$;
