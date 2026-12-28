<script setup lang="ts">
import { computed, ref, watch } from 'vue'
import { useRoute, useRouter } from 'vue-router'
import GuideModal from '@/components/GuideModal.vue'
import { useAuthStore } from '@/stores/auth'
import { useLeagueStore } from '@/stores/league'

const GUIDE_KEY = 'fantasy_guide_seen_v1'
const auth = useAuthStore()
const league = useLeagueStore()
const route = useRoute()
const router = useRouter()
const showGuide = ref(false)
const guideSeen = ref(!!localStorage.getItem(GUIDE_KEY))

function openGuide() {
  localStorage.setItem(GUIDE_KEY, '1')
  guideSeen.value = true
  showGuide.value = true
}

function closeGuide() {
  localStorage.setItem(GUIDE_KEY, '1')
  guideSeen.value = true
  showGuide.value = false
}

const links = computed(() => {
  if (!league.league) return [{ to: '/lobby', label: '大廳', full: '聯盟大廳', icon: '🏟️' }]
  if (league.league.draft_status !== 'completed') {
    return [
      { to: '/draft', label: '選秀', full: '選秀室', icon: '🎯' },
      { to: '/lobby', label: '大廳', full: '聯盟大廳', icon: '🏟️' },
    ]
  }
  if (league.league.game_mode === 'pickem') {
    return [
      { to: '/pickem', label: '預測', full: '勝場預測', icon: '🎯' },
      { to: '/lobby', label: '大廳', full: '聯盟大廳', icon: '🏟️' },
    ]
  }
  if (league.league.game_mode === 'salary_cap') {
    return [
      { to: '/salary-cap', label: '組隊', full: '薪資組隊', icon: '💰' },
      { to: '/cap-overview', label: '總覽', full: '聯盟總覽', icon: '📊' },
      { to: '/matchup', label: '對戰', full: '本週對戰', icon: '⚔️' },
      { to: '/standings', label: '戰績', full: '戰績榜', icon: '🏆' },
      { to: '/lobby', label: '大廳', full: '聯盟大廳', icon: '🏟️' },
    ]
  }
  return [
    { to: '/team', label: '球隊', full: '我的球隊', icon: '🏀' },
    { to: '/matchup', label: '對戰', full: '本週對戰', icon: '⚔️' },
    { to: '/players', label: '市場', full: '自由市場', icon: '🔍' },
    { to: '/trade', label: '交易', full: '球員交易', icon: '🔄' },
    { to: '/standings', label: '戰績', full: '戰績榜', icon: '🏆' },
    { to: '/lobby', label: '大廳', full: '聯盟大廳', icon: '🏟️' },
  ]
})

function onSwitch(e: Event) {
  const tid = (e.target as HTMLSelectElement).value
  league.selectTeam(tid)
  const lg = league.league
  let target = route.path
  if (!lg || lg.draft_status !== 'completed') {
    target = '/draft'
  } else if (lg.game_mode === 'pickem') {
    target = '/pickem'
  } else if (lg.game_mode === 'salary_cap') {
    if (['/team', '/players', '/trade', '/draft', '/pickem'].includes(target)) target = '/salary-cap'
  } else {
    if (['/salary-cap', '/cap-overview', '/draft', '/pickem'].includes(target)) target = '/team'
  }
  window.location.assign(target)
}

async function logout() {
  await auth.signOut()
  router.push('/login')
}
</script>

