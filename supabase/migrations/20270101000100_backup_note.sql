-- A backup holds every record of the company. Only management may take one, it is recorded, and the
-- other managers are told.

create or replace function public.admin_note_backup(p_actor uuid)
returns void language plpgsql security definer set search_path = '' as $$
declare v_who uuid; v_event uuid;
begin
  if not coalesce(app.person_has_role(p_actor, 'MGT'), false) then
    raise exception 'Only management can download a backup.' using errcode = 'P0001', detail = 'forbidden';
  end if;
  v_event := app.log_event(p_actor, 'PLATFORM.BACKUP_DOWNLOADED', 'person', p_actor, (select employee_ref from public.people where id = p_actor));
  for v_who in select x from app.people_with_role('MGT') x loop
    if v_who <> p_actor then
      perform app.notify(v_who, 'alert', 'A backup was downloaded', app.person_name(p_actor) || ' downloaded a copy of all company records. If this was not agreed, speak to them now.',
        'person', p_actor, null, 'account', 'backup:' || v_event || ':' || v_who);
    end if;
  end loop;
end $$;

/** When the last copy was taken, for the managers. */
create or replace function public.last_backup()
returns jsonb language sql stable security definer set search_path = '' as $$
  select case when coalesce(app.person_has_role(app.current_person_id(), 'MGT'), false) then
    (select jsonb_build_object('at', e.occurred_at, 'by', app.person_name(e.actor_id)) from public.events e
      where e.action = 'PLATFORM.BACKUP_DOWNLOADED' order by e.occurred_at desc limit 1) end
$$;

revoke all on function public.admin_note_backup(uuid), public.last_backup() from public, anon, authenticated, service_role;
grant execute on function public.admin_note_backup(uuid) to service_role;
grant execute on function public.last_backup() to authenticated;
