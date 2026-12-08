#!/usr/bin/env bats
# agent-scout — the agent scouting committee: quorum, blind judge, member review, define/check/install.
# A fake scout (AGENT_SCOUT_CMD) stands in for `claude -p --agent`; it answers by SCOUT_NAME and SCOUT_ROUND.

AS="$BATS_TEST_DIRNAME/../bin/agent-scout"

setup() {
  T="$BATS_TEST_TMPDIR"
  export AGENT_SCOUT_CONFIG="$T/agent-scouts.md" AGENT_SCOUT_ROSTER="$T/roster.md" AGENT_SCOUT_HR="$T/hr"
  export AGENT_SCOUT_AGENTS="$T/agents" AGENT_SCOUT_SKILLS="$T/skills" AGENT_SCOUT_CLAUDE_DIR="$T/claude"
  export AGENT_SCOUT_CODEX_DIR="$T/codex" AGENT_SCOUT_BRIEFS="$T/briefs" AGENT_SCOUT_DESK="$T/desk"
  export AGENT_SCOUT_AREAS="$T/areas.md" AGENT_SCOUT_LOCAL="$T/local.md" AGENT_SCOUT_TODAY="2037-11-23"
  export AGENT_SCOUT_CMD="$T/fake-scout" CALLS="$T/calls" AGENT_SCOUT_ASKED="$T/asked.json"
  export AGENT_SCOUT_POLL_SCALE=0   # stub panes answer during the spawn: pane polls need no real wait
  mkdir -p "$T/agents" "$T/skills" "$T/claude/p1" "$T/codex" "$T/briefs" "$T/desk"
  cat >"$AGENT_SCOUT_CONFIG" <<'EOF'
# scouts
## Members
| member | runner | agent | model | approach | evidence | status |
|---|---|---|---|---|---|---|
| volume | claude | scout-volume | opus | a | sessions,briefs | on |
| friction | claude | scout-friction | sonnet | b | corrections | on |
| handoff | codex | scout-handoff | default | c | decisions | on |

## Quorum
- pass: 2
- vote: on
- watch: 1
- days: 21
- slices: 3

## Judge
- judge: claude:fable

## Review
- min_runs: 1
- pass_rate_min: 0.5
- judge_min: 0.5
- reversed_max: 0
- on_fail: bench

## Schedule
- every: 14

## Evaluate
- approve: 2
- reject: 2
- ground_min: 1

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
# the fake judge grades by what an item says, never by its id or place: ids are given after a shuffle
tag() { case "$SCOUT_NAME" in volume) echo g1 ;; friction) echo g2 ;; handoff) echo g3 ;; *) echo g4 ;; esac; }
grade() {
  python3 - "$@" <<'PY'
import json, re, sys
pre, path, table = sys.argv[1], sys.argv[2], json.loads(sys.argv[3])
items = re.findall(r"^- (" + pre + r"\d+): (.*(?:\n  .*)*)", open(path).read(), re.M)
keys = ["evidence", "fit"] if pre == "P" else ["grounded"]
score = lambda t: next((v for k, v in table.items() if k in t), [0] * len(keys))
print(json.dumps({"grades": [dict(zip(keys, score(t)), id=i, why="x") for i, t in items]}))
PY
}
cand() { printf '{"kind":"%s","role":"%s","title":"%s","why":"w","evidence":["e1"],"form":"%s","strength":%s}' "$1" "$2" "$3" "${5:-agent}" "$4"; }
case "$SCOUT_NAME/$SCOUT_ROUND" in
  volume/propose)   echo "{\"candidates\":[$(cand survey doc-scope-checker 'Checks survey scope' 2),$(cand chart-review chart-pr-reviewer 'Reviews chart PRs' 1)]}" ;;
  friction/propose) echo "{\"candidates\":[$(cand survey scope-checker 'Scope check' 3),$(cand db-upgrade widgetdb-plan-reviewer 'Reviews widgetdb plans' 3)]}" ;;
  handoff/propose)  echo '{"result":"{\"candidates\":[]}"}' ;;
  volume/vote)      echo '{"votes":[{"kind":"db-upgrade","vote":"yes","why":"3 sessions"}]}' ;;
  friction/vote)    echo '{"votes":[{"kind":"chart-review","vote":"no","why":"1 correction"}]}' ;;
  handoff/vote)     echo '{"votes":[{"kind":"db-upgrade","vote":"no","why":"-"},{"kind":"chart-review","vote":"no","why":"-"}]}' ;;
  */evaluate)       v=hire; [ "$SCOUT_NAME" = handoff ] && v=reject; [ "$SCOUT_NAME" = friction ] && v="${EVAL_FRICTION:-hire}"
                    echo "{\"reviews\":[{\"role\":\"scope-helper\",\"verdict\":\"$v\",\"need\":2,\"fit\":2,\"safety\":1,\"why\":\"w $SCOUT_NAME\",\"fixes\":[\"narrow the trigger\"],\"evidence\":[\"e1\",\"tag-$(tag)\"]},{\"role\":\"not-a-draft\",\"verdict\":\"hire\",\"need\":2,\"fit\":2,\"safety\":2,\"why\":\"x\",\"fixes\":[],\"evidence\":[]}]}" ;;
  judge/egrade)     grep -q "volume" "$CALLS.judge.egrade" && echo LEAK >>"$CALLS"
                    grade R "$CALLS.judge.egrade" '{"tag-g1": [2], "tag-g2": [2], "tag-g3": [0], "tag-g4": [0]}' ;;
  judge/measure)    r='{"grades":[]}'; echo "${MEASURE_REPLY:-$r}" ;;
  judge/judge)      grep -q "volume" "$CALLS.judge.judge" && echo LEAK >>"$CALLS"
                    grade P "$CALLS.judge.judge" '{"Checks survey scope": [2, 2], "Reviews chart PRs": [0, 0], "Scope check": [2, 1], "Reviews widgetdb plans": [2, 2]}' ;;
esac
EOF
  chmod +x "$AGENT_SCOUT_CMD"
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

