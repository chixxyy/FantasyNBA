-- 011_salary_cap_mode.sql
-- Salary Cap (no-draft, exclusive-player pool, $100 cap, tier limits, gp>=3 pricing, max 3 swaps/week)

alter table public.leagues
  add column if not exists salary_cap int not null default 100;

-- Deterministic player salary ($5 ~ $36) from per-game stats
create or replace function public.player_salary(
  p_pts numeric,
  p_reb numeric,
  p_ast numeric,
  p_stl numeric,
  p_blk numeric,
  p_tpm numeric,
  p_tov numeric
) returns int
language sql immutable as $$
  select least(
    36,
    greatest(
      5,
      round(
        5 + (
          coalesce(p_pts, 0)
          + 1.2 * coalesce(p_reb, 0)
          + 1.5 * coalesce(p_ast, 0)
          + 2.5 * coalesce(p_stl, 0)
          + 2.5 * coalesce(p_blk, 0)
          + 0.5 * coalesce(p_tpm, 0)
          - coalesce(p_tov, 0)
        ) * 0.48
      )::int
    )
  );
$$;

-- Update create_league_and_team to support 'salary_cap' (3 swaps/week limit)
create or replace function public.create_league_and_team(
  p_league_name text,
  p_team_name text,
  p_max_teams smallint default 2,
  p_draft_rounds smallint default 12,
  p_weekly_limit smallint default 7,
  p_game_mode text default 'standard'
) returns jsonb
language plpgsql security definer set search_path = public as $$
declare
  v_uid          uuid := auth.uid();
  v_today        date := public.nba_today();
  v_ws           date := date_trunc('week', public.nba_today()::timestamp)::date;
  v_mode         text := coalesce(nullif(trim(p_game_mode), ''), 'standard');
  v_season_end   date;
  v_slots        jsonb;
  v_roster_max   int;
  v_weekly_limit smallint := p_weekly_limit;
  v_draft_status text := 'pending';
  v_rounds       smallint := p_draft_rounds;
  v_code         text;
  v_lid          uuid;
  v_tid          uuid;
begin
  if v_uid is null then raise exception 'UNAUTHENTICATED' using errcode = '28000'; end if;
  if nullif(trim(p_league_name), '') is null then raise exception 'LEAGUE_NAME_REQUIRED'; end if;
  if nullif(trim(p_team_name), '') is null then raise exception 'TEAM_NAME_REQUIRED'; end if;
  if v_mode not in ('standard', 'sprint', 'salary_cap') then
    raise exception 'INVALID_GAME_MODE' using errcode = 'P0001';
  end if;
  if v_mode in ('sprint', 'salary_cap') and p_max_teams % 2 = 1 then
    raise exception 'INVALID_MAX_TEAMS' using errcode = 'P0001';
  end if;

  if v_mode = 'sprint' then
    v_season_end := v_ws + 6;
    v_slots := '{"PG":1,"SG":1,"SF":1,"PF":1,"C":1,"UTIL":1,"BN":1}'::jsonb;
    v_roster_max := greatest(p_draft_rounds::int + 1, 7);
  elsif v_mode = 'salary_cap' then
    v_season_end := v_ws + 6;
    v_slots := '{"PG":1,"SG":1,"SF":1,"PF":1,"C":1,"UTIL":1}'::jsonb;
    v_roster_max := 6;
    v_weekly_limit := 3;
    v_draft_status := 'completed';
    v_rounds := 6;
  else
    v_season_end := v_ws + 140;
    v_slots := '{"PG":1,"SG":1,"SF":1,"PF":1,"C":1,"G":1,"F":1,"UTIL":3,"BN":4,"IL":2}'::jsonb;
    v_roster_max := 15;
  end if;

  loop
    v_code := upper(substring(replace(gen_random_uuid()::text, '-', '') from 1 for 6));
    exit when not exists (select 1 from public.leagues where invite_code = v_code);
  end loop;

  insert into public.leagues (
    name, commissioner_id, season, season_start, season_end,
    max_teams, roster_max, weekly_transaction_limit, roster_slots,
    invite_code, draft_status, draft_rounds, game_mode, salary_cap
  ) values (
    trim(p_league_name), v_uid, to_char(v_today, 'YYYY'),
    v_ws, v_season_end,
    p_max_teams, v_roster_max, v_weekly_limit, v_slots,
    v_code, v_draft_status, v_rounds, v_mode, 100
  ) returning id into v_lid;

  insert into public.teams (league_id, user_id, name)
  values (v_lid, v_uid, trim(p_team_name))
  returning id into v_tid;

  return jsonb_build_object('league_id', v_lid, 'team_id', v_tid, 'invite_code', v_code);
