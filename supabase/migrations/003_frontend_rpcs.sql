-- 003_frontend_rpcs.sql
-- Server-side support for the Phase 3 frontend:
--   * roster materialization (carry-forward lineups to new dates)
--   * save_lineup (atomic, validated lineup write)
--   * player_period_stats / get_free_agents (season / L7 / L14 averages)

-- ------------------------------------------------------------
-- Lock trigger: also bypassable inside trusted RPCs via a tx-local GUC
-- ------------------------------------------------------------
create or replace function public.enforce_roster_lock()
returns trigger language plpgsql security definer set search_path = public as $$
begin
  if auth.uid() is null
     or coalesce(current_setting('app.bypass_roster_lock', true), '') = '1' then
    return case tg_op when 'DELETE' then old else new end;
  end if;
  if tg_op in ('UPDATE','DELETE') and public.is_player_locked(old.player_id, old.game_date) then
    raise exception 'PLAYER_LOCKED: player % is locked on %', old.player_id, old.game_date
      using errcode = 'P0001';
  end if;
  if tg_op in ('INSERT','UPDATE') and public.is_player_locked(new.player_id, new.game_date) then
    raise exception 'PLAYER_LOCKED: player % is locked on %', new.player_id, new.game_date
      using errcode = 'P0001';
  end if;
  return case tg_op when 'DELETE' then old else new end;
end $$;

