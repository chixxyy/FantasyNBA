<script setup lang="ts">
import { computed, onMounted, onUnmounted, ref, watch } from 'vue'
import { useRouter } from 'vue-router'
import type { RealtimeChannel } from '@supabase/supabase-js'
import PlayerCell from '@/components/PlayerCell.vue'
import { supabase } from '@/lib/supabase'
import { errMsg } from '@/lib/errors'
import { CATS, fmtStat } from '@/lib/stats'
import type { League, Team } from '@/lib/types'
import { useLeagueStore } from '@/stores/league'
import type { FreeAgent, SortKey } from '@/stores/market'

const router = useRouter()
const lg = useLeagueStore()

interface PickRow {
  id: string
  pick_number: number
  round: number
  team_id: string
  player_id: string
  player: { id: string; full_name: string; nba_team: string | null; positions: string[] }
}

const leagueInfo = ref<League | null>(null)
const teams = ref<Team[]>([])
const picks = ref<PickRow[]>([])
const pool = ref<FreeAgent[]>([])
const search = ref('')
const position = ref('')
const sortKey = ref<SortKey>('pts')
const desc = ref(true)
const page = ref(0)
const hasMore = ref(false)
const DRAFT_PAGE_SIZE = 25
const busy = ref(false)
const error = ref('')
const copied = ref(false)
const mobileTab = ref<'pool' | 'mine' | 'history'>('pool')
let channel: RealtimeChannel | null = null

const teamMap = computed(() => new Map(teams.value.map((t) => [t.id, t])))
const status = computed(() => leagueInfo.value?.draft_status ?? 'pending')
const order = computed(() => leagueInfo.value?.draft_order ?? [])
const totalPicks = computed(() => order.value.length * (leagueInfo.value?.draft_rounds ?? 12))
const nextPickNo = computed(() => picks.value.length + 1)

const currentRound = computed(() =>
  order.value.length ? Math.floor((nextPickNo.value - 1) / order.value.length) + 1 : 1,
)

const currentTeamId = computed(() => {
  const n = order.value.length
  if (!n || status.value !== 'active' || nextPickNo.value > totalPicks.value) return null
  const r = currentRound.value
  let pos = (nextPickNo.value - 1) % n
  if (r % 2 === 0) pos = n - 1 - pos
  return order.value[pos]
})

const isMyTurn = computed(() => !!currentTeamId.value && currentTeamId.value === lg.team?.id)
const myPicks = computed(() => picks.value.filter((p) => p.team_id === lg.team?.id))

async function loadState() {
  const lid = lg.league?.id
  if (!lid) return
  const [lRes, tRes, pRes] = await Promise.all([
    supabase.from('leagues').select('*').eq('id', lid).single(),
    supabase.from('teams').select('*').eq('league_id', lid).order('created_at'),
    supabase
      .from('draft_picks')
      .select('id, pick_number, round, team_id, player_id, player:players(id, full_name, nba_team, positions)')
      .eq('league_id', lid)
      .order('pick_number'),
  ])
  if (lRes.error) throw lRes.error
  if (tRes.error) throw tRes.error
  if (pRes.error) throw pRes.error
  leagueInfo.value = lRes.data as League
  teams.value = tRes.data as Team[]
  picks.value = pRes.data as unknown as PickRow[]
  await lg.refresh()
}

async function loadPool() {
  const lid = lg.league?.id
  if (!lid) return
  const { data, error: e } = await supabase.rpc('get_free_agents', {
    p_league_id: lid,
    p_search: search.value || null,
    p_position: position.value || null,
    p_days: null,
    p_sort: sortKey.value,
    p_desc: desc.value,
    p_limit: DRAFT_PAGE_SIZE + 1,
    p_offset: page.value * DRAFT_PAGE_SIZE,
  })
  if (e) {
    error.value = errMsg(e)
    return
  }
  const list = (data ?? []) as FreeAgent[]
  hasMore.value = list.length > DRAFT_PAGE_SIZE
  pool.value = list.slice(0, DRAFT_PAGE_SIZE)
}

