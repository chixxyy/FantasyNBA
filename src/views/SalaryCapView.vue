<script setup lang="ts">
import { computed, onMounted, ref, watch } from 'vue'
import ConfirmModal from '@/components/ConfirmModal.vue'
import PlayerCell from '@/components/PlayerCell.vue'
import { nowMs } from '@/lib/clock'
import { addDays, mondayOf, nyToday } from '@/lib/dates'
import { errMsg } from '@/lib/errors'
import { slotEligible } from '@/lib/roster'
import { supabase } from '@/lib/supabase'
import type { Game, Player } from '@/lib/types'
import { useLeagueStore } from '@/stores/league'
import { useRosterStore } from '@/stores/roster'

interface PoolPlayer extends Player {
  gp: number
  pts: number
  reb: number
  ast: number
  stl: number
  blk: number
  tpm: number
  tov: number
  salary: number
  market_salary?: number
  owner_team_id?: string | null
  owner_team_name?: string | null
}

const SLOTS = ['PG', 'SG', 'SF', 'PF', 'C', 'UTIL'] as const
const POSITIONS = ['', 'PG', 'SG', 'SF', 'PF', 'C'] as const
const TIERS = [
  { key: '', label: '全階級', short: '全' },
  { key: 'S', label: 'S ($28+)', short: 'S' },
  { key: 'A', label: 'A ($21–27)', short: 'A' },
  { key: 'B', label: 'B ($13–20)', short: 'B' },
  { key: 'C', label: 'C ($5–12)', short: 'C' },
] as const
const PAGE_SIZE = 20

const lg = useLeagueStore()
const roster = useRosterStore()

const search = ref('')
const position = ref('')
const tier = ref('')
const schedFilter = ref<'all' | 'today' | 'tomorrow'>('all')
const scheduleTeams = ref<{ today: Set<string>; tomorrow: Set<string> } | null>(null)
const page = ref(0)
const pool = ref<PoolPlayer[]>([])
const fullSliceMode = ref(false)
const hasMore = ref(false)
const loading = ref(false)
const saving = ref(false)
const error = ref('')
const notice = ref('')

// slot -> PoolPlayer (or Player with salary)
const lineup = ref<Record<string, PoolPlayer | null>>({
  PG: null,
  SG: null,
  SF: null,
  PF: null,
  C: null,
  UTIL: null,
})

const capBonus = ref(0)
const initialPlayers = ref<Record<string, { purchase: number; market: number }>>({})
const pendingDelta = computed(() =>
  Object.entries(initialPlayers.value).reduce((sum, [pid, info]) => {
    if (selectedIds.value.has(pid)) return sum
    return sum + (info.market - info.purchase)
  }, 0),
)
const cap = computed(() => (lg.league?.salary_cap ?? 100) + capBonus.value + pendingDelta.value)
const totalSalary = computed(() =>
  Object.values(lineup.value).reduce((sum, p) => sum + (p?.salary ?? 0), 0),
)
const remaining = computed(() => cap.value - totalSalary.value)
const selectedIds = computed(
  () => new Set(Object.values(lineup.value).filter((p): p is PoolPlayer => !!p).map((p) => p.id)),
)
const filledCount = computed(() => selectedIds.value.size)

function tierOf(salary: number) {
  if (salary >= 28) return { key: 'S' as const, cls: 'bg-amber-100 text-amber-800' }
  if (salary >= 21) return { key: 'A' as const, cls: 'bg-purple-100 text-purple-800' }
  if (salary >= 13) return { key: 'B' as const, cls: 'bg-sky-100 text-sky-800' }
  return { key: 'C' as const, cls: 'bg-gray-100 text-gray-700' }
}

const aLimit = computed(() => 2 + Math.max(0, Math.floor((cap.value - (lg.league?.salary_cap ?? 100)) / 10)))
const sCount = computed(
  () => Object.values(lineup.value).filter((p) => p && p.salary >= 28).length,
)
const aCount = computed(
  () => Object.values(lineup.value).filter((p) => p && p.salary >= 21 && p.salary <= 27).length,
)
const tierError = computed(() => sCount.value > 1 || aCount.value > aLimit.value)
const swapsUsed = ref(0)
const swapLimit = computed(() => lg.league?.weekly_transaction_limit ?? 3)
const swapsRemaining = computed(() => Math.max(0, swapLimit.value - swapsUsed.value))

