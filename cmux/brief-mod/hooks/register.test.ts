import { expect, test } from 'claude-code/testing'

import { bars, change, parseAsks, parseDecision, parseDesk, queue } from './register'
import { band, BOARD, DOC, harness, pane, RECORD_DOC, series } from '../tests/desk-doc'

test('/go 2 runs `brief go 2` and shows its output', async ($, on) => {
  const calls: string[][] = []
  harness(on, calls)
  await $.session.start({ cwd: '/', surface: 'terminal', isInteractive: true })

  const ran = await $.command.run({ command: 'go', args: '2' })

  expect(ran.text).toBe('이동: 세션')
  expect(calls.length).toBe(1)
  expect(calls[0].slice(-3)).toEqual(['brief', 'go', '2'])
})

test('/done 3 undo maps to --undo, /today to show, and a bare /go explains itself', async ($, on) => {
  const calls: string[][] = []
  harness(on, calls)
  await $.session.start({ cwd: '/', surface: 'terminal', isInteractive: true })

  await $.command.run({ command: 'done', args: '3 undo' })
  await $.command.run({ command: 'today' })
  const bare = await $.command.run({ command: 'go' })

  expect(calls[0].slice(-3)).toEqual(['done', '3', '--undo'])
  expect(calls[1].slice(-1)).toEqual(['show'])
  expect(calls.length).toBe(2)
  expect(bare.text).toMatch(/번호/)
})

test('a brief failure is shown, not swallowed', async ($, on) => {
  const calls: string[][] = []
  harness(on, calls, { exitCode: 1, stdout: '', stderr: 'brief: 목록에 9번이 없습니다 (총 7개)\n' })
  await $.session.start({ cwd: '/', surface: 'terminal', isInteractive: true })

  const ran = await $.command.run({ command: 'go', args: '9' })

  expect(ran.text).toBe('brief: 목록에 9번이 없습니다 (총 7개)')
})

test('/done 2 keep maps to --keep and a session name passes through', async ($, on) => {
  const calls: string[][] = []
  harness(on, calls)
  await $.session.start({ cwd: '/', surface: 'terminal', isInteractive: true })

  await $.command.run({ command: 'done', args: '2 keep' })
  await $.command.run({ command: 'done', args: '세션 이름 now' })
  const bare = await $.command.run({ command: 'done', args: 'keep' })

  expect(calls[0].slice(-3)).toEqual(['done', '2', '--keep'])
  expect(calls[1].slice(-3)).toEqual(['done', '세션 이름', '--now'])
  expect(calls.length).toBe(2)
  expect(bare.text).toContain('/done')
})


test('parseDecision reads the head, TODO number, options after 선택: and the 미루면 clause from today\'s prose', () => {
  const d = parseDecision('**5차 판을 배포할지** — `협업`(1번) · 선택: ① 뒤집고 배포(점검 재개) ② 배포 보류 · 미루면: 꺼진 채'.replace(/\*\*/g, ''))
  expect(d).toEqual({ head: '5차 판을 배포할지', n: 1, options: ['뒤집고 배포(점검 재개)', '배포 보류'], late: '꺼진 채' })
  expect(parseDecision('정정할지 — 맡은 세션 없음 · 선택: 수정 / 정정 / 둠').options).toEqual(['수정', '정정', '둠'])
  // `남은 선택:` 은 따로 답할 질문 목록이지 고르는 선택지가 아니다. 키로 답하게 하지 않는다.
  expect(parseDecision('답하기 — `문서`(5번) · 보고: 남은 선택: ① 가 ② 나').options).toEqual([])
  // 꼬리가 하나도 없는 옛 줄도 깨지지 않는다.
  expect(parseDecision('그냥 결정')).toEqual({ head: '그냥 결정', n: 0, options: [], late: '' })
})

