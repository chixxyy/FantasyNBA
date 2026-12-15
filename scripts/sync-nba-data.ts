// Usage: npm run sync [-- --schedule] [-- --no-injuries] [-- --no-games]
import { createClient } from '@supabase/supabase-js'
import { runSync } from './lib/sync-core.ts'

const url = process.env.SUPABASE_URL
const key = process.env.SUPABASE_SERVICE_ROLE_KEY
if (!url || !key) {
  console.error('Missing SUPABASE_URL / SUPABASE_SERVICE_ROLE_KEY')
  process.exit(1)
}

const args = new Set(process.argv.slice(2))
const sb = createClient(url, key, {
  auth: { persistSession: false },
  realtime: { transport: class {} as unknown as typeof WebSocket },
})

runSync(sb, {
  schedule: args.has('--schedule'),
  games: !args.has('--no-games'),
  injuries: !args.has('--no-injuries'),
})
  .then((r) => console.log('done', JSON.stringify(r)))
  .catch((e) => {
    console.error(e)
    process.exit(1)
  })
