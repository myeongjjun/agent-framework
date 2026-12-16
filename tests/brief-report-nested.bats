#!/usr/bin/env bats
# brief report from a nested agent: a `claude` that a tool starts inside a pane inherits the pane's
# CMUX_PANEL_ID, reads the same global rules and runs `brief report`. Only the pane's own session may
# report as the pane. The process tree tells them apart: a stub `ps` draws it above this brief.

BRIEF="$BATS_TEST_DIRNAME/../cmux/brief"
A=AAAA-PANEL
DESK=DESK-PANEL
PANE_CLAUDE="/Users/u/.local/bin/claude --session-id 11111111-1111-1111-1111-111111111111"

setup() {
  export HOME="$BATS_TEST_TMPDIR/home"
  export XDG_DATA_HOME="$HOME/.local/share"
  mkdir -p "$HOME/bin" "$HOME/.cache/cmux"
  export BRIEF_CMUX="$HOME/bin/cmux" BRIEF_DESK_PANEL="$DESK" BRIEF_PATROL_MIN=0 CMUX_PANEL_ID="$A"
  export STUB="$HOME/stub"; mkdir -p "$STUB"
  cat > "$STUB/current.json" <<EOF
{"items":[{"label":"Task A","cwd":"$HOME","agents":[{"kind":"claude","state":"idle","session_id":"sid-a"}],"projections":[{"panel_id":"$A","workspace_id":"W1"}]}]}
EOF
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
  # The stub ps draws the tree above brief (its $PPID): the Bash tool's shell, then the agents in
  # $TREE (one command per line, nearest first), then the cmux app.
  cat > "$HOME/bin/ps" <<'EOF'
#!/usr/bin/env bash
pid=$PPID; next=9100
echo "$pid $next python3 brief report"
echo "$next $((next+1)) /bin/zsh -c brief report"; pid=$((next+1)); next=$((next+2))
while IFS= read -r cmd; do
  [ -n "$cmd" ] || continue
  echo "$pid $next $cmd"; pid=$next; next=$((next+1))
done <<< "$TREE"
echo "$pid 1 /Applications/cmux.app/Contents/MacOS/cmux"
EOF
  chmod +x "$HOME/bin/ps"
  export PATH="$HOME/bin:$PATH"
}

ledger() { python3 -c 'import json,sys; print(json.dumps(json.loads(open(sys.argv[1]).readlines()[-1])))' \
  "$HOME/.cache/cmux/brief-ledger.jsonl"; }

@test "nested: the pane's own interactive session reports to the desk" {
  export TREE="$PANE_CLAUDE
-/bin/zsh"
  run python3 "$BRIEF" report "done-report: ready | did: x"
  [ "$status" -eq 0 ]
  [[ "$output" == *"데스크에 보냄"* ]] || false
  grep -qF "[agent] [message] [$DESK]" "$STUB/calls"
}

@test "nested: a claude -p a tool started in the pane does not report as the pane (12-15)" {
  # pane claude → Bash tool shell → a scanner tool → claude -p → Bash tool shell → brief
  export TREE="/Users/u/.local/bin/claude -p --output-format stream-json --session-id 22222222-2222-2222-2222-222222222222
/Users/u/.local/bin/scanner hunt
/bin/zsh -c scanner hunt
$PANE_CLAUDE
-/bin/zsh"
  run python3 "$BRIEF" report "done-report: ready | did: security hunt"
  [ "$status" -eq 0 ]
  [[ "$output" == *"중첩"* ]] || false
  ! grep -q "\[agent\] \[message\]" "$STUB/calls" || false
  [ ! -s "$HOME/.cache/cmux/brief-reports.jsonl" ]
  run ledger
  [[ "$output" == *'"to": "nested"'* ]] || false
  [[ "$output" == *"\"parent_panel\": \"$A\""* ]] || false
  [[ "$output" != *"\"panel\":"* ]] || false
}