end $$;

-- Update join_league_by_code so salary_cap leagues can join without draft_status='pending' and auto-build schedule
create or replace function public.join_league_by_code(
  p_invite_code text,
  p_team_name text
) returns jsonb
language plpgsql security definer set search_path = public as $$
declare
  v_uid    uuid := auth.uid();
  v_league public.leagues%rowtype;
  v_cnt    int;
  v_tid    uuid;
begin
  if v_uid is null then raise exception 'UNAUTHENTICATED' using errcode = '28000'; end if;
  if nullif(trim(p_team_name), '') is null then raise exception 'TEAM_NAME_REQUIRED'; end if;

  select * into v_league from public.leagues
  where invite_code = upper(trim(p_invite_code)) for update;
  if not found then raise exception 'INVITE_CODE_INVALID' using errcode = 'P0001'; end if;

  if exists (select 1 from public.teams where league_id = v_league.id and user_id = v_uid) then
    raise exception 'ALREADY_IN_LEAGUE' using errcode = 'P0001';
  end if;
  if v_league.game_mode <> 'salary_cap' and v_league.draft_status <> 'pending' then
    raise exception 'DRAFT_ALREADY_STARTED' using errcode = 'P0001';
  end if;
  if coalesce((to_jsonb(v_league)->>'is_archived')::boolean, false) then
    raise exception 'LEAGUE_ARCHIVED' using errcode = 'P0001';
  end if;

  select count(*) into v_cnt from public.teams where league_id = v_league.id;
  if v_cnt >= v_league.max_teams then
    raise exception 'LEAGUE_FULL' using errcode = 'P0001';
  end if;

  insert into public.teams (league_id, user_id, name)
  values (v_league.id, v_uid, trim(p_team_name))
  returning id into v_tid;

  if v_league.game_mode = 'salary_cap' and v_cnt + 1 >= 2 then
    perform public._generate_season_schedule(v_league.id);
  end if;

  return jsonb_build_object('league_id', v_league.id, 'team_id', v_tid);
end $$;

-- Player pool with computed salary ($5~$36, requires l14 gp>=3 else season avg)
drop function if exists public.get_salary_cap_pool(uuid, text, text, int, int);
drop function if exists public.get_salary_cap_pool(uuid, text, text, int, int, text);

