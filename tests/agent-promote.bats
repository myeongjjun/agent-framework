#!/usr/bin/env bats
#
# Coverage for bin/agent-promote.sh.
# Each test builds a throwaway base repo + a sib-style worker worktree
# (branch sib/<slug>, checkout under ~/.local/share/sib/worktrees/) in a
# temp dir.

setup() {
  SCRIPT="${BATS_TEST_DIRNAME}/../bin/agent-promote.sh"
  TEST_ROOT="$(mktemp -d "${TMPDIR:-/tmp}/agent-promote-test.XXXXXX")"

  export HOME="${TEST_ROOT}/home"
  export GIT_CONFIG_GLOBAL="${TEST_ROOT}/gitconfig"
  export GIT_CONFIG_SYSTEM="/dev/null"
  mkdir -p "$HOME"
  cat >"$GIT_CONFIG_GLOBAL" <<'CFG'
[user]
  name = test
  email = test@example.com
[init]
  defaultBranch = main
[commit]
  gpgsign = false
[advice]
  detachedHead = false
CFG
}

teardown() {
  rm -rf "$TEST_ROOT"
}

make_base_repo() {
  local repo="${TEST_ROOT}/base"
  git init -q -b main "$repo"
  ( cd "$repo" \
      && echo "base" >README.md \
      && git add README.md \
      && git commit -q -m "initial" )
  printf '%s' "$repo"
}

# add_worker_branch <base_repo> <worker_slug>
# Mirrors `sib spawn --worktree`: branch sib/<slug>, worktree at
# ~/.local/share/sib/worktrees/<repo>-<slug>.
add_worker_branch() {
  local repo="$1" slug="$2"
  local branch="sib/${slug}"
  local wt="${HOME}/.local/share/sib/worktrees/$(basename "$repo")-${slug}"
  mkdir -p "$(dirname "$wt")"
  git -C "$repo" worktree add -q -b "$branch" "$wt"
  printf '%s' "$wt"
}

make_wip_commit() {
  local wt="$1" slug="$2" turn="$3"
  echo "content $turn" >"${wt}/file${turn}.txt"
  git -C "$wt" add -A
  git -C "$wt" commit -q -m "wip(${slug}): turn ${turn}"
}

install_merge_hooks() {
  local base="$1" hooks="$TEST_ROOT/hooks with spaces" name
  mkdir -p "$hooks"
  git -C "$base" config core.hooksPath "../hooks with spaces"
  cat >"$hooks/post-merge" <<'HOOK'
#!/bin/sh
printf '%s\n' "$1" >> "$HOME/deploy-log"
HOOK
  # A validation hook which locates a helper relative to its real path.
  echo 'echo checked >> "$HOME/check-log"' > "$hooks/check.sh"
  for name in pre-commit pre-merge-commit; do
    printf '%s\n' '#!/bin/sh' '. "$(dirname "$0")/check.sh"' > "$hooks/$name"
  done
  chmod +x "$hooks/post-merge" "$hooks/pre-commit" "$hooks/pre-merge-commit"
}

@test "--help describes the post-merge effect of --no-deploy" {
  run bash "$SCRIPT" --help
  [ "$status" -eq 0 ]
  [[ "$output" == *'--no-deploy           Skip post-merge hooks for this promotion; deploy after approval'* ]]
}

@test "--no-deploy squash skips deployment once, preserves validation and subsequent ordinary deploys" {
  base="$(make_base_repo)"
  wt="$(add_worker_branch "$base" first)"
  make_wip_commit "$wt" first 1
  install_merge_hooks "$base"
  cd "$base"
  run bash "$SCRIPT" first --no-deploy --yes
  [ "$status" -eq 0 ]
  [ "$(grep -Fxc 'Deploy skipped (--no-deploy). Run deployment after approval.' <<< "$output")" = 1 ]
  [ ! -e "$HOME/deploy-log" ]
  grep -qx checked "$HOME/check-log"
  [ "$(git rev-list --count HEAD)" -eq 2 ]
  [ "$(git config core.hooksPath)" = "../hooks with spaces" ]
  wt="$(add_worker_branch "$base" second)"
  make_wip_commit "$wt" second 2
  run bash "$SCRIPT" second --yes
  [ "$status" -eq 0 ]
  [ "$(cat "$HOME/deploy-log")" = "1" ]
}

