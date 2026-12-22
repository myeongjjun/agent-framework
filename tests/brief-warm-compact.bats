#!/usr/bin/env bats
# brief warm-compact: one /compact at the last warm moment of an idle session's prompt cache.
# brief park: shelve an idle session from outside, with no model turn in it.
# cmux and pane-deliver are stubbed; no live pane is touched.

BRIEF="$BATS_TEST_DIRNAME/../cmux/brief"
A=AAAA-PANEL
DESK=DESK-PANEL

setup() {
  export HOME="$BATS_TEST_TMPDIR/home"
  mkdir -p "$HOME/.claude/projects/p" "$HOME/bin" "$HOME/.cache/cmux"
  export BRIEF_CMUX="$HOME/bin/cmux" BRIEF_DESK_PANEL="$DESK" BRIEF_PATROL_MIN=0 CMUX_PANEL_ID="$DESK"
  export BRIEF_DELIVER="$HOME/bin/pane-deliver" STUB="$HOME/stub" BRIEF_TRANSCRIPT_WAIT=0; mkdir -p "$STUB"
  export BRIEF_AUTO_PARK_NOTICE=0  # the close comes at the tick after the notice; tests run the ticks back to back
  state idle
  cat > "$BRIEF_CMUX" <<'EOF'
#!/usr/bin/env bash
printf 'cmux' >> "$STUB/calls"; printf ' [%s]' "$@" >> "$STUB/calls"; echo >> "$STUB/calls"
case "$1 $2" in
  "current --json") cat "$STUB/current.json" ;;
  "agent inbox") echo '{"messages":[]}' ;;
  "identify --no-caller") cat "$STUB/identify.json" 2>/dev/null ;;
  "list-workspaces --json") echo '{"workspaces":[]}' ;;
  *) : ;;
esac
EOF
  cat > "$BRIEF_DELIVER" <<'EOF'
#!/usr/bin/env bash
printf 'deliver' >> "$STUB/calls"; printf ' [%s]' "$@" >> "$STUB/calls"; echo >> "$STUB/calls"
echo "DELIVERED: stub"
EOF
  chmod +x "$BRIEF_CMUX" "$BRIEF_DELIVER"
  T="$HOME/.claude/projects/p/sid-a.jsonl"
}

state() {
  cat > "$STUB/current.json" <<EOF
{"items":[{"label":"Task A","cwd":"$HOME","agents":[{"kind":"claude","state":"$1","session_id":"sid-a","last_activity_at":"2026-11-19T02:10:00Z"}],"projections":[{"panel_id":"$A","workspace_id":"W1"}]}]}
EOF
}

# warm-compact output without its "MM-DD HH:MM " run stamp.
body() { sed -E 's/^[0-9]{2}-[0-9]{2} [0-9]{2}:[0-9]{2} //' <<<"$output"; }

ago() { python3 -c 'import sys,time; print(time.strftime("%Y-%m-%dT%H:%M:%SZ", time.gmtime(time.time()-int(sys.argv[1])*60)))' "$1"; }

answer() {  # $1 minutes ago, $2 context tokens, $3 cache bucket, $4 text
  printf '{"type":"user","timestamp":"%s","message":{"content":"go on"}}\n' "$(ago $(( $1 + 1 )))" >> "$T"
  printf '{"type":"assistant","timestamp":"%s","message":{"content":[{"type":"text","text":"%s"}],"usage":{"cache_read_input_tokens":%s,"cache_creation_input_tokens":1000,"cache_creation":{"%s":1000}}}}\n' \
    "$(ago "$1")" "${4:-Done.}" "$2" "${3:-ephemeral_1h_input_tokens}" >> "$T"
}

@test "warm-compact: an idle large session at 50 minutes gets one /compact, never twice for the same answer" {
  answer 50 90000
  run python3 "$BRIEF" warm-compact
  [ "$status" -eq 0 ] && [[ "$(body)" == "압축 넣음: Task A"* ]] || false
  grep -qF "deliver [--surface] [$A] [--workspace] [W1] [--] [/compact Keep every open question to the user and every decision word for word." "$STUB/calls"
  run python3 "$BRIEF" warm-compact
  [ "$(body)" = "압축할 세션 없음" ]
  [ "$(grep -c '^deliver' "$STUB/calls")" -eq 1 ]
}

