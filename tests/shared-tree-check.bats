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
  unset CLAUDE_CODE_SESSION_ID SHARED_TREE_SELF SHARED_TREE_OK SHARED_TREE_UNTIL CLAUDE_CONFIG_DIR \
    CODEX_THREAD_ID CODEX_HOME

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
  export SHARED_TREE_CODEX_TRANSCRIPTS="$T/codex"
  mkdir -p "$SHARED_TREE_CODEX_TRANSCRIPTS/2026/12/01"
  cd "$R"
}

iso() { date -u -r "$1" +%Y-%m-%dT%H:%M:%S.000Z 2>/dev/null || date -u -d "@$1" +%Y-%m-%dT%H:%M:%S.000Z; }

# edit_tool <session> <epoch> <abs path> [tool] — an Edit-family tool call in the session's transcript
edit_tool() {
  printf '{"type":"assistant","sessionId":"%s","timestamp":"%s","message":{"role":"assistant","content":[{"type":"tool_use","id":"t%s","name":"%s","input":{"file_path":"%s","old_string":"a","new_string":"b"}}]}}\n' \
    "$1" "$(iso "$2")" "$2" "${4:-Edit}" "$3" >>"$SHARED_TREE_TRANSCRIPTS/p/$1.jsonl"
}

# edit_bash <session> <epoch> <abs path[,abs path...]> <command> [cwd] — a Bash call whose recorded
# edit diff names the file(s); cwd (default the repo) is the session's cwd as each line records it
edit_bash() {
  local id="b$2$RANDOM" cwd="${5:-$R}" files="" f
  for f in ${3//,/ }; do files="$files${files:+,}{\"filePath\":\"$f\",\"hunks\":[]}"; done
  printf '{"type":"assistant","cwd":"%s","sessionId":"%s","timestamp":"%s","message":{"role":"assistant","content":[{"type":"tool_use","id":"%s","name":"Bash","input":{"command":"%s"}}]}}\n' \
    "$cwd" "$1" "$(iso "$2")" "$id" "$4" >>"$SHARED_TREE_TRANSCRIPTS/p/$1.jsonl"
  printf '{"type":"user","cwd":"%s","sessionId":"%s","timestamp":"%s","message":{"role":"user","content":[{"type":"tool_result","tool_use_id":"%s","content":"ok"}]},"toolUseResult":{"stdout":"","bashEditDiff":{"files":[%s]}}}\n' \
    "$cwd" "$1" "$(iso "$2")" "$id" "$files" >>"$SHARED_TREE_TRANSCRIPTS/p/$1.jsonl"
}

# codex_patch <thread> <epoch> <abs path> [status] [move_path] — a Codex apply_patch (FileChange item) in the thread's rollout
codex_patch() {
  local mv=null; [ -n "${5:-}" ] && mv="\"$5\""
  printf '{"timestamp":"%s","type":"event_msg","payload":{"type":"item_completed","thread_id":"%s","turn_id":"u1","item":{"type":"FileChange","id":"exec-%s","changes":{"%s":{"type":"update","unified_diff":"@@ -1 +1 @@\\n-a\\n+b\\n","move_path":%s}},"status":"%s","stdout":"Success."}}}\n' \
    "$(iso "$2")" "$1" "$2" "$3" "$mv" "${4:-completed}" >>"$SHARED_TREE_CODEX_TRANSCRIPTS/2026/12/01/rollout-$1.jsonl"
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

@test "a Bash call that cd-s into a scratchpad copy while another session edits the tree → passes (12-01)" {
  # Real 12-01 line: session B ran its sib-spawn timing from a worktree copy in its scratchpad
  # (cwd recorded as the shared tree, then `cd`). For 2.5 min, session A edited bin/sib and
  # tests/sib-spawn.bats in the shared tree; B's bashEditDiff recorded those files. B's command
  # names tests/sib-spawn.bats (the copy) and holds "sib" only inside that name.
  now=$(date +%s); W="$T/scratchpad/perf-wt"
  mkdir -p "$R/tests" "$W/tests/helpers" "$W/bin"
  echo mine >tests/sib-spawn.bats; echo mine >bin/sib
  edit_tool sess-A $((now - 200)) "$R/bin/sib"; edit_tool sess-A $((now - 190)) "$R/tests/sib-spawn.bats"
  edit_bash sess-B $((now - 60)) "$R/bin/sib,$R/tests/sib-spawn.bats" \
    "cd $W; bats --timing tests/sib-spawn.bats 2>&1 | grep -E '^ok' | sort -rn | head -15; cat tests/helpers/sleep-stub tests/helpers/cmux-stub | head -40; ls tests/helpers"
  # same shape with an absolute path to the copy, and a sed -i on the copy by relative name
  edit_bash sess-B $((now - 50)) "$R/bin/sib" "sed -i '' 's/a/b/' bin/sib" "$W"
  edit_bash sess-B $((now - 40)) "$R/bin/sib" "python3 -c \\\"open('$W/bin/sib','a').write('x')\\\""
  git add bin/sib tests/sib-spawn.bats
  CLAUDE_CODE_SESSION_ID=sess-A run "$CK"
  [ "$status" -eq 0 ]
}

@test "a Bash edit of the tree's file from another cwd still counts: cd into the tree, ../ path, absolute path" {
  now=$(date +%s); mkdir -p "$R/tests" "$T/elsewhere"
  echo theirs >>bin/tool
  edit_bash sess-B $((now - 30)) "$R/bin/tool" "cd $R && sed -i '' 's/a/b/' bin/tool" "$T/elsewhere"
  git add bin/tool
  CLAUDE_CODE_SESSION_ID=sess-A run "$CK"
  [ "$status" -eq 1 ]
  [[ "$output" == *"bin/tool: edited by session sess-B"* ]] || false
  rm "$SHARED_TREE_TRANSCRIPTS/p/sess-B.jsonl"
  edit_bash sess-C $((now - 20)) "$R/bin/tool" "perl -pi -e 's/a/b/' ../bin/tool" "$R/tests"
  CLAUDE_CODE_SESSION_ID=sess-A run "$CK"
  [[ "$output" == *"bin/tool: edited by session sess-C"* ]] || false
  edit_bash sess-D $((now - 10)) "$R/bin/tool" "echo x >>$R/bin/tool" "$T/elsewhere"
  CLAUDE_CODE_SESSION_ID=sess-A run "$CK"
  [[ "$output" == *"bin/tool: edited by session sess-D"* ]] || false
}

@test "real edits named indirectly still count: copy into the dir, a script's f-string path, a variable" {
  now=$(date +%s)
  echo theirs >>bin/tool; git add bin/tool
  edit_bash sess-B $((now - 30)) "$R/bin/tool" "cp $T/scratch/tool $R/bin/ && ls $R/bin" "$T/elsewhere"
  CLAUDE_CODE_SESSION_ID=sess-A run "$CK"
  [[ "$output" == *"bin/tool: edited by session sess-B"* ]] || false
  # a heredoc script run from the tree: its text (a cd inside a string) does not move the cwd
  edit_bash sess-C $((now - 20)) "$R/bin/tool" \
    "python3 - <<'EOF'\\nnote = 'run: cd /elsewhere'\\nfor s in ['tool']:\\n    p = f'bin/{s}'\\n    open(p, 'a').write('x')\\nEOF"
  CLAUDE_CODE_SESSION_ID=sess-A run "$CK"
  [[ "$output" == *"bin/tool: edited by session sess-C"* ]] || false
  edit_bash sess-D $((now - 10)) "$R/bin/tool" "B=$R/bin; sed -i '' 's/a/b/' \$B/tool" "$T/elsewhere"
  CLAUDE_CODE_SESSION_ID=sess-A run "$CK"
  [[ "$output" == *"bin/tool: edited by session sess-D"* ]] || false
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

@test "a Codex session's apply_patch rides along in a Claude session's commit → the pre-commit hook refuses it" {
  mkdir -p "$T/hooks"
  printf '#!/bin/sh\nexec "%s"\n' "$CK" >"$T/hooks/pre-commit"; chmod +x "$T/hooks/pre-commit"
  git config core.hooksPath "$T/hooks"
  now=$(date +%s)
  echo mine >>bin/tool;   edit_tool sess-A $((now - 60)) "$R/bin/tool"
  echo theirs >>bin/tool; codex_patch 01a2-codex-B $((now - 5)) "$R/bin/tool"
  git add bin/tool
  CLAUDE_CODE_SESSION_ID=sess-A run git commit -qm mine
  [ "$status" -ne 0 ]
  [[ "$output" == *"bin/tool: edited by session 01a2-codex-B"* ]] || false
  [[ "$output" == *"rollout-01a2-codex-B.jsonl"* ]] || false
  [ "$(git rev-list --count HEAD)" -eq 1 ]
}

@test "a Codex session committing: its own patches pass, another session's edit is blocked" {
  echo mine >>bin/tool; codex_patch 01a2-codex-A "$(date +%s)" "$R/bin/tool"
  git add bin/tool
  CODEX_THREAD_ID=01a2-codex-A run "$CK"
  [ "$status" -eq 0 ]
  # started from a Claude shell, it inherits that id too; both are self
  CLAUDE_CODE_SESSION_ID=sess-outer CODEX_THREAD_ID=01a2-codex-A run "$CK"
  [ "$status" -eq 0 ]
  echo theirs >>bin/tool; edit_tool sess-B "$(date +%s)" "$R/bin/tool"
  git add bin/tool
  CODEX_THREAD_ID=01a2-codex-A run "$CK"
  [ "$status" -eq 1 ]
  [[ "$output" == *"edited by session sess-B"* ]] || false
}

@test "a failed Codex patch, or one on another file → passes; a rename onto a staged file → blocked" {
  now=$(date +%s)
  codex_patch 01a2-codex-B "$now" "$R/bin/tool" failed
  codex_patch 01a2-codex-B "$now" "$R/README.md"
  echo mine >>bin/tool
  git add bin/tool
  CLAUDE_CODE_SESSION_ID=sess-A run "$CK"
  [ "$status" -eq 0 ]
  codex_patch 01a2-codex-B "$now" "$R/bin/old" completed "$R/bin/tool"
  CLAUDE_CODE_SESSION_ID=sess-A run "$CK"
  [ "$status" -eq 1 ]
  [[ "$output" == *"bin/tool: edited by session 01a2-codex-B"* ]] || false
}

# edit_bash_at <session> <start epoch> <end epoch> <abs path[,...]> <command> [cwd] — a Bash call that ran
# from start to end (the tool_use line is stamped at start + 14 ms, its result at end)
edit_bash_at() {
  local id="g$2$RANDOM" cwd="${6:-$R}" files="" f
  for f in ${4//,/ }; do files="$files${files:+,}{\"filePath\":\"$f\",\"hunks\":[]}"; done
  printf '{"type":"assistant","cwd":"%s","sessionId":"%s","timestamp":"%s","message":{"role":"assistant","content":[{"type":"tool_use","id":"%s","name":"Bash","input":{"command":"%s"}}]}}\n' \
    "$cwd" "$1" "$(iso "$2" | sed 's/\.000Z$/.014Z/')" "$id" "$5" >>"$SHARED_TREE_TRANSCRIPTS/p/$1.jsonl"
  printf '{"type":"user","cwd":"%s","sessionId":"%s","timestamp":"%s","message":{"role":"user","content":[{"type":"tool_result","tool_use_id":"%s","content":"ok"}]},"toolUseResult":{"stdout":"","bashEditDiff":{"files":[%s]}}}\n' \
    "$cwd" "$1" "$(iso "$3")" "$id" "$files" >>"$SHARED_TREE_TRANSCRIPTS/p/$1.jsonl"
}

@test "another session's git stash pop / revert --no-commit, which names no file, rides along → the pre-commit hook refuses it" {
  mkdir -p "$T/hooks"
  printf '#!/bin/sh\nexec "%s"\n' "$CK" >"$T/hooks/pre-commit"; chmod +x "$T/hooks/pre-commit"
  git config core.hooksPath "$T/hooks"
  now=$(date +%s)
  echo mine >>bin/tool;   edit_tool sess-A $((now - 60)) "$R/bin/tool"
  echo theirs >>bin/tool; edit_bash sess-B $((now - 5)) "$R/bin/tool" "git stash pop && git status --short"
  git add bin/tool
  CLAUDE_CODE_SESSION_ID=sess-A run git commit -qm mine
  [ "$status" -ne 0 ]
  [[ "$output" == *"bin/tool: edited by session sess-B"* ]] || false
  [ "$(git rev-list --count HEAD)" -eq 1 ]
  # same with git -C from elsewhere, and a revert --no-commit after a cd
  rm "$SHARED_TREE_TRANSCRIPTS/p/sess-B.jsonl"; mkdir -p "$T/elsewhere"
  edit_bash sess-C $((now - 4)) "$R/bin/tool" "git -C $R revert --no-commit HEAD~1" "$T/elsewhere"
  CLAUDE_CODE_SESSION_ID=sess-A run "$CK"
  [[ "$output" == *"bin/tool: edited by session sess-C"* ]] || false
  edit_bash sess-D $((now - 3)) "$R/bin/tool" "cd $R && git checkout HEAD~3 -- bin" "$T/elsewhere"
  CLAUDE_CODE_SESSION_ID=sess-A run "$CK"
  [[ "$output" == *"bin/tool: edited by session sess-D"* ]] || false
}

@test "git operations that are not another session's uncommitted content → pass" {
  now=$(date +%s); mkdir -p "$T/elsewhere"
  echo mine >>bin/tool; edit_tool sess-A $((now - 60)) "$R/bin/tool"
  # resets to HEAD / moves HEAD / reads only
  edit_bash sess-B $((now - 9)) "$R/bin/tool" "git stash && git checkout -- .; git restore bin"
  edit_bash sess-B $((now - 8)) "$R/bin/tool" "git pull --ff-only && git rebase origin/main; git switch main; git checkout main"
  edit_bash sess-B $((now - 7)) "$R/bin/tool" "git apply --check x.diff; git log --oneline; git status"
  # a branch switch with a redirect; git text inside a quoted argument (a sed script)
  edit_bash sess-B $((now - 7)) "$R/bin/tool" "git checkout -q main 2>/dev/null; git checkout main >/dev/null 2>&1"
  edit_bash sess-B $((now - 7)) "$R/bin/tool" "sed -i '' 's|git stash \\\\&\\\\& git checkout x y|z|' notes.md"
  # the git text sits in a heredoc body (a script's text), not shell
  edit_bash sess-B $((now - 6)) "$R/bin/tool" "cat >notes.md <<'EOF'\\nthen run: git stash pop\\nEOF"
  git add bin/tool
  CLAUDE_CODE_SESSION_ID=sess-A run "$CK"
  [ "$status" -eq 0 ]
}

@test "a git operation in another tree (a scratchpad worktree, or one nested in this tree) → passes (12-01 shape)" {
  now=$(date +%s)
  W="$T/scratchpad/merge-wt"; git worktree add -q --detach "$W" HEAD
  N="$R/.claude/worktrees/x"; mkdir -p "$R/.claude/worktrees"; git worktree add -q --detach "$N" HEAD
  echo mine >>bin/tool; edit_tool sess-A $((now - 60)) "$R/bin/tool"
  edit_bash sess-B $((now - 9)) "$R/bin/tool" "cd $R && WT=$W && cd \\\"\$WT\\\" && git stash pop"
  edit_bash sess-B $((now - 8)) "$R/bin/tool" "git -C $W cherry-pick -n abc123"
  edit_bash sess-B $((now - 7)) "$R/bin/tool" "git revert --no-commit HEAD" "$N"
  edit_bash sess-B $((now - 6)) "$R/bin/tool" "git stash pop" "$T/gone"
  git add bin/tool
  CLAUDE_CODE_SESSION_ID=sess-A run "$CK"
  [ "$status" -eq 0 ]
}

@test "a revert or cherry-pick that commits its own result → passes; one stopped on a conflict → blocked" {
  now=$(date +%s)
  # B's revert ran from now-3 to now-1 and committed bin/tool at now-2
  echo reverted >>bin/tool
  GIT_COMMITTER_DATE="@$((now - 2)) +0000" GIT_AUTHOR_DATE="@$((now - 2)) +0000" git commit -qam revert
  edit_bash_at sess-B $((now - 3)) $((now - 1)) "$R/bin/tool" "git revert --no-edit HEAD~1"
  echo mine >>bin/tool; edit_tool sess-A "$now" "$R/bin/tool"
  git add bin/tool
  CLAUDE_CODE_SESSION_ID=sess-A run "$CK"
  [ "$status" -eq 0 ]
  # a cherry-pick that stopped on a conflict leaves its content uncommitted
  edit_bash_at sess-C $((now - 1)) "$now" "$R/bin/tool" "git cherry-pick def456 2>&1 | tail -3"
  CLAUDE_CODE_SESSION_ID=sess-A run "$CK"
  [ "$status" -eq 1 ]
  [[ "$output" == *"bin/tool: edited by session sess-C"* ]] || false
}

@test "a Bash call that edits a file and commits it in the same command → its result time does not count (12-01)" {
  # Real 12-01 line: `sed -i ... bin/shared-tree-check && git commit --only ...` started at
  # 20:55:57.014, committed at 20:55:57 (git keeps whole seconds) and recorded its result at 20:55:59.
  now=$(date +%s)
  echo fixed >>bin/tool
  GIT_COMMITTER_DATE="@$((now - 3)) +0000" GIT_AUTHOR_DATE="@$((now - 3)) +0000" git commit -qam fix
  edit_bash_at sess-B $((now - 3)) "$now" "$R/bin/tool" "sed -i '' 's/a/b/' bin/tool && git commit --only bin/tool -qm fix"
  echo mine >>bin/tool; edit_tool sess-A "$now" "$R/bin/tool"
  git add bin/tool
  CLAUDE_CODE_SESSION_ID=sess-A run "$CK"
  [ "$status" -eq 0 ]
  # without a commit in the command, the same edit still counts
  edit_bash_at sess-C $((now - 3)) "$now" "$R/bin/tool" "sed -i '' 's/a/b/' bin/tool"
  CLAUDE_CODE_SESSION_ID=sess-A run "$CK"
  [ "$status" -eq 1 ]
  [[ "$output" == *"bin/tool: edited by session sess-C"* ]] || false
}

@test "a promotion already committed its README change before returning → a later own edit passes" {
  now=$(date +%s)
  echo promoted >>README.md
  GIT_COMMITTER_DATE="@$((now - 7)) +0000" GIT_AUTHOR_DATE="@$((now - 7)) +0000" git commit -qam promoted
  edit_bash_at sess-B $((now - 8)) "$now" "$R/README.md" \
    "cd $R; agent-promote.sh docs-worker --yes --message \\\"docs: refresh README.md\\\" 2>&1 | tail -15; git status --short"
  [ -z "$(git status --short)" ]
  printf 'my first line\nmy second line\n' >>README.md
  codex_patch codex-A $((now + 1)) "$R/README.md"
  git add README.md
  CODEX_THREAD_ID=codex-A run "$CK"
  [ "$status" -eq 0 ]
}

@test "a promotion that leaves changes uncommitted is blocked even without a filename in its command" {
  now=$(date +%s)
  echo theirs >>README.md
  edit_bash_at sess-B $((now - 8)) "$now" "$R/README.md" \
    "agent-promote.sh docs-worker --yes"
  git add README.md
  CODEX_THREAD_ID=codex-A run "$CK"
  [ "$status" -eq 1 ]
  [[ "$output" == *"README.md: edited by session sess-B"* ]] || false
}

# edit_bash_stdin <session> <epoch> <abs path[,...]> [cwd] — edit_bash with the command text read
# verbatim from stdin (quotes, newlines and $(...) kept as the transcript holds them)
edit_bash_stdin() {
  python3 -I - "$1" "$(iso "$2")" "$3" "${4:-$R}" "$SHARED_TREE_TRANSCRIPTS/p/$1.jsonl" "$(cat)" <<'PY'
import json, sys
sid, ts, files, cwd, out, cmd = sys.argv[1:]
tid = "m" + ts
use = {"type": "assistant", "cwd": cwd, "sessionId": sid, "timestamp": ts, "message": {"role": "assistant",
       "content": [{"type": "tool_use", "id": tid, "name": "Bash", "input": {"command": cmd}}]}}
res = {"type": "user", "cwd": cwd, "sessionId": sid, "timestamp": ts, "message": {"role": "user",
       "content": [{"type": "tool_result", "tool_use_id": tid, "content": "ok"}]},
       "toolUseResult": {"stdout": "", "bashEditDiff": {"files": [{"filePath": f, "hunks": []} for f in files.split(",")]}}}
with open(out, "a") as fh:
    fh.write(json.dumps(use) + "\n" + json.dumps(res) + "\n")
PY
}

@test "a Bash call that only sends a message naming tree files → passes; a real edit next to a message still counts (12-01)" {
  # Real 12-01 line (shortened): session B wrote a message into its scratchpad with
  # `cat > port.md <<'EOF'` and sent it with sib send. The text names tests/brief-report.bats,
  # and holds "cmux" and "brief" as prose words. Meanwhile session A edited cmux/brief and
  # tests/brief-report.bats; B's bashEditDiff recorded them.
  now=$(date +%s); S="$T/scratchpad"; mkdir -p "$S" "$R/cmux" "$R/tests"
  echo mine >cmux/brief; echo mine >tests/brief-report.bats
  edit_tool sess-A $((now - 300)) "$R/cmux/brief"; edit_tool sess-A $((now - 290)) "$R/tests/brief-report.bats"
  sed "s|@S@|$S|g" <<'CMD' | edit_bash_stdin sess-B $((now - 60)) "$R/cmux/brief,$R/tests/brief-report.bats"
cat > @S@/port.md <<'EOF'
SYNTHESIS: your branch is the merge base. Then fix/port these, each with a bats test:
3. `brief report` from stdin keeps the text exactly; a missing cmux executable still writes the ledger record.
4. Field lint: separators: ` / `, `|`, `·`, bullets `-`/`*`, bold `**x:**`, any case.
8. Port from Codex: XDG_DATA_HOME in tests/brief-report.bats setup; a bridge in orch.md itself.
EOF
sib send desk-jira-slots-claude "$(cat @S@/port.md)" 2>&1 | tail -1
sib send desk-jira-slots-codex "SYNTHESIS: stop work; fixes to cmux/brief and tests/brief-report.bats are ported there." 2>&1 | tail -1
CMD
  # the other senders and echo/printf into a non-tree file
  edit_bash_stdin sess-B $((now - 50)) "$R/cmux/brief" <<'CMD'
brief report "done-report: ready — did: cmux/brief fix" && echo 'see cmux/brief' >>/dev/null; printf '%s\n' "cmux/brief" > notes.txt
CMD
  git add cmux/brief tests/brief-report.bats
  CLAUDE_CODE_SESSION_ID=sess-A run "$CK"
  [ "$status" -eq 0 ]
  # a message next to a real edit, a heredoc script, a redirect into the file, $(...) in a message
  edit_bash_stdin sess-C $((now - 40)) "$R/cmux/brief" <<'CMD'
sib send x "fixing cmux/brief now"; sed -i '' 's/a/b/' cmux/brief
CMD
  edit_bash_stdin sess-D $((now - 30)) "$R/tests/brief-report.bats" <<'CMD'
echo "line" > "tests/brief-report.bats"
CMD
  edit_bash_stdin sess-E $((now - 20)) "$R/cmux/brief" <<'CMD'
cat <<'EOF' | python3
open('cmux/brief', 'a').write('x')
EOF
CMD
  edit_bash_stdin sess-F $((now - 10)) "$R/cmux/brief" <<'CMD'
echo "$(sed -i '' 's/a/b/' cmux/brief)"
CMD
  CLAUDE_CODE_SESSION_ID=sess-A run "$CK"
  [ "$status" -eq 1 ]
  [[ "$output" == *"cmux/brief: edited by session sess-C"* ]] || false
  [[ "$output" == *"tests/brief-report.bats: edited by session sess-D"* ]] || false
  [[ "$output" == *"cmux/brief: edited by session sess-E"* ]] || false
  [[ "$output" == *"cmux/brief: edited by session sess-F"* ]] || false
  [[ "$output" != *"sess-B"* ]] || false
}
