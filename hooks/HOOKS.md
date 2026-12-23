# Hooks Manifest

Hook source of truth for `agent-framework/scripts/install.sh`. Installing L1
copies each hook below to `~/.claude/hooks/`; it does not register them. Each
row gives the `~/.claude/settings.json` entry a maintainer registers for it
(see the note below the table).

| Hook | Category | Event | Matcher | Timeout | Purpose |
|------|----------|-------|---------|---------|---------|
| guard-acp-direct-edit.sh | general | PreToolUse | Edit,Write,MultiEdit | 3 | Warn on direct edits to `agent-context/` (enforces ACP skill usage) |
| guard-deployed-artifact-edit.sh | general | PreToolUse | Edit,Write,MultiEdit | 3 | Block edits to deployed copies (`~/.claude/{skills,hooks,agents}/`, `~/.codex/{skills,hooks}/`, `~/.codex/hooks.json`, `~/.codex/config.toml`, `~/.orchestrator/scripts/`); the block message names the owning layer's source and installer |
| guard-permission-bypass.sh | general | PreToolUse | Edit,Write,MultiEdit | 3 | Block agent edits to permission / hook / MCP config (`~/.claude/settings.json`, hooks, etc.). Enforces `no-permission-bypass.md` constraint. |
| guard-cherry-pick.sh | general | PreToolUse | Bash | 5 | Warn on ad-hoc `git cherry-pick` in routine worker→base integration; steer to `agent-promote.sh`. Supports `/collab` merge flow. |
| guard-codex-exec.sh | general | PreToolUse | Bash | 5 | Block headless Codex (`codex exec`, `codex e`, `codex review`); steer to `sib spawn --codex` in a cmux pane (ADR-008). Same hook serves Codex (`~/.codex/hooks.json`). |
| guard-launchd-name.sh | general | PreToolUse | Bash | 5 | Block `launchctl bootstrap`/`load` of a plist that `launchd-name-lint` flags (Login Items would show it as `sh`, `node`, `python3`, ...); the message gives the named-wrapper fix. Ignore-listed and named jobs pass. Off: `LAUNCHD_NAME_GUARD=off` in the session environment. Same hook serves Codex (`~/.codex/hooks.json`). |
| reply-language.sh | general | PostToolBatch | — | 5 | Keep the text a session shows the user in the reply language of the local profile (`## Language`). When the newest progress note or answer in the turn is in another language, hand the model one line naming it; silent otherwise. Briefs, thinking, tool input, code and agent-to-agent text are untouched. Off: `REPLY_LANGUAGE_HOOK=off`; `always` hands the line after every batch. **Not registered, on purpose** (user decision, 2026-12-08): progress notes may be in another language; only the final answer must follow the reply language. Do not report it as missing. |
| question-turn-guard.sh | general | UserPromptSubmit | — | 5 | When the user's turn reads as a question (ends in `?` or a Korean question ending, or says it is a question) and gives no order, hand the model one line: answer first, no edits because of this turn unless it plainly asks. Never blocks. Off: `QUESTION_TURN_HOOK=off`. **Not registered, on purpose** (user decision, 2026-12-17): `rules/question-turn.md` replaces it, so the model names the kind of the turn instead of a keyword list. Do not report it as missing. |
| guard-prompt-cache.sh | general | UserPromptSubmit | — | 5 | Warn, never block, when a typed prompt reaches an idle session whose large context (50,000 tokens or more) has an expired prompt cache: the turn re-writes that context, so unrelated work belongs in a new session. Screen-only `systemMessage`. Silent for desk messages, scheduled in-session prompts, a prompt that ends in `!resume`, and right after a compaction. Claude Code only: it reads the Claude transcript format, so do not register it for Codex. |
| compact-status-card.sh | general | SessionStart | compact | 5 | After a compaction (automatic `brief warm-compact` or manual `/compact`), show the pane's status card as the last block on screen: task (TODO line), report state, recap, open questions with options, next step (`brief card --hook`). Screen-only `systemMessage`: no model turn, no added context. Silent outside cmux. Register it as the last `SessionStart` entry so its message prints last. Off: `COMPACT_STATUS_CARD=off`. Claude Code only: it prints a Claude Code `systemMessage`, so do not register it for Codex. |
| turn-end-wip-commit.sh | general | Stop | — | 30 | Auto-commit each turn's work inside a sib worker worktree (`sib/<slug>`) so `agent-promote.sh` can squash-merge cleanly. Supports `/dispatch` + `/collab`. |

> **Stop / Bash hook registration is a settings.json change.** install.sh
> copies hook *sources* into `~/.claude/hooks/`, but wiring an event →
> hook entry in `~/.claude/settings.json` is gated by the
> `no-permission-bypass` constraint. A maintainer registers these
> explicitly; the agent must not auto-edit settings.json to enable them.