@test "nested: an interactive agent under another agent is nested too" {
  export TREE="/Users/u/.local/bin/claude
/bin/zsh -c claude
$PANE_CLAUDE
-/bin/zsh"
  run python3 "$BRIEF" report "done-report: ready"
  [ "$status" -eq 0 ]
  [[ "$output" == *"중첩"* ]] || false
  ! grep -q "\[agent\] \[message\]" "$STUB/calls" || false
}

@test "nested: a headless run is not the pane's session even with no agent above it" {
  export TREE="/Users/u/.local/bin/claude --print hi
-/bin/zsh"
  run python3 "$BRIEF" report "done-report: ready"
  [[ "$output" == *"중첩"* ]] || false
  ! grep -q "\[agent\] \[message\]" "$STUB/calls" || false
}

@test "nested: a wrapper and its same-kind child count as one agent (codex node wrapper)" {
  export TREE="/opt/homebrew/lib/node_modules/@openai/codex/vendor/codex/codex --approve-for-me
node /opt/homebrew/bin/codex --approve-for-me
-/bin/zsh"
  run python3 "$BRIEF" report "done-report: ready"
  [[ "$output" == *"데스크에 보냄"* ]] || false
}

@test "nested: brief run from a plain shell (no agent above) still reports" {
  export TREE="-/bin/zsh"
  run python3 "$BRIEF" report "done-report: ready"
  [[ "$output" == *"데스크에 보냄"* ]] || false
}

@test "nested: a /collab worker in its own pane still reports to its caller" {
  wt="$BATS_TEST_TMPDIR/wt"; git init -q "$wt"
  mkdir -p "$XDG_DATA_HOME/sib/state"
  printf 'slug=w1\nworktree=%s\nworktree_managed=1\nspawner_surface=CALLER-SURF\nsurface=W-SURF\n' "$wt" \
    > "$XDG_DATA_HOME/sib/state/w1.env"
  export TREE="$PANE_CLAUDE
-/bin/zsh"
  cd "$wt"
  run python3 "$BRIEF" report "done-report: ready"
  [ "$status" -eq 0 ]
  [[ "$output" == *"호출 세션(CALLER-SURF)에 보냄"* ]] || false
  grep -qF "[agent] [message] [CALLER-SURF]" "$STUB/calls"
}

@test "nested: the session-report rule leaves nested sessions out" {
  R="$BATS_TEST_DIRNAME/../cmux/session-report.md"
  grep -q "It does not apply to a nested session" "$R"
  grep -q 'claude -p' "$R"
}

# The other verbs that write under the pane's name share one guard (nested_refuse). A nested caller
# writes nothing under the pane and leaves only a to=nested mark (verb, parent_panel) in the ledger.
NESTED_TREE="/Users/u/.local/bin/claude -p --session-id 22222222-2222-2222-2222-222222222222
/bin/zsh -c scanner
$PANE_CLAUDE
-/bin/zsh"
PANE_TREE="$PANE_CLAUDE
-/bin/zsh"

decisions() { cat "$BRIEF_DECISIONS" 2>/dev/null || true; }

ask_setup() {
  export BRIEF_DECISIONS="$BATS_TEST_TMPDIR/decisions.json"
  export TREE="$PANE_TREE"
  run python3 "$BRIEF" ask "keep the old flag?" --option yes --option no --recommendation yes
  [ "$status" -eq 0 ]
  ID=$(python3 -c 'import json,sys; print(json.load(open(sys.argv[1]))["items"][0]["id"])' "$BRIEF_DECISIONS")
}

@test "nested verbs: ask from a nested agent adds no question under the pane" {
  export BRIEF_DECISIONS="$BATS_TEST_TMPDIR/decisions.json"
  export TREE="$NESTED_TREE"
  run python3 "$BRIEF" ask "which branch?" --option a --option b --recommendation a
  [ "$status" -eq 0 ]
  [[ "$output" == *"중첩"* ]] || false
  [[ "$(decisions)" != *"which branch?"* ]] || false
  run ledger
  [[ "$output" == *'"verb": "ask"'* ]] || false
  [[ "$output" == *'"to": "nested"'* ]] || false
  [[ "$output" == *"\"parent_panel\": \"$A\""* ]] || false
}

