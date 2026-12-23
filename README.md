# agent-framework

> **L1 — agent baseline.** This repo is the policy origin for every persona
> the maintainer operates. Skills, hooks, constraints, and AGENTS.md
> baselines installed here are **enforced** on every machine where the
> maintainer's agents run.

This public repo is one person's multi-persona agent baseline, not a
general-purpose framework or fork target.

## Layering

```
L1  ── this repo  (cloned anywhere; the path is per machine)
        Global baseline. Every persona inherits.
        Contents: ACP skills, codex skill, sib, security guards,
                  AGENTS.md base, critical constraints.

L2  ── persona repos
        One repo per persona; its location is configured per machine.
        A persona may run on N machines.
        Inherits L1, adds persona-specific overlay.

L3  ── domain packs
        Live inside a project's root (not a separate repo).
        Inherits L2 from cwd, adds domain-specific overlay.
```

L1 → L2 → L3 is **single-direction**: lower layers can add but never
delete or modify what higher layers install. If a persona needs to
change L1 behaviour, it goes back to L1 (not a local override).

## What lives here (L1)

| Path | Purpose |
|---|---|
| `AGENTS.md` | Base AGENTS.md every persona starts from. Personas append; never delete. |
| `agent-context/constraints/` | Critical constraints. Active in every persona. |
| `agent-context/decisions/` | ADRs that justify L1 contents. |
| `skills/acp-{constraint,decision,init}` | ACP standard skills. Required by every persona that uses ACP. |
| `skills/codex` | Codex CLI integration. Used in every persona. |
| `skills/dispatch` | Single-agent sibling launch via sib, with workspace targeting. Used in every persona. |
| `skills/collab` | Dual-agent same-task cross-review via sib worktrees. Used in every persona. |
| `skills/agent-scout` | Weekly agent candidates from one proposer seat, or a draft tested once against scenes from the user's own words. |
| `skills/pane-msg` | Resolve an existing pane and verify message delivery. |
| [skills/](skills/README.md) | Complete skill inventory and required runtimes. |
| `bin/sib` | cmux sibling-agent launcher; shares the working directory by default, with worktrees opt-in. |
| `bin/req-lint` | Check English requirement sentences (RFC 2119 keyword + ASD-STE100 rules) from stdin or in Markdown, English-only agent prose, headings and table rows (`--lang`; a repo's older Korean headings and rows sit in its `.req-lint-lang-baseline`, written by `--lang --write-baseline`), and that every constraint requirement ID traces to a test (`--trace`). Persona lints call it. |
| `bin/agent-promote.sh` | Squash-merge a sib worker branch (`sib/<slug>`) into the base branch with a risk scan. Backs `/collab` merges; `--no-deploy` skips the target repo's post-merge hooks, so deployment waits for approval. An agent definition under evaluation is held back the same way, through later promotions too, until it is deployed. |
| `bin/agent-scout` | Weekly proposal, scene evaluation, trials, installation and role measurements. |
| `bin/launchd-job` | Register per-user macOS launchd jobs under their own executable names; check for jobs still named after interpreters. |
| `bin/seed-diff` | Compare the local desk profiles with their seeds by section and slot, one line per difference; `install.sh` runs it and never rewrites a profile. |
| `bin/shared-tree-check` | Pre-commit check for staged files edited by another Claude or Codex session. |
| `bin/stale-uncommitted` | Read-only check of the main checkouts the desk's sessions work in: paths uncommitted for more than 2 days and the session that wrote them. |
| `bin/l1-leak-check` | Check commits or tracked files for environment-specific words derived from the local profile. |
| [hooks/HOOKS.md](hooks/HOOKS.md) | Complete hook list: event, matcher, timeout and purpose of every hook. The rows below are a selection. |
| `hooks/general/guard-acp-direct-edit.sh` | Warn on (and log) agent edits to `agent-context/`; steer to the ACP skills. |
| `hooks/general/guard-deployed-artifact-edit.sh` | Block agent edits to deployed runtime (~/.claude/skills, ~/.codex/skills, ...). |
| `hooks/general/guard-permission-bypass.sh` | Block agent edits to Claude Code settings (`~/.claude/settings*.json`, a project's `.claude/settings.local.json`, `~/.claude.json`), deployed hooks under `~/.claude/hooks/` and Codex hooks (`~/.codex/hooks.json`, `~/.codex/hooks/`). |
| `hooks/general/guard-cherry-pick.sh` | Warn on ad-hoc `git cherry-pick`; steer to `agent-promote.sh`. |
| `hooks/general/guard-codex-exec.sh` | Block headless `codex exec` / `codex review`; Codex runs only in a cmux pane (`sib spawn --codex`). |
| `hooks/general/turn-end-wip-commit.sh` | Auto-commit each turn inside a sib worker worktree so promote squashes cleanly. |
| [agents/](agents/README.md) | The `orch` desk and the two `scout-*` seats (propose, replay). |
| `cmux/` | Session desk runtime: `brief`, area-lead and decision helpers, `brief-mod`, Sessions panel, office view, morning launcher, local-profile seeds and automation rules. |
| `bin/cmux-automations-merge` | Merge a rule fragment into `~/.cmuxterm/automations.json` by rule id. |
| `scripts/install.sh` | Pull L1 contents into `~/.claude/`, `~/.codex/`, `~/.local/bin/`, `~/.config/cmux/`. Updates only what it wrote; a target another layer wrote is left alone, so layers install in any order. |
| `scripts/check-update.sh` | Fetch the current branch from the first configured remote, fast-forward and install when it differs. Intended for cron or SessionStart wiring. |
| `scripts/verify.sh` | Check source vs installation snapshot and deployed copies vs source; on macOS, also check launchd job names. |
| [configs/](configs/README.md) | Shared Claude statusline source. |
| [plugins/](plugins/README.md), [templates/](templates/README.md) | Reserved directories; no implementations or scaffolds yet. |
| `docs/` | Design notes and references; see the [index below](#docs-index). |
| `tests/` | Bats suites, helpers, parallel runner and opt-in live smoke checks. |

## Sibling sessions

Agents start other sessions through `sib spawn`; Codex uses `--codex`.
`--workdir <path>` selects the directory, `--workspace <id|ref>` selects an
existing workspace, and `--new-workspace` opens a dedicated one. `--worktree`
isolates edits for parallel workers. `--effort <level>` sets either runner's
reasoning effort; without it, the runner's configuration decides. For Codex, a
level the model does not list in `models_cache.json` is refused before a pane opens;
a model that is not in the cache is checked against the levels of all cached models.
`--read <dir>` (repeatable) declares a folder the task only reads; the start
directory stays its one write folder. Claude gets `--add-dir <dir>`, so reading
needs no permission prompt. sib adds only a folder Claude already trusts, or one
the sib trust allowlist pre-trusts; any other would open a trust dialog at start,
so sib leaves it out and prints a note. Codex gets no flag, because its sandbox already
reads the disk and its `--add-dir` grants write. The brief gets a
`Folders (from sib):` line for the done-report. The added folder is not
write-protected. `/dispatch` turns a brief's `Reads: <dir> [<dir> ...]` line
into these flags.

`sib spawn` checks the start folder before it opens anything. When the agent would
stop at its folder-trust dialog there, it exits 8 and prints what the user can do;
`sib check [--codex] <dir>` asks the same question without a spawn. sib never answers
a dialog. `--allow-dialog` opens the pane anyway, for a user who is at it. A pane that
still ends up at a start screen (trust, MCP approval, login) gives exit 6, and
`brief patrol` tells the desk about it as a `blocked` row.

`sib spawn --repo <owner/repo>` starts in the local clone of a repository, and
`sib where <owner/repo | URL>` prints it. The clones are looked up in the folders
listed in `~/.config/sib/clone-roots`, one `<root> [<owner>...]` per line (yours to
write; not in this repo). The root that lists the owner wins, then the order of the
file. For a repository with no clone it prints the `git clone` command and runs nothing.

The desk's workspace is never split: a default spawn from it uses a matching
workdir workspace or a new workspace, and an explicit desk workspace is refused.
Every spawned brief inherits `## Language` / `- Reply language:` from the local
profile when set. `--root` marks proposal-only work for the idea shelf; work that
applies changes is ordinary work even if its brief began with that flag.

Each agent-scout seat call records its state in `call.json` beside `task.md`;
failed spawns and timeouts remain failures even if an answer arrives later.

## cmux desk

`brief cases` assembles read-only weekly case-card candidates from existing desk
traces. See [weekly cases](cmux/cases/README.md) for local configuration, selection,
the three card depths, judgment counts, and uv test commands.

`brief task` shows one task as one page, joined from the same traces: what the user
decided, what was decided for the user, what nobody checked, and what waits for the
user, with the evidence below. See [task pages](cmux/cases/TASKS.md).

`brief timeline` shows all of today's work on one time axis: what waits for the user (must-see
first, with the rule that put it there), what is working, and what finished. Each open row has a
button that goes to its cmux pane, and the page refreshes by itself. On macOS with `swiftc` it opens
as a small app that the command builds in `~/Applications/`: the Dock icon carries the must-see
count, and ⌥⌘O shows and hides the window while the app runs (`BRIEF_TIMELINE_KEY` in `local.env`
picks another letter). Inside cmux, the 타임라인 button of the desk band or the Sessions panel, or
`/timeline` in the desk, opens it. A new must-see row brings the window up once; while the user types, the
Dock icon bounces instead and the window waits for a pause. The page's checkbox turns that off. The top rows are the standing
agents of the roster (`~/.config/cmux/orch-roster.md`): the desk, the area leads and each role that keeps its own
pane, also when that pane is gone. Unfold a row to read its whole question and pick an answer: the pick is logged as
the user's decision and reaches the desk as an `answer_picked` patrol row; the button to the desk sends `answer_here`.
`brief timeline --days 14` prints per day how long agents worked and how much was closed for each hour of the user's input, and how many sessions worked or waited (`--json`
for the raw records); the morning run keeps one file per day in `~/.local/share/cmux/timeline-days/`. `--web` uses the browser, `--usage` counts opens and jumps per day, `--stop`
ends the server. When the app starts the server, cmux must accept commands from outside its panes
(`socketControlMode`: `automation`). How the page looks follows [its design standard](cmux/timeline-app/DESIGN.md);
`cmux/timeline-app/screen-check` draws it before and after a change on a made-up day and fails on a new fault.

`cmux/morning-brief.sh` starts `orch` through `sib spawn --agent orch`, with
`cmux/brief-mod` loaded. It then runs local `morning-brief.d/*.sh` extensions.
`brief sessions` and `brief tree` show the sessions; `brief send` delivers work.
For resumed Codex sessions, `brief` reconciles stale ended registrations with
live processes and explicit transcript turn events. A missing registration
keeps the pane visible; patrol records a close only when the pane disappears.
Reports resolve the current conversation's pane, and shelf resumes disable
shell snapshot restoration for that invocation to preserve the new pane IDs.
The [session report rule](cmux/session-report.md) (installed as `~/.claude/rules/cmux-session-report.md`
and a marked block in `~/.codex/AGENTS.md`) defines completion reporting
and who closes a finished pane.

- **Views.** `brief-mod` provides `/go`, `/ping`, `/done`, `/today`, `/desk` and `/timeline`.
  Its prompt band shows the next decision; the Desk pane shows the ordered
  queue, running work, reservations, shelf, remaining TODOs, seven-day metric
  bars and evaluation state. Letter and number shortcuts need focus in the
  band or pane (click or `ctrl+x tab`); choosing a band answer fills the prompt,
  and Enter sends it. `brief board --json` and `brief evals` supply the metrics.
  The Sessions sidebar is under `cmux/sidebars/`; `brief tree --popup` opens the
  office view, with [asset notes](cmux/office/art/README.md).
- **Area lead.** `brief lead <area> <question|-> [--kind K] [--ref R] [--json] [--dry-run]`
  reads the local area profile and returns a decision, advice or escalation.
  `--dry-run` checks boundaries and prints the prompt without calling a model.
  Exit 1 reports a call/input failure; the desk follows the existing permission
  table without the lead. CLI failures show the executable/model and actual
  error, including errors nested in JSON output. A sandbox can hide stored
  Claude authentication: compare `claude auth status` in that environment and
  a normal terminal before treating it as a logged-out account. The command
  does not change authentication or retry outside the sandbox.
  `brief decided` records a user's decision in that area's Decision log;
  `agent-scout measure lead` compares recorded user choices with lead advice.
  See the [area-lead design](docs/area-lead-design.md).
- **Idea shelf.** Proposal-only sessions save open questions and a restart brief
  with `brief shelve --title <title> --brief <text|-> --ask <question>` before a
  `kind: root` report. `--state parked` records deferred work. `brief shelf`
  lists cards and `brief shelf open <number|name>` resumes one. Applying edits,
  committing or pushing makes a task ordinary work, which does not go here.

## Desk reports

A session reports to the desk with `brief report "<text>"` (or `brief report -` for stdin).
An isolated `/collab` worker reports only to its spawning pane instead.

- **Ledger.** Every report is also appended, as received, to `~/.cache/cmux/brief-ledger.jsonl`: one
  JSON record per line with `seq`, `at`, `panel`, `title`, `cwd` (the folder it was sent from), `text`
  and `to` (`desk` or `caller`), plus, when known, fields such as `session`, `agent`, `state` and
  `kind`. Nothing empties it; the desk drains its own queue. A report that could not be sent is
  still there.
- **Subscribers.** `brief ledger --subscriber <name> [--peek|--ack] [--upto <seq>]` prints the records
  after that subscriber's cursor. The default and `--ack` move the cursor after the output succeeds;
  `--peek` does not. `--upto` stops at a `seq`, so a reader can ack exactly what it processed. A name
  is `[a-z0-9-]`, starts with a letter or digit, and has at most 64 characters. Cursors live in
  `~/.cache/cmux/brief-ledger-cursors/<name>.json`.
- **Report fields.** The local profile (`~/.config/cmux/orch-local.md`) may declare, under
  `## Report fields`, a `- Tracked roots:` line and a `- Required fields:` line. A done-report sent
  from under a tracked root without a required field gets one warning line and is still sent.

The [local profile template](cmux/seeds/orch-local.md) shows the `Agent calls` entry format:
`when`, `place`, `text` and optional `score`. A `placement` command contributes its output to
the brief; `brief head` inserts instructions; `completion review` sends instructions before
closing. Empty text disables an entry. The template also declares report fields and reply language.

## Install / update flow

```
Maintainer pushes L1 change → configured remote
                                      ↓
On every machine:
   1. locally configured cron or SessionStart calls check-update.sh
   2. check-update.sh: git fetch → compare → git pull --ff-only → install.sh
   3. install.sh: per-file copies and symlinks into runtime locations
   4. verify.sh: source vs saved checksums, then deployed copies vs source
```

Run from the clone:

```bash
bash scripts/install.sh            # install the baseline
bash scripts/check-update.sh --strict  # update; report failures with a non-zero exit
bash scripts/verify.sh             # check installation drift
```

Cron and SessionStart wiring belong to the local setup; `install.sh` does not
register them. Updates require a reachable remote, a clean tracked working tree
and a fast-forwardable branch. Failures are logged to `~/.claude/.framework-check.log`;
without `--strict`, update failures return zero. Other layers' copied targets
are preserved. Seeds are copied once into `~/.local/share/cmux/orch/` and linked
from `~/.config/cmux/`, so local profile edits survive later installs.

The scripts use Bash, Python 3, Git and standard command-line tools; `jq` is
used by the session tools and statusline, and updates require `timeout`.
The Python tools use only the standard library. Session workflows additionally
need cmux and the corresponding Claude/Codex CLI; launchd operations require macOS.

## Checks

Optional `brief ask --key <stable-id>` updates the same question in the caller's
pane even when its wording changes, preserving its returned ID and creation time.
Keys contain 1–200 ASCII letters, digits or `:._/-` (starting with a letter/digit).
They apply to single-question registration only, not JSON batches, backlog,
`--panel`, `--no-session` or clearing. Existing calls without a key retain
text-based identity and never adopt keyed questions. Another pane has its own
key namespace. This does not alter decision or approval permissions.

Desk questions are tool-kept records at `~/.local/share/cmux/decisions.json`
(`BRIEF_DECISIONS` overrides the path). The existing Python standard library is
sufficient; no additional dependency or `uv add` step is needed.

```bash
brief ask "Which approach?" --option A --option B --recommendation A
brief ask "Updated wording?" --option A --option B --recommendation A --key workflow:row:7
brief ask --json '[{"question":"When?","options":["today","later"],"recommendation":"today","due":"2027-01-10"}]'
brief ask --json -                   # adds a JSON array from stdin (it does not list); all entries validate first
brief ask --list [--key <key>]       # this pane's open records, one "id<TAB>key<TAB>question" line each
brief ask --clear <id>...            # resolve the named records; with no ID it errors and clears nothing
brief ask --clear --panel <panel>    # resolve every record of one pane (explicit form only)
brief decisions                     # copy this section into Desk/YYMMDD.md, with metadata comments
brief decisions --json              # individual decisions, display rows, backlog and broken bindings
brief decisions --panel <panel-id>   # expand every active question from one pane
brief decisions --all               # expand every active question; also accepts --json
brief decisions --check             # nonzero for stale records or unresolvable document rows
brief decisions --import-doc        # explicit one-shot import of legacy desk questions
brief backlog add "Revisit?" --option yes --option no --recommendation yes --expires 2027-02-01
brief backlog list                  # also accepts --json
brief backlog promote <id>          # due today, no expiry
brief backlog drop <id>
```

`ask` binds to `CMUX_PANEL_ID`; the desk uses `--no-session` for unassigned questions.
Open-pane questions and those due today or overdue appear above the backlog count.
More than three active records in one pane collapse to one display row, with
`외 N건` and a command to expand that pane. The representative is an unanswered
question first, then the earliest due date; ties keep record order. Small groups
and unassigned questions stay separate. Desk and band use the same summary rows.
JSON keeps every individual record in `decisions`, including its ID and stable key;
`rows` contains the display projection. `--all` or `--panel` expands `rows`;
`--panel` also filters `decisions`. These display options cannot accompany
`--check` or `--import-doc`, which still inspect or import individual records.
Clearing a representative resolves only its ID; the remaining group is rendered again.
Legacy prose stays expanded until import so a summary cannot replace its only copy.
Undated unassigned questions expire after thirty days; a due date removes the default expiry.
Expiry is inclusive of the given date; patrol removal leaves a `backlog_expired` event
with a ready timeline `line`. Explicit expiry dates are supported by `backlog add`.
Repeated questions in one pane update their existing short IDs (`a1`, `a2`, ...);
cleared IDs are never reused. Input after a question was raised dims its row as
`답함, 확인 대기`. It remains stored until explicit clear or pane closure.
Patrol removes records when their pane closes and reconciles all
document links and finished-but-open sessions every ten minutes on calls, or every
`--read`. Unchanged stale rows and held panes emit once per day; changed or returning
problems emit again. `BRIEF_RECONCILE_MIN` overrides the scan interval.

Reads never change the decision store. Run `brief decisions --import-doc` once before
replacing legacy prose with generated rows. Before import, legacy rows resolve TODO
numbers to panel IDs; unassigned undated rows contribute only to the backlog count.
After import, document edits cannot resurrect cleared records. Preserve generated metadata comments; they bind
links independently of TODO numbering. Backlog is separate from the idea shelf (`brief shelf`).

```bash
tests/run.sh                         # Bats suite in parallel + tests/test_*.py via uv-provided pytest (requires bats, uv); JOBS=N sets the parallel runs (default: CPU count, at most 6); waits while a Mac is in DarkWake
tests/run.sh tests/test_brief_lead.py  # one file; .bats and .py files can be mixed
tests/run.sh --changed               # only the test files that name what changed since origin/main (--list to print)
python3 -I bin/req-lint --md agents/*.md skills/*/SKILL.md agent-context/constraints/*.md
python3 -I bin/req-lint --lang agents/*.md skills/*/SKILL.md
python3 -I bin/req-lint --trace
bin/l1-leak-check                    # outgoing commits, default origin/main..HEAD
bin/l1-leak-check --tree             # current contents of tracked files
claude plugin test cmux/brief-mod    # mod tests, including rendered band/Desk view checks
```

The leak checker derives repository names from `orch-local.md`, the adjacent
`orch-areas.md`, and immediate siblings of the main checkout. It also reads live
cmux workspace and pane titles across all windows. Titles stay whole; plain-word
titles require a quoted name or title assignment. Format placeholders and invented
fixture titles do not become banned words. Use `--words` to inspect provenance.
Plain-word sibling repository names also require name syntax, unless a profile
explicitly references that repository. Existing public desk vocabulary is excluded.
`L1_LEAK_PROFILE` and `L1_LEAK_AREAS` select local profile files;
`L1_LEAK_L2` replaces repository discovery with colon-separated paths.
Unavailable desktop data produces a warning while other checks continue; closed
or renamed titles are not discoverable from the live desktop. The checker uses
only Python's standard library, so it needs no additional dependencies.

The Bats suite stubs cmux and uses temporary homes. Live smoke checks in
`tests/live-smoke.sh` need a desktop and authenticated CLIs and are not run by CI.
The mod view check verifies drawn sections and shortcut hints, not live focus
switching. `shared-tree-check` checks staged files when invoked by a pre-commit
hook; its Codex evidence covers `apply_patch` file changes, not shell edits.

## Docs index

These are design notes and references; current commands live in the tool help
and skills, and historical measurements are not runtime guarantees.

| Document | Subject |
|---|---|
| [Agent control](docs/agent-control-one-path.md) | One agent control path and its bounded exceptions. |
| [Agent lifecycle](docs/agent-hr-design.md) | Proposal, scene evaluation, role contracts and measurements. |
| [Area lead](docs/area-lead-design.md) | Area profiles, delegated decisions and evaluation. |
| [cmux CLI](docs/cmux-cli-reference.md) | Workspace and pane lookup, delivery and verification. |
| [Sibling placement](docs/sib-dispatch-improvement.md) | Workdir and workspace targeting design. |
| [Spawn timing](docs/sib-spawn-timing.md) | Prompt-delivery timing investigation and live smoke checks. |

## ADR / constraint conventions

L1 uses [AWS Well-Architected ADR](https://docs.aws.amazon.com/wellarchitected/latest/operational-readiness-reviews/establish-a-process-for-architecture-decision-records-adrs.html) status terminology.

| Status | Meaning |
|---|---|
| **Proposed** | Decision drafted, not yet adopted. |
| **Accepted** | Decision adopted and in effect. |
| **Rejected** | Considered but not adopted (kept as record of "why we did NOT do this"). |
| **Deprecated** | No longer recommended. No successor decision needed (just retired). |
| **Superseded** | Replaced by another ADR. Body retained, points at successor. |

Cross-references in ADR frontmatter:

| Field | Meaning |
|---|---|
| `Supersedes: ADR-XXX` | This ADR replaces ADR-XXX. |
| `Superseded by: ADR-YYY` | This ADR was replaced by ADR-YYY. |
| `Amends: ADR-XXX` | This ADR partially amends ADR-XXX (not full supersede). |
| `Amended by: ADR-YYY` | This ADR was partially amended by ADR-YYY. |

Constraints follow the same status set; treat severity (`critical / high /
medium`) as orthogonal to status.

References for the ADR pattern:
- Michael Nygard, *Documenting Architecture Decisions* (2011)
- AWS Well-Architected, *Establish a process for ADRs* (2022) — chosen status set
- MADR (Markdown ADR), <https://adr.github.io/madr/>

## Layering rules

### What goes in L1 (this repo)

A change belongs in L1 if **all** the following hold:

1. The maintainer wants it active on every machine, in every persona.
2. Removing it would create risk (security, compliance, ACP integrity)
   regardless of persona.
3. It does not depend on persona-specific infrastructure
   (no references to a specific organisation's tools, networks,
   ticket systems, or domain services).

Examples of in-scope: permission-bypass guard, ACP skills, sib,
codex skill, dispatch + collab (sib-based, persona-free), agent-promote.

Examples of out-of-scope: anything that names a particular
work-organisation's ticket system, wiki, or chat workspace; guards
for a specific service or cluster.

### What goes in L2

L2 = persona overlay. Same rules as L1 but scoped to the persona:
"every machine in this persona, but not other personas".

Each persona owns its own L2 repo and decides what its overlay needs.
Examples: organisation-specific MCP wiring, persona-specific ticket
templates, persona-specific network constraints.

### What goes in L3

L3 = domain pack inside a project root. Active only when working in
that project tree.

Examples: project-specific runbooks, project-specific dashboards,
project-specific guards.

## Why this is not a fork target

Older versions of this repo positioned themselves as a public fork target
with `FORKING.md`, mirror sync from a downstream workspace, and dual-review
gates on push. Those are **retired**: the repo is now the maintainer's
personal baseline, not a community framework.

If you stumbled into this repo from outside: you can still copy ideas, but
nothing here is being maintained for general adoption.

## Status terminology elsewhere

L2 personas and L3 domain packs adopt the same status set above. If you
see an older ADR using only `accepted | proposed | deprecated |
superseded` (4-state Nygard original), that's a pre-2026-06-16 record
waiting for a sweep — each persona repo tracks its own backfill task.
