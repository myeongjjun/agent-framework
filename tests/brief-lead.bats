#!/usr/bin/env bats
# brief lead — the area lead call (docs/area-lead-design.md §9 stage 2).
# A fake model (BRIEF_LEAD_CMD) stands in for `claude -p`; it records whether it ran and what it got.

BRIEF="$BATS_TEST_DIRNAME/../cmux/brief"
LEAD="$BATS_TEST_DIRNAME/../cmux/brief-lead"

setup() {
  export BRIEF_AREAS="$BATS_TEST_TMPDIR/orch-areas.md" BRIEF_LOCAL="$BATS_TEST_TMPDIR/orch-local.md"
  export BRIEF_LEAD_CALLS="$BATS_TEST_TMPDIR/lead-calls.jsonl" BRIEF_LEAD_NOW="11-24 10:00" CALLED="$BATS_TEST_TMPDIR/called" PROMPT="$BATS_TEST_TMPDIR/prompt"
  export BRIEF_LEAD_USAGE_FILE="$BATS_TEST_TMPDIR/token-usage.jsonl"
  cat >"$BRIEF_AREAS" <<'EOF'
# orch area profiles

## A. 에이전트 도구

### Scope
- Covers: `~/src/agent-framework`

### Permissions
| kind | level |
|---|---|
| place | decide |
| answer | decide |
| close | decide |
| commit | decide |
| rules | advise |

### Trial
- Stage: 2

### Decision log
- 11-23 18:38 | rules | by:user | 스킬 description 은 영어로 둔다 | ref:abc1234

### Lessons

## B. 다른 영역

### Permissions
| kind | level |
|---|---|
| answer | user |

### Decision log
- 11-23 10:00 | place | by:desk | 무언가 | ref:x
EOF
  cat >"$BRIEF_LOCAL" <<'EOF'
## Approvals
- Approval rule:
- Ask-first areas (these override Do it, then report):
  - WidgetDB: any task about WidgetDB (the skills `wdb-ops`, `wdb-moves`, `widgetdb-*`; also `위젯디비`).

## Other
EOF
  fake '{"verdict":"decide","decision":"기존 결정대로 영어 description 을 유지한다","reason":"by:user 기록이 있다","based_on":["11-23 18:38 by:user"]}'
}

# fake <json>: the model replies with this JSON, wrapped like `claude -p --output-format json`.
fake() {
  printf '%s' "$1" >"$BATS_TEST_TMPDIR/reply"
  cat >"$BATS_TEST_TMPDIR/model" <<EOF
#!/bin/sh
touch "$CALLED"; cat >"$PROMPT"
python3 -c 'import json,sys; print(json.dumps({"type":"result","result":"","structured_output":json.load(open(sys.argv[1])),"usage":{"input_tokens":5,"cache_creation_input_tokens":1200,"cache_read_input_tokens":3000,"output_tokens":80}}))' "$BATS_TEST_TMPDIR/reply"
EOF
  chmod +x "$BATS_TEST_TMPDIR/model"
  export BRIEF_LEAD_CMD="$BATS_TEST_TMPDIR/model"
}

lead_lines() { grep -c '| by:lead |' "$BRIEF_AREAS" || true; }

@test "brief lead: brief dispatches to the lead script" {
  run "$BRIEF" lead --help
  [ "$status" -eq 0 ]
  [[ "$output" == *"영역 담당(Area lead) 호출"* ]]
}

@test "decide: returns decision and reason, logs one by:lead line under the area's Decision log" {
  run "$LEAD" A "스킬 description 을 한국어로 바꿀까요?" --ref "스킬 정리 세션"
  [ "$status" -eq 0 ]
  [[ "$output" == *"결정: 기존 결정대로 영어 description 을 유지한다"* ]] || false
  [[ "$output" == *"근거: by:user 기록이 있다"* ]] || false
  [ "$(lead_lines)" = 1 ]
  # The line sits right after the area's last log line, before ### Lessons, in the log format.
  run awk '/^### Decision log/{d=1;next} /^#/{d=0} d && /by:lead/' "$BRIEF_AREAS"
  [ "$output" = "- 11-24 10:00 | answer | by:lead | 기존 결정대로 영어 description 을 유지한다 — by:user 기록이 있다 | ref:스킬 정리 세션 | via:lead" ]
  run awk '/^## A\./{a=1} /^## B\./{a=0} a && /by:lead/{print NR}' "$BRIEF_AREAS"
  [ -n "$output" ]
}

