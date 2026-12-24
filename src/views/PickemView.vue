<script setup lang="ts">
import { computed, onMounted, ref, watch } from 'vue'
import { addDays, fmtDay, fmtTime, mondayOf, nyToday } from '@/lib/dates'
import { errMsg } from '@/lib/errors'
import { supabase } from '@/lib/supabase'
import { useLeagueStore } from '@/stores/league'

interface NbaTeamSched {
  abbr: string
  total_games: number
  wins: number
  upcoming_games: number
  locked_today: boolean
}

interface WeekGame {
  id: string
  game_date: string
  start_time_utc: string
  home_team: string
  away_team: string
  status: string
  home_score: number
  away_score: number
  locked: boolean
}

interface PlayerPick {
  nba_team: string
  pick_date: string
  wins: number
  losses?: number
  locked: boolean
}

interface PickemStanding {
  team_id: string
  team_name: string
  week_wins: number
  week_losses?: number
  total_wins: number
  total_losses?: number
  picks: PlayerPick[]
}

interface SelectedPick {
  pick_date: string
  nba_team: string
}

const lg = useLeagueStore()

const curWeekStart = mondayOf(nyToday())
const weekStart = ref(curWeekStart)
const nbaTeams = ref<NbaTeamSched[]>([])
const games = ref<WeekGame[]>([])
const standings = ref<PickemStanding[]>([])
const mySelected = ref<SelectedPick[]>([])
const loading = ref(false)
const saving = ref(false)
const error = ref('')
const notice = ref('')

const limit = computed(() => lg.league?.weekly_transaction_limit ?? 4)
const isPastWeek = computed(() => weekStart.value < curWeekStart)
const canEdit = computed(() => !isPastWeek.value && !lg.league?.is_archived)

const pickKey = (d: string, abbr: string) => `${d}|${abbr}`
const myRow = computed(() => standings.value.find((s) => s.team_id === lg.team?.id))
const selectedKeys = computed(() => new Set(mySelected.value.map((p) => pickKey(p.pick_date, p.nba_team))))
const lockedSet = computed(
  () => new Set((myRow.value?.picks ?? []).filter((p) => p.locked).map((p) => pickKey(p.pick_date, p.nba_team))),
)
const weekEnd = computed(() => addDays(weekStart.value, 6))

const minWeekStart = computed(() =>
  lg.league?.season_start ? mondayOf(lg.league.season_start) : curWeekStart,
)
const maxWeekStart = computed(() =>
  lg.league?.season_end ? mondayOf(lg.league.season_end) : curWeekStart,
)

const teamInfoMap = computed(() => new Map(nbaTeams.value.map((t) => [t.abbr, t])))

function isSelected(d: string, abbr: string) {
  return selectedKeys.value.has(pickKey(d, abbr))
}

function isOpponentLocked(g: WeekGame, abbr: string) {
  const opp = g.home_team === abbr ? g.away_team : g.home_team
  return isSelected(g.game_date, opp) && !isSelected(g.game_date, abbr)
}

const opponentPicksMap = computed(() => {
  const map = new Map<string, string[]>()
  for (const s of standings.value) {
    if (s.team_id === lg.team?.id) continue
    for (const pk of s.picks ?? []) {
      const k = pickKey(pk.pick_date, pk.nba_team)
      let arr = map.get(k)
      if (!arr) {
        arr = []
        map.set(k, arr)
      }
      arr.push(s.team_name)
    }
  }
  return map
})

function opponentPickers(d: string, abbr: string) {
  return opponentPicksMap.value.get(pickKey(d, abbr)) ?? []
}

const gamesByDate = computed(() => {
  const map = new Map<string, WeekGame[]>()
  for (const g of games.value) {
    let arr = map.get(g.game_date)
    if (!arr) {
      arr = []
      map.set(g.game_date, arr)
    }
    arr.push(g)
  }
  return Array.from(map.entries())
})

async function loadBoard() {
  if (!lg.league) return
  loading.value = true
  error.value = ''
  try {
    const { data, error: e } = await supabase.rpc('get_pickem_board', {
      p_league_id: lg.league.id,
      p_week_start: weekStart.value,
    })
    if (e) throw e
    const res = data as {
      nba_teams: NbaTeamSched[]
      games: WeekGame[]
      standings: PickemStanding[]
    }
    nbaTeams.value = res.nba_teams ?? []
    games.value = res.games ?? []
    standings.value = res.standings ?? []
    const mine = standings.value.find((s) => s.team_id === lg.team?.id)
    mySelected.value = (mine?.picks ?? []).map((p) => ({ pick_date: p.pick_date, nba_team: p.nba_team }))
  } catch (e) {
    error.value = errMsg(e)
  } finally {
    loading.value = false
  }
}

