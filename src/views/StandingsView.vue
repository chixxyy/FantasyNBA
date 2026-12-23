<script setup lang="ts">
import { computed, onMounted, ref } from 'vue'
import { supabase } from '@/lib/supabase'
import { errMsg } from '@/lib/errors'
import { openPlayerCard, type CardPlayer } from '@/lib/playerCard'
import { useLeagueStore } from '@/stores/league'

interface StandingRow {
  team_id: string
  team_name: string
  cat_wins: number
  cat_losses: number
  cat_ties: number
  win_pct: number
}

interface RawTx {
  id: string
  type: 'add' | 'drop' | 'trade_in' | 'trade_out'
  group_id: string
  created_at: string
  team: { id: string; name: string }
  player: CardPlayer
}

interface ActivityGroup {
  group_id: string
  created_at: string
  kind: 'trade' | 'add_drop'
  items: RawTx[]
}

interface PickemStandingRow {
  team_id: string
  team_name: string
  week_wins: number
  week_losses: number
  total_wins: number
  total_losses: number
  picks: { nba_team: string; wins: number; losses?: number; locked: boolean }[]
}

const lg = useLeagueStore()
const rows = ref<StandingRow[]>([])
const pickemRows = ref<PickemStandingRow[]>([])
const txs = ref<RawTx[]>([])
const loading = ref(false)
const error = ref('')
const mobileTab = ref<'standings' | 'activity'>('standings')
const isPickem = computed(() => lg.league?.game_mode === 'pickem')

const feed = computed<ActivityGroup[]>(() => {
  const map = new Map<string, RawTx[]>()
  for (const t of txs.value) {
    const arr = map.get(t.group_id) ?? []
    arr.push(t)
    map.set(t.group_id, arr)
  }
  return [...map.entries()].map(([group_id, items]) => ({
    group_id,
    created_at: items[0].created_at,
    kind: items.some((x) => x.type === 'trade_in' || x.type === 'trade_out') ? 'trade' : 'add_drop',
    items,
  }))
})

async function load() {
  if (!lg.league) return
  loading.value = true
  error.value = ''
  try {
    if (isPickem.value) {
      const { data, error: e } = await supabase.rpc('get_pickem_board', { p_league_id: lg.league.id })
      if (e) throw e
      pickemRows.value = ((data as { standings?: PickemStandingRow[] } | null)?.standings ?? []) as PickemStandingRow[]
      return
    }
    const [stRes, txRes] = await Promise.all([
      supabase.rpc('get_league_standings', { p_league_id: lg.league.id }),
      supabase
        .from('transactions')
        .select('id, type, group_id, created_at, team:teams(id, name), player:players(id, full_name, nba_team, positions, status)')
        .eq('league_id', lg.league.id)
        .order('created_at', { ascending: false })
        .limit(40),
    ])
    if (stRes.error) throw stRes.error
    if (txRes.error) throw txRes.error
    rows.value = (stRes.data ?? []) as StandingRow[]
    txs.value = (txRes.data ?? []) as unknown as RawTx[]
  } catch (e) {
    error.value = errMsg(e)
  } finally {
    loading.value = false
  }
}

onMounted(load)
</script>

