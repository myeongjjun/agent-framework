#!/bin/bash
# guard-launchd-name.sh — block `launchctl bootstrap|load` of a LaunchAgent that
# System Settings > Login Items would list as "sh", "node", "python3", ...
# (rule rules/launchd-named-programs.md). The check itself is launchd-name-lint;
# this file only hands it the PreToolUse event.
# @hook event: PreToolUse
# @hook matcher: Bash
# @hook timeout: 5
#
# Works for Claude Code and Codex: both send the shell command in tool_input.
# Exit 2 = block (stderr goes back to the agent). Anything that is not a plist
# load, an ignore-listed or named job, or a missing launchd-name-lint passes.
# Off: start the session with LAUNCHD_NAME_GUARD=off, or remove the hook entry.

lint="$(command -v launchd-name-lint 2>/dev/null || true)"
[[ -n "$lint" ]] || lint="${HOME}/.local/bin/launchd-name-lint"
[[ -x "$lint" ]] || { cat >/dev/null; exit 0; }
exec /usr/bin/env python3 -I "$lint" --hook
