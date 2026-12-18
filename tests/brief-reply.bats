#!/usr/bin/env bats
# brief reply / done --answer: the answer debt of a request from outside (a mail) whose sender waits for an answer.
# The work and the answer are apart: the session does the work and reports to the desk; the desk answers only after
# its review of that work (`done --verified --answer`). The record runs owe (the arrival hook) -> bind (send, or
# `reply bind`) -> the session's close. brief does not know the mail tool: owe carries the command that answers.
# Runs cmux/brief against a fake HOME, a fake cmux, a fake pane-deliver and a fake answer command.

BRIEF="$BATS_TEST_DIRNAME/../cmux/brief"
A=AAAA-PANEL
DESK=DESK-PANEL
REF=mail-0001

setup() {
  export HOME="$BATS_TEST_TMPDIR/home"
  unset XDG_DATA_HOME
  mkdir -p "$HOME/.claude/projects/p" "$HOME/bin" "$HOME/.cache/cmux" "$HOME/work" "$HOME/.local/share/pane-msg"
  export BRIEF_CMUX="$HOME/bin/cmux" BRIEF_DESK_PANEL="$DESK" BRIEF_PATROL_MIN=0 CMUX_PANEL_ID="$A"
  export BRIEF_DELIVER="$HOME/bin/pane-deliver" BRIEF_TRANSCRIPT_WAIT=0
  export STUB="$HOME/stub"; mkdir -p "$STUB"
  cat > "$STUB/current.json" <<EOF
{"items":[{"label":"Review PR","cwd":"$HOME/work","agents":[{"kind":"claude","state":"idle","session_id":"sid-a","last_activity_at":"2037-11-19T02:10:00Z"}],"projections":[{"panel_id":"$A","workspace_id":"W1"}]},
 {"label":"orch","cwd":"$HOME","agents":[{"kind":"claude","state":"idle","session_id":"sid-desk","last_activity_at":"2037-11-19T02:00:00Z"}],"projections":[{"panel_id":"$DESK","workspace_id":"W0"}]}]}
EOF
  echo '{"focused":{"surface_id":"SOME-OTHER-PANEL"}}' > "$STUB/identify.json"
  printf '  ❯ \n  ─────\n' > "$STUB/screen.txt"
  cat > "$BRIEF_CMUX" <<'EOF'
#!/usr/bin/env bash
echo "cmux $*" >> "$STUB/calls"
case "$1 $2" in
  "current --json") cat "$STUB/current.json" ;;
  "identify --no-caller") cat "$STUB/identify.json" ;;
  "agent inbox") echo '{"messages":[]}' ;;
  "agent message") echo '{"id":"m1","state":"queued"}' ;;
  "list-workspaces --json") echo '{"workspaces":[]}' ;;
  "rpc workspace.list") echo '{"workspaces":[]}' ;;
  "rpc surface.list") echo '{"surfaces":[{"id":"x"},{"id":"y"}]}' ;;
  "rpc surface.input_state") echo '{"state":"empty"}' ;;
  read-screen*) cat "$STUB/screen.txt" ;;
  *) : ;;
esac
EOF
  cat > "$BRIEF_DELIVER" <<'EOF'
#!/usr/bin/env bash
echo "TYPED: ${*: -1}"; echo "DELIVERED: stub"
EOF
  # The answer command a hook would give: records each answer; fails when $STUB/fail exists.
  cat > "$HOME/bin/answer" <<'EOF'
#!/usr/bin/env bash
[ -e "$STUB/fail" ] && { echo "hub down" >&2; exit 3; }
printf '%s|' "$@" >> "$STUB/answers"; echo >> "$STUB/answers"
EOF
  chmod +x "$BRIEF_CMUX" "$BRIEF_DELIVER" "$HOME/bin/answer"
  T="$HOME/.claude/projects/p/sid-a.jsonl"
  printf '{"type":"user","timestamp":"2025-11-19T01:00:01Z","message":{"content":"review the PR in the mail"}}\n' > "$T"
  : > "$HOME/.claude/projects/p/sid-desk.jsonl"
}

finished() {  # the session answers and sends a ready report
  printf '{"type":"assistant","timestamp":"%s","message":{"content":[{"type":"text","text":"Reviewed."}]}}\n' "$(date -u +%Y-%m-%dT%H:%M:%SZ)" >> "$T"
  printf '{"type":"system","subtype":"turn_duration","timestamp":"%s"}\n' "$(date -u +%Y-%m-%dT%H:%M:%SZ)" >> "$T"
  python3 "$BRIEF" report "done-report: ready
did: the review
running: none
remaining: none" >/dev/null
}

