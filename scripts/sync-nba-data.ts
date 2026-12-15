// Usage: npm run sync [-- --rosters] [-- --schedule] [-- --days=14] [-- --no-injuries] [-- --no-games]
import { createClient } from '@supabase/supabase-js'
import { runSync } from './lib/sync-core.ts'

const url = process.env.SUPABASE_URL
const key = process.env.SUPABASE_SERVICE_ROLE_KEY
if (!url || !key) {
  console.error('Missing SUPABASE_URL / SUPABASE_SERVICE_ROLE_KEY')
  process.exit(1)
}

const argv = process.argv.slice(2)
const args = new Set(argv)
const daysArg = argv.find((a) => a.startsWith('--days='))
const days = daysArg ? Math.max(0, Number(daysArg.split('=')[1]) || 0) : 0

const sb = createClient(url, key, {
  auth: { persistSession: false },
  realtime: { transport: class {} as unknown as typeof WebSocket },
})

runSync(sb, {
  rosters: args.has('--rosters'),
  schedule: args.has('--schedule'),
  days,
  games: !args.has('--no-games'),
  injuries: !args.has('--no-injuries'),
})
  .then((r) => console.log('done', JSON.stringify(r)))
  .catch((e) => {
    console.error(e)
    process.exit(1)
  })
