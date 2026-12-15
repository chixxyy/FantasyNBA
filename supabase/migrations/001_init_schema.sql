-- 001_init_schema.sql — Fantasy NBA 9-Cat H2H
-- See ARCHITECTURE.md

create extension if not exists pgcrypto;

-- ============================================================
-- Helpers
-- ============================================================
create or replace function public.set_updated_at()
returns trigger language plpgsql as $$
begin
  new.updated_at = now();
  return new;
end $$;

-- NBA game-day (America/New_York)
create or replace function public.nba_today()
returns date language sql stable as $$
  select (now() at time zone 'America/New_York')::date
$$;

-- ============================================================
-- leagues
-- ============================================================
create table public.leagues (
  id uuid primary key default gen_random_uuid(),
  name text not null,
  commissioner_id uuid not null references auth.users (id) on delete restrict,
  season text not null,                         -- e.g. '2026-27'
  season_start date not null,
  season_end date not null,
  max_teams smallint not null default 10 check (max_teams between 2 and 30),
  weekly_transaction_limit smallint check (weekly_transaction_limit is null or weekly_transaction_limit >= 0), -- null = unlimited (counts adds)
  roster_max smallint not null default 15,
  roster_slots jsonb not null default
    '{"PG":1,"SG":1,"G":1,"SF":1,"PF":1,"F":1,"C":1,"UTIL":3,"BN":3,"IL":2}'::jsonb,
  scoring_categories text[] not null
    default array['fg_pct','ft_pct','tpm','pts','reb','ast','stl','blk','tov'],
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  check (season_end > season_start)
);
create trigger trg_leagues_updated before update on public.leagues
  for each row execute function public.set_updated_at();

-- ============================================================
-- teams
-- ============================================================
create table public.teams (
  id uuid primary key default gen_random_uuid(),
  league_id uuid not null references public.leagues (id) on delete cascade,
  user_id uuid not null references auth.users (id) on delete cascade,
  name text not null,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  unique (league_id, user_id),
  unique (league_id, name)
);
create index teams_user_idx on public.teams (user_id);
create trigger trg_teams_updated before update on public.teams
  for each row execute function public.set_updated_at();

-- membership helpers (SECURITY DEFINER avoids RLS recursion)
create or replace function public.is_league_member(p_league_id uuid)
returns boolean language sql stable security definer set search_path = public as $$
  select exists (select 1 from public.teams t
                 where t.league_id = p_league_id and t.user_id = auth.uid())
      or exists (select 1 from public.leagues l
                 where l.id = p_league_id and l.commissioner_id = auth.uid())
$$;

create or replace function public.is_team_owner(p_team_id uuid)
returns boolean language sql stable security definer set search_path = public as $$
  select exists (select 1 from public.teams t
                 where t.id = p_team_id and t.user_id = auth.uid())
$$;

-- ============================================================
-- players
-- ============================================================
create table public.players (
  id uuid primary key default gen_random_uuid(),
  nba_person_id integer not null unique,
  full_name text not null,
  nba_team text,                                -- real team abbreviation, null = FA/unsigned
  positions text[] not null default '{}',
  status text not null default 'ACTIVE'
    check (status in ('ACTIVE','DTD','OUT','INJ')),
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  check (positions <@ array['PG','SG','SF','PF','C']::text[])
);
create index players_team_idx on public.players (nba_team);
create index players_name_idx on public.players (full_name);
create trigger trg_players_updated before update on public.players
  for each row execute function public.set_updated_at();

-- ============================================================
-- nba_games
-- ============================================================
create table public.nba_games (
  id uuid primary key default gen_random_uuid(),
  nba_game_id text not null unique,
  game_date date not null,                      -- NBA game day (America/New_York)
  start_time_utc timestamptz not null,
  home_team text not null,
  away_team text not null,
  status text not null default 'scheduled'
    check (status in ('scheduled','live','final','postponed')),
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now()
);
create index nba_games_date_idx on public.nba_games (game_date);
create index nba_games_home_idx on public.nba_games (home_team, game_date);
create index nba_games_away_idx on public.nba_games (away_team, game_date);
create trigger trg_nba_games_updated before update on public.nba_games
  for each row execute function public.set_updated_at();

