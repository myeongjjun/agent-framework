#!/usr/bin/env bash
# install.sh — agent-framework L1 baseline installer.
#
# Pulls L1 contents into the user's runtime locations:
#   skills/*               → ~/.claude/skills/<name>   (symlink)
#                           ~/.codex/skills/<name>    (symlink, same source)
#   hooks/**/*.sh          → ~/.claude/hooks/<name>    (copy + chmod +x)
#   bin/*                  → ~/.local/bin/<name>       (symlink)
#   configs/claude/statusline.sh → ~/.claude/statusline.sh (copy + chmod +x)
#   AGENTS.md              → ~/.claude/AGENTS.md       (copy, L1 base only — personas append)
#   rules/*.md             → ~/.claude/rules/<name>   (copy) + a marked block in ~/.codex/AGENTS.md
#
# Ownership: a copied target belongs to the layer that last wrote it. This
# installer records what it wrote in ~/.claude/.framework-owned and only
# updates a target whose content is still what it wrote (or equals the
# source). A target another layer or the user has written is left alone,
# so L1 and a persona installer can run in any order. --force takes a
# target over. An owned target whose source is gone from L1 is removed.
#
# Symlinks point back at this repo so L1 git pulls are immediately
# visible to running tools without re-running install.sh.
#
# Hooks are copied (not symlinked) so the running Claude Code can read
# them without resolving relative paths inside the framework repo.
# guard-permission-bypass.sh will then prevent agent edits to the
# deployed copy; source edits go to this repo's hooks/general/.
#
# Atomicity: per-file operations. A refused target is reported and
# skipped; the remaining sections still run, and the refusal surfaces
# as the final exit code. Re-run is safe.
#
# Skills follow the same rule by type: a non-symlink dir at
# ~/.{claude,codex}/skills/<name> is another layer's copy and is left in
# place. --force replaces it with the L1 symlink.
#
# Idempotent: re-running with no L1 changes is a no-op (or just
# re-creates symlinks pointing at the same target).
#
# Exit codes:
#   0  success
#   1  generic failure
#   2  framework directory missing or malformed
#   3  refused: a bin target exists as a non-symlink and would need
#      user-confirmed overwrite (--force); reported after all sections run

set -euo pipefail

# ---------------------------------------------------------------------------
# Locate the framework root (the parent of scripts/).
# ---------------------------------------------------------------------------
SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
FRAMEWORK_ROOT="$(cd "${SCRIPT_DIR}/.." && pwd)"

[[ -d "${FRAMEWORK_ROOT}/skills" && -d "${FRAMEWORK_ROOT}/hooks" && -d "${FRAMEWORK_ROOT}/bin" ]] || {
  echo "[install] framework root missing expected dirs (skills/hooks/bin): ${FRAMEWORK_ROOT}" >&2
  exit 2
}

# ---------------------------------------------------------------------------
# CLI flags
# ---------------------------------------------------------------------------
ONLY_HOOK=""
DRY_RUN=0
FORCE=0
while (( $# > 0 )); do
  case "$1" in
    --dry-run) DRY_RUN=1 ;;
    --only-hook)
      [[ "${2:-}" =~ ^[a-zA-Z0-9_-]+/[a-zA-Z0-9_-]+[.]sh$ ]] || { echo "expected category/name.sh" >&2; exit 2; }
      ONLY_HOOK="$2"; shift ;;
    --force)   FORCE=1 ;;
    -h|--help)
      sed -n '2,28p' "$0" >&2
      exit 0 ;;
    *) echo "[install] unknown flag: $1" >&2; exit 1 ;;
  esac
  shift
done

REFUSED=0

ok()   { printf '\033[0;32m✓\033[0m %s\n' "$*"; }
warn() { printf '\033[1;33m⚠\033[0m %s\n' "$*"; }
err()  { printf '\033[0;31m✗\033[0m %s\n' "$*" >&2; }

run() {
  if (( DRY_RUN == 1 )); then
    printf '  [dry-run] %s\n' "$*"
  else
    "$@"
  fi
}

# ---------------------------------------------------------------------------
# Copied targets: ownership manifest (see header).
# ---------------------------------------------------------------------------
OWNED_FILE="${HOME}/.claude/.framework-owned"
SNAPSHOT_FILE="${HOME}/.claude/.framework-checksums"
OWNED_NEW="$(mktemp)"
trap 'rm -f "${OWNED_NEW}"' EXIT

