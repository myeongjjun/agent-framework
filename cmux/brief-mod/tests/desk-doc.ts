// Shared by the brief-mod tests: a stub of what is beneath the plugin, and one desk document
// that fills every section of the band and the Desk pane.

export function harness(on: any, calls: string[][], answer = { exitCode: 0, stdout: '이동: 세션\n', stderr: '' }) {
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

export const BAND = { hasSurvey: false, isCollapsed: false, isWorking: false, maxRows: 12 }
export const band = ($: any, bodyColumns: number) =>
  $.ui.mount({ plugin: 'brief-nav', component: 'AbovePrompt', surface: 'terminal', props: { ...BAND, bodyColumns } } as any)
export const pane = ($: any) =>
  $.ui.mount({ plugin: 'brief-nav', component: 'Pane', surface: 'terminal', requestId: 'desk', props: { id: 'desk', title: 'Desk', placement: 'dock' } } as any)

// 7일 기록: 어제 8 → 오늘 9 (하루 넘게 멈춤은 늘면 나빠짐), 결정 대기는 29 → 16, 첫날은 기록 없음.
export const series = (key: string, label: string, values: (number | null)[]) => ({
  key, label, worse: 'up', values,
  days: ['2026-11-26', '2026-11-27', '2026-11-28', '2026-11-29', '2026-11-30', '2026-12-01', '2026-12-02'],
})
export const BOARD = [
  { k: '세션', text: '19개 · 일하는 중 0 · 하루 넘게 멈춤 9 · 7일 ▃████▁▁', warn: false, series: series('stale', '하루 넘게 멈춤', [null, 16, 16, 16, 16, 8, 9]) },
  { k: '오늘 완료', text: '21건 (검토 거침 3 · 검토 없이 18) · 검토 중 0 · TODO 20/20', warn: true, series: series('unverified', '검토 없이 완료', [2, 0, 0, 0, 0, 36, 18]) },
  { k: '결정 대기', text: '16건', warn: false, series: series('decisions', '결정 대기', [24, 24, 24, 24, 24, 29, 16]) },
  { k: '닫기 검사', text: '데스크가 닫음 4 · 일이 남은 채 닫음 2', warn: true, series: series('wrong_close', '일 남은 채 닫음', [1, 0, 0, 0, 0, 2, 2]) },
  { k: '개선: 차단 훅', text: 'w48 · 확인함', warn: false },
]
export const EVALS = {
  members: 14,
  overdue: [{ name: 'desk', due: '12-01', status: '계약' }, { name: 'helper-agent', due: '12-01', status: '수습' }],
  soon: [{ name: 'judge', due: '12-07', status: '계약' }],
  gauges: [{ name: 'desk', label: '일 남은 채 닫음', metric: 'wrong_close', days: 7, keep: 1, revise: [2, 4], replace: 5 }],
}

export const DOC = (board: unknown = BOARD, answered: unknown = [], evals: unknown = EVALS) => [
  'Desk/261202.md',
  '# Desk 12-02  ·  갱신 12:52',
  '**지금**: 1번이 배포할지 묻습니다.',
  '## 결정 필요',
  '- **5차 판을 배포할지** — `협업`(1번) · 12:10 선택 창 · 선택: ① 뒤집고 배포(점검 재개) ② 배포 보류 ③ 6차 개정 · 권고(세션): ① · 미루면: 점검이 꺼진 채 남습니다',
  '- **답글 두 줄을 정정할지** — 맡은 세션 없음 · 선택: 기존 답글 수정 / 정정 답글 / 그대로 둠 · 기한: 2000-01-01',
  '- **남은 선택 6가지에 답하기** — `문서`(5번) · 09:45 보고: 남은 선택: ① 자동 실행 ② 옛 사본 정리 · 미루면: 변화 없음 · 기한: 2000-01-01',
  '## 진행 중',
  '- `desk-view-merge-build`(21번, agent-framework) — 구현 중 · 다음 확인: 턴이 끝나면',
  '- `Generic desk slots`(collab 일꾼) — 읽고 넘어가실 때까지 · 다음 확인: 사용자가 됐다고 하면 닫기',
  '## 예약',
  '- 12-08 → 에이전트 제안',
  '## 오늘 끝난 것',
  '- `Cmux desk 시인성 재설계` — 시안 4판 · 산출물: 링크 [확인 12:50]',
  '## 선반',
  '없음',
  '## 타임라인 (최신이 위)',
  '- 12:52 19번이 ready 로 보고: 사용자가 합침안을 고름 → 선반 카드 확인 뒤 닫음 [사실: 보고, 카드 파일]',
  '- 12:13 순찰 8건: 1번이 선택 창을 띄움 → 결정 필요 [사실: brief patrol]',
  '\u001e',
  JSON.stringify({ items: [{ panel: 'pane-a', title: 'A', do: 'x', done: true }, { panel: 'pane-b', title: 'B', do: 'y', done: false }] }),
  '\u001e', JSON.stringify(board), '\u001e', JSON.stringify(answered), '\u001e', JSON.stringify(evals),
].join('\n')

// A tool snapshot replaces stale prose. The first record has no TODO number.
export const RECORD_DOC = () => DOC() + '\n\u001e\n' + JSON.stringify({
  managed: true, backlog: 3,
  decisions: [
    { id: 'a1', panel: 'pane-stable', question: '같은 제목', options: ['A', 'B'], recommendation: 'A', due: '', n: 0, answered_at: '' },
    { id: 'a2', panel: '', question: '세션 없는 질문', options: ['A', 'B'], recommendation: 'A', due: '2000-01-01', n: 0, answered_at: '' },
  ],
})