create or replace function public.get_salary_cap_pool(
  p_league_id uuid,
  p_search text default null,
  p_position text default null,
  p_limit int default 50,
  p_offset int default 0,
  p_tier text default null
) returns table (
  id uuid, nba_person_id int, full_name text, nba_team text, positions text[], status text,
  gp int, pts numeric, reb numeric, ast numeric, stl numeric, blk numeric, tpm numeric, tov numeric,
  salary int, owner_team_id uuid, owner_team_name text
)
language plpgsql stable security definer set search_path = public as $$
begin
  if not public.is_league_member(p_league_id) then raise exception 'FORBIDDEN'; end if;

  return query
  with l14 as (select * from public.player_period_stats(14)),
       ssn as (select * from public.player_period_stats(null)),
       eff as (
         select
           p.id,
           case when coalesce(l.gp, 0) >= 3 then l.gp  else coalesce(s.gp, l.gp, 0) end as gp,
           case when coalesce(l.gp, 0) >= 3 then l.pts else coalesce(s.pts, l.pts, 0) end as pts,
           case when coalesce(l.gp, 0) >= 3 then l.reb else coalesce(s.reb, l.reb, 0) end as reb,
           case when coalesce(l.gp, 0) >= 3 then l.ast else coalesce(s.ast, l.ast, 0) end as ast,
           case when coalesce(l.gp, 0) >= 3 then l.stl else coalesce(s.stl, l.stl, 0) end as stl,
           case when coalesce(l.gp, 0) >= 3 then l.blk else coalesce(s.blk, l.blk, 0) end as blk,
           case when coalesce(l.gp, 0) >= 3 then l.tpm else coalesce(s.tpm, l.tpm, 0) end as tpm,
           case when coalesce(l.gp, 0) >= 3 then l.tov else coalesce(s.tov, l.tov, 0) end as tov
         from public.players p
         left join l14 l on l.player_id = p.id
         left join ssn s on s.player_id = p.id
       ),
       scored as (
         select
           p.id, p.nba_person_id, p.full_name, p.nba_team, p.positions, p.status,
           e.gp, e.pts, e.reb, e.ast, e.stl, e.blk, e.tpm, e.tov,
           public.player_salary(e.pts, e.reb, e.ast, e.stl, e.blk, e.tpm, e.tov) as salary,
           tp.team_id as owner_team_id,
           t.name as owner_team_name
         from public.players p
         join eff e on e.id = p.id
         left join public.team_players tp on tp.league_id = p_league_id and tp.player_id = p.id
         left join public.teams t on t.id = tp.team_id
         where (nullif(trim(p_search), '') is null or p.full_name ilike '%' || trim(p_search) || '%')
           and (nullif(trim(p_position), '') is null or p_position = any(p.positions))
       )
  select * from scored sc
  where (
    nullif(trim(p_tier), '') is null
    or (p_tier = 'S' and sc.salary >= 28)
    or (p_tier = 'A' and sc.salary between 21 and 27)
    or (p_tier = 'B' and sc.salary between 13 and 20)
    or (p_tier = 'C' and sc.salary <= 12)
  )
  order by sc.salary desc, sc.pts desc, sc.full_name
  limit least(greatest(p_limit, 1), 200)
  offset greatest(p_offset, 0);
end $$;

revoke all on function public.get_salary_cap_pool(uuid, text, text, int, int, text) from public, anon;
grant execute on function public.get_salary_cap_pool(uuid, text, text, int, int, text) to authenticated;

-- Save salary cap lineup (S>=28 max 1, A 21..27 max 2, max 3 swaps/week)
create or replace function public.save_salary_cap_roster(
  p_team_id uuid,
  p_lineup jsonb
) returns jsonb
language plpgsql security definer set search_path = public as $$
declare
  v_uid      uuid := auth.uid();
  v_team     public.teams%rowtype;
  v_league   public.leagues%rowtype;
  v_today    date := public.nba_today();
  v_total    int := 0;
  v_count    int := 0;
  v_s_cnt    int := 0;
  v_a_cnt    int := 0;
  v_removed  uuid[];
  v_used     int := 0;
  v_was_over boolean := false;
  v_d        date;
  v_rec      record;
  v_old_lock record;
  v_gid      uuid := gen_random_uuid();
