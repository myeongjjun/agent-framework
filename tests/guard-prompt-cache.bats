#!/usr/bin/env bats
setup() {
  export HOME="$BATS_TEST_TMPDIR/home"
  mkdir -p "$HOME"
  root="$BATS_TEST_DIRNAME/.."
  hook="$root/hooks/general/guard-prompt-cache.sh"
  log="$HOME/messages.jsonl"
}
record() {
  python3 - "$1" "$2" "${3:-1h}" <<'PY' >>"$log"
import sys,time,json
age,size,ttl=sys.argv[1:]
print(json.dumps(dict(type="assistant",timestamp=time.strftime("%Y-%m-%dT%H:%M:%SZ",time.gmtime(time.time()-int(age))),
  message=dict(usage=dict(cache_read_input_tokens=int(size)-1000,cache_creation_input_tokens=1000,
                          cache_creation={"ephemeral_"+ttl+"_input_tokens":1000})))))
PY
}
submit() {
  jq -nc --arg prompt "$1" --arg transcript_path "$log" '{prompt:$prompt,transcript_path:$transcript_path}' | bash "$hook"
}
warned() { jq -e '(.decision|not) and (.systemMessage|contains("캐시 만료"))' <<< "$output" >/dev/null; }
@test "cold cache warns without blocking, ignoring later API errors and malformed rows" {
  record 3700 50000
  printf '%s\n' '{"type":"assistant","isApiErrorMessage":true}' broken >> "$log"
  run submit 'private request'
  [ "$status" = 0 ]
  warned
  jq -e '.systemMessage|contains("50,000")' <<< "$output"
  [[ "$output" != *'private request'* ]] || false
  [[ "$output" != *block* ]] || false
}
@test "the one-shot suffix and desk sends stay silent; other text only warns" {
  record 7200 90000
  run submit '이어서 작업해줘 !resume'
  [ -z "$output" ]
  run submit 'explain !resume here'
  warned
  run submit '이어서 작업해줘'
  warned
  run submit 'desk-message: approved'
  [ -z "$output" ]
}
@test "a prompt the session scheduled for itself passes a cold cache silently" {
  record 7200 175000
  printf '%s\n' '{"type":"queue-operation","operation":"enqueue"}' \
    '{"type":"system","subtype":"scheduled_task_fire","content":"Running scheduled task"}' \
    '{"type":"queue-operation","operation":"dequeue"}' >> "$log"
  run submit 'daily round: follow the brief'
  [ "$status" = 0 ] && [ -z "$output" ]
  echo '{"type":"user","message":{"content":"x"}}' >> "$log"   # a later typed prompt is no longer the scheduled one
  run submit 'hello'
  warned
}
@test "warm, small, missing, and compacted contexts pass, explicit five-minute TTL applies" {
  run submit hello
  [ -z "$output" ]
  record 7200 49999
  run submit hello
  [ -z "$output" ]
  record 610 70000
  run submit hello
  [ -z "$output" ]
  record 610 70000 5m
  run submit hello
  warned
  echo '{"subtype":"compact_boundary"}' >> "$log"
  run submit hello
  [ -z "$output" ]
}
@test "targeted install preserves unrelated manifest entries and installs only the requested hook" {
  mkdir -p "$HOME/.claude"
  echo 'abc  /other' > "$HOME/.claude/.framework-owned"
  for i in 1 2; do
    bash "$root/scripts/install.sh" --only-hook general/guard-prompt-cache.sh
  done
  cmp "$hook" "$HOME/.claude/hooks/guard-prompt-cache.sh"
  [ "$(wc -l < "$HOME/.claude/.framework-owned")" -eq 2 ]
  grep -Fx 'abc  /other' "$HOME/.claude/.framework-owned"
  [ "$(ls "$HOME/.claude/hooks" | wc -l)" -eq 1 ]
}
