-- Reduced migration: application schema and existing-object security only.
-- Prepared from the 2026-11-28 backup for buaosfrmhxooymcqpciv.
-- Pending user approval. Schema only; no user data or credentials.
-- Session row_security override removed; original RLS policies retained.



SET statement_timeout = 0;
SET lock_timeout = 0;
SET idle_in_transaction_session_timeout = 0;
SET client_encoding = 'UTF8';
SET standard_conforming_strings = on;
SELECT pg_catalog.set_config('search_path', '', false);
SET check_function_bodies = false;
SET xmloption = content;
SET client_min_messages = warning;
CREATE EXTENSION IF NOT EXISTS "pgcrypto" WITH SCHEMA "extensions";
CREATE EXTENSION IF NOT EXISTS "uuid-ossp" WITH SCHEMA "extensions";
CREATE TYPE "public"."card_orientation" AS ENUM (
    'vertical',
    'horizontal',
    'mixed'
);
CREATE TYPE "public"."card_type" AS ENUM (
    'monster',
    'spell',
    'item',
    'impact',
    'other'
);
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
            coalesce(host_last_seen_at, updated_at) < now() - interval '2 minutes'
            or coalesce(host_last_activity_at, host_last_seen_at, updated_at) < now() - interval '1 hour'
          ) then null else host_user_id end,
        host_deck_id = case
          when host_user_id is not null and (
            coalesce(host_last_seen_at, updated_at) < now() - interval '2 minutes'
            or coalesce(host_last_activity_at, host_last_seen_at, updated_at) < now() - interval '1 hour'
          ) then null else host_deck_id end,
        host_last_seen_at = case
          when host_user_id is not null and (
            coalesce(host_last_seen_at, updated_at) < now() - interval '2 minutes'
            or coalesce(host_last_activity_at, host_last_seen_at, updated_at) < now() - interval '1 hour'
          ) then null else host_last_seen_at end,
        host_last_activity_at = case
          when host_user_id is not null and (
            coalesce(host_last_seen_at, updated_at) < now() - interval '2 minutes'
            or coalesce(host_last_activity_at, host_last_seen_at, updated_at) < now() - interval '1 hour'
          ) then null else host_last_activity_at end,
        guest_user_id = case
          when guest_user_id is not null and (
            coalesce(guest_last_seen_at, updated_at) < now() - interval '2 minutes'
            or coalesce(guest_last_activity_at, guest_last_seen_at, updated_at) < now() - interval '1 hour'
          ) then null else guest_user_id end,
        guest_deck_id = case
          when guest_user_id is not null and (
            coalesce(guest_last_seen_at, updated_at) < now() - interval '2 minutes'
            or coalesce(guest_last_activity_at, guest_last_seen_at, updated_at) < now() - interval '1 hour'
          ) then null else guest_deck_id end,
        guest_last_seen_at = case
          when guest_user_id is not null and (
            coalesce(guest_last_seen_at, updated_at) < now() - interval '2 minutes'
            or coalesce(guest_last_activity_at, guest_last_seen_at, updated_at) < now() - interval '1 hour'
          ) then null else guest_last_seen_at end,
        guest_last_activity_at = case
          when guest_user_id is not null and (
            coalesce(guest_last_seen_at, updated_at) < now() - interval '2 minutes'
            or coalesce(guest_last_activity_at, guest_last_seen_at, updated_at) < now() - interval '1 hour'
          ) then null else guest_last_activity_at end,
        status = case
          when (host_user_id is not null and (
                 coalesce(host_last_seen_at, updated_at) < now() - interval '2 minutes'
                 or coalesce(host_last_activity_at, host_last_seen_at, updated_at) < now() - interval '1 hour'
               ))
            or (guest_user_id is not null and (
                 coalesce(guest_last_seen_at, updated_at) < now() - interval '2 minutes'
                 or coalesce(guest_last_activity_at, guest_last_seen_at, updated_at) < now() - interval '1 hour'
               ))
          then 'waiting' else status end
    where status in ('waiting', 'playing')
      and (
        (host_user_id is not null and (
          coalesce(host_last_seen_at, updated_at) < now() - interval '2 minutes'
          or coalesce(host_last_activity_at, host_last_seen_at, updated_at) < now() - interval '1 hour'
        ))
        or (guest_user_id is not null and (
          coalesce(guest_last_seen_at, updated_at) < now() - interval '2 minutes'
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
CREATE OR REPLACE FUNCTION "public"."create_card_import_log"("p_file_name" "text", "p_set_code" "text", "p_csv_version" "text", "p_total_row_count" integer, "p_excluded_duplicate_count" integer, "p_new_card_count" integer, "p_reused_card_count" integer, "p_printing_added_count" integer, "p_duplicate_skipped_count" integer, "p_ability_linked_count" integer, "p_status" "text", "p_error_message" "text" DEFAULT NULL::"text") RETURNS "uuid"
    LANGUAGE "plpgsql"
    SET "search_path" TO ''
    AS $$
declare
  inserted_id uuid;
  detected_import_type text;
begin
  if auth.uid() is null then
    raise exception 'Authentication is required.';
  end if;

  detected_import_type := case
    when coalesce(nullif(trim(p_set_code), ''), '') = 'excel_zip'
      or coalesce(nullif(trim(p_csv_version), ''), '') = 'excel_zip_v1'
      then 'excel_zip'
    else 'csv'
  end;

  insert into public.card_import_logs (
    user_id,
    file_name,
    set_code,
    csv_version,
    import_type,
    total_row_count,
    excluded_duplicate_count,
    new_card_count,
    reused_card_count,
    printing_added_count,
    duplicate_skipped_count,
    ability_linked_count,
    status,
    error_message
  )
  values (
    auth.uid(),
    coalesce(nullif(trim(p_file_name), ''), 'unknown.csv'),
    coalesce(nullif(trim(p_set_code), ''), 'unknown'),
    nullif(trim(coalesce(p_csv_version, '')), ''),
    detected_import_type,
    greatest(coalesce(p_total_row_count, 0), 0),
    greatest(coalesce(p_excluded_duplicate_count, 0), 0),
    greatest(coalesce(p_new_card_count, 0), 0),
    greatest(coalesce(p_reused_card_count, 0), 0),
    greatest(coalesce(p_printing_added_count, 0), 0),
    greatest(coalesce(p_duplicate_skipped_count, 0), 0),
    greatest(coalesce(p_ability_linked_count, 0), 0),
    p_status,
    case
      when p_error_message is null then null
      else left(p_error_message, 500)
    end
  )
  returning id into inserted_id;

  return inserted_id;
end;
$$;
CREATE OR REPLACE FUNCTION "public"."create_deck"("p_name" "text", "p_flag_id" "uuid", "p_buddy_card_id" "uuid") RETURNS "uuid"
    LANGUAGE "plpgsql"
    SET "search_path" TO ''
    AS $$
declare
  user_id uuid;
  new_deck_id uuid;
begin
  user_id := auth.uid();

  if user_id is null then
    raise exception 'Authentication is required.';
  end if;

  if nullif(trim(p_name), '') is null then
    raise exception 'Deck name is required.';
  end if;

  if not exists (
    select 1
    from public.flags
    join public.cards on cards.id = flags.card_id
    where flags.id = p_flag_id
      and flags.can_be_selected_as_flag = true
      and cards.card_type = 'flag_card'
      and cards.is_active = true
  ) then
    raise exception 'Selected flag does not exist or is not selectable.';
  end if;

  if not exists (
    select 1
    from public.cards
    where id = p_buddy_card_id
      and is_active = true
      and card_type <> 'flag_card'
  ) then
    raise exception 'Selected buddy card does not exist or is inactive.';
  end if;

  insert into public.decks (
    owner_id,
    name,
    flag_id,
    buddy_card_id
  )
  values (
    user_id,
    trim(p_name),
    p_flag_id,
    p_buddy_card_id
  )
  returning id into new_deck_id;

  return new_deck_id;
end;
$$;
CREATE OR REPLACE FUNCTION "public"."create_draft_deck"("p_name" "text" DEFAULT '無題のデッキ'::"text", "p_deck_visibility" "text" DEFAULT 'private'::"text") RETURNS "uuid"
    LANGUAGE "plpgsql"
    SET "search_path" TO ''
    AS $$
declare
  user_id uuid;
  inserted_id uuid;
  normalized_visibility text;
begin
  user_id := auth.uid();
  if user_id is null then
    raise exception 'Authentication is required.';
  end if;

  normalized_visibility := coalesce(nullif(trim(p_deck_visibility), ''), 'private');
  if normalized_visibility not in ('private', 'public', 'default') then
    raise exception 'deck_visibility is invalid.';
  end if;

  insert into public.decks (
    owner_id,
    name,
    flag_id,
    buddy_card_id,
    deck_visibility
  )
  values (
    user_id,
    coalesce(nullif(trim(p_name), ''), '無題のデッキ'),
    null,
    null,
    normalized_visibility
  )
  returning id into inserted_id;

  return inserted_id;
end;
$$;
CREATE OR REPLACE FUNCTION "public"."import_baddie_phyto_card_csv"("p_set_code" "text", "p_set_name" "text", "p_rows" "jsonb") RETURNS "jsonb"
    LANGUAGE "plpgsql" SECURITY DEFINER
    SET "search_path" TO ''
    AS $$
declare
  target_set_id uuid;
  row_value jsonb;
  row_number integer;
  row_worlds text[];
  row_races text[];
  compare_worlds text[];
  compare_races text[];
  matched_card_id uuid;
  imported_card_id uuid;
  ability_id uuid;
  inserted_card_ability_id uuid;
  new_cards integer := 0;
  reused_cards integer := 0;
  printings_added integer := 0;
  duplicate_skipped integer := 0;
  ability_links_added integer := 0;
begin
  if auth.uid() is null then
    raise exception 'Authentication is required.';
  end if;

  if nullif(trim(p_set_code), '') is null then
    raise exception 'set_code is required.';
  end if;

  if jsonb_typeof(p_rows) <> 'array' then
    raise exception 'rows must be an array.';
  end if;

  -- Validate the shared fields first. Later validation also rolls back the RPC on failure.
  for row_value in select * from jsonb_array_elements(p_rows)
  loop
    row_number := coalesce((row_value->>'rowNumber')::integer, 0);

    if nullif(trim(coalesce(row_value->>'name', '')), '') is null then
      raise exception '%. name: 値が空です', row_number;
    end if;

    if (row_value->>'card_type') not in (
      'monster',
      'spell',
      'item',
      'impact',
      'impact_monster',
      'flag_card',
      'other'
    ) then
      raise exception '%. card_type: 許可されていない値です', row_number;
    end if;

    if (row_value->>'orientation') not in ('vertical', 'horizontal', 'mixed') then
      raise exception '%. orientation: 許可されていない値です', row_number;
    end if;

    if (row_value->>'card_type') in ('monster', 'impact_monster') then
      if nullif(row_value->>'size', '') is null then
        raise exception '%. size: %ではsizeが必須です。', row_number, row_value->>'card_type';
      end if;
      if nullif(row_value->>'power', '') is null then
        raise exception '%. power: %ではpowerが必須です。', row_number, row_value->>'card_type';
      end if;
      if nullif(row_value->>'defense', '') is null then
        raise exception '%. defense: %ではdefenseが必須です。', row_number, row_value->>'card_type';
      end if;
      if nullif(row_value->>'critical', '') is null then
        raise exception '%. critical: %ではcriticalが必須です。', row_number, row_value->>'card_type';
      end if;
    end if;

    if (row_value->>'card_type') = 'item' then
      if nullif(row_value->>'power', '') is null then
        raise exception '%. power: itemではpowerが必須です。', row_number;
      end if;
      if nullif(row_value->>'critical', '') is null then
        raise exception '%. critical: itemではcriticalが必須です。', row_number;
      end if;
    end if;

  end loop;

  insert into public.card_sets (set_code, name)
  values (trim(p_set_code), nullif(trim(coalesce(p_set_name, p_set_code)), ''))
  on conflict (set_code) do update set
    name = coalesce(public.card_sets.name, excluded.name)
  returning id into target_set_id;

  for row_value in select * from jsonb_array_elements(p_rows)
  loop
    row_number := coalesce((row_value->>'rowNumber')::integer, 0);
    row_worlds := array(select jsonb_array_elements_text(coalesce(row_value->'worlds', '[]'::jsonb)));
    row_races := array(select jsonb_array_elements_text(coalesce(row_value->'races', '[]'::jsonb)));
    compare_worlds := array(
      select distinct value from unnest(row_worlds) as world_value(value) order by value
    );
    compare_races := array(
      select distinct value from unnest(row_races) as race_value(value) order by value
    );
    matched_card_id := null;
    imported_card_id := null;
    ability_id := null;
    inserted_card_ability_id := null;

    if nullif(row_value->>'ability', '') is not null then
      select id into ability_id
      from public.abilities
      where behavior_key = row_value->>'ability'
        and is_active = true
      limit 1;
    end if;

    select id into matched_card_id
    from public.cards as card
    where name = row_value->>'name'
      and card_type = row_value->>'card_type'
      and array(
        select distinct value from unnest(card.worlds) as world_value(value) order by value
      ) = compare_worlds
      and array(
        select distinct value from unnest(card.races) as race_value(value) order by value
      ) = compare_races
      and size is not distinct from nullif(row_value->>'size', '')::integer
      and power is not distinct from nullif(row_value->>'power', '')::integer
      and defense is not distinct from nullif(row_value->>'defense', '')::integer
      and critical is not distinct from nullif(row_value->>'critical', '')::integer
      and orientation = row_value->>'orientation'
      and is_dragon = (row_value->>'is_dragon')::boolean
      and is_hyakki = (row_value->>'is_hyakki')::boolean
      and is_corner_king = (row_value->>'is_corner_king')::boolean
      and is_chaos = (row_value->>'is_chaos')::boolean
      and is_generic = (row_value->>'is_generic')::boolean
      and is_heaven = (row_value->>'is_heaven')::boolean
      and is_hell = (row_value->>'is_hell')::boolean
      and is_active = (row_value->>'is_active')::boolean
    order by created_at
    limit 1;

    if matched_card_id is null then
      if nullif(row_value->>'ability', '') is not null and ability_id is null then
        raise exception '%. ability: behavior_key "%" が見つかりません', row_number, row_value->>'ability';
      end if;
      insert into public.cards (
        name,
        worlds,
        races,
        orientation,
        size,
        power,
        defense,
        critical,
        card_text,
        card_type,
        is_dragon,
        is_hyakki,
        is_corner_king,
        is_chaos,
        is_generic,
        is_heaven,
        is_hell,
        is_active
      )
      values (
        row_value->>'name',
        row_worlds,
        row_races,
        row_value->>'orientation',
        nullif(row_value->>'size', '')::integer,
        nullif(row_value->>'power', '')::integer,
        nullif(row_value->>'defense', '')::integer,
        nullif(row_value->>'critical', '')::integer,
        nullif(row_value->>'card_text', ''),
        row_value->>'card_type',
        (row_value->>'is_dragon')::boolean,
        (row_value->>'is_hyakki')::boolean,
        (row_value->>'is_corner_king')::boolean,
        (row_value->>'is_chaos')::boolean,
        (row_value->>'is_generic')::boolean,
        (row_value->>'is_heaven')::boolean,
        (row_value->>'is_hell')::boolean,
        (row_value->>'is_active')::boolean
      )
      returning id into imported_card_id;
      new_cards := new_cards + 1;
    else
      imported_card_id := matched_card_id;
      reused_cards := reused_cards + 1;
      update public.cards
      set card_text = nullif(row_value->>'card_text', '')
      where id = matched_card_id
        and card_text is distinct from nullif(row_value->>'card_text', '');
    end if;

    if matched_card_id is null and ability_id is not null then
      insert into public.card_abilities (card_id, ability_id, params, sort_order)
      values (imported_card_id, ability_id, '{}'::jsonb, 0)
      on conflict (card_id, ability_id) do nothing
      returning id into inserted_card_ability_id;

      if inserted_card_ability_id is not null then
        ability_links_added := ability_links_added + 1;
      end if;
    end if;

    if exists (
      select 1
      from public.card_printings
      where card_id = imported_card_id
        and set_id = target_set_id
        and card_number is null
    ) then
      duplicate_skipped := duplicate_skipped + 1;
    else
      insert into public.card_printings (card_id, set_id, card_number, rarity)
      values (imported_card_id, target_set_id, null, null);
      printings_added := printings_added + 1;
    end if;
  end loop;

  return jsonb_build_object(
    'newCards', new_cards,
    'reusedCards', reused_cards,
    'printingsAdded', printings_added,
    'duplicateSkipped', duplicate_skipped,
    'abilityLinksAdded', ability_links_added,
    'errorCount', 0,
    'errors', '[]'::jsonb
  );
end;
$$;
CREATE OR REPLACE FUNCTION "public"."infer_baddie_phyto_era_key"("p_set_code" "text") RETURNS "text"
    LANGUAGE "sql" IMMUTABLE
    SET "search_path" TO ''
    AS $$
  select case
    when upper(trim(coalesce(p_set_code, ''))) like '%100%'
      then 'hundred'

    when upper(trim(coalesce(p_set_code, ''))) like '%DDD%'
      then 'ddd'

    when upper(trim(coalesce(p_set_code, ''))) like '%GOD%'
      then 'god'

    when upper(trim(coalesce(p_set_code, ''))) like '%X%'
      then 'x'

    else 'first'
  end;
$$;
CREATE OR REPLACE FUNCTION "public"."is_admin"() RETURNS boolean
    LANGUAGE "sql" STABLE SECURITY DEFINER
    SET "search_path" TO ''
    AS $$
  select coalesce((select is_admin from public.profiles where id = auth.uid()), false);
$$;
CREATE OR REPLACE FUNCTION "public"."leave_battle_room"("p_room_id" "text", "p_seat_key" "text") RETURNS boolean
    LANGUAGE "plpgsql" SECURITY DEFINER
    SET "search_path" TO ''
    AS $$
declare
  current_user_id uuid := auth.uid();
  released_room_id text;
begin
  if current_user_id is null or p_seat_key not in ('player1', 'player2') then
    return false;
  end if;

  if p_seat_key = 'player1' then
    update public.battle_rooms
    set status = 'waiting',
        host_user_id = null,
        host_deck_id = null,
        host_last_seen_at = null,
        host_last_activity_at = null
    where room_id = p_room_id
      and host_user_id = current_user_id
      and status <> 'disbanded'
    returning room_id into released_room_id;
  else
    update public.battle_rooms
    set status = 'waiting',
        guest_user_id = null,
        guest_deck_id = null,
        guest_last_seen_at = null,
        guest_last_activity_at = null
    where room_id = p_room_id
      and guest_user_id = current_user_id
      and status <> 'disbanded'
    returning room_id into released_room_id;
  end if;

  if released_room_id is null then
    return false;
  end if;

  delete from public.battle_player_states
  where room_id = p_room_id and seat_key = p_seat_key;

  if not exists (
    select 1 from public.battle_rooms
    where room_id = p_room_id
      and (host_user_id is not null or guest_user_id is not null)
  ) then
    delete from public.battle_player_states where room_id = p_room_id;
    delete from public.battle_states where room_id = p_room_id;
  end if;

  return true;
end;
$$;
CREATE OR REPLACE FUNCTION "public"."list_deck_card_search_worlds"() RETURNS SETOF "text"
    LANGUAGE "sql" STABLE
    SET "search_path" TO ''
    AS $$
  select distinct public.normalize_deck_search_world(world_name)
  from public.cards as card
  cross join lateral unnest(card.worlds) as world_name
  where card.is_active
    and (
      not exists (
        select 1 from public.card_printings as printing
        where printing.card_id = card.id
      )
      or exists (
        select 1
        from public.card_printings as printing
        join public.card_sets as card_set on card_set.id = printing.set_id
        where printing.card_id = card.id and card_set.is_visible
      )
    )
  order by 1;
$$;
CREATE OR REPLACE FUNCTION "public"."list_deck_section_page"("p_section" "text", "p_era_key" "text" DEFAULT NULL::"text", "p_flag_id" "uuid" DEFAULT NULL::"uuid", "p_page" integer DEFAULT 0, "p_page_size" integer DEFAULT 30) RETURNS "jsonb"
    LANGUAGE "sql" STABLE
    SET "search_path" TO ''
    AS $$
  with visible_decks as (
    select deck.*
    from public.decks as deck
    where
      (
        (p_section = 'own'
          and deck.owner_id = (select auth.uid())
          and deck.deck_visibility not in ('default', 'public'))
        or (p_section = 'public' and deck.deck_visibility = 'public')
        or (p_section = 'default' and deck.deck_visibility = 'default')
      )
      and (p_era_key is null or deck.era_key = p_era_key)
      and (p_flag_id is null or deck.flag_id = p_flag_id)
      and not exists (
        select 1
        from public.list_decks_with_unavailable_cards() as unavailable
        where unavailable.deck_id = deck.id
      )
  ),
  page_rows as (
    select visible_decks.*
    from visible_decks
    order by visible_decks.updated_at desc, visible_decks.id desc
    limit least(greatest(coalesce(p_page_size, 30), 1), 100)
    offset least(greatest(coalesce(p_page, 0), 0), 1000000)
      * least(greatest(coalesce(p_page_size, 30), 1), 100)
  )
  select jsonb_build_object(
    'items', coalesce(
      (select jsonb_agg(to_jsonb(page_rows) order by page_rows.updated_at desc, page_rows.id desc) from page_rows),
      '[]'::jsonb
    ),
    'totalCount', (select count(*) from visible_decks)
  );
$$;
CREATE OR REPLACE FUNCTION "public"."list_deck_sections_page"("p_era_key" "text" DEFAULT NULL::"text", "p_flag_id" "uuid" DEFAULT NULL::"uuid", "p_own_page" integer DEFAULT 0, "p_public_page" integer DEFAULT 0, "p_default_page" integer DEFAULT 0, "p_page_size" integer DEFAULT 30) RETURNS "jsonb"
    LANGUAGE "sql" STABLE
    SET "search_path" TO ''
    AS $$
  with limits as (
    select
      least(greatest(coalesce(p_page_size, 30), 1), 100) as page_size,
      least(greatest(coalesce(p_own_page, 0), 0), 1000000) as own_page,
      least(greatest(coalesce(p_public_page, 0), 0), 1000000) as public_page,
      least(greatest(coalesce(p_default_page, 0), 0), 1000000) as default_page
  ),
  unavailable as materialized (
    select unavailable.deck_id
    from public.list_decks_with_unavailable_cards() as unavailable
  ),
  sectioned as (
    select 'own'::text as section, deck.*, limits.own_page as page_number
    from public.decks as deck
    cross join limits
    where deck.owner_id = (select auth.uid())
      and deck.deck_visibility not in ('default', 'public')
      and (p_era_key is null or deck.era_key = p_era_key)
      and (p_flag_id is null or deck.flag_id = p_flag_id)
      and not exists (select 1 from unavailable where unavailable.deck_id = deck.id)

    union all

    select 'public'::text as section, deck.*, limits.public_page as page_number
    from public.decks as deck
    cross join limits
    where deck.deck_visibility = 'public'
      and (p_era_key is null or deck.era_key = p_era_key)
      and (p_flag_id is null or deck.flag_id = p_flag_id)
      and not exists (select 1 from unavailable where unavailable.deck_id = deck.id)

    union all

    select 'default'::text as section, deck.*, limits.default_page as page_number
    from public.decks as deck
    cross join limits
    where deck.deck_visibility = 'default'
      and (p_era_key is null or deck.era_key = p_era_key)
      and (p_flag_id is null or deck.flag_id = p_flag_id)
      and not exists (select 1 from unavailable where unavailable.deck_id = deck.id)
  ),
  numbered as (
    select
      sectioned.*,
      row_number() over (
        partition by sectioned.section
        order by sectioned.updated_at desc, sectioned.id desc
      ) as row_number,
      count(*) over (partition by sectioned.section) as total_count
    from sectioned
  ),
  page_rows as (
    select numbered.*, limits.page_size
    from numbered
    cross join limits
    where numbered.row_number > numbered.page_number::bigint * limits.page_size
      and numbered.row_number <= (numbered.page_number::bigint + 1) * limits.page_size
  )
  select jsonb_build_object(
    'own', jsonb_build_object(
      'items', coalesce((
        select jsonb_agg(
          to_jsonb(page_rows) - 'section' - 'page_number' - 'row_number' - 'total_count' - 'page_size'
          order by page_rows.row_number
        )
        from page_rows where page_rows.section = 'own'
      ), '[]'::jsonb),
      'totalCount', coalesce((select max(total_count) from numbered where section = 'own'), 0)
    ),
    'public', jsonb_build_object(
      'items', coalesce((
        select jsonb_agg(
          to_jsonb(page_rows) - 'section' - 'page_number' - 'row_number' - 'total_count' - 'page_size'
          order by page_rows.row_number
        )
        from page_rows where page_rows.section = 'public'
      ), '[]'::jsonb),
      'totalCount', coalesce((select max(total_count) from numbered where section = 'public'), 0)
    ),
    'default', jsonb_build_object(
      'items', coalesce((
        select jsonb_agg(
          to_jsonb(page_rows) - 'section' - 'page_number' - 'row_number' - 'total_count' - 'page_size'
          order by page_rows.row_number
        )
        from page_rows where page_rows.section = 'default'
      ), '[]'::jsonb),
      'totalCount', coalesce((select max(total_count) from numbered where section = 'default'), 0)
    )
  );
$$;
CREATE OR REPLACE FUNCTION "public"."list_decks_with_unavailable_cards"() RETURNS TABLE("deck_id" "uuid")
    LANGUAGE "sql" STABLE
    SET "search_path" TO ''
    AS $$
  with unavailable_cards as (
    select card.id
    from public.cards as card
    where card.card_type <> 'flag_card'
      and (
        not card.is_active
        or (
          exists (
            select 1 from public.card_printings as printing
            where printing.card_id = card.id
          )
          and not exists (
            select 1
            from public.card_printings as printing
            join public.card_sets as card_set on card_set.id = printing.set_id
            where printing.card_id = card.id and card_set.is_visible
          )
        )
      )
  )
  select deck.id
  from public.decks as deck
  where exists (
    select 1
    from public.deck_cards as deck_card
    join unavailable_cards as unavailable on unavailable.id = deck_card.card_id
    where deck_card.deck_id = deck.id
  );
$$;
CREATE OR REPLACE FUNCTION "public"."normalize_card_set_name"("raw_name" "text") RETURNS "text"
    LANGUAGE "sql" IMMUTABLE
    SET "search_path" TO ''
    AS $$
  select btrim(
    regexp_replace(
      coalesce(substring(raw_name from '「([^」]*)」'), raw_name),
      '[（(][^）)]*[）)]',
      '',
      'g'
    ),
    ' 　'
  );
$$;
CREATE OR REPLACE FUNCTION "public"."normalize_card_set_name_on_write"() RETURNS "trigger"
    LANGUAGE "plpgsql"
    SET "search_path" TO ''
    AS $$
begin
  new.name := public.normalize_card_set_name(new.name);
  return new;
end;
$$;
CREATE OR REPLACE FUNCTION "public"."normalize_deck_search_world"("p_world" "text") RETURNS "text"
    LANGUAGE "sql" IMMUTABLE
    SET "search_path" TO ''
    AS $_$
  select case
    when trim(coalesce(p_world, '')) ~ 'ワールド$'
      then regexp_replace(trim(p_world), 'ワールド$', 'W')
    when lower(trim(coalesce(p_world, ''))) ~ 'w$'
      then regexp_replace(trim(p_world), 'w$', 'W', 'i')
    when lower(trim(coalesce(p_world, ''))) ~ 'world$'
      then regexp_replace(trim(p_world), 'world$', 'W', 'i')
    else trim(coalesce(p_world, ''))
  end;
$_$;
CREATE OR REPLACE FUNCTION "public"."prepare_card_set"() RETURNS "trigger"
    LANGUAGE "plpgsql"
    SET "search_path" TO ''
    AS $$
begin
  new.set_code := trim(new.set_code);

  if nullif(trim(new.name), '') is null then
    new.name := new.set_code;
  else
    new.name := trim(new.name);
  end if;

  new.era_key :=
    public.infer_baddie_phyto_era_key(new.set_code);

  return new;
end;
$$;
CREATE OR REPLACE FUNCTION "public"."preview_baddie_phyto_card_csv"("p_set_code" "text", "p_set_name" "text", "p_rows" "jsonb") RETURNS "jsonb"
    LANGUAGE "plpgsql" SECURITY DEFINER
    SET "search_path" TO ''
    AS $$
declare
  existing_set_id uuid;
  row_value jsonb;
  row_number integer;
  row_worlds text[];
  row_races text[];
  compare_worlds text[];
  compare_races text[];
  matched_card_id uuid;
  target_ability_id uuid;
  would_add_ability boolean;
  new_cards integer := 0;
  reused_cards integer := 0;
  printings_added integer := 0;
  duplicate_skipped integer := 0;
  ability_links_added integer := 0;
  row_results jsonb := '[]'::jsonb;
  db_errors jsonb := '[]'::jsonb;
begin
  if auth.uid() is null then
    raise exception 'Authentication is required.';
  end if;

  if nullif(trim(p_set_code), '') is null then
    raise exception 'set_code is required.';
  end if;

  if jsonb_typeof(p_rows) <> 'array' then
    raise exception 'rows must be an array.';
  end if;

  select id into existing_set_id
  from public.card_sets
  where set_code = trim(p_set_code)
  limit 1;

  for row_value in select * from jsonb_array_elements(p_rows)
  loop
    row_number := coalesce((row_value->>'rowNumber')::integer, 0);
    row_worlds := array(select jsonb_array_elements_text(coalesce(row_value->'worlds', '[]'::jsonb)));
    row_races := array(select jsonb_array_elements_text(coalesce(row_value->'races', '[]'::jsonb)));
    compare_worlds := array(
      select distinct value from unnest(row_worlds) as world_value(value) order by value
    );
    compare_races := array(
      select distinct value from unnest(row_races) as race_value(value) order by value
    );
    matched_card_id := null;
    target_ability_id := null;
    would_add_ability := false;

    if nullif(trim(coalesce(row_value->>'name', '')), '') is null then
      db_errors := db_errors || jsonb_build_array(jsonb_build_object(
        'rowNumber', row_number,
        'column', 'name',
        'message', '値が空です'
      ));
      continue;
    end if;

    if (row_value->>'card_type') not in (
      'monster',
      'spell',
      'item',
      'impact',
      'impact_monster',
      'flag_card',
      'other'
    ) then
      db_errors := db_errors || jsonb_build_array(jsonb_build_object(
        'rowNumber', row_number,
        'column', 'card_type',
        'message', '許可されていない値です'
      ));
      continue;
    end if;

    if (row_value->>'orientation') not in ('vertical', 'horizontal', 'mixed') then
      db_errors := db_errors || jsonb_build_array(jsonb_build_object(
        'rowNumber', row_number,
        'column', 'orientation',
        'message', '許可されていない値です'
      ));
      continue;
    end if;

    if (row_value->>'card_type') in ('monster', 'impact_monster') then
      if nullif(row_value->>'size', '') is null then
        db_errors := db_errors || jsonb_build_array(jsonb_build_object('rowNumber', row_number, 'column', 'size', 'message', 'sizeが必須です。'));
      end if;
      if nullif(row_value->>'power', '') is null then
        db_errors := db_errors || jsonb_build_array(jsonb_build_object('rowNumber', row_number, 'column', 'power', 'message', 'powerが必須です。'));
      end if;
      if nullif(row_value->>'defense', '') is null then
        db_errors := db_errors || jsonb_build_array(jsonb_build_object('rowNumber', row_number, 'column', 'defense', 'message', 'defenseが必須です。'));
      end if;
      if nullif(row_value->>'critical', '') is null then
        db_errors := db_errors || jsonb_build_array(jsonb_build_object('rowNumber', row_number, 'column', 'critical', 'message', 'criticalが必須です。'));
      end if;
    end if;

    if (row_value->>'card_type') = 'item' then
      if nullif(row_value->>'power', '') is null then
        db_errors := db_errors || jsonb_build_array(jsonb_build_object('rowNumber', row_number, 'column', 'power', 'message', 'powerが必須です。'));
      end if;
      if nullif(row_value->>'critical', '') is null then
        db_errors := db_errors || jsonb_build_array(jsonb_build_object('rowNumber', row_number, 'column', 'critical', 'message', 'criticalが必須です。'));
      end if;
    end if;

    select id into matched_card_id
    from public.cards as card
    where name = row_value->>'name'
      and card_type = row_value->>'card_type'
      and array(
        select distinct value from unnest(card.worlds) as world_value(value) order by value
      ) = compare_worlds
      and array(
        select distinct value from unnest(card.races) as race_value(value) order by value
      ) = compare_races
      and size is not distinct from nullif(row_value->>'size', '')::integer
      and power is not distinct from nullif(row_value->>'power', '')::integer
      and defense is not distinct from nullif(row_value->>'defense', '')::integer
      and critical is not distinct from nullif(row_value->>'critical', '')::integer
      and orientation = row_value->>'orientation'
      and is_dragon = (row_value->>'is_dragon')::boolean
      and is_hyakki = (row_value->>'is_hyakki')::boolean
      and is_corner_king = (row_value->>'is_corner_king')::boolean
      and is_chaos = (row_value->>'is_chaos')::boolean
      and is_generic = (row_value->>'is_generic')::boolean
      and is_heaven = (row_value->>'is_heaven')::boolean
      and is_hell = (row_value->>'is_hell')::boolean
      and is_active = (row_value->>'is_active')::boolean
    order by created_at
    limit 1;

    if matched_card_id is null then
      if nullif(row_value->>'ability', '') is not null then
        select id into target_ability_id
        from public.abilities
        where behavior_key = row_value->>'ability'
          and is_active = true
        limit 1;

        if target_ability_id is null then
          db_errors := db_errors || jsonb_build_array(jsonb_build_object(
            'rowNumber', row_number,
            'column', 'ability',
            'message', format('behavior_key "%s" が見つかりません', row_value->>'ability')
          ));
          continue;
        end if;
      end if;
      new_cards := new_cards + 1;
      if target_ability_id is not null then
        ability_links_added := ability_links_added + 1;
        would_add_ability := true;
      end if;

      row_results := row_results || jsonb_build_array(jsonb_build_object(
        'rowNumber', row_number,
        'status', 'new_card',
        'matchedCardId', null,
        'willAddPrinting', true,
        'willAddAbility', would_add_ability
      ));
      printings_added := printings_added + 1;
    else
      reused_cards := reused_cards + 1;

      if existing_set_id is not null and exists (
        select 1
        from public.card_printings
        where card_id = matched_card_id
          and set_id = existing_set_id
          and card_number is null
      ) then
        duplicate_skipped := duplicate_skipped + 1;
        row_results := row_results || jsonb_build_array(jsonb_build_object(
          'rowNumber', row_number,
          'status', 'duplicate_skip',
          'matchedCardId', matched_card_id,
          'willAddPrinting', false,
          'willAddAbility', would_add_ability
        ));
      else
        printings_added := printings_added + 1;
        row_results := row_results || jsonb_build_array(jsonb_build_object(
          'rowNumber', row_number,
          'status', 'existing_add_printing',
          'matchedCardId', matched_card_id,
          'willAddPrinting', true,
          'willAddAbility', would_add_ability
        ));
      end if;
    end if;
  end loop;

  return jsonb_build_object(
    'newCards', new_cards,
    'reusedCards', reused_cards,
    'printingsAdded', printings_added,
    'duplicateSkipped', duplicate_skipped,
    'abilityLinksAdded', ability_links_added,
    'errorCount', jsonb_array_length(db_errors),
    'errors', db_errors,
    'rows', row_results
  );
end;
$$;
CREATE OR REPLACE FUNCTION "public"."save_battle_player_state"("p_room_id" "text", "p_seat_key" "text", "p_state" "jsonb", "p_expected_version" integer) RETURNS TABLE("room_id" "text", "seat_key" "text", "owner_id" "uuid", "state" "jsonb", "version" integer, "updated_by" "uuid", "updated_at" timestamp with time zone)
    LANGUAGE "plpgsql"
    SET "search_path" TO ''
    AS $$
declare
  current_user_id uuid;
  current_row public.battle_player_states%rowtype;
begin
  current_user_id := auth.uid();

  if current_user_id is null then
    raise exception 'Authentication is required.';
  end if;

  if nullif(trim(p_room_id), '') is null then
    raise exception 'room_id is required.';
  end if;

  if p_seat_key not in ('player1', 'player2') then
    raise exception 'seat_key is invalid.';
  end if;

  if p_state is null then
    raise exception 'state is required.';
  end if;

  select *
  into current_row
  from public.battle_player_states as battle_player_state
  where battle_player_state.room_id = trim(p_room_id)
    and battle_player_state.seat_key = p_seat_key
  for update;

  if not found then
    if coalesce(p_expected_version, 0) <> 0 then
      raise exception 'Battle player state version conflict. expected %, current %',
        p_expected_version,
        0
        using errcode = '40001';
    end if;

    insert into public.battle_player_states (
      room_id,
      seat_key,
      owner_id,
      state,
      version,
      updated_by
    )
    values (
      trim(p_room_id),
      p_seat_key,
      current_user_id,
      p_state,
      1,
      current_user_id
    )
    returning
      public.battle_player_states.room_id,
      public.battle_player_states.seat_key,
      public.battle_player_states.owner_id,
      public.battle_player_states.state,
      public.battle_player_states.version,
      public.battle_player_states.updated_by,
      public.battle_player_states.updated_at
    into
      room_id,
      seat_key,
      owner_id,
      state,
      version,
      updated_by,
      updated_at;

    return next;
    return;
  end if;

  if current_row.version <> coalesce(p_expected_version, 0) then
    raise exception 'Battle player state version conflict. expected %, current %',
      p_expected_version,
      current_row.version
      using errcode = '40001';
  end if;

  update public.battle_player_states as battle_player_state
  set
    state = p_state,
    version = current_row.version + 1,
    owner_id = coalesce(battle_player_state.owner_id, current_user_id),
    updated_by = current_user_id,
    updated_at = now()
  where battle_player_state.id = current_row.id
  returning
    battle_player_state.room_id,
    battle_player_state.seat_key,
    battle_player_state.owner_id,
    battle_player_state.state,
    battle_player_state.version,
    battle_player_state.updated_by,
    battle_player_state.updated_at
  into
    room_id,
    seat_key,
    owner_id,
    state,
    version,
    updated_by,
    updated_at;

  return next;
end;
$$;
CREATE OR REPLACE FUNCTION "public"."save_battle_player_state_compact"("p_room_id" "text", "p_seat_key" "text", "p_state" "jsonb", "p_expected_version" integer) RETURNS TABLE("version" integer)
    LANGUAGE "plpgsql"
    SET "search_path" TO ''
    AS $$
declare
  current_user_id uuid;
  current_row public.battle_player_states%rowtype;
begin
  current_user_id := auth.uid();
  if current_user_id is null then
    raise exception 'Authentication is required.';
  end if;

  if nullif(trim(p_room_id), '') is null then
    raise exception 'room_id is required.';
  end if;

  if p_seat_key not in ('player1', 'player2') then
    raise exception 'seat_key is invalid.';
  end if;

  if p_state is null then
    raise exception 'state is required.';
  end if;

  select *
  into current_row
  from public.battle_player_states as battle_player_state
  where battle_player_state.room_id = trim(p_room_id)
    and battle_player_state.seat_key = p_seat_key
  for update;

  if not found then
    if coalesce(p_expected_version, 0) <> 0 then
      raise exception 'Battle player state version conflict. expected %, current %',
        p_expected_version,
        0
        using errcode = '40001';
    end if;

    insert into public.battle_player_states (
      room_id,
      seat_key,
      owner_id,
      state,
      version,
      updated_by
    )
    values (
      trim(p_room_id),
      p_seat_key,
      current_user_id,
      p_state,
      1,
      current_user_id
    )
    returning public.battle_player_states.version into version;

    return next;
    return;
  end if;

  if current_row.version <> coalesce(p_expected_version, 0) then
    raise exception 'Battle player state version conflict. expected %, current %',
      p_expected_version,
      current_row.version
      using errcode = '40001';
  end if;

  update public.battle_player_states as battle_player_state
  set
    state = p_state,
    version = current_row.version + 1,
    owner_id = coalesce(battle_player_state.owner_id, current_user_id),
    updated_by = current_user_id,
    updated_at = now()
  where battle_player_state.id = current_row.id
  returning battle_player_state.version into version;

  return next;
end;
$$;
SET default_tablespace = '';
SET default_table_access_method = "heap";
CREATE TABLE IF NOT EXISTS "public"."cards" (
    "id" "uuid" DEFAULT "gen_random_uuid"() NOT NULL,
    "name" "text" NOT NULL,
    "worlds" "text"[] DEFAULT ARRAY[]::"text"[] NOT NULL,
    "races" "text"[] DEFAULT ARRAY[]::"text"[] NOT NULL,
    "card_type" "text" NOT NULL,
    "orientation" "text" NOT NULL,
    "size" integer,
    "power" integer,
    "defense" integer,
    "critical" integer,
    "card_text" "text" DEFAULT ''::"text" NOT NULL,
    "is_dragon" boolean DEFAULT false NOT NULL,
    "is_corner_king" boolean DEFAULT false NOT NULL,
    "is_hyakki" boolean DEFAULT false NOT NULL,
    "is_chaos" boolean DEFAULT false NOT NULL,
    "is_generic" boolean DEFAULT false NOT NULL,
    "is_active" boolean DEFAULT true NOT NULL,
    "created_at" timestamp with time zone DEFAULT "now"() NOT NULL,
    "updated_at" timestamp with time zone DEFAULT "now"() NOT NULL,
    "is_heaven" boolean DEFAULT false NOT NULL,
    "is_hell" boolean DEFAULT false NOT NULL,
    "is_original" boolean DEFAULT false NOT NULL,
    "product_codes" "text"[] DEFAULT '{}'::"text"[] NOT NULL,
    CONSTRAINT "cards_card_type_check" CHECK (("card_type" = ANY (ARRAY['monster'::"text", 'spell'::"text", 'item'::"text", 'impact'::"text", 'flag_card'::"text", 'other'::"text"]))),
    CONSTRAINT "cards_orientation_check" CHECK (("orientation" = ANY (ARRAY['vertical'::"text", 'horizontal'::"text", 'mixed'::"text"]))),
    CONSTRAINT "cards_races_no_null_check" CHECK (("array_position"("races", NULL::"text") IS NULL))
);
CREATE OR REPLACE FUNCTION "public"."search_cards"("keyword" "text") RETURNS SETOF "public"."cards"
    LANGUAGE "sql" STABLE
    SET "search_path" TO ''
    AS $$
  select *
  from public.cards
  where
  is_active = true
  and (
    nullif(trim(keyword), '') is null
    or name ilike '%' || keyword || '%'
  )
  order by name;
$$;
CREATE OR REPLACE FUNCTION "public"."search_deck_cards"("p_name" "text" DEFAULT NULL::"text", "p_card_text" "text" DEFAULT NULL::"text", "p_worlds" "text"[] DEFAULT '{}'::"text"[], "p_card_types" "text"[] DEFAULT '{}'::"text"[], "p_race_keywords" "text"[] DEFAULT '{}'::"text"[], "p_eras" "text"[] DEFAULT '{}'::"text"[], "p_set_ids" "uuid"[] DEFAULT '{}'::"uuid"[], "p_original_mode" "text" DEFAULT 'all'::"text", "p_attributes" "text"[] DEFAULT '{}'::"text"[], "p_preferred_worlds" "text"[] DEFAULT '{}'::"text"[], "p_excluded_card_id" "uuid" DEFAULT NULL::"uuid", "p_page_size" integer DEFAULT 100, "p_page_offset" integer DEFAULT 0) RETURNS "jsonb"
    LANGUAGE "sql" STABLE
    SET "search_path" TO ''
    AS $$
  with filtered as materialized (
    select card.*
    from public.cards as card
    where card.is_active
      and (p_excluded_card_id is null or card.id <> p_excluded_card_id)
      and (nullif(trim(p_name), '') is null or card.name ilike '%' || trim(p_name) || '%')
      and (nullif(trim(p_card_text), '') is null or coalesce(card.card_text, '') ilike '%' || trim(p_card_text) || '%')
      and (
        coalesce(cardinality(p_worlds), 0) = 0
        or exists (
          select 1
          from unnest(card.worlds) as card_world
          join unnest(p_worlds) as selected_world
            on public.normalize_deck_search_world(card_world)
              = public.normalize_deck_search_world(selected_world)
        )
      )
      and (coalesce(cardinality(p_card_types), 0) = 0 or card.card_type = any(p_card_types))
      and (
        card.card_type not in ('monster', 'impact_monster')
        or not exists (
          select 1 from unnest(coalesce(p_attributes, '{}')) as attribute(value)
          where attribute.value like 'size:%'
        )
        or (card.size >= 4 and 'size:4+' = any(p_attributes))
        or (card.size = 3 and 'size:3' = any(p_attributes))
        or (card.size = 2 and 'size:2' = any(p_attributes))
        or (card.size = 1 and 'size:1' = any(p_attributes))
        or (card.size = 0 and 'size:0' = any(p_attributes))
      )
      and (
        coalesce(cardinality(p_race_keywords), 0) = 0
        or exists (
          select 1
          from unnest(card.races) as race_name
          join unnest(p_race_keywords) as race_keyword
            on nullif(trim(race_keyword), '') is not null
           and race_name ilike '%' || trim(race_keyword) || '%'
        )
      )
      and (
        'special_flag:dragonEin' <> all(coalesce(p_attributes, '{}'))
        or exists (
          select 1
          from unnest(card.races) as race_name
          where race_name ilike '%竜%'
             or race_name ilike '%ドラゴン%'
        )
      )
      and (
        'special_flag:hyakki' <> all(coalesce(p_attributes, '{}'))
        or exists (
          select 1
          from unnest(card.races) as race_name
          where race_name ilike '%百鬼%'
        )
      )
      and (
        p_original_mode not in ('official', 'original')
        or (p_original_mode = 'original' and card.is_original)
        or (p_original_mode = 'official' and not card.is_original)
      )
      and ('dragon' <> all(coalesce(p_attributes, '{}')) or card.is_dragon)
      and ('hyakki' <> all(coalesce(p_attributes, '{}')) or card.is_hyakki)
      and ('cornerKing' <> all(coalesce(p_attributes, '{}')) or card.is_corner_king)
      and ('chaos' <> all(coalesce(p_attributes, '{}')) or card.is_chaos)
      and ('generic' <> all(coalesce(p_attributes, '{}')) or card.is_generic)
      and ('heaven' <> all(coalesce(p_attributes, '{}')) or card.is_heaven)
      and ('hell' <> all(coalesce(p_attributes, '{}')) or card.is_hell)
      and (
        not exists (
          select 1 from public.card_printings as printing
          where printing.card_id = card.id
        )
        or exists (
          select 1
          from public.card_printings as printing
          join public.card_sets as card_set on card_set.id = printing.set_id
          where printing.card_id = card.id and card_set.is_visible
        )
      )
      and (
        coalesce(cardinality(p_eras), 0) = 0
        or exists (
          select 1
          from public.card_printings as printing
          join public.card_sets as card_set on card_set.id = printing.set_id
          where printing.card_id = card.id
            and card_set.is_visible
            and card_set.era_key = any(p_eras)
        )
      )
      and (
        coalesce(cardinality(p_set_ids), 0) = 0
        or exists (
          select 1
          from public.card_printings as printing
          join public.card_sets as card_set on card_set.id = printing.set_id
          where printing.card_id = card.id
            and card_set.id = any(p_set_ids)
            and card_set.is_visible
        )
      )
  ),
  page as (
    select
      filtered.*,
      case filtered.card_type
        when 'monster' then 0
        when 'impact_monster' then 1
        when 'spell' then 2
        when 'item' then 3
        when 'impact' then 4
        when 'flag_card' then 5
        else 6
      end as type_rank
    from filtered
    order by type_rank,
      case when filtered.card_type in ('monster', 'impact_monster') then filtered.size end desc nulls last,
      filtered.name,
      filtered.id
    limit greatest(1, least(coalesce(p_page_size, 100), 100))
    offset greatest(coalesce(p_page_offset, 0), 0)
  )
  select jsonb_build_object(
    'items', coalesce(
      (
        select jsonb_agg(
          to_jsonb(page) - 'type_rank'
          order by page.type_rank,
            case when page.card_type in ('monster', 'impact_monster') then page.size end desc nulls last,
            page.name,
            page.id
        )
        from page
      ),
      '[]'::jsonb
    ),
    'totalCount', (select count(*) from filtered)
  );
$$;
CREATE OR REPLACE FUNCTION "public"."set_baddie_phyto_user_settings_updated_at"() RETURNS "trigger"
    LANGUAGE "plpgsql"
    AS $$
begin
  new.updated_at = now();
  return new;
end;
$$;
CREATE OR REPLACE FUNCTION "public"."set_battle_ability_notifications_updated_at"() RETURNS "trigger"
    LANGUAGE "plpgsql"
    SET "search_path" TO ''
    AS $$
begin
  new.updated_at = now();
  return new;
end;
$$;
CREATE OR REPLACE FUNCTION "public"."set_battle_player_states_updated_at"() RETURNS "trigger"
    LANGUAGE "plpgsql"
    SET "search_path" TO ''
    AS $$
begin
  new.updated_at = now();
  return new;
end;
$$;
CREATE OR REPLACE FUNCTION "public"."set_battle_rooms_updated_at"() RETURNS "trigger"
    LANGUAGE "plpgsql"
    SET "search_path" TO ''
    AS $$
begin
  new.updated_at = now();
  return new;
end;
$$;
CREATE OR REPLACE FUNCTION "public"."set_battle_states_updated_at"() RETURNS "trigger"
    LANGUAGE "plpgsql"
    AS $$
begin
  new.updated_at = now();
  return new;
end;
$$;
CREATE OR REPLACE FUNCTION "public"."set_battle_supplies_updated_at"() RETURNS "trigger"
    LANGUAGE "plpgsql"
    SET "search_path" TO ''
    AS $$
begin
  new.updated_at = now();
  return new;
end;
$$;
CREATE OR REPLACE FUNCTION "public"."set_battle_supply_settings_updated_at"() RETURNS "trigger"
    LANGUAGE "plpgsql"
    SET "search_path" TO ''
    AS $$
begin
  new.updated_at = now();
  return new;
end;
$$;
CREATE OR REPLACE FUNCTION "public"."set_deck_card"("p_deck_id" "uuid", "p_card_id" "uuid", "p_quantity" integer, "p_sort_order" integer DEFAULT 0, "p_selected_image_id" "uuid" DEFAULT NULL::"uuid") RETURNS "void"
    LANGUAGE "plpgsql"
    SET "search_path" TO ''
    AS $$
begin
  if auth.uid() is null then
    raise exception 'Authentication is required.';
  end if;

  if not exists (
    select 1
    from public.decks
    where id = p_deck_id
      and owner_id = auth.uid()
  ) then
    raise exception 'Deck not found or access denied.';
  end if;

  if not exists (
    select 1
    from public.cards
    where id = p_card_id
      and is_active = true
  ) then
    raise exception 'Card not found or inactive.';
  end if;

  -- Do not globally ban flag_card here.
  -- Game-start flags are managed by flags / decks.flag_id.
  -- If a flag_card card is also legally usable in deck data, it can be added.

  if p_selected_image_id is not null and not exists (
    select 1
    from public.card_images
    where id = p_selected_image_id
      and card_id = p_card_id
  ) then
    raise exception 'Selected image does not belong to the card.';
  end if;

  if p_quantity <= 0 then
    delete from public.deck_cards
    where deck_id = p_deck_id
      and card_id = p_card_id;
    return;
  end if;

  insert into public.deck_cards (
    deck_id,
    card_id,
    selected_image_id,
    quantity,
    sort_order
  )
  values (
    p_deck_id,
    p_card_id,
    p_selected_image_id,
    p_quantity,
    greatest(p_sort_order, 0)
  )
  on conflict (deck_id, card_id) do update set
    selected_image_id = excluded.selected_image_id,
    quantity = excluded.quantity,
    sort_order = excluded.sort_order,
    updated_at = now();
end;
$$;
CREATE OR REPLACE FUNCTION "public"."set_profiles_updated_at"() RETURNS "trigger"
    LANGUAGE "plpgsql"
    SET "search_path" TO ''
    AS $$
begin
  new.updated_at = now();
  return new;
end;
$$;
CREATE OR REPLACE FUNCTION "public"."set_updated_at"() RETURNS "trigger"
    LANGUAGE "plpgsql"
    SET "search_path" TO ''
    AS $$
begin
  new.updated_at = now();
  return new;
end;
$$;
CREATE OR REPLACE FUNCTION "public"."validate_battle_supply_settings_owner"() RETURNS "trigger"
    LANGUAGE "plpgsql"
    SET "search_path" TO ''
    AS $$
begin
  if new.sleeve_supply_id is not null and not exists (
    select 1
    from public.battle_supplies
    where id = new.sleeve_supply_id
      and owner_id = new.user_id
      and supply_type = 'sleeve'
      and is_active = true
  ) then
    raise exception 'sleeve_supply_id is invalid.';
  end if;

  if new.playmat_supply_id is not null and not exists (
    select 1
    from public.battle_supplies
    where id = new.playmat_supply_id
      and owner_id = new.user_id
      and supply_type = 'playmat'
      and is_active = true
  ) then
    raise exception 'playmat_supply_id is invalid.';
  end if;

  return new;
end;
$$;
CREATE OR REPLACE FUNCTION "public"."validate_deck_card_selected_image"() RETURNS "trigger"
    LANGUAGE "plpgsql"
    SET "search_path" TO ''
    AS $$
declare
  image_card_id uuid;
begin
  if new.selected_image_id is null then
    return new;
  end if;

  select card_id
  into image_card_id
  from public.card_images
  where id = new.selected_image_id;

  if image_card_id is null then
    raise exception 'Selected card image does not exist.';
  end if;

  if image_card_id <> new.card_id then
    raise exception 'Selected image does not belong to the selected card.';
  end if;

  return new;
end;
$$;
CREATE OR REPLACE FUNCTION "public"."validate_deck_selected_buddy_image"() RETURNS "trigger"
    LANGUAGE "plpgsql"
    SET "search_path" TO ''
    AS $$
declare
  image_card_id uuid;
begin
  if new.selected_buddy_image_id is null then
    return new;
  end if;

  if new.buddy_card_id is null then
    raise exception 'selected_buddy_image_id requires buddy_card_id.';
  end if;

  select card_id
  into image_card_id
  from public.card_images
  where id = new.selected_buddy_image_id;

  if image_card_id is null then
    raise exception 'selected_buddy_image_id does not exist.';
  end if;

  if image_card_id <> new.buddy_card_id then
    raise exception 'selected_buddy_image_id must belong to buddy_card_id.';
  end if;

  return new;
end;
$$;
CREATE OR REPLACE FUNCTION "public"."validate_deck_selected_flag_image"() RETURNS "trigger"
    LANGUAGE "plpgsql"
    SET "search_path" TO ''
    AS $$
declare
  flag_card_id uuid;
  image_card_id uuid;
begin
  if new.selected_flag_image_id is null then
    return new;
  end if;

  if new.flag_id is null then
    raise exception 'selected_flag_image_id requires flag_id.';
  end if;

  select card_id into flag_card_id
  from public.flags
  where id = new.flag_id;

  select card_id into image_card_id
  from public.card_images
  where id = new.selected_flag_image_id;

  if image_card_id <> flag_card_id then
    raise exception 'selected_flag_image_id must belong to the selected flag card.';
  end if;

  return new;
end;
$$;
CREATE OR REPLACE FUNCTION "public"."validate_deck_supply_settings_owner"() RETURNS "trigger"
    LANGUAGE "plpgsql"
    SET "search_path" TO ''
    AS $$
begin
  if new.sleeve_supply_id is not null and not exists (
    select 1
    from public.battle_supplies
    where id = new.sleeve_supply_id
      and owner_id = new.owner_id
      and supply_type = 'sleeve'
      and is_active = true
  ) then
    raise exception 'sleeve_supply_id is invalid.';
  end if;

  if new.playmat_supply_id is not null and not exists (
    select 1
    from public.battle_supplies
    where id = new.playmat_supply_id
      and owner_id = new.owner_id
      and supply_type = 'playmat'
      and is_active = true
  ) then
    raise exception 'playmat_supply_id is invalid.';
  end if;

  return new;
end;
$$;
CREATE OR REPLACE FUNCTION "public"."validate_flag_card"() RETURNS "trigger"
    LANGUAGE "plpgsql"
    SET "search_path" TO ''
    AS $$
begin
  -- Existing flags may temporarily have NULL card_id until you link them later.
  if new.card_id is null then
    return new;
  end if;

  if not exists (
    select 1
    from public.cards
    where id = new.card_id
      and card_type = 'flag_card'
      and is_active = true
  ) then
    raise exception 'Flag must reference an active card whose card_type is flag_card.';
  end if;

  return new;
end;
$$;
CREATE TABLE IF NOT EXISTS "public"."abilities" (
    "id" "uuid" DEFAULT "gen_random_uuid"() NOT NULL,
    "name" "text" NOT NULL,
    "description" "text" DEFAULT ''::"text" NOT NULL,
    "behavior_key" "text",
    "params" "jsonb" DEFAULT '{}'::"jsonb" NOT NULL,
    "is_active" boolean DEFAULT true NOT NULL,
    "created_at" timestamp with time zone DEFAULT "now"() NOT NULL,
    "updated_at" timestamp with time zone DEFAULT "now"() NOT NULL
);
CREATE TABLE IF NOT EXISTS "public"."baddie_phyto_user_settings" (
    "user_id" "uuid" NOT NULL,
    "shortcut_settings" "jsonb" DEFAULT '{}'::"jsonb" NOT NULL,
    "created_at" timestamp with time zone DEFAULT "now"() NOT NULL,
    "updated_at" timestamp with time zone DEFAULT "now"() NOT NULL
);
CREATE TABLE IF NOT EXISTS "public"."battle_ability_notifications" (
    "id" "uuid" DEFAULT "gen_random_uuid"() NOT NULL,
    "room_id" "text" NOT NULL,
    "ability_key" "text" NOT NULL,
    "source_seat_key" "text" NOT NULL,
    "target_seat_key" "text" NOT NULL,
    "source_instance_id" "text" NOT NULL,
    "target_instance_id" "text" NOT NULL,
    "status" "text" DEFAULT 'pending'::"text" NOT NULL,
    "payload" "jsonb" DEFAULT '{}'::"jsonb" NOT NULL,
    "created_by" "uuid" DEFAULT "auth"."uid"(),
    "resolved_by" "uuid",
    "created_at" timestamp with time zone DEFAULT "now"() NOT NULL,
    "updated_at" timestamp with time zone DEFAULT "now"() NOT NULL,
    CONSTRAINT "battle_ability_notifications_ability_key_check" CHECK (("ability_key" = 'biri_kinata_face_down_use'::"text")),
    CONSTRAINT "battle_ability_notifications_different_seats_check" CHECK (("source_seat_key" <> "target_seat_key")),
    CONSTRAINT "battle_ability_notifications_source_seat_key_check" CHECK (("source_seat_key" = ANY (ARRAY['player1'::"text", 'player2'::"text"]))),
    CONSTRAINT "battle_ability_notifications_status_check" CHECK (("status" = ANY (ARRAY['pending'::"text", 'resolved'::"text", 'cancelled'::"text"]))),
    CONSTRAINT "battle_ability_notifications_target_seat_key_check" CHECK (("target_seat_key" = ANY (ARRAY['player1'::"text", 'player2'::"text"])))
);
CREATE TABLE IF NOT EXISTS "public"."battle_player_states" (
    "id" "uuid" DEFAULT "gen_random_uuid"() NOT NULL,
    "room_id" "text" NOT NULL,
    "seat_key" "text" NOT NULL,
    "owner_id" "uuid",
    "state" "jsonb" NOT NULL,
    "version" integer DEFAULT 0 NOT NULL,
    "updated_by" "uuid",
    "created_at" timestamp with time zone DEFAULT "now"() NOT NULL,
    "updated_at" timestamp with time zone DEFAULT "now"() NOT NULL,
    CONSTRAINT "battle_player_states_seat_key_check" CHECK (("seat_key" = ANY (ARRAY['player1'::"text", 'player2'::"text"]))),
    CONSTRAINT "battle_player_states_version_non_negative_check" CHECK (("version" >= 0))
);
CREATE TABLE IF NOT EXISTS "public"."battle_rooms" (
    "id" "uuid" DEFAULT "gen_random_uuid"() NOT NULL,
    "room_id" "text" NOT NULL,
    "name" "text" NOT NULL,
    "status" "text" DEFAULT 'waiting'::"text" NOT NULL,
    "host_user_id" "uuid",
    "host_deck_id" "uuid",
    "guest_user_id" "uuid",
    "guest_deck_id" "uuid",
    "created_at" timestamp with time zone DEFAULT "now"() NOT NULL,
    "updated_at" timestamp with time zone DEFAULT "now"() NOT NULL,
    "disbanded_at" timestamp with time zone,
    "expires_at" timestamp with time zone,
    "host_last_seen_at" timestamp with time zone,
    "guest_last_seen_at" timestamp with time zone,
    "host_last_activity_at" timestamp with time zone,
    "guest_last_activity_at" timestamp with time zone,
    CONSTRAINT "battle_rooms_status_check" CHECK (("status" = ANY (ARRAY['waiting'::"text", 'playing'::"text", 'disbanded'::"text"])))
);
CREATE TABLE IF NOT EXISTS "public"."battle_states" (
    "id" "uuid" DEFAULT "gen_random_uuid"() NOT NULL,
    "room_id" "text" NOT NULL,
    "battle_state" "jsonb" NOT NULL,
    "version" integer DEFAULT 0 NOT NULL,
    "updated_at" timestamp with time zone DEFAULT "now"() NOT NULL,
    "updated_by" "uuid",
    "created_at" timestamp with time zone DEFAULT "now"() NOT NULL
);
CREATE TABLE IF NOT EXISTS "public"."battle_supplies" (
    "id" "uuid" DEFAULT "gen_random_uuid"() NOT NULL,
    "owner_id" "uuid" NOT NULL,
    "supply_type" "text" NOT NULL,
    "name" "text" NOT NULL,
    "image_path" "text" NOT NULL,
    "is_active" boolean DEFAULT true NOT NULL,
    "created_at" timestamp with time zone DEFAULT "now"() NOT NULL,
    "updated_at" timestamp with time zone DEFAULT "now"() NOT NULL,
    CONSTRAINT "battle_supplies_supply_type_check" CHECK (("supply_type" = ANY (ARRAY['sleeve'::"text", 'playmat'::"text"])))
);
CREATE TABLE IF NOT EXISTS "public"."battle_supply_settings" (
    "user_id" "uuid" NOT NULL,
    "sleeve_supply_id" "uuid",
    "playmat_supply_id" "uuid",
    "created_at" timestamp with time zone DEFAULT "now"() NOT NULL,
    "updated_at" timestamp with time zone DEFAULT "now"() NOT NULL
);
CREATE TABLE IF NOT EXISTS "public"."card_abilities" (
    "id" "uuid" DEFAULT "gen_random_uuid"() NOT NULL,
    "card_id" "uuid" NOT NULL,
    "ability_id" "uuid" NOT NULL,
    "created_at" timestamp with time zone DEFAULT "now"() NOT NULL
);
CREATE TABLE IF NOT EXISTS "public"."card_images" (
    "id" "uuid" DEFAULT "gen_random_uuid"() NOT NULL,
    "card_id" "uuid" NOT NULL,
    "owner_id" "uuid" NOT NULL,
    "image_path" "text" NOT NULL,
    "created_at" timestamp with time zone DEFAULT "now"() NOT NULL,
    "thumbnail_path" "text",
    "is_default" boolean DEFAULT false NOT NULL
);
CREATE TABLE IF NOT EXISTS "public"."card_import_logs" (
    "id" "uuid" DEFAULT "gen_random_uuid"() NOT NULL,
    "user_id" "uuid" NOT NULL,
    "file_name" "text" NOT NULL,
    "set_code" "text" NOT NULL,
    "csv_version" "text",
    "total_row_count" integer NOT NULL,
    "excluded_duplicate_count" integer DEFAULT 0 NOT NULL,
    "new_card_count" integer DEFAULT 0 NOT NULL,
    "reused_card_count" integer DEFAULT 0 NOT NULL,
    "printing_added_count" integer DEFAULT 0 NOT NULL,
    "duplicate_skipped_count" integer DEFAULT 0 NOT NULL,
    "ability_linked_count" integer DEFAULT 0 NOT NULL,
    "status" "text" NOT NULL,
    "error_message" "text",
    "created_at" timestamp with time zone DEFAULT "now"() NOT NULL,
    "import_type" "text" DEFAULT 'csv'::"text" NOT NULL,
    CONSTRAINT "card_import_logs_import_type_check" CHECK (("import_type" = ANY (ARRAY['csv'::"text", 'excel_zip'::"text"]))),
    CONSTRAINT "card_import_logs_non_negative_counts" CHECK ((("total_row_count" >= 0) AND ("excluded_duplicate_count" >= 0) AND ("new_card_count" >= 0) AND ("reused_card_count" >= 0) AND ("printing_added_count" >= 0) AND ("duplicate_skipped_count" >= 0) AND ("ability_linked_count" >= 0))),
    CONSTRAINT "card_import_logs_status_check" CHECK (("status" = ANY (ARRAY['success'::"text", 'failed'::"text"])))
);
CREATE TABLE IF NOT EXISTS "public"."card_printings" (
    "id" "uuid" DEFAULT "gen_random_uuid"() NOT NULL,
    "card_id" "uuid" NOT NULL,
    "set_id" "uuid" NOT NULL,
    "card_number" "text",
    "rarity" "text",
    "created_at" timestamp with time zone DEFAULT "now"() NOT NULL,
    "updated_at" timestamp with time zone DEFAULT "now"() NOT NULL,
    CONSTRAINT "card_printings_card_number_not_blank" CHECK ((("card_number" IS NULL) OR (NULLIF(TRIM(BOTH FROM "card_number"), ''::"text") IS NOT NULL))),
    CONSTRAINT "card_printings_rarity_not_blank" CHECK ((("rarity" IS NULL) OR (NULLIF(TRIM(BOTH FROM "rarity"), ''::"text") IS NOT NULL)))
);
CREATE TABLE IF NOT EXISTS "public"."card_products" (
    "id" "uuid" DEFAULT "gen_random_uuid"() NOT NULL,
    "code" "text" NOT NULL,
    "name" "text" NOT NULL,
    "product_type" "text" NOT NULL,
    "is_implemented" boolean DEFAULT false NOT NULL,
    "created_at" timestamp with time zone DEFAULT "now"() NOT NULL,
    "updated_at" timestamp with time zone DEFAULT "now"() NOT NULL,
    CONSTRAINT "card_products_name_check" CHECK ((("char_length"(TRIM(BOTH FROM "name")) >= 1) AND ("char_length"(TRIM(BOTH FROM "name")) <= 120))),
    CONSTRAINT "card_products_product_type_check" CHECK (("product_type" = ANY (ARRAY['pack'::"text", 'constructed_deck'::"text"])))
);
CREATE TABLE IF NOT EXISTS "public"."card_sets" (
    "id" "uuid" DEFAULT "gen_random_uuid"() NOT NULL,
    "set_code" "text" NOT NULL,
    "name" "text" NOT NULL,
    "set_type" "text" DEFAULT 'other'::"text" NOT NULL,
    "era_key" "text" DEFAULT 'first'::"text" NOT NULL,
    "release_date" "date",
    "display_order" integer DEFAULT 0 NOT NULL,
    "is_active" boolean DEFAULT true NOT NULL,
    "created_at" timestamp with time zone DEFAULT "now"() NOT NULL,
    "updated_at" timestamp with time zone DEFAULT "now"() NOT NULL,
    "is_visible" boolean DEFAULT false NOT NULL,
    CONSTRAINT "card_sets_display_order_check" CHECK (("display_order" >= 0)),
    CONSTRAINT "card_sets_era_key_check" CHECK (("era_key" = ANY (ARRAY['first'::"text", 'hundred'::"text", 'ddd'::"text", 'x'::"text", 'god'::"text"]))),
    CONSTRAINT "card_sets_name_not_blank" CHECK ((NULLIF(TRIM(BOTH FROM "name"), ''::"text") IS NOT NULL)),
    CONSTRAINT "card_sets_set_code_not_blank" CHECK ((NULLIF(TRIM(BOTH FROM "set_code"), ''::"text") IS NOT NULL)),
    CONSTRAINT "card_sets_type_check" CHECK (("set_type" = ANY (ARRAY['booster'::"text", 'constructed_deck'::"text", 'promo'::"text", 'event'::"text", 'other'::"text"])))
);
CREATE OR REPLACE VIEW "public"."card_view" AS
 SELECT "c"."id",
    "c"."name",
    "c"."worlds",
    "c"."races",
    "c"."card_type",
    "c"."orientation",
    "c"."size",
    "c"."power",
    "c"."defense",
    "c"."critical",
    "c"."card_text",
    "c"."is_dragon",
    "c"."is_corner_king",
    "c"."is_hyakki",
    "c"."is_chaos",
    "c"."is_generic",
    "c"."is_active",
    "default_image"."id" AS "default_image_id",
    "default_image"."image_path" AS "default_image_path",
    "default_image"."thumbnail_path" AS "default_thumbnail_path"
   FROM ("public"."cards" "c"
     LEFT JOIN LATERAL ( SELECT "ci"."id",
            "ci"."image_path",
            "ci"."thumbnail_path"
           FROM "public"."card_images" "ci"
          WHERE (("ci"."card_id" = "c"."id") AND ("ci"."is_default" = true))
         LIMIT 1) "default_image" ON (true));
ALTER VIEW "public"."card_view" OWNER TO "postgres";
CREATE TABLE IF NOT EXISTS "public"."deck_cards" (
    "id" "uuid" DEFAULT "gen_random_uuid"() NOT NULL,
    "deck_id" "uuid" NOT NULL,
    "card_id" "uuid" NOT NULL,
    "quantity" integer DEFAULT 1 NOT NULL,
    "sort_order" integer DEFAULT 0 NOT NULL,
    "created_at" timestamp with time zone DEFAULT "now"() NOT NULL,
    "selected_image_id" "uuid",
    "updated_at" timestamp with time zone DEFAULT "now"() NOT NULL,
    CONSTRAINT "deck_cards_quantity_check" CHECK (("quantity" > 0))
);
CREATE TABLE IF NOT EXISTS "public"."decks" (
    "id" "uuid" DEFAULT "gen_random_uuid"() NOT NULL,
    "owner_id" "uuid" NOT NULL,
    "name" "text" NOT NULL,
    "flag_id" "uuid",
    "buddy_card_id" "uuid",
    "is_shared" boolean DEFAULT false NOT NULL,
    "created_at" timestamp with time zone DEFAULT "now"() NOT NULL,
    "updated_at" timestamp with time zone DEFAULT "now"() NOT NULL,
    "deck_visibility" "text" DEFAULT 'private'::"text" NOT NULL,
    "era_key" "text",
    "selected_flag_image_id" "uuid",
    "sleeve_supply_id" "uuid",
    "playmat_supply_id" "uuid",
    "selected_buddy_image_id" "uuid",
    "key_card_id" "uuid",
    "luminize" "text",
    "keyword" "text",
    CONSTRAINT "decks_deck_visibility_check" CHECK (("deck_visibility" = ANY (ARRAY['private'::"text", 'public'::"text", 'default'::"text"]))),
    CONSTRAINT "decks_era_key_check" CHECK ((("era_key" IS NULL) OR ("era_key" = ANY (ARRAY['first'::"text", 'hundred'::"text", 'ddd'::"text", 'x'::"text", 'god'::"text"]))))
);
CREATE TABLE IF NOT EXISTS "public"."flags" (
    "id" "uuid" DEFAULT "gen_random_uuid"() NOT NULL,
    "name" "text" NOT NULL,
    "usable_worlds" "text"[] DEFAULT ARRAY[]::"text"[] NOT NULL,
    "initial_life" integer DEFAULT 10 NOT NULL,
    "initial_hand" integer DEFAULT 6 NOT NULL,
    "initial_gauge" integer DEFAULT 2 NOT NULL,
    "is_active" boolean DEFAULT true NOT NULL,
    "created_at" timestamp with time zone DEFAULT "now"() NOT NULL,
    "updated_at" timestamp with time zone DEFAULT "now"() NOT NULL,
    "card_id" "uuid",
    "can_be_selected_as_flag" boolean DEFAULT true NOT NULL,
    "usable_race_keywords" "text"[] DEFAULT '{}'::"text"[] NOT NULL,
    CONSTRAINT "flags_usable_race_keywords_check" CHECK (("array_position"("usable_race_keywords", NULL::"text") IS NULL))
);
CREATE TABLE IF NOT EXISTS "public"."profiles" (
    "id" "uuid" NOT NULL,
    "email" "text",
    "nickname" "text",
    "created_at" timestamp with time zone DEFAULT "now"() NOT NULL,
    "updated_at" timestamp with time zone DEFAULT "now"() NOT NULL,
    "is_admin" boolean DEFAULT false NOT NULL
);
CREATE TABLE IF NOT EXISTS "public"."site_supply_settings" (
    "id" boolean DEFAULT true NOT NULL,
    "sleeve_supply_id" "uuid",
    "created_at" timestamp with time zone DEFAULT "now"() NOT NULL,
    "updated_at" timestamp with time zone DEFAULT "now"() NOT NULL,
    CONSTRAINT "site_supply_settings_id_check" CHECK (("id" = true))
);
CREATE TABLE IF NOT EXISTS "public"."site_update_announcements" (
    "id" boolean DEFAULT true NOT NULL,
    "decision_version" "text" DEFAULT ''::"text" NOT NULL,
    "notify_users" boolean DEFAULT false NOT NULL,
    "updated_at" timestamp with time zone DEFAULT "now"() NOT NULL,
    "announcement_id" "uuid",
    "announced_at" timestamp with time zone,
    CONSTRAINT "site_update_announcements_id_check" CHECK (("id" = true))
);
ALTER TABLE ONLY "public"."abilities"
    ADD CONSTRAINT "abilities_pkey" PRIMARY KEY ("id");
ALTER TABLE ONLY "public"."baddie_phyto_user_settings"
    ADD CONSTRAINT "baddie_phyto_user_settings_pkey" PRIMARY KEY ("user_id");
ALTER TABLE ONLY "public"."battle_ability_notifications"
    ADD CONSTRAINT "battle_ability_notifications_pkey" PRIMARY KEY ("id");
ALTER TABLE ONLY "public"."battle_player_states"
    ADD CONSTRAINT "battle_player_states_pkey" PRIMARY KEY ("id");
ALTER TABLE ONLY "public"."battle_player_states"
    ADD CONSTRAINT "battle_player_states_room_seat_unique" UNIQUE ("room_id", "seat_key");
ALTER TABLE ONLY "public"."battle_rooms"
    ADD CONSTRAINT "battle_rooms_pkey" PRIMARY KEY ("id");
ALTER TABLE ONLY "public"."battle_rooms"
    ADD CONSTRAINT "battle_rooms_room_id_key" UNIQUE ("room_id");
ALTER TABLE ONLY "public"."battle_states"
    ADD CONSTRAINT "battle_states_pkey" PRIMARY KEY ("id");
ALTER TABLE ONLY "public"."battle_states"
    ADD CONSTRAINT "battle_states_room_id_key" UNIQUE ("room_id");
ALTER TABLE ONLY "public"."battle_supplies"
    ADD CONSTRAINT "battle_supplies_image_path_key" UNIQUE ("image_path");
ALTER TABLE ONLY "public"."battle_supplies"
    ADD CONSTRAINT "battle_supplies_pkey" PRIMARY KEY ("id");
ALTER TABLE ONLY "public"."battle_supply_settings"
    ADD CONSTRAINT "battle_supply_settings_pkey" PRIMARY KEY ("user_id");
ALTER TABLE ONLY "public"."card_abilities"
    ADD CONSTRAINT "card_abilities_card_id_ability_id_key" UNIQUE ("card_id", "ability_id");
ALTER TABLE ONLY "public"."card_abilities"
    ADD CONSTRAINT "card_abilities_pkey" PRIMARY KEY ("id");
ALTER TABLE "public"."card_images"
    ADD CONSTRAINT "card_images_card_id_not_null" CHECK (("card_id" IS NOT NULL)) NOT VALID;
ALTER TABLE "public"."card_images"
    ADD CONSTRAINT "card_images_image_path_not_blank" CHECK ((("image_path" IS NOT NULL) AND ("char_length"(TRIM(BOTH FROM "image_path")) > 0))) NOT VALID;
ALTER TABLE "public"."card_images"
    ADD CONSTRAINT "card_images_owner_id_not_null" CHECK (("owner_id" IS NOT NULL)) NOT VALID;
ALTER TABLE ONLY "public"."card_images"
    ADD CONSTRAINT "card_images_pkey" PRIMARY KEY ("id");
ALTER TABLE "public"."card_images"
    ADD CONSTRAINT "card_images_thumbnail_path_not_blank" CHECK ((("thumbnail_path" IS NULL) OR ("char_length"(TRIM(BOTH FROM "thumbnail_path")) > 0))) NOT VALID;
ALTER TABLE ONLY "public"."card_import_logs"
    ADD CONSTRAINT "card_import_logs_pkey" PRIMARY KEY ("id");
ALTER TABLE ONLY "public"."card_printings"
    ADD CONSTRAINT "card_printings_pkey" PRIMARY KEY ("id");
ALTER TABLE ONLY "public"."card_products"
    ADD CONSTRAINT "card_products_pkey" PRIMARY KEY ("id");
ALTER TABLE ONLY "public"."card_sets"
    ADD CONSTRAINT "card_sets_pkey" PRIMARY KEY ("id");
ALTER TABLE ONLY "public"."card_sets"
    ADD CONSTRAINT "card_sets_set_code_key" UNIQUE ("set_code");
ALTER TABLE ONLY "public"."cards"
    ADD CONSTRAINT "cards_pkey" PRIMARY KEY ("id");
ALTER TABLE ONLY "public"."deck_cards"
    ADD CONSTRAINT "deck_cards_deck_id_card_id_key" UNIQUE ("deck_id", "card_id");
ALTER TABLE ONLY "public"."deck_cards"
    ADD CONSTRAINT "deck_cards_pkey" PRIMARY KEY ("id");
ALTER TABLE ONLY "public"."decks"
    ADD CONSTRAINT "decks_pkey" PRIMARY KEY ("id");
ALTER TABLE ONLY "public"."flags"
    ADD CONSTRAINT "flags_pkey" PRIMARY KEY ("id");
ALTER TABLE ONLY "public"."profiles"
    ADD CONSTRAINT "profiles_pkey" PRIMARY KEY ("id");
ALTER TABLE ONLY "public"."site_supply_settings"
    ADD CONSTRAINT "site_supply_settings_pkey" PRIMARY KEY ("id");
ALTER TABLE ONLY "public"."site_update_announcements"
    ADD CONSTRAINT "site_update_announcements_pkey" PRIMARY KEY ("id");
CREATE UNIQUE INDEX "abilities_behavior_key_unique" ON "public"."abilities" USING "btree" ("behavior_key");
CREATE INDEX "battle_ability_notifications_room_status_idx" ON "public"."battle_ability_notifications" USING "btree" ("room_id", "status", "created_at");
CREATE INDEX "battle_ability_notifications_room_target_status_idx" ON "public"."battle_ability_notifications" USING "btree" ("room_id", "target_seat_key", "status", "created_at");
CREATE INDEX "battle_player_states_room_id_idx" ON "public"."battle_player_states" USING "btree" ("room_id");
CREATE INDEX "battle_player_states_room_seat_version_idx" ON "public"."battle_player_states" USING "btree" ("room_id", "seat_key", "version");
CREATE INDEX "battle_rooms_expires_at_idx" ON "public"."battle_rooms" USING "btree" ("expires_at") WHERE ("expires_at" IS NOT NULL);
CREATE INDEX "battle_rooms_status_updated_at_idx" ON "public"."battle_rooms" USING "btree" ("status", "updated_at" DESC);
CREATE INDEX "battle_states_room_id_idx" ON "public"."battle_states" USING "btree" ("room_id");
CREATE INDEX "battle_supplies_owner_type_index" ON "public"."battle_supplies" USING "btree" ("owner_id", "supply_type", "is_active");
CREATE INDEX "card_images_card_id_index" ON "public"."card_images" USING "btree" ("card_id");
CREATE UNIQUE INDEX "card_images_image_path_unique" ON "public"."card_images" USING "btree" ("image_path");
CREATE UNIQUE INDEX "card_images_one_default_per_card_unique" ON "public"."card_images" USING "btree" ("card_id") WHERE ("is_default" = true);
CREATE INDEX "card_images_owner_id_index" ON "public"."card_images" USING "btree" ("owner_id");
CREATE INDEX "card_import_logs_created_at_index" ON "public"."card_import_logs" USING "btree" ("created_at" DESC);
CREATE INDEX "card_import_logs_import_type_index" ON "public"."card_import_logs" USING "btree" ("import_type");
CREATE INDEX "card_import_logs_set_code_index" ON "public"."card_import_logs" USING "btree" ("set_code");
CREATE INDEX "card_printings_card_id_index" ON "public"."card_printings" USING "btree" ("card_id");
CREATE INDEX "card_printings_card_number_index" ON "public"."card_printings" USING "btree" ("card_number") WHERE ("card_number" IS NOT NULL);
CREATE INDEX "card_printings_card_set_index" ON "public"."card_printings" USING "btree" ("card_id", "set_id");
CREATE INDEX "card_printings_set_id_index" ON "public"."card_printings" USING "btree" ("set_id");
CREATE UNIQUE INDEX "card_products_code_index" ON "public"."card_products" USING "btree" ("code");
CREATE INDEX "card_sets_active_index" ON "public"."card_sets" USING "btree" ("is_active");
CREATE INDEX "card_sets_display_order_index" ON "public"."card_sets" USING "btree" ("display_order", "set_code");
CREATE INDEX "card_sets_era_key_index" ON "public"."card_sets" USING "btree" ("era_key");
CREATE INDEX "card_sets_set_type_index" ON "public"."card_sets" USING "btree" ("set_type");
CREATE INDEX "cards_is_original_index" ON "public"."cards" USING "btree" ("is_original");
CREATE INDEX "cards_product_codes_index" ON "public"."cards" USING "gin" ("product_codes");
CREATE INDEX "cards_races_index" ON "public"."cards" USING "gin" ("races");
CREATE INDEX "cards_type_index" ON "public"."cards" USING "btree" ("card_type");
CREATE INDEX "deck_cards_selected_image_id_index" ON "public"."deck_cards" USING "btree" ("selected_image_id");
CREATE INDEX "decks_era_key_index" ON "public"."decks" USING "btree" ("era_key");
CREATE INDEX "decks_key_card_id_idx" ON "public"."decks" USING "btree" ("key_card_id") WHERE ("key_card_id" IS NOT NULL);
CREATE INDEX "decks_playmat_supply_id_index" ON "public"."decks" USING "btree" ("playmat_supply_id");
CREATE INDEX "decks_selected_buddy_image_id_index" ON "public"."decks" USING "btree" ("selected_buddy_image_id");
CREATE INDEX "decks_selected_flag_image_id_index" ON "public"."decks" USING "btree" ("selected_flag_image_id");
CREATE INDEX "decks_sleeve_supply_id_index" ON "public"."decks" USING "btree" ("sleeve_supply_id");
CREATE INDEX "flags_card_id_index" ON "public"."flags" USING "btree" ("card_id");
CREATE UNIQUE INDEX "flags_card_id_unique" ON "public"."flags" USING "btree" ("card_id") WHERE ("card_id" IS NOT NULL);
CREATE INDEX "flags_selectable_index" ON "public"."flags" USING "btree" ("can_be_selected_as_flag");
CREATE INDEX "flags_usable_race_keywords_index" ON "public"."flags" USING "gin" ("usable_race_keywords");
CREATE INDEX "idx_cards_chaos" ON "public"."cards" USING "btree" ("is_chaos");
CREATE INDEX "idx_cards_dragon" ON "public"."cards" USING "btree" ("is_dragon");
CREATE INDEX "idx_cards_generic" ON "public"."cards" USING "btree" ("is_generic");
CREATE INDEX "idx_cards_hyakki" ON "public"."cards" USING "btree" ("is_hyakki");
CREATE INDEX "idx_cards_name" ON "public"."cards" USING "btree" ("name");
CREATE INDEX "idx_cards_orientation" ON "public"."cards" USING "btree" ("orientation");
CREATE INDEX "idx_cards_races" ON "public"."cards" USING "gin" ("races");
CREATE INDEX "idx_cards_type" ON "public"."cards" USING "btree" ("card_type");
CREATE INDEX "idx_cards_worlds" ON "public"."cards" USING "gin" ("worlds");
CREATE INDEX "idx_deck_cards_card" ON "public"."deck_cards" USING "btree" ("card_id");
CREATE INDEX "idx_deck_cards_deck" ON "public"."deck_cards" USING "btree" ("deck_id");
CREATE INDEX "idx_decks_owner" ON "public"."decks" USING "btree" ("owner_id");
CREATE OR REPLACE TRIGGER "abilities_updated_at" BEFORE UPDATE ON "public"."abilities" FOR EACH ROW EXECUTE FUNCTION "public"."set_updated_at"();
CREATE OR REPLACE TRIGGER "card_printings_updated_at" BEFORE UPDATE ON "public"."card_printings" FOR EACH ROW EXECUTE FUNCTION "public"."set_updated_at"();
CREATE OR REPLACE TRIGGER "card_sets_normalize_name" BEFORE INSERT OR UPDATE OF "name" ON "public"."card_sets" FOR EACH ROW EXECUTE FUNCTION "public"."normalize_card_set_name_on_write"();
CREATE OR REPLACE TRIGGER "card_sets_prepare" BEFORE INSERT OR UPDATE OF "set_code", "name" ON "public"."card_sets" FOR EACH ROW EXECUTE FUNCTION "public"."prepare_card_set"();
CREATE OR REPLACE TRIGGER "card_sets_updated_at" BEFORE UPDATE ON "public"."card_sets" FOR EACH ROW EXECUTE FUNCTION "public"."set_updated_at"();
CREATE OR REPLACE TRIGGER "cards_updated_at" BEFORE UPDATE ON "public"."cards" FOR EACH ROW EXECUTE FUNCTION "public"."set_updated_at"();
CREATE OR REPLACE TRIGGER "deck_cards_updated_at" BEFORE UPDATE ON "public"."deck_cards" FOR EACH ROW EXECUTE FUNCTION "public"."set_updated_at"();
CREATE OR REPLACE TRIGGER "deck_cards_validate_selected_image" BEFORE INSERT OR UPDATE OF "card_id", "selected_image_id" ON "public"."deck_cards" FOR EACH ROW EXECUTE FUNCTION "public"."validate_deck_card_selected_image"();
CREATE OR REPLACE TRIGGER "decks_updated_at" BEFORE UPDATE ON "public"."decks" FOR EACH ROW EXECUTE FUNCTION "public"."set_updated_at"();
CREATE OR REPLACE TRIGGER "decks_validate_selected_buddy_image" BEFORE INSERT OR UPDATE OF "buddy_card_id", "selected_buddy_image_id" ON "public"."decks" FOR EACH ROW EXECUTE FUNCTION "public"."validate_deck_selected_buddy_image"();
CREATE OR REPLACE TRIGGER "decks_validate_selected_flag_image" BEFORE INSERT OR UPDATE OF "flag_id", "selected_flag_image_id" ON "public"."decks" FOR EACH ROW EXECUTE FUNCTION "public"."validate_deck_selected_flag_image"();
CREATE OR REPLACE TRIGGER "flags_updated_at" BEFORE UPDATE ON "public"."flags" FOR EACH ROW EXECUTE FUNCTION "public"."set_updated_at"();
CREATE OR REPLACE TRIGGER "flags_validate_card" BEFORE INSERT OR UPDATE OF "card_id" ON "public"."flags" FOR EACH ROW EXECUTE FUNCTION "public"."validate_flag_card"();
CREATE OR REPLACE TRIGGER "profiles_set_updated_at" BEFORE UPDATE ON "public"."profiles" FOR EACH ROW EXECUTE FUNCTION "public"."set_profiles_updated_at"();
CREATE OR REPLACE TRIGGER "set_baddie_phyto_user_settings_updated_at" BEFORE UPDATE ON "public"."baddie_phyto_user_settings" FOR EACH ROW EXECUTE FUNCTION "public"."set_baddie_phyto_user_settings_updated_at"();
CREATE OR REPLACE TRIGGER "set_battle_ability_notifications_updated_at" BEFORE UPDATE ON "public"."battle_ability_notifications" FOR EACH ROW EXECUTE FUNCTION "public"."set_battle_ability_notifications_updated_at"();
CREATE OR REPLACE TRIGGER "set_battle_player_states_updated_at" BEFORE UPDATE ON "public"."battle_player_states" FOR EACH ROW EXECUTE FUNCTION "public"."set_battle_player_states_updated_at"();
CREATE OR REPLACE TRIGGER "set_battle_rooms_updated_at" BEFORE UPDATE ON "public"."battle_rooms" FOR EACH ROW EXECUTE FUNCTION "public"."set_battle_rooms_updated_at"();
CREATE OR REPLACE TRIGGER "set_battle_states_updated_at" BEFORE UPDATE ON "public"."battle_states" FOR EACH ROW EXECUTE FUNCTION "public"."set_battle_states_updated_at"();
CREATE OR REPLACE TRIGGER "set_battle_supplies_updated_at" BEFORE UPDATE ON "public"."battle_supplies" FOR EACH ROW EXECUTE FUNCTION "public"."set_battle_supplies_updated_at"();
CREATE OR REPLACE TRIGGER "set_battle_supply_settings_updated_at" BEFORE UPDATE ON "public"."battle_supply_settings" FOR EACH ROW EXECUTE FUNCTION "public"."set_battle_supply_settings_updated_at"();
CREATE OR REPLACE TRIGGER "set_site_supply_settings_updated_at" BEFORE UPDATE ON "public"."site_supply_settings" FOR EACH ROW EXECUTE FUNCTION "public"."set_updated_at"();
CREATE OR REPLACE TRIGGER "validate_battle_supply_settings_owner" BEFORE INSERT OR UPDATE ON "public"."battle_supply_settings" FOR EACH ROW EXECUTE FUNCTION "public"."validate_battle_supply_settings_owner"();
CREATE OR REPLACE TRIGGER "validate_deck_supply_settings_owner" BEFORE INSERT OR UPDATE ON "public"."decks" FOR EACH ROW EXECUTE FUNCTION "public"."validate_deck_supply_settings_owner"();
ALTER TABLE ONLY "public"."baddie_phyto_user_settings"
    ADD CONSTRAINT "baddie_phyto_user_settings_user_id_fkey" FOREIGN KEY ("user_id") REFERENCES "auth"."users"("id") ON DELETE CASCADE;
ALTER TABLE ONLY "public"."battle_ability_notifications"
    ADD CONSTRAINT "battle_ability_notifications_created_by_fkey" FOREIGN KEY ("created_by") REFERENCES "auth"."users"("id") ON DELETE SET NULL;
ALTER TABLE ONLY "public"."battle_ability_notifications"
    ADD CONSTRAINT "battle_ability_notifications_resolved_by_fkey" FOREIGN KEY ("resolved_by") REFERENCES "auth"."users"("id") ON DELETE SET NULL;
ALTER TABLE ONLY "public"."battle_player_states"
    ADD CONSTRAINT "battle_player_states_owner_id_fkey" FOREIGN KEY ("owner_id") REFERENCES "auth"."users"("id") ON DELETE SET NULL;
ALTER TABLE ONLY "public"."battle_player_states"
    ADD CONSTRAINT "battle_player_states_updated_by_fkey" FOREIGN KEY ("updated_by") REFERENCES "auth"."users"("id") ON DELETE SET NULL;
ALTER TABLE ONLY "public"."battle_rooms"
    ADD CONSTRAINT "battle_rooms_guest_deck_id_fkey" FOREIGN KEY ("guest_deck_id") REFERENCES "public"."decks"("id") ON DELETE SET NULL;
ALTER TABLE ONLY "public"."battle_rooms"
    ADD CONSTRAINT "battle_rooms_guest_user_id_fkey" FOREIGN KEY ("guest_user_id") REFERENCES "auth"."users"("id") ON DELETE SET NULL;
ALTER TABLE ONLY "public"."battle_rooms"
    ADD CONSTRAINT "battle_rooms_host_deck_id_fkey" FOREIGN KEY ("host_deck_id") REFERENCES "public"."decks"("id") ON DELETE SET NULL;
ALTER TABLE ONLY "public"."battle_rooms"
    ADD CONSTRAINT "battle_rooms_host_user_id_fkey" FOREIGN KEY ("host_user_id") REFERENCES "auth"."users"("id") ON DELETE SET NULL;
ALTER TABLE ONLY "public"."battle_states"
    ADD CONSTRAINT "battle_states_updated_by_fkey" FOREIGN KEY ("updated_by") REFERENCES "auth"."users"("id") ON DELETE SET NULL;
ALTER TABLE ONLY "public"."battle_supplies"
    ADD CONSTRAINT "battle_supplies_owner_id_fkey" FOREIGN KEY ("owner_id") REFERENCES "auth"."users"("id") ON DELETE CASCADE;
ALTER TABLE ONLY "public"."battle_supply_settings"
    ADD CONSTRAINT "battle_supply_settings_playmat_supply_id_fkey" FOREIGN KEY ("playmat_supply_id") REFERENCES "public"."battle_supplies"("id") ON DELETE SET NULL;
ALTER TABLE ONLY "public"."battle_supply_settings"
    ADD CONSTRAINT "battle_supply_settings_sleeve_supply_id_fkey" FOREIGN KEY ("sleeve_supply_id") REFERENCES "public"."battle_supplies"("id") ON DELETE SET NULL;
ALTER TABLE ONLY "public"."battle_supply_settings"
    ADD CONSTRAINT "battle_supply_settings_user_id_fkey" FOREIGN KEY ("user_id") REFERENCES "auth"."users"("id") ON DELETE CASCADE;
ALTER TABLE ONLY "public"."card_abilities"
    ADD CONSTRAINT "card_abilities_ability_id_fkey" FOREIGN KEY ("ability_id") REFERENCES "public"."abilities"("id") ON DELETE CASCADE;
ALTER TABLE ONLY "public"."card_abilities"
    ADD CONSTRAINT "card_abilities_card_id_fkey" FOREIGN KEY ("card_id") REFERENCES "public"."cards"("id") ON DELETE CASCADE;
ALTER TABLE ONLY "public"."card_images"
    ADD CONSTRAINT "card_images_card_id_fkey" FOREIGN KEY ("card_id") REFERENCES "public"."cards"("id") ON DELETE CASCADE;
ALTER TABLE ONLY "public"."card_images"
    ADD CONSTRAINT "card_images_owner_id_fkey" FOREIGN KEY ("owner_id") REFERENCES "auth"."users"("id") ON DELETE CASCADE;
ALTER TABLE ONLY "public"."card_import_logs"
    ADD CONSTRAINT "card_import_logs_user_id_fkey" FOREIGN KEY ("user_id") REFERENCES "auth"."users"("id") ON DELETE CASCADE;
ALTER TABLE ONLY "public"."card_printings"
    ADD CONSTRAINT "card_printings_card_id_fkey" FOREIGN KEY ("card_id") REFERENCES "public"."cards"("id") ON DELETE CASCADE;
ALTER TABLE ONLY "public"."card_printings"
    ADD CONSTRAINT "card_printings_set_id_fkey" FOREIGN KEY ("set_id") REFERENCES "public"."card_sets"("id") ON DELETE CASCADE;
ALTER TABLE ONLY "public"."deck_cards"
    ADD CONSTRAINT "deck_cards_card_id_fkey" FOREIGN KEY ("card_id") REFERENCES "public"."cards"("id");
ALTER TABLE ONLY "public"."deck_cards"
    ADD CONSTRAINT "deck_cards_deck_id_fkey" FOREIGN KEY ("deck_id") REFERENCES "public"."decks"("id") ON DELETE CASCADE;
ALTER TABLE ONLY "public"."deck_cards"
    ADD CONSTRAINT "deck_cards_selected_image_id_fkey" FOREIGN KEY ("selected_image_id") REFERENCES "public"."card_images"("id") ON DELETE SET NULL;
ALTER TABLE ONLY "public"."decks"
    ADD CONSTRAINT "decks_buddy_card_id_fkey" FOREIGN KEY ("buddy_card_id") REFERENCES "public"."cards"("id");
ALTER TABLE ONLY "public"."decks"
    ADD CONSTRAINT "decks_flag_id_fkey" FOREIGN KEY ("flag_id") REFERENCES "public"."flags"("id");
ALTER TABLE ONLY "public"."decks"
    ADD CONSTRAINT "decks_key_card_id_fkey" FOREIGN KEY ("key_card_id") REFERENCES "public"."cards"("id") ON DELETE SET NULL;
ALTER TABLE ONLY "public"."decks"
    ADD CONSTRAINT "decks_owner_id_fkey" FOREIGN KEY ("owner_id") REFERENCES "auth"."users"("id") ON DELETE CASCADE;
ALTER TABLE ONLY "public"."decks"
    ADD CONSTRAINT "decks_playmat_supply_id_fkey" FOREIGN KEY ("playmat_supply_id") REFERENCES "public"."battle_supplies"("id") ON DELETE SET NULL;
ALTER TABLE ONLY "public"."decks"
    ADD CONSTRAINT "decks_selected_buddy_image_id_fkey" FOREIGN KEY ("selected_buddy_image_id") REFERENCES "public"."card_images"("id") ON DELETE SET NULL;
ALTER TABLE ONLY "public"."decks"
    ADD CONSTRAINT "decks_selected_flag_image_id_fkey" FOREIGN KEY ("selected_flag_image_id") REFERENCES "public"."card_images"("id") ON DELETE SET NULL;
ALTER TABLE ONLY "public"."decks"
    ADD CONSTRAINT "decks_sleeve_supply_id_fkey" FOREIGN KEY ("sleeve_supply_id") REFERENCES "public"."battle_supplies"("id") ON DELETE SET NULL;
ALTER TABLE ONLY "public"."flags"
    ADD CONSTRAINT "flags_card_id_fkey" FOREIGN KEY ("card_id") REFERENCES "public"."cards"("id") ON DELETE CASCADE;
ALTER TABLE ONLY "public"."profiles"
    ADD CONSTRAINT "profiles_id_fkey" FOREIGN KEY ("id") REFERENCES "auth"."users"("id") ON DELETE CASCADE;
ALTER TABLE ONLY "public"."site_supply_settings"
    ADD CONSTRAINT "site_supply_settings_sleeve_supply_id_fkey" FOREIGN KEY ("sleeve_supply_id") REFERENCES "public"."battle_supplies"("id") ON DELETE SET NULL;
ALTER TABLE "public"."abilities" ENABLE ROW LEVEL SECURITY;
CREATE POLICY "abilities are readable by everyone" ON "public"."abilities" FOR SELECT USING (true);
CREATE POLICY "admins can create abilities" ON "public"."abilities" FOR INSERT TO "authenticated" WITH CHECK ((EXISTS ( SELECT 1
   FROM "public"."profiles"
  WHERE (("profiles"."id" = "auth"."uid"()) AND ("profiles"."is_admin" = true)))));
CREATE POLICY "admins can delete card products" ON "public"."card_products" FOR DELETE TO "authenticated" USING ("public"."is_admin"());
CREATE POLICY "admins can insert card products" ON "public"."card_products" FOR INSERT TO "authenticated" WITH CHECK ("public"."is_admin"());
CREATE POLICY "admins can insert site supply settings" ON "public"."site_supply_settings" FOR INSERT TO "authenticated" WITH CHECK ((EXISTS ( SELECT 1
   FROM "public"."profiles"
  WHERE (("profiles"."id" = "auth"."uid"()) AND ("profiles"."is_admin" = true)))));
CREATE POLICY "admins can update card products" ON "public"."card_products" FOR UPDATE TO "authenticated" USING ("public"."is_admin"()) WITH CHECK ("public"."is_admin"());
CREATE POLICY "admins can update card set visibility" ON "public"."card_sets" FOR UPDATE TO "authenticated" USING ((EXISTS ( SELECT 1
   FROM "public"."profiles"
  WHERE (("profiles"."id" = "auth"."uid"()) AND ("profiles"."is_admin" = true))))) WITH CHECK ((EXISTS ( SELECT 1
   FROM "public"."profiles"
  WHERE (("profiles"."id" = "auth"."uid"()) AND ("profiles"."is_admin" = true)))));
CREATE POLICY "admins can update site supply settings" ON "public"."site_supply_settings" FOR UPDATE TO "authenticated" USING ((EXISTS ( SELECT 1
   FROM "public"."profiles"
  WHERE (("profiles"."id" = "auth"."uid"()) AND ("profiles"."is_admin" = true))))) WITH CHECK ((EXISTS ( SELECT 1
   FROM "public"."profiles"
  WHERE (("profiles"."id" = "auth"."uid"()) AND ("profiles"."is_admin" = true)))));
CREATE POLICY "admins can update site update announcement" ON "public"."site_update_announcements" FOR UPDATE TO "authenticated" USING ((EXISTS ( SELECT 1
   FROM "public"."profiles"
  WHERE (("profiles"."id" = "auth"."uid"()) AND ("profiles"."is_admin" = true))))) WITH CHECK ((EXISTS ( SELECT 1
   FROM "public"."profiles"
  WHERE (("profiles"."id" = "auth"."uid"()) AND ("profiles"."is_admin" = true)))));
CREATE POLICY "anyone can read site update announcement" ON "public"."site_update_announcements" FOR SELECT TO "authenticated", "anon" USING (true);
CREATE POLICY "authenticated users can create battle ability notifications" ON "public"."battle_ability_notifications" FOR INSERT TO "authenticated" WITH CHECK ((("auth"."uid"() IS NOT NULL) AND ("created_by" = "auth"."uid"())));
CREATE POLICY "authenticated users can delete battle player states" ON "public"."battle_player_states" FOR DELETE TO "authenticated" USING (("auth"."uid"() IS NOT NULL));
CREATE POLICY "authenticated users can delete battle rooms" ON "public"."battle_rooms" FOR DELETE TO "authenticated" USING (("auth"."uid"() IS NOT NULL));
CREATE POLICY "authenticated users can delete battle states" ON "public"."battle_states" FOR DELETE TO "authenticated" USING (true);
CREATE POLICY "authenticated users can delete card abilities" ON "public"."card_abilities" FOR DELETE TO "authenticated" USING (true);
CREATE POLICY "authenticated users can insert abilities" ON "public"."abilities" FOR INSERT TO "authenticated" WITH CHECK (true);
CREATE POLICY "authenticated users can insert battle player states" ON "public"."battle_player_states" FOR INSERT TO "authenticated" WITH CHECK ((("auth"."uid"() IS NOT NULL) AND ("updated_by" = "auth"."uid"())));
CREATE POLICY "authenticated users can insert battle states" ON "public"."battle_states" FOR INSERT TO "authenticated" WITH CHECK (true);
CREATE POLICY "authenticated users can insert card abilities" ON "public"."card_abilities" FOR INSERT TO "authenticated" WITH CHECK (true);
CREATE POLICY "authenticated users can insert cards" ON "public"."cards" FOR INSERT TO "authenticated" WITH CHECK (true);
CREATE POLICY "authenticated users can insert flags" ON "public"."flags" FOR INSERT TO "authenticated" WITH CHECK (true);
CREATE POLICY "authenticated users can insert own card import logs" ON "public"."card_import_logs" FOR INSERT TO "authenticated" WITH CHECK (("auth"."uid"() = "user_id"));
CREATE POLICY "authenticated users can read active battle supplies" ON "public"."battle_supplies" FOR SELECT TO "authenticated" USING (("is_active" = true));
CREATE POLICY "authenticated users can read battle ability notifications" ON "public"."battle_ability_notifications" FOR SELECT TO "authenticated" USING (true);
CREATE POLICY "authenticated users can read battle player states" ON "public"."battle_player_states" FOR SELECT TO "authenticated" USING (true);
CREATE POLICY "authenticated users can read battle rooms" ON "public"."battle_rooms" FOR SELECT TO "authenticated" USING (true);
CREATE POLICY "authenticated users can read battle states" ON "public"."battle_states" FOR SELECT TO "authenticated" USING (true);
CREATE POLICY "authenticated users can read battle supply settings" ON "public"."battle_supply_settings" FOR SELECT TO "authenticated" USING (true);
CREATE POLICY "authenticated users can read card import logs" ON "public"."card_import_logs" FOR SELECT TO "authenticated" USING (true);
CREATE POLICY "authenticated users can read card products" ON "public"."card_products" FOR SELECT TO "authenticated" USING (true);
CREATE POLICY "authenticated users can read profiles" ON "public"."profiles" FOR SELECT TO "authenticated" USING (true);
CREATE POLICY "authenticated users can read public and default decks" ON "public"."decks" FOR SELECT TO "authenticated" USING (("deck_visibility" = ANY (ARRAY['public'::"text", 'default'::"text"])));
CREATE POLICY "authenticated users can read site supply settings" ON "public"."site_supply_settings" FOR SELECT TO "authenticated" USING (true);
CREATE POLICY "authenticated users can update abilities" ON "public"."abilities" FOR UPDATE TO "authenticated" USING (true) WITH CHECK (true);
CREATE POLICY "authenticated users can update battle ability notifications" ON "public"."battle_ability_notifications" FOR UPDATE TO "authenticated" USING (("auth"."uid"() IS NOT NULL)) WITH CHECK (("auth"."uid"() IS NOT NULL));
CREATE POLICY "authenticated users can update battle rooms" ON "public"."battle_rooms" FOR UPDATE TO "authenticated" USING (("auth"."uid"() IS NOT NULL)) WITH CHECK (("auth"."uid"() IS NOT NULL));
CREATE POLICY "authenticated users can update battle states" ON "public"."battle_states" FOR UPDATE TO "authenticated" USING (true) WITH CHECK (true);
CREATE POLICY "authenticated users can update cards" ON "public"."cards" FOR UPDATE TO "authenticated" USING (true) WITH CHECK (true);
CREATE POLICY "authenticated users can update flags" ON "public"."flags" FOR UPDATE TO "authenticated" USING (true) WITH CHECK (true);
CREATE POLICY "authenticated users can update own keyed battle player states" ON "public"."battle_player_states" FOR UPDATE TO "authenticated" USING (("auth"."uid"() IS NOT NULL)) WITH CHECK ((("auth"."uid"() IS NOT NULL) AND ("updated_by" = "auth"."uid"())));
ALTER TABLE "public"."baddie_phyto_user_settings" ENABLE ROW LEVEL SECURITY;
CREATE POLICY "baddie_phyto_user_settings_insert_own" ON "public"."baddie_phyto_user_settings" FOR INSERT TO "authenticated" WITH CHECK (("auth"."uid"() = "user_id"));
CREATE POLICY "baddie_phyto_user_settings_select_own" ON "public"."baddie_phyto_user_settings" FOR SELECT TO "authenticated" USING (("auth"."uid"() = "user_id"));
CREATE POLICY "baddie_phyto_user_settings_update_own" ON "public"."baddie_phyto_user_settings" FOR UPDATE TO "authenticated" USING (("auth"."uid"() = "user_id")) WITH CHECK (("auth"."uid"() = "user_id"));
ALTER TABLE "public"."battle_ability_notifications" ENABLE ROW LEVEL SECURITY;
ALTER TABLE "public"."battle_player_states" ENABLE ROW LEVEL SECURITY;
ALTER TABLE "public"."battle_rooms" ENABLE ROW LEVEL SECURITY;
ALTER TABLE "public"."battle_states" ENABLE ROW LEVEL SECURITY;
ALTER TABLE "public"."battle_supplies" ENABLE ROW LEVEL SECURITY;
ALTER TABLE "public"."battle_supply_settings" ENABLE ROW LEVEL SECURITY;
CREATE POLICY "card abilities are readable by everyone" ON "public"."card_abilities" FOR SELECT USING (true);
CREATE POLICY "card images are readable by everyone" ON "public"."card_images" FOR SELECT TO "authenticated", "anon" USING (true);
ALTER TABLE "public"."card_abilities" ENABLE ROW LEVEL SECURITY;
ALTER TABLE "public"."card_images" ENABLE ROW LEVEL SECURITY;
ALTER TABLE "public"."card_import_logs" ENABLE ROW LEVEL SECURITY;
ALTER TABLE "public"."card_printings" ENABLE ROW LEVEL SECURITY;
CREATE POLICY "card_printings_delete_policy" ON "public"."card_printings" FOR DELETE TO "authenticated" USING (("auth"."uid"() IS NOT NULL));
CREATE POLICY "card_printings_insert_policy" ON "public"."card_printings" FOR INSERT TO "authenticated" WITH CHECK (("auth"."uid"() IS NOT NULL));
CREATE POLICY "card_printings_select_policy" ON "public"."card_printings" FOR SELECT TO "authenticated", "anon" USING (true);
CREATE POLICY "card_printings_update_policy" ON "public"."card_printings" FOR UPDATE TO "authenticated" USING (("auth"."uid"() IS NOT NULL)) WITH CHECK (("auth"."uid"() IS NOT NULL));
ALTER TABLE "public"."card_products" ENABLE ROW LEVEL SECURITY;
ALTER TABLE "public"."card_sets" ENABLE ROW LEVEL SECURITY;
CREATE POLICY "card_sets_delete_policy" ON "public"."card_sets" FOR DELETE TO "authenticated" USING (("auth"."uid"() IS NOT NULL));
CREATE POLICY "card_sets_insert_policy" ON "public"."card_sets" FOR INSERT TO "authenticated" WITH CHECK (("auth"."uid"() IS NOT NULL));
CREATE POLICY "card_sets_select_policy" ON "public"."card_sets" FOR SELECT TO "authenticated", "anon" USING (true);
CREATE POLICY "card_sets_update_policy" ON "public"."card_sets" FOR UPDATE TO "authenticated" USING (("auth"."uid"() IS NOT NULL)) WITH CHECK (("auth"."uid"() IS NOT NULL));
ALTER TABLE "public"."cards" ENABLE ROW LEVEL SECURITY;
CREATE POLICY "cards are readable by everyone" ON "public"."cards" FOR SELECT USING (true);
ALTER TABLE "public"."deck_cards" ENABLE ROW LEVEL SECURITY;
ALTER TABLE "public"."decks" ENABLE ROW LEVEL SECURITY;
ALTER TABLE "public"."flags" ENABLE ROW LEVEL SECURITY;
CREATE POLICY "flags are readable by everyone" ON "public"."flags" FOR SELECT USING (true);
ALTER TABLE "public"."profiles" ENABLE ROW LEVEL SECURITY;
ALTER TABLE "public"."site_supply_settings" ENABLE ROW LEVEL SECURITY;
ALTER TABLE "public"."site_update_announcements" ENABLE ROW LEVEL SECURITY;
CREATE POLICY "users can delete cards from own decks" ON "public"."deck_cards" FOR DELETE TO "authenticated" USING ((EXISTS ( SELECT 1
   FROM "public"."decks"
  WHERE (("decks"."id" = "deck_cards"."deck_id") AND ("decks"."owner_id" = "auth"."uid"())))));
CREATE POLICY "users can delete own battle supplies" ON "public"."battle_supplies" FOR DELETE TO "authenticated" USING (("auth"."uid"() = "owner_id"));
CREATE POLICY "users can delete own card images" ON "public"."card_images" FOR DELETE TO "authenticated" USING (("owner_id" = ( SELECT "auth"."uid"() AS "uid")));
CREATE POLICY "users can delete own decks" ON "public"."decks" FOR DELETE TO "authenticated" USING (("owner_id" = "auth"."uid"()));
CREATE POLICY "users can insert cards into own decks" ON "public"."deck_cards" FOR INSERT TO "authenticated" WITH CHECK ((EXISTS ( SELECT 1
   FROM "public"."decks"
  WHERE (("decks"."id" = "deck_cards"."deck_id") AND ("decks"."owner_id" = "auth"."uid"())))));
CREATE POLICY "users can insert own battle supplies" ON "public"."battle_supplies" FOR INSERT TO "authenticated" WITH CHECK (("auth"."uid"() = "owner_id"));
CREATE POLICY "users can insert own battle supply settings" ON "public"."battle_supply_settings" FOR INSERT TO "authenticated" WITH CHECK (("auth"."uid"() = "user_id"));
CREATE POLICY "users can insert own card images" ON "public"."card_images" FOR INSERT TO "authenticated" WITH CHECK ((("owner_id" = ( SELECT "auth"."uid"() AS "uid")) AND ("split_part"("image_path", '/'::"text", 1) = (( SELECT "auth"."uid"() AS "uid"))::"text") AND (("thumbnail_path" IS NULL) OR ("split_part"("thumbnail_path", '/'::"text", 1) = (( SELECT "auth"."uid"() AS "uid"))::"text"))));
CREATE POLICY "users can insert own decks" ON "public"."decks" FOR INSERT TO "authenticated" WITH CHECK (("owner_id" = "auth"."uid"()));
CREATE POLICY "users can insert own profile" ON "public"."profiles" FOR INSERT TO "authenticated" WITH CHECK (("id" = "auth"."uid"()));
CREATE POLICY "users can read accessible deck cards" ON "public"."deck_cards" FOR SELECT TO "authenticated" USING ((EXISTS ( SELECT 1
   FROM "public"."decks"
  WHERE (("decks"."id" = "deck_cards"."deck_id") AND (("decks"."owner_id" = ( SELECT "auth"."uid"() AS "uid")) OR ("decks"."deck_visibility" = ANY (ARRAY['public'::"text", 'default'::"text"])))))));
CREATE POLICY "users can read cards in accessible decks" ON "public"."deck_cards" FOR SELECT USING ((EXISTS ( SELECT 1
   FROM "public"."decks"
  WHERE (("decks"."id" = "deck_cards"."deck_id") AND (("decks"."owner_id" = "auth"."uid"()) OR ("decks"."is_shared" = true))))));
CREATE POLICY "users can read own or shared decks" ON "public"."decks" FOR SELECT USING ((("owner_id" = "auth"."uid"()) OR ("is_shared" = true)));
CREATE POLICY "users can update cards in own decks" ON "public"."deck_cards" FOR UPDATE TO "authenticated" USING ((EXISTS ( SELECT 1
   FROM "public"."decks"
  WHERE (("decks"."id" = "deck_cards"."deck_id") AND ("decks"."owner_id" = "auth"."uid"()))))) WITH CHECK ((EXISTS ( SELECT 1
   FROM "public"."decks"
  WHERE (("decks"."id" = "deck_cards"."deck_id") AND ("decks"."owner_id" = "auth"."uid"())))));
CREATE POLICY "users can update own battle supplies" ON "public"."battle_supplies" FOR UPDATE TO "authenticated" USING (("auth"."uid"() = "owner_id")) WITH CHECK (("auth"."uid"() = "owner_id"));
CREATE POLICY "users can update own battle supply settings" ON "public"."battle_supply_settings" FOR UPDATE TO "authenticated" USING (("auth"."uid"() = "user_id")) WITH CHECK (("auth"."uid"() = "user_id"));
CREATE POLICY "users can update own card images" ON "public"."card_images" FOR UPDATE TO "authenticated" USING (("owner_id" = ( SELECT "auth"."uid"() AS "uid"))) WITH CHECK ((("owner_id" = ( SELECT "auth"."uid"() AS "uid")) AND ("split_part"("image_path", '/'::"text", 1) = (( SELECT "auth"."uid"() AS "uid"))::"text") AND (("thumbnail_path" IS NULL) OR ("split_part"("thumbnail_path", '/'::"text", 1) = (( SELECT "auth"."uid"() AS "uid"))::"text"))));
CREATE POLICY "users can update own decks" ON "public"."decks" FOR UPDATE TO "authenticated" USING (("owner_id" = "auth"."uid"())) WITH CHECK (("owner_id" = "auth"."uid"()));
CREATE POLICY "users can update own profile" ON "public"."profiles" FOR UPDATE TO "authenticated" USING (("id" = "auth"."uid"())) WITH CHECK (("id" = "auth"."uid"()));
ALTER PUBLICATION "supabase_realtime" ADD TABLE ONLY "public"."battle_ability_notifications";
ALTER PUBLICATION "supabase_realtime" ADD TABLE ONLY "public"."battle_player_states";
SET SESSION AUTHORIZATION "postgres";
RESET SESSION AUTHORIZATION;
GRANT USAGE ON SCHEMA "public" TO "postgres";
GRANT USAGE ON SCHEMA "public" TO "anon";
GRANT USAGE ON SCHEMA "public" TO "authenticated";
GRANT USAGE ON SCHEMA "public" TO "service_role";
REVOKE ALL ON FUNCTION "public"."cleanup_expired_battle_rooms"() FROM PUBLIC;
GRANT ALL ON FUNCTION "public"."cleanup_expired_battle_rooms"() TO "anon";
GRANT ALL ON FUNCTION "public"."cleanup_expired_battle_rooms"() TO "authenticated";
GRANT ALL ON FUNCTION "public"."cleanup_expired_battle_rooms"() TO "service_role";
REVOKE ALL ON FUNCTION "public"."create_card_import_log"("p_file_name" "text", "p_set_code" "text", "p_csv_version" "text", "p_total_row_count" integer, "p_excluded_duplicate_count" integer, "p_new_card_count" integer, "p_reused_card_count" integer, "p_printing_added_count" integer, "p_duplicate_skipped_count" integer, "p_ability_linked_count" integer, "p_status" "text", "p_error_message" "text") FROM PUBLIC;
GRANT ALL ON FUNCTION "public"."create_card_import_log"("p_file_name" "text", "p_set_code" "text", "p_csv_version" "text", "p_total_row_count" integer, "p_excluded_duplicate_count" integer, "p_new_card_count" integer, "p_reused_card_count" integer, "p_printing_added_count" integer, "p_duplicate_skipped_count" integer, "p_ability_linked_count" integer, "p_status" "text", "p_error_message" "text") TO "anon";
GRANT ALL ON FUNCTION "public"."create_card_import_log"("p_file_name" "text", "p_set_code" "text", "p_csv_version" "text", "p_total_row_count" integer, "p_excluded_duplicate_count" integer, "p_new_card_count" integer, "p_reused_card_count" integer, "p_printing_added_count" integer, "p_duplicate_skipped_count" integer, "p_ability_linked_count" integer, "p_status" "text", "p_error_message" "text") TO "authenticated";
GRANT ALL ON FUNCTION "public"."create_card_import_log"("p_file_name" "text", "p_set_code" "text", "p_csv_version" "text", "p_total_row_count" integer, "p_excluded_duplicate_count" integer, "p_new_card_count" integer, "p_reused_card_count" integer, "p_printing_added_count" integer, "p_duplicate_skipped_count" integer, "p_ability_linked_count" integer, "p_status" "text", "p_error_message" "text") TO "service_role";
REVOKE ALL ON FUNCTION "public"."create_deck"("p_name" "text", "p_flag_id" "uuid", "p_buddy_card_id" "uuid") FROM PUBLIC;
GRANT ALL ON FUNCTION "public"."create_deck"("p_name" "text", "p_flag_id" "uuid", "p_buddy_card_id" "uuid") TO "anon";
GRANT ALL ON FUNCTION "public"."create_deck"("p_name" "text", "p_flag_id" "uuid", "p_buddy_card_id" "uuid") TO "authenticated";
GRANT ALL ON FUNCTION "public"."create_deck"("p_name" "text", "p_flag_id" "uuid", "p_buddy_card_id" "uuid") TO "service_role";
REVOKE ALL ON FUNCTION "public"."create_draft_deck"("p_name" "text", "p_deck_visibility" "text") FROM PUBLIC;
GRANT ALL ON FUNCTION "public"."create_draft_deck"("p_name" "text", "p_deck_visibility" "text") TO "anon";
GRANT ALL ON FUNCTION "public"."create_draft_deck"("p_name" "text", "p_deck_visibility" "text") TO "authenticated";
GRANT ALL ON FUNCTION "public"."create_draft_deck"("p_name" "text", "p_deck_visibility" "text") TO "service_role";
REVOKE ALL ON FUNCTION "public"."import_baddie_phyto_card_csv"("p_set_code" "text", "p_set_name" "text", "p_rows" "jsonb") FROM PUBLIC;
GRANT ALL ON FUNCTION "public"."import_baddie_phyto_card_csv"("p_set_code" "text", "p_set_name" "text", "p_rows" "jsonb") TO "anon";
GRANT ALL ON FUNCTION "public"."import_baddie_phyto_card_csv"("p_set_code" "text", "p_set_name" "text", "p_rows" "jsonb") TO "authenticated";
GRANT ALL ON FUNCTION "public"."import_baddie_phyto_card_csv"("p_set_code" "text", "p_set_name" "text", "p_rows" "jsonb") TO "service_role";
GRANT ALL ON FUNCTION "public"."infer_baddie_phyto_era_key"("p_set_code" "text") TO "anon";
GRANT ALL ON FUNCTION "public"."infer_baddie_phyto_era_key"("p_set_code" "text") TO "authenticated";
GRANT ALL ON FUNCTION "public"."infer_baddie_phyto_era_key"("p_set_code" "text") TO "service_role";
REVOKE ALL ON FUNCTION "public"."is_admin"() FROM PUBLIC;
GRANT ALL ON FUNCTION "public"."is_admin"() TO "anon";
GRANT ALL ON FUNCTION "public"."is_admin"() TO "authenticated";
GRANT ALL ON FUNCTION "public"."is_admin"() TO "service_role";
REVOKE ALL ON FUNCTION "public"."leave_battle_room"("p_room_id" "text", "p_seat_key" "text") FROM PUBLIC;
GRANT ALL ON FUNCTION "public"."leave_battle_room"("p_room_id" "text", "p_seat_key" "text") TO "anon";
GRANT ALL ON FUNCTION "public"."leave_battle_room"("p_room_id" "text", "p_seat_key" "text") TO "authenticated";
GRANT ALL ON FUNCTION "public"."leave_battle_room"("p_room_id" "text", "p_seat_key" "text") TO "service_role";
REVOKE ALL ON FUNCTION "public"."list_deck_card_search_worlds"() FROM PUBLIC;
GRANT ALL ON FUNCTION "public"."list_deck_card_search_worlds"() TO "anon";
GRANT ALL ON FUNCTION "public"."list_deck_card_search_worlds"() TO "authenticated";
GRANT ALL ON FUNCTION "public"."list_deck_card_search_worlds"() TO "service_role";
REVOKE ALL ON FUNCTION "public"."list_deck_section_page"("p_section" "text", "p_era_key" "text", "p_flag_id" "uuid", "p_page" integer, "p_page_size" integer) FROM PUBLIC;
GRANT ALL ON FUNCTION "public"."list_deck_section_page"("p_section" "text", "p_era_key" "text", "p_flag_id" "uuid", "p_page" integer, "p_page_size" integer) TO "anon";
GRANT ALL ON FUNCTION "public"."list_deck_section_page"("p_section" "text", "p_era_key" "text", "p_flag_id" "uuid", "p_page" integer, "p_page_size" integer) TO "authenticated";
GRANT ALL ON FUNCTION "public"."list_deck_section_page"("p_section" "text", "p_era_key" "text", "p_flag_id" "uuid", "p_page" integer, "p_page_size" integer) TO "service_role";
REVOKE ALL ON FUNCTION "public"."list_deck_sections_page"("p_era_key" "text", "p_flag_id" "uuid", "p_own_page" integer, "p_public_page" integer, "p_default_page" integer, "p_page_size" integer) FROM PUBLIC;
GRANT ALL ON FUNCTION "public"."list_deck_sections_page"("p_era_key" "text", "p_flag_id" "uuid", "p_own_page" integer, "p_public_page" integer, "p_default_page" integer, "p_page_size" integer) TO "anon";
GRANT ALL ON FUNCTION "public"."list_deck_sections_page"("p_era_key" "text", "p_flag_id" "uuid", "p_own_page" integer, "p_public_page" integer, "p_default_page" integer, "p_page_size" integer) TO "authenticated";
GRANT ALL ON FUNCTION "public"."list_deck_sections_page"("p_era_key" "text", "p_flag_id" "uuid", "p_own_page" integer, "p_public_page" integer, "p_default_page" integer, "p_page_size" integer) TO "service_role";
GRANT ALL ON FUNCTION "public"."list_decks_with_unavailable_cards"() TO "anon";
GRANT ALL ON FUNCTION "public"."list_decks_with_unavailable_cards"() TO "authenticated";
GRANT ALL ON FUNCTION "public"."list_decks_with_unavailable_cards"() TO "service_role";
GRANT ALL ON FUNCTION "public"."normalize_card_set_name"("raw_name" "text") TO "anon";
GRANT ALL ON FUNCTION "public"."normalize_card_set_name"("raw_name" "text") TO "authenticated";
GRANT ALL ON FUNCTION "public"."normalize_card_set_name"("raw_name" "text") TO "service_role";
GRANT ALL ON FUNCTION "public"."normalize_card_set_name_on_write"() TO "anon";
GRANT ALL ON FUNCTION "public"."normalize_card_set_name_on_write"() TO "authenticated";
GRANT ALL ON FUNCTION "public"."normalize_card_set_name_on_write"() TO "service_role";
REVOKE ALL ON FUNCTION "public"."normalize_deck_search_world"("p_world" "text") FROM PUBLIC;
GRANT ALL ON FUNCTION "public"."normalize_deck_search_world"("p_world" "text") TO "anon";
GRANT ALL ON FUNCTION "public"."normalize_deck_search_world"("p_world" "text") TO "authenticated";
GRANT ALL ON FUNCTION "public"."normalize_deck_search_world"("p_world" "text") TO "service_role";
GRANT ALL ON FUNCTION "public"."prepare_card_set"() TO "anon";
GRANT ALL ON FUNCTION "public"."prepare_card_set"() TO "authenticated";
GRANT ALL ON FUNCTION "public"."prepare_card_set"() TO "service_role";
REVOKE ALL ON FUNCTION "public"."preview_baddie_phyto_card_csv"("p_set_code" "text", "p_set_name" "text", "p_rows" "jsonb") FROM PUBLIC;
GRANT ALL ON FUNCTION "public"."preview_baddie_phyto_card_csv"("p_set_code" "text", "p_set_name" "text", "p_rows" "jsonb") TO "anon";
GRANT ALL ON FUNCTION "public"."preview_baddie_phyto_card_csv"("p_set_code" "text", "p_set_name" "text", "p_rows" "jsonb") TO "authenticated";
GRANT ALL ON FUNCTION "public"."preview_baddie_phyto_card_csv"("p_set_code" "text", "p_set_name" "text", "p_rows" "jsonb") TO "service_role";
REVOKE ALL ON FUNCTION "public"."save_battle_player_state"("p_room_id" "text", "p_seat_key" "text", "p_state" "jsonb", "p_expected_version" integer) FROM PUBLIC;
GRANT ALL ON FUNCTION "public"."save_battle_player_state"("p_room_id" "text", "p_seat_key" "text", "p_state" "jsonb", "p_expected_version" integer) TO "anon";
GRANT ALL ON FUNCTION "public"."save_battle_player_state"("p_room_id" "text", "p_seat_key" "text", "p_state" "jsonb", "p_expected_version" integer) TO "authenticated";
GRANT ALL ON FUNCTION "public"."save_battle_player_state"("p_room_id" "text", "p_seat_key" "text", "p_state" "jsonb", "p_expected_version" integer) TO "service_role";
REVOKE ALL ON FUNCTION "public"."save_battle_player_state_compact"("p_room_id" "text", "p_seat_key" "text", "p_state" "jsonb", "p_expected_version" integer) FROM PUBLIC;
GRANT ALL ON FUNCTION "public"."save_battle_player_state_compact"("p_room_id" "text", "p_seat_key" "text", "p_state" "jsonb", "p_expected_version" integer) TO "anon";
GRANT ALL ON FUNCTION "public"."save_battle_player_state_compact"("p_room_id" "text", "p_seat_key" "text", "p_state" "jsonb", "p_expected_version" integer) TO "authenticated";
GRANT ALL ON FUNCTION "public"."save_battle_player_state_compact"("p_room_id" "text", "p_seat_key" "text", "p_state" "jsonb", "p_expected_version" integer) TO "service_role";
GRANT ALL ON TABLE "public"."cards" TO "anon";
GRANT ALL ON TABLE "public"."cards" TO "authenticated";
GRANT ALL ON TABLE "public"."cards" TO "service_role";
REVOKE ALL ON FUNCTION "public"."search_cards"("keyword" "text") FROM PUBLIC;
GRANT ALL ON FUNCTION "public"."search_cards"("keyword" "text") TO "anon";
GRANT ALL ON FUNCTION "public"."search_cards"("keyword" "text") TO "authenticated";
GRANT ALL ON FUNCTION "public"."search_cards"("keyword" "text") TO "service_role";
REVOKE ALL ON FUNCTION "public"."search_deck_cards"("p_name" "text", "p_card_text" "text", "p_worlds" "text"[], "p_card_types" "text"[], "p_race_keywords" "text"[], "p_eras" "text"[], "p_set_ids" "uuid"[], "p_original_mode" "text", "p_attributes" "text"[], "p_preferred_worlds" "text"[], "p_excluded_card_id" "uuid", "p_page_size" integer, "p_page_offset" integer) FROM PUBLIC;
GRANT ALL ON FUNCTION "public"."search_deck_cards"("p_name" "text", "p_card_text" "text", "p_worlds" "text"[], "p_card_types" "text"[], "p_race_keywords" "text"[], "p_eras" "text"[], "p_set_ids" "uuid"[], "p_original_mode" "text", "p_attributes" "text"[], "p_preferred_worlds" "text"[], "p_excluded_card_id" "uuid", "p_page_size" integer, "p_page_offset" integer) TO "anon";
GRANT ALL ON FUNCTION "public"."search_deck_cards"("p_name" "text", "p_card_text" "text", "p_worlds" "text"[], "p_card_types" "text"[], "p_race_keywords" "text"[], "p_eras" "text"[], "p_set_ids" "uuid"[], "p_original_mode" "text", "p_attributes" "text"[], "p_preferred_worlds" "text"[], "p_excluded_card_id" "uuid", "p_page_size" integer, "p_page_offset" integer) TO "authenticated";
GRANT ALL ON FUNCTION "public"."search_deck_cards"("p_name" "text", "p_card_text" "text", "p_worlds" "text"[], "p_card_types" "text"[], "p_race_keywords" "text"[], "p_eras" "text"[], "p_set_ids" "uuid"[], "p_original_mode" "text", "p_attributes" "text"[], "p_preferred_worlds" "text"[], "p_excluded_card_id" "uuid", "p_page_size" integer, "p_page_offset" integer) TO "service_role";
GRANT ALL ON FUNCTION "public"."set_baddie_phyto_user_settings_updated_at"() TO "anon";
GRANT ALL ON FUNCTION "public"."set_baddie_phyto_user_settings_updated_at"() TO "authenticated";
GRANT ALL ON FUNCTION "public"."set_baddie_phyto_user_settings_updated_at"() TO "service_role";
GRANT ALL ON FUNCTION "public"."set_battle_ability_notifications_updated_at"() TO "anon";
GRANT ALL ON FUNCTION "public"."set_battle_ability_notifications_updated_at"() TO "authenticated";
GRANT ALL ON FUNCTION "public"."set_battle_ability_notifications_updated_at"() TO "service_role";
GRANT ALL ON FUNCTION "public"."set_battle_player_states_updated_at"() TO "anon";
GRANT ALL ON FUNCTION "public"."set_battle_player_states_updated_at"() TO "authenticated";
GRANT ALL ON FUNCTION "public"."set_battle_player_states_updated_at"() TO "service_role";
GRANT ALL ON FUNCTION "public"."set_battle_rooms_updated_at"() TO "anon";
GRANT ALL ON FUNCTION "public"."set_battle_rooms_updated_at"() TO "authenticated";
GRANT ALL ON FUNCTION "public"."set_battle_rooms_updated_at"() TO "service_role";
GRANT ALL ON FUNCTION "public"."set_battle_states_updated_at"() TO "anon";
GRANT ALL ON FUNCTION "public"."set_battle_states_updated_at"() TO "authenticated";
GRANT ALL ON FUNCTION "public"."set_battle_states_updated_at"() TO "service_role";
GRANT ALL ON FUNCTION "public"."set_battle_supplies_updated_at"() TO "anon";
GRANT ALL ON FUNCTION "public"."set_battle_supplies_updated_at"() TO "authenticated";
GRANT ALL ON FUNCTION "public"."set_battle_supplies_updated_at"() TO "service_role";
GRANT ALL ON FUNCTION "public"."set_battle_supply_settings_updated_at"() TO "anon";
GRANT ALL ON FUNCTION "public"."set_battle_supply_settings_updated_at"() TO "authenticated";
GRANT ALL ON FUNCTION "public"."set_battle_supply_settings_updated_at"() TO "service_role";
REVOKE ALL ON FUNCTION "public"."set_deck_card"("p_deck_id" "uuid", "p_card_id" "uuid", "p_quantity" integer, "p_sort_order" integer, "p_selected_image_id" "uuid") FROM PUBLIC;
GRANT ALL ON FUNCTION "public"."set_deck_card"("p_deck_id" "uuid", "p_card_id" "uuid", "p_quantity" integer, "p_sort_order" integer, "p_selected_image_id" "uuid") TO "anon";
GRANT ALL ON FUNCTION "public"."set_deck_card"("p_deck_id" "uuid", "p_card_id" "uuid", "p_quantity" integer, "p_sort_order" integer, "p_selected_image_id" "uuid") TO "authenticated";
GRANT ALL ON FUNCTION "public"."set_deck_card"("p_deck_id" "uuid", "p_card_id" "uuid", "p_quantity" integer, "p_sort_order" integer, "p_selected_image_id" "uuid") TO "service_role";
GRANT ALL ON FUNCTION "public"."set_profiles_updated_at"() TO "anon";
GRANT ALL ON FUNCTION "public"."set_profiles_updated_at"() TO "authenticated";
GRANT ALL ON FUNCTION "public"."set_profiles_updated_at"() TO "service_role";
GRANT ALL ON FUNCTION "public"."set_updated_at"() TO "anon";
GRANT ALL ON FUNCTION "public"."set_updated_at"() TO "authenticated";
GRANT ALL ON FUNCTION "public"."set_updated_at"() TO "service_role";
GRANT ALL ON FUNCTION "public"."validate_battle_supply_settings_owner"() TO "anon";
GRANT ALL ON FUNCTION "public"."validate_battle_supply_settings_owner"() TO "authenticated";
GRANT ALL ON FUNCTION "public"."validate_battle_supply_settings_owner"() TO "service_role";
GRANT ALL ON FUNCTION "public"."validate_deck_card_selected_image"() TO "anon";
GRANT ALL ON FUNCTION "public"."validate_deck_card_selected_image"() TO "authenticated";
GRANT ALL ON FUNCTION "public"."validate_deck_card_selected_image"() TO "service_role";
GRANT ALL ON FUNCTION "public"."validate_deck_selected_buddy_image"() TO "anon";
GRANT ALL ON FUNCTION "public"."validate_deck_selected_buddy_image"() TO "authenticated";
GRANT ALL ON FUNCTION "public"."validate_deck_selected_buddy_image"() TO "service_role";
GRANT ALL ON FUNCTION "public"."validate_deck_selected_flag_image"() TO "anon";
GRANT ALL ON FUNCTION "public"."validate_deck_selected_flag_image"() TO "authenticated";
GRANT ALL ON FUNCTION "public"."validate_deck_selected_flag_image"() TO "service_role";
GRANT ALL ON FUNCTION "public"."validate_deck_supply_settings_owner"() TO "anon";
GRANT ALL ON FUNCTION "public"."validate_deck_supply_settings_owner"() TO "authenticated";
GRANT ALL ON FUNCTION "public"."validate_deck_supply_settings_owner"() TO "service_role";
GRANT ALL ON FUNCTION "public"."validate_flag_card"() TO "anon";
GRANT ALL ON FUNCTION "public"."validate_flag_card"() TO "authenticated";
GRANT ALL ON FUNCTION "public"."validate_flag_card"() TO "service_role";
SET SESSION AUTHORIZATION "postgres";
RESET SESSION AUTHORIZATION;
SET SESSION AUTHORIZATION "postgres";
RESET SESSION AUTHORIZATION;
GRANT ALL ON TABLE "public"."abilities" TO "anon";
GRANT ALL ON TABLE "public"."abilities" TO "authenticated";
GRANT ALL ON TABLE "public"."abilities" TO "service_role";
GRANT ALL ON TABLE "public"."baddie_phyto_user_settings" TO "anon";
GRANT ALL ON TABLE "public"."baddie_phyto_user_settings" TO "authenticated";
GRANT ALL ON TABLE "public"."baddie_phyto_user_settings" TO "service_role";
GRANT ALL ON TABLE "public"."battle_ability_notifications" TO "anon";
GRANT ALL ON TABLE "public"."battle_ability_notifications" TO "authenticated";
GRANT ALL ON TABLE "public"."battle_ability_notifications" TO "service_role";
GRANT ALL ON TABLE "public"."battle_player_states" TO "anon";
GRANT ALL ON TABLE "public"."battle_player_states" TO "authenticated";
GRANT ALL ON TABLE "public"."battle_player_states" TO "service_role";
GRANT ALL ON TABLE "public"."battle_rooms" TO "anon";
GRANT SELECT,REFERENCES,DELETE,TRIGGER,TRUNCATE,MAINTAIN,UPDATE ON TABLE "public"."battle_rooms" TO "authenticated";
GRANT ALL ON TABLE "public"."battle_rooms" TO "service_role";
GRANT ALL ON TABLE "public"."battle_states" TO "anon";
GRANT ALL ON TABLE "public"."battle_states" TO "authenticated";
GRANT ALL ON TABLE "public"."battle_states" TO "service_role";
GRANT ALL ON TABLE "public"."battle_supplies" TO "anon";
GRANT ALL ON TABLE "public"."battle_supplies" TO "authenticated";
GRANT ALL ON TABLE "public"."battle_supplies" TO "service_role";
GRANT ALL ON TABLE "public"."battle_supply_settings" TO "anon";
GRANT ALL ON TABLE "public"."battle_supply_settings" TO "authenticated";
GRANT ALL ON TABLE "public"."battle_supply_settings" TO "service_role";
GRANT ALL ON TABLE "public"."card_abilities" TO "anon";
GRANT ALL ON TABLE "public"."card_abilities" TO "authenticated";
GRANT ALL ON TABLE "public"."card_abilities" TO "service_role";
GRANT ALL ON TABLE "public"."card_images" TO "anon";
GRANT ALL ON TABLE "public"."card_images" TO "authenticated";
GRANT ALL ON TABLE "public"."card_images" TO "service_role";
GRANT ALL ON TABLE "public"."card_import_logs" TO "anon";
GRANT ALL ON TABLE "public"."card_import_logs" TO "authenticated";
GRANT ALL ON TABLE "public"."card_import_logs" TO "service_role";
GRANT ALL ON TABLE "public"."card_printings" TO "anon";
GRANT ALL ON TABLE "public"."card_printings" TO "authenticated";
GRANT ALL ON TABLE "public"."card_printings" TO "service_role";
GRANT ALL ON TABLE "public"."card_products" TO "anon";
GRANT ALL ON TABLE "public"."card_products" TO "authenticated";
GRANT ALL ON TABLE "public"."card_products" TO "service_role";
GRANT ALL ON TABLE "public"."card_sets" TO "anon";
GRANT ALL ON TABLE "public"."card_sets" TO "authenticated";
GRANT ALL ON TABLE "public"."card_sets" TO "service_role";
GRANT ALL ON TABLE "public"."card_view" TO "anon";
GRANT ALL ON TABLE "public"."card_view" TO "authenticated";
GRANT ALL ON TABLE "public"."card_view" TO "service_role";
GRANT ALL ON TABLE "public"."deck_cards" TO "anon";
GRANT ALL ON TABLE "public"."deck_cards" TO "authenticated";
GRANT ALL ON TABLE "public"."deck_cards" TO "service_role";
GRANT ALL ON TABLE "public"."decks" TO "anon";
GRANT ALL ON TABLE "public"."decks" TO "authenticated";
GRANT ALL ON TABLE "public"."decks" TO "service_role";
GRANT ALL ON TABLE "public"."flags" TO "anon";
GRANT ALL ON TABLE "public"."flags" TO "authenticated";
GRANT ALL ON TABLE "public"."flags" TO "service_role";
GRANT ALL ON TABLE "public"."profiles" TO "anon";
GRANT ALL ON TABLE "public"."profiles" TO "authenticated";
GRANT ALL ON TABLE "public"."profiles" TO "service_role";
GRANT ALL ON TABLE "public"."site_supply_settings" TO "anon";
GRANT ALL ON TABLE "public"."site_supply_settings" TO "authenticated";
GRANT ALL ON TABLE "public"."site_supply_settings" TO "service_role";
GRANT ALL ON TABLE "public"."site_update_announcements" TO "anon";
GRANT ALL ON TABLE "public"."site_update_announcements" TO "authenticated";
GRANT ALL ON TABLE "public"."site_update_announcements" TO "service_role";
