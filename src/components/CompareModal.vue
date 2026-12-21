<script setup lang="ts">
import { computed, onMounted, onUnmounted, ref, watch } from 'vue'
import { errMsg } from '@/lib/errors'
import { fetchCompareStats, type CardPlayer, type CompareStatsRow } from '@/lib/playerCard'
import { CATS, fmtStat, type CatKey } from '@/lib/stats'

const props = defineProps<{
  left: CardPlayer
  right: CardPlayer
}>()

const emit = defineEmits<{ close: [] }>()

const periods: { label: string; days: number | null }[] = [
  { label: '賽季平均', days: null },
  { label: '近 7 天', days: 7 },
  { label: '近 14 天', days: 14 },
]
const selectedDays = ref<number | null>(null)
const loading = ref(false)
const error = ref('')
const statsMap = ref<Record<string, CompareStatsRow>>({})

async function load() {
  loading.value = true
  error.value = ''
  try {
    statsMap.value = await fetchCompareStats([props.left.id, props.right.id], selectedDays.value)
  } catch (e) {
    error.value = errMsg(e)
  } finally {
    loading.value = false
  }
}

watch([() => props.left.id, () => props.right.id, selectedDays], load, { immediate: true })

function onKey(e: KeyboardEvent) {
  if (e.key === 'Escape') emit('close')
}
onMounted(() => window.addEventListener('keydown', onKey))
onUnmounted(() => window.removeEventListener('keydown', onKey))

const lStat = computed(() => statsMap.value[props.left.id])
const rStat = computed(() => statsMap.value[props.right.id])

function winnerOf(key: CatKey | 'gp'): 'l' | 'r' | null {
  const ls = lStat.value
  const rs = rStat.value
  if (!ls || !rs || ls.gp <= 0 || rs.gp <= 0) return null
  const lv = Number(ls[key])
  const rv = Number(rs[key])
  if (lv === rv) return null
  if (key === 'tov') return lv < rv ? 'l' : 'r'
  return lv > rv ? 'l' : 'r'
}

const winCounts = computed(() => {
  let l = 0
  let r = 0
  for (const c of CATS) {
    const w = winnerOf(c.key)
    if (w === 'l') l++
    else if (w === 'r') r++
  }
  return { l, r }
})
</script>

<template>
  <Teleport to="body">
    <div
      class="fixed inset-0 z-[70] flex items-end justify-center bg-black/55 p-0 sm:items-center sm:p-4"
      @click.self="emit('close')"
    >
      <div
        class="max-h-[90vh] w-full max-w-lg overflow-hidden rounded-t-xl bg-white shadow-2xl sm:rounded-xl"
        role="dialog"
        aria-modal="true"
      >
        <div class="flex items-center justify-between border-b border-gray-200 px-4 py-3">
          <div>
            <h2 class="text-sm font-bold text-gray-900">1v1 球員成績對比</h2>
            <p class="text-[11px] text-gray-500">綠底標示該項勝出</p>
          </div>
          <div class="flex items-center gap-2">
            <div class="flex overflow-hidden rounded border border-gray-300 bg-white text-[11px]">
              <button
                v-for="p in periods"
                :key="String(p.days)"
                type="button"
                class="px-2 py-1 font-medium"
                :class="selectedDays === p.days ? 'bg-nav text-white' : 'hover:bg-gray-100'"
                @click="selectedDays = p.days"
              >
                {{ p.label }}
              </button>
            </div>
            <button
              type="button"
              class="rounded px-2 py-1 text-sm text-gray-500 hover:bg-gray-100 hover:text-gray-800"
              @click="emit('close')"
            >
              ✕
            </button>
          </div>
        </div>

        <div class="max-h-[calc(90vh-64px)] overflow-auto p-3 sm:p-4">
          <p v-if="error" class="mb-2 rounded bg-red-50 px-3 py-2 text-xs text-red-700">{{ error }}</p>
          <p v-else-if="loading" class="py-6 text-center text-xs text-gray-500">載入對比數據中…</p>

          <table v-else class="tbl w-full">
            <thead>
              <tr>
                <th class="w-20 text-left">項目</th>
                <th class="text-right">
                  <div class="font-bold text-gray-900">{{ left.full_name }}</div>
                  <div class="text-[10px] font-normal text-gray-500">
                    {{ left.nba_team ?? 'FA' }} · {{ left.positions.join(',') }}
                  </div>
                </th>
                <th class="text-right">
                  <div class="font-bold text-gray-900">{{ right.full_name }}</div>
                  <div class="text-[10px] font-normal text-gray-500">
                    {{ right.nba_team ?? 'FA' }} · {{ right.positions.join(',') }}
                  </div>
                </th>
              </tr>
            </thead>
            <tbody>
              <tr class="bg-white">
                <td class="font-medium text-gray-600">GP</td>
                <td class="stat" :class="winnerOf('gp') === 'l' ? 'bg-emerald-50 font-bold text-emerald-800' : ''">
                  {{ lStat?.gp ?? 0 }}
                </td>
                <td class="stat" :class="winnerOf('gp') === 'r' ? 'bg-emerald-50 font-bold text-emerald-800' : ''">
                  {{ rStat?.gp ?? 0 }}
                </td>
              </tr>
              <tr v-for="c in CATS" :key="c.key" class="bg-white">
                <td class="font-medium text-gray-600">
                  {{ c.label }}
                  <span v-if="c.key === 'tov'" class="text-[10px] text-gray-400">(低佳)</span>
                </td>
                <td class="stat" :class="winnerOf(c.key) === 'l' ? 'bg-emerald-50 font-bold text-emerald-800' : ''">
                  {{ lStat?.gp ? fmtStat(c.key, lStat[c.key]) : '-' }}
                </td>
                <td class="stat" :class="winnerOf(c.key) === 'r' ? 'bg-emerald-50 font-bold text-emerald-800' : ''">
                  {{ rStat?.gp ? fmtStat(c.key, rStat[c.key]) : '-' }}
                </td>
              </tr>
              <tr class="bg-gray-50 font-semibold">
                <td class="text-xs text-gray-700">9-Cat 勝出</td>
                <td class="stat text-brand">{{ winCounts.l }} 項</td>
                <td class="stat text-brand">{{ winCounts.r }} 項</td>
              </tr>
            </tbody>
          </table>
        </div>
      </div>
    </div>
  </Teleport>
</template>
