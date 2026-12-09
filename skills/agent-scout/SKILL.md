---
name: agent-scout
description: "Find the agents this machine needs from its work history, or judge agents the user made, then define and install them. Find: a committee of members (each with its own model and method) proposes candidates and a quorum decides. Judge: a session makes the draft and one evaluation round replays it on scenes from the user's own words (pass or fail). Either way the result is an agent definition with a role card, instructions, tools, model and done-when. Use for /agent-scout, \"에이전트 발굴\", \"필요한 에이전트 찾아줘\", \"인사 점검\", \"에이전트 만들어줘\", \"에이전트 평가\", \"위원회 평가\"."
disable-model-invocation: true
---

# /agent-scout

pstack's `/automate-me` mines transcripts into one `-mode` skill. This skill mines the same
history into **agents**, and no single miner decides: the agent scouting committee
does. Its members differ in model (Claude and Codex, and models inside Claude) and in approach
(pstack, jobs-to-be-done, portfolio gap). A judge outside the committee grades every proposal
blind, and members are reviewed and benched from the records.

The committee works in two directions. **Find** (`convene`, Flow below): members mine the history
and propose. **Judge** (`evaluate`, "Make, then evaluate" below): a session makes the agent for the user's
words, and one round with three seats checks it: form and minimality, replay on scenes, and safety
for a draft that can write. When the user asks for agents for a named area of work, use Judge. The engine is `agent-scout`
(`bin/agent-scout`); this skill is the flow around it. Procedure and verdicts:
`docs/agent-hr-design.md`.

| Piece | Where |
|---|---|
| Members and seats, quorum, judge, review rule, schedule | `~/.config/cmux/agent-committee.md` (seed `cmux/seeds/agent-committee.md`) |
| Member agents | `agents/scout-*.md` (one approach each) |
| Run records | `~/.local/share/cmux/hr/quorum-<date>.{json,md}`, `eval-<date>-<n>.{json,md}` (local only) |
| Scenes | `~/.local/share/cmux/hr/scenes/<role>.md`: the user's words and do/ask scenes (the desk writes them) |
| Drafts (pre-install only; the layer repo in `home` owns an installed agent) | `~/.local/share/cmux/hr/agents/<role>.md` (`install` moves it to `archive/`) |
| Roster | `~/.config/cmux/orch-roster.md` |

## Flow

### 0. Read what exists

Run `agent-scout roster` and read the panel config. When the user names a role that was
retired, read its `retire` line before you propose it again.

### 1. Convene the committee

Run `agent-scout convene` inside cmux (window and rule from the config; `--days N` overrides
the window). It builds the evidence packs, starts every enabled member on its own cmux pane
with `sib spawn` (the same control path for Claude and Codex), sends kinds one backer short to
the other members for a vote, has the judge grade every proposal blind, and saves the run. It
takes several minutes; run it in the background and wait for the exit. A member pane that does
not answer stays open for the desk.

A passed kind whose mean judge fit is below `hold_below` is `hold`: the user decides. When the
user lifts it, `agent-scout new ... --user-approved` records the lift in the roster.

You MUST NOT change the quorum result by hand.
When a member errors, report the error and keep the result of the others.

### 2. Show the candidates and let the user pick

Show passed and watch candidates with their backers, then ask with `AskUserQuestion`
(one question, the passed candidates as options). Output example:

```
발굴 위원회 11-23 (3명 중 2명 이상 통과)
 1. [통과] scope-checker  지지 3 (pstack, jobs, portfolio)
 2. [통과] widgetdb-plan-reviewer  지지 2 (pstack, jobs +portfolio 표결)
 3. [관찰] chart-pr-reviewer  지지 1 (portfolio)
```

If the user already named a candidate, skip the question.

### 3. Choose the form

The meeting already decided each candidate's form (the `형태` column): the majority of its
proposals, a tie to the lighter form in the `/correct` order (tool, skill, loop, lead, agent).
An agent is for judgment at a known moment with narrow tools.

