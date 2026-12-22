#!/usr/bin/env bats
# outside-material — the outside-material search: a daily list of new first-party posts and a
# weekly topic search, both written to the "observe" ring of one observation list.
# These scenes are the contract, written before the code. The first scene is the miss that
# started this tool: a vendor post was published, no tool listed it, the user found it a day later.
#
# Contract (change a scene in the same commit that changes the contract):
#   outside-material due                   first line: "daily due" | "weekly due" | "daily and weekly due" |
#                                          "not due"; a "stalled: ..." line when a run is missing too long;
#                                          exit 0 when a run is due, else 1
#   outside-material add daily  --source S --published YYYY-MM-DD --title T --url U
#   outside-material add weekly --topic N --title T --url U --showed X --touches Y --read yes|no
#   outside-material add weekly --topic N --none   "weekly topic N: nothing new" (not one of the 10 items)
#   outside-material done daily|weekly [--tokens N]   close the run: one run record, "new" counted from
#                                          the list (not reported by the session); no item → "nothing new"
#   outside-material brief daily|weekly    the one-shot session's brief: sources or scope, the date to
#                                          look back to, the token cap and how to see what is left of it
#   outside-material morning               one line for the desk (the morning check sends it)
# The list is written through `add` only, so that one listing per link, the 10-item limit, the
# required fields and the observe ring hold whatever the session does.
# Files under OUTSIDE_MATERIAL_DATA: observations.md (the list), runs.jsonl (one JSON object per run).
# A list line holds the publish date and the listing date, a run record holds tokens and cap:
# the Measure numbers are counted from these two files.

OW="$BATS_TEST_DIRNAME/../bin/outside-material"
MORNING="$BATS_TEST_DIRNAME/../cmux/morning-outside-material.sh"
POST="https://vendor.example/blog/a-post-about-harnesses/"

setup() {
  export HOME="$BATS_TEST_TMPDIR/home"
  mkdir -p "$HOME"
  unset XDG_DATA_HOME
  export OUTSIDE_MATERIAL_DATA="$BATS_TEST_TMPDIR/data" OUTSIDE_MATERIAL_TODAY="2037-12-09"
  export OUTSIDE_MATERIAL_CONF="$BATS_TEST_TMPDIR/conf"
  export OUTSIDE_MATERIAL_DAILY_CAP=50000
  LIST="$OUTSIDE_MATERIAL_DATA/observations.md" RUNS="$OUTSIDE_MATERIAL_DATA/runs.jsonl"
  mkdir -p "$OUTSIDE_MATERIAL_CONF"
  SOURCES="$OUTSIDE_MATERIAL_CONF/outside-sources.md" SCOPE="$OUTSIDE_MATERIAL_CONF/outside-scope.md"
  printf '%s\n' '# sources' '- vendor-blog https://vendor.example/blog/' \
    '- tool-releases https://vendor.example/tool/releases' > "$SOURCES"
  printf '%s\n' '# scope' '| 1 | form and simplification | 1 |' '| 6 | orchestration | 2 |' > "$SCOPE"
}

# One finished daily run on day $1 that lists nothing.
ran_daily() { OUTSIDE_MATERIAL_TODAY="$1" "$OW" done daily --tokens 9000; }
ran_weekly() { OUTSIDE_MATERIAL_TODAY="$1" "$OW" done weekly --tokens 90000; }
add_post() {
  "$OW" add daily --source vendor-blog --published 2037-12-08 --title "A post about harnesses" --url "$POST"
}

# --- the miss ---------------------------------------------------------------------------------

@test "the miss: a post published yesterday is on the list after this morning's run" {
  ran_daily 2037-12-07
  ran_weekly 2037-12-07
  run "$OW" due
  [ "$status" -eq 0 ]
  [[ "${lines[0]}" == "daily due"* ]] || false

  run add_post
  [ "$status" -eq 0 ]
  run "$OW" done daily --tokens 12000
  [ "$status" -eq 0 ]

  # One line: ring, source, both dates, title, link.
  [ "$(grep -c "$POST" "$LIST")" -eq 1 ]
  line="$(grep "$POST" "$LIST")"
  [[ "$line" == *observe* ]] || false
  [[ "$line" == *vendor-blog* ]] || false
  [[ "$line" == *"2037-12-08"* ]] || false   # published
  [[ "$line" == *"2037-12-09"* ]] || false   # listed: one day later
  [[ "$line" == *"A post about harnesses"* ]] || false

  run "$OW" morning
  [ "$status" -eq 0 ]
  [ "${#lines[@]}" -eq 1 ]
  [[ "$output" == *"새 1건"* ]] || false
  [[ "$output" == *"$LIST"* ]] || false

  run "$OW" due
  [[ "${lines[0]}" == "weekly due"* || "${lines[0]}" == "not due"* ]] || false
  [[ "${lines[0]}" != *daily* || "${lines[0]}" == "not due"* ]] || false
}

