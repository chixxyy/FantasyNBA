<script setup lang="ts">
import { computed, onMounted, onUnmounted, ref } from 'vue'
import type { RealtimeChannel } from '@supabase/supabase-js'
import PlayerCell from '@/components/PlayerCell.vue'
import { supabase } from '@/lib/supabase'
import { errMsg } from '@/lib/errors'
import type { Player, Team } from '@/lib/types'
import { useLeagueStore } from '@/stores/league'
import { useRosterStore } from '@/stores/roster'

interface TradeRow {
  id: string
  league_id: string
  proposer_team_id: string
  receiver_team_id: string
  proposer_player_ids: string[]
  receiver_player_ids: string[]
  status: 'pending' | 'accepted' | 'rejected' | 'cancelled'
  note: string | null
  created_at: string
}

const lg = useLeagueStore()
const rosterStore = useRosterStore()

const teams = ref<Team[]>([])
const rosters = ref<Record<string, Player[]>>({}) // team_id -> players
const statsByPlayer = ref<Record<string, { pts: number; reb: number; ast: number; fg_pct: number }>>({})
const extraPlayers = ref<Record<string, { id: string; full_name: string }>>({})
const trades = ref<TradeRow[]>([])
const targetTeamId = ref('')
const giveIds = ref<string[]>([])
const getIds = ref<string[]>([])
const note = ref('')

const loading = ref(false)
const busy = ref(false)
const error = ref('')
const notice = ref('')
const mobileTab = ref<'propose' | 'history'>('propose')
const sideTab = ref<'give' | 'get'>('give')
let channel: RealtimeChannel | null = null
let noticeTimer: ReturnType<typeof setTimeout> | null = null

function setNotice(msg: string) {
  if (noticeTimer) clearTimeout(noticeTimer)
  notice.value = msg
  if (msg) noticeTimer = setTimeout(() => (notice.value = ''), 3500)
}

const pendingForMe = computed(() =>
  trades.value.filter((t) => t.status === 'pending' && t.receiver_team_id === lg.team?.id).length,
)

const otherTeams = computed(() => teams.value.filter((t) => t.id !== lg.team?.id))
const teamMap = computed(() => new Map(teams.value.map((t) => [t.id, t])))
const playerMap = computed(() => {
  const m = new Map<string, { full_name: string; dropped: boolean }>()
  for (const [id, p] of Object.entries(extraPlayers.value)) m.set(id, { full_name: p.full_name, dropped: true })
  for (const list of Object.values(rosters.value)) for (const p of list) m.set(p.id, { full_name: p.full_name, dropped: false })
  return m
})

const myPlayers = computed(() => (lg.team ? rosters.value[lg.team.id] ?? [] : []))
const theirPlayers = computed(() => (targetTeamId.value ? rosters.value[targetTeamId.value] ?? [] : []))

const rosterMax = computed(() => lg.league?.roster_max ?? 15)
const myAfter = computed(() => myPlayers.value.length - giveIds.value.length + getIds.value.length)
const theirAfter = computed(() => theirPlayers.value.length - getIds.value.length + giveIds.value.length)
const sizeInvalid = computed(() => myAfter.value > rosterMax.value || theirAfter.value > rosterMax.value)

const canPropose = computed(
  () =>
    !!targetTeamId.value &&
    giveIds.value.length > 0 &&
    getIds.value.length > 0 &&
    !sizeInvalid.value &&
    !busy.value,
)

