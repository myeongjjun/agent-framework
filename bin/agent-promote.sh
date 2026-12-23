#!/usr/bin/env bash
# agent-promote.sh — Promote a sib worker branch into the base
# session's current branch via squash-merge. Replaces ad-hoc
# `git cherry-pick` for the routine worker → base integration flow.
#
# Run from the base repo (not from inside a worker worktree).
#
# Usage: agent-promote.sh <slug> [flags]   (on PATH via ~/.local/bin)
#
# Flags:
#   --no-ff               Preserve worker history (default is --squash merge)
#   --no-deploy           Skip post-merge hooks for this promotion; deploy after approval
#   --deploy              Run post-merge hooks even for an agent definition under evaluation
#                         (only when the user approved the deployment)
#   --yes                 Non-interactive: skip prompts, fail on conflicts
#   --yes-risk            Auto-accept risky-file warnings
#   --cleanup             Delete worker branch + worktree after a clean merge
#   --target <branch>     Override auto-detected base branch
#   --branch <name>       Override auto-detected worker branch (multi-match)
#   --dry-run             Print the plan; do not execute
#   --message <msg>       Override derived commit message
#   --force-dirty-base    Allow merge into a dirty base working tree
#   -h, --help            Show this help
#
# Refuses:
#   - Worker branch absent or matches multiple without --branch
#   - Base in detached HEAD
#   - Base working tree with staged changes, or dirty in a file the worker changed
#     (override: --force-dirty-base)
#   - Worker branch has no commits ahead of merge-base
#
# No deploy by default for an agent under evaluation:
#   A changed agents/<name>.md whose <name> has an `evaluate` line in the
#   agent roster (AGENT_PROMOTE_ROSTER, default ~/.config/cmux/orch-roster.md)
#   is under evaluation: post-merge hooks are skipped as with --no-deploy and
#   the reason is printed. Deploy after the evaluation passes (every scene) and the user's OK.
#   The hold outlasts the promotion: hooks deploy the whole tree, so while such a
#   definition in the base tree differs from its deployed copy (~/.claude/agents/),
#   later promotions skip the hooks too. --deploy covers only the definitions its
#   own branch changes. The hold ends when the approved definition is deployed.
#
# Risk patterns (warn unless --yes-risk):
#   .env / .env.* , *.key , id_rsa* , *.log , .DS_Store , files > 1 MB

set -euo pipefail

SCRIPT_NAME="agent-promote.sh"

usage() {
  cat <<'USAGE'
agent-promote.sh — Promote a sib worker branch into the base
session's current branch via squash-merge. Replaces ad-hoc
`git cherry-pick` for the routine worker → base integration flow.

Run from the base repo (not from inside a worker worktree).

Usage: agent-promote.sh <slug> [flags]   (on PATH via ~/.local/bin)

Flags:
  --no-ff               Preserve worker history (default is --squash merge)
  --no-deploy           Skip post-merge hooks for this promotion; deploy after approval
  --deploy              Run post-merge hooks even for an agent definition under evaluation
                        (only when the user approved the deployment)
  --yes                 Non-interactive: skip prompts, fail on conflicts
  --yes-risk            Auto-accept risky-file warnings
  --cleanup             Delete worker branch + worktree after a clean merge
  --target <branch>     Override auto-detected base branch
  --branch <name>       Override auto-detected worker branch (multi-match)
  --dry-run             Print the plan; do not execute
  --message <msg>       Override derived commit message
  --force-dirty-base    Allow merge into a dirty base working tree
  -h, --help            Show this help

Refuses:
  - Worker branch absent or matches multiple without --branch
  - Base in detached HEAD
  - Base working tree with staged changes, or dirty in a file the worker changed
    (override: --force-dirty-base)
  - Worker branch has no commits ahead of merge-base

No deploy by default:
  A changed agents/<name>.md whose <name> has an `evaluate` line in the
  agent roster (AGENT_PROMOTE_ROSTER, default ~/.config/cmux/orch-roster.md)
  is under evaluation: post-merge hooks are skipped as with --no-deploy and
  the reason is printed. Deploy after the evaluation passes (every scene) and the user's OK.
  The hold outlasts the promotion: hooks deploy the whole tree, so while such a
  definition in the base tree differs from its deployed copy (~/.claude/agents/),
  later promotions skip the hooks too. --deploy covers only the definitions its
  own branch changes. The hold ends when the approved definition is deployed.

Risk patterns (warn unless --yes-risk):
  .env / .env.* , *.key , id_rsa* , *.log , .DS_Store , files > 1 MB
USAGE
}

