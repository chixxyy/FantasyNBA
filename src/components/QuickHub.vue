<script setup lang="ts">
import { computed, onMounted, onUnmounted, ref, watch } from 'vue'
import { useRouter } from 'vue-router'
import { fmtTime, nyToday } from '@/lib/dates'
import { openPlayerCard, type CardPlayer } from '@/lib/playerCard'
import { CATS, fmtStat } from '@/lib/stats'
import { supabase } from '@/lib/supabase'
import type { Game, Player } from '@/lib/types'
import { useAuthStore } from '@/stores/auth'
import { useLeagueStore } from '@/stores/league'

interface MatchupSummary {
  week_start: string
  week_end: string
  left_name: string
  right_name: string
  left_wins: number
  right_wins: number
  ties: number
  cats: { key: string; l: number; r: number; winner: 'l' | 'r' | 'tie' }[]
}

interface GameWithScore extends Game {
  home_score: number
  away_score: number
}

interface TodoItem {
  level: 'warn' | 'info'
  leagueName: string
  modeLabel: string
  teamId: string
  text: string
  to: string
  settleKey?: string
}

function modeTag(mode?: string) {
  if (mode === 'salary_cap') return '薪資'
  if (mode === 'sprint') return '快閃'
  if (mode === 'pickem') return '勝場'
  return '經典'
}

const auth = useAuthStore()
const lg = useLeagueStore()
const router = useRouter()

const open = ref(false)
const tab = ref<'overview' | 'games' | 'injuries'>('overview')
const loading = ref(false)
let lastFetchedAt = 0
let lastFetchedKey = ''

const POS_KEY = 'fantasy_quickhub_pos_v1'
const SEEN_KEY_PREFIX = 'fantasy_quickhub_seen_v1:'
const SETTLE_SEEN_KEY_PREFIX = 'fantasy_quickhub_settled_v1:'
const BTN = 48
const EDGE = 12
const dragging = ref(false)
const pos = ref({ x: 0, y: 0 })
let dragStart = { px: 0, py: 0, bx: 0, by: 0, moved: false }

function clampY(y: number) {
  const minY = 56
  const bottomSafe = window.innerWidth < 640 ? 68 : 16
  const maxY = Math.max(minY, window.innerHeight - BTN - bottomSafe)
  return Math.min(Math.max(y, minY), maxY)
}

function clampX(x: number) {
  return Math.min(Math.max(x, EDGE), Math.max(EDGE, window.innerWidth - BTN - EDGE))
}

function loadSavedPos() {
  let side: 'left' | 'right' = 'right'
  let y = window.innerHeight - BTN - (window.innerWidth < 640 ? 68 : 20)
  try {
    const raw = localStorage.getItem(POS_KEY)
    if (raw) {
      const parsed = JSON.parse(raw) as { side?: 'left' | 'right'; yRatio?: number }
      if (parsed.side === 'left' || parsed.side === 'right') side = parsed.side
      if (typeof parsed.yRatio === 'number') y = parsed.yRatio * window.innerHeight
    }
  } catch {
    // ignore storage errors
  }
  pos.value = {
    x: side === 'left' ? EDGE : Math.max(EDGE, window.innerWidth - BTN - EDGE),
    y: clampY(y),
  }
}

function savePos(side: 'left' | 'right', y: number) {
  try {
    localStorage.setItem(POS_KEY, JSON.stringify({ side, yRatio: y / Math.max(1, window.innerHeight) }))
  } catch {
    // ignore storage errors
  }
}

function onPointerDown(e: PointerEvent) {
  if (e.button !== 0 && e.pointerType === 'mouse') return
  dragging.value = true
  dragStart = { px: e.clientX, py: e.clientY, bx: pos.value.x, by: pos.value.y, moved: false }
  ;(e.currentTarget as HTMLElement).setPointerCapture(e.pointerId)
}

