#!/usr/bin/env bats
# Isolated CLI integration checks: no real records, panes or desk documents.

BRIEF="$BATS_TEST_DIRNAME/../cmux/brief"

setup() {
  export HOME="$BATS_TEST_TMPDIR/home"
  export BRIEF_DECISIONS="$HOME/records/questions.json"
  export BRIEF_DESK_DIR="$HOME/desk" BRIEF_DESK_PANEL=desk-panel
  export CMUX_PANEL_ID=pane-a BRIEF_PATROL_MIN=0 BRIEF_RECONCILE_MIN=0
  export BRIEF_CMUX="$HOME/bin/cmux" STUB="$HOME/stub"
  mkdir -p "$HOME/bin" "$STUB" "$BRIEF_DESK_DIR/Desk" "$HOME/.cache/cmux"
  cat > "$BRIEF_CMUX" <<'SH'
#!/bin/sh
echo "$*" >> "$STUB/calls"
case "$1 $2" in
  'current --json') cat "$STUB/current.json" ;;
  'agent inbox') echo '{"messages":[]}' ;;
  *) : ;;
esac
SH
  chmod +x "$BRIEF_CMUX"
  panes pane-a pane-b
  today=$(date +%F)
}

panes() {
  python3 - "$@" > "$STUB/current.json" <<'PY'
import json, sys
print(json.dumps({"items": [{"label": "Same title", "cwd": "/tmp", "agents": [{"kind": "claude",
    "state": "idle", "session_id": p, "last_activity_at": "2026-01-01T00:00:00Z"}],
    "projections": [{"panel_id": p, "workspace_id": "test-workspace"}]} for p in sys.argv[1:]]}))
PY
}

ask() { python3 "$BRIEF" ask "$1" --option A --option B --recommendation A "${@:2}"; }
ident() { python3 -c 'import json,sys; print(json.load(sys.stdin)[0]["id"])'; }

@test "ask: atomic batches bind to the caller and update IDs without depending on titles or TODO" {
  run python3 "$BRIEF" ask --json '[{"question":"First?","options":["A","B"],"recommendation":"A"},{"question":"Second?","options":["C"],"recommendation":"C","due":"2027-01-10"}]'
  [ "$status" -eq 0 ]
  id=$(printf '%s' "$output" | ident)
  run ask 'First?'
  [ "$(printf '%s' "$output" | ident)" = "$id" ]
  CMUX_PANEL_ID=pane-b ask 'First?' >/dev/null
  run python3 "$BRIEF" decisions --json
  python3 - "$output" <<'PY'
import json,sys
v=json.loads(sys.argv[1]); r=v["decisions"]
assert len(r)==3 and len({x["id"] for x in r})==3, v
assert {x["panel"] for x in r}=={"pane-a","pane-b"}, v
assert all(x["title"]=="Same title" and x["n"]==0 for x in r), v
PY
}

@test "ask: malformed batches and dates leave the previous store intact" {
  ask 'Keep?' >/dev/null
  cp "$BRIEF_DECISIONS" "$HOME/before"
  run python3 "$BRIEF" ask --json '[{"question":"Valid?","options":["A"],"recommendation":"A"},{"question":"Invalid?","options":[]}]'
  [ "$status" -ne 0 ]
  cmp "$HOME/before" "$BRIEF_DECISIONS"
  run ask 'Invalid date?' --due 2027-02-30
  [ "$status" -ne 0 ]
  cmp "$HOME/before" "$BRIEF_DECISIONS"
  run python3 "$BRIEF" ask --json '{}'
  [ "$status" -ne 0 ]
  run env CMUX_PANEL_ID= python3 "$BRIEF" ask 'No caller?' --option A --recommendation A
  [ "$status" -ne 0 ]
}

@test "ask: stdin batching, clear by ID and by panel do not clear another pane" {
  printf '%s' '[{"question":"One?","options":["A"],"recommendation":"A"}]' | python3 "$BRIEF" ask --json - > "$HOME/result"
  id=$(ident < "$HOME/result")
  ask 'Two?' >/dev/null
  CMUX_PANEL_ID=pane-b ask 'Other?' >/dev/null
  python3 "$BRIEF" ask --clear "$id"
  run python3 "$BRIEF" ask --clear missing-id
  [ "$status" -ne 0 ]
  run python3 "$BRIEF" ask --clear
  [ "$status" -ne 0 ]
  python3 "$BRIEF" ask --clear --panel pane-a
  run python3 "$BRIEF" decisions --json
  python3 -c 'import json,sys; r=json.loads(sys.argv[1])["decisions"]; assert len(r)==1 and r[0]["panel"]=="pane-b"' "$output"
  python3 "$BRIEF" ask --clear --panel PANE-B
  run python3 "$BRIEF" decisions --check
  [ "$status" -eq 0 ]
}