async function ensureScheduleTeams() {
  if (scheduleTeams.value) return scheduleTeams.value
  const t = nyToday(new Date(nowMs.value))
  const tmr = addDays(t, 1)
  const { data, error: e } = await supabase
    .from('nba_games')
    .select('game_date, home_team, away_team, start_time_utc, status')
    .in('game_date', [t, tmr])
  if (e) throw e
  const todaySet = new Set<string>()
  const tomorrowSet = new Set<string>()
  const now = nowMs.value
  for (const g of (data ?? []) as Pick<Game, 'game_date' | 'home_team' | 'away_team' | 'start_time_utc' | 'status'>[]) {
    if (g.game_date === t) {
      if (g.status === 'scheduled' && Date.parse(g.start_time_utc) > now) {
        todaySet.add(g.home_team)
        todaySet.add(g.away_team)
      }
    } else if (g.game_date === tmr) {
      tomorrowSet.add(g.home_team)
      tomorrowSet.add(g.away_team)
    }
  }
  scheduleTeams.value = { today: todaySet, tomorrow: tomorrowSet }
  return scheduleTeams.value
}

async function fetchPool() {
  if (!lg.league) return
  loading.value = true
  error.value = ''
  try {
    const filteringSched = schedFilter.value !== 'all'
    const batchMode = filteringSched || tier.value !== ''
    fullSliceMode.value = batchMode
    const sched = filteringSched ? await ensureScheduleTeams() : null
    const { data, error: e } = await supabase.rpc('get_salary_cap_pool', {
      p_league_id: lg.league.id,
      p_search: search.value || null,
      p_position: position.value || null,
      p_limit: batchMode ? 200 : PAGE_SIZE + 1,
      p_offset: batchMode ? 0 : page.value * PAGE_SIZE,
      p_tier: tier.value || null,
    })
    if (e) throw e
    let list = (data ?? []) as PoolPlayer[]
    if (filteringSched && sched) {
      const set = schedFilter.value === 'today' ? sched.today : sched.tomorrow
      list = list.filter((p) => p.nba_team && set.has(p.nba_team))
    }
    if (batchMode) {
      pool.value = list
    } else {
      hasMore.value = list.length > PAGE_SIZE
      pool.value = list.slice(0, PAGE_SIZE)
    }
  } catch (e) {
    error.value = errMsg(e)
  } finally {
    loading.value = false
  }
}

const displayedPool = computed(() => {
  let list = pool.value
  if (tier.value !== '') {
    const rem = remaining.value
    list = [...list].sort((a, b) => {
      const aAff = effPlayer(a).salary <= rem ? 0 : 1
      const bAff = effPlayer(b).salary <= rem ? 0 : 1
      if (aAff !== bAff) return aAff - bAff
      if (b.salary !== a.salary) return b.salary - a.salary
      return Number(b.pts) - Number(a.pts)
    })
  }
  if (fullSliceMode.value) {
    const start = page.value * PAGE_SIZE
    return list.slice(start, start + PAGE_SIZE)
  }
  return list
})

const canNextPage = computed(() =>
  fullSliceMode.value ? pool.value.length > (page.value + 1) * PAGE_SIZE : hasMore.value,
)

async function initRoster() {
  if (!lg.league || !lg.team) return
  await roster.load()
  const [poolRes, statusRes] = await Promise.all([
    supabase.rpc('get_salary_cap_pool', {
      p_league_id: lg.league.id,
      p_search: null,
      p_position: null,
      p_limit: 200,
      p_offset: 0,
    }),
    supabase.rpc('get_my_salary_cap_status', { p_team_id: lg.team.id }),
  ])
  if (poolRes.error) {
    error.value = errMsg(poolRes.error)
    return
  }
  const statusData = statusRes.data as {
    cap_bonus?: number
    players?: Record<string, { purchase_salary: number; market_salary: number }>
  } | null
  capBonus.value = statusData?.cap_bonus ?? 0
  const lockedMap = statusData?.players ?? {}

  const salMap = new Map(((poolRes.data ?? []) as PoolPlayer[]).map((p) => [p.id, p]))
  const slotSet = new Set<string>(SLOTS)
  const missing = roster.rows.filter((r) => slotSet.has(r.slot) && !salMap.has(r.player.id))
  if (missing.length) {
    const extra = await Promise.all(
      missing.map((r) =>
        supabase.rpc('get_salary_cap_pool', {
          p_league_id: lg.league!.id,
          p_search: r.player.full_name,
          p_position: null,
          p_limit: 50,
          p_offset: 0,
        }),
      ),
    )
    for (const res of extra) {
      if (res.error) {
        error.value = errMsg(res.error)
        return
      }
      for (const p of (res.data ?? []) as PoolPlayer[]) salMap.set(p.id, p)
    }
  }
  const next: Record<string, PoolPlayer | null> = { PG: null, SG: null, SF: null, PF: null, C: null, UTIL: null }
  const initMap: Record<string, { purchase: number; market: number }> = {}
  for (const r of roster.rows) {
    if (r.slot in next) {
      const found = salMap.get(r.player.id)
      if (!found) {
        error.value = `無法取得 ${r.player.full_name} 的即時薪資，請重新整理後再試。`
        return
      }
      const lp = lockedMap[r.player.id]
      const purchase = lp?.purchase_salary ?? found.salary
      const market = lp?.market_salary ?? found.salary
      initMap[r.player.id] = { purchase, market }
      next[r.slot] = { ...found, salary: purchase, market_salary: market }
    }
  }
  initialPlayers.value = initMap
  lineup.value = next
}