async function loadAll() {
  const lid = lg.league?.id
  if (!lid) return
  loading.value = true
  error.value = ''
  try {
    const [tRes, tpRes, trRes] = await Promise.all([
      supabase.from('teams').select('*').eq('league_id', lid).order('created_at'),
      supabase.from('team_players').select('team_id, player:players(*)').eq('league_id', lid),
      supabase.from('trades').select('*').eq('league_id', lid).order('created_at', { ascending: false }),
    ])
    if (tRes.error) throw tRes.error
    if (tpRes.error) throw tpRes.error
    if (trRes.error) throw trRes.error

    teams.value = tRes.data as Team[]
    const map: Record<string, Player[]> = {}
    for (const row of tpRes.data as unknown as { team_id: string; player: Player }[]) {
      ;(map[row.team_id] ??= []).push(row.player)
    }
    for (const k of Object.keys(map)) map[k].sort((a, b) => a.full_name.localeCompare(b.full_name))
    rosters.value = map
    trades.value = trRes.data as TradeRow[]

    // Fetch season stats once for roster players not yet cached in statsByPlayer
    const allRosterIds = Object.values(map).flat().map((p) => p.id)
    const missingStatIds = allRosterIds.filter((id) => !(id in statsByPlayer.value))
    if (missingStatIds.length) {
      const { data: st } = await supabase.rpc('player_period_stats', {
        p_days: null,
        p_player_ids: missingStatIds,
      })
      const nextStats = { ...statsByPlayer.value }
      for (const s of (st ?? []) as { player_id: string; pts: number; reb: number; ast: number; fg_pct: number }[]) {
        nextStats[s.player_id] = s
      }
      statsByPlayer.value = nextStats
    }

    // Resolve names for players in trade history who were since dropped to free agency
    const onRoster = new Set(Object.values(map).flat().map((p) => p.id))
    const missingIds = [
      ...new Set(
        trades.value
          .flatMap((tr) => [...tr.proposer_player_ids, ...tr.receiver_player_ids])
          .filter((id) => !onRoster.has(id)),
      ),
    ]
    if (missingIds.length) {
      const { data: ep } = await supabase.from('players').select('id, full_name').in('id', missingIds)
      const ex: Record<string, { id: string; full_name: string }> = {}
      for (const p of (ep ?? []) as { id: string; full_name: string }[]) ex[p.id] = p
      extraPlayers.value = ex
    } else {
      extraPlayers.value = {}
    }

    if (!targetTeamId.value && otherTeams.value.length) {
      targetTeamId.value = otherTeams.value[0].id
    }
  } catch (e) {
    error.value = errMsg(e)
  } finally {
    loading.value = false
  }
}

onMounted(async () => {
  await loadAll()
  const lid = lg.league?.id
  if (!lid) return
  channel = supabase
    .channel(`trades:${lid}`)
    .on('postgres_changes', { event: '*', schema: 'public', table: 'trades', filter: `league_id=eq.${lid}` }, loadAll)
    .subscribe()
})

onUnmounted(() => {
  if (channel) supabase.removeChannel(channel)
})

function onChangeTarget() {
  getIds.value = []
}

async function propose() {
  if (!lg.league || !canPropose.value) return
  busy.value = true
  error.value = ''
  notice.value = ''
  try {
    const { error: e } = await supabase.rpc('propose_trade', {
      p_league_id: lg.league.id,
      p_receiver_team_id: targetTeamId.value,
      p_proposer_player_ids: giveIds.value,
      p_receiver_player_ids: getIds.value,
      p_note: note.value || null,
    })
    if (e) throw e
    giveIds.value = []
    getIds.value = []
    note.value = ''
    setNotice('交易提案已送出！等待對方確認。')
    await loadAll()
  } catch (e) {
    error.value = errMsg(e)
  } finally {
    busy.value = false
  }
}

async function respond(tradeId: string, accept: boolean) {
  busy.value = true
  error.value = ''
  notice.value = ''
  try {
    const { error: e } = await supabase.rpc('respond_trade', { p_trade_id: tradeId, p_accept: accept })
    if (e) throw e
    if (accept) rosterStore.invalidate()
    setNotice(accept ? '交易已完成！換入的球員已放入今日板凳 (BN)。' : '已拒絕該筆交易。')
    await Promise.all([loadAll(), lg.refreshPendingTrades()])
  } catch (e) {
    error.value = errMsg(e)
    await loadAll()
  } finally {
    busy.value = false
  }
}

async function cancel(tradeId: string) {
  busy.value = true
  error.value = ''
  notice.value = ''
  try {
    const { error: e } = await supabase.rpc('cancel_trade', { p_trade_id: tradeId })
    if (e) throw e
    setNotice('已撤回交易提案。')
    await loadAll()
  } catch (e) {
    error.value = errMsg(e)
  } finally {
    busy.value = false
  }
}

const editingNoteId = ref<string | null>(null)
const editingNoteText = ref('')
const noteError = ref('')

const canEditNote = (tr: TradeRow) =>
  tr.status === 'pending' && tr.proposer_team_id === lg.team?.id && !lg.league?.is_archived

function startEditNote(tr: TradeRow) {
  editingNoteId.value = tr.id
  editingNoteText.value = tr.note ?? ''
  noteError.value = ''
}

function cancelEditNote() {
  editingNoteId.value = null
  editingNoteText.value = ''
  noteError.value = ''
}

