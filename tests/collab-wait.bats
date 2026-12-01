#!/usr/bin/env bats
# /collab Phase 3 waits: runs the skill's own "collab-wait: setup" block and
# Step 3a diff line against two throwaway worker worktrees.

SKILL="${BATS_TEST_DIRNAME}/../skills/collab/SKILL.md"

setup() {
  T="$(mktemp -d)"
  export HOME="$T/home" GIT_CONFIG_GLOBAL=/dev/null
  export GIT_AUTHOR_NAME=t GIT_AUTHOR_EMAIL=t@t GIT_COMMITTER_NAME=t GIT_COMMITTER_EMAIL=t@t
  git init -q "$T/r" && git -C "$T/r" commit -q --allow-empty -m base
  BASE="$(git -C "$T/r" rev-parse HEAD)"
  WT="$HOME/.local/share/sib/worktrees"
  for fam in claude codex; do
    git -C "$T/r" worktree add -q -b "sib/s-$fam" "$WT/r-s-$fam" "$BASE"
  done
  # The setup block, placeholders filled in; `sleep` is replaced per test.
  awk '/^# collab-wait: setup$/{on=1} on&&/^```$/{exit} on' "$SKILL" \
    | sed -e 's/<repo>/r/' -e 's/<base_slug>/s/' -e "s/<BASE from Step 2c>/$BASE/" > "$T/wait.sh"
  [ -s "$T/wait.sh" ]
}

teardown() { rm -rf "$T"; }

commit() {  # commit <family> <file>
  echo x >> "$WT/r-s-$1/$2" && git -C "$WT/r-s-$1" add "$2" && git -C "$WT/r-s-$1" commit -q -m "$2"
}

wait_run() {  # wait_run <collab_wait args...>; SLEEP_HOOK runs in place of sleep
  run bash -c 'sleep() { eval "${SLEEP_HOOK:-:}"; }; . "$1"; shift; collab_wait "$@"' _ "$T/wait.sh" "$@"
}

@test "collab-wait: no worker commits ends at the deadline and names both workers" {
  WAIT_MIN=0 wait_run has_commits
  [ "$status" -eq 1 ]
  [[ "$output" == *"deadline passed, pending: claude codex"* ]]
}

@test "collab-wait: ends when both workers have committed, even when one commits during the wait" {
  commit claude a.txt
  export -f commit; export WT
  SLEEP_HOOK='commit codex b.txt' wait_run has_commits
  [ "$status" -eq 0 ]
  [[ "$output" == *"collab-wait: done"* ]]
}

@test "collab-wait: one worker still pending at the deadline is named" {
  commit claude a.txt
  WAIT_MIN=0 wait_run has_commits
  [ "$status" -eq 1 ]
  [[ "$output" == *"pending: codex"* ]]
}

@test "collab-wait: REVIEW.md under \$HOME is found (the path is expanded)" {
  echo r > "$WT/r-s-claude/REVIEW.md"; echo r > "$WT/r-s-codex/REVIEW.md"
  WAIT_MIN=0 wait_run has_file REVIEW.md
  [ "$status" -eq 0 ]
}

@test "collab-wait: the cross-review wait needs a CROSS-REVIEW.md commit, not any commit" {
  commit claude a.txt; commit codex b.txt
  WAIT_MIN=0 wait_run has_commits CROSS-REVIEW.md
  [ "$status" -eq 1 ]
  commit claude CROSS-REVIEW.md; commit codex CROSS-REVIEW.md
  WAIT_MIN=0 wait_run has_commits CROSS-REVIEW.md
  [ "$status" -eq 0 ]
}

@test "collab-wait: the Step 3a diff covers every worker commit since BASE" {
  commit claude first.txt; commit claude second.txt
  line="$(grep -m1 'diff --unified=5 <BASE>..HEAD' "$SKILL")"
  [ -n "$line" ]
  cmd="$(printf '%s' "$line" | sed -e "s|~/.local/share/sib/worktrees/<repo>-<base_slug>-claude|$WT/r-s-claude|" \
    -e "s/<BASE>/$BASE/" -e "s|/tmp/<base_slug>-claude.diff|$T/c.diff|")"
  eval "$cmd"
  grep -q 'first.txt' "$T/c.diff"
  grep -q 'second.txt' "$T/c.diff"
}
