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
  printf '#!/usr/bin/env bash\nprintf "%%s\\n" "$@" > "$STUB/sib-args"\n' > "$BRIEF_SIB"
  chmod +x "$BRIEF_CMUX" "$BRIEF_SIB"
  # The session's transcript: its first user request, then a meta line that is not a request.
  cat > "$HOME/.claude/projects/p/sid-a.jsonl" <<'EOF'
{"type":"user","isMeta":true,"timestamp":"2037-11-19T01:00:00Z","message":{"content":"<command-name>/clear</command-name>"}}
{"type":"user","timestamp":"2037-11-19T01:00:01Z","message":{"content":"설계 논의 세션을 따로 보관하고 싶어"}}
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
  [[ "$output" == "선반에 올림: $SHELF/"*"-idea-shelf-for-design-talks.md" ]]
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
  [[ "$output" == *"--brief"* ]]
  shelve
  run shelve --state parked
  [[ "$output" == "고쳐 씀: "* ]]
  [ "$(ls "$SHELF" | wc -l | tr -d ' ')" = 1 ]
  grep -q '^- 상태: parked' "$SHELF"/*.md
}

@test "shelf: lists open and parked cards with numbers; set hides adopted, --all keeps the numbers" {
  shelve
  mkdir -p "$SHELF"
  printf '# Older idea\n- 상태: open · 올린 날: 11-01\n- 열린 질문:\n  - 없음\n- 새로 시작용 브리프:\n  Do it.\n' > "$SHELF/000101-older.md"
  run python3 "$BRIEF" shelf
  [[ "${lines[0]}" == *"1. 🌱 "*"Older idea  · 열린 질문 0"* ]]
  [[ "${lines[1]}" == *"2. 🌱 "*"Idea shelf for design talks  · 열린 질문 2"* ]]
  run python3 "$BRIEF" shelf set 1 adopted
  [ "$status" -eq 0 ]
  run python3 "$BRIEF" shelf
  [[ "$output" != *"Older idea"* ]]
  [[ "${lines[0]}" == *"2. 🌱 "* ]]
  run python3 "$BRIEF" shelf --all
  [[ "$output" == *"1. ✓ "*"Older idea"* ]]
  run python3 "$BRIEF" shelf set 2 maybe
  [ "$status" -ne 0 ]
}

@test "shelf open: a card whose transcript exists resumes it in a new workspace; parked goes back to open" {
  shelve --state parked
  run python3 "$BRIEF" shelf open 1
  [ "$status" -eq 0 ]
  [[ "$output" == "다시 엶: Idea shelf for design talks — 대화를 이어서 엶 (workspace:9)"* ]]
  grep -q "cmux new-workspace --name 🌱 Idea shelf for design talks --cwd $HOME/work" "$STUB/calls"
  grep -q "cmux send --surface surface:42 --workspace workspace:9 exec claude --resume sid-a" "$STUB/calls"
  grep -q "cmux send-key --surface surface:42 --workspace workspace:9 enter" "$STUB/calls"
  grep -q '^- 상태: open' "$SHELF"/*.md
  [ ! -e "$STUB/sib-args" ]
}

@test "shelf open: without a transcript the restart brief starts a new session through sib" {
  shelve
  rm "$HOME/.claude/projects/p/sid-a.jsonl"
  run python3 "$BRIEF" shelf open design
  [ "$status" -eq 0 ]
  [[ "$output" == *"새로 시작용 브리프로 새 세션"* ]]
  grep -qx spawn "$STUB/sib-args"
  grep -qx -- "--new-workspace" "$STUB/sib-args"
  grep -qx -- "--root" "$STUB/sib-args"
  grep -q "Build the idea shelf." "$STUB/sib-args"
  grep -q "$SHELF/" "$STUB/sib-args"
}

@test "close gate: a kind: root report without a card keeps the pane; with the card it closes as root" {
  python3 "$BRIEF" report "done-report: ready
kind: root
did: compared options" >/dev/null
  run python3 "$BRIEF" done "$A" --verified "report matches"
  [ "$status" -eq 1 ]
  [[ "$output" == *"닫지 않음"*"선반 카드가 없습니다"*"brief shelve"* ]]
  ! grep -q close-surface "$STUB/calls"
  shelve
  run python3 "$BRIEF" done "$A" --verified "report matches, card on shelf"
  [ "$status" -eq 0 ]
  grep -q close-surface "$STUB/calls"
  grep -q '"kind": "root"' "$HOME/.cache/cmux/brief-closed.jsonl"
  run python3 "$BRIEF" closed
  [[ "$output" == "🌱 "*"Idea talk"*"선반: $SHELF/"* ]]
}

@test "close gate: a work session closes as before; --root asks for the card; a parked report counts as root" {
  run python3 "$BRIEF" done "$A" --verified "work task" --root
  [ "$status" -eq 1 ]
  run python3 "$BRIEF" done "$A" --verified "work task"
  [ "$status" -eq 0 ]
  ! grep -q '"kind"' "$HOME/.cache/cmux/brief-closed.jsonl"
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
  [[ "$output" == "선반에서: Idea shelf for design talks — 열린 질문 A or B? · 다시 열기 \`brief shelf open 2\`" ]]
  run python3 "$BRIEF" shelf pick
  [ "$status" -eq 1 ]
  [[ "$output" == *"오늘 이미"* ]]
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

@test "close gate: kind: root or parked quoted in the report body is not a root report (11-25)" {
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

@test "shelve: a desk-placed session's card quotes the user's words from the brief's Context, not the preamble (11-25)" {
  cat > "$HOME/.claude/projects/p/sid-a.jsonl" <<'EOF2'
{"type":"user","timestamp":"2037-11-19T01:00:01Z","message":{"content":"Before the first search or edit, call the scope checker with this brief. Context: 사용자의 말(11-25): '설계 논의는 따로 보관하고 나중에 열어 보고 싶어. 데스크 조정이 필요하겠지?' 지금 데스크는 바로 닫는다. Goal: 조사한다. --- completion contract (from sib) --- Scope: one task"}}
EOF2
  shelve
  grep -q '^- 시작한 말 (사용자): "설계 논의는 따로 보관하고 나중에 열어 보고 싶어. 데스크 조정이 필요하겠지?"$' "$SHELF"/*.md
}