@test "warm-compact: too early, already cold, small, 5-minute cache, working or compacted sessions are left alone" {
  for case in "20 90000" "50 40000"; do
    : > "$T"; answer $case
    run python3 "$BRIEF" warm-compact
    [ "$(body)" = "압축할 세션 없음" ]
  done
  : > "$T"; answer 4 90000 ephemeral_5m_input_tokens
  run python3 "$BRIEF" warm-compact
  [ "$(body)" = "압축할 세션 없음" ]
  : > "$T"; answer 50 90000; state working
  run python3 "$BRIEF" warm-compact
  [ "$(body)" = "압축할 세션 없음" ]
  state idle; echo '{"type":"system","subtype":"compact_boundary"}' >> "$T"
  run python3 "$BRIEF" warm-compact
  [ "$(body)" = "압축할 세션 없음" ]
  ! grep -q '^deliver' "$STUB/calls" || false
}

@test "warm-compact: a window that passed unseen (Mac asleep) is logged once as missed, then left alone" {
  answer 70 90000
  run python3 "$BRIEF" warm-compact
  [[ "$(body)" == "놓침 (압축 창 45-55분이 지나감): Task A · 91,000토큰"* ]] || false
  [[ "$output" =~ ^[0-9]{2}-[0-9]{2}\ [0-9]{2}:[0-9]{2}\  ]] || false
  run python3 "$BRIEF" warm-compact
  [ "$(body)" = "압축할 세션 없음" ]
  : > "$T"; answer 3000 90000
  run python3 "$BRIEF" warm-compact
  [ "$(body)" = "압축할 세션 없음" ]
  ! grep -q '^deliver' "$STUB/calls" || false
}

@test "warm-compact: the /compact text fits pane-deliver's typed limit, so it is not turned into a file pointer" {
  n=$(python3 -c 'import runpy, sys; p = sys.argv[1]; sys.argv = ["brief", "noop"]; print(len(runpy.run_path(p, run_name="x")["WARM_COMPACT_TEXT"]))' "$BRIEF")
  [ "$n" -le 160 ]
}

@test "warm-compact: a running background task does not skip the session; the line says the task runs" {
  answer 50 90000
  printf '{"type":"user","message":{"content":[{"type":"tool_result","content":"Command running in background with ID: b1"}]},"toolUseResult":{"backgroundTaskId":"b1"}}\n' >> "$T"
  run python3 "$BRIEF" warm-compact
  [[ "$(body)" == "압축 넣음: Task A"*"백그라운드 작업 진행 중" ]] || false
  [ "$(grep -c '^deliver' "$STUB/calls")" -eq 1 ]
}

@test "background_open: a launch ends by its task-id (turn, queue entry), task_status or TaskStop; quoted words are no launch" {
  answer 50 90000
  printf '{"type":"user","message":{"content":[{"type":"tool_result","content":"grep: running in background with ID, Async agent launched"}]}}\n' >> "$T"
  python3 - "$BRIEF" "$T" <<'PY'
import json, runpy, sys
sys_argv, path = sys.argv[1], sys.argv[2]
sys.argv = ["brief", "noop"]
g = runpy.run_path(sys_argv, run_name="x")
g["background_open"].__globals__["transcript"] = lambda s: path  # run_path returns a copy of the globals
bo = lambda: g["background_open"]({"agent": "claude"})
w = lambda o: open(path, "a").write(json.dumps(o) + "\n")
assert not bo(), "quoted marker words are no launch"
w({"type": "user", "toolUseResult": {"backgroundTaskId": "b1"}})
w({"type": "user", "toolUseResult": {"status": "async_launched", "isAsync": True, "agentId": "a2"}})
w({"type": "user", "toolUseResult": {"backgroundTaskId": "b3"}})
assert bo()
w({"type": "queue-operation", "operation": "enqueue", "content": "<task-notification>\n<task-id>b1</task-id>\n"})
w({"type": "attachment", "attachment": {"type": "task_status", "taskId": "a2", "status": "running"}})
assert bo()
w({"type": "attachment", "attachment": {"type": "task_status", "taskId": "a2", "status": "completed"}})
assert bo()
w({"type": "assistant", "message": {"content": [{"type": "tool_use", "name": "TaskStop", "input": {"task_id": "b3"}}]}})
assert not bo()
PY
}