onMounted(loadBoard)

watch(
  () => [lg.league?.id, lg.team?.id] as const,
  ([lid, tid], [oldLid, oldTid]) => {
    if (lid !== oldLid || tid !== oldTid) {
      mySelected.value = []
      if (lid) loadBoard()
    }
  },
)

function shiftWeek(delta: number) {
  const next = addDays(weekStart.value, delta * 7)
  if (next < minWeekStart.value || next > maxWeekStart.value) return
  weekStart.value = next
  notice.value = ''
  loadBoard()
}

function togglePick(g: WeekGame, abbr: string) {
  if (!canEdit.value) return
  error.value = ''
  notice.value = ''
  const key = pickKey(g.game_date, abbr)
  if (selectedKeys.value.has(key)) {
    if (lockedSet.value.has(key)) {
      error.value = `${abbr}（${fmtDay(g.game_date)}）比賽已開打，無法移除。`
      return
    }
    mySelected.value = mySelected.value.filter((p) => pickKey(p.pick_date, p.nba_team) !== key)
    return
  }
  if (isOpponentLocked(g, abbr)) {
    error.value = `你已選擇當日 ${abbr} 的對手，同一場對戰只能選其中一邊。`
    return
  }
  if (g.locked) {
    error.value = `${abbr}（${fmtDay(g.game_date)}）比賽已開打，無法新選。`
    return
  }
  if (mySelected.value.length >= limit.value) {
    error.value = `每週最多只能預測 ${limit.value} 場，請先移除一個選擇。`
    return
  }
  mySelected.value = [...mySelected.value, { pick_date: g.game_date, nba_team: abbr }]
}

async function savePicks() {
  if (!lg.team || !canEdit.value) return
  saving.value = true
  error.value = ''
  notice.value = ''
  try {
    const { error: e } = await supabase.rpc('save_team_picks', {
      p_team_id: lg.team.id,
      p_week_start: weekStart.value,
      p_picks: mySelected.value,
    })
    if (e) throw e
    notice.value = '預測已儲存！'
    await loadBoard()
  } catch (e) {
    error.value = errMsg(e)
  } finally {
    saving.value = false
  }
}
</script>

