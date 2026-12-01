import { expect, test } from 'claude-code/testing'

import { bars, change, parseDecision } from './register'

function harness(on: any, calls: string[][], answer = { exitCode: 0, stdout: '이동: 세션\n', stderr: '' }) {
  const registered: string[] = []
  on('command.register', (_: unknown, e: any) => {
    registered.push(e.name ?? e.command?.name)
    return { value: { command: e.name ?? e.command?.name } }
  })
  on('session.start', (_: unknown, e: any) => ({ cwd: e.cwd }))
  on('ui.open', () => ({ value: { isPlaced: false } }))
  on('clock.every', () => ({ value: undefined }))
  on('process.run', (_: unknown, e: any) => {
    // 데스크 문서를 다시 읽는 호출은 세지 않는다. brief 호출만 센다.
    if ((e.argv ?? [])[3] === 'brief') calls.push([...(e.argv ?? [])])
    return { value: answer }
  })
  return registered
}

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

const BAND = { hasSurvey: false, isCollapsed: false, isWorking: false, maxRows: 12 }
const band = ($: any, bodyColumns: number) =>
  $.ui.mount({ plugin: 'brief-nav', component: 'AbovePrompt', surface: 'terminal', props: { ...BAND, bodyColumns } } as any)
const pane = ($: any) =>
  $.ui.mount({ plugin: 'brief-nav', component: 'Pane', surface: 'terminal', requestId: 'desk', props: { id: 'desk', title: 'Desk', placement: 'dock' } } as any)

// 7일 기록: 어제 8 → 오늘 9 (하루 넘게 멈춤은 늘면 나빠짐), 결정 대기는 29 → 16, 첫날은 기록 없음.
const series = (key: string, label: string, values: (number | null)[]) => ({
  key, label, worse: 'up', values,
  days: ['2026-11-26', '2026-11-27', '2026-11-28', '2026-11-29', '2026-11-30', '2026-12-01', '2026-12-02'],
})
const BOARD = [
  { k: '세션', text: '19개 · 일하는 중 0 · 하루 넘게 멈춤 9 · 7일 ▃████▁▁', warn: false, series: series('stale', '하루 넘게 멈춤', [null, 16, 16, 16, 16, 8, 9]) },
  { k: '오늘 완료', text: '21건 (검토 거침 3 · 검토 없이 18) · 검토 중 0 · TODO 20/20', warn: true, series: series('unverified', '검토 없이 완료', [2, 0, 0, 0, 0, 36, 18]) },
  { k: '결정 대기', text: '16건', warn: false, series: series('decisions', '결정 대기', [24, 24, 24, 24, 24, 29, 16]) },
  { k: '닫기 검사', text: '데스크가 닫음 4 · 일이 남은 채 닫음 2', warn: true, series: series('wrong_close', '일 남은 채 닫음', [1, 0, 0, 0, 0, 2, 2]) },
  { k: '개선: 차단 훅', text: 'w48 · 확인함', warn: false },
]
const EVALS = {
  members: 14,
  overdue: [{ name: 'desk', due: '12-01', status: '계약' }, { name: 'helper-agent', due: '12-01', status: '수습' }],
  soon: [{ name: 'judge', due: '12-07', status: '계약' }],
  gauges: [{ name: 'desk', label: '일 남은 채 닫음', metric: 'wrong_close', days: 7, keep: 1, revise: [2, 4], replace: 5 }],
}

const DOC = (board: unknown = BOARD, answered: unknown = [], evals: unknown = EVALS) => [
  'Desk/261202.md',
  '# Desk 12-02  ·  갱신 12:52',
  '**지금**: 1번이 배포할지 묻습니다.',
  '## 결정 필요',
  '- **5차 판을 배포할지** — `협업`(1번) · 12:10 선택 창 · 선택: ① 뒤집고 배포(점검 재개) ② 배포 보류 ③ 6차 개정 · 권고(세션): ① · 미루면: 점검이 꺼진 채 남습니다',
  '- **답글 두 줄을 정정할지** — 맡은 세션 없음 · 선택: 기존 답글 수정 / 정정 답글 / 그대로 둠',
  '- **남은 선택 6가지에 답하기** — `문서`(5번) · 09:45 보고: 남은 선택: ① 자동 실행 ② 옛 사본 정리 · 미루면: 변화 없음',
  '## 진행 중',
  '- `desk-view-merge-build`(21번, agent-framework) — 구현 중 · 다음 확인: 턴이 끝나면',
  '- `Generic desk slots`(collab 일꾼) — 읽고 넘어가실 때까지 · 다음 확인: 사용자가 됐다고 하면 닫기',
  '## 예약',
  '- 12-08 → 위원회',
  '## 오늘 끝난 것',
  '- `Cmux desk 시인성 재설계` — 시안 4판 · 산출물: 링크 [확인 12:50]',
  '## 선반',
  '없음',
  '## 타임라인 (최신이 위)',
  '- 12:52 19번이 ready 로 보고: 사용자가 합침안을 고름 → 선반 카드 확인 뒤 닫음 [사실: 보고, 카드 파일]',
  '- 12:13 순찰 8건: 1번이 선택 창을 띄움 → 결정 필요 [사실: brief patrol]',
  '\u001e',
  JSON.stringify({ items: [{ title: 'A', do: 'x', done: true }, { title: 'B', do: 'y', done: false }] }),
  '\u001e', JSON.stringify(board), '\u001e', JSON.stringify(answered), '\u001e', JSON.stringify(evals),
].join('\n')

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
  expect((await ui.find({ type: 'Text', text: /^▶/ }))?.text).toBe('▶ 1/3 1번 5차 판을 배포할지')

  await ui.press({ key: 'band-opt-1' } as any)
  expect(calls.find(c => c[0] === 'fill')).toEqual(['fill', '1번 5차 판을 배포할지 → b. 배포 보류'])
  await ui.press({ key: 'band-go' } as any)
  expect(calls.filter(c => c.includes('go')).map(c => c.slice(-2))).toEqual([['go', '1']])

  // [n] next: a decision with no session has a/b/c keys and no key to its pane.
  await ui.press({ key: 'band-next' } as any)
  expect((await ui.find({ type: 'Text', text: /^▶/ }))?.text).toBe('▶ 2/3 답글 두 줄을 정정할지')
  expect(await ui.find({ key: 'band-go' } as any)).toBeFalsy()
  await ui.unmount()
})