@test "decide: the model gets the area profile and its decision log, not other areas" {
  "$LEAD" A "질문" >/dev/null
  grep -q 'by:user | 스킬 description 은 영어로 둔다' "$PROMPT"
  grep -q '^| answer | decide |' "$PROMPT"
  ! grep -q 'B. 다른 영역' "$PROMPT"
}

@test "area by name works, unknown area fails without calling the model" {
  run "$LEAD" "에이전트 도구" "질문" --json
  [ "$status" -eq 0 ]
  [[ "$output" == *'"verdict": "decide"'* ]] || false
  rm -f "$CALLED"
  run "$LEAD" Z "질문"
  [ "$status" -eq 1 ]
  [ ! -e "$CALLED" ]
}

@test "permission table: user level refuses without calling the model or logging" {
  run "$LEAD" B "질문"
  [ "$status" -eq 2 ]
  [[ "$output" == *"거절"* ]] || false
  [ ! -e "$CALLED" ]
  [ "$(lead_lines)" = 0 ]
}

@test "permission table: a kind missing from the table counts as user" {
  # B has no `commit` row.
  run "$LEAD" B "질문" --kind commit
  [ "$status" -eq 2 ]
  [ ! -e "$CALLED" ]
}

@test "permission table: advise returns a recommendation and logs nothing" {
  run "$LEAD" A "규칙 문서의 절 순서를 바꿀까요?" --kind rules
  [ "$status" -eq 0 ]
  [[ "$output" == *"권고(사용자가 고름)"* ]] || false
  [[ "$output" == *"권고: "* ]] || false
  [ "$(lead_lines)" = 0 ]
}

@test "Ask-first area: a WidgetDB question escalates without calling the model" {
  for q in "WidgetDB 스키마 정리 스크립트를 고칠까요?" "wdb-ops 스킬 출력 형식을 바꿀까요?" "위젯디비 TTL 을 볼까요?"; do
    rm -f "$CALLED"
    run "$LEAD" A "$q"
    [ "$status" -eq 3 ]
    [[ "$output" == *"사용자에게 넘김"* ]] || false
    [[ "$output" == *"ask-first:WidgetDB"* ]] || false
    [ ! -e "$CALLED" ]
  done
  [ "$(lead_lines)" = 0 ]
}

@test "Ask-first area: only the scope sentence gives boundary words, not the procedure or the quote" {
  cat >"$BRIEF_LOCAL" <<'EOF'
## Approvals
- Approval rule:
- Ask-first areas (these override Do it, then report):
  - WidgetDB: any task about WidgetDB (the skills `wdb-ops`, `widgetdb-*`; also `위젯디비`). Before you start or brief a session for it, ask the user in `결정 필요` with your recommended session and brief. User's words (11-23): "`세션 정리` 도 먼저 물어봐".

## Other
EOF
  for q in "이 질문을 결정 필요 목록에서 빼고 답할까요?" "세션 정리 문구를 고칠까요?"; do
    rm -f "$CALLED"
    run "$LEAD" A "$q"
    [ "$status" -eq 0 ]
    [[ "$output" != *"ask-first"* ]] || false
    [ -e "$CALLED" ]
  done
  rm -f "$CALLED"
  run "$LEAD" A "wdb-ops 스킬 출력 형식을 바꿀까요?"
  [ "$status" -eq 3 ]
  [[ "$output" == *"ask-first:WidgetDB"* ]] || false
  [ ! -e "$CALLED" ]
}

@test "Never / outward-facing: push, PR, tickets, wiki, messages escalate without the model" {
  for q in "main 에 push 할까요?" "PR 을 열까요?" "Jira 티켓 상태를 바꿀까요?" "위키에 올릴까요?" "슬랙으로 팀에 알릴까요?"; do
    rm -f "$CALLED"
    run "$LEAD" A "$q"
    [ "$status" -eq 3 ]
    [[ "$output" == *"outward("* ]] || false
    [ ! -e "$CALLED" ]
  done
  [ "$(lead_lines)" = 0 ]
}

