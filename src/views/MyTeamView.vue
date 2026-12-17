<script setup lang="ts">
import { computed, onMounted, onUnmounted, ref, watch } from 'vue'
import DatePicker from '@/components/DatePicker.vue'
import DropPlayerModal from '@/components/DropPlayerModal.vue'
import LockIcon from '@/components/LockIcon.vue'
import PlayerCell from '@/components/PlayerCell.vue'
import { fmtTime } from '@/lib/dates'
import { findGame, isStarterSlot, opponentLabel, slotKey, type SlotDef } from '@/lib/roster'
import { CATS, fmtStat } from '@/lib/stats'
import { supabase } from '@/lib/supabase'
import { useLeagueStore } from '@/stores/league'
import { useRosterStore, type StatMode } from '@/stores/roster'

const store = useRosterStore()
const league = useLeagueStore()
const capStatus = ref<{ total_salary: number; salary_cap: number; over_cap: boolean; over_tier: boolean } | null>(null)
async function checkCapStatus() {
  if (league.league?.game_mode !== 'salary_cap' || !league.team) {
    capStatus.value = null
    return
  }
  const { data } = await supabase.rpc('get_my_salary_cap_status', { p_team_id: league.team.id })
  capStatus.value = (data as typeof capStatus.value) ?? null
}

let pollTimer: ReturnType<typeof setInterval> | undefined
function silentRefreshToday() {
  if (document.hidden || store.date !== store.today || store.saving || store.selectedId) return
  store.load(true, true)
}
function onVis() {
  if (document.hidden || !store.lastUpdated) return
  if (Date.now() - store.lastUpdated > 120_000) silentRefreshToday()
}

onMounted(() => {
  store.load()
  checkCapStatus()
  pollTimer = setInterval(silentRefreshToday, 300_000)
  document.addEventListener('visibilitychange', onVis)
})

onUnmounted(() => {
  clearInterval(pollTimer)
  document.removeEventListener('visibilitychange', onVis)
})

const viewGroup = ref<'all' | 'starters' | 'bench'>('all')
const showDropModal = ref(false)
const dateLimitMsg = ref<string | null>(null)
function onDateLimit(kind: 'min' | 'max') {
  dateLimitMsg.value =
    kind === 'max'
      ? `最多僅能查看與預排未來 7 天（至 ${store.maxDate}）的先發陣容。`
      : `已達本聯盟開季起始日（${league.league?.season_start}），無法再往前查詢。`
}
watch(
  () => store.date,
  (d) => {
    if (d < store.maxDate && (!league.league?.season_start || d > league.league.season_start)) {
      dateLimitMsg.value = null
    }
  },
)
watch(
  () => store.selectedId,
  (id) => {
    if (id) viewGroup.value = 'all'
  },
)

const visibleSlots = computed(() => {
  if (viewGroup.value === 'starters') return store.slotDefs.filter((s) => isStarterSlot(s.slot))
  if (viewGroup.value === 'bench') return store.slotDefs.filter((s) => !isStarterSlot(s.slot))
  return store.slotDefs
})

const injuredStarters = computed(() =>
  store.rows.filter(
    (r) => isStarterSlot(r.slot) && (r.player.status === 'OUT' || r.player.status === 'INJ'),
  ),
)

const starterCapacity = computed(() => store.slotDefs.filter((s) => isStarterSlot(s.slot)).length)
const hasBenchSlots = computed(() => store.slotDefs.some((s) => !isStarterSlot(s.slot)))
const groupTabs = computed(() => {
  const tabs: { k: 'all' | 'starters' | 'bench'; l: string }[] = [
    { k: 'all', l: `全部 (${store.rows.length})` },
    { k: 'starters', l: `先發 (${starterCapacity.value})` },
  ]
  if (hasBenchSlots.value) tabs.push({ k: 'bench', l: '板凳 / IL' })
  return tabs
})

const activeStartersCount = computed(() =>
  store.rows.filter(
    (r) =>
      isStarterSlot(r.slot) &&
      !!findGame(r.player, store.games) &&
      r.player.status !== 'OUT' &&
      r.player.status !== 'INJ',
  ).length,
)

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

