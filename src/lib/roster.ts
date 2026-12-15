import type { Game, Player } from './types'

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
