<script setup lang="ts">
import NavBar from '@/components/NavBar.vue'
import PlayerModal from '@/components/PlayerModal.vue'
import QuickHub from '@/components/QuickHub.vue'
</script>

<template>
  <NavBar />
  <main class="mx-auto max-w-[1200px] px-2 py-2.5 pb-[calc(5rem+env(safe-area-inset-bottom))] sm:px-4 sm:py-3 sm:pb-6">
    <RouterView />
  </main>
  <PlayerModal />
  <QuickHub />
</template>
