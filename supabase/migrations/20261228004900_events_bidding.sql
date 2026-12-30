-- Volume 17 EX08 and EX09. Attendees belong to the organizer, offers to the operators. The office sees totals.

create table public.ev_organizers (
  id          uuid primary key default gen_random_uuid(),
  ref         text not null unique,
  name        text not null,
  contact     text not null,
  operators   uuid[] not null check (cardinality(operators) > 0),
  support_id  uuid not null references public.people(id),              -- product owner for exceptions
  state       text not null default 'checking' check (state in ('checking', 'active', 'closed')),
  verified_by uuid references public.people(id),
  verified_at timestamptz,
  verified_note text,
  created_by  uuid not null references public.people(id),
  created_at  timestamptz not null default now()
);
create unique index ev_organizers_name_key on public.ev_organizers (lower(name)) where state <> 'closed';
create table public.ev_events (
  id           uuid primary key default gen_random_uuid(),
  ref          text not null unique,
  organizer_id uuid not null references public.ev_organizers(id),
  title        text not null,
  place        text not null,
  time_zone    text not null,
  opens_at     timestamptz not null,
  closes_at    timestamptz not null check (closes_at > opens_at),
  criteria     text not null,                                          -- who may attend
  cancellation text not null,
  reentry      text not null check (reentry in ('allowed', 'not_allowed')),
  hold_minutes int not null default 15 check (hold_minutes between 1 and 1440),
  paid         boolean not null default false,
  price        numeric(18, 2) check (price > 0),
  currency     text,
  revision     int not null default 0,                                 -- published revision, 0 before the first
  state        text not null default 'draft' check (state in ('draft', 'review', 'published', 'cancelled', 'closed')),
  report       jsonb,
  closed_by    uuid references public.people(id),
  closed_at    timestamptz,
  created_by   uuid not null references public.people(id),
  created_at   timestamptz not null default now(),
  constraint ev_events_paid_ck check (not paid or (price is not null and currency is not null))
);
create index ev_events_organizer_idx on public.ev_events (organizer_id);
create table public.ev_sessions (
  id        uuid primary key default gen_random_uuid(),
  event_id  uuid not null references public.ev_events(id),
  name      text not null,
  starts_at timestamptz not null,
  ends_at   timestamptz not null check (ends_at > starts_at),
  capacity  int not null check (capacity > 0),
  cancelled_at timestamptz,
  unique (event_id, name)
);
create table public.ev_revisions (
  id           uuid primary key default gen_random_uuid(),
  event_id     uuid not null references public.ev_events(id),
  no           int not null,
  content      jsonb not null,
  reason       text,
  published_by uuid not null references public.people(id),
  published_at timestamptz not null default now(),
  unique (event_id, no)
);
create trigger ev_revisions_immutable before update or delete on public.ev_revisions for each row execute function app.block_mutation();
create table public.ev_bookings (
  id           uuid primary key default gen_random_uuid(),
  session_id   uuid not null references public.ev_sessions(id),
  request_key  text not null,                                          -- the same request always gets the same answer
  participant  text not null,
  contact      text,
  places       int not null check (places > 0),
  revision     int not null,
  state        text not null check (state in ('held', 'confirmed', 'expired', 'cancelled', 'review')),
  hold_until   timestamptz not null,
  payment_ref  text,
  paid_amount  numeric(18, 2),
  confirmed_at timestamptz,
  ended_at     timestamptz,
  note         text,
  created_by   uuid not null references public.people(id),
  created_at   timestamptz not null default now(),
  unique (session_id, request_key)
);
create index ev_bookings_state_idx on public.ev_bookings (session_id, state);
create table public.ev_places (                                        -- one registration for each confirmed place
  id         uuid primary key default gen_random_uuid(),
  ref        text not null unique,
  booking_id uuid not null references public.ev_bookings(id),
  no         int not null,
  first_at   timestamptz,
  first_by   uuid references public.people(id),
  entrance   text,
  unique (booking_id, no)
);
create table public.ev_scans (
  id        bigint generated always as identity primary key,
  place_id  uuid references public.ev_places(id),
  event_id  uuid not null references public.ev_events(id),
  outcome   text not null check (outcome in ('first', 'repeat', 'reentry', 'refused')),
  reason    text,
  entrance  text,
  by_id     uuid not null references public.people(id),
  at        timestamptz not null default now()
);
create index ev_scans_place_idx on public.ev_scans (place_id) where place_id is not null;
create index ev_scans_event_idx on public.ev_scans (event_id);
create trigger ev_scans_immutable before update or delete on public.ev_scans for each row execute function app.block_mutation();
create table public.ev_exceptions (                                    -- X11
  id          uuid primary key default gen_random_uuid(),
  ref         text not null unique,
  session_id  uuid not null references public.ev_sessions(id),
  booking_id  uuid references public.ev_bookings(id),
  kind        text not null check (kind in ('capacity', 'late_payment')),
  capacity    int not null,
  confirmed   int not null,
  holds       int not null,
  requested   int not null check (requested > 0),
  proposal    text not null,
  owner_id    uuid not null references public.people(id),
  state       text not null default 'open' check (state in ('open', 'accepted', 'declined')),
  resolution  text,
  asked_by    uuid references public.people(id),
  asked_at    timestamptz not null default now(),
  decided_by  uuid references public.people(id),
  decided_at  timestamptz
);
create unique index ev_exceptions_booking_open on public.ev_exceptions (booking_id) where state = 'open' and booking_id is not null;
create index ev_exceptions_session_idx on public.ev_exceptions (session_id);

create or replace function app.ev_runs(p_person uuid, p_event uuid)
returns boolean language sql stable security definer set search_path = '' as $$ select app.person_is_active(p_person) and exists (select 1 from public.ev_events e join public.ev_organizers o on o.id = e.organizer_id where e.id = p_event and p_person = any (o.operators)) $$;
create or replace function app.ev_oversees(p_person uuid, p_event uuid)
returns boolean language sql stable security definer set search_path = '' as $$ select app.ev_runs(p_person, p_event) or (app.person_is_active(p_person) and (app.person_has_role(p_person, 'MGT') or exists (select 1 from public.ev_events e join public.ev_organizers o on o.id = e.organizer_id where e.id = p_event and o.support_id = p_person))) $$;
create or replace function app.ev_event(p_actor uuid, p_id uuid)
returns public.ev_events language plpgsql security definer set search_path = '' as $$
declare e public.ev_events; begin select * into e from public.ev_events where id = p_id for update; if e.id is null or not app.ev_runs(p_actor, e.id) then perform app.fail('not_found', 'This item is unavailable.'); end if; return e; end $$;
create or replace function app.op_booking_organizer(p_actor uuid, p jsonb)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare o public.ev_organizers; v_people uuid[] := app.ex_uuids(p, 'operators'); w uuid;
begin
  if p ->> 'step' = 'verify' then select * into o from public.ev_organizers where id = app.j_uuid(p, 'organizer_id') for update; if o.id is null or not (app.person_has_role(p_actor, 'MGT') or o.support_id = p_actor) then perform app.fail('not_found', 'This item is unavailable.'); end if; perform app.require_fields(p, 'note'); if o.state <> 'checking' then perform app.fail('invalid_transition', 'This organizer is already checked.'); end if; if o.created_by = p_actor then perform app.fail('forbidden', 'You entered this organizer. Another person checks it.'); end if;
    update public.ev_organizers set state = 'active', verified_by = p_actor, verified_at = now(), verified_note = btrim(p ->> 'note') where id = o.id; perform app.log_event(p_actor, 'EV.ORGANIZER', 'ev_organizer', o.id, o.ref, null, 'checking', 'active', null, p ->> 'note'); return jsonb_build_object('organizer_id', o.id); end if;
  perform app.ex_need(p_actor, 'EX08'); perform app.require_fields(p, 'name', 'contact', 'support_id'); if cardinality(v_people) = 0 then perform app.fail('missing_fields', 'Name the permitted operators.'); end if; foreach w in array v_people || app.j_uuid(p, 'support_id') loop perform app.eng_person(w, 'operator'); if not app.ex_in(w, 'EX08') then perform app.fail('invalid_input', app.person_name(w) || ' is not part of the approved group.'); end if; end loop;
  if app.j_uuid(p, 'organizer_id') is not null then select * into o from public.ev_organizers where id = app.j_uuid(p, 'organizer_id') for update; if o.id is null or not (o.support_id = p_actor or app.person_has_role(p_actor, 'MGT')) then perform app.fail('not_found', 'This item is unavailable.'); end if; end if;
  if exists (select 1 from public.ev_organizers where lower(name) = lower(btrim(p ->> 'name')) and state <> 'closed' and id is distinct from o.id) then perform app.fail('duplicate', 'This organizer already exists.'); end if;
  if o.id is null then insert into public.ev_organizers (ref, name, contact, operators, support_id, created_by) values (app.next_ref('ev_organizer', 'LC-ORG', 4), btrim(p ->> 'name'), btrim(p ->> 'contact'), v_people, app.j_uuid(p, 'support_id'), p_actor) returning * into o; else update public.ev_organizers set name = btrim(p ->> 'name'), contact = btrim(p ->> 'contact'), operators = v_people, support_id = app.j_uuid(p, 'support_id') where id = o.id; end if;
  perform app.log_event(p_actor, 'EV.ORGANIZER', 'ev_organizer', o.id, o.ref, null, null, o.state); return jsonb_build_object('organizer_id', o.id);
