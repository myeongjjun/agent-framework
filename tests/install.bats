#!/usr/bin/env bats
# Tests for scripts/install.sh and scripts/verify.sh.
#
# Each test copies the tracked framework tree into a throwaway dir and runs
# that copy's scripts against a throwaway HOME, so the real ~/.claude,
# ~/.codex, ~/.local/bin and ~/.cmuxterm are never read or written, and a
# test may edit "L1 source" without touching this checkout.

setup() {
  REPO_ROOT="$(cd "$BATS_TEST_DIRNAME/.." && pwd)"
  FW="$BATS_TEST_TMPDIR/fw"
  mkdir -p "$FW"
  git -C "$REPO_ROOT" ls-files -z | (cd "$REPO_ROOT" && tar --null -T - -cf -) | tar -xf - -C "$FW"
  # install.sh deploys brief from HEAD, so the copy is a repo with one commit.
  git -C "$FW" init -q
  git -C "$FW" add -A
  git -C "$FW" -c user.name=t -c user.email=t@t commit -qm base

  export HOME="$BATS_TEST_TMPDIR/home"
  mkdir -p "$HOME"
  unset XDG_CONFIG_HOME XDG_DATA_HOME CLAUDE_CONFIG_DIR
  # install.sh ends with `brief render`; never let it reach a live cmux.
  export BRIEF_CMUX=/usr/bin/false
  # It fails every time: one try, not three with waits between them.
  export BRIEF_CMUX_TRIES=1

  INSTALL="$FW/scripts/install.sh"
  VERIFY="$FW/scripts/verify.sh"
}

first_hook() { basename "$(ls "$FW"/hooks/general/*.sh | head -1)"; }

