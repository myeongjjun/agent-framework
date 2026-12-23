#!/usr/bin/env bats
# brief: session facts (P1) and the check a pane gets when it is closed without a desk review (P4).
# Runs cmux/brief against a fake HOME and a fake cmux, so no live cmux state is read or written.

BRIEF="$BATS_TEST_DIRNAME/../cmux/brief"
A=AAAA-PANEL
DESK=DESK-PANEL

setup() {
  export HOME="$BATS_TEST_TMPDIR/home"
  mkdir -p "$HOME/.claude/projects/p" "$HOME/bin" "$HOME/.cache/cmux"
  export BRIEF_CMUX="$HOME/bin/cmux" BRIEF_DESK_PANEL="$DESK" BRIEF_PATROL_MIN=0
  export STUB="$HOME/stub"; mkdir -p "$STUB"
  # The session's working tree: one commit, one uncommitted file.
  repo="$HOME/repo"
  git init -q "$repo"
  git -C "$repo" -c user.email=t@t -c user.name=t commit -q --allow-empty -m init
  echo x > "$repo/dirty.txt"
  # cmux current: one session in $repo (the file can be emptied to simulate the pane closing).
  cat > "$STUB/current.json" <<EOF
{"items":[{"label":"Task A","cwd":"$repo","agents":[{"kind":"claude","state":"idle","session_id":"sid-a","last_activity_at":"2026-11-19T02:10:00Z"}],"projections":[{"panel_id":"$A","workspace_id":"W1"}]}]}
EOF
  echo '{"messages":[]}' > "$STUB/inbox.json"
  cat > "$BRIEF_CMUX" <<'EOF'
#!/usr/bin/env bash
echo "cmux $*" >> "$STUB/calls"
case "$1 $2" in
  "current --json") cat "$STUB/current.json" ;;
  "agent inbox") cat "$STUB/inbox.json" ;;
  "list-workspaces --json") echo '{"workspaces":[]}' ;;
  "rpc workspace.list") echo '{"workspaces":[]}' ;;
  *) : ;;
esac
EOF
  chmod +x "$BRIEF_CMUX"
}

# One transcript line. $1 type, $2 ISO time, $3 content (JSON value), $4 extra fields.
line() { printf '{"type":"%s","timestamp":"%s","message":{"content":%s}%s}\n' "$1" "$2" "$3" "${4:-}"; }

transcript() { cat > "$HOME/.claude/projects/p/sid-a.jsonl"; }

field() { python3 -c "import json,sys; x=json.load(sys.stdin)[0]; print(x.get('$1'))"; }

@test "sessions: user input, desk message, turn start, question, git counts" {
  transcript <<EOF
$(line user 2026-11-19T01:00:00Z '"desk brief here --- completion contract (from sib) ---"')
$(line assistant 2026-11-19T01:00:05Z '[{"type":"text","text":"working"}]')
$(line user 2026-11-19T01:30:00Z '"please also check the tests"' ',"origin":{"kind":"human"}')
$(line user 2026-11-19T01:30:01Z '[{"type":"tool_result","content":"ok"}]')
$(line user 2026-11-19T01:31:00Z '"<task-notification>x</task-notification>"' ',"origin":{"kind":"task-notification"}')
$(line assistant 2026-11-19T01:40:00Z '[{"type":"text","text":"Done.\nShall I push it?"}]')
EOF
  run python3 "$BRIEF" sessions
  [ "$status" -eq 0 ]
  [ "$(echo "$output" | field input_at)" = "$(python3 -c 'import time,calendar;print(time.strftime("%m-%d %H:%M",time.localtime(calendar.timegm((2026,11,19,1,30,0)))))')" ]
  [ "$(echo "$output" | field started)" = "True" ]
  [ "$(echo "$output" | field question)" = "Shall I push it?" ]
  [ "$(echo "$output" | field uncommitted)" = "1" ]
  [ "$(echo "$output" | field unpushed)" = "None" ]   # no upstream
}