owe() { python3 "$BRIEF" reply owe "$REF" --cmd "/usr/bin/env TAG=x $HOME/bin/answer reply $REF" --from peer --subject "PR review"; }
closed() { grep -q close-surface "$STUB/calls" 2>/dev/null; }

@test "owe -> send binds -> done refuses without --answer -> done --answer sends completed and closes" {
  run owe
  [ "$status" -eq 0 ]
  run python3 "$BRIEF" reply
  [[ "$output" == *"$REF (peer, «PR review») · 세션 없음"* ]] || false
  CMUX_PANEL_ID="$DESK" run python3 "$BRIEF" send "$A" "please review, request $REF"
  [ "$status" -eq 0 ]
  [[ "$output" == *"요청 묶음: $REF"* ]] || false
  finished
  run python3 "$BRIEF" done "$A" --verified "review comment seen on the PR"
  [ "$status" -eq 1 ]
  [[ "$output" == *"닫지 않음"*"$REF"*"--answer"* ]] || false
  ! closed || false
  [ ! -e "$STUB/answers" ]
  run python3 "$BRIEF" done "$A" --verified "review comment seen on the PR" --answer completed:"리뷰 완료: Approve"
  [ "$status" -eq 0 ]
  [[ "$output" == *"답 보냄: $REF completed"* ]] || false
  closed
  [ "$(cat "$STUB/answers")" = "reply|$REF|completed|--text|리뷰 완료: Approve|" ]
  run python3 "$BRIEF" reply
  [ "$output" = "답을 기다리는 요청 없음" ]
}

@test "a failed answer keeps the pane open and the debt owed" {
  owe
  python3 "$BRIEF" reply bind "$REF" "$A"
  finished
  touch "$STUB/fail"
  run python3 "$BRIEF" done "$A" --verified "ok" --answer completed:"done"
  [ "$status" -eq 1 ]
  [[ "$output" == *"닫지 않음"*"exit 3"*"hub down"* ]] || false
  ! closed || false
  run python3 "$BRIEF" reply
  [[ "$output" == *"$REF"* ]] || false
}

@test "completed is sent only from a reviewed close, not by --now or a direct reply" {
  owe
  python3 "$BRIEF" reply bind "$REF" "$A"
  run python3 "$BRIEF" done "$A" --now --answer completed:"done"
  [ "$status" -eq 1 ]
  [[ "$output" == *"--verified"* ]] || false
  run python3 "$BRIEF" reply "$REF" completed "done"
  [ "$status" -eq 1 ]
  [[ "$output" == *"done $A --verified"* ]] || false
  [ ! -e "$STUB/answers" ]
}

@test "a waiting answer frees the session but keeps the debt; none records without sending" {
  owe
  python3 "$BRIEF" reply bind "$REF" "$A"
  finished
  run python3 "$BRIEF" done "$A" --verified "half done" --answer working:"검토 중"
  [ "$status" -eq 0 ]
  run python3 "$BRIEF" reply
  [[ "$output" == *"$REF"*"세션 없음"*"마지막 답 working"* ]] || false
  run python3 "$BRIEF" reply "$REF" none "no answer needed"
  [ "$status" -eq 0 ]
  [ "$(wc -l < "$STUB/answers" | tr -d ' ')" = 1 ]
  run python3 "$BRIEF" reply
  [ "$output" = "답을 기다리는 요청 없음" ]
}

@test "--answer text holding '=' is not read as a ref" {
  owe
  python3 "$BRIEF" reply bind "$REF" "$A"
  finished
  run python3 "$BRIEF" done "$A" --verified "ok" --answer "completed:LGTM=approve"
  [ "$status" -eq 0 ]
  [[ "$(cat "$STUB/answers")" == *"|completed|--text|LGTM=approve|"* ]] || false
}

@test "--answer on a session with no bound debt is refused" {
  finished
  run python3 "$BRIEF" done "$A" --verified "ok" --answer completed:"done"
  [ "$status" -eq 1 ]
  [[ "$output" == *"묶인 답 빚이 없습니다"* ]] || false
}

age() {  # move the debt's arrival back by $2 seconds
  python3 - "$HOME/.local/share/cmux/replies.json" "$1" "$2" <<'PY'
import json, sys
p, ref, sec = sys.argv[1], sys.argv[2], int(sys.argv[3])
s = json.load(open(p))
for r in s["items"]:
    if r["ref"] == ref:
        r["at"] -= sec
json.dump(s, open(p, "w"))
PY
}

