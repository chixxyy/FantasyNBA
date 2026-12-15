// Runtime-agnostic sync core (Node CLI + Supabase Edge Function / Deno).
// Only a *type* import from supabase-js so no runtime deps are required here.
import type { SupabaseClient } from '@supabase/supabase-js'

// ---------------------------------------------------------------
// HTTP
// ---------------------------------------------------------------
const HEADERS: Record<string, string> = {
  'User-Agent':
    'Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/124.0.0.0 Safari/537.36',
  Referer: 'https://www.nba.com/',
  Origin: 'https://www.nba.com',
  Accept: 'application/json, text/plain, */*',
}

export const URLS = {
  scoreboard: 'https://cdn.nba.com/static/json/liveData/scoreboard/todaysScoreboard_00.json',
  boxscore: (id: string) => `https://cdn.nba.com/static/json/liveData/boxscore/boxscore_${id}.json`,
  schedule: 'https://cdn.nba.com/static/json/staticData/scheduleLeagueV2.json',
  injuries: 'https://site.api.espn.com/apis/site/v2/sports/basketball/nba/injuries',
}

async function fetchJson<T>(url: string, retries = 3): Promise<T> {
  let lastErr: unknown
  for (let i = 0; i < retries; i++) {
    try {
      const res = await fetch(url, { headers: HEADERS, signal: AbortSignal.timeout(15_000) })
      if (!res.ok) throw new Error(`HTTP ${res.status} ${url}`)
      return (await res.json()) as T
    } catch (e) {
      lastErr = e
      await new Promise((r) => setTimeout(r, 500 * 2 ** i))
    }
  }
  throw lastErr
}

// ---------------------------------------------------------------
// Types (only fields we use)
// ---------------------------------------------------------------
type DbStatus = 'scheduled' | 'live' | 'final' | 'postponed'

interface CdnTeam { teamTricode: string }
interface ScoreboardGame {
  gameId: string
  gameStatus: 1 | 2 | 3
  gameStatusText?: string
  gameTimeUTC: string
  homeTeam: CdnTeam
  awayTeam: CdnTeam
}
interface Scoreboard { scoreboard: { gameDate: string; games: ScoreboardGame[] } }

interface BoxPlayer {
  personId: number
  name: string
  position?: string
  played?: string
  statistics: {
    minutes: string
    fieldGoalsMade: number
    fieldGoalsAttempted: number
    freeThrowsMade: number
    freeThrowsAttempted: number
    threePointersMade: number
    points: number
    reboundsTotal: number
    assists: number
    steals: number
    blocks: number
    turnovers: number
  }
}
interface BoxTeam { teamTricode: string; players: BoxPlayer[] }
interface Boxscore {
  game: { gameId: string; gameStatus: 1 | 2 | 3; gameStatusText?: string; homeTeam: BoxTeam; awayTeam: BoxTeam }
}

interface ScheduleGame {
  gameId: string
  gameStatus: 1 | 2 | 3
  gameStatusText?: string
  gameDateEst: string
  gameDateTimeUTC: string
  homeTeam: CdnTeam
  awayTeam: CdnTeam
}
interface Schedule { leagueSchedule: { gameDates: { games: ScheduleGame[] }[] } }

interface EspnInjuries {
  injuries: { injuries: { status: string; athlete?: { displayName?: string } }[] }[]
}

// ---------------------------------------------------------------
// Helpers
// ---------------------------------------------------------------
export function mapGameStatus(code: number, text?: string): DbStatus {
  if (text && /ppd|postponed/i.test(text)) return 'postponed'
  return code === 3 ? 'final' : code === 2 ? 'live' : 'scheduled'
}

/** "PT34M12.00S" -> 34.2 */
export function parseMinutes(iso: string | undefined): number {
  if (!iso) return 0
  const m = /^PT(?:(\d+)M)?(?:([\d.]+)S)?$/.exec(iso)
  if (!m) return 0
  return Math.round(((Number(m[1] ?? 0) * 60 + Number(m[2] ?? 0)) / 60) * 100) / 100
}