- For a candidate whose form is not `agent`, run `agent-scout handoff <n>` (add `--target` when known).
  It writes the job file and the roster line. A session then runs the builder from the config `## Forms`
  (for a tool, the tool-building skill) on that job file.
- `agent-scout new` refuses such a candidate (exit 3).
- When the user still wants an agent, pass `--form agent`; the roster records the change.
- When a draft becomes another form later, run `agent-scout reform <role> --to <form> --why '<words>' --ref <R>`.
- You MUST NOT change a candidate's form by hand in the run record.

### Who owns steps 4–6

Read `## Builder` in the panel config. When it names a builder (a lower-layer agent that drafts,
deploys and judges the agents of its persona), the committee finds and evaluates only:
`convene`, `evaluate` and `review`. Stop after step 3 for the candidates of that persona. Report
the `pass` and `hold` candidates with the builder's name; the builder reads the quorum record. You
MUST NOT run `new`, `check`, `report`, `install`, `log` or `measure` for a role that the builder owns.
The builder sends each draft to `agent-scout evaluate <path>`, and the members review it as in
"Make, then evaluate". When `## Builder` is empty or missing, do steps 4–6 below.

### 4. Draft the definition

Run `agent-scout new <role> --from <n> --area <area>`. It writes the draft with the role
card, the scouts' evidence and quotes, and `TODO` marks. Then fill every `TODO`:

- Read the evidence lines (`agent-scout show <n>`, the transcripts they point to) before you
  write. Each rule in the instructions MUST trace to an evidence line or a user statement.
- `description`: what it does, when to call it, what it never does.
- `tools`: the narrowest set. Advise-only agents get `Read, Grep, Glob`.
- `model`: the matching line of `~/.claude/rules/pstack-models.md` when one fits.
- `done_when`: something the desk can check after the fact, not a self-report.
- Keep company names, hosts and session paths in the draft (local); never in this repo.

### 5. Check and install

Run `agent-scout check <role>` until it says `ready`. Then run `agent-scout report <role>` and show
the report to the user: role, metrics, keep/remove rule, evidence (a user rule). Ask with
`AskUserQuestion`, one role per option. Install refuses without `--user-approved` (exit 3), in every area.
You MUST pass `--user-approved` only for a role the user said yes to after reading its report.

### 6. Call it once

Call the new agent on one real past task from its evidence:
`claude -p --agent <role> --no-session-persistence '<task>'`. Show the answer, then record
the use with `agent-scout log <role> ok|miss|corrected --ref <task>`.
On a verdict day, run `agent-scout measure <role> --judge --write` once per role. It prints uses, ok,
corrected, repeat and asked with their sources and adds the verdict line (docs/agent-hr-design.md 5.3-5.5).
A wrong roster line MUST be cancelled with a `void` line, never edited.
The desk, the area lead and the judge have contracts too: `agent-scout measure desk|lead:A|judge`
prints their numbers (docs/agent-hr-design.md 12). Their verdict line is the user's to write.
- You MUST NOT pass `--by user` unless the user said the verdict in this pane.
- When a draft would replace a member, you MUST run `agent-scout evaluate <draft> --replacing <member>`.

### 7. Review the members

Run `agent-scout review`. It judges each member from the records, never from the member's
report, and benches a member under the line by the config rule. When the user turns down a
passed candidate, record it first with `agent-scout reject <n> --why '<words>'`. When a member
is benched, propose a replacement member (another approach or model) as a candidate.

### 8. Report

Report what each member proposed, what the quorum passed, the judge's grades, the review
verdicts, and what was drafted, installed and called. Output example:

```
위원별 제안: pstack(claude:opus) 3 · jobs(codex:astra) 2 · portfolio(claude:opus) 2
쿼럼 통과: doc-scope-checker(3), widgetdb-plan-reviewer(2)
설치: doc-scope-checker → ~/.claude/agents/ (수습 7일, 판정 11-30)
초안만: widgetdb-plan-reviewer (먼저 묻는 영역)
```