@test "reply status: the band's line counts debts, ages the oldest, and drops an answered one" {
  owe
  python3 "$BRIEF" reply owe mail-0002 --cmd "$HOME/bin/answer" --from bob --subject "second"
  age "$REF" 5400
  run python3 "$BRIEF" reply status --json
  [ "$status" -eq 0 ]
  [[ "$output" == *'"owed": 2'* ]] || false
  [[ "$output" == *'"ref": "mail-0001"'*'"age": "1시간 30분"'* ]] || false
  [[ "$output" == *'"overdue": []'* ]] || false
  [[ "$output" == *'"receive": null'* ]] || false
  python3 "$BRIEF" reply "$REF" rejected "not ours"
  run python3 "$BRIEF" reply status
  [[ "$output" == "답 빚 1건 · 가장 오래 "* ]] || false
}

@test "reply status: an overdue debt goes to patrol once as reply_overdue" {
  export BRIEF_REPLY_DUE_HOURS=4
  owe
  python3 "$BRIEF" patrol --read >/dev/null  # the desk has read patrol once
  age "$REF" 18000
  run python3 "$BRIEF" reply status --json
  [[ "$output" == *'"overdue": ["mail-0001"]'* ]] || false
  run python3 "$BRIEF" patrol --read
  [[ "$output" == *'"ev":"reply_overdue"'*'"id":"mail-0001"'*'답 기한 넘김(5시간, 기한 4시간)'* ]] || false
  python3 "$BRIEF" reply status --json >/dev/null
  python3 "$BRIEF" patrol >/dev/null
  run python3 "$BRIEF" patrol --read
  [[ "$output" != *reply_overdue* ]] || false
}

@test "reply status: only working hours count toward the age and the deadline" {
  export BRIEF_REPLY_DUE_HOURS=4 BRIEF_WORK_HOURS="1-7 00:00-00:00"
  owe
  age "$REF" 36000
  run python3 "$BRIEF" reply status --json
  [[ "$output" == *'"work_s": 0'* ]] || false
  [[ "$output" == *'"overdue": []'* ]] || false
}

@test "reply status: the receive check's first line, and its failure" {
  printf '#!/bin/sh\necho "받기 정상"\n' > "$HOME/bin/rc-ok"
  printf '#!/bin/sh\necho "꺼져 있음"; exit 1\n' > "$HOME/bin/rc-bad"
  chmod +x "$HOME/bin/rc-ok" "$HOME/bin/rc-bad"
  BRIEF_RECEIVE_CHECK="$HOME/bin/rc-ok" run python3 "$BRIEF" reply status
  [ "$output" = "답 빚 없음 · 받기 정상" ]
  BRIEF_RECEIVE_CHECK="$HOME/bin/rc-bad" run python3 "$BRIEF" reply status --json
  [[ "$output" == *'"ok": false, "text": "꺼져 있음"'* ]] || false
}

@test "reply --sent records an answer the session already sent, without sending it again" {
  owe
  CMUX_PANEL_ID="$DESK" python3 "$BRIEF" send "$A" "please review, request $REF" >/dev/null
  run python3 "$BRIEF" reply "$REF" completed "answered on the hub by the session" --sent
  [ "$status" -eq 0 ]
  [[ "$output" == *"기록함: $REF completed"* ]] || false
  [ ! -e "$STUB/answers" ]
  run python3 "$BRIEF" reply
  [[ "$output" == *"답을 기다리는 요청 없음"* ]] || false
}

@test "BRIEF_REPLY_STATE_CHECK: a debt answered outside brief leaves the count; an open one stays" {
  owe
  python3 "$BRIEF" reply owe other-0002 --cmd "$HOME/bin/answer" --from peer --subject "Other" >/dev/null
  cat > "$HOME/bin/state" <<'EOF2'
#!/usr/bin/env bash
[ "$1" = mail-0001 ] && echo "completed 12-18 15:11"
exit 0
EOF2
  chmod +x "$HOME/bin/state"
  run python3 "$BRIEF" reply status
  [[ "$output" == *"답 빚 2건"* ]] || false
  BRIEF_REPLY_STATE_CHECK="$HOME/bin/state" run python3 "$BRIEF" reply status
  [[ "$output" == *"답 빚 1건"* ]] || false
  [ ! -e "$STUB/answers" ]
  grep -q '"by": "outside"' "$HOME/.local/share/cmux/replies.json"
}
