#!/usr/bin/env bats
# /dispatch turns a brief's `Reads:` line into `sib spawn --read` flags.
# The snippet is cut from skills/dispatch/SKILL.md Step 5 and run as written,
# so the test breaks when the skill's code changes shape.

setup() {
  REPO_ROOT="$(cd "$BATS_TEST_DIRNAME/.." && pwd)"
  SNIPPET="$BATS_TEST_TMPDIR/reads.sh"
  sed -n '/^READ_FLAGS=()$/,/^done < <(.*Reads:/p' "$REPO_ROOT/skills/dispatch/SKILL.md" > "$SNIPPET"
  [ -s "$SNIPPET" ]
}

flags_for() {
  description="$1" bash -c 'description="$description"; source "$0"; printf "%s|" ${READ_FLAGS[@]+"${READ_FLAGS[@]}"}' "$SNIPPET"
}

@test "each folder on a Reads: line becomes one --read flag" {
  run flags_for $'Context: x\nReads: ~/research/_inbox /tmp/a\nGoal: y\nReads: /tmp/b\nDone when: z'
  [ "$status" -eq 0 ]
  [ "$output" = "--read|~/research/_inbox|--read|/tmp/a|--read|/tmp/b|" ]
}

@test "a brief without a Reads: line adds no flag, and Reads: mid-line does not count" {
  run flags_for $'Context: it Reads: /tmp/a\nDone when: z'
  [ "$status" -eq 0 ]
  [ "$output" = "|" ] || [ -z "$output" ]
}
