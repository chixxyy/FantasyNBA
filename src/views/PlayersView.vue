<script setup lang="ts">
import { onMounted, ref, watch } from 'vue'
import AddDropModal from '@/components/AddDropModal.vue'
import PlayerCell from '@/components/PlayerCell.vue'
import { CATS, fmtStat } from '@/lib/stats'
import { useMarketStore, type FreeAgent, type Period, type SortKey } from '@/stores/market'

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
watch([() => store.position, () => store.period], () => store.refilter())

const pending = ref<FreeAgent | null>(null)

async function onAdd(p: FreeAgent) {
  if (store.isFull) pending.value = p
  else await store.addPlayer(p.id, null)
}

async function confirmDrop(dropId: string) {
  if (!pending.value) return
  const ok = await store.addPlayer(pending.value.id, dropId)
  if (ok) pending.value = null
}

const arrow = (k: SortKey) => (store.sortKey === k ? (store.desc ? ' ▾' : ' ▴') : '')
</script>

<template>
  <div class="space-y-3">
    <div class="flex flex-wrap items-center gap-2">
      <input
        v-model="store.search"
        type="search"
        placeholder="搜尋球員姓名…"
        class="w-full rounded border border-gray-300 bg-white px-3 py-1.5 text-sm sm:w-60"
      />
      <div class="flex overflow-hidden rounded border border-gray-300 bg-white text-xs">
        <button
          v-for="p in positions"
          :key="p"
          class="px-2.5 py-1.5 font-medium"
          :class="store.position === p ? 'bg-nav text-white' : 'hover:bg-gray-100'"
          @click="store.position = p"
        >
          {{ p || '全部' }}
        </button>
      </div>
      <div class="flex overflow-hidden rounded border border-gray-300 bg-white text-xs">
        <button
          v-for="p in periods"
          :key="p.key"
          class="px-2.5 py-1.5 font-medium"
          :class="store.period === p.key ? 'bg-brand text-white' : 'hover:bg-gray-100'"
          @click="store.period = p.key"
        >
          {{ p.label }}
        </button>
      </div>
      <span
        v-if="store.weeklyLimit !== null"
        class="rounded border px-2.5 py-1 text-xs font-medium"
        :class="
          store.remainingAdds === 0
            ? 'border-red-300 bg-red-50 text-red-700'
            : 'border-gray-300 bg-white text-gray-700'
        "
      >
        本週簽約：{{ store.weeklyAdds }} / {{ store.weeklyLimit }}（剩 {{ store.remainingAdds }} 次）
      </span>
    </div>

    <p v-if="store.error" class="rounded bg-red-50 px-3 py-2 text-xs text-red-700">{{ store.error }}</p>
    <p v-if="store.notice" class="rounded bg-green-50 px-3 py-2 text-xs text-green-800">{{ store.notice }}</p>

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
                :disabled="store.adding || store.remainingAdds === 0"
                @click="onAdd(p)"
              >
                + 簽入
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
      :busy="store.adding"
      @confirm="confirmDrop"
      @cancel="pending = null"
    />
  </div>
</template>
