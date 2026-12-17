-- 012_season_scoped_stats.sql
-- Scope season-average stats (p_days is null) to the current NBA season (>= Oct 1)
-- so 2027/2028/2029+ seasons never mix in prior years' stats.

create or replace function public.nba_season_start(p_date date default public.nba_today())
returns date
language sql stable as $$
  select make_date(
    extract(year from p_date)::int - case when extract(month from p_date) < 10 then 1 else 0 end,
    10,
    1
  );
$$;

create or replace function public.player_period_stats(
  p_days int default null,
  p_player_ids uuid[] default null
) returns table (
  player_id uuid, gp int, fg_pct numeric, ft_pct numeric,
  tpm numeric, pts numeric, reb numeric, ast numeric, stl numeric, blk numeric, tov numeric
)
language sql stable set search_path = public as $$
  select s.player_id,
         count(*)::int,
         coalesce(sum(s.fgm)::numeric / nullif(sum(s.fga), 0), 0),
         coalesce(sum(s.ftm)::numeric / nullif(sum(s.fta), 0), 0),
         round(avg(s.tpm), 2), round(avg(s.pts), 2), round(avg(s.reb), 2),
         round(avg(s.ast), 2), round(avg(s.stl), 2), round(avg(s.blk), 2), round(avg(s.tov), 2)
  from public.player_game_stats s
  join public.nba_games g on g.id = s.game_id
  where g.status = 'final'
    and (
      (p_days is null and g.game_date >= public.nba_season_start())
      or (p_days is not null and g.game_date > public.nba_today() - p_days)
    )
    and (p_player_ids is null or s.player_id = any (p_player_ids))
  group by s.player_id
$$;

grant execute on function public.player_period_stats(int, uuid[]) to authenticated;

notify pgrst, 'reload schema';
