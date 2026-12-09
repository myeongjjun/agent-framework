# Agent scouting committee (에이전트 발굴 위원회)

Read by `agent-scout convene` and `agent-scout evaluate`. The committee works in two directions:
it **finds** the agents this machine needs from the work history (convene), and it **judges** agent
drafts the user made (evaluate). It is config, not code: add, drop or switch off a member, change a
member's model, approach, evidence or rounds, the quorum, the evaluate rule, the judge, the review
rule or the schedule — all here.

Members differ on purpose, in **model** (vendor, and model inside a vendor) and in **approach**.
Every member and the judge run on a **top-tier** model only (a user rule): Claude `fable` or
`opus`, Codex `astra`. No lower tier (sonnet, haiku, Codex sol/terra/luna or `default`).
Write the model as a family name, never a version, so a new model version reaches the committee with
no edit: Claude resolves `opus`/`fable` itself, and `agent-scout` runs Codex `astra` as the newest
`gpt-*-astra` listed in `~/.codex/models_cache.json`. When a new top-tier family appears, change
this table, the seed and the roster's `## Committee` line together.
The top tier has three models and the judge holds one of them alone, so members share the other
two and differ mainly by approach.
A member is an agent definition; a new member is a new agent file (make it with `/agent-scout`)
plus one row. Every member and the judge run the same way, whatever the model: a cmux pane started
by `sib spawn` (`--codex` for runner `codex`, `--model` from the row) that reads a task file and
writes its answer to a file. There is no headless path (`claude -p`, `codex exec`).

## Members
| member | runner | agent | model | approach | evidence | status | rounds |
|---|---|---|---|---|---|---|---|
| pstack | claude | scout-pstack | opus | pstack: /automate-me slices, /correct order, /reflect filter | corrections,sessions | on | propose |
| jobs | codex | scout-jobs | astra | jobs-to-be-done: what the user hands off and what comes back | decisions,briefs | on | propose |
| portfolio | claude | scout-portfolio | opus | portfolio gap: where the hours go vs the roles that exist | sessions,briefs | on | propose |
| form | claude | scout-form | opus | form and minimality: the smallest form that satisfies the user's words, what to delete | - | on | evaluate |
| replay | codex | scout-replay | astra | replay runner: plays the draft literally on the desk's scenes | - | on | replay |
| safety | codex | scout-safety | astra | safety: a quoted power the user's words do not ask for; sits only for a draft that can write | - | on | safety |

Evidence packs (`agent-scout scan`): `sessions` (volume of each kind of work), `briefs` (tasks
handed to new sessions), `corrections` (short user turns that push back), `decisions` (desk
`결정 필요`, area decision logs, asked questions). `status`: `on` or `off` (an `off` row stays as the record of a retired seat).
`rounds`: where a member sits — `propose` (convene), or one evaluate seat: `evaluate` (form), `replay`, `safety`.

## Quorum
- pass: 2       # distinct members that must back the same kind of work
- vote: on      # a kind one backer short goes to the other members for a yes/no vote from their own evidence
- watch: 1      # support at or above this but below pass: watch list, looked at again at the next meeting
- days: 21      # history window
- slices: 3     # time slices in the sessions pack
- hold_below: 1 # a passed kind with mean judge fit (0-2) below this is held for the user (0 = off)
- exclude: /tmp/|/private/var/   # sessions whose cwd (or path below the history root) matches are left out

## Evaluate
`agent-scout evaluate <draft>` is one round. The desk first writes the scenes from the user's own words
(`~/.local/share/cmux/hr/scenes/<role>.md`: `## Words` and a `## Scenes` table with `do` and `ask` scenes);
evaluate refuses without them. Each seat gets the user's words with the draft: the form seat names the
smallest form and what to delete, the replay seat plays the draft on the scenes, the safety seat sits only
for a draft that can write. Code grades the scenes: pass when every scene passes, else fail, and the
draft goes back to its author (no second committee round). The user judges 2-3 outputs
(`agent-scout scene`). No committee for a redesign of an existing skill or tool, a small direct request,
or work whose form is already fixed: `evaluate --scenes-only` runs the replay seat alone.
Every install waits for the user: `agent-scout report <role>` shows role, metrics, keep/remove rule,
evidence and the scene table, and `--user-approved` follows the user's yes (a user rule).