@test "sessions: a desk message not yet read means not started; a later user answer clears the question" {
  transcript <<EOF
$(line assistant 2026-11-19T01:00:00Z '[{"type":"text","text":"Which option?"}]')
$(line user 2026-11-19T01:05:00Z '"option b"' ',"origin":{"kind":"human"}')
EOF
  cat > "$STUB/inbox.json" <<EOF
{"messages":[{"sender_surface_id":"$DESK","recipient_surface_id":"$A","created_at":1795060000,"read_at":null,"state":"queued","body":"do x"}]}
EOF
  run python3 "$BRIEF" sessions
  [ "$status" -eq 0 ]
  [ "$(echo "$output" | field started)" = "False" ]
  [ "$(echo "$output" | field desk_msg_at)" != "None" ]
  [ "$(echo "$output" | field question)" = "None" ]
}

@test "patrol: a pane closed without review is checked on the spot and counted unreviewed" {
  transcript <<EOF
$(line assistant 2026-11-19T01:40:00Z '[{"type":"text","text":"Should I commit dirty.txt?"}]')
EOF
  python3 "$BRIEF" patrol --read          # first run: snapshot only
  echo '{"items":[]}' > "$STUB/current.json"  # the user closes the pane
  python3 "$BRIEF" patrol
  run python3 -c "import json; r=[json.loads(l) for l in open('$HOME/.cache/cmux/brief-closed.jsonl')]; print(len(r), r[0]['panel'], 'verified' in r[0], r[0]['check'])"
  [ "$output" = "1 $A False {'uncommitted': 1, 'question': 'Should I commit dirty.txt?'}" ]
  grep -qi "agent message $DESK" "$STUB/calls"   # the desk got a patrol signal
  run python3 "$BRIEF" patrol --read
  [[ "$output" == *'"ev":"closed"'* ]] || false
  [[ "$output" == *'"check":{"uncommitted":1,"question":"Should I commit dirty.txt?"}'* ]] || false
  run python3 "$BRIEF" closed
  [[ "$output" == *"검토 없이 닫음 · 닫힐 때 대조: 미커밋 1, 미응답 질문"* ]] || false
  run python3 "$BRIEF" board --json
  [[ "$output" == *"검토 없이 1"* ]]
}

@test "patrol: a pane the desk closed after review is not logged twice" {
  transcript < /dev/null
  python3 "$BRIEF" patrol --read
  printf '{"panel":"%s","title":"Task A","session":"sid-a","at":%s,"closed":true,"verified":"git clean"}\n' \
    "$A" "$(date +%s)" > "$HOME/.cache/cmux/brief-closed.jsonl"
  echo '{"items":[]}' > "$STUB/current.json"
  python3 "$BRIEF" patrol
  [ "$(wc -l < "$HOME/.cache/cmux/brief-closed.jsonl" | tr -d ' ')" = "1" ]
  run python3 "$BRIEF" patrol --read
  [[ "$output" == *'"verified":"git clean"'* ]] || false
  [[ "$output" != *'"check"'* ]]
}

@test "closed --unreported: lists closures not yet reported, flags the ones that left work, --ack moves the mark" {
  now=$(date +%s)
  {
    printf '{"panel":"P1","title":"Reviewed","at":%s,"closed":true,"verified":"git clean"}\n' "$((now - 100))"
    printf '{"panel":"P2","title":"Left dirty","at":%s,"closed":true,"check":{"uncommitted":2,"unpushed":0}}\n' "$((now - 50))"
    printf '{"panel":"P3","title":"Clean close","at":%s,"closed":true,"check":{"uncommitted":0,"unpushed":0}}\n' "$((now - 10))"
  } > "$HOME/.cache/cmux/brief-closed.jsonl"
  run python3 "$BRIEF" closed --unreported
  [[ "$output" == *"Reviewed"* ]] || false
  [[ "$output" == *"! "*"Left dirty"* ]] || false
  [[ "$output" != *"! "*"Clean close"* ]] || false
  # A closure after the listing but before --ack stays unreported.
  printf '{"panel":"P5","title":"Closed meanwhile","at":%s,"closed":true,"verified":"ok"}\n' "$((now + 5))" \
    >> "$HOME/.cache/cmux/brief-closed.jsonl"
  python3 "$BRIEF" closed --ack
  run python3 "$BRIEF" closed --unreported
  [[ "$output" == *"Closed meanwhile"* ]] || false
  [[ "$output" != *"Reviewed"* ]] || false
  python3 "$BRIEF" closed --ack
  run python3 "$BRIEF" closed --unreported
  [[ "$output" == *"보고 안 한 닫힌 세션 없음"* ]]
}

