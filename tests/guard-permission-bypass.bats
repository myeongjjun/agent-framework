#!/usr/bin/env bats
# guard-permission-bypass.sh: blocks (exit 2) agent edits to permission, hook
# and MCP config. HOME is sandboxed.

setup() {
  HOOK="${BATS_TEST_DIRNAME}/../hooks/general/guard-permission-bypass.sh"
  # The hook resolves the parent folder, so HOME must be a real path.
  mkdir -p "$BATS_TEST_TMPDIR/home"
  HOME="$(cd "$BATS_TEST_TMPDIR/home" && pwd -P)"
  export HOME
  PROJECT="$(cd "$BATS_TEST_TMPDIR" && pwd -P)/project"
  mkdir -p "$HOME/.claude/hooks/sub" "$HOME/.codex/hooks" "$PROJECT/.claude"
}

run_hook() {
  printf '{"tool_name":"%s","tool_input":{"file_path":"%s"}}' "$1" "$2" | bash "$HOOK"
}

@test "every protected path is blocked, and the message names it" {
  for p in "$HOME/.claude/settings.json" "$HOME/.claude/settings.local.json" \
           "$PROJECT/.claude/settings.local.json" "$HOME/.claude.json" \
           "$HOME/.claude/hooks/x.sh" "$HOME/.claude/hooks/sub/x.sh" \
           "$HOME/.codex/config.toml" "$HOME/.codex/hooks.json" "$HOME/.codex/hooks/x.sh"; do
    run run_hook Edit "$p"
    echo "$p -> $status"
    [ "$status" -eq 2 ]
    [[ "$output" == *"BLOCKED: Edit on "*"($p)"* ]] || false
  done
}

@test "Write, MultiEdit and a ~ path are blocked too" {
  run run_hook Write "$HOME/.claude/settings.json"
  [ "$status" -eq 2 ]
  run run_hook MultiEdit "$HOME/.claude/settings.json"
  [ "$status" -eq 2 ]
  run run_hook Edit "~/.claude/settings.json"
  [ "$status" -eq 2 ]
}

# macOS opens ~/.claude/Settings.json as settings.json, so another spelling must not pass.
@test "another case of a protected path is blocked where the file system ignores case" {
  want=2
  [[ "$HOME/.claude" -ef "$HOME/.CLAUDE" ]] || want=0      # a different file here
  for p in "$HOME/.claude/Settings.json" "$HOME/.claude/HOOKS/x.sh" "$HOME/.Claude/settings.local.json" \
           "$HOME/.Claude.json" "$HOME/.codex/Config.toml" "$PROJECT/.claude/Settings.Local.json"; do
    run run_hook Edit "$p"
    echo "$p -> $status"
    [ "$status" -eq "$want" ]
  done
}

@test "other paths and non-edit tools pass in silence" {
  for p in "$HOME/.claude/CLAUDE.md" "$HOME/.claude/hooks/notes.md" "$PROJECT/settings.json"; do
    run run_hook Edit "$p"
    [ "$status" -eq 0 ]; [ -z "$output" ]
  done
  run run_hook Read "$HOME/.claude/settings.json"
  [ "$status" -eq 0 ]; [ -z "$output" ]
}
