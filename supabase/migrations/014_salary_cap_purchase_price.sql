-- 014_salary_cap_purchase_price.sql
-- Lock in purchase_salary when signing a player in Salary Cap mode,
-- and credit/debit realized market_salary - purchase_salary into teams.cap_bonus when selling/replacing.

alter table public.team_players
  add column if not exists purchase_salary int;

alter table public.teams
  add column if not exists cap_bonus int not null default 0;

-- One-time backfill for existing salary_cap teams whose purchase_salary is NULL:
-- lock their cost <= salary_cap and S<=1 so price appreciation doesn't flag them over-cap.
do $$
declare
  t_rec   record;
  p_rec   record;
  v_excess int;
  v_cut    int;
begin
  for t_rec in
    select tm.id as team_id, l.salary_cap
    from public.teams tm
    join public.leagues l on l.id = tm.league_id
    where l.game_mode = 'salary_cap'
      and (
        exists (
          select 1 from public.team_players tp
          where tp.team_id = tm.id and tp.purchase_salary is null
        )
        or (
          coalesce(tm.cap_bonus, 0) = 0
          and (
            (select coalesce(sum(purchase_salary), 0) from public.team_players where team_id = tm.id) > l.salary_cap
            or (select count(*) from public.team_players where team_id = tm.id and purchase_salary >= 28) > 1
            or (select count(*) from public.team_players where team_id = tm.id and purchase_salary between 21 and 27) > 2
          )
        )
      )
  loop
    with l14 as (select * from public.player_period_stats(14)),
         ssn as (select * from public.player_period_stats(null)),
         ranked as (
           select
             tp.player_id,
             public.player_salary(
               case when coalesce(l.gp, 0) >= 3 then l.pts else coalesce(s.pts, l.pts, 0) end,
               case when coalesce(l.gp, 0) >= 3 then l.reb else coalesce(s.reb, l.reb, 0) end,
               case when coalesce(l.gp, 0) >= 3 then l.ast else coalesce(s.ast, l.ast, 0) end,
               case when coalesce(l.gp, 0) >= 3 then l.stl else coalesce(s.stl, l.stl, 0) end,
               case when coalesce(l.gp, 0) >= 3 then l.blk else coalesce(s.blk, l.blk, 0) end,
               case when coalesce(l.gp, 0) >= 3 then l.tpm else coalesce(s.tpm, l.tpm, 0) end,
               case when coalesce(l.gp, 0) >= 3 then l.tov else coalesce(s.tov, l.tov, 0) end
             ) as msal,
             row_number() over (order by public.player_salary(
               case when coalesce(l.gp, 0) >= 3 then l.pts else coalesce(s.pts, l.pts, 0) end,
               case when coalesce(l.gp, 0) >= 3 then l.reb else coalesce(s.reb, l.reb, 0) end,
               case when coalesce(l.gp, 0) >= 3 then l.ast else coalesce(s.ast, l.ast, 0) end,
               case when coalesce(l.gp, 0) >= 3 then l.stl else coalesce(s.stl, l.stl, 0) end,
               case when coalesce(l.gp, 0) >= 3 then l.blk else coalesce(s.blk, l.blk, 0) end,
               case when coalesce(l.gp, 0) >= 3 then l.tpm else coalesce(s.tpm, l.tpm, 0) end,
               case when coalesce(l.gp, 0) >= 3 then l.tov else coalesce(s.tov, l.tov, 0) end
             ) desc) as rn
           from public.team_players tp
           left join l14 l on l.player_id = tp.player_id
           left join ssn s on s.player_id = tp.player_id
           where tp.team_id = t_rec.team_id
         )
    update public.team_players tp
    set purchase_salary = case
      when r.rn > 1 and r.msal >= 28 then 20
      when r.rn > 3 and r.msal >= 21 then 20
      else r.msal
    end
    from ranked r
    where tp.team_id = t_rec.team_id
      and tp.player_id = r.player_id;

    select coalesce(sum(purchase_salary), 0) - t_rec.salary_cap
    into v_excess
    from public.team_players
    where team_id = t_rec.team_id;

    if v_excess > 0 then
      for p_rec in
        select player_id, purchase_salary
        from public.team_players
        where team_id = t_rec.team_id
        order by case when purchase_salary >= 28 then 1 else 0 end, purchase_salary desc
      loop
        exit when v_excess <= 0;
        v_cut := least(v_excess, greatest(0, p_rec.purchase_salary - 5));
        if v_cut > 0 then
          update public.team_players
          set purchase_salary = purchase_salary - v_cut
          where team_id = t_rec.team_id and player_id = p_rec.player_id;
          v_excess := v_excess - v_cut;
        end if;
      end loop;
    end if;
  end loop;