async function loadSwapsUsed() {
  if (!lg.league || !lg.team) return
  const ws = mondayOf(nyToday(new Date(nowMs.value)))
  const we = addDays(ws, 6)
  const { count } = await supabase
    .from('transactions')
    .select('id', { count: 'exact', head: true })
    .eq('team_id', lg.team.id)
    .eq('type', 'drop')
    .gte('game_date', ws)
    .lte('game_date', we)
  swapsUsed.value = count ?? 0
}

onMounted(async () => {
  await Promise.all([fetchPool(), initRoster(), loadSwapsUsed()])
})

let searchTimer: ReturnType<typeof setTimeout> | undefined
watch(search, () => {
  clearTimeout(searchTimer)
  searchTimer = setTimeout(() => {
    page.value = 0
    fetchPool()
  }, 250)
})

function setPosition(pos: string) {
  position.value = pos
  page.value = 0
  fetchPool()
}

function setTier(t: string) {
  tier.value = t
  page.value = 0
  fetchPool()
}

function setSchedFilter(f: 'all' | 'today' | 'tomorrow') {
  schedFilter.value = f
  page.value = 0
  fetchPool()
}

function findTargetSlot(p: PoolPlayer): string | null {
  const direct = SLOTS.find((s) => !lineup.value[s] && slotEligible(p, s))
  if (direct) return direct
  // If UTIL is occupied by someone who can move to an empty primary slot, free UTIL for p
  const utilPlayer = lineup.value.UTIL
  if (utilPlayer) {
    const moveTo = SLOTS.find((s) => s !== 'UTIL' && !lineup.value[s] && slotEligible(utilPlayer, s))
    if (moveTo) return 'UTIL'
  }
  return null
}

function effPlayer(p: PoolPlayer): PoolPlayer {
  const init = initialPlayers.value[p.id]
  return init ? { ...p, salary: init.purchase, market_salary: init.market } : p
}

function blockReason(p: PoolPlayer): string | null {
  const ep = effPlayer(p)
  if (filledCount.value >= 6) return '已滿 6 人'
  if (ep.salary >= 28 && sCount.value >= 1) return 'S級已滿'
  if (ep.salary >= 21 && ep.salary <= 27 && aCount.value >= aLimit.value) return 'A級已滿'
  if (ep.salary > remaining.value) return '預算不足'
  if (!findTargetSlot(ep)) return '無對應空位'
  return null
}

function addPlayer(p: PoolPlayer) {
  if (lg.league?.is_archived) return
  if (selectedIds.value.has(p.id)) return
  const ep = effPlayer(p)
  error.value = ''
  notice.value = ''
  if (ep.salary >= 28 && sCount.value >= 1) {
    error.value = 'S 級頂薪球員（$28 以上）最多只能選 1 位，避免壟斷！'
    return
  }
  if (ep.salary >= 21 && ep.salary <= 27 && aCount.value >= aLimit.value) {
    error.value = `A 級球星（$21–$27）目前最多只能選 ${aLimit.value} 位（總預算每 +$10 多解鎖 1 名）。`
    return
  }
  if (ep.salary > remaining.value) {
    error.value = `剩餘預算不足（需 $${ep.salary}，目前剩 $${remaining.value}）。`
    return
  }
  const direct = SLOTS.find((s) => !lineup.value[s] && slotEligible(ep, s))
  if (direct) {
    lineup.value = { ...lineup.value, [direct]: ep }
    return
  }
  const utilPlayer = lineup.value.UTIL
  const moveTo = utilPlayer
    ? SLOTS.find((s) => s !== 'UTIL' && !lineup.value[s] && slotEligible(utilPlayer, s))
    : undefined
  if (utilPlayer && moveTo) {
    lineup.value = { ...lineup.value, [moveTo]: utilPlayer, UTIL: ep }
    return
  }
  error.value = '沒有符合該球員位置的空餘先發格位，請先移除一位球員。'
}

