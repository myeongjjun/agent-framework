#!/usr/bin/env bats
# Sessions panel: TODO and Running are separate states. A TODO session that is working
# stays in the TODO group with its number and carries a "작업 중" marker.

TPL="$BATS_TEST_DIRNAME/../cmux/sidebars/sessions.js"
HARNESS="$BATS_TEST_DIRNAME/helpers/sessions-panel.js"
PLAN='{"at":1000,"items":[{"panel":"P1","do":"first task","done":false}]}'

ws() {  # $1 status of P1, $2 status of P2
  echo "[{\"id\":\"W\",\"title\":\"w\",\"tabs\":[{\"id\":\"P1\",\"title\":\"one\"},{\"id\":\"P2\",\"title\":\"two\"}],\"agents\":[{\"panelId\":\"P1\",\"status\":\"$1\",\"kind\":\"claude\",\"lastActivityAt\":1000},{\"panelId\":\"P2\",\"status\":\"$2\",\"kind\":\"claude\",\"lastActivityAt\":1000}]}]"
}

entries() { node "$HARNESS" "$TPL" "$PLAN" "$(ws "$1" "$2")" 1100; }

@test "working TODO session stays in TODO with its number and a working marker" {
  run entries working working
  [ "$status" -eq 0 ]
  row=$(echo "$output" | grep '"title":"one"')
  [[ "$row" == *'"group":-1'* ]] || false
  [[ "$row" == *'"num":"①"'* ]] || false
  [[ "$row" == *'"todo":"first task"'* ]] || false
  [[ "$row" == *'"busy":true'* ]] || false
  # the non-TODO working session is still under Running, without the TODO marker
  two=$(echo "$output" | grep '"title":"two"')
  [[ "$two" == *'"group":1'* ]] || false
  [[ "$two" == *'"busy":false'* ]]
}

@test "idle TODO session has no working marker" {
  run entries idle idle
  [ "$status" -eq 0 ]
  row=$(echo "$output" | grep '"title":"one"')
  [[ "$row" == *'"group":-1'* ]] || false
  [[ "$row" == *'"busy":false'* ]]
}

@test "row renders the working label and the header counts busy TODO rows as running" {
  grep -q 'e().busy ? "작업 중"' "$TPL"
  grep -q 'x.group === 1 || x.busy' "$TPL"
}

@test "header counts a collab member once, though it also shows in the Collab group" {
  teams='[{"name":"pair","last":null,"members":[{"panel":"P1","agent":"claude"},{"panel":"P2","agent":"codex"}]}]'
  run node "$HARNESS" "$TPL" '{"at":0,"items":[]}' "$(ws idle working)" 1100 "$teams"
  [ "$status" -eq 0 ]
  # both sessions appear twice (own group + Collab) ...
  [ "$(echo "$output" | grep -c '"kind":"agent"')" -eq 4 ]
  # ... but the header counts two sessions
  [ "$(echo "$output" | grep '^HEADER')" = "HEADER 1 running · 2" ]
}

# Desk workspace (☀) holding the paired Claude desk (ORCH) and its Codex standby (STANDBY),
# plus a task workspace whose Claude session (CT) has a Codex standby (XT).
# $1/$2 status/activity of ORCH, $3/$4 of STANDBY.
desk_ws() {
  echo "[{\"id\":\"D\",\"title\":\"☀ Desk\",\"tabs\":[{\"id\":\"ORCH\",\"title\":\"orch\"},{\"id\":\"STANDBY\",\"title\":\"standby\"}],\"agents\":[{\"panelId\":\"ORCH\",\"status\":\"$1\",\"kind\":\"claude\",\"lastActivityAt\":$2},{\"panelId\":\"STANDBY\",\"status\":\"$3\",\"kind\":\"codex\",\"lastActivityAt\":$4}]},{\"id\":\"WT\",\"title\":\"task\",\"tabs\":[{\"id\":\"CT\",\"title\":\"task\"},{\"id\":\"XT\",\"title\":\"handoff-t\"}],\"agents\":[{\"panelId\":\"CT\",\"status\":\"idle\",\"kind\":\"claude\",\"lastActivityAt\":900},{\"panelId\":\"XT\",\"status\":\"working\",\"kind\":\"codex\",\"lastActivityAt\":990}]}]"
}
PAIRS='{"orch":{"key":"desk","side":"claude","owner":true},"standby":{"key":"desk","side":"codex","owner":false},"ct":{"key":"t","side":"claude","owner":true},"xt":{"key":"t","side":"codex","owner":false}}'
row_of() { echo "$output" | grep "\"panel\":\"$1\"" | grep '"kind":"agent"'; }

@test "without pair data the most recent ☀ session takes the desk row" {
  run node "$HARNESS" "$TPL" '{"at":0,"items":[]}' "$(desk_ws idle 900 working 990)" 1000
  [ "$status" -eq 0 ]
  [[ "$(row_of STANDBY)" == *'"group":-2'* ]] || false
  [[ "$(row_of ORCH)" == *'"group":2'* ]] || false
}

@test "the desk pair owner stays on top even when its standby was active more recently" {
  run node "$HARNESS" "$TPL" '{"at":0,"items":[]}' "$(desk_ws idle 900 working 990)" 1000 '[]' "$PAIRS"
  [ "$status" -eq 0 ]
  [[ "$(row_of ORCH)" == *'"group":-2'* ]] || false
  [[ "$(row_of ORCH)" == *'"title":"☀ Desk"'* ]] || false
  [ "$(echo "$output" | grep -c '"group":-2')" -eq 1 ]
}

