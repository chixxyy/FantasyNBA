<script setup lang="ts">
import { computed, onMounted, ref } from 'vue'
import { addDays, fmtDay, mondayOf, nyToday } from '@/lib/dates'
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

interface PlayerPick {
  nba_team: string
  pick_date: string
  wins: number
  locked: boolean
}

interface PickemStanding {
  team_id: string
  team_name: string
  week_wins: number
  total_wins: number
  picks: PlayerPick[]
}

const lg = useLeagueStore()

const curWeekStart = mondayOf(nyToday())
const weekStart = ref(curWeekStart)
const nbaTeams = ref<NbaTeamSched[]>([])
const standings = ref<PickemStanding[]>([])
const mySelected = ref<string[]>([])
const loading = ref(false)
const saving = ref(false)
const error = ref('')
const notice = ref('')

const limit = computed(() => lg.league?.weekly_transaction_limit ?? 2)
const isPastWeek = computed(() => weekStart.value < curWeekStart)
const canEdit = computed(() => !isPastWeek.value && !lg.league?.is_archived)

const myRow = computed(() => standings.value.find((s) => s.team_id === lg.team?.id))
const lockedSet = computed(() => new Set((myRow.value?.picks ?? []).filter((p) => p.locked).map((p) => p.nba_team)))
const weekEnd = computed(() => addDays(weekStart.value, 6))

const minWeekStart = computed(() =>
  lg.league?.season_start ? mondayOf(lg.league.season_start) : curWeekStart,
)
const maxWeekStart = computed(() =>
  lg.league?.season_end ? mondayOf(lg.league.season_end) : curWeekStart,
)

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
      standings: PickemStanding[]
    }
    nbaTeams.value = res.nba_teams ?? []
    standings.value = res.standings ?? []
    const mine = standings.value.find((s) => s.team_id === lg.team?.id)
    mySelected.value = (mine?.picks ?? []).map((p) => p.nba_team)
  } catch (e) {
    error.value = errMsg(e)
  } finally {
    loading.value = false
  }
}

onMounted(loadBoard)

function shiftWeek(delta: number) {
  const next = addDays(weekStart.value, delta * 7)
  if (next < minWeekStart.value || next > maxWeekStart.value) return
  weekStart.value = next
  notice.value = ''
  loadBoard()
}

function toggleTeam(t: NbaTeamSched) {
  if (!canEdit.value) return
  error.value = ''
  notice.value = ''
  if (mySelected.value.includes(t.abbr)) {
    if (lockedSet.value.has(t.abbr)) {
      error.value = `${t.abbr} 本週比賽已開打，無法移除。`
      return
    }
    mySelected.value = mySelected.value.filter((x) => x !== t.abbr)
    return
  }
  if (t.locked_today) {
    error.value = `${t.abbr} 今日比賽已開打，無法新選。`
    return
  }
  if (mySelected.value.length >= limit.value) {
    error.value = `每週最多只能預測 ${limit.value} 支球隊，請先移除一隊。`
    return
  }
  mySelected.value = [...mySelected.value, t.abbr]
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
      p_nba_teams: mySelected.value,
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
        <h1 class="text-lg font-bold">勝場預測</h1>
        <p class="text-xs text-gray-500">
          每週挑最多 {{ limit }} 支看好的 NBA 球隊（可撞隊），自選定日起該隊每贏 1 場即得 1 勝場，一路累計至季後賽！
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
      <table class="tbl min-w-[460px]">
        <thead>
          <tr>
            <th class="w-12 text-center">名次</th>
            <th class="text-left">玩家隊伍</th>
            <th class="text-left">本週預測球隊</th>
            <th class="text-right">本週勝場</th>
            <th class="text-right">總勝場</th>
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
                  :key="pk.nba_team"
                  class="inline-flex items-center gap-1 rounded bg-gray-100 px-2 py-0.5 text-[11px] font-semibold text-gray-800"
                >
                  {{ pk.nba_team }}
                  <span class="text-brand">{{ pk.wins }}W</span>
                  <span v-if="pk.locked" title="已開打鎖定">🔒</span>
                </span>
              </div>
              <span v-else class="text-xs text-gray-400">尚未選擇</span>
            </td>
            <td class="stat font-semibold">{{ s.week_wins }}</td>
            <td class="stat font-bold text-brand">{{ s.total_wins }}</td>
          </tr>
        </tbody>
      </table>
    </section>

    <!-- 本週我的選擇 + NBA 球隊清單 -->
    <section v-if="canEdit" class="space-y-2 rounded border border-gray-300 bg-white p-3">
      <div class="flex flex-wrap items-center justify-between gap-2">
        <span class="text-xs font-bold text-gray-800">
          本週選擇（{{ mySelected.length }} / {{ limit }} 隊）：
          <span v-if="!mySelected.length" class="font-normal text-gray-400">請從下方點選看好的球隊</span>
          <span v-else class="ml-1 inline-flex gap-1">
            <span
              v-for="abbr in mySelected"
              :key="abbr"
              class="rounded bg-brand px-2 py-0.5 text-[11px] font-bold text-white"
            >
              {{ abbr }}
            </span>
          </span>
        </span>
      </div>

      <div class="grid grid-cols-3 gap-1.5 sm:grid-cols-5 md:grid-cols-6">
        <button
          v-for="t in nbaTeams"
          :key="t.abbr"
          type="button"
          class="flex flex-col items-center rounded border px-2 py-1.5 text-center text-xs transition"
          :class="
            mySelected.includes(t.abbr)
              ? 'border-brand bg-purple-50 text-brand ring-1 ring-brand'
              : t.locked_today
                ? 'border-gray-200 bg-gray-50 text-gray-400'
                : 'border-gray-200 bg-white text-gray-800 hover:border-brand'
          "
          @click="toggleTeam(t)"
        >
          <span class="font-bold">
            {{ t.abbr }}
            <span v-if="lockedSet.has(t.abbr)" class="text-[10px]">🔒</span>
          </span>
          <span class="mt-0.5 text-[10px] text-gray-500">
            本週 {{ t.total_games }} 場 · 剩 {{ t.upcoming_games }}
          </span>
          <span v-if="t.wins" class="text-[10px] font-semibold text-emerald-700">已贏 {{ t.wins }} 場</span>
        </button>
      </div>
    </section>
  </div>
</template>