end $$;
create or replace function app.op_booking_event(p_actor uuid, p jsonb)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare e public.ev_events; o public.ev_organizers; x jsonb; n int := 0; s public.ev_sessions; v_used int; v_keep uuid[] := '{}';
begin
  if app.j_uuid(p, 'event_id') is not null then e := app.ev_event(p_actor, app.j_uuid(p, 'event_id')); if e.state not in ('draft', 'published') then perform app.fail('invalid_transition', 'This event can no longer be changed.'); end if; select * into o from public.ev_organizers where id = e.organizer_id;
  else select * into o from public.ev_organizers where id = app.j_uuid(p, 'organizer_id'); if o.id is null or not p_actor = any (o.operators) then perform app.fail('not_found', 'This organizer is unavailable.'); end if; end if;
  perform app.ex_need(p_actor, 'EX08'); if o.state <> 'active' then perform app.fail('policy_hold', 'This organizer is not checked yet.'); end if; perform app.require_fields(p, 'title', 'place', 'time_zone', 'opens_at', 'closes_at', 'criteria', 'cancellation', 'reentry', 'sessions');
  if not exists (select 1 from pg_timezone_names where name = p ->> 'time_zone') then perform app.fail('invalid_input', 'Choose a time zone such as Africa/Addis_Ababa.'); end if; if app.j_ts(p, 'closes_at') <= app.j_ts(p, 'opens_at') then perform app.fail('invalid_input', 'Registration closes before it opens.'); end if; if app.j_bool(p, 'paid') then perform app.require_fields(p, 'price', 'currency'); end if;
  if e.state = 'published' and (e.paid, e.price, e.currency) is distinct from (app.j_bool(p, 'paid'), app.j_num(p, 'price'), app.j_text(p, 'currency')) then perform app.fail('policy_hold', 'The price of a published event stays. Cancel it and publish a new one.'); end if;
  if e.id is null then insert into public.ev_events (ref, organizer_id, title, place, time_zone, opens_at, closes_at, criteria, cancellation, reentry, created_by) values (app.next_ref('ev_event', 'LC-EVT', 4), o.id, btrim(p ->> 'title'), btrim(p ->> 'place'), p ->> 'time_zone', app.j_ts(p, 'opens_at'), app.j_ts(p, 'closes_at'), btrim(p ->> 'criteria'), btrim(p ->> 'cancellation'), p ->> 'reentry', p_actor) returning * into e; end if;
  update public.ev_events set title = btrim(p ->> 'title'), place = btrim(p ->> 'place'), time_zone = p ->> 'time_zone', opens_at = app.j_ts(p, 'opens_at'), closes_at = app.j_ts(p, 'closes_at'), criteria = btrim(p ->> 'criteria'), cancellation = btrim(p ->> 'cancellation'), reentry = p ->> 'reentry', hold_minutes = coalesce(app.j_num(p, 'hold_minutes')::int, 15), paid = app.j_bool(p, 'paid'), price = app.j_num(p, 'price'), currency = app.j_text(p, 'currency') where id = e.id;
  for x in select value from jsonb_array_elements(p -> 'sessions') loop
    if app.j_text(x, 'name') is null then continue; end if; perform app.require_fields(x, 'starts_at', 'ends_at', 'capacity'); n := n + 1; select * into s from public.ev_sessions where event_id = e.id and name = btrim(x ->> 'name') for update;
    if app.j_ts(x, 'ends_at') <= app.j_ts(x, 'starts_at') or app.j_num(x, 'capacity') < 1 then perform app.fail('invalid_input', 'Check the times and the capacity of ' || (x ->> 'name') || '.'); end if;
    if s.id is null then insert into public.ev_sessions (event_id, name, starts_at, ends_at, capacity) values (e.id, btrim(x ->> 'name'), app.j_ts(x, 'starts_at'), app.j_ts(x, 'ends_at'), app.j_num(x, 'capacity')::int) returning * into s;
    else if app.j_num(x, 'capacity')::int > s.capacity and e.state = 'published' then perform app.fail('policy_hold', 'More places need a capacity decision.'); end if; v_used := app.ev_used(s.id); if v_used > app.j_num(x, 'capacity') then perform app.fail('policy_hold', v_used || ' places of ' || s.name || ' are already taken.'); end if; update public.ev_sessions set starts_at = app.j_ts(x, 'starts_at'), ends_at = app.j_ts(x, 'ends_at'), capacity = app.j_num(x, 'capacity')::int where id = s.id; end if; v_keep := v_keep || s.id;
  end loop; if n = 0 then perform app.fail('missing_fields', 'Add a session.'); end if;
  if exists (select 1 from public.ev_sessions q where q.event_id = e.id and not q.id = any (v_keep) and exists (select 1 from public.ev_bookings where session_id = q.id)) then perform app.fail('policy_hold', 'A session with bookings cannot be removed.'); end if; delete from public.ev_sessions where event_id = e.id and not id = any (v_keep);
  if e.state = 'published' then perform app.require_fields(p, 'reason'); perform app.ev_publish(p_actor, e.id, p ->> 'reason'); end if;
  perform app.log_event(p_actor, 'EV.EVENT', 'ev_event', e.id, e.ref, null, null, 'saved', e.revision, app.j_text(p, 'reason')); return jsonb_build_object('event_id', e.id, 'ref', e.ref);
end $$;
create or replace function app.ev_publish(p_actor uuid, p_event uuid, p_reason text)
returns void language plpgsql security definer set search_path = '' as $$
declare e public.ev_events;
begin
  update public.ev_events set state = 'published', revision = revision + 1 where id = p_event returning * into e;
  insert into public.ev_revisions (event_id, no, content, reason, published_by) values (e.id, e.revision, jsonb_build_object('title', e.title, 'place', e.place, 'time_zone', e.time_zone, 'opens_at', e.opens_at, 'closes_at', e.closes_at, 'criteria', e.criteria, 'cancellation', e.cancellation, 'reentry', e.reentry, 'price', e.price, 'currency', e.currency, 'sessions', (select jsonb_agg(jsonb_build_object('name', name, 'starts_at', starts_at, 'ends_at', ends_at, 'capacity', capacity) order by starts_at) from public.ev_sessions where event_id = e.id and cancelled_at is null)), p_reason, p_actor);
  perform app.log_event(p_actor, 'EV.PUBLISH', 'ev_event', e.id, e.ref, null, null, 'published', e.revision, p_reason);
end $$;
-- Taking money needs management first. A free event is published by its organizer.
create or replace function app.op_booking_publish(p_actor uuid, p jsonb)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare e public.ev_events := app.ev_event(p_actor, app.j_uuid(p, 'event_id')); v uuid;
begin
  if e.state <> 'draft' then perform app.fail('invalid_transition', 'This event is already published or waiting.'); end if; perform app.ex_need(p_actor, 'EX08');
  if e.paid then update public.ev_events set state = 'review' where id = e.id; v := app.ex_ask(p_actor, 'EXV', 'ev_event', e.id, e.ref, e.revision + 1, null, 'Paid event ' || e.title, jsonb_build_object('basis', e.cancellation, 'amount', e.price, 'currency', e.currency), '[{"requirement":"MGT","label":"Paid tickets"}]'::jsonb); else perform app.ev_publish(p_actor, e.id, null); end if; return jsonb_build_object('event_id', e.id, 'request_id', v);
