#!/usr/bin/env bats
# guard-deployed-artifact-edit.sh: blocks edits to deployed copies and names
# the owning layer in the message. HOME is sandboxed.

setup() {
  HOOK="${BATS_TEST_DIRNAME}/../hooks/general/guard-deployed-artifact-edit.sh"
  export HOME="$BATS_TEST_TMPDIR/home"
  mkdir -p "$HOME/.claude/hooks" "$HOME/.claude/skills"
  echo x > "$HOME/.claude/hooks/l1.sh"
  echo x > "$HOME/.claude/hooks/l2.sh"
  printf 'deadbeef  %s\n' "$HOME/.claude/hooks/l1.sh" > "$HOME/.claude/.framework-owned"

  # A symlinked skill whose source repo is not agent-framework.
  SRC="$BATS_TEST_TMPDIR/persona-repo"
  mkdir -p "$SRC/skills/foo"
  git init -q "$SRC"
  ln -s "$SRC/skills/foo" "$HOME/.claude/skills/foo"
}

run_hook() {
  printf '{"tool_name":"%s","tool_input":{"file_path":"%s"}}' "$1" "$2" | bash "$HOOK"
}

@test "L1-owned hook copy points at agent-framework + install.sh" {
  run run_hook Edit "$HOME/.claude/hooks/l1.sh"
  [ "$status" -eq 0 ]
  [[ "$output" == *'"decision": "block"'* ]] || false
  [[ "$output" == *"agent-framework/"*"scripts/install.sh"* ]]
}

@test "unowned hook copy gets layer-neutral advice" {
  run run_hook Write "$HOME/.claude/hooks/l2.sh"
  [[ "$output" == *'"decision": "block"'* ]] || false
  [[ "$output" == *"another layer"* ]] || false
  [[ "$output" != *"install.sh"* ]]
}

@test "symlinked skill names its real source" {
  run run_hook Edit "$HOME/.claude/skills/foo/SKILL.md"
  [[ "$output" == *'"decision": "block"'* ]] || false
  [[ "$output" == *"$(cd -P "$SRC" && pwd)/skills/foo/SKILL.md"* ]] || false
  [[ "$output" != *"agent-framework/"* ]]
}

@test "non-deployed path and non-edit tools pass" {
  run run_hook Edit "$BATS_TEST_TMPDIR/anything.txt"
  [ "$status" -eq 0 ]; [ -z "$output" ]
  run run_hook Read "$HOME/.claude/hooks/l1.sh"
  [ "$status" -eq 0 ]; [ -z "$output" ]
}

# macOS opens ~/.claude/SKILLS as skills/, so another spelling must not pass.
@test "another case of a deployed path is blocked where the file system ignores case, with the same owner" {
  if [[ ! "$HOME/.claude" -ef "$HOME/.CLAUDE" ]]; then
    run run_hook Edit "$HOME/.claude/HOOKS/l1.sh"      # a different folder here
    [ -z "$output" ]
    return
  fi
  run run_hook Edit "$HOME/.claude/HOOKS/L1.sh"
  [[ "$output" == *'"decision": "block"'* ]] || false
  [[ "$output" == *"agent-framework/"*"scripts/install.sh"* ]] || false
  run run_hook Write "$HOME/.Claude/skills/new/SKILL.md"
  [[ "$output" == *'"decision": "block"'* ]] || false
  run run_hook Edit "$HOME/.claude/Skills/foo/SKILL.md"
  [[ "$output" == *"$(cd -P "$SRC" && pwd)/skills/foo/SKILL.md"* ]] || false
  run run_hook Write "$HOME/.codex/Config.toml"        # the file need not exist yet
  [[ "$output" == *'"decision": "block"'* ]] || false
}

# The matcher decides which tools reach the hook: a tool only the body names is never checked.
@test "the @hook matcher names the tools the body checks, and each is blocked" {
  matcher="$(sed -n 's/^# @hook matcher: *//p' "$HOOK")"
  body="$(sed -n 's/^  \(Edit[A-Za-z|]*\)) ;;$/\1/p' "$HOOK")"
  [ -n "$body" ]
  [ "${matcher//,/|}" = "$body" ]
  for tool in ${matcher//,/ }; do
    run run_hook "$tool" "$HOME/.claude/hooks/l1.sh"
    [[ "$output" == *'"decision": "block"'* ]] || false
  done
}