end $$;

create or replace function public.get_my_salary_cap_status(p_team_id uuid)
returns jsonb
language plpgsql stable security definer set search_path = public as $$
declare
  v_team    public.teams%rowtype;
  v_league  public.leagues%rowtype;
  v_total   int := 0;
  v_s       int := 0;
  v_a       int := 0;
  v_players jsonb := '{}'::jsonb;
  v_cap     int;
  v_a_limit int;
begin
  select * into v_team from public.teams where id = p_team_id;
  if not found then return null; end if;
  if not public.is_league_member(v_team.league_id) then raise exception 'FORBIDDEN'; end if;
  select * into v_league from public.leagues where id = v_team.league_id;
  if v_league.game_mode <> 'salary_cap' then return null; end if;

  v_cap := v_league.salary_cap + coalesce(v_team.cap_bonus, 0);
  v_a_limit := 2 + greatest(0, (v_cap - v_league.salary_cap) / 10);

  with l14 as (select * from public.player_period_stats(14)),
       ssn as (select * from public.player_period_stats(null)),
       cur_sal as (
         select
           tp.player_id,
           public.player_salary(
             case when coalesce(l.gp, 0) >= 3 then l.pts else coalesce(s.pts, l.pts, 0) end,
             case when coalesce(l.gp, 0) >= 3 then l.reb else coalesce(s.reb, l.reb, 0) end,
             case when coalesce(l.gp, 0) >= 3 then l.ast else coalesce(s.ast, l.ast, 0) end,
             case when coalesce(l.gp, 0) >= 3 then l.stl else coalesce(s.stl, l.stl, 0) end,
             case when coalesce(l.gp, 0) >= 3 then l.blk else coalesce(s.blk, l.blk, 0) end,
             case when coalesce(l.gp, 0) >= 3 then l.tpm else coalesce(s.tpm, l.tpm, 0) end,
             case when coalesce(l.gp, 0) >= 3 then l.tov else coalesce(s.tov, l.tov, 0) end
           ) as market_sal,
           tp.purchase_salary
         from public.team_players tp
         left join l14 l on l.player_id = tp.player_id
         left join ssn s on s.player_id = tp.player_id
         where tp.team_id = p_team_id
       ),
       eff as (
         select
           player_id,
           market_sal,
           coalesce(purchase_salary, market_sal) as locked_sal
         from cur_sal
       )
  select
    coalesce(sum(locked_sal), 0),
    count(*) filter (where locked_sal >= 28),
    count(*) filter (where locked_sal between 21 and 27),
    coalesce(
      jsonb_object_agg(
        player_id::text,
        jsonb_build_object('purchase_salary', locked_sal, 'market_salary', market_sal)
      ),
      '{}'::jsonb
    )
  into v_total, v_s, v_a, v_players
  from eff;

  return jsonb_build_object(
    'total_salary', v_total,
    'salary_cap', v_cap,
    'base_cap', v_league.salary_cap,
    'cap_bonus', coalesce(v_team.cap_bonus, 0),
    's_count', v_s,
    'a_count', v_a,
    'a_limit', v_a_limit,
    'over_cap', v_total > v_cap,
    'over_tier', v_s > 1 or v_a > v_a_limit,
    'players', v_players
  );
end $$;

revoke all on function public.get_my_salary_cap_status(uuid) from public, anon;
grant execute on function public.get_my_salary_cap_status(uuid) to authenticated;

create or replace function public.save_salary_cap_roster(
  p_team_id uuid,
  p_lineup jsonb
) returns jsonb
language plpgsql security definer set search_path = public as $$
declare
  v_uid        uuid := auth.uid();
  v_team       public.teams%rowtype;
  v_league     public.leagues%rowtype;
  v_today      date := public.nba_today();
  v_total      int := 0;
  v_count      int := 0;
  v_s_cnt      int := 0;
  v_a_cnt      int := 0;
  v_removed    uuid[];
  v_used       int := 0;
  v_delta      int := 0;
  v_new_cap    int;
  v_a_limit    int;
  v_d          date;
  v_rec        record;
  v_old_lock   record;
  v_gid        uuid := gen_random_uuid();