-- ============================================================
-- player_game_stats
-- ============================================================
create table public.player_game_stats (
  id uuid primary key default gen_random_uuid(),
  player_id uuid not null references public.players (id) on delete cascade,
  game_id uuid not null references public.nba_games (id) on delete cascade,
  fgm smallint not null default 0 check (fgm >= 0),
  fga smallint not null default 0 check (fga >= 0),
  ftm smallint not null default 0 check (ftm >= 0),
  fta smallint not null default 0 check (fta >= 0),
  tpm smallint not null default 0 check (tpm >= 0),
  pts smallint not null default 0 check (pts >= 0),
  reb smallint not null default 0 check (reb >= 0),
  ast smallint not null default 0 check (ast >= 0),
  stl smallint not null default 0 check (stl >= 0),
  blk smallint not null default 0 check (blk >= 0),
  tov smallint not null default 0 check (tov >= 0),
  minutes numeric(5,2) not null default 0 check (minutes >= 0),
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  unique (player_id, game_id),
  check (fgm <= fga and ftm <= fta)
);
create index pgs_game_idx on public.player_game_stats (game_id);
create trigger trg_pgs_updated before update on public.player_game_stats
  for each row execute function public.set_updated_at();

-- ============================================================
-- team_players  (current ownership; authoritative for "free agent")
-- ============================================================
create table public.team_players (
  league_id uuid not null references public.leagues (id) on delete cascade,
  team_id uuid not null references public.teams (id) on delete cascade,
  player_id uuid not null references public.players (id) on delete restrict,
  acquired_at timestamptz not null default now(),
  primary key (league_id, player_id)            -- one owner per player per league
);
create index team_players_team_idx on public.team_players (team_id);

-- ============================================================
-- daily_rosters
-- ============================================================
create table public.daily_rosters (
  id uuid primary key default gen_random_uuid(),
  league_id uuid not null references public.leagues (id) on delete cascade,
  team_id uuid not null references public.teams (id) on delete cascade,
  player_id uuid not null references public.players (id) on delete restrict,
  game_date date not null,
  slot_position text not null
    check (slot_position in ('PG','SG','G','SF','PF','F','C','UTIL','BN','IL')),
  slot_index smallint not null default 0 check (slot_index >= 0),
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  unique (league_id, player_id, game_date),                      -- a player is on one team per day
  unique (team_id, game_date, slot_position, slot_index)         -- a slot holds one player
);
create index daily_rosters_team_date_idx on public.daily_rosters (team_id, game_date);
create index daily_rosters_date_idx on public.daily_rosters (game_date);
create trigger trg_daily_rosters_updated before update on public.daily_rosters
  for each row execute function public.set_updated_at();

-- ============================================================
-- transactions
-- ============================================================
create table public.transactions (
  id uuid primary key default gen_random_uuid(),
  league_id uuid not null references public.leagues (id) on delete cascade,
  team_id uuid not null references public.teams (id) on delete cascade,
  player_id uuid not null references public.players (id) on delete restrict,
  type text not null check (type in ('add','drop','trade_in','trade_out')),
  group_id uuid not null default gen_random_uuid(),  -- links add+drop (or both sides of a trade)
  game_date date not null default public.nba_today(),
  created_at timestamptz not null default now()
);
create index transactions_league_idx on public.transactions (league_id, created_at desc);
create index transactions_team_idx on public.transactions (team_id, game_date);

-- ============================================================
-- Lock check (used by trigger + RPC)
-- A player is locked on a date if his NBA team has a game that day
-- which already started (or is not 'scheduled').
-- ============================================================
create or replace function public.is_player_locked(p_player_id uuid, p_date date)
returns boolean language sql stable security definer set search_path = public as $$
  select exists (
    select 1
    from public.players p
    join public.nba_games g
      on g.game_date = p_date
     and (g.home_team = p.nba_team or g.away_team = p.nba_team)
    where p.id = p_player_id
      and g.status <> 'postponed'
      and (g.start_time_utc <= now() or g.status <> 'scheduled')
  )
$$;

create or replace function public.enforce_roster_lock()
returns trigger language plpgsql security definer set search_path = public as $$
begin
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

create trigger trg_daily_rosters_lock
  before insert or update or delete on public.daily_rosters
  for each row execute function public.enforce_roster_lock();

-- team/league consistency + ownership for daily_rosters
create or replace function public.validate_daily_roster()
returns trigger language plpgsql security definer set search_path = public as $$
begin
  if not exists (select 1 from public.teams t where t.id = new.team_id and t.league_id = new.league_id) then
    raise exception 'TEAM_LEAGUE_MISMATCH';
  end if;
  if not exists (select 1 from public.team_players tp
                 where tp.team_id = new.team_id and tp.player_id = new.player_id) then
    raise exception 'PLAYER_NOT_ON_TEAM';
  end if;
  return new;
end $$;

create trigger trg_daily_rosters_validate
  before insert or update on public.daily_rosters
  for each row execute function public.validate_daily_roster();