report() {  # $1 state, $2 seconds ago (default 0): the pane's last `brief report` in the ledger
  python3 - "$HOME/.cache/cmux/brief-ledger.jsonl" "$A" "$1" "${2:-0}" <<'PY'
import json, sys, time
open(sys.argv[1], "a").write(json.dumps({"seq": 1, "at": int(time.time()) - int(sys.argv[4]), "panel": sys.argv[2],
    "title": "Task A", "text": "done-report: " + sys.argv[3], "state": sys.argv[3]}) + "\n")
PY
}

@test "auto-park: a session with a ready report after the last input is parked and closed at 45 idle minutes, no turn" {
  answer 46 30000 ephemeral_1h_input_tokens "Pushed? No, left unpushed. Push now?"
  report ready
  run python3 "$BRIEF" warm-compact
  [ "$(body)" = "보관 예고: Task A · 보고 ready · 마지막 응답 46분 전" ]
  run python3 "$BRIEF" warm-compact
  [[ "$(body)" == "보관하고 닫음: Task A · 보고 ready · 마지막 응답 46분 전 · 카드 "* ]] || false
  card=$(ls "$HOME/.local/share/cmux/shelf/"*.md)
  grep -q '상태: parked' "$card"
  grep -q 'Push now?' "$card"
  grep -qF "cmux [close-surface] [--surface] [$A]" "$STUB/calls"
  ! grep -q '^deliver' "$STUB/calls" || false
  grep -q '"auto-park"' "$HOME/.cache/cmux/brief-events.jsonl"
  echo '{"items":[]}' > "$STUB/current.json"
  run python3 "$BRIEF" decisions
  [[ "$output" == *"Push now?"* ]] || false
}

@test "auto-park: too early, a not-ready report, or a report older than the last input leave the session to warm-compact" {
  answer 30 90000; report ready
  run python3 "$BRIEF" warm-compact
  [ "$(body)" = "압축할 세션 없음" ]
  : > "$T"; : > "$HOME/.cache/cmux/brief-ledger.jsonl"; answer 50 90000; report not-ready
  run python3 "$BRIEF" warm-compact --dry-run
  [[ "$(body)" == "압축 대상: Task A"* ]] || false
  : > "$HOME/.cache/cmux/brief-ledger.jsonl"; report ready 7200
  run python3 "$BRIEF" warm-compact --dry-run
  [[ "$(body)" == "압축 대상: Task A"* ]] || false
  : > "$HOME/.cache/cmux/brief-ledger.jsonl"; report ready
  BRIEF_AUTO_PARK_MIN=0 run python3 "$BRIEF" warm-compact --dry-run
  [[ "$(body)" == "압축 대상: Task A"* ]] || false
  ! ls "$HOME/.local/share/cmux/shelf/"*.md 2>/dev/null || false
}

@test "auto-park: a recorded question parks a clean session after a report; with no report since the input it stays open" {
  git init -q "$HOME/repo" && echo x > "$HOME/repo/f"
  sed -i.bak "s#\"cwd\":\"$HOME\"#\"cwd\":\"$HOME/repo\"#" "$STUB/current.json"
  answer 50 90000 ephemeral_1h_input_tokens "Which one?"
  CMUX_PANEL_ID=$A python3 "$BRIEF" ask "Wiki or more tests?" --option wiki --option tests --recommendation wiki >/dev/null
  run python3 "$BRIEF" warm-compact --dry-run
  [[ "$(body)" == "보관 보류 (보고 뒤 사용자 입력 "*$'\n'"압축 대상: Task A"* ]] || false
  report not-ready
  run python3 "$BRIEF" warm-compact --dry-run
  [[ "$(body)" == "보관 대상: Task A · 답을 기다리는 기록된 질문 · 마지막 응답 50분 전" ]] || false
  rm "$HOME/repo/f"
  python3 "$BRIEF" warm-compact >/dev/null  # the notice tick
  run python3 "$BRIEF" warm-compact
  [[ "$(body)" == "보관하고 닫음: Task A · 답을 기다리는 기록된 질문"* ]] || false
  grep -q 'Wiki or more tests?' "$(ls "$HOME/.local/share/cmux/shelf/"*.md)"
}

