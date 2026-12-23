# AGENTS.md — L1 baseline

> Read by every agent (Claude Code, Codex CLI, ...) in every persona
> that inherits from this framework. Personas append below this base
> with their own AGENTS.md; they never edit the base itself.

## ⚠️ Critical Rule

**agent-context/ 파일 직접 수정 금지.**
**반드시 ACP Skills 사용.**

위반 시 context 동기화 깨짐.

## Agent Context Pack (ACP)

### Directory Structure

| Directory | Access |
|---|---|
| `/agent-context/decisions/` | **READ-ONLY** → `/acp-decision` |
| `/agent-context/constraints/` | **READ-ONLY** → `/acp-constraint` |

### Session Workflow

| Phase | Action |
|---|---|
| **Start** | Read constraints/ → Read decisions/ (agentmemory hooks auto-load recall in supported personas) |
| **During** | `/acp-decision`, `/acp-constraint` for new decisions / constraints |

### Universal ACP skills (delivered by L1 install)

| Skill | When |
|---|---|
| `/acp-init` | Bootstrap a new project's ACP structure |
| `/acp-decision` | Record an architectural decision |
| `/acp-constraint` | Add, update or review a constraint |

## Layering

| Layer | Repo | Adds |
|---|---|---|
| **L1 — baseline (this repo)** | `agent-framework` | ACP standard, codex skill, sib, security guards, AGENTS.md base |
| **L2 — persona** | Each persona repo | Persona-specific overlay (e.g., domain MCP servers, persona-specific constraints) |
| **L3 — domain pack** | Project-root pack | Project-specific overlay (active by cwd) |

Each layer **appends** to higher layers — lower layers never remove or
override what an upper layer installs.

## L1-installed surfaces

