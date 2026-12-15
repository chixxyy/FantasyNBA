import { defineStore } from 'pinia'
import { computed, ref } from 'vue'
import { supabase } from '@/lib/supabase'
import { nowMs } from '@/lib/clock'
import { nyToday } from '@/lib/dates'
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
  const sortKey = ref<SortKey>('pts')
  const desc = ref(true)
  const page = ref(0)

  const players = ref<FreeAgent[]>([])
  const hasMore = ref(false)
  const loading = ref(false)
  const error = ref<string | null>(null)
  const notice = ref<string | null>(null)
  const adding = ref(false)

  const mine = ref<MyPlayer[]>([])
  const isFull = computed(() => mine.value.length >= (league.league?.roster_max ?? 15))
  let seq = 0

  async function fetchPlayers() {
    const lg = league.league
    if (!lg) return
    const my = ++seq
    loading.value = true
    error.value = null
    const { data, error: e } = await supabase.rpc('get_free_agents', {
      p_league_id: lg.id,
      p_search: search.value || null,
      p_position: position.value || null,
      p_days: period.value === 'season' ? null : period.value === 'l7' ? 7 : 14,
      p_sort: sortKey.value,
      p_desc: desc.value,
      p_limit: PAGE_SIZE + 1,
      p_offset: page.value * PAGE_SIZE,
    })
    if (my !== seq) return
    loading.value = false
    if (e) {
      error.value = errMsg(e)
      return
    }
    const list = (data ?? []) as FreeAgent[]
    hasMore.value = list.length > PAGE_SIZE
    players.value = list.slice(0, PAGE_SIZE)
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
    await supabase.rpc('materialize_my_roster', { p_team_id: team.id, p_date: today })
    const [r, g] = await Promise.all([
      supabase
        .from('daily_rosters')
        .select('slot_position, player:players(*)')
        .eq('team_id', team.id)
        .eq('game_date', today),
      supabase.from('nba_games').select('*').eq('game_date', today),
    ])
    if (r.error) throw r.error
    if (g.error) throw g.error
    const games = g.data as Game[]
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
    notice.value = '交易完成！'
    useRosterStore().invalidate()
    await Promise.all([fetchPlayers(), loadMine()])
    return true
  }

  return {
    search, position, period, sortKey, desc, page, players, hasMore, loading, error, notice,
    adding, mine, isFull, init, fetchPlayers, refilter, setSort, goPage, loadMine, addPlayer,
  }
})
