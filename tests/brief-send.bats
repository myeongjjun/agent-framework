#!/usr/bin/env bats
# brief send / brief done: the desk's one path to hand work to an open session.
# One deliverer (pane-deliver, as `sib send` and /pane-msg): an idle pane gets the text typed in, a
# busy pane gets it in its own input queue, an approval screen gets nothing. Never a cmux message,
# to keep one deliverer. cmux 0.65.2 delivers per surface (a probe of two panes in one workspace:
# each got only its own message); an earlier cross-pane read is history. Every outcome says which
# one happened.
# cmux and pane-deliver are stubbed; no live pane is touched.

BRIEF="$BATS_TEST_DIRNAME/../cmux/brief"
A=AAAA-PANEL
B=BBBB-PANEL
DESK=DESK-PANEL

setup() {
  export HOME="$BATS_TEST_TMPDIR/home"
  mkdir -p "$HOME/.claude/projects/p" "$HOME/bin" "$HOME/.cache/cmux"
  export BRIEF_CMUX="$HOME/bin/cmux" BRIEF_DESK_PANEL="$DESK" BRIEF_PATROL_MIN=0 CMUX_PANEL_ID="$DESK"
  export BRIEF_DELIVER="$HOME/bin/pane-deliver" STUB="$HOME/stub"; mkdir -p "$STUB"
  # The stub transcript is written before the send: one look finds it or never will.
  export BRIEF_TRANSCRIPT_WAIT=0
  state idle
  cat > "$BRIEF_CMUX" <<'EOF'
#!/usr/bin/env bash
printf 'cmux' >> "$STUB/calls"; printf ' [%s]' "$@" >> "$STUB/calls"; echo >> "$STUB/calls"
case "$1 $2" in
  "current --json") cat "$STUB/current.json" ;;
  "agent inbox") echo '{"messages":[]}' ;;
  "agent message")
    printf '{"id":"m1","state":"%s","recipient_has_agent":%s}\n' "${STUB_MSG_STATE:-queued}" "${STUB_HAS_AGENT:-true}" ;;
  "list-workspaces --json") echo '{"workspaces":[]}' ;;
  *) : ;;
esac
EOF
  # pane-deliver stub: exit STUB_RC (STUB_QUEUE_RC under --queue), echo what it was asked to type.
  cat > "$BRIEF_DELIVER" <<'EOF'
#!/usr/bin/env bash
printf 'deliver' >> "$STUB/calls"; printf ' [%s]' "$@" >> "$STUB/calls"; echo >> "$STUB/calls"
rc="${STUB_RC:-0}"; [[ " $* " == *" --queue "* ]] && rc="${STUB_QUEUE_RC:-0}"
echo "TYPED: ${*: -1}"
[ -n "${STUB_CLEARED:-}" ] && echo "CLEARED: stub"
[ "$rc" -eq 7 ] && { echo "REFUSED: stub's input box holds text that is not ours: myowndraft" >&2; exit 7; }
[ "$rc" -eq 0 ] && [[ " $* " == *" --queue "* ]] && { echo "QUEUED: stub"; exit 0; }
[ "$rc" -eq 0 ] && echo "DELIVERED: stub" || echo "UNCONFIRMED: stub" >&2
exit "$rc"
EOF
  chmod +x "$BRIEF_CMUX" "$BRIEF_DELIVER"
}

state() {  # $1 the session's cmux state; panel B is open but cmux lists no agent for it
  cat > "$STUB/current.json" <<EOF
{"items":[
 {"label":"Task A","cwd":"$HOME","agents":[{"kind":"claude","state":"$1","session_id":"sid-a","last_activity_at":"2026-11-19T02:10:00Z"}],"projections":[{"panel_id":"$A","workspace_id":"W1"}]},
 {"label":"Old session","cwd":"$HOME","agents":[],"projections":[{"panel_id":"$B","workspace_id":"W2"}]}]}
EOF
}

@test "send: an idle pane gets the text typed in, marked as the desk's" {
  run python3 "$BRIEF" send "$A" "please rebase on main"
  [ "$status" -eq 0 ]
  [[ "$output" == "전달됨: "*"Task A" ]] || false
  grep -qF "deliver [--surface] [$A] [--workspace] [W1] [--ours] [done-request:] [--ours] [desk-message:] [--ours] [close-request:] [--] [desk-message: please rebase on main]" "$STUB/calls"
  ! grep -q "agent.*message" "$STUB/calls"
}

