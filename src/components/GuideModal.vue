<script setup lang="ts">
import { computed, onMounted, onUnmounted, ref } from 'vue'
import { useLeagueStore } from '@/stores/league'

const emit = defineEmits<{ close: [] }>()
const lg = useLeagueStore()

interface GuidePage {
  title: string
  points: string[]
}

interface GuideCategory {
  id: string
  tab: string
  icon: string
  badgeCls: string
  tabActiveCls: string
  dotCls: string
  bulletCls: string
  pages: GuidePage[]
}

const categories: GuideCategory[] = [
  {
    id: 'base',
    tab: '基礎規則',
    icon: '🏀',
    badgeCls: 'bg-purple-100 text-brand',
    tabActiveCls: 'border-brand bg-purple-50 text-brand',
    dotCls: 'bg-brand',
    bulletCls: 'text-brand',
    pages: [
      {
        title: '九大數據 (9-Cat)',
        points: [
          '比拚項目：PTS、REB、AST、3PM、ST、BLK、FG%、FT%、TO。',
          '前 8 項越高越好，唯獨 TO（失誤）越少越贏。',
          '每週九項分開比勝負，贏較多項者獲勝。',
        ],
      },
      {
        title: '命中率計算',
        points: [
          'FG% ＝ 整週先發「總命中 ÷ 總出手」（非各場平均）。',
          'FT% 同理為整週先發「總罰進 ÷ 總罰球」。',
          '高出手主力的命中率權重最大。',
        ],
      },
      {
        title: '先發計分 ＆ 鎖定',
        points: [
          '僅「先發格位」計分，板凳 (BN) 與傷兵 (IL) 不計。',
          '球員所屬球隊開賽即鎖定 🔒，當日不可調動。',
          '可切換日期提前預排未來 7 天陣容。',
        ],
      },
      {
        title: '智能排陣 ＆ 球員卡',
        points: [
          '點「智能安排先發」一鍵排好未來 7 天有比賽的球員。',
          '點球員姓名可看近 5 場數據、場均與背靠背 (B2B)。',
          '自由市場支援 1v1 球員數據並排對比。',
        ],
      },
      {
        title: '自動同步 ＆ 封存',
        points: [
          '比賽時段每 30 分鐘自動更新比數與傷兵（O / INJ / GTD）。',
          '每日早上同步賽程，每週一回補數據與轉隊名單。',
          '季末結算後封存聯盟，僅供查閱歷史戰績。',
        ],
      },
    ],
  },
  {
    id: 'standard',
    tab: '經典模式',
    icon: '🏆',
    badgeCls: 'bg-blue-100 text-blue-700',
    tabActiveCls: 'border-blue-500 bg-blue-50 text-blue-700',
    dotCls: 'bg-blue-600',
    bulletCls: 'text-blue-600',
    pages: [
      {
        title: '建房 ＆ 蛇形選秀',
        points: [
          '支援 2～4 人，大廳建房拿 6 碼邀請碼即可邀好友加入。',
          '全員到齊後由房主開啟蛇形選秀（8～15 輪，預設 12 輪）。',
          '全聯盟球員不重複，選到即專屬擁有。',
        ],
      },
      {
        title: '15 人陣容（16 格）',
        points: [
          '上限 15 人；共 10 先發 + 4 板凳 (BN) + 2 傷兵 (IL)。',
          '多 1 格 BN 確保 14 位健康球員都能正常排陣。',
          '僅 OUT / INJ 傷兵可放入 IL 格。',
        ],
      },
      {
        title: '整季週賽制',
        points: [
          '選秀完自動產生整季每週（週一至週日）對戰表。',
          '3 人聯盟採圓桌輪空制（每 3 週輪空 1 週）。',
          '每週一自動切換新賽程，累計整季 W-L-T 排名。',
        ],
      },
      {
        title: '自由市場 ＆ 上限',
        points: [
          '可依數據排序或 1v1 對比挑選自由球員。',
          '滿 15 人時須選 1 名現有球員釋出替換。',
          '受每週簽約次數限制（預設 7 次，可自訂 2～10 次）。',
        ],
      },
      {
        title: '球員交易',
        points: [
          '支援 1 換 1 或多換多交易提案。',
          '對方同意且涉及球員當日皆未開賽即成交。',
          '交易後若超逾 15 人須同時選擇釋出球員。',
        ],
      },
    ],
  },
  {
    id: 'sprint',
    tab: '快閃模式',
    icon: '⚡',
    badgeCls: 'bg-amber-100 text-amber-700',
    tabActiveCls: 'border-amber-500 bg-amber-50 text-amber-700',
    dotCls: 'bg-amber-500',
    bulletCls: 'text-amber-600',
    pages: [
      {
        title: '單週 7 天決戰',
        points: [
          '只打建房「當週」7 天（週一至週日）。',
          '選秀完立即開戰，週日結束直接結算勝負。',
          '支援 2～4 人，適合快速來一場單週對決。',
        ],
      },
      {
        title: '精簡 7 人名單',
        points: [
          '6 先發（PG / SG / SF / PF / C / UTIL）+ 1 板凳 (BN)。',
          '無傷兵格 (IL)，預設 6 輪快速選秀。',
          '節奏緊湊，幾分鐘即可完成選秀開打。',
        ],
      },
      {
        title: '每日 6 人調度',
        points: [
          '每日僅先發 6 人計分，BN 不計分。',
          '遇多人同時出賽記得將未出賽者移至 BN。',
          '可用「智能安排先發」一鍵排好整週。',
        ],
      },
      {
        title: '每週限簽約 2 次',
        points: [
          '預設每週僅限簽約 2 次（建房可調整）。',
          '額度珍貴，適合週中／週末搶 B2B 補場。',
          '同樣支援聯盟內玩家交易。',
        ],
      },
      {
        title: '3 人零輪空賽程',
        points: [
          '3 人快閃單週會直接排滿 3 場兩兩互打。',
          '同週同時打兩場對戰、零輪空。',
          '依整週累計勝率決定最終排名。',
        ],
      },
    ],
  },
  {
    id: 'salary_cap',
    tab: '薪資模式',
    icon: '💰',
    badgeCls: 'bg-emerald-100 text-emerald-700',
    tabActiveCls: 'border-emerald-500 bg-emerald-50 text-emerald-700',
    dotCls: 'bg-emerald-600',
    bulletCls: 'text-emerald-600',
    pages: [
      {
        title: '免選秀 · $100 先搶先贏',
        points: [
          '進房直接用 $100 預算挑滿 6 名先發（無板凳／IL）。',
          '6 名先發全數計分，不需每日調動陣容。',
          '全聯盟球員不重複，先搶先贏（標示「已被選」）。',
        ],
      },
      {
        title: 'S / A / B / C 動態分級',
        points: [
          '依近 14 天數據動態定價（不足 3 場看整季）。',
          'S ($28+)、A ($21–$27)、B ($13–$20)、C ($5–$12)。',
          '預設全隊限 S 級 1 名、A 級 2 名，防止壟斷。',
        ],
      },
      {
        title: '賺價差 ＆ 解鎖 A 級',
        points: [
          '低買球員漲價後，留在隊上仍以「原買入價」計算。',
          '賣出漲價球員並儲存時，以「現價」退還預算賺差額。',
          '總預算每多 $10（如 $110）解鎖 +1 A 級（S 級維持 1）。',
        ],
      },
      {
        title: '換人限制 ＆ 快篩',
        points: [
          '每週限換 3 人次（僅移除／替換扣次，補空位不扣）。',
          '支援「階級快篩」、「今日未開賽 / 明日出賽」與預算排序。',
          '當日比賽開打即鎖定 🔒，須等隔天才能換掉。',
        ],
      },
      {
        title: '超標處理 ＆ 季後賽選項',
        points: [
          '漲價導致現值或階級超標須降薪調整（降薪不扣換人次數）。',
          '開房可選「1 週」或「2 週（季後賽單輪）」，隨時可加入。',
          '可用「今日未開賽 / 明日出賽」快速篩選有賽程球員。',
        ],
      },
    ],
  },
  {
    id: 'pickem',
    tab: '預測模式',
    icon: '🎯',
    badgeCls: 'bg-rose-100 text-rose-700',
    tabActiveCls: 'border-rose-500 bg-rose-50 text-rose-700',
    dotCls: 'bg-rose-500',
    bulletCls: 'text-rose-500',
    pages: [
      {
        title: '免選秀 · 單場勝負預測',
        points: [
          '不需組隊排陣，直接預測真實 NBA 單場勝隊。',
          '預設每週可預測 4 場（建房可調 3～5 場）。',
          '所有玩家可撞隊，純比看球眼光。',
        ],
      },
      {
        title: '單場互斥 · 跨日獨立',
        points: [
          '同場對戰選了一邊，該場對手立即鎖定 🔒（不能兩邊押）。',
          '同一球隊在不同天的比賽完全獨立、互不影響。',
          '可自由搭配本週各天最有把握的場次。',
        ],
      },
      {
        title: '對手框線標記',
        points: [
          '對手已儲存的預測會以「橘金框 + 隊名」標示在卡片上。',
          '可看清對手動向，決定跟同一邊或下反邊對賭。',
          '開賽前皆可隨時修改並儲存預測。',
        ],
      },
      {
        title: '開賽鎖定',
        points: [
          '比賽達開賽時間即鎖定 🔒，不可新增或取消。',
          '未開賽的未來日期場次可繼續調整。',
          '過去週次僅供查閱歷史紀錄與勝負結果。',
        ],
      },
      {
        title: '整季累計至季後賽',
        points: [
          '贏球記「勝 (+1W)」、輸球記「敗 (+1L)」。',
          '同頁戰績榜即時顯示本週勝敗、剩餘次數與整季勝率。',
          '賽季一路累計至季後賽，總勝場最多者獲勝。',
        ],
      },
    ],
  },
]

