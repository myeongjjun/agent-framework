#!/usr/bin/env bats
# brief decided — a decision the user made in a session pane reaches the area Decision log (by:user)
# and, from there, the agent committee's decisions pack.

BRIEF="$BATS_TEST_DIRNAME/../cmux/brief"
DECIDED="$BATS_TEST_DIRNAME/../cmux/brief-decided"
LEAD="$BATS_TEST_DIRNAME/../cmux/brief-lead"
AS="$BATS_TEST_DIRNAME/../bin/agent-scout"

setup() {
  T="$BATS_TEST_TMPDIR"
  W="$T/work"
  mkdir -p "$W"
  export BRIEF_AREAS="$T/orch-areas.md" BRIEF_LOCAL="$T/orch-local.md" BRIEF_LEAD_CALLS="$T/lead-calls.jsonl"
  export BRIEF_DECIDED_STATE="$T/decided.json" BRIEF_DECIDED_NOW="12-02 14:00" CMUX_PANEL_ID="PANE-1"
  cat >"$BRIEF_AREAS" <<EOF
# orch area profiles

## A. 에이전트 도구

### Scope
- Covers: \`$W\`, cmux 데스크 도구(\`brief\`)

### Permissions
| kind | level |
|---|---|
| answer | advise |
| rules | decide |

### Decision log
- 11-23 18:38 | rules | by:user | 스킬 description 은 영어로 둔다 | ref:abc1234

### Lessons
- 한 줄
EOF
  : >"$BRIEF_LOCAL"
}

# one selection dialog: question, options, the answer, multiSelect
dialog() {  # id ts question answer [multi]
  python3 - "$@" <<'EOF'
import json, sys
tid, ts, q, a = sys.argv[1:5]
multi = len(sys.argv) > 5
print(json.dumps({"type": "user", "cwd": __import__("os").environ["W"], "timestamp": ts,
  "message": {"content": [{"type": "tool_result", "tool_use_id": tid, "content": "The user answered"}]},
  "toolUseResult": {"questions": [{"question": q, "multiSelect": multi,
    "options": [{"label": "만들지 않음"}, {"label": "lint 를 만든다"}, {"label": "보류"}]}],
    "answers": {q: a}, "annotations": {}}}, ensure_ascii=False))
EOF
}

@test "a picked option lands in the area log as by:user; the committee's decisions pack carries it" {
  export W
  dialog tu1 2026-12-02T05:00:00Z "제목 개수 lint 를 만들까요?" "만들지 않음" >"$T/tr.jsonl"
  run "$DECIDED" harvest --transcript "$T/tr.jsonl" --ref title-lint
  [ "$status" -eq 0 ]
  grep -qx -- "- 12-02 14:00 | answer | by:user | 제목 개수 lint 를 만들까요? → 만들지 않음 (선택 창) | ref:title-lint" "$BRIEF_AREAS"
  # the line sits inside the Decision log block, before Lessons
  awk '/^### Decision log/{on=1} /^### Lessons/{on=0} on' "$BRIEF_AREAS" | grep -q "만들지 않음 (선택 창)"

  # the committee's decisions pack: user decisions first, so the length cut never drops them
  export AGENT_SCOUT_AREAS="$BRIEF_AREAS" AGENT_SCOUT_DESK="$T/desk" AGENT_SCOUT_ASKED="$T/asked.json"
  export AGENT_SCOUT_CONFIG="$T/scouts.md" AGENT_SCOUT_ROSTER="$T/roster.md" AGENT_SCOUT_HR="$T/hr"
  export AGENT_SCOUT_AGENTS="$T/agents" AGENT_SCOUT_SKILLS="$T/skills" AGENT_SCOUT_CLAUDE_DIR="$T/claude"
  export AGENT_SCOUT_CODEX_DIR="$T/codex" AGENT_SCOUT_BRIEFS="$T/briefs" AGENT_SCOUT_LOCAL="$T/local.md"
  export AGENT_SCOUT_TODAY="2026-12-02"
  mkdir -p "$T/desk" "$T/agents" "$T/skills" "$T/claude" "$T/codex" "$T/briefs"
  printf '## Members\n| member | runner | agent | model | approach | evidence | status |\n|---|---|---|---|---|---|---|\n| handoff | codex | scout-handoff | default | c | decisions | on |\n\n## Quorum\n- days: 21\n' >"$AGENT_SCOUT_CONFIG"
  # a long desk history ahead of the log must not push the user's decision out of the pack
  python3 -c 'print("# 261201\n## 결정 필요\n" + "".join(f"- desk item {i} " + "x" * 300 + "\n" for i in range(400)))' >"$T/desk/261201.md"
  run "$AS" scan --json
  [ "$status" -eq 0 ]
  echo "$output" | python3 -c '
import json, sys
p = json.load(sys.stdin)["packs"]["decisions"]
first = p.splitlines()[1]
assert "by:user" in first and "만들지 않음 (선택 창)" in first, first
assert len(p) <= 60000 + 200 and "스킬 description 은 영어로" in p
'
}

@test "an answer typed into Other is not logged; a second harvest writes nothing twice" {
  export W
  { dialog tu1 2026-12-02T05:00:00Z "lint 를 만들까요?" "보류"
    dialog tu2 2026-12-02T05:01:00Z "시안은 어느 쪽?" "이건 없애는 거야?"; } >"$T/tr.jsonl"
  run "$DECIDED" harvest --transcript "$T/tr.jsonl" --ref s
  [ "$status" -eq 0 ]
  [[ "$output" == *"직접 쓴 답 1건은 남기지 않음"* ]] || false
  [ "$(grep -c '| by:user |' "$BRIEF_AREAS")" -eq 2 ]
  ! grep -q "없애는 거야" "$BRIEF_AREAS" || false
  run "$DECIDED" harvest --transcript "$T/tr.jsonl" --ref s
  [ "$(grep -c '| by:user |' "$BRIEF_AREAS")" -eq 2 ]
}

@test "multiSelect picks are joined; a dialog outside every area is not logged" {
  export W
  dialog tu1 2026-12-02T05:00:00Z "무엇을 할까요?" "만들지 않음, 보류" multi >"$T/tr.jsonl"
  run "$DECIDED" harvest --transcript "$T/tr.jsonl"
  grep -q "무엇을 할까요? → 만들지 않음, 보류 (선택 창)" "$BRIEF_AREAS"
  W="$T/elsewhere" dialog tu9 2026-12-02T05:00:00Z "다른 곳?" "보류" >"$T/tr2.jsonl"
  run "$DECIDED" harvest --transcript "$T/tr2.jsonl"
  [[ "$output" == *"영역을 찾지 못한 선택 1건"* ]] || false
  ! grep -q "다른 곳" "$BRIEF_AREAS" || false
}

@test "a pick after the lead passed the question up is marked asked, with the call's kind; only once" {
  export W
  # the lead advises (answer is advise): it records the call from this pane
  export BRIEF_LEAD_CMD="python3 -c 'import json; print(json.dumps({\"verdict\":\"decide\",\"decision\":\"만들지 않음\",\"reason\":\"r\"}))'"
  run "$LEAD" A "제목 개수 lint 를 만들까요?" --kind answer
  [ "$status" -eq 0 ]
  [[ "$output" == *"권고"* ]] || false
  grep -q '"verdict": "advise"' "$BRIEF_LEAD_CALLS"
  ts=$(python3 -c 'import datetime; print((datetime.datetime.now(datetime.timezone.utc) + datetime.timedelta(minutes=1)).strftime("%Y-%m-%dT%H:%M:%SZ"))')
  ts2=$(python3 -c 'import datetime; print((datetime.datetime.now(datetime.timezone.utc) + datetime.timedelta(minutes=2)).strftime("%Y-%m-%dT%H:%M:%SZ"))')
  { dialog tu1 "$ts" "제목 개수 lint 를 만들까요?" "만들지 않음"
    dialog tu2 "$ts2" "다음은?" "보류"; } >"$T/tr.jsonl"
  run "$DECIDED" harvest --transcript "$T/tr.jsonl"
  grep -q "| answer | by:user | 제목 개수 lint 를 만들까요? → 만들지 않음 (선택 창) | ref:- | asked | via:lead$" "$BRIEF_AREAS"
  grep -q "다음은? → 보류 (선택 창) | ref:-$" "$BRIEF_AREAS"
}

@test "the session records a decision the user typed; another pane's lead call does not mark it asked" {
  echo '{"at": '"$(date +%s)"', "panel": "OTHER", "area": "A. 에이전트 도구", "kind": "rules", "verdict": "escalate", "question": "q"}' >"$BRIEF_LEAD_CALLS"
  cd "$W"
  run "$DECIDED" "제목 개수 lint 는 만들지 않는다" --said "그거 안 만들어도 돼" --kind rules --ref s1
  [ "$status" -eq 0 ]
  grep -q '| rules | by:user | 제목 개수 lint 는 만들지 않는다("그거 안 만들어도 돼") | ref:s1$' "$BRIEF_AREAS"
  run "$DECIDED" "범위 밖" --area Z
  [ "$status" -eq 1 ]
  run "$DECIDED" "desk 가 올린 것" --asked --ref s2
  grep -q "desk 가 올린 것 | ref:s2 | asked$" "$BRIEF_AREAS"
}

@test "brief report logs the session's dialog picks (end to end, stub cmux)" {
  export W HOME="$T/home"
  export XDG_DATA_HOME="$HOME/.local/share" BRIEF_CMUX="$HOME/bin/cmux" BRIEF_DESK_PANEL=DESK BRIEF_PATROL_MIN=0
  mkdir -p "$HOME/bin" "$HOME/.cache/cmux" "$HOME/.claude/projects/p"
  printf '#!/usr/bin/env bash\ncase "$1 $2" in\n  "agent message") echo %s ;;\n  "current --json") echo %s ;;\n  *) : ;;\nesac\n' \
    "'{\"id\":\"m1\",\"state\":\"queued\"}'" "'{\"items\":[]}'" >"$BRIEF_CMUX"
  chmod +x "$BRIEF_CMUX"
  echo '{"snap": {"PANE-1": {"title": "title-lint", "session": "sid-a", "agent": "claude", "cwd": "'"$W"'"}}}' \
    >"$HOME/.cache/cmux/brief-patrol.json"
  dialog tu1 2026-12-02T05:00:00Z "제목 개수 lint 를 만들까요?" "만들지 않음" >"$HOME/.claude/projects/p/sid-a.jsonl"
  cd "$W"
  run "$BRIEF" report "done-report: ready did: x"
  [ "$status" -eq 0 ]
  grep -q "| answer | by:user | 제목 개수 lint 를 만들까요? → 만들지 않음 (선택 창) | ref:title-lint$" "$BRIEF_AREAS"
  run "$BRIEF" decided "직접 정한 것"
  [ "$status" -eq 0 ]
  grep -q "| answer | by:user | 직접 정한 것 | ref:title-lint$" "$BRIEF_AREAS"
}

@test "a decision from a folder outside the area's Scope stays out of its log, even with --area or a lead call" {
  mkdir -p "$T/elsewhere"
  cd "$T/elsewhere"
  run "$DECIDED" "다른 저장소의 결정" --said "응 삭제해" --area "A. 에이전트 도구"
  [ "$status" -eq 1 ]
  [[ "$output" == *"Covers 밖"* ]] || false
  echo '{"at": '"$(date +%s)"', "panel": "PANE-1", "area": "A. 에이전트 도구", "kind": "rules", "verdict": "escalate", "question": "q"}' >"$BRIEF_LEAD_CALLS"
  run "$DECIDED" "lead 를 거친 다른 저장소의 결정"
  [ "$status" -eq 1 ]
  W="$T/elsewhere" dialog tu7 2026-12-02T05:00:00Z "다른 곳 선택?" "보류" >"$T/tr.jsonl"
  run "$DECIDED" harvest --transcript "$T/tr.jsonl" --area A
  ! grep -q "다른 저장소\|다른 곳 선택" "$BRIEF_AREAS" || false
  cd "$W"
  run "$DECIDED" "범위 안의 결정" --area A
  [ "$status" -eq 0 ]
  grep -q "범위 안의 결정" "$BRIEF_AREAS"
}
