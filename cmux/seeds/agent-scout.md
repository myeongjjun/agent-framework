# agent-scout settings

Read by `agent-scout`. Two seats and no vote: the **propose** seat reads the work history once a
week and names 1 to 3 candidates; the desk puts them under `결정 필요` and the user picks. The
**replay** seat plays a draft on the desk's scenes. Nothing votes; the user decides.

Write the model as a family name, never a version: Claude resolves `opus`/`fable` itself, and
`agent-scout` runs Codex `astra` as the newest `gpt-*-astra` in `~/.codex/models_cache.json`. A seat
runs the same way whatever the model: a cmux pane started by `sib spawn` (`--codex` for runner
`codex`) that reads a task file and writes its answer to a file. There is no headless path.

## Seats
| seat | runner | agent | model | evidence |
|---|---|---|---|---|
| propose | claude | scout-pstack | opus | corrections,sessions,decisions,briefs |
| replay | codex | scout-replay | astra | - |

Evidence packs (`agent-scout scan`): `sessions` (volume of each kind of work), `briefs` (tasks
handed to new sessions), `corrections` (short user turns that push back), `decisions` (desk
`결정 필요`, area decision logs, asked questions).

## Scan
- days: 21      # history window
- slices: 3     # time slices in the sessions pack
- exclude: /tmp/|/private/var/   # sessions whose cwd (or path below the history root) matches are left out

## Schedule
- every: 7      # days between proposals. The desk runs `agent-scout due` each morning; when due, it places
                # one session in the agent-tooling area that runs `agent-scout propose`.

## Evaluate
The desk first writes the scenes from the user's own words (`~/.local/share/cmux/hr/scenes/<role>.md`:
`## Words` and a `## Scenes` table with `do` and `ask` scenes); `agent-scout evaluate` refuses without
them. Code grades the scenes: pass when every scene passes, else fail, and the draft goes back to its
author. The user judges 2-3 outputs (`agent-scout scene`). Every install waits for the user:
`agent-scout report <role>` shows role, metrics, keep/remove rule, evidence and the scene table, and
`--user-approved` follows the user's yes.

## Judge
- judge: claude:fable   # runner:model of `agent-scout measure --judge`: grades an installed role's calls ok/miss

## Panes
- root: ~/.local/share/cmux/hr/panes   # seat panes work in folders under here; must be under $HOME and in sib's trusted-dirs as `<root>/*`

## Layers
Where an installed agent's source goes: L1 for company-free roles (public repo), L2 for the persona,
L3 for a domain (the project's `.claude/agents`, active only in that project). `install` refuses L1
when the card carries ask-first context or matches `private`.
# L1 defaults to the agents folder of the agent-framework clone that runs agent-scout.
- L2:              # the persona repo's agents folder, set in the local copy
- private:         # regex of company words that must not reach L1, set in the local copy

## Kinds
One line per kind: `- <kind id>: `<regex>`` on `<cwd> <first prompt>`; first match wins. Unmatched
sessions fall back to `proj:<last folder of cwd>`. Keep company names in the local copy only.

- agent-tooling: `agent-framework|/\.claude|/\.codex|cmux`
- review: `/code-review\b`