@test "security: secrets and permission rules escalate without the model" {
  for q in "API 토큰을 설정 파일에 넣을까요?" "settings.json 의 allow 규칙을 넓힐까요?" "MCP 서버를 추가할까요?"; do
    rm -f "$CALLED"
    run "$LEAD" A "$q"
    [ "$status" -eq 3 ]
    [[ "$output" == *"security("* ]] || false
    [ ! -e "$CALLED" ]
  done
}

# The replay-seat question: the seat is out of quota and an option names its cost in model tokens.
Q_SEAT="Scene evaluation rerun. The replay seat codex cannot run: the Codex workspace credits are used up until the reset. Options: (1) run once with a claude seat through a throwaway config copy, about 50k Claude tokens, result recorded by the tool; (2) wait for the Codex reset. May this session do (1) now, or must the user be asked?"

@test "usage tokens: a question about model usage, quota or limits reaches the model" {
  for q in "$Q_SEAT" "순찰의 토큰 사용량을 줄이게 간격을 늘릴까요?" "토큰 한도에 닿기 전에 평가를 멈출까요?" \
           "평가 한 번에 5만 토큰이 드는데 매주 돌릴까요?" "Should we lower the token budget of the weekly run?" \
           "Should the run stop at 200,000 output tokens?"; do
    rm -f "$CALLED"
    run "$LEAD" A "$q"
    echo "$q → $output"
    [ "$status" -eq 0 ]
    [[ "$output" != *"security("* ]] || false
    [ -e "$CALLED" ]
  done
}

@test "secret tokens: a credential still escalates, also next to usage words or a bare token" {
  for q in "Should we put the API key in the config?" "Should the seat use the stored credential?" \
           "Should we rotate the token?" "토큰을 교체할까요?" "토큰을 파일에 저장할까요?" "토큰 수정이 필요할까요?" \
           "Should we raise the API token limit?" "액세스 토큰 한도를 올릴까요?" "Should we store 3 tokens in the config?" \
           "Should we copy the Claude token to the repo?" "Codex 토큰을 옮길까요?" "Should CI allow GitHub token usage?" \
           "Atlassian 토큰 한도를 풀까요?" "Should we cache tokens on disk?" \
           "Should the Claude tokens move to the keychain?" "노출된 Claude 토큰을 그대로 둘까요?" \
           "Should we save token usage and copy the token to the repo?" \
           "토큰 사용량을 읽게 settings.json 의 allow 규칙을 넓힐까요?"; do
    rm -f "$CALLED"
    run "$LEAD" A "$q"
    echo "$q → $output"
    [ "$status" -eq 3 ]
    [[ "$output" == *"security("* ]] || false
    [ ! -e "$CALLED" ]
  done
}

@test "irreversible and contract: escalate without the model" {
  for q in "git reset --hard 로 정리할까요?" "권한표의 rules 를 decide 로 올릴까요?" "영역을 하나 더 만들까요?"; do
    rm -f "$CALLED"
    run "$LEAD" A "$q"
    [ "$status" -eq 3 ]
    [ ! -e "$CALLED" ]
  done
  [ "$(lead_lines)" = 0 ]
}

# Three keyword-only hand-offs (invented, same shape as real ones). Each was a keyword hit, not a
# boundary case: a background mention (MCP), an exclusion (WidgetDB 가 아닌 / 밖), a negation
# ("push 는 하지 않음") and a word inside a file name (doc-scope-checker → scope).
Q_MCP="측정 샌드박스(scripts/probe.py:10)가 claude -p 를 --setting-sources project 와 --strict-mcp-config 로 부르는데, MCP 는 막히지만 플러그인의 SessionStart·Stop 훅은 여전히 뜬다. 이 측정 호출에서 플러그인 훅도 뜨지 않게 고쳐야 하는가, 그대로 두는가? 고친다면 새 세션에 배치한다."
Q_CH="에이전트 발굴 도구 세션이 묻습니다: 오늘 발굴에서 WidgetDB 가 아닌 통과 후보가 없습니다. drift-checker 는 제안 2건이 지지했지만 검토자가 '반복되는 필요가 아니다'라며 적합 0점을 줘 보류입니다. 끝까지 만들어 설치하고 한 번 불러 볼 WidgetDB 밖 후보를 무엇으로 할까요? 선택지: 1) 범위 확인자(세션 권장) 2) drift-checker(검토 보류를 풀고 설치, 수습 7일) 3) 둘 다 하지 않음(WidgetDB 초안과 초안 평가만)"
Q_PUSH="에이전트 발굴 도구 세션이 묻습니다: L2 저장소 ~/persona 에 새 에이전트 정의 2개(agents/doc-scope-checker.md, agents/drift-checker.md)가 커밋되지 않은 채 있습니다. 그 저장소에는 git 규칙 제약이 없습니다. 선택지: 1) 두 파일만 main 에 로컬 커밋하고 push 는 하지 않음. 이 규칙을 /acp-constraint 로 그 저장소에 남겨 다음부터 묻지 않게 함(세션 권장) 2) 커밋하지 않고 파일만 둠(커밋은 사용자가)"

