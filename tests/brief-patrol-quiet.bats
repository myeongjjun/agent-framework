#!/usr/bin/env bats
# brief patrol: changes the desk caused itself do not wake it (they wait for the next read),
# a long-idle or scheduled desk is handed over instead of messaged, and `brief desk-usage`
# measures desk token use per day.

BRIEF="$BATS_TEST_DIRNAME/../cmux/brief"
A=AAAA-PANEL
DESK=DESK-PANEL

setup() {
  export HOME="$BATS_TEST_TMPDIR/home"
  export XDG_DATA_HOME="$HOME/.local/share"
  mkdir -p "$HOME/bin" "$HOME/.cache/cmux" "$HOME/desk/Desk"
  export BRIEF_CMUX="$HOME/bin/cmux" BRIEF_DESK_PANEL="$DESK" BRIEF_PATROL_MIN=0 BRIEF_DESK_DIR="$HOME/desk"
  export BRIEF_SIB_STATE="$HOME/sib-state" BRIEF_MORNING="$HOME/bin/morning" BRIEF_HANDOVER_IDLE_MIN=0
  export BRIEF_TRANSCRIPT_WAIT=0
  mkdir -p "$BRIEF_SIB_STATE"
  export STUB="$HOME/stub"; mkdir -p "$STUB"
  echo '{"messages":[]}' > "$STUB/inbox.json"
  cat > "$BRIEF_CMUX" <<'EOF'
#!/usr/bin/env bash
printf 'cmux' >> "$STUB/calls"; printf ' [%s]' "$@" >> "$STUB/calls"; echo >> "$STUB/calls"
case "$1 $2" in
  "current --json") cat "$STUB/current.json" ;;
  "agent inbox") cat "$STUB/inbox.json" ;;
  "agent message") echo '{"id":"m1","state":"queued"}' ;;
  "list-windows "*) echo "* 1: win-1" ;;
  "rpc workspace.list") echo '{"workspaces":[{"id":"W1"}]}' ;;
  "rpc surface.list") cat "$STUB/surfaces.json" 2>/dev/null || echo '{"surfaces":[]}' ;;
  *) : ;;
esac
EOF
  chmod +x "$BRIEF_CMUX"
  cat > "$BRIEF_MORNING" <<'EOF'
#!/usr/bin/env bash
echo "$* reason=$MORNING_BRIEF_HANDOVER" >> "$STUB/morning"
EOF
  chmod +x "$BRIEF_MORNING"
  current
}

current() {  # $1: state of session A (default idle)
  cat > "$STUB/current.json" <<EOF
{"items":[
 {"label":"Task A","cwd":"$HOME","agents":[{"kind":"claude","state":"${1:-idle}","session_id":"sid-a","last_activity_at":"2026-12-07T02:10:00Z"}],"projections":[{"panel_id":"$A","workspace_id":"W1"}]},
 {"label":"orch","cwd":"$HOME/desk","agents":[{"kind":"claude","state":"idle","session_id":"sid-desk","last_activity_at":"2026-12-07T02:00:00Z"}],"projections":[{"panel_id":"$DESK","workspace_id":"WD"}]}
]}
EOF
}

seed() {  # patrol state: the desk has read once; $1 = JSON object of pending events
  python3 - "$1" "$A" "$HOME" <<'EOF'
import json, os, sys
pending, a, home = json.loads(sys.argv[1]), sys.argv[2], sys.argv[3]
snap = {a: {"state": "idle", "at": "2026-12-07T02:10:00Z", "title": "Task A", "cwd": home, "agent": "claude", "session": "sid-a"}}
json.dump({"snap": snap, "pending": pending, "notified": 0, "desk": "desk-panel", "reconciled": 9e12},
          open(os.path.join(home, ".cache/cmux/brief-patrol.json"), "w"))
EOF
}

woke() { grep -qi "\[agent\] \[message\] \[$DESK\] \[--from\] \[orch-patrol\]" "$STUB/calls" 2>/dev/null; }

