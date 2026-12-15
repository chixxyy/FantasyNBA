<script setup lang="ts">
import { computed, ref, watch } from 'vue'
import { useRouter } from 'vue-router'
import GuideModal from '@/components/GuideModal.vue'
import { useAuthStore } from '@/stores/auth'
import { useLeagueStore } from '@/stores/league'

const GUIDE_KEY = 'fantasy_guide_seen_v1'
const auth = useAuthStore()
const league = useLeagueStore()
const router = useRouter()
const showGuide = ref(false)

watch(
  () => auth.user,
  (u) => {
    if (u && !localStorage.getItem(GUIDE_KEY)) showGuide.value = true
  },
  { immediate: true },
)

function closeGuide() {
  localStorage.setItem(GUIDE_KEY, '1')
  showGuide.value = false
}

const links = computed(() => {
  if (!league.league) return [{ to: '/lobby', label: '聯盟大廳' }]
  if (league.league.draft_status !== 'completed') {
    return [
      { to: '/draft', label: '選秀室' },
      { to: '/lobby', label: '聯盟大廳' },
    ]
  }
  return [
    { to: '/team', label: '我的球隊' },
    { to: '/matchup', label: '本週對戰' },
    { to: '/players', label: '自由市場' },
    { to: '/trade', label: '球員交易' },
    { to: '/standings', label: '戰績榜' },
    { to: '/lobby', label: '聯盟大廳' },
  ]
})

function onSwitch(e: Event) {
  const tid = (e.target as HTMLSelectElement).value
  league.selectTeam(tid)
  router.go(0)
}

async function logout() {
  await auth.signOut()
  router.push('/login')
}
</script>

<template>
  <header class="bg-nav text-white">
    <div class="mx-auto flex max-w-[1200px] items-center gap-4 px-3 sm:px-4">
      <span class="shrink-0 py-3 text-sm font-extrabold tracking-tight">
        <span class="text-[#b388ff]">🏀</span> FANTASY NBA
      </span>
      <nav v-if="auth.user" class="flex min-w-0 flex-1 overflow-x-auto">
        <RouterLink
          v-for="l in links"
          :key="l.to"
          :to="l.to"
          class="whitespace-nowrap border-b-[3px] border-transparent px-3 py-3 text-sm font-medium text-gray-300 hover:text-white"
          active-class="!border-[#b388ff] !text-white"
        >
          {{ l.label }}
        </RouterLink>
      </nav>
      <div v-if="auth.user" class="ml-auto flex shrink-0 items-center gap-2 text-xs">
        <select
          v-if="league.entries.length > 1"
          :value="league.team?.id"
          class="hidden max-w-[180px] rounded border border-gray-600 bg-gray-800 px-2 py-1 text-xs text-white sm:block"
          @change="onSwitch"
        >
          <option v-for="e in league.entries" :key="e.team.id" :value="e.team.id">
            {{ e.league.name }} · {{ e.team.name }}
          </option>
        </select>
        <span v-else-if="league.team" class="hidden max-w-[200px] truncate text-gray-400 sm:inline">
          {{ league.team.name }} · {{ league.league?.name }}
        </span>
        <button
          type="button"
          class="rounded border border-gray-600 px-2 py-1 text-gray-200 hover:bg-gray-700"
          @click="showGuide = true"
        >
          ？新手導覽
        </button>
        <button class="rounded border border-gray-600 px-2 py-1 hover:bg-gray-700" @click="logout">登出</button>
      </div>
    </div>
    <GuideModal v-if="showGuide" @close="closeGuide" />
  </header>
</template>
