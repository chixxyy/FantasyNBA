<script setup lang="ts">
import { onMounted, onUnmounted, ref } from 'vue'

const emit = defineEmits<{ close: [] }>()

const step = ref(0)

const steps = [
  {
    badge: '1 / 4 · 遊戲規則',
    title: '每週 PK 九大數據 (9-Cat)',
    points: [
      '週一～週日為一賽週，只計算每天「先發 10 人」的比賽數據（板凳 BN 與傷兵 IL 不計分）。',
      '前 8 項越高越好，只有「TO（失誤）」越少越贏。',
      'FG% / FT% ＝ 整週先發總進球 ÷ 總出手（非單場平均）。',
    ],
  },
  {
    badge: '2 / 4 · 開局選秀',
    title: '建立 → 邀請 → 蛇形選秀',
    points: [
      '「大廳」建房拿 6 碼邀請碼，滿 2～4 人即可由房主開始選秀。',
      '選秀完成後自動生成整季賽程，並解鎖球隊與對戰頁。',
      '點擊任何球員姓名，都能直接看近 5 場數據與未來賽程（B2B）。',
    ],
  },
  {
    badge: '3 / 4 · 每日排陣',
    title: '僅 10 個先發格位計分',
    points: [
      '板凳（BN）與傷兵（IL）當天不計分；比賽開打即鎖定。',
      '點左方格位按鈕可手動換位，或直接點「智能安排先發」一次排好未來 7 天。',
      '只有 OUT / INJ 傷兵可放入 IL 格位。',
    ],
  },
  {
    badge: '4 / 4 · 補強與交易',
    title: '自由市場 ＆ 玩家交易',
    points: [
      '「市場」可簽入自由球員（每週預設上限 7 次），滿 15 人須選 1 人釋出。',
      '「交易」可向好友發起球員互換，對方同意且今日未開賽即成交。',
      '「戰績」頁可查看排名與聯盟最新簽約／交易動態。',
    ],
  },
]

function onKey(e: KeyboardEvent) {
  if (e.key === 'Escape') emit('close')
}
onMounted(() => window.addEventListener('keydown', onKey))
onUnmounted(() => window.removeEventListener('keydown', onKey))
</script>

<template>
  <Teleport to="body">
    <div
      class="fixed inset-0 z-[60] flex items-end justify-center bg-black/55 p-0 sm:items-center sm:p-4"
      @click.self="emit('close')"
    >
      <div
        class="max-h-[85dvh] w-full max-w-lg overflow-y-auto rounded-t-xl bg-white p-5 pb-6 shadow-2xl sm:rounded-xl sm:pb-5"
        role="dialog"
        aria-modal="true"
      >
      <div class="flex items-center justify-between">
        <span class="rounded bg-purple-100 px-2 py-0.5 text-[11px] font-bold text-brand">
          {{ steps[step].badge }}
        </span>
        <button type="button" class="text-xs text-gray-400 hover:text-gray-700" @click="emit('close')">
          跳過 ✕
        </button>
      </div>

      <h2 class="mt-3 text-lg font-bold text-gray-900">{{ steps[step].title }}</h2>

      <ul class="mt-3 space-y-2 text-xs leading-relaxed text-gray-700">
        <li v-for="(pt, i) in steps[step].points" :key="i" class="flex gap-2">
          <span class="font-bold text-brand">•</span>
          <span>{{ pt }}</span>
        </li>
      </ul>

      <!-- step dots -->
      <div class="mt-5 flex items-center justify-between border-t border-gray-100 pt-3">
        <div class="flex gap-1.5">
          <button
            v-for="(_, i) in steps"
            :key="i"
            type="button"
            class="h-2 rounded-full transition-all"
            :class="i === step ? 'w-5 bg-brand' : 'w-2 bg-gray-300 hover:bg-gray-400'"
            :aria-label="`第 ${i + 1} 步`"
            @click="step = i"
          />
        </div>

        <div class="flex gap-2">
          <button v-if="step > 0" type="button" class="btn-ghost" @click="step--">上一步</button>
          <button v-if="step < steps.length - 1" type="button" class="btn-primary" @click="step++">
            下一步
          </button>
          <button v-else type="button" class="btn-primary" @click="emit('close')">開始遊玩</button>
        </div>
      </div>
      </div>
    </div>
  </Teleport>
</template>
