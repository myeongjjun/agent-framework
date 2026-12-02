# agent-framework

> **L1 — agent baseline.** This repo is the policy origin for every persona
> the maintainer operates. Skills, hooks, constraints, and AGENTS.md
> baselines installed here are **enforced** on every machine where the
> maintainer's agents run.

This is **not** a public framework or fork target. It is one person's
multi-persona agent baseline.

## Layering

```
L1  ── this repo  (cloned anywhere; the path is per machine)
        Global baseline. Every persona inherits.
        Contents: ACP skills, codex skill, sib, security guards,
                  AGENTS.md base, critical constraints.

L2  ── persona repos
        One repo per persona (e.g., ~/personal/dotfiles for a personal
        persona; another repo for a work persona).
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
| `bin/sib` | cmux + worktree sibling-agent launcher. Used in every persona. |
| `bin/req-lint` | Check English requirement sentences (RFC 2119 keyword + ASD-STE100 rules) from stdin or in Markdown, English-only agent prose (`--lang`), and that every constraint requirement ID traces to a test (`--trace`). Persona lints call it. |
| `bin/agent-promote.sh` | Squash-merge a sib worker branch (`sib/<slug>`) into the base branch with a risk scan. Backs `/collab` merges. |
| `hooks/general/guard-acp-direct-edit.sh` | Block agent edits to `agent-context/`. Force ACP skill use. |
| `hooks/general/guard-deployed-artifact-edit.sh` | Block agent edits to deployed runtime (~/.claude/skills, ~/.codex/skills, ...). |
| `hooks/general/guard-permission-bypass.sh` | Block agent edits to `~/.claude/settings.json`, `hooks/**/*.sh`, `.claude.json`. |
| `hooks/general/guard-cherry-pick.sh` | Warn on ad-hoc `git cherry-pick`; steer to `agent-promote.sh`. |
| `hooks/general/guard-codex-exec.sh` | Block headless `codex exec` / `codex review`; Codex runs only in a cmux pane (`sib spawn --codex`). |
| `hooks/general/turn-end-wip-commit.sh` | Auto-commit each turn inside a sib worker worktree so promote squashes cleanly. |
| `agents/orch.md` | cmux session desk agent (`claude --agent orch`). |
| `cmux/` | Session desk runtime: `brief`, `brief-mod`, Sessions panel, `morning-brief.sh` (runs `morning-brief.d/*.sh` after the desk), orch seeds, automation rules. |
| `bin/cmux-automations-merge` | Merge a rule fragment into `~/.cmuxterm/automations.json` by rule id. |
| `scripts/install.sh` | Pull L1 contents into `~/.claude/`, `~/.codex/`, `~/.local/bin/`. Updates only what it wrote; a target another layer wrote is left alone, so layers install in any order. |
| `scripts/check-update.sh` | git fetch + detect changes + trigger install. Driven by cron. |
| `scripts/verify.sh` | Drift verify (checksum). Called from SessionStart hook. |

## Desk reports

A session reports to the desk with `brief report "<text>"` (or `brief report -` for stdin).

- **Ledger.** Every report is also appended, as received, to `~/.cache/cmux/brief-ledger.jsonl`: one
  JSON record per line with `seq`, `at`, `panel`, `title`, `cwd` (the folder it was sent from), `text`
  and `to`. Nothing empties it; the desk drains its own queue. A report that could not be sent is
  still there.
- **Subscribers.** `brief ledger --subscriber <name> [--peek|--ack] [--upto <seq>]` prints the records
  after that subscriber's cursor. The default and `--ack` move the cursor after the output succeeds;
  `--peek` does not. `--upto` stops at a `seq`, so a reader can ack exactly what it processed. A name
  is `[a-z0-9-]`, starts with a letter or digit, and has at most 64 characters. Cursors live in
  `~/.cache/cmux/brief-ledger-cursors/<name>.json`.
- **Report fields.** The local profile (`~/.config/cmux/orch-local.md`) may declare, under
  `## Report fields`, a `- Tracked roots:` line and a `- Required fields:` line. A done-report sent
  from under a tracked root without a required field gets one warning line and is still sent.

The [local profile template](cmux/seeds/orch-local.md) shows both the `Agent calls` entry format
(text the desk adds to a session's work when a condition holds) and the report-field declaration.

## Install / update flow

```
Maintainer pushes L1 change → github.com/myeongjjun/agent-framework
                                      ↓
On every machine:
   1. cron + SessionStart hook call check-update.sh
   2. check-update.sh: git fetch → diff → if changed, run install.sh
   3. install.sh: atomic pull into ~/.claude/, ~/.codex/, ~/.local/bin/
   4. SessionStart hook calls verify.sh: checksum vs origin → alert on drift
```

L1 changes are **forced** within the next session-start (or cron interval),
whichever comes first.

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