function onPointerMove(e: PointerEvent) {
  if (!dragging.value) return
  const dx = e.clientX - dragStart.px
  const dy = e.clientY - dragStart.py
  if (!dragStart.moved && Math.hypot(dx, dy) > 6) {
    dragStart.moved = true
    open.value = false
  }
  if (dragStart.moved) {
    pos.value = { x: clampX(dragStart.bx + dx), y: clampY(dragStart.by + dy) }
  }
}

function onPointerUp(e: PointerEvent) {
  if (!dragging.value) return
  dragging.value = false
  try {
    ;(e.currentTarget as HTMLElement).releasePointerCapture(e.pointerId)
  } catch {
    // ignore
  }
  if (!dragStart.moved) {
    toggleOpen()
    return
  }
  // Snap to nearest horizontal screen edge like iPhone AssistiveTouch
  const centerX = pos.value.x + BTN / 2
  const side: 'left' | 'right' = centerX < window.innerWidth / 2 ? 'left' : 'right'
  const snappedX = side === 'left' ? EDGE : Math.max(EDGE, window.innerWidth - BTN - EDGE)
  const clampedY = clampY(pos.value.y)
  pos.value = { x: snappedX, y: clampedY }
  savePos(side, clampedY)
}

const panelStyle = computed(() => {
  const isRight = pos.value.x + BTN / 2 >= window.innerWidth / 2
  const isBottom = pos.value.y + BTN / 2 >= window.innerHeight / 2
  const style: Record<string, string> = {}
  if (isRight) style.right = `${EDGE}px`
  else style.left = `${EDGE}px`
  if (isBottom) style.bottom = `${Math.max(12, window.innerHeight - pos.value.y + 10)}px`
  else style.top = `${pos.value.y + BTN + 10}px`
  return style
})

const todayGames = ref<GameWithScore[]>([])
const injuries = ref<CardPlayer[]>([])
const todos = ref<TodoItem[]>([])
const matchup = ref<MatchupSummary | null>(null)
const pickemSummary = ref<{ rank: number; weekW: number; weekL: number; totalW: number; totalL: number; remaining: number } | null>(null)

const visible = computed(() => !!auth.user && !!lg.league && !!lg.team)
const warnCount = computed(() => todos.value.filter((t) => t.level === 'warn').length)
const todoSig = computed(() => todos.value.map((t) => `${t.teamId}:${t.level}:${t.text}`).join('|'))
const seenSig = ref('')
const settledSeen = ref<Set<string>>(new Set())

function loadSeenSig() {
  const uid = auth.user?.id
  if (!uid) {
    seenSig.value = ''
    settledSeen.value = new Set()
    return
  }
  try {
    seenSig.value = localStorage.getItem(SEEN_KEY_PREFIX + uid) ?? ''
    const rawSettled = localStorage.getItem(SETTLE_SEEN_KEY_PREFIX + uid)
    settledSeen.value = new Set(rawSettled ? (JSON.parse(rawSettled) as string[]) : [])
  } catch {
    seenSig.value = ''
    settledSeen.value = new Set()
  }
}

function markSeen() {
  seenSig.value = todoSig.value
  const uid = auth.user?.id
  if (!uid) return
  const newSettled = todos.value.map((t) => t.settleKey).filter((k): k is string => !!k)
  if (newSettled.length) {
    const next = new Set(settledSeen.value)
    newSettled.forEach((k) => next.add(k))
    settledSeen.value = next
    try {
      localStorage.setItem(SETTLE_SEEN_KEY_PREFIX + uid, JSON.stringify([...next]))
    } catch {
      // ignore storage errors
    }
  }
  try {
    localStorage.setItem(SEEN_KEY_PREFIX + uid, seenSig.value)
  } catch {
    // ignore storage errors
  }
}

const hasUnread = computed(() => todos.value.length > 0 && todoSig.value !== seenSig.value)

