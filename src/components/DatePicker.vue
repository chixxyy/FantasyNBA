<script setup lang="ts">
import { computed, onMounted, onUnmounted, ref, watch } from 'vue'
import { addDays } from '@/lib/dates'

export interface DensityDay {
  date: string
  totalGames: number
  playing: number
  capacity: number
}

const props = defineProps<{
  modelValue: string
  today: string
  max: string
  min?: string
  density?: DensityDay[]
}>()

const emit = defineEmits<{ 'update:modelValue': [string]; limit: ['min' | 'max'] }>()

const open = ref(false)
const rootEl = ref<HTMLElement | null>(null)
const viewYm = ref(props.modelValue.slice(0, 7)) // YYYY-MM
const hoverDate = ref<string | null>(null)

watch(
  () => props.modelValue,
  (v) => {
    if (v) viewYm.value = v.slice(0, 7)
  },
)

function onDocPointerDown(e: PointerEvent) {
  if (open.value && rootEl.value && !rootEl.value.contains(e.target as Node)) {
    open.value = false
  }
}

onMounted(() => document.addEventListener('pointerdown', onDocPointerDown))
onUnmounted(() => document.removeEventListener('pointerdown', onDocPointerDown))

const set = (d: string, closeAfter = false) => {
  if (!d) return
  if (props.min && d < props.min) {
    emit('limit', 'min')
    d = props.min
  }
  if (d > props.max) {
    emit('limit', 'max')
    d = props.max
  }
  if (d !== props.modelValue) emit('update:modelValue', d)
  if (closeAfter) open.value = false
}

function toggleCalendar() {
  if (!open.value) {
    viewYm.value = props.modelValue.slice(0, 7)
    hoverDate.value = props.modelValue
  }
  open.value = !open.value
}

function shiftMonth(delta: number) {
  const [y, m] = viewYm.value.split('-').map(Number)
  const dt = new Date(Date.UTC(y, m - 1 + delta, 1))
  viewYm.value = `${dt.getUTCFullYear()}-${String(dt.getUTCMonth() + 1).padStart(2, '0')}`
}

const monthTitle = computed(() => {
  const [y, m] = viewYm.value.split('-').map(Number)
  return `${y} 年 ${m} 月`
})

const densityMap = computed(() => new Map((props.density ?? []).map((x) => [x.date, x])))

const calendarCells = computed(() => {
  const [y, m] = viewYm.value.split('-').map(Number)
  const firstDow = new Date(Date.UTC(y, m - 1, 1)).getUTCDay()
  const daysInMonth = new Date(Date.UTC(y, m, 0)).getUTCDate()
  const cells: ({ date: string; day: number } | null)[] = Array(firstDow).fill(null)
  for (let day = 1; day <= daysInMonth; day++) {
    const date = `${y}-${String(m).padStart(2, '0')}-${String(day).padStart(2, '0')}`
    cells.push({ date, day })
  }
  return cells
})

function isOutOfRange(d: string) {
  return d > props.max || Boolean(props.min && d < props.min)
}

function dotClass(info: DensityDay, selected: boolean) {
  if (selected) return 'bg-white'
  if (info.totalGames === 0 || info.playing === 0) return 'bg-red-500'
  if (info.playing > info.capacity) return 'bg-purple-500'
  if (info.playing < Math.max(4, Math.floor(info.capacity * 0.6))) return 'bg-sky-500'
  return 'bg-emerald-500'
}

const activeSummary = computed(() => {
  const target = hoverDate.value ?? props.modelValue
  const info = densityMap.value.get(target)
  if (!info) return null
  const label = target === props.today ? '今天' : target.slice(5).replace('-', '/')
  if (info.totalGames === 0) return `${label}：NBA 休兵日`
  return `${label}：${info.playing}/${info.capacity} 人有賽`
})

const displayDate = computed(() => props.modelValue.replaceAll('-', '/'))
const shortDate = computed(() => props.modelValue.slice(5).replace('-', '/'))
</script>

