#!/usr/bin/env bats
# brief tree: the agent control structure (user → desk → area → session), who spawned each session,
# what it waits for, and the live event feed. Runs against a fake HOME and a fake cmux.

BRIEF="$BATS_TEST_DIRNAME/../cmux/brief"
DESK=DESK-PANEL A=AAAA-PANEL B=BBBB-PANEL C=CCCC-PANEL

setup() {
  export HOME="$BATS_TEST_TMPDIR/home"
  mkdir -p "$HOME/bin" "$HOME/.cache/cmux" "$HOME/.config/cmux" "$HOME/.local/share/sib/state" "$HOME/tools" "$HOME/data"
  export BRIEF_CMUX="$HOME/bin/cmux" BRIEF_DESK_PANEL="$DESK" BRIEF_SIB_STATE="$HOME/.local/share/sib/state"
  export BRIEF_DESK_DIR="$HOME/.local/share/cmux/desk" BRIEF_OFFICE_ART=0  # no real Codex art panes from the test server
  export STUB="$HOME/stub"; mkdir -p "$STUB"
  cat > "$HOME/.config/cmux/orch-areas.md" <<'EOF'
# orch area profiles
## A. Tools
### Scope
- Covers: `~/tools`, `brief`.
### Permissions
| kind | level |
|---|---|
| place | decide |
| commit | decide |
### Trial
- Stage: 1
EOF
  cat > "$HOME/.config/cmux/orch-local.md" <<'EOF'
- Ask-first areas (these override Do it, then report):
  - WidgetDB: any task about WidgetDB (the skills `wdb-ops`, `widgetdb-*`).
- Something else
EOF
  item() { printf '{"label":"%s","cwd":"%s","agents":[{"kind":"claude","state":"%s","session_id":"sid-%s","last_activity_at":"2037-11-23T10:00:00Z"}],"projections":[{"panel_id":"%s","workspace_id":"W1"}]}' "$@"; }
  printf '{"items":[%s,%s,%s,%s]}' \
    "$(item Desk "$HOME/desk" idle d $DESK)" \
    "$(item "Tool work" "$HOME/tools" working a $A)" \
    "$(item "WidgetDB TTL check" "$HOME/data" idle b $B)" \
    "$(item "Tool worker" "$HOME/tools/wt" idle c $C)" > "$STUB/current.json"
  printf '{"messages":[{"id":"m1","created_at":%s,"sender_surface_id":"%s","recipient_surface_id":"%s","state":"delivered","body":"desk-message: do the thing"}]}' \
    "$(date +%s)" "$DESK" "$A" > "$STUB/inbox.json"
  # A spawned by the desk; C spawned by A as a /collab worker (worktree); B has no sib record (the user opened it).
  printf 'slug=tool-work\nagent=claude\nsurface=surface:2\nworktree_managed=0\nspawner_surface=surface:1\n' > "$BRIEF_SIB_STATE/tool-work.env"
  printf 'slug=tool-claude\nagent=claude\nsurface=surface:4\nworktree_managed=1\nspawner_surface=surface:2\n' > "$BRIEF_SIB_STATE/tool-claude.env"
  cat > "$BRIEF_CMUX" <<'EOF'
#!/usr/bin/env bash
echo "cmux $*" >> "$STUB/calls"
case "$1 $2" in
  "current --json")
    n=$(( $(cat "$STUB/n" 2>/dev/null || echo 0) + 1 )); echo $n > "$STUB/n"
    if [ -f "$STUB/current.next" ] && [ "$n" -ge 2 ]; then cat "$STUB/current.next"; else cat "$STUB/current.json"; fi ;;
  "agent inbox") cat "$STUB/inbox.json" ;;
  "rpc workspace.list") echo '{"workspaces":[{"id":"W1"}]}' ;;
  "rpc surface.list") echo '{"surfaces":[{"ref":"surface:1","id":"DESK-PANEL"},{"ref":"surface:2","id":"AAAA-PANEL"},{"ref":"surface:3","id":"BBBB-PANEL"},{"ref":"surface:4","id":"CCCC-PANEL"}]}' ;;
  "new-split right") echo "OK surface:9 workspace:1" ;;
  "list-windows ") echo "* 0: MAIN-WIN selected_workspace=W1 workspaces=1" ;;
  *) : ;;
esac
EOF
  chmod +x "$BRIEF_CMUX"
}

q() { python3 -c "import json,sys; d=json.load(sys.stdin); print($1)"; }

