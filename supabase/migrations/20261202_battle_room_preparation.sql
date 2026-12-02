-- Preparation is a reserved seat; NULL preparation timestamp means active.
alter table public.battle_rooms
  add column if not exists host_preparing_since timestamptz,
  add column if not exists guest_preparing_since timestamptz;

create or replace function public.track_battle_room_preparation()
returns trigger language plpgsql set search_path = '' as $$
begin
  if new.host_user_id is distinct from old.host_user_id then
    new.host_preparing_since := case when new.host_user_id is null then null else now() end;
  end if;
  if new.guest_user_id is distinct from old.guest_user_id then
    new.guest_preparing_since := case when new.guest_user_id is null then null else now() end;
  end if;
  return new;
end;
$$;
create trigger track_battle_room_preparation
before update on public.battle_rooms
for each row execute function public.track_battle_room_preparation();

create or replace function public.activate_battle_room_seat(p_room_id text, p_seat_key text)
returns boolean language plpgsql security definer set search_path = '' as $$
begin
  if auth.uid() is null then return false; end if;
  if p_seat_key = 'player1' then
    update public.battle_rooms set host_preparing_since = null, host_last_seen_at = now(), host_last_activity_at = now()
    where room_id = p_room_id and host_user_id = auth.uid() and status <> 'disbanded'
      and host_deck_id is not null
      and (host_preparing_since is null or host_preparing_since > now() - interval '5 minutes');
  elsif p_seat_key = 'player2' then
    update public.battle_rooms set guest_preparing_since = null, guest_last_seen_at = now(), guest_last_activity_at = now()
    where room_id = p_room_id and guest_user_id = auth.uid() and status <> 'disbanded'
      and guest_deck_id is not null
      and (guest_preparing_since is null or guest_preparing_since > now() - interval '5 minutes');
  else return false;
  end if;
  return found;
end;
$$;
revoke all on function public.activate_battle_room_seat(text,text) from public, anon;
grant execute on function public.activate_battle_room_seat(text,text) to authenticated;

CREATE OR REPLACE FUNCTION "public"."cleanup_expired_battle_rooms"() RETURNS integer
    LANGUAGE "plpgsql" SECURITY DEFINER
    SET "search_path" TO ''
    AS $$
declare
  stale_room_ids text[];
  expired_room_ids text[];
  changed_count integer := 0;
