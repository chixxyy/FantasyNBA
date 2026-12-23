<script setup lang="ts">
import { ref } from 'vue'
import { useRouter } from 'vue-router'
import ConfirmModal from '@/components/ConfirmModal.vue'
import { supabase } from '@/lib/supabase'
import { errMsg } from '@/lib/errors'
import { useAuthStore } from '@/stores/auth'
import { useLeagueStore } from '@/stores/league'
import { useRosterStore } from '@/stores/roster'

const router = useRouter()
const auth = useAuthStore()
const lg = useLeagueStore()
const roster = useRosterStore()

// 建立聯盟
const leagueName = ref('')
const teamNameCreate = ref('')
const gameMode = ref<'standard' | 'sprint' | 'salary_cap' | 'pickem'>('standard')
const maxTeams = ref(2)
const draftRounds = ref(12)
const weeklyLimit = ref(7)
const capWeeks = ref<1 | 2>(1)
const activeTeamsOnly = ref(false)

function selectGameMode(mode: 'standard' | 'sprint' | 'salary_cap' | 'pickem') {
  gameMode.value = mode
  if (mode === 'sprint') {
    draftRounds.value = 6
    weeklyLimit.value = 2
  } else if (mode === 'salary_cap') {
    draftRounds.value = 6
    weeklyLimit.value = 0
  } else if (mode === 'pickem') {
    draftRounds.value = 1
    weeklyLimit.value = 4
  } else {
    draftRounds.value = 12
    weeklyLimit.value = 7
  }
}

// 加入聯盟
const inviteCode = ref('')
const teamNameJoin = ref('')

const busy = ref(false)
const error = ref('')
const deleteTarget = ref<{ id: string; name: string } | null>(null)
const archiveTarget = ref<{ id: string; name: string } | null>(null)
const leaveTarget = ref<{ id: string; name: string } | null>(null)
const lobbyTab = ref<'create' | 'join'>('create')

async function createLeague() {
  busy.value = true
  error.value = ''
  try {
    const { data, error: e } = await supabase.rpc('create_league_and_team', {
      p_league_name: leagueName.value,
      p_team_name: teamNameCreate.value,
      p_max_teams: maxTeams.value,
      p_draft_rounds: draftRounds.value,
      p_weekly_limit: weeklyLimit.value,
      p_game_mode: gameMode.value,
      p_weeks: gameMode.value === 'salary_cap' ? capWeeks.value : 1,
      p_active_teams_only: gameMode.value === 'salary_cap' ? activeTeamsOnly.value : false,
    })
    if (e) throw e
    const res = data as { team_id: string }
    await lg.refresh()
    lg.selectTeam(res.team_id)
    router.push(
      lg.league?.game_mode === 'pickem'
        ? '/pickem'
        : lg.league?.game_mode === 'salary_cap'
          ? '/salary-cap'
          : '/draft',
    )
  } catch (e) {
    error.value = errMsg(e)
  } finally {
    busy.value = false
  }
}

async function joinLeague() {
  busy.value = true
  error.value = ''
  try {
    const { data, error: e } = await supabase.rpc('join_league_by_code', {
      p_invite_code: inviteCode.value,
      p_team_name: teamNameJoin.value,
    })
    if (e) throw e
    const res = data as { team_id: string }
    await lg.refresh()
    lg.selectTeam(res.team_id)
    router.push(
      lg.league?.game_mode === 'pickem'
        ? '/pickem'
        : lg.league?.game_mode === 'salary_cap'
          ? '/salary-cap'
          : '/draft',
    )
  } catch (e) {
    error.value = errMsg(e)
  } finally {
    busy.value = false
  }
}

function enterTeam(teamId: string, draftStatus?: string, mode?: string) {
  lg.selectTeam(teamId)
  if (mode === 'pickem') router.push('/pickem')
  else router.push(draftStatus === 'completed' ? '/team' : '/draft')
}

async function confirmArchiveLeague() {
  if (!archiveTarget.value) return
  busy.value = true
  error.value = ''
  try {
    const { error: e } = await supabase.rpc('archive_league', { p_league_id: archiveTarget.value.id })
    if (e) throw e
    roster.invalidate()
    await lg.refresh()
    archiveTarget.value = null
  } catch (e) {
    error.value = errMsg(e)
    archiveTarget.value = null
  } finally {
    busy.value = false
  }
}

async function confirmDeleteLeague() {
  if (!deleteTarget.value) return
  busy.value = true
  error.value = ''
  try {
    const { error: e } = await supabase.rpc('delete_league', { p_league_id: deleteTarget.value.id })
    if (e) throw e
    roster.invalidate()
    await lg.refresh()
    deleteTarget.value = null
  } catch (e) {
    error.value = errMsg(e)
    deleteTarget.value = null
  } finally {
    busy.value = false
  }
}

