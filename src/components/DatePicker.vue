<script setup lang="ts">
import { addDays } from '@/lib/dates'

const props = defineProps<{ modelValue: string; today: string; max: string; min?: string }>()
const emit = defineEmits<{ 'update:modelValue': [string]; limit: ['min' | 'max'] }>()

const set = (d: string) => {
  if (!d) return ''
  if (props.min && d < props.min) {
    emit('limit', 'min')
    d = props.min
  }
  if (d > props.max) {
    emit('limit', 'max')
    d = props.max
  }
  if (d !== props.modelValue) emit('update:modelValue', d)
  return d
}

const onInputChange = (e: Event) => {
  const el = e.target as HTMLInputElement
  const next = set(el.value)
  if (next && el.value !== next) el.value = next
}
</script>

<template>
  <div class="flex flex-wrap items-center gap-2">
    <div class="flex items-center overflow-hidden rounded border border-gray-300 bg-white">
      <button
        type="button"
        class="px-2.5 py-1.5 text-sm"
        :class="min && modelValue <= min ? 'cursor-not-allowed opacity-40' : 'hover:bg-gray-100'"
        aria-label="前一天"
        @click="set(addDays(modelValue, -1))"
      >
        ‹
      </button>
      <input
        type="date"
        class="border-x border-gray-300 px-2 py-1 text-sm"
        :value="modelValue"
        :min="min"
        :max="max"
        @change="onInputChange"
      />
      <button
        type="button"
        class="px-2.5 py-1.5 text-sm"
        :class="modelValue >= max ? 'cursor-not-allowed opacity-40' : 'hover:bg-gray-100'"
        aria-label="後一天"
        @click="set(addDays(modelValue, 1))"
      >
        ›
      </button>
    </div>
    <button
      class="btn-ghost disabled:opacity-40"
      :disabled="modelValue === today"
      @click="set(today)"
    >
      今天
    </button>
  </div>
</template>
