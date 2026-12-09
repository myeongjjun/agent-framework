#!/usr/bin/env bats
# brief report: sessions reach the desk without carrying its panel id (ADR-007).
# The desk is looked up at send time, the sender is named by its session title, and a report
# the desk never read as a message comes back through `brief patrol --read`.

BRIEF="$BATS_TEST_DIRNAME/../cmux/brief"
A=AAAA-PANEL
DESK=DESK-PANEL

setup() {
  export HOME="$BATS_TEST_TMPDIR/home"
  export XDG_DATA_HOME="$HOME/.local/share"   # sib state is read from here: never the runner's own
  mkdir -p "$HOME/bin" "$HOME/.cache/cmux"
  export BRIEF_CMUX="$HOME/bin/cmux" BRIEF_DESK_PANEL="$DESK" BRIEF_PATROL_MIN=0 CMUX_PANEL_ID="$A"
  export STUB="$HOME/stub"; mkdir -p "$STUB"
  cat > "$STUB/current.json" <<EOF
{"items":[{"label":"Task A","cwd":"$HOME","agents":[{"kind":"claude","state":"idle","session_id":"sid-a","last_activity_at":"2026-11-19T02:10:00Z"}],"projections":[{"panel_id":"$A","workspace_id":"W1"}]}]}
EOF
  echo '{"messages":[]}' > "$STUB/inbox.json"
  cat > "$BRIEF_CMUX" <<'EOF'
#!/usr/bin/env bash
printf 'cmux' >> "$STUB/calls"; printf ' [%s]' "$@" >> "$STUB/calls"; echo >> "$STUB/calls"
case "$1 $2" in
  "current --json") cat "$STUB/current.json" ;;
  "agent inbox") cat "$STUB/inbox.json" ;;
  "agent message")
    [ -n "${STUB_SEND_KILL:-}" ] && kill -9 $PPID  # the reporting session dies mid-send
    [ -n "${STUB_SEND_FAIL:-}" ] && { echo "Error: not_found" >&2; exit 1; }
    echo '{"id":"m1","state":"queued"}' ;;
  "list-workspaces --json") echo '{"workspaces":[]}' ;;
  "rpc agent.message.mark_read") echo "$3" > "$STUB/marked"; python3 -c 'import json,sys; print(json.dumps({"read": json.loads(sys.argv[1])["ids"]}))' "$3" ;;
  *) : ;;
esac
EOF
  chmod +x "$BRIEF_CMUX"
}

inbox() {  # $1 recipient, $2 state, $3 read_at (null or a number)
  echo "{\"messages\":[{\"id\":\"m1\",\"recipient_surface_id\":\"$1\",\"state\":\"$2\",\"read_at\":$3}]}" > "$STUB/inbox.json"
}

@test "report: sent to the desk found now, named by the session title, panel in the trailer" {
  run python3 "$BRIEF" report "done-report: ready"
  [ "$status" -eq 0 ]
  [[ "$output" == *"데스크에 보냄"* ]] || false
  grep -qF "[agent] [message] [$DESK] [--from] [Task A]" "$STUB/calls"
  grep -qF "— from: Task A (panel $A)" "$STUB/calls"
  grep -q '"msg": "m1"' "$HOME/.cache/cmux/brief-reports.jsonl"
}

@test "report: the desk read the message, so patrol --read does not repeat it" {
  python3 "$BRIEF" report "done-report: ready"
  inbox "$DESK" read 1795060000
  run python3 "$BRIEF" patrol --read
  [ "$status" -eq 0 ]
  [[ "$output" != *'"ev":"report"'* ]] || false
  [ ! -s "$HOME/.cache/cmux/brief-reports.jsonl" ]
}

@test "report: still queued for the current desk is held, not delivered twice" {
  python3 "$BRIEF" report "done-report: ready"
  inbox "$DESK" queued null
  run python3 "$BRIEF" patrol --read
  [[ "$output" != *'"ev":"report"'* ]] || false
  [ -s "$HOME/.cache/cmux/brief-reports.jsonl" ]
}

@test "report: no desk open — recorded, and the next desk gets it from patrol --read" {
  unset BRIEF_DESK_PANEL
  run python3 "$BRIEF" report "done-report: not-ready"
  [ "$status" -eq 0 ]
  [[ "$output" == *"바로 못 보냄"* ]] || false
  ! grep -q "\[agent\] \[message\]" "$STUB/calls" || false
  export BRIEF_DESK_PANEL="$DESK"
  run python3 "$BRIEF" patrol --read
  [[ "$output" == *'"ev":"report"'*'"report":"done-report: not-ready"'* ]] || false
  [ ! -s "$HOME/.cache/cmux/brief-reports.jsonl" ]
}