@test "an agent definition under committee evaluation is not deployed by default; --deploy runs the hooks" {
  base="$(make_base_repo)"
  export AGENT_PROMOTE_ROSTER="$TEST_ROOT/roster.md"
  printf '%s\n' '## Log' \
    '- 12-01 | tidy | evaluate | approve · hire 4 · revise 2 · reject 0 of 6 counted | ref:eval-1' \
    '- 12-02 | tidy | evaluate | revise · hire 2 · revise 4 · reject 0 of 6 counted | ref:eval-2' \
    '- 12-02 | other | evaluate | approve · hire 5 | ref:eval-3' >"$AGENT_PROMOTE_ROSTER"
  install_merge_hooks "$base"
  wt="$(add_worker_branch "$base" rev)"
  mkdir -p "$wt/agents" && echo draft >"$wt/agents/tidy.md"
  git -C "$wt" add -A && git -C "$wt" commit -q -m "feat: tidy r2"
  cd "$base"
  run bash "$SCRIPT" rev --yes
  [ "$status" -eq 0 ]
  [[ "$output" == *"agents/tidy.md (last evaluate: revise, ref:eval-2)"* ]] || false
  [[ "$output" == *"Deploy skipped: an agent definition under committee evaluation changed."* ]] || false
  [ ! -e "$HOME/deploy-log" ]
  grep -qx checked "$HOME/check-log"
  # --deploy: the user approved; hooks run
  wt="$(add_worker_branch "$base" rev2)"
  mkdir -p "$wt/agents" && echo approved >"$wt/agents/tidy.md"
  git -C "$wt" add -A && git -C "$wt" commit -q -m "feat: tidy r3"
  run bash "$SCRIPT" rev2 --yes --deploy
  [ "$status" -eq 0 ]
  [[ "$output" == *"--deploy given"* ]] || false
  [ "$(cat "$HOME/deploy-log")" = "1" ]
}

@test "an agent definition the committee never evaluated, or no roster, deploys as before" {
  base="$(make_base_repo)"
  export AGENT_PROMOTE_ROSTER="$TEST_ROOT/roster.md"
  printf '%s\n' '- 12-02 | tidy | evaluate | revise · hire 2 | ref:eval-2' >"$AGENT_PROMOTE_ROSTER"
  install_merge_hooks "$base"
  wt="$(add_worker_branch "$base" plain)"
  mkdir -p "$wt/agents" && echo x >"$wt/agents/helper.md" && echo y >"$wt/agents/README.md"
  git -C "$wt" add -A && git -C "$wt" commit -q -m "feat: helper"
  cd "$base"
  run bash "$SCRIPT" plain --yes
  [ "$status" -eq 0 ]
  [[ "$output" != *"under committee evaluation"* ]] || false
  [ "$(cat "$HOME/deploy-log")" = "1" ]
  rm -f "$AGENT_PROMOTE_ROSTER"
  wt="$(add_worker_branch "$base" noroster)"
  mkdir -p "$wt/agents" && echo z >"$wt/agents/tidy.md"
  git -C "$wt" add -A && git -C "$wt" commit -q -m "feat: tidy"
  run bash "$SCRIPT" noroster --yes
  [ "$status" -eq 0 ]
  [ "$(wc -l < "$HOME/deploy-log" | tr -d ' ')" = "2" ]
  run bash "$SCRIPT" x --deploy --no-deploy
  [ "$status" -ne 0 ]
  [[ "$output" == *"contradict"* ]]
}

@test "--no-deploy no-ff keeps both parents and the pre-merge hook, including configured hooks paths" {
  base="$(make_base_repo)"
  wt="$(add_worker_branch "$base" keep)"
  make_wip_commit "$wt" keep 1
  install_merge_hooks "$base"
  cd "$base"
  # Git versions with config-based hooks can attach a command to several events.
  if git help --config | grep -Fx 'hook.<friendly-name>.event' >/dev/null; then
    git config hook.observer.command 'echo event >> "$HOME/events"'
    git config --add hook.observer.event pre-merge-commit
    git config --add hook.observer.event post-merge
  fi
  run bash "$SCRIPT" keep --no-ff --no-deploy --yes
  [ "$status" -eq 0 ]
  [ ! -e "$HOME/deploy-log" ]
  grep -qx checked "$HOME/check-log"
  if git config --get hook.observer.command >/dev/null; then
    [ "$(cat "$HOME/events")" = "event" ]
  fi
  run git rev-parse 'HEAD^2'
  [ "$status" -eq 0 ]
  [ "$output" = "$(git rev-parse sib/keep)" ]
}