async function refreshSummary(force = false) {
  const team = lg.team
  const league = lg.league
  if (!team || !league || loading.value) return

  const key = `${league.id}|${team.id}`
  const elapsed = Date.now() - lastFetchedAt
  if (key === lastFetchedKey && elapsed < (force ? 5_000 : 30_000)) return

  loading.value = true
  try {
    const today = nyToday()
    const nextTodos: TodoItem[] = []
    matchup.value = null
    pickemSummary.value = null

    // 1. Today's NBA games (+ live/final pts if any)
    const { data: gRows } = await supabase
      .from('nba_games')
      .select('*')
      .eq('game_date', today)
      .neq('status', 'postponed')
      .order('start_time_utc')
    const games = (gRows ?? []) as Game[]

    if (games.some((g) => g.status === 'live' || g.status === 'final')) {
      const gIds = games.filter((g) => g.status === 'live' || g.status === 'final').map((g) => g.id)
      const { data: statRows } = await supabase
        .from('player_game_stats')
        .select('game_id, pts, player:players(nba_team)')
        .in('game_id', gIds)
      const scoreMap = new Map<string, number>()
      for (const s of (statRows ?? []) as unknown as { game_id: string; pts: number; player: { nba_team: string | null } | null }[]) {
        const abbr = s.player?.nba_team
        if (!abbr) continue
        const k = `${s.game_id}|${abbr}`
        scoreMap.set(k, (scoreMap.get(k) ?? 0) + (s.pts ?? 0))
      }
      todayGames.value = games.map((g) => ({
        ...g,
        home_score: scoreMap.get(`${g.id}|${g.home_team}`) ?? 0,
        away_score: scoreMap.get(`${g.id}|${g.away_team}`) ?? 0,
      }))
    } else {
      todayGames.value = games.map((g) => ({ ...g, home_score: 0, away_score: 0 }))
    }

    const playingTeams = new Set<string>()
    for (const g of games) {
      playingTeams.add(g.home_team)
      playingTeams.add(g.away_team)
    }

    // 2. Cross-league todos for all entries (including one-time settlement notice)
    const entryTodosList = await Promise.all(
      lg.entries.map(async (entry): Promise<TodoItem[]> => {
        const l = entry.league
        const tm = entry.team
        const list: TodoItem[] = []
        const base = { leagueName: l.name, modeLabel: modeTag(l.game_mode), teamId: tm.id }
        const isSettled = l.is_archived || (l.draft_status === 'completed' && l.season_end < today)

        if (isSettled) {
          const settleKey = `${l.id}:${l.is_archived ? 'archived' : 'ended'}`
          if (!settledSeen.value.has(settleKey)) {
            list.push({
              ...base,
              level: 'info',
              settleKey,
              text: l.is_archived
                ? '🏁 賽季已結算封存，點此查看最終戰績'
                : '🏁 賽季已結束，前往查看最終戰績',
              to: l.game_mode === 'pickem' ? '/pickem' : l.game_mode === 'salary_cap' ? '/standings' : '/standings',
            })
          }
          // Still populate pickem summary if currently viewing this archived/ended league
          if (l.game_mode === 'pickem' && l.id === league.id) {
            const { data: pb } = await supabase.rpc('get_pickem_board', { p_league_id: l.id })
            const st =
              (pb as {
                standings?: { team_id: string; week_wins: number; week_losses?: number; total_wins: number; total_losses?: number; picks?: unknown[] }[]
              } | null)?.standings ?? []
            const idx = st.findIndex((x) => x.team_id === tm.id)
            const mine = idx >= 0 ? st[idx] : null
            if (mine) {
              pickemSummary.value = {
                rank: idx + 1,
                weekW: mine.week_wins ?? 0,
                weekL: mine.week_losses ?? 0,
                totalW: mine.total_wins ?? 0,
                totalL: mine.total_losses ?? 0,
                remaining: 0,
              }
            }
          }
          return list
        }

        if (l.game_mode === 'pickem') {
          const { data: pb } = await supabase.rpc('get_pickem_board', { p_league_id: l.id })
          const st =
            (pb as {
              standings?: { team_id: string; week_wins: number; week_losses?: number; total_wins: number; total_losses?: number; picks?: unknown[] }[]
            } | null)?.standings ?? []
          const idx = st.findIndex((x) => x.team_id === tm.id)
          const mine = idx >= 0 ? st[idx] : null
          const limit = l.weekly_transaction_limit ?? 4
          const rem = Math.max(0, limit - (mine?.picks?.length ?? 0))
          if (l.id === league.id && mine) {
            pickemSummary.value = {
              rank: idx + 1,
              weekW: mine.week_wins ?? 0,
              weekL: mine.week_losses ?? 0,
              totalW: mine.total_wins ?? 0,
              totalL: mine.total_losses ?? 0,
              remaining: rem,
            }
          }
          if (rem > 0) {
            list.push({ ...base, level: 'info', text: `還有 ${rem} 場勝場預測額度`, to: '/pickem' })
          }
          return list
        }

        if (l.game_mode === 'salary_cap') {
          const { data: sc } = await supabase.rpc('get_my_salary_cap_status', { p_team_id: tm.id })
          const cap = sc as { total_salary: number; salary_cap: number; over_cap: boolean; over_tier: boolean; players?: Record<string, unknown> } | null
          if (cap) {
            const filled = Object.keys(cap.players ?? {}).length
            if (cap.over_cap || cap.over_tier) {
              list.push({
                ...base,
                level: 'warn',
                text: cap.over_cap
                  ? `薪資超支（$${cap.total_salary}/$${cap.salary_cap}），請降薪`
                  : 'S/A 級球員超限，請調整',
                to: '/salary-cap',
              })
            } else if (filled < 6) {
              list.push({
                ...base,
                level: 'info',
                text: `陣容尚缺 ${6 - filled} 人（剩 $${Math.max(0, cap.salary_cap - cap.total_salary)}）`,
                to: '/salary-cap',
              })
            }
          }
          return list
        }

        // Standard / Sprint
        if (l.draft_status !== 'completed') {
          list.push({ ...base, level: 'info', text: '尚未完成選秀', to: '/draft' })
          return list
        }

        const [, drRes, trRes] = await Promise.all([
          supabase.rpc('materialize_my_roster', { p_team_id: tm.id, p_date: today }),
          supabase
            .from('daily_rosters')
            .select('slot_position, player:players(id, full_name, nba_team, status)')
            .eq('team_id', tm.id)
            .eq('game_date', today),
          supabase
            .from('trades')
            .select('id', { count: 'exact', head: true })
            .eq('receiver_team_id', tm.id)
            .eq('status', 'pending'),
        ])
        const roster = (drRes.data ?? []) as unknown as {
          slot_position: string
          player: Pick<Player, 'id' | 'full_name' | 'nba_team' | 'status'>
        }[]
        const injStarters = roster.filter(
          (r) => r.slot_position !== 'BN' && r.slot_position !== 'IL' && (r.player.status === 'OUT' || r.player.status === 'INJ'),
        )
        if (injStarters.length) {
          list.push({
            ...base,
            level: 'warn',
            text: `先發有 ${injStarters.length} 名傷兵（${injStarters.map((x) => x.player.full_name).join('、')}）`,
            to: '/team',
          })
        }
        const benchPlaying = roster.filter(
          (r) =>
            r.slot_position === 'BN' &&
            r.player.nba_team &&
            playingTeams.has(r.player.nba_team) &&
            r.player.status !== 'OUT' &&
            r.player.status !== 'INJ',
        )
        if (benchPlaying.length) {
          list.push({
            ...base,
            level: 'info',
            text: `板凳有 ${benchPlaying.length} 人今日有比賽`,
            to: '/team',
          })
        }
        if ((trRes.count ?? 0) > 0) {
          list.push({ ...base, level: 'warn', text: `有 ${trRes.count} 筆待回應交易提案`, to: '/trade' })
        }
        return list
      }),
    )
    nextTodos.push(...entryTodosList.flat())

    // Current league weekly matchup quick score (unchanged)
    if (league.game_mode !== 'pickem' && league.draft_status === 'completed') {
      const { data: ms } = await supabase
        .from('matchups')
        .select('id, week_start, week_end')
        .eq('league_id', league.id)
        .or(`team_a_id.eq.${team.id},team_b_id.eq.${team.id}`)
        .order('week_start')
      const list = (ms ?? []) as { id: string; week_start: string; week_end: string }[]
      const cur = list.find((m) => m.week_start <= today && m.week_end >= today) ?? list[list.length - 1]
      if (cur) {
        const { data: sc } = await supabase.rpc('get_weekly_matchup_scores', { p_matchup_id: cur.id })
        const s = sc as {
          week_start: string
          week_end: string
          team_a: { id: string; name: string }
          team_b: { id: string; name: string }
          score: { team_a_wins: number; team_b_wins: number; ties: number }
          categories: { key: string; team_a: number; team_b: number; winner: 'a' | 'b' | 'tie' }[]
        } | null
        if (s) {
          const flip = s.team_b.id === team.id
          matchup.value = {
            week_start: s.week_start,
            week_end: s.week_end,
            left_name: flip ? s.team_b.name : s.team_a.name,
            right_name: flip ? s.team_a.name : s.team_b.name,
            left_wins: flip ? s.score.team_b_wins : s.score.team_a_wins,
            right_wins: flip ? s.score.team_a_wins : s.score.team_b_wins,
            ties: s.score.ties,
            cats: s.categories.map((c) => ({
              key: c.key,
              l: flip ? c.team_b : c.team_a,
              r: flip ? c.team_a : c.team_b,
              winner: c.winner === 'tie' ? 'tie' : (c.winner === 'a') !== flip ? 'l' : 'r',
            })),
          }
        }
      }
    }

    todos.value = nextTodos

    // 3. Injuries list (prioritize teams playing today)
    const { data: injRows } = await supabase
      .from('players')
      .select('id, full_name, nba_team, positions, status')
      .in('status', ['OUT', 'INJ', 'DTD'])
      .order('full_name')
      .limit(80)
    const rawInj = (injRows ?? []) as CardPlayer[]
    rawInj.sort((a, b) => {
      const ap = a.nba_team && playingTeams.has(a.nba_team) ? 0 : 1
      const bp = b.nba_team && playingTeams.has(b.nba_team) ? 0 : 1
      return ap - bp
    })
    injuries.value = rawInj
    lastFetchedAt = Date.now()
    lastFetchedKey = key
    if (open.value) markSeen()
  } catch {
    // non-fatal widget refresh
  } finally {
    loading.value = false
  }
}

