-- Publish battle room row changes so room occupancy can refresh on demand.
-- Client code ignores last-seen heartbeat updates and refetches only when
-- host_user_id / guest_user_id occupancy changes.
do $$
begin
  if not exists (
    select 1
    from pg_publication_tables
    where pubname = 'supabase_realtime'
      and schemaname = 'public'
      and tablename = 'battle_rooms'
  ) then
    alter publication supabase_realtime add table public.battle_rooms;
  end if;
end;
$$;
