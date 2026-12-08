#!/usr/bin/env bats
# brief done --verified: the close gate for every session. The desk must not guess from input and report times
# whether the user is done with a pane. The tool decides from facts: the user's last action in the pane (typed
# input or a selection-dialog answer, with its words) and whether the pane has cmux focus. A user's finish in the
# pane is an ordinary report; the desk judges the user's words and cites them, and the tool checks the quote.
# Replays three closes that went wrong: a reply to the user's own request closed before it was read, a root session
# closed two minutes after the user picked a direction in a selection dialog, and a reopened pane where the user's
# finish never reached the desk. Runs cmux/brief against a fake HOME and a fake cmux.

BRIEF="$BATS_TEST_DIRNAME/../cmux/brief"
A=AAAA-PANEL
OLD=OLD0-PANEL
DESK=DESK-PANEL

setup() {
  export HOME="$BATS_TEST_TMPDIR/home"
  mkdir -p "$HOME/.claude/projects/p" "$HOME/bin" "$HOME/.cache/cmux" "$HOME/work"
  export BRIEF_CMUX="$HOME/bin/cmux" BRIEF_DESK_PANEL="$DESK" BRIEF_PATROL_MIN=0 CMUX_PANEL_ID="$A"
  export STUB="$HOME/stub"; mkdir -p "$STUB"
  cat > "$STUB/current.json" <<EOF
{"items":[{"label":"Grant access","cwd":"$HOME/work","agents":[{"kind":"claude","state":"idle","session_id":"sid-a","last_activity_at":"2037-11-19T02:10:00Z"}],"projections":[{"panel_id":"$A","workspace_id":"W1"}]}]}
EOF
  echo '{"messages":[]}' > "$STUB/inbox.json"
  echo '{"focused":{"surface_id":"SOME-OTHER-PANEL"}}' > "$STUB/identify.json"
  printf '  ❯ \n  ─────\n' > "$STUB/screen.txt"
  cat > "$BRIEF_CMUX" <<'EOF'
#!/usr/bin/env bash
echo "cmux $*" >> "$STUB/calls"
case "$1 $2" in
  "current --json") cat "$STUB/current.json" ;;
  "identify --no-caller") cat "$STUB/identify.json" ;;
  "agent inbox") cat "$STUB/inbox.json" ;;
  "agent message") echo '{"id":"m1","state":"queued"}' ;;
  "list-workspaces --json") echo '{"workspaces":[]}' ;;
  "rpc workspace.list") echo '{"workspaces":[]}' ;;
  "rpc surface.list") echo '{"surfaces":[{"id":"x"},{"id":"y"}]}' ;;
  "rpc surface.input_state") echo '{"state":"empty"}' ;;
  read-screen*) cat "$STUB/screen.txt" ;;
  *) : ;;
esac
EOF
  chmod +x "$BRIEF_CMUX"
  T="$HOME/.claude/projects/p/sid-a.jsonl"
  printf '{"type":"user","timestamp":"2025-11-19T01:00:01Z","message":{"content":"give the user read access to the tags"}}\n' > "$T"
}

ago() {  # BSD date -r, then GNU date -d @ (CI)
  local t=$(( $(date -u +%s) - $1 ))
  date -u -r "$t" +%Y-%m-%dT%H:%M:%SZ 2>/dev/null || date -u -d "@$t" +%Y-%m-%dT%H:%M:%SZ
}

typed() {  # the user types <text> into the pane, <seconds> ago
  printf '{"type":"user","timestamp":"%s","message":{"content":"%s"}}\n' "$(ago "$1")" "$2" >> "$T"
}

answered() {  # the session's reply <seconds> ago, ending its turn
  printf '{"type":"assistant","timestamp":"%s","message":{"content":[{"type":"text","text":"%s"}]}}\n' "$(ago "$1")" "$2" >> "$T"
  printf '{"type":"system","subtype":"turn_duration","timestamp":"%s"}\n' "$(ago "$1")" >> "$T"
}

closed() { grep -q close-surface "$STUB/calls" 2>/dev/null; }

@test "case 1: a ready report that answers the user's own request a minute ago does not close; an hour later it does" {
  typed 40 "also add the remaining tags"
  answered 5 "Added. All tags now list the user."
  python3 "$BRIEF" report "done-report: ready
did: added the user to all tags
running: none
remaining: none" >/dev/null
  run python3 "$BRIEF" done "$A" --verified "report matches"
  [ "$status" -eq 1 ]
  [[ "$output" == *"닫지 않음"*"also add the remaining tags"*"held_open"* ]] || false
  ! closed || false
  # The user reads the result and leaves the pane alone: after HELD_MIN quiet minutes the held_open row closes it.
  printf '{"type":"user","timestamp":"2025-11-19T01:00:01Z","message":{"content":"give the user read access to the tags"}}\n' > "$T"
  typed 3700 "also add the remaining tags"
  answered 3660 "Added. All tags now list the user."
  run python3 "$BRIEF" done "$A" --verified "report matches, quiet for an hour"
  [ "$status" -eq 0 ]
  closed
}