test('bars start at zero, mark a missing day and a zero day, and today\'s change is against yesterday', () => {
  const b = bars([null, 0, 16, 32])
  expect(b.max).toBe(32)
  expect(b.bottom).toEqual(['··', '__', '██', '██'])
  expect(b.top).toEqual(['  ', '  ', '  ', '██'])
  // 지난 기록의 최소값이 아니라 0 이 바닥이다: 24 와 16 은 거의 같은 높이로 보인다.
  expect(bars([24, 16]).bottom).toEqual(['██', '██'])
  expect(change(series('stale', 's', [1, 2, 3, 4, 5, 8, 9]) as any)).toEqual({ today: 9, prev: 8, mark: '▲1', worse: true })
  expect(change(series('stale', 's', [1, 2, 3, 4, 5, null, 9]) as any).mark).toBe('')
})

test('the band: now, the worst metric, and the next decision with a/b keys; chips only while the Desk pane is not placed', async ($, on) => {
  const calls: string[][] = []
  harness(on, calls, { exitCode: 0, stdout: DOC(), stderr: '' })
  on('prompt.fill', (_: unknown, e: any) => { calls.push(['fill', e.text]); return { isFilled: true } })
  on('ui.toast', () => ({ value: undefined }))
  await $.session.start({ cwd: '/', surface: 'terminal', isInteractive: true })
  const ui = await band($, 100)

  const now = await ui.find({ type: 'Text', text: /1번이 배포할지/ })
  expect(now?.text).toContain('지금')
  // The desk writes up to two sentences there: the line wraps, it is never cut.
  expect(now?.props.wrap).toBe('wrap')
  // The pane is not placed in this harness, so the four counts stand in for it.
  expect((await ui.find({ type: 'Text', text: /^ 내 차례/ }))?.text).toBe(' 내 차례 3 ')
  expect((await ui.find({ type: 'Text', text: /^ 끝남/ }))?.text).toBe(' 끝남 21 ')
  expect((await ui.find({ type: 'Text', text: /^▲/ }))?.text).toBe('▲ 하루 넘게 멈춤 9 어제 8')
  // The selected record: whose it is on the ▶ line, then the whole question on its own.
  expect((await ui.find({ type: 'Text', text: /^▶/ }))?.text).toBe('▶ 1/3 1번 A')
  expect((await ui.find({ type: 'Text', text: /^5차 판을/ }))?.props.wrap).toBe('wrap')
  // The letter keys fire only while the band holds the focus (ctrl+x tab or a click), never from
  // the prompt, so the band says how to press them; /go N works from the prompt.
  expect((await ui.find({ type: 'Text', text: /^키:/ }))?.text).toBe('키: ctrl+x tab 뒤 a·b·c·g·n (Esc 로 프롬프트) · 프롬프트에서는 /go 1')

  await ui.press({ key: 'band-opt-1' } as any)
  expect(calls.find(c => c[0] === 'fill')).toEqual(['fill', '1번 5차 판을 배포할지 → b. 배포 보류'])
  await ui.press({ key: 'band-go' } as any)
  expect(calls.filter(c => c.includes('go')).map(c => c.slice(-2))).toEqual([['go', 'pane-a']])

  // [n] next: a decision with no session has a/b/c keys and no key to its pane.
  await ui.press({ key: 'band-next' } as any)
  expect((await ui.find({ type: 'Text', text: /^▶/ }))?.text).toBe('▶ 2/3 맡은 세션 없음')
  expect(await ui.find({ type: 'Text', text: /^답글 두 줄을 정정할지$/ })).toBeTruthy()
  expect(await ui.find({ key: 'band-go' } as any)).toBeFalsy()
  await ui.unmount()
})

test('the band drops the four counts while the Desk pane is placed beside it', async ($, on) => {
  harness(on, [], { exitCode: 0, stdout: DOC(), stderr: '' })
  on('ui.panes', () => ({ value: [{ id: 'desk', title: 'Desk', isShown: true, isFocused: false, isPlaced: true }] }))
  await $.session.start({ cwd: '/', surface: 'terminal', isInteractive: true })
  const ui = await band($, 100)

  expect(await ui.find({ type: 'Text', text: /^ 내 차례/ })).toBeFalsy()
  expect((await ui.find({ type: 'Text', text: /^▶/ }))?.text).toBe('▶ 1/3 1번 A')
  await ui.unmount()
})

