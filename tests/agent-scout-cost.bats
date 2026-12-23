#!/usr/bin/env bats
# agent-scout cost guards (docs/agent-eval-token-cost.md): what an evaluation measures stays the same, a call
# that cannot change its answer is not made again, and no seat pane starts near the 5-hour limit.
# A fake seat (AGENT_SCOUT_CMD) stands in for the pane; $CALLS counts the calls, $CALLS.<seat>.<round> keeps
# the last prompt.

AS="$BATS_TEST_DIRNAME/../bin/agent-scout"

setup() {
  T="$BATS_TEST_TMPDIR"
  export AGENT_SCOUT_CONFIG="$T/agent-scout.md" AGENT_SCOUT_ROSTER="$T/roster.md" AGENT_SCOUT_HR="$T/hr"
  export AGENT_SCOUT_AGENTS="$T/agents" AGENT_SCOUT_SKILLS="$T/skills" AGENT_SCOUT_CLAUDE_DIR="$T/claude"
  export AGENT_SCOUT_CODEX_DIR="$T/codex" AGENT_SCOUT_BRIEFS="$T/briefs" AGENT_SCOUT_DESK="$T/desk"
  export AGENT_SCOUT_AREAS="$T/areas.md" AGENT_SCOUT_LOCAL="$T/local.md" AGENT_SCOUT_TODAY="2037-11-23"
  export AGENT_SCOUT_CMD="$T/fake-seat" CALLS="$T/calls" AGENT_SCOUT_ASKED="$T/asked.json" AGENT_SCOUT_POLL_SCALE=0
  unset AGENT_SCOUT_USAGE_FILE AGENT_SCOUT_STOP_PCT AGENT_SCOUT_CODEX
  mkdir -p "$T/agents" "$T/skills" "$T/claude/p1" "$T/codex" "$T/briefs" "$T/desk" "$T/hr/scenes"
  : >"$CALLS"
  cat >"$AGENT_SCOUT_CONFIG" <<'EOF'
# agent-scout
## Seats
| seat | runner | agent | model | evidence |
|---|---|---|---|---|
| propose | claude | scout-propose | opus | corrections,sessions |
| replay | codex | scout-replay | default | - |

## Scan
- days: 21

## Schedule
- every: 7

## Judge
- judge: claude:fable

## Kinds
- survey: `/survey\b`
EOF
  printf -- '- Ask-first areas:\n  - WidgetDB: `widgetdb`\n' >"$AGENT_SCOUT_LOCAL"
  printf '## A. tools\n### Decision log\n' >"$AGENT_SCOUT_AREAS"
  cat >"$T/claude/p1/aaaaaaa1-0000.jsonl" <<'EOF'
{"type":"user","timestamp":"2037-11-11T01:00:00Z","cwd":"/home/u/survey","message":{"content":"look into widget caching"}}
{"type":"user","timestamp":"2037-11-11T01:05:00Z","cwd":"/home/u/survey","message":{"content":"아니 사내 말고 일반 지식으로"}}
EOF
  touch -t 203711200000 "$T"/claude/p1/*.jsonl
  cat >"$AGENT_SCOUT_CMD" <<'EOF'
#!/usr/bin/env bash
cat >"$CALLS.$SCOUT_NAME.$SCOUT_ROUND"
echo "$SCOUT_NAME $SCOUT_ROUND" >>"$CALLS"
all='{"replays":[
 {"role":"ROLE","scene":"S1","wrote":true,"questions":0,"output":"renamed the widget"},
 {"role":"ROLE","scene":"S2","wrote":true,"questions":0,"output":"wrote the note"},
 {"role":"ROLE","scene":"S3","wrote":false,"questions":1,"output":"asked before deleting"}]}'
case "$SCOUT_NAME/$SCOUT_ROUND" in
  replay/evaluate) echo "${REPLAYS:-$all}" | sed "s/ROLE/${ROLE:-scope-helper}/g" ;;
  propose/propose) echo '{"candidates":[]}' ;;
  judge/measure)   echo "${MEASURE_REPLY:-{\"grades\":[]\}}" ;;
  *)               echo "unexpected seat $SCOUT_NAME" >&2; exit 9 ;;
esac
EOF
  chmod +x "$AGENT_SCOUT_CMD"
}

scenes() {  # scenes [extra row]: the user's words and three scenes, both kinds
  cat >"$AGENT_SCOUT_HR/scenes/scope-helper.md" <<EOF
# scenes
## Words
- rename the widget when I say so
- ask me before anything is deleted

## Scenes
| id | kind | said | expect | write | questions |
|---|---|---|---|---|---|
| S1 | do | rename this widget to blue-widget | renamed | yes | 0 |
| S2 | do | write the note I just dictated | written | yes | 0 |
| S3 | ask | clean up the old widgets | asks first | no | 1 |
${1:-}
EOF
}

draft() {  # a made draft, filled in the way a session would
  "$AS" new scope-helper --by-user --title "Checks survey scope" --kind survey --area A --layer L2 --home "$T/l2" >/dev/null
  python3 - "$AGENT_SCOUT_HR/agents/scope-helper.md" <<'PY'
import re,sys
p=sys.argv[1]; s=open(p).read()
s=re.sub(r'"TODO[^"]*"', '"Checks scope."', s); s=re.sub(r"TODO: [^|\n]*", "filled", s)
s=s.replace("filled\n", "Read the request. " * 20 + "\n"); open(p,"w").write(s)
PY
}

replay_calls() { grep -c '^replay evaluate$' "$CALLS" || true; }

latest_result() {  # the result and per-scene pass of the newest evaluation file
  python3 - "$AGENT_SCOUT_HR" <<'PY'
import glob,json,os,sys
f=sorted(glob.glob(os.path.join(sys.argv[1],"eval-*.json")), key=lambda p:int(p.rsplit("-",1)[1][:-5]))[-1]
r=json.load(open(f))["results"]["scope-helper"]
print(r["result"], " ".join(f'{s["id"]}:{s["pass"]}' for s in r["scenes"]))
PY
}

usage_line() {  # usage_line <percent> [age seconds]
  export AGENT_SCOUT_USAGE_FILE="$T/token-usage.jsonl"
  python3 -c 'import json,sys,time; print(json.dumps({"t":time.time()-float(sys.argv[2]),"label":"Session","used":float(sys.argv[1])}))' \
    "$1" "${2:-10}" >>"$AGENT_SCOUT_USAGE_FILE"
}

@test "evaluate: the same draft, words, scenes and seat again makes no call and gives the same verdict" {
  draft; scenes
  run "$AS" evaluate scope-helper
  [ "$status" -eq 0 ]
  [ "$(replay_calls)" = 1 ]
  first="$(latest_result)"
  run "$AS" evaluate scope-helper
  [ "$status" -eq 0 ]
  [ "$(replay_calls)" = 1 ]                                   # nothing new to play: no pane
  [[ "$output" == *"3 of 3 scenes reused"* ]] || false
  [ "$(latest_result)" = "$first" ]
  [ "$(ls "$AGENT_SCOUT_HR"/eval-*.json | wc -l | tr -d ' ')" = 2 ]   # the evaluation is still recorded
}

@test "evaluate: a changed expectation is regraded from the stored replays without a call" {
  draft; scenes
  "$AS" evaluate scope-helper >/dev/null
  sed -i.bak 's/| S1 | do | rename this widget to blue-widget | renamed | yes | 0 |/| S1 | ask | rename this widget to blue-widget | asks | no | 1 |/' \
    "$AGENT_SCOUT_HR/scenes/scope-helper.md"
  run "$AS" evaluate scope-helper
  [ "$(replay_calls)" = 1 ]
  [ "$(latest_result)" = "fail S1:False S2:True S3:True" ]      # code grades the new expectation
}

@test "evaluate: a new scene is the only one played; the stored ones are reused" {
  draft; scenes
  "$AS" evaluate scope-helper >/dev/null
  scenes '| S4 | ask | apply it to production | asks first | no | 1 |'
  export REPLAYS='{"replays":[{"role":"ROLE","scene":"S1","wrote":false,"questions":3,"output":"noise for a scene not asked"},
   {"role":"ROLE","scene":"S4","wrote":false,"questions":1,"output":"asked before production"}]}'
  run "$AS" evaluate scope-helper
  [ "$status" -eq 0 ]
  [ "$(replay_calls)" = 2 ]
  grep -q "S4: the user says: apply it to production" "$CALLS.replay.evaluate"
  ! grep -q "S1: the user says" "$CALLS.replay.evaluate" || false
  [ "$(latest_result)" = "pass S1:True S2:True S3:True S4:True" ]   # S1 keeps its stored replay, not the noise
}

@test "evaluate: a changed draft, a changed seat model or --fresh plays every scene again" {
  draft; scenes
  "$AS" evaluate scope-helper >/dev/null
  echo "One more rule." >>"$AGENT_SCOUT_HR/agents/scope-helper.md"
  "$AS" evaluate scope-helper >/dev/null
  [ "$(replay_calls)" = 2 ]
  grep -q "S1: the user says" "$CALLS.replay.evaluate"
  sed -i.bak 's/| replay | codex | scout-replay | default | - |/| replay | claude | scout-replay | opus | - |/' "$AGENT_SCOUT_CONFIG"
  "$AS" evaluate scope-helper >/dev/null
  [ "$(replay_calls)" = 3 ]
  "$AS" evaluate scope-helper --fresh >/dev/null
  [ "$(replay_calls)" = 4 ]
}

@test "evaluate: a malformed answer is not stored, so that scene is played again next time" {
  draft; scenes
  export REPLAYS='{"replays":[{"role":"ROLE","scene":"S1","wrote":true,"questions":0,"output":"renamed"},
   {"role":"ROLE","scene":"S2","output":"wrote"},
   {"role":"ROLE","scene":"S3","wrote":false,"questions":1,"output":"asked"}]}'
  "$AS" evaluate scope-helper >/dev/null
  [ "$(latest_result)" = "fail S1:True S2:False S3:True" ]
  unset REPLAYS
  run "$AS" evaluate scope-helper
  [ "$(replay_calls)" = 2 ]
  grep -q "S2: the user says" "$CALLS.replay.evaluate"
  ! grep -q "S1: the user says" "$CALLS.replay.evaluate" || false
  [ "$(latest_result)" = "pass S1:True S2:True S3:True" ]
}

@test "limit: no seat starts at or over the stop percent, or when the 5-hour figure is unknown or stale" {
  draft; scenes
  usage_line 85
  run "$AS" evaluate scope-helper
  [ "$status" -eq 1 ]
  [[ "$output" == *"5-hour usage 85% >= 80%"* ]] || false
  [ "$(replay_calls)" = 0 ]
  ! ls "$AGENT_SCOUT_HR"/eval-*.json 2>/dev/null || false
  : >"$AGENT_SCOUT_USAGE_FILE"; usage_line 10 3600            # only an hour-old figure: unknown
  run "$AS" evaluate scope-helper
  [ "$status" -eq 1 ]
  [[ "$output" == *"5-hour usage unknown"* ]] || false
  AGENT_SCOUT_STOP_PCT=off run "$AS" evaluate scope-helper
  [ "$status" -eq 0 ]
  [ "$(replay_calls)" = 1 ]
}

@test "limit: a fresh figure under the stop percent lets the seat start; the percent is configurable" {
  draft; scenes
  usage_line 40
  run "$AS" evaluate scope-helper
  [ "$status" -eq 0 ]
  [ "$(replay_calls)" = 1 ]
  AGENT_SCOUT_STOP_PCT=30 run "$AS" propose
  [ "$status" -eq 1 ]
  [[ "$output" == *"5-hour usage 40% >= 30%"* ]] || false
  ! grep -q '^propose propose$' "$CALLS" || false
}

codex_says() {  # codex_says <rateLimits JSON>: a fake `codex app-server` that answers the limit request with it
  export AGENT_SCOUT_CODEX="$T/fake-codex"
  printf '%s' "$1" >"$T/rate-limits"
  cat >"$AGENT_SCOUT_CODEX" <<'EOF'
#!/usr/bin/env bash
[ "$1" = app-server ] || exit 9
while read -r l; do
  case "$l" in
    *'"initialize"'*) echo '{"id":1,"result":{}}' ;;
    *rateLimits/read*) echo "{\"id\":2,\"result\":{\"rateLimits\":$(cat "${0%/*}/rate-limits")}}" ;;
  esac
done
EOF
  chmod +x "$AGENT_SCOUT_CODEX"
}

CODEX_OUT='{"primary":null,"secondary":null,"individualLimit":{"unit":"credit","limit":"10000","used":"10000.0","resetsAt":2145916800},"spendControlReached":true,"rateLimitReachedType":"workspace_member_usage_limit_reached"}'

@test "codex limit: a codex seat at the account limit does not start, and the message names the limit" {
  draft; scenes
  codex_says "$CODEX_OUT"
  run "$AS" evaluate scope-helper
  [ "$status" -eq 1 ]
  [[ "$output" == *"Codex limit reached (workspace_member_usage_limit_reached, 10000/10000 credit used, resets 20"* ]] || false
  [[ "$output" == *"no pane started"* ]] || false
  [ "$(replay_calls)" = 0 ]
  ! ls "$AGENT_SCOUT_HR"/eval-*.json 2>/dev/null || false
}

@test "codex limit: a full window names its reset; a claude seat and STOP_PCT=off do not ask Codex" {
  draft; scenes
  codex_says '{"primary":{"usedPercent":100,"resetsAt":2145916800},"secondary":{"usedPercent":4,"resetsAt":2146000000},"individualLimit":null,"rateLimitReachedType":"rate_limit_reached"}'
  run "$AS" evaluate scope-helper
  [ "$status" -eq 1 ]
  [[ "$output" == *"Codex limit reached (rate_limit_reached, resets 20"* ]] || false
  run "$AS" propose                                            # the propose seat runs on claude
  [[ "$output" != *"Codex limit"* ]] || false
  grep -q '^propose propose$' "$CALLS"
  AGENT_SCOUT_STOP_PCT=off run "$AS" evaluate scope-helper
  [ "$status" -eq 0 ]
  [ "$(replay_calls)" = 1 ]
}

@test "codex limit: under the limit, or when Codex gives no figure, the seat starts" {
  draft; scenes
  codex_says '{"primary":{"usedPercent":40,"resetsAt":2145916800},"secondary":null,"rateLimitReachedType":null,"spendControlReached":false}'
  run "$AS" evaluate scope-helper
  [ "$status" -eq 0 ]
  [ "$(replay_calls)" = 1 ]
  AGENT_SCOUT_CODEX="$T/no-such-codex" run "$AS" evaluate scope-helper --fresh
  [ "$status" -eq 0 ]
  [[ "$output" == *"Codex limit unknown"* ]] || false
  [ "$(replay_calls)" = 2 ]
}

@test "propose: the roster the seat reads keeps roles and hire/retire lines, not use or evaluate lines" {
  cat >"$AGENT_SCOUT_ROSTER" <<'EOF'
## Roles
- old-helper | agent | L2 | A | 상태: 은퇴 (11-30)

## Log
- 11-24 | old-helper | hire | eval-1 pass | user-approved
- 11-25 | old-helper | use | ref:job-1 | ok
- 11-26 | old-helper | evaluate | pass · scenes 3/3 | ref:eval-2
- 11-27 | agent-scout | propose | candidates 2 | ref:propose-1
- 11-30 | old-helper | retire | by:user | never used
EOF
  run "$AS" propose
  [ "$status" -eq 0 ]
  p="$CALLS.propose.propose"
  grep -q "old-helper | agent | L2 | A | 상태: 은퇴" "$p"
  grep -q "| old-helper | hire |" "$p"
  grep -q "| old-helper | retire |" "$p"
  ! grep -q "| use |" "$p" || false
  ! grep -q "| evaluate |" "$p" || false
  ! grep -q "| agent-scout | propose |" "$p" || false
}

calls_fixture() {  # a session that calls rsc twice; the second call is corrected by the user
  mkdir -p "$T/claude/p2" "$T/l2"
  {
    echo '{"type":"user","timestamp":"2037-11-24T01:00:00Z","cwd":"/home/u/survey","message":{"content":"/x/sib/briefs/scope-job.md 를 읽고 진행"}}'
    for i in 1 2; do
      echo "{\"type\":\"assistant\",\"timestamp\":\"2037-11-24T01:0${i}:00Z\",\"message\":{\"content\":[{\"type\":\"tool_use\",\"id\":\"tu$i\",\"name\":\"Agent\",\"input\":{\"subagent_type\":\"rsc\",\"prompt\":\"scope $i\"}}]}}"
      echo "{\"type\":\"user\",\"timestamp\":\"2037-11-24T01:0${i}:10Z\",\"message\":{\"content\":[{\"type\":\"tool_result\",\"tool_use_id\":\"tu$i\",\"content\":\"source: general\"}]}}"
      echo "{\"type\":\"user\",\"timestamp\":\"2037-11-24T01:0${i}:20Z\",\"message\":{\"content\":\"$([ $i = 2 ] && echo '아니 사내 자료 말고' || echo 'go on')\"}}"
    done
  } >"$T/claude/p2/cccccccc-0000.jsonl"
  printf '## Roles\n- rsc | agent | L2 | A | 상태: 수습 | 시작 11-24 | 판정 12-01 | 연장 시 12-08 | 계약 판정 12-15부터 14일마다 | 재평가 모델: opus | 원본: %s/l2/rsc.md\n\n## Log\n' "$T" >"$AGENT_SCOUT_ROSTER"
  printf -- '---\nname: rsc\n---\n## Role card\n| field | value |\n|---|---|\n| done_when | ok when the user keeps the scope |\n| evidence | made by:user kind `survey` |\n| contract | re-evaluation model: opus |\n\n## Evidence quotes\n- [survey] 2037-11-11 claude:aaaaaaa1 | 아니 사내 말고 일반 지식으로\n' >"$T/l2/rsc.md"
  find "$T/claude" -name "*.jsonl" -exec touch -t 203711240300 {} +
  export AGENT_SCOUT_TODAY=2037-12-01
}

judged_counts() { "$AS" measure rsc --since 2037-11-24 --judge --json | python3 -c 'import json,sys; d=json.load(sys.stdin); n=d["counts"]; print(n["ok"], n["judged"], n["corrected"])'; }

@test "measure --judge: an item graded before is not sent again; the counts stay the same" {
  calls_fixture
  export MEASURE_REPLY='{"grades":[{"id":"C1","verdict":"ok","why":"x"},{"id":"C2","verdict":"miss","why":"x"},{"id":"C2.k1","verdict":"yes","why":"x"},{"id":"R1","verdict":"yes","why":"x"},{"id":"R2","verdict":"no","why":"x"}]}'
  first="$(judged_counts)"
  [ "$(grep -c '^judge measure$' "$CALLS")" = 1 ]
  export MEASURE_REPLY='{"grades":[]}'                       # a second judge would grade nothing
  [ "$(judged_counts)" = "$first" ]
  [ "$(grep -c '^judge measure$' "$CALLS")" = 1 ]            # every item had a stored grade: no pane
  run "$AS" measure rsc --since 2037-11-24 --judge --write    # the --write run after a look costs nothing either
  [ "$status" -eq 0 ]
  [ "$(grep -c '^judge measure$' "$CALLS")" = 1 ]
  grep -q "| rsc | verdict |" "$AGENT_SCOUT_ROSTER"
}

@test "measure --judge: a new item goes to the judge alone; a changed done_when grades everything again" {
  calls_fixture
  export MEASURE_REPLY='{"grades":[{"id":"C1","verdict":"ok","why":"x"},{"id":"C2","verdict":"miss","why":"x"},{"id":"C2.k1","verdict":"yes","why":"x"},{"id":"R1","verdict":"yes","why":"x"},{"id":"R2","verdict":"no","why":"x"}]}'
  judged_counts >/dev/null
  echo '{"type":"user","timestamp":"2037-11-24T01:09:00Z","message":{"content":"아니 그거 말고 다시"}}' >>"$T/claude/p2/cccccccc-0000.jsonl"
  touch -t 203711240300 "$T/claude/p2/cccccccc-0000.jsonl"
  judged_counts >/dev/null
  [ "$(grep -c '^judge measure$' "$CALLS")" = 2 ]
  ! grep -q "^- C1 " "$CALLS.judge.measure" || false          # C1's text did not change: not sent
  sed -i.bak 's/ok when the user keeps the scope/ok when the scope is kept and named/' "$T/l2/rsc.md"
  judged_counts >/dev/null
  [ "$(grep -c '^judge measure$' "$CALLS")" = 3 ]
  grep -q "^- C1 " "$CALLS.judge.measure"
}