@test "case 2: a root session whose user picked a direction in a selection dialog two minutes ago does not close" {
  python3 "$BRIEF" shelve --title "Redesign talk" --ask "build now or later?" --brief "Redesign the tool.
Read the proposal first." >/dev/null
  printf '{"type":"assistant","timestamp":"%s","message":{"content":[{"type":"tool_use","name":"AskUserQuestion","id":"q1","input":{"questions":[]}}]}}\n' "$(ago 300)" >> "$T"
  printf '{"type":"user","timestamp":"%s","toolUseResult":{"questions":[],"answers":{"Which direction?":"B"}},"message":{"content":[{"type":"tool_result","tool_use_id":"q1","content":"Your questions have been answered"}]}}\n' "$(ago 120)" >> "$T"
  answered 60 "Direction B is recorded in the proposal."
  python3 "$BRIEF" report "done-report: ready
kind: root
did: proposal written, direction B picked
running: none" >/dev/null
  run python3 "$BRIEF" done "$A" --verified "card ok, running none"
  [ "$status" -eq 1 ]
  [[ "$output" == *"닫지 않음"*"(선택 창) B"* ]] || false
  ! closed || false
}

@test "case 3: in a reopened pane the user's finish reaches the desk as an ordinary report; the desk judges the words and closes" {
  # The first pane reported ready and was closed too early; the reopened pane has a new panel id.
  CMUX_PANEL_ID="$OLD" python3 "$BRIEF" report "done-report: ready
did: added the user to all tags" >/dev/null
  typed 5400 "is it all added now?"
  answered 5390 "Yes, all tags list the user."
  typed 30 "finish the work then"
  # The session reports again (the same report, no marker) because the user asked to finish.
  python3 "$BRIEF" report "done-report: ready
did: added the user to all tags
running: none
remaining: none" >/dev/null
  answered 25 "All done; the desk will check and close this pane."
  # A plain close still sees a user in a conversation, and quotes the words for the desk to judge.
  run python3 "$BRIEF" done "$A" --verified "report matches"
  [ "$status" -eq 1 ]
  [[ "$output" == *"finish the work then"*"--user-said"* ]] || false
  ! closed || false
  # The desk judged the words as a finish and the review passed: it cites them, the tool matches them, the pane closes.
  run python3 "$BRIEF" done "$A" --verified "review passed, user asked to finish" --user-said "finish the work then"
  [ "$status" -eq 0 ]
  closed
}

@test "case 1 again: words the user never typed do not close the pane" {
  typed 40 "also add the remaining tags"
  answered 5 "Added."
  python3 "$BRIEF" report "done-report: ready
running: none" >/dev/null
  run python3 "$BRIEF" done "$A" --verified "user said finish" --user-said "let's finish"
  [ "$status" -eq 1 ]
  [[ "$output" == *"다릅니다"*"also add the remaining tags"* ]] || false
  ! closed || false
}

@test "focus: a pane the user is looking at does not close until the desk cites the user's finish" {
  echo "{\"focused\":{\"surface_id\":\"$A\"}}" > "$STUB/identify.json"
  python3 "$BRIEF" report "done-report: ready
running: none" >/dev/null
  run python3 "$BRIEF" done "$A" --verified "report matches"
  [ "$status" -eq 1 ]
  [[ "$output" == *"보고 있습니다"*"포커스"* ]] || false
  typed 20 "close it"
  run python3 "$BRIEF" done "$A" --verified "user asked to close" --user-said "close it"
  [ "$status" -eq 0 ]
  closed
}

@test "facts: input_said carries the user's last words and a selection-dialog pick" {
  typed 100 "also add the remaining tags"
  run python3 "$BRIEF" sessions
  [[ "$output" == *'"input_said": "also add the remaining tags"'* ]] || false
  printf '{"type":"user","timestamp":"%s","toolUseResult":{"questions":[],"answers":{"Which direction?":"B"}},"message":{"content":[{"type":"tool_result","tool_use_id":"q1","content":"answered"}]}}\n' "$(ago 50)" >> "$T"
  run python3 "$BRIEF" sessions
  [[ "$output" == *'"input_said": "(선택 창) B"'* ]] || false
}

@test "a desk-placed session the user never touched still closes on its ready report (no waiting)" {
  python3 "$BRIEF" report "done-report: ready
running: none" >/dev/null
  run python3 "$BRIEF" done "$A" --verified "report matches"
  [ "$status" -eq 0 ]
  closed
}

@test "rule: a session reports again when the user asks to finish, with a finish line, also after an earlier report" {
  R="$BATS_TEST_DIRNAME/../cmux/session-report.md"
  ! grep -qi "report once" "$R" || false
  grep -q "desk decides whether the pane closes" "$R"
  grep -q 'also when it already reported' "$R"
  ! grep -qi "report once" "$BATS_TEST_DIRNAME/../bin/sib" || false
  grep -q "desk decides whether to close" "$BATS_TEST_DIRNAME/../bin/sib"
}