test('the band degrades: no board, no timeline, only old prose lines', async ($, on) => {
  const doc = ['Desk/261112.md', '# Desk 11-12  ·  갱신 14:20', '**지금**: x.', '## 결정 필요', '- **정할 것 하나** — `세션 A` · 권고: 고정 · 기한: 2000-01-01',
    '\u001e', JSON.stringify({ items: [{ title: 'A', do: 'x', done: false }] })].join('\n')
  harness(on, [], { exitCode: 0, stdout: doc, stderr: '' })
  await $.session.start({ cwd: '/', surface: 'terminal', isInteractive: true })
  const ui = await band($, 80)

  expect((await ui.find({ type: 'Text', text: /^ 내 차례/ }))?.text).toBe(' 내 차례 1 ')
  // No record: the count is '-', not a made-up 0.
  expect((await ui.find({ type: 'Text', text: /^ 나빠짐/ }))?.text).toBe(' 나빠짐 - ')
  expect(await ui.find({ type: 'Text', text: /^▲/ })).toBeFalsy()
  expect((await ui.find({ type: 'Text', text: /^▶/ }))?.text).toBe('▶ 1/1 맡은 세션 없음')
  expect(await ui.find({ type: 'Text', text: /^정할 것 하나$/ })).toBeTruthy()
  expect(await ui.find({ key: 'band-opt-0' } as any)).toBeFalsy()
  await ui.unmount()
})

test('desk document edits fold to one line; other edits and ctrl+o stay as they are', async ($, on) => {
  const calls: string[][] = []
  harness(on, calls, { exitCode: 0, stdout: '', stderr: '' })
  await $.session.start({ cwd: '/', surface: 'terminal', isInteractive: true })
  const row = (file_path: string, isExpanded = false) => $.ui.mount({
    plugin: 'brief-nav', component: 'ToolUse', surface: 'terminal',
    props: { tool_use_id: 't1', tool: 'Edit', input: { file_path, old_string: 'a', new_string: 'b' }, isRunning: false, isErrored: false, isInterrupted: false, isExpanded },
  } as any)

  const folded = await row('/vault/Daily/Desk/261112.md')
  expect((await folded.find({ type: 'Text', text: /Desk 문서 갱신/ }))?.text).toBe('✎ Desk 문서 갱신')
  await folded.unmount()
  for (const ui of [await row('/vault/Daily/2026-11-12.md'), await row('/vault/Daily/Desk/261112.md', true)]) {
    expect(await ui.find({ type: 'Text', text: /Desk 문서 갱신/ })).toBeFalsy()
    await ui.unmount()
  }
})

