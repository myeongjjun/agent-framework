#!/usr/bin/env bats
# l1-leak-check — words from the local profile (Ask-first areas, lower-layer repo/agent/skill names)
# must not reach L1 (architecture-l1-environment-neutral.R1, architecture-l1-environment-neutral.R3,
# architecture-l1-environment-neutral.R4). Fake names only (R5).

LC="$BATS_TEST_DIRNAME/../bin/l1-leak-check"

setup() {
  T="$BATS_TEST_TMPDIR"
  export HOME="$T/home" GIT_CONFIG_GLOBAL="$T/gitconfig" GIT_CONFIG_NOSYSTEM=1
  mkdir -p "$HOME"
  git config --file "$GIT_CONFIG_GLOBAL" user.name t
  git config --file "$GIT_CONFIG_GLOBAL" user.email t@example.com
  git config --file "$GIT_CONFIG_GLOBAL" init.defaultBranch main
  git config --file "$GIT_CONFIG_GLOBAL" core.hooksPath /dev/null

  # lower layer: a persona repo with its own agents and skills
  L2="$HOME/persona-ws"
  mkdir -p "$L2/agents" "$L2/skills/widget-tune" "$L2/skills/standup" "$L2/skills/dispatch"
  git -C "$L2" init -q
  printf -- '---\nname: acme-reviewer\n---\n' >"$L2/agents/acme-reviewer.md"
  echo readme >"$L2/agents/README.md"

  # the local profile
  export L1_LEAK_PROFILE="$T/orch-local.md"
  cat >"$L1_LEAK_PROFILE" <<'EOF'
## Approvals
- Ask-first areas (these override Do it, then report):
  - Widgetdb: any task about Widgetdb (the skills `wdb-ops`, `widgetdb-*`). Ask the user in `결정 필요` first.

## Agent calls
- Layer drift checker
  - when: the session's commits touch a file two layers have by name; layers: `~/l1`, `~/persona-ws`
  - place: completion review
  - text: Before this session is closed, call the agent `acme-drift` on your commits and report its result.
  - score: acme-drift: corrected if the user corrected the result, otherwise ok if done_when passed, else miss
EOF

  # L1: a repo with an upstream base
  L1="$HOME/l1"
  mkdir -p "$L1/agents" "$L1/skills/dispatch"
  git init -q --bare "$T/origin.git"
  git -C "$L1" init -q
  git -C "$L1" remote add origin "$T/origin.git"
  echo '- put open questions under 결정 필요.' >"$L1/agents/orch.md"
  echo 'a daily standup is a ritual' >"$L1/README.md"
  echo dispatch >"$L1/skills/dispatch/SKILL.md"
  git -C "$L1" add -A && git -C "$L1" commit -qm base
  git -C "$L1" push -q origin main 2>/dev/null
  git -C "$L1" fetch -q origin
  cd "$L1"
}

commit() { # commit <file> <line> [message]
  printf '%s\n' "$2" >>"$1"
  git add -A && git commit -qm "${3:-change}"
}

@test "words: built from Ask-first areas and the lower-layer repo, minus L1's own names and desk vocabulary" {
  run "$LC" --words
  [ "$status" -eq 0 ]
  [[ "$output" == *$'Widgetdb\task-first:Widgetdb'* ]] || false
  [[ "$output" == *$'wdb-ops\task-first:Widgetdb'* ]] || false
  [[ "$output" == *$'widgetdb\t'* || "$output" == *$'Widgetdb\t'* ]] || false
  [[ "$output" == *$'persona-ws\tl2-repo:persona-ws'* ]] || false
  [[ "$output" == *$'acme-reviewer\tl2-agent:persona-ws'* ]] || false
  [[ "$output" == *$'widget-tune\tl2-skill:persona-ws'* ]] || false
  [[ "$output" == *$'standup\tl2-skill:persona-ws'* ]] || false
  [[ "$output" != *"결정 필요"* ]] || false      # the L1 desk definition uses it
  [[ "$output" != *"dispatch"* ]] || false       # L1 has that skill too
  [[ "$output" != *"README"* ]]
}

@test "words: only the scope sentence of an Ask-first line gives words; the procedure and quotes after it do not" {
  cat >"$L1_LEAK_PROFILE" <<'EOF'
- Ask-first areas (these override Do it, then report):
  - Widgetdb: any task about Widgetdb (the skills `wdb-ops`. `widgetdb-*`). Ask the user in `intake-queue` first; the user said `spin-up`.
EOF
  run "$LC" --words
  [ "$status" -eq 0 ]
  [[ "$output" == *$'wdb-ops\task-first:Widgetdb'* ]] || false   # a period inside parentheses does not end the sentence
  [[ "$output" != *"intake-queue"* ]] || false
  [[ "$output" != *"spin-up"* ]]
}

