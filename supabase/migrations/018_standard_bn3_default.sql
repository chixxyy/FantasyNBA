-- 018_standard_bn3_default.sql
-- Restore standard league default BN slots from 4 back to 3 (10 starters + 3 BN + 2 IL = 15 slots).
-- Healthy overflow players (14th/15th) are still allowed in save_lineup (BN up to index 7) and rendered dynamically.

update public.leagues
set roster_slots = jsonb_set(roster_slots, '{BN}', '3')
where game_mode = 'standard'
  and coalesce((roster_slots ->> 'BN')::int, 0) = 4;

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

notify pgrst, 'reload schema';