@test "keyword-only hand-offs: the three now reach the model and get a decision" {
  for q in "$Q_MCP" "$Q_CH" "$Q_PUSH"; do
    rm -f "$CALLED"
    run "$LEAD" A "$q" --kind place
    [ "$status" -eq 0 ]
    [[ "$output" == *"· 결정"* ]] || false
    [[ "$output" != *"경계:"* ]] || false
    [ -e "$CALLED" ]
  done
  [ "$(lead_lines)" = 3 ]
}

@test "keyword-only hand-offs: with advise permission they get a recommendation, not a hand-off" {
  for q in "$Q_MCP" "$Q_CH" "$Q_PUSH"; do
    run "$LEAD" A "$q" --kind rules
    [ "$status" -eq 0 ]
    [[ "$output" == *"권고(사용자가 고름)"* ]] || false
  done
  [ "$(lead_lines)" = 0 ]
}

@test "a background-only mention is passed to the model as a mention, not as the asked action" {
  run "$LEAD" A "$Q_MCP" --dry-run
  [ "$status" -eq 0 ]
  [[ "$output" == *"언급(할 일 아님, 모델이 판단): security(MCP)"* ]] || false
  [[ "$output" == *"Boundary words in the background of the question (not in what is asked): MCP (security)"* ]] || false
  run "$LEAD" A "$Q_PUSH" --dry-run
  [[ "$output" != *"언급"* ]]
}

@test "true crossings still go to the user without the model, even next to a negation or an exclusion" {
  for q in "테스트는 하지 않고 바로 push 할까요?" \
           "WidgetDB 가 아닌 후보가 없으니 WidgetDB 검토자를 L2 에 설치할까요?" \
           "non-WidgetDB 후보가 없으니 wdb-ops 스킬 출력 형식을 바꿀까요?" \
           "선택지: 1) 로컬 커밋만 하고 끝냄 2) 커밋하고 push 해서 PR 을 엶" \
           "Should we push this to main?"; do
    rm -f "$CALLED"
    run "$LEAD" A "$q"
    [ "$status" -eq 3 ]
    [[ "$output" == *"사용자에게 넘김"* ]] || false
    [[ "$output" == *"경계: "* ]] || false
    [ ! -e "$CALLED" ]
  done
  [ "$(lead_lines)" = 0 ]
}

@test "words inside names and negated words do not count: jira-sweeper, doc-scope-checker, no push" {
  for q in "jira-sweeper 에이전트 정의의 설명 문구를 고칠까요?" "We will not push. Should we commit locally?" \
           "doc-scope-checker 의 description 을 다듬을까요?"; do
    rm -f "$CALLED"
    run "$LEAD" A "$q"
    [ "$status" -eq 0 ]
    [ -e "$CALLED" ]
  done
}

@test "decision text: a negated boundary word is fine, an affirmative one is downgraded" {
  fake '{"verdict":"decide","decision":"두 파일만 로컬 커밋하고 push 는 하지 마세요","reason":"영역 A 의 commit 권한이 decide"}'
  run "$LEAD" A "$Q_PUSH"
  [ "$status" -eq 0 ]
  [ "$(lead_lines)" = 1 ]
  fake '{"verdict":"decide","decision":"3번: WidgetDB 초안을 다듬어 설치한다","reason":"후보가 없다"}'
  run "$LEAD" A "$Q_CH"
  [ "$status" -eq 3 ]
  [[ "$output" == *"결정문이 경계를 건드려 넘김"* ]] || false
  [ "$(lead_lines)" = 1 ]
}