function setSort(k: SortKey) {
  if (sortKey.value === k) desc.value = !desc.value
  else {
    sortKey.value = k
    desc.value = k !== 'tov' && k !== 'full_name'
  }
  page.value = 0
  loadPool()
}

function goPage(n: number) {
  page.value = Math.max(0, n)
  loadPool()
}

const arrow = (k: SortKey) => (sortKey.value === k ? (desc.value ? ' ▾' : ' ▴') : '')

async function init() {
  error.value = ''
  try {
    await loadState()
    await loadPool()
    const lid = lg.league?.id
    if (!lid) return
    channel = supabase
      .channel(`draft:${lid}`)
      .on('postgres_changes', { event: '*', schema: 'public', table: 'draft_picks', filter: `league_id=eq.${lid}` }, async () => {
        await loadState()
        await loadPool()
      })
      .on('postgres_changes', { event: '*', schema: 'public', table: 'leagues', filter: `id=eq.${lid}` }, loadState)
      .on('postgres_changes', { event: '*', schema: 'public', table: 'teams', filter: `league_id=eq.${lid}` }, loadState)
      .subscribe()
  } catch (e) {
    error.value = errMsg(e)
  }
}

onMounted(init)
onUnmounted(() => {
  if (channel) supabase.removeChannel(channel)
})

let t: ReturnType<typeof setTimeout> | undefined
watch(search, () => {
  clearTimeout(t)
  t = setTimeout(() => {
    page.value = 0
    loadPool()
  }, 250)
})
watch(position, () => {
  page.value = 0
  loadPool()
})

async function startDraft() {
  if (!lg.league) return
  busy.value = true
  error.value = ''
  try {
    const { error: e } = await supabase.rpc('start_draft', { p_league_id: lg.league.id })
    if (e) throw e
    await loadState()
  } catch (e) {
    error.value = errMsg(e)
  } finally {
    busy.value = false
  }
}

async function pickPlayer(playerId: string) {
  if (!lg.league || !isMyTurn.value) return
  busy.value = true
  error.value = ''
  try {
    const { error: e } = await supabase.rpc('make_draft_pick', {
      p_league_id: lg.league.id,
      p_player_id: playerId,
    })
    if (e) throw e
    await Promise.all([loadState(), loadPool()])
  } catch (e) {
    error.value = errMsg(e)
  } finally {
    busy.value = false
  }
}

async function autoFinish() {
  if (!lg.league) return
  busy.value = true
  error.value = ''
  try {
    const { error: e } = await supabase.rpc('auto_finish_draft', { p_league_id: lg.league.id })
    if (e) throw e
    await Promise.all([loadState(), loadPool()])
  } catch (e) {
    error.value = errMsg(e)
  } finally {
    busy.value = false
  }
}

function copyCode() {
  if (!leagueInfo.value?.invite_code) return
  navigator.clipboard?.writeText(leagueInfo.value.invite_code)
  copied.value = true
  setTimeout(() => (copied.value = false), 1500)
}
</script>