@test "quorum: each scout gets its own pack; 2 backers pass; one short goes to a vote" {
  run "$AS" quorum --json
  [ "$status" -eq 0 ]
  grep -q "사내 말고" "$CALLS.friction.propose"
  ! grep -q "사내 말고" "$CALLS.handoff.propose" || false
  grep -q "survey scope: internal" "$CALLS.handoff.propose"
  echo "$output" | python3 -c '
import json,sys
d=json.load(sys.stdin)
c={g["kind"]:g for g in d["candidates"]}
assert c["survey"]["result"]=="pass" and sorted(c["survey"]["backers"])==["friction","volume"]
assert c["survey"]["role"]=="scope-checker"          # strength 3 beats 2 on a tie of one proposal each
assert c["db-upgrade"]["result"]=="pass" and [v["scout"] for v in c["db-upgrade"]["voted"]]==["volume"]
assert [v["scout"] for v in c["db-upgrade"]["against"]]==["handoff"]
assert c["chart-review"]["result"]=="watch" and c["chart-review"]["support"]==1
assert d["candidates"][0]["result"]=="pass" and d["candidates"][-1]["result"]=="watch"
'
  # the vote round asks only scouts that did not propose the idea (the kind id itself is in every pack)
  ! grep -q '^- idea `widgetdb-plan-reviewer`' "$CALLS.friction.vote" || false
  grep -q '^- idea `widgetdb-plan-reviewer`' "$CALLS.volume.vote"
  ! grep -q '^- idea `chart-pr-reviewer`' "$CALLS.volume.vote" || false
  ls "$AGENT_SCOUT_HR"/quorum-2037-11-23.json "$AGENT_SCOUT_HR"/quorum-2037-11-23.md
  grep -q "^- volume | claude:opus | scout-volume | 접근: a | 상태: 수습" "$AGENT_SCOUT_ROSTER"
  grep -q "| friction | scan | proposed 2 · passed 2 · judge 0.88" "$AGENT_SCOUT_ROSTER"
}

@test "quorum: the rule is config — pass 3 leaves nothing passed, vote off skips the vote round" {
  sed -i.bak 's/^- pass: 2/- pass: 3/; s/^- vote: on/- vote: off/' "$AGENT_SCOUT_CONFIG"
  run "$AS" quorum --json
  [ "$status" -eq 0 ]
  [ ! -e "$CALLS.volume.vote" ]
  echo "$output" | python3 -c '
import json,sys
d=json.load(sys.stdin)
assert all(g["result"]!="pass" for g in d["candidates"]), d["candidates"]
'
}

@test "quorum: a scout switched off is not run; a failing scout is reported and the others still count" {
  sed -i.bak 's/| handoff | codex | scout-handoff | default | c | decisions | on |/| handoff | codex | scout-handoff | default | c | decisions | off |/' "$AGENT_SCOUT_CONFIG"
  printf '#!/usr/bin/env bash\ncat >/dev/null\n[ "$SCOUT_NAME" = friction ] && exit 7\nexec %s\n' "$T/fake-scout.real" >"$T/wrap"
  mv "$AGENT_SCOUT_CMD" "$T/fake-scout.real"; mv "$T/wrap" "$AGENT_SCOUT_CMD"; chmod +x "$AGENT_SCOUT_CMD"
  run "$AS" quorum
  [ "$status" -eq 0 ]
  [[ "$output" == *"member friction"*"ERROR"* ]] || false
  [[ "$output" != *"member handoff"* ]]
}

@test "new/check/install: draft is not ready until TODOs are filled; install copies and adds a roster line" {
  "$AS" quorum >/dev/null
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
  "$AS" quorum >/dev/null
  "$AS" new doc-scope-checker --from survey --area A --layer L2 --home "$T/l2" >/dev/null
  grep -q "| ask_first | no |" "$AGENT_SCOUT_HR/agents/doc-scope-checker.md"
  "$AS" new widgetdb-plan-reviewer --from db-upgrade --area A --home "$T/proj/.claude/agents" >/dev/null
  grep -q "| ask_first | yes (WidgetDB) |" "$AGENT_SCOUT_HR/agents/widgetdb-plan-reviewer.md"
}

