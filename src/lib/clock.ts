import { ref } from 'vue'

/** Reactive "now" (ms) for roster-lock evaluation. Ticks every 15s. */
export const nowMs = ref(Date.now())
setInterval(() => {
  nowMs.value = Date.now()
}, 15_000)