@test "auto-park: held while the user looks at the pane or a background task runs; the hold does not cost the compaction" {
  answer 50 90000; report ready
  printf '{"focused":{"surface_id":"%s"}}' "$(tr A-Z a-z <<<"$A")" > "$STUB/identify.json"
  run python3 "$BRIEF" warm-compact
  [ "$(body)" = "보관 보류 (사용자가 보는 중): Task A · 보고 ready"$'\n'"건너뜀 (사용자가 보는 중): Task A" ]
  rm "$STUB/identify.json"
  printf '{"type":"user","toolUseResult":{"backgroundTaskId":"b1"}}\n' >> "$T"
  run python3 "$BRIEF" warm-compact
  [[ "$(body)" == "보관 보류 (백그라운드 작업): Task A · 보고 ready"$'\n'"압축 넣음: Task A"*"백그라운드 작업 진행 중" ]] || false
  ! ls "$HOME/.local/share/cmux/shelf/"*.md 2>/dev/null || false
  ! grep -q 'close-surface' "$STUB/calls" || false
}

desk_session() {  # session A is the desk; morning-brief.sh is stubbed to record the handover call
  export BRIEF_DESK_PANEL=$A BRIEF_MORNING="$HOME/bin/morning-brief"
  printf '#!/usr/bin/env bash\necho "morning $*" >> "$STUB/calls"\n' > "$BRIEF_MORNING"; chmod +x "$BRIEF_MORNING"
  touch -t "$(date -v-60M +%Y%m%d%H%M 2>/dev/null || date -d "-60 min" +%Y%m%d%H%M)" "$T"  # BSD, then GNU (CI)
}

@test "warm-compact: an idle large desk is handed over on this clock, once, never compacted" {
  answer 52 290000; desk_session
  run python3 "$BRIEF" warm-compact
  [[ "$(body)" == "데스크 인계 시작: Task A · 291,000토큰 · 마지막 응답 52분 전" ]] || false
  # The handover script runs detached (Popen), so its call lands after warm-compact returns.
  # Under a loaded parallel run starting it can take seconds: poll up to 30 s, done as soon as it lands.
  end=$((SECONDS + 30))
  until grep -qx "morning --handover" "$STUB/calls" 2>/dev/null || [ "$SECONDS" -ge "$end" ]; do sleep 0.1; done
  grep -qx "morning --handover" "$STUB/calls"
  grep -q '"reason": "idle"' "$HOME/.cache/cmux/brief-events.jsonl"
  run python3 "$BRIEF" warm-compact
  [ "$(body)" = "압축할 세션 없음" ]
  ! grep -q '^deliver' "$STUB/calls" || false
  [ "$(grep -c '^morning' "$STUB/calls")" -eq 1 ]
}

@test "warm-compact: a small or recent desk is left alone; a held desk past its cache is logged once as missed" {
  answer 52 100000; desk_session
  run python3 "$BRIEF" warm-compact
  [ "$(body)" = "압축할 세션 없음" ]
  : > "$T"; answer 40 290000; desk_session
  run python3 "$BRIEF" warm-compact
  [ "$(body)" = "압축할 세션 없음" ]
  : > "$T"; answer 70 290000; desk_session; touch "$T"   # transcript written just now: handover_due holds
  run python3 "$BRIEF" warm-compact
  [[ "$(body)" == "놓침 (데스크 인계 못 함, 캐시 식음): Task A · 291,000토큰 · 마지막 응답 70분 전" ]] || false
  run python3 "$BRIEF" warm-compact
  [ "$(body)" = "압축할 세션 없음" ]
  ! grep -q '^morning' "$STUB/calls" || false
  ! grep -q '^deliver' "$STUB/calls" || false
}

@test "park: the card holds the open question and the pane's decisions survive the close" {
  answer 3000 120000 ephemeral_1h_input_tokens "Which option do we take?"
  CMUX_PANEL_ID=$A python3 "$BRIEF" ask "Wiki or more tests?" --option wiki --option tests --recommendation wiki >/dev/null
  run python3 "$BRIEF" park "$A"
  [ "$status" -eq 0 ]
  [[ "$output" == *"결정 1건을 카드로 옮김"*"brief done $A --verified"* ]] || false
  card=$(ls "$HOME/.local/share/cmux/shelf/"*.md)
  grep -q '상태: parked' "$card"
  grep -q 'Wiki or more tests?' "$card"
  grep -q 'Its last question to the user: Which option do we take?' "$card"
  grep -q 'sid-a' "$card"
  ! grep -q '^deliver' "$STUB/calls" || false          # no model turn in the parked session
  echo '{"items":[]}' > "$STUB/current.json"           # the pane closes
  run python3 "$BRIEF" decisions
  [[ "$output" == *"Wiki or more tests?"*"선반 카드"* ]] || false
}