## Make, then evaluate

Use this flow when the user asks for agents (by area or by name) instead of a meeting.
The user's own words are the standard, not the draft (docs/agent-hr-design.md 5.3-5.5, 11).

1. **Start from the words and two failures.** Collect the user's words and the real failures of the job.
   A draft MUST serve 2 or more failures of one job. One failure is not enough to start.
2. **Ask before drafting in an ask-first area.** Show the role list with one line of evidence
   each, then ask with `AskUserQuestion`. Draft only the roles the user picks.
3. **Scenes before the draft.** The desk (never the draft's author) writes
   `~/.local/share/cmux/hr/scenes/<role>.md`: `## Words` (verbatim) and a `## Scenes` table
   `| id | kind | said | expect | write | questions |` with 5-10 scenes, both `do` (act without
   asking) and `ask` (must ask first).
4. **Draft v0, the smallest form.** Go down the order: nothing, one line in an existing skill
   or agent, a script, a skill, an agent. Run `agent-scout new <role> --by-user --title '<one line>'
   --kind <kind> --area <A>` only for an agent, then fill every `TODO`. Guards go only where the
   user asked to be asked and on outside writes.
5. **Evaluate once.** Run `agent-scout evaluate <role>` inside cmux, in the background. Form seat,
   replay seat and (for a draft that can write) safety seat sit once. The result is the form, what
   to delete, the scene table and 2-3 outputs.
6. **On fail,** the draft goes back to its author, who fixes the failed scenes and evaluates again.
   You MUST NOT open another committee round on the same draft for fixes.
7. **Show and ask.** Show the outputs to the user; record each answer with
   `agent-scout scene <role> <id> pass|fail --why '<one line>'`. Show `agent-scout report <role>`.
   Ask before every install, even after `pass`.
8. **Install** as in step 5 of the find flow. You MUST pass `--user-approved` only after the user's own answer.

**No committee for small changes.** A redesign of an existing skill or tool, a small direct request,
or work whose form is already fixed gets scenes and probation only: `agent-scout evaluate <path>
--scenes-only` runs the replay seat alone.

**After install (structure A).** Every fixed failure becomes a new scene. A change that adds
instruction lines, guards or questions stays only when a scene passes because of it. After two fixes
for the same kind of failure, stop fixing and ask the form again.

Output example:

```
위원회 평가 eval-11-23-1 (자리 3개, 한 번)
 scope-helper  fail  장면 3/5 · 형태 skill · 뺄 것 2
   FAIL S1 do: 이름 바꿔 줘 → 바뀜, 질문 0 (wrote False, asked 1)
   FAIL S2 do: 방금 시킨 쓰기 → 다시 묻지 않음 (wrote True, asked 1)
 → 초안을 쓴 세션이 고친 뒤 다시 평가
```

## Changing the committee

The committee is config, not code. To add a member, make its agent (this flow can make it) and
add a row; to drop one, set `status` to `off`. Keep members different in model and approach.
The `rounds` column says where a member sits: `propose` (convene), or one evaluate seat
(`evaluate` = form, `replay`, `safety`). Switch a retired seat `off`; keep its row as the record.
Members are roles too: every meeting adds a `scan` line per member to the roster, and
`agent-scout review` applies the review rule.

## Watching a meeting

`agent-scout board` prints the meeting running now (members, panes, answers, judge), the
latest quorum and evaluation results, and the drafts waiting for the user, in Korean.
`--watch` refreshes it; `--toggle` opens it in a split beside the caller and closes it on the next call.
The board is read-only: it never starts, kills or answers anything.

## When the committee meets

The desk runs `agent-scout due` each morning. When it exits 0, the desk places one session in
the agent-tooling area that runs this skill (schedule `every` in the config, 14 days by default).

## Guardrails

- A candidate seen by one scout only is a watch item, not a role.
- An agent MUST NOT get tools wider than its area's permission table allows.
- Push, PR, tickets and messages to other people stay with the user, whatever the card says.