@test "patrol: a close the desk reviewed does not wake the desk, and still reaches the next read" {
  seed '{"X:closed":{"panel":"X","title":"Done task","what":"closed","at":1,"verified":"checked"}}'
  run python3 "$BRIEF" patrol
  [ "$status" -eq 0 ]
  ! woke || false
  run python3 "$BRIEF" patrol --read
  [[ "$output" == *'"ev":"closed"'*'"verified":"checked"'* ]] || false
}

@test "patrol: a close nobody reviewed wakes the desk" {
  seed '{"X:closed":{"panel":"X","title":"User closed","what":"closed","at":1,"check":{"unpushed":2}}}'
  run python3 "$BRIEF" patrol
  woke
}

@test "patrol: the desk's own record change does not wake it; another session's does" {
  seed '{"decision:e1":{"event_id":"e1","what":"decision_changed","at":1,"panel":"","title":"q","id":"a1","by_desk":true}}'
  python3 "$BRIEF" patrol
  ! woke || false
  seed '{"decision:e2":{"event_id":"e2","what":"decision_changed","at":1,"panel":"","title":"q","id":"a2"}}'
  python3 "$BRIEF" patrol
  woke
}

@test "patrol: a record change made from the desk pane is marked by_desk" {
  seed '{}'
  CMUX_PANEL_ID="$DESK" run python3 "$BRIEF" ask --no-session "push it?" --option go --option hold --recommendation go
  [ "$status" -eq 0 ]
  grep -q '"by_desk": true' "$HOME/.local/share/cmux/decisions.json"
  CMUX_PANEL_ID="$A" python3 "$BRIEF" ask --no-session "other?" --option a --option b --recommendation a --due 2999-01-01
  [ "$(grep -o '"by_desk": true' "$HOME/.local/share/cmux/decisions.json" | wc -l)" -eq 1 ]
}

notified() {  # the desk was last woken $1 seconds ago
  python3 - "$HOME/.cache/cmux/brief-patrol.json" "$1" <<'EOF'
import json, sys, time
st = json.load(open(sys.argv[1])); st["notified"] = int(time.time()) - int(sys.argv[2])
json.dump(st, open(sys.argv[1], "w"))
EOF
}

@test "ask: a no-session decision due today wakes the desk at once, inside the 10-minute limit" {
  seed '{}'
  notified 120
  BRIEF_PATROL_MIN=10 run python3 "$BRIEF" ask --no-session "hub mail: approve?" --option yes --option no \
    --recommendation yes --due "$(date +%F)"
  [ "$status" -eq 0 ]
  woke
}

@test "ask: a session question keeps the 10-minute pacing; one with a later due date or in the backlog does not wake" {
  seed '{}'
  notified 120
  CMUX_PANEL_ID="$A" BRIEF_PATROL_MIN=10 python3 "$BRIEF" ask "session q?" --option a --recommendation a >/dev/null
  BRIEF_PATROL_MIN=10 python3 "$BRIEF" ask --no-session "later?" --option a --recommendation a --due 2999-01-01 >/dev/null
  BRIEF_PATROL_MIN=10 python3 "$BRIEF" backlog add "some day?" --option a --recommendation a >/dev/null
  ! woke || false
  BRIEF_PATROL_MIN=10 python3 "$BRIEF" patrol
  ! woke || false
}

@test "ask --order: an order wakes the desk at once and reaches it in the patrol row, never typed into its input" {
  seed '{}'
  notified 120
  BRIEF_PATROL_MIN=10 run python3 "$BRIEF" ask --no-session --order "widgethub read x1" \
    "hub arrival (auto mode)" --option run --recommendation run
  [ "$status" -eq 0 ]
  woke
  ! grep -q '\[send\]' "$STUB/calls" || false
  run python3 "$BRIEF" patrol --read
  [[ "$output" == *'"ev":"decision_changed"'*'"order":"widgethub read x1"'* ]] || false
  run python3 "$BRIEF" ask --order "x" "session order?" --option a --recommendation a
  [ "$status" -ne 0 ]
}

