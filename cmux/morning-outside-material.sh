#!/usr/bin/env bash
# L1 morning-brief.sh extension (deployed as ~/.config/cmux/morning-brief.d/outside-material.sh).
# Hands the desk one line a day about the outside-material runs: new items, nothing new, or stalled,
# and which run is due today. The desk places the one-shot session; this script opens no pane.
set -uo pipefail
PATH="$HOME/.local/bin:/opt/homebrew/bin:/usr/bin:/bin:${PATH:-}"
TOOL="${OUTSIDE_MATERIAL_BIN:-outside-material}"
BRIEF="${OUTSIDE_MATERIAL_BRIEF:-brief}"
DATA="${OUTSIDE_MATERIAL_DATA:-${XDG_DATA_HOME:-$HOME/.local/share}/cmux/outside-material}"
mkdir -p "$DATA"
day="${TODAY:-$(date +%F)}"
[ "$(cat "$DATA/noted" 2>/dev/null)" = "$day" ] && exit 0
line="$("$TOOL" morning 2>/dev/null)" || exit 0
[ -n "$line" ] || exit 0
if "$BRIEF" note "$line" >/dev/null 2>&1; then
  printf '%s\n' "$day" > "$DATA/noted"
fi
exit 0
