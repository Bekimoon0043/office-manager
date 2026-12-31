-- Account control for administrators (decided by the company on 2026-12-31).
--
-- Management and the platform operator change the working role, the details, the sign-in email and
-- the status of an account themselves. What stays as it was:
--   * management, operator, signatory and audit roles are given only with another manager's decision;
--   * the operator never touches the account of somebody who holds one of those roles, or the
--     technical or financial authority;
--   * nobody changes their own role or status.
-- Every change is recorded, and the person and the managers are told.

create or replace function app.is_control_role(p_role text)
returns boolean language sql immutable set search_path = '' as $$
  select coalesce(p_role in ('MGT', 'IT', 'SIGN', 'AUD'), false)
$$;

create or replace function app.may_manage_account(p_actor uuid, p_person uuid)
returns boolean language sql stable security definer set search_path = '' as $$
  select coalesce(p_actor <> p_person, false)
     and exists (select 1 from public.people where id = p_person and not is_service_account)
     and (coalesce(app.person_has_role(p_actor, 'MGT'), false)
          or (coalesce(app.person_has_role(p_actor, 'IT'), false)
              and not exists (select 1 from public.role_assignments r where r.person_id = p_person and r.revoked_at is null
                                and (r.valid_until is null or r.valid_until > now()) and app.is_control_role(r.role_code))
              and not exists (select 1 from public.authority_assignments a where a.holder_id = p_person and a.closed_by_change_id is null
                                and (a.valid_until is null or a.valid_until > now()))))
$$;

create or replace function app.account_guard(p_actor uuid, p_person uuid)
returns public.people language plpgsql security definer set search_path = '' as $$
declare pe public.people;
begin
  if not (app.person_has_role(p_actor, 'MGT') or app.person_has_role(p_actor, 'IT')) then
    perform app.fail('forbidden', 'Only management or the platform operator can change an account.');
  end if;
  if p_actor = p_person then perform app.fail('forbidden', 'You cannot change your own account here. Ask another administrator.'); end if;
  select * into pe from public.people where id = p_person and not is_service_account for update;
  if not found then perform app.fail('not_found', 'This item is unavailable.'); end if;
  if not app.may_manage_account(p_actor, p_person) then
    perform app.fail('forbidden', 'Only management can change the account of a manager, operator, signatory, auditor or decision holder.');
  end if;
  return pe;
end $$;

create or replace function app.account_tell(p_actor uuid, pe public.people, p_event uuid, p_title text, p_body text)
returns void language plpgsql security definer set search_path = '' as $$
declare v_who uuid;
begin
  for v_who in select x from app.people_with_role('MGT') x union select pe.id loop
    if v_who <> p_actor then
      perform app.notify(v_who, 'info', p_title, p_body, 'person', pe.id, pe.employee_ref, 'account', 'account:' || p_event || ':' || v_who);
    end if;
  end loop;
end $$;

-- ---------------------------------------------------------------------------------------------
-- Change the role of an account. It replaces the roles held for the company or a division. Roles
-- in one project or process belong to that work and stay.
-- ---------------------------------------------------------------------------------------------
create or replace function app.op_person_change_role(p_actor uuid, p jsonb)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare
  pe public.people; v_role text := p ->> 'role_code'; v_scope text := coalesce(app.j_text(p, 'scope_type'), 'company');
  v_reason text := app.j_text(p, 'reason'); v_name text; v_new uuid; v_event uuid; v_before text; v_division uuid; r record;