@test "fresh install deploys every L1 surface into an empty HOME" {
  run "$INSTALL"
  [ "$status" -eq 0 ]
  [[ "$output" == *"L1 install complete."* ]] || false

  for s in "$FW"/skills/*/; do
    s="${s%/}"; n="$(basename "$s")"
    [ "$(readlink "$HOME/.claude/skills/$n")" = "$s" ]
    [ "$(readlink "$HOME/.codex/skills/$n")" = "$s" ]
  done
  for h in "$FW"/hooks/*/*.sh; do
    d="$HOME/.claude/hooks/$(basename "$h")"
    [ -f "$d" ] && [ ! -L "$d" ] && [ -x "$d" ]
    cmp -s "$h" "$d"
  done
  for b in "$FW"/bin/*; do
    [ -f "$b" ] || continue
    [ "$(readlink "$HOME/.local/bin/$(basename "$b")")" = "$b" ]
  done
  [ -f "$HOME/.local/bin/brief" ] && [ ! -L "$HOME/.local/bin/brief" ] && [ -x "$HOME/.local/bin/brief" ]
  git -C "$FW" show HEAD:cmux/brief | cmp -s - "$HOME/.local/bin/brief"
  cmp -s "$FW/AGENTS.md" "$HOME/.claude/AGENTS.md.framework-base"
  [ -f "$HOME/.claude/agents/orch.md" ]
  [ -x "$HOME/.claude/statusline.sh" ]
  [ -f "$HOME/.cmuxterm/automations.json" ]
  [ -d "$HOME/.local/share/cmux/orch/.git" ]
  [ -s "$HOME/.claude/.framework-owned" ]
  [ -s "$HOME/.claude/.framework-checksums" ]
}

@test "verify reports in sync right after install" {
  "$INSTALL" >/dev/null
  run "$VERIFY"
  [ "$status" -eq 0 ]
  [[ "$output" == *"in sync"* ]]
}

@test "desk edit paths name regular local files after install and reinstall" {
  "$INSTALL" >/dev/null
  for pass in fresh reinstall; do
    python3 - "$HOME/.claude/agents/orch.md" "$pass" <<'PY'
import re
import sys
from pathlib import Path

definition = Path(sys.argv[1]).read_text()
for name in ("orch-lessons.md", "orch-writing.md", "orch-areas.md"):
    paths = set(re.findall(r"`(~/[^`\n]+/" + re.escape(name) + r")`", definition))
    assert len(paths) == 1, (name, paths)
    path = Path(paths.pop()).expanduser()
    assert path.is_file() and not path.is_symlink(), path
    alias = Path.home() / ".config/cmux" / name
    assert alias.samefile(path), (alias, path)
    marker = "<!-- local edit survives reinstall -->\n"
    if sys.argv[2] == "fresh":
        with path.open("a") as stream:
            stream.write(marker)
    else:
        assert path.read_text().endswith(marker), path
PY
    [ "$?" -eq 0 ]
    if [ "$pass" = fresh ]; then
      "$INSTALL" >/dev/null
    fi
  done
}

@test "re-running install changes nothing" {
  "$INSTALL" >/dev/null
  before="$(cd "$HOME" && find .claude .codex .local/bin -print0 | sort -z | xargs -0 ls -ld | awk '{print $1, $NF}'; cat .claude/.framework-owned)"
  run "$INSTALL"
  [ "$status" -eq 0 ]
  after="$(cd "$HOME" && find .claude .codex .local/bin -print0 | sort -z | xargs -0 ls -ld | awk '{print $1, $NF}'; cat .claude/.framework-owned)"
  [ "$before" = "$after" ]
  run "$VERIFY"
  [ "$status" -eq 0 ]
}

@test "--dry-run deploys nothing" {
  run "$INSTALL" --dry-run
  [ "$status" -eq 0 ]
  [ ! -e "$HOME/.claude/.framework-checksums" ]
  [ ! -e "$HOME/.claude/.framework-owned" ]
  [ ! -e "$HOME/.claude/hooks" ]
  [ ! -e "$HOME/.cmuxterm/automations.json" ]
  [ -z "$(find "$HOME" -type l)" ]
}

@test "verify without a snapshot exits 3" {
  run "$VERIFY"
  [ "$status" -eq 3 ]
  [[ "$output" == *"no snapshot"* ]]
}

@test "verify flags L1 source changed since install (exit 1)" {
  "$INSTALL" >/dev/null
  echo "# changed" >> "$FW/hooks/general/$(first_hook)"
  run "$VERIFY"
  [ "$status" -eq 1 ]
  [[ "$output" == *"source vs snapshot DRIFT"* ]]
}

@test "verify flags a missing deployed hook (exit 2)" {
  "$INSTALL" >/dev/null
  h="$(first_hook)"
  rm "$HOME/.claude/hooks/$h"
  run "$VERIFY"
  [ "$status" -eq 2 ]
  [[ "$output" == *"missing: $HOME/.claude/hooks/$h"* ]]
}

@test "a hook another layer wrote is kept, and verify only lists it" {
  "$INSTALL" >/dev/null
  h="$HOME/.claude/hooks/$(first_hook)"
  echo "persona copy" > "$h"
  run "$INSTALL"
  [ "$status" -eq 0 ]
  [[ "$output" == *"written by another layer — kept"* ]] || false
  [ "$(cat "$h")" = "persona copy" ]
  run "$VERIFY"
  [ "$status" -eq 0 ]
  [[ "$output" == *"other layer: $h"* ]]
}

@test "--force takes a hook back from another layer" {
  "$INSTALL" >/dev/null
  n="$(first_hook)"
  echo "persona copy" > "$HOME/.claude/hooks/$n"
  run "$INSTALL" --force
  [ "$status" -eq 0 ]
  cmp -s "$FW/hooks/general/$n" "$HOME/.claude/hooks/$n"
}

@test "an L1 copy left stale by a source update is redeployed" {
  "$INSTALL" >/dev/null
  n="$(first_hook)"
  echo "# v2" >> "$FW/hooks/general/$n"
  run "$INSTALL"
  [ "$status" -eq 0 ]
  cmp -s "$FW/hooks/general/$n" "$HOME/.claude/hooks/$n"
  run "$VERIFY"
  [ "$status" -eq 0 ]
}

@test "an owned copy whose source left L1 is removed" {
  "$INSTALL" >/dev/null
  n="$(first_hook)"
  rm "$FW/hooks/general/$n"
  run "$INSTALL"
  [ "$status" -eq 0 ]
  [ ! -e "$HOME/.claude/hooks/$n" ]
  ! grep -q "/$n\$" "$HOME/.claude/.framework-owned"
}

@test "a deleted agent definition leaves ~/.claude/agents; a changed copy is kept and named" {
  "$INSTALL" >/dev/null
  printf -- '---\nname: gone\n---\n' > "$FW/agents/gone.md"
  printf -- '---\nname: edited\n---\n' > "$FW/agents/edited.md"
  "$INSTALL" >/dev/null
  echo "local edit" >> "$HOME/.claude/agents/edited.md"
  rm "$FW/agents/gone.md" "$FW/agents/edited.md"
  run "$INSTALL" --dry-run
  [ -f "$HOME/.claude/agents/gone.md" ]
  run "$INSTALL"
  [ "$status" -eq 0 ]
  [ ! -e "$HOME/.claude/agents/gone.md" ]
  [[ "$output" == *"removed $HOME/.claude/agents/gone.md"* ]] || false
  [ -f "$HOME/.claude/agents/edited.md" ]
  [[ "$output" == *"agents/edited.md: its source left L1"*"kept"* ]] || false
}

@test "an install from before the manifest still removes a retired agent" {
  printf -- '---\nname: gone\n---\n' > "$FW/agents/gone.md"
  "$INSTALL" >/dev/null
  rm "$HOME/.claude/.framework-owned"   # an older install wrote only the snapshot
  echo "persona agent" > "$HOME/.claude/agents/l2-own.md"
  rm "$FW/agents/gone.md"
  run "$INSTALL"
  [ "$status" -eq 0 ]
  [ ! -e "$HOME/.claude/agents/gone.md" ]
  [ "$(cat "$HOME/.claude/agents/l2-own.md")" = "persona agent" ]
}

@test "a non-symlink bin target is refused (exit 3) until --force" {
  mkdir -p "$HOME/.local/bin"
  echo "user tool" > "$HOME/.local/bin/sib"
  run "$INSTALL"
  [ "$status" -eq 3 ]
  [[ "$output" == *"bin sib"*"not a symlink"* ]] || false
  [ "$(cat "$HOME/.local/bin/sib")" = "user tool" ]
  # The refusal does not stop the other sections.
  [ -s "$HOME/.claude/.framework-checksums" ]

  run "$INSTALL" --force
  [ "$status" -eq 0 ]
  [ "$(readlink "$HOME/.local/bin/sib")" = "$FW/bin/sib" ]
}

@test "a skill dir another layer copied in is kept, and --force links it" {
  n="$(basename "$(ls -d "$FW"/skills/*/ | head -1)")"
  mkdir -p "$HOME/.claude/skills/$n"
  echo persona > "$HOME/.claude/skills/$n/SKILL.md"
  run "$INSTALL"
  [ "$status" -eq 0 ]
  [ ! -L "$HOME/.claude/skills/$n" ]
  [ "$(cat "$HOME/.claude/skills/$n/SKILL.md")" = persona ]
  run "$VERIFY"
  [ "$status" -eq 0 ]
  [[ "$output" == *"other layer: $HOME/.claude/skills/$n"* ]] || false

  run "$INSTALL" --force
  [ "$status" -eq 0 ]
  [ "$(readlink "$HOME/.claude/skills/$n")" = "$FW/skills/$n" ]
}

