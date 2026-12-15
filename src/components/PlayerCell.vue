<script setup lang="ts">
import type { Player } from '@/lib/types'

defineProps<{ player: Pick<Player, 'full_name' | 'nba_team' | 'positions'> & { status?: Player['status'] } }>()
</script>

<template>
  <div class="min-w-0 max-w-[145px] leading-tight sm:max-w-[220px]">
    <div class="flex items-center gap-1.5">
      <span class="truncate font-semibold text-[#4b00a5]">{{ player.full_name }}</span>
      <span
        v-if="player.status && player.status !== 'ACTIVE'"
        class="rounded bg-red-600 px-1 text-[10px] font-bold leading-4 text-white"
        :title="player.status"
      >
        {{ player.status === 'DTD' ? 'DTD' : player.status === 'OUT' ? 'O' : 'INJ' }}
      </span>
    </div>
    <div class="text-[11px] text-gray-500">
      {{ player.nba_team ?? 'FA' }} · {{ player.positions.join(',') || '-' }}
    </div>
  </div>
</template>
