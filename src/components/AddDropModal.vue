<script setup lang="ts">
import { computed, ref } from 'vue'
import LockIcon from './LockIcon.vue'
import PlayerCell from './PlayerCell.vue'
import { SLOT_ORDER } from '@/lib/roster'
import type { FreeAgent, MyPlayer } from '@/stores/market'

const props = defineProps<{ target: FreeAgent; roster: MyPlayer[]; busy: boolean }>()
const emit = defineEmits<{ confirm: [dropId: string]; cancel: [] }>()

const dropId = ref<string | null>(null)

// bench / IL first (the usual drop candidates), then starters
const candidates = computed(() =>
  [...props.roster].sort((a, b) => {
    const rank = (s: string) => (s === 'BN' ? 0 : s === 'IL' ? 1 : 2)
    return rank(a.slot) - rank(b.slot) || SLOT_ORDER.indexOf(a.slot as never) - SLOT_ORDER.indexOf(b.slot as never)
  }),
)
</script>

<template>
  <Teleport to="body">
    <div class="fixed inset-0 z-[60] flex items-end justify-center bg-black/50 p-0 sm:items-center sm:p-4" @click.self="emit('cancel')">
    <div class="flex max-h-[90vh] w-full max-w-lg flex-col rounded-t-lg bg-white shadow-xl sm:rounded-lg" role="dialog" aria-modal="true">
      <div class="border-b border-gray-200 p-4">
        <h2 class="text-base font-bold">陣容已滿 — 請選擇要釋出的球員</h2>
        <p class="mt-1 text-xs text-gray-600">
          準備簽入：<b>{{ target.full_name }}</b> ({{ target.nba_team }} · {{ target.positions.join(',') }})
        </p>
      </div>

      <ul class="flex-1 divide-y divide-gray-100 overflow-y-auto">
        <li v-for="m in candidates" :key="m.player.id">
          <label
            class="flex items-center gap-3 px-4 py-2"
            :class="m.locked ? 'cursor-not-allowed opacity-50' : 'cursor-pointer hover:bg-gray-50'"
          >
            <input v-model="dropId" type="radio" name="drop" :value="m.player.id" :disabled="m.locked" />
            <span class="w-10 shrink-0 rounded bg-gray-100 px-1 py-0.5 text-center text-[11px] font-bold text-gray-700">
              {{ m.slot }}
            </span>
            <PlayerCell :player="m.player" class="flex-1" />
            <LockIcon v-if="m.locked" class="text-gray-400" />
          </label>
        </li>
      </ul>

      <div class="flex justify-end gap-2 border-t border-gray-200 p-3">
        <button class="btn-ghost" @click="emit('cancel')">取消</button>
        <button class="btn-primary" :disabled="!dropId || busy" @click="dropId && emit('confirm', dropId)">
          {{ busy ? '處理中…' : '確認簽入並釋出' }}
        </button>
      </div>
    </div>
    </div>
  </Teleport>
</template>