end $$;
create or replace function app.decide_ev_event(r public.approval_requests, p_actor uuid, p_outcome text, p_reason text)
returns jsonb language plpgsql security definer set search_path = '' as $$
begin if p_outcome = 'approve' then perform app.ev_publish(p_actor, r.subject_id, p_reason); else update public.ev_events set state = 'draft' where id = r.subject_id; perform app.log_event(p_actor, 'EV.PUBLISH', 'ev_event', r.subject_id, r.subject_ref, null, 'review', p_outcome, r.subject_revision, p_reason); end if; return jsonb_build_object('event_id', r.subject_id); end $$;
create or replace function app.ev_used(p_session uuid)
returns int language sql stable security definer set search_path = '' as $$ select coalesce(sum(places), 0)::int from public.ev_bookings where session_id = p_session and (state = 'confirmed' or (state = 'held' and hold_until > clock_timestamp())) $$;
create or replace function app.op_booking_hold(p_actor uuid, p jsonb)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare s public.ev_sessions; e public.ev_events; b public.ev_bookings; v_left int; v_ask int := app.j_num(p, 'places')::int;
begin
  perform app.require_fields(p, 'session_id', 'request_key', 'participant', 'places'); select * into s from public.ev_sessions where id = app.j_uuid(p, 'session_id') for update; if s.id is null or not app.ev_runs(p_actor, s.event_id) then perform app.fail('not_found', 'This session is unavailable.'); end if; select * into e from public.ev_events where id = s.event_id;
  select * into b from public.ev_bookings where session_id = s.id and request_key = btrim(p ->> 'request_key'); if b.id is not null then if b.participant <> btrim(p ->> 'participant') or b.places <> v_ask then perform app.fail('duplicate', 'This request key was used for another booking.'); end if; return jsonb_build_object('event_id', e.id, 'booking_id', b.id, 'state', b.state, 'repeated', true); end if;
  perform app.ex_need(p_actor, 'EX08'); if e.state <> 'published' or s.cancelled_at is not null or now() not between e.opens_at and e.closes_at or now() >= s.ends_at then perform app.fail('policy_hold', 'Registration is not open.'); end if; if v_ask is null or v_ask < 1 then perform app.fail('invalid_input', 'State how many places.'); end if;
  v_left := s.capacity - app.ev_used(s.id); if v_ask > v_left then perform app.fail('policy_hold', case when v_left <= 0 then 'This session is full.' else 'Only ' || v_left || case when v_left = 1 then ' place is' else ' places are' end || ' left. Nothing was booked.' end); end if;
  insert into public.ev_bookings (session_id, request_key, participant, contact, places, revision, state, hold_until, created_by) values (s.id, btrim(p ->> 'request_key'), btrim(p ->> 'participant'), app.j_text(p, 'contact'), v_ask, e.revision, 'held', clock_timestamp() + make_interval(mins => e.hold_minutes), p_actor) returning * into b;
  perform app.log_event(p_actor, 'EV.BOOK', 'ev_event', e.id, e.ref, null, null, 'held', e.revision, null, jsonb_build_object('session', s.name, 'places', v_ask)); return jsonb_build_object('event_id', e.id, 'booking_id', b.id, 'state', 'held', 'repeated', false, 'hold_until', b.hold_until, 'left', v_left - v_ask);
end $$;
create or replace function app.ev_confirm(p_actor uuid, p_booking uuid)
returns void language plpgsql security definer set search_path = '' as $$
declare b public.ev_bookings; k int;
begin update public.ev_bookings set state = 'confirmed', confirmed_at = now() where id = p_booking returning * into b; for k in 1 .. b.places loop insert into public.ev_places (ref, booking_id, no) values (app.next_ref('ev_place', 'LC-REG', 6), b.id, k) on conflict do nothing; end loop; end $$;
create or replace function app.op_booking_confirm(p_actor uuid, p jsonb)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare b public.ev_bookings; s public.ev_sessions; e public.ev_events; o public.ev_organizers; v_paid numeric := app.j_num(p, 'paid_amount'); x public.ev_exceptions;
begin
  select session_id into s.id from public.ev_bookings where id = app.j_uuid(p, 'booking_id'); select * into s from public.ev_sessions where id = s.id for update; if s.id is null or not app.ev_runs(p_actor, s.event_id) then perform app.fail('not_found', 'This booking is unavailable.'); end if; select * into b from public.ev_bookings where id = app.j_uuid(p, 'booking_id') for update; select * into e from public.ev_events where id = s.event_id; select * into o from public.ev_organizers where id = e.organizer_id;
  if b.state = 'confirmed' then return jsonb_build_object('event_id', e.id, 'booking_id', b.id, 'state', 'confirmed', 'repeated', true); end if; if b.state in ('cancelled', 'review') or e.state <> 'published' then perform app.fail('invalid_transition', case b.state when 'review' then 'The payment is with the exception owner.' else 'This booking is closed.' end); end if;
  if e.paid then perform app.require_fields(p, 'payment_ref', 'paid_amount'); if v_paid <> e.price * b.places then perform app.fail('policy_hold', 'The payment does not match ' || app.num_text(e.price * b.places) || ' ' || e.currency || '.'); end if; if exists (select 1 from public.ev_bookings q join public.ev_sessions z on z.id = q.session_id where z.event_id = e.id and q.payment_ref = btrim(p ->> 'payment_ref') and q.id <> b.id) then perform app.fail('duplicate', 'This payment reference belongs to another booking.'); end if; update public.ev_bookings set payment_ref = btrim(p ->> 'payment_ref'), paid_amount = v_paid where id = b.id; end if;
  if b.state = 'expired' or b.hold_until <= clock_timestamp() then
    if not e.paid then update public.ev_bookings set state = 'expired', ended_at = coalesce(ended_at, now()) where id = b.id; return jsonb_build_object('event_id', e.id, 'booking_id', b.id, 'state', 'expired', 'message', 'The hold has run out. Start a new booking.'); end if;
    -- money arrived after the hold ran out. A free place may still be given, nothing more is promised
    update public.ev_bookings set state = 'expired' where id = b.id; if app.ev_used(s.id) + b.places > s.capacity then update public.ev_bookings set state = 'review' where id = b.id;
      insert into public.ev_exceptions (ref, session_id, booking_id, kind, capacity, confirmed, holds, requested, proposal, owner_id, asked_by) values (app.next_ref('ev_exception', 'LC-EVX', 4), s.id, b.id, 'late_payment', s.capacity, (select coalesce(sum(places), 0) from public.ev_bookings where session_id = s.id and state = 'confirmed'), (select coalesce(sum(places), 0) from public.ev_bookings where session_id = s.id and state = 'held' and hold_until > clock_timestamp()), b.places, 'The payment arrived after the hold ran out and no place is free.', o.support_id, p_actor) returning * into x;
      perform app.notify(o.support_id, 'action', 'A paid booking has no place', x.proposal, 'ev_event', e.id, x.ref, 'exception:' || x.id::text, 'ev-exception:' || x.id::text); perform app.log_event(p_actor, 'EV.EXCEPTION', 'ev_event', e.id, e.ref, null, 'expired', 'review', null, x.proposal, jsonb_build_object('exception', x.ref)); return jsonb_build_object('event_id', e.id, 'booking_id', b.id, 'state', 'review', 'exception_id', x.id); end if; end if;
  perform app.ev_confirm(p_actor, b.id); perform app.log_event(p_actor, 'EV.BOOK', 'ev_event', e.id, e.ref, null, b.state, 'confirmed', null, null, jsonb_build_object('session', s.name, 'places', b.places)); return jsonb_build_object('event_id', e.id, 'booking_id', b.id, 'state', 'confirmed', 'repeated', false, 'registrations', (select jsonb_agg(ref order by no) from public.ev_places where booking_id = b.id));
end $$;
create or replace function app.op_booking_cancel(p_actor uuid, p jsonb)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare b public.ev_bookings; s public.ev_sessions; e public.ev_events;
begin
  perform app.require_fields(p, 'reason'); if app.j_uuid(p, 'booking_id') is null then e := app.ev_event(p_actor, app.j_uuid(p, 'event_id')); if e.state not in ('draft', 'published') then perform app.fail('invalid_transition', 'This event is closed.'); end if; update public.ev_events set state = 'cancelled', closed_by = p_actor, closed_at = now() where id = e.id; perform app.log_event(p_actor, 'EV.EVENT', 'ev_event', e.id, e.ref, null, e.state, 'cancelled', e.revision, p ->> 'reason'); return jsonb_build_object('event_id', e.id); end if;
  select * into b from public.ev_bookings where id = app.j_uuid(p, 'booking_id') for update; select * into s from public.ev_sessions where id = b.session_id; if b.id is null or not app.ev_runs(p_actor, s.event_id) then perform app.fail('not_found', 'This booking is unavailable.'); end if; select * into e from public.ev_events where id = s.event_id; if b.state not in ('held', 'confirmed') then perform app.fail('invalid_transition', 'This booking is closed.'); end if; if exists (select 1 from public.ev_places where booking_id = b.id and first_at is not null) then perform app.fail('policy_hold', 'Somebody already entered with this booking.'); end if;
  update public.ev_bookings set state = 'cancelled', ended_at = now(), note = btrim(p ->> 'reason') where id = b.id; perform app.log_event(p_actor, 'EV.BOOK', 'ev_event', e.id, e.ref, null, b.state, 'cancelled', null, null, jsonb_build_object('session', s.name, 'places', b.places)); return jsonb_build_object('event_id', e.id, 'booking_id', b.id, 'state', 'cancelled');