@test "send: a pane cmux lists without an agent is still reachable by panel id" {
  run python3 "$BRIEF" send "$B" "decision: go with option b"
  [ "$status" -eq 0 ]
  [[ "$output" == "전달됨: "*"Old session" ]] || false
  grep -qF "deliver [--surface] [$B] [--workspace] [W2]" "$STUB/calls"
}

@test "send: a working session gets the text in its own pane's input queue, never a cmux message (a misroute)" {
  state working
  run python3 "$BRIEF" send "$A" "also check the tests"
  [ "$status" -eq 0 ]
  [[ "$output" == "대기열: 세션이 일하는 중이라 그 pane 의 입력 대기열에"* ]] || false
  [ "$(grep -c "^deliver" "$STUB/calls")" -eq 1 ]
  grep -qF "deliver [--surface] [$A] [--workspace] [W1]" "$STUB/calls"
  grep -q "^deliver.*\[--queue\]" "$STUB/calls"
  ! grep -q "agent.*message" "$STUB/calls"
}

@test "send: a pane cmux calls idle but whose screen is busy goes to its input queue" {
  export STUB_RC=4
  run python3 "$BRIEF" send "$A" "x"
  [ "$status" -eq 0 ]
  [[ "$output" == "대기열: "* ]] || false
  grep -q "^deliver.*\[--queue\]" "$STUB/calls"
  ! grep -q "agent.*message" "$STUB/calls"
}

@test "send: an approval screen is reported as not delivered and nothing is queued" {
  export STUB_RC=3
  run python3 "$BRIEF" send "$A" "x"
  [ "$status" -eq 1 ]
  [[ "$output" == "전달 못 함: 승인 대기 화면입니다"* ]] || false
  ! grep -q "\[--queue\]" "$STUB/calls" || false
  ! grep -q "agent.*message" "$STUB/calls"
}

@test "send: an unconfirmed submit that reached the transcript counts (narrow panes draw no spinner)" {
  export STUB_RC=5
  # Stamped a minute ahead: under a loaded parallel run, send can start more
  # than a few seconds after this line, and an entry older than its start is not counted.
  now="$(python3 -c 'import time;print(time.strftime("%Y-%m-%dT%H:%M:%S.000Z",time.gmtime(time.time()+60)))')"
  printf '{"type":"queue-operation","operation":"enqueue","timestamp":"%s","content":"desk-message: hello there"}\n' "$now" \
    > "$HOME/.claude/projects/p/sid-a.jsonl"
  run python3 "$BRIEF" send "$A" "hello there"
  [ "$status" -eq 0 ]
  [[ "$output" == "대기열: 세션이 일하는 중이라 Claude 가 입력 대기열에"* ]]
}

@test "send: an unconfirmed submit not in the transcript is not delivered" {
  export STUB_RC=5
  run python3 "$BRIEF" send "$A" "hello there"
  [ "$status" -eq 1 ]
  [[ "$output" == "전달 못 함: UNCONFIRMED"* ]]
}

@test "done: the done-request goes the same way and keeps its own marker" {
  run python3 "$BRIEF" done "$A"
  [ "$status" -eq 0 ]
  [[ "$output" == "완료 검토 요청 보냄: Task A — 전달됨"* ]] || false
  grep -qF "[--] [done-request: " "$STUB/calls"
}

@test "--help after any command prints usage and sends nothing (11-23: brief report --help)" {
  for c in report note send done; do
    run python3 "$BRIEF" "$c" --help
    [ "$status" -eq 0 ]
    [[ "$output" == *"brief report <글|->"* ]] || false
  done
  [ ! -e "$STUB/calls" ] || ! grep -q "message\|^deliver" "$STUB/calls"
  [ ! -e "$HOME/.cache/cmux/brief-reports.jsonl" ]
  [ ! -e "$HOME/.cache/cmux/brief-notes.jsonl" ]
}

@test "send: an unsent desk text left in the box is cleared and the send goes through (box holds text)" {
  STUB_CLEARED=1 run python3 "$BRIEF" send "$A" "please rebase on main"
  [ "$status" -eq 0 ]
  [[ "$output" == "전달됨: "*"보내지 않은 글을 지우고 넣음"* ]]
}

