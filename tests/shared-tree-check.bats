#!/usr/bin/env bats
# shared-tree-check — a commit must not sweep in another session's uncommitted edits.
# The first test replays the shape of a real case: session A changed bin/tool for its
# feature; session B changed the same file seconds before A ran `git add bin/tool` and
# committed, so B's hunks rode along in A's commit.

CK="$BATS_TEST_DIRNAME/../bin/shared-tree-check"

setup() {
  T="$BATS_TEST_TMPDIR"
  export HOME="$T/home" GIT_CONFIG_GLOBAL="$T/gitconfig" GIT_CONFIG_NOSYSTEM=1
  mkdir -p "$HOME"
  git config --file "$GIT_CONFIG_GLOBAL" user.name t
  git config --file "$GIT_CONFIG_GLOBAL" user.email t@example.com
  git config --file "$GIT_CONFIG_GLOBAL" init.defaultBranch main
  git config --file "$GIT_CONFIG_GLOBAL" core.hooksPath /dev/null
  unset CLAUDE_CODE_SESSION_ID SHARED_TREE_SELF SHARED_TREE_OK SHARED_TREE_UNTIL CLAUDE_CONFIG_DIR

  R="$T/repo"
  mkdir -p "$R/bin"
  git -C "$R" init -q
  printf 'line1\nline2\n' >"$R/bin/tool"
  echo readme >"$R/README.md"
  GIT_COMMITTER_DATE="@1700000000 +0000" GIT_AUTHOR_DATE="@1700000000 +0000" \
    git -C "$R" add -A
  GIT_COMMITTER_DATE="@1700000000 +0000" GIT_AUTHOR_DATE="@1700000000 +0000" \
    git -C "$R" commit -qm base
  R="$(cd "$R" && pwd -P)"
  export SHARED_TREE_TRANSCRIPTS="$T/projects"
  mkdir -p "$SHARED_TREE_TRANSCRIPTS/p"
  cd "$R"
}

iso() { date -u -r "$1" +%Y-%m-%dT%H:%M:%S.000Z 2>/dev/null || date -u -d "@$1" +%Y-%m-%dT%H:%M:%S.000Z; }

# edit_tool <session> <epoch> <abs path> [tool] — an Edit-family tool call in the session's transcript
edit_tool() {
  printf '{"type":"assistant","sessionId":"%s","timestamp":"%s","message":{"role":"assistant","content":[{"type":"tool_use","id":"t%s","name":"%s","input":{"file_path":"%s","old_string":"a","new_string":"b"}}]}}\n' \
    "$1" "$(iso "$2")" "$2" "${4:-Edit}" "$3" >>"$SHARED_TREE_TRANSCRIPTS/p/$1.jsonl"
}

# edit_bash <session> <epoch> <abs path> <command> — a Bash call whose recorded edit diff names the file
edit_bash() {
  local id="b$2$RANDOM"
  printf '{"type":"assistant","sessionId":"%s","timestamp":"%s","message":{"role":"assistant","content":[{"type":"tool_use","id":"%s","name":"Bash","input":{"command":"%s"}}]}}\n' \
    "$1" "$(iso "$2")" "$id" "$4" >>"$SHARED_TREE_TRANSCRIPTS/p/$1.jsonl"
  printf '{"type":"user","sessionId":"%s","timestamp":"%s","message":{"role":"user","content":[{"type":"tool_result","tool_use_id":"%s","content":"ok"}]},"toolUseResult":{"stdout":"","bashEditDiff":{"files":[{"filePath":"%s","hunks":[]}]}}}\n' \
    "$1" "$(iso "$2")" "$id" "$3" >>"$SHARED_TREE_TRANSCRIPTS/p/$1.jsonl"
}

@test "the shared-tree case: A stages a whole file that also holds B's later edit → blocked, B named" {
  now=$(date +%s)
  echo '--model' >>bin/tool;  edit_bash sess-A $((now - 1400)) "$R/bin/tool" "python3 - <<EOF\\np='bin/tool'\\nEOF"
  echo 'scout' >bin/scout;    edit_tool sess-A $((now - 1300)) "$R/bin/scout" Write
  echo 'deliver' >>bin/tool;  edit_bash sess-B $((now - 4)) "$R/bin/tool" "python3 - <<EOF\\np='bin/tool'\\nEOF"
  git add bin/tool bin/scout
  CLAUDE_CODE_SESSION_ID=sess-A run "$CK"
  [ "$status" -eq 1 ]
  [[ "$output" == *"bin/tool: edited by session sess-B"* ]] || false
  [[ "$output" != *"bin/scout"* ]] || false
  [[ "$output" != *"session sess-A"* ]] || false
}