die()  { echo "${SCRIPT_NAME}: $*" >&2; exit 1; }
warn() { echo "${SCRIPT_NAME}: $*" >&2; }
info() { echo "$*"; }

# --- Argument parsing -------------------------------------------------------

SLUG=""
MERGE_STYLE="squash"      # squash | no-ff
NO_DEPLOY=0
FORCE_DEPLOY=0
YES=0
YES_RISK=0
CLEANUP=0
TARGET=""
WORKER_BRANCH_OVERRIDE=""
DRY_RUN=0
MSG_OVERRIDE=""
FORCE_DIRTY_BASE=0

while (( $# > 0 )); do
  case "$1" in
    -h|--help)         usage; exit 0 ;;
    --no-ff)           MERGE_STYLE="no-ff"; shift ;;
    --no-deploy)       NO_DEPLOY=1; shift ;;
    --deploy)          FORCE_DEPLOY=1; shift ;;
    --yes)             YES=1; shift ;;
    --yes-risk)        YES_RISK=1; shift ;;
    --cleanup)         CLEANUP=1; shift ;;
    --dry-run)         DRY_RUN=1; shift ;;
    --force-dirty-base) FORCE_DIRTY_BASE=1; shift ;;
    --target)          TARGET="${2:-}"; shift 2 ;;
    --target=*)        TARGET="${1#*=}"; shift ;;
    --branch)          WORKER_BRANCH_OVERRIDE="${2:-}"; shift 2 ;;
    --branch=*)        WORKER_BRANCH_OVERRIDE="${1#*=}"; shift ;;
    --message)         MSG_OVERRIDE="${2:-}"; shift 2 ;;
    --message=*)       MSG_OVERRIDE="${1#*=}"; shift ;;
    --)                shift; break ;;
    -*)                die "unknown flag: $1" ;;
    *)
      if [[ -z "$SLUG" ]]; then
        SLUG="$1"
      else
        die "unexpected positional argument: $1"
      fi
      shift
      ;;
  esac
done

[[ -n "$SLUG" ]] || { usage >&2; die "missing <slug> argument"; }
(( NO_DEPLOY && FORCE_DEPLOY )) && die "--deploy and --no-deploy contradict each other"

# --- Locate base repo -------------------------------------------------------

BASE_REPO="$(git rev-parse --show-toplevel 2>/dev/null)" || die "not inside a git repository"

if [[ "$BASE_REPO" == *"/.local/share/sib/worktrees/"* || "$BASE_REPO" == *"/.sib/worktrees/"* ]]; then
  die "must be run from the base repo, not from inside a worker worktree (cwd=$BASE_REPO)"
fi

# --- Resolve worker branch --------------------------------------------------

resolve_worker_branch() {
  if [[ -n "$WORKER_BRANCH_OVERRIDE" ]]; then
    git -C "$BASE_REPO" show-ref --verify --quiet "refs/heads/$WORKER_BRANCH_OVERRIDE" \
      || die "worker branch override '$WORKER_BRANCH_OVERRIDE' does not exist"
    printf '%s\n' "$WORKER_BRANCH_OVERRIDE"
    return
  fi

  local matches count
  matches=$(git -C "$BASE_REPO" for-each-ref --format='%(refname:short)' \
    "refs/heads/sib/${SLUG}" \
    "refs/heads/sib/${SLUG}-*")
  count=$(printf '%s' "$matches" | grep -c '^' || true)

  if (( count == 0 )); then
    die "no worker branch found for slug '${SLUG}' (searched refs/heads/sib/${SLUG}, refs/heads/sib/${SLUG}-*)"
  fi
  if (( count > 1 )); then
    warn "multiple worker branches matched slug '${SLUG}':"
    printf '%s\n' "$matches" | sed 's/^/  - /' >&2
    die "pass --branch <name> to disambiguate"
  fi
  printf '%s\n' "$matches"
}

WORKER_BRANCH="$(resolve_worker_branch)"

# --- Locate worker worktree -------------------------------------------------

worker_worktree_path() {
  git -C "$BASE_REPO" worktree list --porcelain | awk -v b="refs/heads/${WORKER_BRANCH}" '
    $1=="worktree" { wt=$2 }
    $1=="branch" && $2==b { print wt; exit }
  '
}
WORKER_WT="$(worker_worktree_path)"

# --- Compute merge-base + ahead count --------------------------------------