@test "the cmux report rule reaches Claude rules and a marked Codex AGENTS.md block" {
  mkdir -p "$HOME/.codex"
  printf '# my codex rules\nkeep me\n' > "$HOME/.codex/AGENTS.md"
  "$INSTALL" >/dev/null
  cmp -s "$FW/cmux/session-report.md" "$HOME/.claude/rules/cmux-session-report.md"
  grep -q "keep me" "$HOME/.codex/AGENTS.md"
  grep -q "brief report" "$HOME/.codex/AGENTS.md"
  [ "$(grep -c 'cmux-session-report:start' "$HOME/.codex/AGENTS.md")" -eq 1 ]

  # Re-install replaces the block in place; a source edit flows through.
  printf '\nextra line\n' >> "$FW/cmux/session-report.md"
  run "$VERIFY"
  [ "$status" -ne 0 ]
  "$INSTALL" >/dev/null
  [ "$(grep -c 'cmux-session-report:start' "$HOME/.codex/AGENTS.md")" -eq 1 ]
  grep -q "extra line" "$HOME/.codex/AGENTS.md"
  grep -q "keep me" "$HOME/.codex/AGENTS.md"
  run "$VERIFY"
  [ "$status" -eq 0 ]
}

@test "rules/*.md reach Claude rules and their own Codex block; the launchd morning check and ignore list are installed" {
  mkdir -p "$HOME/.codex"
  printf '# my codex rules\nkeep me\n' > "$HOME/.codex/AGENTS.md"
  "$INSTALL" >/dev/null
  cmp -s "$FW/rules/launchd-named-programs.md" "$HOME/.claude/rules/launchd-named-programs.md"
  [ "$(grep -c 'agent-framework:launchd-named-programs:start' "$HOME/.codex/AGENTS.md")" -eq 1 ]
  [ "$(grep -c 'agent-framework:cmux-session-report:start' "$HOME/.codex/AGENTS.md")" -eq 1 ]
  grep -q "keep me" "$HOME/.codex/AGENTS.md"
  [ "$(readlink "$HOME/.config/cmux/morning-brief.d/launchd-names.sh")" = "$FW/cmux/morning-launchd-names.sh" ]
  [ "$(readlink "$HOME/.config/cmux/morning-brief.d/desk-usage.sh")" = "$FW/cmux/morning-desk-usage.sh" ]
  [ "$(readlink "$HOME/.config/cmux/morning-brief.d/outside-material.sh")" = "$FW/cmux/morning-outside-material.sh" ]
  [ "$(readlink "$HOME/.config/cmux/morning-brief.d/stale-uncommitted.sh")" = "$FW/cmux/morning-stale-uncommitted.sh" ]
  [ "$(readlink "$HOME/.config/cmux/morning-brief.d/task-copies.sh")" = "$FW/cmux/morning-task-copies.sh" ]
  [ "$(readlink "$HOME/.local/bin/stale-uncommitted")" = "$FW/bin/stale-uncommitted" ]
  [ "$(readlink "$HOME/.local/bin/outside-material")" = "$FW/bin/outside-material" ]
  [ -f "$HOME/.local/share/cmux/orch/outside-sources.md" ]
  [ "$(readlink "$HOME/.local/bin/launchd-name-lint")" = "$FW/bin/launchd-name-lint" ]

  # The ignore list is local: seeded once, never overwritten.
  echo 'com.vendor.*' >> "$HOME/.config/launchd-name-lint/ignore"
  "$INSTALL" >/dev/null
  grep -qx 'com.vendor.\*' "$HOME/.config/launchd-name-lint/ignore"
  [ "$(grep -c 'agent-framework:launchd-named-programs:start' "$HOME/.codex/AGENTS.md")" -eq 1 ]

  # A rule edit is drift until the next install carries it.
  printf '\nextra rule line\n' >> "$FW/rules/launchd-named-programs.md"
  run "$VERIFY"
  [ "$status" -ne 0 ]
  "$INSTALL" >/dev/null
  grep -q "extra rule line" "$HOME/.codex/AGENTS.md"
  run "$VERIFY"
  [ "$status" -eq 0 ]
}

