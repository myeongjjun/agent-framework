# agent-scout: what an evaluation costs, and the guards that keep it small

> Status: Accepted with the code (`bin/agent-scout`, `tests/agent-scout-cost.bats`).
> Scope: the model calls of `agent-scout` — propose, evaluate (replay), measure --judge, trial.
> This file holds the cost model and the rules. Measured figures of one machine stay in that
> machine's local notes, not here (constraint `architecture-l1-environment-neutral`, R2).

## 1. Cost model

Every model call of agent-scout is one cmux seat pane (`sib spawn`): an interactive session that reads
`task.md` and writes `answer.json`. A pane's input therefore has two parts:

- **Session part**: the system prompt, tool list, skill list, agent list, MCP instructions, global rules and
  hook output that every interactive session loads. It is the same for every seat and does not depend on the
  task. In a session with many skills and MCP servers it is most of a short pane's cache write.
- **Task part**: `task.md` — the seat's agent body and the step's own input.

| step | when | panes per run | task part | depends on |
|---|---|---|---|---|
| propose | weekly (`agent-scout due`) | 1 | evidence packs + common context + roster | the history window, the roster |
| evaluate (replay) | after a draft or its scenes change | 1, or 0 when every scene is stored | draft + the user's words + the scenes' `said` | draft, words, scene id and words, seat |
| measure --judge | at a verdict day | 1, or 0 when every item is graded | done_when + evidence quotes + items to grade | judge, role card, item text |
| trial | on request | 1 | definition + one task | — |
| scan, due, check, report, measure (no judge) | any time | 0 | — | — |

The removed committee (four seats per evaluation, each reading its own evidence bundle, plus a grading judge)
cost about seven times one replay pane per evaluation. It was replaced by the single replay seat; a week with many
evaluations now costs one pane each.

## 2. Guards

1. **Replay store** (`<HR>/replay-store.jsonl`). One line per scene replay, keyed by the inputs that replay
   depends on: the prompt template, the draft, the user's words, the scene id and `said`, and the seat (runner,
   resolved model, agent body). `evaluate` plays only the scenes with no stored replay, in one pane; with none
   missing it opens no pane and still writes the evaluation record. The scene's `expect`, `write` and
   `questions` are not in the key: code grades them, so editing them regrades the stored replays. Only a
   complete, well-formed answer for a scene the seat was asked is stored. `--fresh` plays every scene again.
2. **Judge store** (`<HR>/judge-store.jsonl`). One line per graded item, keyed by the judge, the role, the
   prompt head (done_when and evidence quotes) and the item's text. `measure --judge` sends only the items
   without a stored grade and opens no pane when there are none, so the usual look-then-`--write` pair costs one
   judge call, not two. A changed done_when or evidence grades every item again.
3. **Proposer roster**. The propose seat reads the roster without the Log lines that count work (`use`,
   `evaluate`, `review`, `scan`, `propose`, `model`). Role lines and hire, retire, replace, reform, merge, void
   and verdict lines stay, so a retired role is still seen as retired.
4. **Limit check**. No seat pane (propose, evaluate, measure judge, trial) starts when the newest 5-hour usage
   figure is older than 700 s, missing, or at `AGENT_SCOUT_STOP_PCT` (default 80) or above. The figure is the
   last `"label": "Session"` line of `~/.local/state/cmux/token-usage.jsonl` (`AGENT_SCOUT_USAGE_FILE`).
   `AGENT_SCOUT_STOP_PCT=off` skips the check. The step stops with exit 1 and records nothing.
   A Codex seat (evaluate, trial `--codex`) also asks `codex app-server` for the account limit first. At a reached
   limit it stops the same way and names the limit and its reset. An unreadable Codex limit does not stop it.

What an evaluation measures does not change: the same scenes, the same seat and model, the same scene grading
and verdict rule, the same record fields (`draft_sha256`, `scenes_sha256`, the scene table, the 2-3 outputs for
the user).

## 3. Not done here (needs the user)

- **Session part of a seat pane.** A seat started with the lean flags of `claude` (`--strict-mcp-config`,
  `--disable-slash-commands`, or `--safe-mode`) would drop most of the session part. It changes what the replay
  seat sees (no skill list, no MCP tools, no global rules), so it can change `wrote` and `questions`, the graded
  values. `sib spawn` has no pass-through for these flags yet.
- **Evidence size of propose.** The decision and brief packs are capped by characters, not by what the
  proposer needs; a smaller pack changes what the proposer sees.
