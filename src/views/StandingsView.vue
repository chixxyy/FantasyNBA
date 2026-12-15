<script setup lang="ts">
import { onMounted, ref } from 'vue'
import { supabase } from '@/lib/supabase'
import { errMsg } from '@/lib/errors'
import { useLeagueStore } from '@/stores/league'

interface StandingRow {
  team_id: string
  team_name: string
  cat_wins: number
  cat_losses: number
  cat_ties: number
  win_pct: number
}

const lg = useLeagueStore()
const rows = ref<StandingRow[]>([])
const loading = ref(false)
const error = ref('')

async function load() {
  if (!lg.league) return
  loading.value = true
  error.value = ''
  try {
    const { data, error: e } = await supabase.rpc('get_league_standings', {
      p_league_id: lg.league.id,
    })
    if (e) throw e
    rows.value = (data ?? []) as StandingRow[]
  } catch (e) {
    error.value = errMsg(e)
  } finally {
    loading.value = false
  }
}

onMounted(load)
</script>

<template>
  <div class="space-y-3">
    <div class="flex flex-wrap items-center justify-between gap-2">
      <h1 class="text-lg font-bold">{{ lg.league?.name }} — 戰績榜</h1>
      <span v-if="lg.league?.invite_code" class="text-xs text-gray-500">
        邀請碼：<code class="rounded bg-white px-1.5 py-0.5 font-mono font-bold text-gray-800">{{ lg.league.invite_code }}</code>
      </span>
    </div>

    <p v-if="error" class="rounded bg-red-50 px-3 py-2 text-xs text-red-700">{{ error }}</p>

    <div class="overflow-x-auto rounded border border-gray-300 bg-white" :class="{ 'opacity-60': loading }">
      <table class="tbl">
        <thead>
          <tr>
            <th class="w-12 text-center">#</th>
            <th class="text-left">隊伍</th>
            <th class="text-right">勝 (W)</th>
            <th class="text-right">敗 (L)</th>
            <th class="text-right">平 (T)</th>
            <th class="text-right">勝率</th>
          </tr>
        </thead>
        <tbody>
          <tr
            v-for="(r, idx) in rows"
            :key="r.team_id"
            :class="r.team_id === lg.team?.id ? 'bg-purple-50 font-semibold' : 'bg-white'"
          >
            <td class="stat !text-center">{{ idx + 1 }}</td>
            <td>{{ r.team_name }}</td>
            <td class="stat">{{ r.cat_wins }}</td>
            <td class="stat">{{ r.cat_losses }}</td>
            <td class="stat">{{ r.cat_ties }}</td>
            <td class="stat">{{ Number(r.win_pct).toFixed(3).replace(/^0/, '') }}</td>
          </tr>
          <tr v-if="!rows.length && !loading">
            <td colspan="6" class="py-6 text-center text-gray-500">尚無戰績資料。</td>
          </tr>
        </tbody>
      </table>
    </div>
  </div>
</template>