@test "a seed that changed after the first install is reported by the next one, and the local copy is kept" {
  run "$INSTALL"
  [ "$status" -eq 0 ]
  [[ "$output" != *"seed-diff:"* ]] || false
  cp "$HOME/.local/share/cmux/orch/orch-local.md" "$BATS_TEST_TMPDIR/before"
  printf '\n## New section\n' >> "$FW/cmux/seeds/orch-local.md"
  run "$INSTALL"
  [ "$status" -eq 0 ]
  [[ "$output" == *'seed-diff: orch-local.md: missing section `## New section`'* ]] || false
  cmp "$HOME/.local/share/cmux/orch/orch-local.md" "$BATS_TEST_TMPDIR/before"
}

@test "unattended panes: install lists the agent-scout and office-art roots in sib's allowlist once" {
  "$INSTALL" >/dev/null
  grep -qx '~/.local/share/cmux/hr/panes/\*' "$HOME/.config/sib/trusted-dirs"
  "$INSTALL" >/dev/null
  [ "$(grep -c 'hr/panes' "$HOME/.config/sib/trusted-dirs")" -eq 1 ]
  [ "$(grep -c 'office-art/jobs' "$HOME/.config/sib/trusted-dirs")" -eq 1 ]
  mkdir -p "$HOME/.local/share/cmux/hr/panes" "$HOME/.local/share/cmux/office-art/jobs"
  SIB_EXTRA_PATH= run "$HOME/.local/bin/sib" trusted "$HOME/.local/share/cmux/hr/panes/2026-11-25-jobs-propose-1"
  [ "$status" -eq 0 ]
  SIB_EXTRA_PATH= run "$HOME/.local/bin/sib" trusted "$HOME/.local/share/cmux/office-art/jobs/office-art-12345"
  [ "$status" -eq 0 ]
}