/** NBA CDN position ("G", "F-C", "G-F", "") -> DB positions */
export function mapPositions(pos: string | undefined): string[] {
  const out = new Set<string>()
  for (const p of (pos ?? '').split('-')) {
    if (p === 'G') ['PG', 'SG'].forEach((x) => out.add(x))
    else if (p === 'F') ['SF', 'PF'].forEach((x) => out.add(x))
    else if (p === 'C') out.add('C')
  }
  return [...out]
}

export function normName(n: string): string {
  return n
    .normalize('NFD')
    .replace(/[\u0300-\u036f]/g, '')
    .toLowerCase()
    .replace(/\b(jr|sr|ii|iii|iv|v)\b\.?/g, '')
    .replace(/[^a-z0-9 ]/g, '')
    .replace(/\s+/g, ' ')
    .trim()
}

function chunk<T>(arr: T[], n: number): T[][] {
  const out: T[][] = []
  for (let i = 0; i < arr.length; i += n) out.push(arr.slice(i, i + n))
  return out
}

function must<T>(r: { data: T | null; error: { message: string } | null }, ctx: string): T {
  if (r.error) throw new Error(`${ctx}: ${r.error.message}`)
  return (r.data ?? ([] as unknown)) as T
}

// ---------------------------------------------------------------
// Games
// ---------------------------------------------------------------
interface GameRow {
  nba_game_id: string
  game_date: string
  start_time_utc: string
  home_team: string
  away_team: string
  status: DbStatus
}

async function upsertGames(sb: SupabaseClient, rows: GameRow[]): Promise<Map<string, string>> {
  const map = new Map<string, string>()
  for (const part of chunk(rows, 500)) {
    const data = must(
      await sb.from('nba_games').upsert(part, { onConflict: 'nba_game_id' }).select('id, nba_game_id'),
      'upsert nba_games',
    ) as { id: string; nba_game_id: string }[]
    data.forEach((g) => map.set(g.nba_game_id, g.id))
  }
  return map
}

export async function syncSchedule(sb: SupabaseClient, log = console.log): Promise<number> {
  const data = await fetchJson<Schedule>(URLS.schedule)
  const rows: GameRow[] = []
  for (const d of data.leagueSchedule.gameDates) {
    for (const g of d.games) {
      if (!g.homeTeam.teamTricode || !g.awayTeam.teamTricode) continue // TBD playoff slots
      rows.push({
        nba_game_id: g.gameId,
        game_date: g.gameDateEst.slice(0, 10),
        start_time_utc: g.gameDateTimeUTC,
        home_team: g.homeTeam.teamTricode,
        away_team: g.awayTeam.teamTricode,
        status: mapGameStatus(g.gameStatus, g.gameStatusText),
      })
    }
  }
  await upsertGames(sb, rows)
  log(`[schedule] upserted ${rows.length} games`)
  return rows.length
}

