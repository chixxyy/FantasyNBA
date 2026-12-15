// Runtime-agnostic sync core (Node CLI + Supabase Edge Function / Deno).
// Primary: NBA CDN; automatic fallback to ESPN public API when NBA CDN returns 403/fails.
import type { SupabaseClient } from '@supabase/supabase-js'

// ---------------------------------------------------------------
// HTTP
// ---------------------------------------------------------------
const NBA_HEADERS: Record<string, string> = {
  'User-Agent':
    'Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/131.0.0.0 Safari/537.36',
  Referer: 'https://www.nba.com/',
  Origin: 'https://www.nba.com',
  Accept: '*/*',
  'Accept-Language': 'en-US,en;q=0.9',
}

export const URLS = {
  scoreboard: 'https://cdn.nba.com/static/json/liveData/scoreboard/todaysScoreboard_00.json',
  boxscore: (id: string) => `https://cdn.nba.com/static/json/liveData/boxscore/boxscore_${id}.json`,
  schedule: 'https://cdn.nba.com/static/json/staticData/scheduleLeagueV2.json',
  injuries: 'https://site.api.espn.com/apis/site/v2/sports/basketball/nba/injuries',
  espnScoreboard: (yyyymmdd?: string) =>
    `https://site.api.espn.com/apis/site/v2/sports/basketball/nba/scoreboard${yyyymmdd ? `?dates=${yyyymmdd}` : ''}`,
  espnSummary: (eventId: string) =>
    `https://site.api.espn.com/apis/site/v2/sports/basketball/nba/summary?event=${eventId}`,
  espnTeams: 'https://site.api.espn.com/apis/site/v2/sports/basketball/nba/teams',
  espnRoster: (teamId: string) =>
    `https://site.api.espn.com/apis/site/v2/sports/basketball/nba/teams/${teamId}/roster`,
}

async function fetchJson<T>(url: string, headers: Record<string, string> = {}, retries = 2): Promise<T> {
  let lastErr: unknown
  for (let i = 0; i < retries; i++) {
    try {
      const res = await fetch(url, { headers, signal: AbortSignal.timeout(15_000) })
      if (!res.ok) throw new Error(`HTTP ${res.status} ${url}`)
      return (await res.json()) as T
    } catch (e) {
      lastErr = e
      // Don't waste retries on 403/404
      if (String((e as Error).message).includes('HTTP 403')) break
      await new Promise((r) => setTimeout(r, 400 * 2 ** i))
    }
  }
  throw lastErr
}

// ---------------------------------------------------------------
// Types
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

interface EspnCompetitor {
  homeAway: 'home' | 'away'
  team: { abbreviation: string }
}
interface EspnEvent {
  id: string
  date: string
  status: { type: { state: 'pre' | 'in' | 'post'; name?: string } }
  competitions: { competitors: EspnCompetitor[] }[]
}
interface EspnScoreboard { events: EspnEvent[] }

interface EspnBoxAthlete {
  didNotPlay?: boolean
  athlete: { id: string; displayName: string; position?: { abbreviation?: string } }
  stats: string[]
}
interface EspnBoxTeam {
  team: { abbreviation: string }
  statistics: { keys?: string[]; names?: string[]; athletes: EspnBoxAthlete[] }[]
}
interface EspnSummary {
  header?: { competitions?: { status?: { type?: { state?: 'pre' | 'in' | 'post'; name?: string } } }[] }
  boxscore?: { players?: EspnBoxTeam[] }
}

interface EspnInjuries {
  injuries: { injuries: { status: string; athlete?: { displayName?: string } }[] }[]
}

interface EspnTeamsRes {
  sports?: { leagues?: { teams?: { team: { id: string; abbreviation: string } }[] }[] }[]
}
interface EspnRosterAthlete {
  id: string
  fullName?: string
  displayName?: string
  position?: { abbreviation?: string }
}
interface EspnRosterRes {
  athletes?: (EspnRosterAthlete & { items?: EspnRosterAthlete[] })[]
}

// ---------------------------------------------------------------
// Helpers
// ---------------------------------------------------------------
const ESPN_TEAM_MAP: Record<string, string> = {
  GS: 'GSW',
  NO: 'NOP',
  NY: 'NYK',
  SA: 'SAS',
  UTAH: 'UTA',
  WSH: 'WAS',
}
function normTeam(abbr: string): string {
  const up = abbr.toUpperCase()
  return ESPN_TEAM_MAP[up] ?? up
}

function toNyDate(isoUtc: string): string {
  return new Intl.DateTimeFormat('en-CA', {
    timeZone: 'America/New_York',
    year: 'numeric',
    month: '2-digit',
    day: '2-digit',
  }).format(new Date(isoUtc))
}

