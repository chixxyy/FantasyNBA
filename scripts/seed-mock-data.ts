// Usage: npm run seed
// Creates: 1 league, 4 teams (4 auth users), 30 real NBA players, this week's 7 days of
// mock games + boxscores + daily rosters + 2 matchups. Idempotent (re-run wipes the mock league).
// Mock players' teams/positions are approximate; they exist only for UI testing.
import { createClient } from '@supabase/supabase-js'

const url = process.env.SUPABASE_URL
const key = process.env.SUPABASE_SERVICE_ROLE_KEY
if (!url || !key) {
  console.error('Missing SUPABASE_URL / SUPABASE_SERVICE_ROLE_KEY')
  process.exit(1)
}
const sb = createClient(url, key, {
  auth: { persistSession: false },
  realtime: { transport: class {} as unknown as typeof WebSocket },
})

const LEAGUE_NAME = 'Mock League (seed)'
const PASSWORD = 'password123'
const TEAM_NAMES = ['Team Alpha', 'Team Bravo', 'Team Charlie', 'Team Delta']

// [nba_person_id, name, team, positions]
type P = [number, string, string, string[]]
const PLAYERS: P[] = [
  [203999, 'Nikola Jokic', 'DEN', ['C']],
  [1628983, 'Shai Gilgeous-Alexander', 'OKC', ['PG', 'SG']],
  [203507, 'Giannis Antetokounmpo', 'MIL', ['PF']],
  [1629029, 'Luka Doncic', 'LAL', ['PG', 'SG']],
  [201939, 'Stephen Curry', 'GSW', ['PG']],
  [1641705, 'Victor Wembanyama', 'SAS', ['C', 'PF']],
  [1628369, 'Jayson Tatum', 'BOS', ['SF', 'PF']],
  [1630162, 'Anthony Edwards', 'MIN', ['SG', 'SF']],
  [203954, 'Joel Embiid', 'PHI', ['C']],
  [2544, 'LeBron James', 'LAL', ['SF', 'PF']],
  [201142, 'Kevin Durant', 'HOU', ['SF', 'PF']],
  [1628973, 'Jalen Brunson', 'NYK', ['PG']],
  [1626164, 'Devin Booker', 'PHX', ['SG']],
  [203076, 'Anthony Davis', 'DAL', ['PF', 'C']],
  [1630169, 'Tyrese Haliburton', 'IND', ['PG']],
  [1628378, 'Donovan Mitchell', 'CLE', ['SG']],
  [1626157, 'Karl-Anthony Towns', 'NYK', ['C', 'PF']],
  [1631094, 'Paolo Banchero', 'ORL', ['PF']],
  [1630595, 'Cade Cunningham', 'DET', ['PG']],
  [1630178, 'Tyrese Maxey', 'PHI', ['PG', 'SG']],
  [1627734, 'Domantas Sabonis', 'SAC', ['C', 'PF']],
  [1628389, 'Bam Adebayo', 'MIA', ['C']],
  [1631114, 'Jalen Williams', 'OKC', ['SG', 'SF']],
  [1629027, 'Trae Young', 'ATL', ['PG']],
  [1629630, 'Ja Morant', 'MEM', ['PG']],
  [203081, 'Damian Lillard', 'POR', ['PG']],
  [201935, 'James Harden', 'LAC', ['PG', 'SG']],
  [202695, 'Kawhi Leonard', 'LAC', ['SF', 'PF']],
  [202710, 'Jimmy Butler', 'GSW', ['SF', 'PF']],
  [1630596, 'Evan Mobley', 'CLE', ['PF', 'C']],
]

// ---------------------------------------------------------------- date helpers
const NY = 'America/New_York'
function nyParts(d: Date) {
  const f = new Intl.DateTimeFormat('en-CA', {
    timeZone: NY, year: 'numeric', month: '2-digit', day: '2-digit', hour: '2-digit', hourCycle: 'h23',
  }).formatToParts(d)
  const g = (t: string) => Number(f.find((x) => x.type === t)!.value)
  return { y: g('year'), m: g('month'), d: g('day'), h: g('hour') }
}
const fmt = (ms: number) => new Date(ms).toISOString().slice(0, 10)
function nyToday(): string {
  const p = nyParts(new Date())
  return `${p.y}-${String(p.m).padStart(2, '0')}-${String(p.d).padStart(2, '0')}`
}
function mondayOf(date: string): string {
  const t = Date.parse(date + 'T00:00:00Z')
  const dow = new Date(t).getUTCDay() // 0=Sun
  return fmt(t - ((dow + 6) % 7) * 86_400_000)
}
function addDays(date: string, n: number): string {
  return fmt(Date.parse(date + 'T00:00:00Z') + n * 86_400_000)
}
/** NY wall-clock -> UTC ISO (DST-safe) */
function nyToUtc(date: string, hour: number, min: number): string {
  let utc = Date.parse(`${date}T00:00:00Z`) + (hour + 5) * 3_600_000 + min * 60_000
  for (let i = 0; i < 2; i++) utc += (hour - nyParts(new Date(utc)).h) * 3_600_000
  return new Date(utc).toISOString()
}

