-- 004_lobby_draft_standings.sql
-- Phase 4: League lobby (invite code), live Snake Draft, auto season schedule, standings

-- ------------------------------------------------------------
-- 1. Extend leagues & add draft_picks
-- ------------------------------------------------------------
alter table public.leagues
  add column if not exists invite_code text unique default upper(substring(replace(gen_random_uuid()::text, '-', '') from 1 for 6)),
  add column if not exists draft_status text not null default 'completed'
    check (draft_status in ('pending','active','completed')),
  add column if not exists draft_order uuid[] not null default '{}',
  add column if not exists draft_rounds smallint not null default 12
    check (draft_rounds between 1 and 15);

create table if not exists public.draft_picks (
  id uuid primary key default gen_random_uuid(),
  league_id uuid not null references public.leagues (id) on delete cascade,
  pick_number int not null check (pick_number >= 1),
  round int not null check (round >= 1),
  team_id uuid not null references public.teams (id) on delete cascade,
  player_id uuid not null references public.players (id) on delete restrict,
  picked_at timestamptz not null default now(),
  unique (league_id, pick_number),
  unique (league_id, player_id)
);
create index if not exists draft_picks_league_idx on public.draft_picks (league_id, pick_number);

alter table public.draft_picks enable row level security;
create policy draft_picks_select on public.draft_picks for select to authenticated
  using (public.is_league_member(league_id));

alter publication supabase_realtime add table public.draft_picks, public.leagues, public.teams;

-- ------------------------------------------------------------
-- 2. Season schedule generator (round-robin, Mon-Sun weeks)
-- ------------------------------------------------------------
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
  v_a       uuid;
  v_b       uuid;
  v_cnt     int := 0;
begin
  select * into v_league from public.leagues where id = p_league_id;
  select array_agg(id order by created_at) into v_teams from public.teams where league_id = p_league_id;
  v_n := coalesce(array_length(v_teams, 1), 0);
  if v_n < 2 then return 0; end if;

  delete from public.matchups where league_id = p_league_id;

  -- Circle method: pad with NULL if odd number of teams
  v_arr := v_teams;
  if v_n % 2 = 1 then
    v_arr := v_arr || null::uuid;
    v_n := v_n + 1;
  end if;

  v_week := date_trunc('week', v_league.season_start::timestamp)::date;
  while v_week <= v_league.season_end loop
    v_wend := least(v_week + 6, v_league.season_end);

    -- build rotated array for round v_r
    v_rot := array[v_arr[1]];
    for v_i in 2 .. v_n loop
      v_rot := v_rot || v_arr[2 + ((v_i - 2 + v_r) % (v_n - 1))];
    end loop;

    for v_i in 1 .. (v_n / 2) loop
      v_a := v_rot[v_i];
      v_b := v_rot[v_n + 1 - v_i];
      if v_a is not null and v_b is not null then
        -- alternate home/away each round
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
revoke all on function public._generate_season_schedule(uuid) from public, anon, authenticated;

-- ------------------------------------------------------------
-- 3. Create league & join by invite code
-- ------------------------------------------------------------
create or replace function public.create_league_and_team(
  p_league_name text,
  p_team_name text,
  p_max_teams smallint default 2,
  p_draft_rounds smallint default 12,
  p_weekly_limit smallint default 7
) returns jsonb
language plpgsql security definer set search_path = public as $$
declare
  v_uid   uuid := auth.uid();
  v_today date := public.nba_today();
  v_ws    date := date_trunc('week', public.nba_today()::timestamp)::date;
  v_code  text;
  v_lid   uuid;
  v_tid   uuid;
begin
  if v_uid is null then raise exception 'UNAUTHENTICATED' using errcode = '28000'; end if;
  if nullif(trim(p_league_name), '') is null then raise exception 'LEAGUE_NAME_REQUIRED'; end if;
  if nullif(trim(p_team_name), '') is null then raise exception 'TEAM_NAME_REQUIRED'; end if;

  loop
    v_code := upper(substring(replace(gen_random_uuid()::text, '-', '') from 1 for 6));
    exit when not exists (select 1 from public.leagues where invite_code = v_code);
  end loop;

  insert into public.leagues (
    name, commissioner_id, season, season_start, season_end,
    max_teams, weekly_transaction_limit, invite_code, draft_status, draft_rounds
  ) values (
    trim(p_league_name), v_uid, to_char(v_today, 'YYYY'),
    v_ws, v_ws + 140,
    p_max_teams, p_weekly_limit, v_code, 'pending', p_draft_rounds
  ) returning id into v_lid;

  insert into public.teams (league_id, user_id, name)
  values (v_lid, v_uid, trim(p_team_name))
  returning id into v_tid;

  return jsonb_build_object('league_id', v_lid, 'team_id', v_tid, 'invite_code', v_code);
