-- 008_archive_league.sql
-- Season archive: freezes all mutations (lineups, add/drop, drop, trades) while keeping all records readable.

alter table public.leagues
  add column if not exists is_archived boolean not null default false;

create or replace function public.is_league_archived(p_league_id uuid)
returns boolean language sql stable security definer set search_path = public as $$
  select coalesce((select is_archived from public.leagues where id = p_league_id), false)
$$;

-- ------------------------------------------------------------
-- Archive RPC (commissioner only)
-- ------------------------------------------------------------
create or replace function public.archive_league(p_league_id uuid)
returns void
language plpgsql security definer set search_path = public as $$
declare
  v_league public.leagues%rowtype;
begin
  if auth.uid() is null then raise exception 'UNAUTHENTICATED' using errcode = '28000'; end if;
  select * into v_league from public.leagues where id = p_league_id for update;
  if not found then raise exception 'LEAGUE_NOT_FOUND'; end if;
  if v_league.commissioner_id <> auth.uid() then raise exception 'FORBIDDEN'; end if;

  if exists (select 1 from public.nba_games where status = 'live') then
    raise exception 'GAME_IN_PROGRESS' using errcode = 'P0001';
  end if;

  update public.leagues set is_archived = true where id = p_league_id;

  update public.trades
  set status = 'cancelled', resolved_at = now()
  where league_id = p_league_id and status = 'pending';
end $$;
revoke all on function public.archive_league(uuid) from public, anon;
grant execute on function public.archive_league(uuid) to authenticated;

-- ------------------------------------------------------------
-- Delete league RPC (commissioner only, bypasses archive/match-lock triggers on cascade)
-- ------------------------------------------------------------
create or replace function public.delete_league(p_league_id uuid)
returns void
language plpgsql security definer set search_path = public as $$
declare
  v_league public.leagues%rowtype;
begin
  if auth.uid() is null then raise exception 'UNAUTHENTICATED' using errcode = '28000'; end if;
  select * into v_league from public.leagues where id = p_league_id for update;
  if not found then raise exception 'LEAGUE_NOT_FOUND'; end if;
  if v_league.commissioner_id <> auth.uid() then raise exception 'FORBIDDEN'; end if;

  perform set_config('app.bypass_roster_lock', '1', true);
  delete from public.leagues where id = p_league_id;
  perform set_config('app.bypass_roster_lock', '', true);
end $$;
revoke all on function public.delete_league(uuid) from public, anon;
grant execute on function public.delete_league(uuid) to authenticated;

-- ------------------------------------------------------------
-- Guard trigger on daily_rosters + all mutation RPCs
-- ------------------------------------------------------------
create or replace function public.enforce_roster_lock()
returns trigger language plpgsql security definer set search_path = public as $$
declare
  v_lid uuid;
begin
  if auth.uid() is null
     or coalesce(current_setting('app.bypass_roster_lock', true), '') = '1' then
    return case tg_op when 'DELETE' then old else new end;
  end if;

  v_lid := case tg_op when 'DELETE' then old.league_id else new.league_id end;
  if public.is_league_archived(v_lid) then
    raise exception 'LEAGUE_ARCHIVED' using errcode = 'P0001';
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

-- Guard trigger on transactions & trades (covers add_drop_player, drop_player, propose_trade, respond_trade)
create or replace function public.guard_league_not_archived()
returns trigger language plpgsql security definer set search_path = public as $$
begin
  if public.is_league_archived(new.league_id) then
    raise exception 'LEAGUE_ARCHIVED' using errcode = 'P0001';
  end if;
  return new;
end $$;

drop trigger if exists trg_transactions_not_archived on public.transactions;
create trigger trg_transactions_not_archived
  before insert on public.transactions
  for each row execute function public.guard_league_not_archived();

drop trigger if exists trg_trades_not_archived on public.trades;
create trigger trg_trades_not_archived
  before insert or update on public.trades
  for each row
  when (new.status <> 'cancelled')
  execute function public.guard_league_not_archived();