@test "patrol: a pending no-session decision due today wakes after 1 minute, not 10" {
  seed '{"decision:e3":{"event_id":"e3","what":"decision_changed","at":1,"panel":"","title":"q","id":"a3","external":true}}'
  notified 30
  BRIEF_PATROL_MIN=10 python3 "$BRIEF" patrol
  ! woke || false
  notified 61
  BRIEF_PATROL_MIN=10 python3 "$BRIEF" patrol
  woke
}

@test "patrol: closing the previous desk's pane is quiet" {
  python3 - "$A" "$HOME" <<'EOF'
import json, os, sys
a, home = sys.argv[1], sys.argv[2]
snap = {a: {"state": "idle", "at": "2026-12-07T02:10:00Z", "title": "Task A", "cwd": home, "agent": "claude", "session": "sid-a"},
        "OLD-DESK": {"state": "idle", "at": "x", "title": "orch", "cwd": "~/desk", "agent": "claude", "session": "sid-old"}}
json.dump({"snap": snap, "pending": {}, "notified": 0, "desk": "desk-panel", "reconciled": 9e12},
          open(os.path.join(home, ".cache/cmux/brief-patrol.json"), "w"))
EOF
  python3 "$BRIEF" patrol
  ! woke || false
  run python3 "$BRIEF" patrol --read
  [[ "$output" == *'"ev":"closed"'*'"title":"orch"'* ]] || false
}

@test "patrol: a session the desk started is quiet; one the user started wakes" {
  printf 'slug=w1\nsurface=surface:11\nspawner_surface=surface:99\n' > "$BRIEF_SIB_STATE/w1.env"
  echo "{\"surfaces\":[{\"ref\":\"surface:11\",\"id\":\"$A\"},{\"ref\":\"surface:99\",\"id\":\"$DESK\"}]}" > "$STUB/surfaces.json"
  seed "{\"$A:new\":{\"panel\":\"$A\",\"title\":\"Task A\",\"what\":\"new\",\"at\":1}}"
  python3 "$BRIEF" patrol
  ! woke || false
  rm "$BRIEF_SIB_STATE/w1.env"
  python3 "$BRIEF" patrol
  woke
}

@test "patrol: a finished turn still wakes the desk" {
  seed '{}'
  current working
  python3 - "$A" "$HOME" <<'EOF'
import json, os, sys
p = os.path.join(sys.argv[2], ".cache/cmux/brief-patrol.json"); st = json.load(open(p))
st["snap"][sys.argv[1]]["state"] = "working"; json.dump(st, open(p, "w"))
EOF
  current idle
  python3 "$BRIEF" patrol
  woke
}

@test "patrol: \`brief note\` wakes the desk through the handover check without crashing" {
  # Regression: the note path reached handover_due() and died with NameError, so the desk was never woken.
  seed '{}'
  CMUX_PANEL_ID="$A" run python3 "$BRIEF" note "found a bug elsewhere"
  [ "$status" -eq 0 ]
  [[ "$output" != *Traceback* ]] || false
  woke
  run python3 "$BRIEF" patrol
  [ "$status" -eq 0 ]
  run python3 "$BRIEF" patrol --read
  [[ "$output" == *'"ev":"note"'*'found a bug elsewhere'* ]] || false
}

wait_morning() {  # the handover starts morning-brief in the background: wait for its line, up to 15s
  local i
  for ((i = 0; i < 150; i++)); do
    grep -q -- "$1" "$STUB/morning" 2>/dev/null && return 0
    sleep 0.1
  done
  grep -q -- "$1" "$STUB/morning"
}

