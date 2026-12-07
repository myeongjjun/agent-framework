#!/usr/bin/env bats
# l1-leak-check — words from the local profile (Ask-first areas, lower-layer repo/agent/skill names)
# must not reach L1 (architecture-l1-environment-neutral.R1, architecture-l1-environment-neutral.R3,
# architecture-l1-environment-neutral.R4). Fake names only (R5).

LC="$BATS_TEST_DIRNAME/../bin/l1-leak-check"

setup() {
  T="$BATS_TEST_TMPDIR"
  export HOME="$T/home" GIT_CONFIG_GLOBAL="$T/gitconfig" GIT_CONFIG_NOSYSTEM=1
  mkdir -p "$HOME"
  # Never query the developer's desktop from a fixture home.
  mkdir -p "$T/bin"
  export PATH="$T/bin:$PATH"
  # The stub is instant; a loaded parallel run can still delay its start past the 2s default.
  export L1_LEAK_CMUX_TIMEOUT=30
  cat >"$T/bin/cmux" <<'EOF'
#!/bin/sh
case "$*" in
  list-windows) echo '0: fixture-window' ;;
  'rpc workspace.list '*) if [ -n "$TEST_WORKSPACES" ]; then printf '%s\n' "$TEST_WORKSPACES"; else echo '{"workspaces":[]}'; fi ;;
  'rpc surface.list '*) if [ -n "$TEST_SURFACES" ]; then printf '%s\n' "$TEST_SURFACES"; else echo '{"surfaces":[]}'; fi ;;
esac
EOF
  chmod +x "$T/bin/cmux"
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

@test "regression: area-only sibling repo and a live workspace title leak into code and message" {
  mkdir -p "$HOME/personal/shell-vault"
  git -C "$HOME/personal/shell-vault" init -q
  printf '## A. Tools\n### Scope\n- Covers: `~/personal/shell-vault`\n' >"$T/orch-areas.md"
  export TEST_WORKSPACES='{"workspaces":[{"id":"board","title":"📈 위젯 현황"}]}'
  commit sidebar.js '// shell-vault updates the "📈 위젯 현황" workspace.' \
    'Show the "📈 위젯 현황" workspace maintained by shell-vault.'
  run "$LC"
  [ "$status" -eq 1 ]
  [[ "$output" == *"message: [shell-vault, 📈 위젯 현황]"* ]] || false
  [[ "$output" == *"sidebar.js:1: [shell-vault, 📈 위젯 현황]"* ]] || false
  run "$LC" --tree
  [ "$status" -eq 1 ]
  [[ "$output" == *"sidebar.js:1: [shell-vault, 📈 위젯 현황]"* ]]
}

@test "machine: sibling repos and pane titles are derived without profile references" {
  mkdir -p "$HOME/shell-vault"
  git -C "$HOME/shell-vault" init -q
  export TEST_WORKSPACES='{"workspaces":[{"id":"board","title":"Terminal"}]}'
  export TEST_SURFACES='{"surfaces":[{"title":"위젯 재고 점검"}]}'
  commit sidebar.js 'shell-vault: 위젯 재고 점검'
  run "$LC" --tree
  [ "$status" -eq 1 ]
  [[ "$output" == *"[shell-vault, 위젯 재고 점검]"* ]]
}

@test "titles: whole phrases are checked without splitting format examples or fake fixtures" {
  export TEST_WORKSPACES='{"workspaces":[{"id":"board","title":"📈 위젯 현황"},{"id":"two","title":"standup"}]}'
  commit examples.md 'Workspace format: 📈 <title>. Fake fixture: 📈 가상 현황. A daily standup is short.'
  run "$LC" --tree
  [ "$status" -eq 0 ]
  commit examples.md 'Select the "standup" workspace.'
  run "$LC"
  [ "$status" -eq 1 ]
  [[ "$output" == *'[standup] Select the "standup" workspace.'* ]]
}

@test "cmux failure warns but still checks profile names" {
  printf '#!/bin/sh\necho unavailable >&2\nexit 1\n' >"$T/bin/cmux"
  commit a.md 'persona-ws'
  run "$LC" --tree
  [ "$status" -eq 1 ]
  [[ "$output" == *"cmux titles unavailable"* ]] || false
  [[ "$output" == *"[persona-ws]"* ]]
}

@test "a cmux call past L1_LEAK_CMUX_TIMEOUT warns and still checks profile names" {
  printf '#!/bin/sh\nsleep 3\n' >"$T/bin/cmux"
  export L1_LEAK_CMUX_TIMEOUT=0.3
  commit a.md 'persona-ws'
  run "$LC" --tree
  [ "$status" -eq 1 ]
  [[ "$output" == *"cmux titles unavailable or incomplete (TimeoutExpired)"* ]] || false
  [[ "$output" == *"[persona-ws]"* ]]
}

@test "repo discovery excludes public desk tools, nonexistent examples and non-repository siblings" {
  # A containing repo is not a sibling checkout just because an ordinary folder exists.
  git -C "$HOME" init -q
  mkdir -p "$HOME/plain-folder" "$HOME/desktool/skills/public-skill"
  git -C "$HOME/desktool" init -q
  echo 'desktool is a public desktop tool' >>agents/orch.md
  git add agents/orch.md && git commit -qm vocabulary && git push -q origin main 2>/dev/null
  printf '\n- Example: `~/absent/placeholder`\n' >>"$L1_LEAK_PROFILE"
  commit examples.md 'desktool public-skill home plain-folder placeholder'
  run "$LC" --tree
  [ "$status" -eq 0 ]
}

@test "area profile resolves absolute file paths within a linked lower-layer worktree" {
  git -C "$L2" add -A && git -C "$L2" commit -qm base
  git -C "$L2" worktree add -q "$T/persona-copy" -b copy
  export L1_LEAK_AREAS="$T/custom-areas.md"
  printf -- '- Covers: `%s/agents/acme-reviewer.md`\n' "$T/persona-copy" >"$L1_LEAK_AREAS"
  run "$LC" --words
  [ "$status" -eq 0 ]
  [[ "$output" == *$'persona-copy\tl2-repo:persona-copy'* ]]
}

@test "a title in the commit message alone is checked only inside the requested range" {
  export TEST_WORKSPACES='{"workspaces":[{"id":"board","title":"📈 위젯 현황"}]}'
  commit a.md 'neutral' 'Show 📈 위젯 현황'
  commit b.md 'still neutral'
  run "$LC" HEAD~2..HEAD
  [ "$status" -eq 1 ]
  [[ "$output" == *"message: [📈 위젯 현황]"* ]] || false
  run "$LC" HEAD~1..HEAD
  [ "$status" -eq 0 ]
  run "$LC" --tree
  [ "$status" -eq 0 ]
}

@test "a plain sibling name needs name syntax until a profile references the repo" {
  mkdir -p "$HOME/widget"
  git -C "$HOME/widget" init -q
  commit examples.md 'A widget is a generic example.'
  run "$LC" --tree
  [ "$status" -eq 0 ]
  commit examples.md 'Use ~/widget/config.'
  run "$LC" --tree
  [ "$status" -eq 1 ]
  printf -- '- Covers: `~/widget`\n' >"$T/orch-areas.md"
  run "$LC" --tree
  [ "$status" -eq 1 ]
  [[ "$output" == *"[widget] A widget is a generic example."* ]]
}
