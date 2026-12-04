import { expect, test } from 'claude-code/testing'

import { band, DOC, harness, pane, RECORD_DOC } from './desk-doc'
import { keyFindings, lines, show } from './view'

// Run before showing a brief-mod change: `claude plugin test cmux/brief-mod` prints the band and
// the whole Desk pane as drawn (the lower sections a test pane cannot scroll to), and fails when a
// key the view advertises cannot fire from the state its hint names. See tests/view.ts.

// Every section filled: an answered decision, a shelf card, the board, evaluations, TODO rest.
const FULL = DOC(undefined, [{ i: 2, n: 5, answered: true, input_at: '12-02 14:32' }])
  .replace('## 선반\n없음', '## 선반\n- 선반에서: 아이디어 — 열린 질문 A or B? · 다시 열기 `brief shelf open 2`')

const SECTIONS = ['☀ 지금', '최근', ' 내 차례', ' 돌아감', '예약', '선반', ' 끝남', ' 나빠짐', '평가', '그 밖 TODO']

test('view check: stable pane arrow, no-session row without arrow, and backlog count', async ($, on) => {
  harness(on, [], { exitCode: 0, stdout: RECORD_DOC(), stderr: '' })
  await $.session.start({ cwd: '/', surface: 'terminal', isInteractive: true })
  const ui = await pane($)
  const tree = (await ui.drawn()) as any
  const rendered = show('Desk pane, recorded decisions', tree, 'pane')
  console.log(rendered)
  expect(rendered).toContain('같은 제목  a b → pane')
  expect(rendered).toContain('세션 없는 질문  a b')
  expect(rendered).toContain('보관 3건')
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
