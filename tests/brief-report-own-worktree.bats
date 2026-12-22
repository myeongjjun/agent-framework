#!/usr/bin/env bats
# brief report from a sib own worktree (worktree_managed=2): a `done-report: ready` waits until the
# work on sib/<slug> is on the base branch. 12-18: three such sessions reported ready with their
# commits only on sib/<slug>, and the desk had to ask each one to merge.

BRIEF="$BATS_TEST_DIRNAME/../cmux/brief"
A=AAAA-PANEL
DESK=DESK-PANEL

setup() {
  export HOME="$BATS_TEST_TMPDIR/home"
  export XDG_DATA_HOME="$HOME/.local/share"
  mkdir -p "$HOME/bin" "$HOME/.cache/cmux" "$XDG_DATA_HOME/sib/state"
  export BRIEF_CMUX="$HOME/bin/cmux" BRIEF_DESK_PANEL="$DESK" BRIEF_PATROL_MIN=0 CMUX_PANEL_ID="$A"
  export GIT_AUTHOR_NAME=t GIT_AUTHOR_EMAIL=t@t GIT_COMMITTER_NAME=t GIT_COMMITTER_EMAIL=t@t
  export STUB="$HOME/stub"; mkdir -p "$STUB"
  echo '{"items":[]}' > "$STUB/current.json"
  cat > "$BRIEF_CMUX" <<'EOF'
#!/usr/bin/env bash
printf 'cmux' >> "$STUB/calls"; printf ' [%s]' "$@" >> "$STUB/calls"; echo >> "$STUB/calls"
case "$1 $2" in
  "current --json") cat "$STUB/current.json" ;;
  "agent inbox") echo '{"messages":[]}' ;;
  "agent message") echo '{"id":"m1","state":"queued"}' ;;
  "list-workspaces --json") echo '{"workspaces":[]}' ;;
  *) : ;;
esac
EOF
  chmod +x "$BRIEF_CMUX"
  # The pane's own interactive session runs brief (not a nested agent).
  cat > "$HOME/bin/ps" <<'EOF'
#!/usr/bin/env bash
echo "$PPID 9100 /bin/zsh -c brief report"
echo "9100 9101 /Users/u/.local/bin/claude --session-id 1"
echo "9101 1 /Applications/cmux.app/Contents/MacOS/cmux"
EOF
  chmod +x "$HOME/bin/ps"
  export PATH="$HOME/bin:$PATH"
  REPO="$HOME/repo"; WT="$REPO/.sib/worktrees/x"
  git init -q -b main "$REPO"
  git -C "$REPO" commit -q --allow-empty -m init
  git -C "$REPO" worktree add -q -b sib/x "$WT" main
  echo work > "$WT/f"; git -C "$WT" add f; git -C "$WT" commit -q -m "the work"
  printf 'slug=x\nworktree=%s\nworktree_managed=2\nworktree_root=%s\nbase=main\n' "$WT" "$WT" \
    > "$XDG_DATA_HOME/sib/state/x.env"
}

@test "own worktree: a ready report with work not on the base branch is refused and names the merge" {
  cd "$WT"
  run python3 "$BRIEF" report "done-report: ready | did: x"
  [ "$status" -ne 0 ]
  [[ "$output" == *"sib/x 에 main 에 없는 작업"* ]] || false
  [[ "$output" == *"cd $(cd "$REPO" && pwd -P) && agent-promote.sh x --target main --yes"* ]] || false
  ! grep -qF "[agent] [message]" "$STUB/calls" 2>/dev/null
}

@test "own worktree: after the squash merge the ready report goes to the desk" {
  git -C "$REPO" merge -q --squash sib/x; git -C "$REPO" commit -q -m "squash x"
  cd "$WT"
  run python3 "$BRIEF" report "done-report: ready | did: x"
  [ "$status" -eq 0 ] || { echo "$output"; false; }
  grep -qF "[agent] [message] [$DESK]" "$STUB/calls"
}

@test "own worktree: a not-ready report with the branch unmerged still goes" {
  cd "$WT"
  run python3 "$BRIEF" report "done-report: not-ready | did: x | remaining: merge refused, base dirty (sib/x)"
  [ "$status" -eq 0 ] || { echo "$output"; false; }
  grep -qF "[agent] [message] [$DESK]" "$STUB/calls"
}

