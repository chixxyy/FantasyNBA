<script setup lang="ts">
import { computed } from 'vue'
import { addDays } from '@/lib/dates'

const props = defineProps<{ modelValue: string; today: string; max: string; min?: string }>()
const emit = defineEmits<{ 'update:modelValue': [string] }>()

const set = (d: string) => {
  if (props.min && d < props.min) d = props.min
  if (d > props.max) d = props.max
  if (d) emit('update:modelValue', d)
}

const chips = computed(() => Array.from({ length: 8 }, (_, i) => addDays(props.today, i)))
const label = (d: string) =>
  new Date(d + 'T00:00:00Z').toLocaleDateString('zh-TW', { weekday: 'short', month: 'numeric', day: 'numeric', timeZone: 'UTC' })
</script>

<template>
  <div class="flex flex-wrap items-center gap-2">
    <div class="flex items-center overflow-hidden rounded border border-gray-300 bg-white">
      <button class="px-2.5 py-1.5 text-sm hover:bg-gray-100" aria-label="前一天" @click="set(addDays(modelValue, -1))">‹</button>
      <input
        type="date"
        class="border-x border-gray-300 px-2 py-1 text-sm"
        :value="modelValue"
        :min="min"
        :max="max"
        @change="set(($event.target as HTMLInputElement).value)"
      />
      <button
        class="px-2.5 py-1.5 text-sm hover:bg-gray-100 disabled:opacity-40"
        :disabled="modelValue >= max"
        aria-label="後一天"
        @click="set(addDays(modelValue, 1))"
      >
        ›
      </button>
    </div>
    <button class="btn-ghost" @click="set(today)">今天</button>
    <div class="flex max-w-full gap-1 overflow-x-auto">
      <button
        v-for="d in chips"
        :key="d"
        class="shrink-0 rounded px-2 py-1 text-[11px] font-medium"
        :class="d === modelValue ? 'bg-brand text-white' : 'bg-white text-gray-600 ring-1 ring-gray-300 hover:bg-gray-50'"
        @click="set(d)"
      >
        {{ d === today ? '今天' : label(d) }}
      </button>
    </div>
  </div>
</template>