@test "the same post is listed once, also when a later run finds it again" {
  ran_daily 2037-12-08
  add_post
  "$OW" done daily --tokens 100
  export OUTSIDE_MATERIAL_TODAY=2037-12-10
  run add_post
  [ "$status" -eq 0 ]
  "$OW" done daily --tokens 100
  [ "$(grep -c "$POST" "$LIST")" -eq 1 ]
  run "$OW" morning
  [[ "$output" == *"새 것 없음"* ]] || false
}

# A release came out 10 minutes after a morning run, dated (UTC) the day before that run's local day. The
# next run looked back only to the day of the last run, so no run ever listed it.
@test "a release published just after a run, dated the day before it, is inside the next run's window" {
  ran_daily 2037-12-06
  run "$OW" brief daily
  since="$(sed -n 's/.*done daily .*--since \([0-9-]*\).*/\1/p' <<<"$output")"
  [[ -n "$since" && ! "$since" > "2037-12-05" ]] || false
  run "$OW" brief daily --since 2037-12-08            # an explicit date is taken as it is
  [[ "$output" == *"since 2037-12-08"* ]] || false
}

@test "this tool writes the observe ring only" {
  run "$OW" add daily --ring trial --source vendor-blog --published 2037-12-08 --title T --url "$POST"
  [ "$status" -ne 0 ]
  [[ "$output" == *observe* ]] || false          # the message names the one ring this tool writes
  [ ! -s "$LIST" ] || ! grep -q "$POST" "$LIST"
}

# --- due ----------------------------------------------------------------------------------------

@test "due: no run yet means both runs are due" {
  run "$OW" due
  [ "$status" -eq 0 ]
  [[ "${lines[0]}" == "daily and weekly due"* ]] || false
}

@test "due: daily once a day, weekly every 7 days" {
  ran_daily 2037-12-09
  ran_weekly 2037-12-03
  run "$OW" due
  [ "$status" -eq 1 ]
  [[ "${lines[0]}" == "not due"* ]] || false
  OUTSIDE_MATERIAL_TODAY=2037-12-10 run "$OW" due
  [ "$status" -eq 0 ]
  [[ "${lines[0]}" == "daily and weekly due"* ]] || false
}

# --- nothing new --------------------------------------------------------------------------------

@test "nothing new is written, and is a run, not a stall" {
  ran_daily 2037-12-08
  run "$OW" done daily --tokens 8000
  [ "$status" -eq 0 ]
  grep -q '2037-12-09.*nothing new' "$LIST"
  [ "$(wc -l < "$RUNS")" -eq 2 ]
  run "$OW" morning
  [[ "$output" == *"새 것 없음"* ]] || false
  [[ "$output" != *"멈춤"* ]] || false
}

# --- stall --------------------------------------------------------------------------------------

@test "stall: no daily run for 3 days is one line for the desk" {
  ran_daily 2037-12-07
  ran_weekly 2037-12-07
  run "$OW" due                          # 2 days: due, not stalled
  [[ "$output" != *stalled* ]] || false
  export OUTSIDE_MATERIAL_TODAY=2037-12-10
  run "$OW" due
  [ "$status" -eq 0 ]
  [[ "$output" == *"stalled: daily 3 days"* ]] || false
  run "$OW" morning
  [ "${#lines[@]}" -eq 1 ]
  [[ "$output" == *"멈춤"* ]] || false
  [[ "$output" == *"3일"* ]] || false
}

@test "stall: no weekly run for 3 weeks, also when the daily run is alive" {
  ran_weekly 2037-11-18
  ran_daily 2037-12-09
  run "$OW" due                          # 21 days
  [[ "$output" == *"stalled: weekly 3 weeks"* ]] || false
  run "$OW" morning
  [[ "$output" == *"멈춤"* ]] || false
  [[ "$output" == *weekly* ]] || false
  ran_weekly 2037-12-09
  run "$OW" morning
  [[ "$output" != *"멈춤"* ]] || false
}

