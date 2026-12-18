#!/usr/bin/env bash
# verify.sh — drift detection between L1 source and deployed copies.
#
# Reads the checksum snapshot written by install.sh
# (~/.claude/.framework-checksums) and compares it with the current
# state of the framework source tree. If they differ, L1 source has
# changed since the last install — caller should re-run install.sh.
#
# Also walks the deployed locations and detects missing targets and stale
# L1 copies. A target that another layer or the user has written is not
# L1's to judge (install.sh leaves it alone) and is only listed.
#
# Exit codes:
#   0  in sync
#   1  source vs snapshot drift (install.sh needed)
#   2  deployed vs source drift (one or more copies differ)
#   3  framework root or snapshot missing
#   4  a per-user launchd job runs under a generic name (launchd-name-lint)

set -uo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
FRAMEWORK_ROOT="$(cd "${SCRIPT_DIR}/.." && pwd)"
SUM_FILE="${HOME}/.claude/.framework-checksums"

QUIET=0
while (( $# > 0 )); do
  case "$1" in
    -q|--quiet) QUIET=1 ;;
    -h|--help) sed -n '2,16p' "$0" >&2; exit 0 ;;
    *) echo "unknown flag: $1" >&2; exit 1 ;;
  esac
  shift
done

say() { (( QUIET == 1 )) || printf '%s\n' "$*"; }

[[ -d "${FRAMEWORK_ROOT}/skills" ]] || { say "[verify] framework missing"; exit 3; }
[[ -f "${SUM_FILE}" ]] || { say "[verify] no snapshot — run install.sh first"; exit 3; }

# 1) Source-vs-snapshot drift
current_sum="$(
  cd "${FRAMEWORK_ROOT}" && {
    find skills -type f \( -name 'SKILL.md' -o -name 'templates.md' -o -name '*.sh' \) -print0 \
      | sort -z | xargs -0 shasum -a 256
    find hooks -type f -name '*.sh' -print0 \
      | sort -z | xargs -0 shasum -a 256
    find bin -type f -print0 \
      | sort -z | xargs -0 shasum -a 256
    find agents -type f -name '*.md' -print0 \
      | sort -z | xargs -0 shasum -a 256
    find agent-context/constraints -type f -name '*.md' -print0 \
      | sort -z | xargs -0 shasum -a 256
    [[ -f configs/claude/statusline.sh ]] && shasum -a 256 configs/claude/statusline.sh
    [[ -f AGENTS.md ]] && shasum -a 256 AGENTS.md
    [[ -f cmux/automations.json ]] && shasum -a 256 cmux/automations.json
    [[ ! -d rules ]] || find rules -type f -name '*.md' -print0 | sort -z | xargs -0 shasum -a 256
  }
)"
snapshot_sum="$(cat "${SUM_FILE}")"

if [[ "${current_sum}" != "${snapshot_sum}" ]]; then
  say "[verify] source vs snapshot DRIFT — re-run install.sh"
  exit 1
fi

# 2) Deployed copies vs source
fail=0

check_symlink() {
  local dst="$1" src="$2"
  if [[ ! -L "${dst}" ]]; then
    say "[verify] missing symlink: ${dst}"
    fail=1
    return
  fi
  local current; current="$(readlink "${dst}")"
  if [[ "${current}" != "${src}" ]]; then
    say "[verify] wrong target: ${dst} → ${current} (expected ${src})"
    fail=1
  fi
}

OWNED_FILE="${HOME}/.claude/.framework-owned"

check_copy() {
  local dst="$1" src="$2" prev=""
  if [[ ! -e "${dst}" ]]; then
    say "[verify] missing: ${dst}"
    fail=1
    return
  fi
  cmp -s "${dst}" "${src}" && return
  # Differs from source: stale only if it is still what install.sh wrote.
  [[ -f "${OWNED_FILE}" ]] && prev="$(awk -v p="${dst}" '{h=$1; sub(/^[^ ]+  /,""); if ($0==p) print h}' "${OWNED_FILE}" | tail -1)"
  if [[ -n "${prev}" && "$(shasum -a 256 "${dst}" | awk '{print $1}')" == "${prev}" ]]; then
    say "[verify] stale copy: ${dst}"
    fail=1
  else
    say "[verify] other layer: ${dst}"
  fi
}

# A target install.sh deploys from HEAD (deploy_committed): it must equal the
# committed file. A working-tree edit not yet committed is named, not failed:
# it reaches the target after a commit and install.sh.
check_committed() {
  local dst="$1" rel="$2" want prev
  if ! git -C "${FRAMEWORK_ROOT}" cat-file -e "HEAD:${rel}" 2>/dev/null; then
    say "[verify] not committed: ${rel}"
    fail=1
    return
  fi
  want="$(git -C "${FRAMEWORK_ROOT}" show "HEAD:${rel}" | shasum -a 256 | awk '{print $1}')"
  git -C "${FRAMEWORK_ROOT}" diff --quiet HEAD -- "${rel}" \
    || say "[verify] uncommitted edits: ${rel} (they reach ${dst} after a commit and install.sh)"
  if [[ -L "${dst}" ]]; then
    say "[verify] symlink, expected a copy of HEAD:${rel}: ${dst}"
    fail=1
    return
  fi
  if [[ ! -f "${dst}" ]]; then
    say "[verify] missing: ${dst}"
    fail=1
    return
  fi
  local have; have="$(shasum -a 256 "${dst}" | awk '{print $1}')"
  [[ "${have}" == "${want}" ]] && return
  [[ -f "${OWNED_FILE}" ]] && prev="$(awk -v p="${dst}" '{h=$1; sub(/^[^ ]+  /,""); if ($0==p) print h}' "${OWNED_FILE}" | tail -1)"
  if [[ -n "${prev:-}" && "${have}" == "${prev}" ]]; then
    say "[verify] stale copy (HEAD:${rel} changed): ${dst}"
    fail=1
  else
    say "[verify] other layer: ${dst}"
  fi
}