test('the band drops the four counts while the Desk pane is placed beside it', async ($, on) => {
  harness(on, [], { exitCode: 0, stdout: DOC(), stderr: '' })
  on('ui.panes', () => ({ value: [{ id: 'desk', title: 'Desk', isShown: true, isFocused: false, isPlaced: true }] }))
  await $.session.start({ cwd: '/', surface: 'terminal', isInteractive: true })
  const ui = await band($, 100)

  expect(await ui.find({ type: 'Text', text: /^ 내 차례/ })).toBeFalsy()
  expect((await ui.find({ type: 'Text', text: /^▶/ }))?.text).toBe('▶ 1/3 1번 5차 판을 배포할지')
  await ui.unmount()
})

test('the band degrades: no board, no timeline, only old prose lines', async ($, on) => {
  const doc = ['Desk/261112.md', '# Desk 11-12  ·  갱신 14:20', '**지금**: x.', '## 결정 필요', '- **정할 것 하나** — `세션 A` · 권고: 고정',
    '\u001e', JSON.stringify({ items: [{ title: 'A', do: 'x', done: false }] })].join('\n')
  harness(on, [], { exitCode: 0, stdout: doc, stderr: '' })
  await $.session.start({ cwd: '/', surface: 'terminal', isInteractive: true })
  const ui = await band($, 80)

  expect((await ui.find({ type: 'Text', text: /^ 내 차례/ }))?.text).toBe(' 내 차례 1 ')
  // No record: the count is '-', not a made-up 0.
  expect((await ui.find({ type: 'Text', text: /^ 나빠짐/ }))?.text).toBe(' 나빠짐 - ')
  expect(await ui.find({ type: 'Text', text: /^▲/ })).toBeFalsy()
  expect((await ui.find({ type: 'Text', text: /^▶/ }))?.text).toBe('▶ 1/1 정할 것 하나')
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
  expect((await ui.find({ type: 'Text', text: /^그 밖 TODO/ }))?.text).toBe('그 밖 TODO 1  전체 1/2 · 위 칸에 나온 1 · 숫자 키로 그 세션에')
  expect(await ui.find({ key: 'todo-go-1' } as any)).toBeFalsy()
  expect((await ui.find({ key: 'dec-go-0' } as any))?.props.hotkey).toBe('1')
  expect((await ui.find({ key: 'todo-go-2' } as any))?.props.hotkey).toBe('2')
  // 예약 sits with the running work, above the finished list.
  const order = [...new Set((await ui.findAll({ type: 'Text', text: /^(예약 \d| 끝남 \d)/ })).map(x => x.text.split(' ').filter(Boolean)[0]))]
  expect(order).toEqual(['예약', '끝남'])
  await ui.press({ key: 'todo-go-2' } as any)
  await ui.press({ key: 'run-go-0' } as any)
  // A queue row with a session has its own `→ N번` button to that pane; one without has none.
  await ui.press({ key: 'dec-go-2' } as any)
  expect(await ui.find({ key: 'dec-go-1' } as any)).toBeFalsy()
  expect(calls.filter(c => c.includes('go')).map(c => c.slice(-2))).toEqual([['go', '2'], ['go', '21'], ['go', '5']])
  // A queue row puts that decision on the band.
  await ui.press({ key: 'dec-pick-2' } as any)
  await ui.unmount()
  const b = await band($, 100)
  expect((await b.find({ type: 'Text', text: /^▶/ }))?.text).toBe('▶ 3/3 5번 남은 선택 6가지에 답하기')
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
