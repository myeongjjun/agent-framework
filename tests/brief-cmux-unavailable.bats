#!/usr/bin/env bats
# brief: when `cmux current --json` gives empty output or hangs, commands that read sessions do not die
# with a traceback. They retry with a short timeout, then exit 4 with one line, and a failed
# `patrol --read` leaves the patrol lines for the next read.

BRIEF="$BATS_TEST_DIRNAME/../cmux/brief"
A=AAAA-PANEL
B=BBBB-PANEL
DESK=DESK-PANEL

setup() {
  export HOME="$BATS_TEST_TMPDIR/home"
  mkdir -p "$HOME/bin" "$HOME/.cache/cmux"
  # No BRIEF_DESK_PANEL: `patrol --read` goes through second_desk() → desk_candidates() → sessions(),
  # the path that once died here.
  unset BRIEF_DESK_PANEL
  # A generous per-call timeout: under a loaded parallel run the bash stub alone can take over a
  # second, and a 1-second limit turned an empty answer into a timeout. Only the hang test lowers it.
  export BRIEF_CMUX="$HOME/bin/cmux" BRIEF_PATROL_MIN=0 CMUX_PANEL_ID="$DESK" BRIEF_CMUX_TIMEOUT=20
  export STUB="$HOME/stub"; mkdir -p "$STUB"
  session "$A" > "$STUB/current.json"
  echo '{"messages":[]}' > "$STUB/inbox.json"
  cat > "$BRIEF_CMUX" <<'EOF'
#!/usr/bin/env bash
case "$1 $2" in
  "current --json")
    echo x >> "$STUB/current-calls"
    n=$(wc -l < "$STUB/current-calls" | tr -d ' ')
    case "${STUB_MODE:-}" in
      empty) exit 0 ;;
      hang) exec sleep 30 ;;
      flaky) [ "$n" -le "${STUB_BAD:-1}" ] && exit 0 ;;
    esac
    cat "$STUB/current.json" ;;
  "agent inbox") cat "$STUB/inbox.json" ;;
  *) : ;;
esac
EOF
  chmod +x "$BRIEF_CMUX"
}

session() {  # one or more panel ids → a cmux current --json document
  python3 - "$@" <<'PY'
import json, sys
print(json.dumps({"items": [{"label": "Task " + p[0], "cwd": "/tmp", "agents": [{"kind": "claude", "state": "idle",
    "session_id": "sid-" + p, "last_activity_at": "2026-11-19T02:10:00Z"}],
    "projections": [{"panel_id": p, "workspace_id": "W1"}]} for p in sys.argv[1:]]}))
PY
}

pending() {  # a patrol line is waiting: snapshot, then a new session appears
  python3 "$BRIEF" patrol --read >/dev/null
  session "$A" "$B" > "$STUB/current.json"
  python3 "$BRIEF" patrol
  rm -f "$STUB/current-calls"
  grep -q "$B:new" "$HOME/.cache/cmux/brief-patrol.json"
}

@test "patrol --read: empty cmux output → retried, one-line reason, exit 4, patrol lines kept" {
  pending
  STUB_MODE=empty run python3 "$BRIEF" patrol --read
  [ "$status" -eq 4 ]
  [[ "$output" == "brief: cmux current 를 3번 읽지 못함(빈 출력)"* ]] || false
  [[ "$output" != *Traceback* ]] || false
  [ "$(wc -l < "$STUB/current-calls" | tr -d ' ')" = "3" ]
  grep -q "$B:new" "$HOME/.cache/cmux/brief-patrol.json"
  run python3 "$BRIEF" patrol --read      # cmux is back: the kept line is delivered
  [ "$status" -eq 0 ]
  [[ "$output" == *'"ev":"new"'*"$B"* ]]
}

@test "patrol --read: cmux hangs → each call stops at the timeout, exit 4, patrol lines kept" {
  pending
  start=$(date +%s)
  STUB_MODE=hang BRIEF_CMUX_TIMEOUT=1 run python3 "$BRIEF" patrol --read
  [ "$status" -eq 4 ]
  [ $(( $(date +%s) - start )) -lt 25 ]   # 3 untimed calls would take 90 s (the stub sleeps 30)
  [[ "$output" == *"exit 124"*"응답 없음"* ]] || false
  [[ "$output" != *Traceback* ]] || false
  grep -q "$B:new" "$HOME/.cache/cmux/brief-patrol.json"
  run python3 "$BRIEF" patrol --read
  [[ "$output" == *'"ev":"new"'*"$B"* ]]
}

@test "patrol --read: one empty answer is retried and the read succeeds" {
  pending
  STUB_MODE=flaky STUB_BAD=2 run python3 "$BRIEF" patrol --read
  [ "$status" -eq 0 ]
  [[ "$output" == *'"ev":"new"'*"$B"* ]] || false
  [ ! -s "$HOME/.cache/cmux/brief-patrol.json" ] || ! grep -q "$B:new" "$HOME/.cache/cmux/brief-patrol.json"
}

@test "sessions: other commands that read sessions fail the same way, not with a traceback" {
  STUB_MODE=empty run python3 "$BRIEF" sessions
  [ "$status" -eq 4 ]
  [[ "$output" == "brief: cmux current"* ]] || false
  [[ "$output" != *Traceback* ]]
}
