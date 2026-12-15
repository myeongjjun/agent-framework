// Render-level view check for the desk band (AbovePrompt) and the Desk pane.
//
// A test pane cannot drive the focus to a mod's band or pane (cmux send-key's ctrl+x tab
// reaches the prompt), and the kit's `ui.press` presses a Button by key past the focus.
// So this reads the drawn tree instead: the text of every section as drawn, and, for every
// key the view advertises, whether it can fire from the state its hint names.
//
// Hotkey rule (claude-code ButtonProps.hotkey): a hotkey presses its Button only while the
// plugin's site (the band or its Pane) holds the focus, after ctrl+x tab, a click or
// `open({ focus })`; never from the composer, except a bare digit in an empty composer
// answers a band Button. A `plain` Button draws its hotkey as `k: label`.

import { band, DOC, harness } from './desk-doc'

type Node = { type: string; props?: Record<string, any>; children?: (Node | string)[] }
export type Site = 'band' | 'pane'

const kids = (n: Node | string): (Node | string)[] => (typeof n === 'string' ? [] : n.children ?? [])

const flat = (n: Node | string): string =>
  typeof n === 'string' ? n
    : n.type === 'Button' ? buttonText(n)
      : kids(n).map(flat).join('')

const buttonText = (b: Node): string => {
  const label = b.props?.label ?? kids(b).map(flat).join('')
  return b.props?.plain && b.props?.hotkey ? `${b.props.hotkey}: ${label}` : String(label)
}

// The drawn tree as lines: a column stacks, a row sets its children side by side by columnGap.
export function lines(n: Node | string): string[] {
  if (typeof n === 'string') return [n]
  if (n.type === 'Text' || n.type === 'Button') return [flat(n)]
  const parts = kids(n).map(lines).filter(ls => ls.length > 0)
  if (n.type === 'Box' && n.props?.flexDirection === 'row') {
    const gap = ' '.repeat(Number(n.props?.columnGap ?? 0))
    const height = Math.max(0, ...parts.map(p => p.length))
    return Array.from({ length: height }, (_, i) => parts.map(p => p[i] ?? '').join(gap).trimEnd())
  }
  return parts.flat()
}

const buttons = (n: Node | string): Node[] =>
  typeof n === 'string' ? [] : [...(n.type === 'Button' ? [n] : []), ...kids(n).flatMap(buttons)]

// Whether a Button's hotkey fires with the prompt focused (and empty).
const fromPrompt = (site: Site, hotkey: string): boolean => site === 'band' && /^\d$/.test(hotkey)

type Segment = { text: string; state: 'focus' | 'prompt' | 'none'; keys: string[] }

// A hint line starts with `키:`; its ` · ` segments each name a state and list keys (`a·b·g`, `1·2`).
// Slash commands (`/go 1`, `/go N`) run from the prompt and are not keys.
export function hintSegments(line: string): Segment[] {
  const at = line.indexOf('키:')
  if (at < 0) return []
  return line.slice(at + 2).split(' · ').map(text => {
    const bare = text.replace(/\/[a-z]+(?:\s+(?:\d+|N))?/g, ' ')
    const keys = [...bare.matchAll(/(?:^|\s)([a-z0-9](?:·[a-z0-9])*)(?=\s|$)/g)].flatMap(m => (m[1] ?? '').split('·'))
    const state = /프롬프트에서/.test(text) ? 'prompt' : /ctrl\+x tab|클릭/.test(text) ? 'focus' : 'none'
    return { text: text.trim(), state, keys }
  })
}

// Every advertised key that cannot fire from the state shown for it. Empty when the view is right.
export function keyFindings(tree: Node, site: Site): string[] {
  const out: string[] = []
  const keyed = buttons(tree).filter(b => typeof b.props?.hotkey === 'string')
  const segs = lines(tree).flatMap(hintSegments)
  const has = (k: string) => keyed.some(b => b.props?.hotkey === k)
  for (const s of segs) {
    for (const k of s.keys) {
      if (!has(k)) out.push(`${site}: hint "${s.text}" lists ${k}, but no drawn Button has hotkey ${k}`)
      else if (s.state === 'prompt' && !fromPrompt(site, k))
        out.push(`${site}: hint "${s.text}" says ${k} works from the prompt, but it fires only while the ${site} holds the focus`)
      else if (s.state === 'none')
        out.push(`${site}: hint "${s.text}" lists ${k} without saying how it fires (ctrl+x tab, a click, or the prompt)`)
    }
  }
  for (const b of keyed) {
    const k = String(b.props?.hotkey)
    if (fromPrompt(site, k)) continue
    if (!segs.some(s => s.state === 'focus' && s.keys.includes(k)))
      out.push(`${site}: Button "${buttonText(b)}" fires ${k} only while the ${site} holds the focus; ` +
        'no hint names ctrl+x tab or a click for it, so from the prompt it is typed as text')
  }
  return [...new Set(out)]
}

// A printable block: a title, then the drawn lines, then the findings (if any).
export const show = (title: string, tree: Node, site: Site): string =>
  [`── ${title} ──`, ...lines(tree), ...keyFindings(tree, site).map(f => `!! ${f}`)].join('\n')