sha() { shasum -a 256 "$1" | awk '{print $1}'; }
note() { printf '· %s\n' "$*"; }

# Hash this installer last wrote to <dst>. An install that predates the
# manifest is read from its source snapshot (keyed by source path).
owned_sum() {
  local dst="$1" rel="$2" file key
  if [[ -f "${OWNED_FILE}" ]]; then file="${OWNED_FILE}"; key="${dst}"
  elif [[ -f "${SNAPSHOT_FILE}" ]]; then file="${SNAPSHOT_FILE}"; key="${rel}"
  else return 0; fi
  awk -v p="${key}" '{h=$1; sub(/^[^ ]+  /,""); if ($0==p) print h}' "${file}" | tail -1
}

deploy_copy() {
  local src="$1" dst="$2" mode="$3" label="$4"
  local rel="${src#"${FRAMEWORK_ROOT}/"}" src_sum dst_sum="" prev
  src_sum="$(sha "${src}")"
  if [[ -e "${dst}" || -L "${dst}" ]]; then
    [[ -f "${dst}" && ! -L "${dst}" ]] && dst_sum="$(sha "${dst}")"
    if [[ "${dst_sum}" == "${src_sum}" ]]; then
      printf '%s  %s\n' "${src_sum}" "${dst}" >> "${OWNED_NEW}"
      ok "${label} (already current)"
      return 0
    fi
    prev="$(owned_sum "${dst}" "${rel}")"
    if [[ -z "${dst_sum}" || "${dst_sum}" != "${prev}" ]] && (( FORCE == 0 )); then
      note "${label}: ${dst} was written by another layer — kept"
      return 0
    fi
  fi
  if (( DRY_RUN == 1 )); then
    printf '  [dry-run] install -m %s %s %s\n' "${mode}" "${src}" "${dst}"
  else
    mkdir -p "$(dirname "${dst}")"
    [[ -L "${dst}" ]] && rm -f "${dst}"
    install -m "${mode}" "${src}" "${dst}"
  fi
  printf '%s  %s\n' "${src_sum}" "${dst}" >> "${OWNED_NEW}"
  ok "${label} → ${dst}"
}

# Deploy a tracked file as it is in HEAD, not as it is in the working tree:
# an edit reaches <dst> only after it is committed and install.sh runs again.
# The new content is written next to <dst> and moved over it in one rename,
# so a running reader sees the old file or the new one, never half of it.
# Ownership follows deploy_copy; a symlink (the pre-copy install) is replaced.
deploy_committed() {
  local rel="$1" dst="$2" mode="$3" label="$4" tmp sum dst_sum="" prev
  if (( DRY_RUN == 1 )); then tmp="$(mktemp)"
  else
    mkdir -p "$(dirname "${dst}")"
    tmp="$(mktemp "$(dirname "${dst}")/.$(basename "${dst}").XXXXXX")"
  fi
  if ! git -C "${FRAMEWORK_ROOT}" show "HEAD:${rel}" > "${tmp}" 2>/dev/null; then
    rm -f "${tmp}"
    err "${label}: ${rel} is not in a commit of ${FRAMEWORK_ROOT} — commit it, then re-run install.sh"
    REFUSED=1
    return 0
  fi
  git -C "${FRAMEWORK_ROOT}" diff --quiet HEAD -- "${rel}" \
    || warn "${label}: ${rel} has uncommitted edits — they reach ${dst} after a commit and install.sh"
  sum="$(sha "${tmp}")"
  if [[ -f "${dst}" && ! -L "${dst}" ]]; then
    dst_sum="$(sha "${dst}")"
    if [[ "${dst_sum}" == "${sum}" ]]; then
      rm -f "${tmp}"
      printf '%s  %s\n' "${sum}" "${dst}" >> "${OWNED_NEW}"
      ok "${label} (already current)"
      return 0
    fi
    prev="$(owned_sum "${dst}" "${rel}")"
    if [[ "${dst_sum}" != "${prev}" ]] && (( FORCE == 0 )); then
      rm -f "${tmp}"
      err "${label}: ${dst} was not written by this installer. Re-run with --force to overwrite."
      REFUSED=1
      return 0
    fi
  elif [[ -e "${dst}" && ! -L "${dst}" ]] && (( FORCE == 0 )); then
    rm -f "${tmp}"
    err "${label}: ${dst} is not a file. Re-run with --force to overwrite."
    REFUSED=1
    return 0
  fi
  if (( DRY_RUN == 1 )); then
    rm -f "${tmp}"
    printf '  [dry-run] git show HEAD:%s > %s\n' "${rel}" "${dst}"
  else
    chmod "${mode}" "${tmp}"
    [[ -d "${dst}" && ! -L "${dst}" ]] && rm -rf "${dst}"
    mv -f "${tmp}" "${dst}"
  fi
  printf '%s  %s\n' "${sum}" "${dst}" >> "${OWNED_NEW}"
  ok "${label} → ${dst} (HEAD:${rel})"
}