check_skill() {
  local dst="$1" src="$2"
  if [[ -e "${dst}" && ! -L "${dst}" ]]; then
    say "[verify] other layer: ${dst}"
    return
  fi
  check_symlink "${dst}" "${src}"
}

# Skills
for skill in "${FRAMEWORK_ROOT}/skills"/*/; do
  [[ -d "$skill" ]] || continue
  skill="${skill%/}"
  name="$(basename "${skill}")"
  check_skill "${HOME}/.claude/skills/${name}" "${skill}"
  check_skill "${HOME}/.codex/skills/${name}" "${skill}"
done

# Hooks (copied)
for hook in "${FRAMEWORK_ROOT}/hooks"/*/*.sh; do
  [[ -f "$hook" ]] || continue
  name="$(basename "${hook}")"
  check_copy "${HOME}/.claude/hooks/${name}" "${hook}"
done

# Bin
for binfile in "${FRAMEWORK_ROOT}/bin"/*; do
  [[ -f "$binfile" ]] || continue
  name="$(basename "${binfile}")"
  check_symlink "${HOME}/.local/bin/${name}" "${binfile}"
done

# Agents + cmux desk
for agent in "${FRAMEWORK_ROOT}/agents"/*.md; do
  case "$(basename "$agent")" in README.md|INDEX.md) continue ;; esac
  check_copy "${HOME}/.claude/agents/$(basename "$agent")" "${agent}"
done
# An installed agent is owned by its layer repo; an agent-scout draft left next
# to it can go stale. Warn only: never move it, never fail.
HR_AGENTS="${AGENT_SCOUT_HR:-${HOME}/.local/share/cmux/hr}/agents"
for draft in "${HR_AGENTS}"/*.md; do
  [[ -f "${draft}" && -f "${HOME}/.claude/agents/$(basename "${draft}")" ]] || continue
  say "[verify] leftover draft: ${draft} — the agent is installed; move the draft to ${HR_AGENTS}/archive/"
done
if [[ -d "${FRAMEWORK_ROOT}/cmux" ]]; then
  check_committed "${HOME}/.local/bin/brief" cmux/brief
  check_symlink "${HOME}/.config/cmux/morning-brief.sh" "${FRAMEWORK_ROOT}/cmux/morning-brief.sh"
fi

# Statusline + AGENTS base (copied)
[[ -f "${FRAMEWORK_ROOT}/configs/claude/statusline.sh" ]] \
  && check_copy "${HOME}/.claude/statusline.sh" "${FRAMEWORK_ROOT}/configs/claude/statusline.sh"
[[ -f "${FRAMEWORK_ROOT}/AGENTS.md" ]] \
  && check_copy "${HOME}/.claude/AGENTS.md.framework-base" "${FRAMEWORK_ROOT}/AGENTS.md"

# Global rules: Claude rules copy + one Codex AGENTS.md block per rule
check_rule() {
  local id="$1" src="$2"
  check_copy "${HOME}/.claude/rules/${id}.md" "${src}"
  if ! python3 - "${HOME}/.codex/AGENTS.md" "${src}" "${id}" <<'PY'
import sys
s, e = f"<!-- agent-framework:{sys.argv[3]}:start -->\n", f"\n<!-- agent-framework:{sys.argv[3]}:end -->"
try:
    t = open(sys.argv[1]).read()
except OSError:
    sys.exit(1)
sys.exit(0 if s + open(sys.argv[2]).read().rstrip("\n") + e in t else 1)
PY
  then
    say "[verify] stale or missing L1 block ${id}: ${HOME}/.codex/AGENTS.md"
    fail=1
  fi
}
[[ -f "${FRAMEWORK_ROOT}/cmux/session-report.md" ]] \
  && check_rule cmux-session-report "${FRAMEWORK_ROOT}/cmux/session-report.md"
for rule in "${FRAMEWORK_ROOT}/rules"/*.md; do
  [[ -f "${rule}" ]] || continue
  name="$(basename "${rule}")"
  check_rule "${name%.md}" "${rule}"
done

if (( fail == 1 )); then
  say "[verify] deployment drift — re-run install.sh"
  exit 2
fi

# 3) Per-user launchd jobs: each must run its own named launcher, not an
#    interpreter, or macOS lists it as "bash"/"sh"/... (constraint
#    architecture-launchd-job-named). Only on macOS, where launchd exists.
#    Findings go to stdout; a plist it cannot read (stderr) is not ours to judge.
if [[ "$(uname -s)" == Darwin ]]; then
  launchd_out="$(python3 -I "${FRAMEWORK_ROOT}/bin/launchd-name-lint" --quiet 2>/dev/null)"
  if [[ -n "${launchd_out}" ]]; then
    say "${launchd_out}"
    say "[verify] launchd jobs run under a generic name — register them with launchd-job install (a job that needs a privacy permission: a named app bundle, rules/launchd-named-programs.md)"
    exit 4
  fi
fi

say "[verify] in sync"
exit 0
