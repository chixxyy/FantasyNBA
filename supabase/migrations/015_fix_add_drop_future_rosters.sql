-- 015_fix_add_drop_future_rosters.sql
-- Ensure add_drop_player also inserts the newly signed player into any already-materialized future daily_rosters (>= v_today + 1),
-- so switching to tomorrow or future dates in MyTeamView immediately shows the new player.

create or replace function public.add_drop_player(
  p_team_id uuid,
  p_add_player_id uuid,
  p_drop_player_id uuid default null
) returns jsonb
language plpgsql
security definer
set search_path = public
as $$
declare
  v_team       public.teams%rowtype;
  v_league     public.leagues%rowtype;
  v_today      date := public.nba_today();
  v_week_start date := date_trunc('week', public.nba_today()::timestamp)::date;
  v_roster_cnt int;
  v_adds_week  int;
  v_group      uuid := gen_random_uuid();
  v_slot       text := 'BN';
  v_slot_idx   smallint := 0;
  v_ids        uuid[];
  v_locked     int;
  v_fut_date   date;
  v_fut_slot   text;
  v_fut_idx    smallint;
begin
  if auth.uid() is null then
    raise exception 'UNAUTHENTICATED' using errcode = '28000';
  end if;
  if p_add_player_id is null then
    raise exception 'ADD_PLAYER_REQUIRED';
  end if;
  if p_add_player_id = p_drop_player_id then
    raise exception 'ADD_DROP_SAME_PLAYER';
  end if;

  select * into v_team from public.teams where id = p_team_id for update;
  if not found then raise exception 'TEAM_NOT_FOUND'; end if;
  if v_team.user_id <> auth.uid() then raise exception 'FORBIDDEN'; end if;

  select * into v_league from public.leagues where id = v_team.league_id;
  if coalesce((to_jsonb(v_league)->>'is_archived')::boolean, false) then
    raise exception 'LEAGUE_ARCHIVED' using errcode = 'P0001';
  end if;

  v_ids := array(select distinct x from unnest(array[p_add_player_id, p_drop_player_id]) x where x is not null);
  perform 1 from public.players where id = any (v_ids) order by id for update;
  get diagnostics v_locked = row_count;
  if v_locked <> cardinality(v_ids) then raise exception 'PLAYER_NOT_FOUND'; end if;

  if exists (select 1 from public.team_players
             where league_id = v_team.league_id and player_id = p_add_player_id) then
    raise exception 'PLAYER_NOT_FREE_AGENT' using errcode = 'P0001';
  end if;
  if public.is_player_locked(p_add_player_id, v_today) then
    raise exception 'ADD_PLAYER_LOCKED' using errcode = 'P0001';
  end if;

  if p_drop_player_id is not null then
    if not exists (select 1 from public.team_players
                   where team_id = p_team_id and player_id = p_drop_player_id) then
      raise exception 'DROP_PLAYER_NOT_ON_TEAM' using errcode = 'P0001';
    end if;
    if public.is_player_locked(p_drop_player_id, v_today) then
      raise exception 'DROP_PLAYER_LOCKED' using errcode = 'P0001';
    end if;
  end if;

  if v_league.weekly_transaction_limit is not null then
    select count(*) into v_adds_week from public.transactions
    where team_id = p_team_id and type = 'add' and game_date >= v_week_start;
    if v_adds_week >= v_league.weekly_transaction_limit then
      raise exception 'WEEKLY_LIMIT_REACHED' using errcode = 'P0001';
    end if;
  end if;

  select count(*) into v_roster_cnt from public.team_players where team_id = p_team_id;
  if p_drop_player_id is null and v_roster_cnt >= v_league.roster_max then
    raise exception 'ROSTER_FULL' using errcode = 'P0001';
  end if;

  if p_drop_player_id is not null then
    select dr.slot_position, dr.slot_index into v_slot, v_slot_idx
    from public.daily_rosters dr
    where dr.team_id = p_team_id and dr.player_id = p_drop_player_id and dr.game_date = v_today;
    if not found then v_slot := 'BN'; v_slot_idx := 0; end if;

    delete from public.daily_rosters
    where team_id = p_team_id and player_id = p_drop_player_id and game_date >= v_today;
    delete from public.team_players
    where team_id = p_team_id and player_id = p_drop_player_id;

    insert into public.transactions (league_id, team_id, player_id, type, group_id, game_date)
    values (v_team.league_id, p_team_id, p_drop_player_id, 'drop', v_group, v_today);
  end if;

  begin
    insert into public.team_players (league_id, team_id, player_id)
    values (v_team.league_id, p_team_id, p_add_player_id);
  exception when unique_violation then
    raise exception 'PLAYER_NOT_FREE_AGENT' using errcode = 'P0001';
  end;

  if v_slot = 'IL' and not exists (select 1 from public.players
                                   where id = p_add_player_id and status in ('OUT','INJ')) then
    v_slot := 'BN';
  end if;
  if v_slot not in ('BN','IL','UTIL') and not exists (
       select 1 from public.players p
       where p.id = p_add_player_id
         and (case v_slot
                when 'G' then p.positions && array['PG','SG']
                when 'F' then p.positions && array['SF','PF']
                else p.positions && array[v_slot] end)) then
    v_slot := 'BN';
  end if;
  if v_slot = 'BN' or exists (select 1 from public.daily_rosters
                              where team_id = p_team_id and game_date = v_today
                                and slot_position = v_slot and slot_index = v_slot_idx) then
    v_slot := 'BN';
    select coalesce(min(i), 0) into v_slot_idx
    from generate_series(0, 8) i
    where not exists (select 1 from public.daily_rosters
                      where team_id = p_team_id and game_date = v_today
                        and slot_position = 'BN' and slot_index = i);
  end if;

  insert into public.daily_rosters (league_id, team_id, player_id, game_date, slot_position, slot_index)
  values (v_team.league_id, p_team_id, p_add_player_id, v_today, v_slot, v_slot_idx);

  -- Also propagate to any already-materialized future dates (> v_today)
  for v_fut_date in
    select distinct dr.game_date
    from public.daily_rosters dr
    where dr.team_id = p_team_id and dr.game_date > v_today
    order by dr.game_date
  loop
    v_fut_slot := v_slot;
    v_fut_idx := v_slot_idx;
    if v_fut_slot = 'BN' or exists (
      select 1 from public.daily_rosters
      where team_id = p_team_id and game_date = v_fut_date
        and slot_position = v_fut_slot and slot_index = v_fut_idx
    ) then
      v_fut_slot := 'BN';
      select coalesce(min(i), 0) into v_fut_idx
      from generate_series(0, 8) i
      where not exists (
        select 1 from public.daily_rosters
        where team_id = p_team_id and game_date = v_fut_date
          and slot_position = 'BN' and slot_index = i
      );
    end if;

    insert into public.daily_rosters (league_id, team_id, player_id, game_date, slot_position, slot_index)
    values (v_team.league_id, p_team_id, p_add_player_id, v_fut_date, v_fut_slot, v_fut_idx)
    on conflict do nothing;
  end loop;

  insert into public.transactions (league_id, team_id, player_id, type, group_id, game_date)
  values (v_team.league_id, p_team_id, p_add_player_id, 'add', v_group, v_today);

  return jsonb_build_object(
    'group_id', v_group,
    'added', p_add_player_id,
    'dropped', p_drop_player_id,
    'slot_position', v_slot,
    'slot_index', v_slot_idx
  );
