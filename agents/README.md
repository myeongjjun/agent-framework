# Agents

Custom Claude Code agent definitions managed in this repo and deployed
to `~/.claude/agents/` as copies by `scripts/install.sh`.

These are NOT slash-command-invokable skills. They are agents in the
Claude Code sense — separate identities with their own system prompt,
restricted tools, and (optionally) a specific model. They can be:

1. **Spawned as a main session identity** through `sib spawn <slug> --agent <name> -- "<brief>"`,
   which launches `claude --agent <name>` and delivers the brief separately
2. **Invoked as a subagent** via the `Agent` tool with
   `subagent_type=<name>` from another claude session

`orch` is a dedicated main-session identity, not a subagent. Committee members
run on sib panes; Codex members receive the definition in their brief because
Codex has no `--agent` option. Runner and model assignments come from the committee config.

Source format follows the official spec:
<https://code.claude.com/docs/en/sub-agents>

## Layout

| Path | Purpose |
|---|---|
| `agents/<name>.md` | Source agent definition (YAML frontmatter + system prompt body) |
| `~/.claude/agents/<name>.md` | Deployed copy (`scripts/install.sh` writes here) |

Each file MUST sit at the top level of `agents/`, not in a subdirectory.
`README.md` and `INDEX.md` are skipped by `install.sh`.

## Conventions

- **Filename = agent name**: `my-agent.md` → agent `my-agent`
- **YAML frontmatter required**: at minimum `name` + `description`
- **Restrict tools** explicitly when the agent doesn't need everything
  (`tools: Read, Bash, Write` is much safer than inheriting all)
- **Pick the right model**: prefer `haiku` for deterministic workers,
  `sonnet` for code analysis, `opus` only when reasoning depth matters
- **Document the trigger context** in `description` so future readers
  know whether the agent is meant to be invoked manually, by another
  agent, or by a script

## Current agents

| Agent | Purpose |
|---|---|
| `orch` | cmux session desk, launched through `sib spawn --agent orch` by `cmux/morning-brief.sh`. |
| `scout-pstack`, `scout-jobs`, `scout-portfolio` | The agent scouting committee (`skills/agent-scout`, `agent-scout convene`): members on different models with different approaches (pstack mining, jobs-to-be-done, portfolio gap). A candidate passes by quorum; a non-member judge grades blind; members are reviewed from the records. These three sit in convene only. |
| `scout-form`, `scout-replay`, `scout-safety` | The three seats of `agent-scout evaluate`, one round per draft, all reading the user's own words: form (the smallest form and what to delete), replay (plays the draft on the desk's scenes; code grades pass/fail), safety (only for a draft that can write). |

Retired definitions are deleted, not archived; git history keeps them.
`scout-redteam` was replaced by `scout-safety` in f8bfbd2 and its file
removed afterwards (`git log -- agents/scout-redteam.md`).
`scout-craft` (reader test) was merged into `scout-form` when evaluate became one
round; its file is in git history (`git log -- agents/scout-craft.md`).

The members, their models and rounds are set in `~/.config/cmux/agent-committee.md`
(seed: `cmux/seeds/agent-committee.md`).

Agents that `agent-scout` makes from local history are not here. They start as drafts in
`~/.local/share/cmux/hr/agents/` (local, may hold company context; pre-install drafts only).
After user approval, `agent-scout install <role> --user-approved` copies a draft to its role card's `home` (the layer repo's `agents/`) and to
`~/.claude/agents/`; from then on that layer repo owns the agent, and install moves the draft to
`~/.local/share/cmux/hr/agents/archive/`.
An existing home copy that differs is not overwritten. `agent-scout trial <role|path>
--task "<task>"` runs a draft or installed role on a sib pane, saves its answer and
closes the pane after the answer is written; a timed-out pane stays open.

## Deploy

```bash
bash scripts/install.sh            # copy agents/*.md → ~/.claude/agents/
bash scripts/install.sh --dry-run  # preview
bash scripts/verify.sh             # drift check (deployed copy vs source)
```

After deployment, restart any active claude sessions for changes to
take effect (agents load at session start).
