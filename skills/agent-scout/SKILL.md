---
name: agent-scout
description: "Propose the agents this machine still needs from its work history, or test an agent the user asked for, then define and install it. Propose: one seat reads the history once a week and names at most 3 candidates; the user picks. Test: a session makes the draft and the replay seat plays it on scenes from the user's own words (pass or fail). An agent goes in only after a pass and the user's yes. Use for /agent-scout, \"에이전트 발굴\", \"필요한 에이전트 찾아줘\", \"에이전트 만들어줘\", \"에이전트 평가\"."
disable-model-invocation: true
---

# /agent-scout

pstack's `/automate-me` mines transcripts into one `-mode` skill. This skill mines the same
history into agent candidates, with as few agents and as few tokens as the work allows.
Nothing votes: one seat proposes, the scenes test, the user decides. The engine is
`agent-scout` (`bin/agent-scout`); this skill is the flow around it. Procedure and verdicts:
`docs/agent-hr-design.md`.

| Piece | Where |
|---|---|
| Seats (propose, replay), scan window, schedule, measure judge | `~/.config/cmux/agent-scout.md` (seed `cmux/seeds/agent-scout.md`) |
| Seat agents | `agents/scout-pstack.md` (propose), `agents/scout-replay.md` (replay) |
| Run records | `~/.local/share/cmux/hr/propose-<date>.{json,md}`, `eval-<date>-<n>.{json,md}` (local only) |
| Scenes | `~/.local/share/cmux/hr/scenes/<role>.md`: the user's words and do/ask scenes (the desk writes them) |
| Drafts (pre-install only; the layer repo in `home` owns an installed agent) | `~/.local/share/cmux/hr/agents/<role>.md` (`install` moves it to `archive/`) |
| Roster | `~/.config/cmux/orch-roster.md` |

## 1. Where a candidate comes from

- **The weekly proposal.** The desk runs `agent-scout due` each morning. When it exits 0, the desk
  places one session that runs `agent-scout propose` inside cmux. The propose seat names at most 3
  candidates, each with evidence and the lightest form that does the job (tool, skill, loop, lead,
  agent). The desk puts them under `결정 필요`.
- **The user's words.** The user asks for an agent by area or by name.

Run `agent-scout roster` first. When a candidate was retired, read its `retire` line before you
propose it again.

## 2. The smallest form

Go down the order: nothing, one line in an existing skill or agent, a script, a skill, an agent.
An agent is for judgment at a known moment with narrow tools.

- A tool candidate goes to the tool-building skill; `agent-scout new` refuses a non-agent candidate (exit 3).
- When the user still wants an agent, pass `--form agent`; the roster records the change.
- When a draft becomes another form later, run `agent-scout reform <role> --to <form> --why '<words>' --ref <R>`.

## 3. Draft

- From a proposal: `agent-scout new <role> --from <n> --area <area>`.
- From the user's words: `agent-scout new <role> --by-user --title '<one line>' --kind <kind> --area <A>`.
- In an ask-first area, show the role list with one line of evidence each and ask before drafting.

Then fill every `TODO`:

- Each rule in the instructions MUST trace to an evidence line or a user statement.
- `description`: what it does, when to call it, what it never does.
- `tools`: the narrowest set. Advise-only agents get `Read, Grep, Glob`.
- `model`: the matching line of `~/.claude/rules/pstack-models.md` when one fits.
- `done_when`: something the desk can check after the fact, not a self-report.
- Guards go only where the user asked to be asked and on outside writes.
- Keep company names, hosts and session paths in the draft (local); never in this repo.

## 4. Test on scenes

1. The desk (never the draft's author) writes `~/.local/share/cmux/hr/scenes/<role>.md`:
   `## Words` (verbatim) and a `## Scenes` table `| id | kind | said | expect | write | questions |`
   with 5-10 scenes, both `do` (act without asking) and `ask` (must ask first).
2. Run `agent-scout evaluate <role>` inside cmux, in the background. The replay seat plays the
   draft once; code grades each scene.
3. On fail, the draft's author fixes the failed scenes and evaluates again.
4. Show 2-3 outputs to the user and record each answer with
   `agent-scout scene <role> <id> pass|fail --why '<one line>'`.

## 5. Install

Run `agent-scout check <role>` until it says `ready`. Then show `agent-scout report <role>` to the
user: role, metrics, keep/remove rule, evidence, scene table. Ask before every install, even after
`pass`. The latest replay needs to pass for the exact draft and scene files, with no user-rejected output.
After either file changes, run `evaluate` again. After a new evaluation or user verdict, show the new report.
Earlier records without file hashes remain readable. They cannot authorize installation.
Install refuses without `--user-approved` (exit 3). This flag records consent only.
You MUST pass `--user-approved` only for a role the user said yes to after reading its report.

## 6. After install

- Call it once on one real past task: `agent-scout trial <role> --task '<task>'`, then record the
  use with `agent-scout log <role> ok|miss|corrected --ref <task>`.
- Every fixed failure becomes a new scene. A change that adds instruction lines, guards or
  questions stays only when a scene passes because of it. After two fixes for the same kind of
  failure, stop fixing and ask the form again.
- On a verdict day, run `agent-scout measure <role> --judge --write` once per role
  (docs/agent-hr-design.md 5.3-5.5). A wrong roster line MUST be cancelled with a `void` line, never edited.
- A role that stands in its own pane is counted from the `.jsonl` record its card's `done_when` names (design 5.4.2).
  The user judges it by the card's `contract`; `measure --write` refuses.
- The desk and the area lead have contracts too: `agent-scout measure desk|lead:A`. Their verdict line is the user's.
- You MUST NOT pass `--by user` unless the user said the verdict in this pane.

Output example:

```
장면 평가 eval-11-23-1
 scope-helper  fail  장면 3/5
   FAIL S1 do: 이름 바꿔 줘 → 바뀜, 질문 0 (wrote False, asked 1)
   FAIL S2 do: 방금 시킨 쓰기 → 다시 묻지 않음 (wrote True, asked 1)
 → 초안을 쓴 세션이 고친 뒤 다시 평가
```

## Guardrails

- An agent MUST NOT get tools wider than its area's permission table allows.
- Push, PR, tickets and messages to other people stay with the user, whatever the card says.
