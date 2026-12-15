# Fantasy NBA (9-Cat H2H)

類似 Yahoo Fantasy Basketball 的 9-Cat Head-to-Head 網頁應用程式，支援 2～4 人好友連線建盟、即時蛇形選秀、每日排陣鎖定、自由市場搶人與週結算對戰。

> 完整計分與資料庫設計規範請參閱 [ARCHITECTURE.md](./ARCHITECTURE.md)。

## 技術棧

- **前端**：Vue 3 (`<script setup>`)、TypeScript、Vite、Tailwind CSS v4、Pinia、Vue Router
- **後端與資料庫**：Supabase (PostgreSQL、Auth、Realtime、RPC、Edge Functions)

## 功能一覽

- **聯盟大廳 (`/lobby`)**：建立 2～4 人聯盟並產生 6 碼邀請碼、透過邀請碼加入好友聯盟、多聯盟切換、房主刪除房間。
- **即時蛇形選秀室 (`/draft`)**：Supabase Realtime 即時同步選秀順位與已選名單，支援盟主一鍵自動完成選秀；選秀完成後自動生成未來 7 天初始陣容與整季賽程。
- **我的球隊 (`/team`)**：選秀完成後解鎖。支援過去／今日／未來 7 天排陣、位置資格高亮互換、開賽自動鎖定（`start_time_utc <= now()`）、賽季／近 7 天／近 14 天／今日即時數據切換。
- **本週對戰 (`/matchup`)**：9-Cat 橫向即時比數（領先綠底標示）、多賽週切換、雙方每日先發明細與累計數據（FG% / FT% 以週總進球 ÷ 總出手計算，TO 越少越贏）。
- **自由市場 (`/players`)**：姓名搜尋、位置篩選、期間數據排序；陣容已滿時跳出 Modal 選擇釋出球員，透過資料庫交易鎖（`add_drop_player`）防止併發搶人衝突。
- **戰績榜 (`/standings`)**：聯盟內各隊累計 W-L-T 與勝率排名。

---

## 快速開始

### 1. 安裝依賴

```bash
npm install
```

### 2. 設定環境變數

複製 `.env.example` 為 `.env`，填入你的 Supabase Project 設定：

```bash
cp .env.example .env
```

```env
SUPABASE_URL=https://<your-project>.supabase.co
SUPABASE_SERVICE_ROLE_KEY=<secret_or_service_role_key>

VITE_SUPABASE_URL=https://<your-project>.supabase.co
VITE_SUPABASE_ANON_KEY=<publishable_or_anon_key>
```

### 3. 套用資料庫 Migration

打開 Supabase Dashboard → **SQL Editor**，依順序執行 `supabase/migrations/` 底下的檔案：

1. `001_init_schema.sql` — 核心資料表、RLS 與 `add_drop_player` 交易鎖 RPC
2. `002_matchups_and_scoring.sql` — `matchups` 表與 `get_weekly_matchup_scores` 週結算 RPC
3. `003_frontend_rpcs.sql` — 陣容延續、`save_lineup` 與球員期間數據查詢 RPC
4. `004_lobby_draft_standings.sql` — 聯盟邀請碼、蛇形選秀室、整季賽程生成與戰績榜 RPC
5. `005_roster_bundle_rpc.sql` — `get_my_roster_bundle` 單一合併查詢 RPC

> 建議在 Supabase Dashboard → **Authentication** → **Providers** → **Email** 關閉 **Confirm email**，好友註冊後即可直接登入對戰。

### 4. 灌入球員與模擬賽程資料

```bash
npm run seed
```

此指令會建立 30 位 NBA 球員、本週 7 天模擬比賽與 Boxscore，以及 1 組示範聯盟與 4 個測試帳號（`mock1@fantasy.test` ～ `mock4@fantasy.test`，密碼皆為 `password123`）。

若要同步真實 NBA 官方賽程、即時數據與 ESPN 傷病名單：

```bash
npm run sync            # 同步今日賽程、Boxscore 與傷病狀態
npm run sync:schedule   # 同步整季 NBA 賽程
```

### 5. 啟動開發伺服器

```bash
npm run dev
```

登入頁面提供 `mock1@fantasy.test` 與 `mock2@fantasy.test` 一鍵代入按鈕，開兩個瀏覽器視窗即可測試 1v1 建盟、選秀與對戰。

---

## 常用指令

| 指令                        | 說明                                             |
| --------------------------- | ------------------------------------------------ |
| `npm run dev`               | 啟動 Vite 前端開發伺服器                         |
| `npm run build`             | 執行 `vue-tsc --noEmit` 型別檢查與 Vite 正式建置 |
| `npm run seed`              | 重置並寫入測試聯盟、帳號、球員與本週模擬數據     |
| `npm run sync`              | 抓取 NBA CDN 當日賽程／Boxscore 與 ESPN 傷病狀態 |
| `npm run sync:schedule`     | 抓取 NBA 整季賽程                                |
| `npm run typecheck:scripts` | 檢查 `scripts/` 下 TypeScript 型別               |

---
