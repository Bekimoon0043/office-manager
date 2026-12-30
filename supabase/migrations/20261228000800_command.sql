-- 0008 The single command entry point (Vol 03 p.10, Vol 15 p.7)
--
-- Desktop, phone and any later integration save changes through public.command() only. The
-- acting person is resolved from the session. A client-supplied role, approver, timestamp or
-- status never authorises anything. Each command is saved exactly once.

create or replace function app.op_process_save(p_actor uuid, p jsonb)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare v_id uuid := app.j_uuid(p, 'process_id');
begin
  if not app.person_has_role(p_actor, 'MGT') then
    perform app.fail('forbidden', 'Only management can define a company process and its owner.');
  end if;
  perform app.require_fields(p, 'code', 'name');
  if exists (select 1 from public.processes where code = upper(btrim(p ->> 'code')) and id is distinct from v_id) then
    perform app.fail('invalid_input', 'Another process already uses this code.');
  end if;
  if app.j_uuid(p, 'owner_id') is not null and app.j_uuid(p, 'owner_id') = app.j_uuid(p, 'backup_id') then
    perform app.fail('invalid_input', 'The backup must be a different person from the owner.');
  end if;
  if v_id is null then
    insert into public.processes (code, name, description, owner_id, backup_id, division_id)
    values (upper(btrim(p ->> 'code')), btrim(p ->> 'name'), app.j_text(p, 'description'), app.j_uuid(p, 'owner_id'),
      app.j_uuid(p, 'backup_id'), app.j_uuid(p, 'division_id'))
    returning id into v_id;
  else
    update public.processes set code = upper(btrim(p ->> 'code')), name = btrim(p ->> 'name'),
      description = app.j_text(p, 'description'), owner_id = app.j_uuid(p, 'owner_id'), backup_id = app.j_uuid(p, 'backup_id'),
      division_id = app.j_uuid(p, 'division_id'), is_active = app.j_bool(p, 'is_active', true)
    where id = v_id;
    if not found then perform app.fail('not_found', 'This item is unavailable.'); end if;
  end if;
  perform app.log_event(p_actor, 'PROCESS.SAVE', 'process', v_id, upper(btrim(p ->> 'code')), null, null, null, null,
    app.j_text(p, 'reason'), jsonb_build_object('owner_id', app.j_uuid(p, 'owner_id'), 'backup_id', app.j_uuid(p, 'backup_id')));
  if app.j_uuid(p, 'owner_id') is not null then
    perform app.notify(app.j_uuid(p, 'owner_id'), 'info', 'You were named owner of a company process', btrim(p ->> 'name'),
      'process', v_id, upper(btrim(p ->> 'code')), 'owner', 'process-owner:' || v_id::text || ':' || (p ->> 'owner_id'));
  end if;
  return jsonb_build_object('process_id', v_id);
end $$;

create or replace function app.op_party_save(p_actor uuid, p jsonb)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare v_id uuid; v_norm text := app.normalize(p ->> 'name');
begin
  perform app.require_fields(p, 'name');
  select id into v_id from public.parties where normalized_name = v_norm limit 1;
  if v_id is null then
    insert into public.parties (kind, name, normalized_name, created_by)
    values (coalesce(app.j_text(p, 'kind'), 'client'), btrim(p ->> 'name'), v_norm, p_actor)
    returning id into v_id;
  end if;
  return jsonb_build_object('party_id', v_id);
end $$;

-- An operation name maps to exactly one app.op_* function with the (actor, payload) signature.
create or replace function app.dispatch(p_actor uuid, p_operation text, p_payload jsonb)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare v_fn text; v_result jsonb;
begin
  if p_operation is null or p_operation !~ '^[a-z]+\.[a-z_]+$' then
    perform app.fail('invalid_input', 'Unknown operation.');
  end if;
  v_fn := 'op_' || replace(p_operation, '.', '_');
  if to_regprocedure('app.' || v_fn || '(uuid, jsonb)') is null then
    perform app.fail('invalid_input', 'Unknown operation.');
  end if;
  execute format('select app.%I($1, $2)', v_fn) into v_result using p_actor, coalesce(p_payload, '{}'::jsonb);
  return coalesce(v_result, '{}'::jsonb);
end $$;

create or replace function public.command(p_command_id uuid, p_operation text, p_payload jsonb default '{}'::jsonb)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare
  v_actor uuid := app.current_person_id();
  v_hash text := md5(coalesce(p_operation, '') || ':' || coalesce(p_payload, '{}'::jsonb)::text);
  v_prior public.command_log;
  v_result jsonb; v_code text; v_message text; v_rows int;
begin
  if v_actor is null then
    return jsonb_build_object('ok', false, 'code', 'unauthenticated', 'message', 'Sign in with an active Luxurycon account.');
  end if;
  if p_command_id is null then
    return jsonb_build_object('ok', false, 'code', 'invalid_input', 'message', 'A command id is required.');
  end if;

  insert into public.command_log (actor_id, command_id, operation, request_hash)
  values (v_actor, p_command_id, coalesce(p_operation, ''), v_hash)
  on conflict (actor_id, command_id) do nothing;
  get diagnostics v_rows = row_count;
  if v_rows = 0 then
    select * into v_prior from public.command_log where actor_id = v_actor and command_id = p_command_id;
    if v_prior.request_hash <> v_hash then
      insert into public.refusal_log (actor_id, operation, code, message)
      values (v_actor, coalesce(p_operation, ''), 'idempotency_conflict', 'Command id reused with different input');
      return jsonb_build_object('ok', false, 'code', 'idempotency_conflict',
        'message', 'This request was already sent with different information. Nothing was changed.');
    end if;
    if v_prior.result is null then
      return jsonb_build_object('ok', false, 'code', 'unavailable', 'message', 'This request is still being saved. Try again.');
    end if;
    return v_prior.result || jsonb_build_object('replayed', true);
  end if;

  perform set_config('app.command_id', p_command_id::text, true);
  perform set_config('app.actor_id', v_actor::text, true);
  begin
    v_result := jsonb_build_object('ok', true) || app.dispatch(v_actor, p_operation, p_payload);
  exception when sqlstate 'P0001' then
    -- a business refusal: everything the command did is rolled back, the refusal is logged apart
    get stacked diagnostics v_message = message_text, v_code = pg_exception_detail;
    delete from public.command_log where actor_id = v_actor and command_id = p_command_id;
    insert into public.refusal_log (actor_id, operation, code, message, subject)
    values (v_actor, p_operation, coalesce(nullif(v_code, ''), 'invalid_input'), v_message,
      (select jsonb_object_agg(k, p_payload -> k) from jsonb_object_keys(coalesce(p_payload, '{}'::jsonb)) k where k like '%\_id'));
    return jsonb_build_object('ok', false, 'code', coalesce(nullif(v_code, ''), 'invalid_input'), 'message', v_message);
  end;
  update public.command_log set result = v_result, completed_at = now()
   where actor_id = v_actor and command_id = p_command_id;
  return v_result;
end $$;