async function confirmLeaveLeague() {
  if (!leaveTarget.value) return
  busy.value = true
  error.value = ''
  try {
    const { error: e } = await supabase.rpc('leave_league', { p_league_id: leaveTarget.value.id })
    if (e) throw e
    roster.invalidate()
    await lg.refresh()
    leaveTarget.value = null
  } catch (e) {
    error.value = errMsg(e)
    leaveTarget.value = null
  } finally {
    busy.value = false
  }
}
</script>

<template>
  <div class="space-y-4">
    <p v-if="error" class="rounded bg-red-50 px-3 py-2 text-xs text-red-700">{{ error }}</p>

    <!-- 我的聯盟列表 -->
    <section v-if="lg.entries.length" class="rounded border border-gray-300 bg-white p-4">
      <h2 class="mb-2 text-sm font-bold">我的聯盟</h2>
      <div class="divide-y divide-gray-100">
        <div
          v-for="e in lg.entries"
          :key="e.team.id"
          class="flex flex-wrap items-center justify-between gap-2 py-2 text-sm"
        >
          <div>
            <span class="font-semibold">{{ e.league.name }}</span>
            <span
              v-if="e.league.game_mode === 'sprint'"
              class="ml-1.5 rounded bg-sky-100 px-1.5 py-0.5 text-[10px] font-semibold text-sky-800"
            >
              快閃
            </span>
            <span
              v-else-if="e.league.game_mode === 'salary_cap'"
              class="ml-1.5 rounded bg-emerald-100 px-1.5 py-0.5 text-[10px] font-semibold text-emerald-800"
            >
              薪資{{ e.league.active_teams_only ? '·季後賽池' : '' }}
            </span>
            <span
              v-else-if="e.league.game_mode === 'pickem'"
              class="ml-1.5 rounded bg-amber-100 px-1.5 py-0.5 text-[10px] font-semibold text-amber-800"
            >
              勝場
            </span>
            <span
              v-else
              class="ml-1.5 rounded bg-purple-100 px-1.5 py-0.5 text-[10px] font-semibold text-purple-800"
            >
              經典
            </span>
            <span class="ml-2 text-xs text-gray-500">隊伍：{{ e.team.name }}</span>
            <span
              v-if="e.league.invite_code"
              class="ml-2 rounded bg-gray-100 px-1.5 py-0.5 font-mono text-xs text-gray-700"
            >
              邀請碼 {{ e.league.invite_code }}
            </span>
          </div>
          <div class="flex items-center gap-2">
            <span
              class="rounded px-2 py-0.5 text-xs font-medium"
              :class="
                e.league.is_archived
                  ? 'bg-gray-200 text-gray-700'
                  : e.league.draft_status === 'completed'
                    ? 'bg-green-100 text-green-800'
                    : 'bg-amber-100 text-amber-800'
              "
            >
              {{
                e.league.is_archived
                  ? '已封存（唯讀）'
                  : e.league.draft_status === 'completed'
                    ? '賽季進行中'
                    : e.league.draft_status === 'active'
                      ? '選秀中'
                      : '等待選秀'
              }}
            </span>
            <button class="btn-primary !py-1.5" @click="enterTeam(e.team.id, e.league.draft_status, e.league.game_mode)">
              {{ e.team.id === lg.team?.id ? '進入' : '切換並進入' }}
            </button>
            <button
              v-if="e.league.commissioner_id === auth.user?.id && !e.league.is_archived && e.league.draft_status === 'completed'"
              class="btn-amber !py-1.5"
              :disabled="busy"
              @click="archiveTarget = { id: e.league.id, name: e.league.name }"
            >
              結算封存
            </button>
            <button
              v-if="e.league.commissioner_id === auth.user?.id"
              class="btn-danger !py-1.5"
              :disabled="busy"
              @click="deleteTarget = { id: e.league.id, name: e.league.name }"
            >
              刪除
            </button>
            <button
              v-else-if="!e.league.is_archived && e.league.draft_status !== 'active'"
              class="btn-ghost !border-red-300 !py-1.5 !text-red-600 hover:!bg-red-50"
              :disabled="busy"
              @click="leaveTarget = { id: e.league.id, name: e.league.name }"
            >
              退出
            </button>
          </div>
        </div>
      </div>
    </section>

    <!-- 手機版切換建立 / 加入 -->
    <div class="flex overflow-hidden rounded border border-gray-300 bg-white text-xs md:hidden">
      <button
        type="button"
        class="flex-1 py-2 font-semibold"
        :class="lobbyTab === 'create' ? 'bg-brand text-white' : 'text-gray-600'"
        @click="lobbyTab = 'create'"
      >
        建立新聯盟
      </button>
      <button
        type="button"
        class="flex-1 py-2 font-semibold"
        :class="lobbyTab === 'join' ? 'bg-brand text-white' : 'text-gray-600'"
        @click="lobbyTab = 'join'"
      >
        輸入邀請碼加入
      </button>
    </div>

    <div class="grid gap-4 md:grid-cols-2">
      <!-- 建立聯盟 -->
      <form
        class="flex-col justify-between gap-3 rounded border border-gray-300 bg-white p-4 md:flex"
        :class="lobbyTab === 'create' ? 'flex' : 'hidden'"
        @submit.prevent="createLeague"
      >
        <div class="space-y-3">
          <h2 class="text-base font-bold">建立新聯盟（找好友 1v1）</h2>
          <div>
            <label class="mb-1 block text-xs font-medium text-gray-600">賽制模式</label>
            <div class="grid grid-cols-2 gap-1.5 text-xs sm:grid-cols-4">
              <button
                type="button"
                class="rounded border px-2 py-1.5 font-semibold transition"
                :class="gameMode === 'standard' ? 'border-brand bg-brand text-white' : 'border-gray-300 bg-white text-gray-700 hover:bg-gray-50'"
                @click="selectGameMode('standard')"
              >
                經典
              </button>
              <button
                type="button"
                class="rounded border px-2 py-1.5 font-semibold transition"
                :class="gameMode === 'sprint' ? 'border-brand bg-brand text-white' : 'border-gray-300 bg-white text-gray-700 hover:bg-gray-50'"
                @click="selectGameMode('sprint')"
              >
                快閃
              </button>
              <button
                type="button"
                class="rounded border px-2 py-1.5 font-semibold transition"
                :class="gameMode === 'salary_cap' ? 'border-brand bg-brand text-white' : 'border-gray-300 bg-white text-gray-700 hover:bg-gray-50'"
                @click="selectGameMode('salary_cap')"
              >
                薪資
              </button>
              <button
                type="button"
                class="rounded border px-2 py-1.5 font-semibold transition"
                :class="gameMode === 'pickem' ? 'border-brand bg-brand text-white' : 'border-gray-300 bg-white text-gray-700 hover:bg-gray-50'"
                @click="selectGameMode('pickem')"
              >
                勝場
              </button>
            </div>
            <p class="mt-1 text-[11px] text-gray-500">
              {{
                gameMode === 'pickem'
                  ? '每週挑選看好的 NBA 比賽（可撞隊、同場互斥），累計勝場數一路比到季後賽！'
                  : gameMode === 'salary_cap'
                    ? '免選秀、先搶先贏 1 週對戰，用 $100 預算挑滿 6 名先發。'
                    : gameMode === 'sprint'
                      ? '只打本週 1 週（6 先發 + 1 板凳），快速選秀打完即結算。'
                      : '完整多週對戰（10 先發 + 4 板凳 + 2 傷兵）。'
              }}
            </p>
          </div>
          <div>
            <label class="mb-1 block text-xs font-medium text-gray-600">聯盟名稱</label>
            <input v-model="leagueName" required placeholder="例如：兄弟對決" class="w-full rounded border border-gray-300 px-3 py-1.5 text-sm" />
          </div>
          <div>
            <label class="mb-1 block text-xs font-medium text-gray-600">你的隊伍名稱</label>
            <input v-model="teamNameCreate" required placeholder="例如：台北暴龍" class="w-full rounded border border-gray-300 px-3 py-1.5 text-sm" />
          </div>
          <div class="grid gap-2" :class="gameMode === 'salary_cap' || gameMode === 'pickem' ? 'grid-cols-2' : 'grid-cols-3'">
            <div>
              <label class="mb-1 block text-xs font-medium text-gray-600">人數上限</label>
              <select v-model.number="maxTeams" class="w-full rounded border border-gray-300 px-2 py-1.5 text-sm">
                <option :value="2">2 人 (1v1)</option>
                <option :value="3">3 人</option>
                <option :value="4">4 人</option>
              </select>
            </div>
            <div v-if="gameMode === 'pickem'">
              <label class="mb-1 block text-xs font-medium text-gray-600">每週預測上限</label>
              <select v-model.number="weeklyLimit" class="w-full rounded border border-gray-300 px-2 py-1.5 text-sm">
                <option :value="3">3 場</option>
                <option :value="4">4 場（推薦）</option>
                <option :value="5">5 場</option>
              </select>
            </div>
            <div v-if="gameMode === 'salary_cap'">
              <label class="mb-1 block text-xs font-medium text-gray-600">賽程週期</label>
              <select v-model.number="capWeeks" class="w-full rounded border border-gray-300 px-2 py-1.5 text-sm">
                <option :value="1">1 週快閃</option>
                <option :value="2">2 週（季後賽單輪）</option>
              </select>
            </div>
            <div v-if="gameMode === 'salary_cap'" class="col-span-2">
              <label class="flex cursor-pointer items-center gap-2 rounded border border-gray-200 bg-gray-50 px-2.5 py-1.5 text-xs text-gray-700">
                <input v-model="activeTeamsOnly" type="checkbox" class="rounded border-gray-300 text-brand" />
                <span>僅限未淘汰／近期有賽程球隊（適合季後賽分輪制）</span>
              </label>
            </div>
            <div v-if="gameMode === 'standard' || gameMode === 'sprint'">
              <label class="mb-1 block text-xs font-medium text-gray-600">選秀輪數</label>
              <select v-model.number="draftRounds" class="w-full rounded border border-gray-300 px-2 py-1.5 text-sm">
                <option :value="6">6 輪（快閃）</option>
                <option :value="8">8 輪</option>
                <option :value="10">10 輪</option>
                <option :value="12">12 輪</option>
                <option :value="13">13 輪</option>
                <option :value="15">15 輪</option>
              </select>
            </div>
            <div v-if="gameMode === 'standard' || gameMode === 'sprint'">
              <label class="mb-1 block text-xs font-medium text-gray-600">每週簽約上限</label>
              <select v-model.number="weeklyLimit" class="w-full rounded border border-gray-300 px-2 py-1.5 text-sm">
                <option :value="2">2 次</option>
                <option :value="4">4 次</option>
                <option :value="7">7 次</option>
                <option :value="10">10 次</option>
              </select>
            </div>
          </div>
        </div>
        <button class="btn-primary w-full !py-2" :disabled="busy">建立聯盟並取得邀請碼</button>
      </form>

      <!-- 加入聯盟 -->
      <form
        class="flex-col justify-between gap-3 rounded border border-gray-300 bg-white p-4 md:flex"
        :class="lobbyTab === 'join' ? 'flex' : 'hidden'"
        @submit.prevent="joinLeague"
      >
        <div class="space-y-3">
          <h2 class="text-base font-bold">輸入邀請碼加入聯盟</h2>
          <div>
            <label class="mb-1 block text-xs font-medium text-gray-600">6 碼邀請碼</label>
            <input
              v-model="inviteCode"
              required
              maxlength="8"
              placeholder="例如：A1B2C3"
              class="w-full rounded border border-gray-300 px-3 py-1.5 font-mono text-sm uppercase"
            />
          </div>
          <div>
            <label class="mb-1 block text-xs font-medium text-gray-600">你的隊伍名稱</label>
            <input v-model="teamNameJoin" required placeholder="例如：高雄太陽" class="w-full rounded border border-gray-300 px-3 py-1.5 text-sm" />
          </div>
        </div>
        <button class="btn-ghost w-full !border-brand !py-2 !text-brand hover:!bg-purple-50" :disabled="busy">
          加入好友聯盟
        </button>
      </form>
    </div>

    <ConfirmModal
      v-if="archiveTarget"
      amber
      title="確定要結算並封存賽季？"
      :message="`封存「${archiveTarget.name}」後，所有戰績、對戰比數、選秀與交易紀錄都會完整保留，\n但所有玩家都無法再調整陣容、簽約、解約或交易。`"
      confirm-label="確認封存（唯讀）"
      :busy="busy"
      @confirm="confirmArchiveLeague"
      @cancel="archiveTarget = null"
    />

    <ConfirmModal
      v-if="deleteTarget"
      danger
      title="確定要刪除聯盟房間？"
      :message="`即將刪除「${deleteTarget.name}」。\n這會永久清除該聯盟所有隊伍、選秀結果、每日排陣與對戰紀錄，且無法復原。`"
      confirm-label="確認永久刪除"
      :busy="busy"
      @confirm="confirmDeleteLeague"
      @cancel="deleteTarget = null"
    />

    <ConfirmModal
      v-if="leaveTarget"
      danger
      title="確定要退出聯盟？"
      :message="`確定要退出「${leaveTarget.name}」？\n你的隊伍、陣容與本聯盟對戰紀錄都會被移除且無法復原。`"
      confirm-label="確認退出"
      :busy="busy"
      @confirm="confirmLeaveLeague"
      @cancel="leaveTarget = null"
    />
  </div>
</template>
