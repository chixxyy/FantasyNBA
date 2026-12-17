-- 009_update_trade_note.sql
-- Allow proposer to edit note on their own pending trade proposal

create or replace function public.update_trade_note(
  p_trade_id uuid,
  p_note text default null
) returns void
language plpgsql security definer set search_path = public as $$
declare
  v_trade public.trades%rowtype;
  v_league public.leagues%rowtype;
begin
  if auth.uid() is null then raise exception 'UNAUTHENTICATED' using errcode = '28000'; end if;

  select * into v_trade from public.trades where id = p_trade_id for update;
  if not found then raise exception 'TRADE_NOT_FOUND'; end if;
  if v_trade.status <> 'pending' then raise exception 'TRADE_NOT_PENDING' using errcode = 'P0001'; end if;

  select * into v_league from public.leagues where id = v_trade.league_id;
  if coalesce((to_jsonb(v_league)->>'is_archived')::boolean, false) then
    raise exception 'LEAGUE_ARCHIVED' using errcode = 'P0001';
  end if;

  if not exists (select 1 from public.teams where id = v_trade.proposer_team_id and user_id = auth.uid()) then
    raise exception 'FORBIDDEN';
  end if;

  update public.trades
  set note = nullif(trim(p_note), '')
  where id = p_trade_id;
end $$;

revoke all on function public.update_trade_note(uuid, text) from public, anon;
grant execute on function public.update_trade_note(uuid, text) to authenticated;

notify pgrst, 'reload schema';
