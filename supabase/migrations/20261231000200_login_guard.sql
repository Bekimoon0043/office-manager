-- Sign-in links and two-step removal follow the same rule as every other account change.
--
-- Until now the operator was kept out of the login of a manager only. A link for a signatory, an
-- auditor, another operator or a holder of the technical or financial authority would have let the
-- operator act as that person.

create or replace function public.admin_note_login_action(p_person uuid, p_actor uuid, p_kind text)
returns void language plpgsql security definer set search_path = '' as $$
declare v_ref text; v_name text; v_who uuid; v_event uuid; v_title text;
begin
  if p_kind not in ('link', 'two_step_removed') then raise exception 'Unknown kind.' using errcode = 'P0001', detail = 'invalid_input'; end if;
  if not (app.person_has_role(p_actor, 'MGT') or app.person_has_role(p_actor, 'IT')) or p_actor = p_person then
    raise exception 'Only another manager or the platform operator can do this.' using errcode = 'P0001', detail = 'forbidden';
  end if;
  -- the platform operator must not be able to open the login of anybody whose account only management may change
  if not app.may_manage_account(p_actor, p_person) then
    raise exception 'Only another manager can do this for a manager, operator, signatory, auditor or decision holder.' using errcode = 'P0001', detail = 'forbidden';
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
