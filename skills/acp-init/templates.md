# ACP Init Templates

## AGENTS.md Template

Every template below is wrapped in a four-backtick fence; copy only the
text inside it.

````markdown
# AGENTS.md

> ACP guide for AI agents.

## Critical Rule

- An agent MUST NOT edit a file in `agent-context/` directly.
- An agent MUST use the ACP skills to change `agent-context/`.

A direct edit breaks the context sync.

---

## Agent Context Pack (ACP) v1.0

### Directory Structure

| Directory | Access |
|-----------|--------|
| `/agent-context/decisions/` | **READ-ONLY** → `/acp-decision` |
| `/agent-context/constraints/` | **READ-ONLY** → `/acp-constraint` |

### Session Workflow

| Phase | Action |
|-------|--------|
| **Start** | Read constraints/ → Read decisions/ |
| **During** | `/acp-decision`, `/acp-constraint` |

### ACP Skills

| Skill | When |
|-------|------|
| `/acp-decision` | Record an architecture decision |
| `/acp-constraint` | Add, update or review a constraint |

### Writing Rule

Agent-facing text is `AGENTS.md`, `agent-context/`, skills and agent
definitions. Korean text is allowed in four places: a Korean term with
an English gloss, for example **정체됨 (stale)**, quoted text, output
examples and trigger phrases.

- A writer MUST write agent-facing prose in English.
- A requirement sentence MUST contain exactly one uppercase RFC 2119 keyword.
- A requirement sentence MUST use the form `[If|When <condition>, ]<subject> <keyword> <verb> ...`.
- A requirement sentence MUST have 20 words or fewer (ASD-STE100).
- A writer MUST run `req-lint` on changed agent-facing files before a commit.

The keywords are `MUST`, `MUST NOT`, `SHOULD`, `SHOULD NOT` and `MAY`.
A `SHOULD` sentence states its exception with `unless` or `except`.
The full rule is in `req-lint --help`.

```bash
req-lint --md AGENTS.md agent-context/*/*.md     # requirement sentences
req-lint --lang AGENTS.md agent-context/*/*.md   # English-only prose
req-lint --trace                                 # constraint IDs and trace rows
```

### Agent Notes

- **Codex**: Auto-reads AGENTS.md
- **Claude Code**: Reads AGENTS.md natively (v2.1.277+). A project CLAUDE.md / CLAUDE.local.md replaces it unless it imports @AGENTS.md

<!-- ACP:TEMPLATE_END -->
````

---

## decisions/README.md Template

````markdown
# Architecture Decision Records (ADR)

This directory contains Architecture Decision Records for this project.

## File Naming Convention

```
YYYY-MM-DD-<slug>.md
```

## Template

```markdown
# ADR-NNN: Title

- **Date**: YYYY-MM-DD
- **Status**: proposed | accepted | deprecated | superseded
- **Deciders**: who made the decision
- **Supersedes**: previous ADR if any

## Context

What is the issue we're facing?

## Decision

What is the change we're proposing/implementing?

## Consequences

### Positive
- benefit 1

### Negative
- tradeoff 1

## References

- related links
```

## Required Fields

- Date, Status, Context, Decision, Consequences
````

---

## decisions/INDEX.md Template

````markdown
# Decisions Index

> Last updated: {YYYY-MM-DD}

## By Status

### Accepted

_None yet_

### Proposed

_None yet_

## Recent

_No decisions recorded yet_
````

---

## constraints/README.md Template

````markdown
# Project Constraints

This directory contains the rules that agents never break.
Write a new constraint with `/acp-constraint`.

## File Naming Convention

```
<category>-<name>.md
```

Categories: security, api, code-style, architecture, other

## Template

```markdown
# Constraint: Name

- **Category**: security | api | code-style | architecture | other
- **Severity**: critical | high | medium
- **Created**: YYYY-MM-DD

## Description

Clear description of the constraint.

- **R1** One requirement sentence, for example: An agent MUST NOT commit a secret.

## Scope

- Applies to: `glob pattern`
- Excludes: `glob pattern`

## Rationale

Why does this constraint exist?

## Trace

| ID | Check |
|---|---|
| R1 | `tests/<file>` that contains `<file-stem>.R1`, or manual: how to check |

## Exceptions

When can this be bypassed?
```

## Required Fields

- Category, Severity, Description, Scope, Rationale, Trace

Each requirement sentence starts its own list item with a stable ID
(`**R1**`, `**R2**`, ...) and has a row in `## Trace`. `req-lint --trace`
checks both. An ID is never renumbered or reused.
````

---

## constraints/INDEX.md Template

````markdown
# Constraints Index

> Last updated: {YYYY-MM-DD}

## By Severity

### Critical

_None yet_

### High

_None yet_

### Medium

_None yet_
````

---

## .gitignore Addition

```gitignore
# ACP local session archive (not version-controlled)
.agent/
```
