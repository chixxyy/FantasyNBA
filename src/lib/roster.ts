import type { Game, Player, RosterRow } from './types'

export const SLOT_ORDER = ['PG', 'SG', 'G', 'SF', 'PF', 'F', 'C', 'UTIL', 'BN', 'IL'] as const

export const DEFAULT_SLOTS: Record<string, number> = {
  PG: 1, SG: 1, G: 1, SF: 1, PF: 1, F: 1, C: 1, UTIL: 3, BN: 3, IL: 2,
}

export interface SlotDef {
  slot: string
  index: number
  key: string
}

export const slotKey = (slot: string, index: number) => `${slot}:${index}`
export const isStarterSlot = (slot: string) => slot !== 'BN' && slot !== 'IL'

export function buildSlots(cfg: Record<string, number> = DEFAULT_SLOTS): SlotDef[] {
  const out: SlotDef[] = []
  for (const slot of SLOT_ORDER) {
    for (let i = 0; i < (cfg[slot] ?? 0); i++) out.push({ slot, index: i, key: slotKey(slot, i) })
  }
  return out
}

/** Mirror of SQL public.slot_eligible */
export function slotEligible(p: Pick<Player, 'positions' | 'status'>, slot: string): boolean {
  switch (slot) {
    case 'BN':
    case 'UTIL':
      return true
    case 'IL':
      return p.status === 'OUT' || p.status === 'INJ'
    case 'G':
      return p.positions.some((x) => x === 'PG' || x === 'SG')
    case 'F':
      return p.positions.some((x) => x === 'SF' || x === 'PF')
    default:
      return p.positions.includes(slot)
  }
}

export function findGame(p: Pick<Player, 'nba_team'>, games: Game[]): Game | undefined {
  if (!p.nba_team) return undefined
  return games.find(
    (g) => g.status !== 'postponed' && (g.home_team === p.nba_team || g.away_team === p.nba_team),
  )
}

/** Mirror of SQL public.is_player_locked (client-side UX only; DB is authoritative) */
export function isLocked(p: Pick<Player, 'nba_team'>, games: Game[], now: number): boolean {
  const g = findGame(p, games)
  return !!g && (Date.parse(g.start_time_utc) <= now || g.status !== 'scheduled')
}

export function opponentLabel(p: Pick<Player, 'nba_team'>, g: Game): string {
  return g.home_team === p.nba_team ? `vs ${g.away_team}` : `@ ${g.home_team}`
}

/**
 * Compute optimal daily lineup maximizing active (playing & non-OUT/INJ) starters
 * using Kuhn's bipartite matching. Locked players stay untouched in their slots.
 */
export function computeAutoLineup(
  rows: RosterRow[],
  slotDefs: SlotDef[],
  games: Game[],
  now: number,
  ptsById: Record<string, number> = {},
): RosterRow[] {
  const lockedRows = rows.filter((r) => isLocked(r.player, games, now))
  const lockedKeys = new Set(lockedRows.map((r) => slotKey(r.slot, r.index)))
  const freeRows = rows.filter((r) => !isLocked(r.player, games, now))
  const freeSlots = slotDefs.filter((s) => !lockedKeys.has(s.key))

  const starterSlots = freeSlots.filter((s) => isStarterSlot(s.slot))
  const bnSlots = freeSlots.filter((s) => s.slot === 'BN')
  const ilSlots = freeSlots.filter((s) => s.slot === 'IL')

  const isHealthy = (p: Player) => p.status !== 'OUT' && p.status !== 'INJ'
  const hasGame = (p: Player) => !!findGame(p, games)

  // Priority order: playing & healthy -> idle & healthy -> injured (highest pts first)
  const score = (r: RosterRow) =>
    (hasGame(r.player) && isHealthy(r.player) ? 2_000_000 : isHealthy(r.player) ? 1_000_000 : 0) +
    (ptsById[r.player.id] ?? 0) * 100 +
    (isStarterSlot(r.slot) ? 1 : 0)

  const playing = freeRows.filter((r) => hasGame(r.player) && isHealthy(r.player)).sort((a, b) => score(b) - score(a))

  // Kuhn's algorithm: match playing+healthy players to starterSlots
  const matchSlotToPlayer = new Map<number, number>() // slotIdx -> playingIdx
  const dfs = (pIdx: number, seen: boolean[]): boolean => {
    const p = playing[pIdx].player
    for (let sIdx = 0; sIdx < starterSlots.length; sIdx++) {
      if (seen[sIdx] || !slotEligible(p, starterSlots[sIdx].slot)) continue
      seen[sIdx] = true
      const prevP = matchSlotToPlayer.get(sIdx)
      if (prevP === undefined || dfs(prevP, seen)) {
        matchSlotToPlayer.set(sIdx, pIdx)
        return true
      }
    }
    return false
  }

  for (let pIdx = 0; pIdx < playing.length; pIdx++) {
    dfs(pIdx, new Array(starterSlots.length).fill(false))
  }

  const result: RosterRow[] = [...lockedRows]
  const usedPlayers = new Set<string>(lockedRows.map((r) => r.player.id))
  const usedSlots = new Set<string>(lockedKeys)

  for (const [sIdx, pIdx] of matchSlotToPlayer.entries()) {
    const s = starterSlots[sIdx]
    const r = playing[pIdx]
    result.push({ player: r.player, slot: s.slot, index: s.index })
    usedPlayers.add(r.player.id)
    usedSlots.add(s.key)
  }

  // Remaining unlocked players: injured -> IL (up to 2) -> BN -> leftover starter slots; then idle healthy -> BN -> starter
  const restAll = freeRows.filter((r) => !usedPlayers.has(r.player.id))
  const restInjured = restAll.filter((r) => !isHealthy(r.player)).sort((a, b) => score(b) - score(a))
  const restIdle = restAll.filter((r) => isHealthy(r.player)).sort((a, b) => score(b) - score(a))
  const availStarter = starterSlots.filter((s) => !usedSlots.has(s.key))
  const availBn = [...bnSlots]
  const availIl = [...ilSlots]

  for (const r of [...restInjured, ...restIdle]) {
    let target: SlotDef | undefined
    if (!isHealthy(r.player) && availIl.length) {
      target = availIl.shift()
    } else if (availBn.length) {
      target = availBn.shift()
    } else if (availStarter.length) {
      // pick first eligible starter slot
      const i = availStarter.findIndex((s) => slotEligible(r.player, s.slot))
      if (i >= 0) target = availStarter.splice(i, 1)[0]
    }
    if (!target) {
      // fallback to any remaining free slot the player is eligible for
      const any = [...availBn, ...availIl, ...availStarter].find((s) => slotEligible(r.player, s.slot))
      target = any ?? { slot: r.slot, index: r.index, key: slotKey(r.slot, r.index) }
    }
    result.push({ player: r.player, slot: target.slot, index: target.index })
  }

  return result
}