MERGE_BASE="$(git -C "$BASE_REPO" merge-base "$WORKER_BRANCH" HEAD 2>/dev/null)" \
  || die "could not find merge-base between $WORKER_BRANCH and HEAD"

AHEAD_COUNT=$(git -C "$BASE_REPO" rev-list --count "${MERGE_BASE}..${WORKER_BRANCH}")
(( AHEAD_COUNT > 0 )) || die "worker branch '$WORKER_BRANCH' has no commits ahead of merge-base"

# --- Resolve base branch ----------------------------------------------------

CURRENT_HEAD="$(git -C "$BASE_REPO" rev-parse --abbrev-ref HEAD)"
[[ "$CURRENT_HEAD" == "HEAD" ]] && die "base is in detached HEAD; checkout a branch first or pass --target <branch>"

BASE_BRANCH="${TARGET:-$CURRENT_HEAD}"

if [[ "$BASE_BRANCH" != "$CURRENT_HEAD" ]]; then
  die "--target '$BASE_BRANCH' differs from current branch '$CURRENT_HEAD'; checkout the target branch first"
fi

# Refuse on dirty base unless overridden. Exclude `.worktrees/` via pathspec
# so the check is robust even if the repo doesn't gitignore worktrees (from
# Codex synth: more robust than gitignore-reliant detection).
# Edits another session left in the base tree do not block the merge when
# none is staged and none touches a file the worker changed: the merge stages
# and commits the worker's files only. A sib own worktree exists because
# another session works in the base tree, so its edits are the usual case.
if (( FORCE_DIRTY_BASE == 0 )); then
  if [[ -n "$(git -C "$BASE_REPO" status --porcelain -- . ':(exclude).worktrees')" ]]; then
    staged="$(git -C "$BASE_REPO" diff --cached --name-only)"
    [[ -z "$staged" ]] || die "base working tree has staged changes; commit/unstage first or pass --force-dirty-base"
    overlap="$(comm -12 \
      <(git -C "$BASE_REPO" diff --name-only "$MERGE_BASE" "$WORKER_BRANCH" | sort -u) \
      <({ git -C "$BASE_REPO" diff --name-only HEAD; git -C "$BASE_REPO" ls-files --others --exclude-standard; } | sort -u))"
    [[ -z "$overlap" ]] || die "base working tree is dirty in files this merge changes (${overlap//$'\n'/ }); commit/stash first or pass --force-dirty-base"
    info "base has other uncommitted edits, none in this merge; merging around them"
  fi
fi

# --- Inspect commits + changed files ---------------------------------------

WIP_LOG=$(git -C "$BASE_REPO" log --oneline --grep="^wip(${SLUG}):" "${MERGE_BASE}..${WORKER_BRANCH}" 2>/dev/null || true)
WIP_COUNT=$(printf '%s' "$WIP_LOG" | grep -c '^' || true)

CHANGED_FILES_RAW=$(git -C "$BASE_REPO" diff --name-status "${MERGE_BASE}...${WORKER_BRANCH}")
CHANGED_FILES=$(printf '%s\n' "$CHANGED_FILES_RAW" | awk 'NF{print $NF}')
CHANGED_FILE_COUNT=$(printf '%s' "$CHANGED_FILES" | grep -c '^' || true)

# --- Risk scan --------------------------------------------------------------

scan_risks() {
  local f size base
  while IFS= read -r f; do
    [[ -z "$f" ]] && continue
    base="${f##*/}"
    case "$base" in
      .env|.env.*) printf '  - %s (matches: .env*)\n' "$f" ;;
      *.key)       printf '  - %s (matches: *.key)\n' "$f" ;;
      id_rsa*)     printf '  - %s (matches: id_rsa*)\n' "$f" ;;
      *.log)       printf '  - %s (matches: *.log)\n' "$f" ;;
      .DS_Store)   printf '  - %s (matches: .DS_Store)\n' "$f" ;;
    esac
    size=$(git -C "$BASE_REPO" cat-file -s "${WORKER_BRANCH}:${f}" 2>/dev/null || echo 0)
    if [[ "$size" =~ ^[0-9]+$ ]] && (( size > 1048576 )); then
      printf '  - %s (size: %d bytes > 1MB)\n' "$f" "$size"
    fi
  done <<< "$CHANGED_FILES"
}

RISKS="$(scan_risks)"

# --- Agent definitions under evaluation (no deploy by default) -------------

ROSTER="${AGENT_PROMOTE_ROSTER:-$HOME/.config/cmux/orch-roster.md}"

