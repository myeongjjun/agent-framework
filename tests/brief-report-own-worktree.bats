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
