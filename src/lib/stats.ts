export const CATS = [
  { key: 'fg_pct', label: 'FG%', pct: true, lowerBetter: false },
  { key: 'ft_pct', label: 'FT%', pct: true, lowerBetter: false },
  { key: 'tpm', label: '3PM', pct: false, lowerBetter: false },
  { key: 'pts', label: 'PTS', pct: false, lowerBetter: false },
  { key: 'reb', label: 'REB', pct: false, lowerBetter: false },
  { key: 'ast', label: 'AST', pct: false, lowerBetter: false },
  { key: 'stl', label: 'ST', pct: false, lowerBetter: false },
  { key: 'blk', label: 'BLK', pct: false, lowerBetter: false },
  { key: 'tov', label: 'TO', pct: false, lowerBetter: true },
] as const

export type CatKey = (typeof CATS)[number]['key']
export type CatStats = Record<CatKey, number>
export type CatStatsWithGp = CatStats & { gp?: number }

/** raw single-game / summed counting line */
export interface StatLine {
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

export const emptyLine = (): StatLine => ({
  fgm: 0, fga: 0, ftm: 0, fta: 0, tpm: 0, pts: 0, reb: 0, ast: 0, stl: 0, blk: 0, tov: 0,
})

export function sumLines(lines: StatLine[]): StatLine {
  const t = emptyLine()
  for (const l of lines) for (const k of Object.keys(t) as (keyof StatLine)[]) t[k] += l[k] ?? 0
  return t
}

/** FG%/FT% derived from sums (never averaged) */
export function lineToCats(l: StatLine): CatStats {
  return {
    fg_pct: l.fga ? l.fgm / l.fga : 0,
    ft_pct: l.fta ? l.ftm / l.fta : 0,
    tpm: l.tpm, pts: l.pts, reb: l.reb, ast: l.ast, stl: l.stl, blk: l.blk, tov: l.tov,
  }
}

export function fmtStat(key: CatKey, v: number | null | undefined, mode: 'avg' | 'total' = 'avg'): string {
  if (v === null || v === undefined || Number.isNaN(v)) return '-'
  if (key === 'fg_pct' || key === 'ft_pct') {
    const s = v.toFixed(3)
    return v < 1 ? s.slice(1) : s // .475 / 1.000
  }
  return mode === 'avg' ? v.toFixed(1) : String(Math.round(v))
}
