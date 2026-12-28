<script setup lang="ts">
import { computed, onMounted, ref } from 'vue'
import { errMsg } from '@/lib/errors'
import { openPlayerCard } from '@/lib/playerCard'
import { supabase } from '@/lib/supabase'
import type { PlayerStatus } from '@/lib/types'
import { useLeagueStore } from '@/stores/league'

interface RosterPlayer {
  player_id: string
  full_name: string
  nba_team: string | null
  positions: string[]
  status: PlayerStatus
  slot_position: string
  purchase_salary: number
  market_salary: number
}

interface CapTeam {
  team_id: string
  team_name: string
  salary_cap: number
  base_cap: number
  cap_bonus: number
  spent_purchase: number
  spent_market: number
  s_count: number
  a_count: number
  a_limit: number
  swaps_used: number
  swap_limit: number
  players: RosterPlayer[]
}

interface MoverPlayer {
  player_id: string
  full_name: string
  nba_team: string | null
  positions: string[]
  status: PlayerStatus
  l14_gp: number
  pts: number
  reb: number
  ast: number
  market_salary: number
  season_salary: number
  delta: number
  owner_team_id: string | null
  owner_team_name: string | null
}

const lg = useLeagueStore()
const teams = ref<CapTeam[]>([])
const movers = ref<MoverPlayer[]>([])
const loading = ref(false)
const error = ref('')
const mobileTab = ref<'rosters' | 'movers'>('rosters')
const moverFilter = ref<'all' | 'up' | 'down' | 'fa'>('all')

function tierInfo(sal: number) {
  if (sal >= 28) return { label: 'S', cls: 'bg-amber-100 text-amber-800' }
  if (sal >= 21) return { label: 'A', cls: 'bg-purple-100 text-purple-800' }
  if (sal >= 13) return { label: 'B', cls: 'bg-sky-100 text-sky-800' }
  return { label: 'C', cls: 'bg-gray-100 text-gray-700' }
}

const filteredMovers = computed(() => {
  let list = movers.value
  if (moverFilter.value === 'up') list = list.filter((m) => m.delta > 0).sort((a, b) => b.delta - a.delta)
  else if (moverFilter.value === 'down') list = list.filter((m) => m.delta < 0).sort((a, b) => a.delta - b.delta)
  else if (moverFilter.value === 'fa') list = list.filter((m) => !m.owner_team_id).sort((a, b) => b.delta - a.delta)
  return list
})

function openCard(p: { player_id: string; full_name: string; nba_team: string | null; positions: string[]; status: PlayerStatus }) {
  openPlayerCard({
    id: p.player_id,
    full_name: p.full_name,
    nba_team: p.nba_team,
    positions: p.positions,
    status: p.status,
  })
}

