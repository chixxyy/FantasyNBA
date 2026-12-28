-- 019_salary_cap_full_season.sql
-- Support 20-week full regular season option in Salary Cap mode:
-- 1) Allow p_weeks up to 25 in create_league_and_team
-- 2) Count Salary Cap swaps per-week (Monday-Sunday) instead of entire season
-- 3) Materialize next 14 days of daily_rosters on save (subsequent weeks auto-extend via materialize_all_rosters)

create or replace function public.create_league_and_team(
  p_league_name text,
  p_team_name text,
  p_max_teams smallint default 2,
  p_draft_rounds smallint default 12,
  p_weekly_limit smallint default 7,
  p_game_mode text default 'standard',
  p_weeks smallint default 1,
  p_active_teams_only boolean default false
) returns jsonb
language plpgsql security definer set search_path = public as $$
declare
  v_uid          uuid := auth.uid();
  v_today        date := public.nba_today();
  v_ws           date := date_trunc('week', public.nba_today()::timestamp)::date;
  v_mode         text := coalesce(nullif(trim(p_game_mode), ''), 'standard');
  v_weeks        int  := greatest(1, least(coalesce(p_weeks, 1)::int, 25));
  v_season_end   date;
  v_slots        jsonb;
  v_roster_max   int;
  v_weekly_limit smallint := p_weekly_limit;
  v_draft_status text := 'pending';
  v_rounds       smallint := p_draft_rounds;
  v_active_only  boolean := false;
  v_code         text;
  v_lid          uuid;
  v_tid          uuid;
begin
  if v_uid is null then raise exception 'UNAUTHENTICATED' using errcode = '28000'; end if;
  if nullif(trim(p_league_name), '') is null then raise exception 'LEAGUE_NAME_REQUIRED'; end if;
  if nullif(trim(p_team_name), '') is null then raise exception 'TEAM_NAME_REQUIRED'; end if;
  if v_mode not in ('standard', 'sprint', 'salary_cap', 'pickem') then
    raise exception 'INVALID_GAME_MODE' using errcode = 'P0001';
  end if;

  if v_mode = 'sprint' then
    v_season_end := v_ws + 6;
    v_slots := '{"PG":1,"SG":1,"SF":1,"PF":1,"C":1,"UTIL":1,"BN":1}'::jsonb;
    v_roster_max := greatest(p_draft_rounds::int + 1, 7);
  elsif v_mode = 'salary_cap' then
    v_season_end := v_ws + (v_weeks * 7 - 1);
    v_slots := '{"PG":1,"SG":1,"SF":1,"PF":1,"C":1,"UTIL":1}'::jsonb;
    v_roster_max := 6;
    v_weekly_limit := 3;
    v_draft_status := 'completed';
    v_rounds := 6;
    v_active_only := coalesce(p_active_teams_only, false);
  elsif v_mode = 'pickem' then
    v_season_end := v_ws + 180;
    v_slots := '{}'::jsonb;
    v_roster_max := 0;
    v_weekly_limit := greatest(1, least(coalesce(p_weekly_limit, 4), 7));
    v_draft_status := 'completed';
    v_rounds := 1;
  else
    v_season_end := v_ws + 140;
    v_slots := '{"PG":1,"SG":1,"SF":1,"PF":1,"C":1,"G":1,"F":1,"UTIL":3,"BN":3,"IL":2}'::jsonb;
    v_roster_max := 15;
  end if;

  loop
    v_code := upper(substring(replace(gen_random_uuid()::text, '-', '') from 1 for 6));
    exit when not exists (select 1 from public.leagues where invite_code = v_code);
  end loop;

  insert into public.leagues (
    name, commissioner_id, season, season_start, season_end,
    max_teams, roster_max, weekly_transaction_limit, roster_slots,
    invite_code, draft_status, draft_rounds, game_mode, salary_cap, active_teams_only
  ) values (
    trim(p_league_name), v_uid, to_char(v_today, 'YYYY'),
    v_ws, v_season_end,
    p_max_teams, v_roster_max, v_weekly_limit, v_slots,
    v_code, v_draft_status, v_rounds, v_mode, 100, v_active_only
  ) returning id into v_lid;

  insert into public.teams (league_id, user_id, name)
  values (v_lid, v_uid, trim(p_team_name))
  returning id into v_tid;

  return jsonb_build_object('league_id', v_lid, 'team_id', v_tid, 'invite_code', v_code);
end $$;

revoke all on function public.create_league_and_team(text, text, smallint, smallint, smallint, text, smallint, boolean) from public, anon;
grant execute on function public.create_league_and_team(text, text, smallint, smallint, smallint, text, smallint, boolean) to authenticated;