async function saveNote(tradeId: string) {
  busy.value = true
  error.value = ''
  noteError.value = ''
  notice.value = ''
  try {
    const { error: e } = await supabase.rpc('update_trade_note', {
      p_trade_id: tradeId,
      p_note: editingNoteText.value || null,
    })
    if (e) throw e
    editingNoteId.value = null
    editingNoteText.value = ''
    setNotice('交易備註已更新。')
    await loadAll()
  } catch (e) {
    const msg = errMsg(e)
    noteError.value = msg
    error.value = msg
  } finally {
    busy.value = false
  }
}

const playerNames = (ids: string[]) =>
  ids
    .map((id) => {
      const info = playerMap.value.get(id)
      if (!info) return '未知球員'
      return info.dropped ? `${info.full_name} (已解約)` : info.full_name
    })
    .join('、')

const statusLabel: Record<TradeRow['status'], { text: string; cls: string }> = {
  pending: { text: '等待回應', cls: 'bg-amber-100 text-amber-800' },
  accepted: { text: '已成交', cls: 'bg-green-100 text-green-800' },
  rejected: { text: '已拒絕', cls: 'bg-red-100 text-red-700' },
  cancelled: { text: '已取消', cls: 'bg-gray-100 text-gray-600' },
}
</script>

<template>
  <div class="space-y-4">
    <h1 class="text-lg font-bold">球員交易</h1>

    <p v-if="error" class="rounded bg-red-50 px-3 py-2 text-xs text-red-700">{{ error }}</p>
    <p v-if="notice" class="rounded bg-green-50 px-3 py-2 text-xs text-green-800">{{ notice }}</p>

    <p v-if="lg.league?.is_archived" class="rounded border border-gray-300 bg-gray-100 px-3 py-2 text-xs font-medium text-gray-700">
      🏁 本聯盟賽季已結算封存，目前僅供查閱歷史交易紀錄。
    </p>

    <!-- 手機版切換發起 / 紀錄 -->
    <div v-if="!lg.league?.is_archived" class="flex overflow-hidden rounded border border-gray-300 bg-white text-xs md:hidden">
      <button
        type="button"
        class="flex-1 py-2 font-semibold"
        :class="mobileTab === 'propose' ? 'bg-brand text-white' : 'text-gray-600'"
        @click="mobileTab = 'propose'"
      >
        發起交易
      </button>
      <button
        type="button"
        class="flex-1 py-2 font-semibold"
        :class="mobileTab === 'history' ? 'bg-brand text-white' : 'text-gray-600'"
        @click="mobileTab = 'history'"
      >
        提案與紀錄 ({{ trades.length }})
        <span v-if="pendingForMe" class="ml-1 rounded-full bg-red-600 px-1.5 text-[10px] text-white">
          {{ pendingForMe }}
        </span>
      </button>
    </div>

    <!-- 發起交易 -->
    <section
      v-if="!lg.league?.is_archived"
      class="space-y-3 rounded border border-gray-300 bg-white p-4 md:block"
      :class="mobileTab === 'propose' ? 'block' : 'hidden'"
    >
      <div class="flex flex-wrap items-center justify-between gap-2">
        <h2 class="text-sm font-bold">發起新交易</h2>
        <div class="flex items-center gap-2 text-xs">
          <span class="text-gray-600">交易對象：</span>
          <select
            v-model="targetTeamId"
            class="rounded border border-gray-300 bg-white px-2.5 py-1 text-xs"
            @change="onChangeTarget"
          >
            <option v-for="t in otherTeams" :key="t.id" :value="t.id">{{ t.name }}</option>
          </select>
        </div>
      </div>

      <!-- 手機版切換我方 / 對方 -->
      <div class="flex overflow-hidden rounded border border-gray-200 bg-gray-50 text-xs md:hidden">
        <button
          type="button"
          class="flex-1 py-1.5 font-semibold"
          :class="sideTab === 'give' ? 'bg-nav text-white' : 'text-gray-600'"
          @click="sideTab = 'give'"
        >
          我方送出 ({{ giveIds.length }})
        </button>
        <button
          type="button"
          class="flex-1 py-1.5 font-semibold"
          :class="sideTab === 'get' ? 'bg-nav text-white' : 'text-gray-600'"
          @click="sideTab = 'get'"
        >
          對方球員 ({{ getIds.length }})
        </button>
      </div>

      <div class="grid gap-4 md:grid-cols-2">
        <!-- 我方送出 -->
        <div class="min-w-0 rounded border border-gray-200 md:block" :class="sideTab === 'give' ? 'block' : 'hidden'">
          <div class="flex items-center justify-between border-b border-gray-200 bg-gray-50 px-3 py-2 text-xs font-bold">
            <span>{{ lg.team?.name }}（送出 {{ giveIds.length }} 人）</span>
            <span class="font-normal text-gray-500">交易後 {{ myAfter }} / {{ rosterMax }} 人</span>
          </div>
          <ul class="max-h-72 divide-y divide-gray-100 overflow-y-auto">
            <li v-for="p in myPlayers" :key="p.id">
              <label class="flex cursor-pointer items-center gap-2.5 px-3 py-1.5 hover:bg-gray-50">
                <input v-model="giveIds" type="checkbox" :value="p.id" />
                <PlayerCell :player="p" class="min-w-0 flex-1" />
                <div v-if="statsByPlayer[p.id]" class="grid shrink-0 grid-cols-3 gap-2 text-right leading-tight">
                  <div>
                    <div class="text-[9px] text-gray-400">PTS</div>
                    <div class="stat text-[11px] font-semibold text-gray-700">{{ Number(statsByPlayer[p.id].pts).toFixed(1) }}</div>
                  </div>
                  <div>
                    <div class="text-[9px] text-gray-400">REB</div>
                    <div class="stat text-[11px] font-semibold text-gray-700">{{ Number(statsByPlayer[p.id].reb).toFixed(1) }}</div>
                  </div>
                  <div>
                    <div class="text-[9px] text-gray-400">AST</div>
                    <div class="stat text-[11px] font-semibold text-gray-700">{{ Number(statsByPlayer[p.id].ast).toFixed(1) }}</div>
                  </div>
                </div>
              </label>
            </li>
          </ul>
        </div>

        <!-- 對方球員 -->
        <div class="min-w-0 rounded border border-gray-200 md:block" :class="sideTab === 'get' ? 'block' : 'hidden'">
          <div class="flex items-center justify-between border-b border-gray-200 bg-gray-50 px-3 py-2 text-xs font-bold">
            <span>{{ teamMap.get(targetTeamId)?.name ?? '對手' }}（索取 {{ getIds.length }} 人）</span>
            <span class="font-normal text-gray-500">交易後 {{ theirAfter }} / {{ rosterMax }} 人</span>
          </div>
          <ul class="max-h-72 divide-y divide-gray-100 overflow-y-auto">
            <li v-for="p in theirPlayers" :key="p.id">
              <label class="flex cursor-pointer items-center gap-2.5 px-3 py-1.5 hover:bg-gray-50">
                <input v-model="getIds" type="checkbox" :value="p.id" />
                <PlayerCell :player="p" class="min-w-0 flex-1" />
                <div v-if="statsByPlayer[p.id]" class="grid shrink-0 grid-cols-3 gap-2 text-right leading-tight">
                  <div>
                    <div class="text-[9px] text-gray-400">PTS</div>
                    <div class="stat text-[11px] font-semibold text-gray-700">{{ Number(statsByPlayer[p.id].pts).toFixed(1) }}</div>
                  </div>
                  <div>
                    <div class="text-[9px] text-gray-400">REB</div>
                    <div class="stat text-[11px] font-semibold text-gray-700">{{ Number(statsByPlayer[p.id].reb).toFixed(1) }}</div>
                  </div>
                  <div>
                    <div class="text-[9px] text-gray-400">AST</div>
                    <div class="stat text-[11px] font-semibold text-gray-700">{{ Number(statsByPlayer[p.id].ast).toFixed(1) }}</div>
                  </div>
                </div>
              </label>
            </li>
          </ul>
        </div>
      </div>

      <p v-if="sizeInvalid" class="text-xs font-medium text-red-600">
        交易後有隊伍超過陣容上限（{{ rosterMax }} 人），請調整雙方互換人數。
      </p>

      <div class="flex flex-wrap items-center gap-2">
        <input
          v-model="note"
          type="text"
          maxlength="120"
          placeholder="備註給對方的訊息（選填）"
          class="flex-1 rounded border border-gray-300 px-3 py-1.5 text-sm"
        />
        <button class="btn-primary !py-1.5" :disabled="!canPropose" @click="propose">
          {{ busy ? '處理中…' : '送出交易提案' }}
        </button>
      </div>
    </section>

    <!-- 交易提案與歷史 -->
    <section
      class="rounded border border-gray-300 bg-white p-4 md:block"
      :class="lg.league?.is_archived || mobileTab === 'history' ? 'block' : 'hidden'"
    >
      <h2 class="mb-2 text-sm font-bold">交易提案與紀錄</h2>
      <div v-if="trades.length" class="divide-y divide-gray-100">
        <div v-for="tr in trades" :key="tr.id" class="space-y-1.5 py-3 text-xs">
          <div class="flex flex-wrap items-center justify-between gap-2">
            <div class="flex items-center gap-2">
              <span class="rounded px-2 py-0.5 font-semibold" :class="statusLabel[tr.status].cls">
                {{ statusLabel[tr.status].text }}
              </span>
              <span class="font-semibold">
                {{ teamMap.get(tr.proposer_team_id)?.name }} ⇄ {{ teamMap.get(tr.receiver_team_id)?.name }}
              </span>
            </div>
            <span class="text-gray-400">{{ new Date(tr.created_at).toLocaleString('zh-TW') }}</span>
          </div>

          <div class="grid gap-1 rounded bg-gray-50 p-2 sm:grid-cols-2">
            <div>
              <span class="text-gray-500">{{ teamMap.get(tr.proposer_team_id)?.name }} 送出：</span>
              <b class="text-[#4b00a5]">{{ playerNames(tr.proposer_player_ids) }}</b>
            </div>
            <div>
              <span class="text-gray-500">{{ teamMap.get(tr.receiver_team_id)?.name }} 送出：</span>
              <b class="text-[#4b00a5]">{{ playerNames(tr.receiver_player_ids) }}</b>
            </div>
          </div>

          <div v-if="editingNoteId === tr.id" class="space-y-1 pt-0.5">
            <div class="flex flex-wrap items-center gap-1.5">
              <input
                v-model="editingNoteText"
                type="text"
                maxlength="120"
                placeholder="輸入備註（留空可清除）"
                class="min-w-0 flex-1 rounded border border-gray-300 px-2 py-1 text-xs focus:border-brand focus:outline-none"
                :disabled="busy"
                @keyup.enter="saveNote(tr.id)"
                @keyup.esc="cancelEditNote"
              />
              <button type="button" class="btn-primary !py-1 !text-xs" :disabled="busy" @click="saveNote(tr.id)">
                儲存
              </button>
              <button type="button" class="btn-ghost !py-1 !text-xs" :disabled="busy" @click="cancelEditNote">
                取消
              </button>
            </div>
            <p v-if="noteError" class="text-[11px] text-red-600">{{ noteError }}</p>
          </div>
          <div v-else-if="tr.note || canEditNote(tr)" class="flex items-center gap-1.5 text-gray-600">
            <span v-if="tr.note">備註：{{ tr.note }}</span>
            <span v-else class="text-gray-400">備註：無</span>
            <button
              v-if="canEditNote(tr)"
              type="button"
              class="inline-flex items-center rounded p-1 text-gray-400 hover:bg-gray-100 hover:text-gray-700"
              title="編輯備註"
              aria-label="編輯備註"
              :disabled="busy"
              @click="startEditNote(tr)"
            >
              <svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 20 20" fill="currentColor" class="h-3.5 w-3.5">
                <path
                  d="M2.695 14.763l-1.262 3.154a.5.5 0 00.65.65l3.155-1.262a4 4 0 001.343-.885L17.5 5.5a2.121 2.121 0 00-3-3L3.58 13.42a4 4 0 00-.885 1.343z"
                />
              </svg>
            </button>
          </div>

          <div v-if="tr.status === 'pending' && !lg.league?.is_archived" class="flex gap-2 pt-1">
            <template v-if="tr.receiver_team_id === lg.team?.id">
              <button class="btn-primary" :disabled="busy" @click="respond(tr.id, true)">同意交易</button>
              <button class="btn-ghost !border-red-300 !text-red-600 hover:!bg-red-50" :disabled="busy" @click="respond(tr.id, false)">
                拒絕
              </button>
            </template>
            <button
              v-else-if="tr.proposer_team_id === lg.team?.id"
              class="btn-ghost"
              :disabled="busy"
              @click="cancel(tr.id)"
            >
              撤回提案
            </button>
          </div>
        </div>
      </div>
      <p v-else-if="!loading" class="py-4 text-center text-xs text-gray-500">目前沒有任何交易提案或紀錄。</p>
    </section>
  </div>
</template>
