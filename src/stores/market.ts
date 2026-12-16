import { defineStore } from 'pinia'
import { computed, ref } from 'vue'
import { supabase } from '@/lib/supabase'
import { nowMs } from '@/lib/clock'
import { addDays, mondayOf, nyToday } from '@/lib/dates'
import { errMsg } from '@/lib/errors'
import { isLocked } from '@/lib/roster'
import type { CatKey } from '@/lib/stats'
import type { Game, Player } from '@/lib/types'
import { useLeagueStore } from './league'
import { useRosterStore } from './roster'

export type Period = 'season' | 'l7' | 'l14'
export type SortKey = CatKey | 'full_name' | 'gp'

export interface FreeAgent extends Player {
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

export interface MyPlayer {
  player: Player
  slot: string
  locked: boolean
}

export const PAGE_SIZE = 15

export const useMarketStore = defineStore('market', () => {
  const league = useLeagueStore()

  const search = ref('')
  const position = ref('') // '' = All
  const period = ref<Period>('season')
  const scheduleFilter = ref<'all' | 'today' | 'tomorrow'>('all')
  const sortKey = ref<SortKey>('pts')
  const desc = ref(true)
  const page = ref(0)

  const players = ref<FreeAgent[]>([])
  const hasMore = ref(false)
  const scheduleTeams = ref<{ today: Set<string>; tomorrow: Set<string> } | null>(null)
  const loading = ref(false)
  const error = ref<string | null>(null)
  const notice = ref<string | null>(null)
  const adding = ref(false)
  let noticeTimer: ReturnType<typeof setTimeout> | undefined

  function setNotice(msg: string | null) {
    clearTimeout(noticeTimer)
    notice.value = msg
    if (msg) {
      noticeTimer = setTimeout(() => {
        if (notice.value === msg) notice.value = null
      }, 3500)
    }
  }

  const mine = ref<MyPlayer[]>([])
  const weeklyAdds = ref(0)
  const isFull = computed(() => mine.value.length >= (league.league?.roster_max ?? 15))
  const weeklyLimit = computed(() => league.league?.weekly_transaction_limit ?? null)
  const remainingAdds = computed(() =>
    weeklyLimit.value === null ? null : Math.max(0, weeklyLimit.value - weeklyAdds.value),
  )
  let seq = 0

  async function ensureScheduleTeams() {
    if (scheduleTeams.value) return scheduleTeams.value
    const today = nyToday()
    const tomorrow = addDays(today, 1)
    const { data, error: e } = await supabase
      .from('nba_games')
      .select('game_date, home_team, away_team')
      .in('game_date', [today, tomorrow])
      .neq('status', 'postponed')
    if (e) throw e
    const tSet = new Set<string>()
    const mSet = new Set<string>()
    for (const g of (data ?? []) as { game_date: string; home_team: string; away_team: string }[]) {
      const target = g.game_date === today ? tSet : mSet
      target.add(g.home_team)
      target.add(g.away_team)
    }
    scheduleTeams.value = { today: tSet, tomorrow: mSet }
    return scheduleTeams.value
  }

  async function fetchPlayers() {
    const lg = league.league
    if (!lg) return
    const my = ++seq
    loading.value = true
    error.value = null
    try {
      const filteringSched = scheduleFilter.value !== 'all'
      const sched = filteringSched ? await ensureScheduleTeams() : null
      const { data, error: e } = await supabase.rpc('get_free_agents', {
        p_league_id: lg.id,
        p_search: search.value || null,
        p_position: position.value || null,
        p_days: period.value === 'season' ? null : period.value === 'l7' ? 7 : 14,
        p_sort: sortKey.value,
        p_desc: desc.value,
        p_limit: filteringSched ? 200 : PAGE_SIZE + 1,
        p_offset: filteringSched ? 0 : page.value * PAGE_SIZE,
      })
      if (my !== seq) return
      if (e) throw e
      let list = (data ?? []) as FreeAgent[]
      if (filteringSched && sched) {
        const set = scheduleFilter.value === 'today' ? sched.today : sched.tomorrow
        list = list.filter((p) => p.nba_team && set.has(p.nba_team))
        const start = page.value * PAGE_SIZE
        hasMore.value = list.length > start + PAGE_SIZE
        players.value = list.slice(start, start + PAGE_SIZE)
      } else {
        hasMore.value = list.length > PAGE_SIZE
        players.value = list.slice(0, PAGE_SIZE)
      }
    } catch (e) {
      if (my === seq) error.value = errMsg(e)
    } finally {
      if (my === seq) loading.value = false
    }
  }

  /** any filter change resets paging */
  function refilter() {
    page.value = 0
    return fetchPlayers()
  }

  function setSort(key: SortKey) {
    if (sortKey.value === key) desc.value = !desc.value
    else {
      sortKey.value = key
      desc.value = key !== 'tov' && key !== 'full_name' // TO: fewer is better
    }
    return refilter()
  }

  function goPage(n: number) {
    page.value = Math.max(0, n)
    return fetchPlayers()
  }

  async function loadMine() {
    const team = league.team
    if (!team) return
    const today = nyToday()
    const weekStart = mondayOf(today)
    await supabase.rpc('materialize_my_roster', { p_team_id: team.id, p_date: today })
    const [r, g, tx] = await Promise.all([
      supabase
        .from('daily_rosters')
        .select('slot_position, player:players(*)')
        .eq('team_id', team.id)
        .eq('game_date', today),
      supabase.from('nba_games').select('*').eq('game_date', today),
      supabase
        .from('transactions')
        .select('id', { count: 'exact', head: true })
        .eq('team_id', team.id)
        .eq('type', 'add')
        .gte('game_date', weekStart),
    ])
    if (r.error) throw r.error
    if (g.error) throw g.error
    if (tx.error) throw tx.error
    const games = g.data as Game[]
    weeklyAdds.value = tx.count ?? 0
    mine.value = (r.data as unknown as { slot_position: string; player: Player }[]).map((x) => ({
      player: x.player,
      slot: x.slot_position,
      locked: isLocked(x.player, games, nowMs.value),
    }))
  }

  async function init() {
    try {
      await Promise.all([loadMine(), fetchPlayers()])
    } catch (e) {
      error.value = errMsg(e)
    }
  }

  async function addPlayer(addId: string, dropId: string | null): Promise<boolean> {
    const team = league.team
    if (!team) return false
    adding.value = true
    error.value = null
    notice.value = null
    const { error: e } = await supabase.rpc('add_drop_player', {
      p_team_id: team.id,
      p_add_player_id: addId,
      p_drop_player_id: dropId,
    })
    adding.value = false
    if (e) {
      error.value = errMsg(e)
      await Promise.all([fetchPlayers(), loadMine().catch(() => {})]) // state may be stale (e.g. someone else signed him)
      return false
    }
    setNotice('交易完成！')
    useRosterStore().invalidate()
    await Promise.all([fetchPlayers(), loadMine()])
    return true
  }

  return {
    search, position, period, scheduleFilter, sortKey, desc, page, players, hasMore, loading, error, notice,
    adding, mine, isFull, weeklyAdds, weeklyLimit, remainingAdds,
    init, fetchPlayers, refilter, setSort, goPage, loadMine, addPlayer,
  }
})
