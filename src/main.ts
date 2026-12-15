import './style.css'

const missing = ['VITE_SUPABASE_URL', 'VITE_SUPABASE_ANON_KEY'].filter(
  (k) => !(import.meta.env as Record<string, string | undefined>)[k],
)

async function boot() {
  const root = document.getElementById('app')!
  if (missing.length) {
    root.innerHTML = `<div style="max-width:560px;margin:60px auto;padding:20px;background:#fff;border:1px solid #fca5a5;border-radius:6px;font:14px system-ui">
      <b style="color:#b91c1c">Missing env: ${missing.join(', ')}</b>
      <p>在專案根目錄建立 <code>.env</code>（可複製 <code>.env.example</code>）填入 Supabase URL 與 anon key，然後重啟 <code>npm run dev</code>。</p></div>`
    return
  }
  // dynamic import: supabase client throws at import time without env
  const [{ createApp }, { createPinia }, { default: App }, { router }] = await Promise.all([
    import('vue'),
    import('pinia'),
    import('./App.vue'),
    import('./router'),
  ])
  createApp(App).use(createPinia()).use(router).mount('#app')
}

boot()