// ---------------------------------------------------------------- stats generator
function mulberry32(seed: number) {
  return () => {
    seed |= 0; seed = (seed + 0x6d2b79f5) | 0
    let t = Math.imul(seed ^ (seed >>> 15), 1 | seed)
    t = (t + Math.imul(t ^ (t >>> 7), 61 | t)) ^ t
    return ((t ^ (t >>> 14)) >>> 0) / 4294967296
  }
}
function genStats(positions: string[], rnd: () => number, f = 1) {
  const big = positions.includes('C') || positions.includes('PF')
  const guard = positions.includes('PG')
  const minutes = Math.round((26 + rnd() * 12) * f * 100) / 100
  const fga = Math.round(minutes * (0.38 + rnd() * 0.22))
  const fgm = Math.min(fga, Math.round(fga * (0.4 + rnd() * 0.18)))
  const tpa = Math.round(fga * (guard ? 0.5 : big ? 0.15 : 0.35) * (0.5 + rnd()))
  const tpm = Math.min(fgm, Math.round(tpa * (0.3 + rnd() * 0.15)))
  const fta = Math.round(rnd() * minutes * 0.2)
  const ftm = Math.round(fta * (0.65 + rnd() * 0.3))
  return {
    fgm, fga, ftm, fta, tpm,
    pts: 2 * fgm + tpm + ftm,
    reb: Math.round((big ? 5 + rnd() * 9 : 2 + rnd() * 5) * f),
    ast: Math.round((guard ? 4 + rnd() * 8 : 1 + rnd() * 5) * f),
    stl: Math.round(rnd() * 2.5 * f),
    blk: Math.round((big ? rnd() * 3 : rnd() * 1.2) * f),
    tov: Math.round((1 + rnd() * 3.5) * f),
    minutes,
  }
}

const ok = <T>(r: { data: T; error: { message: string } | null }, ctx: string): NonNullable<T> => {
  if (r.error) throw new Error(`${ctx}: ${r.error.message}`)
  return r.data as NonNullable<T>
}