-- ============================================================
-- RLS
-- ============================================================
alter table public.leagues           enable row level security;
alter table public.teams             enable row level security;
alter table public.players           enable row level security;
alter table public.nba_games         enable row level security;
alter table public.player_game_stats enable row level security;
alter table public.team_players      enable row level security;
alter table public.daily_rosters     enable row level security;
alter table public.transactions      enable row level security;

-- leagues
create policy leagues_select on public.leagues for select to authenticated
  using (public.is_league_member(id));
create policy leagues_insert on public.leagues for insert to authenticated
  with check (commissioner_id = auth.uid());
create policy leagues_update on public.leagues for update to authenticated
  using (commissioner_id = auth.uid()) with check (commissioner_id = auth.uid());
create policy leagues_delete on public.leagues for delete to authenticated
  using (commissioner_id = auth.uid());

-- teams
create policy teams_select on public.teams for select to authenticated
  using (public.is_league_member(league_id));
create policy teams_insert on public.teams for insert to authenticated
  with check (user_id = auth.uid());
create policy teams_update on public.teams for update to authenticated
  using (user_id = auth.uid()) with check (user_id = auth.uid());
create policy teams_delete on public.teams for delete to authenticated
  using (user_id = auth.uid()
         or exists (select 1 from public.leagues l where l.id = league_id and l.commissioner_id = auth.uid()));

-- reference data: read-only for clients (writes = service role)
create policy players_select on public.players for select to authenticated using (true);
create policy nba_games_select on public.nba_games for select to authenticated using (true);
create policy pgs_select on public.player_game_stats for select to authenticated using (true);

-- team_players: read-only; written via RPC only
create policy team_players_select on public.team_players for select to authenticated
  using (public.is_league_member(league_id));

-- daily_rosters: members read; owner writes own (lock + ownership enforced by triggers)
create policy daily_rosters_select on public.daily_rosters for select to authenticated
  using (public.is_league_member(league_id));
create policy daily_rosters_insert on public.daily_rosters for insert to authenticated
  with check (public.is_team_owner(team_id));
create policy daily_rosters_update on public.daily_rosters for update to authenticated
  using (public.is_team_owner(team_id)) with check (public.is_team_owner(team_id));
create policy daily_rosters_delete on public.daily_rosters for delete to authenticated
  using (public.is_team_owner(team_id));

-- transactions: read-only; written via RPC only
create policy transactions_select on public.transactions for select to authenticated
  using (public.is_league_member(league_id));

-- Realtime
alter publication supabase_realtime add table public.transactions, public.daily_rosters, public.team_players;

-- ============================================================
-- RPC: add_drop_player
-- Concurrency: locks team row, then player rows in id order (FOR UPDATE),
-- backed by PK (league_id, player_id) on team_players.
-- ============================================================
create or replace function public.add_drop_player(
  p_team_id uuid,
  p_add_player_id uuid,
  p_drop_player_id uuid default null
) returns jsonb
language plpgsql
security definer
set search_path = public
as $$
declare
  v_team       public.teams%rowtype;
  v_league     public.leagues%rowtype;
  v_today      date := public.nba_today();
  v_week_start date := date_trunc('week', public.nba_today()::timestamp)::date;
  v_roster_cnt int;
  v_adds_week  int;
  v_group      uuid := gen_random_uuid();
  v_slot       text := 'BN';
  v_slot_idx   smallint := 0;
  v_ids        uuid[];
  v_locked     int;