<template>
  <div class="space-y-4">
    <!-- 頂部選秀狀態列 -->
    <section class="rounded border border-gray-300 bg-white p-4">
      <div class="flex flex-wrap items-center justify-between gap-3">
        <div>
          <h1 class="text-lg font-bold">{{ leagueInfo?.name }} — 蛇形選秀室</h1>
          <div class="mt-1 flex flex-wrap items-center gap-2 text-xs text-gray-600">
            <span>隊伍數：{{ teams.length }} / {{ leagueInfo?.max_teams }}</span>
            <span>· 總輪數：{{ leagueInfo?.draft_rounds }} 輪</span>
            <span v-if="leagueInfo?.invite_code" class="inline-flex items-center gap-1">
              · 邀請碼：<code class="rounded bg-gray-100 px-1.5 py-0.5 font-mono font-bold text-gray-900">{{ leagueInfo.invite_code }}</code>
              <button class="text-brand underline" @click="copyCode">{{ copied ? '已複製' : '複製' }}</button>
            </span>
          </div>
        </div>

        <div v-if="lg.isCommissioner && status !== 'completed'" class="flex flex-wrap gap-2">
          <button
            v-if="status === 'pending'"
            class="btn-primary"
            :disabled="busy || teams.length < 2"
            @click="startDraft"
          >
            開始選秀
          </button>
          <button class="btn-ghost" :disabled="busy || teams.length < 2" @click="autoFinish">
            一鍵自動完成選秀
          </button>
        </div>
      </div>

      <!-- 輪到誰的提示橫幅 -->
      <div
        v-if="status === 'pending'"
        class="mt-3 rounded bg-gray-50 p-3 text-xs text-gray-700"
      >
        目前隊伍：<b>{{ teams.map((t) => t.name).join('、') }}</b>。
        <span v-if="teams.length < 2">請將上方邀請碼傳給好友，至少 2 隊加入後即可由盟主開始選秀。</span>
        <span v-else>人數已達開選門檻，等待盟主點擊「開始選秀」。</span>
      </div>

      <div
        v-else-if="status === 'active'"
        class="mt-3 flex flex-wrap items-center justify-between gap-2 rounded p-3 text-sm font-semibold"
        :class="isMyTurn ? 'bg-green-100 text-green-900' : 'bg-amber-50 text-amber-900'"
      >
        <span>
          第 {{ currentRound }} 輪 · 第 {{ nextPickNo }} / {{ totalPicks }} 順位：
          {{ isMyTurn ? '輪到你選秀了！請從下方挑選球員' : `等待 ${teamMap.get(currentTeamId!)?.name ?? ''} 選秀…` }}
        </span>
        <span class="text-xs font-normal">
          選秀順序：{{ order.map((id) => teamMap.get(id)?.name).join(' → ') }}
        </span>
      </div>

      <div
        v-else
        class="mt-3 flex flex-wrap items-center justify-between gap-2 rounded bg-green-50 p-3 text-sm text-green-900"
      >
        <span>選秀已完成，整季每週對戰賽程已自動產生！</span>
        <div class="flex gap-2">
          <button class="btn-primary" @click="router.push('/team')">前往我的球隊</button>
          <button class="btn-ghost" @click="router.push('/matchup')">查看本週對戰</button>
        </div>
      </div>
    </section>

    <p v-if="error" class="rounded bg-red-50 px-3 py-2 text-xs text-red-700">{{ error }}</p>

    <!-- 手機版分頁切換（免往下滑） -->
    <div class="flex overflow-hidden rounded border border-gray-300 bg-white text-xs lg:hidden">
      <button
        class="flex-1 py-2 font-semibold"
        :class="mobileTab === 'pool' ? 'bg-brand text-white' : 'text-gray-600'"
        @click="mobileTab = 'pool'"
      >
        待選球員
      </button>
      <button
        class="flex-1 border-x border-gray-200 py-2 font-semibold"
        :class="mobileTab === 'mine' ? 'bg-brand text-white' : 'text-gray-600'"
        @click="mobileTab = 'mine'"
      >
        我的名單 ({{ myPicks.length }}/{{ leagueInfo?.draft_rounds }})
      </button>
      <button
        class="flex-1 py-2 font-semibold"
        :class="mobileTab === 'history' ? 'bg-brand text-white' : 'text-gray-600'"
        @click="mobileTab = 'history'"
      >
        紀錄 ({{ picks.length }})
      </button>
    </div>

    <div class="grid gap-4 lg:grid-cols-3">
      <!-- 左側 2/3：可選球員池 -->
      <section class="min-w-0 space-y-2 lg:col-span-2 lg:block" :class="mobileTab === 'pool' ? 'block' : 'hidden'">
        <div class="space-y-1.5 sm:flex sm:flex-wrap sm:items-center sm:gap-2 sm:space-y-0">
          <input
            v-model="search"
            type="search"
            placeholder="搜尋待選球員…"
            class="w-full rounded border border-gray-300 bg-white px-3 py-1.5 text-xs sm:w-56 sm:text-sm"
          />
          <div class="flex w-full overflow-hidden rounded border border-gray-300 bg-white text-xs sm:w-auto">
            <button
              v-for="p in ['', 'PG', 'SG', 'SF', 'PF', 'C']"
              :key="p"
              class="flex-1 py-1.5 text-center font-medium sm:flex-initial sm:px-2.5"
              :class="position === p ? 'bg-nav text-white' : 'hover:bg-gray-100'"
              @click="position = p"
            >
              {{ p || '全部' }}
            </button>
          </div>
        </div>

        <div class="w-full max-w-full overflow-x-auto rounded border border-gray-300 bg-white">
          <table class="tbl min-w-[660px] sm:min-w-[700px]">
            <thead>
              <tr>
                <th class="sticky left-0 z-10 w-14 text-center sm:w-16">選秀</th>
                <th class="sticky left-14 z-10 min-w-[140px] cursor-pointer text-left sm:left-16 sm:min-w-[180px]" @click="setSort('full_name')">
                  球員{{ arrow('full_name') }}
                </th>
                <th class="cursor-pointer text-right" @click="setSort('gp')">GP{{ arrow('gp') }}</th>
                <th v-for="c in CATS" :key="c.key" class="cursor-pointer select-none text-right" @click="setSort(c.key)">
                  {{ c.label }}{{ arrow(c.key) }}
                </th>
              </tr>
            </thead>
            <tbody>
              <tr v-for="p in pool" :key="p.id" class="bg-white hover:bg-gray-50">
                <td class="sticky left-0 z-10 bg-inherit text-center">
                  <button
                    class="btn-primary !px-2 !py-0.5"
                    :disabled="!isMyTurn || busy"
                    @click="pickPlayer(p.id)"
                  >
                    選入
                  </button>
                </td>
                <td class="sticky left-14 z-10 bg-inherit sm:left-16"><PlayerCell :player="p" /></td>
                <td class="stat">{{ p.gp }}</td>
                <td v-for="c in CATS" :key="c.key" class="stat" :class="sortKey === c.key ? 'bg-purple-50 font-semibold' : ''">
                  {{ p.gp ? fmtStat(c.key, p[c.key]) : '-' }}
                </td>
              </tr>
            </tbody>
          </table>
        </div>

        <div class="flex items-center justify-between text-xs">
          <button class="btn-ghost" :disabled="page === 0" @click="goPage(page - 1)">‹ 上一頁</button>
          <span class="text-gray-500">第 {{ page + 1 }} 頁</span>
          <button class="btn-ghost" :disabled="!hasMore" @click="goPage(page + 1)">下一頁 ›</button>
        </div>
      </section>

      <!-- 右側 1/3：我的名單 & 選秀紀錄 -->
      <aside class="min-w-0 space-y-4">
        <div class="rounded border border-gray-300 bg-white p-3 lg:block" :class="mobileTab === 'mine' ? 'block' : 'hidden'">
          <h2 class="mb-2 text-sm font-bold">我的已選球員 ({{ myPicks.length }}/{{ leagueInfo?.draft_rounds }})</h2>
          <ul v-if="myPicks.length" class="divide-y divide-gray-100 text-xs">
            <li v-for="pk in myPicks" :key="pk.id" class="flex items-center justify-between py-1.5">
              <span class="font-semibold text-[#4b00a5]">{{ pk.player.full_name }}</span>
              <span class="text-gray-500">{{ pk.player.nba_team }} · {{ pk.player.positions.join(',') }}</span>
            </li>
          </ul>
          <p v-else class="text-xs text-gray-400">尚未選擇球員</p>
        </div>

        <div class="rounded border border-gray-300 bg-white p-3 lg:block" :class="mobileTab === 'history' ? 'block' : 'hidden'">
          <h2 class="mb-2 text-sm font-bold">即時選秀紀錄</h2>
          <ul v-if="picks.length" class="max-h-80 divide-y divide-gray-100 overflow-y-auto text-xs">
            <li v-for="pk in [...picks].reverse()" :key="pk.id" class="flex items-center justify-between gap-2 py-1.5">
              <span>
                <span class="font-mono text-gray-400">#{{ pk.pick_number }}</span>
                <b class="ml-1">{{ teamMap.get(pk.team_id)?.name }}</b>
              </span>
              <span class="truncate text-[#4b00a5]">{{ pk.player.full_name }}</span>
            </li>
          </ul>
          <p v-else class="text-xs text-gray-400">選秀尚未開始</p>
        </div>
      </aside>
    </div>
  </div>
</template>