test('the Desk pane: recent, one ordered queue with verb tags, and 7-day bars with the replacement line and overdue verdicts', async ($, on) => {
  const calls: string[][] = []
  harness(on, calls, { exitCode: 0, stdout: DOC(), stderr: '' })
  await $.session.start({ cwd: '/', surface: 'terminal', isInteractive: true })
  const ui = await pane($)

  expect((await ui.find({ type: 'Text', text: /^최근$/ }))).toBeTruthy()
  expect((await ui.find({ type: 'Text', text: /순찰 8건/ }))?.text).toBe('12:13  순찰 8건: 1번이 선택 창을 띄움')
  // One queue in the desk's order; the tag says what to do: 답 (in its pane), 고름 (desk places), 직접.
  expect((await ui.find({ type: 'Text', text: /5차 판을/ }))?.text).toBe('▶  1 답   1번 5차 판을 배포할지  a b c')
  expect((await ui.find({ type: 'Text', text: /답글 두 줄/ }))?.text).toBe('   2 고름 답글 두 줄을 정정할지  a b c')
  expect((await ui.find({ type: 'Text', text: /남은 선택 6가지/ }))?.text).toBe('   3 답   5번 남은 선택 6가지에 답하기')
  expect((await ui.find({ type: 'Text', text: /데스크 문서 1/ }))?.text).toBe(' 끝남 1   데스크 문서 1 · 닫은 세션 21')
  // Bars: name, today, change, top cells; the bottom row starts with the max.
  // Only metrics that got worse or carry a replacement line get bars; the rest share one line.
  expect(await ui.find({ type: 'Text', text: /^결정 대기 +16/ })).toBeFalsy()
  expect((await ui.find({ type: 'Text', text: /^그 밖/ }))?.text).toBe('그 밖: 검토 없이 완료 18 ▼18 · 결정 대기 16 ▼13')
  expect((await ui.find({ type: 'Text', text: /최대 16/ }))?.text).toMatch(/최대 16 +·· ██ ██ ██ ██ ██ ██  기준 없음$/)
  expect((await ui.find({ type: 'Text', text: /^하루 넘게 멈춤/ }))?.text).toMatch(/^하루 넘게 멈춤 +9 ▲1 +██ ██ ██ ██ {4}▁▁ $/)
  expect((await ui.find({ type: 'Text', text: /목 금 토/ }))?.text).toMatch(/목 금 토 일 월 화 수 $/)
  // A metric with a replacement line shows the window sum, its zone, and that no verdict is written yet.
  expect((await ui.find({ type: 'Text', text: /교체선 ·/ }))?.text).toBe('  desk 교체선 · 7일 합 5')
  expect((await ui.find({ type: 'Text', text: /◆/ }))?.text).toMatch(/◆.*  교체 후보  판정 전$/)
  expect((await ui.find({ type: 'Text', text: /유지 ≤1/ }))?.text).toBe('  유지 ≤1  수정 2~4  교체 ≥5')
  expect((await ui.find({ type: 'Text', text: /차단 훅/ }))?.text).toBe('· 개선: 차단 훅  w48 · 확인함')
  expect((await ui.find({ type: 'Text', text: /^평가/ }))?.text).toBe('평가  명부 14 · 판정 밀림 2 · 7일 안 판정 1')
  expect((await ui.find({ type: 'Text', text: /판정 줄 없음/ }))?.text).toBe('  판정일 지남, 판정 줄 없음: 12-01 desk, helper-agent')

  // TODO lists only sessions not already shown above; number keys still reach each session once.
  expect((await ui.find({ type: 'Text', text: /^그 밖 TODO/ }))?.text).toBe('그 밖 TODO 1  전체 1/2 · 위 칸에 나온 1')
  // Number keys fire only while the pane holds the focus (a click or ctrl+x tab), never from the
  // prompt, so the pane says how to press them; /go N works from the prompt.
  expect((await ui.find({ type: 'Text', text: /^키: 클릭/ }))?.text).toBe('키: 클릭이나 ctrl+x tab 으로 이 칸을 고른 뒤 1·2 (Esc 로 프롬프트) · 프롬프트에서는 /go N')
  expect(await ui.find({ key: 'todo-go-1' } as any)).toBeFalsy()
  expect((await ui.findAll({ type: 'Button' } as any)).filter((x: any) => x.props.hotkey === '5')).toHaveLength(0)
  expect((await ui.find({ key: 'dec-go-0' } as any))?.props.hotkey).toBe('1')
  expect((await ui.find({ key: 'todo-go-2' } as any))?.props.hotkey).toBe('2')
  // 예약 sits with the running work, above the finished list.
  const order = [...new Set((await ui.findAll({ type: 'Text', text: /^(예약 \d| 끝남 \d)/ })).map(x => x.text.split(' ').filter(Boolean)[0]))]
  expect(order).toEqual(['예약', '끝남'])
  await ui.press({ key: 'todo-go-2' } as any)
  await ui.press({ key: 'run-go-0' } as any)
  // A queue row with a session has its own `→ N번` button to that pane; one without has none.
  // TODO 5 is missing from the snapshot: do not offer a dead numeric fallback.
  expect(await ui.find({ key: 'dec-go-2' } as any)).toBeFalsy()
  expect(await ui.find({ key: 'dec-go-1' } as any)).toBeFalsy()
  expect(calls.filter(c => c.includes('go')).map(c => c.slice(-2))).toEqual([['go', '2'], ['go', '21']])
  // A queue row puts that decision on the band.
  await ui.press({ key: 'dec-pick-2' } as any)
  await ui.unmount()
  const b = await band($, 100)
  expect((await b.find({ type: 'Text', text: /^▶/ }))?.text).toBe('▶ 3/3 5번')
  expect(await b.find({ type: 'Text', text: /^남은 선택 6가지에 답하기$/ })).toBeTruthy()
  await b.unmount()
})