end $$;
-- Connected entrances only: the first valid entry wins under the lock of the registration.
create or replace function app.op_booking_enter(p_actor uuid, p jsonb)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare e public.ev_events := app.ev_event(p_actor, app.j_uuid(p, 'event_id')); l public.ev_places; b public.ev_bookings; s public.ev_sessions; v text; v_why text; v_at timestamptz;
begin
  perform app.require_fields(p, 'registration', 'session_id'); if e.state <> 'published' then perform app.fail('invalid_transition', 'This event is not running.'); end if;
  select q.* into l from public.ev_places q join public.ev_bookings z on z.id = q.booking_id join public.ev_sessions y on y.id = z.session_id where upper(q.ref) = upper(btrim(p ->> 'registration')) and y.event_id = e.id for update of q;
  if l.id is null then v := 'refused'; v_why := 'This registration does not belong to the event.'; else select * into b from public.ev_bookings where id = l.booking_id; select * into s from public.ev_sessions where id = b.session_id; v_at := l.first_at;
    if s.id <> app.j_uuid(p, 'session_id') then v := 'refused'; v_why := 'This registration is for ' || s.name || '.'; elsif b.state <> 'confirmed' or s.cancelled_at is not null then v := 'refused'; v_why := 'This booking is not confirmed.';
    elsif l.first_at is null then v := 'first'; v_at := now(); update public.ev_places set first_at = v_at, first_by = p_actor, entrance = app.j_text(p, 'entrance') where id = l.id; elsif e.reentry = 'allowed' then v := 'reentry'; v_why := 'Entered before. Coming back is allowed.'; else v := 'repeat'; v_why := 'Already entered. Coming back is not allowed.'; end if; end if;
  insert into public.ev_scans (place_id, event_id, outcome, reason, entrance, by_id) values (l.id, e.id, v, v_why, app.j_text(p, 'entrance'), p_actor); return jsonb_build_object('event_id', e.id, 'outcome', v, 'message', coalesce(v_why, 'Welcome.'), 'first_at', v_at, 'registration', l.ref);
end $$;
create or replace function app.op_booking_exception(p_actor uuid, p jsonb)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare s public.ev_sessions; e public.ev_events; x public.ev_exceptions; o public.ev_organizers; v int;
begin
  perform app.require_fields(p, 'session_id', 'requested', 'proposal'); select * into s from public.ev_sessions where id = app.j_uuid(p, 'session_id') for update; if s.id is null or not app.ev_runs(p_actor, s.event_id) then perform app.fail('not_found', 'This session is unavailable.'); end if; select * into e from public.ev_events where id = s.event_id; select * into o from public.ev_organizers where id = e.organizer_id; perform app.ex_need(p_actor, 'EX08'); if e.state <> 'published' then perform app.fail('invalid_transition', 'This event is not published.'); end if;
  v := s.capacity - app.ev_used(s.id); if app.j_num(p, 'requested') < 1 or app.j_num(p, 'requested') <= v then perform app.fail('invalid_input', v || ' places are free. Book them the usual way.'); end if; if o.support_id = p_actor then perform app.fail('forbidden', 'You would decide this yourself. Another operator asks.'); end if;
  insert into public.ev_exceptions (ref, session_id, kind, capacity, confirmed, holds, requested, proposal, owner_id, asked_by) values (app.next_ref('ev_exception', 'LC-EVX', 4), s.id, 'capacity', s.capacity, (select coalesce(sum(places), 0) from public.ev_bookings where session_id = s.id and state = 'confirmed'), (select coalesce(sum(places), 0) from public.ev_bookings where session_id = s.id and state = 'held' and hold_until > clock_timestamp()), app.j_num(p, 'requested')::int, btrim(p ->> 'proposal'), o.support_id, p_actor) returning * into x;
  perform app.notify(o.support_id, 'action', 'More places are asked for than a session has', x.proposal, 'ev_event', e.id, x.ref, 'exception:' || x.id::text, 'ev-exception:' || x.id::text); perform app.log_event(p_actor, 'EV.EXCEPTION', 'ev_event', e.id, e.ref, null, null, 'open', null, x.proposal, jsonb_build_object('exception', x.ref)); return jsonb_build_object('event_id', e.id, 'exception_id', x.id);
end $$;
create or replace function app.op_booking_settle(p_actor uuid, p jsonb)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare x public.ev_exceptions; s public.ev_sessions; e public.ev_events; b public.ev_bookings; v_ok boolean := p ->> 'outcome' = 'accept'; v_cap int := app.j_num(p, 'capacity')::int;
begin
  perform app.require_fields(p, 'exception_id', 'outcome', 'resolution'); select * into x from public.ev_exceptions where id = app.j_uuid(p, 'exception_id') for update; if x.id is null or x.owner_id <> p_actor then perform app.fail('not_found', 'This item is unavailable.'); end if; if x.state <> 'open' then perform app.fail('invalid_transition', 'This is already decided.'); end if; select * into s from public.ev_sessions where id = x.session_id for update; select * into e from public.ev_events where id = s.event_id;
  if v_cap is not null and v_ok then if v_cap <= s.capacity then perform app.fail('invalid_input', 'The new capacity must be higher.'); end if; update public.ev_sessions set capacity = v_cap where id = s.id returning * into s; perform app.ev_publish(p_actor, e.id, p ->> 'resolution'); elsif v_ok and x.kind = 'capacity' then perform app.fail('missing_fields', 'State the capacity the place safely allows.'); end if;
  if x.booking_id is not null then select * into b from public.ev_bookings where id = x.booking_id for update; if v_ok then if app.ev_used(s.id) + b.places > s.capacity then perform app.fail('policy_hold', 'No place is free. Nobody is admitted above the capacity.'); end if; perform app.ev_confirm(p_actor, b.id); else update public.ev_bookings set state = 'cancelled', ended_at = now(), note = btrim(p ->> 'resolution') where id = b.id; end if; end if;
  update public.ev_exceptions set state = case when v_ok then 'accepted' else 'declined' end, resolution = btrim(p ->> 'resolution'), decided_by = p_actor, decided_at = now() where id = x.id; perform app.close_inbox('ev_event', e.id, 'exception:' || x.id::text); perform app.log_event(p_actor, 'EV.EXCEPTION', 'ev_event', e.id, e.ref, null, 'open', case when v_ok then 'accepted' else 'declined' end, null, p ->> 'resolution', jsonb_build_object('exception', x.ref)); return jsonb_build_object('event_id', e.id);
end $$;
-- Totals only. This is what the office sees.
create or replace function app.ev_totals(p_event uuid)
returns jsonb language sql stable security definer set search_path = '' as $$
  select jsonb_build_object('capacity', (select coalesce(sum(capacity), 0) from public.ev_sessions where event_id = p_event and cancelled_at is null), 'confirmed', coalesce(sum(b.places) filter (where b.state = 'confirmed'), 0), 'held', coalesce(sum(b.places) filter (where b.state = 'held' and b.hold_until > clock_timestamp()), 0), 'cancelled', coalesce(sum(b.places) filter (where b.state = 'cancelled'), 0), 'expired', coalesce(sum(b.places) filter (where b.state = 'expired' or (b.state = 'held' and b.hold_until <= clock_timestamp())), 0),
    'entered', (select count(*) from public.ev_places l join public.ev_bookings q on q.id = l.booking_id join public.ev_sessions y on y.id = q.session_id where y.event_id = p_event and l.first_at is not null), 'refused', (select count(*) from public.ev_scans where event_id = p_event and outcome in ('refused', 'repeat')), 'exceptions', (select count(*) from public.ev_exceptions x join public.ev_sessions y on y.id = x.session_id where y.event_id = p_event and x.state = 'open'))
    from public.ev_sessions s left join public.ev_bookings b on b.session_id = s.id where s.event_id = p_event
$$;
create or replace function app.op_booking_finish(p_actor uuid, p jsonb)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare e public.ev_events := app.ev_event(p_actor, app.j_uuid(p, 'event_id')); t jsonb := app.ev_totals(e.id);
begin
  perform app.require_fields(p, 'note'); if e.state not in ('published', 'cancelled') or e.report is not null then perform app.fail('invalid_transition', 'This event cannot be closed now.'); end if; if (t ->> 'exceptions')::int > 0 then perform app.fail('policy_hold', 'An exception is still open.'); end if; if (t ->> 'held')::int > 0 then perform app.fail('policy_hold', 'Places are still held.'); end if; if e.state = 'published' and exists (select 1 from public.ev_sessions where event_id = e.id and cancelled_at is null and ends_at > now()) then perform app.fail('policy_hold', 'A session is not over yet.'); end if;
  update public.ev_events set state = case state when 'cancelled' then state else 'closed' end, report = t || jsonb_build_object('note', btrim(p ->> 'note')), closed_by = p_actor, closed_at = now() where id = e.id; perform app.log_event(p_actor, 'EV.EVENT', 'ev_event', e.id, e.ref, null, e.state, 'closed', e.revision, p ->> 'note', t); return jsonb_build_object('event_id', e.id);
end $$;

