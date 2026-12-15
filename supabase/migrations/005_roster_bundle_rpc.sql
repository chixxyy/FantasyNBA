-- 005_roster_bundle_rpc.sql
-- Combines materialize_my_roster + daily_rosters + nba_games into a single RPC
-- to minimize API round-trips on the My Team page.

create or replace function public.get_my_roster_bundle(p_team_id uuid, p_date date)
returns jsonb
language plpgsql
security definer
set search_path = public
as $$
declare
  v_league public.leagues%rowtype;
  v_today  date := public.nba_today();
  v_rows   jsonb;
  v_games  jsonb;
begin
  if auth.uid() is null then
    raise exception 'UNAUTHENTICATED' using errcode = '28000';
  end if;
  if not public.is_team_owner(p_team_id) then
    raise exception 'FORBIDDEN';
  end if;

  select l.* into v_league
  from public.teams t
  join public.leagues l on l.id = t.league_id
  where t.id = p_team_id;

  if not found then
    raise exception 'TEAM_NOT_FOUND';
  end if;
  if v_league.draft_status <> 'completed' then
    raise exception 'DRAFT_NOT_COMPLETED' using errcode = 'P0001';
  end if;

  -- Only materialize if date is today..+30 and there are missing owned players
  if p_date >= v_today and p_date <= v_today + 30 then
    if exists (
      select 1 from public.team_players tp
      where tp.team_id = p_team_id
        and not exists (
          select 1 from public.daily_rosters d
          where d.team_id = p_team_id and d.player_id = tp.player_id and d.game_date = p_date
        )
    ) then
      perform public._materialize_team_roster(p_team_id, p_date);
    end if;
  end if;

  select coalesce(
    jsonb_agg(
      jsonb_build_object(
        'slot_position', d.slot_position,
        'slot_index', d.slot_index,
        'player', to_jsonb(p.*)
      )
    ),
    '[]'::jsonb
  ) into v_rows
  from public.daily_rosters d
  join public.players p on p.id = d.player_id
  where d.team_id = p_team_id and d.game_date = p_date;

  select coalesce(jsonb_agg(to_jsonb(g.*)), '[]'::jsonb) into v_games
  from public.nba_games g
  where g.game_date = p_date;

  return jsonb_build_object('rows', v_rows, 'games', v_games);
end $$;

revoke all on function public.get_my_roster_bundle(uuid, date) from public, anon;
grant execute on function public.get_my_roster_bundle(uuid, date) to authenticated;