begin
  perform app.require_fields(p, 'person_id', 'role_code', 'reason');
  pe := app.account_guard(p_actor, app.j_uuid(p, 'person_id'));
  if pe.status not in ('pending', 'active') then perform app.fail('policy_hold', 'Activate the account first.'); end if;
  if v_role in ('TEC', 'FIN') then perform app.fail('forbidden', 'Technical and financial authority is set under “Who decides”, not with a role.'); end if;
  select name into v_name from public.roles where code = v_role and not is_service;
  if not found then perform app.fail('invalid_input', 'This role cannot be granted.'); end if;

  if app.is_control_role(v_role) then
    if not app.person_has_role(p_actor, 'MGT') then perform app.fail('forbidden', 'Only a manager can ask for this role, and another manager approves it.'); end if;
    return app.op_role_request_grant(p_actor, jsonb_strip_nulls(jsonb_build_object('person_id', pe.id, 'role_code', v_role, 'scope_type', 'company',
      'mandate_ref', app.j_text(p, 'mandate_ref'), 'reason', v_reason))) || jsonb_build_object('person_id', pe.id, 'not_done', true,
      'warning', 'This role needs the decision of another manager. The present role stays until then.');
  end if;

  if v_scope not in ('company', 'division') then perform app.fail('invalid_input', 'Choose the company or the division of this employee.'); end if;
  if v_scope = 'division' then
    v_division := pe.primary_division_id;
    if v_division is null and v_role <> 'EMP' then perform app.fail('missing_fields', 'Set the division of this employee first.'); end if;
  end if;
  select string_agg(role_code, ', ' order by role_code) into v_before from public.role_assignments
   where person_id = pe.id and revoked_at is null and scope_type in ('company', 'division');

  for r in update public.role_assignments set revoked_at = now(), revoked_by = p_actor, revoke_reason = v_reason
            where person_id = pe.id and revoked_at is null and scope_type in ('company', 'division') returning id, role_code, scope_type loop
    perform app.log_event(p_actor, 'A07.REVOKE', 'person', pe.id, pe.employee_ref, null, null, null, null, v_reason,
      jsonb_build_object('role_assignment_id', r.id, 'role', r.role_code, 'scope_type', r.scope_type));
  end loop;
  if v_role <> 'EMP' then
    insert into public.role_assignments (person_id, role_code, scope_type, division_id, granted_by)
    values (pe.id, v_role, v_scope, v_division, p_actor) returning id into v_new;
    perform app.log_event(p_actor, 'A05.GRANT', 'person', pe.id, pe.employee_ref, null, null, null, null, v_reason,
      jsonb_build_object('role_assignment_id', v_new, 'role', v_role, 'scope_type', v_scope));
  end if;
  v_event := app.log_event(p_actor, 'PERSON.ROLE_CHANGED', 'person', pe.id, pe.employee_ref, null, coalesce(v_before, 'EMP'), v_role, null, v_reason);
  perform app.account_tell(p_actor, pe, v_event, 'The role of ' || pe.full_name || ' was changed', app.person_name(p_actor) || ' set it to ' || v_name || '. ' || v_reason);
  return jsonb_build_object('person_id', pe.id, 'role_assignment_id', v_new, 'role_code', v_role);
end $$;

-- ---------------------------------------------------------------------------------------------
-- The sign-in email. The server changes the login itself right after this command agrees.
-- ---------------------------------------------------------------------------------------------
create or replace function app.op_person_change_email(p_actor uuid, p jsonb)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare pe public.people; v_email text := lower(btrim(coalesce(p ->> 'email', ''))); v_event uuid;
begin
  perform app.require_fields(p, 'person_id', 'email');
  pe := app.account_guard(p_actor, app.j_uuid(p, 'person_id'));
  if v_email !~ '^[^@\s]+@[^@\s]+\.[^@\s]+$' then perform app.fail('invalid_input', 'Enter a valid email address. It is the sign-in name.'); end if;
  if exists (select 1 from public.people where lower(email) = v_email and id <> pe.id) then
    perform app.fail('invalid_input', 'Another employee record already uses this email address.');
  end if;
  if v_email = lower(coalesce(pe.email, '')) then return jsonb_build_object('person_id', pe.id, 'before', pe.email); end if;
  update public.people set email = v_email where id = pe.id;
  v_event := app.log_event(p_actor, 'PERSON.EMAIL_CHANGED', 'person', pe.id, pe.employee_ref);
  perform app.account_tell(p_actor, pe, v_event, 'The sign-in email of ' || pe.full_name || ' was changed',
    app.person_name(p_actor) || ' did this. If this was not agreed, tell management now.');
  return jsonb_build_object('person_id', pe.id, 'before', pe.email);
end $$;

-- Somebody changed their own password. It leaves a trace and a notice in their own inbox.
create or replace function app.op_person_password_changed(p_actor uuid, p jsonb)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare v_ref text; v_event uuid;
begin
  select employee_ref into v_ref from public.people where id = p_actor;
  v_event := app.log_event(p_actor, 'PERSON.PASSWORD_CHANGED', 'person', p_actor, v_ref);
  perform app.notify(p_actor, 'info', 'Your password was changed', 'Other devices were signed out. If this was not you, tell management now.', 'person', p_actor, v_ref, 'account', 'password:' || v_event);
  return jsonb_build_object('person_id', p_actor);
end $$;

-- ---------------------------------------------------------------------------------------------
-- Details, status and removal of a role: management as before, now also the operator within the guard.
-- ---------------------------------------------------------------------------------------------
alter function app.op_person_save(uuid, jsonb) rename to op_person_save_core;
create or replace function app.op_person_save(p_actor uuid, p jsonb)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare v_id uuid := app.j_uuid(p, 'person_id'); pe public.people;
begin
  select * into pe from public.people where id = v_id;
  -- the sign-in name lives in the login as well: changing only the record would break the reset link
  if pe.auth_user_id is not null and lower(coalesce(app.j_text(p, 'email'), '')) <> lower(coalesce(pe.email, '')) and app.person_has_role(p_actor, 'MGT') then
    perform app.fail('policy_hold', 'This person has a login. Use “Change sign-in email” for the email address.');
  end if;
  if app.person_has_role(p_actor, 'MGT') or v_id is null then return app.op_person_save_core(p_actor, p); end if;
  pe := app.account_guard(p_actor, v_id);
  perform app.require_fields(p, 'full_name');
  if lower(coalesce(app.j_text(p, 'email'), '')) <> lower(coalesce(pe.email, '')) then
    perform app.fail('policy_hold', 'Use “Change sign-in email” for the email address.');
  end if;
  update public.people set full_name = btrim(p ->> 'full_name'), phone = app.j_text(p, 'phone'), job_title = app.j_text(p, 'job_title'),
         primary_division_id = app.j_uuid(p, 'primary_division_id') where id = pe.id;
  perform app.log_event(p_actor, 'PERSON.UPDATE', 'person', pe.id, pe.employee_ref);
  return jsonb_build_object('person_id', pe.id, 'employee_ref', pe.employee_ref);