-- ---------------------------------------------------------------------------------------------
-- EX09 Bidding
-- ---------------------------------------------------------------------------------------------
create table public.bd_rules (                                         -- the format management approved
  id          uuid primary key default gen_random_uuid(),
  ref         text not null unique,
  name        text not null,
  revision    int not null,
  direction   text not null check (direction in ('highest', 'lowest')),
  tie_rule    text not null check (tie_rule in ('earliest', 'review')),
  second_rule text not null check (second_rule in ('receipt', 'review')), -- equal time: receipt number or a person
  withdrawal  text not null check (withdrawal in ('until_close', 'never')),
  extend_minutes int not null default 0 check (extend_minutes between 0 and 60),
  fees        text not null,
  disputes    text not null,
  state       text not null default 'review' check (state in ('review', 'returned', 'approved', 'refused')),
  created_by  uuid not null references public.people(id),
  created_at  timestamptz not null default now(),
  decided_by  uuid references public.people(id),
  decided_at  timestamptz,
  unique (name, revision)
);
create table public.bd_accounts (
  id          uuid primary key default gen_random_uuid(),
  ref         text not null unique,
  name        text not null,
  contact     text not null,
  people      uuid[] not null default '{}',                            -- employees who take part through this account
  is_company  boolean not null default false,                          -- Luxurycon itself
  state       text not null default 'checking' check (state in ('checking', 'active', 'blocked')),
  verified_by uuid references public.people(id),
  verified_note text,
  created_by  uuid not null references public.people(id),
  created_at  timestamptz not null default now()
);
create unique index bd_accounts_name_key on public.bd_accounts (lower(name));
create unique index bd_accounts_company_key on public.bd_accounts (is_company) where is_company;
create table public.bd_listings (
  id           uuid primary key default gen_random_uuid(),
  ref          text not null unique,
  seller_id    uuid not null references public.bd_accounts(id),        -- the account that opened the lot
  rule_id      uuid not null references public.bd_rules(id),
  title        text not null,
  description  text not null,
  ownership    text not null,
  document_id  uuid references public.documents(id),
  location     text not null,
  quantity     numeric(18, 4) not null check (quantity > 0),
  unit         text not null,
  condition    text not null,
  uncertain    text not null,                                          -- what is not known stays visible
  inspection   text not null,
  currency     text not null,
  limit_amount numeric(18, 2) check (limit_amount > 0),                -- reserve for a sale, ceiling for a purchase
  step         numeric(18, 2) check (step > 0),
  eligibility  text not null,
  opens_at     timestamptz not null,
  closes_at    timestamptz not null check (closes_at > opens_at),      -- exclusive
  reviewer_id  uuid not null references public.people(id),
  revision     int not null default 1,
  state        text not null default 'draft' check (state in ('draft', 'published', 'closed', 'awarded', 'no_award', 'cancelled')),
  published_by uuid references public.people(id),
  published_at timestamptz,
  note         text,
  created_by   uuid not null references public.people(id),
  created_at   timestamptz not null default now()
);
create index bd_listings_state_idx on public.bd_listings (state, closes_at);
create or replace function app.bd_listing_guard()
returns trigger language plpgsql set search_path = '' as $$
begin
  if old.state <> 'draft' and (new.rule_id, new.currency, new.limit_amount, new.step, new.eligibility, new.opens_at, new.quantity, new.unit, new.title, new.description, new.revision, new.seller_id) is distinct from (old.rule_id, old.currency, old.limit_amount, old.step, old.eligibility, old.opens_at, old.quantity, old.unit, old.title, old.description, old.revision, old.seller_id) then
    raise exception 'The published rules of a lot do not change.' using errcode = 'P0001', detail = 'immutable'; end if; return new;
end $$;
create trigger bd_listings_guard before update on public.bd_listings for each row execute function app.bd_listing_guard();
create table public.bd_bids (
  id          uuid primary key default gen_random_uuid(),
  no          bigint generated always as identity unique,
  ref         text not null unique,
  listing_id  uuid not null references public.bd_listings(id),
  account_id  uuid not null references public.bd_accounts(id),
  request_key text not null,
  amount      numeric(18, 2) not null,
  revision    int not null,
  received_at timestamptz not null,                                    -- server time
  state       text not null check (state in ('valid', 'rejected', 'withdrawn', 'disqualified')),
  reason      text,
  changed_at  timestamptz,
  changed_by  uuid references public.people(id),
  entered_by  uuid not null references public.people(id),
  unique (listing_id, account_id, request_key)
);
create index bd_bids_listing_idx on public.bd_bids (listing_id, state);
create table public.bd_results (                                       -- X12
  id           uuid primary key default gen_random_uuid(),
  listing_id   uuid not null references public.bd_listings(id),
  round        int not null,
  cutoff       timestamptz not null,
  eligible     jsonb not null,
  bid_id       uuid references public.bd_bids(id),
  basis        text not null,
  needs_review boolean not null default false,
  state        text not null default 'open' check (state in ('open', 'confirmed', 'returned', 'no_award')),
  reviewer_id  uuid not null references public.people(id),
  note         text,
  closed_by    uuid not null references public.people(id),
  closed_at    timestamptz not null default now(),
  decided_at   timestamptz,
  unique (listing_id, round)
);
create unique index bd_results_one_award on public.bd_results (listing_id) where state = 'confirmed';
create table public.bd_disputes (
  id         uuid primary key default gen_random_uuid(),
  ref        text not null unique,
  listing_id uuid not null references public.bd_listings(id),
  account_id uuid references public.bd_accounts(id),
  stage      text not null check (stage in ('award', 'delivery')),
  details    text not null,
  raised_by  uuid not null references public.people(id),
  raised_at  timestamptz not null default now(),
  outcome    text,
  settled_by uuid references public.people(id),
  settled_at timestamptz
);
create index bd_disputes_listing_idx on public.bd_disputes (listing_id);
create table public.bd_fulfilments (
  id           uuid primary key default gen_random_uuid(),
  ref          text not null unique,
  listing_id   uuid not null unique references public.bd_listings(id),
  bid_id       uuid not null unique references public.bd_bids(id),
  agreed       text not null,
  collected_on date,
  delivered_on date,
  inspected_on date,
  inspection   text,
  paid_on      date,                                                    -- payment and receipt are two separate facts
  payment_ref  text,
  buy_request_id uuid references public.buy_requests(id),               -- only for Luxurycon, only after F01
  disposal_ref text,
  state        text not null default 'open' check (state in ('open', 'closed')),
  closed_by    uuid references public.people(id),
  closed_at    timestamptz
);

create or replace function app.bd_works(p_person uuid)
returns boolean language sql stable security definer set search_path = '' as $$ select app.person_is_active(p_person) and (app.ex_sees(p_person, 'EX09') and not (app.person_has_role(p_person, 'AUD') and not app.ex_in(p_person, 'EX09'))) $$;
-- Somebody who takes part, as seller or bidder, decides nothing about the lot.
create or replace function app.bd_involved(p_person uuid, p_listing uuid)
returns boolean language sql stable security definer set search_path = '' as $$
  select exists (select 1 from public.bd_accounts a where p_person = any (a.people) and (a.id = (select seller_id from public.bd_listings where id = p_listing) or exists (select 1 from public.bd_bids where listing_id = p_listing and account_id = a.id)))
$$;
create or replace function app.bd_listing(p_actor uuid, p_id uuid)
returns public.bd_listings language plpgsql security definer set search_path = '' as $$
declare l public.bd_listings; begin select * into l from public.bd_listings where id = p_id for update; if l.id is null or not app.bd_works(p_actor) then perform app.fail('not_found', 'This item is unavailable.'); end if; return l; end $$;
create or replace function app.op_bidding_rules(p_actor uuid, p jsonb)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare r public.bd_rules; v uuid;
begin
  perform app.ex_need(p_actor, 'EX09'); perform app.require_fields(p, 'name', 'direction', 'tie_rule', 'second_rule', 'withdrawal', 'fees', 'disputes'); if p ->> 'direction' not in ('highest', 'lowest') or p ->> 'tie_rule' not in ('earliest', 'review') or p ->> 'second_rule' not in ('receipt', 'review') or p ->> 'withdrawal' not in ('until_close', 'never') then perform app.fail('invalid_input', 'Choose every rule.'); end if;
  insert into public.bd_rules (ref, name, revision, direction, tie_rule, second_rule, withdrawal, extend_minutes, fees, disputes, created_by) values (app.next_ref('bd_rule', 'LC-BRL', 4), btrim(p ->> 'name'), coalesce((select max(revision) from public.bd_rules where name = btrim(p ->> 'name')), 0) + 1, p ->> 'direction', p ->> 'tie_rule', p ->> 'second_rule', p ->> 'withdrawal', coalesce(app.j_num(p, 'extend_minutes')::int, 0), btrim(p ->> 'fees'), btrim(p ->> 'disputes'), p_actor) returning * into r;
  v := app.ex_ask(p_actor, 'EXR', 'bd_rule', r.id, r.ref, r.revision, null, 'Bidding rules: ' || r.name || ', revision ' || r.revision, jsonb_build_object('basis', case r.direction when 'highest' then 'The highest valid offer leads.' else 'The lowest valid offer leads.' end || ' ' || r.disputes, 'note', r.fees), '[{"requirement":"MGT","label":"Auction format"}]'::jsonb); perform app.log_event(p_actor, 'BD.RULES', 'bd_rule', r.id, r.ref, null, null, 'review', r.revision); return jsonb_build_object('rule_id', r.id, 'request_id', v);
