#!/usr/bin/env bats
# brief shelve / shelf: a new-root task (design or direction talk, a first look at a new idea) leaves one card on
# the shelf when it closes; the user lists the cards and reopens one. The desk's close refuses a root session
# without a card. Runs cmux/brief against a fake HOME, a fake cmux and a fake sib.

BRIEF="$BATS_TEST_DIRNAME/../cmux/brief"
A=AAAA-PANEL
DESK=DESK-PANEL

setup() {
  export HOME="$BATS_TEST_TMPDIR/home"
  mkdir -p "$HOME/.claude/projects/p" "$HOME/bin" "$HOME/.cache/cmux" "$HOME/work"
  export BRIEF_CMUX="$HOME/bin/cmux" BRIEF_DESK_PANEL="$DESK" BRIEF_PATROL_MIN=0 CMUX_PANEL_ID="$A"
  export BRIEF_SIB="$HOME/bin/sib" SHELF="$HOME/.local/share/cmux/shelf"
  export STUB="$HOME/stub"; mkdir -p "$STUB"
  cat > "$STUB/current.json" <<EOF
{"items":[{"label":"Idea talk","cwd":"$HOME/work","agents":[{"kind":"claude","state":"idle","session_id":"sid-a","last_activity_at":"2037-11-19T02:10:00Z"}],"projections":[{"panel_id":"$A","workspace_id":"W1"}]}]}
EOF
  echo '{"messages":[]}' > "$STUB/inbox.json"
  printf '  ❯ \n  ─────\n' > "$STUB/screen.txt"
  cat > "$BRIEF_CMUX" <<'EOF'
#!/usr/bin/env bash
echo "cmux $*" >> "$STUB/calls"
case "$1 $2" in
  "current --json") cat "$STUB/current.json" ;;
  "agent inbox") cat "$STUB/inbox.json" ;;
  "agent message") echo '{"id":"m1","state":"queued"}' ;;
  "list-workspaces --json") echo '{"workspaces":[]}' ;;
  "rpc workspace.list") echo '{"workspaces":[]}' ;;
  "rpc surface.list") echo '{"surfaces":[{"id":"x"},{"id":"y"}]}' ;;
  "rpc surface.input_state") echo '{"state":"empty"}' ;;
  read-screen*) cat "$STUB/screen.txt" ;;
  new-workspace*) echo "OK workspace:9" ;;
  list-pane-surfaces*) echo "* surface:42  terminal" ;;
  *) : ;;
esac
EOF
  # sib stub: `check` refuses with $STUB/check, `blocked` prints $STUB/blocked, a spawn records its arguments.
  cat > "$BRIEF_SIB" <<'EOF'
#!/usr/bin/env bash
case "$1" in
  check) echo "$*" >> "$STUB/checked"; [ ! -e "$STUB/check" ] || { cat "$STUB/check" >&2; exit 8; } ;;
  blocked) [ ! -e "$STUB/blocked" ] || printf '%s\t%s\n' "$2" "$(cat "$STUB/blocked")" ;;
  *) printf "%s\n" "$@" > "$STUB/sib-args"; echo "✓ sib x (claude) → workspace:7 surface:3" ;;
esac
EOF
  export BRIEF_START_WAIT=0
  # `open -b <app>` brings cmux to the front after a move; the stub only records it.
  printf '#!/usr/bin/env bash\necho "open $*" >> "$STUB/calls"\n' > "$HOME/bin/open"
  export PATH="$HOME/bin:$PATH"
  chmod +x "$BRIEF_CMUX" "$BRIEF_SIB" "$HOME/bin/open"
  # The session's transcript: its first user request, then a meta line that is not a request.
  cat > "$HOME/.claude/projects/p/sid-a.jsonl" <<'EOF'
{"type":"user","isMeta":true,"timestamp":"2025-11-19T01:00:00Z","message":{"content":"<command-name>/clear</command-name>"}}
{"type":"user","timestamp":"2025-11-19T01:00:01Z","message":{"content":"설계 논의 세션을 따로 보관하고 싶어"}}
EOF
}

shelve() {
  python3 "$BRIEF" shelve --title "Idea shelf for design talks" --ask "A or B?" --ask "extend retention?" \
    --so-far "B looks best" --next "pick B" --artifacts "/tmp/p.md" --brief "Build the idea shelf.
Read the proposal first." "$@"
}

