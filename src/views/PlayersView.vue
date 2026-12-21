<script setup lang="ts">
import { onMounted, ref, watch } from 'vue'
import AddDropModal from '@/components/AddDropModal.vue'
import PlayerCell from '@/components/PlayerCell.vue'
import { compareBasePlayer } from '@/lib/playerCard'
import { CATS, fmtStat } from '@/lib/stats'
import { useLeagueStore } from '@/stores/league'
import { useMarketStore, type FreeAgent, type Period, type SortKey } from '@/stores/market'

const lg = useLeagueStore()
const store = useMarketStore()
const positions = ['', 'PG', 'SG', 'SF', 'PF', 'C']
const periods: { key: Period; label: string }[] = [
  { key: 'season', label: '賽季平均' },
  { key: 'l7', label: '近 7 天' },
  { key: 'l14', label: '近 14 天' },
]

onMounted(() => store.init())

let t: ReturnType<typeof setTimeout> | undefined
watch(
  () => store.search,
  () => {
    clearTimeout(t)
    t = setTimeout(() => store.refilter(), 300)
  },
)
watch([() => store.position, () => store.period, () => store.scheduleFilter], () => store.refilter())

const pending = ref<FreeAgent | null>(null)

function onAdd(p: FreeAgent) {
  pending.value = p
}

async function confirmSign(dropId: string | null) {
  if (!pending.value) return
  const ok = await store.addPlayer(pending.value.id, dropId)
  if (ok) pending.value = null
}

const arrow = (k: SortKey) => (store.sortKey === k ? (store.desc ? ' ▾' : ' ▴') : '')
</script>

