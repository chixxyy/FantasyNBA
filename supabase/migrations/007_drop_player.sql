-- 007_drop_player.sql
-- Independent Drop Player RPC (releases a player back to free agency without consuming weekly add limit)

create or replace function public.drop_player(
  p_team_id uuid,
  p_player_id uuid
) returns jsonb
language plpgsql
security definer
set search_path = public
as $$
declare
  v_team  public.teams%rowtype;
  v_today date := public.nba_today();
  v_group uuid := gen_random_uuid();
begin
  if auth.uid() is null then
    raise exception 'UNAUTHENTICATED' using errcode = '28000';
  end if;
  if p_player_id is null then
    raise exception 'PLAYER_REQUIRED';
  end if;

  select * into v_team from public.teams where id = p_team_id for update;
  if not found then raise exception 'TEAM_NOT_FOUND'; end if;
  if v_team.user_id <> auth.uid() then raise exception 'FORBIDDEN'; end if;

  if not exists (
    select 1 from public.team_players
    where team_id = p_team_id and player_id = p_player_id
  ) then
    raise exception 'DROP_PLAYER_NOT_ON_TEAM' using errcode = 'P0001';
  end if;

  if public.is_player_locked(p_player_id, v_today) then
    raise exception 'DROP_PLAYER_LOCKED' using errcode = 'P0001';
  end if;

  delete from public.daily_rosters
  where team_id = p_team_id and player_id = p_player_id and game_date >= v_today;

  delete from public.team_players
  where team_id = p_team_id and player_id = p_player_id;

  insert into public.transactions (league_id, team_id, player_id, type, group_id, game_date)
  values (v_team.league_id, p_team_id, p_player_id, 'drop', v_group, v_today);

  -- Cancel any pending trades in this league involving the dropped player
  update public.trades
  set status = 'cancelled', resolved_at = now()
  where league_id = v_team.league_id
    and status = 'pending'
    and (p_player_id = any (proposer_player_ids) or p_player_id = any (receiver_player_ids));

  return jsonb_build_object('group_id', v_group, 'dropped', p_player_id);
end $$;

revoke all on function public.drop_player(uuid, uuid) from public, anon;
grant execute on function public.drop_player(uuid, uuid) to authenticated;
