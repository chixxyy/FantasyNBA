<script setup lang="ts">
import { onMounted } from 'vue'
import DatePicker from '@/components/DatePicker.vue'
import LockIcon from '@/components/LockIcon.vue'
import PlayerCell from '@/components/PlayerCell.vue'
import { fmtTime } from '@/lib/dates'
import { findGame, opponentLabel, slotKey, type SlotDef } from '@/lib/roster'
import { CATS, fmtStat } from '@/lib/stats'
import { useLeagueStore } from '@/stores/league'
import { useRosterStore, type StatMode } from '@/stores/roster'

const store = useRosterStore()
const league = useLeagueStore()
onMounted(() => store.load())

const modes: { key: StatMode; label: string }[] = [
  { key: 'season', label: '賽季平均' },
  { key: 'l7', label: '近 7 天' },
  { key: 'l14', label: '近 14 天' },
  { key: 'today', label: '今日 / 即時' },
]

function btnClass(def: SlotDef) {
  const row = store.rowByKey.get(def.key)
  if (row && store.selectedId === row.player.id) return 'bg-brand text-white border-brand'
  if (store.legalTargets.has(def.key)) return 'bg-amber-300 border-amber-500 text-gray-900 hover:bg-amber-200'
  if (row && store.locked(row.player)) return 'bg-gray-100 border-gray-200 text-gray-400 cursor-not-allowed'
  if (row) return 'bg-white border-gray-300 text-gray-800 hover:border-brand'
  return 'bg-white border-dashed border-gray-300 text-gray-400 cursor-default'
}

function btnDisabled(def: SlotDef) {
  const row = store.rowByKey.get(def.key)
  if (store.legalTargets.has(def.key)) return false
  if (store.selectedId && row?.player.id === store.selectedId) return false
  return !row || !store.canSelect(row)
}

function rowClass(def: SlotDef) {
  const row = store.rowByKey.get(def.key)
  if (row && store.selectedId === row.player.id) return 'bg-purple-50'
  if (store.legalTargets.has(def.key)) return 'bg-amber-50'
  return 'bg-white'
}

function gameInfo(def: SlotDef) {
  const p = store.rowByKey.get(def.key)?.player
  const g = p ? findGame(p, store.games) : undefined
  if (!p || !g) return null
  return {
    opp: opponentLabel(p, g),
    sub: g.status === 'live' ? '進行中' : g.status === 'final' ? '已結束' : fmtTime(g.start_time_utc),
    live: g.status === 'live',
  }
}
</script>

<template>
  <div class="space-y-3">
    <div v-if="!store.draftReady" class="rounded border border-amber-300 bg-amber-50 p-4 text-sm text-amber-900">
      選秀尚未完成，完成選秀後才會顯示你的球隊陣容。
      <RouterLink to="/draft" class="ml-2 font-bold text-brand underline">前往選秀室 →</RouterLink>
    </div>

    <template v-else>
    <div class="flex flex-wrap items-center justify-between gap-2">
      <h1 class="text-lg font-bold">{{ league.team?.name }}</h1>
      <div class="flex overflow-hidden rounded border border-gray-300 bg-white text-xs">
        <button
          v-for="m in modes"
          :key="m.key"
          class="px-2.5 py-1.5 font-medium"
          :class="store.statMode === m.key ? 'bg-nav text-white' : 'hover:bg-gray-100'"
          @click="store.setStatMode(m.key)"
        >
          {{ m.label }}
        </button>
      </div>
    </div>

    <DatePicker
      :model-value="store.date"
      :today="store.today"
      :max="store.maxDate"
      :min="league.league?.season_start"
      @update:model-value="store.setDate"
    />

    <p v-if="store.error" class="rounded bg-red-50 px-3 py-2 text-xs text-red-700">{{ store.error }}</p>
    <p v-if="store.readOnly" class="text-xs text-gray-500">過去日期僅供檢視，無法調整陣容。</p>
    <p v-else-if="store.selectedId" class="text-xs text-brand">
      請點選黃色高亮格位移動球員（再次點擊目前格位可取消）。
    </p>

    <div class="relative overflow-x-auto rounded border border-gray-300 bg-white" :class="{ 'opacity-60': store.loading }">
      <table class="tbl min-w-[860px]">
        <thead>
          <tr>
            <th class="sticky left-0 z-10 w-14 text-center">格位</th>
            <th class="sticky left-14 z-10 min-w-[190px] text-left">球員</th>
            <th class="text-left">對手</th>
            <th v-for="c in CATS" :key="c.key" class="text-right">{{ c.label }}</th>
          </tr>
        </thead>
        <tbody>
          <template v-for="def in store.slotDefs" :key="def.key">
            <tr v-if="def.index === 0 && (def.slot === 'BN' || def.slot === 'IL')">
              <td colspan="12" class="!bg-gray-50 !py-1 text-[11px] font-semibold uppercase tracking-wide text-gray-500">
                {{ def.slot === 'BN' ? '板凳 (BN)' : '傷兵名單 (IL)' }}
              </td>
            </tr>
            <tr :class="rowClass(def)">
              <td class="sticky left-0 z-10 text-center" :class="rowClass(def)">
                <button
                  class="inline-flex h-7 w-12 items-center justify-center gap-1 rounded border text-xs font-bold"
                  :class="btnClass(def)"
                  :disabled="btnDisabled(def)"
                  :aria-label="`格位 ${def.slot}`"
                  :data-testid="`slot-${slotKey(def.slot, def.index)}`"
                  @click="store.onSlotClick(def)"
                >
                  <LockIcon v-if="store.rowByKey.get(def.key) && store.locked(store.rowByKey.get(def.key)!.player)" />
                  <span v-else-if="!store.rowByKey.get(def.key) && !store.legalTargets.has(def.key)" class="font-normal">–</span>
                  <span>{{ def.slot }}</span>
                </button>
              </td>

              <template v-if="store.rowByKey.get(def.key)">
                <td class="sticky left-14 z-10" :class="rowClass(def)">
                  <PlayerCell :player="store.rowByKey.get(def.key)!.player" />
                </td>
                <td class="text-xs">
                  <template v-if="gameInfo(def)">
                    <div class="font-medium">{{ gameInfo(def)!.opp }}</div>
                    <div class="text-[11px]" :class="gameInfo(def)!.live ? 'font-bold text-red-600' : 'text-gray-500'">
                      {{ gameInfo(def)!.sub }}
                    </div>
                  </template>
                  <span v-else class="text-gray-400">-</span>
                </td>
                <td v-for="c in CATS" :key="c.key" class="stat">
                  {{
                    fmtStat(
                      c.key,
                      store.stats[store.rowByKey.get(def.key)!.player.id]?.[c.key],
                      store.statMode === 'today' ? 'total' : 'avg',
                    )
                  }}
                </td>
              </template>
              <template v-else>
                <td class="sticky left-14 z-10 text-xs italic text-gray-400" :class="rowClass(def)">
                  (空)
                </td>
                <td colspan="10"></td>
              </template>
            </tr>
          </template>
        </tbody>
      </table>
    </div>
    <p v-if="store.saving" class="text-xs text-gray-500">儲存中…</p>
    </template>
  </div>
</template>