end $$;
create or replace function app.decide_bd_rule(r public.approval_requests, p_actor uuid, p_outcome text, p_reason text)
returns jsonb language plpgsql security definer set search_path = '' as $$
begin update public.bd_rules set state = case p_outcome when 'approve' then 'approved' when 'return' then 'returned' else 'refused' end, decided_by = p_actor, decided_at = now() where id = r.subject_id; perform app.log_event(p_actor, 'BD.RULES', 'bd_rule', r.subject_id, r.subject_ref, null, 'review', p_outcome, r.subject_revision, p_reason); return jsonb_build_object('rule_id', r.subject_id); end $$;
create or replace function app.op_bidding_account(p_actor uuid, p jsonb)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare a public.bd_accounts;
begin
  if app.j_uuid(p, 'account_id') is not null then select * into a from public.bd_accounts where id = app.j_uuid(p, 'account_id') for update; if a.id is null or not app.bd_works(p_actor) then perform app.fail('not_found', 'This item is unavailable.'); end if; perform app.require_fields(p, 'note', 'state'); if a.created_by = p_actor or p_actor = any (a.people) then perform app.fail('forbidden', 'Another person checks this account.'); end if; if p ->> 'state' not in ('active', 'blocked') then perform app.fail('invalid_input', 'Choose active or blocked.'); end if;
    update public.bd_accounts set state = p ->> 'state', verified_by = p_actor, verified_note = btrim(p ->> 'note') where id = a.id; perform app.log_event(p_actor, 'BD.ACCOUNT', 'bd_account', a.id, a.ref, null, a.state, p ->> 'state', null, p ->> 'note'); return jsonb_build_object('account_id', a.id); end if;
  perform app.ex_need(p_actor, 'EX09'); perform app.require_fields(p, 'name', 'contact'); if app.j_bool(p, 'is_company') and cardinality(app.ex_uuids(p, 'people')) = 0 then perform app.fail('missing_fields', 'Name the employees who act for Luxurycon.'); end if; if exists (select 1 from public.bd_accounts where lower(name) = lower(btrim(p ->> 'name')) or (is_company and app.j_bool(p, 'is_company'))) then perform app.fail('duplicate', 'This account already exists.'); end if;
  insert into public.bd_accounts (ref, name, contact, people, is_company, created_by) values (app.next_ref('bd_account', 'LC-BAC', 4), btrim(p ->> 'name'), btrim(p ->> 'contact'), app.ex_uuids(p, 'people'), app.j_bool(p, 'is_company'), p_actor) returning * into a; perform app.log_event(p_actor, 'BD.ACCOUNT', 'bd_account', a.id, a.ref, null, null, 'checking'); return jsonb_build_object('account_id', a.id);
end $$;
create or replace function app.op_bidding_listing(p_actor uuid, p jsonb)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare l public.bd_listings; a public.bd_accounts; r public.bd_rules;
begin
  if app.j_uuid(p, 'listing_id') is not null then l := app.bd_listing(p_actor, app.j_uuid(p, 'listing_id')); if l.state <> 'draft' then perform app.fail('invalid_transition', 'The published rules of a lot do not change.'); end if; end if; perform app.ex_need(p_actor, 'EX09');
  perform app.require_fields(p, 'seller_id', 'rule_id', 'title', 'description', 'ownership', 'location', 'quantity', 'unit', 'condition', 'uncertain', 'inspection', 'currency', 'eligibility', 'opens_at', 'closes_at', 'reviewer_id'); select * into a from public.bd_accounts where id = app.j_uuid(p, 'seller_id') and state = 'active'; if a.id is null then perform app.fail('policy_hold', 'The account that opens the lot is not checked.'); end if; if p_actor = any (a.people) then perform app.fail('forbidden', 'You take part through this account. Another operator prepares the lot.'); end if;
  select * into r from public.bd_rules where id = app.j_uuid(p, 'rule_id') and state = 'approved'; if r.id is null then perform app.fail('policy_hold', 'Management has not approved these bidding rules.'); end if; if app.j_ts(p, 'closes_at') <= app.j_ts(p, 'opens_at') or app.j_num(p, 'quantity') <= 0 then perform app.fail('invalid_input', 'Check the times and the quantity.'); end if; if app.j_uuid(p, 'reviewer_id') = p_actor or app.j_uuid(p, 'reviewer_id') = any (a.people) or not app.ex_in(app.j_uuid(p, 'reviewer_id'), 'EX09') then perform app.fail('invalid_input', 'The reviewer must be independent and part of the approved group.'); end if; perform app.stock_evidence(p_actor, app.j_uuid(p, 'document_id'));
  if l.id is null then insert into public.bd_listings (ref, seller_id, rule_id, title, description, ownership, document_id, location, quantity, unit, condition, uncertain, inspection, currency, limit_amount, step, eligibility, opens_at, closes_at, reviewer_id, created_by) values (app.next_ref('bd_listing', 'LC-LOT', 5), a.id, r.id, btrim(p ->> 'title'), btrim(p ->> 'description'), btrim(p ->> 'ownership'), app.j_uuid(p, 'document_id'), btrim(p ->> 'location'), app.j_num(p, 'quantity'), btrim(p ->> 'unit'), btrim(p ->> 'condition'), btrim(p ->> 'uncertain'), btrim(p ->> 'inspection'), btrim(p ->> 'currency'), app.j_num(p, 'limit_amount'), app.j_num(p, 'step'), btrim(p ->> 'eligibility'), app.j_ts(p, 'opens_at'), app.j_ts(p, 'closes_at'), app.j_uuid(p, 'reviewer_id'), p_actor) returning * into l;
  else update public.bd_listings set seller_id = a.id, rule_id = r.id, title = btrim(p ->> 'title'), description = btrim(p ->> 'description'), ownership = btrim(p ->> 'ownership'), document_id = app.j_uuid(p, 'document_id'), location = btrim(p ->> 'location'), quantity = app.j_num(p, 'quantity'), unit = btrim(p ->> 'unit'), condition = btrim(p ->> 'condition'), uncertain = btrim(p ->> 'uncertain'), inspection = btrim(p ->> 'inspection'), currency = btrim(p ->> 'currency'), limit_amount = app.j_num(p, 'limit_amount'), step = app.j_num(p, 'step'), eligibility = btrim(p ->> 'eligibility'), opens_at = app.j_ts(p, 'opens_at'), closes_at = app.j_ts(p, 'closes_at'), reviewer_id = app.j_uuid(p, 'reviewer_id'), revision = revision + 1 where id = l.id; end if;
  perform app.log_event(p_actor, 'BD.LISTING', 'bd_listing', l.id, l.ref, null, null, 'draft', l.revision); return jsonb_build_object('listing_id', l.id, 'ref', l.ref);
end $$;
create or replace function app.op_bidding_publish(p_actor uuid, p jsonb)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare l public.bd_listings := app.bd_listing(p_actor, app.j_uuid(p, 'listing_id'));
begin
  perform app.ex_need(p_actor, 'EX09'); if l.state <> 'draft' then perform app.fail('invalid_transition', 'This lot is already published.'); end if; if l.created_by = p_actor or app.bd_involved(p_actor, l.id) then perform app.fail('forbidden', 'Another operator checks and publishes the lot.'); end if; if l.closes_at <= now() then perform app.fail('policy_hold', 'The closing time has passed.'); end if;
  update public.bd_listings set state = 'published', published_by = p_actor, published_at = now() where id = l.id; perform app.log_event(p_actor, 'BD.LISTING', 'bd_listing', l.id, l.ref, null, 'draft', 'published', l.revision); return jsonb_build_object('listing_id', l.id);
