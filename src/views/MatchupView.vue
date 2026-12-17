<script setup lang="ts">
import { computed, onMounted, onUnmounted, ref, watch } from 'vue'
import PlayerCell from '@/components/PlayerCell.vue'
import { fmtDay, nyToday } from '@/lib/dates'
import { CATS, fmtStat, lineToCats, type StatLine } from '@/lib/stats'
import { supabase } from '@/lib/supabase'
import { useLeagueStore } from '@/stores/league'
import { useMatchupStore } from '@/stores/matchup'

const lg = useLeagueStore()
const store = useMatchupStore()
const capStatus = ref<{ total_salary: number; salary_cap: number; over_cap: boolean; over_tier: boolean } | null>(null)
async function checkCapStatus() {
  if (lg.league?.game_mode !== 'salary_cap' || !lg.team) {
    capStatus.value = null
    return
  }
  const { data } = await supabase.rpc('get_my_salary_cap_status', { p_team_id: lg.team.id })
  capStatus.value = (data as typeof capStatus.value) ?? null
}

let pollTimer: ReturnType<typeof setInterval> | undefined
function onVis() {
  if (document.hidden || !store.lastUpdated) return
  if (Date.now() - store.lastUpdated > 120_000) {
    store.load(store.selectedId ?? undefined, true)
  }
}

onMounted(() => {
  store.load()
  checkCapStatus()
  pollTimer = setInterval(() => {
    if (!document.hidden) store.load(store.selectedId ?? undefined, true)
  }, 300_000) // every 5 min while visible
  document.addEventListener('visibilitychange', onVis)
})

onUnmounted(() => {
  clearInterval(pollTimer)
  document.removeEventListener('visibilitychange', onVis)
})

const updatedLabel = computed(() =>
  store.lastUpdated
    ? new Date(store.lastUpdated).toLocaleTimeString([], { hour: '2-digit', minute: '2-digit', hour12: false })
    : null,
)

const weeklyLimit = computed(() => lg.league?.weekly_transaction_limit ?? null)
function addsLabel(teamId: string): string {
  const used = store.addsByTeam[teamId] ?? 0
  if (weeklyLimit.value === null) return `本週已簽 ${used} 次`
  const left = Math.max(0, weeklyLimit.value - used)
  return `簽約 ${used}/${weeklyLimit.value}（剩 ${left}）`
}

const nextGameLabel = computed(() => {
  if (!store.nextGameUtc) return null
  return new Date(store.nextGameUtc).toLocaleString('zh-TW', {
    month: 'numeric',
    day: 'numeric',
    weekday: 'short',
    hour: '2-digit',
    minute: '2-digit',
    hour12: false,
  })
})

const v = computed(() => store.view)
const currentWeekIndex = computed(() => store.weeks.findIndex((w) => w.id === store.selectedId))
function shiftWeek(delta: number) {
  const next = store.weeks[currentWeekIndex.value + delta]
  if (next) store.load(next.id)
}
const byKey = computed(() => new Map((v.value?.cats ?? []).map((c) => [c.key, c])))

const sides = computed(() =>
  v.value
    ? [
        { team: v.value.left, side: 'l' as const },
        { team: v.value.right, side: 'r' as const },
      ]
    : [],
)

const activeSide = ref<'l' | 'r'>('l')
const activeDate = ref('')

const activeTeam = computed(() =>
  activeSide.value === 'l' ? v.value?.left : v.value?.right,
)
const activeDays = computed(() => (activeTeam.value ? store.detail[activeTeam.value.id] ?? [] : []))

watch(
  activeDays,
  (days) => {
    if (!days.length) return
    if (!days.some((d) => d.date === activeDate.value)) {
      const today = nyToday()
      activeDate.value = days.find((d) => d.date === today)?.date ?? days[0].date
    }
  },
  { immediate: true },
)

const currentDay = computed(() => activeDays.value.find((d) => d.date === activeDate.value) ?? activeDays.value[0])
const currentDayIndex = computed(() =>
  currentDay.value ? activeDays.value.findIndex((d) => d.date === currentDay.value!.date) : -1,
)
function shiftDay(delta: number) {
  const next = activeDays.value[currentDayIndex.value + delta]
  if (next) activeDate.value = next.date
}
const isNoGameDay = computed(() =>
  Boolean(currentDay.value && !store.loading && (store.gamesByDate[currentDay.value.date] ?? 0) === 0),
)

