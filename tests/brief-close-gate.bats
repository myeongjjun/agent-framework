#!/usr/bin/env bats
# brief done --verified: the close gate for every session. It judges order, not time.
# A ready report after the user's last order in the pane means the order was carried out: the desk's review alone
# closes it. The gate holds a pane only when the user spoke there after the report, the report after the user's order
# is not ready, or the last answer is a question. When cmux focus is the only hold, the close is announced in the pane
# and done after BRIEF_FOCUS_WAIT seconds or once focus leaves, unless the user writes there. A close the user orders at the desk passes
# with the user's own line from the desk transcript (--desk-order); words from the pane are never quoted as a finish.
# Relayed messages (pane-deliver's log) are not user input.
# Replays the 12-08 cases: five panes whose last input was a work order the ready report completed (held 60 minutes,
# then closed by quoting the order with --user-said), the pane the classifier twice refused to close that way, and a
# relayed note read as the user's last words. Runs cmux/brief against a fake HOME and a fake cmux.

BRIEF="$BATS_TEST_DIRNAME/../cmux/brief"
A=AAAA-PANEL
DESK=DESK-PANEL

setup() {
  export HOME="$BATS_TEST_TMPDIR/home"
  unset XDG_DATA_HOME
  mkdir -p "$HOME/.claude/projects/p" "$HOME/bin" "$HOME/.cache/cmux" "$HOME/work" "$HOME/.local/share/pane-msg"
  export BRIEF_CMUX="$HOME/bin/cmux" BRIEF_DESK_PANEL="$DESK" BRIEF_PATROL_MIN=0 CMUX_PANEL_ID="$A"
  export STUB="$HOME/stub"; mkdir -p "$STUB"
  cat > "$STUB/current.json" <<EOF
{"items":[{"label":"Grant access","cwd":"$HOME/work","agents":[{"kind":"claude","state":"idle","session_id":"sid-a","last_activity_at":"2037-11-19T02:10:00Z"}],"projections":[{"panel_id":"$A","workspace_id":"W1"}]},
 {"label":"orch","cwd":"$HOME","agents":[{"kind":"claude","state":"idle","session_id":"sid-desk","last_activity_at":"2037-11-19T02:00:00Z"}],"projections":[{"panel_id":"$DESK","workspace_id":"W0"}]}]}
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
  "rpc surface.input_state") cat "$STUB/input.json" 2>/dev/null || echo '{"state":"empty"}' ;;
  read-screen*) cat "$STUB/screen.txt" ;;
  *) : ;;
esac
EOF
  chmod +x "$BRIEF_CMUX"
  T="$HOME/.claude/projects/p/sid-a.jsonl"
  D="$HOME/.claude/projects/p/sid-desk.jsonl"
  printf '{"type":"user","timestamp":"2025-11-19T01:00:01Z","message":{"content":"give the user read access to the tags"}}\n' > "$T"
  : > "$D"
}

ago() {  # BSD date -r, then GNU date -d @ (CI). A negative value is in the future (after a report sent now).
  local t=$(( $(date -u +%s) - $1 ))
  date -u -r "$t" +%Y-%m-%dT%H:%M:%SZ 2>/dev/null || date -u -d "@$t" +%Y-%m-%dT%H:%M:%SZ
}

typed() {  # the user types <text> into the pane, <seconds> ago
  printf '{"type":"user","timestamp":"%s","message":{"content":"%s"}}\n' "$(ago "$1")" "$2" >> "$T"
}

picked() {  # the user answers a selection dialog with <pick>, <seconds> ago
  printf '{"type":"assistant","timestamp":"%s","message":{"content":[{"type":"tool_use","name":"AskUserQuestion","id":"q1","input":{"questions":[]}}]}}\n' "$(ago "$(( $1 + 5 ))")" >> "$T"
  printf '{"type":"user","timestamp":"%s","toolUseResult":{"questions":[],"answers":{"Which?":"%s"}},"message":{"content":[{"type":"tool_result","tool_use_id":"q1","content":"answered"}]}}\n' "$(ago "$1")" "$2" >> "$T"
}