test('a decision the user already answered in its pane is drawn as answered, not as open', async ($, on) => {
  // i=0 is answered; i=2 claims TODO 2 but the line says 5번 (the document changed in between), so it is ignored.
  const doc = DOC([], [{ i: 0, n: 1, answered: true, input_at: '12-02 14:31' }, { i: 2, n: 2, answered: true, input_at: '12-02 14:32' }])
  harness(on, [], { exitCode: 0, stdout: doc, stderr: '' })
  await $.session.start({ cwd: '/', surface: 'terminal', isInteractive: true })

  const p = await pane($)
  expect((await p.find({ type: 'Text', text: /5차 판/ }))?.text).toBe('  ✓ 1번 5차 판을 배포할지 · 답함, 확인 대기 (14:31 입력)')
  expect((await p.find({ type: 'Text', text: /^ 내 차례/ }))?.text).toBe(' 내 차례 2   답함 1 · 줄을 누르면 띠에 올림')
  // 지표 기록이 없으면 나빠짐은 '기록 없음'이다(지어내지 않는다).
  expect((await p.find({ type: 'Text', text: /^  기록 없음$/ }))).toBeTruthy()
  await p.unmount()

  const b = await band($, 140)
  expect(await b.find({ type: 'Text', text: /5차 판/ })).toBeFalsy()
  expect((await b.find({ type: 'Text', text: /^ 내 차례/ }))?.text).toBe(' 내 차례 2 ')
  await b.unmount()
})

test('the shelf line is drawn in the Desk pane and is not counted as a decision', async ($, on) => {
  const doc = [
    'Desk/261125.md',
    '# Desk 11-25  ·  갱신 09:00',
    '**지금**: 결정 없음.',
    '## 결정 필요',
    '없음',
    '## 오늘 끝난 것',
    '## 선반',
    '- 선반에서: 아이디어 선반 — 열린 질문 A or B? · 다시 열기 `brief shelf open 2`',
    '## 타임라인 (최신이 위)',
    '\u001e',
    JSON.stringify({ items: [{ title: 'A', do: 'x', done: false }] }),
  ].join('\n')
  harness(on, [], { exitCode: 0, stdout: doc, stderr: '' })
  await $.session.start({ cwd: '/', surface: 'terminal', isInteractive: true })

  const b = await band($, 140)
  expect((await b.find({ type: 'Text', text: /^ 내 차례/ }))?.text).toBe(' 내 차례 0 ')
  expect(await b.find({ type: 'Text', text: /^▶/ })).toBeFalsy()
  await b.unmount()

  const p = await pane($)
  expect((await p.find({ type: 'Text', text: /^선반 1$/ }))?.text).toBe('선반 1')
  expect((await p.find({ type: 'Text', text: /아이디어 선반/ }))?.text).toContain('brief shelf open 2')
  await p.unmount()
})

