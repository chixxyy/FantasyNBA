-- 016_playoff_salary_cap_options.sql
-- Add 2-week round option and active_teams_only (playoff/un-eliminated filter) for Salary Cap leagues.

alter table public.leagues
  add column if not exists active_teams_only boolean not null default false;

drop function if exists public.create_league_and_team(text, text, smallint, smallint, smallint, text);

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
  if v_mode not in ('standard', 'sprint', 'salary_cap') then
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

-- Filter out teams with no upcoming schedule in the next 14 days when league.active_teams_only is true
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
declare
  v_active_only boolean := false;
  v_today       date := public.nba_today();
begin
  if not public.is_league_member(p_league_id) then raise exception 'FORBIDDEN'; end if;
  select coalesce(l.active_teams_only, false) into v_active_only from public.leagues l where l.id = p_league_id;

  return query
  with l14 as (select * from public.player_period_stats(14)),
       ssn as (select * from public.player_period_stats(null)),
       active_teams as (
         select g.home_team as abbr from public.nba_games g
         where g.game_date between v_today and v_today + 13 and g.status <> 'postponed'
         union
         select g.away_team as abbr from public.nba_games g
         where g.game_date between v_today and v_today + 13 and g.status <> 'postponed'
       ),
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
           and (not v_active_only or p.nba_team in (select abbr from active_teams))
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

notify pgrst, 'reload schema';
