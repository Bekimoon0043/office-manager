-- 0013 Two-step sign-in, login oversight, document links and project notices

-- A person who has set up an authenticator must have used it in this session (Vol 15 p.16).
-- Every policy, read function and command resolves the caller here, so a stolen password alone
-- opens nothing, whichever way the API is called.
create or replace function app.current_person_id()
returns uuid language sql stable security definer set search_path = '' as $$
  select p.id from public.people p
  where p.auth_user_id = (select auth.uid()) and p.status = 'active' and not p.is_service_account
    and (coalesce((select auth.jwt()) ->> 'aal', 'aal1') = 'aal2'
         or not exists (select 1 from auth.mfa_factors f where f.user_id = p.auth_user_id and f.status::text = 'verified'))
$$;

-- Issuing a sign-in link or removing an authenticator for a colleague could let one manager act
-- as the other. Neither can be prevented in a two-manager company, so neither can be hidden:
-- the event is permanent, and every manager and the person concerned are told at once.
create or replace function public.admin_note_login_action(p_person uuid, p_actor uuid, p_kind text)
returns void language plpgsql security definer set search_path = '' as $$
declare v_ref text; v_name text; v_who uuid; v_event uuid; v_title text;
begin
  if p_kind not in ('link', 'two_step_removed') then raise exception 'Unknown kind.' using errcode = 'P0001', detail = 'invalid_input'; end if;
  if not (app.person_has_role(p_actor, 'MGT') or app.person_has_role(p_actor, 'IT')) or p_actor = p_person then
    raise exception 'Only another manager or the platform operator can do this.' using errcode = 'P0001', detail = 'forbidden';
  end if;
  -- the platform operator must not be able to open the login of a manager
  if app.person_has_role(p_person, 'MGT') and not app.person_has_role(p_actor, 'MGT') then
    raise exception 'Only another manager can do this for a manager.' using errcode = 'P0001', detail = 'forbidden';
  end if;
  select employee_ref, full_name into v_ref, v_name from public.people where id = p_person and not is_service_account;
  if not found then raise exception 'Unknown person.' using errcode = 'P0001', detail = 'not_found'; end if;
  v_event := app.log_event(p_actor, case p_kind when 'link' then 'PERSON.LOGIN_LINK_ISSUED' else 'PERSON.TWO_STEP_REMOVED' end, 'person', p_person, v_ref);
  v_title := case p_kind when 'link' then 'A sign-in link was issued' else 'Two-step sign-in was removed' end;
  for v_who in select x from app.people_with_role('MGT') x union select p_person loop
    if v_who <> p_actor then
      perform app.notify(v_who, 'alert', v_title, app.person_name(p_actor) || ' did this for ' || v_name || '. If this was not agreed, tell management now.',
        'person', p_person, v_ref, 'login', 'login:' || v_event || ':' || v_who);
    end if;
  end loop;
end $$;

-- Linking a record to work lets the people on that work read it. Only someone who answers for
-- the record or belongs to its project may do that, only toward a record they can open
-- themselves, and it is recorded.
create or replace function app.op_document_link(p_actor uuid, p jsonb)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare v_rev uuid := app.j_uuid(p, 'revision_id'); v_doc uuid := app.j_uuid(p, 'document_id'); v_entity uuid := app.j_uuid(p, 'entity_id');
  v_type text := p ->> 'entity_type'; d public.documents;
begin
  perform app.require_fields(p, 'document_id', 'entity_type', 'entity_id');
  if not app.person_can_read_document(p_actor, v_doc) then perform app.fail('not_found', 'This item is unavailable.'); end if;
  select * into d from public.documents where id = v_doc;
  if d.status <> 'active' then perform app.fail('invalid_transition', 'This record is archived.'); end if;
  if not (d.owner_id is not distinct from p_actor or app.person_controls_document(p_actor, v_doc)
          or (d.project_id is not null and app.person_is_project_member(p_actor, d.project_id))) then
    perform app.fail('forbidden', 'Only the record owner, a document controller or a member of its project can link this record.');
  end if;
  if v_type = 'task' then
    if not app.person_can_read_task(p_actor, v_entity) then perform app.fail('not_found', 'This item is unavailable.'); end if;
  elsif v_type = 'project' then
    if not app.person_can_read_project(p_actor, v_entity) then perform app.fail('not_found', 'This item is unavailable.'); end if;
  else
    perform app.fail('invalid_input', 'A record can be linked to a task or a project.');
  end if;
  if v_rev is not null and not exists (select 1 from public.document_revisions where id = v_rev and document_id = v_doc) then
    perform app.fail('invalid_input', 'The revision does not belong to this document.');
  end if;
  insert into public.document_links (document_id, revision_id, entity_type, entity_id, purpose, created_by)
  values (v_doc, v_rev, v_type, v_entity, coalesce(app.j_text(p, 'purpose'), 'reference'), p_actor)
  on conflict do nothing;
  if found then
    perform app.log_event(p_actor, 'D.LINK', 'document', d.id, d.ref, d.project_id, null, null, null, app.j_text(p, 'purpose'),
      jsonb_build_object('entity_type', v_type, 'entity_id', v_entity, 'revision_id', v_rev));
  end if;
  return jsonb_build_object('document_id', v_doc);
end $$;

-- An inbox action leaves the list when the work itself is done. Once a project moves on, "needs
-- intake review" and an earlier "you were named owner" ask for nothing any more. Notices created
-- by the same step (created_at = now()) stay.
create or replace function app.projects_close_stage_notices()
returns trigger language plpgsql security definer set search_path = '' as $$
begin
  update public.inbox_items
     set state = 'resolved', closed_at = now()
   where subject_type = 'project' and subject_id = new.id and state in ('open', 'read') and created_at < now()
     and ((hint = 'intake' and old.stage = 'intake') or hint = 'owner');
  return null;
end $$;
create trigger projects_close_stage_notices after update of stage on public.projects
  for each row when (old.stage is distinct from new.stage) execute function app.projects_close_stage_notices();
revoke all on function app.projects_close_stage_notices() from public;

revoke all on function public.admin_note_login_action(uuid, uuid, text) from public, anon, authenticated, service_role;
grant execute on function public.admin_note_login_action(uuid, uuid, text) to service_role;
