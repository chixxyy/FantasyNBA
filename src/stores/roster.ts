import { defineStore } from 'pinia'
import { computed, ref } from 'vue'
import { supabase } from '@/lib/supabase'
import { nowMs } from '@/lib/clock'
import { addDays, nyToday } from '@/lib/dates'
import { errMsg } from '@/lib/errors'
import {
  buildSlots,
  computeAutoLineup,
  findGame,
  isLocked,
  isStarterSlot,
  slotEligible,
  slotKey,
  DEFAULT_SLOTS,
  type SlotDef,
} from '@/lib/roster'
import { lineToCats, type CatStatsWithGp, type StatLine } from '@/lib/stats'
import type { Game, Player, RosterRow } from '@/lib/types'
import { useLeagueStore } from './league'

export type StatMode = 'today' | 'season' | 'l7' | 'l14'

export const useRosterStore = defineStore('roster', () => {
  const league = useLeagueStore()

  const date = ref(nyToday())
  const rows = ref<RosterRow[]>([])
  const games = ref<Game[]>([])
  const stats = ref<Record<string, CatStatsWithGp | undefined>>({})
  const statMode = ref<StatMode>('season')
  const selectedId = ref<string | null>(null)
  const loading = ref(false)
  const saving = ref(false)
  const lastUpdated = ref<number | null>(null)
  const error = ref<string | null>(null)
  const notice = ref<string | null>(null)
  let noticeTimer: ReturnType<typeof setTimeout> | undefined
  let seq = 0

  function setNotice(msg: string | null) {
    clearTimeout(noticeTimer)
    notice.value = msg
    if (msg) {
      noticeTimer = setTimeout(() => {
        if (notice.value === msg) notice.value = null
      }, 3500)
    }
  }

  // Client-side caches to minimize Supabase API calls
  const dayCache = new Map<string, { rows: RosterRow[]; games: Game[] }>()
  const statCache = new Map<string, Record<string, CatStatsWithGp | undefined>>()
  const weekGamesByDate = ref<Record<string, Game[]>>({})
  let weekGamesKey = ''

  const today = computed(() => nyToday(new Date(nowMs.value)))
  const maxDate = computed(() => addDays(today.value, 7))
  const readOnly = computed(() => date.value < today.value || !!league.league?.is_archived)
  const draftReady = computed(() => league.league?.draft_status === 'completed')

  const slotDefs = computed<SlotDef[]>(() => {
    const base = buildSlots(league.league?.roster_slots ?? DEFAULT_SLOTS)
    const keys = new Set(base.map((s) => s.key))
    const extra = rows.value
      .filter((r) => !keys.has(slotKey(r.slot, r.index)))
      .map((r) => ({ slot: r.slot, index: r.index, key: slotKey(r.slot, r.index) }))
      .sort((a, b) => a.index - b.index)
    if (!extra.length) return base
    let lastBn = -1
    for (let i = base.length - 1; i >= 0; i--) {
      if (base[i].slot === 'BN') {
        lastBn = i
        break
      }
    }
    if (lastBn >= 0) {
      return [...base.slice(0, lastBn + 1), ...extra, ...base.slice(lastBn + 1)]
    }
    return [...base, ...extra]
  })
  const rowByKey = computed(() => new Map(rows.value.map((r) => [slotKey(r.slot, r.index), r])))
  const selectedRow = computed(() => rows.value.find((r) => r.player.id === selectedId.value) ?? null)

  const locked = (p: Player) => readOnly.value || isLocked(p, games.value, nowMs.value)
  const canSelect = (r: RosterRow) => !readOnly.value && !locked(r.player)

  /** slot keys the selected player can legally move/swap into */
  const legalTargets = computed(() => {
    const out = new Set<string>()
    const sel = selectedRow.value
    if (!sel) return out
    const selKey = slotKey(sel.slot, sel.index)
    for (const s of slotDefs.value) {
      if (s.key === selKey || !slotEligible(sel.player, s.slot)) continue
      const occ = rowByKey.value.get(s.key)
      if (occ && (locked(occ.player) || !slotEligible(occ.player, sel.slot))) continue
      out.add(s.key)
    }
    return out
  })

  function invalidate() {
    dayCache.clear()
    statCache.clear()
    weekGamesKey = ''
  }

  async function loadWeekGames(force = false) {
    const start = today.value
    if (!force && weekGamesKey === start) return
    const end = maxDate.value
    const { data, error: e } = await supabase
      .from('nba_games')
      .select('*')
      .gte('game_date', start)
      .lte('game_date', end)
    if (e) throw e
    const grouped: Record<string, Game[]> = {}
    for (let i = 0; i <= 7; i++) grouped[addDays(start, i)] = []
    for (const g of (data ?? []) as Game[]) {
      ;(grouped[g.game_date] ??= []).push(g)
    }
    weekGamesByDate.value = grouped
    weekGamesKey = start
  }

  const weekDensity = computed(() => {
    const team = league.team
    if (!team || !rows.value.length || weekGamesKey !== today.value) return []
    const baseRows = dayCache.get(`${team.id}|${today.value}`)?.rows ?? rows.value
    const healthy = baseRows.filter((r) => r.player.status !== 'OUT' && r.player.status !== 'INJ')
    const capacity = slotDefs.value.filter((s) => isStarterSlot(s.slot)).length
    return Array.from({ length: 8 }, (_, i) => {
      const d = addDays(today.value, i)
      const dayGames = weekGamesByDate.value[d] ?? []
      const playing = healthy.filter((r) => !!findGame(r.player, dayGames)).length
      return { date: d, totalGames: dayGames.length, playing, capacity }
    })
  })

  async function load(force = false, silent = false) {
    const team = league.team
    if (!team || !draftReady.value) return
    const my = ++seq
    error.value = null
    if (!silent) notice.value = null
    if (!silent) selectedId.value = null

    const d = date.value
    const dKey = `${team.id}|${d}`

    try {
      const cached = !force ? dayCache.get(dKey) : undefined
      if (cached) {
        rows.value = cached.rows
        games.value = cached.games
      } else {
        if (!silent) loading.value = true
        const { data, error: e } = await supabase.rpc('get_my_roster_bundle', {
          p_team_id: team.id,
          p_date: d,
        })
        if (e) throw e
        if (my !== seq) return
        const bundle = data as {
          rows: { slot_position: string; slot_index: number; player: Player }[]
          games: Game[]
        }
        const parsedRows = (bundle.rows ?? []).map((x) => ({
          player: x.player,
          slot: x.slot_position,
          index: x.slot_index,
        }))
        const parsedGames = bundle.games ?? []
        dayCache.set(dKey, { rows: parsedRows, games: parsedGames })
        rows.value = parsedRows
        games.value = parsedGames
      }

      await Promise.all([loadStats(my, force), loadWeekGames(force)])
      if (my === seq) lastUpdated.value = Date.now()
    } catch (e) {
      if (my === seq) error.value = errMsg(e)
    } finally {
      if (my === seq) loading.value = false
    }
  }

  async function loadStats(my = seq, force = false) {
    const team = league.team
    if (!team) return
    const sKey =
      statMode.value === 'today'
        ? `${team.id}|today|${date.value}`
        : `${team.id}|${statMode.value}`

    if (!force && statCache.has(sKey)) {
      stats.value = statCache.get(sKey)!
      return
    }

    const ids = rows.value.map((r) => r.player.id)
    const next: Record<string, CatStatsWithGp | undefined> = {}
    if (ids.length) {
      if (statMode.value === 'today') {
        const { data, error: e } = await supabase
          .from('player_game_stats')
          .select('*, game:nba_games!inner(game_date)')
          .eq('game.game_date', date.value)
          .in('player_id', ids)
        if (e) throw e
        for (const l of (data ?? []) as (StatLine & { player_id: string })[]) {
          next[l.player_id] = { ...lineToCats(l), gp: 1 }
        }
      } else {
        const days = statMode.value === 'season' ? null : statMode.value === 'l7' ? 7 : 14
        const { data, error: e } = await supabase.rpc('player_period_stats', {
          p_days: days,
          p_player_ids: ids,
        })
        if (e) throw e
        for (const s of (data ?? []) as (CatStatsWithGp & { player_id: string })[]) next[s.player_id] = s
      }
    }
    if (my === seq) {
      statCache.set(sKey, next)
      stats.value = next
    }
  }

  async function setStatMode(m: StatMode) {
    statMode.value = m
    try {
      await loadStats()
    } catch (e) {
      error.value = errMsg(e)
    }
  }

  async function setDate(d: string) {
    if (d > maxDate.value) d = maxDate.value
    date.value = d
    await load()
  }

  async function onSlotClick(def: SlotDef) {
    const occ = rowByKey.value.get(def.key)
    if (selectedId.value) {
      if (occ?.player.id === selectedId.value) {
        selectedId.value = null
        return
      }
      if (legalTargets.value.has(def.key)) return move(def)
    }
    if (occ && canSelect(occ)) selectedId.value = occ.player.id
  }

  async function move(def: SlotDef) {
    const team = league.team
    const sel = selectedRow.value
    if (!team || !sel) return
    const occ = rowByKey.value.get(def.key)
    const prev = rows.value
    const next = prev.map((r) =>
      r === sel
        ? { ...r, slot: def.slot, index: def.index }
        : r === occ
          ? { ...r, slot: sel.slot, index: sel.index }
          : r,
    )
    rows.value = next
    selectedId.value = null
    saving.value = true
    error.value = null
    notice.value = null
    const { error: e } = await supabase.rpc('save_lineup', {
      p_team_id: team.id,
      p_date: date.value,
      p_lineup: next.map((r) => ({ player_id: r.player.id, slot_position: r.slot, slot_index: r.index })),
    })
    saving.value = false
    if (e) {
      rows.value = prev
      error.value = errMsg(e)
      await load(true)
    } else {
      // Update local cache without refetching
      dayCache.set(`${team.id}|${date.value}`, { rows: next, games: games.value })
    }
  }

  async function autoArrange() {
    const team = league.team
    if (!team || readOnly.value || !rows.value.length) return
    const ptsById: Record<string, number> = {}
    for (const [id, st] of Object.entries(stats.value)) {
      if (st?.pts !== undefined) ptsById[id] = st.pts
    }
    const prev = rows.value
    const next = computeAutoLineup(prev, slotDefs.value, games.value, nowMs.value, ptsById)

    const prevMap = new Map(prev.map((r) => [r.player.id, slotKey(r.slot, r.index)]))
    const changed = next.some((r) => prevMap.get(r.player.id) !== slotKey(r.slot, r.index))
    const activeCount = next.filter((r) => isStarterSlot(r.slot)).length

    selectedId.value = null
    error.value = null
    if (!changed) {
      setNotice(`目前已經是最佳先發陣容（${activeCount} 位先發）。`)
      return
    }

    rows.value = next
    saving.value = true
    notice.value = null
    const { error: e } = await supabase.rpc('save_lineup', {
      p_team_id: team.id,
      p_date: date.value,
      p_lineup: next.map((r) => ({ player_id: r.player.id, slot_position: r.slot, slot_index: r.index })),
    })
    saving.value = false
    if (e) {
      rows.value = prev
      error.value = errMsg(e)
      await load(true)
    } else {
      dayCache.set(`${team.id}|${date.value}`, { rows: next, games: games.value })
      setNotice(`已自動排好先發陣容（共 ${activeCount} 位先發）。`)
    }
  }

  async function autoArrangeWeek() {
    const team = league.team
    if (!team || !draftReady.value) return
    const ptsById: Record<string, number> = {}
    for (const [id, st] of Object.entries(stats.value)) {
      if (st?.pts !== undefined) ptsById[id] = st.pts
    }

    const baseToday = today.value
    const targetDates = Array.from({ length: 8 }, (_, i) => addDays(baseToday, i))

    selectedId.value = null
    error.value = null
    notice.value = null
    saving.value = true

    try {
      // 1. Fetch only dates not already in dayCache (parallel)
      const missingDates = targetDates.filter((d) => !dayCache.has(`${team.id}|${d}`))
      if (missingDates.length) {
        const fetched = await Promise.all(
          missingDates.map(async (d) => {
            const { data, error: e } = await supabase.rpc('get_my_roster_bundle', {
              p_team_id: team.id,
              p_date: d,
            })
            if (e) throw e
            const bundle = data as {
              rows: { slot_position: string; slot_index: number; player: Player }[]
              games: Game[]
            }
            return {
              d,
              rows: (bundle.rows ?? []).map((x) => ({
                player: x.player,
                slot: x.slot_position,
                index: x.slot_index,
              })),
              games: bundle.games ?? [],
            }
          }),
        )
        for (const item of fetched) {
          dayCache.set(`${team.id}|${item.d}`, { rows: item.rows, games: item.games })
        }
      }

      // 2. Compute optimal lineup per day; only save dates that actually changed
      const updates: { d: string; next: RosterRow[]; games: Game[] }[] = []
      for (const d of targetDates) {
        const cached = dayCache.get(`${team.id}|${d}`)
        if (!cached || !cached.rows.length) continue
        const next = computeAutoLineup(cached.rows, slotDefs.value, cached.games, nowMs.value, ptsById)
        const prevMap = new Map(cached.rows.map((r) => [r.player.id, slotKey(r.slot, r.index)]))
        const changed = next.some((r) => prevMap.get(r.player.id) !== slotKey(r.slot, r.index))
        if (changed) updates.push({ d, next, games: cached.games })
      }

      if (!updates.length) {
        setNotice('今日起未來 7 天都已經是最佳先發陣容！')
        return
      }

      await Promise.all(
        updates.map(async ({ d, next, games: g }) => {
          const { error: e } = await supabase.rpc('save_lineup', {
            p_team_id: team.id,
            p_date: d,
            p_lineup: next.map((r) => ({ player_id: r.player.id, slot_position: r.slot, slot_index: r.index })),
          })
          if (e) throw e
          dayCache.set(`${team.id}|${d}`, { rows: next, games: g })
        }),
      )

      // Refresh current view from updated cache
      const cur = dayCache.get(`${team.id}|${date.value}`)
      if (cur) {
        rows.value = cur.rows
        games.value = cur.games
      }
      setNotice(`已完成今日與未來 7 天智能排陣（共更新 ${updates.length} 天）。`)
    } catch (e) {
      error.value = errMsg(e)
      await load(true)
    } finally {
      saving.value = false
    }
  }

  async function dropPlayer(playerId: string, playerName: string): Promise<boolean> {
    const team = league.team
    if (!team) return false
    saving.value = true
    error.value = null
    try {
      const { error: e } = await supabase.rpc('drop_player', {
        p_team_id: team.id,
        p_player_id: playerId,
      })
      if (e) throw e
      invalidate()
      await load(true)
      setNotice(`已解約 ${playerName}（已釋出至自由市場）。`)
      return true
    } catch (e) {
      error.value = errMsg(e)
      return false
    } finally {
      saving.value = false
    }
  }

  return {
    date, rows, games, stats, statMode, selectedId, loading, saving, lastUpdated, error, notice, setNotice,
    today, maxDate, readOnly, draftReady, slotDefs, rowByKey, legalTargets, weekDensity,
    locked, canSelect, invalidate, load, setDate, setStatMode, onSlotClick, autoArrange, autoArrangeWeek, dropPlayer,
  }
})