end $$;
-- p_at is the clock of the server. The command never takes a time from the sender.
create or replace function app.bd_receive(p_actor uuid, p_listing uuid, p_account uuid, p_amount numeric, p_key text, p_revision int, p_at timestamptz)
returns public.bd_bids language plpgsql security definer set search_path = '' as $$
declare l public.bd_listings; r public.bd_rules; a public.bd_accounts; b public.bd_bids; v_best numeric; v_why text;
begin
  select * into l from public.bd_listings where id = p_listing for update; select * into b from public.bd_bids where listing_id = p_listing and account_id = p_account and request_key = p_key; if b.id is not null then if b.amount <> p_amount then perform app.fail('duplicate', 'This request key was used for another offer.'); end if; return b; end if;
  select * into r from public.bd_rules where id = l.rule_id; select * into a from public.bd_accounts where id = p_account; select case r.direction when 'highest' then max(amount) else min(amount) end into v_best from public.bd_bids where listing_id = l.id and state = 'valid' and account_id <> p_account;
  v_why := case when l.state <> 'published' then 'The lot is not open.' when a.state is distinct from 'active' then 'The account is not checked.' when a.id = l.seller_id then 'The account opened this lot.' when p_revision is distinct from l.revision then 'The offer names another revision of the rules.' when p_at < l.opens_at then 'Received before the opening.' when p_at >= l.closes_at then 'Received at or after the closing time.' when p_amount is null or p_amount <= 0 then 'The amount is not valid.'
    when l.limit_amount is not null and r.direction = 'highest' and p_amount < l.limit_amount then 'Below the published lowest price.' when l.limit_amount is not null and r.direction = 'lowest' and p_amount > l.limit_amount then 'Above the published highest price.' when l.step is not null and mod(p_amount - coalesce(l.limit_amount, 0), l.step) <> 0 then 'The amount does not follow the published step.' end;
  insert into public.bd_bids (ref, listing_id, account_id, request_key, amount, revision, received_at, state, reason, entered_by) values (app.next_ref('bd_bid', 'LC-BID', 6), l.id, p_account, p_key, coalesce(p_amount, 0), coalesce(p_revision, 0), p_at, case when v_why is null then 'valid' else 'rejected' end, v_why, p_actor) returning * into b;
  if v_why is null then update public.bd_bids set state = 'withdrawn', reason = 'Replaced by ' || b.ref, changed_at = p_at, changed_by = p_actor where listing_id = l.id and account_id = p_account and state = 'valid' and id <> b.id;
    if r.extend_minutes > 0 and l.closes_at - p_at <= make_interval(mins => r.extend_minutes) then update public.bd_listings set closes_at = p_at + make_interval(mins => r.extend_minutes) where id = l.id and closes_at < p_at + make_interval(mins => r.extend_minutes); end if; end if; return b;
end $$;
create or replace function app.op_bidding_offer(p_actor uuid, p jsonb)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare l public.bd_listings := app.bd_listing(p_actor, app.j_uuid(p, 'listing_id')); b public.bd_bids;
begin
  perform app.require_fields(p, 'account_id', 'amount', 'request_key', 'revision'); perform app.ex_need(p_actor, 'EX09'); if not exists (select 1 from public.bd_accounts where id = app.j_uuid(p, 'account_id')) then perform app.fail('invalid_input', 'Choose the account.'); end if; if l.reviewer_id = p_actor then perform app.fail('forbidden', 'You review this lot. Another person enters offers.'); end if;
  b := app.bd_receive(p_actor, l.id, app.j_uuid(p, 'account_id'), app.j_num(p, 'amount'), btrim(p ->> 'request_key'), app.j_num(p, 'revision')::int, clock_timestamp());
  -- the history of the lot names the receipt, never the amount
  perform app.log_event(p_actor, 'BD.OFFER', 'bd_listing', l.id, l.ref, null, null, b.state, l.revision, b.reason, jsonb_build_object('receipt', b.ref)); return jsonb_build_object('listing_id', l.id, 'bid_id', b.id, 'receipt', b.ref, 'state', b.state, 'reason', b.reason);
end $$;
create or replace function app.op_bidding_withdraw(p_actor uuid, p jsonb)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare b public.bd_bids; l public.bd_listings; r public.bd_rules; v text := coalesce(app.j_text(p, 'kind'), 'withdraw');
begin
  perform app.require_fields(p, 'bid_id', 'reason'); select listing_id into l.id from public.bd_bids where id = app.j_uuid(p, 'bid_id'); l := app.bd_listing(p_actor, l.id); select * into b from public.bd_bids where id = app.j_uuid(p, 'bid_id') for update; select * into r from public.bd_rules where id = l.rule_id; if b.state <> 'valid' then perform app.fail('invalid_transition', 'This offer is not valid any more.'); end if;
  if v = 'withdraw' then if r.withdrawal = 'never' or l.state <> 'published' or clock_timestamp() >= l.closes_at then perform app.fail('policy_hold', 'The published rules do not allow withdrawing now.'); end if;
  elsif v = 'disqualify' then if l.reviewer_id <> p_actor or app.bd_involved(p_actor, l.id) then perform app.fail('forbidden', 'The independent reviewer disqualifies an offer.'); end if; if l.state not in ('published', 'closed') then perform app.fail('invalid_transition', 'The lot is settled.'); end if; else perform app.fail('invalid_input', 'Choose the step.'); end if;
  update public.bd_bids set state = case v when 'withdraw' then 'withdrawn' else 'disqualified' end, reason = btrim(p ->> 'reason'), changed_at = now(), changed_by = p_actor where id = b.id; if v = 'disqualify' and l.state = 'closed' then update public.bd_results set state = 'returned', note = 'An offer was disqualified.', decided_at = now() where listing_id = l.id and state = 'open'; perform app.bd_close(p_actor, l.id); end if;
  perform app.log_event(p_actor, 'BD.OFFER', 'bd_listing', l.id, l.ref, null, 'valid', v, l.revision, p ->> 'reason', jsonb_build_object('receipt', b.ref)); return jsonb_build_object('listing_id', l.id);
end $$;
-- The same offers and the same rules always give the same proposal.
create or replace function app.bd_close(p_actor uuid, p_listing uuid)
returns public.bd_results language plpgsql security definer set search_path = '' as $$
declare l public.bd_listings; r public.bd_rules; v_top numeric; v_set jsonb; w public.bd_bids; n int; v_first timestamptz; v_same int; v_basis text; v_check boolean := false; z public.bd_results;
begin
  select * into l from public.bd_listings where id = p_listing for update; select * into r from public.bd_rules where id = l.rule_id;
  select coalesce(jsonb_agg(jsonb_build_object('receipt', ref, 'account_id', account_id, 'amount', amount, 'received_at', received_at, 'state', state, 'reason', reason) order by no), '[]'::jsonb) into v_set from public.bd_bids where listing_id = l.id;
  select case r.direction when 'highest' then max(amount) else min(amount) end into v_top from public.bd_bids where listing_id = l.id and state = 'valid'; select count(*), min(received_at) into n, v_first from public.bd_bids where listing_id = l.id and state = 'valid' and amount = v_top; select count(*) into v_same from public.bd_bids where listing_id = l.id and state = 'valid' and amount = v_top and received_at = v_first;
  if n = 0 then v_basis := 'No valid offer was received.'; elsif n = 1 then v_basis := case r.direction when 'highest' then 'The highest valid offer.' else 'The lowest valid offer.' end; elsif r.tie_rule = 'review' then v_basis := n || ' equal offers. The rules leave this to the reviewer.'; v_check := true;
  elsif v_same = 1 then v_basis := n || ' equal offers. The earliest leads.'; elsif r.second_rule = 'receipt' then v_basis := v_same || ' equal offers at the same time. The lower receipt number leads.'; else v_basis := v_same || ' equal offers at the same time. The rules leave this to the reviewer.'; v_check := true; end if;
  if n > 0 and not v_check then select * into w from public.bd_bids where listing_id = l.id and state = 'valid' and amount = v_top order by received_at, no limit 1; end if;
  insert into public.bd_results (listing_id, round, cutoff, eligible, bid_id, basis, needs_review, reviewer_id, closed_by) values (l.id, (select coalesce(max(round), 0) + 1 from public.bd_results where listing_id = l.id), l.closes_at, v_set, w.id, v_basis, v_check, l.reviewer_id, p_actor) returning * into z; update public.bd_listings set state = 'closed' where id = l.id;
  perform app.notify(l.reviewer_id, 'action', 'Review the result of a lot', l.title, 'bd_listing', l.id, l.ref, 'review', 'bd-review:' || z.id::text); return z;
end $$;
create or replace function app.op_bidding_close(p_actor uuid, p jsonb)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare l public.bd_listings := app.bd_listing(p_actor, app.j_uuid(p, 'listing_id')); z public.bd_results;
begin
  if app.j_bool(p, 'cancel') then perform app.require_fields(p, 'note'); if l.state not in ('draft', 'published') then perform app.fail('invalid_transition', 'This lot is already closed.'); end if; if app.bd_involved(p_actor, l.id) then perform app.fail('forbidden', 'You take part in this lot.'); end if; update public.bd_listings set state = 'cancelled', note = btrim(p ->> 'note') where id = l.id; perform app.log_event(p_actor, 'BD.LISTING', 'bd_listing', l.id, l.ref, null, l.state, 'cancelled', l.revision, p ->> 'note'); return jsonb_build_object('listing_id', l.id); end if;
  if l.state <> 'published' then perform app.fail('invalid_transition', 'This lot is not open.'); end if; if clock_timestamp() < l.closes_at then perform app.fail('policy_hold', 'The closing time is not reached.'); end if; z := app.bd_close(p_actor, l.id); perform app.log_event(p_actor, 'BD.LISTING', 'bd_listing', l.id, l.ref, null, 'published', 'closed', l.revision, z.basis); return jsonb_build_object('listing_id', l.id, 'result_id', z.id);