create or replace function public.save_salary_cap_roster(
  p_team_id uuid,
  p_lineup jsonb
) returns jsonb
language plpgsql security definer set search_path = public as $$
declare
  v_uid        uuid := auth.uid();
  v_team       public.teams%rowtype;
  v_league     public.leagues%rowtype;
  v_today      date := public.nba_today();
  v_week_start date := date_trunc('week', public.nba_today()::timestamp)::date;
  v_total      int := 0;
  v_count      int := 0;
  v_s_cnt      int := 0;
  v_a_cnt      int := 0;
  v_removed    uuid[];
  v_used       int := 0;
  v_delta      int := 0;
  v_new_cap    int;
  v_a_limit    int;
  v_d          date;
  v_write_end  date;
  v_rec        record;
  v_old_lock   record;
  v_gid        uuid := gen_random_uuid();
begin
  if v_uid is null then raise exception 'UNAUTHENTICATED' using errcode = '28000'; end if;

  select * into v_team from public.teams where id = p_team_id for update;
  if not found then raise exception 'TEAM_NOT_FOUND'; end if;
  if v_team.user_id <> v_uid then raise exception 'FORBIDDEN'; end if;

  select * into v_league from public.leagues where id = v_team.league_id for update;
  if v_league.game_mode <> 'salary_cap' then raise exception 'NOT_SALARY_CAP_LEAGUE' using errcode = 'P0001'; end if;
  if coalesce((to_jsonb(v_league)->>'is_archived')::boolean, false) then raise exception 'LEAGUE_ARCHIVED' using errcode = 'P0001'; end if;

  with l14 as (select * from public.player_period_stats(14)),
       ssn as (select * from public.player_period_stats(null)),
       sold as (
         select
           tp.player_id,
           public.player_salary(
             case when coalesce(l.gp, 0) >= 3 then l.pts else coalesce(s.pts, l.pts, 0) end,
             case when coalesce(l.gp, 0) >= 3 then l.reb else coalesce(s.reb, l.reb, 0) end,
             case when coalesce(l.gp, 0) >= 3 then l.ast else coalesce(s.ast, l.ast, 0) end,
             case when coalesce(l.gp, 0) >= 3 then l.stl else coalesce(s.stl, l.stl, 0) end,
             case when coalesce(l.gp, 0) >= 3 then l.blk else coalesce(s.blk, l.blk, 0) end,
             case when coalesce(l.gp, 0) >= 3 then l.tpm else coalesce(s.tpm, l.tpm, 0) end,
             case when coalesce(l.gp, 0) >= 3 then l.tov else coalesce(s.tov, l.tov, 0) end
           ) as market_sal,
           tp.purchase_salary
         from public.team_players tp
         left join l14 l on l.player_id = tp.player_id
         left join ssn s on s.player_id = tp.player_id
         where tp.team_id = p_team_id
           and not exists (
             select 1 from jsonb_array_elements(coalesce(p_lineup, '[]'::jsonb)) x
             where (x->>'player_id')::uuid = tp.player_id
           )
       )
  select
    array_agg(player_id),
    coalesce(sum(market_sal - coalesce(purchase_salary, market_sal)), 0)
  into v_removed, v_delta
  from sold;

  v_new_cap := v_league.salary_cap + coalesce(v_team.cap_bonus, 0) + coalesce(v_delta, 0);
  v_a_limit := 2 + greatest(0, (v_new_cap - v_league.salary_cap) / 10);

  if coalesce(array_length(v_removed, 1), 0) > 0 then
    select count(*) into v_used
    from public.transactions
    where team_id = p_team_id
      and type = 'drop'
      and game_date between v_week_start and (v_week_start + 6);

    if v_used + array_length(v_removed, 1) > coalesce(v_league.weekly_transaction_limit, 3) then
      raise exception 'WEEKLY_LIMIT_REACHED' using errcode = 'P0001';
    end if;
  end if;

  create temp table if not exists _sc_next (
    player_id uuid primary key,
    slot_position text not null,
    slot_index int not null,
    locked_sal int not null
  ) on commit drop;
  truncate _sc_next;

  for v_rec in
    with items as (
      select
        (x->>'player_id')::uuid as player_id,
        (x->>'slot_position') as slot_position,
        coalesce((x->>'slot_index')::int, 0) as slot_index
      from jsonb_array_elements(coalesce(p_lineup, '[]'::jsonb)) x
    ),
    l14 as (select * from public.player_period_stats(14)),
    ssn as (select * from public.player_period_stats(null))
    select
      i.player_id,
      i.slot_position,
      i.slot_index,
      p.positions,
      p.nba_team,
      coalesce(
        existing.purchase_salary,
        public.player_salary(
          case when coalesce(l.gp, 0) >= 3 then l.pts else coalesce(s.pts, l.pts, 0) end,
          case when coalesce(l.gp, 0) >= 3 then l.reb else coalesce(s.reb, l.reb, 0) end,
          case when coalesce(l.gp, 0) >= 3 then l.ast else coalesce(s.ast, l.ast, 0) end,
          case when coalesce(l.gp, 0) >= 3 then l.stl else coalesce(s.stl, l.stl, 0) end,
          case when coalesce(l.gp, 0) >= 3 then l.blk else coalesce(s.blk, l.blk, 0) end,
          case when coalesce(l.gp, 0) >= 3 then l.tpm else coalesce(s.tpm, l.tpm, 0) end,
          case when coalesce(l.gp, 0) >= 3 then l.tov else coalesce(s.tov, l.tov, 0) end
        )
      ) as sal
    from items i
    join public.players p on p.id = i.player_id
    left join public.team_players existing on existing.team_id = p_team_id and existing.player_id = i.player_id
    left join l14 l on l.player_id = p.id
    left join ssn s on s.player_id = p.id
  loop
    if v_rec.slot_position not in ('PG','SG','SF','PF','C','UTIL') or v_rec.slot_index <> 0 then
      raise exception 'INVALID_SLOT' using errcode = 'P0001';
    end if;
    if v_rec.slot_position <> 'UTIL' and not (v_rec.slot_position = any(v_rec.positions)) then
      raise exception 'INELIGIBLE_SLOT' using errcode = 'P0001';
    end if;
    if exists (
      select 1 from public.team_players tp
      where tp.league_id = v_team.league_id and tp.team_id <> p_team_id and tp.player_id = v_rec.player_id
    ) then
      raise exception 'PLAYER_NOT_FREE_AGENT' using errcode = 'P0001';
    end if;
    if v_rec.sal >= 28 then
      v_s_cnt := v_s_cnt + 1;
    elsif v_rec.sal >= 21 then
      v_a_cnt := v_a_cnt + 1;
    end if;
    v_total := v_total + v_rec.sal;
    v_count := v_count + 1;
    insert into _sc_next (player_id, slot_position, slot_index, locked_sal)
    values (v_rec.player_id, v_rec.slot_position, v_rec.slot_index, v_rec.sal);
  end loop;

  if v_count > 6 then raise exception 'ROSTER_FULL' using errcode = 'P0001'; end if;
  if v_s_cnt > 1 then raise exception 'SALARY_TIER_S_LIMIT' using errcode = 'P0001'; end if;
  if v_a_cnt > v_a_limit then raise exception 'SALARY_TIER_A_LIMIT' using errcode = 'P0001'; end if;
  if v_total > v_new_cap then raise exception 'SALARY_CAP_EXCEEDED' using errcode = 'P0001'; end if;

  for v_old_lock in
    select dr.player_id, dr.slot_position, dr.slot_index
    from public.daily_rosters dr
    join public.players p on p.id = dr.player_id
    join public.nba_games g
      on g.game_date = v_today
     and (g.home_team = p.nba_team or g.away_team = p.nba_team)
    where dr.team_id = p_team_id
      and dr.game_date = v_today
      and g.start_time_utc <= now()
  loop
    if not exists (
      select 1 from _sc_next n
      where n.player_id = v_old_lock.player_id
        and n.slot_position = v_old_lock.slot_position
    ) then
      raise exception 'PLAYER_LOCKED' using errcode = 'P0001';
    end if;
  end loop;

  if exists (
    select 1
    from _sc_next n
    join public.players p on p.id = n.player_id
    join public.nba_games g
      on g.game_date = v_today
     and (g.home_team = p.nba_team or g.away_team = p.nba_team)
    where g.start_time_utc <= now()
      and not exists (
        select 1 from public.daily_rosters dr
        where dr.team_id = p_team_id and dr.game_date = v_today and dr.player_id = p.id
      )
  ) then
    raise exception 'PLAYER_LOCKED' using errcode = 'P0001';
  end if;

  if coalesce(array_length(v_removed, 1), 0) > 0 then
    insert into public.transactions (league_id, team_id, player_id, type, group_id, game_date)
    select v_team.league_id, p_team_id, pid, 'drop', v_gid, v_today
    from unnest(v_removed) pid;
  end if;

  insert into public.transactions (league_id, team_id, player_id, type, group_id, game_date)
  select v_team.league_id, p_team_id, n.player_id, 'add', v_gid, v_today
  from _sc_next n
  where not exists (
    select 1 from public.team_players tp
    where tp.team_id = p_team_id and tp.player_id = n.player_id
  );

  update public.teams set cap_bonus = coalesce(cap_bonus, 0) + coalesce(v_delta, 0) where id = p_team_id;

  perform set_config('app.bypass_roster_lock', '1', true);

  delete from public.team_players where team_id = p_team_id;
  insert into public.team_players (league_id, team_id, player_id, purchase_salary)
  select v_team.league_id, p_team_id, player_id, locked_sal
  from _sc_next;

  v_d := v_today;
  v_write_end := least(v_league.season_end, v_today + 13);
  while v_d <= v_write_end loop
    delete from public.daily_rosters where team_id = p_team_id and game_date = v_d;
    insert into public.daily_rosters (league_id, team_id, player_id, game_date, slot_position, slot_index)
    select v_team.league_id, p_team_id, player_id, v_d, slot_position, slot_index
    from _sc_next;
    v_d := v_d + 1;
  end loop;

  perform set_config('app.bypass_roster_lock', '', true);

  return jsonb_build_object('count', v_count, 'salary', v_total, 'cap', v_new_cap);
end $$;

revoke all on function public.save_salary_cap_roster(uuid, jsonb) from public, anon;
grant execute on function public.save_salary_cap_roster(uuid, jsonb) to authenticated;

notify pgrst, 'reload schema';