# ---------------------------------------------------------------------------
# --only-hook category/name.sh deploys one hook without touching other work in progress.
if [[ -n "$ONLY_HOOK" ]]; then
  src="$FRAMEWORK_ROOT/hooks/$ONLY_HOOK"
  [[ -f "$src" && ! -L "$src" ]] || exit 2
  name="${ONLY_HOOK##*/}"
  dst="$HOME/.claude/hooks/$name"
  deploy_copy "$src" "$dst" 755 "hook $name"
  (( DRY_RUN )) && exit 0
  [[ -s "$OWNED_NEW" ]] || exit 3
  if [[ -f "$OWNED_FILE" ]]; then
    awk -v p="$dst" '{line=$0; sub(/^[^ ]+  /,"",line); if (line!=p) print}' "$OWNED_FILE" >> "$OWNED_NEW"
  fi
  sort -u -k2 "$OWNED_NEW" > "$OWNED_FILE"
  exit 0
fi

# 1) Skills — symlink each skill dir into ~/.claude/skills and ~/.codex/skills
# ---------------------------------------------------------------------------
install_skill() {
  local src="$1" target_dir="$2"
  local name; name="$(basename "$src")"
  local dst="${target_dir}/${name}"

  mkdir -p "${target_dir}"

  if [[ -L "${dst}" ]]; then
    # Existing symlink — replace if not pointing at our source
    local current; current="$(readlink "${dst}")"
    if [[ "${current}" == "${src}" ]]; then
      ok "skill ${name} → ${target_dir} (already linked)"
      return 0
    fi
    run rm -f "${dst}"
  elif [[ -e "${dst}" ]]; then
    # Regular file/dir — another layer's copy. Same rule as copied targets.
    if (( FORCE == 0 )); then
      note "skill ${name}: ${dst} was written by another layer — kept"
      return 0
    fi
    run rm -rf "${dst}"
  fi

  run ln -s "${src}" "${dst}"
  ok "skill ${name} → ${target_dir}"
}

for skill in "${FRAMEWORK_ROOT}/skills"/*/; do
  [[ -d "$skill" ]] || continue
  skill="${skill%/}"
  install_skill "${skill}" "${HOME}/.claude/skills"
  install_skill "${skill}" "${HOME}/.codex/skills"
done

# ---------------------------------------------------------------------------
# 2) Hooks — copy each .sh into ~/.claude/hooks/ (copied, not symlinked,
#    so the deployed copy can be guarded while source lives in this repo).
# ---------------------------------------------------------------------------
for hook in "${FRAMEWORK_ROOT}/hooks"/*/*.sh; do
  [[ -f "$hook" ]] || continue
  name="$(basename "$hook")"
  deploy_copy "${hook}" "${HOME}/.claude/hooks/${name}" 755 "hook ${name}"
done