// ---------------------------------------------------------------- main
async function main() {
  const today = nyToday()
  const weekStart = mondayOf(today)
  const days = Array.from({ length: 7 }, (_, i) => addDays(weekStart, i))
  console.log(`Week ${days[0]} → ${days[6]} (today ${today})`)

  // 0. cleanup previous seed
  ok(await sb.from('leagues').delete().eq('name', LEAGUE_NAME), 'delete old league')
  ok(await sb.from('nba_games').delete().like('nba_game_id', 'MOCK%'), 'delete old mock games')

  // 1. users
  const { data: list, error: listErr } = await sb.auth.admin.listUsers({ perPage: 1000 })
  if (listErr) throw listErr
  const userIds: string[] = []
  for (let i = 0; i < 4; i++) {
    const email = `mock${i + 1}@fantasy.test`
    let u = list?.users.find((x) => x.email === email)
    if (!u) {
      const { data, error } = await sb.auth.admin.createUser({ email, password: PASSWORD, email_confirm: true })
      if (error) throw error
      u = data.user
    }
    userIds.push(u.id)
  }

  // 2. league + teams
  const league = ok(
    await sb.from('leagues').insert({
      name: LEAGUE_NAME,
      commissioner_id: userIds[0],
      season: '2026-27',
      season_start: days[0],
      season_end: addDays(days[0], 150),
      max_teams: 4,
      weekly_transaction_limit: 7,
    }).select('id').single(),
    'insert league',
  )
  const teams = ok(
    await sb.from('teams').insert(
      TEAM_NAMES.map((name, i) => ({ league_id: league.id, user_id: userIds[i], name })),
    ).select('id, name, user_id'),
    'insert teams',
  )
  teams.sort((a, b) => userIds.indexOf(a.user_id) - userIds.indexOf(b.user_id))

  // 3. players
  const dbPlayers = ok(
    await sb.from('players').upsert(
      PLAYERS.map(([id, full_name, nba_team, positions]) => ({
        nba_person_id: id, full_name, nba_team, positions, status: 'ACTIVE',
      })),
      { onConflict: 'nba_person_id' },
    ).select('id, nba_person_id, nba_team, positions'),
    'upsert players',
  )
  const order = new Map(PLAYERS.map((p, i) => [p[0], i]))
  dbPlayers.sort((a, b) => order.get(a.nba_person_id)! - order.get(b.nba_person_id)!)

  // 4. snake draft: 7 players per team, last 2 stay free agents
  const rosters: (typeof dbPlayers)[] = [[], [], [], []]
  for (let i = 0; i < 28; i++) {
    const round = Math.floor(i / 4), pos = i % 4
    rosters[round % 2 === 0 ? pos : 3 - pos].push(dbPlayers[i])
  }
  ok(
    await sb.from('team_players').insert(
      rosters.flatMap((r, t) => r.map((p) => ({ league_id: league.id, team_id: teams[t].id, player_id: p.id }))),
    ),
    'insert team_players',
  )

  // 5. daily rosters (greedy slotting: PG,SG,SF,PF,C -> UTIL -> BN)
  const rosterRows: Record<string, unknown>[] = []
  rosters.forEach((r, t) => {
    const rest = [...r]
    const slots: { p: (typeof r)[number]; slot: string }[] = []
    for (const s of ['PG', 'SG', 'SF', 'PF', 'C']) {
      const i = rest.findIndex((p) => p.positions.includes(s))
      if (i >= 0) slots.push({ p: rest.splice(i, 1)[0], slot: s })
    }
    if (rest.length) slots.push({ p: rest.shift()!, slot: 'UTIL' })
    rest.forEach((p) => slots.push({ p, slot: 'BN' }))
    const idx: Record<string, number> = {}
    for (const { p, slot } of slots) {
      const slot_index = idx[slot] ?? 0
      idx[slot] = slot_index + 1
      for (const d of days) {
        rosterRows.push({
          league_id: league.id, team_id: teams[t].id, player_id: p.id,
          game_date: d, slot_position: slot, slot_index,
        })
      }
    }
  })
  ok(await sb.from('daily_rosters').insert(rosterRows), 'insert daily_rosters')

  // 6. games (circle-method pairing among the real teams present) + boxscores
  const nbaTeams = [...new Set(PLAYERS.map((p) => p[2]))].sort()
  const arr: (string | null)[] = [...nbaTeams]
  if (arr.length % 2) arr.push(null)
  const n = arr.length
  const now = Date.now()
  const gameRows: { nba_game_id: string; game_date: string; start_time_utc: string; home_team: string; away_team: string; status: string }[] = []
  days.forEach((date, d) => {
    const rot = [arr[0], ...arr.slice(1).map((_, i, a) => a[(i + d) % a.length])]
    for (let i = 0; i < n / 2; i++) {
      const home = rot[i], away = rot[n - 1 - i]
      if (!home || !away) continue
      const start = nyToUtc(date, i % 2 ? 21 : 19, i % 2 ? 30 : 0)
      const t = Date.parse(start)
      gameRows.push({
        nba_game_id: `MOCK${date.replaceAll('-', '')}${String(i).padStart(2, '0')}`,
        game_date: date,
        start_time_utc: start,
        home_team: home,
        away_team: away,
        status: now > t + 2.5 * 3_600_000 ? 'final' : now >= t ? 'live' : 'scheduled',
      })
    }
  })
  const games = ok(await sb.from('nba_games').insert(gameRows).select('id, nba_game_id, home_team, away_team, status'), 'insert games')

  const statRows: Record<string, unknown>[] = []
  games.forEach((g, gi) => {
    if (g.status === 'scheduled') return
    const f = g.status === 'live' ? 0.5 : 1
    for (const p of dbPlayers) {
      if (p.nba_team !== g.home_team && p.nba_team !== g.away_team) continue
      const rnd = mulberry32(p.nba_person_id * 31 + gi)
      statRows.push({ player_id: p.id, game_id: g.id, ...genStats(p.positions as string[], rnd, f) })
    }
  })
  if (statRows.length) ok(await sb.from('player_game_stats').insert(statRows), 'insert stats')

  // 7. matchups: A vs B, C vs D
  const matchups = ok(
    await sb.from('matchups').insert([
      { league_id: league.id, week_start: days[0], week_end: days[6], team_a_id: teams[0].id, team_b_id: teams[1].id },
      { league_id: league.id, week_start: days[0], week_end: days[6], team_a_id: teams[2].id, team_b_id: teams[3].id },
    ]).select('id'),
    'insert matchups',
  )

  console.log(`✔ league ${league.id}`)
  console.log(`✔ ${games.length} games, ${statRows.length} stat lines, ${rosterRows.length} roster rows`)
  console.log(`✔ login: mock1..4@fantasy.test / ${PASSWORD}`)
  console.log(`✔ try: select get_weekly_matchup_scores('${matchups[0].id}');`)
}

main().catch((e) => {
  console.error(e)
  process.exit(1)
})