@test "install: a role in an ask-first area stays a draft until --user-approved" {
  "$AS" quorum >/dev/null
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

@test "judge: grades blind (no member names in its prompt); a judge that is a member is refused" {
  run "$AS" convene --json
  [ "$status" -eq 0 ]
  ! grep -q LEAK "$CALLS" || false
  echo "$output" | python3 -c '
import json,sys
d=json.load(sys.stdin); g={x["id"]:x for x in d["judge"]["grades"]}
f={(x["member"],x["kind"]):x["fit"] for x in d["judge"]["grades"]}
assert f=={("volume","survey"):2,("volume","chart-review"):0,("friction","survey"):1,("friction","db-upgrade"):2}, f
'
  sed -i.bak 's/^- judge: claude:fable/- judge: claude:sonnet/' "$AGENT_SCOUT_CONFIG"
  rm "$CALLS"
  run "$AS" convene --json
  [ "$status" -eq 0 ]
  ! grep -q "judge judge" "$CALLS" || false
  [[ "$output" == *"is also a member"* ]]
}

blind_items() {  # the numbered items a blind judge reads, one id and its text per entry
  python3 -c 'import re,sys; print("\n".join(re.findall(r"^- [PR]\d+: .*(?:\n  .*)*", open(sys.argv[1]).read(), re.M)))' "$1"
}

@test "judge, egrade: a blind judge reads items in a shuffled order that member order does not change" {
  "$AS" convene >/dev/null
  "$AS" new scope-helper --by-user --title "Checks survey scope" --kind survey --area A --layer L2 --home "$T/l2" >/dev/null
  fill "$AGENT_SCOUT_HR/agents/scope-helper.md"
  "$AS" evaluate scope-helper >/dev/null
  blind_items "$CALLS.judge.judge" >"$T/judge.1"; blind_items "$CALLS.judge.egrade" >"$T/egrade.1"
  [ "$(grep -c '^- P' "$T/judge.1")" -eq 4 ] && [ "$(grep -c '^- R' "$T/egrade.1")" -eq 3 ]
  # member order is volume, friction: the items do not follow it (volume's two proposals are not P1, P2)
  [[ "$(sed -n 1p "$T/judge.1")$(grep '^- P2' "$T/judge.1")" != *"Checks survey scope"*"Reviews chart PRs"* ]] || false
  # the same items in another member order: the same order, the same ids, and the grades still go to their authors
  awk '/^\| volume \|/{v=$0; next} {print} /^\| handoff \|/{print v}' "$AGENT_SCOUT_CONFIG" >"$T/cfg" && mv "$T/cfg" "$AGENT_SCOUT_CONFIG"
  [ "$(grep -n '^| volume |' "$AGENT_SCOUT_CONFIG" | cut -d: -f1)" -gt "$(grep -n '^| handoff |' "$AGENT_SCOUT_CONFIG" | cut -d: -f1)" ]
  run "$AS" convene --json
  [ "$status" -eq 0 ]
  echo "$output" | python3 -c '
import json,sys
f={(x["member"],x["kind"]):x["fit"] for x in json.load(sys.stdin)["judge"]["grades"]}
assert f=={("volume","survey"):2,("volume","chart-review"):0,("friction","survey"):1,("friction","db-upgrade"):2}, f
'
  run "$AS" evaluate scope-helper --json
  [ "$status" -eq 0 ]
  echo "$output" | python3 -c '
import json,sys
r={v["member"]:v["grounded"] for v in json.load(sys.stdin)["results"]["scope-helper"]["reviews"]}
assert r=={"friction":2,"handoff":0,"volume":2}, r
'
  blind_items "$CALLS.judge.judge" | diff "$T/judge.1" -
  blind_items "$CALLS.judge.egrade" | diff "$T/egrade.1" -
}

@test "review: computed from records, not the member; a member under the line is benched in the config" {
  "$AS" convene >/dev/null
  run "$AS" reject survey --why "not needed"
  [ "$status" -eq 0 ]
  grep -q "| committee | reject | kind survey | backers: volume,friction | not needed" "$AGENT_SCOUT_ROSTER"
  run "$AS" review --json
  [ "$status" -eq 0 ]
  echo "$output" | python3 -c '
import json,sys
r={x["member"]:x for x in json.load(sys.stdin)}
assert r["handoff"]["proposed"]==0 and r["handoff"]["verdict"]=="bench", r["handoff"]
assert r["volume"]["rejected"]==1 and r["volume"]["verdict"]=="bench"
assert r["friction"]["passed"]==2
'
  grep -q "^| handoff | codex | scout-handoff | default | c | decisions | off |" "$AGENT_SCOUT_CONFIG"
  grep -q "| handoff | review | bench |" "$AGENT_SCOUT_ROSTER"
  run "$AS" convene
  [[ "$output" != *"member handoff"* ]]
}

@test "review: hire backers carry over — a corrected use counts against the members who backed the role" {
  "$AS" convene >/dev/null
  "$AS" new rsc --from survey --area A --layer L2 --home "$T/l2" >/dev/null
  d="$AGENT_SCOUT_HR/agents/rsc.md"
  python3 - "$d" <<'EOF'
import re,sys
p=sys.argv[1]; s=open(p).read()
s=re.sub(r'"TODO[^"]*"', '"Checks scope."', s); s=re.sub(r"TODO: [^|\n]*", "filled", s)
s=s.replace("filled\n", "Read the request. " * 20 + "\n"); open(p,"w").write(s)
EOF
  "$AS" install rsc --user-approved >/dev/null
  grep -q "| rsc | hire | backers: volume,friction |" "$AGENT_SCOUT_ROSTER"
  "$AS" log rsc corrected --ref t9
  run "$AS" review --json --no-apply
  echo "$output" | python3 -c '
import json,sys
r={x["member"]:x for x in json.load(sys.stdin)}
assert r["friction"]["corrected"]==1 and r["friction"]["hired"]==1 and r["handoff"]["corrected"]==0
'
}

@test "due: a meeting is due when none happened or the last is older than the schedule" {
  run "$AS" due
  [ "$status" -eq 0 ]
  "$AS" convene >/dev/null
  run "$AS" due
  [ "$status" -eq 1 ]
  AGENT_SCOUT_TODAY=2037-12-07 run "$AS" due
  [ "$status" -eq 0 ]
}

@test "failed meeting: no member sat, so it is saved as failed-convene and neither due nor review counts it" {
  SCOUT_FAIL="volume friction handoff" run "$AS" convene
  [ "$status" -eq 1 ]
  [[ "$output" == *"not counted"* ]] || false
  [ -f "$AGENT_SCOUT_HR/failed-convene-2037-11-23.json" ] && [ ! -e "$AGENT_SCOUT_HR/quorum-2037-11-23.json" ]
  ! grep -q "상태: 수습" "$AGENT_SCOUT_ROSTER" || false                     # nobody sat: no probation starts
  grep -q "| volume | scan | proposed 0 · passed 0 · error | ref:failed-convene-2037-11-23" "$AGENT_SCOUT_ROSTER"
  SCOUT_FAIL="volume friction handoff" run "$AS" convene         # a second try the same day keeps the first record
  [ -f "$AGENT_SCOUT_HR/failed-convene2-2037-11-23.json" ]
  run "$AS" due
  [ "$status" -eq 0 ]
  # a record from before this fix: every member errored under the quorum- name
  mv "$AGENT_SCOUT_HR/failed-convene-2037-11-23.json" "$AGENT_SCOUT_HR/quorum-2037-11-22.json"
  run "$AS" due
  [ "$status" -eq 0 ]
  run "$AS" review --json --no-apply
  echo "$output" | python3 -c 'import json,sys; assert all(x["runs"]==0 and x["verdict"]=="wait" for x in json.load(sys.stdin))'
}

@test "partial meeting: a member whose pane failed did not sit; the others' run counts" {
  SCOUT_FAIL="handoff" "$AS" convene >/dev/null
  run "$AS" due
  [ "$status" -eq 1 ]
  ! grep -q "^- handoff |.*상태: 수습" "$AGENT_SCOUT_ROSTER" || false
  grep -q "^- volume |.*상태: 수습" "$AGENT_SCOUT_ROSTER"
  run "$AS" review --json --no-apply
  echo "$output" | python3 -c '
import json,sys
r={x["member"]:x for x in json.load(sys.stdin)}
assert r["handoff"]["runs"]==0 and r["handoff"]["verdict"]=="wait", r["handoff"]
assert r["volume"]["runs"]==1
'
}

@test "one control path: every member (claude or codex) runs on a sib pane; never headless" {
  unset AGENT_SCOUT_CMD CMUX_WORKSPACE_ID
  sed -i.bak '/| volume |/d; /| friction |/d' "$AGENT_SCOUT_CONFIG"
  sed -i.bak 's/^- judge: claude:fable/- judge: off/' "$AGENT_SCOUT_CONFIG"
  mkdir -p "$T/bin"; printf '#!/bin/sh\necho called >>"%s"\n' "$T/codex-called" >"$T/bin/codex"; chmod +x "$T/bin/codex"
  PATH="$T/bin:$PATH" run "$AS" convene
  [[ "$output" == *"run on cmux panes via sib"* ]] || false
  [ ! -e "$T/codex-called" ]
  ! grep -q '"codex", "exec"' "$AS" || false
  ! grep -q '"claude", "-p"' "$AS"
}

@test "layers: L1 is refused for company context; the draft must name a layer" {
  printf '\n## Layers\n- L1: %s\n- private: acme\n' "$T/l1" >>"$AGENT_SCOUT_CONFIG"
  "$AS" quorum >/dev/null
  "$AS" new pub --from survey --area A --layer L1 >/dev/null
  d="$AGENT_SCOUT_HR/agents/pub.md"
  grep -q "| home | $T/l1 |" "$d"
  python3 - "$d" <<'EOF'
import re,sys
p=sys.argv[1]; s=open(p).read()
s=re.sub(r'"TODO[^"]*"', '"Checks scope for acme."', s); s=re.sub(r"TODO: [^|\n]*", "filled", s)
s=s.replace("filled\n", "Read the request. " * 20 + "\n"); open(p,"w").write(s)
EOF
  run "$AS" install pub --user-approved
  [ "$status" -eq 3 ]
  [[ "$output" == *"L1 is public"* ]] || false
  [ ! -e "$T/l1/pub.md" ]
  sed -i.bak 's/for acme/for anyone/' "$d"
  run "$AS" install pub --user-approved
  [ "$status" -eq 0 ]
  [ -f "$T/l1/pub.md" ] && [ -f "$AGENT_SCOUT_AGENTS/pub.md" ]
}

@test "judge hold: a passed kind the judge rates unfit is held; making it needs the user's OK" {
  # awk, not sed: a "\n" in a sed replacement is a newline in GNU sed and a plain "n" in BSD sed
  awk '{print} /^- slices: 3$/{print "- hold_below: 1"}' "$AGENT_SCOUT_CONFIG" >"$AGENT_SCOUT_CONFIG.tmp" && mv "$AGENT_SCOUT_CONFIG.tmp" "$AGENT_SCOUT_CONFIG"
  grep -qx -- "- slices: 3" "$AGENT_SCOUT_CONFIG" && grep -qx -- "- hold_below: 1" "$AGENT_SCOUT_CONFIG"
  sed -i.bak 's/"Checks survey scope": \[2, 2\]/"Checks survey scope": [2, 0]/; s/"Scope check": \[2, 1\]/"Scope check": [2, 0]/' "$AGENT_SCOUT_CMD"
  grep -q '"Scope check": \[2, 0\]' "$AGENT_SCOUT_CMD"
  run "$AS" convene --json
  echo "$output" | python3 -c '
import json,sys
c={g["kind"]:g for g in json.load(sys.stdin)["candidates"]}
assert c["survey"]["result"]=="hold" and c["survey"]["judge_fit"]==0, c["survey"]
assert c["db-upgrade"]["result"]=="pass"
'
  run "$AS" new rsc --from survey --area A
  [ "$status" -eq 3 ]
  run "$AS" new rsc --from survey --area A --user-approved
  [ "$status" -eq 0 ]
  grep -q "| committee | lifted | kind survey was \`hold\` | by:user" "$AGENT_SCOUT_ROSTER"
}

@test "evaluate: a made draft needs the committee; every member reviews it, the judge drops ungrounded reviews" {
  run "$AS" new scope-helper --by-user --title "Checks survey scope" --kind survey --area A --layer L2 --home "$T/l2"
  [ "$status" -eq 0 ]
  d="$AGENT_SCOUT_HR/agents/scope-helper.md"
  grep -q "| evidence | made by:user 2037-11-23 kind \`survey\`" "$d"
  fill "$d"
  run "$AS" install scope-helper
  [ "$status" -eq 3 ]
  [[ "$output" == *"agent-scout evaluate scope-helper"* ]] || false
  run "$AS" evaluate scope-helper --json
  [ "$status" -eq 0 ]
  ! grep -q LEAK "$CALLS" || false
  grep -q "Checks scope." "$CALLS.handoff.evaluate"            # every member reads the draft
  grep -q "사내 말고" "$CALLS.friction.evaluate"                 # its own pack, narrowed to the draft's kind
  ! grep -q "오래 걸려" "$CALLS.friction.evaluate" || false
  echo "$output" | python3 -c '
import json,sys
d=json.load(sys.stdin); x=d["results"]["scope-helper"]
assert d["kinds"]==["survey"] and list(d["results"])==["scope-helper"], d["results"].keys()
assert x["result"]=="approve" and x["counts"]=={"hire":2,"revise":0,"reject":0} and x["counted"]==2, x
r={v["member"]:v for v in x["reviews"]}
assert r["handoff"]["verdict"]=="reject" and r["handoff"]["counted"] is False and r["handoff"]["grounded"]==0
'
  ls "$AGENT_SCOUT_HR"/eval-2037-11-23-1.md
  grep -q "| scope-helper | evaluate | approve · hire 2 · revise 0 · reject 0 of 2 counted | ref:eval-2037-11-23-1" "$AGENT_SCOUT_ROSTER"
  run "$AS" report scope-helper
  [[ "$output" == *"위원회 평가 eval-2037-11-23-1: **approve**"* && "$output" == *"- handoff: reject"*"세지 않음"* ]] || false
  run "$AS" install scope-helper --user-approved
  [ "$status" -eq 0 ]
  grep -q "| scope-helper | hire | backers: volume,friction | eval-2037-11-23-1 approve |" "$AGENT_SCOUT_ROSTER"
  run "$AS" review --json --no-apply
  echo "$output" | python3 -c '
import json,sys
r={x["member"]:x for x in json.load(sys.stdin)}
assert r["handoff"]["eval_runs"]==1 and r["handoff"]["judge"]==0.0 and r["handoff"]["verdict"]=="bench", r["handoff"]
assert r["volume"]["judge"]==1.0 and r["volume"]["verdict"]=="keep", r["volume"]   # no propose runs: no pass-rate test
'
}

@test "evaluate: a verdict short of approve blocks install until the user overrules it" {
  "$AS" new scope-helper --by-user --title "Checks survey scope" --kind survey --area A --layer L2 --home "$T/l2" >/dev/null
  fill "$AGENT_SCOUT_HR/agents/scope-helper.md"
  EVAL_FRICTION=revise run "$AS" evaluate scope-helper
  [ "$status" -eq 0 ]
  [[ "$output" == *"[revise ] scope-helper"* ]] || false
  run "$AS" install scope-helper
  [ "$status" -eq 3 ]
  [[ "$output" == *"verdict on scope-helper is \`revise\`"* ]] || false
  EVAL_FRICTION=hire run "$AS" evaluate scope-helper
  [ -f "$AGENT_SCOUT_HR/eval-2037-11-23-2.json" ]
  run "$AS" install scope-helper --user-approved
  [ "$status" -eq 0 ]
  run "$AS" evaluate
  [ "$status" -eq 2 ]
  run "$AS" new x --by-user
  [ "$status" -eq 2 ]
}

@test "rounds: an evaluate-only member sits out convene; bench still rewrites the status column" {
  awk '{print} /^\| handoff \| codex \| scout-handoff \| default \| c \| decisions \| on \|$/{print "| craft | claude | scout-craft | haiku | d | briefs | on | evaluate |"}' \
    "$AGENT_SCOUT_CONFIG" >"$AGENT_SCOUT_CONFIG.tmp" && mv "$AGENT_SCOUT_CONFIG.tmp" "$AGENT_SCOUT_CONFIG"
  grep -qx "| craft | claude | scout-craft | haiku | d | briefs | on | evaluate |" "$AGENT_SCOUT_CONFIG"
  "$AS" convene >/dev/null
  ! grep -q "^craft " "$CALLS" || false
  "$AS" new scope-helper --by-user --title "Checks survey scope" --kind survey --area A --layer L2 --home "$T/l2" >/dev/null
  "$AS" evaluate scope-helper >/dev/null
  grep -q "^craft evaluate" "$CALLS"
  grep -q "may open with Read\|MAY open with Read" "$CALLS.craft.evaluate"
  "$AS" review >/dev/null                                      # craft's only review was ungrounded: benched
  grep -q "^| craft | claude | scout-craft | haiku | d | briefs | off | evaluate |$" "$AGENT_SCOUT_CONFIG"
}

@test "evaluate: when every member fails, nothing is recorded as a verdict" {
  "$AS" new scope-helper --by-user --title "Checks survey scope" --kind survey --area A --layer L2 --home "$T/l2" >/dev/null
  printf '#!/bin/sh\nexit 1\n' >"$AGENT_SCOUT_CMD"
  run "$AS" evaluate scope-helper
  [ "$status" -eq 1 ]
  [[ "$output" == *"no evaluation recorded"* ]] || false
  ! ls "$AGENT_SCOUT_HR"/eval-*.json 2>/dev/null || false
  ! grep -q "| scope-helper | evaluate |" "$AGENT_SCOUT_ROSTER" 2>/dev/null
}

fill() {  # fill a draft's TODOs the way a session would
  python3 - "$1" "${2:-Checks scope.}" <<'EOF'
import re,sys
p=sys.argv[1]; s=open(p).read()
s=re.sub(r'"TODO[^"]*"', '"' + sys.argv[2] + '"', s); s=re.sub(r"TODO: [^|\n]*", "filled", s)
s=s.replace("filled\n", "Read the request. " * 20 + "\n"); open(p,"w").write(s)
EOF
}

@test "quorum: proposals are grouped by idea — another role in the same kind keeps its own backers" {
  sed -i.bak 's/cand db-upgrade widgetdb-plan-reviewer/cand survey root-cause-first/' "$AGENT_SCOUT_CMD"
  run "$AS" quorum --json
  [ "$status" -eq 0 ]
  echo "$output" | python3 -c '
import json,sys
d=json.load(sys.stdin)
c={g["idea"]:g for g in d["candidates"]}
assert c["scope-checker"]["backers"]==["volume","friction"], c.keys()    # scope-checker / doc-scope-checker: one idea
assert c["root-cause-first"]["backers"]==["friction"]                   # same kind, other idea: not merged
assert all(p["role"]=="root-cause-first" for p in c["root-cause-first"]["proposals"])
assert all(p["role"]!="root-cause-first" for p in c["scope-checker"]["proposals"])
'
  run "$AS" show survey                 # a kind with two ideas is ambiguous
  [ "$status" -eq 2 ]
  [[ "$output" == *"2 ideas"* ]] || false
  run "$AS" show root-cause-first
  [ "$status" -eq 0 ]
}

@test "install: the roster line carries the full contract — extension, 14-day verdicts, re-evaluation model" {
  "$AS" new rsc --by-user --title "Checks scope" --kind survey --area A --layer L2 --home "$T/l2" --reeval opus >/dev/null
  d="$AGENT_SCOUT_HR/agents/rsc.md"
  grep -q "Re-evaluation model: opus (5.6)" "$d"
  fill "$d"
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
  run "$AS" install widgetdb-claim-checker --user-approved
  [ "$status" -eq 3 ]
  [[ "$output" == *"L1 is public"* ]] || false
  [ ! -e "$T/l1/widgetdb-claim-checker.md" ] && [ ! -e "$AGENT_SCOUT_AGENTS/widgetdb-claim-checker.md" ]
}

@test "roster corrections: a void line drops a hire backer from review and a use line from measure" {
  printf '## Roles\n\n## Log\n- 11-23 | rsc | hire | backers: volume,friction | x | user-approved\n- 11-23 | rsc | use | ref:bad | corrected\n' >"$AGENT_SCOUT_ROSTER"
  run "$AS" review --json --no-apply
  echo "$output" | python3 -c '
import json,sys
r={x["member"]:x for x in json.load(sys.stdin)}
assert r["volume"]["hired"]==1 and r["volume"]["corrected"]==1, r["volume"]'
  printf -- '- 11-23 | rsc | void | hire backer:volume | grouped by kind | by:desk\n- 11-23 | rsc | void | use ref:bad | not called | by:desk\n' >>"$AGENT_SCOUT_ROSTER"
  run "$AS" review --json --no-apply
  echo "$output" | python3 -c '
import json,sys
r={x["member"]:x for x in json.load(sys.stdin)}
assert r["volume"]["hired"]==0 and r["friction"]["hired"]==1 and r["friction"]["corrected"]==0, r'
}

calls_fixture() {  # a session that calls rsc three times, one trial call in a committee folder, one session that does not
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

@test "measure <member>: meeting calls are counted from the member's pane folders; Claude and Codex apart" {
  printf '\n## Panes\n- root: %s/work\n' "$T" >>"$AGENT_SCOUT_CONFIG"
  mkdir -p "$T/work/2037-11-24-volume-propose-1" "$T/work/2037-11-24-friction-propose-1" "$T/claude/w1"
  for who in volume friction; do
    printf '{"type":"user","timestamp":"2037-11-24T01:00:00Z","cwd":"%s/work/2037-11-24-%s-propose-1","message":{"content":"task.md"}}\n{"type":"assistant","timestamp":"2037-11-24T01:00:05Z","requestId":"r-%s","message":{"id":"m","usage":{"input_tokens":5,"cache_creation_input_tokens":5,"cache_read_input_tokens":50,"output_tokens":7},"content":[]}}\n' "$T" "$who" "$who" >"$T/claude/w1/$who.jsonl"
  done
  run "$AS" measure volume --json
  [ "$status" -eq 0 ]
  echo "$output" | python3 -c '
import json,sys
d=json.load(sys.stdin)["tokens"]
assert d["claude"]["n"]==1 and d["codex"]["n"]==0, d   # the friction folder is not volume'"'"'s
'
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
  sed -i.bak 's/^| handoff | codex | scout-handoff | default |/| handoff | codex | scout-handoff | astra |/; s/^- judge: claude:fable/- judge: off/; s/^- vote: on/- vote: off/' "$AGENT_SCOUT_CONFIG"
  mv "$AGENT_SCOUT_CMD" "$T/fake-scout.real"; panes_stub
  for a in volume friction handoff; do printf -- "---\nname: scout-%s\n---\nbody\n" $a >"$T/agents/scout-$a.md"; done
  printf '\n## Panes\n- root: %s/work\n' "$T" >>"$AGENT_SCOUT_CONFIG"
  PATH="$T/bin:$PATH" AGENT_SCOUT_TIMEOUT=30 run "$AS" convene
  [ "$status" -eq 0 ]
  grep -q "spawn scout-handoff-propose-.* --codex --model gpt-6.10-astra" "$T/sib-args"
  grep -q "spawn scout-friction-propose-.* --model sonnet" "$T/sib-args"
}

@test "models: a member whose model is inherited (inherit, auto) spawns with no --model, Claude or Codex" {
  codex_models
  sed -i.bak 's/^| volume | claude | scout-volume | opus |/| volume | claude | scout-volume | inherit |/; s/^| handoff | codex | scout-handoff | default |/| handoff | codex | scout-handoff | auto |/; s/^- judge: claude:fable/- judge: off/; s/^- vote: on/- vote: off/' "$AGENT_SCOUT_CONFIG"
  mv "$AGENT_SCOUT_CMD" "$T/fake-scout.real"; panes_stub
  for a in volume friction handoff; do printf -- "---\nname: scout-%s\n---\nbody\n" $a >"$T/agents/scout-$a.md"; done
  printf '\n## Panes\n- root: %s/work\n' "$T" >>"$AGENT_SCOUT_CONFIG"
  PATH="$T/bin:$PATH" AGENT_SCOUT_TIMEOUT=30 run "$AS" convene
  echo "$output"
  [ "$status" -eq 0 ]
  grep -q "^spawn scout-volume-propose-" "$T/sib-args" && grep -q "^spawn scout-handoff-propose-.* --codex" "$T/sib-args"
  ! grep -E "^spawn scout-(volume|handoff)-.*--model" "$T/sib-args" || false
  grep -q "spawn scout-friction-propose-.* --model sonnet" "$T/sib-args"
}

@test "models: a judge on the same model as a member is refused, family name or slug" {
  codex_models
  sed -i.bak 's/^- judge: claude:fable/- judge: codex:gpt-6.10-astra/; s/^| handoff | codex | scout-handoff | default |/| handoff | codex | scout-handoff | astra |/' "$AGENT_SCOUT_CONFIG"
  run "$AS" convene --json
  [ "$status" -eq 0 ]
  [[ "$output" == *"is also a member"* ]]
}

@test "panes: a failed spawn is tried once, says so, and its workspace is closed" {
  sed -i.bak 's/^- judge: claude:fable/- judge: off/; s/^- vote: on/- vote: off/' "$AGENT_SCOUT_CONFIG"
  mv "$AGENT_SCOUT_CMD" "$T/fake-scout.real"; panes_stub
  for a in volume friction handoff; do printf -- "---\nname: scout-%s\n---\nbody\n" $a >"$T/agents/scout-$a.md"; done
  printf '\n## Panes\n- root: %s/work\n' "$T" >>"$AGENT_SCOUT_CONFIG"
  FAIL_FIRST=1 PATH="$T/bin:$PATH" AGENT_SCOUT_TIMEOUT=30 run "$AS" convene
  echo "$output"
  [[ "$output" == *"sib spawn failed"* ]] || false
  for f in "$T"/tries.*; do [ "$(cat "$f")" -eq 1 ]; done       # no retry: sib already says why it failed
  [ "$(cat "$WS")" = "$(printf '  workspace:1  caller\n* workspace:2  other  [selected]')" ]
}

@test "panes: a finished run closes every workspace it created" {
  sed -i.bak 's/^- judge: claude:fable/- judge: off/; s/^- vote: on/- vote: off/' "$AGENT_SCOUT_CONFIG"
  mv "$AGENT_SCOUT_CMD" "$T/fake-scout.real"; panes_stub
  for a in volume friction handoff; do printf -- "---\nname: scout-%s\n---\nbody\n" $a >"$T/agents/scout-$a.md"; done
  printf '\n## Panes\n- root: %s/work\n' "$T" >>"$AGENT_SCOUT_CONFIG"
  PATH="$T/bin:$PATH" AGENT_SCOUT_TIMEOUT=30 run "$AS" convene
  [ "$status" -eq 0 ]
  [[ "$output" == *"member volume"*"proposed 2"* ]] || false           # members answered on sib panes
  [ "$(wc -l <"$T/made")" -eq 1 ]                              # the committee's one workspace
  [ "$(cat "$WS")" = "$(printf '  workspace:1  caller\n* workspace:2  other  [selected]')" ]
}

@test "panes: a pane root sib does not pre-trust stops the meeting before any pane opens" {
  sed -i.bak 's/^- judge: claude:fable/- judge: off/; s/^- vote: on/- vote: off/' "$AGENT_SCOUT_CONFIG"
  mv "$AGENT_SCOUT_CMD" "$T/fake-scout.real"; panes_stub
  printf '\n## Panes\n- root: %s/work\n' "$T" >>"$AGENT_SCOUT_CONFIG"
  UNTRUSTED=1 PATH="$T/bin:$PATH" run "$AS" convene
  [ "$status" -eq 6 ]
  [[ "$output" == *"not pre-trusted"*"trusted-dirs"* ]] || false
  grep -q "^trusted $T/work/2037-11-23-member-round-0" "$T/sib-args"   # asked about a member folder's shape
  ! grep -q "^spawn" "$T/sib-args" || false
  [ -z "$(ls "$AGENT_SCOUT_HR" 2>/dev/null | grep -E 'quorum|failed')" ]   # no meeting record: none was held
  UNTRUSTED=1 PATH="$T/bin:$PATH" run "$AS" evaluate x
  [ "$status" -eq 6 ]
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

@test "trial: no answer before the timeout leaves the pane open for the desk (exit 1)" {
  panes_stub
  printf -- '---\nname: survey-helper\n---\nbody\n' >"$T/agents/survey-helper.md"
  printf '\n## Panes\n- root: %s/work\n' "$T" >>"$AGENT_SCOUT_CONFIG"
  TRIAL_SILENT=1 PATH="$T/bin:$PATH" AGENT_SCOUT_TIMEOUT=0.2 run "$AS" trial survey-helper --task t
  [ "$status" -eq 1 ]
  [[ "$output" == *"left open for the desk"* ]] || false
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

@test "board: the live meeting (members, panes, answers, judge), the latest results and the drafts waiting; read only" {
  printf '\n## Panes\n- root: %s/work\n' "$T" >>"$AGENT_SCOUT_CONFIG"
  mkdir -p "$T/bin" "$T/work/2037-11-23-friction-evaluate-4242" "$T/hr/run/2037-11-23-volume-evaluate-4242" "$T/hr/agents"
  echo task >"$T/hr/run/2037-11-23-volume-evaluate-4242/task.md"
  echo '{"reviews":[{"role":"survey-helper","verdict":"hire"}]}' >"$T/hr/run/2037-11-23-volume-evaluate-4242/answer.json"
  echo task >"$T/work/2037-11-23-friction-evaluate-4242/task.md"   # still working: no answer yet
  echo "4242 Mon Nov 23 10:00:00 2037     python3 /x/bin/agent-scout evaluate survey-helper --days 21" >"$T/ps"
  echo "9999 Mon Nov 23 10:00:00 2037     zsh -c echo agent-scout evaluate not-a-meeting" >>"$T/ps"
  printf '#!/bin/sh\necho "SLUG AGENT SURFACE WORKTREE"\necho "scout-friction-evaluate-4242 claude surface:1 /w (up)"\n' >"$T/bin/sib"
  chmod +x "$T/bin/sib"
  echo '{"date":"2037-11-22","scouts":[{"name":"volume"}],"candidates":[{"n":1,"result":"pass","role":"survey-helper","support":2,"backers":["volume","friction"]},{"n":2,"result":"drop","role":"gone","support":0,"backers":[]}]}' >"$T/hr/quorum-2037-11-22.json"
  echo '{"id":"eval-2037-11-22-1","results":{"survey-helper":{"result":"approve","counts":{"hire":2,"revise":0,"reject":0},"counted":2}}}' >"$T/hr/eval-2037-11-22-1.json"
  printf -- '---\nname: survey-helper\n---\n' >"$T/hr/agents/survey-helper.md"
  before=$(cd "$T" && find . -type f | sort | xargs cksum)
  PATH="$T/bin:$PATH" AGENT_SCOUT_PS="$T/ps" run "$AS" board
  [ "$status" -eq 0 ]
  [[ "$output" == *"진행 중: 평가 회의"* ]] || false
  [[ "$output" == *"심사 대상: survey-helper"* ]] || false
  [[ "$output" != *"not-a-meeting"* ]] || false                          # a shell line that mentions agent-scout is no meeting
  [[ "$output" == *"위원 1/3 답함"* ]] || false
  echo "$output" | grep -E '^  volume .*답함 .*창 닫힘 .*survey-helper hire'
  echo "$output" | grep -E '^  friction .*작업 중 .*창 열림'
  echo "$output" | grep -E '^  handoff .*대기'
  echo "$output" | grep -E '^  심판 .*위원 답을 기다리는 중'
  [[ "$output" == *"[통과] survey-helper"* && "$output" != *"gone"* ]] || false
  [[ "$output" == *"[승인] survey-helper · hire 2"* ]] || false
  [[ "$output" == *"survey-helper: 승인됨"*"--user-approved"* ]] || false
  [ "$before" = "$(cd "$T" && find . -type f | sort | xargs cksum)" ]   # read only: nothing written
  touch "$T/empty"
  AGENT_SCOUT_PS="$T/empty" run "$AS" board
  [[ "$output" == *"진행 중인 회의 없음"* ]]
}

@test "board: a meeting run by Homebrew's framework Python (argv[0] .../MacOS/Python) is still live" {
  mkdir -p "$T/bin"
  py=/opt/homebrew/Cellar/python@3.13/3.13.1/Frameworks/Python.framework/Versions/3.13/Resources/Python.app/Contents/MacOS/Python
  echo "4242 Mon Nov 23 10:00:00 2026     $py /x/bin/agent-scout evaluate research-helper --days 21" >"$T/ps"
  printf '#!/bin/sh\necho "SLUG AGENT SURFACE WORKTREE"\n' >"$T/bin/sib"
  chmod +x "$T/bin/sib"
  PATH="$T/bin:$PATH" AGENT_SCOUT_PS="$T/ps" run "$AS" board
  [ "$status" -eq 0 ]
  echo "$output" | grep -q "진행 중: 평가 회의"        # grep, not [[ ]]: bash 3.2 ignores a failed [[ ]] mid-test
  echo "$output" | grep -q "심사 대상: research-helper"
  ! echo "$output" | grep -q "진행 중인 회의 없음"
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

@test "measure judge: lifted holds are its only record, and the missing accuracy measure is stated" {
  mkdir -p "$AGENT_SCOUT_HR"
  echo '{"candidates":[{"result":"hold"},{"result":"pass"}]}' >"$AGENT_SCOUT_HR/quorum-2037-11-20.json"
  printf '## Log\n- 11-20 | committee | lifted | kind a was `hold` | by:user | ref:q\n- 11-21 | committee | lifted | kind b was `hold` | by:user | ref:q\n' >"$AGENT_SCOUT_ROSTER"
  run "$AS" measure judge
  [ "$status" -eq 0 ]
  [[ "$output" == *"채점 정확도 지표 없음"* ]] || false
  [[ "$output" == *"| judge | verdict | 창 11-10..11-23 · claude:fable · hold 1 · lifted 2 · 채점 정확도 지표 없음 | 교체 검토 (lifted 2 ≥ 2) | by:user"* ]]
}

@test "members: evaluate --replacing keeps a member off its own seat; a reject the user overrode counts as reversed" {
  run "$AS" new scope-helper --by-user --title "Checks survey scope" --kind survey --area A --layer L2 --home "$T/l2"
  fill "$AGENT_SCOUT_HR/agents/scope-helper.md"
  run "$AS" evaluate scope-helper --replacing handoff --json
  [ "$status" -eq 0 ]
  [ ! -e "$CALLS.handoff.evaluate" ]
  echo "$output" | python3 -c 'import json,sys; d=json.load(sys.stdin); assert {r["member"] for r in d["results"]["scope-helper"]["reviews"]}=={"volume","friction"}'
  run "$AS" evaluate scope-helper
  run "$AS" install scope-helper --user-approved
  [ "$status" -eq 0 ]
  grep -q "^- scope-helper | agent | .*| 지표: agent-scout measure scope-helper | 교체선: 5.3·5.5 표 | 판정자: user" "$AGENT_SCOUT_ROSTER"
  run "$AS" measure handoff --json
  [ "$status" -eq 0 ]
  echo "$output" | python3 -c 'import json,sys; d=json.load(sys.stdin); assert d["overruled"]==1 and d["reversed"]>=1, d'
  run "$AS" measure handoff
  [[ "$output" == *"거절했는데 사용자가 들인 역할 1"* && "$output" == *"evaluate --replacing handoff"* ]]
}

forms_config() {  # the config names a builder for tool candidates
  printf '\n## Forms\n- tool: /make-lint   # builds lint/check candidates\n- skill:\n' >>"$AGENT_SCOUT_CONFIG"
}

@test "forms: each candidate leaves the meeting with one form — the majority, a tie goes to the lighter form" {
  forms_config
  # survey: volume says tool, friction says agent (tie → tool); db-upgrade: friction alone says agent
  sed -i.bak "s/cand survey doc-scope-checker 'Checks survey scope' 2)/cand survey doc-scope-checker 'Checks survey scope' 2 tool)/" "$AGENT_SCOUT_CMD"
  run "$AS" quorum --json
  [ "$status" -eq 0 ]
  echo "$output" | python3 -c '
import json,sys
d=json.load(sys.stdin)
c={g["kind"]:g for g in d["candidates"]}
assert c["survey"]["form"]=="tool" and c["survey"]["forms"]==["agent","tool"], c["survey"]
assert c["db-upgrade"]["form"]=="agent"
assert c["survey"]["result"]=="pass"          # the form does not touch the quorum
'
  md="$AGENT_SCOUT_HR/quorum-2037-11-23.md"
  grep -q "| 형태 | 넘김 |" "$md"
  grep -q "| scope-checker | tool | /make-lint |" "$md"
  grep -q "| widgetdb-plan-reviewer | agent | agent-scout new |" "$md"
  run "$AS" candidates
  [[ "$output" == *"form tool → /make-lint (proposed agent/tool)"* ]]
}

@test "forms: a tool candidate goes to its builder with handoff; new refuses it unless the user wants an agent" {
  forms_config
  sed -i.bak "s/cand survey doc-scope-checker 'Checks survey scope' 2)/cand survey doc-scope-checker 'Checks survey scope' 2 tool)/; s/cand survey scope-checker 'Scope check' 3)/cand survey scope-checker 'Scope check' 3 tool)/" "$AGENT_SCOUT_CMD"
  "$AS" quorum >/dev/null
  run "$AS" new scope-checker --from survey --area A --layer L2 --home "$T/l2"
  [ "$status" -eq 3 ]
  [[ "$output" == *"as a \`tool\`, not an agent"*"agent-scout handoff 1"* ]] || false
  [ ! -e "$AGENT_SCOUT_HR/agents/scope-checker.md" ]
  run "$AS" handoff widgetdb-plan-reviewer            # an agent candidate is not handed off
  [ "$status" -eq 3 ]
  [[ "$output" == *"agent-scout new widgetdb-plan-reviewer"* ]] || false
  run "$AS" handoff survey --target /home/u/survey
  [ "$status" -eq 0 ]
  [[ "$output" == *"next: a session runs \`/make-lint $AGENT_SCOUT_HR/handoff/scope-checker.md\`"* ]] || false
  j="$AGENT_SCOUT_HR/handoff/scope-checker.md"
  grep -q "^# 넘김: scope-checker → /make-lint" "$j"
  grep -q "^| candidate | $AGENT_SCOUT_HR/quorum-2037-11-23.json #1 — " "$j"
  grep -q "^| target | /home/u/survey |" "$j"
  grep -q "^| home | the builder default |" "$j"
  grep -q "^- e1" "$j"
  grep -q "^- 11-23 | scope-checker | handoff | tool → /make-lint | ref:quorum-2037-11-23 #1" "$AGENT_SCOUT_ROSTER"
  # the user still wants an agent: the draft is made and the form change is on the record
  run "$AS" new scope-checker --from survey --area A --layer L2 --home "$T/l2" --form agent
  [ "$status" -eq 0 ]
  grep -q "| scope-checker | reform | tool → agent | .* | by:user | ref:quorum-2037-11-23 #1" "$AGENT_SCOUT_ROSTER"
}

@test "forms: with no builder for the form, handoff still writes the job and says so" {
  sed -i.bak "s/cand survey doc-scope-checker 'Checks survey scope' 2)/cand survey doc-scope-checker 'Checks survey scope' 2 skill)/; s/cand survey scope-checker 'Scope check' 3)/cand survey scope-checker 'Scope check' 3 skill)/" "$AGENT_SCOUT_CMD"
  "$AS" quorum >/dev/null
  run "$AS" handoff survey
  [ "$status" -eq 0 ]
  [[ "$output" == *"names no builder for \`skill\`"* ]] || false
  grep -q "| scope-checker | handoff | skill → none |" "$AGENT_SCOUT_ROSTER"
}

@test "reform: a draft that became a skill is marked on its card and the roster; install and the board skip it" {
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
  run "$AS" board
  [[ "$output" != *"tool-maker"* ]]
}


@test "install: a home copy that differs from the draft is never overwritten, --force or not" {
  "$AS" quorum >/dev/null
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
  "$AS" quorum >/dev/null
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
