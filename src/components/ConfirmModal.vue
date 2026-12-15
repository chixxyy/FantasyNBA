<script setup lang="ts">
import { onMounted, onUnmounted } from 'vue'

defineProps<{
  title: string
  message: string
  confirmLabel?: string
  cancelLabel?: string
  danger?: boolean
  busy?: boolean
}>()

const emit = defineEmits<{ confirm: []; cancel: [] }>()

function onKey(e: KeyboardEvent) {
  if (e.key === 'Escape') emit('cancel')
}

onMounted(() => window.addEventListener('keydown', onKey))
onUnmounted(() => window.removeEventListener('keydown', onKey))
</script>

<template>
  <Teleport to="body">
    <div
      class="fixed inset-0 z-[60] flex items-end justify-center bg-black/50 p-0 sm:items-center sm:p-4"
      @click.self="!busy && emit('cancel')"
    >
    <div
      class="w-full max-w-md rounded-t-lg bg-white p-5 shadow-xl sm:rounded-lg"
      role="dialog"
      aria-modal="true"
    >
      <div class="flex items-start gap-3">
        <div
          v-if="danger"
          class="flex h-9 w-9 shrink-0 items-center justify-center rounded-full bg-red-100 text-red-600"
        >
          <svg viewBox="0 0 24 24" class="h-5 w-5" fill="none" stroke="currentColor" stroke-width="2">
            <path stroke-linecap="round" stroke-linejoin="round" d="M12 9v4m0 4h.01M10.29 3.86 1.82 18a2 2 0 0 0 1.71 3h16.94a2 2 0 0 0 1.71-3L13.71 3.86a2 2 0 0 0-3.42 0Z" />
          </svg>
        </div>
        <div class="min-w-0 flex-1">
          <h2 class="text-base font-bold text-gray-900">{{ title }}</h2>
          <p class="mt-1.5 whitespace-pre-line text-xs leading-relaxed text-gray-600">{{ message }}</p>
        </div>
      </div>

      <div class="mt-5 flex justify-end gap-2">
        <button type="button" class="btn-ghost" :disabled="busy" @click="emit('cancel')">
          {{ cancelLabel ?? '取消' }}
        </button>
        <button
          type="button"
          class="inline-flex items-center justify-center rounded border px-3 py-1.5 text-xs font-semibold transition-colors disabled:cursor-not-allowed disabled:opacity-50"
          :class="
            danger
              ? 'border-red-600 bg-red-600 text-white hover:bg-red-700'
              : 'border-brand bg-brand text-white hover:bg-[#4b00a5]'
          "
          :disabled="busy"
          @click="emit('confirm')"
        >
          {{ busy ? '處理中…' : (confirmLabel ?? '確認') }}
        </button>
      </div>
    </div>
    </div>
  </Teleport>
</template>