@test "sessions: a sib brief stored as pasted content still counts as the desk's hand-off" {
  transcript <<EOF2
$(line user 2026-11-19T01:00:00Z '"\n\n<pasted_content id=\"d1\">\n# Brief: x\n--- completion contract (from sib) ---\n</pasted_content id=\"d1\">"' ',"origin":{"kind":"human"}')
$(line assistant 2026-11-19T01:00:05Z '[{"type":"text","text":"on it"}]')
EOF2
  run python3 "$BRIEF" sessions
  [ "$status" -eq 0 ]
  [ "$(echo "$output" | field started)" = "True" ]
  [ "$(echo "$output" | field input_at)" = "None" ]   # the brief is not the user's own input
}

@test "sessions: a message that woke the session counts as reached before it is marked read" {
  transcript <<EOF2
$(line assistant 2026-11-19T01:00:05Z '[{"type":"tool_use","name":"AskUserQuestion","input":{}}]')
EOF2
  t0=$(python3 -c 'import calendar;print(calendar.timegm((2026,11,19,1,0,0)))')
  cat > "$STUB/inbox.json" <<EOF2
{"messages":[{"sender_surface_id":"$DESK","recipient_surface_id":"$A","created_at":$t0,"delivered_at":$t0.5,"read_at":null,"state":"delivered","body":"do x"}]}
EOF2
  run python3 "$BRIEF" sessions
  [ "$(echo "$output" | field started)" = "True" ]
}

@test "sessions: a message delivered but not answered yet is not started" {
  transcript <<EOF2
$(line assistant 2026-11-19T00:59:00Z '[{"type":"text","text":"done earlier"}]')
EOF2
  t0=$(python3 -c 'import calendar;print(calendar.timegm((2026,11,19,1,0,0)))')
  cat > "$STUB/inbox.json" <<EOF2
{"messages":[{"sender_surface_id":"$DESK","recipient_surface_id":"$A","created_at":$t0,"delivered_at":$t0,"read_at":null,"state":"delivered","body":"do x"}]}
EOF2
  run python3 "$BRIEF" sessions
  [ "$(echo "$output" | field started)" = "False" ]
}

# Today's desk document under BRIEF_DESK_DIR (the board day starts at 05:00).
desk_doc() {
  export BRIEF_DESK_DIR="$HOME/desk"; mkdir -p "$BRIEF_DESK_DIR/Desk"
  cat > "$BRIEF_DESK_DIR/Desk/$(python3 -c 'import time;print(time.strftime("%y%m%d",time.localtime(time.time()-5*3600)))').md"
}