@test "report: queued to a desk that has since closed comes back to the new desk" {
  BRIEF_DESK_PANEL=OLD-DESK python3 "$BRIEF" report "done-report: ready"
  inbox OLD-DESK queued null
  run python3 "$BRIEF" patrol --read
  [[ "$output" == *'"ev":"report"'*'"title":"Task A"'* ]]
}

@test "report: send refused — recorded for patrol" {
  STUB_SEND_FAIL=1 run python3 "$BRIEF" report "done-report: ready"
  [ "$status" -eq 0 ]
  [[ "$output" == *"바로 못 보냄"* ]] || false
  run python3 "$BRIEF" patrol --read
  [[ "$output" == *'"ev":"report"'* ]]
}

@test "report: recorded before anything else — a session killed while sending still leaves its report" {
  # ADR-007: the report is appended before the send, so an abort mid-send loses nothing.
  STUB_SEND_KILL=1 run python3 "$BRIEF" report "done-report: ready"
  [ "$status" -ne 0 ]
  grep -qF '"text": "done-report: ready"' "$HOME/.cache/cmux/brief-reports.jsonl"
  run python3 "$BRIEF" patrol --read
  [[ "$output" == *'"ev":"report"'*'"report":"done-report: ready"'* ]]
}

@test "report: the session lookup fails — the report is still recorded" {
  echo 'not json' > "$STUB/current.json"
  run python3 "$BRIEF" report "done-report: ready"
  grep -qF '"text": "done-report: ready"' "$HOME/.cache/cmux/brief-reports.jsonl"
}

@test "patrol: one broken line in the report file does not lose the other reports" {
  local f="$HOME/.cache/cmux/brief-reports.jsonl"
  echo '{"at":1,"panel":"P1","title":"T1","text":"done-report: first"}' > "$f"
  echo '{"at":2,"panel":"P2","tit' >> "$f"
  echo '{"at":3,"panel":"P3","title":"T3","text":"done-report: third"}' >> "$f"
  run python3 "$BRIEF" patrol --read
  [ "$status" -eq 0 ]
  [[ "$output" == *'"report":"done-report: first"'* ]] || false
  [[ "$output" == *'"report":"done-report: third"'* ]] || false
  [[ "$output" == *'"tit'* ]] || false  # the broken line reaches the desk as it is
  [ ! -s "$f" ]
}

@test "patrol: a read whose output fails loses no note or report" {
  python3 "$BRIEF" note "a side finding"
  unset BRIEF_DESK_PANEL
  python3 "$BRIEF" report "done-report: ready"
  export BRIEF_DESK_PANEL="$DESK"
  # stdout is a pipe whose reader is already gone: every write fails (EPIPE).
  run python3 -c 'import os,subprocess,sys
r,w=os.pipe(); os.close(r)
sys.exit(subprocess.run([sys.executable,sys.argv[1],"patrol","--read"],stdout=w,stderr=subprocess.DEVNULL).returncode)' "$BRIEF"
  [ "$status" -ne 0 ]
  run python3 "$BRIEF" patrol --read
  [[ "$output" == *'"ev":"note"'*'"note":"a side finding"'* ]] || false
  [[ "$output" == *'"ev":"report"'*'"report":"done-report: ready"'* ]]
}

@test "report: empty text is refused" {
  run python3 "$BRIEF" report "  "
  [ "$status" -ne 0 ]
}

@test "done-request: tells the session to answer with brief report, no desk id in the text" {
  # The session's own pane: request_close prints the text instead of typing it into the pane.
  # Done-requests left in an input box for days used to point at a desk that had since closed.
  run python3 "$BRIEF" done here
  [[ "$output" == *'brief report "<reply>"'* ]] || false
  [[ "$output" != *"$DESK"* ]]
}

