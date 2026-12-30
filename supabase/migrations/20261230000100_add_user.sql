-- Add a user with a role in one step (decided by the company on 2026-12-30).
--
-- Management and the platform operator add a new employee, active at once and with a working role.
-- This replaces the second approval of A05 for the first role of a NEW employee only. Roles that
-- control the company or the platform (management, operator, signatory, audit) still go to
-- another manager, and the operator cannot ask for them. Everything is recorded and every other
-- manager is told.

create or replace function app.op_person_add(p_actor uuid, p jsonb)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare
  v_mgt boolean := app.person_has_role(p_actor, 'MGT');
  v_role text := coalesce(app.j_text(p, 'role_code'), 'EMP');
  v_scope text := coalesce(app.j_text(p, 'scope_type'), 'company');
  v_email text := lower(btrim(coalesce(p ->> 'email', '')));
  v_division uuid := app.j_uuid(p, 'primary_division_id');
  v_id uuid; v_ref text; v_name text; v_grant uuid; v_request uuid; v_who uuid; v_role_name text;
begin
  if not (v_mgt or app.person_has_role(p_actor, 'IT')) then
    perform app.fail('forbidden', 'Only management or the platform operator can add a user.');
  end if;
  perform app.require_fields(p, 'full_name', 'email');
  v_name := btrim(p ->> 'full_name');
  if v_email !~ '^[^@\s]+@[^@\s]+\.[^@\s]+$' then perform app.fail('invalid_input', 'Enter a valid email address. It is the sign-in name.'); end if;
  if exists (select 1 from public.people where lower(email) = v_email) then
    perform app.fail('invalid_input', 'Another employee record already uses this email address.');
  end if;
  if v_role in ('TEC', 'FIN') then
    perform app.fail('forbidden', 'Technical and financial authority is set under “Who decides”, not with a role.');
  end if;
  select name into v_role_name from public.roles where code = v_role and not is_service;
  if not found then perform app.fail('invalid_input', 'This role cannot be granted.'); end if;
  if v_role in ('MGT', 'IT', 'SIGN', 'AUD') and not v_mgt then
    perform app.fail('forbidden', 'Only a manager can ask for this role, and another manager approves it.');
  end if;
  if v_scope not in ('company', 'division') then perform app.fail('invalid_input', 'Choose the company or one division. Use “Grant role” for a project or a process.'); end if;
  if v_scope = 'division' and v_role <> 'EMP' and v_division is null then perform app.fail('missing_fields', 'Choose the division of this employee.'); end if;

  v_ref := app.next_ref('employee', 'LC-E', 4);
  insert into public.people (employee_ref, full_name, email, phone, job_title, primary_division_id, status, created_by)
  values (v_ref, v_name, v_email, app.j_text(p, 'phone'), app.j_text(p, 'job_title'), v_division, 'active', p_actor)
  returning id into v_id;
  perform app.log_event(p_actor, 'VA01.REGISTER', 'person', v_id, v_ref, null, null, 'active');

  if v_role in ('MGT', 'IT', 'SIGN', 'AUD') then
    v_request := (app.op_role_request_grant(p_actor, jsonb_build_object('person_id', v_id, 'role_code', v_role, 'scope_type', 'company',
      'mandate_ref', app.j_text(p, 'mandate_ref'), 'reason', 'First role of the new employee ' || v_ref)) ->> 'request_id')::uuid;
  elsif v_role <> 'EMP' then
    insert into public.role_assignments (person_id, role_code, scope_type, division_id, granted_by)
    values (v_id, v_role, v_scope, case when v_scope = 'division' then v_division end, p_actor)
    returning id into v_grant;
    perform app.log_event(p_actor, 'A05.GRANT', 'person', v_id, v_ref, null, null, null, null, 'First role of a new employee',
      jsonb_build_object('role_assignment_id', v_grant, 'role', v_role, 'scope_type', v_scope));
  end if;

  for v_who in select x from app.people_with_role('MGT') x where x <> p_actor loop
    perform app.notify(v_who, 'info', 'A new user was added', app.person_name(p_actor) || ' added ' || v_name || ' (' || v_role_name ||
      case when v_request is null then ').' else ', waiting for approval).' end, 'person', v_id, v_ref, 'login', 'user-added:' || v_id || ':' || v_who);
  end loop;
  return jsonb_build_object('person_id', v_id, 'employee_ref', v_ref, 'role_assignment_id', v_grant, 'request_id', v_request);
end $$;
revoke all on function app.op_person_add(uuid, jsonb) from public, anon, authenticated, service_role;
