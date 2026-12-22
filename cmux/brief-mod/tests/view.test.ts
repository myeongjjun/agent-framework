import { expect, test } from 'claude-code/testing'

import { band, DOC, harness, pane, RECORD_DOC } from './desk-doc'
import { cellsOf, keyFindings, lines, paint, recordVisible, show } from './view'
import { parseReplies, recIndex, replyParts, sessionOf, stripMd } from '../hooks/register'

// Run before showing a brief-mod change: `claude plugin test cmux/brief-mod` prints the band and
// the whole Desk pane as drawn (the lower sections a test pane cannot scroll to), and fails when a
// key the view advertises cannot fire from the state its hint names. See tests/view.ts.

// Every section filled: an answered decision, a shelf card, the board, evaluations, TODO rest.
const FULL = DOC(undefined, [{ i: 2, n: 5, answered: true, input_at: '12-02 14:32' }])
  .replace('## 선반\n없음', '## 선반\n- 선반에서: 아이디어 — 열린 질문 A or B? · 다시 열기 `brief shelf open 2`')

const SECTIONS = ['☀ 지금', '최근', ' 내 차례', ' 진행 중', ' 돌아감', '예약', '선반', ' 끝남', ' 나빠짐', '평가', '그 밖 TODO']

test('view check: stable pane arrow, no-session row without arrow, and backlog count', async ($, on) => {
  harness(on, [], { exitCode: 0, stdout: RECORD_DOC(), stderr: '' })
  await $.session.start({ cwd: '/', surface: 'terminal', isInteractive: true })
  const ui = await pane($)
  const tree = (await ui.drawn()) as any
  const rendered = show('Desk pane, recorded decisions', tree, 'pane')
  console.log(rendered)
  expect(rendered).toMatch(/같은 제목 +a b →pane/)
  expect(rendered).toMatch(/세션 없는 질문 +a b/)
  expect(rendered).toContain('보관 3')
  expect(await ui.find({ key: 'dec-go-a2' } as any)).toBeFalsy()
  expect(keyFindings(tree, 'pane')).toEqual([])
  await ui.unmount()
})

test('view check: the band and the Desk pane, every section as drawn, every key reachable as its hint says', async ($, on) => {
  harness(on, [], { exitCode: 0, stdout: FULL, stderr: '' })
  let placed = false
  on('ui.panes', () => ({ value: [{ id: 'desk', title: 'Desk', isShown: placed, isFocused: false, isPlaced: placed }] }))
  await $.session.start({ cwd: '/', surface: 'terminal', isInteractive: true })

  const out: string[] = []
  const found: string[] = []
  for (const [title, mount, site] of [
    ['band, Desk pane not placed (80 columns)', () => band($, 80), 'band'],
    ['band, Desk pane placed (120 columns)', () => { placed = true; return band($, 120) }, 'band'],
    ['Desk pane', () => pane($), 'pane'],
  ] as const) {
    const ui = await mount()
    const tree = (await ui.drawn()) as any
    out.push(show(title, tree, site))
    found.push(...keyFindings(tree, site))
    await ui.unmount()
  }
  console.log(out.join('\n\n'))

  const text = out.join('\n')
  for (const s of SECTIONS) expect(text).toContain(s)
  expect(found).toEqual([])
})

// A band of plain letter Buttons drawn as `a: label` and no line saying the band
// needs the focus first. From the prompt those letters were typed, not pressed.
const btn = (hotkey: string, label: string) => ({ type: 'Button', props: { key: `k-${hotkey}`, label, hotkey, plain: true } })
const row = (...children: any[]) => ({ type: 'Box', props: { flexDirection: 'row', columnGap: 2 }, children })
const col = (...children: any[]) => ({ type: 'Box', props: { flexDirection: 'column' }, children })
const hint = (s: string) => ({ type: 'Text', props: { dimColor: true }, children: [s] })

test('view check catches a band of letter keys with no focus step', () => {
  const letters = col(row(btn('a', '뒤집고 배포'), btn('b', '배포 보류'), btn('g', 'pane 으로'), btn('n', '다음')))
  expect(lines(letters)).toEqual(['a: 뒤집고 배포  b: 배포 보류  g: pane 으로  n: 다음'])
  const f = keyFindings(letters, 'band')
  expect(f).toHaveLength(4)
  expect(f[0]).toContain('"a: 뒤집고 배포" fires a only while the band holds the focus')
})

