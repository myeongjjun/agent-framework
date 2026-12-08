#!/usr/bin/env bats
# reply-language.sh: progress notes slid into English mid-turn under English
# briefs and tool output (12-08). The hook hands the model one line when the
# newest text the user saw is off the profile's reply language.

setup() {
  HOOK="${BATS_TEST_DIRNAME}/../hooks/general/reply-language.sh"
  export TMPDIR="${BATS_TEST_TMPDIR}"
  export REPLY_LANGUAGE_PROFILE="${BATS_TEST_TMPDIR}/profile.md"
  printf '# local profile\n\n## Language\n- Reply language: Testlang\n\n## Other\n- Reply language: Elsewhere\n' > "$REPLY_LANGUAGE_PROFILE"
  printf '## Language\n- Reply language: Korean.\n' > "${BATS_TEST_TMPDIR}/ko.md"
  T="${BATS_TEST_TMPDIR}/t.jsonl"
  unset REPLY_LANGUAGE_HOOK
}

# transcript: a user prompt, then an assistant note + tool call, then its result
transcript() {
  jq -nc --arg p "$1" '{type:"user",message:{content:$p}}' > "$T"
  jq -nc --arg t "$2" '{type:"assistant",message:{content:[{type:"text",text:$t},{type:"tool_use",name:"Bash"}]}}' >> "$T"
  echo '{"type":"user","message":{"content":[{"type":"tool_result","content":"ok"}]}}' >> "$T"
}
EN="Fix 2: price_with_tax returns only the tax amount, not price plus tax."
KO="두 번째 수정: 세금만 돌려주던 함수를 가격과 세금의 합을 돌려주게 고칩니다."

# The event goes in from a file, not a pipe: the hook may exit before reading
# stdin, and where SIGPIPE is ignored (GitHub's runner) jq then prints
# "writing output failed: Broken pipe", which `run` takes as hook output.
run_hook() {
  jq -nc --arg t "$T" --arg s "${1:-s1}" '{hook_event_name:"PostToolBatch",session_id:$s,transcript_path:$t}' > "${BATS_TEST_TMPDIR}/event.json"
  bash "$HOOK" < "${BATS_TEST_TMPDIR}/event.json"
}

@test "an English progress note under a Korean profile gets one line naming Korean" {
  export REPLY_LANGUAGE_PROFILE="${BATS_TEST_TMPDIR}/ko.md"
  transcript "do it" "$EN"
  run run_hook
  [ "$status" -eq 0 ]
  ctx="$(jq -r .hookSpecificOutput.additionalContext <<<"$output")"
  [[ "$ctx" == *"was not in Korean"* ]] || false
  [[ "$ctx" == *"Thinking, tool input, code, commit messages and text for other agents keep their language"* ]] || false
  [ "$(jq -r .hookSpecificOutput.hookEventName <<<"$output")" = PostToolBatch ]
}

@test "a Korean note is silent: a compliant session pays nothing" {
  export REPLY_LANGUAGE_PROFILE="${BATS_TEST_TMPDIR}/ko.md"
  transcript "do it" "$KO"
  run run_hook
  [ "$status" -eq 0 ] && [ -z "$output" ]
}

@test "the same English note is flagged once, a new one again" {
  export REPLY_LANGUAGE_PROFILE="${BATS_TEST_TMPDIR}/ko.md"
  transcript "do it" "$EN"
  run run_hook; [ -n "$output" ]
  run run_hook; [ -z "$output" ]
  transcript "do it" "Fix 3: parse_csv crashes on blank lines, so skip them."
  run run_hook; [ -n "$output" ]
}

@test "code, paths and short notes do not count as off-language" {
  export REPLY_LANGUAGE_PROFILE="${BATS_TEST_TMPDIR}/ko.md"
  transcript "do it" 'Running `python3 -m unittest discover -s tests -t .` now.'
  run run_hook; [ -z "$output" ]
  transcript "do it" "테스트를 돌립니다: \`python3 -m unittest discover -s tests\` 와 /Users/x/project/tests/test_inv.py"
  run run_hook; [ -z "$output" ]
}

@test "no note since the last user prompt: silent (the prompt resets the turn)" {
  export REPLY_LANGUAGE_PROFILE="${BATS_TEST_TMPDIR}/ko.md"
  transcript "first" "$EN"
  echo '{"type":"user","message":{"content":"next prompt"}}' >> "$T"
  echo '{"type":"assistant","message":{"content":[{"type":"tool_use","name":"Bash"}]}}' >> "$T"
  run run_hook; [ -z "$output" ]
}

@test "subagent tool batches and sidechain text are ignored" {
  export REPLY_LANGUAGE_PROFILE="${BATS_TEST_TMPDIR}/ko.md"
  transcript "do it" "$EN"
  run bash -c "jq -nc --arg t '$T' '{hook_event_name:\"PostToolBatch\",agent_id:\"a1\",transcript_path:\$t}' | bash '$HOOK'"
  [ -z "$output" ]
}

@test "a language with no script check gets the line after every batch, read from ## Language only" {
  transcript "do it" "$EN"
  run run_hook
  ctx="$(jq -r .hookSpecificOutput.additionalContext <<<"$output")"
  [[ "$ctx" == "Write every message the user sees"*"in Testlang."* ]] || false
  [[ "$ctx" != *Elsewhere* ]]
}

@test "always mode speaks after a compliant note too; off mode never" {
  export REPLY_LANGUAGE_PROFILE="${BATS_TEST_TMPDIR}/ko.md"
  transcript "do it" "$KO"
  REPLY_LANGUAGE_HOOK=always run run_hook; [[ "$output" == *"in Korean"* ]]
  transcript "do it" "$EN"
  REPLY_LANGUAGE_HOOK=off run run_hook; [ -z "$output" ]
}

@test "no profile, no value, bad input or a missing transcript: silent exit 0" {
  rm -f "$REPLY_LANGUAGE_PROFILE"
  transcript "do it" "$EN"
  run run_hook; [ "$status" -eq 0 ] && [ -z "$output" ]
  printf '## Language\n- Reply language:\n' > "$REPLY_LANGUAGE_PROFILE"
  run run_hook; [ "$status" -eq 0 ] && [ -z "$output" ]
  export REPLY_LANGUAGE_PROFILE="${BATS_TEST_TMPDIR}/ko.md"
  run bash -c "echo 'not json' | bash '$HOOK'"; [ "$status" -eq 0 ] && [ -z "$output" ]
  run bash -c "echo '{\"transcript_path\":\"/nonexistent\"}' | bash '$HOOK'"; [ "$status" -eq 0 ] && [ -z "$output" ]
}