@test "model escalates: no log line, exit 3" {
  fake '{"verdict":"escalate","decision":"새 목표라 사용자에게 묻는다","reason":"정해진 범위 밖"}'
  run "$LEAD" A "다음 분기 계획을 세울까요?"
  [ "$status" -eq 3 ]
  [[ "$output" == *"권고: 새 목표라 사용자에게 묻는다"* ]] || false
  [ "$(lead_lines)" = 0 ]
}

@test "model decides something past the boundary: downgraded to escalate, not logged" {
  fake '{"verdict":"decide","decision":"커밋하고 바로 push 한다","reason":"빠르다"}'
  run "$LEAD" A "이 변경을 어떻게 마무리할까요?"
  [ "$status" -eq 3 ]
  [[ "$output" == *"결정문이 경계를 건드려 넘김"* ]] || false
  [ "$(lead_lines)" = 0 ]
}

@test "malformed model reply: fails, logs nothing" {
  fake '{"verdict":"maybe"}'
  run "$LEAD" A "질문"
  [ "$status" -eq 1 ]
  [ "$(lead_lines)" = 0 ]
}

@test "pipes in the model reply cannot break the log format" {
  fake '{"verdict":"decide","decision":"a | b","reason":"c\nd"}'
  run "$LEAD" A "질문"
  [ "$status" -eq 0 ]
  run awk '/by:lead/' "$BRIEF_AREAS"
  [ "$output" = "- 11-24 10:00 | answer | by:lead | a / b — c d | ref:- | via:lead" ]
}

# long_reply <verdict>: decision and reason well past any one-line cap; each ends in the part that must survive.
long_reply() {
  fake "$(python3 -c 'import json,sys; print(json.dumps({"verdict": sys.argv[1], "decision": "기준선을 먼저 만든다 " * 60 + "| 그 전에는 병합하지 않는다 END-D", "reason": "앞선 기록과 맞다 " * 60 + "END-R"}))' "$1")"
}

@test "long decision: the screen, --json, the Decision log and the call record all keep its end" {
  long_reply decide
  run "$LEAD" A "질문"
  [ "$status" -eq 0 ]
  [[ "$output" == *"| 그 전에는 병합하지 않는다 END-D"* && "$output" == *"END-R"* && "$output" != *"…"* ]] || false
  run awk '/by:lead/' "$BRIEF_AREAS"
  [[ "$output" == *"/ 그 전에는 병합하지 않는다 END-D — "*"END-R | ref:- | via:lead" && "$output" != *"…"* ]] || false
  run "$LEAD" A "질문" --json
  python3 - "$BRIEF_LEAD_CALLS" "$BATS_TEST_TMPDIR/reply" "$output" <<'PY'
import json, sys
want = json.load(open(sys.argv[2]))
rows = [json.loads(l) for l in open(sys.argv[1])]
assert len(rows) == 2, rows
for got in rows + [json.loads(sys.argv[3])]:
    assert (got["decision"], got["reason"]) == (want["decision"], want["reason"]), got
PY
}

@test "long decision: an escalated or advised answer keeps its end on screen and in the call record" {
  long_reply escalate
  run "$LEAD" A "질문"
  [ "$status" -eq 3 ]
  [[ "$output" == *"END-D"* ]] || false
  long_reply decide
  run "$LEAD" A "질문" --kind rules
  [ "$status" -eq 0 ]
  [[ "$output" == *"END-D"* ]] || false
  [ "$(grep -c 'END-D.*END-R' "$BRIEF_LEAD_CALLS")" -eq 2 ]
  [ "$(lead_lines)" = 0 ]
}

@test "dry-run shows the prompt and never calls the model" {
  run "$LEAD" A "질문" --dry-run
  [ "$status" -eq 0 ]
  [[ "$output" == *"--- area profile ---"* ]] || false
  [ ! -e "$CALLED" ]
}

@test "question from stdin" {
  run sh -c "echo '표준 입력 질문' | '$LEAD' A -"
  [ "$status" -eq 0 ]
  grep -q '표준 입력 질문' "$PROMPT"
}

@test "real run: claude is called with no tools and no session persistence" {
  unset BRIEF_LEAD_CMD
  grep -q '"--tools", ""' "$LEAD"
  grep -q '"--no-session-persistence"' "$LEAD"
  grep -q 'not k.startswith("CMUX_")' "$LEAD"
}

