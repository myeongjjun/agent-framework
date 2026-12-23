#!/usr/bin/env bats
# brief patrol: a pane that stopped on an API error, was left by a tool, is in no list, or holds an old
# environment reaches the desk as a row. cmux, sib and ps are stubbed; no live pane is touched.

BRIEF="$BATS_TEST_DIRNAME/../cmux/brief"
A=AAAA-PANEL
DESK=DESK-PANEL

setup() {
  export HOME="$BATS_TEST_TMPDIR/home" STUB="$BATS_TEST_TMPDIR/stub"
  export XDG_DATA_HOME="$HOME/.local/share"
  mkdir -p "$HOME/bin" "$HOME/.cache/cmux" "$HOME/desk/Desk" "$HOME/.claude/projects/p" "$HOME/.config/cmux" "$STUB"
  export BRIEF_CMUX="$HOME/bin/cmux" BRIEF_SIB="$HOME/bin/sib" BRIEF_PS="$HOME/bin/ps" SHELL="$HOME/bin/shell"
  export BRIEF_DESK_PANEL="$DESK" BRIEF_DESK_DIR="$HOME/desk" BRIEF_SIB_STATE="$HOME/sib-state"
  export BRIEF_PATROL_MIN=0 BRIEF_RECONCILE_MIN=0 BRIEF_HANDOVER_IDLE_MIN=0 BRIEF_TRANSCRIPT_WAIT=0
  export BRIEF_DECISIONS="$HOME/decisions.json"
  mkdir -p "$BRIEF_SIB_STATE"
  cat > "$BRIEF_CMUX" <<'EOF'
#!/usr/bin/env bash
printf 'cmux' >> "$STUB/calls"; printf ' [%s]' "$@" >> "$STUB/calls"; echo >> "$STUB/calls"
case "$1 $2" in
  "current --json") cat "$STUB/current.json" ;;
  "agent inbox") echo '{"messages":[]}' ;;
  "agent message") echo '{"id":"m1","state":"queued"}' ;;
  "list-windows "*) echo "* 1: win-1" ;;
  "rpc workspace.list") echo '{"workspaces":[{"id":"W1"}]}' ;;
  "rpc surface.list") echo '{"surfaces":[{"ref":"surface:5","id":"AAAA-PANEL"}]}' ;;
esac
EOF
  printf '#!/bin/sh\nexit 0\n' > "$BRIEF_SIB"
  cat > "$BRIEF_PS" <<'EOF'
#!/bin/sh
case "$*" in *axEww*) f=ps-env ;; *) f=ps-args ;; esac
[ ! -e "$STUB/$f" ] || cat "$STUB/$f"
EOF
  cat > "$SHELL" <<EOF
