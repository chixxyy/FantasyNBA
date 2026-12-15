<script setup lang="ts">
import { computed, onMounted } from 'vue'
import PlayerCell from '@/components/PlayerCell.vue'
import { fmtDay } from '@/lib/dates'
import { CATS, fmtStat, lineToCats, type StatLine } from '@/lib/stats'
import { useMatchupStore } from '@/stores/matchup'

const store = useMatchupStore()
onMounted(() => store.load())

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

const cell = (key: string, side: 'l' | 'r') => {
  const c = byKey.value.get(key as never)
  return { value: side === 'l' ? c?.l : c?.r, lead: c?.winner === side }
}

const pair = (m: number, a: number) => `${m}/${a}`
const pct = (l: StatLine, k: 'fg_pct' | 'ft_pct') => fmtStat(k, lineToCats(l)[k])
</script>

<template>
  <div class="space-y-4">
    <p v-if="store.error" class="rounded bg-red-50 px-3 py-2 text-xs text-red-700">{{ store.error }}</p>
    <p v-if="!store.loading && !v && !store.error" class="text-sm text-gray-500">本週沒有對戰賽程。</p>

    <template v-if="v">
      <!-- 週次切換 -->
      <div v-if="store.weeks.length > 1" class="flex items-center justify-end gap-2 text-xs">
        <span class="text-gray-500">賽週：</span>
        <select
          :value="store.selectedId"
          class="rounded border border-gray-300 bg-white px-2.5 py-1 text-xs"
          @change="store.load(($event.target as HTMLSelectElement).value)"
        >
          <option v-for="(w, i) in store.weeks" :key="w.id" :value="w.id">
            第 {{ i + 1 }} 週 ({{ fmtDay(w.week_start) }} – {{ fmtDay(w.week_end) }})
          </option>
        </select>
      </div>

      <!-- scoreboard header -->
      <section class="rounded border border-gray-300 bg-white p-3 text-center">
        <div class="text-[11px] uppercase tracking-wide text-gray-500">
          本週賽程 {{ fmtDay(v.weekStart) }} – {{ fmtDay(v.weekEnd) }}
        </div>
        <div class="mt-1 flex flex-wrap items-center justify-center gap-x-3 text-base font-bold sm:text-xl">
          <span class="truncate">{{ v.left.name }}</span>
          <span class="stat !text-2xl text-brand">{{ v.leftWins }} - {{ v.rightWins }}</span>
          <span class="truncate">{{ v.right.name }}</span>
          <span class="text-sm font-normal text-gray-500">({{ v.ties }} 平)</span>
        </div>
      </section>

      <!-- 9-cat comparison -->
      <section class="overflow-x-auto rounded border border-gray-300 bg-white">
        <table class="tbl min-w-[640px]">
          <thead>
            <tr>
              <th class="text-left">球隊</th>
              <th v-for="c in CATS" :key="c.key" class="text-right">{{ c.label }}</th>
            </tr>
          </thead>
          <tbody>
            <tr v-for="s in sides" :key="s.team.id">
              <td class="font-semibold">{{ s.team.name }}</td>
              <td
                v-for="c in CATS"
                :key="c.key"
                class="stat text-sm"
                :class="cell(c.key, s.side).lead ? 'bg-lead font-bold' : ''"
              >
                {{ fmtStat(c.key, cell(c.key, s.side).value, 'total') }}
              </td>
            </tr>
          </tbody>
        </table>
      </section>

      <!-- per-day starters -->
      <section v-for="s in sides" :key="'d' + s.team.id" class="space-y-1">
        <h2 class="text-sm font-bold">{{ s.team.name }} — 每日先發明細</h2>
        <div class="overflow-x-auto rounded border border-gray-300 bg-white">
          <table class="tbl min-w-[760px]">
            <thead>
              <tr>
                <th class="w-14 text-center">格位</th>
                <th class="min-w-[180px] text-left">球員</th>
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
              <template v-for="day in store.detail[s.team.id] ?? []" :key="day.date">
                <tr class="bg-gray-50">
                  <td colspan="2" class="!py-1 text-xs font-bold">{{ fmtDay(day.date) }}</td>
                  <td class="stat !py-1 text-xs font-semibold">{{ pair(day.total.fgm, day.total.fga) }}</td>
                  <td class="stat !py-1 text-xs font-semibold">{{ pair(day.total.ftm, day.total.fta) }}</td>
                  <td class="stat !py-1 text-xs font-semibold">{{ day.total.tpm }}</td>
                  <td class="stat !py-1 text-xs font-semibold">{{ day.total.pts }}</td>
                  <td class="stat !py-1 text-xs font-semibold">{{ day.total.reb }}</td>
                  <td class="stat !py-1 text-xs font-semibold">{{ day.total.ast }}</td>
                  <td class="stat !py-1 text-xs font-semibold">{{ day.total.stl }}</td>
                  <td class="stat !py-1 text-xs font-semibold">{{ day.total.blk }}</td>
                  <td class="stat !py-1 text-xs font-semibold">{{ day.total.tov }}</td>
                </tr>
                <tr v-for="r in day.rows" :key="day.date + r.slot + r.index">
                  <td class="text-center text-xs font-bold text-gray-600">{{ r.slot }}</td>
                  <td><PlayerCell :player="r.player" /></td>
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
              </template>
              <tr class="bg-gray-100 font-bold">
                <td colspan="2" class="text-xs uppercase">本週總計</td>
                <td class="stat">
                  {{ pair(store.totalOf(s.team.id).line.fgm, store.totalOf(s.team.id).line.fga) }}
                  <div class="text-[10px] font-normal text-gray-500">{{ pct(store.totalOf(s.team.id).line, 'fg_pct') }}</div>
                </td>
                <td class="stat">
                  {{ pair(store.totalOf(s.team.id).line.ftm, store.totalOf(s.team.id).line.fta) }}
                  <div class="text-[10px] font-normal text-gray-500">{{ pct(store.totalOf(s.team.id).line, 'ft_pct') }}</div>
                </td>
                <td class="stat">{{ store.totalOf(s.team.id).line.tpm }}</td>
                <td class="stat">{{ store.totalOf(s.team.id).line.pts }}</td>
                <td class="stat">{{ store.totalOf(s.team.id).line.reb }}</td>
                <td class="stat">{{ store.totalOf(s.team.id).line.ast }}</td>
                <td class="stat">{{ store.totalOf(s.team.id).line.stl }}</td>
                <td class="stat">{{ store.totalOf(s.team.id).line.blk }}</td>
                <td class="stat">{{ store.totalOf(s.team.id).line.tov }}</td>
              </tr>
            </tbody>
          </table>
        </div>
      </section>
    </template>
  </div>
</template>
