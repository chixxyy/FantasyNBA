-- 013_three_player_and_leave.sql
-- 1) Allow 2, 3, 4 players in all modes (3-player 1-week sprint/salary_cap uses 3-way round-robin)
-- 2) Allow non-commissioner players to freely leave a league (leave_league)

alter table public.matchups drop constraint if exists matchups_league_id_week_start_team_a_id_key;
alter table public.matchups drop constraint if exists matchups_league_id_week_start_team_b_id_key;
alter table public.matchups drop constraint if exists matchups_league_week_pair_key;
alter table public.matchups add constraint matchups_league_week_pair_key
  unique (league_id, week_start, team_a_id, team_b_id);

create or replace function public._generate_season_schedule(p_league_id uuid)
returns int
language plpgsql security definer set search_path = public as $$
declare
  v_league  public.leagues%rowtype;
  v_teams   uuid[];
  v_n       int;
  v_arr     uuid[];
  v_rot     uuid[];
  v_week    date;
  v_wend    date;
  v_r       int := 0;
  v_i       int;
  v_j       int;
  v_a       uuid;
  v_b       uuid;
  v_cnt     int := 0;
begin
  select * into v_league from public.leagues where id = p_league_id;
  select array_agg(id order by created_at) into v_teams from public.teams where league_id = p_league_id;
  v_n := coalesce(array_length(v_teams, 1), 0);
  if v_n < 2 then return 0; end if;

  delete from public.matchups where league_id = p_league_id;

  v_week := date_trunc('week', v_league.season_start::timestamp)::date;

  -- 3-player 1-week sprint / salary_cap: full 3-way round-robin in the single week (zero bye)
  if v_n = 3 and v_league.game_mode in ('sprint', 'salary_cap') then
    v_wend := least(v_week + 6, v_league.season_end);
    for v_i in 1 .. 2 loop
      for v_j in (v_i + 1) .. 3 loop
        insert into public.matchups (league_id, week_start, week_end, team_a_id, team_b_id)
        values (p_league_id, v_week, v_wend, v_teams[v_i], v_teams[v_j]);
        v_cnt := v_cnt + 1;
      end loop;
    end loop;
    return v_cnt;
  end if;

  -- Circle method: pad with NULL if odd number of teams
  v_arr := v_teams;
  if v_n % 2 = 1 then
    v_arr := v_arr || null::uuid;
    v_n := v_n + 1;
  end if;

  while v_week <= v_league.season_end loop
    v_wend := least(v_week + 6, v_league.season_end);

    v_rot := array[v_arr[1]];
    for v_i in 2 .. v_n loop
      v_rot := v_rot || v_arr[2 + ((v_i - 2 + v_r) % (v_n - 1))];
    end loop;

    for v_i in 1 .. (v_n / 2) loop
      v_a := v_rot[v_i];
      v_b := v_rot[v_n + 1 - v_i];
      if v_a is not null and v_b is not null then
        if v_r % 2 = 1 then
          insert into public.matchups (league_id, week_start, week_end, team_a_id, team_b_id)
          values (p_league_id, v_week, v_wend, v_b, v_a);
        else
          insert into public.matchups (league_id, week_start, week_end, team_a_id, team_b_id)
          values (p_league_id, v_week, v_wend, v_a, v_b);
        end if;
        v_cnt := v_cnt + 1;
      end if;
    end loop;

    v_r := v_r + 1;
    v_week := v_week + 7;
  end loop;

  return v_cnt;
end $$;

-- Re-allow 2, 3, 4 players in all modes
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

-- Allow non-commissioner member to leave a league freely
create or replace function public.leave_league(p_league_id uuid)
returns void
language plpgsql security definer set search_path = public as $$
declare
  v_uid    uuid := auth.uid();
  v_league public.leagues%rowtype;
  v_team   public.teams%rowtype;
  v_cnt    int;
begin
  if v_uid is null then raise exception 'UNAUTHENTICATED' using errcode = '28000'; end if;

  select * into v_league from public.leagues where id = p_league_id for update;
  if not found then raise exception 'LEAGUE_NOT_FOUND'; end if;
  if v_league.commissioner_id = v_uid then raise exception 'COMMISSIONER_CANNOT_LEAVE' using errcode = 'P0001'; end if;
  if coalesce((to_jsonb(v_league)->>'is_archived')::boolean, false) then raise exception 'LEAGUE_ARCHIVED' using errcode = 'P0001'; end if;
  if v_league.draft_status = 'active' then raise exception 'DRAFT_IN_PROGRESS' using errcode = 'P0001'; end if;

  select * into v_team from public.teams where league_id = p_league_id and user_id = v_uid for update;
  if not found then raise exception 'NOT_IN_LEAGUE' using errcode = 'P0001'; end if;

  perform set_config('app.bypass_roster_lock', '1', true);

  delete from public.daily_rosters where team_id = v_team.id;
  delete from public.team_players where team_id = v_team.id;
  delete from public.transactions where team_id = v_team.id;
  delete from public.trades where proposer_team_id = v_team.id or receiver_team_id = v_team.id;
  delete from public.draft_picks where team_id = v_team.id;
  delete from public.matchups where team_a_id = v_team.id or team_b_id = v_team.id;
  delete from public.teams where id = v_team.id;

  if v_league.game_mode = 'salary_cap' then
    select count(*) into v_cnt from public.teams where league_id = p_league_id;
    if v_cnt >= 2 then
      perform public._generate_season_schedule(p_league_id);
    end if;
  end if;

  perform set_config('app.bypass_roster_lock', '', true);
end $$;

revoke all on function public.leave_league(uuid) from public, anon;
grant execute on function public.leave_league(uuid) to authenticated;

notify pgrst, 'reload schema';