end $$;
revoke all on function public.create_league_and_team(text, text, smallint, smallint, smallint) from public, anon;
grant execute on function public.create_league_and_team(text, text, smallint, smallint, smallint) to authenticated;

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
  if v_league.draft_status <> 'pending' then
    raise exception 'DRAFT_ALREADY_STARTED' using errcode = 'P0001';
  end if;

  select count(*) into v_cnt from public.teams where league_id = v_league.id;
  if v_cnt >= v_league.max_teams then
    raise exception 'LEAGUE_FULL' using errcode = 'P0001';
  end if;

  insert into public.teams (league_id, user_id, name)
  values (v_league.id, v_uid, trim(p_team_name))
  returning id into v_tid;

  return jsonb_build_object('league_id', v_league.id, 'team_id', v_tid);
end $$;
revoke all on function public.join_league_by_code(text, text) from public, anon;
grant execute on function public.join_league_by_code(text, text) to authenticated;

-- ------------------------------------------------------------
-- 4. Snake Draft RPCs
-- ------------------------------------------------------------
create or replace function public.start_draft(p_league_id uuid)
returns uuid[]
language plpgsql security definer set search_path = public as $$
declare
  v_league public.leagues%rowtype;
  v_order  uuid[];
begin
  if auth.uid() is null then raise exception 'UNAUTHENTICATED' using errcode = '28000'; end if;
  select * into v_league from public.leagues where id = p_league_id for update;
  if not found then raise exception 'LEAGUE_NOT_FOUND'; end if;
  if v_league.commissioner_id <> auth.uid() then raise exception 'FORBIDDEN'; end if;
  if v_league.draft_status <> 'pending' then raise exception 'DRAFT_ALREADY_STARTED'; end if;

  select array_agg(id order by random()) into v_order
  from public.teams where league_id = p_league_id;
  if coalesce(array_length(v_order, 1), 0) < 2 then
    raise exception 'NEED_TWO_TEAMS' using errcode = 'P0001';
  end if;

  update public.leagues
  set draft_status = 'active', draft_order = v_order
  where id = p_league_id;

  return v_order;
end $$;
revoke all on function public.start_draft(uuid) from public, anon;
grant execute on function public.start_draft(uuid) to authenticated;

create or replace function public._finalize_draft(p_league_id uuid)
returns void
language plpgsql security definer set search_path = public as $$
declare
  t record;
  d int;
begin
  update public.leagues set draft_status = 'completed' where id = p_league_id;
  for t in select id from public.teams where league_id = p_league_id loop
    for d in 0 .. 7 loop
      perform public._materialize_team_roster(t.id, public.nba_today() + d);
    end loop;
  end loop;
  perform public._generate_season_schedule(p_league_id);
end $$;
revoke all on function public._finalize_draft(uuid) from public, anon, authenticated;

create or replace function public.make_draft_pick(p_league_id uuid, p_player_id uuid)
returns jsonb
language plpgsql security definer set search_path = public as $$
declare
  v_uid      uuid := auth.uid();
  v_league   public.leagues%rowtype;
  v_num      int;
  v_picked   int;
  v_pick_no  int;
  v_round    int;
  v_pos      int;
  v_turn_tid uuid;
  v_total    int;
begin
  if v_uid is null then raise exception 'UNAUTHENTICATED' using errcode = '28000'; end if;

  select * into v_league from public.leagues where id = p_league_id for update;
  if not found then raise exception 'LEAGUE_NOT_FOUND'; end if;
  if v_league.draft_status <> 'active' then raise exception 'DRAFT_NOT_ACTIVE' using errcode = 'P0001'; end if;

  v_num := array_length(v_league.draft_order, 1);
  v_total := v_num * v_league.draft_rounds;

  select count(*) into v_picked from public.draft_picks where league_id = p_league_id;
  v_pick_no := v_picked + 1;
  if v_pick_no > v_total then raise exception 'DRAFT_COMPLETED'; end if;

  v_round := ((v_pick_no - 1) / v_num) + 1; -- 1-based
  v_pos := (v_pick_no - 1) % v_num;        -- 0-based
  if (v_round % 2) = 0 then
    v_pos := (v_num - 1) - v_pos;          -- snake reverse on even rounds
  end if;
  v_turn_tid := v_league.draft_order[v_pos + 1];

  if not exists (select 1 from public.teams where id = v_turn_tid and user_id = v_uid) then
    raise exception 'NOT_YOUR_TURN' using errcode = 'P0001';
  end if;

  if exists (select 1 from public.draft_picks where league_id = p_league_id and player_id = p_player_id) then
    raise exception 'PLAYER_ALREADY_DRAFTED' using errcode = 'P0001';
  end if;

  insert into public.draft_picks (league_id, pick_number, round, team_id, player_id)
  values (p_league_id, v_pick_no, v_round, v_turn_tid, p_player_id);

  insert into public.team_players (league_id, team_id, player_id)
  values (p_league_id, v_turn_tid, p_player_id);

  if v_pick_no = v_total then
    perform public._finalize_draft(p_league_id);
  end if;

  return jsonb_build_object(
    'pick_number', v_pick_no,
    'round', v_round,
    'team_id', v_turn_tid,
    'completed', v_pick_no = v_total
  );