function nyToday(): string {
  return toNyDate(new Date().toISOString())
}

function addDaysYmd(ymd: string, days: number): string {
  return new Date(Date.parse(ymd + 'T00:00:00Z') + days * 86_400_000).toISOString().slice(0, 10)
}

export function mapGameStatus(code: number, text?: string): DbStatus {
  if (text && /ppd|postponed/i.test(text)) return 'postponed'
  return code === 3 ? 'final' : code === 2 ? 'live' : 'scheduled'
}

function mapEspnStatus(state?: string, name?: string): DbStatus {
  if (name && /postponed/i.test(name)) return 'postponed'
  return state === 'post' ? 'final' : state === 'in' ? 'live' : 'scheduled'
}

/** "PT34M12.00S" -> 34.2 */
export function parseMinutes(iso: string | undefined): number {
  if (!iso) return 0
  const m = /^PT(?:(\d+)M)?(?:([\d.]+)S)?$/.exec(iso)
  if (!m) return 0
  return Math.round(((Number(m[1] ?? 0) * 60 + Number(m[2] ?? 0)) / 60) * 100) / 100
}

function parseEspnMinutes(s: string | undefined): number {
  if (!s) return 0
  if (s.includes(':')) {
    const [m, sec] = s.split(':').map(Number)
    return Math.round(((m || 0) + (sec || 0) / 60) * 100) / 100
  }
  return Math.round((Number(s) || 0) * 100) / 100
}

function parseMadeAtt(s: string | undefined): [number, number] {
  if (!s || !s.includes('-')) return [0, 0]
  const [m, a] = s.split('-').map((x) => Math.max(0, Number(x) || 0))
  return [Math.min(m, a), a]
}

