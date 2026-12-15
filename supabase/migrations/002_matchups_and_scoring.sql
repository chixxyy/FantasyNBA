-- 002_matchups_and_scoring.sql
-- 1) matchups table  2) trusted-backend bypass for roster lock trigger
-- 3) get_weekly_matchup_scores RPC

-- ------------------------------------------------------------
-- Lock trigger: only guards client (JWT) writes.
-- service_role / migrations / cascades have auth.uid() = null (seed, sync, admin).
-- add_drop_player runs its own lock checks.
-- ------------------------------------------------------------
create or replace function public.enforce_roster_lock()
returns trigger language plpgsql security definer set search_path = public as $$
begin
  if auth.uid() is null then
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
-- matchups
-- ------------------------------------------------------------
create table public.matchups (
  id uuid primary key default gen_random_uuid(),
  league_id uuid not null references public.leagues (id) on delete cascade,
  week_start date not null,           -- Monday (NBA date)
  week_end date not null,             -- Sunday (first/last week may differ)
  team_a_id uuid not null references public.teams (id) on delete cascade,
  team_b_id uuid not null references public.teams (id) on delete cascade,
  created_at timestamptz not null default now(),
  check (week_end >= week_start),
  check (team_a_id <> team_b_id),
  unique (league_id, week_start, team_a_id),
  unique (league_id, week_start, team_b_id)
);
create index matchups_league_week_idx on public.matchups (league_id, week_start);

alter table public.matchups enable row level security;
create policy matchups_select on public.matchups for select to authenticated
  using (public.is_league_member(league_id));
-- writes: service role / commissioner tooling only

-- ------------------------------------------------------------
-- get_weekly_matchup_scores
-- Starters only (slot NOT IN BN, IL); FG%/FT% = SUM(made)/SUM(att); TO lower wins.
-- SECURITY INVOKER: RLS applies (caller must be league member).
-- ------------------------------------------------------------
create or replace function public.get_weekly_matchup_scores(p_matchup_id uuid)
returns jsonb
language plpgsql
stable
set search_path = public
as $$
declare
  v_m      public.matchups%rowtype;
  v_result jsonb;
begin
  select * into v_m from public.matchups where id = p_matchup_id;
  if not found then
    raise exception 'MATCHUP_NOT_FOUND';
  end if;

  with tot as (
    select dr.team_id,
           sum(s.fgm)::numeric fgm, sum(s.fga)::numeric fga,
           sum(s.ftm)::numeric ftm, sum(s.fta)::numeric fta,
           sum(s.tpm)::numeric tpm, sum(s.pts)::numeric pts,
           sum(s.reb)::numeric reb, sum(s.ast)::numeric ast,
           sum(s.stl)::numeric stl, sum(s.blk)::numeric blk,
           sum(s.tov)::numeric tov
    from public.daily_rosters dr
    join public.nba_games g on g.game_date = dr.game_date
    join public.player_game_stats s on s.game_id = g.id and s.player_id = dr.player_id
    where dr.team_id in (v_m.team_a_id, v_m.team_b_id)
      and dr.game_date between v_m.week_start and v_m.week_end
      and dr.slot_position not in ('BN', 'IL')
    group by dr.team_id
  ),
  stat as (
    select t.id, t.name,
           coalesce(x.fgm,0) fgm, coalesce(x.fga,0) fga,
           coalesce(x.ftm,0) ftm, coalesce(x.fta,0) fta,
           coalesce(x.fgm / nullif(x.fga,0), 0) fg_pct,
           coalesce(x.ftm / nullif(x.fta,0), 0) ft_pct,
           coalesce(x.tpm,0) tpm, coalesce(x.pts,0) pts, coalesce(x.reb,0) reb,
           coalesce(x.ast,0) ast, coalesce(x.stl,0) stl, coalesce(x.blk,0) blk,
           coalesce(x.tov,0) tov
    from public.teams t
    left join tot x on x.team_id = t.id
    where t.id in (v_m.team_a_id, v_m.team_b_id)
  ),
  a as (select * from stat where id = v_m.team_a_id),
  b as (select * from stat where id = v_m.team_b_id),
  cats as (
    select v.ord, v.k, v.av, v.bv,
           case
             when v.av = v.bv then 'tie'
             when (v.k = 'tov' and v.av < v.bv) or (v.k <> 'tov' and v.av > v.bv) then 'a'
             else 'b'
           end as w
    from a, b, lateral (values
      (1, 'fg_pct', a.fg_pct, b.fg_pct),
      (2, 'ft_pct', a.ft_pct, b.ft_pct),
      (3, 'tpm',    a.tpm,    b.tpm),
      (4, 'pts',    a.pts,    b.pts),
      (5, 'reb',    a.reb,    b.reb),
      (6, 'ast',    a.ast,    b.ast),
      (7, 'stl',    a.stl,    b.stl),
      (8, 'blk',    a.blk,    b.blk),
      (9, 'tov',    a.tov,    b.tov)
    ) as v(ord, k, av, bv)
  ),
  summary as (
    select count(*) filter (where w = 'a')   as aw,
           count(*) filter (where w = 'b')   as bw,
           count(*) filter (where w = 'tie') as ties
    from cats
  )
  select jsonb_build_object(
    'matchup_id', v_m.id,
    'week_start', v_m.week_start,
    'week_end',   v_m.week_end,
    'team_a', jsonb_build_object('id', a.id, 'name', a.name, 'fgm', a.fgm, 'fga', a.fga, 'ftm', a.ftm, 'fta', a.fta),
    'team_b', jsonb_build_object('id', b.id, 'name', b.name, 'fgm', b.fgm, 'fga', b.fga, 'ftm', b.ftm, 'fta', b.fta),
    'categories', (
      select jsonb_agg(jsonb_build_object(
               'key', c.k,
               'team_a', case when c.k in ('fg_pct','ft_pct') then round(c.av, 4) else c.av end,
               'team_b', case when c.k in ('fg_pct','ft_pct') then round(c.bv, 4) else c.bv end,
               'winner', c.w) order by c.ord)
      from cats c),
    'score', jsonb_build_object(
      'team_a_wins', s.aw, 'team_b_wins', s.bw, 'ties', s.ties,
      'display', s.aw || '-' || s.bw || '-' || s.ties)   -- team A perspective: W-L-T
  )
  into v_result
  from a, b, summary s;

  return v_result;
end $$;

grant execute on function public.get_weekly_matchup_scores(uuid) to authenticated;
