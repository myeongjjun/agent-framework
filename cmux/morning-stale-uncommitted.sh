#!/usr/bin/env bash
# L1 morning-brief.sh extension (deployed as ~/.config/cmux/morning-brief.d/stale-uncommitted.sh).
# Hands the desk one `brief note` per repository whose main checkout holds paths uncommitted for more
# than 2 days, with the session that wrote them, so the desk can place a cleanup session from the line.
# It repeats every day until the paths are committed, removed or on the ignore list: a list told only
# once is how finished work stays forgotten. It opens no pane and changes no repository.
set -uo pipefail
PATH="$HOME/.local/bin:/opt/homebrew/bin:/usr/bin:/bin:${PATH:-}"
TOOL="${STALE_UNCOMMITTED_BIN:-stale-uncommitted}"
BRIEF="${STALE_UNCOMMITTED_BRIEF:-brief}"
DATA="${STALE_UNCOMMITTED_DATA:-${XDG_DATA_HOME:-$HOME/.local/share}/cmux/stale-uncommitted}"
mkdir -p "$DATA"
day="${TODAY:-$(date +%F)}"
[ "$(cat "$DATA/noted" 2>/dev/null)" = "$day" ] && exit 0

out="$("$TOOL")"
rc=$?
# 0 = nothing stale, 1 = paths found. A crash also exits 1, but prints no line: the morning log shows it as failed.
if [ "$rc" -gt 1 ] || { [ "$rc" -eq 1 ] && [ -z "$out" ]; }; then
  echo "stale-uncommitted failed (exit $rc)" >&2
  exit 1
fi
while IFS= read -r line; do
  [ -n "$line" ] || continue
  "$BRIEF" note "$line" >/dev/null 2>&1 || exit 1   # no stamp: the next run today sends the list again
done <<< "$out"
printf '%s\n' "$day" > "$DATA/noted"
exit 0