@test "board: decisions handed to the user are the core metric; placing and closing count as the desk's own work" {
  export BRIEF_DECISION_STALE_DAYS=100000  # the rows below use 2000-01-01 as "due today"
  desk_doc <<'EOF2'
# Desk 11-23  ·  갱신 18:33
**지금**: x

## 결정 필요
- **S3 후속 3건을 배치할지** — 맡은 세션 없음 · 권고: 새 세션 · 기한: 2000-01-01
- **query topology 일을 맡을 세션을 지금 띄울지** — 맡은 세션 없음 · 기한: 2000-01-01
- **완료 보고 커밋을 push 할지** — `t`(16번) · 대조와 일치 · 말씀하시면 데스크가 닫습니다 · 기한: 2000-01-01
- **talkserver 증설 감시가 끝난 일인지** — `d`(4번) · 권고: 끝났다고 말씀하시면 데스크가 대조한 뒤 닫음 · 기한: 2000-01-01
- **쿼리 비용 메모를 쓸지 답하기** — `p`(7번) · 그 pane 에서 답하시면 됩니다 · 기한: 2000-01-01
## 진행 중
- `리서치`(19번) — 보고는 대조와 일치합니다. 사용자가 끝났다고 할 때까지 닫지 않습니다 · 다음 확인: 사용자가 말하면
- `작업`(20번) — 고치고 있습니다 · 다음 확인: 완료 보고가 오면
## 예약
없음
EOF2
  run python3 "$BRIEF" board --json
  [ "$status" -eq 0 ]
  [[ "$output" == *'"k": "사용자에게 넘김"'* ]] || false
  [[ "$output" == *"오늘 6건 · 데스크가 할 수 있었던 것 4 (배치 2 · 닫기 2)"* ]] || false
  # The top block is rewritten: a decision that left the document still counts for the day.
  sed -i.bak '/S3 후속/d' "$BRIEF_DESK_DIR"/Desk/*.md && rm -f "$BRIEF_DESK_DIR"/Desk/*.md.bak
  run python3 "$BRIEF" board --log
  [[ "$output" == *"오늘 6건"* ]] || false
  run python3 "$BRIEF" board --trend 3
  [[ "$output" == *"넘긴결정"*"스스로가능"* ]] || false
  [[ "$(echo "$output" | tail -1)" =~ ^[0-9-]+\ +6\ +4 ]]
}

@test "board: the desk's morning recount wins over the tool's estimate" {
  desk_doc <<'EOF2'
## 결정 필요
- **새 세션을 하나 띄울지** — 맡은 세션 없음
EOF2
  day=$(python3 -c 'import time;print(time.strftime("%Y-%m-%d",time.localtime(time.time()-5*3600)))')
  python3 "$BRIEF" board --set asked=3 avoidable=0 --day "$day" > /dev/null
  run python3 "$BRIEF" board --log
  [[ "$output" == *"오늘 3건 · 데스크가 할 수 있었던 것 0"* ]] || false
  python3 -c 'import json,sys;h=json.loads(open(sys.argv[1]).readlines()[-1]);assert (h["asked"],h["avoidable"])==(3,0),h' \
    "$HOME/.local/share/cmux/board.jsonl"
}

# P12: the Desk pane draws a decision as answered when the user typed into that session's pane after it
# was raised; user input in a pane is a patrol signal.
p12_doc() {  # $1 epoch for the document's mtime
  export BRIEF_DESK_DIR="$HOME/desk"; mkdir -p "$BRIEF_DESK_DIR/Desk"
  cat > "$BRIEF_DESK_DIR/Desk/261119.md" <<'DOC'
# Desk 11-19
## 결정 필요
- **푸시할지** — `Task A`(1번) · 권고: 푸시
- **세션 없는 결정** — 권고: 보류
## 타임라인
- 10:00 무시
DOC
  python3 -c "import os,sys; os.utime(sys.argv[1], (int(sys.argv[2]),) * 2)" "$BRIEF_DESK_DIR/Desk/261119.md" "$1"
  echo "{\"at\":1,\"items\":[{\"panel\":\"$A\",\"do\":\"x\",\"done\":false}]}" > "$HOME/.cache/cmux/brief-plan.json"
}
utc() { python3 -c "import calendar,sys; print(calendar.timegm(tuple(map(int,sys.argv[1:]))+(0,0,0)))" "$@"; }
iso_now() { python3 -c "import time; print(time.strftime('%Y-%m-%dT%H:%M:%S.000Z', time.gmtime()))"; }
# The desk was woken two minutes ago; the next ordinary wake-up is 8 minutes away (no retry is scheduled).
recently_woken() {
  python3 - "$HOME/.cache/cmux/brief-patrol.json" <<'PY'
import json, sys, time
p = sys.argv[1]; st = json.load(open(p)); st["notified"] = int(time.time()) - 120; st["retry"] = 2**40
json.dump(st, open(p, "w"))
PY
}

@test "answered: input after the decision went up marks that line; lines without a session are never marked" {
  p12_doc "$(utc 2026 11 19 1 20 0)"
  transcript <<TR
$(line assistant 2026-11-19T01:10:00Z '[{"type":"text","text":"Push it?"}]')
$(line user 2026-11-19T01:30:00Z '"yes push"' ',"origin":{"kind":"human"}')
TR
  run python3 "$BRIEF" answered
  [ "$status" -eq 0 ]
  python3 - "$output" <<'PY'
import json, sys
rows = json.loads(sys.argv[1])
assert [r["i"] for r in rows] == [0, 1], rows
assert rows[0]["n"] == 1 and rows[0]["answered"] is True and rows[0]["input_at"], rows
assert rows[1] == {"i": 1, "n": 0}, rows
PY
  # The line was first seen at the document's mtime; a later rewrite of the file does not move it.
  python3 -c "import os,sys; os.utime(sys.argv[1], (2000000000,)*2)" "$BRIEF_DESK_DIR/Desk/261119.md"
  run python3 "$BRIEF" answered
  [[ "$output" == *'"answered":true'* ]]
}

@test "answered: input before the decision went up, or the desk's own hand-off, is not an answer" {
  p12_doc "$(utc 2026 11 19 1 40 0)"
  transcript <<TR
$(line user 2026-11-19T01:30:00Z '"yes push"' ',"origin":{"kind":"human"}')
$(line user 2026-11-19T01:50:00Z '"desk-message: the user says push"' ',"origin":{"kind":"human"}')
TR
  run python3 "$BRIEF" answered
  [ "$status" -eq 0 ]
  [[ "$output" != *answered* ]]
}

@test "patrol --input: user input is a signal; in a pane with an open decision it wakes the desk at once" {
  p12_doc "$(utc 2026 11 19 1 20 0)"
  export BRIEF_INPUT_WAIT=0 BRIEF_PATROL_MIN=10
  transcript </dev/null
  python3 "$BRIEF" patrol --read >/dev/null   # the desk reads once, so it gets signals
  recently_woken
  # A hand-off the desk typed in is not user input.
  transcript <<TR
$(line user "$(iso_now)" '"desk-message: do x"' ',"origin":{"kind":"human"}')
TR
  CMUX_AUTOMATION_EVENT_JSON="{\"surface_id\":\"$A\"}" run python3 "$BRIEF" patrol --input
  [ "$status" -eq 0 ]
  ! grep -qi "agent message $DESK" "$STUB/calls" || false
  # The user answers in the pane: TODO 1 has an open decision, so the desk is woken now.
  transcript <<TR
$(line user "$(iso_now)" '"yes push"' ',"origin":{"kind":"human"}')
TR
  CMUX_AUTOMATION_EVENT_JSON="{\"payload\":{\"surface_id\":\"$A\"}}" run python3 "$BRIEF" patrol --input
  [ "$status" -eq 0 ]
  grep -qi "agent message $DESK --from orch-patrol -- patrol 1" "$STUB/calls"
  run python3 "$BRIEF" patrol --read
  [[ "$output" == *'"ev":"input"'* ]] || false
  [[ "$output" == *'"decision":true'* ]] || false
  [[ "$output" == *'"todo":1'* ]]
}

@test "patrol --input: without an open decision the input waits for the ordinary interval" {
  p12_doc "$(utc 2026 11 19 1 20 0)"
  echo '{"at":1,"items":[]}' > "$HOME/.cache/cmux/brief-plan.json"
  export BRIEF_INPUT_WAIT=0 BRIEF_PATROL_MIN=10
  transcript </dev/null
  python3 "$BRIEF" patrol --read >/dev/null
  recently_woken
  transcript <<TR
$(line user "$(iso_now)" '"carry on"' ',"origin":{"kind":"human"}')
TR
  run python3 "$BRIEF" patrol --input "$A"
  [ "$status" -eq 0 ]
  ! grep -qi "agent message $DESK" "$STUB/calls" || false
  run python3 "$BRIEF" patrol --read
  [[ "$output" == *'"ev":"input"'* ]] || false
  [[ "$output" != *'"decision":true'* ]] || false
  [[ "$output" != *'"ev":"decision_stale"'* ]]  # already delivered by today's initial read
}

@test "renders running at once all finish: each writes its own temp file (a shared sessions.js.tmp rename died)" {
  pids=()
  for i in $(seq 1 8); do python3 "$BRIEF" render 2>"$HOME/err$i" & pids+=($!); done
  rc=0
  for p in "${pids[@]}"; do wait "$p" || rc=1; done
  cat "$HOME"/err* >&2
  [ "$rc" -eq 0 ]
  [ -s "$HOME/.config/cmux/sidebars/sessions.js" ]
  [ -z "$(ls -A "$HOME/.config/cmux/sidebars" | grep tmp)" ]
}

@test "render does not depend on the one shared temp name another render may hold or move" {
  mkdir -p "$HOME/.config/cmux/sidebars/sessions.js.tmp"   # the old fixed name, taken
  run python3 "$BRIEF" render
  [ "$status" -eq 0 ]
  [ -s "$HOME/.config/cmux/sidebars/sessions.js" ]
}

@test "board --json: each charted row carries a 7-day series by calendar day, null where no record, today live" {
  day=$(python3 -c 'import time;print(time.strftime("%Y-%m-%d",time.localtime(time.time()-5*3600)))')
  d2=$(python3 -c 'import time;print(time.strftime("%Y-%m-%d",time.localtime(time.time()-5*3600-2*86400)))')
  mkdir -p "$HOME/.local/share/cmux"
  # Two days ago is on record; yesterday is not. Today's stored line is stale (stale=99) and must be replaced live.
  printf '{"day":"%s","stale":4,"unverified":2,"at":1}\n{"day":"%s","stale":99,"at":2}\n' "$d2" "$day" > "$HOME/.local/share/cmux/board.jsonl"
  run python3 "$BRIEF" board --json
  [ "$status" -eq 0 ]
  echo "$output" | python3 -c '
import json, sys
rows = {r["k"]: r for r in json.load(sys.stdin)}
s = rows["세션"]["series"]
assert s["key"] == "stale" and s["label"] == "하루 넘게 멈춤" and s["worse"] == "up", s
assert len(s["days"]) == 7 and s["days"][-1] == sys.argv[1] and s["days"][-3] == sys.argv[2], s["days"]
assert s["values"][-3] == 4 and s["values"][-2] is None and s["values"][-1] != 99, s["values"]
assert rows["오늘 완료"]["series"]["values"][-3] == 2
' "$day" "$d2"
}

@test "evals --json: overdue only when the due day passed with no verdict line on or after it; gauges from the replacement line" {
  mkdir -p "$HOME/.config/cmux"
  today=$(python3 -c 'import datetime;print(datetime.date.today().strftime("%m-%d"))')
  past=$(python3 -c 'import datetime;print((datetime.date.today()-datetime.timedelta(days=3)).strftime("%m-%d"))')
  soon=$(python3 -c 'import datetime;print((datetime.date.today()+datetime.timedelta(days=3)).strftime("%m-%d"))')
  cat > "$HOME/.config/cmux/orch-roster.md" <<R
# Agent roster
## Roles
- late-one | agent | L2 | A | 상태: 수습 | 판정 $past | 교체선: 5.3 표
- judged-one | agent | L2 | A | 상태: 수습 | 판정 $past | 교체선: 5.3 표
- soon-one | agent | L2 | A | 상태: 수습 | 판정 $soon | 교체선: 5.3 표
## Standing
- desk | orch | L1 | 전체 | 상태: 계약 | 판정 ${past}부터 7일마다(월) | 교체선: 7일 일 남은 채 닫음(데스크) ≤ 1 유지 · 2~4 수정 · ≥ 5 또는 수정 뒤 재발 교체 후보 | 판정자: user
## Log
- $today | judged-one | verdict | 창 · keep | by:user
- $today | late-one | use | ref:x | ok
R
  run python3 "$BRIEF" evals
  [ "$status" -eq 0 ]
  echo "$output" | python3 -c '
import json, sys
v = json.load(sys.stdin)
assert v["members"] == 4, v
assert sorted(x["name"] for x in v["overdue"]) == ["desk", "late-one"], v["overdue"]
assert [x["name"] for x in v["soon"]] == ["soon-one"], v["soon"]
g = v["gauges"][0]
assert g == {"name": "desk", "label": "일 남은 채 닫음", "metric": "wrong_close", "days": 7, "keep": 1, "revise": [2, 4], "replace": 5}, g
'
}

@test "evals --json: a retired roster line owes no verdict; it stays in the member count" {
  mkdir -p "$HOME/.config/cmux"
  past=$(python3 -c 'import datetime;print((datetime.date.today()-datetime.timedelta(days=3)).strftime("%m-%d"))')
  soon=$(python3 -c 'import datetime;print((datetime.date.today()+datetime.timedelta(days=3)).strftime("%m-%d"))')
  cat > "$HOME/.config/cmux/orch-roster.md" <<R
## Roles
- late-one | agent | L2 | A | 상태: 수습 (옛 은퇴 역할을 이음) | 판정 $past
- retired-one | agent | L2 | A | 상태: 은퇴(옛 이름) ($past, 사용자: 대체) | 판정 $past
- dismissed-one | agent | L2 | A | 상태: 퇴출 | 판정 $soon
- dissolved-one | agent | L2 | A | 상태: 해체 (사용자) | 판정 $past
R
  run python3 "$BRIEF" evals
  [ "$status" -eq 0 ]
  echo "$output" | python3 -c '
import json, sys
v = json.load(sys.stdin)
assert v["members"] == 4, v
assert [x["name"] for x in v["overdue"]] == ["late-one"], v["overdue"]
assert v["soon"] == [], v["soon"]
'
}

@test "evals --json: after the probation verdict the contract round is the next verdict day; an extension comes first" {
  mkdir -p "$HOME/.config/cmux"
  d() { python3 -c 'import datetime,sys;print((datetime.date.today()+datetime.timedelta(days=int(sys.argv[1]))).strftime("%m-%d"))' "$1"; }
  cat > "$HOME/.config/cmux/orch-roster.md" <<R
## Roles
- judged | agent | L2 | A | 상태: 수습 | 판정 $(d -22) | 연장 시 $(d -15) | 계약 판정 $(d -8)부터 14일마다
- missed | agent | L2 | A | 상태: 계약 | 판정 $(d -22) | 연장 시 $(d -15) | 계약 판정 $(d -8)부터 14일마다
- longer | agent | L2 | A | 상태: 수습 | 판정 $(d -2) | 연장 시 $(d 5) | 계약 판정 $(d 12)부터 14일마다
## Log
- $(d 0) | judged | verdict | 창 | 계약 | by:user
- $(d -22) | missed | verdict | 창 | 계약 | by:user
- $(d -2) | longer | verdict | 창 | 수습 연장 7일 (uses < 3) | by:desk
R
  run python3 "$BRIEF" evals
  [ "$status" -eq 0 ]
  echo "$output" | python3 -c '
import json, sys
v = json.load(sys.stdin)
assert [(x["name"], x["due"]) for x in v["overdue"]] == [("missed", sys.argv[1])], v["overdue"]
assert [(x["name"], x["due"]) for x in v["soon"]] == [("judged", sys.argv[2]), ("longer", sys.argv[3])], v["soon"]
' "$(d -8)" "$(d 6)" "$(d 5)"
}

# A git that records the folders it is asked about, then runs the real one.
log_git() {
  real="$(command -v git)"
  printf '#!/bin/sh\necho "git $*" >> "%s/git-calls"\nexec "%s" "$@"\n' "$STUB" "$real" > "$HOME/bin/git"
  chmod +x "$HOME/bin/git"
  export PATH="$HOME/bin:$PATH"
}

# Session A works in $1.
session_in() { python3 - "$STUB/current.json" "$1" <<'EOF'
import json, sys
d = json.load(open(sys.argv[1])); d["items"][0]["cwd"] = sys.argv[2]; json.dump(d, open(sys.argv[1], "w"))
EOF
}

@test "sessions and tree: no git in a cloud-sync folder, reached directly, by a link or in another case" {
  transcript < /dev/null
  cloud="$HOME/Library/Mobile Documents/com~apple~CloudDocs"
  mkdir -p "$cloud" "$HOME/Library/CloudStorage"
  cp -R "$repo" "$cloud/repo"
  cp -R "$repo" "$HOME/Library/CloudStorage/repo"
  ln -s "Library/Mobile Documents/com~apple~CloudDocs" "$HOME/drive"
  log_git
  for d in "$cloud/repo" "~/Library/Mobile Documents/com~apple~CloudDocs/repo" "$HOME/Library/CloudStorage/repo" \
           "$HOME/drive/repo" "$HOME/repo/../drive/repo" "$HOME/library/mobile documents/com~apple~CloudDocs/repo"; do
    session_in "$d"
    run python3 "$BRIEF" sessions
    [ "$status" -eq 0 ] || { echo "$d: $output"; false; }
    [ "$(echo "$output" | field git_skipped)" = "cloud" ] || { echo "$d: $output"; false; }
    [ "$(echo "$output" | field uncommitted)" = "None" ] || { echo "$d: $output"; false; }
    run python3 "$BRIEF" tree --json
    [ "$status" -eq 0 ] || { echo "$d: $output"; false; }
  done
  [ ! -e "$STUB/git-calls" ] || { cat "$STUB/git-calls"; false; }
  # A folder whose name only starts the same is not a cloud folder: the recorder sees git there.
  cp -R "$repo" "$HOME/Library/Mobile Documents backup"
  session_in "$HOME/Library/Mobile Documents backup"
  run python3 "$BRIEF" sessions
  [ "$(echo "$output" | field uncommitted)" = "1" ]
  grep -q "Mobile Documents backup status" "$STUB/git-calls"
}

@test "patrol and closed: a close in a cloud-sync folder runs no git and says so" {
  cloud="$HOME/Library/Mobile Documents/repo"
  mkdir -p "$HOME/Library/Mobile Documents"
  cp -R "$repo" "$cloud"
  transcript <<EOF
{"type":"assistant","timestamp":"2026-11-19T01:40:00Z","cwd":"$cloud","message":{"content":[{"type":"tool_use","name":"Write","input":{"file_path":"$cloud/dirty.txt","content":"x"}}]}}
$(line assistant 2026-11-19T01:41:00Z '[{"type":"text","text":"Done."}]')
EOF
  session_in "$cloud"
  log_git
  python3 "$BRIEF" patrol --read
  echo '{"items":[]}' > "$STUB/current.json"
  python3 "$BRIEF" patrol
  run python3 "$BRIEF" closed
  [[ "$output" == *"git 안 봄(클라우드 동기화 폴더)"* ]] || { echo "$output"; false; }
  run python3 "$BRIEF" audit --json
  [[ "$output" == *"클라우드 동기화 폴더는 git 으로 보지 않음"* ]] || { echo "$output"; false; }
  ! grep "Mobile Documents" "$STUB/git-calls"
}