// ---------------------------------------------------------------
// Boxscores
// ---------------------------------------------------------------
async function syncBoxscore(
  sb: SupabaseClient,
  nbaGameId: string,
  dbGameId: string,
  log: (m: string) => void,
): Promise<number> {
  const { game } = await fetchJson<Boxscore>(URLS.boxscore(nbaGameId))
  const status = mapGameStatus(game.gameStatus, game.gameStatusText)
  must(await sb.from('nba_games').update({ status }).eq('id', dbGameId), 'update game status')

  const entries: { p: BoxPlayer; team: string }[] = []
  for (const t of [game.homeTeam, game.awayTeam]) {
    for (const p of t.players ?? []) {
      const s = p.statistics
      if (!s) continue
      if (parseMinutes(s.minutes) <= 0 && !(s.fieldGoalsAttempted > 0)) continue // DNP
      entries.push({ p, team: t.teamTricode })
    }
  }
  if (!entries.length) return 0

  // resolve / create players
  const ids = entries.map((e) => e.p.personId)
  const existing = must(
    await sb.from('players').select('id, nba_person_id, nba_team').in('nba_person_id', ids),
    'select players',
  ) as { id: string; nba_person_id: number; nba_team: string | null }[]
  const byPerson = new Map(existing.map((x) => [x.nba_person_id, x]))

  const missing = entries.filter((e) => !byPerson.has(e.p.personId))
  if (missing.length) {
    const inserted = must(
      await sb
        .from('players')
        .upsert(
          missing.map((e) => ({
            nba_person_id: e.p.personId,
            full_name: e.p.name,
            nba_team: e.team,
            positions: mapPositions(e.p.position),
          })),
          { onConflict: 'nba_person_id' },
        )
        .select('id, nba_person_id, nba_team'),
      'insert players',
    ) as { id: string; nba_person_id: number; nba_team: string | null }[]
    inserted.forEach((x) => byPerson.set(x.nba_person_id, x))
  }

  // keep real team current (trades) — lock logic relies on players.nba_team
  for (const e of entries) {
    const row = byPerson.get(e.p.personId)
    if (row && row.nba_team !== e.team) {
      must(await sb.from('players').update({ nba_team: e.team }).eq('id', row.id), 'update team')
      row.nba_team = e.team
    }
  }

  const stats = entries.map(({ p }) => {
    const s = p.statistics
    return {
      player_id: byPerson.get(p.personId)!.id,
      game_id: dbGameId,
      fgm: s.fieldGoalsMade,
      fga: s.fieldGoalsAttempted,
      ftm: s.freeThrowsMade,
      fta: s.freeThrowsAttempted,
      tpm: s.threePointersMade,
      pts: s.points,
      reb: s.reboundsTotal,
      ast: s.assists,
      stl: s.steals,
      blk: s.blocks,
      tov: s.turnovers,
      minutes: parseMinutes(s.minutes),
    }
  })
  must(await sb.from('player_game_stats').upsert(stats, { onConflict: 'player_id,game_id' }), 'upsert stats')
  log(`[boxscore] ${nbaGameId} (${status}) -> ${stats.length} stat lines`)
  return stats.length
}

export async function syncGames(sb: SupabaseClient, log = console.log) {
  // 1. today's scoreboard
  const { scoreboard } = await fetchJson<Scoreboard>(URLS.scoreboard)
  const rows: GameRow[] = scoreboard.games.map((g) => ({
    nba_game_id: g.gameId,
    game_date: scoreboard.gameDate,
    start_time_utc: g.gameTimeUTC,
    home_team: g.homeTeam.teamTricode,
    away_team: g.awayTeam.teamTricode,
    status: mapGameStatus(g.gameStatus, g.gameStatusText),
  }))
  const idMap = await upsertGames(sb, rows)
  log(`[scoreboard] ${scoreboard.gameDate}: ${rows.length} games`)

  const targets = new Map<string, string>() // nba_game_id -> db id
  for (const g of scoreboard.games) if (g.gameStatus >= 2) targets.set(g.gameId, idMap.get(g.gameId)!)

  // 2. games that already started but aren't final in DB (scoreboard rolls over at day change,
  //    so late games from "yesterday" would otherwise never get final stats)
  const pending = must(
    await sb
      .from('nba_games')
      .select('id, nba_game_id')
      .in('status', ['scheduled', 'live'])
      .lt('start_time_utc', new Date().toISOString())
      .gt('start_time_utc', new Date(Date.now() - 3 * 86_400_000).toISOString())
      .not('nba_game_id', 'like', 'MOCK%'),
    'select pending games',
  ) as { id: string; nba_game_id: string }[]
  pending.forEach((g) => targets.set(g.nba_game_id, g.id))

  let lines = 0
  for (const [nbaId, dbId] of targets) {
    try {
      lines += await syncBoxscore(sb, nbaId, dbId, log)
    } catch (e) {
      log(`[boxscore] ${nbaId} failed: ${(e as Error).message}`) // not-yet-published boxscore etc.
    }
  }
  return { games: rows.length, boxscores: targets.size, statLines: lines }
}

