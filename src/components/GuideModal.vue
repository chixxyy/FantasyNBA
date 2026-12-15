<script setup lang="ts">
import { onMounted, onUnmounted, ref } from 'vue'

const emit = defineEmits<{ close: [] }>()

const step = ref(0)

const steps = [
  {
    badge: '1 / 4 · 遊戲目標',
    title: '每週跟好友 PK 九大數據 (9-Cat)',
    points: [
      '每週一～週日為一個賽週，你會跟一位對手進行一對一比拚。',
      '比較 9 個項目：FG%、FT%、3PM、PTS、REB、AST、ST、BLK、TO。',
      '前 8 項越高越贏；只有「TO（失誤）」越少越贏！',
      'FG% / FT% 是拿「整週先發總進球 ÷ 總出手」計算，不是單場平均。',
    ],
  },
  {
    badge: '2 / 4 · 開局流程',
    title: '建立聯盟 → 邀請好友 → 蛇形選秀',
    points: [
      '在「聯盟大廳」建立 2～4 人房間，取得 6 碼邀請碼傳給好友加入。',
      '人數到齊（至少 2 人）後，由盟主在「選秀室」點擊「開始選秀」。',
      '輪到你時從左側球員池挑選球員（盟主也可點「一鍵自動完成選秀」快速開打）。',
      '選秀完成後，系統會自動產生整季賽程並解鎖「我的球隊」與「本週對戰」。',
    ],
  },
  {
    badge: '3 / 4 · 每日排陣',
    title: '每天只有 10 個先發格位會算分',
    points: [
      '陣容共 15 人：10 個先發（PG, SG, G, SF, PF, F, C, UTIL×3）＋ BN×3 ＋ IL×2。',
      '放在板凳（BN）與傷兵名單（IL）的球員當天比賽不計分！',
      '點擊左方「格位按鈕」，系統會用黃色高亮合法可移動／互換的位置。',
      '球員真實比賽一開打就會顯示 🔒 鎖頭無法移動；記得提前排好未來 7 天陣容。',
    ],
  },
  {
    badge: '4 / 4 · 補強與交易',
    title: '自由市場簽約 ＆ 玩家間交易',
    points: [
      '「自由市場」可依賽季／近 7 天／近 14 天數據篩選並簽入自由球員（每週預設上限 7 次）。',
      '陣容滿 15 人時，簽人必須同時選擇一位當日未開賽鎖定的球員釋出。',
      '「球員交易」可向好友發起 1 換 1 或多換多提案，對方同意且今日未開賽即完成互換。',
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