<template>
  <div ref="rootEl" class="relative flex flex-nowrap items-center gap-1 sm:gap-2">
    <div class="flex shrink-0 items-center overflow-hidden rounded border border-gray-300 bg-white">
      <button
        type="button"
        class="px-1.5 py-1 text-xs sm:px-2.5 sm:py-1.5 sm:text-sm"
        :class="min && modelValue <= min ? 'cursor-not-allowed opacity-40' : 'hover:bg-gray-100'"
        aria-label="前一天"
        @click="set(addDays(modelValue, -1))"
      >
        ‹
      </button>
      <button
        type="button"
        class="flex items-center gap-1 border-x border-gray-300 px-1.5 py-1 text-xs tabular-nums hover:bg-gray-50 sm:gap-1.5 sm:px-2.5 sm:py-1.5 sm:text-sm"
        aria-label="開啟日曆"
        @click="toggleCalendar"
      >
        <span class="sm:hidden">{{ shortDate }}</span>
        <span class="hidden sm:inline">{{ displayDate }}</span>
        <svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 20 20" fill="currentColor" class="h-3.5 w-3.5 text-gray-500 sm:h-4 sm:w-4">
          <path
            fill-rule="evenodd"
            d="M5.75 2a.75.75 0 01.75.75V4h7V2.75a.75.75 0 011.5 0V4h.25A2.75 2.75 0 0118 6.75v8.5A2.75 2.75 0 0115.25 18H4.75A2.75 2.75 0 012 15.25v-8.5A2.75 2.75 0 014.75 4H5V2.75A.75.75 0 015.75 2zm-1 5.5c-.69 0-1.25.56-1.25 1.25v6.5c0 .69.56 1.25 1.25 1.25h10.5c.69 0 1.25-.56 1.25-1.25v-6.5c0-.69-.56-1.25-1.25-1.25H4.75z"
            clip-rule="evenodd"
          />
        </svg>
      </button>
      <button
        type="button"
        class="px-1.5 py-1 text-xs sm:px-2.5 sm:py-1.5 sm:text-sm"
        :class="modelValue >= max ? 'cursor-not-allowed opacity-40' : 'hover:bg-gray-100'"
        aria-label="後一天"
        @click="set(addDays(modelValue, 1))"
      >
        ›
      </button>
    </div>

    <button
      type="button"
      class="btn-ghost shrink-0 !px-2 !py-1 !text-xs disabled:opacity-40 sm:!px-3 sm:!py-1.5"
      :disabled="modelValue === today"
      @click="set(today, true)"
    >
      今天
    </button>

    <div
      v-if="open"
      class="absolute left-0 top-full z-30 mt-1.5 w-72 rounded-lg border border-gray-200 bg-white p-3 shadow-lg"
    >
      <div class="mb-2 flex items-center justify-between">
        <button
          type="button"
          class="rounded px-2 py-0.5 text-sm text-gray-600 hover:bg-gray-100"
          aria-label="上個月"
          @click="shiftMonth(-1)"
        >
          ‹
        </button>
        <span class="text-xs font-bold text-gray-800">{{ monthTitle }}</span>
        <button
          type="button"
          class="rounded px-2 py-0.5 text-sm text-gray-600 hover:bg-gray-100"
          aria-label="下個月"
          @click="shiftMonth(1)"
        >
          ›
        </button>
      </div>

      <div class="mb-1 grid grid-cols-7 text-center text-[10px] font-medium text-gray-400">
        <span>日</span><span>一</span><span>二</span><span>三</span><span>四</span><span>五</span><span>六</span>
      </div>

      <div class="grid grid-cols-7 gap-1">
        <template v-for="(cell, idx) in calendarCells" :key="idx">
          <div v-if="!cell" class="h-8" />
          <button
            v-else
            type="button"
            class="relative flex h-8 flex-col items-center justify-center rounded text-xs transition"
            :class="[
              cell.date === modelValue
                ? 'bg-brand font-bold text-white'
                : isOutOfRange(cell.date)
                  ? 'text-gray-300 hover:bg-gray-50'
                  : 'text-gray-700 hover:bg-gray-100',
              cell.date === today && cell.date !== modelValue ? 'ring-1 ring-brand font-semibold text-brand' : '',
            ]"
            @mouseenter="hoverDate = cell.date"
            @click="set(cell.date, true)"
          >
            <span class="leading-none">{{ cell.day }}</span>
            <span
              v-if="densityMap.get(cell.date)"
              class="mt-0.5 h-1.5 w-1.5 rounded-full"
              :class="dotClass(densityMap.get(cell.date)!, cell.date === modelValue)"
            />
          </button>
        </template>
      </div>

      <div v-if="density?.length" class="mt-2.5 border-t border-gray-100 pt-2 text-[10px] text-gray-500">
        <div v-if="activeSummary" class="mb-1 font-semibold text-gray-700">{{ activeSummary }}</div>
        <div class="flex flex-wrap items-center gap-x-2.5 gap-y-1">
          <span class="inline-flex items-center gap-1"><i class="h-1.5 w-1.5 rounded-full bg-emerald-500" />充足</span>
          <span class="inline-flex items-center gap-1"><i class="h-1.5 w-1.5 rounded-full bg-sky-500" />未滿</span>
          <span class="inline-flex items-center gap-1"><i class="h-1.5 w-1.5 rounded-full bg-purple-500" />滿編</span>
          <span class="inline-flex items-center gap-1"><i class="h-1.5 w-1.5 rounded-full bg-red-500" />無賽/無人</span>
        </div>
      </div>
    </div>
  </div>
</template>
