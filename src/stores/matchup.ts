import { defineStore } from 'pinia'
import { computed, ref } from 'vue'
import { supabase } from '@/lib/supabase'
import { nowMs } from '@/lib/clock'
import { dateRange, nyToday } from '@/lib/dates'
import { errMsg } from '@/lib/errors'
import { SLOT_ORDER } from '@/lib/roster'
import { emptyLine, lineToCats, sumLines, type CatKey, type CatStats, type StatLine } from '@/lib/stats'
import type { Player } from '@/lib/types'
import { useLeagueStore } from './league'

interface TeamInfo {
  id: string
  name: string
  fgm: number
  fga: number
  ftm: number
  fta: number
}
export interface MatchupScores {
  matchup_id: string
  week_start: string
  week_end: string
  team_a: TeamInfo
  team_b: TeamInfo
  categories: { key: CatKey; team_a: number; team_b: number; winner: 'a' | 'b' | 'tie' }[]
  score: { team_a_wins: number; team_b_wins: number; ties: number; display: string }
}

export interface DetailRow {
  slot: string
  index: number
  player: Pick<Player, 'id' | 'full_name' | 'nba_team' | 'positions'>
  line: StatLine | null
}
export interface DetailDay {
  date: string
  rows: DetailRow[]
  total: StatLine
}

export interface WeekOption {
  id: string
  week_start: string
  week_end: string
}

