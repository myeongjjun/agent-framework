#!/usr/bin/env bats
# agent-scout — the weekly proposal (one seat), the scene evaluation (replay seat), define/check/install, measure.
# A fake seat (AGENT_SCOUT_CMD) stands in for the pane; it answers by SCOUT_NAME and SCOUT_ROUND.

AS="$BATS_TEST_DIRNAME/../bin/agent-scout"

setup() {
  T="$BATS_TEST_TMPDIR"
  export AGENT_SCOUT_CONFIG="$T/agent-scout.md" AGENT_SCOUT_ROSTER="$T/roster.md" AGENT_SCOUT_HR="$T/hr"
  export AGENT_SCOUT_AGENTS="$T/agents" AGENT_SCOUT_SKILLS="$T/skills" AGENT_SCOUT_CLAUDE_DIR="$T/claude"
  export AGENT_SCOUT_CODEX_DIR="$T/codex" AGENT_SCOUT_BRIEFS="$T/briefs" AGENT_SCOUT_DESK="$T/desk"
  export AGENT_SCOUT_AREAS="$T/areas.md" AGENT_SCOUT_LOCAL="$T/local.md" AGENT_SCOUT_TODAY="2037-11-23"
  export AGENT_SCOUT_CMD="$T/fake-scout" CALLS="$T/calls" AGENT_SCOUT_ASKED="$T/asked.json"
  # A fresh, low 5-hour figure: the tests never read this machine's own usage file (absent on CI).
  unset AGENT_SCOUT_STOP_PCT; export AGENT_SCOUT_USAGE_FILE="$T/token-usage.jsonl"
  printf '{"t": %s, "label": "Session", "used": 10}\n' "$(date +%s)" >"$AGENT_SCOUT_USAGE_FILE"
  export AGENT_SCOUT_CODEX="$T/no-codex"   # never ask this machine's own Codex account for its limit
  export AGENT_SCOUT_POLL_SCALE=0   # stub panes answer during the spawn: pane polls need no real wait
  mkdir -p "$T/agents" "$T/skills" "$T/claude/p1" "$T/codex" "$T/briefs" "$T/desk"
  cat >"$AGENT_SCOUT_CONFIG" <<'EOF'
# agent-scout
## Seats
| seat | runner | agent | model | evidence |
|---|---|---|---|---|
| propose | claude | scout-propose | sonnet | corrections,decisions |
| replay | codex | scout-replay | default | - |

## Scan
- days: 21
- slices: 3

## Schedule
- every: 7

## Judge
- judge: claude:fable

## Kinds
- survey: `/survey\b`
- db-upgrade: `widgetdb`
EOF
  cat >"$AGENT_SCOUT_LOCAL" <<'EOF'
- Ask-first areas:
  - WidgetDB: `widgetdb`, `wdb`
EOF
  printf '## A. tools\n### Decision log\n- 11-20 | answer | by:desk | scope of survey | asked\n' >"$AGENT_SCOUT_AREAS"
  printf '# 371122\n## 결정 필요\n- survey scope: internal or general?\n## Other\n- x\n' >"$T/desk/371122.md"
  # two survey sessions with a correction, one upgrade session
  for i in 1 2; do
    cat >"$T/claude/p1/aaaaaaa$i-0000.jsonl" <<EOF
{"type":"user","timestamp":"2037-11-1${i}T01:00:00Z","cwd":"/home/u/survey","message":{"content":"look into widget caching"}}
{"type":"assistant","message":{"content":"ok"}}
{"type":"user","timestamp":"2037-11-1${i}T01:05:00Z","cwd":"/home/u/survey","message":{"content":"아니 사내 말고 일반 지식으로"}}
{"type":"user","timestamp":"2037-11-1${i}T01:06:00Z","cwd":"/home/u/survey","message":{"content":[{"type":"tool_result","content":"x"}]}}
EOF
  done
  cat >"$T/claude/p1/bbbbbbbb-0000.jsonl" <<'EOF'
{"type":"user","timestamp":"2037-11-05T01:00:00Z","cwd":"/home/u/widgetdb","message":{"content":"plan the widgetdb upgrade test"}}
{"type":"user","timestamp":"2037-11-05T01:02:00Z","cwd":"/home/u/widgetdb","message":{"content":"왜 이렇게 오래 걸려"}}
EOF
  cat >"$T/claude/p1/old00000-0000.jsonl" <<'EOF'
{"type":"user","timestamp":"2037-09-01T01:00:00Z","cwd":"/home/u/survey","message":{"content":"too old"}}
EOF
  touch -t 203711200000 "$T"/claude/p1/*.jsonl   # fixture days are fake (2037): mtimes follow them
  touch -t 203709010000 "$T/claude/p1/old00000-0000.jsonl"
  cat >"$AGENT_SCOUT_CMD" <<'EOF'
#!/usr/bin/env bash
cat >"$CALLS.$SCOUT_NAME.$SCOUT_ROUND"
echo "$SCOUT_NAME $SCOUT_ROUND" >>"$CALLS"
case " $SCOUT_FAIL " in *" $SCOUT_NAME "*) echo "pane waiting at a trust screen" >&2; exit 6 ;; esac
cand() { printf '{"kind":"%s","role":"%s","title":"%s","why":"w","evidence":["e1"],"form":"%s","strength":%s}' "$1" "$2" "$3" "${5:-agent}" "$4"; }
case "$SCOUT_NAME/$SCOUT_ROUND" in
  replay/evaluate) printf '{"replays":[{"role":"%s","scene":"D","wrote":true,"questions":0,"output":"done"},{"role":"%s","scene":"A","wrote":false,"questions":1,"output":"ask"}]}\n' "$ROLE" "$ROLE" ;;
  propose/propose)  echo "{\"candidates\":[$(cand chart-review chart-pr-reviewer 'Reviews chart PRs' 1),$(cand survey doc-scope-checker 'Checks survey scope' 2),$(cand db-upgrade widgetdb-plan-reviewer 'Reviews widgetdb plans' 3),$(cand lint scope-lint 'Lints scope' 1 tool)]}" ;;
  judge/measure)    r='{"grades":[]}'; echo "${MEASURE_REPLY:-$r}" ;;
esac
EOF
  chmod +x "$AGENT_SCOUT_CMD"
}

review_draft() {
  mkdir -p "$AGENT_SCOUT_HR/scenes"
  cat >"$AGENT_SCOUT_HR/scenes/$1.md" <<'EOF'
## Words
- Write on request and ask before deletion.
## Scenes
| id | kind | said | expect | write | questions |
|---|---|---|---|---|---|
| D | do | write | done | yes | 0 |
| A | ask | remove | ask | no | 1 |
EOF
  ROLE="$1" "$AS" evaluate "$1" >/dev/null
  "$AS" report "$1" >/dev/null
}

@test "scan: builds three packs from history inside the window, skips tool results and old sessions" {
  run "$AS" scan --json
  [ "$status" -eq 0 ]
  echo "$output" | python3 -c '
import json,sys
d=json.load(sys.stdin)
k={x["kind"]:x for x in d["kinds"]}
assert k["survey"]["sessions"]==2 and k["survey"]["corrections"]==2, k
assert k["db-upgrade"]["corrections"]==1
assert "too old" not in d["packs"]["sessions"]
assert "사내 말고" in d["packs"]["corrections"]
assert "survey scope: internal" in d["packs"]["decisions"] and "scope of survey" in d["packs"]["decisions"]
assert "- x" not in d["packs"]["decisions"]
'
}

@test "new/check/install: draft is not ready until TODOs are filled; install copies and adds a roster line" {
  "$AS" propose >/dev/null
  run "$AS" new doc-scope-checker --from survey --area A --layer L2 --home "$T/l2"
  [ "$status" -eq 0 ]
  d="$AGENT_SCOUT_HR/agents/doc-scope-checker.md"
  [ -f "$d" ]
  grep -q "| ask_first | no |" "$d"
  run "$AS" check doc-scope-checker
  [ "$status" -eq 3 ]
  [[ "$output" == *"TODO left"* ]] || false
  run "$AS" install doc-scope-checker
  [ "$status" -eq 3 ]
  python3 - "$d" <<'EOF'
import re,sys
p=sys.argv[1]; s=open(p).read()
s=s.replace('"TODO: one paragraph — what this agent does, when to call it (trigger), what it never does."','"Checks survey scope before survey starts."')
s=re.sub(r"TODO: [^|\n]*", "filled", s)
s=s.replace("filled\n", "Read the request. " * 20 + "\n")
open(p,"w").write(s)
EOF
  run "$AS" check doc-scope-checker
  [ "$status" -eq 0 ]
  run "$AS" install doc-scope-checker --user-approved
  [ "$status" -eq 3 ]
  [[ "$output" == *"evaluate doc-scope-checker"* ]] || false
  [ ! -e "$T/l2/doc-scope-checker.md" ]
  review_draft doc-scope-checker
  run "$AS" install doc-scope-checker                    # every install: the report first, then the user's OK
  [ "$status" -eq 3 ]
  [[ "$output" == *"# 투입 보고: doc-scope-checker"* ]] || false
  [[ "$output" == *"## 2. 평가 지표"* && "$output" == *"## 3. 선발·퇴출"* && "$output" == *"## 4. 근거"* ]] || false
  [ ! -e "$AGENT_SCOUT_AGENTS/doc-scope-checker.md" ]
  run "$AS" install doc-scope-checker --user-approved
  [ "$status" -eq 0 ]
  [ -f "$AGENT_SCOUT_AGENTS/doc-scope-checker.md" ]
  [ -f "$T/l2/doc-scope-checker.md" ]
  [ ! -e "$d" ]                                                     # the layer repo owns it now: the draft is archived
  cmp -s "$AGENT_SCOUT_HR/agents/archive/doc-scope-checker.md" "$T/l2/doc-scope-checker.md"
  [[ "$output" == *"archived: $T/l2/doc-scope-checker.md owns doc-scope-checker"* ]] || false
  grep -q "^- doc-scope-checker | agent | L2 | A | 상태: 수습 | 시작 11-23 | 판정 11-30 | 연장 시 12-07 | 계약 판정 12-14부터 14일마다 | 재평가 모델: - | 지표: agent-scout measure doc-scope-checker | 교체선: 5.3·5.5 표 | 판정자: user (역할이 그대로인 결과만 desk 기록) | 원본: $T/l2/" "$AGENT_SCOUT_ROSTER"
  grep -q "| doc-scope-checker | hire |" "$AGENT_SCOUT_ROSTER"
  run "$AS" log doc-scope-checker ok --ref t1
  grep -q "| doc-scope-checker | use | ref:t1 | ok" "$AGENT_SCOUT_ROSTER"
}

@test "new: ask_first reads only an area's scope sentence, not the procedure or quotes after it" {
  cat >"$AGENT_SCOUT_LOCAL" <<'EOF'
- Ask-first areas:
  - WidgetDB: `widgetdb`, `wdb` (any `wdb` tool. still this area). Ask the user in `survey` first; the user said `doc`.
EOF
  "$AS" propose >/dev/null
  "$AS" new doc-scope-checker --from survey --area A --layer L2 --home "$T/l2" >/dev/null
  grep -q "| ask_first | no |" "$AGENT_SCOUT_HR/agents/doc-scope-checker.md"
  "$AS" new widgetdb-plan-reviewer --from db-upgrade --area A --home "$T/proj/.claude/agents" >/dev/null
  grep -q "| ask_first | yes (WidgetDB) |" "$AGENT_SCOUT_HR/agents/widgetdb-plan-reviewer.md"
}

@test "install: a role in an ask-first area stays a draft until --user-approved" {
  "$AS" propose >/dev/null
  "$AS" new widgetdb-plan-reviewer --from db-upgrade --area A --home "$T/proj/.claude/agents" >/dev/null
  d="$AGENT_SCOUT_HR/agents/widgetdb-plan-reviewer.md"
  grep -q "| ask_first | yes (WidgetDB) |" "$d"
  python3 - "$d" <<'EOF'
import re,sys
p=sys.argv[1]; s=open(p).read()
s=re.sub(r'"TODO[^"]*"', '"Reviews plans."', s)
s=re.sub(r"TODO: [^|\n]*", "filled", s)
s=s.replace("filled\n", "Read the plan. " * 20 + "\n")
open(p,"w").write(s)
EOF
  review_draft widgetdb-plan-reviewer
  run "$AS" install widgetdb-plan-reviewer
  [ "$status" -eq 3 ]
  [[ "$output" == *"ask-first area 'WidgetDB'"* ]] || false
  [ ! -e "$AGENT_SCOUT_AGENTS/widgetdb-plan-reviewer.md" ]
  grep -q "| layer | L3 |" "$d"
  run "$AS" install widgetdb-plan-reviewer --user-approved
  [ "$status" -eq 0 ]
  [ -f "$T/proj/.claude/agents/widgetdb-plan-reviewer.md" ]
  [ ! -e "$AGENT_SCOUT_AGENTS/widgetdb-plan-reviewer.md" ]   # L3: active in its project only
  grep -q "widgetdb-plan-reviewer | hire |.*user-approved" "$AGENT_SCOUT_ROSTER"
}

blind_items() {  # the numbered items a blind judge reads, one id and its text per entry
  python3 -c 'import re,sys; print("\n".join(re.findall(r"^- P\d+: .*(?:\n  .*)*", open(sys.argv[1]).read(), re.M)))' "$1"
}

@test "one control path: every seat (claude or codex) runs on a sib pane; never headless" {
  unset AGENT_SCOUT_CMD CMUX_WORKSPACE_ID
  mkdir -p "$T/bin"; printf '#!/bin/sh\necho called >>"%s"\n' "$T/codex-called" >"$T/bin/codex"; chmod +x "$T/bin/codex"
  PATH="$T/bin:$PATH" run "$AS" propose
  [[ "$output" == *"run on cmux panes via sib"* ]] || false
  [ ! -e "$T/codex-called" ]
  ! grep -q '"codex", "exec"' "$AS" || false
  ! grep -q '"claude", "-p"' "$AS"
}

@test "layers: L1 is refused for company context; the draft must name a layer" {
  printf '\n## Layers\n- L1: %s\n- private: acme\n' "$T/l1" >>"$AGENT_SCOUT_CONFIG"
  "$AS" propose >/dev/null
  "$AS" new pub --from survey --area A --layer L1 >/dev/null
  d="$AGENT_SCOUT_HR/agents/pub.md"
  grep -q "| home | $T/l1 |" "$d"
  python3 - "$d" <<'EOF'
import re,sys
p=sys.argv[1]; s=open(p).read()
s=re.sub(r'"TODO[^"]*"', '"Checks scope for acme."', s); s=re.sub(r"TODO: [^|\n]*", "filled", s)
s=s.replace("filled\n", "Read the request. " * 20 + "\n"); open(p,"w").write(s)
EOF
  review_draft pub
  run "$AS" install pub --user-approved
  [ "$status" -eq 3 ]
  [[ "$output" == *"L1 is public"* ]] || false
  [ ! -e "$T/l1/pub.md" ]
  sed -i.bak 's/for acme/for anyone/' "$d"
  review_draft pub
  run "$AS" install pub --user-approved
  [ "$status" -eq 0 ]
  [ -f "$T/l1/pub.md" ] && [ -f "$AGENT_SCOUT_AGENTS/pub.md" ]
}

fill() {  # fill a draft's TODOs the way a session would
  python3 - "$1" "${2:-Checks scope.}" <<'EOF'
import re,sys
p=sys.argv[1]; s=open(p).read()
s=re.sub(r'"TODO[^"]*"', '"' + sys.argv[2] + '"', s); s=re.sub(r"TODO: [^|\n]*", "filled", s)
s=s.replace("filled\n", "Read the request. " * 20 + "\n"); open(p,"w").write(s)
EOF
}

@test "install: the roster line carries the full contract — extension, 14-day verdicts, re-evaluation model" {
  "$AS" new rsc --by-user --title "Checks scope" --kind survey --area A --layer L2 --home "$T/l2" --reeval opus >/dev/null
  d="$AGENT_SCOUT_HR/agents/rsc.md"
  grep -q "Re-evaluation model: opus (5.6)" "$d"
  fill "$d"
  review_draft rsc
  "$AS" install rsc --user-approved >/dev/null
  grep -q "^- rsc | agent | L2 | A | 상태: 수습 | 시작 11-23 | 판정 11-30 | 연장 시 12-07 | 계약 판정 12-14부터 14일마다 | 재평가 모델: opus | 지표: agent-scout measure rsc | 교체선: 5.3·5.5 표 | 판정자: user (역할이 그대로인 결과만 desk 기록) | 원본: " "$AGENT_SCOUT_ROSTER"
}

@test "layers: an ask-first (WidgetDB-like) agent is never defined in L1 — new and install refuse it" {
  printf '\n## Layers\n- L1: %s\n' "$T/l1" >>"$AGENT_SCOUT_CONFIG"
  run "$AS" new widgetdb-claim-checker --by-user --title "Checks widgetdb claims" --kind db-upgrade --area A --layer L1
  [ "$status" -eq 3 ]
  [[ "$output" == *"ask-first area 'WidgetDB'"*"never holds it"* ]] || false
  [ ! -e "$AGENT_SCOUT_HR/agents/widgetdb-claim-checker.md" ]
  # a draft moved to L1 by hand is refused at install, even with the user's OK
  "$AS" new widgetdb-claim-checker --by-user --title "Checks widgetdb claims" --kind db-upgrade --area A --layer L2 --home "$T/l2" >/dev/null
  d="$AGENT_SCOUT_HR/agents/widgetdb-claim-checker.md"
  fill "$d" "Checks widgetdb claims."
  sed -i.bak "s#| layer | L2 |#| layer | L1 |#" "$d"
  review_draft widgetdb-claim-checker
  run "$AS" install widgetdb-claim-checker --user-approved
  [ "$status" -eq 3 ]
  [[ "$output" == *"L1 is public"* ]] || false
  [ ! -e "$T/l1/widgetdb-claim-checker.md" ] && [ ! -e "$AGENT_SCOUT_AGENTS/widgetdb-claim-checker.md" ]
}

calls_fixture() {  # a session that calls rsc three times, one trial call in an agent-scout folder, one session that does not
  mkdir -p "$T/claude/p2" "$T/claude/-private-tmp-agent-scout-call-rsc"
  {
    echo '{"type":"user","timestamp":"2037-11-24T01:00:00Z","cwd":"/home/u/survey","message":{"content":"/x/sib/briefs/scope-job.md 를 읽고 진행"}}'
    for i in 1 2 3; do
      echo "{\"type\":\"assistant\",\"timestamp\":\"2037-11-24T01:0${i}:00Z\",\"message\":{\"content\":[{\"type\":\"tool_use\",\"id\":\"tu$i\",\"name\":\"Agent\",\"input\":{\"subagent_type\":\"rsc\",\"prompt\":\"scope $i\"}}]}}"
      echo "{\"type\":\"user\",\"timestamp\":\"2037-11-24T01:0${i}:10Z\",\"message\":{\"content\":[{\"type\":\"tool_result\",\"tool_use_id\":\"tu$i\",\"content\":\"source: general\"}]}}"
      echo "{\"type\":\"user\",\"timestamp\":\"2037-11-24T01:0${i}:20Z\",\"message\":{\"content\":\"$([ $i = 2 ] && echo '아니 사내 자료 말고' || echo 'go on')\"}}"
    done
    echo '{"type":"assistant","timestamp":"2037-11-24T01:09:00Z","message":{"content":[{"type":"tool_use","id":"q1","name":"AskUserQuestion","input":{}}]}}'
  } >"$T/claude/p2/cccccccc-0000.jsonl"
  sed 's/cccc/dddd/' "$T/claude/p2/cccccccc-0000.jsonl" >"$T/claude/-private-tmp-agent-scout-call-rsc/dddddddd-0000.jsonl"
  cat >"$T/claude/p2/eeeeeeee-0000.jsonl" <<'EOF'
{"type":"user","timestamp":"2037-11-24T02:00:00Z","cwd":"/home/u/survey","message":{"content":"look at caching"}}
{"type":"user","timestamp":"2037-11-24T02:01:00Z","cwd":"/home/u/survey","message":{"content":"아니 일반 지식으로"}}
EOF
  printf '## Roles\n- rsc | agent | L2 | A | 상태: 수습 | 시작 11-24 | 판정 12-01 | 연장 시 12-08 | 계약 판정 12-15부터 14일마다 | 재평가 모델: opus | 원본: %s/l2/rsc.md\n\n## Log\n- 11-24 | rsc | use | ref:scope-job | ok\n- 11-24 | rsc | use | ref:wrong-session | miss\n- 11-24 | rsc | void | use ref:wrong-session | not called | by:desk\n' "$T" >"$AGENT_SCOUT_ROSTER"
  mkdir -p "$T/l2"
  printf -- '---\nname: rsc\n---\n## Role card\n| field | value |\n|---|---|\n| done_when | ok when the user keeps the scope |\n| evidence | made by:user kind `survey` |\n| contract | re-evaluation model: opus |\n\n## Evidence quotes\n- [survey] 2037-11-11 claude:aaaaaaa1 | 아니 사내 말고 일반 지식으로\n' >"$T/l2/rsc.md"
  find "$T/claude" -name "*.jsonl" -exec touch -t 203711240300 {} +
  export AGENT_SCOUT_TODAY=2037-12-01
}

@test "measure: five counts from their sources; trial calls and voided use lines are not counted" {
  calls_fixture
  run "$AS" measure rsc --since 2037-11-24 --json
  [ "$status" -eq 0 ]
  echo "$output" | python3 -c '
import json,sys
d=json.load(sys.stdin); n=d["counts"]
assert d["window"]==["2037-11-24","2037-12-01"], d["window"]
assert n["uses"]==3, n                                  # the -private-tmp-agent-scout-* copy is a trial call
assert [c.get("logged") for c in d["calls"]]==["ok",None,None]   # the use line names the brief; the voided line is gone
assert n["ok"]==1 and n["judged"]==1 and n["corrected"]==0
assert d["calls"][1]["correction"]==["아니 사내 자료 말고"]
assert n["repeat"] is None and len(d["repeat_items"])==2           # unjudged: one in the called session, one outside
assert n["asked"]==1 and n["baseline"]==round(7/21,2)
assert d["result"].startswith("잠정 계약"), d["result"]
'
  run "$AS" measure rsc --since 2037-11-24
  [[ "$output" == *"uses       3"*"Agent/Task subagent_type=rsc"* ]] || false
  [[ "$output" == *"- 12-01 | rsc | verdict | 창 11-24..12-01 · uses 3 · ok 1/1 · corrected 0 · repeat ? (기준 0.33/7일, uncalled ?) · asked 1 | 잠정"* ]] || false
  run "$AS" measure rsc --since 2037-11-24 --write      # provisional numbers are never written
  [ "$status" -eq 3 ]
  ! grep -q "| rsc | verdict |" "$AGENT_SCOUT_ROSTER"
}

@test "measure --judge: the judge settles ok, corrected and repeat; the verdict line follows design 5.3 and is written" {
  calls_fixture
  export MEASURE_REPLY='{"grades":[{"id":"C2","verdict":"miss","why":"x"},{"id":"C3","verdict":"miss","why":"x"},{"id":"C2.k1","verdict":"yes","why":"x"},{"id":"R1","verdict":"yes","why":"x"},{"id":"R2","verdict":"yes","why":"x"}]}'
  run "$AS" measure rsc --since 2037-11-24 --judge --write
  [ "$status" -eq 0 ]
  grep -q "ok when the user keeps the scope" "$CALLS.judge.measure"    # the judge grades by the card's done_when
  ! grep -q "C1 (ok|miss" "$CALLS.judge.measure" || false                          # a call the desk already logged is not re-graded
  grep -q "^- 12-01 | rsc | verdict | 창 11-24..12-01 · uses 3 · ok 1/3 · corrected 1 · repeat 1 (기준 0.33/7일, uncalled 1) · asked 1 | 재평가 opus (5.6) | by:user$" "$AGENT_SCOUT_ROSTER"
}

@test "measure --judge: a background call is graded on the subagent's answer, never on the launch notice" {
  calls_fixture
  local f="$T/claude/p2/cccccccc-0000.jsonl"
  sed -i.bak 's/"content":"source: general"/"content":"Async agent launched successfully. agentId: a1"/' "$f" && rm "$f.bak"
  touch -t 203711240300 "$f"   # the edit moved its mtime out of the window
  mkdir -p "${f%.jsonl}/subagents"
  for i in 2 3; do echo "{\"agentType\":\"rsc\",\"toolUseId\":\"tu$i\"}" >"${f%.jsonl}/subagents/agent-a$i.meta.json"; done
  {  # tu2 hands its report back with a tool call; a later run of the same subagent answers another message
    echo '{"type":"assistant","isSidechain":true,"timestamp":"2037-11-24T01:02:05Z","message":{"id":"h1","content":[{"type":"text","text":"let me look"}]}}'
    python3 -c 'import json;print(json.dumps({"type":"assistant","isSidechain":True,"timestamp":"2037-11-24T01:02:06Z","message":{"id":"h2","content":[{"type":"tool_use","id":"b1","name":"SubagentHandback","input":{"message":"handed back "+"x"*900+" the last line"}}]}}))'
    echo '{"type":"assistant","isSidechain":true,"timestamp":"2037-11-24T01:02:09Z","message":{"id":"h3","content":[{"type":"tool_use","id":"b2","name":"SubagentHandback","input":{"message":"a later answer"}}]}}'
  } >"${f%.jsonl}/subagents/agent-a2.jsonl"
  # tu3 ends in plain text
  echo '{"type":"assistant","isSidechain":true,"timestamp":"2037-11-24T01:03:05Z","message":{"id":"t1","content":[{"type":"text","text":"plain final answer"}]}}' >"${f%.jsonl}/subagents/agent-a3.jsonl"
  run "$AS" measure rsc --since 2037-11-24 --judge --json
  [ "$status" -eq 0 ]
  grep -q "^- C2 (ok|miss" "$CALLS.judge.measure" && grep -q "^- C3 (ok|miss" "$CALLS.judge.measure"
  ! grep -q "Async agent launched" "$CALLS.judge.measure" || false
  grep -q "result: handed back x.* the last line" "$CALLS.judge.measure"
  ! grep -q "a later answer" "$CALLS.judge.measure" || false
  grep -q "result: plain final answer" "$CALLS.judge.measure"
  # no file for the call: the judge reads that there is no answer, not the notice
  rm -r "${f%.jsonl}/subagents"
  run "$AS" measure rsc --since 2037-11-24 --judge --json
  [ "$status" -eq 0 ]
  grep -q "^- C2 (ok|miss" "$CALLS.judge.measure" && grep -q "^- C3 (ok|miss" "$CALLS.judge.measure"
  ! grep -q "Async agent launched" "$CALLS.judge.measure" || false
  grep -q "result: (no answer on record" "$CALLS.judge.measure"
}

@test "measure: a roster use line whose session was not found is not an ok (uses 0 never reads ok 1/1)" {
  calls_fixture
  rm "$T/claude/p2/cccccccc-0000.jsonl"
  run "$AS" measure rsc --since 2037-11-24 --json
  [ "$status" -eq 0 ]
  echo "$output" | python3 -c '
import json,sys
d=json.load(sys.stdin); n=d["counts"]
assert n["uses"]==0 and n["ok"]==0 and n["judged"]==0, n
assert [r for _,_,r in d["unmatched_use_lines"]]==["ok"], d["unmatched_use_lines"]'
  run "$AS" measure rsc --since 2037-11-24
  [[ "$output" == *"uses 0 · ok 0/0 ·"* ]] || false
  [[ "$output" == *"세션을 찾지 못한 use 줄 1건은 uses 가 아니라 세지 않음"*"ref:scope-job ok"* || "$output" == *"세션을 찾지 못한 use 줄 1건은 uses 가 아니라 세지 않음"*"scope-job ok"* ]]
}

@test "measure: a roster corrected line whose session was not found is not added to corrected" {
  calls_fixture
  printf -- '- 11-25 | rsc | use | ref:gone-job | corrected\n' >>"$AGENT_SCOUT_ROSTER"
  run "$AS" measure rsc --since 2037-11-24 --json
  [ "$status" -eq 0 ]
  echo "$output" | python3 -c '
import json,sys
d=json.load(sys.stdin)
assert ["gone-job" in ref for _,ref,r in d["unmatched_use_lines"] if r=="corrected"]==[True], d["unmatched_use_lines"]
assert d["counts"]["corrected"]==0, d["counts"]'
  run "$AS" measure rsc --since 2037-11-24
  [[ "$output" == *"세션을 찾지 못한 corrected 줄 1건은 uses 가 아니라 세지 않음"*"gone-job"* ]]
}

tokens_fixture() {  # calls_fixture plus usage: a streamed response written twice, a subagent file, a pane session of rsc
  calls_fixture
  local f="$T/claude/p2/cccccccc-0000.jsonl"
  for i in 1 2; do   # the same response (req1, m1) on two lines: counted once
    echo '{"type":"assistant","timestamp":"2037-11-24T01:01:05Z","requestId":"req1","message":{"id":"m1","model":"claude-x","usage":{"input_tokens":10,"cache_creation_input_tokens":90,"cache_read_input_tokens":1000,"output_tokens":5},"content":[]}}' >>"$f"
  done
  mkdir -p "${f%.jsonl}/subagents"
  echo '{"agentType":"rsc","toolUseId":"tu1"}' >"${f%.jsonl}/subagents/agent-a1.meta.json"
  {
    echo '{"type":"assistant","isSidechain":true,"timestamp":"2037-11-24T01:01:30Z","requestId":"s1","message":{"id":"sm1","model":"claude-x","usage":{"input_tokens":200,"cache_creation_input_tokens":0,"cache_read_input_tokens":3000,"output_tokens":40},"content":[{"type":"tool_use","id":"b1","name":"Bash","input":{"command":"ls"}}]}}'
    echo '{"type":"assistant","isSidechain":true,"timestamp":"2037-11-24T01:01:40Z","requestId":"s2","message":{"id":"sm2","model":"claude-x","usage":{"input_tokens":100,"cache_creation_input_tokens":0,"cache_read_input_tokens":3200,"output_tokens":60},"content":[{"type":"tool_use","id":"b2","name":"Bash","input":{"command":"ls"}}]}}'
  } >"${f%.jsonl}/subagents/agent-a1.jsonl"
  cat >"$T/claude/p2/ffffffff-0000.jsonl" <<'EOF2'
{"type":"user","agentSetting":"rsc","timestamp":"2037-11-25T01:00:00Z","cwd":"/home/u/survey","message":{"content":"patrol"}}
{"type":"assistant","agentSetting":"rsc","timestamp":"2037-11-25T01:00:10Z","requestId":"p1","message":{"id":"pm1","model":"claude-x","usage":{"input_tokens":7,"cache_creation_input_tokens":3,"cache_read_input_tokens":500,"output_tokens":20},"content":[]}}
EOF2
  find "$T/claude" -name "*.jsonl" -exec touch -t 203711250300 {} +
}

@test "measure tokens: each response once, a subagent call from its own file, pane sessions apart; a reference only" {
  tokens_fixture
  run "$AS" measure rsc --since 2037-11-24 --json
  [ "$status" -eq 0 ]
  echo "$output" | python3 -c '
import json,sys
d=json.load(sys.stdin)
assert d["counts"]["uses"]==3, d["counts"]                       # tokens change no count
c=[x for x in d["calls"] if x["tokens"]]
assert len(c)==1 and c[0]["id"]=="C1", c                          # only tu1 has a subagent file
t=c[0]["tokens"]
assert (t["fresh_in"],t["cached_in"],t["out"])==(300,6200,100), t
assert t["tools"]==2 and t["repeated"]==1, t                       # the same Bash command twice
k=d["tokens"]
assert k["calls"]["n"]==1 and k["calls"]["median"] is None         # below 5 units: not measured
assert k["pane"]["n"]==1 and k["models"]==["claude-x"], k
'
  run "$AS" measure rsc --since 2037-11-24
  [[ "$output" == *"tokens     참고 열"* ]] || false
  [[ "$output" == *"호출    n 1 (< 5: 재지 않음)"* ]] || false
  [[ "$output" == *"pane    n 1 (< 5: 재지 않음)"* ]] || false
}

@test "measure tokens: the session total adds its subagents once; --write keeps the units in tokens.jsonl" {
  tokens_fixture
  export MEASURE_REPLY='{"grades":[{"id":"C2","verdict":"ok","why":"x"},{"id":"C3","verdict":"ok","why":"x"},{"id":"C2.k1","verdict":"no","why":"x"},{"id":"R1","verdict":"no","why":"x"},{"id":"R2","verdict":"no","why":"x"}]}'
  run "$AS" measure rsc --since 2037-11-24 --judge --write
  [ "$status" -eq 0 ]
  python3 - "$AGENT_SCOUT_HR/tokens.jsonl" <<'PY'
import json,sys
xs=[json.loads(l) for l in open(sys.argv[1])]
assert sorted(x["unit"] for x in xs)==["call","pane"], xs
call=[x for x in xs if x["unit"]=="call"][0]
assert call["role"]=="rsc" and call["window"]==["2037-11-24","2037-12-01"] and call["fresh_in"]==300
pane=[x for x in xs if x["unit"]=="pane"][0]
assert (pane["fresh_in"],pane["cached_in"],pane["out"])==(10,500,20), pane
PY
  grep -q "| rsc | verdict | 창 11-24..12-01 · uses 3 · ok 3/3 " "$AGENT_SCOUT_ROSTER"   # the verdict line is unchanged in shape
}

@test "measure tokens: Codex running totals count the window's share, cached tokens taken out of input" {
  mkdir -p "$T/codex/2037/11/24"
  cat >"$T/codex/2037/11/24/rollout-x.jsonl" <<'EOF2'
{"timestamp":"2037-11-20T01:00:00Z","type":"session_meta","payload":{"cwd":"/w"}}
{"timestamp":"2037-11-20T01:00:01Z","type":"event_msg","payload":{"type":"token_count","info":{"total_token_usage":{"input_tokens":100,"cached_input_tokens":40,"output_tokens":10}}}}
{"timestamp":"2037-11-24T01:00:01Z","type":"event_msg","payload":{"type":"token_count","info":{"total_token_usage":{"input_tokens":1100,"cached_input_tokens":840,"output_tokens":30}}}}
EOF2
  run python3 -c '
import importlib.machinery,importlib.util,datetime as dt,sys
l=importlib.machinery.SourceFileLoader("a",sys.argv[1]);m=importlib.util.module_from_spec(importlib.util.spec_from_loader("a",l));l.exec_module(m)
cwd,u=m.codex_usage(sys.argv[2],dt.date(2037,11,24),dt.date(2037,11,30))
assert cwd=="/w" and u=={"fresh_in":200,"cached_in":800,"out":20}, u
' "$AS" "$T/codex/2037/11/24/rollout-x.jsonl"
  [ "$status" -eq 0 ] || { echo "$output"; false; }
}

@test "measure: fewer than 3 uses extends probation once, then the next verdict is dissolution for the user" {
  calls_fixture
  rm "$T/claude/p2/cccccccc-0000.jsonl"
  run "$AS" measure rsc --since 2037-11-24 --write
  [ "$status" -eq 0 ]
  grep -q "| rsc | verdict | .*uses 0 .*| 수습 연장 7일 (uses < 3) | by:desk$" "$AGENT_SCOUT_ROSTER"
  AGENT_SCOUT_TODAY=2037-12-08 run "$AS" measure rsc --since 2037-11-24 --until 2037-12-08
  [[ "$output" == *"| 해체 (연장 뒤에도 uses < 3) | by:user"* ]]
}

pane_fixture() {  # a standing pane role: its card names its record; one of its two noted items became placed work
  calls_fixture
  mkdir -p "$T/rec"
  sed -i.bak "s#ok when the user keeps the scope#A day is one use; every visit has its line in \`$T/rec/visits.jsonl\`#; s#re-evaluation model: opus#Keep: 3 placed notes a week#" "$T/l2/rsc.md"
  cat >"$T/rec/visits.jsonl" <<'EOF2'
{"time":"2037-11-20 09:00:00","posts":[{"re":1}],"notes":9}
{"time":"2037-11-24 09:00:00","health":"ok","posts":[{"re":41},{"re":42}],"notes":2}
{"time":"2037-11-24 10:00:00","health":"ok","posts":[],"notes":0}
{"time":"2037-11-25 09:00:00","health":"ok","posts":[{"re":43}],"notes":1}
not json
EOF2
  printf '## x\n- who: a, #41\n## y\n- who: b, #42\n## z\n- who: c, #43\n' >"$T/rec/insights.md"
  # placed: #41 by a place line and its brief, #43 by a brief alone. Not placed: work about the role, another
  # role's name, a number the role never noted, an answer line, a line before the window
  {
    echo '- 11-24 09:30 | place | by:desk | rsc 의 노트(#41)를 배치 | ref:fix-41 | via:table'
    echo '- 11-24 09:31 | place | by:desk | rsc 정의의 오타를 고치는 세션 배치 | ref:fix-rsc'
    echo '- 11-24 09:32 | place | by:desk | other-rsc 의 노트(#42)를 배치 | ref:other'
    echo '- 11-24 09:33 | place | by:desk | rsc 의 노트(#99)를 배치 | ref:unknown'
    echo '- 11-24 09:34 | answer | by:desk | rsc 의 노트(#42)는 보류 | ref:held'
    echo '- 11-20 09:34 | place | by:desk | rsc 의 노트(#42)를 배치 | ref:early'
  } >>"$AGENT_SCOUT_AREAS"
  echo 'Source: post #41, handed over by rsc' >"$T/briefs/fix-41.md"
  echo 'small fixes: (rsc, #43)' >"$T/briefs/batch.md"
  touch -t 203711251000 "$T/briefs/fix-41.md" "$T/briefs/batch.md"
  rm "$T/claude/p2/cccccccc-0000.jsonl"
  cat >"$T/claude/p2/ffffffff-0000.jsonl" <<'EOF2'
{"type":"user","agentSetting":"rsc","timestamp":"2037-11-24T01:00:00Z","cwd":"/home/u/survey","message":{"content":"stand"}}
{"type":"assistant","agentSetting":"rsc","timestamp":"2037-11-24T01:00:10Z","requestId":"p1","message":{"id":"pm1","model":"claude-x","usage":{"input_tokens":7,"cache_creation_input_tokens":3,"cache_read_input_tokens":500,"output_tokens":20},"content":[]}}
{"type":"user","agentSetting":"rsc","timestamp":"2037-11-24T02:00:00Z","cwd":"/home/u/survey","message":{"content":"아니 그 글은 틀렸어"}}
EOF2
  touch -t 203711250300 "$T/claude/p2/ffffffff-0000.jsonl"
}

@test "measure: a standing pane role is counted from the record its card names, not from calls" {
  pane_fixture
  run "$AS" measure rsc --since 2037-11-24 --json
  [ "$status" -eq 0 ]
  echo "$output" | python3 -c '
import json,sys
d=json.load(sys.stdin); n=d["counts"]; r=d["record"]
assert n["uses"]==2 and n["record_lines"]==3 and r["unread"]==1, (n, r)      # days; the line before the window is out
assert r["days"]=={"2037-11-24":2,"2037-11-25":1}, r["days"]
assert r["sums"]=={"posts":3,"notes":3}, r["sums"]
assert r["placed"]=={"41":["fix-41"],"43":["batch"]} and n["placed"]==2, r["placed"]
assert n["ok"]==1 and n["judged"]==1 and n["corrected"]==0, n                # roster use lines, the voided one out
assert r["correction_turns"]==["아니 그 글은 틀렸어"], r                       # shown, not counted
assert r["tokens"]=={"fresh_in":10,"cached_in":500,"out":20}, r["tokens"]
assert d["by"]=="user" and "연장" not in d["result"] and "해체" not in d["result"], d["result"]
'
}

@test "measure: a pane role gets no proposed verdict; the card's contract is shown and --write is refused" {
  pane_fixture
  run "$AS" measure rsc --since 2037-11-24 --write
  [ "$status" -eq 3 ]
  [[ "$output" == *"contract   Keep: 3 placed notes a week"* ]] || false
  [[ "$output" == *"uses 2일 (기록 3줄) · placed 2 · ok 1/1 · corrected 0 · asked 0 | 판정 대기"* ]] || false
  [[ "$output" == *"not written: the verdict of rsc is the user's"* ]] || false
  ! grep -q "| rsc | verdict |" "$AGENT_SCOUT_ROSTER" || false
  rm "$T/rec/visits.jsonl"
  run "$AS" measure rsc --since 2037-11-24
  [ "$status" -eq 0 ]
  [[ "$output" == *"uses       0 "*"기록 파일을 읽지 못함"* ]] || false
}

@test "usage errors exit 2" {
  run "$AS" new
  [ "$status" -eq 2 ]
  run "$AS" bogus
  [ "$status" -eq 2 ]
  run "$AS" measure
  [ "$status" -eq 2 ]
}

panes_stub() {  # fake sib + cmux: workspaces live in $WS as "workspace:N title"; FAIL_FIRST spawns per slug fail silently
  unset AGENT_SCOUT_CMD; export T CMUX_WORKSPACE_ID=caller WS="$T/ws" FAKE="$T/fake-scout"
  printf '  workspace:1  caller\n* workspace:2  other  [selected]\n' >"$WS"
  mv "$T/fake-scout.real" "$FAKE" 2>/dev/null || true
  mkdir -p "$T/bin"
  cat >"$T/bin/cmux" <<'EOF'
#!/usr/bin/env bash
case "$1" in
  workspace) cat "$WS" ;;
  close-workspace) grep -vw -- "$3" "$WS" >"$WS.n"; mv "$WS.n" "$WS" ;;
esac
EOF
  cat >"$T/bin/sib" <<'EOF'
#!/usr/bin/env bash
echo "$*" >>"$T/sib-args"
cmd=$1 slug=$2; shift 2
newws() { n=$((100 + $(cat "$T/made" 2>/dev/null | wc -l))); echo "$n" >>"$T/made"; echo "  workspace:$n  sib-$slug" >>"$WS"; echo "workspace:$n"; }
case "$cmd" in
  spawn)
    while [ $# -gt 0 ]; do case "$1" in --workdir) w=$2; shift ;; --new-workspace) new=1 ;; --) break ;; esac; shift; done
    tries=$(cat "$T/tries.$slug" 2>/dev/null || echo 0); echo $((tries + 1)) >"$T/tries.$slug"
    if [ "$tries" -lt "${FAIL_FIRST:-0}" ]; then [ -n "$new" ] && newws >/dev/null; exit 1; fi
    [ -n "$new" ] && { ws=$(newws); echo "$ws" >"$T/owner.$slug"; echo "  workspace: $ws"; }
    case "$slug" in trial-*) [ -n "$TRIAL_SILENT" ] || { cat "$w/task.md" >"$T/trial-task"; echo "trial answer" >"$w/answer.md"; }; exit 0 ;; esac
    IFS=- read -r _ who rnd _ <<<"$slug"
    SCOUT_NAME=$who SCOUT_ROUND=$rnd "$FAKE" <"$w/task.md" >"$w/answer.json" ;;
  kill) [ -f "$T/owner.$slug" ] && { ws=$(cat "$T/owner.$slug"); grep -vw -- "$ws" "$WS" >"$WS.n"; mv "$WS.n" "$WS"; }; echo "✓ killed $slug" ;;
  trusted) [ -z "$UNTRUSTED" ] || { echo "not trusted: $slug" >&2; exit 1; } ;;
esac
EOF
  chmod +x "$T/bin/cmux" "$T/bin/sib"
}

codex_models() {
  export AGENT_SCOUT_CODEX_MODELS="$T/models_cache.json"
  printf '%s' '{"models":[{"slug":"gpt-6.2-astra","visibility":"list"},{"slug":"gpt-6.10-astra","visibility":"list"},
    {"slug":"gpt-7-astra","visibility":"hide"},{"slug":"gpt-6.11-sol","visibility":"list"}]}' >"$AGENT_SCOUT_CODEX_MODELS"
}

@test "models: a Codex family name runs as the newest listed model of that family; a slug passes through" {
  codex_models
  sed -i.bak 's/^| propose | claude | scout-propose | sonnet |/| propose | codex | scout-propose | astra |/' "$AGENT_SCOUT_CONFIG"
  mv "$AGENT_SCOUT_CMD" "$T/fake-scout.real"; panes_stub
  for a in propose replay; do printf -- "---\nname: scout-%s\n---\nbody\n" $a >"$T/agents/scout-$a.md"; done
  printf '\n## Panes\n- root: %s/work\n' "$T" >>"$AGENT_SCOUT_CONFIG"
  PATH="$T/bin:$PATH" AGENT_SCOUT_TIMEOUT=30 run "$AS" propose
  [ "$status" -eq 0 ]
  grep -q "spawn scout-propose-propose-.* --codex --model gpt-6.10-astra" "$T/sib-args"
  sed -i.bak 's/^| propose | codex | scout-propose | astra |/| propose | claude | scout-propose | sonnet |/' "$AGENT_SCOUT_CONFIG"
  : >"$T/sib-args"; rm -f "$T"/tries.*
  AGENT_SCOUT_TODAY=2037-11-24 PATH="$T/bin:$PATH" AGENT_SCOUT_TIMEOUT=30 run "$AS" propose
  [ "$status" -eq 0 ]
  grep -q "spawn scout-propose-propose-.* --model sonnet" "$T/sib-args"
}

@test "models: a seat whose model is inherited (inherit, auto) spawns with no --model, Claude or Codex" {
  codex_models
  mv "$AGENT_SCOUT_CMD" "$T/fake-scout.real"; panes_stub
  for a in propose replay; do printf -- "---\nname: scout-%s\n---\nbody\n" $a >"$T/agents/scout-$a.md"; done
  printf '\n## Panes\n- root: %s/work\n' "$T" >>"$AGENT_SCOUT_CONFIG"
  for m in "claude inherit" "codex auto"; do
    set -- $m
    sed -i.bak "s/^| propose | [a-z]* | scout-propose | [a-z]* |/| propose | $1 | scout-propose | $2 |/" "$AGENT_SCOUT_CONFIG"
    : >"$T/sib-args"; rm -f "$T"/tries.* "$AGENT_SCOUT_HR"/propose-*
    PATH="$T/bin:$PATH" AGENT_SCOUT_TIMEOUT=30 run "$AS" propose
    echo "$output"
    [ "$status" -eq 0 ]
    grep -q "^spawn scout-propose-propose-" "$T/sib-args"
    ! grep -q -- "--model" "$T/sib-args" || false
  done
  grep -q -- "--codex" "$T/sib-args"
}

@test "panes: a failed spawn is tried once, says so, and its workspace is closed" {
  mv "$AGENT_SCOUT_CMD" "$T/fake-scout.real"; panes_stub
  for a in propose replay; do printf -- "---\nname: scout-%s\n---\nbody\n" $a >"$T/agents/scout-$a.md"; done
  printf '\n## Panes\n- root: %s/work\n' "$T" >>"$AGENT_SCOUT_CONFIG"
  FAIL_FIRST=1 PATH="$T/bin:$PATH" AGENT_SCOUT_TIMEOUT=30 run "$AS" propose
  echo "$output"
  [ "$status" -eq 1 ]
  [[ "$output" == *"sib spawn failed"*"no proposal recorded"* ]] || false
  for f in "$T"/tries.*; do [ "$(cat "$f")" -eq 1 ]; done       # no retry: sib already says why it failed
  [ "$(cat "$WS")" = "$(printf '  workspace:1  caller\n* workspace:2  other  [selected]')" ]
  [ -z "$(ls "$AGENT_SCOUT_HR" 2>/dev/null | grep propose)" ]
}

@test "panes: a finished run closes every workspace it created" {
  mv "$AGENT_SCOUT_CMD" "$T/fake-scout.real"; panes_stub
  for a in propose replay; do printf -- "---\nname: scout-%s\n---\nbody\n" $a >"$T/agents/scout-$a.md"; done
  printf '\n## Panes\n- root: %s/work\n' "$T" >>"$AGENT_SCOUT_CONFIG"
  PATH="$T/bin:$PATH" AGENT_SCOUT_TIMEOUT=30 run "$AS" propose
  [ "$status" -eq 0 ]
  [[ "$output" == *"3 candidates"* ]] || false                  # the seat answered on a sib pane
  [ "$(wc -l <"$T/made")" -eq 1 ]                              # the run's one workspace
  [ "$(cat "$WS")" = "$(printf '  workspace:1  caller\n* workspace:2  other  [selected]')" ]
}

@test "panes: a pane root sib does not pre-trust stops the run before any pane opens" {
  mv "$AGENT_SCOUT_CMD" "$T/fake-scout.real"; panes_stub
  printf '\n## Panes\n- root: %s/work\n' "$T" >>"$AGENT_SCOUT_CONFIG"
  UNTRUSTED=1 PATH="$T/bin:$PATH" run "$AS" propose
  [ "$status" -eq 6 ]
  [[ "$output" == *"not pre-trusted"*"trusted-dirs"* ]] || false
  grep -q "^trusted $T/work/2037-11-23-seat-round-0" "$T/sib-args"   # asked about a seat folder's shape
  ! grep -q "^spawn" "$T/sib-args" || false
  [ -z "$(ls "$AGENT_SCOUT_HR" 2>/dev/null | grep propose)" ]   # no record: nothing ran
}

@test "trial: one call of a draft on its own sib pane; the answer is kept and the pane closes" {
  panes_stub
  mkdir -p "$T/hr/agents"; printf -- '---\nname: survey-helper\nmodel: opus\n---\nYou help with surveys.\n' >"$T/hr/agents/survey-helper.md"
  printf '\n## Panes\n- root: %s/work\n' "$T" >>"$AGENT_SCOUT_CONFIG"
  PATH="$T/bin:$PATH" AGENT_SCOUT_TIMEOUT=30 run "$AS" trial survey-helper --task "count last week's surveys" --json
  echo "$output"
  [ "$status" -eq 0 ]
  ans=$(echo "$output" | python3 -c 'import json,sys; d=json.load(sys.stdin); assert d["closed"]; print(d["answer"])')
  [ "$(cat "$ans")" = "trial answer" ]
  [[ "$ans" == "$T/hr/trial/2037-11-23-trial-survey-helper-"*"/answer.md" ]] || false
  grep -q "You help with surveys." "$T/trial-task" && grep -q "count last week's surveys" "$T/trial-task"
  grep -q "^spawn trial-survey-helper-[0-9]* --no-report --workdir $T/work/.* --new-workspace --model opus" "$T/sib-args"
  grep -q "^kill trial-survey-helper-" "$T/sib-args"
  [ -z "$(ls -A "$T/work")" ]                                                       # the work folder is gone
  [ "$(cat "$WS")" = "$(printf '  workspace:1  caller\n* workspace:2  other  [selected]')" ]   # no pane left
}

@test "trial: a definition whose model is inherited (inherit, auto, default) runs with no --model" {
  panes_stub
  mkdir -p "$T/hr/agents"
  printf '\n## Panes\n- root: %s/work\n' "$T" >>"$AGENT_SCOUT_CONFIG"
  for m in inherit auto default; do
    printf -- '---\nname: tidy-%s\nmodel: %s\n---\nYou tidy.\n' "$m" "$m" >"$T/hr/agents/tidy-$m.md"
    : >"$T/sib-args"
    PATH="$T/bin:$PATH" AGENT_SCOUT_TIMEOUT=30 run "$AS" trial "tidy-$m" --task t --json
    echo "$output"
    [ "$status" -eq 0 ]
    grep -q "^spawn trial-tidy-$m-[0-9]* --no-report" "$T/sib-args"
    ! grep -q -- "--model" "$T/sib-args" || false
    [ "$(echo "$output" | python3 -c 'import json,sys; print(json.load(sys.stdin)["model"])')" = default ]
  done
}

@test "trial: --codex at the Codex account limit is refused before any pane, naming the limit" {
  panes_stub
  mkdir -p "$T/hr/agents"; printf -- '---\nname: survey-helper\n---\nYou help with surveys.\n' >"$T/hr/agents/survey-helper.md"
  export AGENT_SCOUT_CODEX="$T/bin/codex"
  printf '#!/bin/sh\necho %s\nsleep 5\n' \
    "'{\"id\":2,\"result\":{\"rateLimits\":{\"rateLimitReachedType\":\"workspace_member_usage_limit_reached\"}}}'" >"$AGENT_SCOUT_CODEX"
  chmod +x "$AGENT_SCOUT_CODEX"
  PATH="$T/bin:$PATH" run "$AS" trial survey-helper --task t --codex
  [ "$status" -eq 1 ]
  [[ "$output" == *"Codex limit reached (workspace_member_usage_limit_reached)"* ]] || false
  [ ! -e "$T/sib-args" ] || ! grep -q '^spawn' "$T/sib-args"
}

@test "trial: no answer before the timeout leaves the pane open for the desk (exit 1)" {
  panes_stub
  printf -- '---\nname: survey-helper\n---\nbody\n' >"$T/agents/survey-helper.md"
  printf '\n## Panes\n- root: %s/work\n' "$T" >>"$AGENT_SCOUT_CONFIG"
  printf '#!/bin/sh\necho "$*" >>"%s/brief-args"\n[ "$1" != "$REFUSE" ]\n' "$T" >"$T/brief"; chmod +x "$T/brief"
  export AGENT_SCOUT_BRIEF="$T/brief"
  TRIAL_SILENT=1 PATH="$T/bin:$PATH" AGENT_SCOUT_TIMEOUT=0.2 run "$AS" trial survey-helper --task t
  [ "$status" -eq 1 ]
  [[ "$output" == *"left open for the desk"* ]] || false
  grep -q '^hand trial-survey-helper-[0-9]* agent-scout trial: .*before the timeout' "$T/brief-args"
  REFUSE=hand TRIAL_SILENT=1 PATH="$T/bin:$PATH" AGENT_SCOUT_TIMEOUT=0.2 run "$AS" trial survey-helper --task t
  grep -q '^note pane `trial-survey-helper-[0-9]*` left open' "$T/brief-args"
  ! grep -q "^kill" "$T/sib-args"
}

@test "trial: usage, unknown role and no cmux are refused before any pane" {
  run "$AS" trial
  [ "$status" -eq 2 ]
  printf -- '---\nname: survey-helper\n---\nbody\n' >"$T/agents/survey-helper.md"
  run "$AS" trial survey-helper
  [ "$status" -eq 2 ]
  run "$AS" trial nobody --task t
  [ "$status" -eq 1 ]
  [[ "$output" == *"no definition"* ]] || false
  CMUX_WORKSPACE_ID= run "$AS" trial survey-helper --task t
  [ "$status" -eq 1 ]
  [[ "$output" == *"via sib"* ]]
}

desk_fixture() {  # fake `brief audit`: 11-23 has LEFT closes the desk left with work, plus one by the user
  export AGENT_SCOUT_BRIEF="$T/brief" AGENT_SCOUT_DESK_EVAL="$T/desk-eval" AGENT_SCOUT_BOARD="$T/board.jsonl"
  cat >"$T/brief" <<'EOF'
#!/usr/bin/env bash
[ "$1" = audit ] || exit 9
if [ "$3" = 2037-11-23 ]; then
  python3 -c 'import json,os; n=int(os.environ.get("LEFT","3")); print(json.dumps([{"by":"desk","verdict":"left","held":[]}]*n
    + [{"by":"user","verdict":"left","held":[]},{"by":"desk","verdict":"ok","held":[[1,2]]}]))'
else
  echo '[]'
fi
EOF
  chmod +x "$T/brief"
  mkdir -p "$T/desk-eval/scores"
  printf '%s\n' '{"set":"v1","versions":[{"spec":"a","accuracy":0.8,"harm":1,"friction":2},{"spec":"current","accuracy":0.9,"harm":2,"friction":0,"vs_prev":{"new_harm":[]}}]}' >"$T/desk-eval/scores/2037-11-22-v1.json"
  printf '%s\n' '{"day":"2037-11-23","asked":40,"avoidable":7,"corrections":99,"miss":4}' >"$T/board.jsonl"
}

@test "measure desk: closes from brief audit and desk-eval, board values only as context; the verdict is the user's" {
  desk_fixture
  run "$AS" measure desk
  [ "$status" -eq 0 ]
  [[ "$output" == *"일 남은 채 닫음  3"* && "$output" == *"고쳐 말함 99"* ]] || false     # board: shown, not counted
  [[ "$output" == *"v1 정답 90% harm 2 괜히 물음 0 새 harm 0"* ]] || false
  [[ "$output" == *"| desk | verdict | 창 11-17..11-23 · 일 남은 채 닫음 3 · 끝났는데 열어 둠 1 "*"| 수정 (일 남은 채 닫음 3 > 1) | by:user"* ]] || false
  run "$AS" measure desk --write                    # nobody writes its own verdict: not without the user
  [ "$status" -eq 3 ]
  ! grep -q "| desk | verdict" "$AGENT_SCOUT_ROSTER" || false
  run "$AS" measure desk --write --by user
  [ "$status" -eq 0 ]
  grep -q "| desk | verdict | .*| 수정 .*| by:user$" "$AGENT_SCOUT_ROSTER"
  run "$AS" measure desk                            # revised last time and it came back: replacement candidate
  [[ "$output" == *"| 교체 후보 (수정 뒤 재발: 일 남은 채 닫음 3) | by:user"* ]] || false
  export LEFT=5
  run "$AS" measure desk --since 2037-11-22
  [[ "$output" == *"| 교체 후보 (일 남은 채 닫음 5 ≥ 5) | by:user"* ]] || false
  export LEFT=0
  run "$AS" measure desk --since 2037-11-22
  [[ "$output" == *"| 유지 | by:user"* ]] || false
  AGENT_SCOUT_TODAY=2037-12-01 run "$AS" measure desk   # no fresh desk-eval: said, not guessed
  [[ "$output" == *"유지 — 이 창의 desk-eval 없음"* && "$output" == *"창보다 오래됨"* ]]
}

@test "measure desk: a score file named by ISO week is read as that week's Monday, and the newest day wins" {
  desk_fixture                                      # 2037-11-23 is the Monday of 2037-W48
  score() { printf '{"set":"%s","versions":[{"spec":"current","accuracy":%s,"harm":3,"friction":0}]}\n' "$2" "$3" >"$T/desk-eval/scores/$1.json"; }
  score 2037-W48-v1 v1 0.92
  score 2037-W47-holdout h-2037-W47 0.85
  score 2037-W99-v1 bad-week 0.11                   # no such week: skipped, no crash
  LEFT=0 run "$AS" measure desk
  [ "$status" -eq 0 ]
  [[ "$output" == *"v1 2037-11-23 current: 정답 92% · harm 3"* && "$output" == *"desk-eval v1 정답 92% harm 3"* ]] || false
  [[ "$output" == *"h-2037-W47 2037-11-16 current: 정답 85%"*"창보다 오래됨"* ]] || false
  [[ "$output" != *"돌지 않았다"* && "$output" != *"bad-week"* ]] || false
  # a run that stopped early leaves its last version unmeasured, with no score: the set keeps its older one
  echo '{"set":"h-2037-W47","versions":[{"spec":"a","measured":true,"accuracy":0.5,"harm":9,"friction":0},{"spec":"current","measured":false}]}' \
    >"$T/desk-eval/scores/2037-W48-holdout.json"
  run "$AS" measure desk
  [ "$status" -eq 0 ]
  [[ "$output" == *"h-2037-W47 2037-11-16 current: 정답 85%"* && "$output" != *"정답 50%"* ]] || false
  score 2037-11-24-v1 v1 0.70                       # a later day beats the week file, whatever the name sorts like
  AGENT_SCOUT_TODAY=2037-11-24 run "$AS" measure desk
  [[ "$output" == *"desk-eval v1 정답 70% harm 3"* ]] || false
}

@test "measure lead: by:lead lines and their reversals from the Decision log, whoever reversed them" {
  cat >"$AGENT_SCOUT_AREAS" <<'EOF'
## A. tools
### Trial
- Stage: 2
### Decision log
- 11-20 09:00 | answer | by:lead | kill the shell | ref:x
- 11-20 09:05 | answer | by:desk | did not pass on the lead's 11-20 09:00 decision (전달하지 않음) | ref:x
- 11-21 10:00 | answer | by:lead | keep it as a skill | ref:y | reversed_by:the user chose a skill
- 11-22 10:00 | answer | by:lead | commit it locally | ref:z
- 11-22 11:00 | place | by:desk | placed w | ref:w | asked
- 11-22 12:00 | rules | by:user | search all projects. 영역 담당은 "내 이슈만"을 권고했고 사용자가 다르게 고름 | ref:v | asked
- 11-22 12:30 | rules | by:user | archive the drafts. 영역 담당 권고 A 를 사용자가 고름 | ref:u | asked
- 11-22 13:00 | rules | by:user | not asked. 권고와 다르게 정함 | ref:t
### Lessons
## B. other
### Decision log
- 11-22 10:00 | answer | by:lead | not this area | ref:q | reversed_by:no
EOF
  run "$AS" measure lead
  [ "$status" -eq 0 ]
  [[ "$output" == *"11-20 09:00 ← by:desk 11-20 09:05"* && "$output" == *"11-21 10:00 ← reversed_by:the user chose a skill"* ]] || false
  [[ "$output" == *"| lead:A | verdict | 창 11-17..11-23 · by:lead 3 · 뒤집힘 2 (67%) · reversed(영역) 2 · asked 3 (하루 0.4) · 권고와 다른 선택 1 | 1단계로 되돌림"*"| by:user"* ]] || false
  [[ "$output" == *"11-22 12:00 search all projects."* && "$output" != *"11-22 12:30 archive"* ]] || false
  run "$AS" measure lead:A --since 2037-11-22
  [[ "$output" == *"by:lead 1 · 뒤집힘 0 (0%)"*"| 다음 단계 조건 충족 | by:user"* ]] || false
  run "$AS" measure lead --write
  [ "$status" -eq 3 ]
}

@test "measure lead: a later line that names a stamp counts as a reversal only with past-tense undo wording" {
  cat >"$AGENT_SCOUT_AREAS" <<'EOF'
## A. tools
### Trial
- Stage: 2
### Decision log
- 12-02 11:35 | rules | by:user | keep stage 2 and restart the window | ref:d
- 12-02 15:51 | rules | by:lead | compute it from the restart line (예: 12-02 11:35); 되돌릴 수 있는 쪽이고 뒤집지 마세요 | ref:d
- 12-02 16:00 | answer | by:lead | commit it locally | ref:z
- 12-02 17:00 | answer | by:user | 12-02 16:00 결정을 되돌렸다 | ref:z
EOF
  AGENT_SCOUT_TODAY=2037-12-03 run "$AS" measure lead:A
  [ "$status" -eq 0 ]
  [[ "$output" == *"12-02 16:00 ← by:user 12-02 17:00"* ]] || false
  [[ "$output" != *"11:35 ←"* ]] || false
  [[ "$output" == *"뒤집힘 1 (50%) · reversed(영역) 1 "* ]] || false
}

@test "measure lead: an earlier line that names a later stamp does not reverse it" {
  cat >"$AGENT_SCOUT_AREAS" <<'EOF'
## A. tools
### Trial
- Stage: 2
### Decision log
- 12-02 16:20 | rules | by:user | keep job registration in L1 | ref:j
- 12-02 15:37 | answer | by:lead | go ahead — the user decided at 12-02 16:20; earlier plan 되돌렸다 | ref:j
- 12-31 23:00 | answer | by:lead | commit it locally | ref:z
- 01-01 09:00 | answer | by:user | 12-31 23:00 결정을 되돌렸다 | ref:z
EOF
  AGENT_SCOUT_TODAY=2038-01-02 run "$AS" measure lead:A --since 2037-12-01
  [ "$status" -eq 0 ]
  [[ "$output" != *"16:20 ←"* ]] || false
  [[ "$output" == *"12-31 23:00 ← by:user 01-01 09:00"* ]] || false
  [[ "$output" == *"뒤집힘 1 (50%) · reversed(영역) 1 "* ]] || false
}

@test "agent-scout and brief-lead share one undo rule" {
  bl="$BATS_TEST_DIRNAME/../cmux/brief-lead"
  grep -q '^UNDO = ' "$bl" || skip "brief-lead has no UNDO rule on this branch yet"
  [ "$(grep '^UNDO = ' "$AS")" = "$(grep '^UNDO = ' "$bl")" ]
}

forms_config() {  # the config names a builder for tool candidates
  printf '\n## Forms\n- tool: /make-lint   # builds lint/check candidates\n- skill:\n' >>"$AGENT_SCOUT_CONFIG"
}

@test "reform: a draft that became a skill is marked on its card and the roster; install skips it" {
  "$AS" new tool-maker --by-user --title "Builds tools" --kind survey --area A --layer L2 --home "$T/l2" >/dev/null
  d="$AGENT_SCOUT_HR/agents/tool-maker.md"; fill "$d"
  run "$AS" reform tool-maker --to skill
  [ "$status" -eq 2 ]                                     # the why is required
  run "$AS" reform tool-maker --to skill --why "the user chose a skill" --ref "l2 abc123"
  [ "$status" -eq 0 ]
  grep -q "^| form | skill |" "$d"
  grep -q "^- 11-23 | tool-maker | reform | agent → skill | the user chose a skill | by:user | ref:l2 abc123" "$AGENT_SCOUT_ROSTER"
  run "$AS" reform tool-maker --to skill --why again
  [ "$status" -eq 2 ]
  run "$AS" install tool-maker --user-approved
  [ "$status" -eq 3 ]
  [[ "$output" == *"is a \`skill\` now"* ]] || false
  [ ! -e "$AGENT_SCOUT_AGENTS/tool-maker.md" ]
}


@test "install: a home copy that differs from the draft is never overwritten, --force or not" {
  "$AS" propose >/dev/null
  "$AS" new doc-scope-checker --from survey --area A --layer L2 --home "$T/l2" >/dev/null
  d="$AGENT_SCOUT_HR/agents/doc-scope-checker.md"
  python3 - "$d" <<'EOF'
import re,sys
p=sys.argv[1]; s=open(p).read()
s=s.replace('"TODO: one paragraph — what this agent does, when to call it (trigger), what it never does."','"Checks survey scope before survey starts."')
s=re.sub(r"TODO: [^|\n]*", "filled", s)
s=s.replace("filled\n", "Read the request. " * 20 + "\n")
open(p,"w").write(s)
EOF
  mkdir -p "$T/l2"; echo "owner's revision" >"$T/l2/doc-scope-checker.md"
  review_draft doc-scope-checker
  for f in "" --force; do
    run "$AS" install doc-scope-checker --user-approved $f
    [ "$status" -eq 3 ]
    [[ "$output" == *"exists and differs. That repo owns doc-scope-checker"*"archive/"* ]] || false
    [[ "$output" != *"use --force"* ]] || false
  done
  [ "$(cat "$T/l2/doc-scope-checker.md")" = "owner's revision" ]
  [ -f "$d" ] && [ ! -e "$AGENT_SCOUT_AGENTS/doc-scope-checker.md" ]
}

@test "install: a home copy equal to the draft is not deployed — that repo's flow deploys it after approval" {
  "$AS" propose >/dev/null
  "$AS" new doc-scope-checker --from survey --area A --layer L2 --home "$T/l2" >/dev/null
  d="$AGENT_SCOUT_HR/agents/doc-scope-checker.md"
  python3 - "$d" <<'EOF'
import re,sys
p=sys.argv[1]; s=open(p).read()
s=s.replace('"TODO: one paragraph — what this agent does, when to call it (trigger), what it never does."','"Checks survey scope before survey starts."')
s=re.sub(r"TODO: [^|\n]*", "filled", s)
s=s.replace("filled\n", "Read the request. " * 20 + "\n")
open(p,"w").write(s)
EOF
  mkdir -p "$T/l2"; cp "$d" "$T/l2/doc-scope-checker.md"          # a revision merged with --no-deploy
  echo "approved revision" >"$AGENT_SCOUT_AGENTS/doc-scope-checker.md"
  review_draft doc-scope-checker
  run "$AS" install doc-scope-checker --user-approved
  [ "$status" -eq 3 ]
  [[ "$output" == *"already holds this draft. That repo owns doc-scope-checker"*"nothing deployed"* ]] || false
  [ "$(cat "$AGENT_SCOUT_AGENTS/doc-scope-checker.md")" = "approved revision" ]
  [ -f "$d" ]
  ! grep -q "doc-scope-checker | hire" "$AGENT_SCOUT_ROSTER"
}

@test "trial: the owner's copy runs before a leftover draft (roster source line, deployed, then the draft)" {
  panes_stub
  printf '\n## Panes\n- root: %s/work\n' "$T" >>"$AGENT_SCOUT_CONFIG"
  mkdir -p "$T/hr/agents" "$T/l2"
  printf -- '---\nname: survey-helper\n---\nSTALE DRAFT\n' >"$T/hr/agents/survey-helper.md"
  printf -- '---\nname: survey-helper\n---\nDEPLOYED COPY\n' >"$AGENT_SCOUT_AGENTS/survey-helper.md"
  PATH="$T/bin:$PATH" AGENT_SCOUT_TIMEOUT=30 run "$AS" trial survey-helper --task t --json
  [ "$status" -eq 0 ]
  grep -q "DEPLOYED COPY" "$T/trial-task" && ! grep -q "STALE DRAFT" "$T/trial-task"
  printf -- '---\nname: survey-helper\n---\nOWNER SOURCE\n' >"$T/l2/survey-helper.md"
  printf '## Roles\n- survey-helper | agent | L2 | A | 상태: 수습 | 원본: %s/l2/survey-helper.md\n' "$T" >"$AGENT_SCOUT_ROSTER"
  PATH="$T/bin:$PATH" AGENT_SCOUT_TIMEOUT=30 run "$AS" trial survey-helper --task t --json
  [ "$status" -eq 0 ]
  grep -q "OWNER SOURCE" "$T/trial-task"
  rm "$T/l2/survey-helper.md" "$AGENT_SCOUT_AGENTS/survey-helper.md"; : >"$AGENT_SCOUT_ROSTER"
  PATH="$T/bin:$PATH" AGENT_SCOUT_TIMEOUT=30 run "$AS" trial survey-helper --task t --json
  [ "$status" -eq 0 ]
  grep -q "STALE DRAFT" "$T/trial-task"                                  # a draft not yet installed still runs
}

@test "propose: one seat call, at most 3 candidates, a record and a roster line; no vote or judge round" {
  run "$AS" propose --json
  [ "$status" -eq 0 ]
  [ "$(cat "$CALLS")" = "propose propose" ]
  grep -q "사내 말고" "$CALLS.propose.propose"                     # the seat's evidence: corrections
  grep -q "survey scope: internal" "$CALLS.propose.propose"        # and decisions
  echo "$output" | python3 -c '
import json,sys
d=json.load(sys.stdin); c=d["candidates"]
assert [x["role"] for x in c]==["widgetdb-plan-reviewer","doc-scope-checker","chart-pr-reviewer"], c
assert [x["n"] for x in c]==[1,2,3] and c[0]["form"]=="agent"
'
  ls "$AGENT_SCOUT_HR"/propose-2037-11-23.json "$AGENT_SCOUT_HR"/propose-2037-11-23.md
  grep -q "^- 11-23 | agent-scout | propose | candidates 3 | ref:propose-2037-11-23$" "$AGENT_SCOUT_ROSTER"
  run "$AS" candidates
  [[ "$output" == *"widgetdb-plan-reviewer"*"→ agent-scout new"* ]] || false
  "$AS" propose >/dev/null                                          # a second run the same day keeps the first
  ls "$AGENT_SCOUT_HR"/propose-2037-11-23-2.json
}

@test "propose: a failing seat records nothing" {
  SCOUT_FAIL=propose run "$AS" propose
  [ "$status" -eq 1 ]
  [[ "$output" == *"propose seat failed"*"no proposal recorded"* ]] || false
  [ -z "$(ls "$AGENT_SCOUT_HR" 2>/dev/null | grep propose)" ]
  [ ! -e "$AGENT_SCOUT_ROSTER" ] || ! grep -q "| propose |" "$AGENT_SCOUT_ROSTER"
}

@test "due: due with no proposal, not due within the schedule, due again after it" {
  run "$AS" due
  [ "$status" -eq 0 ]
  [[ "$output" == *"no proposal yet"* ]] || false
  "$AS" propose >/dev/null
  AGENT_SCOUT_TODAY=2037-11-29 run "$AS" due
  [ "$status" -eq 1 ]
  [[ "$output" == *"next 2037-11-30"* ]] || false
  AGENT_SCOUT_TODAY=2037-11-30 run "$AS" due
  [ "$status" -eq 0 ]
}

@test "new --from: an agent candidate is drafted; a tool candidate is refused unless the user wants an agent" {
  sed -i.bak 's/cand chart-review chart-pr-reviewer .Reviews chart PRs. 1/cand chart-review chart-pr-reviewer "Reviews chart PRs" 3 tool/' "$AGENT_SCOUT_CMD"
  "$AS" propose >/dev/null
  run "$AS" new wpr --from widgetdb-plan-reviewer --area A --layer L3 --home "$T/proj"
  [ "$status" -eq 0 ]
  grep -q "| evidence | propose-2037-11-23 #2 kind \`db-upgrade\`" "$AGENT_SCOUT_HR/agents/wpr.md"
  run "$AS" new cpr --from 1 --area A --layer L2 --home "$T/l2"
  [ "$status" -eq 3 ]
  [[ "$output" == *"proposed as a \`tool\`"*"--form agent"* ]] || false
  [ ! -e "$AGENT_SCOUT_HR/agents/cpr.md" ]
  run "$AS" new cpr --from 1 --area A --layer L2 --home "$T/l2" --form agent
  [ "$status" -eq 0 ]
  grep -q "| cpr | reform | tool → agent | the proposal said tool; the user wants an agent | by:user | ref:propose-2037-11-23 #1" "$AGENT_SCOUT_ROSTER"
}