# Reads paths on stdin; prints "  - <path> (last evaluate: <verdict>, <ref>)"
# for each agent definition that the agent roster has evaluated.
under_evaluation() {
  local f name last
  [[ -f "$ROSTER" ]] || return 0
  while IFS= read -r f; do
    [[ "$f" =~ (^|/)agents/([^/]+)\.md$ ]] || continue
    name="${BASH_REMATCH[2]}"
    [[ "$name" == README ]] && continue
    last=$(awk -F'|' -v n="$name" '
      { for (i = 1; i <= NF; i++) { g = $i; gsub(/^ +| +$/, "", g); c[i] = g } }
      NF >= 5 && c[2] == n && c[3] == "evaluate" { v = c[4]; sub(/ .*/, "", v); r = c[5] }
      END { if (v != "") print v ", " r }' "$ROSTER")
    [[ -n "$last" ]] && printf '  - %s (last evaluate: %s)\n' "$f" "$last"
  done
  return 0
}

# Agent definitions already in the base tree, not changed by this branch, that
# differ from their deployed copy: an earlier promotion held them back, and
# hooks that deploy the whole tree would deploy them now.
undeployed_in_base() {
  local f
  for f in "$BASE_REPO"/agents/*.md; do
    [[ -f "$f" ]] || continue
    cmp -s "$f" "$HOME/.claude/agents/${f##*/}" && continue
    f="agents/${f##*/}"
    grep -Fxq -- "$f" <<< "$CHANGED_FILES" || printf '%s\n' "$f"
  done
}

EVALUATED=""
HELD_EARLIER=""
if (( NO_DEPLOY == 0 )); then
  EVALUATED="$(under_evaluation <<< "$CHANGED_FILES")"
  # Not a pipe: without a roster the reader returns at once (SIGPIPE, pipefail).
  HELD_EARLIER="$(undeployed_in_base)"
  HELD_EARLIER="$(under_evaluation <<< "$HELD_EARLIER")"
fi

# --- Derive commit message --------------------------------------------------

