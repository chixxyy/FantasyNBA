-- =====================================================================
-- 交易次數重置範本（貼到 Supabase SQL Editor 使用，只改隊名與日期即可）
-- =====================================================================

-- ---------------------------------------------------------------------
-- 1. 薪資模式（salary_cap）：重置剩餘換人次數為 3/3（刪除 type = 'drop'）
-- ---------------------------------------------------------------------
-- (A) 先查詢確認 team_id 與目前次數
select t.id as team_id, t.name as team_name, l.name as league_name,
       count(tx.id) as used_drops
from public.teams t
join public.leagues l on l.id = t.league_id
left join public.transactions tx
  on tx.team_id = t.id
 and tx.type = 'drop'
 and tx.game_date between l.season_start and l.season_end
where t.name = '一個臭皮匠'        -- <== 改成要重置的隊名
  and l.game_mode = 'salary_cap'
group by t.id, t.name, l.name;

-- (B) 確認無誤後，取消註解並執行刪除（也可改成直接指定 team_id）
/*
delete from public.transactions tx
using public.teams t, public.leagues l
where tx.team_id = t.id
  and l.id = t.league_id
  and t.name = '一個臭皮匠'        -- <== 改成要重置的隊名
  and l.game_mode = 'salary_cap'
  and tx.type = 'drop'
  and tx.game_date between l.season_start and l.season_end;
*/


-- ---------------------------------------------------------------------
-- 2. 經典 / 快閃模式（standard / sprint）：重置本週簽約次數（刪除 type = 'add'）
-- ---------------------------------------------------------------------
-- (A) 先查詢確認 team_id 與本週已簽約次數
select t.id as team_id, t.name as team_name, l.name as league_name, l.game_mode,
       count(tx.id) as adds_this_week, l.weekly_transaction_limit
from public.teams t
join public.leagues l on l.id = t.league_id
left join public.transactions tx
  on tx.team_id = t.id
 and tx.type = 'add'
 and tx.game_date >= date_trunc('week', public.nba_today()::timestamp)::date
where t.name = '中山咖哩'          -- <== 改成要重置的隊名
  and l.game_mode in ('standard', 'sprint')
group by t.id, t.name, l.name, l.game_mode, l.weekly_transaction_limit;

-- (B) 確認無誤後，取消註解並執行刪除（建議用 team_id 最保險，不會誤刪同名房間）
/*
delete from public.transactions
where team_id = '貼上查到的_team_id'
  and type = 'add'
  and game_date >= date_trunc('week', public.nba_today()::timestamp)::date;
*/


-- ---------------------------------------------------------------------
-- 3. 勝場預測模式（pickem）：清空指定隊伍本週的預測紀錄
-- ---------------------------------------------------------------------
-- (A) 先查詢本週預測紀錄
select t.id as team_id, t.name as team_name, l.name as league_name,
       tp.week_start, tp.pick_date, tp.nba_team
from public.teams t
join public.leagues l on l.id = t.league_id
left join public.team_picks tp
  on tp.team_id = t.id
 and tp.week_start = date_trunc('week', public.nba_today()::timestamp)::date
where t.name = '要查詢的隊名'
  and l.game_mode = 'pickem';

-- (B) 確認無誤後，取消註解並執行刪除
/*
delete from public.team_picks
where team_id = '貼上查到的_team_id'
  and week_start = date_trunc('week', public.nba_today()::timestamp)::date;
*/