@test "patrol: a new desk's first read retires unread messages the previous desks sent, nothing else" {
  echo '{"snap":{},"pending":{},"notified":0,"desk":"old-desk-b"}' > "$HOME/.cache/cmux/brief-patrol.json"
  cat > "$STUB/inbox.json" <<EOF
{"messages":[
 {"id":"t1","sender_surface_id":"OLD-DESK-A","recipient_surface_id":"S1","state":"queued","read_at":null,"body":"a test, reply with --reply-to"},
 {"id":"r0","sender_surface_id":"OLD-DESK-A","recipient_surface_id":"S2","state":"read","read_at":5,"body":"done-request: earlier"},
 {"id":"t2","sender_surface_id":"OLD-DESK-B","recipient_surface_id":"S1","state":"delivered","read_at":null,"body":"hand-written notice"},
 {"id":"k1","sender_surface_id":"S9","recipient_surface_id":"S1","state":"queued","read_at":null,"body":"peer message"},
 {"id":"k2","sender_surface_id":"OLD-DESK-A","recipient_surface_id":"$DESK","state":"queued","read_at":null,"body":"to the desk now"}]}
EOF
  CMUX_PANEL_ID="$DESK" run python3 "$BRIEF" patrol --read
  [ "$status" -eq 0 ]
  [ "$(cat "$STUB/marked")" = '{"ids": ["t1", "t2"]}' ]
  [[ "$output" == *'"ev":"retired","count":2'* ]] || false
  rm "$STUB/marked"
  CMUX_PANEL_ID="$DESK" run python3 "$BRIEF" patrol --read
  [ ! -e "$STUB/marked" ]
}

two_desks() {  # two ☀ workspaces, each with an orch session in the desk folder: FIRST (older) and SECOND
  unset BRIEF_DESK_PANEL
  local d="$HOME/.local/share/cmux/desk"
  cat > "$STUB/current.json" <<EOF2
{"items":[
 {"label":"orch","cwd":"$d","agents":[{"kind":"claude","state":"idle","session_id":"sid-2","last_activity_at":"2026-11-26T00:00:09Z"}],"projections":[{"panel_id":"SECOND","workspace_id":"WS2"}]},
 {"label":"orch","cwd":"$d","agents":[{"kind":"claude","state":"idle","session_id":"sid-1","last_activity_at":"2026-11-26T00:00:01Z"}],"projections":[{"panel_id":"FIRST","workspace_id":"WS1"}]},
 {"label":"Task A","cwd":"$HOME","agents":[{"kind":"claude","state":"idle","session_id":"sid-a","last_activity_at":"2026-11-26T00:00:05Z"}],"projections":[{"panel_id":"$A","workspace_id":"W1"}]}]}
EOF2
  cat > "$HOME/bin/cmux-ws" <<'EOF2'
#!/usr/bin/env bash
case "$1 $2" in
  "list-windows ") echo "* 1: win-1" ;;
  "rpc workspace.list") echo '{"workspaces":[{"id":"WS1","title":"☀ Desk 11-26"},{"id":"WS2","title":"☀ Desk 11-26"},{"id":"W1","title":"work"}]}' ;;
  *) exec "$STUB/../bin/cmux-base" "$@" ;;
esac
EOF2
  mv "$BRIEF_CMUX" "$HOME/bin/cmux-base"; mv "$HOME/bin/cmux-ws" "$BRIEF_CMUX"; chmod +x "$BRIEF_CMUX"
}

@test "patrol: a second desk cannot take the open desk's patrol lines or reports" {
  two_desks
  echo '{"snap":{},"pending":{},"notified":0,"desk":"first"}' > "$HOME/.cache/cmux/brief-patrol.json"  # the open desk read patrol before
  echo '{"panel":"P9","title":"Task B","text":"look at x"}' > "$HOME/.cache/cmux/brief-notes.jsonl"
  STUB_SEND_FAIL=1 python3 "$BRIEF" report "done-report: ready"   # recorded for patrol
  # a second desk starts (e.g. a test of the morning launch path) and runs its morning step 1
  CMUX_PANEL_ID=SECOND run python3 "$BRIEF" patrol --read
  [ "$status" -eq 3 ]
  [[ "$output" == *"panel FIRST"* ]] || false
  [[ "$output" != *'"ev":'* ]] || false
  # reports and `brief desk` still go to the open desk
  run python3 "$BRIEF" desk
  [ "$output" = "FIRST" ]
  # the open desk's read gets the lines untouched
  CMUX_PANEL_ID=FIRST run python3 "$BRIEF" patrol --read
  [ "$status" -eq 0 ]
  [[ "$output" == *'"ev":"note"'*'"note":"look at x"'* ]] || false
  [[ "$output" == *'"ev":"report"'*'"report":"done-report: ready"'* ]]
}

@test "patrol: when the open desk has closed, the new desk takes over patrol" {
  two_desks
  echo '{"snap":{},"pending":{},"notified":0,"desk":"gone-desk"}' > "$HOME/.cache/cmux/brief-patrol.json"
  sed -i.bak '/"panel_id":"SECOND"/d' "$STUB/current.json" && rm -f "$STUB/current.json.bak"
  CMUX_PANEL_ID=FIRST run python3 "$BRIEF" patrol --read
  [ "$status" -eq 0 ]
  run python3 "$BRIEF" desk
  [ "$output" = "FIRST" ]
}

