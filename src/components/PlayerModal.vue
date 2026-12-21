<script setup lang="ts">
import { onMounted, onUnmounted, ref, watch } from 'vue'
import CompareModal from '@/components/CompareModal.vue'
import { fmtDay, fmtTime } from '@/lib/dates'
import { errMsg } from '@/lib/errors'
import {
  activeCardPlayer,
  closePlayerCard,
  compareBasePlayer,
  fetchPlayerCard,
  type CardPlayer,
  type PlayerLog,
  type UpcomingGame,
} from '@/lib/playerCard'

const loading = ref(false)
const error = ref('')
const logs = ref<PlayerLog[]>([])
const upcoming = ref<UpcomingGame[]>([])
const comparePair = ref<{ left: CardPlayer; right: CardPlayer } | null>(null)

function onCompareClick() {
  const cur = activeCardPlayer.value
  if (!cur) return
  if (!compareBasePlayer.value) {
    compareBasePlayer.value = cur
    closePlayerCard()
    return
  }
  if (compareBasePlayer.value.id === cur.id) {
    compareBasePlayer.value = null
    return
  }
  comparePair.value = { left: compareBasePlayer.value, right: cur }
}

watch(
  activeCardPlayer,
  async (p) => {
    if (!p) return
    loading.value = true
    error.value = ''
    logs.value = []
    upcoming.value = []
    try {
      const res = await fetchPlayerCard(p)
      logs.value = res.logs
      upcoming.value = res.upcoming
    } catch (e) {
      error.value = errMsg(e)
    } finally {
      loading.value = false
    }
  },
  { immediate: true },
)

function onKey(e: KeyboardEvent) {
  if (e.key === 'Escape' && activeCardPlayer.value) closePlayerCard()
}
onMounted(() => window.addEventListener('keydown', onKey))
onUnmounted(() => window.removeEventListener('keydown', onKey))
</script>

<template>
  <Teleport to="body">
    <div
      v-if="activeCardPlayer"
      class="fixed inset-0 z-[60] flex items-end justify-center bg-black/55 p-0 sm:items-center sm:p-4"
      @click.self="closePlayerCard"
    >
      <div
        class="max-h-[85dvh] w-full max-w-2xl overflow-y-auto rounded-t-xl bg-white p-4 pb-6 shadow-2xl sm:rounded-xl sm:p-5"
        role="dialog"
        aria-modal="true"
      >
        <!-- Header -->
        <div class="flex items-start justify-between gap-2 border-b border-gray-200 pb-3">
          <div>
            <div class="flex items-center gap-2">
              <h2 class="text-base font-bold text-gray-900 sm:text-lg">{{ activeCardPlayer.full_name }}</h2>
              <span
                v-if="activeCardPlayer.status && activeCardPlayer.status !== 'ACTIVE'"
                class="rounded bg-red-600 px-1.5 py-0.5 text-[10px] font-bold text-white"
              >
                {{ activeCardPlayer.status }}
              </span>
            </div>
            <p class="mt-0.5 text-xs text-gray-500">
              {{ activeCardPlayer.nba_team ?? 'FA' }} · {{ activeCardPlayer.positions.join(', ') || '-' }}
            </p>
          </div>
          <div class="flex shrink-0 items-center gap-1.5">
            <button
              type="button"
              class="rounded border px-2 py-1 text-xs font-medium transition"
              :class="
                compareBasePlayer?.id === activeCardPlayer.id
                  ? 'border-red-300 bg-red-50 text-red-700 hover:bg-red-100'
                  : 'border-brand bg-purple-50 text-brand hover:bg-purple-100'
              "
              @click="onCompareClick"
            >
              {{
                !compareBasePlayer
                  ? '對比基準'
                  : compareBasePlayer.id === activeCardPlayer.id
                    ? '取消對比'
                    : `與 ${compareBasePlayer.full_name} 對比`
              }}
            </button>
            <button
              type="button"
              class="rounded border border-gray-300 px-2 py-1 text-xs text-gray-600 hover:bg-gray-100"
              @click="closePlayerCard"
            >
              關閉 ✕
            </button>
          </div>
        </div>

        <p v-if="error" class="mt-3 rounded bg-red-50 px-3 py-2 text-xs text-red-700">{{ error }}</p>
        <p v-else-if="loading" class="py-6 text-center text-xs text-gray-500">載入球員近況中…</p>

        <div v-else class="mt-4 space-y-4">
          <!-- 未來 7 天賽程 -->
          <div>
            <h3 class="mb-2 text-xs font-bold text-gray-700">
              未來 7 天賽程（共 {{ upcoming.length }} 場）
            </h3>
            <div v-if="upcoming.length" class="flex flex-wrap gap-1.5">
              <div
                v-for="g in upcoming"
                :key="g.game_date + g.opp"
                class="rounded border border-gray-200 bg-gray-50 px-2.5 py-1.5 text-[11px]"
              >
                <div class="flex items-center gap-1 font-semibold text-gray-800">
                  <span>{{ fmtDay(g.game_date) }}</span>
                  <span v-if="g.b2b" class="rounded bg-amber-500 px-1 text-[9px] font-bold text-white" title="背靠背出賽">
                    B2B
                  </span>
                </div>
                <div class="text-gray-600">
                  {{ g.opp }} · {{ g.status === 'live' ? '進行中' : g.status === 'final' ? '已結束' : fmtTime(g.start_time_utc) }}
                </div>
              </div>
            </div>
            <p v-else class="text-xs text-gray-400">未來 7 天無賽程資料（可執行同步賽程取得）。</p>
          </div>

          <!-- 最近 5 場 Game Log -->
          <div>
            <h3 class="mb-2 text-xs font-bold text-gray-700">最近 5 場比賽數據</h3>
            <div v-if="logs.length" class="w-full overflow-x-auto rounded border border-gray-200">
              <table class="tbl min-w-[600px]">
                <thead>
                  <tr>
                    <th class="text-left">日期</th>
                    <th class="text-left">對手</th>
                    <th class="text-right">MIN</th>
                    <th class="text-right">FG</th>
                    <th class="text-right">FT</th>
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
                  <tr v-for="l in logs" :key="l.game_date" class="bg-white">
                    <td class="text-xs text-gray-600">{{ fmtDay(l.game_date) }}</td>
                    <td class="text-xs font-medium">{{ l.opp }}</td>
                    <td class="stat">{{ Math.round(l.minutes) }}</td>
                    <td class="stat">{{ l.fgm }}/{{ l.fga }}</td>
                    <td class="stat">{{ l.ftm }}/{{ l.fta }}</td>
                    <td class="stat">{{ l.tpm }}</td>
                    <td class="stat font-bold text-gray-900">{{ l.pts }}</td>
                    <td class="stat">{{ l.reb }}</td>
                    <td class="stat">{{ l.ast }}</td>
                    <td class="stat">{{ l.stl }}</td>
                    <td class="stat">{{ l.blk }}</td>
                    <td class="stat">{{ l.tov }}</td>
                  </tr>
                </tbody>
              </table>
            </div>
            <p v-else class="text-xs text-gray-400">近期尚無已結束的比賽數據。</p>
          </div>
        </div>
      </div>
    </div>
  </Teleport>
  <CompareModal
    v-if="comparePair"
    :left="comparePair.left"
    :right="comparePair.right"
    @close="comparePair = null"
  />
</template>