@test "decisions: links survive renumbering and explicit no-session rows have no dead binding" {
  ask 'Linked?' >/dev/null
  ask 'Due?' --no-session --due "$today" >/dev/null
  python3 "$BRIEF" backlog add 'Deferred?' --option A --recommendation A >/dev/null
  printf '%s' '{"items":[{"panel":"pane-a","done":false},{"panel":"pane-b","done":false}]}' > "$HOME/.cache/cmux/brief-plan.json"
  python3 "$BRIEF" decisions > "$BRIEF_DESK_DIR/Desk/270101.md"
  printf '%s' '{"items":[{"panel":"pane-b","done":false},{"panel":"pane-a","done":false}]}' > "$HOME/.cache/cmux/brief-plan.json"
  run python3 "$BRIEF" decisions --check
  [ "$status" -eq 0 ]
  run python3 "$BRIEF" decisions --json
  python3 - "$output" <<'PY'
import json,sys
v=json.loads(sys.argv[1]); due,linked=v["decisions"]  # a no-session row due today comes first
assert linked["panel"]=="pane-a" and linked["n"]==2, v
assert due["panel"]=="" and due["n"]==0 and v["backlog"]==1, v
PY
}

@test "decisions check: unresolved legacy rows fail, trailing labels work, ambiguous multi-pane rows fail" {
  printf '%s' '{"items":[{"panel":"pane-a","done":false}]}' > "$HOME/.cache/cmux/brief-plan.json"
  printf '## 결정 필요\n- Choose — same title(1번, detail)\n- Ownerless — no session\n' > "$BRIEF_DESK_DIR/Desk/270101.md"
  run python3 "$BRIEF" decisions --check
  [ "$status" -eq 0 ]
  printf '\n- Ambiguous — (1번) and (2번)\n' >> "$BRIEF_DESK_DIR/Desk/270101.md"
  run python3 "$BRIEF" decisions --check
  [ "$status" -ne 0 ]
  [[ "$output" == *ambiguous_row* ]] || false
  panes pane-b
  run python3 "$BRIEF" decisions --check
  [[ "$output" == *closed_row* ]] || false
}

@test "patrol: closed records clear without an earlier snapshot and stale rows emit once" {
  ask 'Closed?' >/dev/null
  python3 "$BRIEF" decisions > "$BRIEF_DESK_DIR/Desk/270101.md"
  panes pane-b
  run python3 "$BRIEF" decisions --check
  [ "$status" -ne 0 ]
  [[ "$output" == *closed_record* ]] || false
  run python3 "$BRIEF" patrol --read
  [ "$status" -eq 0 ]
  [[ "$output" == *'"ev":"decision_closed"'* ]] || false
  [[ "$output" == *'"ev":"decision_stale"'* ]] || false
  python3 -c 'import json,sys; assert json.load(open(sys.argv[1]))["items"]==[]' "$BRIEF_DECISIONS"
  run python3 "$BRIEF" patrol --read
  [[ "$output" != *'"ev":"decision_stale"'* ]] || false
  [[ "$output" != *'"ev":"decision_closed"'* ]] || false
}

@test "patrol: a normal closed event clears all questions for that pane" {
  ask 'One?' >/dev/null
  ask 'Two?' >/dev/null
  CMUX_PANEL_ID=pane-b ask 'Other?' >/dev/null
  python3 "$BRIEF" patrol --read >/dev/null
  panes pane-b
  run python3 "$BRIEF" patrol --read
  [ "$status" -eq 0 ]
  [[ "$output" == *'"ev":"closed"'* ]] || false
  python3 -c 'import json,sys; r=json.load(open(sys.argv[1]))["items"]; assert len(r)==1 and r[0]["panel"]=="pane-b"' "$BRIEF_DECISIONS"
}

@test "backlog: list, promote, drop and due dates select the top block" {
  run python3 "$BRIEF" backlog add 'Later?' --option yes --recommendation yes
  [ "$status" -eq 0 ]
  id=$(printf '%s' "$output" | ident)
  ask 'Future?' --no-session --due 2999-01-01 >/dev/null
  yesterday=$(python3 -c 'import datetime; print(datetime.date.today() - datetime.timedelta(days=1))')
  ask 'Overdue?' --no-session --due "$yesterday" >/dev/null
  ask 'Stale?' --no-session --due 2000-01-01 >/dev/null  # past BRIEF_DECISION_STALE_DAYS: backlog, not the top block
  run python3 "$BRIEF" backlog --json
  python3 -c 'import json,sys; assert len(json.loads(sys.argv[1]))==3' "$output"
  python3 "$BRIEF" backlog promote "$id"
  run python3 "$BRIEF" decisions
  [[ "$output" == *Later* && "$output" == *Overdue* && "$output" != *Stale* && "$output" == *'보관 2건'* ]] || false
  python3 "$BRIEF" backlog drop "$id"
  run python3 "$BRIEF" backlog drop unknown
  [ "$status" -ne 0 ]
}