<template>
  <div class="space-y-4">
    <div class="flex flex-wrap items-center justify-between gap-2">
      <div>
        <p class="text-xs text-gray-500">
          每週挑最多 {{ limit }} 場看好的 NBA 比賽（可撞隊、同場僅能選一邊），該隊獲勝即得 1 勝場，一路累計至季後賽！
        </p>
      </div>
      <div class="flex items-center gap-2">
        <div class="inline-flex items-center overflow-hidden rounded border border-gray-300 bg-white text-xs">
          <button
            type="button"
            class="px-2.5 py-1.5 hover:bg-gray-100 disabled:opacity-40"
            :disabled="weekStart <= minWeekStart"
            @click="shiftWeek(-1)"
          >
            ‹
          </button>
          <span class="border-x border-gray-300 px-2.5 py-1.5 font-medium tabular-nums">
            {{ fmtDay(weekStart) }} – {{ fmtDay(weekEnd) }}
          </span>
          <button
            type="button"
            class="px-2.5 py-1.5 hover:bg-gray-100 disabled:opacity-40"
            :disabled="weekStart >= maxWeekStart"
            @click="shiftWeek(1)"
          >
            ›
          </button>
        </div>
        <button
          v-if="canEdit"
          type="button"
          class="btn-primary !py-1.5"
          :disabled="saving || loading"
          @click="savePicks"
        >
          {{ saving ? '儲存中...' : '儲存預測' }}
        </button>
      </div>
    </div>

    <p v-if="error" class="rounded bg-red-50 px-3 py-2 text-xs text-red-700">{{ error }}</p>
    <p v-if="notice" class="rounded bg-green-50 px-3 py-2 text-xs text-green-800">{{ notice }}</p>
    <p v-if="isPastWeek" class="rounded border border-gray-200 bg-gray-50 px-3 py-2 text-xs text-gray-600">
      過去週次僅供檢視結果，無法修改預測。
    </p>

    <!-- 聯盟累計戰績與本週預測 -->
    <section class="overflow-x-auto rounded border border-gray-300 bg-white">
      <table class="tbl min-w-[520px]">
        <thead>
          <tr>
            <th class="w-12 text-center">名次</th>
            <th class="text-left">玩家隊伍</th>
            <th class="text-left">本週預測球隊</th>
            <th class="text-right">剩餘次數</th>
            <th class="text-right">本週勝-敗</th>
            <th class="text-right">整季勝-敗</th>
            <th class="text-right">勝率</th>
          </tr>
        </thead>
        <tbody>
          <tr v-for="(s, idx) in standings" :key="s.team_id" :class="s.team_id === lg.team?.id ? 'bg-purple-50/50' : 'bg-white'">
            <td class="text-center font-bold text-gray-700">{{ idx + 1 }}</td>
            <td class="font-semibold text-gray-900">{{ s.team_name }}</td>
            <td>
              <div v-if="s.picks.length" class="flex flex-wrap gap-1">
                <span
                  v-for="pk in s.picks"
                  :key="pickKey(pk.pick_date, pk.nba_team)"
                  class="inline-flex items-center gap-1 rounded bg-gray-100 px-2 py-0.5 text-[11px] font-semibold text-gray-800"
                >
                  {{ pk.nba_team }}
                  <span class="text-[10px] text-gray-500">{{ fmtDay(pk.pick_date) }}</span>
                  <span v-if="pk.wins > 0" class="font-bold text-green-700">勝</span>
                  <span v-else-if="(pk.losses ?? 0) > 0" class="font-bold text-red-600">敗</span>
                  <span v-if="pk.locked" title="已開打鎖定">🔒</span>
                </span>
              </div>
              <span v-else class="text-xs text-gray-400">尚未選擇</span>
            </td>
            <td class="stat font-semibold text-gray-700">{{ Math.max(0, limit - s.picks.length) }} 場</td>
            <td class="stat font-semibold">{{ s.week_wins }}-{{ s.week_losses ?? 0 }}</td>
            <td class="stat font-bold text-brand">{{ s.total_wins }}-{{ s.total_losses ?? 0 }}</td>
            <td class="stat">
              {{
                s.total_wins + (s.total_losses ?? 0) > 0
                  ? (s.total_wins / (s.total_wins + (s.total_losses ?? 0))).toFixed(3).replace(/^0/, '')
                  : '.000'
              }}
            </td>
          </tr>
        </tbody>
      </table>
    </section>

    <!-- 本週我的選擇 + NBA 球隊清單 -->
    <section v-if="canEdit" class="space-y-2 rounded border border-gray-300 bg-white p-3">
      <div class="space-y-1.5">
        <div class="flex items-center justify-between gap-2">
          <span class="text-xs font-bold text-gray-800 whitespace-nowrap">
            本週選擇（{{ mySelected.length }} / {{ limit }} 場）
          </span>
          <span
            class="shrink-0 whitespace-nowrap rounded border px-2 py-0.5 text-[11px] font-bold"
            :class="
              limit - mySelected.length > 0
                ? 'border-emerald-300 bg-emerald-50 text-emerald-700'
                : 'border-gray-300 bg-gray-100 text-gray-600'
            "
          >
            <span class="sm:hidden">剩餘 {{ Math.max(0, limit - mySelected.length) }} 場</span>
            <span class="hidden sm:inline">剩餘預測場次：{{ Math.max(0, limit - mySelected.length) }} 場</span>
          </span>
        </div>
        <div v-if="!mySelected.length" class="text-[11px] text-gray-400">請從下方點選看好的球隊</div>
        <div v-else class="flex flex-wrap gap-1">
          <span
            v-for="pk in mySelected"
            :key="pickKey(pk.pick_date, pk.nba_team)"
            class="rounded bg-brand px-2 py-0.5 text-[11px] font-bold text-white"
          >
            {{ pk.nba_team }} ({{ fmtDay(pk.pick_date) }})
          </span>
        </div>
      </div>

      <div v-if="!gamesByDate.length" class="py-4 text-center text-xs text-gray-400">
        本週尚無 NBA 賽程資料。
      </div>
      <div v-else class="space-y-3">
        <div v-for="[d, dayGames] in gamesByDate" :key="d" class="space-y-1.5">
          <div class="text-[11px] font-bold text-gray-600">{{ fmtDay(d) }}</div>
          <div class="grid gap-1.5 sm:grid-cols-2 lg:grid-cols-3">
            <div
              v-for="g in dayGames"
              :key="g.id"
              class="flex items-center gap-1 rounded border border-gray-200 bg-gray-50/70 p-1.5 text-xs"
            >
              <!-- 客隊 -->
              <button
                type="button"
                class="flex flex-1 flex-col items-center rounded border px-1.5 py-1 transition"
                :class="
                  isSelected(g.game_date, g.away_team)
                    ? 'border-brand bg-purple-50 text-brand ring-1 ring-brand'
                    : g.locked || isOpponentLocked(g, g.away_team)
                      ? 'cursor-not-allowed border-gray-200 bg-gray-100 text-gray-400'
                      : opponentPickers(g.game_date, g.away_team).length
                        ? 'border-amber-400 bg-amber-50/70 text-gray-800 ring-1 ring-amber-300 hover:border-brand'
                        : 'border-gray-200 bg-white text-gray-800 hover:border-brand'
                "
                :disabled="!isSelected(g.game_date, g.away_team) && (g.locked || isOpponentLocked(g, g.away_team))"
                @click="togglePick(g, g.away_team)"
              >
                <span class="font-bold">
                  {{ g.away_team }}
                  <span v-if="lockedSet.has(pickKey(g.game_date, g.away_team)) || isOpponentLocked(g, g.away_team)" class="text-[10px]">🔒</span>
                </span>
                <span class="text-[10px] text-gray-500">
                  客 · 本週{{ teamInfoMap.get(g.away_team)?.total_games ?? 0 }}場
                </span>
                <span
                  v-if="opponentPickers(g.game_date, g.away_team).length"
                  class="mt-0.5 max-w-full truncate rounded bg-amber-100 px-1 text-[9px] font-semibold text-amber-800"
                  :title="opponentPickers(g.game_date, g.away_team).join(', ')"
                >
                  👤 {{ opponentPickers(g.game_date, g.away_team).join(', ') }}
                </span>
              </button>

              <!-- 中間比數 / 開賽時間 -->
              <div class="w-14 shrink-0 text-center text-[10px] text-gray-500 tabular-nums">
                <template v-if="g.status === 'final' || g.status === 'live'">
                  <div class="font-bold text-gray-800">{{ g.away_score }} - {{ g.home_score }}</div>
                  <div>{{ g.status === 'final' ? '終場' : '進行中' }}</div>
                </template>
                <template v-else>
                  <div class="font-medium">@</div>
                  <div>{{ fmtTime(g.start_time_utc) }}</div>
                </template>
              </div>

              <!-- 主隊 -->
              <button
                type="button"
                class="flex flex-1 flex-col items-center rounded border px-1.5 py-1 transition"
                :class="
                  isSelected(g.game_date, g.home_team)
                    ? 'border-brand bg-purple-50 text-brand ring-1 ring-brand'
                    : g.locked || isOpponentLocked(g, g.home_team)
                      ? 'cursor-not-allowed border-gray-200 bg-gray-100 text-gray-400'
                      : opponentPickers(g.game_date, g.home_team).length
                        ? 'border-amber-400 bg-amber-50/70 text-gray-800 ring-1 ring-amber-300 hover:border-brand'
                        : 'border-gray-200 bg-white text-gray-800 hover:border-brand'
                "
                :disabled="!isSelected(g.game_date, g.home_team) && (g.locked || isOpponentLocked(g, g.home_team))"
                @click="togglePick(g, g.home_team)"
              >
                <span class="font-bold">
                  {{ g.home_team }}
                  <span v-if="lockedSet.has(pickKey(g.game_date, g.home_team)) || isOpponentLocked(g, g.home_team)" class="text-[10px]">🔒</span>
                </span>
                <span class="text-[10px] text-gray-500">
                  主 · 本週{{ teamInfoMap.get(g.home_team)?.total_games ?? 0 }}場
                </span>
                <span
                  v-if="opponentPickers(g.game_date, g.home_team).length"
                  class="mt-0.5 max-w-full truncate rounded bg-amber-100 px-1 text-[9px] font-semibold text-amber-800"
                  :title="opponentPickers(g.game_date, g.home_team).join(', ')"
                >
                  👤 {{ opponentPickers(g.game_date, g.home_team).join(', ') }}
                </span>
              </button>
            </div>
          </div>
        </div>
      </div>
    </section>
  </div>
</template>