const pendingRemove = ref<{ slot: string; player: PoolPlayer } | null>(null)

function removeSlot(slot: string) {
  if (lg.league?.is_archived) return
  const cur = lineup.value[slot]
  if (!cur) return
  if (roster.locked(cur)) {
    error.value = `${cur.full_name} 今日比賽已開打，無法異動。`
    return
  }
  pendingRemove.value = { slot, player: cur }
}

function confirmRemove() {
  if (!pendingRemove.value) return
  lineup.value = { ...lineup.value, [pendingRemove.value.slot]: null }
  pendingRemove.value = null
}

async function saveLineup() {
  if (!lg.team || remaining.value < 0) return
  saving.value = true
  error.value = ''
  notice.value = ''
  try {
    const payload = SLOTS.flatMap((slot) => {
      const p = lineup.value[slot]
      return p ? [{ player_id: p.id, slot_position: slot, slot_index: 0 }] : []
    })
    const { error: e } = await supabase.rpc('save_salary_cap_roster', {
      p_team_id: lg.team.id,
      p_lineup: payload,
    })
    if (e) throw e
    roster.invalidate()
    await Promise.all([initRoster(), loadSwapsUsed(), fetchPool()])
    notice.value = `陣容已儲存（共 ${filledCount.value}/6 人，花費 $${totalSalary.value} / $${cap.value}）。`
  } catch (e) {
    error.value = errMsg(e)
  } finally {
    saving.value = false
  }
}
</script>

