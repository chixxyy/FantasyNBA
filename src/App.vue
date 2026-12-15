<script setup lang="ts">
import NavBar from '@/components/NavBar.vue'
</script>

<template>
  <NavBar />
  <main class="mx-auto max-w-[1200px] px-2 py-3 sm:px-4">
    <RouterView />
  </main>
</template>
