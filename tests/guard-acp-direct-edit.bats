#!/usr/bin/env bats
# guard-acp-direct-edit.sh: warns on and logs edits under agent-context/.

setup() {
  HOOK="${BATS_TEST_DIRNAME}/../hooks/general/guard-acp-direct-edit.sh"
  export CLAUDE_PROJECT_DIR="$BATS_TEST_TMPDIR/repo"
  LOG="$CLAUDE_PROJECT_DIR/.agent/acp-writes.log"
}

run_hook() {
  printf '{"tool_name":"Edit","tool_input":{"file_path":"%s"}}' "$1" | bash "$HOOK"
}

@test "an edit under agent-context/ is warned about and logged, in any case" {
  for p in /r/agent-context/decisions/a.md agent-context/constraints/b.md /r/Agent-Context/decisions/c.md; do
    run run_hook "$p"
    [ "$status" -eq 0 ]
    [[ "$output" == *"ACP write detected"* ]] || false
    grep -qF "$p" "$LOG"
  done
}

@test "a path outside agent-context/ passes in silence" {
  run run_hook /r/docs/agent-context.md
  [ "$status" -eq 0 ]; [ -z "$output" ]
  [ ! -e "$LOG" ]
}