@test "shelve: one card with the fields the tool fills (cwd, resume, first request, retention date)" {
  run shelve --area A
  [ "$status" -eq 0 ]
  [[ "$output" == "선반에 올림: $SHELF/"*"-idea-shelf-for-design-talks.md" ]] || false
  card="$(ls "$SHELF"/*.md)"
  grep -q '^# Idea shelf for design talks$' "$card"
  grep -q '^- 상태: open · 올린 날: .* · 영역: A$' "$card"
  grep -q '^- 시작한 말 (사용자): "설계 논의 세션을 따로 보관하고 싶어"$' "$card"
  grep -q '^  - A or B?$' "$card"
  grep -q "^- 다시 열기: cd ~/work && claude --resume sid-a   (기록 보존 기한: [0-9-]*)$" "$card"
  grep -q '^  Read the proposal first.$' "$card"
}

@test "shelve: needs a title and a restart brief; a second shelve rewrites the same card" {
  run python3 "$BRIEF" shelve --title "x"
  [ "$status" -ne 0 ]
  [[ "$output" == *"--brief"* ]] || false
  shelve
  run shelve --state parked
  [[ "$output" == "고쳐 씀: "* ]] || false
  [ "$(ls "$SHELF" | wc -l | tr -d ' ')" = 1 ]
  grep -q '^- 상태: parked' "$SHELF"/*.md
}

@test "shelve: the same --slug on a later day rewrites that card, not a new dated one" {
  mkdir -p "$SHELF"
  printf '<!-- shelf: {"session": "sid-old", "at": 1699963200, "first": "keep the old first words"} -->\n# Idea talk\n- 상태: open · 올린 날: 11-14\n- 열린 질문:\n  - 없음\n- 새로 시작용 브리프:\n  Old brief.\n' > "$SHELF/231114-idea-talk.md"
  run shelve --slug idea-talk
  [ "$status" -eq 0 ]
  [ "$output" = "고쳐 씀: $SHELF/231114-idea-talk.md" ]
  [ "$(ls "$SHELF" | wc -l | tr -d ' ')" = 1 ]
  grep -q '^# Idea shelf for design talks$' "$SHELF/231114-idea-talk.md"
  grep -q '^- 상태: open · 올린 날: 11-14$' "$SHELF/231114-idea-talk.md"
  grep -q '^- 시작한 말 (사용자): "keep the old first words"$' "$SHELF/231114-idea-talk.md"
}

@test "shelve: a card whose name only starts with the slug is not that slug's card" {
  mkdir -p "$SHELF"
  printf '<!-- shelf: {"session": "sid-old", "at": 1700000000} -->\n# Other\n- 상태: open · 올린 날: 11-14\n' > "$SHELF/231114-idea-talk-more.md"
  run shelve --slug idea-talk
  [[ "$output" == "선반에 올림: $SHELF/"*"-idea-talk.md"* ]] || false
  [ "$(ls "$SHELF" | wc -l | tr -d ' ')" = 2 ]
  grep -q '^# Other$' "$SHELF/231114-idea-talk-more.md"
}

@test "shelf: lists open and parked cards with numbers; set hides adopted, --all keeps the numbers" {
  shelve
  mkdir -p "$SHELF"
  printf '# Older idea\n- 상태: open · 올린 날: 11-01\n- 열린 질문:\n  - 없음\n- 새로 시작용 브리프:\n  Do it.\n' > "$SHELF/000101-older.md"
  run python3 "$BRIEF" shelf
  [[ "${lines[0]}" == *"1. 🌱 "*"Older idea  · 열린 질문 0"* ]] || false
  [[ "${lines[1]}" == *"2. 🌱 "*"Idea shelf for design talks  · 열린 질문 2"* ]] || false
  run python3 "$BRIEF" shelf set 1 adopted
  [ "$status" -eq 0 ]
  run python3 "$BRIEF" shelf
  [[ "$output" != *"Older idea"* ]] || false
  [[ "${lines[0]}" == *"2. 🌱 "* ]] || false
  run python3 "$BRIEF" shelf --all
  [[ "$output" == *"1. ✓ "*"Older idea"* ]] || false
  run python3 "$BRIEF" shelf set 2 maybe
  [ "$status" -ne 0 ]
}

# The shelving session has closed: no pane of the card is open.
no_sessions() { echo '{"items":[]}' > "$STUB/current.json"; }

@test "shelf open: a card whose transcript exists resumes it in a new workspace; parked goes back to open" {
  shelve --state parked
  no_sessions
  run python3 "$BRIEF" shelf open 1
  [ "$status" -eq 0 ]
  [[ "$output" == "다시 엶: Idea shelf for design talks — 대화를 이어서 엶 (workspace:9)"* ]] || false
  grep -q "cmux new-workspace --name 🌱 Idea shelf for design talks --cwd $HOME/work" "$STUB/calls"
  grep -q "cmux send --surface surface:42 --workspace workspace:9 exec claude --resume sid-a" "$STUB/calls"
  grep -q "cmux send-key --surface surface:42 --workspace workspace:9 enter" "$STUB/calls"
  grep -q '^- 상태: open' "$SHELF"/*.md
  [ ! -e "$STUB/sib-args" ]
}

@test "shelf open: without a transcript the restart brief starts a new session through sib" {
  shelve
  no_sessions
  rm "$HOME/.claude/projects/p/sid-a.jsonl"
  run python3 "$BRIEF" shelf open design
  [ "$status" -eq 0 ]
  [[ "$output" == *"새로 시작용 브리프로 새 세션"* ]] || false
  grep -qx spawn "$STUB/sib-args"
  grep -qx -- "--new-workspace" "$STUB/sib-args"
  grep -qx -- "--root" "$STUB/sib-args"
  grep -q "Build the idea shelf." "$STUB/sib-args"
  grep -q "$SHELF/" "$STUB/sib-args"
}

@test "shelf open: the resumed workspace and the spawned one come to the front" {
  shelve
  no_sessions
  run python3 "$BRIEF" shelf open 1
  [ "$status" -eq 0 ]
  grep -q "cmux select-workspace --workspace workspace:9" "$STUB/calls"
  grep -q "open -b com.cmuxterm.app" "$STUB/calls"
  rm "$HOME/.claude/projects/p/sid-a.jsonl" "$STUB/calls"
  run python3 "$BRIEF" shelf open 1
  [ "$status" -eq 0 ]
  grep -q "cmux select-workspace --workspace workspace:7" "$STUB/calls"
}

@test "shelf open: a card whose session is already open goes to that pane; no second session" {
  shelve --state parked
  card="$(basename "$(ls "$SHELF"/*.md)" .md)"
  run python3 "$BRIEF" shelf open "$card"
  [ "$status" -eq 0 ]
  [[ "$output" == *"이미 열려 있어 그 pane 으로 감 (Idea talk)"* ]] || false
  grep -q "cmux focus-panel --panel $A --workspace W1" "$STUB/calls"
  if grep -q "new-workspace" "$STUB/calls"; then false; fi
  [ ! -e "$STUB/sib-args" ]
  grep -q '^- 상태: open' "$SHELF"/*.md
}

@test "shelf open: a pane spawned from the restart brief counts as the card's open session" {
  shelve
  card="$(basename "$(ls "$SHELF"/*.md)" .md)"
  python3 - "$SHELF" <<'PY'
import glob, sys
p = glob.glob(sys.argv[1] + '/*.md')[0]
open(p, 'w').write(open(p).read().replace('"session": "sid-a"', '"session": ""').replace('"panel": "AAAA-PANEL"', '"panel": ""'))
PY
  printf '{"items":[{"label":"shelf-%s 브리프 작업","cwd":"%s","agents":[{"kind":"claude","state":"idle","session_id":"sid-new","last_activity_at":"2037-11-19T02:10:00Z"}],"projections":[{"panel_id":"BBBB-PANEL","workspace_id":"W2"}]}]}' \
    "${card:7:24}" "$HOME/work" > "$STUB/current.json"
  run python3 "$BRIEF" shelf open 1
  [ "$status" -eq 0 ]
  grep -q "cmux focus-panel --panel BBBB-PANEL --workspace W2" "$STUB/calls"
  [ ! -e "$STUB/sib-args" ]
}

@test "shelf open: a whole card name picks that card even when another card's name contains it" {
  mkdir -p "$SHELF"
  printf '<!-- shelf: {"cwd": "~/work"} -->\n# One\n- 상태: open · 올린 날: 11-14\n- 새로 시작용 브리프:\n  One.\n' > "$SHELF/231114-talk.md"
  printf '# Two\n- 상태: open · 올린 날: 11-14\n- 새로 시작용 브리프:\n  Two.\n' > "$SHELF/231114-talk-2.md"
  no_sessions
  run python3 "$BRIEF" shelf open 231114-talk
  [ "$status" -eq 0 ]
  [[ "$output" == "다시 엶: One —"* ]] || false
}

@test "shelf open: Codex resume keeps the new terminal environment instead of the old shell snapshot" {
  shelve --state parked
  python3 - "$SHELF" <<'PY'
import glob, os, sys
p = glob.glob(sys.argv[1] + '/*.md')[0]
text = open(p).read().replace('"agent": "claude"', '"agent": "codex"')
open(p, 'w').write(text)
folder = os.path.expanduser('~/.codex/sessions/2030/01/01')
os.makedirs(folder)
open(folder + '/rollout-sid-a.jsonl', 'w').write('{}\n')
PY
  no_sessions
  run python3 "$BRIEF" shelf open 1
  [ "$status" -eq 0 ]
  grep -q 'exec codex -c features.shell_snapshot=false resume sid-a' "$STUB/calls"
  [ ! -e "$STUB/sib-args" ]
}

@test "close gate: a kind: root report without a card keeps the pane; with the card it closes as root" {
  python3 "$BRIEF" report "done-report: ready
kind: root
did: compared options" >/dev/null
  run python3 "$BRIEF" done "$A" --verified "report matches"
  [ "$status" -eq 1 ]
  [[ "$output" == *"닫지 않음"*"선반 카드가 없습니다"*"brief shelve"* ]] || false
  ! grep -q close-surface "$STUB/calls" || false
  shelve
  run python3 "$BRIEF" done "$A" --verified "report matches, card on shelf"
  [ "$status" -eq 0 ]
  grep -q close-surface "$STUB/calls"
  grep -q '"kind": "root"' "$HOME/.cache/cmux/brief-closed.jsonl"
  run python3 "$BRIEF" closed
  [[ "$output" == "🌱 "*"Idea talk"*"선반: $SHELF/"* ]]
}

@test "close gate: a work session closes as before; a parked report counts as root" {
  run python3 "$BRIEF" done "$A" --verified "work task"
  [ "$status" -eq 0 ]
  ! grep -q '"kind"' "$HOME/.cache/cmux/brief-closed.jsonl" || false
  python3 "$BRIEF" report "done-report: parked
did: half way" >/dev/null
  run python3 "$BRIEF" done "$A" --verified "parked"
  [ "$status" -eq 1 ]
}

@test "patrol: a report row carries kind root" {
  python3 "$BRIEF" report "done-report: ready
kind: root" >/dev/null
  # The desk never read it as a message: it comes back in patrol with kind.
  run python3 "$BRIEF" patrol --read
  [[ "$output" == *'"ev":"report"'*'"kind":"root"'* ]]
}

@test "shelf pick: once a day, related words first, and three unanswered offers park the card" {
  shelve
  mkdir -p "$SHELF"
  printf '# Older idea\n- 상태: open · 올린 날: 11-01\n- 열린 질문:\n  - why?\n- 새로 시작용 브리프:\n  Do it.\n' > "$SHELF/000101-older.md"
  run python3 "$BRIEF" shelf pick retention
  [ "$status" -eq 0 ]
  [[ "$output" == "선반에서: Idea shelf for design talks — 열린 질문 A or B? · 다시 열기 \`brief shelf open 2\`" ]] || false
  run python3 "$BRIEF" shelf pick
  [ "$status" -eq 1 ]
  [[ "$output" == *"오늘 이미"* ]] || false
  # Two more unanswered offers on later days (rewrite offered_at to the past) park it.
  for _ in 1 2; do
    python3 - "$SHELF" <<'EOF'
import json, os, re, sys
for f in os.listdir(sys.argv[1]):
    p = os.path.join(sys.argv[1], f); t = open(p).read()
    t = re.sub(r'"offered_at": \d+', '"offered_at": 1', t)
    open(p, "w").write(t)
EOF
    python3 "$BRIEF" shelf set 1 adopted >/dev/null
    run python3 "$BRIEF" shelf pick
    [ "$status" -eq 0 ]
  done
  grep -q '^- 상태: parked' "$SHELF"/*-idea-shelf-for-design-talks.md
}

@test "shelf --summary: count, new this week, oldest card; an empty shelf says 0" {
  run python3 "$BRIEF" shelf --summary
  [ "$output" = "선반 0개" ]
  shelve
  run python3 "$BRIEF" shelf --summary
  [[ "$output" == "선반 1개(이번 주 새로 1) · 가장 오래된 것: Idea shelf for design talks (brief shelf open 1)" ]]
}

@test "close gate: kind: root or parked quoted in the report body is not a root report" {
  python3 "$BRIEF" report "done-report: ready
kind: work
did: close gate (kind: root·parked 보고는 카드 없으면 거부), done-report: parked 로 보고하게 함" >/dev/null
  run python3 "$BRIEF" done "$A" --verified "report matches"
  [ "$status" -eq 0 ]
  grep -q close-surface "$STUB/calls"
  ! grep -q '"kind"' "$HOME/.cache/cmux/brief-closed.jsonl"
}

@test "close gate: a later kind: work report clears an earlier root mark" {
  python3 "$BRIEF" report "done-report: ready
kind: root" >/dev/null
  python3 "$BRIEF" report "done-report: ready
- kind: work" >/dev/null
  run python3 "$BRIEF" done "$A" --verified "report matches"
  [ "$status" -eq 0 ]
}

@test "shelve: a desk-placed session's card quotes the user's words from the brief's Context, not the preamble" {
  cat > "$HOME/.claude/projects/p/sid-a.jsonl" <<'EOF2'
{"type":"user","timestamp":"2025-11-19T01:00:01Z","message":{"content":"Before the first search or edit, call the scope checker with this brief. Context: 사용자의 말(11-25): '설계 논의는 따로 보관하고 나중에 열어 보고 싶어. 데스크 조정이 필요하겠지?' 지금 데스크는 바로 닫는다. Goal: 조사한다. --- completion contract (from sib) --- Scope: one task"}}
EOF2
  shelve
  grep -q '^- 시작한 말 (사용자): "설계 논의는 따로 보관하고 나중에 열어 보고 싶어. 데스크 조정이 필요하겠지?"$' "$SHELF"/*.md
}

# Replay (ADR-011): placed as research, the user approved applying in the pane, the session committed and pushed and
# asked the user where to run the sync. The desk then told it the task was new-root; it wrote a card with the
# pending question as an open question, reported kind: root, and the desk closed it minutes after the user's input.
ago() {  # BSD date -r, then GNU date -d @ (CI)
  local t=$(( $(date -u +%s) - $1 ))
  date -u -r "$t" +%Y-%m-%dT%H:%M:%SZ 2>/dev/null || date -u -d "@$t" +%Y-%m-%dT%H:%M:%SZ
}

applied_session() {
  local in asked
  in=$(ago 720); asked=$(ago 540)
  cat > "$HOME/.claude/projects/p/sid-a.jsonl" <<JSONL
{"type":"user","timestamp":"2025-11-25T01:47:17Z","message":{"content":"Context: 사용자의 말(11-25): '문서가 너무 많아, 정리 방안을 찾아봐'. 조사와 제안까지다.  --- completion contract (from sib) --- Scope: ..."}}
{"type":"user","timestamp":"2025-11-25T02:00:34Z","message":{"content":"좋아 이대로 적용해줘"}}
{"type":"assistant","timestamp":"2025-11-25T02:05:00Z","message":{"content":[{"type":"tool_use","name":"Bash","input":{"command":"cd ~/work && git add index.html && git commit -q -F - <<'X'\nindex\nX\ngit pull -q --rebase && git push -q origin main"}}]}}
{"type":"user","timestamp":"$in","message":{"content":"아니 폴더를 repo 단위로 먼저 나누고 시간으로"}}
{"type":"assistant","timestamp":"$asked","message":{"content":[{"type":"text","text":"자동으로 돌리려면 실행할 곳을 정해 주세요."}]}}
JSONL
}

applied_root_report() {
  python3 "$BRIEF" report "done-report: ready
kind: root
did: 문서 정리 조사 후 적용 — 목차 묶음
artifacts: docs repo aaa1111·bbb2222 (main push)
running: 없음. 사용자에게 물은 것 1건: 동기화 자동 실행처 — 카드 --ask 에 기록
remaining: none" >/dev/null
}

@test "applied-work replay: an applied session cannot write a shelf card" {
  applied_session
  run shelve
  [ "$status" -eq 1 ]
  [[ "$output" == *"선반에 올리지 않음"*"git commit"*"kind: work"* ]] || false
  [ -z "$(ls "$SHELF" 2>/dev/null)" ]
}

@test "applied-work replay: a kind: root report from an applied session does not close, even with a card" {
  applied_session
  mkdir -p "$SHELF"
  printf '<!-- shelf: {"session": "sid-a"} -->\n# docs\n- 새로 시작용 브리프:\n  restart here\n' > "$SHELF/251125-docs.md"
  applied_root_report
  run python3 "$BRIEF" done "$A" --verified "card has 4 open questions and a brief"
  [ "$status" -eq 1 ]
  [[ "$output" == *"닫지 않음"*"적용까지 간 일"*"kind: work"* ]] || false
  ! grep -q close-surface "$STUB/calls" || false
  [ ! -f "$HOME/.cache/cmux/brief-closed.jsonl" ]
}

# 12-01: a session that ran no commit was refused a card because a sib prompt in a Bash heredoc and a quoted
# argument held the words 'git commit'. Only a git commit/merge/cherry-pick/revert/push run by the shell counts.
words_session() {
  python3 - "$HOME/.claude/projects/p/sid-a.jsonl" <<'PY2'
import json, sys
cmds = ["cat > /tmp/p.md <<'EOF'\nGoal: compare.\nDone when: git commit locally (no push), then git merge the branch.\nEOF\nsib spawn x-post --prompt-file /tmp/p.md",
        'sib send x-post "when you are done, git commit and git push"',
        "echo 'next: git cherry-pick abc' && grep -n 'git commit' notes.md"]
with open(sys.argv[1], "a") as f:
    for c in cmds:
        f.write(json.dumps({"type": "assistant", "timestamp": "2025-11-25T02:05:00Z",
                            "message": {"content": [{"type": "tool_use", "name": "Bash", "input": {"command": c}}]}}) + "\n")
PY2
}

@test "shelve: 'git commit' inside a heredoc or a quoted message is not a commit; the card is written" {
  words_session
  run shelve
  [ "$status" -eq 0 ]
  [ -n "$(ls "$SHELF")" ]
}

@test "shelve: a real commit after cd, with git -C, or a merge still blocks the card" {
  for c in 'cd ~/work && git -C . commit -qm x' 'if true; then git merge --ff-only topic; fi' 'git -C ~/work cherry-pick abc'; do
    rm -rf "$SHELF"
    python3 -c 'import json,sys; print(json.dumps({"type":"assistant","timestamp":"2025-11-25T02:05:00Z","message":{"content":[{"type":"tool_use","name":"Bash","input":{"command":sys.argv[1]}}]}}))' "$c" \
      >> "$HOME/.claude/projects/p/sid-a.jsonl"
    run shelve
    [ "$status" -eq 1 ]
    [[ "$output" == *"선반에 올리지 않음"*"git"* ]] || false
    sed -i.bak '$d' "$HOME/.claude/projects/p/sid-a.jsonl"
  done
}

@test "close gate: a root report with a pending question in running does not close until running is none" {
  shelve
  python3 "$BRIEF" report "done-report: ready
kind: root
running: pending user answer in this pane: option A or B" >/dev/null
  run python3 "$BRIEF" done "$A" --verified "card ok"
  [ "$status" -eq 1 ]
  [[ "$output" == *"남은 것이 있습니다"*"option A or B"* ]] || false
  python3 "$BRIEF" report "done-report: ready
kind: root
running: none" >/dev/null
  run python3 "$BRIEF" done "$A" --verified "card ok"
  [ "$status" -eq 0 ]
}

@test "close gate: a root session the user typed into after its report stays open; a parked report after it closes" {
  shelve
  python3 "$BRIEF" report "done-report: ready
kind: root
running: none" >/dev/null
  printf '{"type":"user","timestamp":"%s","message":{"content":"B 안으로 하자"}}\n' "$(ago -5)" >> "$HOME/.claude/projects/p/sid-a.jsonl"
  run python3 "$BRIEF" done "$A" --verified "card ok"
  [ "$status" -eq 1 ]
  [[ "$output" == *"마지막 보고 뒤"*"B 안으로 하자"* ]] || false
  # The session's parked report comes after the user's words (written with a later time instead of waiting).
  printf '{"panel":"%s","at":%s,"state":"parked","kind":"root","text":"done-report: parked\\nrunning: none"}\n' \
    "$A" "$(( $(date +%s) + 10 ))" >> "$HOME/.cache/cmux/brief-ledger.jsonl"
  run python3 "$BRIEF" done "$A" --verified "user put it off"
  [ "$status" -eq 0 ]
}

@test "done-request: kind: root only for a task that changed nothing; unsure means ordinary work" {
  run python3 "$BRIEF" done "$A"
  [[ "$output" == *"kind: root\` only when this task changed nothing"* ]] || false
  [[ "$output" == *"when unsure, the task is ordinary work: no card"* ]]
}

@test "shelve: an --ask that opens with a bare demonstrative warns on stderr; the card is still written" {
  run --separate-stderr python3 "$BRIEF" shelve --title "Review card" --ask "이 판정을 Comment로 게시할까요?" \
    --ask "heimdallr #13 판정을 게시할까요?" --brief "Review heimdallr #13."
  [ "$status" -eq 0 ]
  [[ "$output" == "선반에 올림: $SHELF/"* ]] || false
  [ "$(printf '%s\n' "$stderr" | grep -c '경고: 질문 제목이 지시어로')" -eq 1 ]
  grep -q '이 판정을 Comment로 게시할까요?' "$SHELF"/*.md
}

@test "shelf open: a folder the agent would not start in opens nothing and says what the user must do" {
  shelve --state parked
  no_sessions
  echo "sib: Claude does not trust /x yet." > "$STUB/check"
  run python3 "$BRIEF" shelf open 1
  [ "$status" -eq 1 ]
  [[ "$output" == *"카드를 열지 않았습니다"*"Claude does not trust /x yet."* ]] || false
  grep -qx "check $HOME/work" "$STUB/checked"
  ! grep -q "new-workspace" "$STUB/calls" || false
  [ ! -e "$STUB/sib-args" ]
  grep -q '^- 상태: parked' "$SHELF"/*.md
}

@test "shelf open: a removed folder never falls back to home; --workdir starts from the restart brief there" {
  shelve
  no_sessions
  rmdir "$HOME/work"; mkdir "$HOME/else"
  run python3 "$BRIEF" shelf open 1
  [ "$status" -eq 1 ]
  [[ "$output" == *"폴더가 없습니다: $HOME/work"*"brief shelf open 1 --workdir"* ]] || false
  ! grep -q "new-workspace" "$STUB/calls" || false
  run python3 "$BRIEF" shelf open 1 --workdir "$HOME/else"
  [ "$status" -eq 0 ]
  grep -qx "$HOME/else" "$STUB/sib-args"
  [[ "$output" == *"대신 ~/else 에서 새로 시작용 브리프로"* ]]
}

@test "shelf open: the card of a removed sib worktree starts in its repository" {
  mkdir -p "$SHELF" "$HOME/repo"
  printf '<!-- shelf: {"session": "sid-a", "cwd": "~/repo/.sib/worktrees/gone"} -->\n# Gone\n- 상태: open · 올린 날: 11-14\n- 새로 시작용 브리프:\n  Go on.\n' > "$SHELF/231114-gone.md"
  no_sessions
  run python3 "$BRIEF" shelf open 1
  [ "$status" -eq 0 ]
  grep -qx "$HOME/repo" "$STUB/sib-args"
  ! grep -q -- "--resume" "$STUB/calls" || false
}

@test "shelf open: a resumed pane that stops at a dialog is reported, and the card stays parked" {
  shelve --state parked
  no_sessions
  echo "trust dialog" > "$STUB/blocked"
  run python3 "$BRIEF" shelf open 1
  [ "$status" -eq 1 ]
  [[ "$output" == *"시작 화면에 멈췄습니다(trust dialog)"* ]] || false
  grep -q '^- 상태: parked' "$SHELF"/*.md
}
