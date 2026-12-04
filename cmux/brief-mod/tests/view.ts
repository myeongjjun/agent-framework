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