@test "park: a session with no recorded decision keeps its last question as one; a working session is refused" {
  answer 3000 120000 ephemeral_1h_input_tokens "Delete the PVC after the restore?"
  run python3 "$BRIEF" park "$A"
  [ "$status" -eq 0 ] && [[ "$output" == *"결정 1건"* ]] || false
  echo '{"items":[]}' > "$STUB/current.json"
  run python3 "$BRIEF" decisions
  [[ "$output" == *"Delete the PVC after the restore?"* ]] || false
  state working
  run python3 "$BRIEF" park "$A"
  [ "$status" -eq 1 ] && [[ "$output" == *"일하는 중"* ]] || false
}

@test "park: after the card, the close gate no longer holds the pane for its unanswered question" {
  answer 3000 120000 ephemeral_1h_input_tokens "Delete the PVC after the restore?"
  run python3 "$BRIEF" done "$A" --verified "checked"
  [[ "$output" == *"질문으로 끝났습니다"* ]] || false
  python3 "$BRIEF" park "$A" >/dev/null
  run python3 "$BRIEF" done "$A" --verified "parked: shelf card checked"
  [[ "$output" != *"질문으로 끝났습니다"* ]] || false
  [[ "$output" != *"닫지 않음"* ]] || false
}

@test "park: a session that already has a shelf card gets a separate park card; the earlier card stays as it was" {
  answer 3000 120000 ephemeral_1h_input_tokens "Which option do we take?"
  CMUX_PANEL_ID=$A python3 "$BRIEF" shelve --session sid-a --title "Earlier root idea" \
    --brief "Restart the earlier idea from this card." --ask "Earlier open question?" >/dev/null
  first=$(ls "$HOME/.local/share/cmux/shelf/"*.md)
  before=$(cat "$first")
  run python3 "$BRIEF" park "$A"
  [ "$status" -eq 0 ]
  [ "$(ls "$HOME/.local/share/cmux/shelf/"*.md | wc -l)" -eq 2 ]
  [ "$(cat "$first")" = "$before" ]
  park=$(ls "$HOME/.local/share/cmux/shelf/"*.md | grep -vxF "$first")
  grep -q '상태: parked' "$park"
  [[ "$output" == *"$park"* ]] || false
}

@test "park: records with a stable key move to the card and the store stays valid" {
  answer 3000 120000
  CMUX_PANEL_ID=$A python3 "$BRIEF" ask "Rename the folder?" --option yes --option no --recommendation yes --key folder-rename >/dev/null
  CMUX_PANEL_ID=$A python3 "$BRIEF" ask "Reply to the PR scan?" --option yes --option no --recommendation yes --key pr53-scan-reply >/dev/null
  run python3 "$BRIEF" park "$A"
  [ "$status" -eq 0 ] && [[ "$output" == *"결정 2건을 카드로 옮김"* ]] || false
  name=$(basename "$(ls "$HOME/.local/share/cmux/shelf/"*.md)" .md)
  run python3 "$BRIEF" decisions --check
  [ "$status" -eq 0 ]
  run python3 "$BRIEF" decisions
  [ "$status" -eq 0 ] && [[ "$output" == *"Rename the folder?"*"Reply to the PR scan?"* || "$output" == *"Reply to the PR scan?"*"Rename the folder?"* ]] || false
  python3 -c 'import json,sys; s=json.load(open(sys.argv[1])); r=[x for x in s["items"]]; assert len(r)==2 and all(x["card"]==sys.argv[2] and x["panel"]=="" and "key" not in x for x in r), r' \
    "$HOME/.local/share/cmux/decisions.json" "$name"
  CMUX_PANEL_ID=$A run python3 "$BRIEF" ask "A new one" --option a --option b --recommendation a --key folder-rename
  [ "$status" -eq 0 ]
}

