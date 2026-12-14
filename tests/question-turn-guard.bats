#!/usr/bin/env bats
# question-turn-guard.sh: sessions read a user question as an order to act
# and changed things (several sessions, every slice of a weekly proposal).
# The hook hands the model one line when the user's turn reads as a question.
# Fixtures 1-4 restate the evidence cases in neutral words.

setup() {
  HOOK="${BATS_TEST_DIRNAME}/../hooks/general/question-turn-guard.sh"
  unset QUESTION_TURN_HOOK
}

run_hook() {
  jq -nc --arg p "$1" '{hook_event_name:"UserPromptSubmit",session_id:"s1",prompt:$p}' > "${BATS_TEST_TMPDIR}/event.json"
  bash "$HOOK" < "${BATS_TEST_TMPDIR}/event.json"
}

flagged() {
  run run_hook "$1"
  [ "$status" -eq 0 ]
  ctx="$(jq -r .hookSpecificOutput.additionalContext <<<"$output")"
  [[ "$ctx" == *"reads as a question"* ]] || false
  [ "$(jq -r .hookSpecificOutput.hookEventName <<<"$output")" = "UserPromptSubmit" ]
}

silent() {
  run run_hook "$1"
  [ "$status" -eq 0 ]
  [ -z "$output" ]
}

@test "case 1: an explicit 'I am asking, not telling you to change' is flagged" {
  flagged "아니 그러니깐 검토부터 같이 하는 이유가 있냐는거야 물어보는거임 바꾸라는거 아님"
}

@test "case 2: 'I asked whether ...' followed by a read request is flagged" {
  flagged "아니 설정을 켜도 변화되는게 없냐고 물어본거임 코드로 확인해"
}

# No Hangul in a test name: bats on macOS bash 3.2 then cannot find the test.
@test "case 3: a turn ending in -nyago ('I asked whether') is flagged" {
  flagged "아니 그래서 A 대신 B 를 넣냐고"
}

@test "case 4: a turn ending in a question mark is flagged" {
  flagged "아니 그런 적이 없는데 추가를 하겠다는거임?"
}

@test "more question endings are flagged" {
  flagged "이거 왜 이렇게 된거야?"
  flagged "지금 세션이 닫힌 건가"
  flagged "what does this flag do?"
  flagged "그게 맞는거임"
  flagged "이 값은 어디서 오는거야"
  flagged "다 된거임？ "
}

@test "plain orders stay silent" {
  silent "이거 고쳐줘"
  silent "응 삭제해"
  silent "둘 다 푸시 (추천)"
  silent "끝내자"
  silent "권고 대로해줘"
}

@test "a turn that gives an order and asks a question is an order: silent" {
  silent "다시 진행해 그리고 왜 저렇게 해?"
  silent "그 방식으로 해봐 어떻게 두려고 ?"
  silent "이거 고쳐줄래?"
}

@test "slash commands and long briefs stay silent" {
  silent "/ship"
  long="Reply language (from sib): write every message in Korean. $(printf 'Task line. %.0s' {1..60}) Is this clear?"
  silent "$long"
}

@test "a subagent prompt stays silent" {
  jq -nc '{hook_event_name:"UserPromptSubmit",agent_id:"a1",prompt:"뭐냐고"}' > "${BATS_TEST_TMPDIR}/event.json"
  run bash "$HOOK" < "${BATS_TEST_TMPDIR}/event.json"
  [ "$status" -eq 0 ]
  [ -z "$output" ]
}

@test "QUESTION_TURN_HOOK=off disables it" {
  export QUESTION_TURN_HOOK=off
  silent "뭐냐고"
}

@test "bad input never fails the turn" {
  run bash "$HOOK" <<<"not json"
  [ "$status" -eq 0 ]
  [ -z "$output" ]
}