desk_transcript() {  # $1: minutes since the desk's last turn
  mkdir -p "$HOME/.claude/projects/p"
  printf '{"type":"assistant","message":{"id":"x","content":[{"type":"text","text":"ok"}]}}\n' > "$HOME/.claude/projects/p/sid-desk.jsonl"
  touch -t "$(date -v-"$1"M +%Y%m%d%H%M.%S 2>/dev/null || date -d "-$1 min" +%Y%m%d%H%M.%S)" "$HOME/.claude/projects/p/sid-desk.jsonl"
}

@test "handover: a wake that finds the desk idle past the limit hands over instead of messaging" {
  export BRIEF_HANDOVER_IDLE_MIN=50
  desk_transcript 70
  seed '{"X:closed":{"panel":"X","title":"User closed","what":"closed","at":1,"check":{"unpushed":2}}}'
  python3 "$BRIEF" patrol
  wait_morning "--handover reason=idle"
  ! woke || false
  python3 "$BRIEF" handover --status | grep -q '"old_desk": "desk-panel"'
  run python3 "$BRIEF" patrol --read
  [[ "$output" == *'"ev":"closed"'* ]] || false
}

@test "handover: a desk active recently is messaged as before" {
  export BRIEF_HANDOVER_IDLE_MIN=50
  desk_transcript 5
  seed '{"X:closed":{"panel":"X","title":"User closed","what":"closed","at":1,"check":{"unpushed":2}}}'
  python3 "$BRIEF" patrol
  woke
  [ ! -e "$STUB/morning" ]
}

@test "handover: a scheduled handover runs once the desk has settled, with its note" {
  desk_transcript 5
  printf 'morning report text\n' | python3 "$BRIEF" handover --reason morning -
  python3 "$BRIEF" handover --status | grep -q '"pending": true'
  seed '{"X:closed":{"panel":"X","title":"User closed","what":"closed","at":1,"check":{"unpushed":2}}}'
  python3 "$BRIEF" patrol
  wait_morning "--handover reason=morning"
  printf '# Desk 12-07\n**지금**: x\n\n## 결정 필요\n- q\n\n## 타임라인 (최신이 위)\n- old line\n' > "$HOME/desk/Desk/261207.md"
  run python3 "$BRIEF" handover --show
  [[ "$output" == *"morning report text"* ]] || false
  [[ "$output" == *"## 결정 필요"* ]] || false
  [[ "$output" != *"old line"* ]] || false
}

@test "handover: a scheduled handover waits while the desk is fresh" {
  export BRIEF_HANDOVER_SETTLE_MIN=3
  desk_transcript 1
  python3 "$BRIEF" handover --reason morning
  seed '{"X:closed":{"panel":"X","title":"User closed","what":"closed","at":1,"check":{"unpushed":2}}}'
  python3 "$BRIEF" patrol
  woke
  [ ! -e "$STUB/morning" ]
}