begin
  if v_uid is null then raise exception 'UNAUTHENTICATED' using errcode = '28000'; end if;

  select * into v_team from public.teams where id = p_team_id for update;
  if not found then raise exception 'TEAM_NOT_FOUND'; end if;
  if v_team.user_id <> v_uid then raise exception 'FORBIDDEN'; end if;

  select * into v_league from public.leagues where id = v_team.league_id for update;
  if v_league.game_mode <> 'salary_cap' then raise exception 'NOT_SALARY_CAP_LEAGUE' using errcode = 'P0001'; end if;
  if coalesce((to_jsonb(v_league)->>'is_archived')::boolean, false) then raise exception 'LEAGUE_ARCHIVED' using errcode = 'P0001'; end if;

  -- Validate slots, positions, exclusivity, tiers, and compute server-side total salary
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
      public.player_salary(
        case when coalesce(l.gp, 0) >= 3 then l.pts else coalesce(s.pts, l.pts, 0) end,
        case when coalesce(l.gp, 0) >= 3 then l.reb else coalesce(s.reb, l.reb, 0) end,
        case when coalesce(l.gp, 0) >= 3 then l.ast else coalesce(s.ast, l.ast, 0) end,
        case when coalesce(l.gp, 0) >= 3 then l.stl else coalesce(s.stl, l.stl, 0) end,
        case when coalesce(l.gp, 0) >= 3 then l.blk else coalesce(s.blk, l.blk, 0) end,
        case when coalesce(l.gp, 0) >= 3 then l.tpm else coalesce(s.tpm, l.tpm, 0) end,
        case when coalesce(l.gp, 0) >= 3 then l.tov else coalesce(s.tov, l.tov, 0) end
      ) as sal
    from items i
    join public.players p on p.id = i.player_id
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
  end loop;

  if v_count > 6 then raise exception 'ROSTER_FULL' using errcode = 'P0001'; end if;
  if v_s_cnt > 1 then raise exception 'SALARY_TIER_S_LIMIT' using errcode = 'P0001'; end if;
  if v_a_cnt > 2 then raise exception 'SALARY_TIER_A_LIMIT' using errcode = 'P0001'; end if;
  if v_total > v_league.salary_cap then raise exception 'SALARY_CAP_EXCEEDED' using errcode = 'P0001'; end if;

  -- Check weekly swap limit (only counts players removed from existing roster)
  select array_agg(tp.player_id) into v_removed
  from public.team_players tp
  where tp.team_id = p_team_id
    and not exists (
      select 1 from jsonb_array_elements(coalesce(p_lineup, '[]'::jsonb)) x
      where (x->>'player_id')::uuid = tp.player_id
    );

  if coalesce(array_length(v_removed, 1), 0) > 0 then
    -- Check if existing roster was already over cap or tier limits (allow free downgrade/drop so user isn't soft-locked)
    with l14 as (select * from public.player_period_stats(14)),
         ssn as (select * from public.player_period_stats(null)),
         cur_sal as (
           select public.player_salary(
             case when coalesce(l.gp, 0) >= 3 then l.pts else coalesce(s.pts, l.pts, 0) end,
             case when coalesce(l.gp, 0) >= 3 then l.reb else coalesce(s.reb, l.reb, 0) end,
             case when coalesce(l.gp, 0) >= 3 then l.ast else coalesce(s.ast, l.ast, 0) end,
             case when coalesce(l.gp, 0) >= 3 then l.stl else coalesce(s.stl, l.stl, 0) end,
             case when coalesce(l.gp, 0) >= 3 then l.blk else coalesce(s.blk, l.blk, 0) end,
             case when coalesce(l.gp, 0) >= 3 then l.tpm else coalesce(s.tpm, l.tpm, 0) end,
             case when coalesce(l.gp, 0) >= 3 then l.tov else coalesce(s.tov, l.tov, 0) end
           ) as sal
           from public.team_players tp
           left join l14 l on l.player_id = tp.player_id
           left join ssn s on s.player_id = tp.player_id
           where tp.team_id = p_team_id
         )
    select (
      coalesce(sum(sal), 0) > v_league.salary_cap
      or count(*) filter (where sal >= 28) > 1
      or count(*) filter (where sal between 21 and 27) > 2
    ) into v_was_over
    from cur_sal;

    if not coalesce(v_was_over, false) then
      select count(*) into v_used
      from public.transactions
      where team_id = p_team_id
        and type = 'drop'
        and game_date between v_league.season_start and v_league.season_end;

      if v_used + array_length(v_removed, 1) > coalesce(v_league.weekly_transaction_limit, 3) then
        raise exception 'WEEKLY_LIMIT_REACHED' using errcode = 'P0001';
      end if;
    end if;
  end if;

  -- Check today's game locks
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
      select 1 from jsonb_array_elements(coalesce(p_lineup, '[]'::jsonb)) x
      where (x->>'player_id')::uuid = v_old_lock.player_id
        and (x->>'slot_position') = v_old_lock.slot_position
    ) then
      raise exception 'PLAYER_LOCKED' using errcode = 'P0001';
    end if;
  end loop;

  if exists (
    select 1
    from jsonb_array_elements(coalesce(p_lineup, '[]'::jsonb)) x
    join public.players p on p.id = (x->>'player_id')::uuid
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

  perform set_config('app.bypass_roster_lock', '1', true);

  delete from public.team_players where team_id = p_team_id;
  insert into public.team_players (league_id, team_id, player_id)
  select v_team.league_id, p_team_id, (x->>'player_id')::uuid
  from jsonb_array_elements(coalesce(p_lineup, '[]'::jsonb)) x;

  v_d := v_today;
  while v_d <= v_league.season_end loop
    delete from public.daily_rosters where team_id = p_team_id and game_date = v_d;
    insert into public.daily_rosters (league_id, team_id, player_id, game_date, slot_position, slot_index)
    select v_team.league_id, p_team_id, (x->>'player_id')::uuid, v_d, (x->>'slot_position'), coalesce((x->>'slot_index')::int, 0)
    from jsonb_array_elements(coalesce(p_lineup, '[]'::jsonb)) x;
    v_d := v_d + 1;
  end loop;

  perform set_config('app.bypass_roster_lock', '', true);

  return jsonb_build_object('count', v_count, 'salary', v_total, 'cap', v_league.salary_cap);
end $$;

revoke all on function public.save_salary_cap_roster(uuid, jsonb) from public, anon;
grant execute on function public.save_salary_cap_roster(uuid, jsonb) to authenticated;

-- Quick status check for salary cap compliance (used by MyTeamView / MatchupView alerts)
create or replace function public.get_my_salary_cap_status(p_team_id uuid)
returns jsonb
language plpgsql stable security definer set search_path = public as $$
declare
  v_team   public.teams%rowtype;
  v_league public.leagues%rowtype;
  v_total  int := 0;
  v_s      int := 0;
  v_a      int := 0;
begin
  select * into v_team from public.teams where id = p_team_id;
  if not found then return null; end if;
  if not public.is_league_member(v_team.league_id) then raise exception 'FORBIDDEN'; end if;
  select * into v_league from public.leagues where id = v_team.league_id;
  if v_league.game_mode <> 'salary_cap' then return null; end if;

  with l14 as (select * from public.player_period_stats(14)),
       ssn as (select * from public.player_period_stats(null)),
       cur_sal as (
         select public.player_salary(
           case when coalesce(l.gp, 0) >= 3 then l.pts else coalesce(s.pts, l.pts, 0) end,
           case when coalesce(l.gp, 0) >= 3 then l.reb else coalesce(s.reb, l.reb, 0) end,
           case when coalesce(l.gp, 0) >= 3 then l.ast else coalesce(s.ast, l.ast, 0) end,
           case when coalesce(l.gp, 0) >= 3 then l.stl else coalesce(s.stl, l.stl, 0) end,
           case when coalesce(l.gp, 0) >= 3 then l.blk else coalesce(s.blk, l.blk, 0) end,
           case when coalesce(l.gp, 0) >= 3 then l.tpm else coalesce(s.tpm, l.tpm, 0) end,
           case when coalesce(l.gp, 0) >= 3 then l.tov else coalesce(s.tov, l.tov, 0) end
         ) as sal
         from public.team_players tp
         left join l14 l on l.player_id = tp.player_id
         left join ssn s on s.player_id = tp.player_id
         where tp.team_id = p_team_id
       )
  select
    coalesce(sum(sal), 0),
    count(*) filter (where sal >= 28),
    count(*) filter (where sal between 21 and 27)
  into v_total, v_s, v_a
  from cur_sal;

  return jsonb_build_object(
    'total_salary', v_total,
    'salary_cap', v_league.salary_cap,
    's_count', v_s,
    'a_count', v_a,
    'over_cap', v_total > v_league.salary_cap,
    'over_tier', v_s > 1 or v_a > 2
  );
end $$;

revoke all on function public.get_my_salary_cap_status(uuid) from public, anon;
grant execute on function public.get_my_salary_cap_status(uuid) to authenticated;

-- Auto-heal missing schedule if a 2+ team salary_cap league was joined before 011 ran
create or replace function public.ensure_salary_cap_schedule(p_league_id uuid)
returns boolean
language plpgsql security definer set search_path = public as $$
declare
  v_league public.leagues%rowtype;
  v_cnt    int;
begin
  if not public.is_league_member(p_league_id) then raise exception 'FORBIDDEN'; end if;
  select * into v_league from public.leagues where id = p_league_id;
  if not found or v_league.game_mode <> 'salary_cap' then return false; end if;
  if exists (select 1 from public.matchups where league_id = p_league_id) then return false; end if;
  select count(*) into v_cnt from public.teams where league_id = p_league_id;
  if v_cnt < 2 then return false; end if;
  perform public._generate_season_schedule(p_league_id);
  return true;
end $$;

revoke all on function public.ensure_salary_cap_schedule(uuid) from public, anon;
grant execute on function public.ensure_salary_cap_schedule(uuid) to authenticated;

notify pgrst, 'reload schema';