answered() {  # the session's reply <seconds> ago, ending its turn
  printf '{"type":"assistant","timestamp":"%s","message":{"content":[{"type":"text","text":"%s"}]}}\n' "$(ago "$1")" "$2" >> "$T"
  printf '{"type":"system","subtype":"turn_duration","timestamp":"%s"}\n' "$(ago "$1")" >> "$T"
}

at_desk() {  # the user types <text> into the desk pane, <seconds> ago
  printf '{"type":"user","timestamp":"%s","message":{"content":"%s"}}\n' "$(ago "$1")" "$2" >> "$D"
}

report() { python3 "$BRIEF" report "done-report: $1
did: the task
running: none
remaining: none" >/dev/null; }

closed() { grep -q close-surface "$STUB/calls" 2>/dev/null; }

@test "12-08 five closes: a ready report after the user's work order closes on the review alone" {
  for order in "적용해봐" "진행해"; do
    rm -f "$STUB/calls" "$HOME/.cache/cmux/brief-ledger.jsonl"
    typed 600 "$order"
    answered 30 "Applied and committed."
    report ready
    run python3 "$BRIEF" done "$A" --verified "commit seen, tree clean"
    [ "$status" -eq 0 ]
    closed
  done
}

@test "12-08 five closes: a selection-dialog pick with a non-ASCII label followed by a ready report closes" {
  picked 300 "push (권장)"
  answered 30 "Pushed: origin/main == main."
  report ready
  run python3 "$BRIEF" done "$A" --verified "ls-remote matches"
  [ "$status" -eq 0 ]
  closed
}

@test "12-08 28: the user asked in the pane after the report; held, then closed by the user's order at the desk" {
  report ready
  typed -5 "내가 결정해?"
  answered -10 "네, 이 결정은 사용자 몫입니다."
  run python3 "$BRIEF" done "$A" --verified "report matches"
  [ "$status" -eq 1 ]
  [[ "$output" == *"마지막 보고 뒤"*"내가 결정해?"*"--desk-order"* ]] || false
  [[ "$output" != *"--user-said"* ]] || false
  ! closed || false
  at_desk 60 "왜 안끝내 저런건 너가 끝내는거 아님?"
  run python3 "$BRIEF" done "$A" --verified "report matches" --desk-order "저런건 너가 끝내는거 아님"
  [ "$status" -eq 0 ]
  closed
  run python3 "$BRIEF" closed --json
  [[ "$output" == *"데스크에서 사용자 지시"*"왜 안끝내 저런건 너가 끝내는거 아님?"* ]] || false
}

@test "12-08 29 (classifier refused twice): a pick then a not-ready report holds; only the user's real desk line closes" {
  picked 3600 "승인 이어받기 구현 (추천)"
  answered 60 "Stopped: the target code was deleted in 26844a8."
  report not-ready
  run python3 "$BRIEF" done "$A" --verified "task void"
  [ "$status" -eq 1 ]
  [[ "$output" == *"뒤의 보고가 not-ready"* ]] || false
  # The old way out, quoting the pane's last words as a finish, is gone.
  run python3 "$BRIEF" done "$A" --verified "task void" --user-said "(선택 창) 승인 이어받기 구현 (추천)"
  [ "$status" -ne 0 ]
  [[ "$output" == *"--user-said"*"--desk-order"* ]] || false
  ! closed || false
  # A desk order the user never typed at the desk does not pass.
  run python3 "$BRIEF" done "$A" --verified "task void" --desk-order "29 닫아"
  [ "$status" -eq 1 ]
  [[ "$output" == *"데스크 대화 기록의 사용자 입력에 없습니다"* ]] || false
  ! closed || false
  at_desk 30 "29 는 언제 정리할거임?"
  run python3 "$BRIEF" done "$A" --verified "task void" --desk-order "29 는 언제 정리할거임?"
  [ "$status" -eq 0 ]
  closed
}

@test "a desk line that was itself a relay (pane-deliver log) is not the user's order" {
  typed 600 "fix it"
  report not-ready
  at_desk 30 "close 7 now"
  printf '{"at":1,"surface":"surface:1","text":"close 7 now"}\n' > "$HOME/.local/share/pane-msg/delivered.jsonl"
  run python3 "$BRIEF" done "$A" --verified "x" --desk-order "close 7 now"
  [ "$status" -eq 1 ]
  ! closed || false
}

@test "12-08 9C9BDAB4: a relayed message after the report is not the user's input and does not hold the pane" {
  typed 600 "#1 승인"
  answered 300 "Applied #1."
  report ready
  R="[jira-tidy-allow-rename] 추가: 제목·본문 수정은 … read ~/.local/share/pane-msg/1208-200233-00011004.md and act on it"
  printf '{"at":1,"surface":"surface:1000011004","text":"%s"}\n' "$R" > "$HOME/.local/share/pane-msg/delivered.jsonl"
  typed -5 "$R"
  answered -10 "Noted the rename rule."
  run python3 "$BRIEF" sessions
  [[ "$output" == *'"input_said": "#1 승인"'* ]] || false
  run python3 "$BRIEF" done "$A" --verified "report matches"
  [ "$status" -eq 0 ]
  closed
}

@test "a finish typed after an earlier report holds until the session reports again, then closes" {
  printf '{"panel":"%s","at":%s,"state":"ready","text":"done-report: ready"}\n' "$A" "$(( $(date +%s) - 7200 ))" \
    >> "$HOME/.cache/cmux/brief-ledger.jsonl"
  typed 300 "작업 완료해 그럼"
  run python3 "$BRIEF" done "$A" --verified "report matches"
  [ "$status" -eq 1 ]
  [[ "$output" == *"작업 완료해 그럼"* ]] || false
  report ready  # the session rule: a finish asked in the pane is reported again
  run python3 "$BRIEF" done "$A" --verified "report matches, user asked to finish"
  [ "$status" -eq 0 ]
  closed
}

@test "an answer that ends in a question holds the pane" {
  typed 600 "커밋해"
  answered 30 "커밋했습니다. 두 커밋은 그대로 둘까요?"
  report ready
  run python3 "$BRIEF" done "$A" --verified "report matches"
  [ "$status" -eq 1 ]
  [[ "$output" == *"질문으로 끝났습니다"*"그대로 둘까요?"* ]] || false
  ! closed || false
}

@test "12-10 focus: the review passed and only focus holds; the pane is told, then closed after the wait" {
  echo "{\"focused\":{\"surface_id\":\"$A\"}}" > "$STUB/identify.json"
  report ready
  BRIEF_FOCUS_WAIT=0 run python3 "$BRIEF" done "$A" --verified "report matches"
  [ "$status" -eq 0 ]
  [[ "$output" == *"닫기 예고"*"포커스"* ]] || false
  grep -q "cmux notify --workspace W1 --surface $A --title 데스크가 이 pane 을 닫습니다" "$STUB/calls"
  grep -q "trigger-flash" "$STUB/calls"
  for _ in $(seq 50); do closed && break; sleep 0.1; done  # the waiter runs detached
  closed
  run python3 "$BRIEF" closed --json
  [[ "$output" == *"포커스 예고 뒤 닫음"* ]] || false
}

@test "12-10 focus: the waiter closes as soon as focus leaves the pane" {
  echo "{\"focused\":{\"surface_id\":\"$A\"}}" > "$STUB/identify.json"
  report ready
  ( sleep 0.5; echo '{"focused":{"surface_id":"SOME-OTHER-PANEL"}}' > "$STUB/identify.json" ) &
  BRIEF_FOCUS_WAIT=30 BRIEF_FOCUS_TICK=0.2 run python3 "$BRIEF" close-wait "$A" --verified "report matches" --since "$(date +%s)"
  [ "$status" -eq 0 ]
  [[ "$output" == *"세션 닫음"* ]] || false
  closed
}

@test "12-10 focus: text the user is writing in the pane stops the close and is not lost" {
  echo "{\"focused\":{\"surface_id\":\"$A\"}}" > "$STUB/identify.json"
  report ready
  echo '{"state":"draft"}' > "$STUB/input.json"
  printf '  ❯ 잠깐 하나만 더\n  ─────\n' > "$STUB/screen.txt"
  BRIEF_FOCUS_WAIT=0 run python3 "$BRIEF" close-wait "$A" --verified "report matches" --since "$(date +%s)"
  [[ "$output" == *"닫지 않음"*"입력 칸"* ]] || false
  ! closed || false
  grep -q "cmux notify .*--title 닫기 취소" "$STUB/calls"
}

@test "12-10 focus: the user speaks in the pane after the notice; the waiter keeps it open" {
  echo "{\"focused\":{\"surface_id\":\"$A\"}}" > "$STUB/identify.json"
  report ready
  typed -5 "아직 닫지 마"
  BRIEF_FOCUS_WAIT=0 run python3 "$BRIEF" close-wait "$A" --verified "report matches" --since "$(date +%s)"
  [[ "$output" == *"닫지 않음"*"아직 닫지 마"* ]] || false
  ! closed || false
}

@test "focus with another hold still refuses; the user's order at the desk closes it" {
  echo "{\"focused\":{\"surface_id\":\"$A\"}}" > "$STUB/identify.json"
  report ready
  typed -5 "내가 결정해?"
  run python3 "$BRIEF" done "$A" --verified "report matches"
  [ "$status" -eq 1 ]
  ! grep -q "cmux notify" "$STUB/calls" || false
  at_desk 10 "N번 닫아"
  run python3 "$BRIEF" done "$A" --verified "report matches" --desk-order "N번 닫아"
  [ "$status" -eq 0 ]
  closed
}

@test "a root session whose user picked a direction and got a ready report closes once its card is on the shelf" {
  python3 "$BRIEF" shelve --title "Redesign talk" --ask "build now or later?" --brief "Redesign the tool.
Read the proposal first." >/dev/null
  picked 120 "B"
  answered 60 "Direction B is recorded in the proposal."
  python3 "$BRIEF" report "done-report: ready
kind: root
did: proposal written, direction B picked
running: none" >/dev/null
  run python3 "$BRIEF" done "$A" --verified "card ok, running none"
  [ "$status" -eq 0 ]
  closed
}

@test "facts: input_said carries the user's last words and a selection-dialog pick" {
  typed 100 "also add the remaining tags"
  run python3 "$BRIEF" sessions
  [[ "$output" == *'"input_said": "also add the remaining tags"'* ]] || false
  picked 50 "B"
  run python3 "$BRIEF" sessions
  [[ "$output" == *'"input_said": "(선택 창) B"'* ]] || false
}

@test "12-09: a compaction summary is not the user's input; the earlier real order stays the last input and the close passes" {
  typed 900 "이 PR 리뷰해줘"
  answered 600 "Reviewed."
  report ready
  S="This session is being continued from a previous conversation that ran out of context. Summary: the review."
  printf '{"type":"user","timestamp":"%s","isCompactSummary":true,"message":{"content":"%s"}}\n' "$(ago -5)" "$S" >> "$T"
  printf '{"type":"user","timestamp":"%s","message":{"content":[{"type":"text","text":"%s"}]}}\n' "$(ago -6)" "$S" >> "$T"
  answered -10 "Review posted."
  run python3 "$BRIEF" sessions
  [[ "$output" == *'"input_said": "이 PR 리뷰해줘"'* ]] || false
  [[ "$output" != *"being continued"* ]] || false
  run python3 "$BRIEF" done "$A" --verified "report matches"
  [ "$status" -eq 0 ]
  [[ "$output" != *"being continued"* ]] || false
  closed
}

@test "a desk-placed session the user never touched still closes on its ready report (no waiting)" {
  : > "$T"
  report ready
  run python3 "$BRIEF" done "$A" --verified "report matches"
  [ "$status" -eq 0 ]
  closed
}

@test "rule: a session reports again when the user asks to finish, also after an earlier report" {
  R="$BATS_TEST_DIRNAME/../cmux/session-report.md"
  ! grep -qi "report once" "$R" || false
  grep -q "desk decides whether the pane closes" "$R"
  grep -q 'also when it already reported' "$R"
  ! grep -qi "report once" "$BATS_TEST_DIRNAME/../bin/sib" || false
  grep -q "desk decides whether to close" "$BATS_TEST_DIRNAME/../bin/sib"
  ! grep -q -- "--user-said" "$BATS_TEST_DIRNAME/../agents/orch.md" || false
}

compact_failed() {  # the user runs /compact in the pane <seconds> ago and it fails: no turn_duration follows
  printf '{"type":"user","isMeta":true,"timestamp":"%s","message":{"content":"<local-command-caveat>The command below was run directly in Claude Code.</local-command-caveat>"}}\n' "$(ago "$1")" >> "$T"
  printf '{"type":"user","timestamp":"%s","message":{"content":"<command-name>/compact</command-name>\\n<command-message>compact</command-message>"}}\n' "$(ago "$1")" >> "$T"
  [ "${2:-}" = running ] && return
  printf '{"type":"system","subtype":"local_command","timestamp":"%s","content":"<local-command-stderr>Error during compaction: API Error (ENOTFOUND)</local-command-stderr>","commandRun":{"command":"compact"},"commandOutcome":{"kind":"failed"}}\n' "$(ago "$1")" >> "$T"
}

cmux_working() { sed -i.bak 's/"state":"idle","session_id":"sid-a"/"state":"working","session_id":"sid-a"/' "$STUB/current.json"; }

@test "12-15 BCE56960: a failed /compact after the ready report leaves cmux working; the idle pane still closes" {
  typed 600 "진행해"
  answered 300 "Committed."
  report ready
  compact_failed 60
  cmux_working
  run python3 "$BRIEF" sessions --json
  [[ "$output" == *'"state": "idle"'* ]] || false
  CMUX_PANEL_ID="$DESK" run python3 "$BRIEF" done "$A" --verified "commit seen"
  [ "$status" -eq 0 ]
  closed
}

@test "12-15 BCE56960: a /compact still running keeps cmux's working and the close is refused" {
  typed 600 "진행해"
  answered 300 "Committed."
  report ready
  compact_failed 60 running
  cmux_working
  CMUX_PANEL_ID="$DESK" run python3 "$BRIEF" done "$A" --verified "commit seen"
  [[ "$output" == *"working 상태"* ]] || false
  ! closed
}

@test "12-15 BCE56960: a new prompt after a failed /compact is real work and the close is refused" {
  typed 600 "진행해"
  answered 300 "Committed."
  report ready
  compact_failed 60
  typed 30 "<command-name>/review</command-name>"
  printf '{"type":"assistant","timestamp":"%s","message":{"content":[{"type":"text","text":"Reviewing"}]}}\n' "$(ago 20)" >> "$T"
  cmux_working
  CMUX_PANEL_ID="$DESK" run python3 "$BRIEF" done "$A" --verified "commit seen"
  [[ "$output" == *"working 상태"* ]] || false
  ! closed
}

# 12-18: a pane closed by `brief done` left its sib own worktree (worktree_managed=2) behind; only `sib kill` removed it.
own_worktree_sib() {  # a sib state file for an own-worktree sibling, and a `sib` stub that logs its call and env
  mkdir -p "$HOME/.local/share/sib/state"
  printf 'slug=w2\nsurface=surface:7\nworktree_managed=%s\nworktree_root=%s\n' "$1" "$HOME/repo/.sib/worktrees/w2" \
    > "$HOME/.local/share/sib/state/w2.env"
  export BRIEF_SIB="$HOME/bin/sib"
  cat > "$BRIEF_SIB" <<'SH'
#!/usr/bin/env bash
echo "sib $* XDG=$XDG_DATA_HOME EXTRA=$SIB_EXTRA_PATH" >> "$STUB/sib-calls"
echo "kept w2 $HOME/repo/.sib/worktrees/w2"
SH
  chmod +x "$BRIEF_SIB"
}

@test "12-18 own worktree: brief done runs sib prune after the close and names a dirty worktree it keeps" {
  own_worktree_sib 2
  report ready
  run python3 "$BRIEF" done "$A" --verified "commit seen, tree clean"
  [ "$status" -eq 0 ]
  closed
  grep -qx "sib prune XDG=$HOME/.local/share EXTRA=$HOME/bin" "$STUB/sib-calls"
  [[ "$output" == *"sib: kept w2 $HOME/repo/.sib/worktrees/w2"* ]] || false
}

@test "12-18 own worktree: with no own-worktree sib, brief done does not call sib" {
  own_worktree_sib 0
  report ready
  run python3 "$BRIEF" done "$A" --verified "commit seen, tree clean"
  [ "$status" -eq 0 ]
  closed
  [ ! -e "$STUB/sib-calls" ]
}