<template>
  <div class="space-y-3">
    <div class="flex items-center justify-between gap-1.5 sm:gap-2">
      <div class="flex min-w-0 items-center gap-1.5 sm:gap-2">
        <div class="flex shrink-0 items-center gap-1 rounded-lg border border-slate-200 bg-white px-2 py-1.5 text-[10px] font-semibold sm:gap-1.5 sm:px-2.5 sm:text-[11px]">
          <span :class="sCount > 1 ? 'text-red-600' : 'text-amber-700'">S<span class="hidden sm:inline">級</span> {{ sCount }}/1</span>
          <span class="text-slate-300">|</span>
          <span :class="aCount > aLimit ? 'text-red-600' : 'text-purple-700'">A<span class="hidden sm:inline">級</span> {{ aCount }}/{{ aLimit }}</span>
          <span class="text-slate-300">|</span>
          <span :class="swapsRemaining === 0 ? 'text-red-600' : 'text-slate-700'"><span class="hidden sm:inline">剩餘</span>換<span class="hidden sm:inline">人</span> {{ swapsRemaining }}/{{ swapLimit }}</span>
        </div>
        <div
          class="min-w-0 truncate rounded-lg border px-2 py-1.5 text-[11px] font-bold tabular-nums sm:px-3 sm:text-xs"
          :class="remaining < 0 ? 'border-red-300 bg-red-50 text-red-700' : 'border-emerald-300 bg-emerald-50 text-emerald-800'"
        >
          <span class="sm:hidden">剩餘 ${{ remaining }}/${{ cap }}</span>
          <span class="hidden sm:inline">剩餘預算：${{ remaining }} / ${{ cap }}</span>
        </div>
      </div>
      <button
        v-if="!lg.league?.is_archived"
        type="button"
        class="btn-primary shrink-0 !px-2.5 !py-1.5 sm:!px-3"
        :disabled="saving || remaining < 0 || tierError"
        @click="saveLineup"
      >
        <template v-if="saving">儲存中...</template>
        <template v-else>
          <span class="sm:hidden">儲存</span>
          <span class="hidden sm:inline">儲存陣容</span>
        </template>
      </button>
    </div>

    <p v-if="error" class="rounded bg-red-50 px-3 py-2 text-xs text-red-700">{{ error }}</p>
    <p v-if="notice" class="rounded bg-green-50 px-3 py-2 text-xs text-green-800">{{ notice }}</p>
    <p
      v-if="remaining < 0 || tierError"
      class="rounded border border-red-300 bg-red-50 px-3 py-2 text-xs font-medium text-red-800"
    >
      ⚠️ 目前陣容已超標（{{ remaining < 0 ? `預算超支 $${-remaining}` : 'S/A 級人數超限' }}），請移除或替換高薪球員並儲存！（超標調整降薪不會扣換人次數）
    </p>

    <!-- 目前 6 格先發 -->
    <section class="grid grid-cols-2 gap-2 sm:grid-cols-3 lg:grid-cols-6">
      <div
        v-for="slot in SLOTS"
        :key="slot"
        class="flex flex-col justify-between rounded border bg-white p-2 text-xs"
        :class="lineup[slot] ? 'border-brand/40' : 'border-dashed border-gray-300'"
      >
        <div class="flex items-center justify-between">
          <span class="rounded bg-gray-100 px-1.5 py-0.5 text-[10px] font-bold text-gray-700">{{ slot }}</span>
          <span v-if="lineup[slot]" class="flex items-center gap-1 font-bold text-brand tabular-nums">
            <span class="rounded px-1 text-[10px]" :class="tierOf(lineup[slot]!.salary).cls">{{ tierOf(lineup[slot]!.salary).key }}</span>
            ${{ lineup[slot]!.salary }}
            <span
              v-if="lineup[slot]!.market_salary !== undefined && lineup[slot]!.market_salary !== lineup[slot]!.salary"
              class="inline-flex items-center gap-0.5 text-[10px] font-medium"
              :class="lineup[slot]!.market_salary! > lineup[slot]!.salary ? 'text-emerald-600' : 'text-red-500'"
            >
              (現<span class="rounded px-0.5 text-[9px] font-bold" :class="tierOf(lineup[slot]!.market_salary!).cls">{{ tierOf(lineup[slot]!.market_salary!).key }}</span>${{ lineup[slot]!.market_salary }})
            </span>
          </span>
        </div>
        <div v-if="lineup[slot]" class="mt-1.5 flex items-center justify-between gap-1">
          <div class="min-w-0">
            <PlayerCell :player="lineup[slot]!" />
          </div>
          <button
            v-if="!lg.league?.is_archived"
            type="button"
            class="shrink-0 rounded px-1.5 py-0.5 text-gray-400 hover:bg-red-50 hover:text-red-600"
            title="移除"
            @click="removeSlot(slot)"
          >
            ✕
          </button>
        </div>
        <div v-else class="mt-2 py-1 text-center text-[11px] text-gray-400">尚未選擇</div>
      </div>
    </section>

    <!-- 搜尋與篩選（最多兩排） -->
    <div class="space-y-1.5">
      <div class="flex items-center gap-1.5">
        <input
          v-model="search"
          type="search"
          placeholder="搜尋球員姓名..."
          class="min-w-0 flex-1 rounded border border-gray-300 bg-white px-2.5 py-1 text-xs sm:max-w-56 sm:py-1.5 sm:text-sm"
        />
        <div class="flex shrink-0 overflow-hidden rounded border border-gray-300 bg-white text-[11px] sm:text-xs">
          <button
            v-for="s in [
              { key: 'all', label: '全賽程', full: '全部賽程' },
              { key: 'today', label: '未賽', full: '今日未開賽' },
              { key: 'tomorrow', label: '明日', full: '明日出賽' },
            ] as const"
            :key="s.key"
            type="button"
            class="px-2 py-1 font-medium sm:px-2.5 sm:py-1.5"
            :class="schedFilter === s.key ? 'bg-amber-500 text-white' : 'hover:bg-gray-100'"
            @click="setSchedFilter(s.key)"
          >
            <span class="sm:hidden">{{ s.label }}</span>
            <span class="hidden sm:inline">{{ s.full }}</span>
          </button>
        </div>
      </div>

      <div class="flex w-full items-center gap-1.5 sm:w-auto">
        <div class="flex flex-[6] overflow-hidden rounded border border-gray-300 bg-white text-[11px] sm:flex-initial sm:text-xs">
          <button
            v-for="pos in POSITIONS"
            :key="pos || 'ALL'"
            type="button"
            class="flex-1 py-1 text-center font-medium sm:flex-initial sm:px-2.5 sm:py-1.5"
            :class="position === pos ? 'bg-nav text-white' : 'hover:bg-gray-100'"
            @click="setPosition(pos)"
          >
            {{ pos || '全部' }}
          </button>
        </div>
        <div class="flex flex-[5] overflow-hidden rounded border border-gray-300 bg-white text-[11px] sm:flex-initial sm:text-xs">
          <button
            v-for="t in TIERS"
            :key="t.key || 'ALL_TIER'"
            type="button"
            class="flex-1 py-1 text-center font-medium sm:flex-initial sm:px-2.5 sm:py-1.5"
            :class="tier === t.key ? 'bg-brand text-white' : 'hover:bg-gray-100'"
            @click="setTier(t.key)"
          >
            <span class="sm:hidden">{{ t.short }}</span>
            <span class="hidden sm:inline">{{ t.label }}</span>
          </button>
        </div>
      </div>
    </div>

    <!-- 球員薪資池 -->
    <div class="w-full max-w-full overflow-x-auto rounded border border-gray-300 bg-white" :class="{ 'opacity-60': loading }">
      <table class="tbl min-w-[680px]">
        <thead>
          <tr>
            <th class="sticky left-0 z-10 w-14 text-center sm:w-16">操作</th>
            <th class="sticky left-14 z-10 min-w-[140px] text-left sm:left-16 sm:min-w-[180px]">球員</th>
            <th class="text-right">薪資</th>
            <th class="text-right">PTS</th>
            <th class="text-right">REB</th>
            <th class="text-right">AST</th>
            <th class="text-right">3PM</th>
            <th class="text-right">ST</th>
            <th class="text-right">BLK</th>
          </tr>
        </thead>
        <tbody>
          <tr v-for="p in displayedPool" :key="p.id" class="bg-white hover:bg-gray-50">
            <td class="sticky left-0 z-10 bg-inherit text-center">
              <span v-if="selectedIds.has(p.id)" class="text-xs font-semibold text-emerald-700">已選</span>
              <span
                v-else-if="p.owner_team_id && p.owner_team_id !== lg.team?.id"
                class="text-[11px] text-gray-400"
              >
                已被選
              </span>
              <span
                v-else-if="blockReason(p)"
                class="text-[11px] text-gray-400"
              >
                {{ blockReason(p) }}
              </span>
              <button
                v-else
                type="button"
                class="btn-primary !px-2 !py-0.5 !text-xs"
                :disabled="lg.league?.is_archived"
                @click="addPlayer(p)"
              >
                加入
              </button>
            </td>
            <td class="sticky left-14 z-10 bg-inherit sm:left-16">
              <PlayerCell :player="p" />
            </td>
            <td class="stat font-bold text-brand">
              <span class="mr-1 rounded px-1 py-0.5 text-[10px]" :class="tierOf(p.salary).cls">{{ tierOf(p.salary).key }}</span>
              ${{ p.salary }}
            </td>
            <td class="stat">{{ Number(p.pts).toFixed(1) }}</td>
            <td class="stat">{{ Number(p.reb).toFixed(1) }}</td>
            <td class="stat">{{ Number(p.ast).toFixed(1) }}</td>
            <td class="stat">{{ Number(p.tpm).toFixed(1) }}</td>
            <td class="stat">{{ Number(p.stl).toFixed(1) }}</td>
            <td class="stat">{{ Number(p.blk).toFixed(1) }}</td>
          </tr>
        </tbody>
      </table>
    </div>

    <div class="flex items-center justify-between text-xs text-gray-500">
      <button type="button" class="btn-ghost" :disabled="page === 0" @click="page--; if (!fullSliceMode) fetchPool()">上一頁</button>
      <span>第 {{ page + 1 }} 頁</span>
      <button type="button" class="btn-ghost" :disabled="!canNextPage" @click="page++; if (!fullSliceMode) fetchPool()">下一頁</button>
    </div>

    <ConfirmModal
      v-if="pendingRemove"
      danger
      title="確定要解約移除球員？"
      :message="`球員：${pendingRemove.player.full_name}（${pendingRemove.slot} 格位）\n買入薪資：$${pendingRemove.player.salary}（${tierOf(pendingRemove.player.salary).key} 級）\n當前市價：$${pendingRemove.player.market_salary ?? pendingRemove.player.salary}（售出可收回此預算）\n\n移除後按下「儲存陣容」即正式生效。`"
      confirm-label="確認移除"
      @confirm="confirmRemove"
      @cancel="pendingRemove = null"
    />
  </div>
</template>