| Surface | Contents |
|---|---|
| `~/.claude/skills/{acp-constraint,acp-decision,acp-init,agent-scout,codex,collab,dispatch,pane-msg}` | symlink to this repo's `skills/` |
| `~/.codex/skills/` (same names) | same source |
| `~/.local/bin/req-lint` | requirement-sentence checker (RFC 2119 + ASD-STE100) |
| `~/.local/bin/sib` | cmux sibling-agent launcher (git-worktree opt-in via `--worktree`) |
| `~/.local/bin/agent-promote.sh` | squash-merge a sib worker branch into the base session's branch |
| `~/.local/bin/agent-scout` | weekly agent proposal, scene test and user-approved install of the agents this machine needs |
| `~/.local/bin/cmux-automations-merge` | merge a layer's cmux automation rules into `~/.cmuxterm/automations.json` by rule id |
| `~/.local/bin/l1-leak-check` | find this machine's own words in L1 before they go public |
| `~/.local/bin/launchd-job` | register a per-user launchd job under a name macOS can show |
| `~/.local/bin/seed-diff` | name the sections and slots where a local desk profile no longer has the shape of its seed; `install.sh` prints its lines, nothing rewrites the profile |
| `~/.local/bin/shared-tree-check` | pre-commit check: refuse a commit that sweeps in another session's uncommitted edits |
| `~/.claude/hooks/guard-acp-direct-edit.sh` | warn on and log agent edits to `agent-context/` |
| `~/.claude/hooks/guard-cherry-pick.sh` | warn on ad-hoc `git cherry-pick` (recovery and `CHERRY_PICK_OK=1` pass); steer to `agent-promote.sh` |
| `~/.claude/hooks/guard-codex-exec.sh` | block headless Codex (`codex exec`, `codex e`, `codex review`); steer to `sib spawn --codex` |
| `~/.claude/hooks/guard-deployed-artifact-edit.sh` | block agent edits to deployed copies (skills, hooks, agents, Codex config) |
| `~/.claude/hooks/guard-permission-bypass.sh` | block agent edits to permission/hook/MCP config |
| `~/.claude/hooks/guard-launchd-name.sh` | block `launchctl bootstrap`/`load` of a plist that `launchd-name-lint` flags; the message names the wrapper fix |
| `~/.claude/hooks/guard-prompt-cache.sh` | warn, never block, when a typed prompt reaches an idle session whose large context has an expired prompt cache |
| `~/.claude/hooks/question-turn-guard.sh` | one line to the model when the user's turn is a question without an order: answer first, no edits; kept unregistered on purpose (see `hooks/HOOKS.md`) |
| `~/.claude/hooks/reply-language.sh` | one line to the model when its newest visible text is not in the profile's reply language; kept unregistered on purpose (see `hooks/HOOKS.md`) |
| `~/.claude/hooks/compact-status-card.sh` | after a compaction, show the pane's status card as the last block on screen; no model turn, silent outside cmux |
| `~/.claude/hooks/turn-end-wip-commit.sh` | Stop hook: commit a dirty sib worker worktree (`sib/<slug>`) at turn end; no-op elsewhere |
| `~/.claude/statusline.sh` | baseline status line (copied) |
| `~/.claude/AGENTS.md.framework-base` | the base every persona's AGENTS.md starts from |
| `~/.claude/rules/cmux-session-report.md`, marked block in `~/.codex/AGENTS.md` | completion-report rule for every cmux session, however it was started (`cmux/session-report.md`) |
| `~/.claude/rules/<name>.md`, one marked block each in `~/.codex/AGENTS.md` | global rules from `rules/*.md`, e.g. LaunchAgents run a named executable (`launchd-named-programs.md`) |
| `~/.local/bin/launchd-name-lint`, `~/.config/cmux/morning-brief.d/launchd-names.sh` | the one LaunchAgent name check (used by `launchd-job install`, `verify.sh` and `guard-launchd-name.sh`): flag LaunchAgents shown under a generic name (`sh`, `uv`, `python3`) in Login Items, and a job marked `# tcc:` (needs a privacy permission) that does not run from a named app bundle; the morning check notes new ones to the desk. Local ignore list: `~/.config/launchd-name-lint/ignore` |
| `~/Applications/Brief Timeline.app` | not installed by `install.sh`: `brief timeline` builds it from `cmux/timeline-app/` and rebuilds it when the source changes; uses are logged in `~/.local/share/cmux/timeline-usage.jsonl` |
| `~/.config/cmux/morning-brief.d/desk-usage.sh` | morning check: records each finished day's `brief desk-usage` in `~/.local/share/cmux/desk-usage/days.jsonl` and hands the desk one line about yesterday (cost against the earlier median, 3-day trend, largest part, flags) |
| `~/.local/bin/stale-uncommitted`, `~/.config/cmux/morning-brief.d/stale-uncommitted.sh` | morning check, read-only: hands the desk one line per repository whose main checkout holds paths uncommitted for more than 2 days, with the session that wrote them (Claude and every `~/.codex*` home) or "unknown writer". Repositories come from the sib and brief records. Local ignore list for files kept uncommitted on purpose: `~/.config/stale-uncommitted/ignore` |
| `~/.config/cmux/morning-brief.d/task-copies.sh` | morning run of `brief task --save`: keeps a local text copy of the user's words, briefs and reports in `~/.local/share/cmux/tasks/` before the transcripts expire; read back by `brief task <slug>` and the office window's task records (`cmux/cases/TASKS.md`) |
| `~/.local/bin/outside-material`, `~/.config/cmux/morning-brief.d/outside-material.sh` | outside reading on a schedule: a daily list of every new first-party post (sources seeded from `cmux/seeds/outside-sources.md`) and a weekly topic search over the local scope (`outside-scope.md`), both into the "observe" ring of `~/.local/share/cmux/outside-material/observations.md`. The tool says what is due or stalled and prints the one-shot session brief (`cmux/outside-material-{daily,weekly}.md`); the morning check hands the desk one line. It fetches nothing itself |
| `~/.claude/agents/{orch,scout-pstack,scout-replay}.md` | agent definitions (copied): the desk and the two agent-scout seats (propose, replay) |
| `~/.config/cmux/`, `~/.local/bin/brief` | cmux session desk (orch, Sessions panel, morning brief); `~/.config/cmux/` files are symlinks, `brief` is a copy of the committed `cmux/brief` (an edit reaches the desk after commit + install) |
| `~/.local/share/cmux/orch/` | desk documents seeded once from `cmux/seeds/` (local git, no remote), linked into `~/.config/cmux/` |
| `~/.config/sib/clone-roots` | not installed, written per machine: `<root> [<owner>...]` lines that `sib where` and `sib spawn --repo` search for the clone of a repository |
| `~/.config/sib/trusted-dirs` | appended patterns for unattended agent-scout and office-art pane folders |
| `~/.cmuxterm/automations.json` | L1 rules, merged by id |
| `~/.claude/.framework-owned`, `~/.claude/.framework-checksums` | install bookkeeping: copied targets L1 owns, source snapshot for `verify.sh` |

Hooks are copied, not registered: wiring them into `settings.json` is a
maintainer step (see `hooks/HOOKS.md`).