# brief card: the status card a SessionStart(compact) hook shows after a compaction.
card_fixtures() {
  printf '{"at":1,"items":[{"panel":"%s","title":"Task A","do":"build the widget, waits for the deploy answer","done":false}]}\n' "$A" > "$HOME/.cache/cmux/brief-plan.json"
  mkdir -p "$HOME/.local/share/cmux"
  printf '{"version":1,"next":2,"items":[{"id":"a1","panel":"%s","question":"Deploy now?","options":["now","later"],"recommendation":"now","due":"","expires":"","created":1,"raised":1}],"events":[]}\n' \
    "$(tr A-Z a-z <<<"$A")" > "$HOME/.local/share/cmux/decisions.json"
  python3 - "$HOME/.cache/cmux/brief-ledger.jsonl" "$A" <<'PY'
import json, sys, time
text = "done-report: not-ready\ndid: built it\nrunning: question a1 open\nremaining: deploy after the answer"
open(sys.argv[1], "w").write(json.dumps({"seq": 1, "at": int(time.time()), "panel": sys.argv[2], "title": "Task A",
                                         "text": text, "state": "not-ready"}) + "\n")
PY
}

@test "card --hook: prints the task, state, open question with options and next step as a systemMessage" {
  card_fixtures
  run bash -c "echo '{\"source\":\"compact\",\"transcript_path\":\"$T\"}' | CMUX_PANEL_ID=$A python3 '$BRIEF' card --hook"
  [ "$status" -eq 0 ]
  msg=$(python3 -c 'import json,sys; print(json.loads(sys.argv[1])["systemMessage"])' "$output")
  [[ "$msg" == *"할 일: build the widget, waits for the deploy answer"* ]] || false
  [[ "$msg" == *"상태: 남은 일 있음"* ]] || false
  [[ "$msg" == *"1. Deploy now?"* ]] || false
  [[ "$msg" == *"선택: now (권고) / later"* ]] || false
  [[ "$msg" == *"다음: deploy after the answer"* ]] || false
  ! grep -q '^cmux' "$STUB/calls" 2>/dev/null || false  # local files only: no cmux call
}

@test "card --hook: silent for an unknown pane, a subagent, or bad input" {
  card_fixtures
  run bash -c "echo '{}' | CMUX_PANEL_ID=OTHER python3 '$BRIEF' card --hook"
  [ "$status" -eq 0 ] && [ -z "$output" ]
  run bash -c "echo '{\"agent_id\":\"x\"}' | CMUX_PANEL_ID=$A python3 '$BRIEF' card --hook"
  [ "$status" -eq 0 ] && [ -z "$output" ]
  run bash -c "echo 'not json' | CMUX_PANEL_ID=OTHER python3 '$BRIEF' card --hook"
  [ "$status" -eq 0 ] && [ -z "$output" ]
}

@test "compact-status-card.sh: off outside cmux, passes the card through inside" {
  card_fixtures
  H="$BATS_TEST_DIRNAME/../hooks/general/compact-status-card.sh"
  printf '#!/bin/sh\nexec python3 %q "$@"\n' "$BRIEF" > "$HOME/bin/brief"; chmod +x "$HOME/bin/brief"
  run bash -c "echo '{}' | env -u CMUX_PANEL_ID BRIEF_BIN='$HOME/bin/brief' bash '$H'"
  [ "$status" -eq 0 ] && [ -z "$output" ]
  run bash -c "echo '{}' | CMUX_PANEL_ID=$A BRIEF_BIN='$HOME/bin/brief' bash '$H'"
  [ "$status" -eq 0 ] && [[ "$output" == *'"systemMessage"'* ]]
  run bash -c "echo '{}' | COMPACT_STATUS_CARD=off CMUX_PANEL_ID=$A BRIEF_BIN='$HOME/bin/brief' bash '$H'"
  [ -z "$output" ]
}

@test "warm-compact: a pane the user keeps focused is skipped until the window's last tick, then compacted" {
  printf '{"focused":{"surface_id":"%s"}}' "$(tr A-Z a-z <<<"$A")" > "$STUB/identify.json"
  answer 49 90000
  run python3 "$BRIEF" warm-compact
  [ "$(body)" = "건너뜀 (사용자가 보는 중): Task A" ]
  : > "$T"; answer 51 90000
  run python3 "$BRIEF" warm-compact
  [[ "$(body)" == "압축 넣음: Task A"*"사용자가 보는 중이지만 창의 마지막 주기" ]] || false
  [ "$(grep -c '^deliver' "$STUB/calls")" -eq 1 ]
}