test('a second session.start adds no second refresh timer and no second registration', async ($, on) => {
  const registered: string[] = []
  let timers = 0
  let opened = 0
  on('command.register', (_: unknown, e: any) => {
    registered.push(e.name ?? e.command?.name)
    return { value: { command: e.name ?? e.command?.name } }
  })
  on('session.start', (_: unknown, e: any) => ({ cwd: e.cwd }))
  on('ui.open', () => { opened += 1; return { value: { isPlaced: false } } })
  on('clock.every', () => { timers += 1; return { value: undefined } })
  on('process.run', () => ({ value: { exitCode: 0, stdout: '이동: 세션\n', stderr: '' } }))

  await $.session.start({ cwd: '/', surface: 'terminal', isInteractive: true })
  await $.session.start({ cwd: '/', surface: 'terminal', isInteractive: true })

  expect(timers).toBe(1)
  expect(opened).toBe(1)
  expect(registered.filter(n => n === 'go').length).toBe(1)
  expect(registered.filter(n => n === 'desk').length).toBe(1)
  const ran = await $.command.run({ command: 'go', args: '2' })
  expect(ran.text).toBe('이동: 세션')
})

test('recorded decisions use panel IDs, need no TODO number, and ownerless rows have no arrow', async ($, on) => {
  const calls: string[][] = []
  harness(on, calls, { exitCode: 0, stdout: RECORD_DOC(), stderr: '' })
  await $.session.start({ cwd: '/', surface: 'terminal', isInteractive: true })
  const p = await pane($)
  expect((await p.find({ key: 'dec-go-a1' } as any))?.text).toBe('→ pane')
  expect(await p.find({ key: 'dec-go-a2' } as any)).toBeFalsy()
  expect((await p.find({ type: 'Text', text: /^보관/ }))?.text).toBe('보관 3건')
  await p.press({ key: 'dec-go-a1' } as any)
  await p.unmount()
  const b = await band($, 100)
  await b.press({ key: 'band-go' } as any)
  expect(calls.filter(c => c.includes('go')).map(c => c.slice(-2))).toEqual([
    ['go', 'pane-stable'], ['go', 'pane-stable'],
  ])
  await b.unmount()
})

test('record snapshots replace old prose; empty records clear the queue', () => {
  const v = parseDesk(RECORD_DOC())
  expect(queue(v)).toHaveLength(2)
  expect(queue(v).map(r => r.answered)).toEqual(['', ''])
  const empty = DOC() + '\n\u001e\n' + JSON.stringify({ managed: true, decisions: [], backlog: 0 })
  expect(queue(parseDesk(empty))).toEqual([])
  const legacy = DOC().replace('(1번)', '(1번, more)').replace('(5번)', '(1번) and (2번)')
  expect(parseDesk(legacy).decisionPanels).toEqual(['pane-a', '', ''])
})

test('identical decision titles still navigate to distinct panes after TODO renumbering', async ($, on) => {
  const parts = RECORD_DOC().split('\u001e')
  const state = JSON.parse(parts[5] ?? '{}')
  state.decisions.push({ ...state.decisions[0], id: 'a3', panel: 'pane-other' })
  parts[5] = JSON.stringify(state)
  const calls: string[][] = []
  harness(on, calls, { exitCode: 0, stdout: parts.join('\u001e'), stderr: '' })
  await $.session.start({ cwd: '/', surface: 'terminal', isInteractive: true })
  const ui = await pane($)
  await ui.press({ key: 'dec-go-a1' } as any)
  await ui.press({ key: 'dec-go-a3' } as any)
  expect(calls.filter(c => c.includes('go')).map(c => c.slice(-2))).toEqual([
    ['go', 'pane-stable'], ['go', 'pane-other'],
  ])
  await ui.unmount()
})