async function load() {
  if (!lg.league) return
  loading.value = true
  error.value = ''
  try {
    const { data, error: e } = await supabase.rpc('get_salary_cap_overview', { p_league_id: lg.league.id })
    if (e) throw e
    const res = data as { teams?: CapTeam[]; movers?: MoverPlayer[] } | null
    teams.value = res?.teams ?? []
    movers.value = res?.movers ?? []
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
    <p v-if="error" class="rounded bg-red-50 px-3 py-2 text-xs text-red-700">{{ error }}</p>

    <!-- 手機版頁籤切換 -->
    <div class="flex overflow-hidden rounded-lg border border-slate-200 bg-white text-xs lg:hidden">
      <button
        type="button"
        class="flex-1 py-2 font-semibold"
        :class="mobileTab === 'rosters' ? 'bg-brand text-white' : 'text-slate-600'"
        @click="mobileTab = 'rosters'"
      >
        各隊陣容 ({{ teams.length }})
      </button>
      <button
        type="button"
        class="flex-1 py-2 font-semibold"
        :class="mobileTab === 'movers' ? 'bg-brand text-white' : 'text-slate-600'"
        @click="mobileTab = 'movers'"
      >
        身價漲跌榜 ({{ filteredMovers.length }})
      </button>
    </div>

    <div class="grid gap-4 lg:grid-cols-12 lg:items-start">
      <!-- 區塊 1：全聯盟各隊陣容總覽 -->
      <section class="min-w-0 space-y-2.5 lg:col-span-7 lg:block" :class="mobileTab === 'rosters' ? 'block' : 'hidden'">
        <h2 class="hidden text-sm font-bold text-slate-800 lg:block">全聯盟各隊陣容</h2>
        <div class="grid gap-3 sm:grid-cols-2">
          <div
            v-for="(t, idx) in teams"
            :key="t.team_id"
            class="rounded-xl border bg-white p-3"
            :class="[
              t.team_id === lg.team?.id ? 'border-brand ring-1 ring-brand/20' : 'border-slate-200',
              teams.length === 3 && idx === 2 ? 'sm:col-span-2' : '',
            ]"
          >
            <div class="flex items-start justify-between gap-2 border-b border-slate-100 pb-2">
              <div class="min-w-0">
                <div class="flex items-center gap-1.5">
                  <span class="truncate font-bold text-slate-900">{{ t.team_name }}</span>
                  <span v-if="t.team_id === lg.team?.id" class="rounded bg-purple-100 px-1.5 py-0.5 text-[10px] font-bold text-brand">我方</span>
                </div>
                <div class="mt-0.5 flex flex-wrap gap-1.5 text-[11px] text-slate-500">
                  <span>S {{ t.s_count }}/1</span>
                  <span>·</span>
                  <span>A {{ t.a_count }}/{{ t.a_limit }}</span>
                  <span>·</span>
                  <span>換人 {{ Math.max(0, t.swap_limit - t.swaps_used) }}/{{ t.swap_limit }}</span>
                </div>
              </div>
              <div class="shrink-0 text-right tabular-nums">
                <div class="text-xs font-bold" :class="t.salary_cap - t.spent_purchase < 0 ? 'text-red-600' : 'text-emerald-700'">
                  剩 ${{ t.salary_cap - t.spent_purchase }} / ${{ t.salary_cap }}
                </div>
                <div v-if="t.cap_bonus !== 0" class="text-[10px]" :class="t.cap_bonus > 0 ? 'text-emerald-600' : 'text-red-500'">
                  價差 {{ t.cap_bonus > 0 ? `+${t.cap_bonus}` : t.cap_bonus }}
                </div>
              </div>
            </div>

            <div class="mt-2 space-y-1">
              <div
                v-for="p in t.players"
                :key="p.player_id"
                class="flex items-center justify-between gap-2 rounded px-1.5 py-1 text-xs hover:bg-slate-50"
              >
                <div class="flex min-w-0 items-center gap-1.5">
                  <span class="w-9 shrink-0 rounded bg-slate-100 py-0.5 text-center text-[10px] font-bold text-slate-600">
                    {{ p.slot_position }}
                  </span>
                  <button
                    type="button"
                    class="truncate font-semibold text-[#4b00a5] hover:underline"
                    @click="openCard(p)"
                  >
                    {{ p.full_name }}
                  </button>
                  <span class="shrink-0 text-[10px] text-slate-400">{{ p.nba_team ?? 'FA' }}</span>
                </div>
                <div class="flex shrink-0 items-center gap-1 tabular-nums">
                  <span class="rounded px-1 text-[10px] font-bold" :class="tierInfo(p.purchase_salary).cls">
                    {{ tierInfo(p.purchase_salary).label }}
                  </span>
                  <span class="font-bold text-slate-800">${{ p.purchase_salary }}</span>
                  <span
                    v-if="p.market_salary !== p.purchase_salary"
                    class="text-[10px] font-semibold"
                    :class="p.market_salary > p.purchase_salary ? 'text-emerald-600' : 'text-red-500'"
                    :title="`目前市價 $${p.market_salary}`"
                  >
                    ({{ p.market_salary > p.purchase_salary ? `+${p.market_salary - p.purchase_salary}` : p.market_salary - p.purchase_salary }})
                  </span>
                </div>
              </div>
              <div v-if="!t.players.length" class="py-3 text-center text-xs text-slate-400">尚未簽入任何球員</div>
            </div>
          </div>
        </div>
      </section>

      <!-- 區塊 2：近 14 天身價漲跌榜 -->
      <section class="min-w-0 space-y-2 lg:col-span-5 lg:block" :class="mobileTab === 'movers' ? 'block' : 'hidden'">
        <div class="flex flex-wrap items-center justify-between gap-2">
          <h2 class="hidden text-sm font-bold text-slate-800 lg:block">身價漲跌榜（近14天 vs 整季）</h2>
          <div class="inline-flex overflow-hidden rounded-lg border border-slate-200 bg-white text-[11px]">
            <button
              v-for="f in [
                { k: 'all', l: '全部波動' },
                { k: 'up', l: '漲幅' },
                { k: 'down', l: '跌幅' },
                { k: 'fa', l: '自由市場' },
              ] as const"
              :key="f.k"
              type="button"
              class="px-2 py-1 font-semibold"
              :class="moverFilter === f.k ? 'bg-nav text-white' : 'text-slate-600 hover:bg-slate-50'"
              @click="moverFilter = f.k"
            >
              {{ f.l }}
            </button>
          </div>
        </div>

        <div class="max-h-[70dvh] overflow-auto rounded-xl border border-slate-200 bg-white">
          <table class="tbl">
            <thead class="sticky top-0 z-10">
              <tr>
                <th class="text-left">球員</th>
                <th class="text-right">整季→近14天</th>
                <th class="text-right">漲跌</th>
                <th class="text-left">歸屬</th>
              </tr>
            </thead>
            <tbody>
              <tr v-for="m in filteredMovers" :key="m.player_id" class="hover:bg-slate-50/70">
                <td>
                  <button
                    type="button"
                    class="font-semibold text-[#4b00a5] hover:underline"
                    @click="openCard(m)"
                  >
                    {{ m.full_name }}
                  </button>
                  <div class="text-[10px] text-slate-400">
                    {{ m.nba_team ?? 'FA' }} · {{ Number(m.pts).toFixed(1) }}分 {{ Number(m.reb).toFixed(1) }}板 {{ Number(m.ast).toFixed(1) }}助
                  </div>
                </td>
                <td class="stat text-slate-700">
                  <span class="text-slate-400">${{ m.season_salary }}</span>
                  →
                  <span class="font-bold text-slate-900">${{ m.market_salary }}</span>
                </td>
                <td class="stat font-bold" :class="m.delta > 0 ? 'text-emerald-600' : 'text-red-500'">
                  {{ m.delta > 0 ? `+${m.delta}` : m.delta }}
                </td>
                <td class="text-[11px]">
                  <span
                    v-if="m.owner_team_name"
                    class="rounded px-1.5 py-0.5"
                    :class="m.owner_team_id === lg.team?.id ? 'bg-purple-100 font-semibold text-brand' : 'bg-slate-100 text-slate-600'"
                    :title="m.owner_team_name"
                  >
                    <span class="sm:hidden">{{ m.owner_team_id === lg.team?.id ? '我方' : '已簽' }}</span>
                    <span class="hidden sm:inline">{{ m.owner_team_name }}</span>
                  </span>
                  <span
                    v-else
                    class="rounded px-1.5 py-0.5 font-semibold"
                    :class="m.delta > 0 ? 'bg-emerald-50 text-emerald-700' : 'bg-red-50 text-red-600'"
                  >
                    可簽
                  </span>
                </td>
              </tr>
              <tr v-if="!filteredMovers.length && !loading">
                <td colspan="4" class="py-6 text-center text-xs text-slate-400">尚無符合條件的身價波動球員。</td>
              </tr>
            </tbody>
          </table>
        </div>
      </section>
    </div>
  </div>
</template>