derive_message() {
  if [[ -n "$MSG_OVERRIDE" ]]; then
    printf '%s\n' "$MSG_OVERRIDE"
    return
  fi
  # Non-wip commits, oldest first. Each one's whole message is kept: one
  # commit goes through as written; several become one subject (the oldest)
  # with a section per commit and their trailers, deduplicated, at the end.
  local shas=() sha
  while IFS= read -r sha; do
    [[ -n "$sha" ]] && shas+=("$sha")
  done < <(git -C "$BASE_REPO" log --reverse --format='%H' --invert-grep --grep="^wip(${SLUG}):" "${MERGE_BASE}..${WORKER_BRANCH}" 2>/dev/null)

  if (( ${#shas[@]} == 0 )); then
    printf 'chore(%s): integrate worker branch (from %s)\n' "$SLUG" "$WORKER_BRANCH"
    return
  fi

  if (( ${#shas[@]} == 1 )); then
    git -C "$BASE_REPO" log -1 --format='%B' "${shas[0]}" \
      | awk -v sfx=" (from ${WORKER_BRANCH})" 'NR == 1 { print $0 sfx; next } { print }'
    return
  fi

  local subject body trailers all_trailers=""
  printf '%s (from %s)\n' "$(git -C "$BASE_REPO" log -1 --format='%s' "${shas[0]}")" "$WORKER_BRANCH"
  for sha in "${shas[@]}"; do
    subject=$(git -C "$BASE_REPO" log -1 --format='%s' "$sha")
    body=$(git -C "$BASE_REPO" log -1 --format='%b' "$sha")
    trailers=$(git -C "$BASE_REPO" log -1 --format='%(trailers:only,unfold)' "$sha")
    if [[ -n "$trailers" ]]; then
      # The trailer block is the body's last paragraph.
      all_trailers+="${trailers}"$'\n'
      body=$(printf '%s\n' "$body" | awk '
        { line[NR] = $0 }
        END {
          n = NR
          while (n > 0 && line[n] == "") n--
          while (n > 0 && line[n] != "") n--
          while (n > 0 && line[n] == "") n--
          for (i = 1; i <= n; i++) print line[i]
        }')
    fi
    printf '\n* %s\n' "$subject"
    [[ -n "$body" ]] && printf '\n%s\n' "$body" | sed 's/^\(.\)/  \1/'
  done
  if [[ -n "$all_trailers" ]]; then
    printf '\n'
    printf '%s' "$all_trailers" | awk 'NF && !seen[$0]++'
  fi
}

COMMIT_MSG="$(derive_message)"
COMMIT_SUBJECT="${COMMIT_MSG%%$'\n'*}"
COMMIT_MORE=$(( $(printf '%s\n' "$COMMIT_MSG" | wc -l) - 1 ))
(( COMMIT_MORE > 0 )) && COMMIT_SUBJECT+=" (+${COMMIT_MORE} body lines)"

# --- Plan -------------------------------------------------------------------

cat <<EOF
agent-promote plan
  slug:            ${SLUG}
  worker branch:   ${WORKER_BRANCH}
  worker worktree: ${WORKER_WT:-<none registered>}
  base branch:     ${BASE_BRANCH}
  base repo:       ${BASE_REPO}
  merge-base:      ${MERGE_BASE}
  commits ahead:   ${AHEAD_COUNT} (wip: ${WIP_COUNT})
  files changed:   ${CHANGED_FILE_COUNT}
  merge style:     ${MERGE_STYLE}
  commit msg:      ${COMMIT_SUBJECT}
EOF

if [[ -n "$EVALUATED" ]]; then
  echo ""
  echo "Agent definitions under evaluation (roster: ${ROSTER}):"
  printf '%s\n' "$EVALUATED"
  if (( FORCE_DEPLOY )) && [[ -z "$HELD_EARLIER" ]]; then
    echo "  --deploy given: post-merge hooks will run (the user approved this deployment)"
  else
    echo "  post-merge hooks will be skipped (no deploy by default); pass --deploy only after approve and the user's OK"
    NO_DEPLOY=1
  fi
fi

if [[ -n "$HELD_EARLIER" ]]; then
  echo ""
  echo "Agent definitions still held back from an earlier promotion (base tree differs from ~/.claude/agents/):"
  printf '%s\n' "$HELD_EARLIER"
  echo "  post-merge hooks will be skipped, also with --deploy: they would deploy these too"
  NO_DEPLOY=1
fi

if [[ -n "$RISKS" ]]; then
  echo ""
  echo "Risk-pattern matches:"
  printf '%s\n' "$RISKS"
fi

if (( DRY_RUN == 1 )); then
  echo ""
  echo "(dry-run — no changes applied)"
  exit 0
fi

# --- Risk confirmation ------------------------------------------------------

if [[ -n "$RISKS" && "$YES_RISK" -eq 0 ]]; then
  if (( YES == 1 )); then
    die "risk-pattern files detected; pass --yes-risk to auto-accept"
  fi
  if [[ -t 0 ]]; then
    read -rp "Proceed despite risk-pattern matches? [y/N] " ans
    [[ "$ans" =~ ^[Yy]$ ]] || die "aborted by user (risk scan)"
  else
    die "risk-pattern files detected and stdin is not a TTY; pass --yes-risk to auto-accept"
  fi
fi

# --- Step 5: squash wips on worker branch (cosmetic for --squash mode,
#             meaningful for --no-ff). Skip if any non-wip commit exists
#             so logical commits survive the squash. ---------------------

echo ""
echo "Applying:"

squash_wips_on_worker() {
  if [[ -z "$WORKER_WT" || ! -d "$WORKER_WT" ]]; then
    warn "  step 5: worker worktree missing; skipping wip squash"
    return
  fi
  if [[ -n "$(git -C "$WORKER_WT" status --porcelain)" ]]; then
    die "worker worktree '$WORKER_WT' is dirty; commit or discard changes first"
  fi
  local non_wip
  non_wip=$(git -C "$WORKER_WT" log --format='%H' --invert-grep --grep="^wip(${SLUG}):" "${MERGE_BASE}..HEAD" 2>/dev/null | grep -c '^' || true)
  if (( non_wip > 0 )); then
    info "  step 5: worker branch has ${non_wip} non-wip commit(s); leaving history intact"
    return
  fi
  if (( AHEAD_COUNT <= 1 )); then
    info "  step 5: single commit on worker branch; no squash needed"
    return
  fi
  info "  step 5: collapsing ${AHEAD_COUNT} wip commits on ${WORKER_BRANCH}"
  git -C "$WORKER_WT" reset --soft "$MERGE_BASE" >/dev/null
  git -C "$WORKER_WT" commit -m "wip(${SLUG}): collapsed ${AHEAD_COUNT} turn-end commits" >/dev/null
}
squash_wips_on_worker

# --- Step 7: merge into base ----------------------------------------------

merge_worker() (
  if (( NO_DEPLOY == 0 )); then
    exec git -C "$BASE_REPO" merge "$@"
  fi

  # Forward file hooks to their original paths for this merge only,
  # so hooks using helpers relative to $0 still work, even with core.hooksPath.
  cd "$BASE_REPO" || exit 1
  local original shadow hook key event
  local -a config
  original=$(git rev-parse --git-path hooks) || exit 1
  [[ "$original" == /* ]] || original="$PWD/$original"
  export AGENT_PROMOTE_HOOK_DIR="$original"
  shadow=$(mktemp -d) || exit 1
  trap 'rm -rf -- "$shadow"' EXIT
  config=(-c "core.hooksPath=$shadow")
  # Versioned validation hooks can first appear in the incoming tree.
  shopt -s nullglob
  for hook in "$original"/* "$original"/{pre-merge-commit,pre-commit,prepare-commit-msg,commit-msg,post-index-change,reference-transaction}; do
    [[ "${hook##*/}" != post-merge && ! -e "$shadow/${hook##*/}" ]] || continue
    cat > "$shadow/${hook##*/}" <<'HOOK' || exit 1
#!/bin/sh
hook="$AGENT_PROMOTE_HOOK_DIR/${0##*/}"
if [ -f "$hook" ] && [ -x "$hook" ]; then
  exec "$hook" "$@"
fi
HOOK
    chmod +x "$shadow/${hook##*/}" || exit 1
  done
  # Some versions also support hooks registered in config. Keep each such
  # hook's other events, including the effect of an empty event-list reset.
  while IFS= read -r key; do
    config+=(-c "$key=")
    while IFS= read -r event; do
      [[ "$event" == post-merge ]] || config+=(-c "$key=$event")
    done < <(git config --get-all "$key")
  done < <(git config --name-only --get-regexp '^hook\..*\.event$' '^post-merge$' | sort -u)
  git "${config[@]}" merge "$@"
)

if [[ "$MERGE_STYLE" == "squash" ]]; then
  info "  step 7: git merge --squash ${WORKER_BRANCH} → ${BASE_BRANCH}"
  if ! merge_worker --squash "$WORKER_BRANCH" >/dev/null; then
    die "merge --squash failed (conflicts); resolve manually then re-run"
  fi
  if ! git -C "$BASE_REPO" commit -m "$COMMIT_MSG" >/dev/null; then
    die "commit after squash failed; resolve and commit manually"
  fi
else
  info "  step 7: git merge --no-ff ${WORKER_BRANCH} → ${BASE_BRANCH}"
  if ! merge_worker --no-ff -m "$COMMIT_MSG" "$WORKER_BRANCH" >/dev/null; then
    die "merge --no-ff failed (conflicts); resolve manually then re-run"
  fi
fi

NEW_SHA="$(git -C "$BASE_REPO" rev-parse HEAD)"

echo ""
echo "Promotion complete:"
echo "  base branch:   ${BASE_BRANCH}"
echo "  new commit:    ${NEW_SHA}"
echo "  files merged:  ${CHANGED_FILE_COUNT}"
echo "  wips squashed: ${WIP_COUNT}"
if [[ -n "$HELD_EARLIER" ]]; then
  info "Deploy skipped: agent definitions from an earlier promotion are still held back:"
  printf '%s\n' "$HELD_EARLIER"
  info "Deploy after their scenes pass and the user's OK. If this change cannot wait, deploy its files alone."
elif [[ -n "$EVALUATED" ]] && (( NO_DEPLOY )); then
  info "Deploy skipped: an agent definition under evaluation changed. Deploy after its scenes pass and the user's OK."
elif (( NO_DEPLOY )); then
  info "Deploy skipped (--no-deploy). Run deployment after approval."
fi

# --- Optional cleanup -------------------------------------------------------

if (( CLEANUP == 1 )); then
  echo ""
  echo "Cleanup:"
  if [[ -n "$WORKER_WT" && -d "$WORKER_WT" ]]; then
    echo "  removing worktree: ${WORKER_WT}"
    git -C "$BASE_REPO" worktree remove --force "$WORKER_WT" \
      || warn "worktree remove failed (clean up manually if needed)"
  fi
  echo "  deleting branch:   ${WORKER_BRANCH}"
  git -C "$BASE_REPO" branch -D "$WORKER_BRANCH" >/dev/null \
    || warn "branch delete failed (clean up manually if needed)"
fi

exit 0
