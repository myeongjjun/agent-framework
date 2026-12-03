# Constraint: Hook Source of Truth

- **Status**: Active
- **Severity**: High
- **Category**: Architecture
- **Scope**: `hooks/`, `~/.claude/hooks/`, `~/.claude/settings.json`

## Rule

- **R1** The source of each hook script MUST live in `hooks/<category>/`.
- **R2** A writer MUST NOT deploy a hook script except through `scripts/install.sh`.

## Trace

| ID | Check |
|---|---|
| R1 | manual: `scripts/verify.sh` reports drift between source and deployed copies |
| R2 | manual: `scripts/verify.sh` reports drift between source and deployed copies |

## Violations

- Directly creating/editing files in `~/.claude/hooks/`
- An agent editing the `hooks` section in `~/.claude/settings.json` (see `no-permission-bypass.md`)
- Placing hook scripts outside of a category subdirectory

## Rationale

`scripts/install.sh` copies each `hooks/<category>/*.sh` to `~/.claude/hooks/<name>`
(a copy, not a symlink), and `scripts/check-update.sh` re-runs it from cron. A manual
edit to a deployed copy is overwritten on the next install, and until then the
deployed copy silently drifts from its source; `scripts/verify.sh` reports that drift.
install.sh does not register hooks in `~/.claude/settings.json`: wiring an event to a
hook is a maintainer's change, gated by `no-permission-bypass.md`.

## Correct Workflow

1. Add/edit hook script in `hooks/<category>/`
2. Update the `hooks/HOOKS.md` manifest if adding a new hook
3. Run `bash scripts/install.sh` to copy it to `~/.claude/hooks/`
4. For a new hook, a maintainer registers its entry in `~/.claude/settings.json`
