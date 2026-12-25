-- 017_pickem_mode.sql
-- Team Wins Pick'em mode ('pickem'): pick up to 2 NBA teams per week (shared picks allowed),
-- earn 1 point per real NBA win from pick_date through week_end, cumulative through playoffs.

alter table public.leagues drop constraint if exists leagues_game_mode_check;
alter table public.leagues add constraint leagues_game_mode_check
  check (game_mode in ('standard', 'sprint', 'salary_cap', 'pickem'));

create table if not exists public.team_picks (
  id uuid primary key default gen_random_uuid(),
  league_id uuid not null references public.leagues (id) on delete cascade,
  team_id uuid not null references public.teams (id) on delete cascade,
  week_start date not null,
  pick_date date not null default public.nba_today(),
  nba_team text not null,
  created_at timestamptz not null default now(),
  unique (team_id, week_start, pick_date, nba_team)
);
alter table public.team_picks drop constraint if exists team_picks_team_id_week_start_nba_team_key;
alter table public.team_picks drop constraint if exists team_picks_team_week_date_team_key;
alter table public.team_picks add constraint team_picks_team_week_date_team_key unique (team_id, week_start, pick_date, nba_team);
create index if not exists team_picks_league_week_idx on public.team_picks (league_id, week_start);

alter table public.team_picks enable row level security;
drop policy if exists team_picks_select on public.team_picks;
create policy team_picks_select on public.team_picks for select to authenticated
  using (public.is_league_member(league_id));

-- Update create_league_and_team to support 'pickem'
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
  v_weeks        int  := greatest(1, least(coalesce(p_weeks, 1)::int, 2));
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

-- Update join_league_by_code to allow joining 'pickem' leagues anytime before archive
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
  if v_league.game_mode not in ('salary_cap', 'pickem') and v_league.draft_status <> 'pending' then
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