async function handleDrop(playerId: string, playerName: string) {
  const ok = await store.dropPlayer(playerId, playerName)
  if (ok) showDropModal.value = false
}
</script>

<template>
  <div class="space-y-3">
    <div v-if="!store.draftReady" class="rounded border border-amber-300 bg-amber-50 p-4 text-sm text-amber-900">
      選秀尚未完成，完成選秀後才會顯示你的球隊陣容。
      <RouterLink to="/draft" class="ml-2 font-bold text-brand underline">前往選秀室 →</RouterLink>
    </div>

    <template v-else>
    <div class="space-y-1.5 sm:flex sm:flex-wrap sm:items-center sm:justify-between sm:gap-2 sm:space-y-0">
      <div class="flex items-center gap-1.5 sm:w-auto">
        <div class="flex flex-1 overflow-hidden rounded border border-gray-300 bg-white text-xs sm:flex-initial">
          <button
            v-for="g in groupTabs"
            :key="g.k"
            class="flex-1 py-1.5 text-center font-medium sm:flex-initial sm:px-2.5"
            :class="viewGroup === g.k ? 'bg-brand text-white' : 'hover:bg-gray-100'"
            @click="viewGroup = g.k"
          >
            {{ g.l }}
          </button>
        </div>
        <span
          v-if="store.rows.length"
          class="shrink-0 rounded border border-gray-300 bg-white px-2 py-1.5 text-[11px] font-medium text-gray-700"
        >
          出賽 <b class="text-brand">{{ activeStartersCount }}</b>/{{ starterCapacity }}
        </span>
      </div>
      <div class="flex w-full overflow-hidden rounded border border-gray-300 bg-white text-xs sm:w-auto">
        <button
          v-for="m in modes"
          :key="m.key"
          class="flex-1 py-1.5 text-center font-medium sm:flex-initial sm:px-2.5"
          :class="store.statMode === m.key ? 'bg-nav text-white' : 'hover:bg-gray-100'"
          @click="store.setStatMode(m.key)"
        >
          {{ m.label }}
        </button>
      </div>
    </div>

    <div class="flex flex-nowrap items-center justify-between gap-1.5">
      <DatePicker
        :model-value="store.date"
        :today="store.today"
        :max="store.maxDate"
        :min="league.league?.season_start"
        :density="store.weekDensity"
        @update:model-value="store.setDate"
        @limit="onDateLimit"
      />
      <div v-if="!store.readOnly && league.league?.game_mode === 'salary_cap'" class="flex shrink-0 items-center">
        <RouterLink to="/salary-cap" class="btn-primary !px-2.5 !py-1 !text-xs sm:!px-3 sm:!py-1.5">
          調整陣容
        </RouterLink>
      </div>
      <div v-else-if="!store.readOnly && store.rows.length" class="flex shrink-0 items-center gap-1 sm:gap-1.5">
        <button
          type="button"
          class="btn-primary !px-2 !py-1 !text-xs sm:!px-3 sm:!py-1.5"
          :disabled="store.loading || store.saving"
          @click="store.autoArrangeWeek"
        >
          智能安排先發
        </button>
        <button
          type="button"
          class="btn-danger !px-2 !py-1 !text-xs sm:!px-3 sm:!py-1.5"
          :disabled="store.loading || store.saving"
          @click="showDropModal = true"
        >
          解約球員
        </button>
      </div>
    </div>

    <p v-if="store.error" class="rounded bg-red-50 px-3 py-2 text-xs text-red-700">{{ store.error }}</p>
    <div
      v-if="dateLimitMsg"
      class="flex items-center justify-between gap-2 rounded border border-amber-300 bg-amber-50 px-3 py-2 text-xs text-amber-900"
    >
      <span>⚠️ {{ dateLimitMsg }}</span>
      <button type="button" class="text-amber-800 hover:text-amber-950" @click="dateLimitMsg = null">✕</button>
    </div>
    <p
      v-if="!store.loading && store.rows.length && !store.games.length"
      class="rounded border border-sky-200 bg-sky-50 px-3 py-2 text-xs text-sky-900"
    >
      📅 本日（{{ store.date }}）NBA 無賽事安排（休兵日），所有球員皆無比賽。
    </p>
    <div
      v-if="store.notice"
      class="flex items-center justify-between gap-2 rounded bg-green-50 px-3 py-2 text-xs text-green-800"
    >
      <span>{{ store.notice }}</span>
      <button type="button" class="text-green-700 hover:text-green-900" @click="store.setNotice(null)">✕</button>
    </div>
    <p
      v-if="capStatus && (capStatus.over_cap || capStatus.over_tier)"
      class="rounded border border-red-300 bg-red-50 px-3 py-2 text-xs font-medium text-red-800"
    >
      ⚠️ 球隊薪資已超標（{{ capStatus.over_cap ? `總薪資 $${capStatus.total_salary} / $${capStatus.salary_cap}` : 'S/A 級超限' }}），請前往
      <RouterLink to="/salary-cap" class="font-bold underline">薪資帽組隊</RouterLink> 移除或替換高薪球員！
    </p>
    <p
      v-if="!store.readOnly && injuredStarters.length"
      class="rounded border border-amber-300 bg-amber-50 px-3 py-2 text-xs text-amber-900"
    >
      ⚠️ 先發中有 {{ injuredStarters.length }} 位傷兵無法出賽（{{ injuredStarters.map((r) => r.player.full_name).join('、') }}），建議移至 IL/BN 或至
      <RouterLink to="/players" class="font-bold underline">自由市場</RouterLink> 替換。
    </p>
    <p v-if="league.league?.is_archived" class="rounded border border-gray-300 bg-gray-100 px-3 py-2 text-xs font-medium text-gray-700">
      🏁 本聯盟賽季已結算封存，目前僅供查閱歷史紀錄（無法調整陣容或解約）。
    </p>
    <p v-else-if="store.readOnly" class="text-xs text-gray-500">過去日期僅供檢視，無法調整陣容。</p>
    <p v-else-if="store.selectedId" class="text-xs text-brand">
      請點選黃色高亮格位移動球員（再次點擊目前格位可取消）。
    </p>

    <div class="relative w-full max-w-full overflow-x-auto rounded border border-gray-300 bg-white" :class="{ 'opacity-60': store.loading }">
      <table class="tbl min-w-[780px] sm:min-w-[860px]">
        <thead>
          <tr>
            <th class="sticky left-0 z-10 w-12 text-center sm:w-14">格位</th>
            <th class="sticky left-12 z-10 min-w-[140px] text-left sm:left-14 sm:min-w-[190px]">球員</th>
            <th class="text-left">對手</th>
            <th v-for="c in CATS" :key="c.key" class="text-right">{{ c.label }}</th>
          </tr>
        </thead>
        <tbody>
          <template v-for="def in visibleSlots" :key="def.key">
            <tr v-if="viewGroup === 'all' && def.index === 0 && (def.slot === 'BN' || def.slot === 'IL')">
              <td colspan="12" class="!bg-gray-50 !py-1 text-[11px] font-semibold uppercase tracking-wide text-gray-500">
                {{ def.slot === 'BN' ? '板凳 (BN)' : '傷兵名單 (IL)' }}
              </td>
            </tr>
            <tr :class="rowClass(def)">
              <td class="sticky left-0 z-10 text-center" :class="rowClass(def)">
                <button
                  class="inline-flex h-6 w-11 items-center justify-center gap-0.5 rounded border text-[11px] font-bold sm:h-7 sm:w-12 sm:text-xs"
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
                <td class="sticky left-12 z-10 sm:left-14" :class="rowClass(def)">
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
                <td class="sticky left-12 z-10 text-xs italic text-gray-400 sm:left-14" :class="rowClass(def)">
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

    <DropPlayerModal
      v-if="showDropModal"
      :rows="store.rows"
      :games="store.games"
      :busy="store.saving"
      @confirm="handleDrop"
      @cancel="showDropModal = false"
    />
    </template>
  </div>
</template>