const initialCat = () => {
  const m = lg.league?.game_mode
  if (m === 'standard') return 1
  if (m === 'sprint') return 2
  if (m === 'salary_cap') return 3
  if (m === 'pickem') return 4
  return 0
}

const catIdx = ref(initialCat())
const pageIdx = ref(0)

const currentCat = computed(() => categories[catIdx.value])
const currentPage = computed(() => currentCat.value.pages[pageIdx.value])

function selectCategory(idx: number) {
  catIdx.value = idx
  pageIdx.value = 0
}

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
          <span class="inline-flex items-center gap-1 rounded px-2 py-0.5 text-[11px] font-bold" :class="currentCat.badgeCls">
            <span>{{ currentCat.icon }}</span>
            <span>{{ currentCat.tab }} · {{ pageIdx + 1 }} / {{ currentCat.pages.length }}</span>
          </span>
          <button type="button" class="text-xs text-gray-400 hover:text-gray-700" @click="emit('close')">
            跳過 ✕
          </button>
        </div>

        <!-- 5 大分類 Tabs -->
        <div class="mt-3 grid grid-cols-5 gap-1">
          <button
            v-for="(c, i) in categories"
            :key="c.id"
            type="button"
            class="flex flex-col items-center gap-0.5 rounded border px-1 py-1.5 text-[10px] font-semibold transition"
            :class="i === catIdx ? c.tabActiveCls : 'border-gray-200 bg-white text-gray-500 hover:bg-gray-50'"
            @click="selectCategory(i)"
          >
            <span class="text-sm leading-none">{{ c.icon }}</span>
            <span class="truncate">{{ c.tab }}</span>
          </button>
        </div>

        <h2 class="mt-3 text-base font-bold text-gray-900 sm:text-lg">{{ currentPage.title }}</h2>

        <ul class="mt-3 space-y-2 text-xs leading-relaxed text-gray-700">
          <li v-for="(pt, i) in currentPage.points" :key="i" class="flex gap-2">
            <span class="font-bold" :class="currentCat.bulletCls">•</span>
            <span>{{ pt }}</span>
          </li>
        </ul>

        <!-- 該模式內的 5 頁導覽 -->
        <div class="mt-5 flex items-center justify-between border-t border-gray-100 pt-3">
          <div class="flex gap-1.5">
            <button
              v-for="(_, i) in currentCat.pages"
              :key="i"
              type="button"
              class="h-2 rounded-full transition-all"
              :class="i === pageIdx ? `w-5 ${currentCat.dotCls}` : 'w-2 bg-gray-300 hover:bg-gray-400'"
              :aria-label="`第 ${i + 1} 頁`"
              @click="pageIdx = i"
            />
          </div>

          <div class="flex gap-2">
            <button v-if="pageIdx > 0" type="button" class="btn-ghost" @click="pageIdx--">上一頁</button>
            <button v-if="pageIdx < currentCat.pages.length - 1" type="button" class="btn-primary" @click="pageIdx++">
              下一頁
            </button>
            <button v-else type="button" class="btn-primary" @click="emit('close')">完成</button>
          </div>
        </div>
      </div>
    </div>
  </Teleport>
</template>
