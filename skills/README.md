# Skills (L1)

Skills delivered by the L1 framework. Installed automatically into
`~/.claude/skills/<name>` and `~/.codex/skills/<name>` (symlinks back
to this directory) by `scripts/install.sh`. An existing non-symlink skill
directory owned by another layer is preserved.

| Skill | Description | Required runtime |
|---|---|---|
| `acp-init` | Initialize ACP structure (`agent-context/`) in a project | None |
| `acp-decision` | Record an Architecture Decision Record | None |
| `acp-constraint` | Add, update or review a project constraint | None |
| `codex` | Codex delegation in a visible sib pane | `sib` + `cmux` + `codex` |
| `dispatch` | Single-agent sibling launch via sib, placed in the workspace matching the task's workdir | `sib` + `cmux` |
| `collab` | Dual-agent same-task cross-review in sib worktrees, merge via `agent-promote.sh` | `sib` + `cmux` + `git` |
| `agent-scout` | Weekly proposal by one seat or scene evaluation of user-made drafts; form selection, trials, user-approved installation and role measurement (`bin/agent-scout`) | Python 3 + `sib` + `cmux`, `claude`, `codex` |
| `pane-msg` | Deterministic message delivery to an already-open cmux pane (resolve → gate → verified send); placement reuse-or-create verdicts | `cmux` + `jq` |

## What's NOT here

Anything persona-specific (organisation MCP wiring, ticket-system skills,
domain dashboards) lives in the persona's L2 repo, not here.
