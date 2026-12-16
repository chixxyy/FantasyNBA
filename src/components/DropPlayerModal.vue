<script setup lang="ts">
import { computed, onMounted, onUnmounted, ref } from 'vue'
import LockIcon from './LockIcon.vue'
import PlayerCell from './PlayerCell.vue'
import { SLOT_ORDER } from '@/lib/roster'
import type { Game, RosterRow } from '@/lib/types'
import { isLocked } from '@/lib/roster'
import { nowMs } from '@/lib/clock'

const props = defineProps<{ rows: RosterRow[]; games: Game[]; busy: boolean }>()
const emit = defineEmits<{ confirm: [playerId: string, playerName: string]; cancel: [] }>()

const selectedId = ref<string | null>(null)

const candidates = computed(() =>
  [...props.rows]
    .map((r) => ({ ...r, locked: isLocked(r.player, props.games, nowMs.value) }))
    .sort((a, b) => {
      const rank = (s: string) => (s === 'BN' ? 0 : s === 'IL' ? 1 : 2)
      return rank(a.slot) - rank(b.slot) || SLOT_ORDER.indexOf(a.slot as never) - SLOT_ORDER.indexOf(b.slot as never)
    }),
)

const selectedName = computed(
  () => candidates.value.find((c) => c.player.id === selectedId.value)?.player.full_name ?? '',
)

function onKey(e: KeyboardEvent) {
  if (e.key === 'Escape' && !props.busy) emit('cancel')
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
        class="flex max-h-[85dvh] w-full max-w-lg flex-col rounded-t-xl bg-white shadow-xl sm:rounded-xl"
        role="dialog"
        aria-modal="true"
      >
        <div class="border-b border-gray-200 p-4">
          <h2 class="text-base font-bold text-gray-900">選擇要解約的球員</h2>
          <p class="mt-1 text-xs text-gray-600">
            解約後該球員會立即釋出至自由市場，此操作不消耗本週簽約次數。
          </p>
        </div>

        <ul class="flex-1 divide-y divide-gray-100 overflow-y-auto">
          <li v-for="m in candidates" :key="m.player.id">
            <label
              class="flex items-center gap-3 px-4 py-2"
              :class="m.locked ? 'cursor-not-allowed opacity-50' : 'cursor-pointer hover:bg-gray-50'"
            >
              <input v-model="selectedId" type="radio" name="drop-only" :value="m.player.id" :disabled="m.locked" />
              <span class="w-10 shrink-0 rounded bg-gray-100 px-1 py-0.5 text-center text-[11px] font-bold text-gray-700">
                {{ m.slot }}
              </span>
              <PlayerCell :player="m.player" class="flex-1" />
              <LockIcon v-if="m.locked" class="text-gray-400" />
            </label>
          </li>
        </ul>

        <div class="flex justify-end gap-2 border-t border-gray-200 p-3 pb-[calc(0.75rem+env(safe-area-inset-bottom))] sm:pb-3">
          <button type="button" class="btn-ghost" :disabled="busy" @click="emit('cancel')">取消</button>
          <button
            type="button"
            class="inline-flex items-center justify-center rounded border border-red-600 bg-red-600 px-3 py-1.5 text-xs font-semibold text-white transition-colors hover:bg-red-700 disabled:cursor-not-allowed disabled:opacity-50"
            :disabled="!selectedId || busy"
            @click="selectedId && emit('confirm', selectedId, selectedName)"
          >
            {{ busy ? '處理中…' : '確認解約' }}
          </button>
        </div>
      </div>
    </div>
  </Teleport>
</template>
