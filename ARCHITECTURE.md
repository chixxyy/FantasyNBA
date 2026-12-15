# ARCHITECTURE.md — Fantasy NBA (9-Cat H2H)

> 後續所有開發的規範。與此文件衝突的實作視為 bug。

## 1. 技術棧

- Frontend: Vue 3 (Composition API + `<script setup>`) + TypeScript + Vite + Tailwind CSS + Pinia
- Backend: Supabase (PostgreSQL, Auth, Realtime, Edge Functions)
- 商業邏輯優先放 DB（RPC / SQL view），前端只做呈現與呼叫。

## 2. 九大比項 (9-Cat)

| # | Key | 名稱 | 類型 | 勝負方向 |
|---|-----|------|------|----------|
| 1 | `fg_pct` | FG% | 比率 (FGM/FGA) | 高者勝 |
| 2 | `ft_pct` | FT% | 比率 (FTM/FTA) | 高者勝 |
| 3 | `tpm` | 3PM | 累計 | 高者勝 |
| 4 | `pts` | PTS | 累計 | 高者勝 |
| 5 | `reb` | REB | 累計 | 高者勝 |
| 6 | `ast` | AST | 累計 | 高者勝 |
| 7 | `stl` | ST | 累計 | 高者勝 |
| 8 | `blk` | BLK | 累計 | 高者勝 |
| 9 | `tov` | TO | 累計 | **低者勝** |

DB 欄位統一用 `stl`（UI 顯示 ST）、`tov`、`tpm`。

## 3. 計分規則

### 3.1 週結算 (Weekly Matchup)
- 每週（週一~週日，賽季首/末週可變長）一場 H2H，9 項各自比較，勝 1 / 平 0.5 / 負 0；總 W-L-T 決定勝負。
- **只計算當日「先發」位置的球員**：`daily_rosters.slot_position NOT IN ('BN','IL')`，以 `game_date` 對應 `nba_games.game_date` 逐日回溯。板凳與 IL 不計分。
- **FG% / FT% 必須用週總和計算**：

  ```
  FG% = SUM(fgm of starters in week) / SUM(fga of starters in week)
  FT% = SUM(ftm of starters in week) / SUM(fta of starters in week)
  ```
  **絕不可**取單場命中率平均，也不可取球員百分比平均。分母為 0 時該項視為 0（雙方皆 0 則平手）。
- **TO 越少越贏**；其餘 8 項越多越贏。
- 參考查詢（結算的唯一事實來源邏輯）：

  ```sql
  SELECT dr.team_id,
         SUM(s.fgm)::numeric / NULLIF(SUM(s.fga), 0) AS fg_pct,
         SUM(s.ftm)::numeric / NULLIF(SUM(s.fta), 0) AS ft_pct,
         SUM(s.tpm) tpm, SUM(s.pts) pts, SUM(s.reb) reb,
         SUM(s.ast) ast, SUM(s.stl) stl, SUM(s.blk) blk, SUM(s.tov) tov
  FROM daily_rosters dr
  JOIN nba_games g ON g.game_date = dr.game_date
  JOIN player_game_stats s ON s.game_id = g.id AND s.player_id = dr.player_id
  WHERE dr.slot_position NOT IN ('BN','IL')
    AND dr.game_date BETWEEN :week_start AND :week_end
  GROUP BY dr.team_id;
  ```
- 日期一律為 **NBA 賽程日（America/New_York）**，儲存於 `game_date`；`start_time_utc` 為實際開賽時間。

### 3.2 陣容鎖定
- 球員所屬 NBA 球隊當日比賽 `start_time_utc <= now()`（或 status 非 `scheduled`）即鎖定：不可移動、不可釋出、不可簽入。以 DB trigger 與 RPC 雙重強制，前端檢查僅為 UX。
- 無 `daily_rosters` 資料的未來日期：沿用該隊最近一個有資料日期的排陣（僅限仍屬該隊的球員，見 `team_players`）。

## 4. 預設陣容位置

每日先發 (10)：`PG, SG, G, SF, PF, F, C, UTIL, UTIL, UTIL`
板凳：`BN × 3`　傷兵名單：`IL × 2`　總計 15 格（`leagues.roster_max` 預設 15）。

- `G` = PG/SG 可放；`F` = SF/PF 可放；`UTIL` = 任何位置；`IL` 僅限傷病狀態球員（`OUT`/`INJ`）。
- 同一位置多格以 `slot_index` 區分（UTIL 0..2、BN 0..2、IL 0..1）。
- 位置設定存於 `leagues.roster_slots`（jsonb），不可硬編碼於前端。

## 5. 資料模型概要

| Table | 說明 |
|-------|------|
| `leagues` | 聯盟、賽季日期、每週交易上限、陣容格式 |
| `teams` | 玩家隊伍 (league_id, user_id) |
| `players` | NBA 球員 (`nba_person_id`, positions[], status) |
| `nba_games` | 賽程 |
| `player_game_stats` | 單場數據 |
| `team_players` | **目前擁有權**（league 內 player 唯一，併發防線） |
| `daily_rosters` | 每日陣容配置 (team, player, date, slot) |
| `transactions` | 簽約 / 釋出 / 交易紀錄 |

`team_players` 為規格外新增：「是否為自由球員」需要 O(1) 且可 unique 約束的現值，不能從 daily_rosters 推導。

## 6. 併發與寫入規範

- 所有改變擁有權的操作**只能**透過 RPC（`add_drop_player` 等），`team_players` / `transactions` 無 client 直接寫入權限。
- RPC 為 `SECURITY DEFINER`，內部必驗 `auth.uid()`；鎖定順序固定：team → players（依 id 排序），避免 deadlock。
- `unique (league_id, player_id)` 於 `team_players` 為最終防線。

## 7. RLS 原則

- 聯盟成員才能讀該聯盟資料；`players`、`nba_games`、`player_game_stats` 對 authenticated 唯讀，寫入僅 service role（Edge Function 同步 NBA 資料）。
- 隊伍擁有者僅能修改自己的 `daily_rosters`。

## 8. 待辦（後續階段）

`league_weeks` / `matchups` 表、週結算 Edge Function、NBA 資料同步、waiver、trade RPC、前端。