end $$;

revoke all on function public.add_drop_player(uuid, uuid, uuid) from public, anon;
grant execute on function public.add_drop_player(uuid, uuid, uuid) to authenticated;

-- Upgrade legacy standard leagues from BN:3 to BN:4 so all 14 active/bench players fit & render
update public.leagues
set roster_slots = jsonb_set(roster_slots, '{BN}', '4')
where game_mode = 'standard'
  and coalesce((roster_slots ->> 'BN')::int, 0) = 3;

-- Allow BN overflow indices (up to 8) in save_lineup so healthy players don't fail INVALID_SLOT when IL is unused
create or replace function public.save_lineup(p_team_id uuid, p_date date, p_lineup jsonb)
returns void
language plpgsql security definer set search_path = public as $$
declare
  v_team   public.teams%rowtype;
  v_league public.leagues%rowtype;
  v_today  date := public.nba_today();
  v_owned  int;
  e        jsonb;
  v_player public.players%rowtype;
  v_slot   text;
  v_idx    int;
  v_max_i  int;
  v_es     text;
  v_ei     int;
  v_has    boolean;
begin
  if auth.uid() is null then raise exception 'UNAUTHENTICATED' using errcode = '28000'; end if;
  select * into v_team from public.teams where id = p_team_id for update;
  if not found then raise exception 'TEAM_NOT_FOUND'; end if;
  if v_team.user_id <> auth.uid() then raise exception 'FORBIDDEN'; end if;
  if p_date < v_today or p_date > v_today + 30 then raise exception 'DATE_NOT_EDITABLE'; end if;
  select * into v_league from public.leagues where id = v_team.league_id;

  select count(*) into v_owned from public.team_players where team_id = p_team_id;
  if jsonb_typeof(p_lineup) <> 'array'
     or jsonb_array_length(p_lineup) <> v_owned
     or (select count(distinct x ->> 'player_id') from jsonb_array_elements(p_lineup) x) <> v_owned then
    raise exception 'LINEUP_INCOMPLETE';
  end if;

  for e in select * from jsonb_array_elements(p_lineup) loop
    select p.* into v_player
    from public.players p
    join public.team_players tp on tp.player_id = p.id and tp.team_id = p_team_id
    where p.id = (e ->> 'player_id')::uuid;
    if not found then raise exception 'PLAYER_NOT_ON_TEAM'; end if;

    v_slot := e ->> 'slot_position';
    v_idx  := (e ->> 'slot_index')::int;
    v_max_i := coalesce((v_league.roster_slots ->> v_slot)::int, 0);
    if v_slot = 'BN' then v_max_i := greatest(v_max_i, 8); end if;
    if v_idx < 0 or v_idx >= v_max_i then
      raise exception 'INVALID_SLOT: %/%', v_slot, v_idx;
    end if;
    if not public.slot_eligible(v_player.positions, v_player.status, v_slot) then
      raise exception 'SLOT_NOT_ELIGIBLE: % -> %', v_player.full_name, v_slot;
    end if;

    if public.is_player_locked(v_player.id, p_date) then
      select d.slot_position, d.slot_index, true into v_es, v_ei, v_has
      from public.daily_rosters d
      where d.team_id = p_team_id and d.player_id = v_player.id and d.game_date = p_date;
      if not coalesce(v_has, false) then
        select d.slot_position, d.slot_index into v_es, v_ei
        from public.daily_rosters d
        where d.team_id = p_team_id and d.player_id = v_player.id and d.game_date < p_date
        order by d.game_date desc limit 1;
        v_es := coalesce(v_es, 'BN');
        v_ei := coalesce(v_ei, 0);
      end if;
      if v_es <> v_slot or v_ei <> v_idx then
        raise exception 'PLAYER_LOCKED: %', v_player.full_name using errcode = 'P0001';
      end if;
    end if;
    v_has := false;
  end loop;

  perform set_config('app.bypass_roster_lock', '1', true);

  delete from public.daily_rosters
  where team_id = p_team_id and game_date = p_date
    and not public.is_player_locked(player_id, p_date);

  insert into public.daily_rosters (league_id, team_id, player_id, game_date, slot_position, slot_index)
  select v_team.league_id, p_team_id, (x ->> 'player_id')::uuid, p_date,
         x ->> 'slot_position', (x ->> 'slot_index')::int
  from jsonb_array_elements(p_lineup) x
  where not exists (select 1 from public.daily_rosters d
                    where d.team_id = p_team_id and d.game_date = p_date
                      and d.player_id = (x ->> 'player_id')::uuid);

  perform set_config('app.bypass_roster_lock', '', true);
end $$;

revoke all on function public.save_lineup(uuid, date, jsonb) from public, anon;
grant execute on function public.save_lineup(uuid, date, jsonb) to authenticated;

-- Immediately backfill any missing players (e.g. Yaxel Lendeborg) across today + next 7 days
select public.materialize_all_rosters(7);

notify pgrst, 'reload schema';