-- Save weekly NBA team picks (per game_date + nba_team; locked only for that specific date's game)
drop function if exists public.save_team_picks(uuid, date, text[]);
create or replace function public.save_team_picks(
  p_team_id uuid,
  p_week_start date,
  p_picks jsonb
) returns void
language plpgsql security definer set search_path = public as $$
declare
  v_uid      uuid := auth.uid();
  v_team     public.teams%rowtype;
  v_league   public.leagues%rowtype;
  v_today    date := public.nba_today();
  v_cur_ws   date := date_trunc('week', public.nba_today()::timestamp)::date;
  v_wend     date := p_week_start + 6;
  v_cnt      int;
  v_old      record;
  v_new      record;
begin
  if v_uid is null then raise exception 'UNAUTHENTICATED' using errcode = '28000'; end if;
  select * into v_team from public.teams where id = p_team_id for update;
  if not found then raise exception 'TEAM_NOT_FOUND'; end if;
  if v_team.user_id <> v_uid then raise exception 'FORBIDDEN'; end if;

  select * into v_league from public.leagues where id = v_team.league_id;
  if v_league.game_mode <> 'pickem' then raise exception 'INVALID_GAME_MODE' using errcode = 'P0001'; end if;
  if coalesce((to_jsonb(v_league)->>'is_archived')::boolean, false) then raise exception 'LEAGUE_ARCHIVED' using errcode = 'P0001'; end if;
  if p_week_start < v_cur_ws then raise exception 'DATE_NOT_EDITABLE' using errcode = 'P0001'; end if;

  create temp table _new_picks (
    pick_date date not null,
    nba_team text not null
  ) on commit drop;

  insert into _new_picks (pick_date, nba_team)
  select distinct x.pick_date, upper(trim(x.nba_team))
  from jsonb_to_recordset(coalesce(p_picks, '[]'::jsonb)) as x(pick_date date, nba_team text)
  where x.pick_date between p_week_start and v_wend
    and nullif(trim(x.nba_team), '') is not null;

  select count(*) into v_cnt from _new_picks;
  if v_cnt > coalesce(v_league.weekly_transaction_limit, 2) then
    raise exception 'WEEKLY_LIMIT_REACHED' using errcode = 'P0001';
  end if;

  -- Existing picks whose game on that specific pick_date already started cannot be removed
  for v_old in
    select tp.pick_date, tp.nba_team
    from public.team_picks tp
    where tp.team_id = p_team_id and tp.week_start = p_week_start
  loop
    if not exists (
      select 1 from _new_picks np where np.pick_date = v_old.pick_date and np.nba_team = v_old.nba_team
    ) and exists (
      select 1 from public.nba_games g
      where g.game_date = v_old.pick_date
        and (g.home_team = v_old.nba_team or g.away_team = v_old.nba_team)
        and g.start_time_utc <= now()
    ) then
      raise exception 'PLAYER_LOCKED' using errcode = 'P0001';
    end if;
  end loop;

  -- Newly added picks cannot be for a game that already started
  for v_new in
    select np.pick_date, np.nba_team
    from _new_picks np
    where not exists (
      select 1 from public.team_picks tp
      where tp.team_id = p_team_id
        and tp.week_start = p_week_start
        and tp.pick_date = np.pick_date
        and tp.nba_team = np.nba_team
    )
  loop
    if v_new.pick_date < v_today or exists (
      select 1 from public.nba_games g
      where g.game_date = v_new.pick_date
        and (g.home_team = v_new.nba_team or g.away_team = v_new.nba_team)
        and g.start_time_utc <= now()
    ) then
      raise exception 'ADD_PLAYER_LOCKED' using errcode = 'P0001';
    end if;
  end loop;

  delete from public.team_picks tp
  where tp.team_id = p_team_id
    and tp.week_start = p_week_start
    and not exists (
      select 1 from _new_picks np where np.pick_date = tp.pick_date and np.nba_team = tp.nba_team
    );

  insert into public.team_picks (league_id, team_id, week_start, pick_date, nba_team)
  select v_team.league_id, p_team_id, p_week_start, np.pick_date, np.nba_team
  from _new_picks np
  on conflict (team_id, week_start, pick_date, nba_team) do nothing;
end $$;

revoke all on function public.save_team_picks(uuid, date, jsonb) from public, anon;
grant execute on function public.save_team_picks(uuid, date, jsonb) to authenticated;

-- Pick'em board: weekly NBA team schedule/wins + league standings
create or replace function public.get_pickem_board(
  p_league_id uuid,
  p_week_start date default null
) returns jsonb
language plpgsql stable security definer set search_path = public as $$
declare
  v_league public.leagues%rowtype;
  v_ws     date := coalesce(p_week_start, date_trunc('week', public.nba_today()::timestamp)::date);
  v_we     date := v_ws + 6;
  v_today  date := public.nba_today();
  v_teams  jsonb;
  v_games  jsonb;
  v_stand  jsonb;
begin
  if not public.is_league_member(p_league_id) then raise exception 'FORBIDDEN'; end if;
  select * into v_league from public.leagues where id = p_league_id;

  with week_games as (
    select
      g.id,
      g.game_date,
      g.home_team,
      g.away_team,
      g.status,
      g.start_time_utc,
      coalesce(sum(s.pts) filter (where p.nba_team = g.home_team), 0) as home_score,
      coalesce(sum(s.pts) filter (where p.nba_team = g.away_team), 0) as away_score
    from public.nba_games g
    left join public.player_game_stats s on s.game_id = g.id
    left join public.players p on p.id = s.player_id
    where g.game_date between v_ws and v_we and g.status <> 'postponed'
    group by g.id
  ),
  all_abbrs as (
    select distinct home_team as abbr from week_games
    union
    select distinct away_team as abbr from week_games
  ),
  team_sched as (
    select
      a.abbr,
      count(*) filter (where g.home_team = a.abbr or g.away_team = a.abbr)::int as total_games,
      count(*) filter (
        where g.status = 'final' and (
          (g.home_team = a.abbr and g.home_score > g.away_score)
          or (g.away_team = a.abbr and g.away_score > g.home_score)
        )
      )::int as wins,
      count(*) filter (where g.start_time_utc > now())::int as upcoming_games,
      bool_or(g.game_date = v_today and g.start_time_utc <= now()) as locked_today
    from all_abbrs a
    join week_games g on g.home_team = a.abbr or g.away_team = a.abbr
    group by a.abbr
  )
  select coalesce(
    jsonb_agg(
      jsonb_build_object(
        'abbr', abbr,
        'total_games', total_games,
        'wins', wins,
        'upcoming_games', upcoming_games,
        'locked_today', coalesce(locked_today, false)
      )
      order by total_games desc, abbr
    ),
    '[]'::jsonb
  )
  into v_teams
  from team_sched;

  with wg as (
    select
      g.id,
      g.game_date,
      g.start_time_utc,
      g.home_team,
      g.away_team,
      g.status,
      coalesce(sum(s.pts) filter (where p.nba_team = g.home_team), 0) as home_score,
      coalesce(sum(s.pts) filter (where p.nba_team = g.away_team), 0) as away_score
    from public.nba_games g
    left join public.player_game_stats s on s.game_id = g.id
    left join public.players p on p.id = s.player_id
    where g.game_date between v_ws and v_we and g.status <> 'postponed'
    group by g.id
  )
  select coalesce(
    jsonb_agg(
      jsonb_build_object(
        'id', id,
        'game_date', game_date,
        'start_time_utc', start_time_utc,
        'home_team', home_team,
        'away_team', away_team,
        'status', status,
        'home_score', home_score,
        'away_score', away_score,
        'locked', start_time_utc <= now()
      )
      order by game_date, start_time_utc, home_team
    ),
    '[]'::jsonb
  )
  into v_games
  from wg;

  with final_scores as (
    select
      g.id,
      g.game_date,
      g.home_team,
      g.away_team,
      coalesce(sum(s.pts) filter (where p.nba_team = g.home_team), 0) as home_score,
      coalesce(sum(s.pts) filter (where p.nba_team = g.away_team), 0) as away_score
    from public.nba_games g
    left join public.player_game_stats s on s.game_id = g.id
    left join public.players p on p.id = s.player_id
    where g.status = 'final'
      and g.game_date between v_league.season_start and v_league.season_end
    group by g.id
  ),
  pick_wins as (
    select
      tp.team_id,
      tp.week_start,
      tp.nba_team,
      tp.pick_date,
      count(g.id) filter (
        where (g.home_team = tp.nba_team and g.home_score > g.away_score)
           or (g.away_team = tp.nba_team and g.away_score > g.home_score)
      )::int as wins,
      count(g.id) filter (
        where (g.home_team = tp.nba_team and g.home_score < g.away_score)
           or (g.away_team = tp.nba_team and g.away_score < g.home_score)
      )::int as losses
    from public.team_picks tp
    left join final_scores g
      on g.game_date = tp.pick_date
     and (g.home_team = tp.nba_team or g.away_team = tp.nba_team)
    where tp.league_id = p_league_id
    group by tp.team_id, tp.week_start, tp.nba_team, tp.pick_date
  ),
  week_picks as (
    select
      pw.team_id,
      jsonb_agg(
        jsonb_build_object(
          'nba_team', pw.nba_team,
          'pick_date', pw.pick_date,
          'wins', pw.wins,
          'losses', pw.losses,
          'locked', exists (
            select 1 from public.nba_games g
            where g.game_date = pw.pick_date
              and (g.home_team = pw.nba_team or g.away_team = pw.nba_team)
              and g.start_time_utc <= now()
          )
        )
        order by pw.pick_date, pw.nba_team
      ) as picks,
      sum(pw.wins)::int as week_wins,
      sum(pw.losses)::int as week_losses
    from pick_wins pw
    where pw.week_start = v_ws
    group by pw.team_id
  ),
  season_totals as (
    select
      team_id,
      sum(wins)::int as total_wins,
      sum(losses)::int as total_losses
    from pick_wins
    group by team_id
  )
  select coalesce(
    jsonb_agg(
      jsonb_build_object(
        'team_id', tm.id,
        'team_name', tm.name,
        'week_wins', coalesce(wp.week_wins, 0),
        'week_losses', coalesce(wp.week_losses, 0),
        'total_wins', coalesce(st.total_wins, 0),
        'total_losses', coalesce(st.total_losses, 0),
        'picks', coalesce(wp.picks, '[]'::jsonb)
      )
      order by coalesce(st.total_wins, 0) desc, coalesce(st.total_losses, 0) asc, coalesce(wp.week_wins, 0) desc, tm.created_at
    ),
    '[]'::jsonb
  )
  into v_stand
  from public.teams tm
  left join week_picks wp on wp.team_id = tm.id
  left join season_totals st on st.team_id = tm.id
  where tm.league_id = p_league_id;

  return jsonb_build_object(
    'week_start', v_ws,
    'week_end', v_we,
    'nba_teams', v_teams,
    'games', v_games,
    'standings', v_stand
  );
end $$;

revoke all on function public.get_pickem_board(uuid, date) from public, anon;
grant execute on function public.get_pickem_board(uuid, date) to authenticated;

-- Upgrade existing pickem leagues from 2/week to 4/week for per-game picking
update public.leagues
set weekly_transaction_limit = 4
where game_mode = 'pickem' and weekly_transaction_limit = 2;

notify pgrst, 'reload schema';