@test "range: a leak in an added line fails with commit, file:line, word and the line" {
  commit README.md 'context'
  commit docs.md 'run /acme-reviewer on the diff'
  sha="$(git rev-parse --short=9 HEAD)"
  run "$LC"
  [ "$status" -eq 1 ]
  [[ "$output" == *"$sha docs.md:1: [acme-reviewer] run /acme-reviewer on the diff"* ]] || false
  [[ "$output" == *"origin/main..HEAD: 2 commit(s), 1 hit(s)"* ]]
}

@test "range: line numbers follow the hunk header" {
  printf 'one\ntwo\nthree\n' >notes.md && git add -A && git commit -qm n && git push -q origin main 2>/dev/null
  printf 'one\ntwo\nthree\nsee ~/persona-ws/skills\n' >notes.md && git add -A && git commit -qm m
  run "$LC"
  [ "$status" -eq 1 ]
  [[ "$output" == *"notes.md:4: [persona-ws] see ~/persona-ws/skills"* ]]
}

@test "range: commit messages and file paths are checked" {
  commit a.md 'neutral' 'feat: wire Widgetdb disk moves'
  mkdir -p tools && echo x >tools/widget-tune.sh && git add -A && git commit -qm neutral
  run "$LC"
  [ "$status" -eq 1 ]
  [[ "$output" == *"message: [Widgetdb] feat: wire Widgetdb disk moves"* ]] || false
  [[ "$output" == *"path: [widget-tune] tools/widget-tune.sh"* ]]
}

@test "range: Korean words and case-insensitive matches" {
  sed -i.bak 's/`widgetdb-\*`)/`widgetdb-*`; also `위젯디비`)/' "$L1_LEAK_PROFILE"
  commit a.md '위젯디비 클러스터를 본다'
  commit b.md 'WIDGETDB schema'
  run "$LC"
  [ "$status" -eq 1 ]
  [[ "$output" == *"[위젯디비]"* ]] || false
  [[ "$output" == *"[Widgetdb] WIDGETDB schema"* ]]
}

@test "range: a plain-word skill name counts only where it is a name" {
  commit a.md 'every daily standup is short'
  run "$LC"
  [ "$status" -eq 0 ]
  commit a.md 'then run /standup'
  run "$LC"
  [ "$status" -eq 1 ]
  [[ "$output" == *"[standup] then run /standup"* ]]
}

@test "range: a removed leak and a clean range pass" {
  commit a.md 'neutral text'
  run "$LC"
  [ "$status" -eq 0 ]
  [[ "$output" == *"1 commit(s), 0 hit(s)"* ]] || false
  echo 'wdb-ops note' >>README.md && git add -A && git commit -qm x && git push -q origin main 2>/dev/null
  sed -i.bak '/wdb-ops/d' README.md && rm README.md.bak && git add -A && git commit -qm "drop it"
  run "$LC"
  [ "$status" -eq 0 ]
}

@test "range: an explicit range and a single base are accepted" {
  base="$(git rev-parse HEAD)"
  commit a.md 'acme-reviewer'
  commit b.md 'neutral'
  run "$LC" "$base"
  [ "$status" -eq 1 ]
  run "$LC" "HEAD~1..HEAD"
  [ "$status" -eq 0 ]
}

@test "tree: every tracked file is scanned with file:line" {
  commit docs.md 'neutral'
  commit docs.md 'ask in wdb-ops'
  run "$LC" --tree
  [ "$status" -eq 1 ]
  [[ "$output" == *"docs.md:2: [wdb-ops] ask in wdb-ops"* ]]
}

@test "a worktree of L1 under another folder name does not take the main checkout for a lower layer" {
  git worktree add -q "$T/wt-other" -b wt-other
  cd "$T/wt-other"
  run "$LC" --words
  [ "$status" -eq 0 ]
  [[ "$output" != *"l2-repo:l1"* ]] || false
  [[ "$output" == *$'persona-ws\tl2-repo:persona-ws'* ]] || false
  echo 'the l1 repo' >notes.md && git add notes.md && git commit -qm 'name l1'
  run "$LC" --tree
  [ "$status" -eq 0 ]
}

@test "L1_LEAK_L2 replaces the repos read from the profile" {
  export L1_LEAK_L2=""
  run "$LC" --words
  [[ "$output" != *"persona-ws"* ]] || false
  [[ "$output" == *"wdb-ops"* ]]
}

@test "no profile: warns and passes (nothing local to leak)" {
  export L1_LEAK_PROFILE="$T/missing.md"
  commit a.md 'acme-reviewer'
  run "$LC"
  [ "$status" -eq 0 ]
  [[ "$output" == *"no words derived"* ]]
}

@test "the word list is not stored in the tool" {
  ! grep -qiE 'widgetdb|persona-ws' "$LC"
}