const cell = (key: string, side: 'l' | 'r') => {
  const c = byKey.value.get(key as never)
  return { value: side === 'l' ? c?.l : c?.r, lead: c?.winner === side }
}

const pair = (m: number, a: number) => `${m}/${a}`
const pct = (l: StatLine, k: 'fg_pct' | 'ft_pct') => fmtStat(k, lineToCats(l)[k])
</script>

<template>
  <div class="space-y-3">
    <p
      v-if="capStatus && (capStatus.over_cap || capStatus.over_tier)"
      class="rounded border border-red-300 bg-red-50 px-3 py-2 text-xs font-medium text-red-800"
    >
      ⚠️ 你的薪資帽陣容目前超標（{{ capStatus.over_cap ? `總薪資 $${capStatus.total_salary} / $${capStatus.salary_cap}` : 'S/A 級超限' }}），請前往
      <RouterLink to="/salary-cap" class="font-bold underline">薪資帽組隊</RouterLink> 調整降薪！
    </p>
    <p v-if="store.error" class="rounded bg-red-50 px-3 py-2 text-xs text-red-700">{{ store.error }}</p>
    <p v-if="!store.loading && !v && !store.error" class="text-sm text-gray-500">
      {{
        lg.league?.game_mode === 'salary_cap'
          ? '目前尚無對戰賽程（需至少 2 支隊伍加入聯盟後才會自動配對開打）。'
          : '本週沒有對戰賽程。'
      }}
    </p>

    <template v-if="v">
      <!-- 週次切換 + 計分頭 -->
      <section class="rounded border border-gray-300 bg-white p-3 text-center">
        <div class="flex flex-nowrap items-center justify-between gap-1.5 text-[11px] text-gray-500">
          <span class="min-w-0 truncate">
            <span class="sm:hidden">{{ v.weekStart.slice(5).replace('-', '/') }}–{{ v.weekEnd.slice(5).replace('-', '/') }}</span>
            <span class="hidden sm:inline">本週賽程 {{ fmtDay(v.weekStart) }} – {{ fmtDay(v.weekEnd) }}</span>
          </span>
          <div class="flex shrink-0 items-center gap-1">
            <button
              type="button"
              class="rounded border border-gray-200 px-1.5 py-0.5 text-[10px] hover:bg-gray-100"
              title="立即重新整理"
              @click="store.load(store.selectedId ?? undefined, true)"
            >
              ↻ <template v-if="updatedLabel"><span class="hidden sm:inline">更新於 </span>{{ updatedLabel }}</template><template v-else>重整</template>
            </button>
            <div
              v-if="store.weeks.length > 1"
              class="inline-flex items-center overflow-hidden rounded border border-gray-300 bg-white text-gray-700"
            >
              <button
                type="button"
                class="px-1.5 py-0.5 text-xs hover:bg-gray-100 disabled:opacity-40"
                :disabled="currentWeekIndex <= 0"
                aria-label="上一週"
                @click="shiftWeek(-1)"
              >
                ‹
              </button>
              <span class="border-x border-gray-300 px-1.5 py-0.5 text-[11px] font-medium tabular-nums">
                第 {{ currentWeekIndex + 1 }} {{ store.weeks.length > 1 && store.weeks[0]?.week_start === store.weeks[1]?.week_start ? '場' : '週' }}
              </span>
              <button
                type="button"
                class="px-1.5 py-0.5 text-xs hover:bg-gray-100 disabled:opacity-40"
                :disabled="currentWeekIndex < 0 || currentWeekIndex >= store.weeks.length - 1"
                aria-label="下一週"
                @click="shiftWeek(1)"
              >
                ›
              </button>
            </div>
          </div>
        </div>

        <div class="mt-2 flex flex-wrap items-center justify-center gap-x-2.5 text-base font-bold sm:text-xl">
          <span class="truncate">{{ v.left.name }}</span>
          <span class="stat !text-xl text-brand sm:!text-2xl">{{ v.leftWins }} - {{ v.rightWins }}</span>
          <span class="truncate">{{ v.right.name }}</span>
          <span class="text-xs font-normal text-gray-500 sm:text-sm">({{ v.ties }} 平)</span>
        </div>
        <div class="mt-1.5 flex flex-wrap items-center justify-center gap-x-4 gap-y-1 text-[11px] text-gray-500">
          <span>
            {{ v.left.name }}：{{ addsLabel(v.left.id) }} · 剩餘 <b class="text-gray-800">{{ store.remainingByTeam[v.left.id] ?? 0 }}</b> 場
          </span>
          <span>
            {{ v.right.name }}：{{ addsLabel(v.right.id) }} · 剩餘 <b class="text-gray-800">{{ store.remainingByTeam[v.right.id] ?? 0 }}</b> 場
          </span>
        </div>
        <div v-if="nextGameLabel" class="mt-1 text-[11px] font-medium text-brand">
          下一場開賽：{{ nextGameLabel }}
        </div>
      </section>

      <!-- 9-cat comparison -->
      <section class="w-full max-w-full overflow-x-auto rounded border border-gray-300 bg-white">
        <table class="tbl min-w-[600px]">
          <thead>
            <tr>
              <th class="sticky left-0 z-10 text-left">球隊</th>
              <th v-for="c in CATS" :key="c.key" class="text-right">{{ c.label }}</th>
            </tr>
          </thead>
          <tbody>
            <tr v-for="s in sides" :key="s.team.id" class="bg-white">
              <td class="sticky left-0 z-10 bg-inherit font-semibold">{{ s.team.name }}</td>
              <td
                v-for="c in CATS"
                :key="c.key"
                class="stat text-xs sm:text-sm"
                :class="cell(c.key, s.side).lead ? 'bg-lead font-bold' : ''"
              >
                {{ fmtStat(c.key, cell(c.key, s.side).value, 'total') }}
              </td>
            </tr>
          </tbody>
        </table>
      </section>

      <!-- 單日明細切換（免長距離往下滑） -->
      <section v-if="activeTeam && currentDay" class="space-y-2">
        <div class="flex flex-wrap items-center justify-between gap-2">
          <div class="flex overflow-hidden rounded border border-gray-300 bg-white text-xs">
            <button
              v-for="s in sides"
              :key="s.side"
              class="px-3 py-1.5 font-semibold"
              :class="activeSide === s.side ? 'bg-brand text-white' : 'hover:bg-gray-100'"
              @click="activeSide = s.side"
            >
              {{ s.team.name }}
            </button>
          </div>

          <div class="flex items-center overflow-hidden rounded border border-gray-300 bg-white">
            <button
              type="button"
              class="px-2.5 py-1.5 text-sm hover:bg-gray-100 disabled:opacity-40"
              :disabled="currentDayIndex <= 0"
              aria-label="前一天"
              @click="shiftDay(-1)"
            >
              ‹
            </button>
            <span class="border-x border-gray-300 px-3 py-1.5 text-xs font-medium text-gray-800 tabular-nums">
              {{ fmtDay(currentDay.date) }}
            </span>
            <button
              type="button"
              class="px-2.5 py-1.5 text-sm hover:bg-gray-100 disabled:opacity-40"
              :disabled="currentDayIndex < 0 || currentDayIndex >= activeDays.length - 1"
              aria-label="後一天"
              @click="shiftDay(1)"
            >
              ›
            </button>
          </div>
        </div>

        <p
          v-if="isNoGameDay"
          class="rounded border border-sky-200 bg-sky-50 px-3 py-2 text-xs text-sky-900"
        >
          📅 本日（{{ fmtDay(currentDay.date) }}）NBA 無賽事安排（休兵日）。
        </p>

        <div class="w-full max-w-full overflow-x-auto rounded border border-gray-300 bg-white">
          <table class="tbl min-w-[700px]">
            <thead>
              <tr>
                <th class="sticky left-0 z-10 w-12 text-center">格位</th>
                <th class="sticky left-12 z-10 min-w-[140px] text-left sm:min-w-[180px]">球員</th>
                <th class="text-right">FGM/A</th>
                <th class="text-right">FTM/A</th>
                <th class="text-right">3PM</th>
                <th class="text-right">PTS</th>
                <th class="text-right">REB</th>
                <th class="text-right">AST</th>
                <th class="text-right">ST</th>
                <th class="text-right">BLK</th>
                <th class="text-right">TO</th>
              </tr>
            </thead>
            <tbody>
              <tr v-for="r in currentDay.rows" :key="currentDay.date + r.slot + r.index" class="bg-white">
                <td class="sticky left-0 z-10 bg-inherit text-center text-xs font-bold text-gray-600">{{ r.slot }}</td>
                <td class="sticky left-12 z-10 bg-inherit"><PlayerCell :player="r.player" /></td>
                <template v-if="r.line">
                  <td class="stat">{{ pair(r.line.fgm, r.line.fga) }}</td>
                  <td class="stat">{{ pair(r.line.ftm, r.line.fta) }}</td>
                  <td class="stat">{{ r.line.tpm }}</td>
                  <td class="stat">{{ r.line.pts }}</td>
                  <td class="stat">{{ r.line.reb }}</td>
                  <td class="stat">{{ r.line.ast }}</td>
                  <td class="stat">{{ r.line.stl }}</td>
                  <td class="stat">{{ r.line.blk }}</td>
                  <td class="stat">{{ r.line.tov }}</td>
                </template>
                <td v-else colspan="9" class="text-center text-gray-400">-</td>
              </tr>
              <tr v-if="!currentDay.rows.length">
                <td colspan="11" class="py-4 text-center text-xs text-gray-400">此隊伍本日尚未設定先發陣容。</td>
              </tr>
              <tr class="bg-gray-50 font-semibold">
                <td colspan="2" class="sticky left-0 z-10 bg-gray-50 text-xs">當日小計 ({{ fmtDay(currentDay.date) }})</td>
                <td class="stat">{{ pair(currentDay.total.fgm, currentDay.total.fga) }}</td>
                <td class="stat">{{ pair(currentDay.total.ftm, currentDay.total.fta) }}</td>
                <td class="stat">{{ currentDay.total.tpm }}</td>
                <td class="stat">{{ currentDay.total.pts }}</td>
                <td class="stat">{{ currentDay.total.reb }}</td>
                <td class="stat">{{ currentDay.total.ast }}</td>
                <td class="stat">{{ currentDay.total.stl }}</td>
                <td class="stat">{{ currentDay.total.blk }}</td>
                <td class="stat">{{ currentDay.total.tov }}</td>
              </tr>
              <tr class="bg-gray-100 font-bold">
                <td colspan="2" class="sticky left-0 z-10 bg-gray-100 text-xs uppercase">本週總計</td>
                <td class="stat">
                  {{ pair(store.totalOf(activeTeam.id).line.fgm, store.totalOf(activeTeam.id).line.fga) }}
                  <span class="ml-1 text-[10px] font-normal text-gray-500">
                    ({{ pct(store.totalOf(activeTeam.id).line, 'fg_pct') }})
                  </span>
                </td>
                <td class="stat">
                  {{ pair(store.totalOf(activeTeam.id).line.ftm, store.totalOf(activeTeam.id).line.fta) }}
                  <span class="ml-1 text-[10px] font-normal text-gray-500">
                    ({{ pct(store.totalOf(activeTeam.id).line, 'ft_pct') }})
                  </span>
                </td>
                <td class="stat">{{ store.totalOf(activeTeam.id).line.tpm }}</td>
                <td class="stat">{{ store.totalOf(activeTeam.id).line.pts }}</td>
                <td class="stat">{{ store.totalOf(activeTeam.id).line.reb }}</td>
                <td class="stat">{{ store.totalOf(activeTeam.id).line.ast }}</td>
                <td class="stat">{{ store.totalOf(activeTeam.id).line.stl }}</td>
                <td class="stat">{{ store.totalOf(activeTeam.id).line.blk }}</td>
                <td class="stat">{{ store.totalOf(activeTeam.id).line.tov }}</td>
              </tr>
            </tbody>
          </table>
        </div>
      </section>
    </template>
  </div>
</template>