begin
  if v_uid is null then raise exception 'UNAUTHENTICATED' using errcode = '28000'; end if;

  select * into v_team from public.teams where id = p_team_id for update;
  if not found then raise exception 'TEAM_NOT_FOUND'; end if;
  if v_team.user_id <> v_uid then raise exception 'FORBIDDEN'; end if;

  select * into v_league from public.leagues where id = v_team.league_id for update;
  if v_league.game_mode <> 'salary_cap' then raise exception 'NOT_SALARY_CAP_LEAGUE' using errcode = 'P0001'; end if;
  if coalesce((to_jsonb(v_league)->>'is_archived')::boolean, false) then raise exception 'LEAGUE_ARCHIVED' using errcode = 'P0001'; end if;

  -- Compute realized profit/loss for players being sold (market_salary - purchase_salary)
  with l14 as (select * from public.player_period_stats(14)),
       ssn as (select * from public.player_period_stats(null)),
       sold as (
         select
           tp.player_id,
           public.player_salary(
             case when coalesce(l.gp, 0) >= 3 then l.pts else coalesce(s.pts, l.pts, 0) end,
             case when coalesce(l.gp, 0) >= 3 then l.reb else coalesce(s.reb, l.reb, 0) end,
             case when coalesce(l.gp, 0) >= 3 then l.ast else coalesce(s.ast, l.ast, 0) end,
             case when coalesce(l.gp, 0) >= 3 then l.stl else coalesce(s.stl, l.stl, 0) end,
             case when coalesce(l.gp, 0) >= 3 then l.blk else coalesce(s.blk, l.blk, 0) end,
             case when coalesce(l.gp, 0) >= 3 then l.tpm else coalesce(s.tpm, l.tpm, 0) end,
             case when coalesce(l.gp, 0) >= 3 then l.tov else coalesce(s.tov, l.tov, 0) end
           ) as market_sal,
           tp.purchase_salary
         from public.team_players tp
         left join l14 l on l.player_id = tp.player_id
         left join ssn s on s.player_id = tp.player_id
         where tp.team_id = p_team_id
           and not exists (
             select 1 from jsonb_array_elements(coalesce(p_lineup, '[]'::jsonb)) x
             where (x->>'player_id')::uuid = tp.player_id
           )
       )
  select
    array_agg(player_id),
    coalesce(sum(market_sal - coalesce(purchase_salary, market_sal)), 0)
  into v_removed, v_delta
  from sold;

  v_new_cap := v_league.salary_cap + coalesce(v_team.cap_bonus, 0) + coalesce(v_delta, 0);
  v_a_limit := 2 + greatest(0, (v_new_cap - v_league.salary_cap) / 10);

  if coalesce(array_length(v_removed, 1), 0) > 0 then
    select count(*) into v_used
    from public.transactions
    where team_id = p_team_id
      and type = 'drop'
      and game_date between v_league.season_start and v_league.season_end;

    if v_used + array_length(v_removed, 1) > coalesce(v_league.weekly_transaction_limit, 3) then
      raise exception 'WEEKLY_LIMIT_REACHED' using errcode = 'P0001';
    end if;
  end if;

  -- Validate slots, positions, exclusivity, tiers, and locked purchase_salary for retained players
  create temp table if not exists _sc_next (
    player_id uuid primary key,
    slot_position text not null,
    slot_index int not null,
    locked_sal int not null
  ) on commit drop;
  truncate _sc_next;

  for v_rec in
    with items as (
      select
        (x->>'player_id')::uuid as player_id,
        (x->>'slot_position') as slot_position,
        coalesce((x->>'slot_index')::int, 0) as slot_index
      from jsonb_array_elements(coalesce(p_lineup, '[]'::jsonb)) x
    ),
    l14 as (select * from public.player_period_stats(14)),
    ssn as (select * from public.player_period_stats(null))
    select
      i.player_id,
      i.slot_position,
      i.slot_index,
      p.positions,
      p.nba_team,
      coalesce(
        existing.purchase_salary,
        public.player_salary(
          case when coalesce(l.gp, 0) >= 3 then l.pts else coalesce(s.pts, l.pts, 0) end,
          case when coalesce(l.gp, 0) >= 3 then l.reb else coalesce(s.reb, l.reb, 0) end,
          case when coalesce(l.gp, 0) >= 3 then l.ast else coalesce(s.ast, l.ast, 0) end,
          case when coalesce(l.gp, 0) >= 3 then l.stl else coalesce(s.stl, l.stl, 0) end,
          case when coalesce(l.gp, 0) >= 3 then l.blk else coalesce(s.blk, l.blk, 0) end,
          case when coalesce(l.gp, 0) >= 3 then l.tpm else coalesce(s.tpm, l.tpm, 0) end,
          case when coalesce(l.gp, 0) >= 3 then l.tov else coalesce(s.tov, l.tov, 0) end
        )
      ) as sal
    from items i
    join public.players p on p.id = i.player_id
    left join public.team_players existing on existing.team_id = p_team_id and existing.player_id = i.player_id
    left join l14 l on l.player_id = p.id
    left join ssn s on s.player_id = p.id
  loop
    if v_rec.slot_position not in ('PG','SG','SF','PF','C','UTIL') or v_rec.slot_index <> 0 then
      raise exception 'INVALID_SLOT' using errcode = 'P0001';
    end if;
    if v_rec.slot_position <> 'UTIL' and not (v_rec.slot_position = any(v_rec.positions)) then
      raise exception 'INELIGIBLE_SLOT' using errcode = 'P0001';
    end if;
    if exists (
      select 1 from public.team_players tp
      where tp.league_id = v_team.league_id and tp.team_id <> p_team_id and tp.player_id = v_rec.player_id
    ) then
      raise exception 'PLAYER_NOT_FREE_AGENT' using errcode = 'P0001';
    end if;
    if v_rec.sal >= 28 then
      v_s_cnt := v_s_cnt + 1;
    elsif v_rec.sal >= 21 then
      v_a_cnt := v_a_cnt + 1;
    end if;
    v_total := v_total + v_rec.sal;
    v_count := v_count + 1;
    insert into _sc_next (player_id, slot_position, slot_index, locked_sal)
    values (v_rec.player_id, v_rec.slot_position, v_rec.slot_index, v_rec.sal);
  end loop;

  if v_count > 6 then raise exception 'ROSTER_FULL' using errcode = 'P0001'; end if;
  if v_s_cnt > 1 then raise exception 'SALARY_TIER_S_LIMIT' using errcode = 'P0001'; end if;
  if v_a_cnt > v_a_limit then raise exception 'SALARY_TIER_A_LIMIT' using errcode = 'P0001'; end if;
  if v_total > v_new_cap then raise exception 'SALARY_CAP_EXCEEDED' using errcode = 'P0001'; end if;

  -- Check today's game locks
  for v_old_lock in
    select dr.player_id, dr.slot_position, dr.slot_index
    from public.daily_rosters dr
    join public.players p on p.id = dr.player_id
    join public.nba_games g
      on g.game_date = v_today
     and (g.home_team = p.nba_team or g.away_team = p.nba_team)
    where dr.team_id = p_team_id
      and dr.game_date = v_today
      and g.start_time_utc <= now()
  loop
    if not exists (
      select 1 from _sc_next n
      where n.player_id = v_old_lock.player_id
        and n.slot_position = v_old_lock.slot_position
    ) then
      raise exception 'PLAYER_LOCKED' using errcode = 'P0001';
    end if;
  end loop;

  if exists (
    select 1
    from _sc_next n
    join public.players p on p.id = n.player_id
    join public.nba_games g
      on g.game_date = v_today
     and (g.home_team = p.nba_team or g.away_team = p.nba_team)
    where g.start_time_utc <= now()
      and not exists (
        select 1 from public.daily_rosters dr
        where dr.team_id = p_team_id and dr.game_date = v_today and dr.player_id = p.id
      )
  ) then
    raise exception 'PLAYER_LOCKED' using errcode = 'P0001';
  end if;

  if coalesce(array_length(v_removed, 1), 0) > 0 then
    insert into public.transactions (league_id, team_id, player_id, type, group_id, game_date)
    select v_team.league_id, p_team_id, pid, 'drop', v_gid, v_today
    from unnest(v_removed) pid;
  end if;

  insert into public.transactions (league_id, team_id, player_id, type, group_id, game_date)
  select v_team.league_id, p_team_id, n.player_id, 'add', v_gid, v_today
  from _sc_next n
  where not exists (
    select 1 from public.team_players tp
    where tp.team_id = p_team_id and tp.player_id = n.player_id
  );

  update public.teams set cap_bonus = coalesce(cap_bonus, 0) + coalesce(v_delta, 0) where id = p_team_id;

  perform set_config('app.bypass_roster_lock', '1', true);

  delete from public.team_players where team_id = p_team_id;
  insert into public.team_players (league_id, team_id, player_id, purchase_salary)
  select v_team.league_id, p_team_id, player_id, locked_sal
  from _sc_next;

  v_d := v_today;
  while v_d <= v_league.season_end loop
    delete from public.daily_rosters where team_id = p_team_id and game_date = v_d;
    insert into public.daily_rosters (league_id, team_id, player_id, game_date, slot_position, slot_index)
    select v_team.league_id, p_team_id, player_id, v_d, slot_position, slot_index
    from _sc_next;
    v_d := v_d + 1;
  end loop;

  perform set_config('app.bypass_roster_lock', '', true);

  return jsonb_build_object('count', v_count, 'salary', v_total, 'cap', v_new_cap);
end $$;

revoke all on function public.save_salary_cap_roster(uuid, jsonb) from public, anon;
grant execute on function public.save_salary_cap_roster(uuid, jsonb) to authenticated;

notify pgrst, 'reload schema';