// ── Painting at a width ──
// The kit returns the tree, not the terminal's paint. `paint` lays the tree out at `cols` cells
// the way the terminal does for the props this mod uses: a Text wraps at a space (or mid-word
// when one word is wider than the row), `truncate-end` keeps one row ending in `…`, `maxLines`
// keeps that many rows with `…` on the last; a row Box shares its width by each child's natural
// width (flexShrink 1) and each child wraps inside its share. Korean and other wide letters take two cells.
const wide = /[ᄀ-ᅟ⺀-꓏가-힣豈-﫿︰-﹏＀-｠￠-￦]/
const cw = (ch: string) => (wide.test(ch) ? 2 : 1)
export const cellsOf = (s: string): number => [...s].reduce((w, ch) => w + cw(ch), 0)

const cut = (s: string, cols: number): string => {
  let out = ''
  let w = 0
  for (const ch of s) {
    if (w + cw(ch) > cols - 1) break
    out += ch
    w += cw(ch)
  }
  return `${out}…`
}

const wrapRows = (s: string, cols: number): string[] => {
  const rows: string[] = []
  let rest = s
  while (cellsOf(rest) > cols) {
    let w = 0
    let at = 0
    const chars = [...rest]
    while (at < chars.length && w + cw(chars[at] ?? '') <= cols) w += cw(chars[at++] ?? '')
    const head = chars.slice(0, at).join('')
    const space = head.lastIndexOf(' ')
    const end = space > 0 && chars[at] !== ' ' ? space : head.length
    rows.push(rest.slice(0, end).trimEnd())
    rest = rest.slice(end).replace(/^ +/, '')
  }
  rows.push(rest)
  return rows
}

const textProps = (n: Node): Record<string, any> => {
  if (n.type === 'Text') return n.props ?? {}
  const inner = kids(n).find((k): k is Node => typeof k !== 'string' && k.type === 'Text')
  return inner?.props ?? {}
}

export function paint(n: Node | string, cols: number): string[] {
  if (typeof n === 'string') return wrapRows(n, cols)
  if (n.type === 'Text' || n.type === 'Button') {
    const s = flat(n)
    const { wrap = 'wrap', maxLines } = textProps(n)
    if (wrap !== 'wrap') return [cellsOf(s) > cols ? cut(s, cols) : s]
    const rows = s.split('\n').flatMap(l => wrapRows(l, cols))
    if (maxLines && rows.length > maxLines) {
      const kept = rows.slice(0, maxLines)
      kept[maxLines - 1] = cut(`${kept[maxLines - 1]} `, Math.min(cols, cellsOf(kept[maxLines - 1] ?? '') + 1))
      return kept
    }
    return rows
  }
  const parts = kids(n).filter(k => typeof k !== 'string' || k.length > 0)
  if (n.type === 'Box' && n.props?.flexDirection === 'row') {
    const gap = Number(n.props?.columnGap ?? 0)
    const natural = parts.map(p => Math.max(1, ...lines(p).map(cellsOf)))
    const room = cols - gap * Math.max(0, parts.length - 1)
    const total = natural.reduce((a, b) => a + b, 0)
    const widths = total <= room ? natural : natural.map(w => Math.max(1, Math.floor((w / total) * room)))
    const painted = parts.map((p, i) => paint(p, widths[i] ?? 1))
    const height = Math.max(0, ...painted.map(p => p.length))
    return Array.from({ length: height }, (_, r) =>
      painted.map((p, i) => (i === painted.length - 1 ? p[r] ?? '' : (p[r] ?? '') + ' '.repeat(Math.max(0, (widths[i] ?? 0) - cellsOf(p[r] ?? '')))))
        .join(' '.repeat(gap)).trimEnd()).filter((l, r, all) => l || r < all.length - 1)
  }
  return parts.flatMap(p => paint(p, cols))
}

// Whether every piece of a record a person needs to answer it shows whole in the painted rows:
// the question, and each option. Spaces are ignored, as a wrap moves them.
export function recordVisible(rows: string[], question: string, options: string[]): { ok: boolean; missing: string[] } {
  const squash = (s: string) => s.replace(/[\s*`]+/g, '')
  const text = squash(rows.join(''))
  const missing = [question, ...options].filter(p => !text.includes(squash(p)))
  return { ok: missing.length === 0, missing }
}

// Steps the band through every open record of a `brief decisions --json` state at `cols` cells and
// says, per record, whether its question and every option show whole. `show` names records to print painted.
export async function measureBand($: any, on: any, state: any, cols: number, show: string[] = []): Promise<string[]> {
  const rows = (state.rows ?? state.decisions).filter((r: any) => !r.answered_at)
  harness(on, [], { exitCode: 0, stdout: `${DOC()}\n\u001e\n${JSON.stringify(state)}`, stderr: '' })
  on('ui.panes', () => ({ value: [{ id: 'desk', title: 'Desk', isShown: true, isFocused: false, isPlaced: true }] }))
  await $.session.start({ cwd: '/', surface: 'terminal', isInteractive: true })
  const ui = await band($, cols)
  const out: string[] = []
  let whole = 0
  for (const [i, r] of rows.entries()) {
    const painted = paint((await ui.drawn()) as any, cols)
    const v = recordVisible(painted, r.question, r.options)
    if (v.ok) whole++
    out.push(`${v.ok ? 'whole' : 'CUT  '} ${r.id}`)
    if (show.includes(r.id)) out.push(`── ${r.id} at ${cols} columns ──`, ...painted.map(l => `│${l}`), '')
    if (i < rows.length - 1) await ui.press({ key: 'band-next' } as any)
  }
  await ui.unmount()
  out.push(`band shows ${whole}/${rows.length} open records whole at ${cols} columns`)
  return out
}
