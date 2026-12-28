import { createRouter, createWebHistory } from 'vue-router'
import { useAuthStore } from '@/stores/auth'
import { useLeagueStore } from '@/stores/league'

export const router = createRouter({
  history: createWebHistory(),
  routes: [
    { path: '/', redirect: '/team' },
    { path: '/login', name: 'login', component: () => import('@/views/LoginView.vue'), meta: { public: true } },
    { path: '/lobby', name: 'lobby', component: () => import('@/views/LobbyView.vue') },
    { path: '/draft', name: 'draft', component: () => import('@/views/DraftView.vue') },
    { path: '/salary-cap', name: 'salary-cap', component: () => import('@/views/SalaryCapView.vue') },
    { path: '/cap-overview', name: 'cap-overview', component: () => import('@/views/SalaryCapOverviewView.vue') },
    { path: '/pickem', name: 'pickem', component: () => import('@/views/PickemView.vue') },
    { path: '/team', name: 'team', component: () => import('@/views/MyTeamView.vue') },
    { path: '/matchup', name: 'matchup', component: () => import('@/views/MatchupView.vue') },
    { path: '/players', name: 'players', component: () => import('@/views/PlayersView.vue') },
    { path: '/trade', name: 'trade', component: () => import('@/views/TradeView.vue') },
    { path: '/standings', name: 'standings', component: () => import('@/views/StandingsView.vue') },
  ],
})

router.beforeEach(async (to) => {
  const auth = useAuthStore()
  await auth.init()
  if (!to.meta.public && !auth.user) return { name: 'login', query: { next: to.fullPath } }
  if (to.name === 'login' && auth.user) return { name: 'team' }
  if (auth.user) {
    const lg = useLeagueStore()
    await lg.ensureLoaded()
    if (!lg.team && to.name !== 'lobby') return { name: 'lobby' }
    if (
      lg.league &&
      lg.league.draft_status !== 'completed' &&
      to.name !== 'draft' &&
      to.name !== 'lobby'
    ) {
      return { name: 'draft' }
    }
    if (lg.league && lg.league.draft_status === 'completed') {
      if (to.name === 'draft') {
        const dest = lg.league.game_mode === 'salary_cap' ? 'salary-cap' : lg.league.game_mode === 'pickem' ? 'pickem' : 'team'
        return { name: dest }
      }
      if (lg.league.game_mode === 'pickem' && to.name !== 'pickem' && to.name !== 'lobby') {
        return { name: 'pickem' }
      }
      if (lg.league.game_mode !== 'pickem' && to.name === 'pickem') {
        return { name: lg.league.game_mode === 'salary_cap' ? 'salary-cap' : 'team' }
      }
      if (lg.league.game_mode === 'salary_cap' && (to.name === 'team' || to.name === 'players' || to.name === 'trade')) {
        return { name: 'salary-cap' }
      }
      if (lg.league.game_mode !== 'salary_cap' && (to.name === 'salary-cap' || to.name === 'cap-overview')) {
        return { name: 'team' }
      }
    }
  }
})