test('typed rows preserve punctuation, stable keys and exact choice text', async ($, on) => {
  const parts = RECORD_DOC().split('\u001e')
  const state = JSON.parse(parts[5] ?? '{}')
  const question = 'Choose — A / B (2번) · detail?'
  const options = ['A / B (keep)', '② literal · 선택: C']
  state.decisions[0] = { ...state.decisions[0], question, options }
  parts[5] = JSON.stringify(state)
  const calls: string[][] = []
  harness(on, calls, { exitCode: 0, stdout: parts.join('\u001e'), stderr: '' })
  on('prompt.fill', (_: unknown, e: any) => { calls.push(['fill', e.text]); return { isFilled: true } })
  on('ui.toast', () => ({ value: undefined }))
  await $.session.start({ cwd: '/', surface: 'terminal', isInteractive: true })
  const b = await band($, 120)
  // The exact choice text, marked when it is the recommendation; the answer carries the text alone.
  expect((await b.find({ key: 'band-opt-0' } as any))?.text).toBe(`${options[0]} (권장)`)
  await b.press({ key: 'band-opt-1' } as any)
  expect(calls.find(c => c[0] === 'fill')).toEqual(['fill', `${question} → b. ${options[1]}`])
  await b.unmount()
  const p = await pane($)
  expect((await p.find({ key: 'dec-pick-a1' } as any))?.text).toContain(question)
  await p.unmount()
  state.decisions.reverse()
  expect(queue(parseDesk(parts.slice(0, 5).join('\u001e') + '\u001e' + JSON.stringify(state))).map(r => r.key)).toEqual(['a2', 'a1'])
})

test('input dims every raised question in the pane without losing its record', async ($, on) => {
  const parts = RECORD_DOC().split('\u001e')
  const state = JSON.parse(parts[5] ?? '{}')
  state.decisions = state.decisions.map((r: any) => ({ ...r, panel: 'pane-stable', answered_at: '12-02 14:32' }))
  parts[5] = JSON.stringify(state)
  const raw = parts.join('\u001e')
  expect(queue(parseDesk(raw))).toHaveLength(2)
  harness(on, [], { exitCode: 0, stdout: raw, stderr: '' })
  await $.session.start({ cwd: '/', surface: 'terminal', isInteractive: true })
  const ui = await pane($)
  const row = await ui.find({ type: 'Text', text: /같은 제목.*답함, 확인 대기/ })
  expect(row?.props.dimColor).toBe(true)
  expect((await ui.find({ type: 'Text', text: /세션 없는 질문.*답함, 확인 대기/ }))?.props.dimColor).toBe(true)
  expect(await ui.find({ key: 'dec-pick-a1' } as any)).toBeFalsy()
  await ui.unmount()
})

test('legacy undated and future rows count only as backlog; malformed typed rows fall back', () => {
  const raw = ['Desk/test.md', '## 결정 필요', '- Undated — no pane',
    '- Future — no pane · 기한: 2999-01-01', '- Due — no pane · 기한: 2000-01-01'].join('\n')
  const v = parseDesk(raw)
  expect(queue(v).map(r => r.head)).toEqual(['Due'])
  expect(v.backlog).toBe(2)
  expect(parseAsks([{ id: 'a1', panel: '', options: ['A'] }])).toBe(null)
})