<template>
  <div class="space-y-3">
    <div class="space-y-1.5 sm:flex sm:flex-wrap sm:items-center sm:gap-2 sm:space-y-0">
      <!-- 搜尋 + 簽約額度同一行 -->
      <div class="flex items-center gap-1.5 sm:w-auto">
        <input
          v-model="store.search"
          type="search"
          placeholder="搜尋球員姓名…"
          class="min-w-0 flex-1 rounded border border-gray-300 bg-white px-2.5 py-1.5 text-xs sm:w-52 sm:text-sm"
        />
        <span
          v-if="store.weeklyLimit !== null"
          class="shrink-0 rounded border px-2 py-1.5 text-[11px] font-semibold"
          :class="
            store.remainingAdds === 0
              ? 'border-red-300 bg-red-50 text-red-700'
              : 'border-gray-300 bg-white text-gray-700'
          "
        >
          簽約 {{ store.weeklyAdds }}/{{ store.weeklyLimit }}（剩 {{ store.remainingAdds }}）
        </span>
      </div>

      <!-- 位置篩選：手機滿版均分 -->
      <div class="flex w-full overflow-hidden rounded border border-gray-300 bg-white text-xs sm:w-auto">
        <button
          v-for="p in positions"
          :key="p"
          class="flex-1 py-1.5 text-center font-medium sm:flex-initial sm:px-2.5"
          :class="store.position === p ? 'bg-nav text-white' : 'hover:bg-gray-100'"
          @click="store.position = p"
        >
          {{ p || '全部' }}
        </button>
      </div>

      <!-- 期間 + 賽程：手機並排滿版 -->
      <div class="grid grid-cols-2 gap-1.5 sm:flex sm:gap-2">
        <div class="flex overflow-hidden rounded border border-gray-300 bg-white text-[11px] sm:text-xs">
          <button
            v-for="p in periods"
            :key="p.key"
            class="flex-1 py-1.5 text-center font-medium sm:flex-initial sm:px-2.5"
            :class="store.period === p.key ? 'bg-brand text-white' : 'hover:bg-gray-100'"
            @click="store.period = p.key"
          >
            {{ p.key === 'season' ? '賽季' : p.label }}
          </button>
        </div>
        <div class="flex overflow-hidden rounded border border-gray-300 bg-white text-[11px] sm:text-xs">
          <button
            v-for="s in [
              { k: 'all', l: '全賽程' },
              { k: 'today', l: '今日' },
              { k: 'tomorrow', l: '明日' },
            ] as const"
            :key="s.k"
            class="flex-1 py-1.5 text-center font-medium sm:flex-initial sm:px-2.5"
            :class="store.scheduleFilter === s.k ? 'bg-amber-500 text-white' : 'hover:bg-gray-100'"
            @click="store.scheduleFilter = s.k"
          >
            {{ s.l }}
          </button>
        </div>
      </div>
    </div>

    <p v-if="lg.league?.is_archived" class="rounded border border-gray-300 bg-gray-100 px-3 py-2 text-xs font-medium text-gray-700">
      🏁 本聯盟賽季已結算封存，目前僅供查閱數據（無法簽約）。
    </p>
    <p v-if="store.error" class="rounded bg-red-50 px-3 py-2 text-xs text-red-700">{{ store.error }}</p>
    <p v-if="store.notice" class="rounded bg-green-50 px-3 py-2 text-xs text-green-800">{{ store.notice }}</p>
    <div
      v-if="compareBasePlayer"
      class="flex items-center justify-between gap-2 rounded border border-purple-200 bg-purple-50 px-3 py-1.5 text-xs text-purple-900"
    >
      <span>對比基準：<b>{{ compareBasePlayer.full_name }}</b>（點擊另一位球員姓名即可進行 1v1 對比）</span>
      <button type="button" class="shrink-0 text-purple-700 underline hover:text-purple-950" @click="compareBasePlayer = null">
        取消
      </button>
    </div>

    <div class="w-full max-w-full overflow-x-auto rounded border border-gray-300 bg-white" :class="{ 'opacity-60': store.loading }">
      <table class="tbl min-w-[760px] sm:min-w-[860px]">
        <thead>
          <tr>
            <th class="sticky left-0 z-10 w-14 text-center sm:w-16">操作</th>
            <th class="sticky left-14 z-10 min-w-[140px] cursor-pointer text-left sm:left-16 sm:min-w-[190px]" @click="store.setSort('full_name')">
              球員{{ arrow('full_name') }}
            </th>
            <th class="cursor-pointer text-right" @click="store.setSort('gp')">GP{{ arrow('gp') }}</th>
            <th v-for="c in CATS" :key="c.key" class="cursor-pointer select-none text-right" @click="store.setSort(c.key)">
              {{ c.label }}{{ arrow(c.key) }}
            </th>
          </tr>
        </thead>
        <tbody>
          <tr v-for="p in store.players" :key="p.id" class="bg-white hover:bg-gray-50">
            <td class="sticky left-0 z-10 bg-inherit text-center">
              <button
                class="btn-primary !px-2 !py-0.5"
                :disabled="store.adding || store.remainingAdds === 0 || !!lg.league?.is_archived"
                @click="onAdd(p)"
              >
                簽約
              </button>
            </td>
            <td class="sticky left-14 z-10 bg-inherit sm:left-16"><PlayerCell :player="p" /></td>
            <td class="stat">{{ p.gp }}</td>
            <td v-for="c in CATS" :key="c.key" class="stat" :class="store.sortKey === c.key ? 'bg-purple-50 font-semibold' : ''">
              {{ p.gp ? fmtStat(c.key, p[c.key]) : '-' }}
            </td>
          </tr>
          <tr v-if="!store.players.length && !store.loading">
            <td colspan="12" class="py-6 text-center text-gray-500">找不到符合條件的球員。</td>
          </tr>
        </tbody>
      </table>
    </div>

    <div class="flex items-center justify-between text-xs">
      <button class="btn-ghost" :disabled="store.page === 0 || store.loading" @click="store.goPage(store.page - 1)">‹ 上一頁</button>
      <span class="text-gray-500">第 {{ store.page + 1 }} 頁 · 目前陣容 {{ store.mine.length }} 人</span>
      <button class="btn-ghost" :disabled="!store.hasMore || store.loading" @click="store.goPage(store.page + 1)">下一頁 ›</button>
    </div>

    <AddDropModal
      v-if="pending"
      :target="pending"
      :roster="store.mine"
      :is-full="store.isFull"
      :roster-max="lg.league?.roster_max ?? 15"
      :busy="store.adding"
      @confirm="confirmSign"
      @cancel="pending = null"
    />
  </div>
</template>
