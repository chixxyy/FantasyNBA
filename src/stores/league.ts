import { defineStore } from 'pinia'
import { computed, ref } from 'vue'
import { supabase } from '@/lib/supabase'
import { useAuthStore } from './auth'
import type { League, Team } from '@/lib/types'

export interface MyEntry {
  team: Team
  league: League
}

const STORAGE_KEY = 'fantasy_active_team_id'

export const useLeagueStore = defineStore('league', () => {
  const auth = useAuthStore()
  const entries = ref<MyEntry[]>([])
  const activeTeamId = ref<string | null>(localStorage.getItem(STORAGE_KEY))
  const loadedFor = ref<string | null>(null)

  const current = computed(() => entries.value.find((e) => e.team.id === activeTeamId.value) ?? entries.value[0] ?? null)
  const team = computed(() => current.value?.team ?? null)
  const league = computed(() => current.value?.league ?? null)
  const isCommissioner = computed(() => !!auth.user && league.value?.commissioner_id === auth.user.id)

  async function refresh() {
    const uid = auth.user?.id
    if (!uid) {
      entries.value = []
      loadedFor.value = null
      return
    }
    const { data, error } = await supabase
      .from('teams')
      .select('*, league:leagues(*)')
      .eq('user_id', uid)
      .order('created_at', { ascending: false })
    if (error) throw error

    entries.value = (data as unknown as (Team & { league: League })[]).map(({ league: l, ...t }) => ({
      team: t,
      league: l,
    }))
    if (entries.value.length && !entries.value.some((e) => e.team.id === activeTeamId.value)) {
      activeTeamId.value = entries.value[0].team.id
      localStorage.setItem(STORAGE_KEY, activeTeamId.value)
    }
    loadedFor.value = uid
  }

  async function ensureLoaded() {
    const uid = auth.user?.id
    if (!uid) {
      entries.value = []
      loadedFor.value = null
      return
    }
    if (loadedFor.value === uid) return
    await refresh()
  }

  function selectTeam(teamId: string) {
    activeTeamId.value = teamId
    localStorage.setItem(STORAGE_KEY, teamId)
  }

  return { entries, team, league, isCommissioner, ensureLoaded, refresh, selectTeam }
})