function toggleOpen() {
  open.value = !open.value
  if (open.value) {
    markSeen()
    refreshSummary()
  }
}

function go(path: string, teamId?: string) {
  open.value = false
  if (teamId && teamId !== lg.team?.id) {
    lg.selectTeam(teamId)
    if (router.currentRoute.value.path === path) {
      window.location.assign(path)
      return
    }
  }
  router.push(path)
}

function onKey(e: KeyboardEvent) {
  if (e.key === 'Escape' && open.value) open.value = false
}

watch(
  () => [lg.league?.id, lg.team?.id] as const,
  ([lid, tid]) => {
    loadSeenSig()
    if (lid && tid) refreshSummary()
  },
  { immediate: true },
)

watch(
  () => lg.pendingTradesCount,
  () => {
    if (lg.league?.id && lg.team?.id) refreshSummary(true)
  },
)

onMounted(() => {
  loadSavedPos()
  window.addEventListener('keydown', onKey)
  window.addEventListener('resize', loadSavedPos)
})
onUnmounted(() => {
  window.removeEventListener('keydown', onKey)
  window.removeEventListener('resize', loadSavedPos)
})
</script>

<template>
  <div v-if="visible">
    <!-- 展開後的快捷浮窗（依球體位置自動靠左/右、上/下展開） -->
    <div
      v-if="open"
      :style="panelStyle"
      class="fixed z-40 flex max-h-[68dvh] w-[calc(100vw-1.5rem)] max-w-sm flex-col overflow-hidden rounded-xl border border-gray-300 bg-white shadow-2xl"
    >
      <div class="flex items-center justify-between border-b border-gray-200 bg-nav px-3 py-2 text-white">
        <div class="flex items-center gap-1.5 text-xs font-bold">
          <svg class="h-4 w-4 text-[#b388ff]" viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="2">
            <circle cx="12" cy="12" r="9.5" />
            <path d="M2.5 12h19M12 2.5v19M5.2 5.2c3.2 3.4 3.2 10.2 0 13.6M18.8 5.2c-3.2 3.4-3.2 10.2 0 13.6" />
          </svg>
          <span>快捷看板</span>
          <span class="rounded bg-white/15 px-1.5 py-0.5 text-[10px] font-normal text-gray-200">
            {{ lg.team?.name }}
          </span>
        </div>
        <div class="flex items-center gap-2">
          <button
            type="button"
            class="text-[11px] text-gray-300 hover:text-white"
            :disabled="loading"
            @click="refreshSummary(true)"
          >
            {{ loading ? '更新中...' : '↻' }}
          </button>
          <button type="button" class="text-xs text-gray-300 hover:text-white" @click="open = false">✕</button>
        </div>
      </div>

      <!-- 3 個切換頁籤 -->
      <div class="grid grid-cols-3 border-b border-gray-200 bg-gray-50 text-[11px] font-semibold">
        <button
          type="button"
          class="py-2 transition"
          :class="tab === 'overview' ? 'border-b-2 border-brand bg-white text-brand' : 'text-gray-600 hover:bg-gray-100'"
          @click="tab = 'overview'"
        >
          提醒
          <span v-if="todos.length" class="ml-0.5 rounded-full bg-red-500 px-1 text-[9px] text-white">{{ todos.length }}</span>
        </button>
        <button
          type="button"
          class="py-2 transition"
          :class="tab === 'games' ? 'border-b-2 border-brand bg-white text-brand' : 'text-gray-600 hover:bg-gray-100'"
          @click="tab = 'games'"
        >
          今日賽程 ({{ todayGames.length }})
        </button>
        <button
          type="button"
          class="py-2 transition"
          :class="tab === 'injuries' ? 'border-b-2 border-brand bg-white text-brand' : 'text-gray-600 hover:bg-gray-100'"
          @click="tab = 'injuries'"
        >
          傷兵速報 ({{ injuries.length }})
        </button>
      </div>

      <!-- 內容區 -->
      <div class="flex-1 overflow-y-auto p-3 text-xs">
        <!-- Tab 1: 今日待辦 & 本週比分 -->
        <div v-if="tab === 'overview'" class="space-y-3">
          <div class="space-y-1.5">
            <div class="text-[11px] font-bold text-gray-500">今日待辦</div>
            <div v-if="!todos.length" class="rounded border border-emerald-200 bg-emerald-50 px-2.5 py-2 text-emerald-800">
              ✓ 所有聯盟目前都沒有急迫待辦！
            </div>
            <button
              v-for="(t, i) in todos"
              :key="i"
              type="button"
              class="flex w-full items-center justify-between gap-2 rounded border px-2.5 py-1.5 text-left transition hover:brightness-95"
              :class="
                t.level === 'warn'
                  ? 'border-red-300 bg-red-50 text-red-800'
                  : 'border-amber-300 bg-amber-50 text-amber-900'
              "
              @click="go(t.to, t.teamId)"
            >
              <div class="min-w-0">
                <div class="text-[10px] font-bold opacity-80">
                  {{ t.level === 'warn' ? '⚠️' : '💡' }} [{{ t.modeLabel }}] {{ t.leagueName }}
                </div>
                <div class="truncate font-medium">{{ t.text }}</div>
              </div>
              <span class="shrink-0 font-bold">前往 ›</span>
            </button>
          </div>

          <!-- 勝場預測戰績速覽 -->
          <div v-if="pickemSummary" class="space-y-1.5 rounded border border-gray-200 bg-gray-50 p-2.5">
            <div class="flex items-center justify-between">
              <span class="font-bold text-gray-700">勝場預測戰績</span>
              <span class="rounded bg-purple-100 px-1.5 py-0.5 text-[10px] font-bold text-brand">第 {{ pickemSummary.rank }} 名</span>
            </div>
            <div class="grid grid-cols-3 gap-2 text-center tabular-nums">
              <div class="rounded bg-white p-1.5 border border-gray-200">
                <div class="text-[10px] text-gray-500">本週 W-L</div>
                <div class="font-bold">{{ pickemSummary.weekW }}-{{ pickemSummary.weekL }}</div>
              </div>
              <div class="rounded bg-white p-1.5 border border-gray-200">
                <div class="text-[10px] text-gray-500">整季 W-L</div>
                <div class="font-bold text-brand">{{ pickemSummary.totalW }}-{{ pickemSummary.totalL }}</div>
              </div>
              <div class="rounded bg-white p-1.5 border border-gray-200">
                <div class="text-[10px] text-gray-500">本週剩餘</div>
                <div class="font-bold text-emerald-700">{{ pickemSummary.remaining }} 場</div>
              </div>
            </div>
          </div>

          <!-- 九項對戰即時比分 -->
          <div v-else-if="matchup" class="space-y-2 rounded border border-gray-200 bg-gray-50 p-2.5">
            <div class="flex items-center justify-between">
              <span class="font-bold text-gray-700">本週即時比分</span>
              <button type="button" class="text-[11px] font-semibold text-brand hover:underline" @click="go('/matchup')">
                完整對戰 ›
              </button>
            </div>
            <div class="flex items-center justify-between rounded bg-white px-2.5 py-1.5 border border-gray-200">
              <span class="max-w-[100px] truncate font-semibold text-gray-900">{{ matchup.left_name }}</span>
              <span class="text-sm font-extrabold tabular-nums text-brand">
                {{ matchup.left_wins }} - {{ matchup.right_wins }} - {{ matchup.ties }}
              </span>
              <span class="max-w-[100px] truncate text-right text-gray-600">{{ matchup.right_name }}</span>
            </div>
            <div class="grid grid-cols-3 gap-1 text-[10px] tabular-nums">
              <div
                v-for="c in matchup.cats"
                :key="c.key"
                class="flex items-center justify-between rounded border px-1.5 py-0.5"
                :class="
                  c.winner === 'l'
                    ? 'border-emerald-200 bg-emerald-50 text-emerald-800'
                    : c.winner === 'r'
                      ? 'border-red-200 bg-red-50 text-red-700'
                      : 'border-gray-200 bg-white text-gray-600'
                "
              >
                <span class="font-bold">{{ CATS.find((x) => x.key === c.key)?.label ?? c.key }}</span>
                <span>{{ fmtStat(c.key as never, c.l, 'total') }}:{{ fmtStat(c.key as never, c.r, 'total') }}</span>
              </div>
            </div>
          </div>
        </div>

        <!-- Tab 2: 今日 NBA 賽程 -->
        <div v-else-if="tab === 'games'" class="space-y-1.5">
          <div v-if="!todayGames.length" class="py-6 text-center text-gray-400">今日無 NBA 賽程。</div>
          <div
            v-for="g in todayGames"
            :key="g.id"
            class="flex items-center justify-between rounded border border-gray-200 bg-gray-50/70 px-2.5 py-1.5 tabular-nums"
          >
            <div class="flex items-center gap-1.5 font-bold text-gray-800">
              <span>{{ g.away_team }}</span>
              <span class="text-gray-400">@</span>
              <span>{{ g.home_team }}</span>
            </div>
            <div class="text-right text-[11px]">
              <template v-if="g.status === 'live' || g.status === 'final'">
                <span class="font-bold text-gray-900">{{ g.away_score }} - {{ g.home_score }}</span>
                <span
                  class="ml-1.5 rounded px-1 py-0.5 text-[9px] font-semibold"
                  :class="g.status === 'live' ? 'bg-red-100 text-red-700' : 'bg-gray-200 text-gray-700'"
                >
                  {{ g.status === 'live' ? '進行中' : '終場' }}
                </span>
              </template>
              <span v-else class="text-gray-500">{{ fmtTime(g.start_time_utc) }}</span>
            </div>
          </div>
        </div>

        <!-- Tab 3: 傷兵速報（可視約 10 位，滑動瀏覽） -->
        <div v-else class="max-h-[340px] space-y-1 overflow-y-auto pr-0.5">
          <div v-if="!injuries.length" class="py-6 text-center text-gray-400">目前無傷兵更新。</div>
          <button
            v-for="p in injuries"
            :key="p.id"
            type="button"
            class="flex w-full items-center justify-between rounded border border-gray-100 px-2 py-1.5 text-left hover:bg-gray-50"
            @click="openPlayerCard(p)"
          >
            <div class="min-w-0">
              <span class="font-semibold text-[#4b00a5]">{{ p.full_name }}</span>
              <span class="ml-1.5 text-[10px] text-gray-500">{{ p.nba_team ?? 'FA' }} · {{ p.positions.join(',') }}</span>
            </div>
            <span
              class="shrink-0 rounded px-1.5 py-0.5 text-[10px] font-bold text-white"
              :class="p.status === 'DTD' ? 'bg-amber-500' : 'bg-red-600'"
            >
              {{ p.status }}
            </span>
          </button>
        </div>
      </div>
    </div>

    <!-- 可自由拖曳並貼邊吸附的懸浮球（類似 iPhone 小白點） -->
    <button
      type="button"
      :style="{ left: `${pos.x}px`, top: `${pos.y}px` }"
      class="fixed z-40 flex h-12 w-12 touch-none select-none items-center justify-center rounded-full bg-gradient-to-br from-[#6d28d9] via-brand to-[#3b0764] text-white hover:scale-105 active:scale-95"
      :class="dragging ? 'cursor-grabbing scale-105' : 'cursor-grab transition-all duration-200'"
      :aria-label="open ? '關閉快捷看板' : '開啟快捷看板'"
      @pointerdown="onPointerDown"
      @pointermove="onPointerMove"
      @pointerup="onPointerUp"
      @pointercancel="onPointerUp"
    >
      <svg
        v-if="!open"
        class="h-6 w-6"
        viewBox="0 0 24 24"
        fill="none"
        stroke="currentColor"
        stroke-width="1.9"
        stroke-linecap="round"
        stroke-linejoin="round"
      >
        <circle cx="12" cy="12" r="9.5" />
        <path d="M2.5 12h19M12 2.5v19" />
        <path d="M5.3 5.3c3.3 3.5 3.3 9.9 0 13.4M18.7 5.3c-3.3 3.5-3.3 9.9 0 13.4" />
      </svg>
      <svg
        v-else
        class="h-5 w-5"
        viewBox="0 0 24 24"
        fill="none"
        stroke="currentColor"
        stroke-width="2.4"
        stroke-linecap="round"
      >
        <path d="M6 6l12 12M18 6L6 18" />
      </svg>
      <span
        v-if="!open && hasUnread"
        class="absolute -right-0.5 -top-0.5 flex h-4.5 min-w-4.5 items-center justify-center rounded-full px-1 text-[10px] font-bold text-white"
        :class="warnCount > 0 ? 'bg-red-600' : 'bg-amber-500'"
      >
        {{ todos.length }}
      </span>
    </button>
  </div>
</template>