@test "stall: a tool that never ran is not stalled on day one, and is 3 days after its first due check" {
  run "$OW" due
  [ "$status" -eq 0 ]
  [[ "$output" != *stalled* ]] || false
  [ ! -e "$RUNS" ]                       # a due check is not a run
  OUTSIDE_MATERIAL_TODAY=2037-12-12 run "$OW" due
  [[ "$output" == *"stalled: daily 3 days"* ]] || false
}

# --- weekly -------------------------------------------------------------------------------------

@test "weekly: an item holds topic, what it showed, what it touches and whether the original was read" {
  run "$OW" add weekly --topic 1 --title "Start small" --url https://paper.example/1 \
    --showed "a minimal design beat the staged one" --touches "form choice" --read yes
  [ "$status" -eq 0 ]
  line="$(grep https://paper.example/1 "$LIST")"
  [[ "$line" == *observe* ]] || false
  [[ "$line" == *"topic 1"* ]] || false
  [[ "$line" == *"a minimal design beat the staged one"* ]] || false
  [[ "$line" == *"form choice"* ]] || false
  [[ "$line" == *"read"* ]] || false
  run "$OW" add weekly --topic 1 --title "No read flag" --url https://paper.example/2 --showed x --touches y
  [ "$status" -ne 0 ]
}

@test "weekly: at most 10 items a run; a topic with nothing new is written and is not an item" {
  for i in 1 2 3 4 5 6 7 8 9 10; do
    "$OW" add weekly --topic 1 --title "t$i" --url "https://paper.example/$i" --showed s --touches t --read no
  done
  run "$OW" add weekly --topic 1 --title t11 --url https://paper.example/11 --showed s --touches t --read no
  [ "$status" -ne 0 ]
  [[ "$output" == *10* ]] || false
  ! grep -q https://paper.example/11 "$LIST" || false
  run "$OW" add weekly --topic 6 --none
  [ "$status" -eq 0 ]
  grep -q 'weekly topic 6: nothing new' "$LIST"
  run "$OW" done weekly --tokens 70000
  [ "$status" -eq 0 ]
}

# --- the session brief and its budget -------------------------------------------------------------

@test "brief daily: sources, the day to look back to, and the budget the run can see" {
  ran_daily 2037-12-07
  run "$OW" brief daily
  [ "$status" -eq 0 ]
  [[ "$output" == *"https://vendor.example/blog/"* ]] || false
  [[ "$output" == *"https://vendor.example/tool/releases"* ]] || false
  [[ "$output" == *"since 2037-12-04"* ]] || false          # 3 days before the last run
  [[ "$output" == *"50000"* ]] || false
  [[ "$output" == *"outside-material budget"* ]] || false   # the run asks what is left; no hard stop
  [[ "$output" == *"outside-material add daily"* ]] || false
  [[ "$output" == *"outside-material done daily"* ]] || false
}

@test "brief weekly: reads the local scope; without one it says so and does not invent topics" {
  run "$OW" brief weekly
  [ "$status" -eq 0 ]
  [[ "$output" == *"form and simplification"* ]] || false
  [[ "$output" == *"orchestration"* ]] || false
  rm "$SCOPE"
  run "$OW" brief weekly
  [ "$status" -ne 0 ]
  [[ "$output" == *"$SCOPE"* ]] || false
}

@test "budget: a run over its cap is recorded and flagged, not refused" {
  ran_daily 2037-12-08
  run "$OW" done daily --tokens 60000
  [ "$status" -eq 0 ]
  python3 - "$RUNS" <<'PY'
import json, sys
r = [json.loads(l) for l in open(sys.argv[1])][-1]
assert r["kind"] == "daily" and r["day"] == "2037-12-09" and r["tokens"] == 60000, r
assert r["cap"] == 50000, r
PY
  run "$OW" morning
  [[ "$output" == *"상한 초과"* ]] || false
  OUTSIDE_MATERIAL_TODAY=2037-12-10 "$OW" done daily --tokens 70000
  OUTSIDE_MATERIAL_TODAY=2037-12-10 run "$OW" morning   # twice in a week: the brief's revert condition
  [[ "$output" == *"상한 초과 2"* ]] || false
}

# --- the morning check ----------------------------------------------------------------------------

