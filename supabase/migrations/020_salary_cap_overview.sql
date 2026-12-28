-- 020_salary_cap_overview.sql
-- League-wide rosters + purchase vs market salary + L14 vs Season market movers for Salary Cap mode.

create or replace function public.get_salary_cap_overview(p_league_id uuid)
returns jsonb
language plpgsql stable security definer set search_path = public as $$
declare
  v_league     public.leagues%rowtype;
  v_today      date := public.nba_today();
  v_week_start date := date_trunc('week', public.nba_today()::timestamp)::date;
  v_teams      jsonb;
  v_movers     jsonb;
begin
  if not public.is_league_member(p_league_id) then raise exception 'FORBIDDEN'; end if;
  select * into v_league from public.leagues where id = p_league_id;
  if not found or v_league.game_mode <> 'salary_cap' then
    raise exception 'NOT_SALARY_CAP_LEAGUE' using errcode = 'P0001';
  end if;

  with l14 as (select * from public.player_period_stats(14)),
       ssn as (select * from public.player_period_stats(null)),
       player_prices as (
         select
           p.id as player_id,
           p.full_name,
           p.nba_team,
           p.positions,
           p.status,
           coalesce(l.gp, 0) as l14_gp,
           coalesce(s.gp, 0) as ssn_gp,
           coalesce(l.pts, s.pts, 0) as pts,
           coalesce(l.reb, s.reb, 0) as reb,
           coalesce(l.ast, s.ast, 0) as ast,
           public.player_salary(
             case when coalesce(l.gp, 0) >= 3 then l.pts else coalesce(s.pts, l.pts, 0) end,
             case when coalesce(l.gp, 0) >= 3 then l.reb else coalesce(s.reb, l.reb, 0) end,
             case when coalesce(l.gp, 0) >= 3 then l.ast else coalesce(s.ast, l.ast, 0) end,
             case when coalesce(l.gp, 0) >= 3 then l.stl else coalesce(s.stl, l.stl, 0) end,
             case when coalesce(l.gp, 0) >= 3 then l.blk else coalesce(s.blk, l.blk, 0) end,
             case when coalesce(l.gp, 0) >= 3 then l.tpm else coalesce(s.tpm, l.tpm, 0) end,
             case when coalesce(l.gp, 0) >= 3 then l.tov else coalesce(s.tov, l.tov, 0) end
           ) as market_salary,
           public.player_salary(
             coalesce(s.pts, 0), coalesce(s.reb, 0), coalesce(s.ast, 0),
             coalesce(s.stl, 0), coalesce(s.blk, 0), coalesce(s.tpm, 0), coalesce(s.tov, 0)
           ) as season_salary
         from public.players p
         left join l14 l on l.player_id = p.id
         left join ssn s on s.player_id = p.id
       ),
       team_rosters as (
         select
           tm.id as team_id,
           coalesce(
             jsonb_agg(
               jsonb_build_object(
                 'player_id', pp.player_id,
                 'full_name', pp.full_name,
                 'nba_team', pp.nba_team,
                 'positions', pp.positions,
                 'status', pp.status,
                 'slot_position', coalesce(dr.slot_position, 'UTIL'),
                 'purchase_salary', coalesce(tp.purchase_salary, pp.market_salary),
                 'market_salary', pp.market_salary
               )
               order by array_position(array['PG','SG','SF','PF','C','UTIL'], coalesce(dr.slot_position, 'UTIL')), pp.full_name
             ) filter (where tp.player_id is not null),
             '[]'::jsonb
           ) as players,
           coalesce(sum(coalesce(tp.purchase_salary, pp.market_salary)), 0)::int as spent_purchase,
           coalesce(sum(pp.market_salary), 0)::int as spent_market,
           count(*) filter (where coalesce(tp.purchase_salary, pp.market_salary) >= 28)::int as s_count,
           count(*) filter (where coalesce(tp.purchase_salary, pp.market_salary) between 21 and 27)::int as a_count
         from public.teams tm
         left join public.team_players tp on tp.team_id = tm.id
         left join player_prices pp on pp.player_id = tp.player_id
         left join public.daily_rosters dr
           on dr.team_id = tm.id and dr.player_id = tp.player_id and dr.game_date = v_today
         where tm.league_id = p_league_id
         group by tm.id
       ),
       swaps as (
         select tx.team_id, count(*)::int as used
         from public.transactions tx
         where tx.league_id = p_league_id
           and tx.type = 'drop'
           and tx.game_date between v_week_start and (v_week_start + 6)
         group by tx.team_id
       )
  select coalesce(
    jsonb_agg(
      jsonb_build_object(
        'team_id', tm.id,
        'team_name', tm.name,
        'salary_cap', v_league.salary_cap + coalesce(tm.cap_bonus, 0),
        'base_cap', v_league.salary_cap,
        'cap_bonus', coalesce(tm.cap_bonus, 0),
        'spent_purchase', tr.spent_purchase,
        'spent_market', tr.spent_market,
        's_count', tr.s_count,
        'a_count', tr.a_count,
        'a_limit', 2 + greatest(0, coalesce(tm.cap_bonus, 0) / 10),
        'swaps_used', coalesce(sw.used, 0),
        'swap_limit', coalesce(v_league.weekly_transaction_limit, 3),
        'players', tr.players
      )
      order by tm.created_at
    ),
    '[]'::jsonb
  )
  into v_teams
  from public.teams tm
  join team_rosters tr on tr.team_id = tm.id
  left join swaps sw on sw.team_id = tm.id
  where tm.league_id = p_league_id;

  with l14 as (select * from public.player_period_stats(14)),
       ssn as (select * from public.player_period_stats(null)),
       scored as (
         select
           p.id as player_id,
           p.full_name,
           p.nba_team,
           p.positions,
           p.status,
           coalesce(l.gp, 0) as l14_gp,
           coalesce(l.pts, 0) as pts,
           coalesce(l.reb, 0) as reb,
           coalesce(l.ast, 0) as ast,
           public.player_salary(l.pts, l.reb, l.ast, l.stl, l.blk, l.tpm, l.tov) as market_salary,
           public.player_salary(
             coalesce(s.pts, 0), coalesce(s.reb, 0), coalesce(s.ast, 0),
             coalesce(s.stl, 0), coalesce(s.blk, 0), coalesce(s.tpm, 0), coalesce(s.tov, 0)
           ) as season_salary,
           tp.team_id as owner_team_id,
           t.name as owner_team_name
         from public.players p
         join l14 l on l.player_id = p.id and l.gp >= 3
         left join ssn s on s.player_id = p.id
         left join public.team_players tp on tp.league_id = p_league_id and tp.player_id = p.id
         left join public.teams t on t.id = tp.team_id
       )
  select coalesce(
    jsonb_agg(
      jsonb_build_object(
        'player_id', player_id,
        'full_name', full_name,
        'nba_team', nba_team,
        'positions', positions,
        'status', status,
        'l14_gp', l14_gp,
        'pts', pts,
        'reb', reb,
        'ast', ast,
        'market_salary', market_salary,
        'season_salary', season_salary,
        'delta', market_salary - season_salary,
        'owner_team_id', owner_team_id,
        'owner_team_name', owner_team_name
      )
      order by abs(market_salary - season_salary) desc, market_salary desc, full_name
    ),
    '[]'::jsonb
  )
  into v_movers
  from (
    select * from scored
    where market_salary <> season_salary
    order by abs(market_salary - season_salary) desc, market_salary desc
    limit 60
  ) m;

  return jsonb_build_object(
    'teams', v_teams,
    'movers', v_movers
  );
end $$;

revoke all on function public.get_salary_cap_overview(uuid) from public, anon;
grant execute on function public.get_salary_cap_overview(uuid) to authenticated;

notify pgrst, 'reload schema';
