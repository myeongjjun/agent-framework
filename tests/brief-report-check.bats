#!/usr/bin/env bats
# brief report runs the command that the spawner gave with `sib spawn --check` when a session reports
# ready, and adds the result to the report. A failure never blocks the report.

BRIEF="$BATS_TEST_DIRNAME/../cmux/brief"
DESK=DESK-PANEL

setup() {
  export HOME="$BATS_TEST_TMPDIR/home"
  export XDG_DATA_HOME="$HOME/.local/share"
  STATE="$XDG_DATA_HOME/sib/state"; WORK="$HOME/work"
  mkdir -p "$HOME/bin" "$HOME/.cache/cmux" "$STATE" "$WORK"
  export BRIEF_CMUX="$HOME/bin/cmux" BRIEF_DESK_PANEL="$DESK" BRIEF_PATROL_MIN=0 CMUX_PANEL_ID=AAAA-PANEL
  export STUB="$HOME/stub"; mkdir -p "$STUB"
  echo '{"caller":{"surface_ref":"surface:1"}}' > "$STUB/identify.json"
  cat > "$BRIEF_CMUX" <<'EOF'
#!/usr/bin/env bash
printf 'cmux' >> "$STUB/calls"; printf ' [%s]' "$@" >> "$STUB/calls"; echo >> "$STUB/calls"
case "$1 $2" in
  "identify --json") cat "$STUB/identify.json" ;;
  "current --json") echo '{"items":[]}' ;;
  "agent inbox") echo '{"messages":[]}' ;;
  "agent message") echo '{"id":"m1","state":"queued"}' ;;
  "list-workspaces --json") echo '{"workspaces":[]}' ;;
esac
EOF
  # The pane's own interactive session runs brief (not a nested agent).
  cat > "$HOME/bin/ps" <<'EOF'
#!/usr/bin/env bash
echo "$PPID 9100 /bin/zsh -c brief report"
echo "9100 9101 /Users/u/.local/bin/claude --session-id 1"
echo "9101 1 /Applications/cmux.app/Contents/MacOS/cmux"
EOF
  # Stands in for sandbox-exec (macOS only): -p <profile> <command...>
  printf '#!/usr/bin/env bash\nshift 2\nexec "$@"\n' > "$HOME/bin/box"
  chmod +x "$HOME/bin/"*
  export PATH="$HOME/bin:$PATH" BRIEF_SANDBOX_EXEC="$HOME/bin/box"
  LOG="$HOME/.local/share/cmux/brief-checks.jsonl"
  cd "$WORK"
}

state() { # slug surface check
  printf 'slug=%s\nsurface=%s\nworktree=%s\nworkdir=%s\nworktree_managed=0\ncheck=%s\n' \
    "$1" "$2" "$WORK" "$WORK" "$3" > "$STATE/$1.env"
}
sent() { grep -F "[agent] [message] [$DESK]" -A3 "$STUB/calls"; }

@test "check: a passing command is added to the ready report and logged" {
  state x surface:1 'echo a=b && echo "12 passed"'
  run python3 "$BRIEF" report "done-report: ready
did: x"
  [ "$status" -eq 0 ] || { echo "$output"; false; }
  sent | grep -F "check (run by brief, not the session's claim): pass (exit 0" | grep -qF "12 passed"
  grep -F '"result": "pass"' "$LOG" | grep -qF '"slug": "x"'
}

@test "check: a failing command is reported and the report still goes" {
  state x surface:1 'echo broken; exit 3'
  run python3 "$BRIEF" report "done-report: ready | did: x"
  [ "$status" -eq 0 ] || { echo "$output"; false; }
  [[ "$output" == *"통과하지 못했습니다"* ]] || false
  sent | grep -qF "fail (exit 3"
}

@test "check: a command over the time limit is stopped, with its children" {
  state x surface:1 'sleep 30 & sleep 30'
  BRIEF_CHECK_TIMEOUT=0.5 run python3 "$BRIEF" report "done-report: ready | did: x"
  [ "$status" -eq 0 ] || { echo "$output"; false; }
  sent | grep -qF "claim): timeout"
  [ "$SECONDS" -lt 25 ]
}

@test "check: not-ready runs nothing" {
  state x surface:1 "touch $HOME/ran"
  run python3 "$BRIEF" report "done-report: not-ready | did: x"
  [ "$status" -eq 0 ]
  [ ! -e "$HOME/ran" ]
}

@test "check: another session's command never runs, also in the same folder" {
  state x surface:1 ""
  state y surface:2 "touch $HOME/ran"
  run python3 "$BRIEF" report "done-report: ready | did: x"
  [ "$status" -eq 0 ]
  [ ! -e "$HOME/ran" ]
  ! sent | grep -qF "run by brief"
}

@test "check: with refs changed after a cmux restart, the start folder finds it only when one matches" {
  state x surface:8 'echo found'
  run python3 "$BRIEF" report "done-report: ready | did: x"
  [[ "$output" == *"→ found"* ]] || { echo "$output"; false; }
  state y surface:9 'echo other'
  run python3 "$BRIEF" report "done-report: ready | did: x"
  [[ "$output" != *"run by brief"* ]] || false
}

@test "check: without a sandbox the command does not run" {
  state x surface:1 "touch $HOME/ran"
  BRIEF_SANDBOX_EXEC=/nonexistent run python3 "$BRIEF" report "done-report: ready | did: x"
  [ "$status" -eq 0 ]
  [ ! -e "$HOME/ran" ]
  sent | grep -qF "claim): not-run"
}

@test "check: the real sandbox refuses writes outside temp folders and the network" {
  /usr/bin/sandbox-exec -p '(version 1)(allow default)' /usr/bin/true 2>/dev/null || skip "no usable sandbox-exec"
  export BRIEF_SANDBOX_EXEC=/usr/bin/sandbox-exec
  state x surface:1 '! touch /Users/Shared/brief-check-test && ! curl -s -m 5 http://1.1.1.1 && t=$(mktemp) && rm "$t" && echo held'
  run python3 "$BRIEF" report "done-report: ready | did: x"
  [[ "$output" == *"pass (exit 0"*"→ held"* ]] || { echo "$output"; false; }
  [ ! -e /Users/Shared/brief-check-test ]
}
