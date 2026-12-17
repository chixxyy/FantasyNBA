-- 010_sprint_league_mode.sql
-- Add game_mode to leagues ('standard' | 'sprint' | 'salary_cap') and support 1-week sprint leagues

alter table public.leagues
  add column if not exists game_mode text not null default 'standard'
  check (game_mode in ('standard', 'sprint', 'salary_cap'));

drop function if exists public.create_league_and_team(text, text, smallint, smallint, smallint);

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
  v_uid        uuid := auth.uid();
  v_today      date := public.nba_today();
  v_ws         date := date_trunc('week', public.nba_today()::timestamp)::date;
  v_mode       text := coalesce(nullif(trim(p_game_mode), ''), 'standard');
  v_season_end date;
  v_slots      jsonb;
  v_roster_max int;
  v_code       text;
  v_lid        uuid;
  v_tid        uuid;
begin
  if v_uid is null then raise exception 'UNAUTHENTICATED' using errcode = '28000'; end if;
  if nullif(trim(p_league_name), '') is null then raise exception 'LEAGUE_NAME_REQUIRED'; end if;
  if nullif(trim(p_team_name), '') is null then raise exception 'TEAM_NAME_REQUIRED'; end if;
  if v_mode not in ('standard', 'sprint') then
    raise exception 'INVALID_GAME_MODE' using errcode = 'P0001';
  end if;

  if v_mode = 'sprint' then
    v_season_end := v_ws + 6;
    v_slots := '{"PG":1,"SG":1,"SF":1,"PF":1,"C":1,"UTIL":1,"BN":1}'::jsonb;
    v_roster_max := greatest(p_draft_rounds::int + 1, 7);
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
    invite_code, draft_status, draft_rounds, game_mode
  ) values (
    trim(p_league_name), v_uid, to_char(v_today, 'YYYY'),
    v_ws, v_season_end,
    p_max_teams, v_roster_max, p_weekly_limit, v_slots,
    v_code, 'pending', p_draft_rounds, v_mode
  ) returning id into v_lid;

  insert into public.teams (league_id, user_id, name)
  values (v_lid, v_uid, trim(p_team_name))
  returning id into v_tid;

  return jsonb_build_object('league_id', v_lid, 'team_id', v_tid, 'invite_code', v_code);
end $$;

revoke all on function public.create_league_and_team(text, text, smallint, smallint, smallint, text) from public, anon;
grant execute on function public.create_league_and_team(text, text, smallint, smallint, smallint, text) to authenticated;

notify pgrst, 'reload schema';