@test "desk-usage: counts only desk transcripts of the day, by trigger kind" {
  P="$HOME/.claude/projects/$(echo "$HOME/desk" | sed 's/[^A-Za-z0-9]/-/g')"
  mkdir -p "$P"
  day=$(python3 -c 'import time; print(time.strftime("%Y-%m-%d", time.localtime(time.time() - 5*3600)))')
  ts=$(python3 -c 'import datetime; print(datetime.datetime.now(datetime.timezone.utc).strftime("%Y-%m-%dT%H:%M:%S.000Z"))')
  u() { echo "{\"type\":\"assistant\",\"timestamp\":\"$ts\",\"message\":{\"id\":\"$1\",\"model\":\"claude-fable-5-2\",\"content\":[],\"usage\":{\"input_tokens\":0,\"cache_read_input_tokens\":$2,\"cache_creation_input_tokens\":$3,\"output_tokens\":$4,\"cache_creation\":{\"ephemeral_1h_input_tokens\":$3}}}}"; }
  {
    echo '{"type":"agent-setting","agentSetting":"orch"}'
    echo "{\"type\":\"user\",\"timestamp\":\"$ts\",\"message\":{\"content\":\"아침 브리핑 시작.\"}}"
    u m1 0 1000000 1000
    u m1 0 1000000 1000
    echo "{\"type\":\"user\",\"timestamp\":\"$ts\",\"message\":{\"content\":\"[cmux agent message] from orch-patrol --- patrol 3 ---\"}}"
    u m2 1000000 0 1000
  } > "$P/desk1.jsonl"
  {
    echo '{"type":"agent-setting","agentSetting":"orch"}'
    echo "{\"type\":\"user\",\"timestamp\":\"$ts\",\"message\":{\"content\":\"[desk-handover] 데스크 인계 시작.\"}}"
    u h1 0 50000 100
  } > "$P/desk2.jsonl"
  { echo "{\"type\":\"user\",\"timestamp\":\"$ts\",\"message\":{\"content\":\"hi\"}}"; u o1 5000000 0 0; } > "$P/other.jsonl"
  run python3 "$BRIEF" desk-usage --day "$day" --json
  [ "$status" -eq 0 ]
  python3 - "$output" <<'EOF'
import json, sys
r = json.loads(sys.argv[1])
assert r["desks"] == 2 and r["calls"] == 3 and r["handovers"] == 1, r
assert r["read"] == 1000000 and r["write"] == 1050000, r
assert set(r["kinds"]) == {"morning", "patrol", "handover"}, r["kinds"]
assert r["kinds"]["patrol"]["calls"] == 1
# morning: 1M 1h writes at $16 + 1000 output at $40
assert abs(r["kinds"]["morning"]["cost"] - 16.04) < 0.01, r["kinds"]["morning"]
EOF
}

# --- a pane that waits at a start screen ---------------------------------------
# cmux knows no agent there (no hook has run yet), so the pane was in no list at all.

stuck_pane() {
  export BRIEF_SIB="$HOME/bin/sib"
  cat > "$BRIEF_SIB" <<'EOF'
#!/usr/bin/env bash
[ "$1" = blocked ] || exit 0
echo "$*" >> "$STUB/blocked-args"
[ ! -e "$STUB/blocked-fails" ] || { echo "sib: boom" >&2; exit 1; }
[ ! -e "$STUB/stuck" ] || printf 'BBBB-PANEL@W1\ttrust dialog\n'
EOF
  chmod +x "$BRIEF_SIB"; touch "$STUB/stuck"
  python3 - "$STUB/current.json" "$HOME" <<'EOF'
import json, sys
d = json.load(open(sys.argv[1]))
d["items"].append({"label": "TICKET-1", "cwd": sys.argv[2] + "/old", "agents": [], "projections": [{"panel_id": "BBBB-PANEL", "workspace_id": "W1"}]})
json.dump(d, open(sys.argv[1], "w"))
EOF
  printf 'slug=review-x\nsurface=surface:5\nworkspace=workspace:1\n' > "$BRIEF_SIB_STATE/review-x.env"
  echo '{"surfaces":[{"ref":"surface:5","id":"BBBB-PANEL"}]}' > "$STUB/surfaces.json"
}

@test "patrol: a pane at a trust dialog wakes the desk and reads as blocked with its slug, once an hour" {
  seed '{}'
  stuck_pane
  run python3 "$BRIEF" patrol
  [ "$status" -eq 0 ]
  woke
  run python3 "$BRIEF" patrol --read
  [[ "$output" == *'"ev":"blocked"'*'"title":"TICKET-1","state":"blocked"'*'"blocked":"trust dialog"'*'"slug":"review-x"'* ]] || false
  run python3 "$BRIEF" patrol --read
  [[ "$output" != *'"ev":"blocked"'* ]] || false
  python3 - "$HOME/.cache/cmux/brief-patrol.json" <<'EOF'
import json, sys
st = json.load(open(sys.argv[1])); st["blocked"]["BBBB-PANEL"]["told"] -= 3601; json.dump(st, open(sys.argv[1], "w"))
EOF
  run python3 "$BRIEF" patrol --read
  [[ "$output" == *'"ev":"blocked"'* ]] || false
  rm "$STUB/stuck"
  run python3 "$BRIEF" patrol --read
  [[ "$output" != *'"ev":"blocked"'* ]]
}