<template>
  <div class="space-y-3">
    <div class="flex flex-wrap items-center justify-between gap-2">
      <h1 class="text-lg font-bold">{{ lg.league?.name }} — 戰績與動態</h1>
      <span v-if="lg.league?.invite_code" class="text-xs text-gray-500">
        邀請碼：<code class="rounded bg-white px-1.5 py-0.5 font-mono font-bold text-gray-800">{{ lg.league.invite_code }}</code>
      </span>
    </div>

    <p v-if="error" class="rounded bg-red-50 px-3 py-2 text-xs text-red-700">{{ error }}</p>

    <!-- 勝場預測：整季累計預測勝敗場戰績榜 -->
    <section v-if="isPickem" class="space-y-2">
      <h2 class="text-sm font-bold">整季預測戰績榜（累計勝敗場）</h2>
      <div class="w-full overflow-x-auto rounded border border-gray-300 bg-white" :class="{ 'opacity-60': loading }">
        <table class="tbl min-w-[520px]">
          <thead>
            <tr>
              <th class="w-10 text-center">#</th>
              <th class="text-left">隊伍</th>
              <th class="text-left">本週預測球隊</th>
              <th class="text-right">本週 W-L</th>
              <th class="text-right">整季 W</th>
              <th class="text-right">整季 L</th>
              <th class="text-right">勝率</th>
            </tr>
          </thead>
          <tbody>
            <tr
              v-for="(r, idx) in pickemRows"
              :key="r.team_id"
              :class="r.team_id === lg.team?.id ? 'bg-purple-50 font-semibold' : 'bg-white'"
            >
              <td class="stat !text-center">{{ idx + 1 }}</td>
              <td>{{ r.team_name }}</td>
              <td>
                <div v-if="r.picks?.length" class="flex flex-wrap gap-1">
                  <span
                    v-for="pk in r.picks"
                    :key="pk.nba_team"
                    class="inline-flex items-center gap-1 rounded bg-gray-100 px-2 py-0.5 text-[11px] font-semibold text-gray-800"
                  >
                    {{ pk.nba_team }}
                    <span class="text-brand">{{ pk.wins }}W-{{ pk.losses ?? 0 }}L</span>
                    <span v-if="pk.locked" title="已開打鎖定">🔒</span>
                  </span>
                </div>
                <span v-else class="text-xs text-gray-400">尚未選擇</span>
              </td>
              <td class="stat">{{ r.week_wins }}-{{ r.week_losses ?? 0 }}</td>
              <td class="stat font-bold text-brand">{{ r.total_wins }}</td>
              <td class="stat">{{ r.total_losses ?? 0 }}</td>
              <td class="stat">
                {{
                  r.total_wins + (r.total_losses ?? 0) > 0
                    ? (r.total_wins / (r.total_wins + (r.total_losses ?? 0))).toFixed(3).replace(/^0/, '')
                    : '.000'
                }}
              </td>
            </tr>
            <tr v-if="!pickemRows.length && !loading">
              <td colspan="7" class="py-6 text-center text-gray-500">尚無戰績資料。</td>
            </tr>
          </tbody>
        </table>
      </div>
    </section>

    <template v-else>
    <!-- 手機版分頁切換（免往下滑） -->
    <div class="flex overflow-hidden rounded border border-gray-300 bg-white text-xs md:hidden">
      <button
        type="button"
        class="flex-1 py-2 font-semibold"
        :class="mobileTab === 'standings' ? 'bg-brand text-white' : 'text-gray-600'"
        @click="mobileTab = 'standings'"
      >
        戰績排名
      </button>
      <button
        type="button"
        class="flex-1 py-2 font-semibold"
        :class="mobileTab === 'activity' ? 'bg-brand text-white' : 'text-gray-600'"
        @click="mobileTab = 'activity'"
      >
        聯盟動態 ({{ feed.length }})
      </button>
    </div>

    <div class="grid gap-4 md:grid-cols-2">
      <!-- 戰績榜 -->
      <section class="min-w-0 md:block" :class="mobileTab === 'standings' ? 'block' : 'hidden'">
        <h2 class="mb-2 hidden text-sm font-bold md:block">戰績排名</h2>
        <div class="w-full overflow-x-auto rounded border border-gray-300 bg-white" :class="{ 'opacity-60': loading }">
          <table class="tbl">
            <thead>
              <tr>
                <th class="w-10 text-center">#</th>
                <th class="text-left">隊伍</th>
                <th class="text-right">W</th>
                <th class="text-right">L</th>
                <th class="text-right">T</th>
                <th class="text-right">勝率</th>
              </tr>
            </thead>
            <tbody>
              <tr
                v-for="(r, idx) in rows"
                :key="r.team_id"
                :class="r.team_id === lg.team?.id ? 'bg-purple-50 font-semibold' : 'bg-white'"
              >
                <td class="stat !text-center">{{ idx + 1 }}</td>
                <td>{{ r.team_name }}</td>
                <td class="stat">{{ r.cat_wins }}</td>
                <td class="stat">{{ r.cat_losses }}</td>
                <td class="stat">{{ r.cat_ties }}</td>
                <td class="stat">{{ Number(r.win_pct).toFixed(3).replace(/^0/, '') }}</td>
              </tr>
              <tr v-if="!rows.length && !loading">
                <td colspan="6" class="py-6 text-center text-gray-500">尚無戰績資料。</td>
              </tr>
            </tbody>
          </table>
        </div>
      </section>

      <!-- 聯盟動態牆 -->
      <section class="min-w-0 md:block" :class="mobileTab === 'activity' ? 'block' : 'hidden'">
        <h2 class="mb-2 hidden text-sm font-bold md:block">最新動態牆（簽約 / 釋出 / 交易）</h2>
        <div class="rounded border border-gray-300 bg-white p-3">
          <ul v-if="feed.length" class="max-h-96 divide-y divide-gray-100 overflow-y-auto text-xs">
            <li v-for="g in feed" :key="g.group_id" class="space-y-1 py-2">
              <div class="flex items-center justify-between text-[11px] text-gray-400">
                <span
                  class="rounded px-1.5 py-0.5 font-semibold"
                  :class="g.kind === 'trade' ? 'bg-purple-100 text-brand' : 'bg-gray-100 text-gray-700'"
                >
                  {{ g.kind === 'trade' ? '球員交易' : '自由市場' }}
                </span>
                <span>{{ new Date(g.created_at).toLocaleString('zh-TW', { month: 'numeric', day: 'numeric', hour: '2-digit', minute: '2-digit' }) }}</span>
              </div>
              <div class="space-y-0.5">
                <div
                  v-for="it in g.items"
                  :key="it.id"
                  class="flex flex-wrap items-center gap-1 text-gray-700"
                >
                  <b class="text-gray-900">{{ it.team.name }}</b>
                  <span
                    class="font-semibold"
                    :class="
                      it.type === 'add' || it.type === 'trade_in'
                        ? 'text-green-700'
                        : 'text-red-600'
                    "
                  >
                    {{ it.type === 'add' ? '簽入' : it.type === 'drop' ? '釋出' : it.type === 'trade_in' ? '換得' : '送出' }}
                  </span>
                  <button
                    type="button"
                    class="font-semibold text-[#4b00a5] hover:underline"
                    @click="openPlayerCard(it.player)"
                  >
                    {{ it.player.full_name }}
                  </button>
                  <span class="text-gray-400">({{ it.player.nba_team ?? 'FA' }})</span>
                </div>
              </div>
            </li>
          </ul>
          <p v-else-if="!loading" class="py-6 text-center text-xs text-gray-500">
            尚無簽約或交易動態。
          </p>
        </div>
      </section>
    </div>
    </template>
  </div>
</template>
