#!/bin/bash
# compact-status-card.sh — after a compaction, end the pane's screen with what
# this session works on, where it stands and what it asked the user.
# @hook event: SessionStart
# @hook matcher: compact
# @hook timeout: 5
#
# Why: after a compaction (warm-compact's automatic one or a manual /compact)
# the screen holds only the injected context dump, the referenced-file list and
# unrelated reminders. A user who comes back cannot tell what the pane is doing.
#
# What: `brief card --hook` builds the card from local records only (TODO line,
# decision records, last `brief report`, the transcript's recap) and prints it
# as {"systemMessage": ...}. Claude Code shows that text on screen; the model
# gets no turn and no extra context. Outside cmux (no CMUX_PANEL_ID), in a
# subagent, or with nothing known about the pane: silent.
# Off: COMPACT_STATUS_CARD=off. Never fails the session: errors exit 0.

[[ "${COMPACT_STATUS_CARD:-on}" == "off" ]] && exit 0
[[ -n "${CMUX_PANEL_ID:-}" ]] || exit 0
brief="${BRIEF_BIN:-$HOME/.local/bin/brief}"
[[ -x "$brief" ]] || exit 0
"$brief" card --hook 2>/dev/null || true
exit 0
