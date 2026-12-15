-- 006_trades.sql
-- Player-to-player trade proposals, acceptance (atomic swap + lock/roster checks), rejection, cancellation

create table if not exists public.trades (
  id uuid primary key default gen_random_uuid(),
  league_id uuid not null references public.leagues (id) on delete cascade,
  proposer_team_id uuid not null references public.teams (id) on delete cascade,
  receiver_team_id uuid not null references public.teams (id) on delete cascade,
  proposer_player_ids uuid[] not null,
  receiver_player_ids uuid[] not null,
  status text not null default 'pending'
    check (status in ('pending','accepted','rejected','cancelled')),
  note text,
  created_at timestamptz not null default now(),
  resolved_at timestamptz,
  check (proposer_team_id <> receiver_team_id),
  check (coalesce(array_length(proposer_player_ids, 1), 0) >= 1),
  check (coalesce(array_length(receiver_player_ids, 1), 0) >= 1)
);
create index if not exists trades_league_idx on public.trades (league_id, created_at desc);

alter table public.trades enable row level security;
create policy trades_select on public.trades for select to authenticated
  using (public.is_league_member(league_id));

alter publication supabase_realtime add table public.trades;

-- ------------------------------------------------------------
-- Propose a trade
-- ------------------------------------------------------------
create or replace function public.propose_trade(
  p_league_id uuid,
  p_receiver_team_id uuid,
  p_proposer_player_ids uuid[],
  p_receiver_player_ids uuid[],
  p_note text default null
) returns uuid
language plpgsql security definer set search_path = public as $$
declare
  v_uid        uuid := auth.uid();
  v_league     public.leagues%rowtype;
  v_my_team    public.teams%rowtype;
  v_rec_team   public.teams%rowtype;
  v_give       uuid[];
  v_get        uuid[];
  v_my_cnt     int;
  v_rec_cnt    int;
  v_tid        uuid;
begin
  if v_uid is null then raise exception 'UNAUTHENTICATED' using errcode = '28000'; end if;

  select * into v_league from public.leagues where id = p_league_id;
  if not found then raise exception 'LEAGUE_NOT_FOUND'; end if;
  if v_league.draft_status <> 'completed' then raise exception 'DRAFT_NOT_COMPLETED' using errcode = 'P0001'; end if;

  select * into v_my_team from public.teams where league_id = p_league_id and user_id = v_uid;
  if not found then raise exception 'FORBIDDEN'; end if;

  select * into v_rec_team from public.teams where id = p_receiver_team_id and league_id = p_league_id;
  if not found then raise exception 'RECEIVER_TEAM_NOT_FOUND'; end if;
  if v_my_team.id = v_rec_team.id then raise exception 'TRADE_SAME_TEAM'; end if;

  v_give := array(select distinct x from unnest(p_proposer_player_ids) x where x is not null);
  v_get  := array(select distinct x from unnest(p_receiver_player_ids) x where x is not null);
  if coalesce(array_length(v_give, 1), 0) = 0 or coalesce(array_length(v_get, 1), 0) = 0 then
    raise exception 'TRADE_PLAYERS_REQUIRED' using errcode = 'P0001';
  end if;

  -- Ownership checks
  if (select count(*) from public.team_players where team_id = v_my_team.id and player_id = any (v_give)) <> array_length(v_give, 1) then
    raise exception 'TRADE_OWNERSHIP_CHANGED' using errcode = 'P0001';
  end if;
  if (select count(*) from public.team_players where team_id = v_rec_team.id and player_id = any (v_get)) <> array_length(v_get, 1) then
    raise exception 'TRADE_OWNERSHIP_CHANGED' using errcode = 'P0001';
  end if;

  -- Roster max checks
  select count(*) into v_my_cnt from public.team_players where team_id = v_my_team.id;
  select count(*) into v_rec_cnt from public.team_players where team_id = v_rec_team.id;
  if (v_my_cnt - array_length(v_give, 1) + array_length(v_get, 1)) > v_league.roster_max
     or (v_rec_cnt - array_length(v_get, 1) + array_length(v_give, 1)) > v_league.roster_max then
    raise exception 'ROSTER_FULL' using errcode = 'P0001';
  end if;

  insert into public.trades (
    league_id, proposer_team_id, receiver_team_id,
    proposer_player_ids, receiver_player_ids, note
  ) values (
    p_league_id, v_my_team.id, v_rec_team.id,
    v_give, v_get, nullif(trim(p_note), '')
  ) returning id into v_tid;

  return v_tid;
end $$;
revoke all on function public.propose_trade(uuid, uuid, uuid[], uuid[], text) from public, anon;
grant execute on function public.propose_trade(uuid, uuid, uuid[], uuid[], text) to authenticated;

-- ------------------------------------------------------------
-- Respond to a trade (accept / reject)
-- ------------------------------------------------------------
create or replace function public.respond_trade(p_trade_id uuid, p_accept boolean)
returns void
language plpgsql security definer set search_path = public as $$
declare
  v_uid      uuid := auth.uid();
  v_trade    public.trades%rowtype;
  v_league   public.leagues%rowtype;
  v_today    date := public.nba_today();
  v_my_cnt   int;
  v_rec_cnt  int;
  v_all_pids uuid[];
  v_pid      uuid;
  v_group    uuid := gen_random_uuid();