export const useMatchupStore = defineStore('matchup', () => {
  const league = useLeagueStore()
  const weeks = ref<WeekOption[]>([])
  const selectedId = ref<string | null>(null)
  const scores = ref<MatchupScores | null>(null)
  const detail = ref<Record<string, DetailDay[]>>({})
  const addsByTeam = ref<Record<string, number>>({})
  const remainingByTeam = ref<Record<string, number>>({})
  const gamesByDate = ref<Record<string, number>>({})
  const nextGameUtc = ref<string | null>(null)
  const lastUpdated = ref<number | null>(null)
  const loading = ref(false)
  const error = ref(null as string | null)

  /** my team on the left */
  const view = computed(() => {
    const s = scores.value
    if (!s) return null
    const flip = s.team_b.id === league.team?.id
    const L = flip ? s.team_b : s.team_a
    const R = flip ? s.team_a : s.team_b
    const pick = (w: 'a' | 'b' | 'tie'): 'l' | 'r' | 'tie' =>
      w === 'tie' ? 'tie' : (w === 'a') !== flip ? 'l' : 'r'
    return {
      weekStart: s.week_start,
      weekEnd: s.week_end,
      left: L,
      right: R,
      leftWins: flip ? s.score.team_b_wins : s.score.team_a_wins,
      rightWins: flip ? s.score.team_a_wins : s.score.team_b_wins,
      ties: s.score.ties,
      cats: s.categories.map((c) => ({
        key: c.key,
        l: flip ? c.team_b : c.team_a,
        r: flip ? c.team_a : c.team_b,
        winner: pick(c.winner),
      })),
    }
  })

  async function load(matchupId?: string, silent = false) {
    const team = league.team
    if (!team) return
    if (!silent) loading.value = true
    error.value = null
    try {
      const today = nyToday()
      const { data: list, error: e0 } = await supabase
        .from('matchups')
        .select('id, week_start, week_end, team_a_id, team_b_id')
        .eq('league_id', team.league_id)
        .or(`team_a_id.eq.${team.id},team_b_id.eq.${team.id}`)
        .order('week_start')
      if (e0) throw e0
      let all = (list ?? []) as (WeekOption & { team_a_id: string; team_b_id: string })[]
      if (!all.length && league.league?.game_mode === 'salary_cap') {
        const { data: created } = await supabase.rpc('ensure_salary_cap_schedule', { p_league_id: team.league_id })
        if (created) {
          const { data: retry, error: eRetry } = await supabase
            .from('matchups')
            .select('id, week_start, week_end, team_a_id, team_b_id')
            .eq('league_id', team.league_id)
            .or(`team_a_id.eq.${team.id},team_b_id.eq.${team.id}`)
            .order('week_start')
          if (eRetry) throw eRetry
          all = (retry ?? []) as (WeekOption & { team_a_id: string; team_b_id: string })[]
        }
      }
      weeks.value = all.map(({ id, week_start, week_end }) => ({ id, week_start, week_end }))
      if (!all.length) {
        scores.value = null
        detail.value = {}
        return
      }
      const m =
        (matchupId && all.find((x) => x.id === matchupId)) ||
        all.find((x) => x.week_start <= today && x.week_end >= today) ||
        all[0]
      selectedId.value = m.id
      const { data: sc, error: e2 } = await supabase.rpc('get_weekly_matchup_scores', { p_matchup_id: m.id })
      if (e2) throw e2
      scores.value = sc as MatchupScores
      await Promise.all([
        loadDetail(m.week_start, m.week_end, [m.team_a_id, m.team_b_id]),
        loadWeeklyAdds(m.week_start, m.week_end, [m.team_a_id, m.team_b_id]),
        loadWeekGameCounts(m.week_start, m.week_end),
      ])
      await loadRemainingGames(m.week_start, m.week_end, [m.team_a_id, m.team_b_id])
      lastUpdated.value = Date.now()
    } catch (e) {
      error.value = errMsg(e)
    } finally {
      loading.value = false
    }
  }

  async function loadRemainingGames(ws: string, we: string, teamIds: string[]) {
    const today = nyToday()
    const out: Record<string, number> = {}
    for (const id of teamIds) out[id] = 0
    if (we < today) {
      remainingByTeam.value = out
      nextGameUtc.value = null
      return
    }
    const start = ws > today ? ws : today
    const { data, error: e } = await supabase
      .from('nba_games')
      .select('game_date, home_team, away_team, start_time_utc, status')
      .gte('game_date', start)
      .lte('game_date', we)
      .eq('status', 'scheduled')
    if (e) throw e

    const now = nowMs.value
    const teamsOnDay = new Map<string, Map<string, string>>() // date -> Map<nba_team, start_time_utc>
    for (const g of (data ?? []) as {
      game_date: string
      home_team: string
      away_team: string
      start_time_utc: string
    }[]) {
      if (Date.parse(g.start_time_utc) <= now) continue
      let map = teamsOnDay.get(g.game_date)
      if (!map) {
        map = new Map()
        teamsOnDay.set(g.game_date, map)
      }
      for (const abbr of [g.home_team, g.away_team]) {
        const prev = map.get(abbr)
        if (!prev || g.start_time_utc < prev) map.set(abbr, g.start_time_utc)
      }
    }

    let earliest: string | null = null
    for (const tid of teamIds) {
      for (const day of detail.value[tid] ?? []) {
        if (day.date < start) continue
        const map = teamsOnDay.get(day.date)
        if (!map) continue
        for (const r of day.rows) {
          const utc = r.player.nba_team ? map.get(r.player.nba_team) : undefined
          if (utc) {
            out[tid]++
            if (!earliest || utc < earliest) earliest = utc
          }
        }
      }
    }
    remainingByTeam.value = out
    nextGameUtc.value = earliest
  }

  async function loadWeekGameCounts(ws: string, we: string) {
    const { data, error: e } = await supabase
      .from('nba_games')
      .select('game_date')
      .gte('game_date', ws)
      .lte('game_date', we)
    if (e) throw e
    const map: Record<string, number> = {}
    for (const row of (data ?? []) as { game_date: string }[]) {
      map[row.game_date] = (map[row.game_date] ?? 0) + 1
    }
    gamesByDate.value = map
  }

  async function loadWeeklyAdds(ws: string, we: string, teamIds: string[]) {
    const { data, error: e } = await supabase
      .from('transactions')
      .select('team_id')
      .in('team_id', teamIds)
      .eq('type', 'add')
      .gte('game_date', ws)
      .lte('game_date', we)
    if (e) throw e
    const map: Record<string, number> = {}
    for (const id of teamIds) map[id] = 0
    for (const row of (data ?? []) as { team_id: string }[]) {
      map[row.team_id] = (map[row.team_id] ?? 0) + 1
    }
    addsByTeam.value = map
  }

  async function loadDetail(ws: string, we: string, teamIds: string[]) {
    const { data: dr, error: e1 } = await supabase
      .from('daily_rosters')
      .select('team_id, game_date, slot_position, slot_index, player:players(id, full_name, nba_team, positions)')
      .in('team_id', teamIds)
      .gte('game_date', ws)
      .lte('game_date', we)
      .not('slot_position', 'in', '(BN,IL)')
    if (e1) throw e1
    const rosterRows = dr as unknown as {
      team_id: string
      game_date: string
      slot_position: string
      slot_index: number
      player: DetailRow['player']
    }[]

    const ids = [...new Set(rosterRows.map((r) => r.player.id))]
    const lines = new Map<string, StatLine>() // `${player}|${date}`
    if (ids.length) {
      const { data: st, error: e2 } = await supabase
        .from('player_game_stats')
        .select('*, game:nba_games!inner(game_date)')
        .gte('game.game_date', ws)
        .lte('game.game_date', we)
        .in('player_id', ids)
      if (e2) throw e2
      for (const s of st as unknown as (StatLine & { player_id: string; game: { game_date: string } })[]) {
        lines.set(`${s.player_id}|${s.game.game_date}`, s)
      }
    }

    const out: Record<string, DetailDay[]> = {}
    for (const tid of teamIds) {
      out[tid] = dateRange(ws, we).map((d) => {
        const rs: DetailRow[] = rosterRows
          .filter((r) => r.team_id === tid && r.game_date === d)
          .sort(
            (a, b) =>
              SLOT_ORDER.indexOf(a.slot_position as (typeof SLOT_ORDER)[number]) -
                SLOT_ORDER.indexOf(b.slot_position as (typeof SLOT_ORDER)[number]) || a.slot_index - b.slot_index,
          )
          .map((r) => ({
            slot: r.slot_position,
            index: r.slot_index,
            player: r.player,
            line: lines.get(`${r.player.id}|${d}`) ?? null,
          }))
        return { date: d, rows: rs, total: sumLines(rs.map((x) => x.line ?? emptyLine())) }
      })
    }
    detail.value = out
  }

  const totalOf = (teamId: string): { line: StatLine; cats: CatStats } => {
    const line = sumLines((detail.value[teamId] ?? []).map((d) => d.total))
    return { line, cats: lineToCats(line) }
  }

  return {
    weeks, selectedId, scores, view, detail, addsByTeam, remainingByTeam, gamesByDate, nextGameUtc, lastUpdated,
    loading, error, load, totalOf, now: nowMs,
  }
})