@test "standby panes leave Running and TODO for the handoff standby group" {
  plan='{"at":1000,"items":[{"panel":"XT","do":"stale task","done":false}]}'
  run node "$HARNESS" "$TPL" "$plan" "$(desk_ws working 990 working 995)" 1000 '[]' "$PAIRS"
  [ "$status" -eq 0 ]
  for p in STANDBY XT; do
    [[ "$(row_of $p)" == *'"group":1.7'* ]] || false
    [[ "$(row_of $p)" == *'"num":""'* ]] || false
  done
  [[ "$(row_of XT)" == *'"todo":"⇄ 인계 t 대기 (codex)"'* ]] || false
  echo "$output" | grep -q '"label":"인계 대기","count":2'
  # the owner keeps its normal place
  [[ "$(row_of CT)" == *'"group":2'* ]] || false
  # working standby panes are not counted as running
  [ "$(echo "$output" | grep '^HEADER')" = "HEADER 4" ]
}

@test "during a transfer neither desk pane is pinned or running" {
  pairs='{"orch":{"key":"desk","side":"claude","owner":false},"standby":{"key":"desk","side":"codex","owner":false}}'
  run node "$HARNESS" "$TPL" '{"at":0,"items":[]}' "$(desk_ws working 990 idle 900)" 1000 '[]' "$pairs"
  [ "$status" -eq 0 ]
  [ "$(echo "$output" | grep -c '"group":-2')" -eq 0 ]
  [[ "$(row_of ORCH)" == *'"group":1.7'* ]] || false
}

USAGE='{"at":1000,"today":{"claude":73420057,"codex":114687},"meters":[{"label":"Claude 5h","used":44,"pace":10,"eta":"01:20 리셋","sev":"none","resets_at":5000}],"notes":[]}'
card() { node "$HARNESS" "$TPL" '{"at":0,"items":[]}' "$1" "$2" '[]' '{}' "${3-$USAGE}" | grep '^CARD'; }

@test "without a 📊 workspace the card shows this machine's own usage" {
  run card "$(ws idle idle)" 1100
  [[ "$output" == *'"label":"Claude 5h","used":44'* ]] || false
  [[ "$output" == *'오늘 Claude 73.4M · Codex 115K","old":""'* ]] || false
}

@test "a 📊 workspace with a description wins over the local usage; an empty one does not" {
  feed='[{"id":"S","title":"📊 usage","description":"5h 32% · 창 29% 지남 · 여유 · 리셋 15:00","tabs":[],"agents":[]}]'
  run card "$feed" 1100
  [[ "$output" == *'"label":"5h","used":32'* ]] || false
  [[ "$output" != *'Claude 5h'* ]] || false
  run card '[{"id":"S","title":"📊 usage","description":"","tabs":[],"agents":[]}]' 1100
  [[ "$output" == *'"label":"Claude 5h","used":44'* ]] || false
}

@test "local usage says when its limits are old and drops a meter whose window has reset" {
  run card "$(ws idle idle)" 1700
  [[ "$output" == *'"old":"한도 11m 전 값 · "'* ]] || false
  run card "$(ws idle idle)" 5000
  [[ "$output" == *'"meters":[]'* ]] || false
  [[ "$output" == *'Claude 5h 리셋됨 · 새 값 대기'* ]] || false
}

@test "a meter at 90% or more is red whatever its pace says; the pace warning still sets the colour below that, and the text names the reset" {
  feed='[{"id":"S","title":"📊 usage","description":"Codex 97% · 창 49% 지남 · 1시간 증가 없음 · 리셋 12-20 19:16\nWeekly 29% · 창 40% 지남 · 소진 12-20 (리셋 2.1일 전) · 리셋 12-22\nSession 39% · 창 20% 지남 · 소진 22:57 (리셋 1시간 전) · 리셋 23:57\n5h 89% · 창 80% 지남 · 여유 · 리셋 15:00","tabs":[],"agents":[]}]'
  run card "$feed" 1100
  [[ "$output" == *'"label":"Codex","used":97,'*'"eta":"12-20 리셋"'*'"sev":"red"'* ]] || false
  [[ "$output" != *'증가 없음'* ]] || false
  [[ "$output" == *'"label":"Weekly","used":29,'*'"sev":"red"'* ]] || false
  [[ "$output" == *'"label":"Session","used":39,'*'"sev":"orange"'* ]] || false
  [[ "$output" == *'"label":"5h","used":89,'*'"sev":"none"'* ]] || false
  local='{"at":1000,"today":null,"meters":[{"label":"Codex 7d","used":92,"pace":49,"eta":"12-20 리셋","sev":"none","resets_at":5000}],"notes":[]}'
  run card "$(ws idle idle)" 1100 "$local"
  [[ "$output" == *'"label":"Codex 7d","used":92,'*'"eta":"12-20 리셋","sev":"red"'* ]] || false
  local='{"at":1000,"today":null,"meters":[{"label":"Codex 7d","used":95,"pace":49,"eta":"19:16 소진","sev":"orange","resets_at":5000}],"notes":[]}'
  run card "$(ws idle idle)" 1100 "$local"
  [[ "$output" == *'"eta":"19:16 소진","sev":"red"'* ]] || false
}