test('pane summaries draw once on Desk and band while answers keep the representative question', async ($, on) => {
  const parts = RECORD_DOC().split('\u001e')
  const state = JSON.parse(parts[5] ?? '{}')
  const first = state.decisions[0]
  state.decisions = [
    ...Array.from({ length: 37 }, (_, i) => ({ ...first, id: `a${i + 10}`, question: `Proposal ${i}?` })),
    state.decisions[1],
  ]
  state.rows = [{ ...state.decisions[0], count: 37 }, state.decisions[37]]
  parts[5] = JSON.stringify(state)
  const raw = parts.join('\u001e')
  expect(queue(parseDesk(raw))).toHaveLength(2)
  const calls: string[][] = []
  harness(on, calls, { exitCode: 0, stdout: raw, stderr: '' })
  on('prompt.fill', (_: unknown, e: any) => { calls.push(['fill', e.text]); return { isFilled: true } })
  on('ui.toast', () => ({ value: undefined }))
  await $.session.start({ cwd: '/', surface: 'terminal', isInteractive: true })
  const p = await pane($)
  expect((await p.find({ key: 'dec-pick-a10' } as any))?.text).toContain('Proposal 0? · 외 36건')
  expect(await p.find({ key: 'dec-pick-a11' } as any)).toBeFalsy()
  expect((await p.find({ key: 'dec-pick-a2' } as any))?.text).toContain('세션 없는 질문')
  await p.press({ key: 'dec-go-a10' } as any)
  expect(calls.some(c => c.slice(-2).join(' ') === 'go pane-stable')).toBe(true)
  await p.unmount()
  const b = await band($, 120)
  expect(await b.find({ type: 'Text', text: /^▶ .* · 외 36건$/ })).toBeTruthy()
  expect(await b.find({ type: 'Text', text: /^Proposal 0\?$/ })).toBeTruthy()
  await b.press({ key: 'band-opt-0' } as any)
  expect(calls.find(c => c[0] === 'fill')).toEqual(['fill', `Proposal 0? → a. ${first.options[0]}`])
  await b.press({ key: 'band-next' } as any)
  expect(await b.find({ type: 'Text', text: /세션 없는 질문/ })).toBeTruthy()
  await b.unmount()
})

// A record moved to a shelf card has no pane; g opens the card's session again (or goes to it if open).
const CARD_DOC = () => DOC() + '\n\u001e\n' + JSON.stringify({
  managed: true, backlog: 0,
  decisions: [
    { id: 'c1', panel: '', card: '261222-kibana-proxy', question: '합칠지', options: ['합친다', 'sib 브랜치에만 둔다'], recommendation: '', due: '', n: 0, answered_at: '' },
    { id: 'c2', panel: '', card: '261221-other-card', question: '남길지', options: ['A', 'B'], recommendation: '', due: '', n: 0, answered_at: '' },
    { id: 'a1', panel: 'pane-stable', question: '같은 제목', options: ['A', 'B'], recommendation: 'A', due: '', n: 0, answered_at: '' },
  ],
})

test('a shelf-card record offers g in the band and an arrow in the pane; both run brief shelf open <card>', async ($, on) => {
  const calls: string[][] = []
  harness(on, calls, { exitCode: 0, stdout: CARD_DOC(), stderr: '' })
  on('ui.toast', () => ({ value: undefined }))
  await $.session.start({ cwd: '/', surface: 'terminal', isInteractive: true })
  const b = await band($, 120)
  const shown = (await b.find({ key: 'band-open' } as any))
  expect(shown?.text).toBe('pane 으로 (카드 다시 엶)')
  expect(await b.find({ key: 'band-go' } as any)).toBeFalsy()
  expect((await b.find({ type: 'Text', text: /^키:/ }))?.text).toContain('a·b·g·n')
  // Every shelf-card row of the band offers the jump; the pane row keeps its plain go.
  const offered: string[] = []
  for (const _ of [0, 1, 2]) {
    offered.push((await b.find({ key: 'band-open' } as any)) ? 'open' : (await b.find({ key: 'band-go' } as any)) ? 'go' : 'none')
    await b.press({ key: 'band-next' } as any)
  }
  expect(offered).toEqual(['open', 'open', 'go'])
  await b.press({ key: 'band-open' } as any)
  await b.unmount()
  const p = await pane($)
  expect((await p.find({ key: 'dec-open-c2' } as any))?.text).toBe('→ 카드 열기')
  expect(await p.find({ key: 'dec-open-a1' } as any)).toBeFalsy()
  await p.press({ key: 'dec-open-c2' } as any)
  await p.unmount()
  expect(calls.filter(c => c.includes('shelf')).map(c => c.slice(-3))).toEqual([
    ['shelf', 'open', '261222-kibana-proxy'], ['shelf', 'open', '261221-other-card'],
  ])
})