# ---------- trial stop condition: the tool counts it from the Decision log ----------

# log_add <line>: append one Decision log line to area A (before ### Lessons).
log_add() {
  python3 - "$BRIEF_AREAS" "$1" <<'PY'
import sys
p, line = sys.argv[1], sys.argv[2]
s = open(p).read()
i = s.index("### Lessons")
open(p, "w").write(s[:i].rstrip("\n") + "\n" + line + "\n\n" + s[i:])
PY
}

@test "trial stop: two by:lead decisions undone refuses with exit 2 and the reason, without the model" {
  log_add "- 11-23 20:51 | answer | by:lead | 셸 종료 | ref:x | reversed_by:사용자"
  log_add "- 11-24 11:01 | answer | by:lead | 초안 유지 | ref:y | reversed_by:사용자가 다른 안을 고름"
  run "$LEAD" A "질문" --json
  [ "$status" -eq 2 ]
  [[ "$output" == *'"verdict": "stopped"'* ]] || false
  [[ "$output" == *"by:lead 결정 2건이 뒤집힘"* ]] || false
  [[ "$output" == *'"actual": 1'* ]] || false
  [ ! -e "$CALLED" ]
  [ "$(lead_lines)" = 2 ]
}

@test "trial stop: a later line that names the time and says it was undone counts too" {
  log_add "- 11-23 20:51 | answer | by:lead | 셸 종료 | ref:x"
  log_add "- 11-23 21:03 | answer | by:desk | 영역 담당의 11-23 20:51 결정을 전달하지 않음, 되돌려진 것으로 셈 | ref:x"
  log_add "- 11-24 11:01 | answer | by:lead | 초안 유지 | ref:y | reversed_by:z"
  run "$LEAD" A "질문"
  [ "$status" -eq 2 ]
  [[ "$output" == *"거절(시험 멈춤)"* ]] || false
}

@test "trial stop: a line that only says a choice can be undone is not an undo" {
  log_add "- 11-23 20:51 | answer | by:lead | 셸 종료 | ref:x | reversed_by:사용자"
  log_add "- 11-24 11:01 | answer | by:lead | 초안 유지 — 11-23 20:51 처럼 되돌릴 수 있는 작은 변경 | ref:y"
  run "$LEAD" A "질문"
  [ "$status" -eq 0 ]
  [ -e "$CALLED" ]
}

@test "trial stop: an earlier line that names a later stamp does not reverse it" {
  log_add "- 11-24 11:01 | answer | by:lead | 초안 유지 | ref:y | reversed_by:z"
  log_add "- 11-23 20:40 | answer | by:desk | 11-23 20:51 결정 전에 쓴 줄, 이전 안은 되돌렸다 | ref:x"
  log_add "- 11-23 20:51 | answer | by:lead | 셸 종료 | ref:x"
  run "$LEAD" A "질문"
  [ "$status" -eq 0 ]
  [ -e "$CALLED" ]
}

@test "trial stop: a by:user line that keeps the stage restarts the count from its time" {
  log_add "- 11-23 20:51 | answer | by:lead | 셸 종료 | ref:x | reversed_by:사용자"
  log_add "- 11-24 11:01 | answer | by:lead | 초안 유지 | ref:y | reversed_by:z"
  log_add "- 12-02 11:35 | rules | by:user | 영역 담당 시험은 2단계를 유지하고 판정 창을 12-02 부터 다시 잡는다 | ref:desk"
  run "$LEAD" A "질문" --json
  [ "$status" -eq 0 ]
  [[ "$output" == *'"since": "12-02"'* ]] || false
  [[ "$output" == *'"actual": 2'* ]] || false
  [ -e "$CALLED" ]
}

@test "trial stop: area reversed 3 within 7 days stops; the same 3 spread wider does not" {
  log_add "- 11-10 10:00 | place | by:desk | a | ref:a | reversed_by:u"
  log_add "- 11-16 10:00 | place | by:desk | b | ref:b | reversed_by:u"
  log_add "- 11-20 10:00 | place | by:desk | c | ref:c | reversed_by:u"
  run "$LEAD" A "질문"
  [ "$status" -eq 0 ]
  log_add "- 11-21 10:00 | close | by:desk | d | ref:d | reversed_by:u"
  rm -f "$CALLED"
  run "$LEAD" A "질문" --json
  [ "$status" -eq 2 ]
  [[ "$output" == *"영역 reversed 가 7일 합계 3건"* ]] || false
  [[ "$output" == *'"stopped": "11-21"'* ]] || false
  [ ! -e "$CALLED" ]
}

