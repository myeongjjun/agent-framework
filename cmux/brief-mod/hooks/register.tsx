// brief-nav: 브리핑 세션에서 모델 턴 없이 cmux pane 으로 이동하는 슬래시 명령.
// 각 명령은 `brief` CLI (~/.local/bin/brief) 를 그대로 실행하고 그 출력을 보여 준다.
//   /go <번호|이름>    그 세션의 pane 으로 이동
//   /ping <번호|이름>  이동 없이 깜빡이기
//   /done <번호|이름>  완료 검토 시작: 세션이 보고 → 데스크가 대조 → 완료·기록·닫기 (/done 2 now 검토 없이 바로, /done 2 undo 되돌림)
//   /today             TODO 목록
//   /desk              Desk 패널 열기
//   /timeline          오늘의 일 시간표 앱 열기
// 그리고 데스크 문서(Desk/YYMMDD.md)의 위 블록을 프롬프트 위 띠와 Desk 패널에 그린다.
import { atom, read, update } from 'claude-code'
import type { EngineInterface, Register, Timer } from 'claude-code'

import type { AskRow, BoardRow, DeskView, Evals, Event, Gauge, ReplyStatus, Series, TodoItem } from '../types'

const PANE = 'desk'
const desk = atom({ plugin: 'brief-nav', key: 'desk' } as const, null, { shape: 'desk-7' })
// 띠 아래 두 줄에 보이는 결정(열린 결정 중 몇 번째). [n] 이나 패널의 줄로 고른다.
const pick = atom({ plugin: 'brief-nav', key: 'pick' } as const, 0, { shape: 'pick-1' })
const SEP = '\u001e'
// 가장 최근 데스크 문서와 TODO 파일을 한 번에 읽는다.
// 문서 경로는 brief 에 묻는다: 세션의 cwd 가 바뀌어도(orch 가 cd 한 경우) 같은 문서를 읽어야 한다.
const LOAD = `f=$("$HOME/.local/bin/brief" doc 2>/dev/null); printf '%s\\n' "Desk/\${f##*/}"; [ -n "$f" ] && cat "$f"; printf '\\n${SEP}\\n'; cat "$HOME/.cache/cmux/brief-plan.json" 2>/dev/null; printf '\n${SEP}\n'; "$HOME/.local/bin/brief" board --json 2>/dev/null; printf '\n${SEP}\n'; "$HOME/.local/bin/brief" answered 2>/dev/null; printf '\n${SEP}\n'; "$HOME/.local/bin/brief" evals 2>/dev/null; printf '\n${SEP}\n'; "$HOME/.local/bin/brief" decisions --json 2>/dev/null; printf '\n${SEP}\n'; "$HOME/.local/bin/brief" reply status --json 2>/dev/null`

const SECTIONS: Record<string, 'decisions' | 'running' | 'standing' | 'finished' | 'shelf'> = {
  '결정 필요': 'decisions',
  '진행 중': 'running',
  '예약': 'standing',
  '오늘 끝난 것': 'finished',
  // 데스크가 다시 꺼내 보이는 선반 카드 한 줄(새 뿌리 일). 결정이 아니라 `결정 필요` 수에 넣지 않는다.
  '선반': 'shelf',
}

const plain = (line: string) =>
  line.replace(/^\s*(?:[-*]|\d+\.)\s+/, '').replace(/\*\*|`/g, '').trim()

// Sessions write `brief ask` text in Markdown; the band and the pane draw plain text, so the marks go
// (`**bold**`, `code`, `[text](url)` keeps the text), and the words stay as written.
export const stripMd = (s: string): string =>
  s.replace(/\[([^\]]+)\]\([^)\s]+\)/g, '$1').replace(/\*\*|`/g, '').replace(/\s+/g, ' ').trim()

// 패널 `최근` 에 보이는 타임라인 줄 수.
const RECENT = 3

// 타임라인 한 줄에서 일어난 일만: 데스크가 한 일(` → …`)과 근거(`[사실: …]`)는 뺀다.
export const eventText = (text: string): string =>
  plain(text).replace(/\s*\[(?:사실|추정)[^\]]*\]\s*$/, '').split(' → ')[0]?.trim() ?? ''

// 결정 줄 하나를 화면에 쓸 조각으로 나눈다. 지금 문서 형식(산문)에서 읽을 수 있는 것만 읽고, 없으면 빈 값.
export type Decision = { head: string; n: number; options: string[]; late: string }
export function parseDecision(text: string): Decision {
  const parts = text.split(' · ')
  const pickPart = parts.find(p => /^\s*선택\s*[:：]/.test(p)) ?? ''
  const body = pickPart.replace(/^.*?선택\s*[:：]\s*/, '')
  const circled = body.split(/[①②③④⑤⑥⑦⑧⑨]/).map(o => o.trim()).filter(Boolean)
  const options = (circled.length > 1 || /[①②③]/.test(body) ? circled : body.split(/\s+\/\s+/))
    .map(o => o.trim()).filter(Boolean)
  const late = /미루면\s*[:：]\s*(.*)$/.exec(parts.find(p => /미루면\s*[:：]/.test(p)) ?? '')?.[1] ?? ''
  return { head: (text.split(' — ')[0] ?? '').trim(), n: todoOf(text), options: options.length > 1 ? options : [], late: late.trim() }
}

type QueueRow = Decision & {
  key: string; panel: string; answered: string; verb: string; legacy: boolean; count?: number
  // Whose question it is, said in the band so a question like "이 판정을 …" has its subject.
  session: string; rec: string
  // The shelf card a session-less record came from: its pane opens again with `brief shelf open`.
  card: string
}

// The asking session: `N번 <TODO title>`, the pane's title, the shelf card, or none.
export function sessionOf(r: { n: number; panel: string; title?: string; card?: string }, todo: TodoItem[]): string {
  const title = r.title || todo.find(t => (r.panel && t.panel === r.panel) || (r.n > 0 && t.n === r.n))?.title || ''
  if (r.n > 0) return `${r.n}번 ${title}`.trim()
  if (r.panel) return title || `pane ${r.panel.slice(0, 8)}`
  if (r.card) return `선반 카드 ${r.card}`
  return '맡은 세션 없음'
}

const rowLabel = (r: QueueRow): string => r.head + ((r.count ?? 1) > 1 ? ` · 외 ${(r.count ?? 1) - 1}건` : '')