test('view check: a hint that says the prompt, names no state, or lists an undrawn key is caught', () => {
  const keys = row(btn('a', '가'), btn('g', 'pane 으로'))
  // a letter claimed from the prompt
  expect(keyFindings(col(keys, hint('키: ctrl+x tab 뒤 a·g · 프롬프트에서는 a')), 'band'))
    .toEqual(['band: hint "프롬프트에서는 a" says a works from the prompt, but it fires only while the band holds the focus'])
  // keys with no state, and a key no Button has
  const f = keyFindings(col(keys, hint('키: a·g·n')), 'band')
  expect(f.filter(x => x.includes('without saying how'))).toHaveLength(2)
  expect(f).toContain('band: hint "a·g·n" lists n, but no drawn Button has hotkey n')
  // the pane's digits need the focus too; a band digit answers from an empty prompt
  expect(keyFindings(col(row(btn('1', '1번')), hint('키: 프롬프트에서 1')), 'pane')).toHaveLength(2)
  expect(keyFindings(col(row(btn('1', '예')), hint('키: 프롬프트에서 1')), 'band')).toEqual([])
  // the current wording passes, /go N is a command, not a key
  expect(keyFindings(col(keys, hint('키: ctrl+x tab 뒤 a·g (Esc 로 프롬프트) · 프롬프트에서는 /go 1')), 'band')).toEqual([])
})

// Three records shaped like the ones that were cut in the band: a short one, a long one with three
// long options, and one a session wrote in Markdown with its options inside the question.
const LONG_Q = '배포 서비스 v1.2.3 배포: 운영은 아직 크래시 버그가 있는 v1.2.2 입니다. #11(릴리즈 때 이미지 빌드, 차트 자동 PR 제거)과 ' +
  '릴리즈 PR #10 을 차례로 머지하면, 새 이미지 태그를 확인한 뒤 차트 저장소의 #20(다른 세션의 이동 PR)에 appVersion·tag 를 더해 한 번에 배포 PR 로 만듭니다. 진행할까요?'
const WRAP_RECORDS = [
  { id: 'r1', panel: '', question: '폴더 이름을 바꿀까요?', options: ['바꾼다', '그대로'], recommendation: '바꾼다', due: '', n: 0, answered_at: '' },
  { id: 'r2', panel: 'pane-a', title: '배포 서비스 알림 정리', question: LONG_Q, n: 1, answered_at: '', due: '',
    options: ['#11→#10 머지 후 #20 에 v1.2.3 합치기: 배포 한 번으로 이동과 크래시 수정을 함께 끝냄 (추천)', '#20 과 별도로 v1.2.3 차트 PR 을 따로 올림 (옛 이미지 저장소)', '보류'],
    recommendation: '#11→#10 머지 후 #20 에 합치기' },
  { id: 'r3', panel: '', card: 'card-review-x', question: '**이 판정을 Comment로 게시할까요?** (권장: `Comment`로 기록을 남기기. 다른 선택지는 [게시하지 않기](https://example.invalid/x), Request changes)',
    options: [], recommendation: '', due: '2000-01-01', n: 0, answered_at: '' },
]
const WRAP_DOC = () => DOC() + '\n\u001e\n' + JSON.stringify({ managed: true, backlog: 0, rows: WRAP_RECORDS })