@test "nested verbs: ask --clear and --clear --panel from a nested agent clear nothing" {
  ask_setup
  export TREE="$NESTED_TREE"
  run python3 "$BRIEF" ask --clear "$ID"
  [[ "$output" == *"중첩"* ]] || false
  run python3 "$BRIEF" ask --clear --panel "$A"
  [[ "$output" == *"중첩"* ]] || false
  [[ "$(decisions)" == *"keep the old flag?"* ]] || false
}

@test "nested verbs: ask --list (read only) still works from a nested agent" {
  ask_setup
  export TREE="$NESTED_TREE"
  run python3 "$BRIEF" ask --list
  [ "$status" -eq 0 ]
  [[ "$output" == *"$ID"* ]] || false
}

@test "nested verbs: the pane's own session still asks and clears" {
  ask_setup
  run python3 "$BRIEF" ask --clear "$ID"
  [ "$status" -eq 0 ]
  [[ "$output" == *"결정 해제 1건"* ]] || false
}

@test "nested verbs: note from a nested agent reaches no desk note" {
  export TREE="$NESTED_TREE"
  run python3 "$BRIEF" note "a bug in foo"
  [ "$status" -eq 0 ]
  [[ "$output" == *"중첩"* ]] || false
  [ ! -s "$HOME/.cache/cmux/brief-notes.jsonl" ]
  run ledger
  [[ "$output" == *'"verb": "note"'* ]] || false
}

@test "nested verbs: the pane's own session still notes" {
  export TREE="$PANE_TREE"
  run python3 "$BRIEF" note "a bug in foo"
  [ "$status" -eq 0 ]
  grep -q "a bug in foo" "$HOME/.cache/cmux/brief-notes.jsonl"
}

@test "nested verbs: decided from a nested agent leaves the area Decision log alone" {
  export BRIEF_AREAS="$BATS_TEST_TMPDIR/orch-areas.md" BRIEF_DECIDED_STATE="$BATS_TEST_TMPDIR/decided.json"
  printf '# areas\n\n## A. tools\n\n### Scope\n- Covers: `%s`\n\n### Decision log\n\n### Lessons\n' "$HOME" > "$BRIEF_AREAS"
  cp "$BRIEF_AREAS" "$BATS_TEST_TMPDIR/before.md"
  export TREE="$NESTED_TREE"
  cd "$HOME"
  run python3 "$BRIEF" decided "drop the flag" --said "drop it"
  [ "$status" -eq 0 ]
  [[ "$output" == *"중첩"* ]] || false
  cmp "$BRIEF_AREAS" "$BATS_TEST_TMPDIR/before.md"
  run ledger
  [[ "$output" == *'"verb": "decided"'* ]] || false
}

@test "nested verbs: shelve from a nested agent writes no card" {
  export BRIEF_SHELF_DIR="$BATS_TEST_TMPDIR/shelf"
  export TREE="$NESTED_TREE"
  run python3 "$BRIEF" shelve --title "idea" --brief "line one"
  [ "$status" -eq 0 ]
  [[ "$output" == *"중첩"* ]] || false
  [ -z "$(ls -A "$BRIEF_SHELF_DIR" 2>/dev/null)" ]
  run ledger
  [[ "$output" == *'"verb": "shelve"'* ]] || false
}

@test "nested verbs: report, ask, note, decided and shelve share one guard" {
  for v in report ask note decided shelve; do
    grep -q "nested_refuse(\"$v\"" "$BRIEF" || { echo "no guard: $v"; false; }
  done
  [ "$(grep -c 'nested_session()' "$BRIEF")" -eq 1 ]
}