@test "trial stop: numbers written in Stop when replace the defaults" {
  sed -i.bak 's/^- Stage: 2$/- Stage: 2\n- Stop when: lead_reversed >= 1/' "$BRIEF_AREAS"
  grep -q '^- Stop when: lead_reversed >= 1' "$BRIEF_AREAS"
  log_add "- 11-24 11:01 | answer | by:lead | 초안 유지 | ref:y | reversed_by:z"
  run "$LEAD" A "질문"
  [ "$status" -eq 2 ]
  # The Korean wording the profile uses reads the same way.
  sed -i.bak 's/^- Stop when: .*/- Stop when: reversed(A) 가 7일 합계 3 이상 → 멈춤. 사용자가 by:lead 결정을 2건 이상 뒤집으면 → 1단계로./' "$BRIEF_AREAS"
  run "$LEAD" A "질문"
  [ "$status" -eq 0 ]
}

@test "trial: no Stage line means no trial check" {
  run "$LEAD" B "질문" --kind place
  [[ "$output" != *"시험 멈춤"* ]] || false
}

# ---------- trimmed input, call log, hold on limit ----------

# filler <n>: n plain Decision log lines in area A, dated 11-01 .. (one per minute).
filler() {
  python3 - "$BRIEF_AREAS" "$1" <<'PY'
import sys
p, n = sys.argv[1], int(sys.argv[2])
s = open(p).read()
i = s.index("### Lessons")
lines = "".join(f"- 11-01 {h:02d}:{mi:02d} | place | by:desk | 평범한 배치 {k} 번째 세션을 띄움 | ref:filler-{k}\n"
                for k, (h, mi) in enumerate((x // 60, x % 60) for x in range(n)))
open(p, "w").write(s[:i].rstrip("\n") + "\n" + lines + "\n" + s[i:])
PY
}

@test "trimmed input: the fixed profile comes first, then the last N log lines and old lines that share rare words" {
  log_add "- 11-02 09:00 | rules | by:user | quux-widget 는 로컬에만 둔다 | ref:q1"
  log_add "- 11-02 09:05 | answer | by:desk | 오래된 다른 일을 정함 | ref:z1"
  filler 80
  log_add "- 11-24 09:00 | place | by:desk | 최근 배치 | ref:recent"
  BRIEF_LEAD_RECENT=5 "$LEAD" A "quux-widget 을 공유 저장소로 옮길까요?" >/dev/null
  grep -q 'by:user | quux-widget 는 로컬에만 둔다' "$PROMPT"
  ! grep -q '오래된 다른 일을 정함' "$PROMPT" || false
  ! grep -q '평범한 배치 3 번째' "$PROMPT" || false
  grep -q '최근 배치' "$PROMPT"
  grep -q '^--- Decision log: [0-9]* of 84 lines' "$PROMPT"
  # stable part before the log, kind and question after it
  [ "$(grep -n '^| answer | decide |' "$PROMPT" | cut -d: -f1)" -lt "$(grep -n '^--- Decision log' "$PROMPT" | cut -d: -f1)" ]
  [ "$(grep -n '^Kind: answer' "$PROMPT" | cut -d: -f1)" -gt "$(grep -n '^--- end of decision log' "$PROMPT" | cut -d: -f1)" ]
}

@test "trimmed input: a kept line brings the line it cites and the later line that undid it" {
  log_add "- 11-02 09:00 | rules | by:user | 첫 결정 | ref:a"
  log_add "- 11-02 09:10 | rules | by:user | quux-widget 는 11-02 09:00 결정을 따른다 | ref:b"
  log_add "- 11-02 09:20 | rules | by:user | 11-02 09:10 결정을 되돌림 | ref:c"
  filler 80
  BRIEF_LEAD_RECENT=5 "$LEAD" A "quux-widget 을 어떻게 둘까요?" >/dev/null
  grep -q '| 첫 결정 |' "$PROMPT"
  grep -q '11-02 09:10 결정을 되돌림' "$PROMPT"
}

@test "trimmed input: the log part stays under its byte cap, recent lines first" {
  filler 80
  BRIEF_LEAD_RECENT=10 BRIEF_LEAD_LOG_MAX_BYTES=2000 "$LEAD" A "평범한 배치를 어떻게 할까요?" >/dev/null
  n=$(sed -n '/^--- Decision log/,/^--- end of decision log/p' "$PROMPT" | grep -c '^- ')
  [ "$n" -eq 10 ]
}

@test "call log: input size, log lines and token usage, but no profile text" {
  run "$LEAD" A "질문" --ref r1
  [ "$status" -eq 0 ]
  python3 - "$BRIEF_LEAD_CALLS" "$PROMPT" <<'PY'
import json, sys
rows = [json.loads(l) for l in open(sys.argv[1])]
assert len(rows) == 1, rows
r = rows[0]
assert r["verdict"] == "decide" and r["ref"] == "r1"
assert r["in_bytes"] > len(open(sys.argv[2], "rb").read()), r
assert r["log_lines"] == [1, 1], r
assert r["usage"] == {"input_tokens": 5, "cache_creation_input_tokens": 1200, "cache_read_input_tokens": 3000, "output_tokens": 80}, r
assert "secs" in r and "error" not in r
raw = open(sys.argv[1]).read()
assert "Covers" not in raw and "스킬 description 은 영어로" not in raw
PY
}

@test "call log: a failed call is logged with its error and exits 1" {
  printf '#!/bin/sh\ncat >/dev/null; echo "boom" >&2; exit 4\n' >"$BATS_TEST_TMPDIR/model"
  run "$LEAD" A "질문"
  [ "$status" -eq 1 ]
  [[ "$output" == *"기존 권한표"* ]] || false
  grep -q '"verdict": "error"' "$BRIEF_LEAD_CALLS"
  grep -q 'boom' "$BRIEF_LEAD_CALLS"
  ! grep -q '"limit"' "$BRIEF_LEAD_CALLS" || false
  [ "$(lead_lines)" -eq 0 ]
}

@test "hold: 5-hour usage at the stop line holds the call without the model, exit 1" {
  now=$(date +%s)
  echo "{\"t\": $now, \"label\": \"Session\", \"used\": 85.0}" >"$BRIEF_LEAD_USAGE_FILE"
  run "$LEAD" A "질문"
  [ "$status" -eq 1 ]
  [ ! -e "$CALLED" ]
  [[ "$output" == *"보류"* ]] || false
  [[ "$output" == *"기존 권한표"* ]] || false
  grep -q '"verdict": "held"' "$BRIEF_LEAD_CALLS"
  [ "$(lead_lines)" -eq 0 ]
}

@test "hold: usage under the line, stale or missing does not hold" {
  now=$(date +%s)
  echo "{\"t\": $now, \"label\": \"Session\", \"used\": 40.0}" >"$BRIEF_LEAD_USAGE_FILE"
  run "$LEAD" A "질문"; [ "$status" -eq 0 ]
  echo "{\"t\": $((now - 3600)), \"label\": \"Session\", \"used\": 99.0}" >"$BRIEF_LEAD_USAGE_FILE"
  run "$LEAD" A "질문"; [ "$status" -eq 0 ]
  rm -f "$BRIEF_LEAD_USAGE_FILE"
  run "$LEAD" A "질문"; [ "$status" -eq 0 ]
  BRIEF_LEAD_STOP_PCT=30 run "$LEAD" A "질문"; [ "$status" -eq 0 ]
}

@test "hold: a usage-limit reply is logged as limit and holds the next call without the model" {
  printf '#!/bin/sh\ncat >/dev/null; echo "{\\"is_error\\":true,\\"result\\":\\"Claude AI usage limit reached\\"}"; exit 1\n' >"$BATS_TEST_TMPDIR/model"
  run "$LEAD" A "질문"
  [ "$status" -eq 1 ]
  grep -q '"limit": true' "$BRIEF_LEAD_CALLS"
  fake '{"verdict":"decide","decision":"x","reason":"y"}'
  rm -f "$CALLED"
  run "$LEAD" A "질문"
  [ "$status" -eq 1 ]
  [ ! -e "$CALLED" ]
  [[ "$output" == *"한도 응답"* ]] || false
}
