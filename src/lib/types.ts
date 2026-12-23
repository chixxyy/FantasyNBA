export type PlayerStatus = 'ACTIVE' | 'DTD' | 'OUT' | 'INJ'

export interface League {
  id: string
  name: string
  commissioner_id: string
  season: string
  season_start: string
  season_end: string
  max_teams: number
  roster_max: number
  weekly_transaction_limit: number | null
  roster_slots: Record<string, number>
  invite_code?: string
  draft_status?: 'pending' | 'active' | 'completed'
  draft_order?: string[]
  draft_rounds?: number
  is_archived?: boolean
  game_mode?: 'standard' | 'sprint' | 'salary_cap' | 'pickem'
  salary_cap?: number
  active_teams_only?: boolean
}

export interface Team {
  id: string
  league_id: string
  user_id: string
  name: string
}

export interface Player {
  id: string
  nba_person_id: number
  full_name: string
  nba_team: string | null
  positions: string[]
  status: PlayerStatus
}

export interface Game {
  id: string
  nba_game_id: string
  game_date: string
  start_time_utc: string
  home_team: string
  away_team: string
  status: 'scheduled' | 'live' | 'final' | 'postponed'
}

export interface RosterRow {
  player: Player
  slot: string
  index: number
}