/** Position string ("PG", "G", "F-C", "G-F") -> DB positions */
export function mapPositions(pos: string | undefined): string[] {
  const out = new Set<string>()
  for (const p of (pos ?? '').split(/[-/]/)) {
    const up = p.trim().toUpperCase()
    if (['PG', 'SG', 'SF', 'PF', 'C'].includes(up)) out.add(up)
    else if (up === 'G') ['PG', 'SG'].forEach((x) => out.add(x))
    else if (up === 'F') ['SF', 'PF'].forEach((x) => out.add(x))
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
// Shared DB helpers
// ---------------------------------------------------------------
interface GameRow {
  nba_game_id: string
  game_date: string
  start_time_utc: string
  home_team: string
  away_team: string
  status: DbStatus
}

interface NormalizedStatEntry {
  personId: number
  fullName: string
  team: string
  positions: string[]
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
  minutes: number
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

async function saveStatEntries(
  sb: SupabaseClient,
  dbGameId: string,
  entries: NormalizedStatEntry[],
): Promise<number> {
  if (!entries.length) return 0

  // Resolve existing players by nba_person_id OR normalized name (bridges NBA IDs <-> ESPN IDs)
  const allPlayers = must(
    await sb.from('players').select('id, nba_person_id, full_name, nba_team'),
    'select players',
  ) as { id: string; nba_person_id: number; full_name: string; nba_team: string | null }[]

  const byPersonId = new Map(allPlayers.map((p) => [p.nba_person_id, p]))
  const byName = new Map(allPlayers.map((p) => [normName(p.full_name), p]))
  const resolved = new Map<number, { id: string; nba_team: string | null }>()

  const toInsert: { nba_person_id: number; full_name: string; nba_team: string; positions: string[] }[] = []
  for (const e of entries) {
    const hit = byPersonId.get(e.personId) ?? byName.get(normName(e.fullName))
    if (hit) {
      resolved.set(e.personId, hit)
    } else {
      toInsert.push({
        nba_person_id: e.personId,
        full_name: e.fullName,
        nba_team: e.team,
        positions: e.positions,
      })
    }
  }

  if (toInsert.length) {
    const inserted = must(
      await sb
        .from('players')
        .upsert(toInsert, { onConflict: 'nba_person_id' })
        .select('id, nba_person_id, nba_team'),
      'insert players',
    ) as { id: string; nba_person_id: number; nba_team: string | null }[]
    inserted.forEach((x) => resolved.set(x.nba_person_id, { id: x.id, nba_team: x.nba_team }))
  }

  // Keep real team current for roster lock checks
  for (const e of entries) {
    const row = resolved.get(e.personId)
    if (row && row.nba_team !== e.team) {
      must(await sb.from('players').update({ nba_team: e.team }).eq('id', row.id), 'update team')
      row.nba_team = e.team
    }
  }

  const stats = entries.map((e) => ({
    player_id: resolved.get(e.personId)!.id,
    game_id: dbGameId,
    fgm: e.fgm,
    fga: e.fga,
    ftm: e.ftm,
    fta: e.fta,
    tpm: e.tpm,
    pts: e.pts,
    reb: e.reb,
    ast: e.ast,
    stl: e.stl,
    blk: e.blk,
    tov: e.tov,
    minutes: e.minutes,
  }))
  must(await sb.from('player_game_stats').upsert(stats, { onConflict: 'player_id,game_id' }), 'upsert stats')
  return stats.length
}

// ---------------------------------------------------------------
// Schedule sync (NBA CDN -> fallback next 14 days via ESPN)
// ---------------------------------------------------------------
export async function syncSchedule(sb: SupabaseClient, log = console.log): Promise<number> {
  try {
    const data = await fetchJson<Schedule>(URLS.schedule, NBA_HEADERS)
    const rows: GameRow[] = []
    for (const d of data.leagueSchedule.gameDates) {
      for (const g of d.games) {
        if (!g.homeTeam.teamTricode || !g.awayTeam.teamTricode) continue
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
    log(`[schedule/nba] upserted ${rows.length} games`)
    return rows.length
  } catch (e) {
    log(`[schedule/nba] failed (${(e as Error).message}), falling back to ESPN 14-day schedule`)
    const today = nyToday()
    let total = 0
    for (let i = -2; i <= 14; i++) {
      const ymd = addDaysYmd(today, i).replaceAll('-', '')
      const rows = await fetchEspnDayGames(ymd)
      if (rows.length) {
        await upsertGames(sb, rows)
        total += rows.length
      }
    }
    log(`[schedule/espn] upserted ${total} games`)
    return total
  }
}

// ---------------------------------------------------------------
// ESPN Scoreboard & Boxscore
// ---------------------------------------------------------------
async function fetchEspnDayGames(yyyymmdd?: string): Promise<GameRow[]> {
  const data = await fetchJson<EspnScoreboard>(URLS.espnScoreboard(yyyymmdd))
  const rows: GameRow[] = []
  for (const ev of data.events ?? []) {
    const comp = ev.competitions?.[0]
    const home = comp?.competitors?.find((c) => c.homeAway === 'home')
    const away = comp?.competitors?.find((c) => c.homeAway === 'away')
    if (!home || !away) continue
    rows.push({
      nba_game_id: `ESPN_${ev.id}`,
      game_date: toNyDate(ev.date),
      start_time_utc: ev.date,
      home_team: normTeam(home.team.abbreviation),
      away_team: normTeam(away.team.abbreviation),
      status: mapEspnStatus(ev.status?.type?.state, ev.status?.type?.name),
    })
  }
  return rows
}

async function syncEspnBoxscore(
  sb: SupabaseClient,
  nbaGameId: string,
  dbGameId: string,
  log: (m: string) => void,
): Promise<number> {
  const eventId = nbaGameId.replace(/^ESPN_/, '')
  const data = await fetchJson<EspnSummary>(URLS.espnSummary(eventId))
  const st = data.header?.competitions?.[0]?.status?.type
  const status = mapEspnStatus(st?.state, st?.name)
  must(await sb.from('nba_games').update({ status }).eq('id', dbGameId), 'update game status')

  const entries: NormalizedStatEntry[] = []
  for (const teamBlock of data.boxscore?.players ?? []) {
    const team = normTeam(teamBlock.team.abbreviation)
    const statGroup = teamBlock.statistics?.[0]
    if (!statGroup) continue
    const cols = statGroup.names ?? statGroup.keys ?? []
    const idx = (name: string) => cols.indexOf(name)

    for (const ath of statGroup.athletes ?? []) {
      if (ath.didNotPlay || !ath.stats?.length) continue
      const minutes = parseEspnMinutes(ath.stats[idx('MIN')])
      const [fgm, fga] = parseMadeAtt(ath.stats[idx('FG')])
      if (minutes <= 0 && fga <= 0) continue
      const [tpm] = parseMadeAtt(ath.stats[idx('3PT')])
      const [ftm, fta] = parseMadeAtt(ath.stats[idx('FT')])

      entries.push({
        personId: Number(ath.athlete.id),
        fullName: ath.athlete.displayName,
        team,
        positions: mapPositions(ath.athlete.position?.abbreviation),
        fgm,
        fga,
        ftm,
        fta,
        tpm,
        pts: Math.max(0, Number(ath.stats[idx('PTS')]) || 0),
        reb: Math.max(0, Number(ath.stats[idx('REB')]) || 0),
        ast: Math.max(0, Number(ath.stats[idx('AST')]) || 0),
        stl: Math.max(0, Number(ath.stats[idx('STL')]) || 0),
        blk: Math.max(0, Number(ath.stats[idx('BLK')]) || 0),
        tov: Math.max(0, Number(ath.stats[idx('TO')]) || 0),
        minutes,
      })
    }
  }

  const saved = await saveStatEntries(sb, dbGameId, entries)
  log(`[boxscore/espn] ${nbaGameId} (${status}) -> ${saved} stat lines`)
  return saved
}

// ---------------------------------------------------------------
// NBA CDN Boxscore
// ---------------------------------------------------------------
async function syncNbaBoxscore(
  sb: SupabaseClient,
  nbaGameId: string,
  dbGameId: string,
  log: (m: string) => void,
): Promise<number> {
  const { game } = await fetchJson<Boxscore>(URLS.boxscore(nbaGameId), NBA_HEADERS)
  const status = mapGameStatus(game.gameStatus, game.gameStatusText)
  must(await sb.from('nba_games').update({ status }).eq('id', dbGameId), 'update game status')

  const entries: NormalizedStatEntry[] = []
  for (const t of [game.homeTeam, game.awayTeam]) {
    for (const p of t.players ?? []) {
      const s = p.statistics
      if (!s) continue
      const minutes = parseMinutes(s.minutes)
      if (minutes <= 0 && !(s.fieldGoalsAttempted > 0)) continue
      entries.push({
        personId: p.personId,
        fullName: p.name,
        team: t.teamTricode,
        positions: mapPositions(p.position),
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
        minutes,
      })
    }
  }

  const saved = await saveStatEntries(sb, dbGameId, entries)
  log(`[boxscore/nba] ${nbaGameId} (${status}) -> ${saved} stat lines`)
  return saved
}

// ---------------------------------------------------------------
// Games sync orchestrator (NBA CDN -> ESPN fallback)
// ---------------------------------------------------------------
export async function syncGames(sb: SupabaseClient, log = console.log) {
  let rows: GameRow[] = []
  const targets = new Map<string, string>()

  try {
    const { scoreboard } = await fetchJson<Scoreboard>(URLS.scoreboard, NBA_HEADERS)
    rows = scoreboard.games.map((g) => ({
      nba_game_id: g.gameId,
      game_date: scoreboard.gameDate,
      start_time_utc: g.gameTimeUTC,
      home_team: g.homeTeam.teamTricode,
      away_team: g.awayTeam.teamTricode,
      status: mapGameStatus(g.gameStatus, g.gameStatusText),
    }))
    const idMap = await upsertGames(sb, rows)
    log(`[scoreboard/nba] ${scoreboard.gameDate}: ${rows.length} games`)
    for (const g of scoreboard.games) if (g.gameStatus >= 2) targets.set(g.gameId, idMap.get(g.gameId)!)
  } catch (e) {
    log(`[scoreboard/nba] failed (${(e as Error).message}), using ESPN scoreboard`)
    rows = await fetchEspnDayGames()
    const idMap = await upsertGames(sb, rows)
    log(`[scoreboard/espn] ${rows.length} games`)
    for (const r of rows) if (r.status === 'live' || r.status === 'final') targets.set(r.nba_game_id, idMap.get(r.nba_game_id)!)
  }

  // Also check started-but-not-final games from the past 3 days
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
      lines += nbaId.startsWith('ESPN_')
        ? await syncEspnBoxscore(sb, nbaId, dbId, log)
        : await syncNbaBoxscore(sb, nbaId, dbId, log)
    } catch (e) {
      log(`[boxscore] ${nbaId} failed: ${(e as Error).message}`)
    }
  }
  return { games: rows.length, boxscores: targets.size, statLines: lines }
}

// ---------------------------------------------------------------
// Injuries (ESPN)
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
    log('[injuries] ESPN returned empty list, skipping')
    return { out: 0, dtd: 0, healthy: 0 }
  }

  const players = must(await sb.from('players').select('id, full_name, status'), 'select players') as {
    id: string
    full_name: string
    status: string
  }[]

  const count = new Map<string, number>()
  players.forEach((p) => count.set(normName(p.full_name), (count.get(normName(p.full_name)) ?? 0) + 1))

  const buckets: Record<'OUT' | 'DTD' | 'ACTIVE', string[]> = { OUT: [], DTD: [], ACTIVE: [] }
  for (const p of players) {
    const key = normName(p.full_name)
    if (count.get(key)! > 1) continue
    const next = injured.get(key) ?? 'ACTIVE'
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
// Full 30-team NBA Rosters (ESPN)
// ---------------------------------------------------------------
export async function syncAllRosters(sb: SupabaseClient, log = console.log) {
  const teamsRes = await fetchJson<EspnTeamsRes>(URLS.espnTeams)
  const espnTeams = teamsRes.sports?.[0]?.leagues?.[0]?.teams?.map((t) => t.team) ?? []
  if (!espnTeams.length) {
    log('[rosters/espn] no teams returned')
    return { teams: 0, inserted: 0, updated: 0 }
  }

  const existing = must(
    await sb.from('players').select('id, nba_person_id, full_name, nba_team, positions'),
    'select players',
  ) as { id: string; nba_person_id: number; full_name: string; nba_team: string | null; positions: string[] }[]

  const byPersonId = new Map(existing.map((p) => [p.nba_person_id, p]))
  const byName = new Map(existing.map((p) => [normName(p.full_name), p]))

  const toInsert: { nba_person_id: number; full_name: string; nba_team: string; positions: string[] }[] = []
  const seenIds = new Set<number>()
  let updated = 0

  for (const t of espnTeams) {
    const abbr = normTeam(t.abbreviation)
    const rosterRes = await fetchJson<EspnRosterRes>(URLS.espnRoster(t.id))
    const rawAthletes: EspnRosterAthlete[] = []
    for (const a of rosterRes.athletes ?? []) {
      if (Array.isArray(a.items)) rawAthletes.push(...a.items)
      else if (a.id) rawAthletes.push(a)
    }

    for (const ath of rawAthletes) {
      const pid = Number(ath.id)
      const name = (ath.displayName ?? ath.fullName ?? '').trim()
      if (!pid || !name || seenIds.has(pid)) continue
      seenIds.add(pid)
      const positions = mapPositions(ath.position?.abbreviation)
      const hit = byPersonId.get(pid) ?? byName.get(normName(name))

      if (hit) {
        const needsTeam = hit.nba_team !== abbr
        const needsPos = (!hit.positions?.length) && positions.length > 0
        if (needsTeam || needsPos) {
          const patch: Record<string, unknown> = {}
          if (needsTeam) patch.nba_team = abbr
          if (needsPos) patch.positions = positions
          must(await sb.from('players').update(patch).eq('id', hit.id), 'update player roster')
          updated++
        }
      } else {
        toInsert.push({ nba_person_id: pid, full_name: name, nba_team: abbr, positions })
      }
    }
  }

  for (const part of chunk(toInsert, 200)) {
    must(await sb.from('players').upsert(part, { onConflict: 'nba_person_id' }), 'upsert roster players')
  }
  log(`[rosters/espn] ${espnTeams.length} teams -> inserted:${toInsert.length} updated:${updated}`)
  return { teams: espnTeams.length, inserted: toInsert.length, updated }
}

// ---------------------------------------------------------------
// Orchestrator
// ---------------------------------------------------------------
export interface SyncOptions {
  schedule?: boolean
  rosters?: boolean
  games?: boolean
  injuries?: boolean
  materialize?: boolean
  days?: number // backfill past N days via ESPN scoreboard + boxscore
  log?: (m: string) => void
}

export async function backfillPastDays(sb: SupabaseClient, days: number, log = console.log) {
  const today = nyToday()
  let totalGames = 0
  let totalLines = 0
  for (let i = 1; i <= days; i++) {
    const ymd = addDaysYmd(today, -i).replaceAll('-', '')
    const rows = await fetchEspnDayGames(ymd)
    if (!rows.length) continue
    const idMap = await upsertGames(sb, rows)
    totalGames += rows.length
    for (const r of rows) {
      if (r.status !== 'final') continue
      const dbId = idMap.get(r.nba_game_id)!
      try {
        totalLines += await syncEspnBoxscore(sb, r.nba_game_id, dbId, log)
      } catch (e) {
        log(`[backfill] ${r.nba_game_id} failed: ${(e as Error).message}`)
      }
    }
  }
  log(`[backfill] past ${days} days -> ${totalGames} games, ${totalLines} stat lines`)
  return { days, games: totalGames, statLines: totalLines }
}

export async function runSync(sb: SupabaseClient, opts: SyncOptions = {}) {
  const log = opts.log ?? console.log
  const result: Record<string, unknown> = {}
  if (opts.rosters) result.rosters = await syncAllRosters(sb, log)
  if (opts.schedule) result.schedule = await syncSchedule(sb, log)
  if (opts.days && opts.days > 0) result.backfill = await backfillPastDays(sb, opts.days, log)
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