end $$;
create or replace function app.op_bidding_award(p_actor uuid, p jsonb)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare z public.bd_results; l public.bd_listings; b public.bd_bids; v text := p ->> 'outcome'; f public.bd_fulfilments; r public.bd_rules;
begin
  perform app.require_fields(p, 'result_id', 'outcome', 'note'); select listing_id into l.id from public.bd_results where id = app.j_uuid(p, 'result_id'); l := app.bd_listing(p_actor, l.id); select * into z from public.bd_results where id = app.j_uuid(p, 'result_id') for update; if z.reviewer_id <> p_actor then perform app.fail('forbidden', 'The independent reviewer records the outcome.'); end if; if app.bd_involved(p_actor, l.id) then perform app.fail('forbidden', 'You take part in this lot. Nobody decides about their own offer.'); end if;
  if z.state <> 'open' then if z.state = 'confirmed' then perform app.ex_halt('EX09', p_actor, 'A second award was tried for ' || l.ref || '.', 'bd_listing', l.id, l.ref); return jsonb_build_object('listing_id', l.id, 'state', 'confirmed', 'repeated', true, 'message', 'This lot is already awarded. Bidding is stopped until this is explained.'); end if; perform app.fail('invalid_transition', 'This result was replaced.'); end if;
  if exists (select 1 from public.bd_disputes where listing_id = l.id and stage = 'award' and settled_at is null) then perform app.fail('policy_hold', 'A dispute is still open.'); end if; select * into r from public.bd_rules where id = l.rule_id;
  if v = 'confirm' then
    select * into b from public.bd_bids where id = coalesce(z.bid_id, app.j_uuid(p, 'bid_id')) and listing_id = l.id and state = 'valid' for update; if b.id is null then perform app.fail('missing_fields', 'Choose one of the equal offers.'); end if; if b.amount <> (select case r.direction when 'highest' then max(amount) else min(amount) end from public.bd_bids where listing_id = l.id and state = 'valid') then perform app.fail('policy_hold', 'Only a leading offer can be confirmed.'); end if;
    update public.bd_results set state = 'confirmed', bid_id = b.id, note = btrim(p ->> 'note'), decided_at = now() where id = z.id; update public.bd_listings set state = 'awarded' where id = l.id; insert into public.bd_fulfilments (ref, listing_id, bid_id, agreed) values (app.next_ref('bd_fulfilment', 'LC-FUL', 5), l.id, b.id, l.title || ', ' || app.qty_text(l.quantity, l.unit)) returning * into f;
  elsif v = 'none' then update public.bd_results set state = 'no_award', note = btrim(p ->> 'note'), decided_at = now() where id = z.id; update public.bd_listings set state = 'no_award' where id = l.id; else perform app.fail('invalid_input', 'Choose confirm or no award.'); end if;
  perform app.close_inbox('bd_listing', l.id, 'review'); perform app.log_event(p_actor, 'BD.AWARD', 'bd_listing', l.id, l.ref, null, 'closed', case v when 'confirm' then 'awarded' else 'no_award' end, l.revision, p ->> 'note'); return jsonb_build_object('listing_id', l.id, 'state', case v when 'confirm' then 'confirmed' else 'no_award' end, 'fulfilment_id', f.id);
end $$;
create or replace function app.op_bidding_dispute(p_actor uuid, p jsonb)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare l public.bd_listings; d public.bd_disputes;
begin
  if app.j_uuid(p, 'dispute_id') is not null then select * into d from public.bd_disputes where id = app.j_uuid(p, 'dispute_id') for update; l := app.bd_listing(p_actor, d.listing_id); perform app.require_fields(p, 'outcome'); if d.settled_at is not null then perform app.fail('invalid_transition', 'This dispute is settled.'); end if; if l.reviewer_id <> p_actor or d.raised_by = p_actor or app.bd_involved(p_actor, l.id) then perform app.fail('forbidden', 'The independent reviewer settles a dispute.'); end if; update public.bd_disputes set outcome = btrim(p ->> 'outcome'), settled_by = p_actor, settled_at = now() where id = d.id; perform app.close_inbox('bd_listing', l.id, 'dispute:' || d.id::text);
  else l := app.bd_listing(p_actor, app.j_uuid(p, 'listing_id')); perform app.require_fields(p, 'details'); if l.state in ('draft', 'cancelled') then perform app.fail('invalid_transition', 'This lot was not run.'); end if; insert into public.bd_disputes (ref, listing_id, account_id, stage, details, raised_by) values (app.next_ref('bd_dispute', 'LC-DSP', 4), l.id, app.j_uuid(p, 'account_id'), case when l.state = 'awarded' then 'delivery' else 'award' end, btrim(p ->> 'details'), p_actor) returning * into d; perform app.notify(l.reviewer_id, 'action', 'A dispute about a lot', l.title, 'bd_listing', l.id, d.ref, 'dispute:' || d.id::text, 'bd-dispute:' || d.id::text); end if;
  perform app.log_event(p_actor, 'BD.DISPUTE', 'bd_listing', l.id, l.ref, null, null, case when app.j_uuid(p, 'dispute_id') is null then 'open' else 'settled' end, null, null, jsonb_build_object('dispute', d.ref)); return jsonb_build_object('listing_id', l.id, 'dispute_id', d.id);
end $$;
create or replace function app.op_bidding_fulfil(p_actor uuid, p jsonb)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare f public.bd_fulfilments; l public.bd_listings; v_co boolean; v_buys boolean; r public.bd_rules; v_buy uuid := app.j_uuid(p, 'buy_request_id');
begin
  select * into f from public.bd_fulfilments where id = app.j_uuid(p, 'fulfilment_id') for update; if f.id is null then perform app.fail('not_found', 'This item is unavailable.'); end if; l := app.bd_listing(p_actor, f.listing_id); select * into r from public.bd_rules where id = l.rule_id; if f.state <> 'open' then perform app.fail('invalid_transition', 'This delivery is closed.'); end if;
  if v_buy is not null and not exists (select 1 from public.buy_requests b where b.id = v_buy and b.state = 'sent' and exists (select 1 from public.buy_needs q where q.request_id = b.id and q.state = 'cleared') and not exists (select 1 from public.buy_needs q where q.request_id = b.id and q.state not in ('cleared', 'cancelled'))) then perform app.fail('policy_hold', 'This purchase request is not approved.'); end if; if app.j_date(p, 'inspected_on') is not null then perform app.require_fields(p, 'inspection'); end if; if app.j_date(p, 'paid_on') is not null then perform app.require_fields(p, 'payment_ref'); end if;
  update public.bd_fulfilments set collected_on = coalesce(app.j_date(p, 'collected_on'), collected_on), delivered_on = coalesce(app.j_date(p, 'delivered_on'), delivered_on), inspected_on = coalesce(app.j_date(p, 'inspected_on'), inspected_on), inspection = coalesce(app.j_text(p, 'inspection'), inspection), paid_on = coalesce(app.j_date(p, 'paid_on'), paid_on), payment_ref = coalesce(app.j_text(p, 'payment_ref'), payment_ref), buy_request_id = coalesce(v_buy, buy_request_id), disposal_ref = coalesce(app.j_text(p, 'disposal_ref'), disposal_ref) where id = f.id returning * into f;
  if app.j_bool(p, 'close') then select bool_or(a.is_company), bool_or(a.is_company and (a.id = l.seller_id) = (r.direction = 'lowest')) into v_co, v_buys from public.bd_accounts a where a.id in (l.seller_id, (select account_id from public.bd_bids where id = f.bid_id));
    if v_co and v_buys and f.buy_request_id is null then perform app.fail('policy_hold', 'Luxurycon buys here. A result is not a purchase: the approved purchase request is missing.'); end if; if v_co and not v_buys and f.disposal_ref is null then perform app.fail('policy_hold', 'Luxurycon sells here. The approved disposal is missing.'); end if;
    if f.delivered_on is null and f.collected_on is null or f.inspected_on is null or f.paid_on is null then perform app.fail('policy_hold', 'Delivery, inspection and payment are each recorded first.'); end if; if exists (select 1 from public.bd_disputes where listing_id = l.id and settled_at is null) then perform app.fail('policy_hold', 'A dispute is still open.'); end if; update public.bd_fulfilments set state = 'closed', closed_by = p_actor, closed_at = now() where id = f.id; end if;
  perform app.log_event(p_actor, 'BD.FULFIL', 'bd_listing', l.id, l.ref, null, 'open', case when app.j_bool(p, 'close') then 'closed' else 'updated' end); return jsonb_build_object('listing_id', l.id);
end $$;