<template>
  <header class="sticky top-0 z-30 border-b border-white/10 bg-nav/95 text-white backdrop-blur-md">
    <div class="mx-auto flex max-w-[1200px] items-center gap-2 px-3 py-2 sm:gap-4 sm:px-4 sm:py-0">
      <span class="flex shrink-0 items-center gap-1.5 text-sm font-black tracking-tight sm:py-3">
        <span class="inline-flex h-6 w-6 items-center justify-center rounded-lg bg-gradient-to-br from-violet-500 to-purple-700 text-xs text-white">🏀</span>
        <span class="bg-gradient-to-r from-white via-slate-100 to-violet-200 bg-clip-text text-transparent">FANTASY NBA</span>
      </span>

      <!-- 桌面頂部導覽列 -->
      <nav v-if="auth.user" class="hidden min-w-0 flex-1 overflow-x-auto sm:flex">
        <RouterLink
          v-for="l in links"
          :key="l.to"
          :to="l.to"
          class="flex items-center gap-1.5 whitespace-nowrap border-b-[3px] border-transparent px-3 py-3 text-sm font-medium text-slate-300 transition-colors hover:text-white"
          active-class="!border-violet-400 !text-white !font-semibold"
        >
          <span>{{ l.full }}</span>
          <span
            v-if="l.to === '/trade' && league.pendingTradesCount > 0"
            class="inline-flex h-4 min-w-4 items-center justify-center rounded-full bg-red-600 px-1 text-[10px] font-bold leading-none text-white"
          >
            {{ league.pendingTradesCount }}
          </span>
        </RouterLink>
      </nav>

      <div v-if="auth.user" class="ml-auto flex shrink-0 items-center gap-1.5 text-xs sm:gap-2">
        <select
          v-if="league.entries.length > 1"
          :value="league.team?.id"
          class="max-w-[120px] truncate rounded border border-gray-600 bg-gray-800 px-1.5 py-1 text-[11px] text-white sm:max-w-[180px] sm:px-2 sm:text-xs"
          @change="onSwitch"
        >
          <option v-for="e in league.entries" :key="e.team.id" :value="e.team.id">
            {{ e.league.name }} · {{ e.team.name }}
          </option>
        </select>
        <span v-else-if="league.team" class="hidden max-w-[180px] truncate text-gray-400 md:inline">
          {{ league.team.name }} · {{ league.league?.name }}
        </span>
        <button
          type="button"
          class="relative rounded border px-2 py-1 transition"
          :class="
            !guideSeen
              ? 'animate-pulse border-amber-400 bg-amber-500/20 font-semibold text-amber-200 hover:bg-amber-500/30'
              : 'border-gray-600 text-gray-200 hover:bg-gray-700'
          "
          @click="openGuide"
        >
          <span class="sm:hidden">？</span>
          <span class="hidden sm:inline">？新手導覽</span>
          <span v-if="!guideSeen" class="absolute -right-1 -top-1 flex h-2.5 w-2.5">
            <span class="absolute inline-flex h-full w-full animate-ping rounded-full bg-amber-400 opacity-75"></span>
            <span class="relative inline-flex h-2.5 w-2.5 rounded-full bg-amber-400"></span>
          </span>
        </button>
        <button class="rounded border border-gray-600 px-2 py-1 hover:bg-gray-700" @click="logout">登出</button>
      </div>
    </div>
    <GuideModal v-if="showGuide" @close="closeGuide" />
  </header>

  <!-- 手機底部固定列：登入後為 Tab Bar，未登入為聯絡開發者提示 -->
  <nav
    v-if="auth.user"
    class="fixed inset-x-0 bottom-0 z-30 flex w-full border-t border-slate-200/80 bg-white/95 backdrop-blur-md sm:hidden"
  >
    <RouterLink
      v-for="l in links"
      :key="l.to"
      :to="l.to"
      class="flex flex-1 flex-col items-center justify-center py-1.5 text-[10px] font-medium text-gray-500"
      active-class="!text-brand font-bold"
    >
      <span class="relative text-sm leading-none">
        {{ l.icon }}
        <span
          v-if="l.to === '/trade' && league.pendingTradesCount > 0"
          class="absolute -right-2.5 -top-1 inline-flex h-3.5 min-w-3.5 items-center justify-center rounded-full bg-red-600 px-1 text-[9px] font-bold leading-none text-white"
        >
          {{ league.pendingTradesCount }}
        </span>
      </span>
      <span class="mt-0.5">{{ l.label }}</span>
    </RouterLink>
  </nav>
  <footer
    v-else
    class="fixed inset-x-0 bottom-0 z-30 w-full border-t border-gray-200 bg-white py-3 text-center text-xs text-gray-500 sm:hidden"
  >
    需要測試號請告知開發者阿文
  </footer>
</template>