@test "sessions: a pane at a trust dialog is listed as blocked, not idle or missing" {
  stuck_pane
  run python3 "$BRIEF" sessions
  [ "$status" -eq 0 ]
  python3 - "$output" <<'EOF'
import json, sys
x = next(x for x in json.loads(sys.argv[1]) if x["panel"] == "BBBB-PANEL")
assert (x["state"], x["blocked"], x["slug"]) == ("blocked", "trust dialog", "review-x"), x
EOF
}

@test "patrol: a failed look at the panes is said, not passed off as no blocked pane" {
  seed '{}'
  stuck_pane; touch "$STUB/blocked-fails"
  run python3 "$BRIEF" patrol --read
  [ "$status" -eq 0 ]
  [[ "$output" == *'"ev":"reconcile_error"'*'sib: boom'* ]]
}

@test "patrol: a pane that already has a conversation is never read for a dialog" {
  seed '{}'
  stuck_pane
  mkdir -p "$HOME/.claude/projects/p"; echo '{}' > "$HOME/.claude/projects/p/sid-a.jsonl"
  run python3 "$BRIEF" patrol
  grep -q "BBBB-PANEL@W1" "$STUB/blocked-args"
  ! grep -q "$A" "$STUB/blocked-args"
}

@test "go: a sib slug finds its pane, before a title that contains it and while the pane is blocked" {
  stuck_pane
  sed -i.bak 's/"label": "Task A"/"label": "about review-x"/' "$STUB/current.json"
  run python3 "$BRIEF" go review-x
  [ "$status" -eq 0 ]
  grep -q '\[focus-panel\] \[--panel\] \[BBBB-PANEL\]' "$STUB/calls"
  rm "$BRIEF_SIB_STATE/review-x.env"
  run python3 "$BRIEF" go review-x
  [ "$output" = "이동: about review-x" ]
}

reopen_setup() {
  stuck_pane; rm "$STUB/stuck"; export BRIEF_START_WAIT=0
  mkdir -p "$HOME/.claude/projects/p"; echo '{}' > "$HOME/.claude/projects/p/sid-a.jsonl"
}

@test "reopen: respawns the pane without a command (the login shell), then resumes the conversation there" {
  reopen_setup
  python3 - "$BRIEF_CMUX" <<'EOF'
import sys
s = open(sys.argv[1]).read().split("case ")[0]
open(sys.argv[1], "w").write(s + """case "$1 $2" in
  "current --json") cat "$STUB/current.json" ;;
  read-screen*) printf '❯ \\n─────────\\n' ;;
esac
""")
EOF
  run python3 "$BRIEF" reopen "Task A"
  [ "$status" -eq 0 ]
  [[ "$output" == "다시 띄움: Task A"* ]] || false
  grep -qxF "cmux [respawn-pane] [--surface] [$A] [--workspace] [W1]" "$STUB/calls"
  grep -qF "[cd $HOME && exec claude --resume sid-a]" "$STUB/calls"
}

@test "reopen: a working session, a pane without a conversation and an unconfirmed start are not passed off as done" {
  reopen_setup
  run python3 "$BRIEF" reopen "Task A"
  [ "$status" -eq 1 ]
  [[ "$output" == *"입력 칸을 확인하지 못했습니다"* ]] || false
  : > "$STUB/calls"
  run python3 "$BRIEF" reopen BBBB-PANEL
  [ "$status" -eq 1 ]
  [[ "$output" == *"대화 기록이 없습니다"* ]] || false
  current working
  run python3 "$BRIEF" reopen "Task A"
  [ "$status" -eq 1 ]
  [[ "$output" == *"일하는 중"* ]] || false
  ! grep -q respawn-pane "$STUB/calls"
}