@test "backlog: expiry drops records once and leaves an event until patrol reads it" {
  python3 "$BRIEF" backlog add 'Expired?' --option A --recommendation A --expires 2000-01-01 >/dev/null
  python3 "$BRIEF" backlog add 'Today?' --option A --recommendation A --expires "$today" >/dev/null
  run python3 "$BRIEF" backlog
  [[ "$output" == *'보관 1건'* && "$output" != *Expired* ]] || false
  run python3 "$BRIEF" backlog
  [[ "$output" == *'보관 1건'* ]] || false
  run python3 "$BRIEF" patrol --read
  [ "$status" -eq 0 ]
  [[ "$output" == *'"ev":"backlog_expired"'*'"title":"Expired?"'* ]] || false
  run python3 "$BRIEF" patrol --read
  [[ "$output" != *backlog_expired* ]] || false
}

@test "records: an unregistered open pane survives, cmux failure and corrupt stores are not destructive" {
  ask 'Keep?' >/dev/null
  printf '%s' '{"items":[{"label":"Shell","projections":[{"panel_id":"pane-a","workspace_id":"test-workspace"}]}]}' > "$STUB/current.json"
  run python3 "$BRIEF" decisions --check
  [ "$status" -eq 0 ]
  run python3 "$BRIEF" go pane-a
  [ "$status" -eq 0 ]
  grep -q 'focus-panel --panel pane-a --workspace test-workspace' "$STUB/calls"
  python3 "$BRIEF" patrol --read >/dev/null
  cp "$BRIEF_DECISIONS" "$HOME/before"
  echo broken > "$STUB/current.json"
  BRIEF_CMUX_TRIES=1 run python3 "$BRIEF" decisions --check
  [ "$status" -eq 4 ]
  cmp "$HOME/before" "$BRIEF_DECISIONS"
  BRIEF_CMUX_TRIES=1 run python3 "$BRIEF" board --json
  [ "$status" -eq 0 ]
  [[ "$output" == *'연결 불가'* ]] || false
  cmp "$HOME/before" "$BRIEF_DECISIONS"
  echo broken > "$BRIEF_DECISIONS"
  run ask 'Another?'
  [ "$status" -ne 0 ]
  [ "$(cat "$BRIEF_DECISIONS")" = broken ]
}

@test "ask: simultaneous writers preserve every record with unique IDs" {
  pids=()
  for n in $(seq 1 8); do
    ask "Question $n?" >"$HOME/result-$n" & pids+=($!)
  done
  for pid in "${pids[@]}"; do wait "$pid"; done
  python3 - "$BRIEF_DECISIONS" <<'PY'
import json,sys
r=json.load(open(sys.argv[1]))["items"]
assert len(r)==8 and len({x["id"] for x in r})==8
PY
}

@test "ask: a question cut inside a UTF-8 character is stored, not an encode error" {
  run python3 "$BRIEF" ask "$(printf 'Subject: \xc2\xab\xed\x95\x9c\xc2\xbb cut \xed\x95')" --no-session --option A --recommendation A
  [ "$status" -eq 0 ]
  [[ "$output" != *UnicodeEncodeError* ]] || false
  run python3 -c 'import json,sys; print(json.load(open(sys.argv[1]))["items"][0]["question"])' "$BRIEF_DECISIONS"
  [ "$status" -eq 0 ]
  [[ "$output" == *"«한» cut"* ]]
}

@test "decisions: a no-session row due today is listed above older rows, newest first" {
  ask 'Old session?' >/dev/null
  ask 'Old hub?' --no-session --due "$today" >/dev/null
  ask 'Newer session?' >/dev/null
  sleep 0.01
  ask 'New hub?' --no-session --due "$today" >/dev/null
  run python3 "$BRIEF" decisions --json
  python3 - "$output" <<'PY'
import json,sys
q=[r["question"] for r in json.loads(sys.argv[1])["rows"]]
assert q==["New hub?","Old hub?","Old session?","Newer session?"], q
PY
  run python3 "$BRIEF" decisions
  [[ "${lines[1]}" == *'New hub?'* ]]
}

@test "ask: a title that opens with a bare demonstrative warns on stderr and is still recorded; stdout stays JSON" {
  run --separate-stderr ask '이 판정을 Comment로 게시할까요?'
  [ "$status" -eq 0 ]
  [[ "$stderr" == *"경고: 질문 제목이 지시어로 시작해 혼자 읽히지 않습니다"*"이 판정을 Comment로 게시할까요?"* ]] || false
  printf '%s' "$output" | python3 -c 'import json,sys; assert json.load(sys.stdin)[0]["question"]=="이 판정을 Comment로 게시할까요?"'
  for q in '이걸 지금 고칠까요?' '그 결정을 되돌릴까요?' 'This one first?' '**that** later?'; do
    run --separate-stderr ask "$q"
    [ "$status" -eq 0 ]
    [[ "$stderr" == *"경고: 질문 제목이 지시어로"* ]] || { echo "no warning: $q"; false; }
  done
}

@test "ask: an ordinary title does not warn" {
  for q in 'heimdallr #13 리뷰 판정을 Comment로 게시할까요?' '이번 주 배포를 미룰까요?' '그리고 이유는?' 'Thisbe first?' '이미 고친 버그를 닫을까요?'; do
    run --separate-stderr ask "$q"
    [ "$status" -eq 0 ]
    [ -z "$stderr" ] || { echo "warned: $q: $stderr"; false; }
  done
}