@test "auto-park: a not-ready report followed by an unrecorded AskUserQuestion parks the session with that question" {
  answer 50 90000
  printf '{"type":"assistant","timestamp":"%s","message":{"content":[{"type":"tool_use","name":"AskUserQuestion","id":"q1","input":{"questions":[{"question":"Merge the shadow branch now?","options":[]}]}}]}}\n' "$(ago 50)" >> "$T"
  report not-ready
  python3 "$BRIEF" warm-compact >/dev/null  # the notice tick
  run python3 "$BRIEF" warm-compact
  [[ "$(body)" == "보관하고 닫음: Task A · 보고 뒤 답을 기다리는 질문"* ]] || false
  grep -q 'Merge the shadow branch now?' "$(ls "$HOME/.local/share/cmux/shelf/"*.md)"
  echo '{"items":[]}' > "$STUB/current.json"
  run python3 "$BRIEF" decisions
  [[ "$output" == *"Merge the shadow branch now?"* ]] || false
}

@test "auto-park: the user spoke after the last report; a recorded question alone does not close the pane (12-18)" {
  answer 120 90000; report ready 6000
  answer 50 90000 ephemeral_1h_input_tokens "Delete the node? Or keep it?"   # the user's follow-up came after the report
  CMUX_PANEL_ID=$A python3 "$BRIEF" ask "Delete the node?" --option delete --option keep --recommendation keep >/dev/null
  run python3 "$BRIEF" warm-compact
  [[ "$(body)" == "보관 보류 (보고 뒤 사용자 입력 "*"): Task A · 답을 기다리는 기록된 질문"$'\n'"압축 넣음: Task A"* ]] || false
  run python3 "$BRIEF" warm-compact --dry-run   # the hold is kept for this answer: no transcript re-read, no close
  [[ "$(body)" != *"보관"* ]] || false
  ! ls "$HOME/.local/share/cmux/shelf/"*.md 2>/dev/null || false
  ! grep -q 'close-surface' "$STUB/calls" || false
  ! grep -q 'notify' "$STUB/calls" || false
}

@test "auto-park: files the session edited stay uncommitted in another repo than its cwd; the pane stays open" {
  git init -q "$HOME/repo" && git init -q "$HOME/other" && echo x > "$HOME/other/f.txt"
  sed -i.bak "s#\"cwd\":\"$HOME\"#\"cwd\":\"$HOME/repo\"#" "$STUB/current.json"
  printf '{"type":"assistant","timestamp":"%s","message":{"content":[{"type":"tool_use","name":"Edit","id":"e1","input":{"file_path":"%s"}}]}}\n' \
    "$(ago 52)" "$HOME/other/f.txt" >> "$T"
  answer 50 90000; report ready
  run python3 "$BRIEF" warm-compact --dry-run
  [[ "$(body)" == "보관 보류 (세션이 고친 파일 미커밋 1): Task A · 보고 ready"* ]] || false
  git -C "$HOME/other" add f.txt && git -C "$HOME/other" -c user.name=t -c user.email=t@t commit -qm x
  run python3 "$BRIEF" warm-compact --dry-run
  [ "$(body)" = "보관 대상: Task A · 보고 ready · 마지막 응답 50분 전" ]
}

@test "auto-park: the pane is told once before the close; the close waits BRIEF_AUTO_PARK_NOTICE seconds" {
  answer 50 90000; report ready
  BRIEF_AUTO_PARK_NOTICE=600 run python3 "$BRIEF" warm-compact
  [ "$(body)" = "보관 예고: Task A · 보고 ready · 마지막 응답 50분 전" ]
  grep -qF "cmux [notify] [--workspace] [W1] [--surface] [$A] [--title] [곧 이 pane 을 보관하고 닫습니다]" "$STUB/calls"
  grep -q '"park-notice"' "$HOME/.cache/cmux/brief-events.jsonl"
  ! grep -q '^deliver' "$STUB/calls" || false   # no /compact in the notice tick
  BRIEF_AUTO_PARK_NOTICE=600 run python3 "$BRIEF" warm-compact
  [ "$(body)" = "보관 예고 대기: Task A · 보고 ready · 마지막 응답 50분 전" ]
  [ "$(grep -c '\[notify\]' "$STUB/calls")" = 1 ]
  ! grep -q 'close-surface' "$STUB/calls" || false
  run python3 "$BRIEF" warm-compact
  [[ "$(body)" == "보관하고 닫음: Task A · 보고 ready"* ]] || false
  [ "$(grep -c '\[notify\]' "$STUB/calls")" = 1 ]
}