for (const cols of [102, 80]) {
  test(`the band shows each record whole at ${cols} columns: who asks, the whole question, every option; no Markdown`, async ($, on) => {
    harness(on, [], { exitCode: 0, stdout: WRAP_DOC(), stderr: '' })
    on('ui.panes', () => ({ value: [{ id: 'desk', title: 'Desk', isShown: true, isFocused: false, isPlaced: true }] }))
    await $.session.start({ cwd: '/', surface: 'terminal', isInteractive: true })
    const ui = await band($, cols)
    const drawn: string[] = []
    for (const [i, r] of WRAP_RECORDS.entries()) {
      const rows = paint((await ui.drawn()) as any, cols)
      drawn.push(`── ${r.id} at ${cols} ──`, ...rows)
      // Whole: the question and every option, as the record has them less the Markdown marks.
      expect(recordVisible(rows, stripMd(r.question), r.options).missing).toEqual([])
      // Only the 지금 line may end in an ellipsis; nothing of the record does, and no row is wider than the band.
      const record = rows.slice(rows.findIndex(l => l.startsWith('▶')))
      expect(record.filter(l => l.endsWith('…'))).toEqual([])
      expect(rows.every(l => [...l].reduce((w, ch) => w + (/[가-힣]/.test(ch) ? 2 : 1), 0) <= cols)).toBe(true)
      expect(rows.join('\n')).not.toMatch(/\*\*|`|\]\(/)
      if (i < WRAP_RECORDS.length - 1) await ui.press({ key: 'band-next' } as any)
    }
    console.log(drawn.join('\n'))
    const text = drawn.join('\n')
    // Who asks: the TODO number and title, the shelf card, or none.
    expect(text).toContain('▶ 2/3 1번 배포 서비스 알림 정리')
    expect(text).toContain('▶ 3/3 선반 카드 card-review-x')
    expect(text).toContain('▶ 1/3 맡은 세션 없음')
    // The long question wraps over several rows instead of one cut row.
    expect(text.split('\n').filter(l => l.startsWith('▶ 2/3')).length).toBe(1)
    expect(text).toContain('a: 바꾼다 (권장)')
    await ui.unmount()
  })
}

test('stripMd drops bold, code and link marks and keeps the words', () => {
  expect(stripMd('**이 판정을** `Comment`로 [게시](https://x.invalid/a) 할까요?')).toBe('이 판정을 Comment로 게시 할까요?')
  expect(stripMd('a * b, 2*3')).toBe('a * b, 2*3')
})

test('the recommended option: same text first, else the only prefix match, else none', () => {
  expect(recIndex(['A / B', 'C'], 'C')).toBe(1)
  expect(recIndex(['#11→#10 머지 후 #20 에 v1.2.3 합치기 (추천)', '보류'], '#11→#10 머지 후 #20 에 합치기')).toBe(-1)
  expect(recIndex(['지금 배포 + push', '지금 배포, push 는 안 함'], '지금 배포')).toBe(-1)
  expect(recIndex(['남긴다', '그대로'], '남긴다: 이유')).toBe(0)
  expect(recIndex(['x'], '')).toBe(-1)
})

test('who asks: TODO number and title, a pane title, a shelf card, or none', () => {
  const todo = [{ n: 2, panel: 'p2', title: '둘째', do: '', done: false, review: false }]
  expect(sessionOf({ n: 2, panel: 'p2' }, todo)).toBe('2번 둘째')
  expect(sessionOf({ n: 0, panel: 'p9', title: '제목' }, todo)).toBe('제목')
  expect(sessionOf({ n: 0, panel: 'abcdef0123' }, todo)).toBe('pane abcdef01')
  expect(sessionOf({ n: 0, panel: '', card: 'c-1' }, todo)).toBe('선반 카드 c-1')
  expect(sessionOf({ n: 0, panel: '' }, todo)).toBe('맡은 세션 없음')
})

test('the painter cuts a truncate-end Text with an ellipsis and wraps a wrap Text', () => {
  const long = 'ㄱ'.repeat(10) + ' 다음 낱말'
  expect(paint({ type: 'Text', props: { wrap: 'truncate-end' }, children: [long] }, 12)).toEqual(['ㄱㄱㄱㄱㄱ…'])
  expect(paint({ type: 'Text', props: { wrap: 'wrap' }, children: ['가나 다라 마바'] }, 6)).toEqual(['가나', '다라', '마바'])
})

// The answer-debt line: `brief reply status --json` is the 7th part of the load.
const REPLIES = (v: unknown) => DOC() + '\n\u001e\n{}\n\u001e\n' + JSON.stringify(v)
const OWED = {
  owed: 2, overdue: ['mail-1'], due_hours: 4, work_hours: true,
  oldest: { ref: 'mail-1', from: 'peer', work_s: 18000, age: '5시간', panel: '', title: '' },
  receive: { ok: true, text: '받기 정상', at: 0 },
}

test('view check: the band shows the answer-debt line, red when one is overdue', async ($, on) => {
  harness(on, [], { exitCode: 0, stdout: REPLIES(OWED), stderr: '' })
  await $.session.start({ cwd: '/', surface: 'terminal', isInteractive: true })
  const ui = await band($, 80)
  const tree = (await ui.drawn()) as any
  const out = show('band, two answers owed, one overdue (80 columns)', tree, 'band')
  console.log(out)
  expect(out).toContain('✉ 답 빚 2건 · 가장 오래 5시간(근무 시간) peer · 기한 넘김 1 · 받기 정상')
  expect(keyFindings(tree, 'band')).toEqual([])
  await ui.unmount()
})

test('answer-debt line: hidden when nothing is owed and receiving works; shown when receiving fails', () => {
  const none = parseReplies(JSON.stringify({ ...OWED, owed: 0, overdue: [], oldest: null }))
  expect(replyParts(none)).toEqual([])
  const down = parseReplies(JSON.stringify({ ...OWED, owed: 0, overdue: [], oldest: null, receive: { ok: false, text: '꺼져 있음' } }))
  expect(replyParts(down).map(p => p.text)).toEqual(['답 빚 없음', '받기 안 됨: 꺼져 있음'])
  expect(replyParts(down)[1]?.alert).toBe(true)
  expect(parseReplies('')).toBeNull()
  const one = parseReplies(JSON.stringify({ ...OWED, owed: 1, overdue: [], receive: null }))
  expect(replyParts(one).map(p => p.text)).toEqual(['답 빚 1건', '가장 오래 5시간(근무 시간) peer'])
})

// The goal of the three-block pane: each decision and each running session takes one row at the
// pane's width, long questions included; the whole question is the band's.
test('view check: every decision row and running row of the Desk pane paints to one line', async ($, on) => {
  const long = 'prod kubectl 가드 수정 두 건이 아직 main 에 없습니다: 스크립트 안의 prod 쓰기 차단(1ac8775)과 우회 차단(812dd82). 터미널에서 직접 실행해 주세요'
  const parts = RECORD_DOC().split('\u001e')
  const state = JSON.parse(parts[5] ?? '{}')
  state.decisions.push({ ...state.decisions[1], id: 'a9', question: long, options: ['실행함', '나중에'] })
  state.decisions.push({ ...state.decisions[0], id: 'a8', question: 'x'.repeat(90), n: 3 })
  state.decisions.push({ ...state.decisions[1], id: 'a7', card: '261222-kibana-proxy', question: 'kibana-proxy-prod: 런북 커밋을 합칠까?', options: ['합친다', '둔다'] })
  parts[5] = JSON.stringify(state)
  harness(on, [], { exitCode: 0, stdout: parts.join('\u001e'), stderr: '' })
  await $.session.start({ cwd: '/', surface: 'terminal', isInteractive: true })
  for (const cols of [40, 56, 80]) {
    const ui = await $.ui.mount({ plugin: 'brief-nav', component: 'Pane', surface: 'terminal', requestId: 'desk',
      props: { id: 'desk', title: 'Desk', placement: 'dock', bodyColumns: cols } } as any)
    const tree = (await ui.drawn()) as any
    const rowsOf = (key: RegExp) => {
      const find = (n: any): any[] => (typeof n === 'string' ? [] : [...(n.type === 'Box' && key.test(String(n.props?.key ?? '')) ? [n] : []), ...(n.children ?? []).flatMap(find)])
      return find(tree)
    }
    const decs = rowsOf(/^dec-/)
    const runs = rowsOf(/^run-/)
    expect(decs).toHaveLength(5)
    expect(runs).toHaveLength(2)
    for (const r of [...decs, ...runs]) expect(paint(r, cols)).toHaveLength(1)
    // The shelf-card arrow is drawn whole with a cell to spare (the desk cut `→카드` to `→카` at 40).
    const card = paint(decs.find((r: any) => r.props.key === 'dec-a7'), cols)[0] ?? ''
    expect(card).toMatch(/→카드$/)
    expect(cellsOf(card)).toBeLessThan(cols)
    expect(lines(tree).join('\n')).toContain('데스크 prod kubectl 가드')
    await ui.unmount()
  }
})
