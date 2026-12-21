import { ref } from 'vue'
import { addDays, nyToday } from './dates'
import { supabase } from './supabase'
import type { Player } from './types'

export type CardPlayer = Pick<Player, 'id' | 'full_name' | 'nba_team' | 'positions'> & {
  status?: Player['status']
}

export interface PlayerLog {
  game_date: string
  opp: string
  minutes: number
  fgm: number
  fga: number
  ftm: number
  fta: number
  tpm: number
  pts: number
  reb: number
  ast: number
  stl: number
  blk: number
  tov: number
}

export interface UpcomingGame {
  game_date: string
  start_time_utc: string
  opp: string
  status: string
  b2b: boolean
}

interface CardData {
  logs: PlayerLog[]
  upcoming: UpcomingGame[]
}

export interface CompareStatsRow {
  player_id: string
  gp: number
  fg_pct: number
  ft_pct: number
  tpm: number
  pts: number
  reb: number
  ast: number
  stl: number
  blk: number
  tov: number
}

export const activeCardPlayer = ref<CardPlayer | null>(null)
export const compareBasePlayer = ref<CardPlayer | null>(null)
const cache = new Map<string, CardData>()

export function openPlayerCard(p: CardPlayer) {
  activeCardPlayer.value = p
}

export function closePlayerCard() {
  activeCardPlayer.value = null
}

export async function fetchCompareStats(playerIds: string[], days: number | null): Promise<Record<string, CompareStatsRow>> {
  const { data, error } = await supabase.rpc('player_period_stats', {
    p_days: days,
    p_player_ids: playerIds,
  })
  if (error) throw error
  const map: Record<string, CompareStatsRow> = {}
  for (const r of (data ?? []) as CompareStatsRow[]) map[r.player_id] = r
  return map
}

function oppOf(team: string | null, home: string, away: string): string {
  if (!team) return `${away}@${home}`
  return home === team ? `vs ${away}` : `@ ${home}`
}

export async function fetchPlayerCard(p: CardPlayer): Promise<CardData> {
  const key = `${p.id}|${p.nba_team ?? ''}`
  const hit = cache.get(key)
  if (hit) return hit

  const today = nyToday()
  const end = addDays(today, 6)

  const logsPromise = supabase
    .from('player_game_stats')
    .select('fgm,fga,ftm,fta,tpm,pts,reb,ast,stl,blk,tov,minutes, game:nba_games!inner(game_date,home_team,away_team,status)')
    .eq('player_id', p.id)
    .eq('game.status', 'final')
    .gte('game.game_date', addDays(today, -35))
    .limit(20)

  const schedPromise = p.nba_team
    ? supabase
        .from('nba_games')
        .select('game_date,start_time_utc,home_team,away_team,status')
        .or(`home_team.eq.${p.nba_team},away_team.eq.${p.nba_team}`)
        .gte('game_date', today)
        .lte('game_date', end)
        .neq('status', 'postponed')
        .order('game_date')
    : Promise.resolve({ data: [], error: null })

  const [logsRes, schedRes] = await Promise.all([logsPromise, schedPromise])
  if (logsRes.error) throw logsRes.error
  if (schedRes.error) throw schedRes.error

  type RawLog = Omit<PlayerLog, 'game_date' | 'opp'> & {
    game: { game_date: string; home_team: string; away_team: string }
  }
  const logs: PlayerLog[] = ((logsRes.data ?? []) as unknown as RawLog[])
    .sort((a, b) => b.game.game_date.localeCompare(a.game.game_date))
    .slice(0, 5)
    .map((r) => ({
      game_date: r.game.game_date,
      opp: oppOf(p.nba_team, r.game.home_team, r.game.away_team),
      minutes: Number(r.minutes) || 0,
      fgm: r.fgm,
      fga: r.fga,
      ftm: r.ftm,
      fta: r.fta,
      tpm: r.tpm,
      pts: r.pts,
      reb: r.reb,
      ast: r.ast,
      stl: r.stl,
      blk: r.blk,
      tov: r.tov,
    }))

  type RawGame = { game_date: string; start_time_utc: string; home_team: string; away_team: string; status: string }
  const rawSched = (schedRes.data ?? []) as RawGame[]
  const upcoming: UpcomingGame[] = rawSched.map((g, i) => ({
    game_date: g.game_date,
    start_time_utc: g.start_time_utc,
    opp: oppOf(p.nba_team, g.home_team, g.away_team),
    status: g.status,
    b2b: i > 0 && addDays(rawSched[i - 1].game_date, 1) === g.game_date,
  }))

  const out = { logs, upcoming }
  cache.set(key, out)
  return out
}