@test "--no-deploy honors a validation hook introduced by the incoming tree" {
  base="$(make_base_repo)"
  git -C "$base" config core.hooksPath .hooks
  wt="$(add_worker_branch "$base" check)"
  mkdir "$wt/.hooks"
  printf '%s\n' '#!/bin/sh' 'echo checked > "$HOME/check-log"' 'exit 1' > "$wt/.hooks/pre-merge-commit"
  chmod +x "$wt/.hooks/pre-merge-commit"
  make_wip_commit "$wt" check 1
  cd "$base"
  before="$(git rev-parse HEAD)"
  run bash "$SCRIPT" check --no-ff --no-deploy --yes
  [ "$status" -ne 0 ]
  grep -qx checked "$HOME/check-log"
  [ "$(git rev-parse HEAD)" = "$before" ]
}

@test "happy path: squash 3 wip commits into one base commit" {
  base="$(make_base_repo)"
  wt="$(add_worker_branch "$base" alpha)"
  make_wip_commit "$wt" alpha 1
  make_wip_commit "$wt" alpha 2
  make_wip_commit "$wt" alpha 3

  cd "$base"
  run bash "$SCRIPT" alpha --yes
  echo "$output"
  [ "$status" -eq 0 ]

  # Base now has initial + 1 squashed commit = 2 commits on main.
  [ "$(git -C "$base" rev-list --count main)" -eq 2 ]
  for f in file1.txt file2.txt file3.txt; do
    [ -f "${base}/${f}" ]
  done
  # Worker branch + worktree remain (no --cleanup)
  run git -C "$base" show-ref --verify --quiet "refs/heads/sib/alpha"
  [ "$status" -eq 0 ]
  [ -d "$wt" ]
}

@test "--no-ff merge preserves worker history (merge commit with two parents)" {
  base="$(make_base_repo)"
  wt="$(add_worker_branch "$base" beta)"

  echo "a" >"${wt}/a.txt"
  git -C "$wt" add -A && git -C "$wt" commit -q -m "feat(beta): add a"
  echo "b" >"${wt}/b.txt"
  git -C "$wt" add -A && git -C "$wt" commit -q -m "feat(beta): add b"

  cd "$base"
  run bash "$SCRIPT" beta --no-ff --yes
  echo "$output"
  [ "$status" -eq 0 ]

  parents="$(git -C "$base" log -1 --format='%P')"
  # Merge commit has 2 parents separated by space.
  [[ "$parents" == *' '* ]]
}

@test "risky files (.env + >1MB) are detected and require --yes-risk" {
  base="$(make_base_repo)"
  wt="$(add_worker_branch "$base" risky)"

  echo "SECRET=x" >"${wt}/.env"
  dd if=/dev/zero of="${wt}/big.bin" bs=1024 count=1100 status=none
  git -C "$wt" add -A
  git -C "$wt" commit -q -m "wip(risky): turn 1"

  cd "$base"

  # --yes without --yes-risk → fail
  run bash "$SCRIPT" risky --yes
  [ "$status" -ne 0 ]
  [[ "$output" == *"risk"* ]] || false
  [[ "$output" == *".env"* ]] || false
  [[ "$output" == *"big.bin"* ]] || false

  # --yes-risk → succeed
  run bash "$SCRIPT" risky --yes --yes-risk
  echo "$output"
  [ "$status" -eq 0 ]
  [ -f "${base}/.env" ]
  [ -f "${base}/big.bin" ]
}

