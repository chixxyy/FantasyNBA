const MESSAGES: [string, string][] = [
  ['PLAYER_NOT_FREE_AGENT', '該球員剛被其他隊伍簽走。'],
  ['WEEKLY_LIMIT_REACHED', '已達本週交易上限。'],
  ['ROSTER_FULL', '陣容已滿，請選擇要釋出的球員。'],
  ['DROP_PLAYER_LOCKED', '要釋出的球員今日比賽已開打，無法釋出。'],
  ['ADD_PLAYER_LOCKED', '該球員今日比賽已開打，無法簽入。'],
  ['PLAYER_LOCKED', '球員比賽已開打，無法移動格位。'],
  ['SLOT_NOT_ELIGIBLE', '該球員不具備此格位資格。'],
  ['DATE_NOT_EDITABLE', '此日期無法編輯。'],
  ['LINEUP_INCOMPLETE', '陣容資料不同步，已重新載入。'],
  ['FORBIDDEN', '沒有操作權限。'],
  ['Invalid login credentials', '帳號或密碼錯誤。'],
  ['User already registered', '此電子郵件已註冊過，請直接登入。'],
  ['INVITE_CODE_INVALID', '邀請碼無效，請確認是否輸入正確。'],
  ['ALREADY_IN_LEAGUE', '你已經在這個聯盟中了。'],
  ['DRAFT_ALREADY_STARTED', '該聯盟選秀已開始，無法再加入。'],
  ['LEAGUE_FULL', '聯盟人數已滿。'],
  ['NEED_TWO_TEAMS', '至少需要 2 支隊伍才能開始選秀。'],
  ['NOT_YOUR_TURN', '還沒輪到你選秀！'],
  ['PLAYER_ALREADY_DRAFTED', '該球員剛被選走了。'],
  ['DRAFT_NOT_COMPLETED', '選秀尚未完成，請先完成選秀。'],
]

export function errMsg(e: unknown): string {
  const raw = (e as { message?: string } | null)?.message ?? String(e)
  for (const [code, msg] of MESSAGES) if (raw.includes(code)) return msg
  return raw
}