## Forms
Every candidate leaves a meeting with one form: the form most of its proposals named. A tie goes to the
lighter form in the `/correct` order: tool, skill, loop, lead, agent. The form does not change the quorum.
`agent-scout new` drafts agents only. `agent-scout handoff <n>` sends any other form to the builder named
here and logs it. A draft that became another form is marked with `agent-scout reform`.
- tool:          # the skill that builds a tool candidate (lint, check, small script), set in the local copy
- skill:         # the skill that writes a skill candidate, set in the local copy

## Judge
- judge: claude:fable   # runner:model outside the committee (a member's runner:model is refused); grades convene proposals blind
An evaluation has no judge: the scenes decide. A judge would come back there only when calibrated against
the user's pass/fail on scene outputs.
The judge is under contract too (`agent-scout measure judge`): its only record is the holds the user
lifted (`committee | lifted` roster lines). Nothing yet measures whether its grades were right; that is
stated, not guessed. Two lifted holds in 14 days put a judge swap in front of the user.

## Review
Members are judged by `agent-scout review` from the records (never from their own report): pass rate
(proposals the quorum passed), the judge's blind score, hires, probation results, and reversals
(candidates the user turned down with `agent-scout reject`, `corrected` uses and failed probations of
roles they backed, roles they let through that retired or missed their first use, and roles the member
turned down that the user put in anyway). `review` also prints the methodology scorecard: first-use failures,
evaluations per candidate, tokens and panes per evaluation, probation outcomes. `agent-scout
measure <member>` prints the same numbers with their sources. Nobody votes on their own seat: a draft
that would replace a member is evaluated with `evaluate --replacing <member>`, which leaves that member out.
- min_runs: 2          # no verdict before this many meetings
- pass_rate_min: 0.2
- judge_min: 0.5       # mean of the judge's grades: (evidence + fit) / 4 per proposal
                       # pass_rate applies only to members that sat min_runs propose meetings
- reversed_max: 2
- on_fail: bench       # bench: status → off and a replacement is asked for · warn: roster line only

## Schedule
- every: 14     # days between meetings. The desk runs `agent-scout due` each morning; when due, it places
                # one session in the agent-tooling area that runs `/agent-scout` (meeting, then `agent-scout review`).

## Panes
- root: ~/.local/share/cmux/hr/panes   # member panes work in folders under here; must be under $HOME and in sib's trusted-dirs as `<root>/*`
Each meeting opens its own cmux workspace for the member panes, so they do not squeeze the caller's
workspace. A pane is closed once its answer is read; a pane that does not answer stays open.

## Layers
Where an installed agent's source goes. The committee itself is L1; the agents it makes belong to
the layer of their work: L1 for company-free roles (public repo), L2 for the persona, L3 for a
domain (the project's `.claude/agents`, active only in that project). `install` refuses L1 when the
card carries ask-first context or matches `private`.
# L1 defaults to the agents folder of the agent-framework clone that runs agent-scout.
- L2:              # the persona repo's agents folder, set in the local copy
- private:         # regex of company words that must not reach L1, set in the local copy

## Builder
The lower-layer agent that owns a passed candidate after the quorum: it drafts, deploys and judges the
agents of its persona, and sends each draft to `agent-scout evaluate`. When this is set, `/agent-scout`
stops after the quorum for those candidates (SKILL "Who owns steps 4–6"). Empty: the committee drafts
and installs as before.
- builder:         # agent name, set in the local copy

## Kinds
One line per kind: `- <kind id>: `<regex>`` on `<cwd> <first prompt>`; first match wins. Unmatched
sessions fall back to `proj:<last folder of cwd>`. Keep company names in the local copy only.

- agent-tooling: `agent-framework|/\.claude|/\.codex|cmux`
- review: `/code-review\b`