@test "multi-match worker branches refuse without --branch; --branch picks one" {
  base="$(make_base_repo)"
  wt1="$(add_worker_branch "$base" multi-claude)"
  wt2="$(add_worker_branch "$base" multi-codex)"

  echo "x" >"${wt1}/a.txt"
  git -C "$wt1" add -A && git -C "$wt1" commit -q -m "wip(multi): t1"
  echo "y" >"${wt2}/b.txt"
  git -C "$wt2" add -A && git -C "$wt2" commit -q -m "wip(multi): t1"

  cd "$base"
  run bash "$SCRIPT" multi --yes
  [ "$status" -ne 0 ]
  [[ "$output" == *"multiple worker branches"* || "$output" == *"--branch"* ]] || false

  run bash "$SCRIPT" multi --branch "sib/multi-claude" --yes
  echo "$output"
  [ "$status" -eq 0 ]
  [ -f "${base}/a.txt" ]
  [ ! -f "${base}/b.txt" ]
}

@test "--cleanup removes worker branch + worktree after merge" {
  base="$(make_base_repo)"
  wt="$(add_worker_branch "$base" cleanup)"
  make_wip_commit "$wt" cleanup 1

  cd "$base"
  run bash "$SCRIPT" cleanup --yes --cleanup
  echo "$output"
  [ "$status" -eq 0 ]

  [ ! -d "$wt" ]
  run git -C "$base" show-ref --verify --quiet "refs/heads/sib/cleanup"
  [ "$status" -ne 0 ]
}

@test "refuses to merge into a dirty base working tree" {
  base="$(make_base_repo)"
  wt="$(add_worker_branch "$base" dirty)"
  make_wip_commit "$wt" dirty 1

  echo "uncommitted" >"${base}/junk.txt"

  cd "$base"
  run bash "$SCRIPT" dirty --yes
  [ "$status" -ne 0 ]
  [[ "$output" == *"dirty"* ]]
}

@test "--dry-run prints plan and applies no changes" {
  base="$(make_base_repo)"
  wt="$(add_worker_branch "$base" preview)"
  make_wip_commit "$wt" preview 1
  sha_before="$(git -C "$base" rev-parse HEAD)"

  cd "$base"
  run bash "$SCRIPT" preview --dry-run
  [ "$status" -eq 0 ]
  [[ "$output" == *"agent-promote plan"* ]] || false
  [[ "$output" == *"dry-run"* ]] || false

  [ "$(git -C "$base" rev-parse HEAD)" = "$sha_before" ]
  [ ! -f "${base}/file1.txt" ]
}

@test "missing worker branch → refuse with helpful message" {
  base="$(make_base_repo)"
  cd "$base"
  run bash "$SCRIPT" nonexistent --yes
  [ "$status" -ne 0 ]
  [[ "$output" == *"no worker branch"* ]]
}

@test "worker branch with no commits ahead → refuse" {
  base="$(make_base_repo)"
  wt="$(add_worker_branch "$base" empty)"
  cd "$base"
  run bash "$SCRIPT" empty --yes
  [ "$status" -ne 0 ]
  [[ "$output" == *"no commits ahead"* ]]
}

@test "--target matching current branch is accepted; mismatched → refused" {
  base="$(make_base_repo)"
  wt="$(add_worker_branch "$base" target)"
  make_wip_commit "$wt" target 1

  cd "$base"
  run bash "$SCRIPT" target --target main --yes
  [ "$status" -eq 0 ]

  # Re-run after another wip commit, with mismatched --target
  wt2="$(add_worker_branch "$base" target2)"
  echo "fresh" >"${wt2}/target2-only.txt"
  git -C "$wt2" add -A
  git -C "$wt2" commit -q -m "wip(target2): turn 1"
  run bash "$SCRIPT" target2 --target nonexistent --yes
  [ "$status" -ne 0 ]
  [[ "$output" == *"differs"* ]]
}

@test "--message overrides derived commit message" {
  base="$(make_base_repo)"
  wt="$(add_worker_branch "$base" msg)"
  make_wip_commit "$wt" msg 1

  cd "$base"
  run bash "$SCRIPT" msg --yes --message "custom: hand-picked subject"
  [ "$status" -eq 0 ]

  subject="$(git -C "$base" log -1 --format=%s)"
  [ "$subject" = "custom: hand-picked subject" ]
}

@test "refuses to run from inside a sib worker worktree" {
  base="$(make_base_repo)"
  wt="$(add_worker_branch "$base" inside)"
  make_wip_commit "$wt" inside 1

  cd "$wt"
  run bash "$SCRIPT" inside --yes
  [ "$status" -ne 0 ]
  [[ "$output" == *"not from inside a worker worktree"* ]]
}