@test "own worktree: an old state without base= checks the branch the main tree has checked out" {
  sed -i.bak '/^base=/d' "$XDG_DATA_HOME/sib/state/x.env"
  cd "$WT"
  run python3 "$BRIEF" report "done-report: ready | did: x"
  [ "$status" -ne 0 ]
  [[ "$output" == *"--target main"* ]] || false
}

@test "a shared tree (no own worktree state) reports ready as before" {
  rm "$XDG_DATA_HOME/sib/state/x.env"
  cd "$WT"
  run python3 "$BRIEF" report "done-report: ready | did: x"
  [ "$status" -eq 0 ] || { echo "$output"; false; }
}

# 12-18: a session in a repo that takes changes through pull requests pushed its work as a PR branch;
# the local merge refused (the repo tree had another branch checked out), and ready was refused too.
remote_setup() {
  git init -q --bare "$HOME/remote.git"
  git -C "$REPO" remote add origin "$HOME/remote.git"
  git -C "$REPO" push -q origin main
}

@test "own worktree: work pushed to a PR branch (upstream of sib/<slug>) reports ready without a local merge" {
  remote_setup
  git -C "$WT" push -q -u origin sib/x:docs/review-history-65
  cd "$WT"
  run python3 "$BRIEF" report "done-report: ready | did: x | artifacts: PR #66"
  [ "$status" -eq 0 ] || { echo "$output"; false; }
  grep -qF "[agent] [message] [$DESK]" "$STUB/calls"
}

@test "own worktree: work rebased before the push still counts, by content" {
  remote_setup
  git -C "$REPO" commit -q --allow-empty -m "base moved"; git -C "$REPO" push -q origin main
  git -C "$REPO" switch -q -c pr main
  git -C "$REPO" checkout -q sib/x -- f; git -C "$REPO" commit -q -m "the work, rebased"
  git -C "$REPO" push -q origin pr:feature-pr; git -C "$REPO" switch -q main
  cd "$WT"
  run python3 "$BRIEF" report "done-report: ready | did: x"
  [ "$status" -ne 0 ]  # no upstream and the tip is not contained: nothing points at feature-pr
  git -C "$WT" branch -q -u origin/feature-pr
  run python3 "$BRIEF" report "done-report: ready | did: x"
  [ "$status" -eq 0 ] || { echo "$output"; false; }
}

@test "own worktree: a pushed copy named sib/* is not a delivery; the merge rule holds" {
  remote_setup
  git -C "$WT" push -q -u origin sib/x
  cd "$WT"
  run python3 "$BRIEF" report "done-report: ready | did: x"
  [ "$status" -ne 0 ]
  [[ "$output" == *"agent-promote.sh x --target main --yes"* ]] || false
  [[ "$output" == *"PR 가지로 push"* ]] || false
}

@test "own worktree: a remote branch that lacks part of the work does not let ready through" {
  remote_setup
  git -C "$WT" push -q -u origin sib/x:feature
  echo more > "$WT/g"; git -C "$WT" add g; git -C "$WT" commit -q -m "more, not pushed"
  cd "$WT"
  run python3 "$BRIEF" report "done-report: ready | did: x"
  [ "$status" -ne 0 ]
}

# A session stacked on another sib branch (`sib spawn --base sib/<other>`): its work goes to the default
# branch, and the recorded base may never hold it.
stacked_setup() {
  git -C "$REPO" branch -q sib/other main
  sed -i.bak 's#^base=.*#base=sib/other#' "$XDG_DATA_HOME/sib/state/x.env"
}

@test "own worktree stacked on another sib branch: work on the default branch reports ready" {
  stacked_setup
  git -C "$REPO" merge -q --squash sib/x; git -C "$REPO" commit -q -m "squash x"
  cd "$WT"
  run python3 "$BRIEF" report "done-report: ready | did: x"
  [ "$status" -eq 0 ] || { echo "$output"; false; }
  grep -qF "[agent] [message] [$DESK]" "$STUB/calls"
}

@test "own worktree stacked on another sib branch: work on neither branch is refused and names the default branch" {
  stacked_setup
  cd "$WT"
  run python3 "$BRIEF" report "done-report: ready | did: x"
  [ "$status" -ne 0 ]
  [[ "$output" == *"--target main --yes"* ]] || false
}