// Structured fields are never round-tripped through the Markdown display format.
export function queue(view: DeskView): QueueRow[] {
  if (view.asks !== null) return view.asks.map(r => ({
    key: r.id, panel: r.panel, head: stripMd(r.question), n: r.n, options: r.options.map(stripMd), late: '',
    answered: r.answered_at, verb: r.panel ? '답' : '고름', legacy: false, count: r.count,
    session: sessionOf(r, view.todo), rec: stripMd(r.recommendation), card: r.panel ? '' : r.card ?? '',
  }))
  const today = new Date().toLocaleDateString('sv-SE')
  return view.decisions.flatMap((text, i) => {
    const panel = view.decisionPanels[i] ?? ''
    const due = /기한\s*[:：]\s*(\d{4}-\d{2}-\d{2})/.exec(text)?.[1] ?? ''
    if (!panel && (!due || due > today)) return []
    const d = parseDecision(text)
    return [{ ...d, key: String(i), panel, answered: view.answered[i] ?? '',
      verb: panel ? '답' : verbOf(text), legacy: true, session: sessionOf({ n: d.n, panel }, view.todo), rec: '', card: '' }]
  })
}

export function parseAsks(value: unknown): AskRow[] | null {
  if (!Array.isArray(value) || !value.every(r => r && typeof r.id === 'string' && r.id &&
    typeof r.panel === 'string' && typeof r.question === 'string' &&
    typeof r.recommendation === 'string' && typeof r.due === 'string' &&
    Array.isArray(r.options) && r.options.every((o: unknown) => typeof o === 'string'))) return null
  if (new Set(value.map(r => r.id)).size !== value.length) return null
  return value.map(r => ({ id: r.id, panel: r.panel, question: r.question, options: r.options,
    recommendation: r.recommendation, due: r.due, n: Number.isInteger(r.n) ? r.n : 0,
    answered_at: typeof r.answered_at === 'string' ? r.answered_at : '',
    count: Number.isInteger(r.count) && r.count > 0 ? r.count : 1,
    title: typeof r.title === 'string' ? r.title : '', card: typeof r.card === 'string' ? r.card : '' }))
}

// 띠의 글자 키는 띠에 포커스가 있을 때만 눌린다(ctrl+x tab 이나 클릭; 프롬프트에서 치면 글자로 입력된다).
// 그래서 띠는 누르는 법을 함께 보인다. pane 이동은 프롬프트에서 /go N 으로도 된다.
// g 는 세션 pane 으로 가고, 선반 카드의 결정이면 그 카드의 세션을 다시 열고(이미 열려 있으면 그대로) 그리로 간다.
export function keysHint(dec: Decision, open: number, panel = '', card = ''): string {
  const keys = [...'abcdefg'.slice(0, dec.options.length), ...(panel || card ? ['g'] : []), ...(open > 1 ? ['n'] : [])]
  if (keys.length === 0) return ''
  return `키: ctrl+x tab 뒤 ${keys.join('·')} (Esc 로 프롬프트)${panel && dec.n > 0 ? ` · 프롬프트에서는 /go ${dec.n}` : ''}`
}

// 패널의 숫자 키도 같다: 패널에 포커스가 있을 때만 눌린다(클릭이나 ctrl+x tab). 프롬프트에서는 /go N.
export function paneKeysHint(nums: number[]): string {
  const keys = [...new Set(nums.filter(n => n >= 1 && n <= 9))].sort((a, b) => a - b)
  if (keys.length === 0) return ''
  return `키: 클릭이나 ctrl+x tab 으로 이 칸을 고른 뒤 ${keys.join('·')} (Esc 로 프롬프트) · 프롬프트에서는 /go N`
}

// Which option the asking session recommends: the one with the same text, else the only one whose
// text starts the recommendation or is started by it; -1 when none or several match.
export function recIndex(options: string[], rec: string): number {
  if (!rec) return -1
  const same = options.indexOf(rec)
  if (same >= 0) return same
  const near = options.flatMap((o, k) => (rec.startsWith(o) || o.startsWith(rec) ? [k] : []))
  return near.length === 1 ? near[0] ?? -1 : -1
}

// 내 차례 줄의 앞: 누구의 결정인가. TODO 번호, 번호 없는 세션, 선반 카드, 맡은 세션 없음(데스크가 받음).
export const whoOf = (d: { n: number; panel: string; card?: string }): string =>
  d.n > 0 ? `${d.n}번` : d.panel ? '세션' : d.card ? '선반' : '데스크'

// 내 차례 줄의 제목: 질문의 첫 구절(괄호 안은 빼고, 첫 `: `·`?`·`. ` 앞까지). 질문 전체는 띠에 있다.
export const topicOf = (q: string): string => {
  const s = q.replace(/\s*[(（][^()（）]*[)）]/g, '').replace(/\s+/g, ' ').trim()
  return (/^(.{4,}?)(?::\s|\?|\.\s|$)/.exec(s)?.[1] ?? s).trim()
}

// w 칸에 맞춘다: 넘치면 낱말 경계에서 끊고 `…`(낱말 하나가 w 보다 길 때만 글자 경계).
export function fitCells(s: string, w: number): string {
  if (cells(s) <= w) return s
  let out = ''
  for (const word of s.split(' ')) {
    const next = out ? `${out} ${word}` : word
    if (cells(next) > w - 1) break
    out = next
  }
  if (!out) for (const ch of s) { if (cells(out + ch) > w - 1) break; out += ch }
  return `${out}…`
}