end $$;

alter function app.op_person_set_status(uuid, jsonb) rename to op_person_set_status_mgt;
create or replace function app.op_person_set_status(p_actor uuid, p jsonb)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare pe public.people; v_status text := p ->> 'status'; v_orphans int := 0; v_event uuid;
begin
  if app.person_has_role(p_actor, 'MGT') or not app.person_has_role(p_actor, 'IT') then return app.op_person_set_status_mgt(p_actor, p); end if;
  perform app.require_fields(p, 'person_id', 'status');
  pe := app.account_guard(p_actor, app.j_uuid(p, 'person_id'));
  if v_status not in ('active', 'suspended') or pe.status = 'departed' then perform app.fail('forbidden', 'Only management records that somebody left or came back.'); end if;
  if v_status = 'suspended' and app.j_text(p, 'reason') is null then perform app.fail('missing_fields', 'A reason is required.'); end if;
  if v_status = 'active' and exists (select 1 from public.office_cases c where c.kind = 'departure' and c.person_id = pe.id and c.closed_at is null and c.details ? 'ended_at') then
    perform app.fail('policy_hold', 'The clearance of this person is still open. Only management can decide this.');
  end if;
  update public.people set status = v_status, deactivated_at = case when v_status = 'active' then null else now() end where id = pe.id;
  if v_status = 'suspended' then
    v_orphans := app.flag_orphaned_work(pe.id, p_actor);
    update public.inbox_items set state = 'withdrawn', closed_at = now() where recipient_id = pe.id and state in ('open', 'read');
    perform app.refresh_authority_gates();
  end if;
  v_event := app.log_event(p_actor, 'PERSON.STATUS', 'person', pe.id, pe.employee_ref, null, pe.status, v_status, null, p ->> 'reason', jsonb_build_object('open_work_flagged', v_orphans));
  perform app.account_tell(p_actor, pe, v_event, 'The account of ' || pe.full_name || case when v_status = 'active' then ' is active' else ' was suspended' end,
    app.person_name(p_actor) || ' did this.' || coalesce(' ' || app.j_text(p, 'reason'), ''));
  return jsonb_build_object('person_id', pe.id, 'status', v_status, 'open_work_flagged', v_orphans);
end $$;

alter function app.op_role_revoke(uuid, jsonb) rename to op_role_revoke_mgt;
create or replace function app.op_role_revoke(p_actor uuid, p jsonb)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare ra public.role_assignments; pe public.people; v_event uuid;
begin
  if app.person_has_role(p_actor, 'MGT') or not app.person_has_role(p_actor, 'IT') then return app.op_role_revoke_mgt(p_actor, p); end if;
  perform app.require_fields(p, 'role_assignment_id', 'reason');
  select * into ra from public.role_assignments where id = app.j_uuid(p, 'role_assignment_id') and revoked_at is null for update;
  if not found then perform app.fail('not_found', 'This assignment is not active.'); end if;
  pe := app.account_guard(p_actor, ra.person_id);
  update public.role_assignments set revoked_at = now(), revoked_by = p_actor, revoke_reason = btrim(p ->> 'reason') where id = ra.id;
  v_event := app.log_event(p_actor, 'A07.REVOKE', 'person', pe.id, pe.employee_ref, ra.project_id, null, null, null, p ->> 'reason',
    jsonb_build_object('role_assignment_id', ra.id, 'role', ra.role_code, 'scope_type', ra.scope_type));
  perform app.account_tell(p_actor, pe, v_event, 'A role of ' || pe.full_name || ' ended', app.person_name(p_actor) || ' removed the role ' || ra.role_code || '. ' || btrim(p ->> 'reason'));
  return jsonb_build_object('role_assignment_id', ra.id);
end $$;

do $$
declare f record;
begin
  for f in select p.oid::regprocedure as sig from pg_proc p join pg_namespace n on n.oid = p.pronamespace
            where n.nspname = 'app' and p.proname in ('is_control_role', 'may_manage_account', 'account_guard', 'account_tell', 'op_person_change_role', 'op_person_change_email',
              'op_person_password_changed', 'op_person_save', 'op_person_save_core', 'op_person_set_status', 'op_person_set_status_mgt', 'op_role_revoke', 'op_role_revoke_mgt') loop
    execute 'revoke all on function ' || f.sig || ' from public, anon, authenticated, service_role';
  end loop;
end $$;
