<script setup lang="ts">
import NavBar from '@/components/NavBar.vue'
</script>

<template>
  <NavBar />
  <main class="mx-auto max-w-[1200px] px-2 py-2.5 pb-20 sm:px-4 sm:py-3 sm:pb-6">
    <RouterView />
  </main>
</template>