@test "tree: user → desk → areas; ask-first area first; spawner and nesting" {
  run python3 "$BRIEF" tree --json
  [ "$status" -eq 0 ]
  [ "$(echo "$output" | q 'd["desk"]["panel"]')" = "$DESK" ]
  [ "$(echo "$output" | q '[a["name"] for a in d["areas"]]')" = "['WidgetDB', 'A. Tools']" ]   # an empty 영역 밖 is not drawn
  [ "$(echo "$output" | q 'd["areas"][0]["sessions"][0]["title"]')" = "WidgetDB TTL check" ]
  [ "$(echo "$output" | q 'd["areas"][0]["sessions"][0]["spawned_by"]["kind"]')" = "user" ]
  [ "$(echo "$output" | q 'd["areas"][1]["decides"]')" = "데스크가 결정 · 시험 1단계" ]
  a='d["areas"][1]["sessions"][0]'
  [ "$(echo "$output" | q "$a[\"title\"]")" = "Tool work" ]
  [ "$(echo "$output" | q "$a[\"spawned_by\"][\"kind\"]")" = "desk" ]
  [ "$(echo "$output" | q "$a[\"waiting\"][\"who\"]")" = "none" ]          # working
  [ "$(echo "$output" | q "$a[\"children\"][0][\"title\"]")" = "Tool worker" ]
  [ "$(echo "$output" | q "$a[\"children\"][0][\"spawned_by\"][\"label\"]")" = "/collab: Tool work" ]
  [ "$(echo "$output" | q 'len(d["areas"][1]["sessions"])')" = "1" ]          # the worker is not listed twice
  # agent-to-agent message is an event
  [ "$(echo "$output" | q '[e["title"] for e in d["events"] if e["what"]=="msg"][0]')" = "데스크 → Tool work" ]
}

@test "tree: a session that sent its done-report waits for the desk's check; text view draws it" {
  CMUX_PANEL_ID=$C run python3 "$BRIEF" report "done-report: ready"
  [ "$status" -eq 0 ]
  grep -q '"what": "report"' "$HOME/.cache/cmux/brief-events.jsonl"
  run python3 "$BRIEF" tree --json
  [ "$(echo "$output" | q 'd["areas"][1]["sessions"][0]["children"][0]["waiting"]["who"]')" = "desk" ]
  run python3 "$BRIEF" tree
  [ "$status" -eq 0 ]
  [[ "$output" == *"👤 사용자"* ]] || false
  [[ "$output" == *"☀ 데스크"* ]] || false
  [[ "$output" == *"띄움: /collab: Tool work"* ]] || false
  [[ "$output" == *"기다림: 데스크의 대조"* ]] || false
  [[ "$output" == *"📮 완료 보고"* ]]
}

@test "tree: text lines fit the pane width; a long wait is cut with an ellipsis, --json keeps it whole" {
  CMUX_PANEL_ID=$C run python3 "$BRIEF" report "done-report: ready"
  run python3 "$BRIEF" tree --json
  [ "$(echo "$output" | q 'd["areas"][1]["sessions"][0]["children"][0]["waiting"]["label"]')" = "데스크의 대조 (완료 보고 보냄)" ]
  for w in 40 55 65; do
    run env COLUMNS=$w python3 "$BRIEF" tree
    [ "$status" -eq 0 ]
    [ "$w" -lt 55 ] || [[ "$output" == *"기다림: 데"*"…"* ]]
    widest=$(printf '%s\n' "$output" | python3 -c "import sys,unicodedata as u; print(max(sum(2 if u.east_asian_width(c) in 'WF' else 1 for c in l.rstrip('\n')) for l in sys.stdin))")
    [ "$widest" -le "$w" ]
  done
  # coloured lines are cut on visible width, and the colour is closed
  run python3 -c "
import importlib.machinery as m, importlib.util as u
l = m.SourceFileLoader('b', '$BRIEF'); b = u.module_from_spec(u.spec_from_loader('b', l)); l.exec_module(b)
print(repr(b.fit('\033[36m띄움\033[0m  \033[31m기다림: 사용자의 답: 아주 긴 글\033[0m', 20)))"
  [ "$output" = "'\x1b[36m띄움\x1b[0m  \x1b[31m기다림: 사용…\x1b[0m'" ]
}

@test "tree --watch: a pane that appears between frames shows up as a live event" {
  sed 's/"Tool worker"/"Tool worker"/' "$STUB/current.json" | python3 -c '
import json,sys; d=json.load(sys.stdin); x=json.loads(json.dumps(d["items"][2]))
x["label"]="Fresh session"; x["projections"][0]["panel_id"]="EEEE-PANEL"; d["items"].append(x); print(json.dumps(d))' > "$STUB/current.next"
  BRIEF_TREE_FRAMES=2 BRIEF_TREE_INTERVAL=0.1 run python3 "$BRIEF" tree --watch
  [ "$status" -eq 0 ]
  [[ "$output" == *"🚀 새 세션  Fresh session"* ]]
}

@test "tree --toggle: first call opens the watch pane, second closes it" {
  run python3 "$BRIEF" tree --toggle
  [ "$status" -eq 0 ]
  grep -q 'new-split right --command .*tree --watch' "$STUB/calls"
  run python3 "$BRIEF" tree --toggle
  [[ "$output" == *"닫았습니다"* ]] || false
  grep -q 'close-surface --surface surface:9' "$STUB/calls"
  [ ! -f "$HOME/.cache/cmux/brief-tree-pane.json" ]
}

@test "tree --popup: starts the office server and an app-mode browser; second call stops both" {
  printf '#!/usr/bin/env bash\necho "$@" > "%s/chrome-args"\nexec sleep 60\n' "$STUB" > "$HOME/bin/chrome"; chmod +x "$HOME/bin/chrome"
  BRIEF_CHROME="$HOME/bin/chrome" run python3 "$BRIEF" tree --popup
  [ "$status" -eq 0 ]
  [[ "$output" == *"열었습니다"* ]] || false
  st="$HOME/.cache/cmux/brief-tree-popup.json"
  url=$(python3 -c "import json;print(json.load(open('$st'))['url'])")
  srv=$(python3 -c "import json;print(json.load(open('$st'))['server'])")
  br=$(python3 -c "import json;print(json.load(open('$st'))['browser'])")
  # Up to 10s: under a parallel run the stub's start alone can take seconds.
  for i in $(seq 100); do [ -f "$STUB/chrome-args" ] && break; sleep 0.1; done
  grep -q -- "--app=$url" "$STUB/chrome-args"
  [ "$(curl -s --noproxy '*' -o /dev/null -w '%{http_code}' "$url")" = "200" ]
  kill -0 "$srv"; kill -0 "$br"
  run python3 "$BRIEF" tree --popup
  [[ "$output" == *"닫았습니다"* ]] || false
  [ ! -f "$st" ]
  sleep 0.5
  ! kill -0 "$srv" 2>/dev/null || false
  ! kill -0 "$br" 2>/dev/null
}

@test "the morning script asks brief for the day records and the copies, and nothing else" {
  printf '#!/bin/bash\necho "$@"\n' > "$HOME/bin/fake-brief"; chmod +x "$HOME/bin/fake-brief"
  TASK_COPIES_BRIEF="$HOME/bin/fake-brief" run bash "$BATS_TEST_DIRNAME/../cmux/morning-task-copies.sh"
  [ "$status" -eq 0 ]
  [ "$output" = $'timeline --save\ntask --save' ]
}

@test "tree --serve: the office page, its art, /data and click-to-go; nothing outside the office folder" {
  port=$(python3 -c 'import socket;s=socket.socket();s.bind(("127.0.0.1",0));print(s.getsockname()[1])')
  printf '#!/bin/sh\n' > "$HOME/bin/ps"; chmod +x "$HOME/bin/ps"   # no background agents on the test machine
  printf '#!/bin/sh\n' > "$HOME/bin/open"; chmod +x "$HOME/bin/open"   # do not raise the real cmux app
  PATH="$HOME/bin:$PATH" python3 "$BRIEF" tree --serve --port "$port" 3>&- &
  pid=$!
  for i in $(seq 50); do curl -s --noproxy '*' "127.0.0.1:$port/" >/dev/null && break; sleep 0.1; done
  page=$(curl -s --noproxy '*' "127.0.0.1:$port/")
  art=$(curl -s --noproxy '*' -o /dev/null -w '%{http_code} %{content_type}' "127.0.0.1:$port/art/claude-working.svg")
  escape=$(curl -s --noproxy '*' --path-as-is -o /dev/null -w '%{http_code}' "127.0.0.1:$port/art/../../brief")
  tasks=$(curl -s --noproxy '*' "127.0.0.1:$port/tasks?days=1")
  notask=$(curl -s --noproxy '*' -o /dev/null -w '%{http_code}' "127.0.0.1:$port/task/no-such-task")
  data=$(curl -s --noproxy '*' "127.0.0.1:$port/data")
  go=$(curl -s --noproxy '*' -X POST -d '{"panel":"aaaa-panel"}' -w ' %{http_code}' "127.0.0.1:$port/go")
  stranger=$(curl -s --noproxy '*' -X POST -d '{"panel":"ZZZZ"}' -w ' %{http_code}' "127.0.0.1:$port/go")
  kill $pid
  [ "$go" = "ok 200" ]                                            # click on a worker → its cmux pane
  grep -q 'cmux focus-window --window MAIN-WIN' "$STUB/calls"
  grep -q 'cmux focus-panel --panel AAAA-PANEL --workspace W1 --window MAIN-WIN' "$STUB/calls"
  [ "$stranger" = "열린 세션이 아님 400" ]                          # only open sessions can be focused
  [[ "$page" == *"에이전트 사무실"* ]] || false
  [ "$art" = "200 image/svg+xml" ]
  [ "$escape" = "404" ]
  [[ "$page" == *'href="tasks"'* && "$tasks" == *"작업 기록"* ]] || false
  [ "$notask" = "404" ]
  [ "$(echo "$data" | q 'd["stats"]["sessions"]')" = "3" ]
  [ "$(echo "$data" | q 'd["stats"]["working"]')" = "1" ]
  [ "$(echo "$data" | q 'd["tree"]["areas"][1]["sessions"][0]["children"][0]["spawned_by"]["label"]')" = "/collab: Tool work" ]
  [ "$(echo "$data" | q '[e["what"] for e in d["events"]]')" = "['msg']" ]
}

@test "timeline: one command opens the page; it lists waiting work, jumps to a pane, counts it, and refuses other sites" {
  printf '#!/bin/sh\necho "$@" >> "%s/opened"\n' "$STUB" > "$HOME/bin/open"; chmod +x "$HOME/bin/open"   # no real browser or cmux
  export BRIEF_TIMELINE_PORT; BRIEF_TIMELINE_PORT=$(python3 -c 'import socket;s=socket.socket();s.bind(("127.0.0.1",0));print(s.getsockname()[1])')
  CMUX_PANEL_ID=$B python3 "$BRIEF" ask "prod 에 배포할까요?" --option yes --option no --recommendation yes
  # The desk's document lies in a cloud folder: reading it raises a macOS permission dialog in the app's name and blocks.
  # A FIFO nobody writes to blocks the same way, so the data below comes only when the server leaves it alone.
  export BRIEF_DESK_DIR="$HOME/Library/Mobile Documents/notes"; mkdir -p "$BRIEF_DESK_DIR/Desk"; mkfifo "$BRIEF_DESK_DIR/Desk/371123.md"
  printf '## Standing\n- desk | orch | L1 | all | 상태: 계약\n- lead:A | brief lead | L1 | A | 상태: 시험\n' > "$HOME/.config/cmux/orch-roster.md"
  PATH="$HOME/bin:$PATH" CLAUDECODE=1 run python3 "$BRIEF" timeline --web 3>&-
  [ "$status" -eq 0 ]
  u="http://127.0.0.1:$BRIEF_TIMELINE_PORT"
  grep -q "$u/" "$STUB/opened"
  get() { curl -s --noproxy '*' "$@"; }
  for i in $(seq 100); do data=$(get "$u/data"); [ "$data" != null ] && break; sleep 0.1; done
  [ "$data" != null ] || { python3 "$BRIEF" timeline --stop; false; }
  page=$(get "$u/"); go=$(get -X POST -d '{"panel":"aaaa-panel"}' "$u/go"); stranger=$(get -X POST -d '{"panel":"ZZZZ"}' -w ' %{http_code}' "$u/go")
  other=$(get -X POST -H 'Origin: http://example.com' -d '{"panel":"aaaa-panel"}' -w ' %{http_code}' "$u/go")
  rebind=$(get -H 'Host: example.com' -w ' %{http_code}' "$u/data")
  get -X POST -d '{"what":"open"}' "$u/seen"   # the page the agent just opened: not the user's
  # What was there at the start is no signal. A new must-see question is one, until the app says it was shown.
  sig0=$(get "$u/signal")
  CMUX_PANEL_ID=$C python3 "$BRIEF" ask "승인을 게시할까요?" --option yes --option no --recommendation yes
  for i in $(seq 120); do sig1=$(get "$u/signal"); [[ "$sig1" == *'"id"'* ]] && break; sleep 0.1; done
  id=$(echo "$sig1" | q 'd["new"][0]["id"]')
  get -X POST -d "{\"ids\":[\"$id\"],\"raised\":true}" "$u/shown"; get -X POST -d "{\"panel\":\"cccc-panel\",\"ids\":[\"$id\"]}" "$u/go"
  get -X POST -d '{"on":false}' "$u/auto"
  sig2=$(get "$u/signal"); data2=$(get "$u/data")
  # An answer picked in the app and "answer at the desk" reach the desk as patrol rows; the record stays until it is passed on.
  patrol() { BRIEF_DESK_DIR="$HOME/desk" python3 "$BRIEF" patrol --read; }   # the desk itself may read its document
  patrol >/dev/null
  printf '## A. Tools\n### Scope\n- Covers: `%s`\n### Decision log\n' "$HOME" > "$HOME/.config/cmux/orch-areas.md"
  BRIEF_DESK_DIR="$HOME/desk" python3 "$BRIEF" ask "이름을 바꿀까요?" --option "바꾼다" --option "그대로" --recommendation "그대로" --no-session --due "$(date +%F)"
  free=$(python3 -c 'import json,sys;print(json.load(open(sys.argv[1]))["items"][-1]["id"])' "$HOME/.local/share/cmux/decisions.json")
  bad=$(get -X POST -d "{\"id\":\"$id\",\"answer\":\"maybe\"}" -w ' %{http_code}' "$u/pick")
  picked=$(get -X POST -d "{\"id\":\"$id\",\"answer\":\"yes\"}" -w ' %{http_code}' "$u/pick")
  again=$(get -X POST -d "{\"id\":\"$id\",\"answer\":\"no\"}" -w ' %{http_code}' "$u/pick")
  here=$(get -X POST -d "{\"panel\":\"$DESK\",\"here\":\"$free\"}" -w ' %{http_code}' "$u/go")
  handed=$(get "$u/data" | q 'list(d["handed"]), d["desk"]')
  woke=$(grep -c 'agent message .*patrol 1' "$STUB/calls" || true)
  rows=$(patrol | grep '"ev":"answer_' || true)
  usage=$(python3 "$BRIEF" timeline --usage)
  run python3 "$BRIEF" timeline --stop
  sleep 0.3
  ! get "$u/alive" || false
  [ "$(echo "$data" | q 'd["wait"][0]["title"], d["wait"][0]["level"]')" = "WidgetDB TTL check 0" ]
  [ "$(echo "$data" | q '[r["title"] for r in d["work"]]')" = "['Tool work']" ]
  [[ "$page" == *"오늘의 일"*'const FIRST={"now"'* ]] || false   # the last data comes inside the page
  [ "$go" = "ok" ]
  grep -q 'cmux focus-panel --panel AAAA-PANEL' "$STUB/calls"
  [ "$stranger" = "열린 세션이 아님 400" ]
  [ "$other" = "forbidden 403" ]
  [ "$rebind" = "forbidden 403" ]
  [ "$(echo "$data" | q '[(r["role"], r["alive"], r["panel"]) for r in d["agents"]]')" = "[('desk', 'on', '$DESK'), ('lead:A', 'call', '')]" ]
  [ "$(echo "$sig0" | q 'd["auto"], d["hot"], d["new"]')" = "True 1 []" ]
  [ "$(echo "$sig1" | q '[r["title"] for r in d["new"]]')" = "['Tool worker']" ]
  [ "$(echo "$sig2" | q 'd["auto"], d["hot"], d["new"]')" = "False 2 []" ]
  [ "$(echo "$data2" | q 'd["auto"], d["fresh"]')" = "False ['$id']" ]
  [ "$bad" = "그 선택지가 없습니다 400" ]
  [ "$picked" = "ok 200" ]
  [ "$handed" = "['$free'] $DESK" ]   # the row says that the desk has it
  [[ "$again" == "이미 답한 질문입니다"*" 400" ]] || false
  echo "here=$here woke=$woke rows=$rows"
  [ "$woke" -ge 2 ]
  [ "$(echo "$rows" | sed -n 1p | q 'd["ev"], d["state"], d["id"], d["answer"], d["confirm"], d["question"]')" = "answer_picked idle $id yes True 승인을 게시할까요?" ]
  [ "$(echo "$rows" | sed -n 2p | q 'd["ev"], d["id"], d["options"], d["recommendation"]')" = "answer_here $free ['바꾼다', '그대로'] 그대로" ]
  grep -q '"picked"' "$HOME/.local/share/cmux/decisions.json"
  [[ "$usage" == *"열기 0 · 에이전트가 열어 줌 1 · 다시 봄 0 · pane 으로 감 3 · 데스크에 물음 1 · 앱에서 답함 1 · 저절로 뜸 1, 그중 눌러 감 1"* ]] || false
}

@test "timeline: --save fills every finished day once; --days prints the trend" {
  python3 - <<'PY'
import datetime, json, os, time
h = os.environ["HOME"]; y = datetime.datetime.now() - datetime.timedelta(hours=5, days=1)
at = lambda hh, mm=0: y.replace(hour=hh, minute=mm, second=0, microsecond=0).timestamp()
iso = lambda t: datetime.datetime.fromtimestamp(t, datetime.timezone.utc).isoformat().replace("+00:00", "Z")
os.makedirs(h + "/.claude/projects/-t", exist_ok=True)
with open(h + "/.claude/projects/-t/s-1.jsonl", "w") as f:
    def line(t, kind, **more): f.write(json.dumps({"type": kind, "timestamp": iso(t), **more}) + "\n")
    line(at(9), "user", origin={"kind": "human"}, message={"content": "go"})
    for m in range(10, 61, 10): line(at(9) + m * 60, "assistant", message={"content": "x"})
    line(at(12), "user", origin={"kind": "human"}, message={"content": "more"})
with open(h + "/.cache/cmux/brief-closed.jsonl", "w") as f:
    f.write(json.dumps({"title": "Job", "cwd": "~/tools", "agent": "claude", "session": "s-1", "panel": "P1", "at": at(13), "closed": True}) + "\n")
PY
  run python3 "$BRIEF" timeline --save
  [ "$status" -eq 0 ]
  [[ "$output" == "저장한 날 1: "* ]] || false
  f=$(ls "$HOME/.local/share/cmux/timeline-days/"*.json)
  [ "$(q 'd["sum"], d["wait_share"], d["parallel"]["max"], d["closed"], d["rows"][0]["title"]' < "$f")" = "{'work': 3600, 'user': 7200, 'agent': 0, 'open': 0} 0.667 1 1 Job" ]
  run python3 "$BRIEF" timeline --save
  [ "$output" = "모두 저장되어 있음" ]
  run python3 "$BRIEF" timeline --days 7
  [[ "$output" == *"15.0배    0.1h    1.0h        1       1.0     33%"*"15분 이하"* ]] || false
}

@test "timeline: the Sessions panel has the button only when the app is there" {
  out="$HOME/.config/cmux/sidebars/sessions.js"
  python3 "$BRIEF" render
  grep -qx 'const TIMELINE_URL = "";.*' "$out"
  mkdir -p "$HOME/Applications/Brief Timeline.app"
  python3 "$BRIEF" render
  grep -q '^const TIMELINE_URL = "brief-timeline://open";' "$out"
}

@test "tree: helper agents — a second agent in a pane, a background codex exec traced to its session, and one outside cmux" {
  run python3 - "$BRIEF" <<'PY'
import importlib.machinery, types, json, sys
p = sys.argv[1]; l = importlib.machinery.SourceFileLoader("brief", p); m = types.ModuleType("brief"); m.__file__ = p; l.exec_module(m)
ss = [{"panel": "AAAA-PANEL", "session": "11111111-1111-1111-1111-111111111111", "title": "Tool work"}]
cur = {"items": [{"projections": [{"panel_id": "AAAA-PANEL"}], "agents": [
    {"kind": "claude", "state": "working"}, {"kind": "codex", "state": "working"}, {"kind": "codex", "state": "ended"}]}]}
ps = "\n".join([
    "100 1 /Users/x/.local/bin/claude --session-id 11111111-1111-1111-1111-111111111111 --settings s.json",
    "101 100 /bin/zsh -c codex exec",
    "102 101 /opt/homebrew/bin/codex exec -s workspace-write -c model_reasoning_effort=high Draw the office art",
    "103 102 /opt/homebrew/bin/codex exec -s workspace-write Draw the office art",
    "200 1 /Applications/ChatGPT.app/Contents/MacOS/ChatGPT",
    "201 200 /Applications/ChatGPT.app/x/codex exec --json",
    "300 1 /Users/x/.codex/bin/codex app-server --listen stdio://",
    "400 1 /Users/x/.local/bin/claude --session-id 22222222-2222-2222-2222-222222222222"])
for h in m.helper_agents(ss, ps_out=ps, current=cur):
    print(h["kind"], h["host"], h["origin"], h["label"], sep="|")
PY
  [ "$status" -eq 0 ]
  [ "${#lines[@]}" -eq 3 ]                                       # ended agent, app-server and plain sessions are not helpers
  [[ "$output" == *"codex|AAAA-PANEL|pane|codex (같은 pane)"* ]] || false
  [[ "$output" == *"codex|AAAA-PANEL|세션이 띄움|Draw the office art"* ]] || false   # wrapper + child count once
  [[ "$output" == *"codex|None|ChatGPT 앱|codex 실행"* ]]
}

@test "tree: power — today's Claude/Codex tokens, per-minute flow, per-session, live subagents; only new lines on the next scan" {
  now=$(date -u +%Y-%m-%dT%H:%M:%SZ)
  P="$HOME/.claude/projects/-x"; mkdir -p "$P/sid-a/subagents"
  u='{"input_tokens":10,"output_tokens":5,"cache_read_input_tokens":100,"cache_creation_input_tokens":0}'
  # the same message written three times (streamed blocks) counts once
  for i in 1 2 3; do printf '{"type":"assistant","timestamp":"%s","message":{"id":"m1","usage":%s}}\n' "$now" "$u" >> "$P/sid-a.jsonl"; done
  printf '{"type":"assistant","timestamp":"%s","message":{"id":"s1","usage":%s}}\n' "$now" "$u" > "$P/sid-a/subagents/agent-x.jsonl"
  echo '{"agentType":"Explore","description":"Find the cable","finished":false}' > "$P/sid-a/subagents/agent-x.meta.json"
  C="$HOME/.codex/sessions/$(date +%Y/%m/%d)"; mkdir -p "$C"
  { printf '{"timestamp":"%s","type":"session_meta","payload":{"id":"cx-1"}}\n' "$now"
    printf '{"timestamp":"%s","type":"event_msg","payload":{"type":"token_count","info":{"total_token_usage":{"total_tokens":1000}},"rate_limits":{"plan_type":"plus","primary":{"used_percent":40}}}}\n' "$now"
    printf '{"timestamp":"%s","type":"event_msg","payload":{"type":"token_count","info":{"total_token_usage":{"total_tokens":1500}},"rate_limits":{"plan_type":"plus","primary":null}}}\n' "$now"
  } > "$C/rollout-x.jsonl"
  printf '{"at":1,"rate_limits":{"five_hour":{"used_percentage":12.5,"resets_at":1795440000},"seven_day":{"used_percentage":3}}}' > "$HOME/.cache/cmux/claude-limits.json"
  run python3 - "$BRIEF" <<'PY'
import importlib.machinery, types, json, sys
p = sys.argv[1]; l = importlib.machinery.SourceFileLoader("brief", p); m = types.ModuleType("brief"); m.__file__ = p; l.exec_module(m)
pw = {}
r = m.power_scan(pw)
print(json.dumps(r, sort_keys=True))
r = m.power_scan(pw)                     # nothing new: totals stay
print(r["claude"]["today"], r["codex"]["today"])
PY
  [ "$status" -eq 0 ]
  first=$(echo "${lines[0]}")
  [ "$(echo "$first" | q 'd["claude"]["today"]')" = "230" ]          # m1 once + subagent s1
  [ "$(echo "$first" | q 'd["codex"]["today"]')" = "1500" ]
  [ "$(echo "$first" | q 'd["codex"]["limits"]["codex"]["primary"]["used"]')" = "40" ]   # per Codex home
  [ "$(echo "$first" | q 'd["sessions"]["sid-a"]')" = "230" ]       # subagent tokens go to its host session
  [ "$(echo "$first" | q 'd["sessions"]["cx-1"]')" = "1500" ]
  [ "$(echo "$first" | q 'd["subagents"][0]["label"]')" = "Find the cable" ]
  [ "${lines[1]}" = "230 1500" ]
  [ "$(echo "$first" | q 'd["claude"]["limits"]["claude"]["primary"]["used"]')" = "12.5" ]   # from the status line file
  [ "$(echo "$first" | q 'd["claude"]["limits"]["claude"]["secondary"]["used"]')" = "3" ]
}

@test "tree: a pane from yesterday's desk reads as the desk; an agent-scout pane sits under the session that started it" {
  # D was spawned by a closed surface (yesterday's desk): its sib output is in the desk's transcript.
  # E is an agent-scout pane started by A: an ordinary child of A, named by its slug (no meeting room).
  printf '{"items":[%s,%s,%s,%s]}' \
    "$(item Desk "$HOME/desk" idle d $DESK)" \
    "$(item "Tool work" "$HOME/tools" working a $A)" \
    "$(item "Old desk work" "$HOME/tools" idle e DDDD-PANEL)" \
    "$(item "You are the replay runner" "$HOME/tools" working f EEEE-PANEL)" > "$STUB/current.json"
  printf 'slug=old-work\nagent=claude\nsurface=surface:5\nworktree_managed=0\nspawner_surface=surface:99\n' > "$BRIEF_SIB_STATE/old-work.env"
    printf 'slug=scout-replay-evaluate-42\nagent=codex\nsurface=surface:6\nworktree_managed=0\nspawner_surface=surface:2\nworkdir=%s\n' "$HOME/meet" > "$BRIEF_SIB_STATE/scout-replay-evaluate-42.env"
  sed -i.bak 's/{"ref":"surface:4","id":"CCCC-PANEL"}/{"ref":"surface:5","id":"DDDD-PANEL"},{"ref":"surface:6","id":"EEEE-PANEL"}/' "$BRIEF_CMUX" && rm -f "$BRIEF_CMUX.bak"
  proj="$HOME/.claude/projects/$(python3 -c 'import re,sys;print(re.sub(r"[^A-Za-z0-9]","-",sys.argv[1]))' "$HOME/.local/share/cmux/desk")"
  mkdir -p "$proj" "$HOME/.claude/agents"
  echo '{"x":"sib spawn old-work → W1 surface:5 [booted]"}' > "$proj/s1.jsonl"
  run python3 "$BRIEF" tree --json
  [ "$status" -eq 0 ]
  [ "$(echo "$output" | q '[a["name"] for a in d["areas"]]')" = "['WidgetDB', 'A. Tools']" ]
  [ "$(echo "$output" | q '[s["spawned_by"]["label"] for s in d["areas"][1]["sessions"] if s["panel"]=="DDDD-PANEL"][0]')" = "데스크 (지난 데스크)" ]
  [ "$(echo "$output" | q '[c["name"] for a in d["areas"] for s in a["sessions"] if s["panel"]=="AAAA-PANEL" for c in s["children"]]')" = "['scout-replay-evaluate-42']" ]
  grep -q '"surface:99": true' "$HOME/.cache/cmux/brief-desk-refs.json"
}

@test "tree: the first input of a pane another agent spawned is work handed over, not the user typing" {
  now=$(date +%s)
  printf '{"at":%s,"what":"new","panel":"%s","title":"Tool work"}\n{"at":%s,"what":"input","panel":"%s","title":"Tool work"}\n{"at":%s,"what":"input","panel":"%s","title":"WidgetDB TTL check"}\n' \
    "$now" "$A" "$((now+2))" "$A" "$((now+3))" "$B" > "$HOME/.cache/cmux/brief-events.jsonl"
  run python3 "$BRIEF" tree --json
  [ "$(echo "$output" | q '[(e["what"], e["panel"]) for e in d["events"] if e["what"] in ("input","handoff")]')" = "[('handoff', 'AAAA-PANEL'), ('input', 'BBBB-PANEL')]" ]
}

@test "office art: a role with no prop goes to one Codex pane; a checked SVG is kept, a bad one is not, the pane is closed" {
  export BRIEF_ROLE_ART="$HOME/art" BRIEF_SIB="$HOME/bin/sib" BRIEF_OFFICE_ART=1
  printf '#!/bin/sh\necho "sib $*" >> "%s/sib-calls"\n' "$STUB" > "$HOME/bin/sib"; chmod +x "$HOME/bin/sib"
  run python3 - "$BRIEF" <<'PY'
import importlib.machinery, types, os, sys
p = sys.argv[1]; l = importlib.machinery.SourceFileLoader("brief", p); m = types.ModuleType("brief"); m.__file__ = p; l.exec_module(m)
job = m.art_step({"scout-safety": "Red team.", "scout-replay": "Replay."}, now=1000)
assert job and job["roles"] == ["scout-replay", "scout-safety"], job
assert "Red team." in open(os.path.join(job["dir"], "task.md")).read()
good = '<svg xmlns="http://www.w3.org/2000/svg" width="40" height="40" viewBox="0 0 40 40"><circle cx="20" cy="20" r="9" fill="#d6453d"/></svg>'
bad = '<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 40 40"><image href="https://x/y.png"/></svg>'
open(os.path.join(job["dir"], "scout-safety.svg"), "w").write(good)
open(os.path.join(job["dir"], "scout-replay.svg"), "w").write(bad)
assert m.art_step({"scout-safety": "", "scout-replay": ""}, now=1100)  # one still missing: the pane stays
assert sorted(m.role_art_have()) == ["scout-safety"]
assert m.art_step({"scout-safety": "", "scout-replay": ""}, now=1000 + 1300) is None  # timeout: pane closed, replay not retried today
assert m.art_step({"scout-safety": "", "scout-replay": ""}, now=1000 + 90000)  # next day: asked again
print("ok")
PY
  [ "$status" -eq 0 ]
  [ "${lines[${#lines[@]}-1]}" = "ok" ]
  grep -q 'sib spawn office-art-1000 --codex --no-report --workdir .*/art/jobs/office-art-1000 --new-workspace -- Read task.md' "$STUB/sib-calls"
  grep -q 'sib kill office-art-1000' "$STUB/sib-calls"
  grep -q 'sib trusted .*/art/jobs/office-art-1000' "$STUB/sib-calls"
  [ "$(grep -c 'sib spawn' "$STUB/sib-calls")" = "2" ]
}

@test "tree: a session's role is the agent definition its process runs with (--agent), not a word in its slug" {
  printf -- '---\nname: tool-maker\ndescription: Makes tools.\n---\n' > "$HOME/.claude/agents/tool-maker.md" 2>/dev/null || { mkdir -p "$HOME/.claude/agents"; printf -- '---\nname: tool-maker\ndescription: Makes tools.\n---\n' > "$HOME/.claude/agents/tool-maker.md"; }
  printf 'slug=tool-maker-brief\nagent=claude\nsurface=surface:3\nworktree_managed=0\nspawner_surface=surface:1\n' > "$BRIEF_SIB_STATE/tool-maker-brief.env"
  printf '#!/bin/sh\necho "/x/claude --session-id sid-a --settings s.json --agent tool-maker"\n' > "$HOME/bin/ps"; chmod +x "$HOME/bin/ps"
  PATH="$HOME/bin:$PATH" run python3 "$BRIEF" tree --json
  [ "$(echo "$output" | q '{s["panel"]: s["role"] for a in d["areas"] for s in a["sessions"]}')" = "{'BBBB-PANEL': None, 'AAAA-PANEL': 'tool-maker'}" ]
}

@test "office org chart: every agent in one chart — areas, drafts, retired — with contract, start and retire reasons" {
  hr="$HOME/.local/share/cmux/hr"; mkdir -p "$hr/agents/archive" "$HOME/.claude/agents"
  printf '## A. Tools\n' > "$HOME/.config/cmux/orch-areas.md"
  cat > "$HOME/.config/cmux/orch-roster.md" <<'R'
## Roles
- rsc | agent | L2 | A | 상태: 수습 | 시작 11-24 | 판정 12-01 | 연장 시 12-08 | 계약 판정 12-15부터 14일마다 | 판정자: user
## Standing
- desk | orch | L1 | 전체 | 상태: 계약 | 시작 11-24 | 판정 12-01부터 7일마다(월)
- lead:A | brief lead | L1 | A | 상태: 시험 2단계 | 시작 11-23
## Log
- 11-24 | rsc | hire | backers: a,b | quorum-2037-11-23 #1
- 11-24 | old | merged | into rsc | by:user
R
  printf -- '---\nname: rsc\ndescription: "scope"\nmodel: sonnet\n---\n' > "$HOME/.claude/agents/rsc.md"
  printf -- '---\nname: stray\ndescription: "x"\n---\n' > "$HOME/.claude/agents/stray.md"
  printf -- '---\nname: scout-replay\n---\n' > "$HOME/.claude/agents/scout-replay.md"   # agent-scout's own seat
  printf -- '---\nname: draft1\nmodel: opus\n---\n' > "$hr/agents/draft1.md"
  run python3 - "$BRIEF" <<'PY'
import importlib.machinery, importlib.util, sys
l = importlib.machinery.SourceFileLoader("brief", sys.argv[1]); s = importlib.util.spec_from_loader("brief", l)
b = importlib.util.module_from_spec(s); l.exec_module(b)
for n in b.org_chart(measure=lambda n: f"M:{n}")["nodes"]:
    c = n.get("contract") or {}
    print(n["name"], "|", n["dept"], "|", n["kind"], "|", c.get("start", ""), c.get("probation", ""), c.get("extend", ""), "|",
          (n.get("hired_why") or "")[:30], "|", (n.get("retired_why") or "")[:30], "|", n["metrics"])
PY
  [ "$status" -eq 0 ]
  [[ "$output" == *"rsc | A. Tools | 역할 | 11-24 12-01 12-08 | 11-24 고용 — backers: a,b | quor |  | M:rsc"* ]] || false
  [[ "$output" == *"desk | 데스크 | 데스크 (orch) | 11-24 12-01부터 7일마다(월)  | 고용(hire) 기록 없음"* ]] || false
  [[ "$output" == *"lead:A | A. Tools | 영역 담당 |"* ]] || false                  # the area lead heads its area
  [[ "$output" == *"draft1 | 투입 전 초안 | 초안 |"* ]] || false
  [[ "$output" == *"stray | 명부에 없는 정의 |"* ]] || false
  [[ "$output" == *"old | 은퇴 | 합쳐짐 |"*"11-24 합쳐짐 — into rsc | by:user"* ]] || false
  [[ "$output" != *"scout-replay"* ]] || false                                    # agent-scout's own seats are not listed
  [[ "$output" != *"M:old"* ]]                                              # retired: no metrics
}

@test "office art: a job folder sib does not pre-trust gets no pane, and the reason is kept" {
  export BRIEF_ROLE_ART="$HOME/art" BRIEF_SIB="$HOME/bin/sib" BRIEF_OFFICE_ART=1
  printf '#!/bin/sh\necho "sib $*" >> "%s/sib-calls"\n[ "$1" = trusted ] && { echo "not trusted: $2" >&2; exit 1; }\nexit 0\n' "$STUB" > "$HOME/bin/sib"; chmod +x "$HOME/bin/sib"
  run python3 - "$BRIEF" <<'PY'
import importlib.machinery, types, json, os, sys
p = sys.argv[1]; l = importlib.machinery.SourceFileLoader("brief", p); m = types.ModuleType("brief"); m.__file__ = p; l.exec_module(m)
assert m.art_step({"scout-safety": "Red team."}, now=1000) is None
assert m.art_step({"scout-safety": "Red team."}, now=1600) is None  # not asked again the same day
st = json.load(open(os.path.join(m.ROLE_ART, "state.json")))
assert "not trusted" in st["untrusted"], st
print("ok")
PY
  [ "$status" -eq 0 ]
  [ "${lines[${#lines[@]}-1]}" = "ok" ]
  grep -q 'sib trusted .*/art/jobs/office-art-1000' "$STUB/sib-calls"
  [ "$(grep -c 'sib trusted' "$STUB/sib-calls")" = "1" ]
  ! grep -q 'sib spawn' "$STUB/sib-calls"
}