begin
  if v_uid is null then raise exception 'UNAUTHENTICATED' using errcode = '28000'; end if;

  select * into v_trade from public.trades where id = p_trade_id for update;
  if not found then raise exception 'TRADE_NOT_FOUND'; end if;
  if v_trade.status <> 'pending' then raise exception 'TRADE_NOT_PENDING' using errcode = 'P0001'; end if;

  if not exists (select 1 from public.teams where id = v_trade.receiver_team_id and user_id = v_uid) then
    raise exception 'FORBIDDEN';
  end if;

  if not p_accept then
    update public.trades set status = 'rejected', resolved_at = now() where id = p_trade_id;
    return;
  end if;

  select * into v_league from public.leagues where id = v_trade.league_id;

  -- Lock both teams in deterministic order to avoid deadlocks
  perform 1 from public.teams
  where id in (v_trade.proposer_team_id, v_trade.receiver_team_id)
  order by id for update;

  v_all_pids := v_trade.proposer_player_ids || v_trade.receiver_player_ids;
  perform 1 from public.players where id = any (v_all_pids) order by id for update;

  -- Re-verify current ownership
  if (select count(*) from public.team_players
      where team_id = v_trade.proposer_team_id and player_id = any (v_trade.proposer_player_ids))
     <> array_length(v_trade.proposer_player_ids, 1)
     or (select count(*) from public.team_players
         where team_id = v_trade.receiver_team_id and player_id = any (v_trade.receiver_player_ids))
     <> array_length(v_trade.receiver_player_ids, 1) then
    raise exception 'TRADE_OWNERSHIP_CHANGED' using errcode = 'P0001';
  end if;

  -- Re-verify roster max
  select count(*) into v_my_cnt from public.team_players where team_id = v_trade.proposer_team_id;
  select count(*) into v_rec_cnt from public.team_players where team_id = v_trade.receiver_team_id;
  if (v_my_cnt - array_length(v_trade.proposer_player_ids, 1) + array_length(v_trade.receiver_player_ids, 1)) > v_league.roster_max
     or (v_rec_cnt - array_length(v_trade.receiver_player_ids, 1) + array_length(v_trade.proposer_player_ids, 1)) > v_league.roster_max then
    raise exception 'ROSTER_FULL' using errcode = 'P0001';
  end if;

  -- None of the traded players may be locked today
  foreach v_pid in array v_all_pids loop
    if public.is_player_locked(v_pid, v_today) then
      raise exception 'TRADE_PLAYER_LOCKED' using errcode = 'P0001';
    end if;
  end loop;

  -- Remove today & future daily_rosters for traded players, then swap team_players
  perform set_config('app.bypass_roster_lock', '1', true);
  delete from public.daily_rosters
  where league_id = v_trade.league_id
    and player_id = any (v_all_pids)
    and game_date >= v_today;

  update public.team_players
  set team_id = v_trade.receiver_team_id, acquired_at = now()
  where league_id = v_trade.league_id and player_id = any (v_trade.proposer_player_ids);

  update public.team_players
  set team_id = v_trade.proposer_team_id, acquired_at = now()
  where league_id = v_trade.league_id and player_id = any (v_trade.receiver_player_ids);
  perform set_config('app.bypass_roster_lock', '', true);

  -- Log transactions
  insert into public.transactions (league_id, team_id, player_id, type, group_id, game_date)
  select v_trade.league_id, v_trade.proposer_team_id, x, 'trade_out', v_group, v_today
  from unnest(v_trade.proposer_player_ids) x;

  insert into public.transactions (league_id, team_id, player_id, type, group_id, game_date)
  select v_trade.league_id, v_trade.receiver_team_id, x, 'trade_in', v_group, v_today
  from unnest(v_trade.proposer_player_ids) x;

  insert into public.transactions (league_id, team_id, player_id, type, group_id, game_date)
  select v_trade.league_id, v_trade.receiver_team_id, x, 'trade_out', v_group, v_today
  from unnest(v_trade.receiver_player_ids) x;

  insert into public.transactions (league_id, team_id, player_id, type, group_id, game_date)
  select v_trade.league_id, v_trade.proposer_team_id, x, 'trade_in', v_group, v_today
  from unnest(v_trade.receiver_player_ids) x;

  -- Materialize today's slots (newly acquired players go to BN)
  perform public._materialize_team_roster(v_trade.proposer_team_id, v_today);
  perform public._materialize_team_roster(v_trade.receiver_team_id, v_today);

  update public.trades set status = 'accepted', resolved_at = now() where id = p_trade_id;

  -- Cancel other pending proposals in this league touching any of these traded players
  update public.trades
  set status = 'cancelled', resolved_at = now()
  where league_id = v_trade.league_id
    and id <> p_trade_id
    and status = 'pending'
    and (proposer_player_ids && v_all_pids or receiver_player_ids && v_all_pids);
end $$;
revoke all on function public.respond_trade(uuid, boolean) from public, anon;
grant execute on function public.respond_trade(uuid, boolean) to authenticated;

-- ------------------------------------------------------------
-- Cancel own pending trade
-- ------------------------------------------------------------
create or replace function public.cancel_trade(p_trade_id uuid)
returns void
language plpgsql security definer set search_path = public as $$
declare
  v_trade public.trades%rowtype;
begin
  if auth.uid() is null then raise exception 'UNAUTHENTICATED' using errcode = '28000'; end if;
  select * into v_trade from public.trades where id = p_trade_id for update;
  if not found then raise exception 'TRADE_NOT_FOUND'; end if;
  if v_trade.status <> 'pending' then raise exception 'TRADE_NOT_PENDING' using errcode = 'P0001'; end if;
  if not exists (select 1 from public.teams where id = v_trade.proposer_team_id and user_id = auth.uid()) then
    raise exception 'FORBIDDEN';
  end if;
  update public.trades set status = 'cancelled', resolved_at = now() where id = p_trade_id;
end $$;
revoke all on function public.cancel_trade(uuid) from public, anon;
grant execute on function public.cancel_trade(uuid) to authenticated;
