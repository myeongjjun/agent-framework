#!/usr/bin/env bash
# L1 morning-brief.sh extension (deployed as ~/.config/cmux/morning-brief.d/launchd-names.sh).
# Runs launchd-name-lint over ~/Library/LaunchAgents. When a LaunchAgent would show
# up in Login Items under a generic name (sh, uv, python3, ...), or a job that needs a
# privacy permission (`# tcc:`) runs outside an app bundle, it hands the list to the desk
# with `brief note` — once per distinct list, so an unchanged list stays quiet.
# It opens no pane and changes no plist.
set -uo pipefail
PATH="$HOME/.local/bin:/opt/homebrew/bin:/usr/bin:/bin:${PATH:-}"
LINT="${LAUNCHD_NAMES_LINT:-launchd-name-lint}"
BRIEF="${LAUNCHD_NAMES_BRIEF:-brief}"
DATA="${LAUNCHD_NAMES_DATA:-${XDG_DATA_HOME:-$HOME/.local/share}/cmux/launchd-names}"
mkdir -p "$DATA"

out="$("$LINT" --json "$@")"
case $? in
  0) : > "$DATA/notified"; exit 0 ;;
  1) ;;
  *) [ -n "$out" ] || exit 0 ;;   # unreadable plists only: report what was found, if anything
esac

list="$(python3 -c '
import json, sys
for f in json.load(sys.stdin)["findings"]:
    where = " (permission dialog, needs an app bundle)" if f.get("kind") == "tcc" else ""
    print("%s → \"%s\"%s" % (f["label"], f["shown_as"], where))
' <<< "$out")"
[ -n "$list" ] || exit 0
[ "$list" = "$(cat "$DATA/notified" 2>/dev/null)" ] && exit 0

if "$BRIEF" note "launchd-name-lint: LaunchAgents shown under a generic name in Login Items or a permission dialog: $(paste -sd ';' - <<< "$list" | sed 's/;/; /g'). Fix per ~/.claude/rules/launchd-named-programs.md (named wrapper; named app bundle for a job that needs a privacy permission), or add the label to ~/.config/launchd-name-lint/ignore if other software owns it." >/dev/null 2>&1; then
  printf '%s\n' "$list" > "$DATA/notified"
fi
exit 0
