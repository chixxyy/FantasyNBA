# Fantasy NBA (9-Cat H2H)

類似 Yahoo Fantasy Basketball 的 9-Cat Head-to-Head 網頁應用程式，支援手機與桌面 RWD，提供 2～4 人好友連線建盟、即時蛇形選秀、每日排陣鎖定、自由市場搶人、玩家間交易與週結算對戰。

> 完整計分與資料庫設計規範請參閱 [ARCHITECTURE.md](./ARCHITECTURE.md)。

## 技術棧

- **前端**：Vue 3 (`<script setup>`)、TypeScript、Vite、Tailwind CSS v4、Pinia、Vue Router
- **後端與資料庫**：Supabase (PostgreSQL、Auth、Realtime、RPC、Edge Functions)

## 功能一覽

- **聯盟大廳 (`/lobby`)**：建立 2～4 人聯盟並產生 6 碼邀請碼、透過邀請碼加入好友聯盟、多聯盟切換、房主刪除房間（含防呆確認彈窗）。
- **即時蛇形選秀室 (`/draft`)**：Supabase Realtime 即時同步選秀順位與已選名單，支援分頁瀏覽全聯盟球員、欄位排序與盟主一鍵自動完成選秀；選秀完成後自動生成未來 7 天初始陣容與整季賽程。
- **我的球隊 (`/team`)**：選秀完成後解鎖。支援過去／今日／未來 7 天排陣、先發／板凳快速篩選、位置資格高亮互換、開賽自動鎖定（`start_time_utc <= now()`）、賽季／近 7 天／近 14 天／今日即時數據切換（單一 Bundle RPC + 前端快取）。
- **本週對戰 (`/matchup`)**：9-Cat 橫向即時比數（領先綠底標示）、多賽週切換、單日與隊伍切換檢視先發明細（FG% / FT% 以週總進球 ÷ 總出手計算，TO 越少越贏）。
- **自由市場 (`/players`)**：姓名搜尋、位置篩選、期間數據排序；陣容已滿時跳出 Modal 選擇釋出球員，透過資料庫交易鎖（`add_drop_player`）防止併發搶人衝突。
- **球員交易 (`/trade`)**：向聯盟其他玩家發起 1 換 1 或多換多交易提案，Supabase Realtime 即時通知；接收方同意後原子交換球員並鎖定檢查。
- **戰績榜 (`/standings`)**：聯盟內各隊累計 W-L-T 與勝率排名。
- **新手導覽 & 手機 RWD**：首次登入自動彈出 4 步驟新手導覽（頂部可隨時重開）；手機版採底部固定 Tab Bar 與分頁化版面，減少垂直捲動。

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
6. `006_trades.sql` — `trades` 資料表與玩家間交易 RPC（`propose_trade` / `respond_trade` / `cancel_trade`）

> 建議在 Supabase Dashboard → **Authentication** → **Providers** → **Email** 關閉 **Confirm email**，好友註冊後即可直接登入對戰。


### 4. 同步真實 NBA 資料（或灌入模擬數據）

同步模組優先呼叫 NBA 官方 CDN，若遇阻擋（HTTP 403）會自動備援切換至 **ESPN 公開 API**（免 Key）：

```bash
# 首次建置：抓取 30 支 NBA 球隊完整現役名單與傷病狀態
npm run sync:rosters

# 首次補齊：回補過去 60 天真實比賽數據＋未來 14 天賽程
npm run sync -- --days=60 --schedule

# 日常更新：只抓當日比賽、即時 Boxscore 與傷病（幾秒完成）
npm run sync

# 每週例行：補齊過去 7 天數據＋未來 14 天賽程
npm run sync -- --days=7 --schedule
```

若僅需非比賽時間的測試帳號與模擬數據，可執行：

```bash
npm run seed
```

### 5. 啟動開發伺服器

```bash
npm run dev
```


## 部署至 Vercel

專案已包含 [vercel.json](./vercel.json)（SPA 路由 rewrite）。部署步驟：

1. 將專案推上 GitHub 並匯入 Vercel（Framework Preset 選 **Vite**）。
2. 在 Vercel **Environment Variables** 加入（Type 選 **Config**，勿放 `SERVICE_ROLE_KEY`）：
   - `VITE_SUPABASE_URL`
   - `VITE_SUPABASE_ANON_KEY`
3. 到 Supabase Dashboard → **Authentication → URL Configuration**，將 Vercel 網址填入 **Site URL** 與 **Redirect URLs**。

---

## 常用指令

| 指令                        | 說明                                             |
| ---                         | ---                                              |
| `npm run dev`               | 啟動 Vite 前端開發伺服器                         |
| `npm run build`             | 執行 `vue-tsc --noEmit` 型別檢查與 Vite 正式建置 |
| `npm run sync`              | 同步今日賽程、Boxscore 與傷病狀態                |
| `npm run sync:rosters`      | 抓取 30 支 NBA 球隊完整現役名單與傷病            |
| `npm run sync:schedule`     | 同步未來賽程                                     |
| `npm run seed`              | 重置並寫入測試聯盟、帳號、球員與模擬數據         |
| `npm run typecheck:scripts` | 檢查 `scripts/` 下 TypeScript 型別               |

---

## 專案結構

```text
├── ARCHITECTURE.md                  # 9-Cat 規則、鎖定與資料模型規範
├── vercel.json                      # Vercel SPA 路由 rewrite 設定
├── scripts/
│   ├── lib/sync-core.ts             # NBA CDN & ESPN 資料同步核心（Node / Deno 共用）
│   ├── sync-nba-data.ts             # CLI 同步入口（支援 --rosters / --schedule / --days=N）
│   └── seed-mock-data.ts            # 模擬聯盟與賽程資料產生器
├── src/
│   ├── components/                  # NavBar、GuideModal、ConfirmModal、AddDropModal、DatePicker、PlayerCell
│   ├── lib/                         # Supabase client、日期（America/New_York）、9-Cat 計算
│   ├── stores/                      # Pinia stores（auth、league、roster、matchup、market）
│   └── views/                       # Login、Lobby、Draft、MyTeam、Matchup、Players、Trade、Standings
└── supabase/
    ├── functions/sync-nba-data/     # Supabase Edge Function 同步入口
    └── migrations/                  # 001 ~ 006 SQL Migrations
```