end $$;
revoke all on function public.make_draft_pick(uuid, uuid) from public, anon;
grant execute on function public.make_draft_pick(uuid, uuid) to authenticated;

-- Commissioner shortcut: auto-pick remaining rounds (ordered by season PTS)
create or replace function public.auto_finish_draft(p_league_id uuid)
returns int
language plpgsql security definer set search_path = public as $$
declare
  v_league   public.leagues%rowtype;
  v_num      int;
  v_total    int;
  v_picked   int;
  v_pick_no  int;
  v_round    int;
  v_pos      int;
  v_turn_tid uuid;
  v_pid      uuid;
  v_done     int := 0;
begin
  if auth.uid() is null then raise exception 'UNAUTHENTICATED' using errcode = '28000'; end if;
  select * into v_league from public.leagues where id = p_league_id for update;
  if not found then raise exception 'LEAGUE_NOT_FOUND'; end if;
  if v_league.commissioner_id <> auth.uid() then raise exception 'FORBIDDEN'; end if;

  if v_league.draft_status = 'pending' then
    select array_agg(id order by random()) into v_league.draft_order
    from public.teams where league_id = p_league_id;
    if coalesce(array_length(v_league.draft_order, 1), 0) < 2 then
      raise exception 'NEED_TWO_TEAMS' using errcode = 'P0001';
    end if;
    update public.leagues set draft_status = 'active', draft_order = v_league.draft_order where id = p_league_id;
  elsif v_league.draft_status = 'completed' then
    return 0;
  end if;

  v_num := array_length(v_league.draft_order, 1);
  v_total := v_num * v_league.draft_rounds;
  select count(*) into v_picked from public.draft_picks where league_id = p_league_id;

  for v_pick_no in (v_picked + 1) .. v_total loop
    v_round := ((v_pick_no - 1) / v_num) + 1;
    v_pos := (v_pick_no - 1) % v_num;
    if (v_round % 2) = 0 then v_pos := (v_num - 1) - v_pos; end if;
    v_turn_tid := v_league.draft_order[v_pos + 1];

    select p.id into v_pid
    from public.players p
    left join public.player_period_stats(null) st on st.player_id = p.id
    where not exists (select 1 from public.team_players tp where tp.league_id = p_league_id and tp.player_id = p.id)
    order by coalesce(st.pts, 0) desc, p.full_name
    limit 1;

    exit when v_pid is null;

    insert into public.draft_picks (league_id, pick_number, round, team_id, player_id)
    values (p_league_id, v_pick_no, v_round, v_turn_tid, v_pid);
    insert into public.team_players (league_id, team_id, player_id)
    values (p_league_id, v_turn_tid, v_pid);
    v_done := v_done + 1;
  end loop;

  perform public._finalize_draft(p_league_id);
  return v_done;
end $$;
revoke all on function public.auto_finish_draft(uuid) from public, anon;
grant execute on function public.auto_finish_draft(uuid) to authenticated;

-- ------------------------------------------------------------
-- 5. Standings RPC
-- Aggregates category W-L-T across completed/started weeks up to nba_today()
-- ------------------------------------------------------------
create or replace function public.get_league_standings(p_league_id uuid)
returns table (
  team_id uuid,
  team_name text,
  cat_wins int,
  cat_losses int,
  cat_ties int,
  win_pct numeric
)
language plpgsql stable set search_path = public as $$
begin
  if not public.is_league_member(p_league_id) then raise exception 'FORBIDDEN'; end if;

  return query
  with m_done as (
    select id, team_a_id, team_b_id
    from public.matchups
    where league_id = p_league_id
      and week_start <= public.nba_today()
  ),
  scores as (
    select m.team_a_id, m.team_b_id,
           (s -> 'score' ->> 'team_a_wins')::int as aw,
           (s -> 'score' ->> 'team_b_wins')::int as bw,
           (s -> 'score' ->> 'ties')::int        as tw
    from m_done m,
         lateral public.get_weekly_matchup_scores(m.id) s
  ),
  per_team as (
    select team_a_id as tid, aw as w, bw as l, tw as t from scores
    union all
    select team_b_id as tid, bw as w, aw as l, tw as t from scores
  ),
  agg as (
    select tm.id as tid, tm.name as tname,
           coalesce(sum(pt.w), 0)::int as cw,
           coalesce(sum(pt.l), 0)::int as cl,
           coalesce(sum(pt.t), 0)::int as ct
    from public.teams tm
    left join per_team pt on pt.tid = tm.id
    where tm.league_id = p_league_id
    group by tm.id, tm.name
  )
  select tid, tname, cw, cl, ct,
         round(coalesce((cw + 0.5 * ct) / nullif((cw + cl + ct)::numeric, 0), 0), 3) as win_pct
  from agg
  order by win_pct desc, cw desc, tname;
end $$;
grant execute on function public.get_league_standings(uuid) to authenticated;