// 진행 중 한 줄에 묶인 세션들의 TODO 번호(` — ` 앞의 `(N번)`). 하나뿐이면 길이 1.
export const sessionNos = (text: string): string[] =>
  [...(text.split(' — ')[0] ?? '').matchAll(/\((\d+)번/g)].map(m => m[1] ?? '')

// 선택지 이름: 괄호 앞까지.
export const optionName = (o: string): string => (o.split(/[(（]/)[0] ?? o).trim()

// 진행 중·끝난 줄의 세션 이름(첫 `…`)과 번호, 다음 확인, 확인 시각.
export const itemName = (text: string): string =>
  /`([^`]+)`/.exec(text)?.[1] ?? (text.split(' — ')[0] ?? '').replace(/\s*\([^)]*\)\s*$/, '').trim()
export const itemNo = (text: string): number => Number(/\((\d+)번/.exec(text)?.[1] ?? 0)
export const nextCheck = (text: string): string => /다음 확인\s*[:：]\s*(.*)$/.exec(text)?.[1]?.trim() ?? ''
export const checkedAt = (text: string): string => /\[확인 ([0-9:]+)\]/.exec(text)?.[1] ?? ''

// 7일 막대. 0 에서 시작하고 높이 두 줄(16단계). null 은 기록 없음(··), 0 은 __.
const SPARK = '▁▂▃▄▅▆▇█'
export function bars(values: (number | null)[]): { top: string[]; bottom: string[]; max: number } {
  const max = Math.max(0, ...values.filter((v): v is number => v !== null))
  const top: string[] = []
  const bottom: string[] = []
  for (const v of values) {
    if (v === null) { top.push('  '); bottom.push('··'); continue }
    if (v <= 0 || max <= 0) { top.push('  '); bottom.push('__'); continue }
    const lv = Math.max(1, Math.round((v / max) * 16))
    bottom.push(lv >= 8 ? '██' : (SPARK[lv - 1] ?? '▁').repeat(2))
    top.push(lv > 8 ? (SPARK[lv - 9] ?? '▁').repeat(2) : '  ')
  }
  return { top, bottom, max }
}

// 오늘과 어제. 둘 중 하나라도 기록이 없으면 비교하지 않는다.
export function change(s: Series): { today: number | null; prev: number | null; mark: string; worse: boolean } {
  const today = s.values[s.values.length - 1] ?? null
  const prev = s.values[s.values.length - 2] ?? null
  if (today === null || prev === null) return { today, prev, mark: '', worse: false }
  const d = today - prev
  const worse = s.worse === 'up' ? d > 0 : d < 0
  return { today, prev, mark: d > 0 ? `▲${fmt(d)}` : d < 0 ? `▼${fmt(-d)}` : '=', worse }
}
const fmt = (v: number) => (Number.isInteger(v) ? String(v) : v.toFixed(1))

// 어제보다 나빠진 지표(나빠짐).
export const worsening = (board: BoardRow[]): { label: string; today: number; prev: number; mark: string }[] =>
  board.flatMap(r => {
    if (!r.series) return []
    const c = change(r.series)
    return c.worse && c.today !== null && c.prev !== null ? [{ label: r.series.label, today: c.today, prev: c.prev, mark: c.mark }] : []
  })

// 터미널 칸 수: 한글·한자·전각은 두 칸.
export const cells = (s: string): number =>
  [...s].reduce((w, ch) => w + (/[ᄀ-ᅟ⺀-꓏가-힣豈-﫿︰-﹏＀-｠￠-￦]/.test(ch) ? 2 : 1), 0)
export const pad = (s: string, w: number): string => s + ' '.repeat(Math.max(0, w - cells(s)))

const WEEKDAY = '일월화수목금토'
export const weekday = (day: string): string => WEEKDAY[new Date(`${day}T12:00:00`).getDay()] ?? '?'

// 지표 글에 붙은 그림문자 추이(` · 7일 ▃█…`): 막대를 따로 그릴 때는 뺀다.
export const stripSpark = (text: string): string => text.replace(/ · \d+일 [▁▂▃▄▅▆▇█]+/, '')

// 오늘 완료 줄의 닫은 세션 수(`brief board`). 데스크 문서의 `오늘 끝난 것` 과 세는 방법이 다르다.
export const closedToday = (board: BoardRow[]): number | null => {
  const m = /^(\d+)건/.exec(board.find(r => r.k === '오늘 완료')?.text ?? '')
  return m ? Number(m[1]) : null
}

// `brief evals --json` 을 읽는다. 모양이 맞지 않으면 null(평가 줄을 그리지 않음).
export function parseEvals(raw: string): Evals | null {
  try {
    const v = JSON.parse(raw) as Partial<Evals> | null
    if (!v || typeof v.members !== 'number') return null
    const dues = (xs: unknown) => (Array.isArray(xs) ? xs : []).map((x: any) => ({ name: String(x?.name ?? ''), due: String(x?.due ?? ''), status: String(x?.status ?? '') }))
    const gauges = (Array.isArray(v.gauges) ? v.gauges : []).filter((g: any) =>
      g && typeof g.keep === 'number' && typeof g.replace === 'number' && Array.isArray(g.revise) && g.revise.length === 2) as Gauge[]
    return { members: v.members, overdue: dues(v.overdue), soon: dues(v.soon), gauges }
  } catch {
    return null
  }
}

// `brief reply status --json` 을 읽는다. 모양이 맞지 않으면 null(답 빚 줄을 그리지 않음).
export function parseReplies(raw: string): ReplyStatus | null {
  try {
    const v = JSON.parse(raw) as any
    if (!v || typeof v.owed !== 'number' || !Array.isArray(v.overdue)) return null
    const o = v.oldest
    const r = v.receive
    return {
      owed: v.owed, overdue: v.overdue.length, workHours: !!v.work_hours,
      oldest: o && typeof o.ref === 'string' ? { ref: o.ref, from: String(o.from ?? ''), age: String(o.age ?? ''), title: String(o.title ?? '') } : null,
      receive: r && typeof r.ok === 'boolean' ? { ok: r.ok, text: String(r.text ?? '') } : null,
    }
  } catch {
    return null
  }
}

// 띠의 답 빚 한 줄: 빚이 있거나 받기가 안 될 때만(빚 없고 받기 정상이면 그리지 않는다, R3).
export function replyParts(r: ReplyStatus | null): { text: string; alert: boolean }[] {
  if (!r || (r.owed === 0 && (!r.receive || r.receive.ok))) return []
  const parts = [{ text: r.owed ? `답 빚 ${r.owed}건` : '답 빚 없음', alert: false }]
  if (r.oldest) parts.push({ text: `가장 오래 ${r.oldest.age}${r.workHours ? '(근무 시간)' : ''} ${r.oldest.from}`.trim(), alert: false })
  if (r.overdue) parts.push({ text: `기한 넘김 ${r.overdue}`, alert: true })
  if (r.receive) parts.push({ text: r.receive.ok ? r.receive.text : `받기 안 됨: ${r.receive.text}`, alert: !r.receive.ok })
  return parts
}

// 교체선 구간: 유지·수정·교체 가운데 어디인가.
export const zone = (g: Gauge, value: number): 'keep' | 'revise' | 'replace' =>
  value >= g.replace ? 'replace' : value > g.keep ? 'revise' : 'keep'
export const ZONE_KO = { keep: '유지', revise: '수정', replace: '교체 후보' } as const

// 교체선 띠: 0 부터 교체선 너머까지를 칸으로 나누고 값의 자리에 ◆. 칸마다 구간 색을 붙인다.
export function gaugeCells(g: Gauge, value: number, width = 20): { ch: string; zone: 'keep' | 'revise' | 'replace' }[] {
  const top = g.replace + Math.max(1, Math.ceil(g.replace / 3))
  const at = Math.min(width - 1, Math.round((Math.min(value, top) / top) * (width - 1)))
  return Array.from({ length: width }, (_, k) => {
    const v = (k / (width - 1)) * top
    return { ch: k === at ? '◆' : '━', zone: zone(g, Math.round(v)) }
  })
}

// 판정일별로 묶은 이름: "12-01 a, b · 11-30 c".
export const dueGroups = (xs: { name: string; due: string }[]): string => {
  const by = new Map<string, string[]>()
  for (const x of xs) by.set(x.due, [...(by.get(x.due) ?? []), x.name])
  return [...by].map(([d, ns]) => `${d} ${ns.join(', ')}`).join(' · ')
}

// 결정 줄의 할 일 꼬리표: 세션 pane 에서 답하기, 직접 하기, 고르면 데스크가 배치.
export const verbOf = (text: string): '답' | '직접' | '고름' =>
  todoOf(text) > 0 ? '답' : /직접|사용자만/.test(text) ? '직접' : '고름'

// 데스크 문서의 위 블록(지금 상태)과 타임라인의 최신 몇 줄을 읽는다.
export function parseDesk(raw: string): DeskView {
  const [docPart = '', planPart = '', boardPart = '', answeredPart = '', evalsPart = '', decisionsPart = '', repliesPart = ''] = raw.split(SEP)
  const lines = docPart.split('\n')
  const view: DeskView = {
    file: (lines.shift() ?? '').trim(), updated: '', now: '',
    decisions: [], asks: null, decisionPanels: [], backlog: 0, running: [], standing: [], finished: [], shelf: [], recent: [], todo: [], board: [], answered: [], evals: null, replies: null,
  }
  let section = ''
  let timeline = false
  for (const line of lines) {
    const head = /^#{1,3}\s+(.*)$/.exec(line)
    if (timeline) {
      if (head) break
      const ev = /^\s*[-*]\s+(\d{1,2}:\d{2})\s+(.*)$/.exec(line)
      if (ev && view.recent.length < RECENT) view.recent.push({ at: ev[1] ?? '', text: eventText(ev[2] ?? '') })
      continue
    }
    if (head) {
      const title = (head[1] ?? '').trim()
      if (title.startsWith('타임라인')) { timeline = true; continue }
      const at = /갱신\s*([0-9:]+)/.exec(title)
      if (at) view.updated = at[1] ?? ''
      section = Object.keys(SECTIONS).find(k => title.startsWith(k)) ?? ''
      continue
    }
    const now = /^\*\*지금\*\*\s*[:：]\s*(.*)$/.exec(line.trim())
    if (now) { view.now = plain(now[1] ?? ''); continue }
    const count = /^보관 (\d+)건$/.exec(line.trim())
    if (count) { view.backlog = Number(count[1]); continue }
    const text = plain(line)
    if (!section || !text || text === '없음' || !/^\s*(?:[-*]|\d+\.)\s+/.test(line)) continue
    const key = SECTIONS[section]
    if (key) view[key].push(text)
  }
  try {
    const items = (JSON.parse(planPart).items ?? []) as { panel?: string; title?: string; do?: string; done?: boolean; review?: boolean }[]
    view.todo = items.map((it, i): TodoItem => ({ n: i + 1, panel: it.panel ?? '', title: it.title ?? '', do: it.do ?? '', done: !!it.done, review: !!it.review && !it.done }))
    view.decisionPanels = view.decisions.map(text => {
      const marker = /<!-- brief-decision:(?:a[0-9]+|[a-f0-9]+) panel:([A-Za-z0-9_-]*) -->/.exec(text)
      if (marker) return marker[1] ?? ''
      const nums = [...new Set([...text.matchAll(/\((\d+)번/g)].map(m => Number(m[1])))]
      return nums.length === 1 ? items[(nums[0] ?? 0) - 1]?.panel ?? '' : ''
    })
  } catch {
    view.todo = []
  }
  // P12: 결정이 올라온 뒤 그 세션 pane 에 사용자가 입력했으면, 데스크가 문서를 고치기 전에도 그 줄을 "답함"으로 본다.
  // brief answered 는 문서 순서(i)와 TODO 번호(n)로 준다. 그 사이 문서가 바뀌어 번호가 어긋난 줄은 쓰지 않는다.
  try {
    const rows = JSON.parse(answeredPart) as { i?: number; n?: number; answered?: boolean; input_at?: string }[]
    view.answered = view.decisions.map((text, i) => {
      const r = rows.find(x => x.i === i)
      return !text.includes('<!-- brief-decision:') && r?.answered && r.n === todoOf(text) && r.n > 0 ? (r.input_at ?? '').slice(-5) || '?' : ''
    })
  } catch {
    view.answered = view.decisions.map(() => '')
  }
  try {
    const rows = JSON.parse(boardPart) as { k?: string; text?: string; warn?: boolean; series?: Partial<Series> }[]
    view.board = rows.map((r): BoardRow => {
      const row: BoardRow = { k: r.k ?? '', text: r.text ?? '', warn: !!r.warn }
      const sr = r.series
      // 막대는 날짜와 값이 짝이 맞을 때만 그린다. 모자란 series 는 버리고 글 줄만 남긴다.
      if (sr && Array.isArray(sr.days) && Array.isArray(sr.values) && sr.days.length === sr.values.length && sr.values.length > 0) {
        row.series = {
          key: sr.key ?? '', label: sr.label || row.k, days: sr.days.map(String),
          values: sr.values.map(v => (typeof v === 'number' ? v : null)), worse: sr.worse === 'down' ? 'down' : 'up',
        }
      }
      return row
    })
  } catch {
    view.board = []
  }
  view.evals = parseEvals(evalsPart)
  view.replies = parseReplies(repliesPart)
  try {
    const state = JSON.parse(decisionsPart)
    const asks = parseAsks(state.rows ?? state.decisions)
    if (state.managed === true && asks !== null && Number.isInteger(state.backlog) && state.backlog >= 0) {
      view.asks = asks
      view.backlog = state.backlog
    }
  } catch {
    // Older tools/documents keep their legacy view until records are available.
  }
  if (view.asks === null) view.backlog += view.decisions.length - queue(view).length
  return view
}

// 데스크 문서(Desk/YYMMDD.md)를 고치는 Edit/Write 호출인가.
export const isDeskEdit = (tool: string, path: unknown): boolean =>
  (tool === 'Edit' || tool === 'Write') && typeof path === 'string' && /(^|\/)Desk\/\d+\.md$/.test(path)

const COMMANDS = [
  { name: 'go', description: 'TODO 목록의 번호나 세션 이름으로 그 cmux pane 에 이동', argumentHint: '<번호|이름>' },
  { name: 'ping', description: '이동 없이 그 cmux pane 을 깜빡이기', argumentHint: '<번호|이름>' },
  { name: 'done', description: '완료 검토 시작: 세션이 보고하고 데스크가 대조한 뒤 완료·기록·닫기 (now 검토 없이 바로, undo 되돌림)', argumentHint: '<번호|이름> [keep|now|undo]' },
  { name: 'today', description: 'TODO 목록 보기' },
  { name: 'timeline', description: '오늘의 일 시간표를 앱 창으로 열기' },
] as const
const DESK_COMMAND = { name: 'desk', description: 'Desk 패널 열기 (지금 상태·결정 필요·진행 중·TODO)', immediate: true } as const

// brief 의 인자 벡터로 바꾼다. 인자가 모자라면 안내문을 돌려준다.
export function toArgv(command: string, args: string | undefined): string[] | string {
  const text = (args ?? '').trim()
  if (command === 'today') return ['show']
  if (command === 'timeline') return ['timeline', '--by-user']
  if (!text) return `/${command} 뒤에 번호를 붙여 주세요. 예: /${command} 2`
  if (command === 'done') {
    const words = text.split(/\s+/)
    const last = words[words.length - 1] ?? ''
    const flag = ['undo', 'keep', 'now'].includes(last) ? last : undefined
    const ref = (flag ? words.slice(0, -1) : words).join(' ')
    if (!ref) return `/done ${flag} 앞에 번호나 세션 이름을 붙여 주세요. 예: /done 2 ${flag}`
    return flag ? ['done', ref, `--${flag}`] : ['done', ref]
  }
  return [command, text]
}

// 문서를 다시 읽고, 바뀌었을 때만 상태를 고쳐 다시 그리게 한다.
async function refresh($: EngineInterface): Promise<void> {
  try {
    const ran = await $.process.run(['/bin/sh', '-c', LOAD], { timeoutMs: 5000 })
    const view = parseDesk(ran.stdout ?? '')
    const fresh = view.file || view.todo.length > 0 || view.asks !== null ? view : null
    const before = await read($, desk)
    if (JSON.stringify(before) !== JSON.stringify(fresh)) await update($, desk, () => fresh)
  } catch {
    // 읽지 못하면 지난 상태를 그대로 둔다.
  }
}

// 사용자가 그 pane 에서 이미 답한 결정: 데스크가 확인하고 문서를 고칠 때까지 이렇게 흐리게 둔다.
export const ANSWERED = '답함, 확인 대기'

// 결정 줄이 가리키는 TODO 번호("…(1번)"). 없으면 0.
export const todoOf = (text: string): number => Number(/\((\d+)번/.exec(text)?.[1] ?? 0)

// 결정 줄의 머리. 결정에는 따로 번호를 매기지 않는다: 화면에 보이는 번호는 TODO 번호 하나뿐이라
// 사용자가 "N번"이라고 하면 늘 같은 세션을 가리킨다. 세션 없는 결정은 번호 없이 글머리표만 둔다.
export const decisionHead = (text: string, full = false): string => {
  const n = todoOf(text)
  return `${n > 0 ? `${n}번 ` : ''}${full ? text : text.split(' — ')[0]}`
}

// brief 를 실행하고 한 줄 결과를 알림으로 보여 준다(패널·띠에서 눌렀을 때).
async function press($: EngineInterface, argv: string[], timeoutMs = 10000): Promise<void> {
  try {
    const ran = await $.process.run(
      ['/bin/sh', '-c', 'exec "$HOME/.local/bin/brief" "$@"', 'brief', ...argv],
      { timeoutMs },
    )
    const out = (ran.stdout || ran.stderr).trim().split('\n')[0]
    if (out) $.ui.toast(out)
  } catch (error) {
    $.ui.toast(`brief 를 실행하지 못했습니다: ${String(error)}`)
  }
  void refresh($)
}

// 선반 카드의 세션을 다시 연다: 이미 열려 있으면 그 pane 으로, 아니면 resume 이나 새로 시작용 브리프로 띄우고 그리로.
// 새 세션은 sib 가 부팅을 기다려서 오래 걸릴 수 있다. 카드에 옮겨 둔 결정은 새 세션 몫이 되어 목록에서 빠진다.
export const SHELF_OPEN_MS = 60000
const openCard = ($: EngineInterface, card: string) => press($, ['shelf', 'open', card], SHELF_OPEN_MS)

// 띠의 a/b 키: 고른 답을 프롬프트에 넣는다(보내지는 않는다). Enter 를 누르면 데스크가 받아 그 세션에 전한다.
async function answer($: EngineInterface, d: Decision, letter: string, option: string): Promise<void> {
  const text = `${d.n > 0 ? `${d.n}번 ` : ''}${d.head} → ${letter}. ${option}`
  const { isFilled } = await $.prompt.fill({ text })
  $.ui.toast(isFilled ? 'Enter 를 누르면 데스크에 보냅니다.' : '프롬프트에 넣지 못했습니다(대화 상자가 떠 있음).')
}

export const register: Register = on => {
  // session.start 가 한 세션에 두 번 와도(엔진이 같은 시작을 다시 알리는 경우) 명령 등록과 20초 타이머는 한 번만 둔다.
  // 세션이 끝나면 타이머를 멈추고 다음 시작을 다시 받는다. 다시 불러오기(reload)는 모듈 변수를 새로 시작하고 every 를 멈추므로 따로 다루지 않는다.
  let timer: Timer | undefined
  let started = false
  on('session.start', async ($, e, next) => {
    if (started) return next(e)
    started = true
    for (const spec of COMMANDS) await $.command.register({ ...spec, immediate: true })
    await $.command.register(DESK_COMMAND)
    await refresh($)
    timer?.cancel()
    timer = $.clock.every(20000, () => void refresh($))
    void $.ui.open({ id: PANE, title: 'Desk' })

    return next(e)
  })

  on('session.end', async ($, e, next) => {
    timer?.cancel()
    timer = undefined
    started = false

    return next(e)
  })

  on('command.run', { command: 'desk' }, async $ => {
    await refresh($)
    const { isPlaced } = await $.ui.open({ id: PANE, title: 'Desk' })

    return { text: isPlaced ? 'Desk 패널을 열었습니다.' : 'Desk 패널을 둘 자리가 없습니다. pane 을 넓히면 열립니다.' }
  })

  on('tool.call', async ($, e, next) => {
    const ran = await next(e)
    if (e.tool === 'Edit' || e.tool === 'Write' || e.tool === 'Bash') void refresh($)

    return ran
  })

  on('turn.complete', async ($, e, next) => {
    await refresh($)

    return next(e)
  })

  on('ui.render', { component: 'AbovePrompt' }, async ($, e, next) => {
    const view = await read($, desk)
    if (e.props.hasSurvey || view === null || (!view.now && view.todo.length === 0 && queue(view).length === 0)) return next(e)

    const { Box, Text, Button } = $.ui.resolve(e)
    const open = queue(view).filter(d => !d.answered)
    const at = open.length ? ((await read($, pick)) % open.length + open.length) % open.length : 0
    const cur = open[at]
    const dec = cur ?? null
    const panel = cur?.panel ?? ''
    const card = cur?.card ?? ''
    const worse = worsening(view.board)
    // Desk 패널이 옆에 보이면 네 갈래 숫자는 패널 제목에 있다. 패널이 자리를 못 잡았을 때만 띠가 대신 보인다(R3).
    let panelUp = false
    try {
      panelUp = (await $.ui.panes()).some(p => p.id === PANE && p.isPlaced)
    } catch {
      panelUp = false
    }
    const closed = closedToday(view.board)
    const chip = (label: string, n: number | null, color: 'warning' | 'suggestion' | 'success' | 'error') => (
      <Text backgroundColor={color} color="inverseText" bold>{` ${label} ${n === null ? '-' : n} `}</Text>
    )
    const first = worse[0]
    const LETTERS = 'abcdefg'
    const owe = replyParts(view.replies)

    return (
      <Box flexDirection="column">
        {view.now && !panelUp && (
          // 데스크 문서의 **지금** 은 두 문장까지다. 자르지 않고 접어 보인다(R4: 잘린 글 없음).
          // 옆에 Desk 패널이 있으면 맨 위에 온전히 있으니 띠에는 두지 않는다(띠는 패널에 없는 것만).
          <Text wrap="wrap">
            <Text bold color="claude">☀ 지금 </Text>
            {view.now}
            {view.updated ? <Text dimColor>{`  ${view.updated}`}</Text> : null}
          </Text>
        )}
        {!panelUp && (
          <Box flexDirection="row" columnGap={1}>
            {chip('내 차례', open.length, 'warning')}
            {chip('돌아감', view.running.length, 'suggestion')}
            {chip('끝남', closed ?? view.finished.length, 'success')}
            {chip('나빠짐', view.board.some(r => r.series) ? worse.length : null, 'error')}
          </Box>
        )}
        {first && !panelUp && (
          <Text wrap="truncate-end" color="error">
            {`▲ ${first.label} ${fmt(first.today)}`}
            <Text dimColor>{` 어제 ${fmt(first.prev)}${worse.length > 1 ? ` · 나빠진 지표 ${worse.length - 1}개 더` : ''}`}</Text>
          </Text>
        )}
        {owe.length > 0 && (
          <Text wrap="wrap">
            <Text bold color={owe.some(p => p.alert) ? 'error' : 'suggestion'}>✉ </Text>
            {owe.map((p, k) => (
              <Text key={`owe-${k}`} color={p.alert ? 'error' : undefined} bold={p.alert}>{`${k ? ' · ' : ''}${p.text}`}</Text>
            ))}
          </Text>
        )}
        {dec && (
          // The selected record, never cut: whose it is on its own line, the whole question wrapped,
          // then each option whole on its own line(s). A band taller than its rows scrolls (the engine's).
          <Box flexDirection="column">
            <Text wrap="truncate-end">
              <Text color="warning" bold>{`▶ ${at + 1}/${open.length} `}</Text>
              <Text dimColor>{dec.session}{(dec.count ?? 1) > 1 ? ` · 외 ${(dec.count ?? 1) - 1}건` : ''}</Text>
            </Text>
            <Text bold wrap="wrap">{dec.head}</Text>
            {dec.options.slice(0, LETTERS.length).map((o, k) => (
              <Button key={`band-opt-${k}`} plain hotkey={LETTERS[k]}
                onPress={() => void answer($, dec, LETTERS[k] ?? '', o)}>
                <Text wrap="wrap">{`${dec.legacy ? optionName(o) : o}${k === recIndex(dec.options, dec.rec) ? ' (권장)' : ''}`}</Text>
              </Button>
            ))}
            {dec.options.length === 0 && dec.late ? <Text dimColor wrap="wrap">{`미루면: ${dec.late}`}</Text> : null}
          </Box>
        )}
        {dec && (panel || card || open.length > 1) && (
          <Box flexDirection="row" columnGap={2}>
            {panel && <Button key="band-go" plain dimColor hotkey="g" onPress={() => void press($, ['go', panel])}>pane 으로</Button>}
            {card && <Button key="band-open" plain dimColor hotkey="g" onPress={() => void openCard($, card)}>pane 으로 (카드 다시 엶)</Button>}
            {open.length > 1 && <Button key="band-next" plain dimColor hotkey="n" onPress={() => void update($, pick, v => v + 1)}>다음</Button>}
          </Box>
        )}
        {dec && keysHint(dec, open.length, panel, card) && <Text dimColor wrap="truncate-end">{keysHint(dec, open.length, panel, card)}</Text>}
      </Box>
    )
  })

  // 데스크 문서를 고친 기록(diff)은 대화 영역에서 한 줄로 접는다. 내용은 띠와 Desk 패널에 이미 있다.
  // ctrl+o(펼쳐 보기)와 실패한 호출은 그대로 둔다.
  on('ui.render', { component: 'ToolUse' }, async ($, e, next) => {
    const { tool, input, isExpanded, isErrored } = e.props
    if (isExpanded || isErrored || !isDeskEdit(tool, (input as { file_path?: unknown } | null)?.file_path)) return next(e)
    const { Text } = $.ui.resolve(e)

    return <Text dimColor>{e.props.isRunning ? '✎ Desk 문서 고치는 중' : '✎ Desk 문서 갱신'}</Text>
  })

  on('ui.render', { component: 'ToolResult' }, async ($, e, next) => {
    const { tool, output, isExpanded, isErrored } = e.props
    if (isExpanded || isErrored || !isDeskEdit(tool, (output as { filePath?: unknown } | null)?.filePath)) return next(e)
    const { Box } = $.ui.resolve(e)

    return <Box />
  })

  on('ui.render', { component: 'Pane', requestId: PANE }, async ($, e) => {
    const { Box, Text, Button } = $.ui.resolve(e)
    const view = await read($, desk)
    if (view === null) return <Text dimColor>데스크 문서가 아직 없습니다 (Desk/YYMMDD.md).</Text>
    const go = (ref: number | string) => () => void press($, ['go', String(ref)])

    const block = (title: string, rows: string[], color?: 'warning') => (
      <Box flexDirection="column" marginTop={1}>
        <Text bold color={color}>{`${title} ${rows.length}`}</Text>
        {rows.length === 0 && <Text dimColor>  없음</Text>}
        {rows.map((text, i) => (
          <Text wrap="wrap" color={color}>{color ? `${i + 1}. ${text}` : `· ${text}`}</Text>
        ))}
      </Box>
    )
    const head = (title: string, n: number, color: 'warning' | 'suggestion' | 'success' | 'error', note = '') => (
      <Text>
        <Text backgroundColor={color} color="inverseText" bold>{` ${title} ${n} `}</Text>
        {note ? <Text dimColor>{`  ${note}`}</Text> : null}
      </Text>
    )
    const rows = queue(view)
    const open = rows.filter(d => !d.answered)
    const at = open.length ? ((await read($, pick)) % open.length + open.length) % open.length : 0
    // 숫자 키는 그 TODO 번호가 처음 보이는 버튼 하나에 붙는다: 내 차례의 `→N`, 아니면 진행 중 줄.
    // 위 두 칸에 나오지 않은 TODO 는 접힌 줄에 수로만 남는다(프롬프트에서 /go N).
    const decNos = new Set(open.filter(d => d.panel).map(d => d.n).filter(n => n > 0))
    const runNos = new Set(view.running.map(itemNo).filter(n => n > 0))
    const covered = new Set([...decNos, ...runNos].filter(n => view.todo.some(it => it.n === n)))
    const rest = view.todo.filter(it => !it.done && !covered.has(it.n))
    const keyOf = (n: number, where: 'dec' | 'run'): string | undefined => {
      if (n < 1 || n > 9) return undefined
      return (decNos.has(n) ? 'dec' : 'run') === where ? String(n) : undefined
    }
    const paneHint = paneKeysHint([...decNos, ...runNos])
    const answered = rows.filter(d => d.answered)
    const worse = worsening(view.board)
    const closed = closedToday(view.board)
    const withSeries = view.board.filter(r => r.series)
    // 막대는 어제보다 나빠진 지표와 교체선이 걸린 지표만. 나머지는 한 줄로(R3).
    const gauged = new Set((view.evals?.gauges ?? []).map(g => g.metric))
    const charted = withSeries.filter(r => change(r.series as Series).worse || gauged.has(r.series?.key ?? ''))
    const calm = withSeries.filter(r => !charted.includes(r))
    const LABEL_W = Math.max(8, ...withSeries.map(r => cells(r.series?.label ?? '')))
    const lead = LABEL_W + 10 // 이름, 오늘 값(4), 어제 대비(5), 칸 하나

    const metric = (r: BoardRow, note = '') => {
      const s = r.series as Series
      const b = bars(s.values)
      const c = change(s)
      const last = s.values.length - 1
      const bar = (row: string[]) => row.map((g, k) => (
        <Text color={k === last ? (c.worse ? 'error' : 'suggestion') : undefined} dimColor={k !== last}>{`${g} `}</Text>
      ))
      return (
        <Box flexDirection="column" key={`metric-${s.key}`}>
          <Text>
            <Text bold={r.warn}>{pad(s.label, LABEL_W)}</Text>
            <Text bold>{(c.today === null ? '-' : fmt(c.today)).padStart(4)}</Text>
            <Text color={c.mark.startsWith('▲') ? (c.worse ? 'error' : 'success') : c.mark.startsWith('▼') ? (c.worse ? 'error' : 'success') : undefined} dimColor={!c.mark || c.mark === '='}>
              {` ${(c.mark || '기록없음'.slice(0, 0)).padEnd(4)} `}
            </Text>
            {bar(b.top)}
          </Text>
          <Text>
            <Text dimColor>{pad(`  최대 ${fmt(b.max)}`, lead)}</Text>
            {bar(b.bottom)}
            {note ? <Text dimColor>{` ${note}`}</Text> : null}
          </Text>
        </Box>
      )
    }

    // 교체선이 있는 지표: 그 창의 합과 유지·수정·교체 구간 띠. 판정이 밀렸으면 그 말을 붙인다(측정값은 판정이 아니다).
    const gaugeRow = (g: Gauge, sr: Series) => {
      const win = sr.values.slice(-g.days)
      const known = win.filter((v): v is number => v !== null)
      const total = known.reduce((x, y) => x + y, 0)
      const z = zone(g, total)
      const late = view.evals?.overdue.some(o => o.name === g.name)
      return (
        <Box flexDirection="column">
          <Text>
            <Text dimColor>{pad('', 2)}</Text>
            {`${g.name} 교체선 · ${g.days}일 합 `}
            <Text bold color={z === 'keep' ? 'success' : z === 'revise' ? 'warning' : 'error'}>{fmt(total)}</Text>
            {known.length < win.length ? <Text dimColor>{` (기록 없는 날 ${win.length - known.length})`}</Text> : null}
          </Text>
          <Text>
            <Text>{'  '}</Text>
            {gaugeCells(g, total).map(c => (
              <Text color={c.zone === 'keep' ? 'success' : c.zone === 'revise' ? 'warning' : 'error'}>{c.ch}</Text>
            ))}
            <Text bold color={z === 'keep' ? 'success' : z === 'revise' ? 'warning' : 'error'}>{`  ${ZONE_KO[z]}`}</Text>
            {late ? <Text dimColor>  판정 전</Text> : null}
          </Text>
          <Text dimColor>{`  유지 ≤${g.keep}  수정 ${g.revise[0]}~${g.revise[1]}  교체 ≥${g.replace}`}</Text>
        </Box>
      )
    }

    // The pane is three blocks: 지금, 내 차례 (one row per open decision), 진행 중 (one row per
    // session). The timeline, answered rows, 예약, 끝남 and the rest of TODO fold into one count line.
    // A row is fitted to the body's width, so it never wraps; the whole question is on the band.
    const cols = Math.max(24, e.props.bodyColumns ?? 56)
    const whoW = Math.max(0, ...open.map(d => cells(whoOf(d))))
    const decRow = (d: QueueRow, k: number) => {
      const arrow = d.panel ? (d.n > 0 ? `→${d.n}` : '→pane') : d.card ? '→카드' : ''
      const letters = d.options.slice(0, 7).map((_, j) => 'abcdefg'[j]).join(' ')
      const lead = `${k === at ? '▶' : ' '} ${pad(whoOf(d), whoW)} `
      const tail = letters ? ` ${letters}` : ''
      const hk = d.panel && open.findIndex(o => o.panel === d.panel) === k ? keyOf(d.n, 'dec') : undefined
      // A plain Button with a hotkey draws `k: ` before its label. A Korean arrow (`→카드`) keeps one
      // spare cell: on the desk at 40 columns the engine gave it one cell less and cut it to `→카` (12-22).
      const spare = arrow && cells(arrow) > arrow.length ? 1 : 0
      const room = cols - cells(lead) - cells(tail) - spare - (arrow ? cells(arrow) + 1 + (hk ? hk.length + 2 : 0) : 0)
      const label = fitCells(topicOf(d.head) + ((d.count ?? 1) > 1 ? ` · 외 ${(d.count ?? 1) - 1}건` : ''), room)
      return (
        <Box key={`dec-${d.key}`} flexDirection="row" columnGap={1}>
          <Button key={`dec-pick-${d.key}`} plain onPress={() => void update($, pick, () => k)}>
            <Text wrap="truncate-end">
              <Text color="warning" bold>{lead}</Text>
              {pad(label, room)}
              {tail ? <Text dimColor>{tail}</Text> : null}
            </Text>
          </Button>
          {d.panel && <Button key={`dec-go-${d.key}`} plain dimColor hotkey={hk} onPress={go(d.panel)}>{arrow}</Button>}
          {!d.panel && d.card && <Button key={`dec-open-${d.key}`} plain dimColor onPress={() => void openCard($, d.card)}>{arrow}</Button>}
        </Box>
      )
    }
    const runRow = (t: string, k: number) => {
      const n = itemNo(t)
      const nos = sessionNos(t)
      const nx = nextCheck(t)
      const lead = `● ${n ? String(n).padEnd(3) : '   '}`
      const name = nos.length > 1 ? `${nos.join('·')}번 (세션 ${nos.length}개)` : itemName(t)
      const tail = nx ? ` ${nx}` : ''
      const hk = n > 0 && view.running.findIndex(t2 => itemNo(t2) === n) === k ? keyOf(n, 'run') : undefined
      const room = Math.max(4, cols - cells(lead) - cells(tail) - (hk ? hk.length + 2 : 0))
      const label = `${lead}${pad(fitCells(name, room), room)}`
      return (
        <Box key={`run-${k}`} flexDirection="row">
          {n > 0
            ? <Button key={`run-go-${k}`} plain hotkey={hk} onPress={go(n)}><Text wrap="truncate-end">{label}</Text></Button>
            : <Text wrap="truncate-end">{label}</Text>}
          {tail ? <Text dimColor wrap="truncate-end">{tail}</Text> : null}
        </Box>
      )
    }
    const folded = [
      view.recent[0] ? `최근 ${view.recent[0].at}` : '최근 기록 없음',
      `예약 ${view.standing.length}`,
      `끝남 ${closed ?? view.finished.length}`,
      `나빠짐 ${withSeries.length ? worse.length : '-'}`,
      view.evals?.overdue.length ? `판정 밀림 ${view.evals.overdue.length}` : '',
      rest.length ? `그 밖 TODO ${rest.length}` : '',
    ].filter(Boolean).join(' · ')

    return (
      <Box flexDirection="column">
        <Text dimColor>{[view.file, view.updated && `갱신 ${view.updated}`].filter(Boolean).join(' · ')}</Text>
        {view.now && <Text wrap="wrap"><Text bold color="claude">☀ </Text><Text bold>{view.now}</Text></Text>}

        <Box flexDirection="column" marginTop={1}>
          {head('내 차례', open.length, 'warning', [answered.length ? `답함 ${answered.length}` : '', `보관 ${view.backlog}`].filter(Boolean).join(' · '))}
          {open.length === 0 && <Text dimColor>  없음</Text>}
          {open.map(decRow)}
        </Box>

        <Box flexDirection="column" marginTop={1}>
          {head('진행 중', view.running.length, 'suggestion')}
          {view.running.length === 0 && <Text dimColor>  없음</Text>}
          {view.running.map(runRow)}
        </Box>

        {view.shelf.length > 0 && block('선반', view.shelf)}

        <Box flexDirection="column" marginTop={1}>
          <Text dimColor wrap="wrap">{folded}</Text>
          {paneHint && <Text wrap="wrap" dimColor>{paneHint}</Text>}
        </Box>

        {worse.length > 0 && (
        <Box flexDirection="column" marginTop={1}>
          {head('나빠짐', worse.length, 'error', withSeries.length ? '0 기준 7일 · 오늘만 색' : '')}
          {withSeries.length === 0 && <Text dimColor>  기록 없음</Text>}
          {withSeries.length > 0 && (
            <Text dimColor>
              {pad('', lead)}
              {(withSeries[0]?.series?.days ?? []).map(d => `${weekday(d)} `).join('')}
            </Text>
          )}
          {charted.map(r => {
            const g = view.evals?.gauges.find(x => x.metric === r.series?.key)
            return (
              <Box flexDirection="column" key={`worse-${r.series?.key}`}>
                {metric(r, g ? '' : '기준 없음')}
                {g ? gaugeRow(g, r.series as Series) : null}
              </Box>
            )
          })}
          {calm.length > 0 && (
            <Text wrap="wrap" dimColor>
              {`그 밖: ${calm.map(r => { const c = change(r.series as Series); return `${r.series?.label} ${c.today === null ? '-' : fmt(c.today)}${c.mark ? ` ${c.mark}` : ''}` }).join(' · ')}`}
            </Text>
          )}
          {view.board.filter(r => !r.series).map(row => (
            <Text wrap="wrap" color={row.warn ? 'warning' : undefined}>
              <Text dimColor={!row.warn}>{`${row.warn ? '!' : '·'} ${row.k}  `}</Text>
              {row.text}
            </Text>
          ))}
          {view.evals && (
            <Box flexDirection="column" marginTop={1}>
              <Text>
                <Text bold>평가</Text>
                <Text dimColor>{`  명부 ${view.evals.members} · `}</Text>
                <Text color={view.evals.overdue.length ? 'error' : undefined}>{`판정 밀림 ${view.evals.overdue.length}`}</Text>
                <Text dimColor>{` · 7일 안 판정 ${view.evals.soon.length}`}</Text>
              </Text>
              {view.evals.overdue.length > 0 && (
                <Text wrap="wrap" dimColor>
                  {`  판정일 지남, 판정 줄 없음: ${dueGroups(view.evals.overdue)}`}
                </Text>
              )}
              {view.evals.soon.length > 0 && (
                <Text wrap="wrap" dimColor>{`  곧 판정: ${dueGroups(view.evals.soon)}`}</Text>
              )}
            </Box>
          )}
        </Box>
        )}
      </Box>
    )
  })

  for (const { name } of COMMANDS) {
    on('command.run', { command: name }, async ($, e) => {
      const argv = toArgv(name, e.args)
      if (typeof argv === 'string') return { text: argv }
      try {
        // PATH 에 기대지 않도록 홈의 brief 를 직접 부른다.
        const ran = await $.process.run(
          ['/bin/sh', '-c', 'exec "$HOME/.local/bin/brief" "$@"', 'brief', ...argv],
          { timeoutMs: 10000 },
        )
        const out = (ran.stdout || ran.stderr).trim()
        void refresh($)

        return { text: out || (ran.exitCode === 0 ? '완료' : `brief 가 코드 ${ran.exitCode} 로 끝났습니다.`) }
      } catch (error) {
        return { text: `brief 를 실행하지 못했습니다: ${String(error)}` }
      }
    })
  }
}