@test "verify warns about an agent-scout draft left next to an installed agent, without failing" {
  "$INSTALL" >/dev/null
  hr="$HOME/.local/share/cmux/hr/agents"
  mkdir -p "$hr/archive"
  echo draft > "$hr/orch.md"            # installed: warned
  echo draft > "$hr/not-installed.md"   # still a pre-install draft: silent
  run "$VERIFY"
  [ "$status" -eq 0 ]
  [[ "$output" == *"leftover draft: $hr/orch.md"*"$hr/archive/"* ]] || false
  [[ "$output" != *"not-installed"* ]] || false
  [ -f "$hr/orch.md" ]
}

commit_fw() { git -C "$FW" -c user.name=t -c user.email=t@t commit -qam "$1"; }

@test "brief: an uncommitted edit never reaches the installed copy; a commit and install bring it" {
  "$INSTALL" >/dev/null
  echo "# half-saved edit" >> "$FW/cmux/brief"
  run "$INSTALL"
  [ "$status" -eq 0 ]
  [[ "$output" == *"cmux/brief has uncommitted edits"* ]] || false
  git -C "$FW" show HEAD:cmux/brief | cmp -s - "$HOME/.local/bin/brief"
  ! grep -q "half-saved" "$HOME/.local/bin/brief" || false
  run "$VERIFY"
  [ "$status" -eq 0 ]
  [[ "$output" == *"uncommitted edits: cmux/brief"* ]] || false

  commit_fw "edit brief"
  run "$VERIFY"
  [ "$status" -eq 2 ]
  [[ "$output" == *"stale copy (HEAD:cmux/brief changed): $HOME/.local/bin/brief"* ]] || false
  "$INSTALL" >/dev/null
  grep -q "half-saved" "$HOME/.local/bin/brief"
  run "$VERIFY"
  [ "$status" -eq 0 ]
}

@test "brief: the symlink of an older install is replaced by a copy; verify flags the symlink" {
  "$INSTALL" >/dev/null
  ln -sf "$FW/cmux/brief" "$HOME/.local/bin/brief"
  run "$VERIFY"
  [ "$status" -eq 2 ]
  [[ "$output" == *"symlink, expected a copy of HEAD:cmux/brief"* ]] || false
  "$INSTALL" >/dev/null
  [ -f "$HOME/.local/bin/brief" ] && [ ! -L "$HOME/.local/bin/brief" ]
  git -C "$FW" show HEAD:cmux/brief | cmp -s - "$HOME/.local/bin/brief"
}

@test "brief: a file another layer put at ~/.local/bin/brief is refused until --force" {
  mkdir -p "$HOME/.local/bin"
  echo "user brief" > "$HOME/.local/bin/brief"
  run "$INSTALL"
  [ "$status" -eq 3 ]
  [ "$(cat "$HOME/.local/bin/brief")" = "user brief" ]
  run "$INSTALL" --force
  [ "$status" -eq 0 ]
  git -C "$FW" show HEAD:cmux/brief | cmp -s - "$HOME/.local/bin/brief"
}

@test "brief: the installed copy finds its companion files in the source folder" {
  "$INSTALL" >/dev/null
  run "$HOME/.local/bin/brief" lead --help
  [ "$status" -eq 0 ]
  [[ "$output" == *"brief lead"* ]] || false
  run python3 -c 'import runpy, sys; print(runpy.run_path(sys.argv[1], run_name="x")["SRC_DIR"])' "$HOME/.local/bin/brief"
  [ "$output" = "$(cd "$FW/cmux" && pwd -P)" ]
}

@test "install registers brief-warm-compact under its own name and, in tests, loads nothing" {
  run bash "$INSTALL"
  plist="$HOME/Library/LaunchAgents/com.agent-framework.brief-warm-compact.plist"
  [ -f "$plist" ]
  grep -q '<integer>300</integer>' "$plist"
  grep -q "$HOME/.local/libexec/launchd-jobs/brief-warm-compact" "$plist"
  grep -q 'brief warm-compact' "$HOME/.local/libexec/launchd-jobs/brief-warm-compact"
  [[ "$LAUNCHD_JOB_NO_LOAD" == 1 ]] || false
}
