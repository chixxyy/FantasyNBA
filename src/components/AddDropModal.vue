<script setup lang="ts">
import { computed, onMounted, onUnmounted, ref } from 'vue'
import LockIcon from './LockIcon.vue'
import PlayerCell from './PlayerCell.vue'
import { SLOT_ORDER } from '@/lib/roster'
import type { FreeAgent, MyPlayer } from '@/stores/market'

const props = defineProps<{
  target: FreeAgent
  roster: MyPlayer[]
  isFull: boolean
  rosterMax: number
  busy: boolean
}>()
const emit = defineEmits<{ confirm: [dropId: string | null]; cancel: [] }>()

// null = sign directly without dropping (only allowed when !isFull)
const dropId = ref<string | null>(null)
const directMode = ref(!props.isFull)

const candidates = computed(() =>
  [...props.roster].sort((a, b) => {
    const rank = (s: string) => (s === 'BN' ? 0 : s === 'IL' ? 1 : 2)
    return rank(a.slot) - rank(b.slot) || SLOT_ORDER.indexOf(a.slot as never) - SLOT_ORDER.indexOf(b.slot as never)
  }),
)

const canConfirm = computed(() => {
  if (props.busy) return false
  if (directMode.value) return !props.isFull
  return !!dropId.value
})

function selectDirect() {
  if (props.isFull) return
  directMode.value = true
  dropId.value = null
}

function selectDrop(id: string) {
  directMode.value = false
  dropId.value = id
}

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
          <h2 class="text-base font-bold text-gray-900">
            {{ isFull ? '陣容已滿 — 選擇要替換的球員' : '簽約自由球員' }}
          </h2>
          <p class="mt-1 text-xs text-gray-600">
            簽約目標：<b>{{ target.full_name }}</b> ({{ target.nba_team ?? 'FA' }} · {{ target.positions.join(',') || '-' }})
          </p>
        </div>

        <div class="flex-1 overflow-y-auto">
          <!-- 直接簽入選項 -->
          <div class="border-b border-gray-200 bg-purple-50/40">
            <label
              class="flex items-center gap-3 px-4 py-3 text-xs"
              :class="isFull ? 'cursor-not-allowed opacity-50' : 'cursor-pointer hover:bg-purple-50'"
            >
              <input
                type="radio"
                name="sign-mode"
                :checked="directMode"
                :disabled="isFull"
                @change="selectDirect"
              />
              <div class="flex-1">
                <div class="font-bold text-gray-900">直接簽入（不釋出球員）</div>
                <div class="text-[11px] text-gray-500">
                  {{
                    isFull
                      ? `目前已達上限 ${roster.length}/${rosterMax} 人，必須先釋出 1 人`
                      : `目前陣容 ${roster.length}/${rosterMax} 人，將直接放入板凳 (BN)`
                  }}
                </div>
              </div>
            </label>
          </div>

          <div class="bg-gray-50 px-4 py-1.5 text-[11px] font-semibold text-gray-500">
            或選擇 1 位現有球員釋出並換入：
          </div>

          <ul class="divide-y divide-gray-100">
            <li v-for="m in candidates" :key="m.player.id">
              <label
                class="flex items-center gap-3 px-4 py-2"
                :class="m.locked ? 'cursor-not-allowed opacity-50' : 'cursor-pointer hover:bg-gray-50'"
              >
                <input
                  type="radio"
                  name="sign-mode"
                  :checked="!directMode && dropId === m.player.id"
                  :disabled="m.locked"
                  @change="selectDrop(m.player.id)"
                />
                <span class="w-10 shrink-0 rounded bg-gray-100 px-1 py-0.5 text-center text-[11px] font-bold text-gray-700">
                  {{ m.slot }}
                </span>
                <PlayerCell :player="m.player" class="flex-1" />
                <LockIcon v-if="m.locked" class="text-gray-400" />
              </label>
            </li>
          </ul>
        </div>

        <div class="flex justify-end gap-2 border-t border-gray-200 p-3 pb-[calc(0.75rem+env(safe-area-inset-bottom))] sm:pb-3">
          <button type="button" class="btn-ghost" :disabled="busy" @click="emit('cancel')">取消</button>
          <button
            type="button"
            class="btn-primary"
            :disabled="!canConfirm"
            @click="emit('confirm', directMode ? null : dropId)"
          >
            {{ busy ? '處理中…' : directMode ? '確認簽入' : '確認簽入並釋出' }}
          </button>
        </div>
      </div>
    </div>
  </Teleport>
</template>