# ---------------------------------------------------------------------------
# 3) bin — symlink each into ~/.local/bin/
# ---------------------------------------------------------------------------
mkdir -p "${HOME}/.local/bin"
for binfile in "${FRAMEWORK_ROOT}/bin"/*; do
  [[ -f "$binfile" ]] || continue
  name="$(basename "$binfile")"
  dst="${HOME}/.local/bin/${name}"
  if [[ -L "${dst}" ]]; then
    current="$(readlink "${dst}")"
    if [[ "${current}" == "${binfile}" ]]; then
      ok "bin ${name} (already linked)"
      continue
    fi
    run rm -f "${dst}"
  elif [[ -e "${dst}" ]]; then
    if (( FORCE == 0 )); then
      err "bin ${name} at ${dst} is not a symlink. Re-run with --force to overwrite."
      REFUSED=1
      continue
    fi
    run rm -f "${dst}"
  fi
  run chmod +x "${binfile}"
  run ln -s "${binfile}" "${dst}"
  ok "bin ${name} → ~/.local/bin/"
done

# ---------------------------------------------------------------------------
# 3b) Agents + cmux session desk (ADR-003).
#     agents/*.md        → ~/.claude/agents/   (copy; claude --agent <name>)
#     cmux/ desk files   → ~/.config/cmux/ (symlinks)
#     cmux/brief         → ~/.local/bin/brief (copy of the COMMITTED file, see
#                          deploy_committed: a half-saved edit never runs live)
#     cmux/seeds/*       → ~/.local/share/cmux/orch/ (copied once; local-only
#                          git, no remote — orch edits them with user data;
#                          bin/seed-diff names a copy whose seed has changed)
#     cmux/automations.json → merged by rule id into ~/.cmuxterm/automations.json
#     Personas extend the morning start via ~/.config/cmux/morning-brief.d/*.sh.
# ---------------------------------------------------------------------------
link_file() {
  local src="$1" dst="$2" label="$3"
  if [[ -L "${dst}" ]]; then
    if [[ "$(readlink "${dst}")" == "${src}" ]]; then
      ok "${label} (already linked)"
      return 0
    fi
    run rm -f "${dst}"
  elif [[ -e "${dst}" ]]; then
    if (( FORCE == 0 )); then
      err "${label}: ${dst} is not a symlink. Re-run with --force to overwrite."
      REFUSED=1
      return 0
    fi
    run rm -rf "${dst}"
  fi
  run ln -s "${src}" "${dst}"
  ok "${label} → ${dst}"
}

for agent in "${FRAMEWORK_ROOT}/agents"/*.md; do
  name="$(basename "$agent")"
  case "$name" in README.md|INDEX.md) continue ;; esac
  deploy_copy "${agent}" "${HOME}/.claude/agents/${name}" 644 "agent ${name%.md}"
done

CMUX_SRC="${FRAMEWORK_ROOT}/cmux"
if [[ -d "${CMUX_SRC}" ]]; then
  mkdir -p "${HOME}/.config/cmux/sidebars" "${HOME}/.config/cmux/morning-brief.d"
  run chmod +x "${CMUX_SRC}/brief" "${CMUX_SRC}/morning-brief.sh" "${CMUX_SRC}/sessions-toggle.sh"
  for f in morning-brief.sh morning-brief.md brief-mod sessions-toggle.sh; do
    link_file "${CMUX_SRC}/${f}" "${HOME}/.config/cmux/${f}" "cmux ${f}"
  done
  deploy_committed cmux/brief "${HOME}/.local/bin/brief" 755 "bin brief"

  ORCH_DATA="${HOME}/.local/share/cmux/orch"
  mkdir -p "${ORCH_DATA}"
  for seed in "${CMUX_SRC}/seeds"/*.md; do
    name="$(basename "$seed")"
    [[ -e "${ORCH_DATA}/${name}" ]] || run cp "${seed}" "${ORCH_DATA}/${name}"
    link_file "${ORCH_DATA}/${name}" "${HOME}/.config/cmux/${name}" "cmux ${name}"
  done
  [[ -d "${ORCH_DATA}/.git" ]] || run git -C "${ORCH_DATA}" init -q

  # agent-scout seat panes run unattended in folders under the pane root. sib
  # pre-trusts a folder for Claude and Codex only when it is under $HOME and
  # matches its allowlist, so list `<root>/*` there.
  # shellcheck disable=SC2088  # a literal `~/` pattern: sib expands it
  PANE_ROOT_PAT="~/.local/share/cmux/hr/panes/*"
  SIB_TRUST="${XDG_CONFIG_HOME:-${HOME}/.config}/sib/trusted-dirs"
  # The office (brief) hands role art to one Codex pane at a time, in a job
  # folder under ~/.local/share/cmux/office-art/jobs; it is unattended too.
  # shellcheck disable=SC2088  # literal `~/` patterns: sib expands them
  for entry in "${PANE_ROOT_PAT}|agent-scout seat panes" \
               "~/.local/share/cmux/office-art/jobs/*|brief office art panes"; do
    pat="${entry%%|*}" what="${entry#*|}"
    pat_re="$(printf '%s' "${pat}" | sed 's/[.*]/\\&/g')"
    grep -qE "^[[:space:]]*${pat_re}[[:space:]]*(#.*)?\$" "${SIB_TRUST}" 2>/dev/null && continue
    if (( DRY_RUN == 1 )); then
      printf '  [dry-run] add %s to %s\n' "${pat}" "${SIB_TRUST}"
    else
      mkdir -p "$(dirname "${SIB_TRUST}")"
      [[ -s "${SIB_TRUST}" ]] || printf '# sib: dirs a sibling may start in without the trust dialog\n' > "${SIB_TRUST}"
      printf '# %s (added by agent-framework install)\n%s\n' "${what}" "${pat}" >> "${SIB_TRUST}"
      ok "sib trusted-dirs: ${pat} (${what})"
    fi
  done

  if (( DRY_RUN == 1 )); then
    "${FRAMEWORK_ROOT}/bin/cmux-automations-merge" "${CMUX_SRC}/automations.json" --dry-run >/dev/null \
      && printf '  [dry-run] merge %s\n' "${CMUX_SRC}/automations.json"
  else
    "${FRAMEWORK_ROOT}/bin/cmux-automations-merge" "${CMUX_SRC}/automations.json" \
      && ok "cmux automations merged" || { err "cmux automations merge failed"; REFUSED=1; }
    "${HOME}/.local/bin/brief" render >/dev/null 2>&1 || warn "brief render failed (cmux not running?)"
  fi

  # Every 5 minutes, `brief warm-compact` compacts an idle large Claude session once, just before its
  # prompt cache expires, so a later answer re-writes a small context. The same tick runs one `brief patrol`: a turn
  # that ends in an API error or in sleep sends no Stop event, so only a clock can find it. launchd-job names the launcher.
  wc_plist="$(mktemp)"
  cat > "${wc_plist}" <<EOF
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
  <key>Label</key><string>com.agent-framework.brief-warm-compact</string>
  <key>ProgramArguments</key><array><string>${HOME}/.local/bin/brief</string><string>warm-compact</string></array>
  <key>StartInterval</key><integer>300</integer>
  <key>EnvironmentVariables</key><dict><key>PATH</key><string>${HOME}/.local/bin:/opt/homebrew/bin:/usr/local/bin:/usr/bin:/bin</string></dict>
  <key>StandardOutPath</key><string>${HOME}/.cache/cmux/warm-compact.log</string>
  <key>StandardErrorPath</key><string>${HOME}/.cache/cmux/warm-compact.log</string>
</dict></plist>
EOF
  wc_flags=(--name brief-warm-compact)
  (( DRY_RUN == 1 )) && wc_flags+=(--dry-run)
  [[ -n "${LAUNCHD_JOB_NO_LOAD:-}" ]] && wc_flags+=(--no-load)   # tests: write the files, load nothing
  "${FRAMEWORK_ROOT}/bin/launchd-job" install "${wc_plist}" "${wc_flags[@]}" \
    && ok "launchd brief-warm-compact" || warn "launchd brief-warm-compact not loaded: run scripts/install.sh yourself"
  rm -f "${wc_plist}"
fi

# ---------------------------------------------------------------------------
# 4) Statusline — the L1 baseline (provider-agnostic skeleton).
# ---------------------------------------------------------------------------
statusline_src="${FRAMEWORK_ROOT}/configs/claude/statusline.sh"
if [[ -f "${statusline_src}" ]]; then
  deploy_copy "${statusline_src}" "${HOME}/.claude/statusline.sh" 755 "statusline.sh"
fi

# ---------------------------------------------------------------------------
# 5) AGENTS.md — copy as base. Personas APPEND to this; never edit.
#    install only seeds ~/.claude/AGENTS.md.framework-base; the actual
#    ~/.claude/AGENTS.md is the persona's responsibility to compose.
# ---------------------------------------------------------------------------
if [[ -f "${FRAMEWORK_ROOT}/AGENTS.md" ]]; then
  deploy_copy "${FRAMEWORK_ROOT}/AGENTS.md" "${HOME}/.claude/AGENTS.md.framework-base" 644 "AGENTS.md.framework-base"
fi

# ---------------------------------------------------------------------------
# 5a) Global rules — reach every session, not only the ones `sib spawn`
#     starts. Claude Code loads ~/.claude/rules/*.md in every session;
#     Codex reads ~/.codex/AGENTS.md, which another layer owns, so L1 keeps
#     one marked block per rule inside it.
#       cmux/session-report.md → rules/cmux-session-report.md
#       rules/<name>.md        → rules/<name>.md
# ---------------------------------------------------------------------------
codex_md="${HOME}/.codex/AGENTS.md"
codex_rule_block() {
  local id="$1" src="$2"
  if (( DRY_RUN == 1 )); then
    printf '  [dry-run] update L1 block %s in %s\n' "${id}" "${codex_md}"
    return 0
  fi
  mkdir -p "$(dirname "${codex_md}")"
  L1_BLOCK_SRC="${src}" L1_BLOCK_ID="${id}" python3 - "${codex_md}" <<'PY'
import os, sys
path, bid = sys.argv[1], os.environ["L1_BLOCK_ID"]
start, end = f"<!-- agent-framework:{bid}:start -->", f"<!-- agent-framework:{bid}:end -->"
block = start + "\n" + open(os.environ["L1_BLOCK_SRC"]).read().rstrip("\n") + "\n" + end
try:
    text = open(path).read()
except FileNotFoundError:
    text = ""
if start in text and end in text:
    head, rest = text.split(start, 1)
    new = head + block + rest.split(end, 1)[1]
else:
    new = text.rstrip("\n") + ("\n\n" if text.strip() else "") + block + "\n"
if new != text:
    open(path, "w").write(new)
PY
  ok "codex AGENTS.md L1 block ${id} → ${codex_md}"
}

report_src="${FRAMEWORK_ROOT}/cmux/session-report.md"
if [[ -f "${report_src}" ]]; then
  deploy_copy "${report_src}" "${HOME}/.claude/rules/cmux-session-report.md" 644 "rules/cmux-session-report.md"
  codex_rule_block cmux-session-report "${report_src}"
fi
for rule in "${FRAMEWORK_ROOT}/rules"/*.md; do
  [[ -f "${rule}" ]] || continue
  name="$(basename "${rule}")"
  deploy_copy "${rule}" "${HOME}/.claude/rules/${name}" 644 "rules/${name}"
  codex_rule_block "${name%.md}" "${rule}"
done

# launchd-name-lint (rules/launchd-named-programs.md): a morning check that
# hands the desk any LaunchAgent shown under a generic name, and the local
# ignore list for jobs other software owns (seeded once, never overwritten).
if [[ -f "${CMUX_SRC}/morning-launchd-names.sh" ]]; then
  run chmod +x "${CMUX_SRC}/morning-launchd-names.sh"
  link_file "${CMUX_SRC}/morning-launchd-names.sh" \
    "${HOME}/.config/cmux/morning-brief.d/launchd-names.sh" "cmux morning-brief.d/launchd-names.sh"
fi
# Desk token use, measured over days: a morning check that records each day's
# `brief desk-usage` and hands the desk one line about yesterday.
if [[ -f "${CMUX_SRC}/morning-desk-usage.sh" ]]; then
  run chmod +x "${CMUX_SRC}/morning-desk-usage.sh"
  link_file "${CMUX_SRC}/morning-desk-usage.sh" \
    "${HOME}/.config/cmux/morning-brief.d/desk-usage.sh" "cmux morning-brief.d/desk-usage.sh"
fi
# Stale uncommitted work (bin/stale-uncommitted): a morning check that hands the desk one line per
# repository whose main checkout holds paths uncommitted for more than 2 days, with their writer.
if [[ -f "${CMUX_SRC}/morning-stale-uncommitted.sh" ]]; then
  run chmod +x "${CMUX_SRC}/morning-stale-uncommitted.sh"
  link_file "${CMUX_SRC}/morning-stale-uncommitted.sh" \
    "${HOME}/.config/cmux/morning-brief.d/stale-uncommitted.sh" "cmux morning-brief.d/stale-uncommitted.sh"
fi
# Task records (`brief task`): keeps a local text copy of the user's words, briefs and reports before
# the transcripts they come from expire. It tells the desk nothing.
if [[ -f "${CMUX_SRC}/morning-task-copies.sh" ]]; then
  run chmod +x "${CMUX_SRC}/morning-task-copies.sh"
  link_file "${CMUX_SRC}/morning-task-copies.sh" \
    "${HOME}/.config/cmux/morning-brief.d/task-copies.sh" "cmux morning-brief.d/task-copies.sh"
fi
# Outside material (bin/outside-material): a morning check that hands the desk one line about the
# daily first-party list and the weekly topic search, and which run is due. The source list is a seed.
if [[ -f "${CMUX_SRC}/morning-outside-material.sh" ]]; then
  run chmod +x "${CMUX_SRC}/morning-outside-material.sh"
  link_file "${CMUX_SRC}/morning-outside-material.sh" \
    "${HOME}/.config/cmux/morning-brief.d/outside-material.sh" "cmux morning-brief.d/outside-material.sh"
fi
lint_ignore="${XDG_CONFIG_HOME:-${HOME}/.config}/launchd-name-lint/ignore"
if [[ ! -e "${lint_ignore}" ]]; then
  if (( DRY_RUN == 1 )); then
    printf '  [dry-run] seed %s\n' "${lint_ignore}"
  else
    mkdir -p "$(dirname "${lint_ignore}")"
    printf '%s\n' "# launchd-name-lint: labels of LaunchAgents that other software writes and rewrites itself." \
      "# One glob per line, e.g. com.vendor.*. These are not ours to rename." > "${lint_ignore}"
    ok "launchd-name-lint ignore list → ${lint_ignore}"
  fi
fi

# ---------------------------------------------------------------------------
# 5b) Ownership manifest. An owned target that this run did not deploy has
#     left L1: remove it if it is still exactly what L1 wrote. A copy that
#     changed since is kept and named. An install that predates the manifest
#     has only the source snapshot; its agents/ entries map to their
#     ~/.claude/agents/ copies, so a retired agent leaves every machine.
# ---------------------------------------------------------------------------
owned_before() {
  if [[ -f "${OWNED_FILE}" ]]; then cat "${OWNED_FILE}"
  elif [[ -f "${SNAPSHOT_FILE}" ]]; then
    awk -v d="${HOME}/.claude/agents/" '{h=$1; sub(/^[^ ]+  /,"")}
      /^agents\/[^\/]+\.md$/ && $0 !~ /\/(README|INDEX)\.md$/ {sub(/^agents\//,""); print h "  " d $0}' "${SNAPSHOT_FILE}"
  fi
}
while IFS= read -r line; do
  [[ -n "${line}" ]] || continue
  old_sum="${line%%  *}"; old_dst="${line#*  }"
  awk -v p="${old_dst}" '{sub(/^[^ ]+  /,""); if ($0==p) f=1} END{exit !f}' "${OWNED_NEW}" && continue
  [[ -f "${old_dst}" && ! -L "${old_dst}" ]] || continue
  if [[ "$(sha "${old_dst}")" != "${old_sum}" ]]; then
    note "${old_dst}: its source left L1, but the copy changed since L1 wrote it — kept; remove it by hand if retired"
    continue
  fi
  run rm -f "${old_dst}"
  ok "removed ${old_dst} (no longer in L1)"
done < <(owned_before)
if (( DRY_RUN == 0 )); then
  mkdir -p "${HOME}/.claude"
  sort -u -k2 "${OWNED_NEW}" > "${OWNED_FILE}"
fi

# ---------------------------------------------------------------------------
# 6) Drift-detection checksum file — verify.sh consumes this.
# ---------------------------------------------------------------------------
sum_file="${HOME}/.claude/.framework-checksums"
if (( DRY_RUN == 0 )); then
  (
    cd "${FRAMEWORK_ROOT}"
    {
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
    } > "${sum_file}"
  )
  ok "checksum snapshot → ${sum_file}"
else
  printf '  [dry-run] would write checksum snapshot to %s\n' "${sum_file}"
fi

# ---------------------------------------------------------------------------
# 7) Seeded desk profiles keep their values and are never rewritten, so a
#    seed that changed since is only reported: one line per difference.
# ---------------------------------------------------------------------------
if [[ -d "${CMUX_SRC}/seeds" ]]; then
  while IFS= read -r line; do
    [[ -n "${line}" ]] && warn "seed-diff: ${line}"
  done < <("${FRAMEWORK_ROOT}/bin/seed-diff" 2>&1 || true)
fi

echo ""
if (( REFUSED == 1 )); then
  err "L1 install finished with refused targets (see ✗ above)."
else
  ok "L1 install complete."
fi
echo "   Source : ${FRAMEWORK_ROOT}"
echo "   Targets: ~/.claude/{skills,hooks,agents,statusline.sh,AGENTS.md.framework-base}"
echo "            ~/.codex/skills"
echo "            ~/.local/bin"
echo ""
echo "   Update path: scripts/check-update.sh (run via cron / SessionStart)."
(( REFUSED == 0 )) || exit 3