@test "the check runs as a pre-commit hook and the commit does not happen" {
  mkdir -p "$T/hooks"
  printf '#!/bin/sh\nexec "%s"\n' "$CK" >"$T/hooks/pre-commit"; chmod +x "$T/hooks/pre-commit"
  git config core.hooksPath "$T/hooks"
  echo 'theirs' >>bin/tool; edit_tool sess-B "$(date +%s)" "$R/bin/tool"
  git add bin/tool
  CLAUDE_CODE_SESSION_ID=sess-A run git commit -qm mine
  [ "$status" -ne 0 ]
  [[ "$output" == *"commit blocked"* ]] || false
  [ "$(git rev-list --count HEAD)" -eq 1 ]
}

@test "only the committing session's own edits (and its subagents' lines) → passes" {
  echo mine >>bin/tool; edit_tool sess-A "$(date +%s)" "$R/bin/tool"
  mkdir -p "$SHARED_TREE_TRANSCRIPTS/p/sess-A/subagents"
  printf '{"type":"assistant","isSidechain":true,"sessionId":"sess-A","timestamp":"%s","message":{"content":[{"type":"tool_use","id":"s1","name":"Edit","input":{"file_path":"%s"}}]}}\n' \
    "$(iso "$(date +%s)")" "$R/bin/tool" >"$SHARED_TREE_TRANSCRIPTS/p/sess-A/subagents/agent-x.jsonl"
  git add bin/tool
  CLAUDE_CODE_SESSION_ID=sess-A run "$CK"
  [ "$status" -eq 0 ]
}

@test "another session edited a file this commit does not stage → passes" {
  echo theirs >>README.md; edit_tool sess-B "$(date +%s)" "$R/README.md"
  echo mine >>bin/tool;    edit_tool sess-A "$(date +%s)" "$R/bin/tool"
  git add bin/tool
  CLAUDE_CODE_SESSION_ID=sess-A run "$CK"
  [ "$status" -eq 0 ]
}

@test "another session's edit is older than the file's last commit → passes" {
  edit_tool sess-B 1699999000 "$R/bin/tool"
  echo mine >>bin/tool; edit_tool sess-A "$(date +%s)" "$R/bin/tool"
  git add bin/tool
  CLAUDE_CODE_SESSION_ID=sess-A run "$CK"
  [ "$status" -eq 0 ]
}

@test "a Bash diff that names the file but whose command does not (a concurrent change) → passes" {
  echo theirs >>bin/tool; edit_bash sess-B "$(date +%s)" "$R/bin/tool" "bats tests/"
  git add bin/tool
  CLAUDE_CODE_SESSION_ID=sess-A run "$CK"
  [ "$status" -eq 0 ]
}

@test "SHARED_TREE_OK=1 overrides; no session id (a human) skips" {
  echo theirs >>bin/tool; edit_tool sess-B "$(date +%s)" "$R/bin/tool"
  git add bin/tool
  CLAUDE_CODE_SESSION_ID=sess-A SHARED_TREE_OK=1 run "$CK"
  [ "$status" -eq 0 ]
  run "$CK"
  [ "$status" -eq 0 ]
}

@test "SHARED_TREE_UNTIL replays a past commit: edits after it are ignored" {
  now=$(date +%s)
  echo theirs >>bin/tool; edit_tool sess-B "$now" "$R/bin/tool"
  git add bin/tool
  CLAUDE_CODE_SESSION_ID=sess-A SHARED_TREE_UNTIL=$((now - 10)) run "$CK"
  [ "$status" -eq 0 ]
  CLAUDE_CODE_SESSION_ID=sess-A SHARED_TREE_UNTIL=$((now + 10)) run "$CK"
  [ "$status" -eq 1 ]
}