// ---------------------------------------------------------------
// Injuries (ESPN) — matched by normalized name (ESPN ids != NBA ids)
// ---------------------------------------------------------------
function mapInjury(espn: string): 'OUT' | 'DTD' | null {
  const s = espn.toLowerCase()
  if (s.includes('day')) return 'DTD'
  if (s.includes('out') || s.includes('suspen')) return 'OUT'
  return null
}

export async function syncInjuries(sb: SupabaseClient, log = console.log) {
  const data = await fetchJson<EspnInjuries>(URLS.injuries)
  const injured = new Map<string, 'OUT' | 'DTD'>()
  for (const team of data.injuries ?? []) {
    for (const i of team.injuries ?? []) {
      const name = i.athlete?.displayName
      const st = mapInjury(i.status ?? '')
      if (name && st) injured.set(normName(name), st)
    }
  }
  if (injured.size === 0) {
    log('[injuries] ESPN returned empty list, skipping (avoid wiping statuses)')
    return { out: 0, dtd: 0, healthy: 0 }
  }

  const players = must(await sb.from('players').select('id, full_name, status'), 'select players') as {
    id: string
    full_name: string
    status: string
  }[]

  // name collisions -> ambiguous, skip
  const count = new Map<string, number>()
  players.forEach((p) => count.set(normName(p.full_name), (count.get(normName(p.full_name)) ?? 0) + 1))

  const buckets: Record<'OUT' | 'DTD' | 'ACTIVE', string[]> = { OUT: [], DTD: [], ACTIVE: [] }
  for (const p of players) {
    const key = normName(p.full_name)
    if (count.get(key)! > 1) continue
    const next = injured.get(key) ?? 'ACTIVE'
    // 'INJ' is reserved for manual long-term designation; don't overwrite with ACTIVE-only logic
    if (p.status !== next) buckets[next].push(p.id)
  }
  for (const [status, ids] of Object.entries(buckets)) {
    for (const part of chunk(ids, 200)) {
      must(await sb.from('players').update({ status }).in('id', part), `update ${status}`)
    }
  }
  log(`[injuries] changed -> OUT:${buckets.OUT.length} DTD:${buckets.DTD.length} ACTIVE:${buckets.ACTIVE.length}`)
  return { out: buckets.OUT.length, dtd: buckets.DTD.length, healthy: buckets.ACTIVE.length }
}

// ---------------------------------------------------------------
// Orchestrator
// ---------------------------------------------------------------
export interface SyncOptions {
  schedule?: boolean // full-season schedule
  games?: boolean // default true
  injuries?: boolean // default true
  materialize?: boolean // default true: carry lineups forward 7 days
  log?: (m: string) => void
}

export async function runSync(sb: SupabaseClient, opts: SyncOptions = {}) {
  const log = opts.log ?? console.log
  const result: Record<string, unknown> = {}
  if (opts.schedule) result.schedule = await syncSchedule(sb, log)
  if (opts.games !== false) result.games = await syncGames(sb, log)
  if (opts.materialize !== false) {
    const { data, error } = await sb.rpc('materialize_all_rosters', { p_days_ahead: 7 })
    if (error) log(`[rosters] materialize failed: ${error.message}`)
    else result.materialized = data
  }
  if (opts.injuries !== false) {
    try {
      result.injuries = await syncInjuries(sb, log)
    } catch (e) {
      log(`[injuries] failed: ${(e as Error).message}`)
      result.injuries = { error: (e as Error).message }
    }
  }
  return result
}
