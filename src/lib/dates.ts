const NY = 'America/New_York'

/** NBA game day (America/New_York) as YYYY-MM-DD */
export function nyToday(now: Date = new Date()): string {
  return new Intl.DateTimeFormat('en-CA', {
    timeZone: NY,
    year: 'numeric',
    month: '2-digit',
    day: '2-digit',
  }).format(now)
}

export function addDays(date: string, n: number): string {
  return new Date(Date.parse(date + 'T00:00:00Z') + n * 86_400_000).toISOString().slice(0, 10)
}

export function mondayOf(date: string): string {
  const dow = new Date(date + 'T00:00:00Z').getUTCDay() // 0 = Sun
  return addDays(date, -((dow + 6) % 7))
}

/** inclusive list of dates */
export function dateRange(start: string, end: string): string[] {
  const out: string[] = []
  for (let d = start; d <= end; d = addDays(d, 1)) out.push(d)
  return out
}

export function fmtDay(date: string): string {
  return new Date(date + 'T00:00:00Z').toLocaleDateString('zh-TW', {
    weekday: 'short',
    month: 'numeric',
    day: 'numeric',
    timeZone: 'UTC',
  })
}

export function fmtTime(iso: string): string {
  return new Date(iso).toLocaleTimeString([], { hour: 'numeric', minute: '2-digit' })
}
