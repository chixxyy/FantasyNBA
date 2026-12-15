// Supabase Edge Function wrapper. Deploy: supabase functions deploy sync-nba-data
// Schedule with pg_cron + pg_net (every 5 min on game days) or Supabase Cron.
// Query: ?schedule=1  ?games=0  ?injuries=0
import { createClient } from 'npm:@supabase/supabase-js@2'
import { runSync } from '../../../scripts/lib/sync-core.ts'

Deno.serve(async (req) => {
  const url = new URL(req.url)
  const sb = createClient(Deno.env.get('SUPABASE_URL')!, Deno.env.get('SUPABASE_SERVICE_ROLE_KEY')!, {
    auth: { persistSession: false },
  })
  const logs: string[] = []
  try {
    const result = await runSync(sb, {
      schedule: url.searchParams.get('schedule') === '1',
      games: url.searchParams.get('games') !== '0',
      injuries: url.searchParams.get('injuries') !== '0',
      log: (m) => logs.push(m),
    })
    return Response.json({ ok: true, result, logs })
  } catch (e) {
    return Response.json({ ok: false, error: (e as Error).message, logs }, { status: 500 })
  }
})
