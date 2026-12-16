<script setup lang="ts">
import { computed, onMounted, onUnmounted, ref, watch } from 'vue'
import PlayerCell from '@/components/PlayerCell.vue'
import { fmtDay, nyToday } from '@/lib/dates'
import { CATS, fmtStat, lineToCats, type StatLine } from '@/lib/stats'
import { useLeagueStore } from '@/stores/league'
import { useMatchupStore } from '@/stores/matchup'

const lg = useLeagueStore()
const store = useMatchupStore()

let pollTimer: ReturnType<typeof setInterval> | undefined
function onVis() {
  if (document.hidden || !store.lastUpdated) return
  if (Date.now() - store.lastUpdated > 120_000) {
    store.load(store.selectedId ?? undefined, true)
  }
}

onMounted(() => {
  store.load()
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

const cell = (key: string, side: 'l' | 'r') => {
  const c = byKey.value.get(key as never)
  return { value: side === 'l' ? c?.l : c?.r, lead: c?.winner === side }
}

const pair = (m: number, a: number) => `${m}/${a}`
const pct = (l: StatLine, k: 'fg_pct' | 'ft_pct') => fmtStat(k, lineToCats(l)[k])
</script>

<template>
  <div class="space-y-3">
    <p v-if="store.error" class="rounded bg-red-50 px-3 py-2 text-xs text-red-700">{{ store.error }}</p>
    <p v-if="!store.loading && !v && !store.error" class="text-sm text-gray-500">本週沒有對戰賽程。</p>

    <template v-if="v">
      <!-- 週次切換 + 計分頭 -->
      <section class="rounded border border-gray-300 bg-white p-3 text-center">
        <div class="flex flex-wrap items-center justify-between gap-2 text-[11px] text-gray-500">
          <div class="flex items-center gap-2">
            <span>本週賽程 {{ fmtDay(v.weekStart) }} – {{ fmtDay(v.weekEnd) }}</span>
            <button
              type="button"
              class="rounded border border-gray-200 px-1.5 py-0.5 text-[10px] hover:bg-gray-100"
              title="立即重新整理"
              @click="store.load(store.selectedId ?? undefined, true)"
            >
              ↻ {{ updatedLabel ? `更新於 ${updatedLabel}` : '重新整理' }}
            </button>
          </div>
          <select
            v-if="store.weeks.length > 1"
            :value="store.selectedId"
            class="rounded border border-gray-300 bg-white px-2 py-0.5 text-xs text-gray-800"
            @change="store.load(($event.target as HTMLSelectElement).value)"
          >
            <option v-for="(w, i) in store.weeks" :key="w.id" :value="w.id">
              第 {{ i + 1 }} 週 ({{ fmtDay(w.week_start) }})
            </option>
          </select>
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

          <div class="flex max-w-full gap-1 overflow-x-auto">
            <button
              v-for="d in activeDays"
              :key="d.date"
              class="shrink-0 rounded px-2 py-1 text-[11px] font-medium"
              :class="
                d.date === currentDay.date
                  ? 'bg-nav text-white'
                  : 'bg-white text-gray-600 ring-1 ring-gray-300 hover:bg-gray-50'
              "
              @click="activeDate = d.date"
            >
              {{ fmtDay(d.date) }}
            </button>
          </div>
        </div>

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