Run these from the clone of this repo (its location is per machine):

Install: `bash scripts/install.sh`.
Update: `bash scripts/check-update.sh` (cron).
Verify: `bash scripts/verify.sh` (called from SessionStart hook).

## ADR / Constraint conventions

L1 uses AWS Well-Architected ADR status terminology:

| Status | Meaning |
|---|---|
| **Proposed** | Drafted, not yet adopted |
| **Accepted** | Adopted and in effect |
| **Rejected** | Considered but not adopted |
| **Deprecated** | No longer recommended, no successor |
| **Superseded** | Replaced by another ADR |

Cross-references in frontmatter: `Supersedes`, `Superseded by`, `Amends`,
`Amended by`. See `README.md` for the full table and references.

## Language Policy

- User-facing responses default to Korean unless the user requests
  another language.
- Agent-facing instructions, task briefs, reviews, handoffs, and
  workflow notes may use English when it improves brevity, token
  efficiency, or technical precision.
- Preserve code, commands, logs, file paths, API names, and exact
  error messages in their original form.

## Git Workflow

Before any git write (commit, push, branch, merge), confirm **this repo's**
strategy — do not assume a default:

1. Check `agent-context/constraints/` for a `git-*` constraint. If one
   exists, follow it exactly.
2. If none exists, **ask the user** for the branch + push strategy, then
   record the agreement via `/acp-constraint` so the next agent need not ask.

This repo's strategy lives in
[`agent-context/constraints/git-workflow.md`](agent-context/constraints/git-workflow.md).
Personas append their own `git-*` constraint; never carry this repo's
strategy into another.

## Tests (this repo)

The Bats suite runs in parallel through `tests/run.sh`; a serial
`bats tests/` waits on every process start in turn and takes minutes.
`tests/run.sh` also runs `tests/test_*.py` with pytest from `uv`; it
skips them, with a line that says so, under CI or without `uv`.

- An agent MUST run the Bats suite with `tests/run.sh`, never with `bats tests/`.
- An agent SHOULD run only the tests of its change (`tests/run.sh --changed`), unless it is about to push.
- Before a push, an agent MUST run the full suite with `tests/run.sh`.

`tests/setup_suite.bash` stops a bats run over more than 3 test files
with a one-line pointer to `tests/run.sh`.

The timeline app has a design standard, `cmux/timeline-app/DESIGN.md`, and
a check that draws the page before and after a change,
`cmux/timeline-app/screen-check`. See
[`code-style-timeline-app-design`](agent-context/constraints/code-style-timeline-app-design.md).

- When an agent is about to change the timeline app, it MUST first read `cmux/timeline-app/DESIGN.md`.

Like the git strategy above, this section is repo-scoped: personas do
not carry it.

## Critical constraints (active L1)

- **No Permission Bypass** — agent must not auto-grant permissions or
  modify settings.json / hooks / MCP config. See
  [`agent-context/constraints/no-permission-bypass.md`](agent-context/constraints/no-permission-bypass.md).
- **Skill Language Convention** — English for workflow/logic sections,
  Korean reserved for output examples, trigger phrases and verbatim
  evidence quotes; applies to `skills/*/SKILL.md` and `agents/*.md`,
  checked by `req-lint --lang` in CI. See
  [`agent-context/constraints/code-style-skill-language-convention.md`](agent-context/constraints/code-style-skill-language-convention.md).
- **Requirement Sentences** — an English requirement sentence uses
  one uppercase RFC 2119 keyword (`MUST`/`MUST NOT`/`SHOULD`/`MAY`),
  the form `[If|When ..., ]<subject> <keyword> <verb> ...`, and 20
  words or fewer (ASD-STE100); check with `req-lint`. See
  [`agent-context/constraints/code-style-requirement-sentences.md`](agent-context/constraints/code-style-requirement-sentences.md).
- **L1 Is Environment-Neutral** — L1 files and commit messages hold only
  abstract content; machine/job specifics, local numbers, quotes and
  lower-layer names go to L2/L3 or the local profile. Agents layer the
  same way. See
  [`agent-context/constraints/architecture-l1-environment-neutral.md`](agent-context/constraints/architecture-l1-environment-neutral.md).
- **Hook Source of Truth** — hook source lives here; deployed copies
  under `~/.claude/hooks/` are read-only artefacts of `install.sh`.
  See [`agent-context/constraints/hook-source-of-truth.md`](agent-context/constraints/hook-source-of-truth.md).