begin
  with stale_rooms as (
    update public.battle_rooms
    set host_user_id = case
          when host_user_id is not null and (
            (host_preparing_since is not null and host_preparing_since < now() - interval '5 minutes')
            or (host_preparing_since is null and coalesce(host_last_seen_at, updated_at) < now() - interval '2 minutes')
            or coalesce(host_last_activity_at, host_last_seen_at, updated_at) < now() - interval '1 hour'
          ) then null else host_user_id end,
        host_deck_id = case
          when host_user_id is not null and (
            (host_preparing_since is not null and host_preparing_since < now() - interval '5 minutes')
            or (host_preparing_since is null and coalesce(host_last_seen_at, updated_at) < now() - interval '2 minutes')
            or coalesce(host_last_activity_at, host_last_seen_at, updated_at) < now() - interval '1 hour'
          ) then null else host_deck_id end,
        host_last_seen_at = case
          when host_user_id is not null and (
            (host_preparing_since is not null and host_preparing_since < now() - interval '5 minutes')
            or (host_preparing_since is null and coalesce(host_last_seen_at, updated_at) < now() - interval '2 minutes')
            or coalesce(host_last_activity_at, host_last_seen_at, updated_at) < now() - interval '1 hour'
          ) then null else host_last_seen_at end,
        host_last_activity_at = case
          when host_user_id is not null and (
            (host_preparing_since is not null and host_preparing_since < now() - interval '5 minutes')
            or (host_preparing_since is null and coalesce(host_last_seen_at, updated_at) < now() - interval '2 minutes')
            or coalesce(host_last_activity_at, host_last_seen_at, updated_at) < now() - interval '1 hour'
          ) then null else host_last_activity_at end,
        guest_user_id = case
          when guest_user_id is not null and (
            (guest_preparing_since is not null and guest_preparing_since < now() - interval '5 minutes')
            or (guest_preparing_since is null and coalesce(guest_last_seen_at, updated_at) < now() - interval '2 minutes')
            or coalesce(guest_last_activity_at, guest_last_seen_at, updated_at) < now() - interval '1 hour'
          ) then null else guest_user_id end,
        guest_deck_id = case
          when guest_user_id is not null and (
            (guest_preparing_since is not null and guest_preparing_since < now() - interval '5 minutes')
            or (guest_preparing_since is null and coalesce(guest_last_seen_at, updated_at) < now() - interval '2 minutes')
            or coalesce(guest_last_activity_at, guest_last_seen_at, updated_at) < now() - interval '1 hour'
          ) then null else guest_deck_id end,
        guest_last_seen_at = case
          when guest_user_id is not null and (
            (guest_preparing_since is not null and guest_preparing_since < now() - interval '5 minutes')
            or (guest_preparing_since is null and coalesce(guest_last_seen_at, updated_at) < now() - interval '2 minutes')
            or coalesce(guest_last_activity_at, guest_last_seen_at, updated_at) < now() - interval '1 hour'
          ) then null else guest_last_seen_at end,
        guest_last_activity_at = case
          when guest_user_id is not null and (
            (guest_preparing_since is not null and guest_preparing_since < now() - interval '5 minutes')
            or (guest_preparing_since is null and coalesce(guest_last_seen_at, updated_at) < now() - interval '2 minutes')
            or coalesce(guest_last_activity_at, guest_last_seen_at, updated_at) < now() - interval '1 hour'
          ) then null else guest_last_activity_at end,
        status = case
          when (host_user_id is not null and (
                 (host_preparing_since is not null and host_preparing_since < now() - interval '5 minutes')
            or (host_preparing_since is null and coalesce(host_last_seen_at, updated_at) < now() - interval '2 minutes')
                 or coalesce(host_last_activity_at, host_last_seen_at, updated_at) < now() - interval '1 hour'
               ))
            or (guest_user_id is not null and (
                 (guest_preparing_since is not null and guest_preparing_since < now() - interval '5 minutes')
            or (guest_preparing_since is null and coalesce(guest_last_seen_at, updated_at) < now() - interval '2 minutes')
                 or coalesce(guest_last_activity_at, guest_last_seen_at, updated_at) < now() - interval '1 hour'
               ))
          then 'waiting' else status end
    where status in ('waiting', 'playing')
      and (
        (host_user_id is not null and (
          (host_preparing_since is not null and host_preparing_since < now() - interval '5 minutes')
            or (host_preparing_since is null and coalesce(host_last_seen_at, updated_at) < now() - interval '2 minutes')
          or coalesce(host_last_activity_at, host_last_seen_at, updated_at) < now() - interval '1 hour'
        ))
        or (guest_user_id is not null and (
          (guest_preparing_since is not null and guest_preparing_since < now() - interval '5 minutes')
            or (guest_preparing_since is null and coalesce(guest_last_seen_at, updated_at) < now() - interval '2 minutes')
          or coalesce(guest_last_activity_at, guest_last_seen_at, updated_at) < now() - interval '1 hour'
        ))
      )
    returning room_id
  )
  select coalesce(array_agg(distinct room_id), array[]::text[])
  into stale_room_ids
  from stale_rooms;

  if cardinality(stale_room_ids) > 0 then
    delete from public.battle_player_states state
    using public.battle_rooms room
    where state.room_id = room.room_id
      and room.room_id = any(stale_room_ids)
      and (
        (state.seat_key = 'player1' and room.host_user_id is null)
        or (state.seat_key = 'player2' and room.guest_user_id is null)
      );

    delete from public.battle_states state
    using public.battle_rooms room
    where state.room_id = room.room_id
      and room.room_id = any(stale_room_ids)
      and room.host_user_id is null
      and room.guest_user_id is null;
  end if;

  select coalesce(array_agg(room_id), array[]::text[])
  into expired_room_ids
  from public.battle_rooms
  where status = 'disbanded'
    and coalesce(expires_at, disbanded_at + interval '1 day') <= now();

  if cardinality(expired_room_ids) = 0 then
    return coalesce(cardinality(stale_room_ids), 0);
  end if;

  delete from public.battle_player_states where room_id = any(expired_room_ids);
  delete from public.battle_states where room_id = any(expired_room_ids);

  update public.battle_rooms
  set status = 'waiting',
      host_user_id = null,
      host_deck_id = null,
      host_last_seen_at = null,
      host_last_activity_at = null,
      guest_user_id = null,
      guest_deck_id = null,
      guest_last_seen_at = null,
      guest_last_activity_at = null,
      disbanded_at = null,
      expires_at = null
  where room_id = any(expired_room_ids)
    and room_id in ('bf-room-1', 'bf-room-2', 'bf-room-3', 'bf-room-4', 'bf-room-5');
  get diagnostics changed_count = row_count;

  delete from public.battle_rooms
  where room_id = any(expired_room_ids)
    and room_id not in ('bf-room-1', 'bf-room-2', 'bf-room-3', 'bf-room-4', 'bf-room-5');

  return coalesce(cardinality(stale_room_ids), 0) + changed_count;
end;
$$;