#!/bin/sh
[ ! -e "$STUB/shell-fails" ] || exit 3
echo "TERM=dumb"
EOF
  chmod +x "$HOME"/bin/*
  T="$HOME/.claude/projects/p/sid-a.jsonl"
  pane working 90
  echo '{"snap":{},"pending":{},"notified":0,"desk":"desk-panel"}' > "$HOME/.cache/cmux/brief-patrol.json"
}

pane() {  # $1: the state cmux gives session A, $2: minutes since its last activity, $3: agent kind
  cat > "$STUB/current.json" <<EOF
{"items":[
 {"label":"Task A","cwd":"$HOME","agents":[{"kind":"${3:-claude}","state":"$1","session_id":"sid-a","last_activity_at":"$(ago "$2")"}],"projections":[{"panel_id":"$A","workspace_id":"W1"}]},
 {"label":"orch","cwd":"$HOME/desk","agents":[{"kind":"claude","state":"idle","session_id":"sid-desk","last_activity_at":"$(ago 1)"}],"projections":[{"panel_id":"$DESK","workspace_id":"WD"}]}
]}
EOF
}

ago() { python3 -c 'import sys,time; print(time.strftime("%Y-%m-%dT%H:%M:%SZ", time.gmtime(time.time()-float(sys.argv[1])*60)))' "$1"; }
user() { printf '{"type":"user","timestamp":"%s","message":{"content":"%s"}}\n' "$(ago "$1")" "$2" >> "$T"; }
said() {
  printf '{"type":"assistant","timestamp":"%s","message":{"content":[{"type":"text","text":"%s"}]}}\n' "$(ago "$1")" "$2" >> "$T"
  echo '{"type":"system","subtype":"turn_duration"}' >> "$T"
}
failed() {
  printf '{"type":"assistant","isApiErrorMessage":true,"error":"unknown","timestamp":"%s","message":{"content":[{"type":"text","text":"%s"}]}}\n' "$(ago "$1")" "$2" >> "$T"
  echo '{"type":"cost-state"}' >> "$T"
}
woke() { grep -qi "\[agent\] \[message\] \[$DESK\]" "$STUB/calls"; }
row() {  # the first patrol row of this kind in $output
  python3 -c 'import json,sys
print(next((l for l in sys.argv[2].splitlines() if l[:1] == "{" and json.loads(l)["ev"] == sys.argv[1]), ""))' "$1" "$output"
}

@test "stopped: a turn that ended in an API error wakes the desk and reads as stopped, not working" {
  user 91 "do it"; failed 90 "API Error: 400 bad request"
  run python3 "$BRIEF" patrol
  [ "$status" -eq 0 ]
  woke
  run python3 "$BRIEF" patrol --read
  [[ "$(row stopped)" == *'"state":"stopped"'*'"error":"API Error: 400 bad request"'*'"next":"reopen"'* ]] || false
  [ -z "$(row turn_ended)" ]
  run python3 "$BRIEF" patrol --read
  [ -z "$(row stopped)" ]
  run python3 "$BRIEF" sessions
  [[ "$output" == *'"state": "stopped"'* ]] || false
  run python3 "$BRIEF" tree --json  # the timeline app takes who waits from here
  [[ "$output" == *"오류로 멈춤: API Error: 400 bad request"* ]]
}

@test "stopped: a session that went on, or one that failed seconds ago, gives no row" {
  user 91 "do it"; failed 90 "API Error: Connection dropped (ECONNRESET)"; user 80 "go on"
  run python3 "$BRIEF" patrol --read
  [ "$status" -eq 0 ]
  [ -z "$(row stopped)" ]
  failed 0.1 "API Error: Connection dropped (ECONNRESET)"
  run python3 "$BRIEF" patrol --read
  [ -z "$(row stopped)" ]
}

@test "stopped: next says send, wait, user or reopen by the error" {
  python3 - "$BRIEF" <<'EOF'
import importlib.machinery as m, importlib.util as u, sys
l = m.SourceFileLoader("brief", sys.argv[1]); s = u.spec_from_loader("brief", l); b = u.module_from_spec(s); l.exec_module(b)
for text, want in (("API Error: Can't reach the API server (ENOTFOUND)", "send"),
                   ("API Error: Your computer went to sleep mid-response.", "send"),
                   ("API Error: Server is temporarily limiting requests (not your usage limit)", "send"),
                   ("You've hit your 5-hour limit · resets 3pm", "wait"), ("You hit your spend cap set by the owner", "wait"),
                   ("Please run /login · API Error: 401 expired", "user"),
                   ("API Error: Connection refused (ECONNREFUSED)", "reopen")):
    assert b.stop_next(text) == want, text
EOF
}

@test "stopped: a Codex turn that completed with an error" {
  pane working 90 codex
  d="$HOME/.codex/sessions/2026/12/01"; mkdir -p "$d"
  printf '{"timestamp":"%s","type":"event_msg","payload":{"type":"task_complete","last_agent_message":null,"error":{"message":"stream lost"}}}\n' "$(ago 5)" > "$d/rollout-x-sid-a.jsonl"
  run python3 "$BRIEF" patrol --read
  [[ "$(row stopped)" == *'"error":"stream lost"'* ]]
}

@test "warm-compact: its 5-minute tick runs the patrol, a dry run does not" {
  user 91 "do it"; failed 90 "API Error: Can't reach the API server (ENOTFOUND)"
  python3 "$BRIEF" warm-compact --dry-run
  ! woke || false
  python3 "$BRIEF" warm-compact
  woke
}

@test "hand: a tool's pane reaches the desk by its slug, until somebody writes into it" {
  pane idle 90; user 91 "do it"; said 90 "Working on it."
  printf 'slug=scout-x\nsurface=surface:5\n' > "$BRIEF_SIB_STATE/scout-x.env"
  run python3 "$BRIEF" hand scout-x "no answer before the timeout"
  [ "$status" -eq 0 ]
  python3 "$BRIEF" patrol
  woke
  run python3 "$BRIEF" patrol --read
  [[ "$(row handed)" == *"\"panel\":\"$A\""*'"why":"no answer before the timeout"'*'"slug":"scout-x"'* ]] || false
  user -1 "go on"
  python3 "$BRIEF" patrol --read
  [ ! -s "$HOME/.cache/cmux/brief-handed.jsonl" ]
  run python3 "$BRIEF" hand no-such-pane "x"
  [ "$status" -ne 0 ]
}

@test "no record: a quiet pane without TODO or brief is in the held-open rows and the audit" {
  pane idle 90; user 91 "do it"; said 90 "Here is the answer."
  run python3 "$BRIEF" patrol --read
  [[ "$(row held_open)" == *"\"panel\":\"$A\""*'"record":"none"'* ]] || false
  run python3 "$BRIEF" audit
  [[ "$output" == *"지금 열림 0"*"! 기록 없는 pane  Task A"* ]]
}

@test "no record: a pane with a TODO, a brief from sib, or activity within the hour is not listed" {
  pane idle 90; user 91 "do it"; said 90 "Here is the answer."
  echo "{\"items\":[{\"panel\":\"$A\",\"todo\":\"x\",\"done\":false}]}" > "$HOME/.cache/cmux/brief-plan.json"
  run python3 "$BRIEF" audit
  [ "$status" -eq 0 ]
  [[ "$output" != *"기록 없는"* ]] || false
  rm "$HOME/.cache/cmux/brief-plan.json" "$T"
  user 91 "do it --- completion contract (from sib) ---"; said 90 "Here is the answer."
  run python3 "$BRIEF" audit
  [[ "$output" != *"기록 없는"* ]] || false
  rm "$T"; pane idle 5; user 91 "do it"; said 5 "Here is the answer."
  run python3 "$BRIEF" audit
  [[ "$output" != *"기록 없는"* ]]
}

@test "stale env: every pane that holds the old address gets a row and is listed; arguments and secrets are not read out" {
  printf ' 10 claude --resume sid-a\n 11 claude OPENAI_BASE_URL=https://arg.example\n 12 claude -p x\n' > "$STUB/ps-args"
  {
    echo " 10 ttys001 claude --resume sid-a CMUX_PANEL_ID=$A ANTHROPIC_BASE_URL=https://u:secret@old.example/v1 HOME=/h"
    echo " 11 ttys002 claude OPENAI_BASE_URL=https://arg.example CMUX_PANEL_ID=$DESK"
    echo " 12 ?? claude -p x CMUX_PANEL_ID=$DESK ANTHROPIC_BASE_URL=https://nested.example"
  } > "$STUB/ps-env"
  run python3 "$BRIEF" env-check
  [[ "$output" == *"! Task A · ANTHROPIC_BASE_URL: old.example → 지금 unset · brief reopen $A"* ]] || false
  [[ "$output" != *secret* && "$output" != *arg.example* && "$output" != *nested* ]] || false
  python3 "$BRIEF" patrol
  woke
  run python3 "$BRIEF" patrol --read
  [[ "$(row stale_env)" == *"\"panel\":\"$A\""*'"holds":"old.example","now":"unset"'* ]] || false
  echo '{"env":{"ANTHROPIC_BASE_URL":"https://u:secret@old.example/v1"}}' > "$HOME/.claude/settings.json"
  run python3 "$BRIEF" env-check
  [[ "$output" == *"옛 환경을 가진 pane 없음"*"pane 2개"* ]]
}

@test "stale env: a failed look is said once, not passed off as none" {
  echo ' 10 claude' > "$STUB/ps-args"
  echo " 10 ttys001 claude CMUX_PANEL_ID=$A ANTHROPIC_BASE_URL=https://old.example" > "$STUB/ps-env"
  touch "$STUB/shell-fails"
  run python3 "$BRIEF" patrol --read
  [[ "$(row reconcile_error)" == *"login shell exit 3"* ]] || false
  run python3 "$BRIEF" patrol --read
  [ -z "$(row reconcile_error)" ]
}