begin
  if auth.uid() is null then
    raise exception 'UNAUTHENTICATED' using errcode = '28000';
  end if;
  if p_add_player_id is null then
    raise exception 'ADD_PLAYER_REQUIRED';
  end if;
  if p_add_player_id = p_drop_player_id then
    raise exception 'ADD_DROP_SAME_PLAYER';
  end if;

  -- 1. lock team row (serializes this team's transactions & weekly counting)
  select * into v_team from public.teams where id = p_team_id for update;
  if not found then raise exception 'TEAM_NOT_FOUND'; end if;
  if v_team.user_id <> auth.uid() then raise exception 'FORBIDDEN'; end if;

  select * into v_league from public.leagues where id = v_team.league_id;

  -- 2. lock player rows in deterministic order (no deadlocks)
  v_ids := array(select distinct x from unnest(array[p_add_player_id, p_drop_player_id]) x where x is not null);
  perform 1 from public.players where id = any (v_ids) order by id for update;
  get diagnostics v_locked = row_count;
  if v_locked <> cardinality(v_ids) then raise exception 'PLAYER_NOT_FOUND'; end if;

  -- 3. add player must be a free agent in this league
  if exists (select 1 from public.team_players
             where league_id = v_team.league_id and player_id = p_add_player_id) then
    raise exception 'PLAYER_NOT_FREE_AGENT' using errcode = 'P0001';
  end if;
  if public.is_player_locked(p_add_player_id, v_today) then
    raise exception 'ADD_PLAYER_LOCKED' using errcode = 'P0001';
  end if;

  -- 4. drop player must be on this team and not locked today
  if p_drop_player_id is not null then
    if not exists (select 1 from public.team_players
                   where team_id = p_team_id and player_id = p_drop_player_id) then
      raise exception 'DROP_PLAYER_NOT_ON_TEAM' using errcode = 'P0001';
    end if;
    if public.is_player_locked(p_drop_player_id, v_today) then
      raise exception 'DROP_PLAYER_LOCKED' using errcode = 'P0001';
    end if;
  end if;

  -- 5. weekly transaction limit (counts adds, Mon-Sun by NBA date)
  if v_league.weekly_transaction_limit is not null then
    select count(*) into v_adds_week from public.transactions
    where team_id = p_team_id and type = 'add' and game_date >= v_week_start;
    if v_adds_week >= v_league.weekly_transaction_limit then
      raise exception 'WEEKLY_LIMIT_REACHED' using errcode = 'P0001';
    end if;
  end if;

  -- 6. roster size
  select count(*) into v_roster_cnt from public.team_players where team_id = p_team_id;
  if p_drop_player_id is null and v_roster_cnt >= v_league.roster_max then
    raise exception 'ROSTER_FULL' using errcode = 'P0001';
  end if;

  -- 7. drop: remove ownership + today/future lineup rows
  if p_drop_player_id is not null then
    select dr.slot_position, dr.slot_index into v_slot, v_slot_idx
    from public.daily_rosters dr
    where dr.team_id = p_team_id and dr.player_id = p_drop_player_id and dr.game_date = v_today;
    if not found then v_slot := 'BN'; v_slot_idx := 0; end if;

    delete from public.daily_rosters
    where team_id = p_team_id and player_id = p_drop_player_id and game_date >= v_today;
    delete from public.team_players
    where team_id = p_team_id and player_id = p_drop_player_id;

    insert into public.transactions (league_id, team_id, player_id, type, group_id, game_date)
    values (v_team.league_id, p_team_id, p_drop_player_id, 'drop', v_group, v_today);
  end if;

  -- 8. add: PK (league_id, player_id) is the final guard
  begin
    insert into public.team_players (league_id, team_id, player_id)
    values (v_team.league_id, p_team_id, p_add_player_id);
  exception when unique_violation then
    raise exception 'PLAYER_NOT_FREE_AGENT' using errcode = 'P0001';
  end;

  -- IL slot only for injured players; otherwise take the dropped slot, else BN
  if v_slot = 'IL' and not exists (select 1 from public.players
                                   where id = p_add_player_id and status in ('OUT','INJ')) then
    v_slot := 'BN';
  end if;
  -- place into dropped slot if position-eligible, else BN; slot_index collisions fall back to first free BN
  if v_slot not in ('BN','IL','UTIL') and not exists (
       select 1 from public.players p
       where p.id = p_add_player_id
         and (case v_slot
                when 'G' then p.positions && array['PG','SG']
                when 'F' then p.positions && array['SF','PF']
                else p.positions && array[v_slot] end)) then
    v_slot := 'BN';
  end if;
  if v_slot = 'BN' or exists (select 1 from public.daily_rosters
                              where team_id = p_team_id and game_date = v_today
                                and slot_position = v_slot and slot_index = v_slot_idx) then
    v_slot := 'BN';
    select coalesce(min(i), 0) into v_slot_idx
    from generate_series(0, 8) i
    where not exists (select 1 from public.daily_rosters
                      where team_id = p_team_id and game_date = v_today
                        and slot_position = 'BN' and slot_index = i);
  end if;

  insert into public.daily_rosters (league_id, team_id, player_id, game_date, slot_position, slot_index)
  values (v_team.league_id, p_team_id, p_add_player_id, v_today, v_slot, v_slot_idx);

  insert into public.transactions (league_id, team_id, player_id, type, group_id, game_date)
  values (v_team.league_id, p_team_id, p_add_player_id, 'add', v_group, v_today);

  return jsonb_build_object(
    'group_id', v_group,
    'added', p_add_player_id,
    'dropped', p_drop_player_id,
    'slot_position', v_slot,
    'slot_index', v_slot_idx
  );
end $$;

revoke all on function public.add_drop_player(uuid, uuid, uuid) from public, anon;
grant execute on function public.add_drop_player(uuid, uuid, uuid) to authenticated;