fake_brief() {
  export OUTSIDE_MATERIAL_BRIEF="$BATS_TEST_TMPDIR/brief" NOTES="$BATS_TEST_TMPDIR/notes"
  printf '#!/bin/sh\n[ "$1" = note ] && { shift; echo "$*" >> "$NOTES"; }\nexit 0\n' > "$OUTSIDE_MATERIAL_BRIEF"
  chmod +x "$OUTSIDE_MATERIAL_BRIEF"
  export OUTSIDE_MATERIAL_BIN="$OW"
}

@test "morning: the desk gets one line a morning, with what is due" {
  fake_brief
  ran_daily 2037-12-07
  ran_weekly 2037-12-07
  OUTSIDE_MATERIAL_TODAY=2037-12-08 add_post
  OUTSIDE_MATERIAL_TODAY=2037-12-08 "$OW" done daily --tokens 100
  run bash "$MORNING"
  [ "$status" -eq 0 ]
  [ "$(wc -l < "$NOTES")" -eq 1 ]
  grep -q '새 1건' "$NOTES"
  grep -q "$LIST" "$NOTES"
  grep -q 'daily' "$NOTES"
  run bash "$MORNING"                    # the same morning again: no second line
  [ "$(wc -l < "$NOTES")" -eq 1 ]
}

@test "morning: a stall reaches the desk; a failed note is sent again next time" {
  fake_brief
  ran_daily 2037-12-05
  printf '#!/bin/sh\nexit 1\n' > "$OUTSIDE_MATERIAL_BRIEF"
  run bash "$MORNING"
  [ "$status" -eq 0 ]
  fake_brief
  run bash "$MORNING"
  [ "$(wc -l < "$NOTES")" -eq 1 ]
  grep -q '멈춤' "$NOTES"
  grep -q '4일' "$NOTES"
}

@test "morning: it opens no pane and starts no run" {
  fake_brief
  run bash "$MORNING"
  [ "$status" -eq 0 ]
  [ ! -e "$RUNS" ]
  ! grep -Eq 'sib spawn|cmux (new|send)|launchctl' "$MORNING" || false
}

# --- budget: what the run sees ---------------------------------------------------------------------

@test "budget: counts this session's transcript once per response and shows what is left" {
  work="$BATS_TEST_TMPDIR/work"
  mkdir -p "$work"
  work="$(cd "$work" && pwd -P)"
  dir="$HOME/.claude/projects/$(printf '%s' "$work" | sed 's/[^A-Za-z0-9]/-/g')"
  mkdir -p "$dir"
  u='"usage":{"input_tokens":100,"cache_creation_input_tokens":900,"cache_read_input_tokens":5000,"output_tokens":1000}'
  {
    echo "{\"type\":\"assistant\",\"requestId\":\"r1\",\"message\":{\"id\":\"m1\",$u}}"
    echo "{\"type\":\"assistant\",\"requestId\":\"r1\",\"message\":{\"id\":\"m1\",$u}}"   # streamed: same response
    echo "{\"type\":\"assistant\",\"requestId\":\"r2\",\"message\":{\"id\":\"m2\",$u}}"
    echo '{"type":"user","message":{"content":"x"}}'
  } > "$dir/s.jsonl"
  cd "$work"
  unset CLAUDE_CODE_SESSION_ID
  run "$OW" budget --cap 10000
  [ "$status" -eq 0 ]
  [[ "$output" == "tokens used 4000 of 10000, 6000 left"* ]] || false
  # Another session in the same folder wrote last: the session id still finds this one.
  echo "{\"type\":\"assistant\",\"requestId\":\"o\",\"message\":{\"id\":\"o\",$u}}" > "$dir/other.jsonl"
  touch -t 203801010000 "$dir/other.jsonl"
  CLAUDE_CODE_SESSION_ID=s run "$OW" budget --cap 10000
  [[ "$output" == "tokens used 4000 of 10000"* ]] || false
  run "$OW" budget --cap 10000           # no id: the newest transcript of the folder
  [[ "$output" == "tokens used 2000 of 10000"* ]] || false
  cd "$BATS_TEST_TMPDIR"
  run "$OW" budget --cap 10000           # no transcript: says so, does not invent a number
  [ "$status" -ne 0 ]
  [[ "$output" == *10000* ]] || false
}

@test "add: a newline in a field stays inside one list line" {
  run "$OW" add weekly --topic 2 --title "two
lines" --url https://paper.example/nl --showed "a
b" --touches t --read no
  [ "$status" -eq 0 ]
  [ "$(wc -l < "$LIST")" -eq 1 ]
  grep -q 'two lines' "$LIST"
}
