export type TodoItem = { n: number; panel: string; title: string; do: string; done: boolean; review: boolean }

export type AskRow = {
  id: string; panel: string; question: string; options: string[]; recommendation: string
  due: string; n: number; answered_at: string; count?: number
  // The asking session's TODO title, and the shelf card a session-less record came from.
  title?: string; card?: string
}

// `brief board --json` 한 줄의 7일 값: 오늘까지 달력 날짜 순, 기록이 없는 날은 null.
export type Series = { key: string; label: string; days: string[]; values: (number | null)[]; worse: 'up' | 'down' }

export type BoardRow = { k: string; text: string; warn: boolean; series?: Series }

// 타임라인 한 줄: 시각과, 일어난 일(데스크가 한 일 `→ …` 과 근거 `[사실: …]` 은 뺀 것).
export type Event = { at: string; text: string }

// `brief evals --json`: 명부의 평가 상태. 판정은 사용자가 쓰고, 이 값은 줄이 있는지만 본다.
export type EvalDue = { name: string; due: string; status: string }
export type Gauge = { name: string; label: string; metric: string; days: number; keep: number; revise: [number, number]; replace: number }
export type Evals = { members: number; overdue: EvalDue[]; soon: EvalDue[]; gauges: Gauge[] }

// `brief reply status --json`: 밖에서 온 요청의 답 빚. 띠의 한 줄(빚 수, 가장 오래된 나이, 기한 넘김, 받기).
export type ReplyStatus = {
  owed: number
  oldest: { ref: string; from: string; age: string; title: string } | null
  overdue: number
  workHours: boolean
  // 받기 확인 명령의 결과. 이 기기에 확인 명령이 없으면 null.
  receive: { ok: boolean; text: string } | null
}

// 데스크 문서(Desk/YYMMDD.md)의 위 블록과 TODO 목록.
export type DeskView = {
  file: string
  updated: string
  now: string
  decisions: string[]
  asks: AskRow[] | null
  decisionPanels: string[]
  backlog: number
  running: string[]
  standing: string[]
  finished: string[]
  // `## 선반`: 데스크가 다시 꺼내 보이는 새 뿌리 카드 줄(brief shelf). 결정으로 세지 않는다.
  shelf: string[]
  // `## 타임라인` 의 최신 줄 몇 개(최신이 위).
  recent: Event[]
  todo: TodoItem[]
  // 에이전트 전체 지표(`brief board`): 세션, 오늘 완료, 개선 루프. series 가 있으면 7일 막대를 그린다.
  board: BoardRow[]
  // decisions 와 같은 순서: 그 결정이 올라온 뒤 그 세션 pane 에 사용자가 입력했으면 그 시각(HH:MM), 아니면 ''.
  answered: string[]
  // 명부의 평가 상태. 읽지 못하면 null.
  evals: Evals | null
  // 답 빚 한 줄. 읽지 못하면 null(줄을 그리지 않음).
  replies: ReplyStatus | null
}

declare module 'claude-code' {
  interface PluginState {
    'brief-nav': { desk: Shaped<DeskView | null>; pick: Shaped<number> }
  }
}