@test "send: the user's own draft in the box is kept and the send reported as not delivered" {
  STUB_RC=7 run python3 "$BRIEF" send "$A" "please rebase on main"
  [ "$status" -eq 1 ]
  [[ "$output" == "전달 못 함: 입력 칸에 사용자가 쓰던 글이 있어 넣지 않았습니다: myowndraft"* ]] || false
  ! grep -q "agent.*message" "$STUB/calls"
}

@test "send: cmux's working is not trusted when the transcript shows the turn ended (11-22: working for 4h after the turn)" {
  state working
  printf '%s\n' '{"type":"user","message":{"content":"go"}}' '{"type":"assistant","message":{"stop_reason":"end_turn"}}' \
    '{"type":"system","subtype":"turn_duration"}' '{"type":"system","subtype":"away_summary"}' > "$HOME/.claude/projects/p/sid-a.jsonl"
  run python3 "$BRIEF" send "$A" "also check the tests"
  [ "$status" -eq 0 ]
  [[ "$output" == "전달됨: "* ]] || false
  ! grep -q "^deliver.*\[--queue\]" "$STUB/calls"
}

@test "send: a transcript whose last turn is still open keeps cmux's working" {
  state working
  printf '%s\n' '{"type":"system","subtype":"turn_duration"}' '{"type":"user","message":{"content":"next"}}' > "$HOME/.claude/projects/p/sid-a.jsonl"
  run python3 "$BRIEF" send "$A" "also check the tests"
  [ "$status" -eq 0 ]
  [[ "$output" == "대기열: "* ]] || false
  grep -q "^deliver.*\[--queue\]" "$STUB/calls"
}

cache_record() {
  printf '{"type":"assistant","timestamp":"%s","message":{"usage":{"cache_read_input_tokens":%s,"cache_creation_input_tokens":1000,"cache_creation":{"%s":1000}}}}\n' \
    "$1" "$2" "${3:-ephemeral_1h_input_tokens}" > "$HOME/.claude/projects/p/sid-a.jsonl"
}

@test "cold Claude context: preview, send and done do not wake the pane or change review state" {
  cache_record 2020-01-01T00:00:00Z 49000
  echo '{"type":"assistant","isApiErrorMessage":true,"message":{"usage":{"input_tokens":1}},"timestamp":"2099-01-01T00:00:00Z"}' >> "$HOME/.claude/projects/p/sid-a.jsonl"
  run python3 "$BRIEF" cache-check
  [ "$status" -eq 0 ] && [[ "$output" == *"보류"*"50,000"* ]]
  run python3 "$BRIEF" send "$A" hello
  [ "$status" -eq 1 ] && [[ "$output" == *"보류"* ]]
  run python3 "$BRIEF" done "$A"
  [ "$status" -eq 1 ] && [[ "$output" == *"보류"* ]]
  ! grep '^deliver' "$STUB/calls" || false
  [ ! -e "$HOME/.cache/cmux/brief-plan.json" ]
}

@test "recache opt-in is per send, small histories and active work still pass" {
  cache_record 2020-01-01T00:00:00Z 75000
  run python3 "$BRIEF" send --allow-recache "$A" hello
  [ "$status" -eq 0 ]
  grep -F '[desk-message: hello]' "$STUB/calls"
  run python3 "$BRIEF" send "$A" hello
  [ "$status" -eq 1 ]
  state working
  run python3 "$BRIEF" send "$A" hello
  [ "$status" -eq 0 ]
  state idle
  cache_record 2020-01-01T00:00:00Z 48999
  run python3 "$BRIEF" send "$A" hello
  [ "$status" -eq 0 ]
}

@test "cache lifetime follows the transcript and compaction discards the older estimate" {
  stamp=$(python3 -c 'import time; print(time.strftime("%Y-%m-%dT%H:%M:%SZ", time.gmtime(time.time()-600)))')
  cache_record "$stamp" 90000
  run python3 "$BRIEF" send "$A" hello
  [ "$status" -eq 0 ]
  cache_record "$stamp" 90000 ephemeral_5m_input_tokens
  run python3 "$BRIEF" send "$A" hello
  [ "$status" -eq 1 ]
  echo '{"type":"system","subtype":"compact_boundary"}' >> "$HOME/.claude/projects/p/sid-a.jsonl"
  run python3 "$BRIEF" send "$A" hello
  [ "$status" -eq 0 ]
}