-- ------------------------------------------------------------
-- Slot eligibility (mirror of src/lib/roster.ts#slotEligible)
-- ------------------------------------------------------------
create or replace function public.slot_eligible(p_positions text[], p_status text, p_slot text)
returns boolean language sql immutable as $$
  select case p_slot
    when 'BN'   then true
    when 'UTIL' then true
    when 'IL'   then p_status in ('OUT', 'INJ')
    when 'G'    then p_positions && array['PG','SG']
    when 'F'    then p_positions && array['SF','PF']
    else p_slot = any (p_positions)
  end
$$;

-- ------------------------------------------------------------
-- Roster materialization: every owned player gets a row for the date.
-- Slot = last known slot of that player (if still free/eligible) else BN.
-- ------------------------------------------------------------
create or replace function public._materialize_team_roster(p_team_id uuid, p_date date)
returns int
language plpgsql security definer set search_path = public as $$
declare
  v_league public.leagues%rowtype;
  r        record;
  v_slot   text;
  v_idx    int;
  v_cnt    int := 0;
begin
  select l.* into v_league
  from public.teams t join public.leagues l on l.id = t.league_id
  where t.id = p_team_id;
  if not found then return 0; end if;

  perform set_config('app.bypass_roster_lock', '1', true);

  for r in
    select p.id, p.positions, p.status,
           (select d.slot_position from public.daily_rosters d
             where d.team_id = p_team_id and d.player_id = p.id and d.game_date < p_date
             order by d.game_date desc limit 1) as prev_slot,
           (select d.slot_index from public.daily_rosters d
             where d.team_id = p_team_id and d.player_id = p.id and d.game_date < p_date
             order by d.game_date desc limit 1) as prev_idx
    from public.team_players tp
    join public.players p on p.id = tp.player_id
    where tp.team_id = p_team_id
      and not exists (select 1 from public.daily_rosters d
                      where d.team_id = p_team_id and d.player_id = p.id and d.game_date = p_date)
    order by prev_slot nulls last, prev_idx nulls last, p.full_name
  loop
    v_slot := coalesce(r.prev_slot, 'BN');
    v_idx  := coalesce(r.prev_idx, 0);
    if not public.slot_eligible(r.positions, r.status, v_slot)
       or v_idx >= coalesce((v_league.roster_slots ->> v_slot)::int, 0)
       or exists (select 1 from public.daily_rosters d
                  where d.team_id = p_team_id and d.game_date = p_date
                    and d.slot_position = v_slot and d.slot_index = v_idx) then
      v_slot := 'BN';
      select i into v_idx from generate_series(0, 49) i
      where not exists (select 1 from public.daily_rosters d
                        where d.team_id = p_team_id and d.game_date = p_date
                          and d.slot_position = 'BN' and d.slot_index = i)
      order by i limit 1;
    end if;
    insert into public.daily_rosters (league_id, team_id, player_id, game_date, slot_position, slot_index)
    values (v_league.id, p_team_id, r.id, p_date, v_slot, v_idx);
    v_cnt := v_cnt + 1;
  end loop;

  perform set_config('app.bypass_roster_lock', '', true);
  return v_cnt;
end $$;
revoke all on function public._materialize_team_roster(uuid, date) from public, anon, authenticated;

create or replace function public.materialize_my_roster(p_team_id uuid, p_date date)
returns int language plpgsql security definer set search_path = public as $$
begin
  if not public.is_team_owner(p_team_id) then raise exception 'FORBIDDEN'; end if;
  if p_date < public.nba_today() or p_date > public.nba_today() + 30 then
    raise exception 'DATE_NOT_EDITABLE';
  end if;
  return public._materialize_team_roster(p_team_id, p_date);
end $$;
revoke all on function public.materialize_my_roster(uuid, date) from public, anon;
grant execute on function public.materialize_my_roster(uuid, date) to authenticated;

-- cron / sync (service role only)
create or replace function public.materialize_all_rosters(p_days_ahead int default 7)
returns int language plpgsql security definer set search_path = public as $$
declare t record; d int; n int := 0;
begin
  for t in select id from public.teams loop
    for d in 0 .. p_days_ahead loop
      n := n + public._materialize_team_roster(t.id, public.nba_today() + d);
    end loop;
  end loop;
  return n;
end $$;
revoke all on function public.materialize_all_rosters(int) from public, anon, authenticated;

-- ------------------------------------------------------------
-- save_lineup: atomic lineup write. p_lineup = [{player_id, slot_position, slot_index}]
-- Must include every owned player. Locked players may not change slot.
-- ------------------------------------------------------------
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
    if v_idx < 0 or v_idx >= coalesce((v_league.roster_slots ->> v_slot)::int, 0) then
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

-- ------------------------------------------------------------
-- Per-game averages over final games. p_days = null -> all (season).
-- FG%/FT% = SUM(made)/SUM(att) over the period (never avg of pcts).
-- ------------------------------------------------------------
create or replace function public.player_period_stats(
  p_days int default null,
  p_player_ids uuid[] default null
) returns table (
  player_id uuid, gp int, fg_pct numeric, ft_pct numeric,
  tpm numeric, pts numeric, reb numeric, ast numeric, stl numeric, blk numeric, tov numeric
)
language sql stable set search_path = public as $$
  select s.player_id,
         count(*)::int,
         coalesce(sum(s.fgm)::numeric / nullif(sum(s.fga), 0), 0),
         coalesce(sum(s.ftm)::numeric / nullif(sum(s.fta), 0), 0),
         round(avg(s.tpm), 2), round(avg(s.pts), 2), round(avg(s.reb), 2),
         round(avg(s.ast), 2), round(avg(s.stl), 2), round(avg(s.blk), 2), round(avg(s.tov), 2)
  from public.player_game_stats s
  join public.nba_games g on g.id = s.game_id
  where g.status = 'final'
    and (p_days is null or g.game_date > public.nba_today() - p_days)
    and (p_player_ids is null or s.player_id = any (p_player_ids))
  group by s.player_id
$$;
grant execute on function public.player_period_stats(int, uuid[]) to authenticated;

-- ------------------------------------------------------------
-- Free-agent market
-- ------------------------------------------------------------
create or replace function public.get_free_agents(
  p_league_id uuid,
  p_search text default null,
  p_position text default null,
  p_days int default null,
  p_sort text default 'pts',
  p_desc boolean default true,
  p_limit int default 50,
  p_offset int default 0
) returns table (
  id uuid, nba_person_id int, full_name text, nba_team text, positions text[], status text,
  gp int, fg_pct numeric, ft_pct numeric,
  tpm numeric, pts numeric, reb numeric, ast numeric, stl numeric, blk numeric, tov numeric
)
language plpgsql stable set search_path = public as $$
begin
  if not public.is_league_member(p_league_id) then raise exception 'FORBIDDEN'; end if;
  if p_sort not in ('full_name','gp','fg_pct','ft_pct','tpm','pts','reb','ast','stl','blk','tov') then
    raise exception 'INVALID_SORT';
  end if;

  return query execute format($q$
    select p.id, p.nba_person_id, p.full_name, p.nba_team, p.positions, p.status,
           coalesce(st.gp, 0) as gp,
           coalesce(st.fg_pct, 0) as fg_pct, coalesce(st.ft_pct, 0) as ft_pct,
           coalesce(st.tpm, 0) as tpm, coalesce(st.pts, 0) as pts, coalesce(st.reb, 0) as reb,
           coalesce(st.ast, 0) as ast, coalesce(st.stl, 0) as stl, coalesce(st.blk, 0) as blk,
           coalesce(st.tov, 0) as tov
    from public.players p
    left join public.player_period_stats($1) st on st.player_id = p.id
    where not exists (select 1 from public.team_players tp
                      where tp.league_id = $2 and tp.player_id = p.id)
      and ($3 is null or p.full_name ilike '%%' || $3 || '%%')
      and ($4 is null or $4 = any (p.positions))
    order by %I %s nulls last, p.full_name
    limit $5 offset $6
  $q$, p_sort, case when p_desc then 'desc' else 'asc' end)
  using p_days, p_league_id, nullif(trim(p_search), ''), nullif(p_position, ''),
        least(greatest(p_limit, 1), 200), greatest(p_offset, 0);
end $$;
grant execute on function public.get_free_agents(uuid, text, text, int, text, boolean, int, int) to authenticated;