started() {  # $1 session id, $2 ISO time of its first transcript line
  mkdir -p "$HOME/.claude/projects/desk"
  echo "{\"type\":\"user\",\"timestamp\":\"$2\"}" > "$HOME/.claude/projects/desk/$1.jsonl"
}

@test "desk: with two desks and no patrol owner yet, the desk that started first is the desk" {
  two_desks  # SECOND has the more recent activity, so sessions() lists it first
  started sid-1 2026-11-26T00:00:00Z
  started sid-2 2026-11-26T00:00:02Z
  run python3 "$BRIEF" desk
  [ "$output" = "FIRST" ]
  CMUX_PANEL_ID=SECOND run python3 "$BRIEF" patrol --read
  [ "$status" -eq 3 ]
  [[ "$output" == *"panel FIRST"* ]] || false
  # the rule is start time, not activity or panel id: when SECOND started first, SECOND is the desk
  started sid-1 2026-11-26T00:00:03Z
  run python3 "$BRIEF" desk
  [ "$output" = "SECOND" ]
}

@test "note: a note longer than 100 characters reaches the desk and the event log whole" {
  long="brief desk_candidates: with two desks and no patrol owner yet, the pick falls to the most recently active one (sessions() order), not the older desk"
  [ ${#long} -gt 100 ]
  run python3 "$BRIEF" note "$long"
  [ "$status" -eq 0 ]
  grep -qF "\"text\": \"$long\"" "$HOME/.cache/cmux/brief-events.jsonl"
  CMUX_PANEL_ID="$DESK" run python3 "$BRIEF" patrol --read
  [[ "$output" == *"\"note\":\"$long\""* ]]
}

# /collab workers (sib spawn --worktree) report to the pane that spawned them, never the desk.
collab_worker() {  # a git worktree sib manages, its state naming the spawner surface:5
  export XDG_DATA_HOME="$HOME/xdg"; WT="$HOME/wt"
  mkdir -p "$XDG_DATA_HOME/sib/state" "$WT/sub"
  git -C "$WT" init -q
  printf '%s\n' slug=w-claude agent=claude surface=surface:90 "worktree=$WT" worktree_managed=1 \
    spawner_surface=surface:5 > "$XDG_DATA_HOME/sib/state/w-claude.env"
}

@test "report: a collab worker's report goes to its caller only, not to the desk or the desk's file" {
  collab_worker; cd "$WT/sub"
  run python3 "$BRIEF" report "done-report: ready"
  [ "$status" -eq 0 ]
  [[ "$output" == *"호출 세션(surface:5)에 보냄"* ]] || false
  grep -qF "[agent] [message] [surface:5] [--from] [Task A]" "$STUB/calls"
  ! grep -qF "[$DESK]" "$STUB/calls" || false
  [ ! -s "$HOME/.cache/cmux/brief-reports.jsonl" ]
}

@test "report: a collab worker whose caller is gone falls back to the desk, and is kept for patrol --read" {
  collab_worker; cd "$WT"
  STUB_SEND_FAIL=1 run python3 "$BRIEF" report "done-report: ready"
  [ "$status" -eq 0 ]
  [[ "$output" == *"호출 세션(surface:5)에 못 보냄"* ]] || false
  grep -qF "[agent] [message] [$DESK]" "$STUB/calls"
  run python3 "$BRIEF" patrol --read
  [[ "$output" == *'"ev":"report"'*'"report":"done-report: ready"'* ]] || false
}

@test "report: a desk-spawned sib/<slug> worker reports to the desk open now, not to the handed-over desk" {
  collab_worker; cd "$WT"
  echo '{"surface:5": true}' > "$HOME/.cache/cmux/brief-desk-refs.json"   # surface:5 was a desk, since handed over
  run python3 "$BRIEF" report "done-report: ready"
  [ "$status" -eq 0 ]
  [[ "$output" == *"데스크에 보냄"* ]] || false
  grep -qF "[agent] [message] [$DESK] [--from] [Task A]" "$STUB/calls"
  ! grep -qF "[surface:5]" "$STUB/calls" || false
  grep -qE '"to": ?"desk"' "$HOME/.cache/cmux/brief-ledger.jsonl"
}

@test "report: a plain sib sibling (no worktree) still reports to the desk" {
  collab_worker; sed -i.bak 's/^worktree_managed=1/worktree_managed=0/' "$XDG_DATA_HOME/sib/state/w-claude.env"
  cd "$WT"
  run python3 "$BRIEF" report "done-report: ready"
  [ "$status" -eq 0 ]
  grep -qF "[agent] [message] [$DESK]" "$STUB/calls"
}
