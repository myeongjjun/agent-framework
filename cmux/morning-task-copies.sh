#!/usr/bin/env bash
# L1 morning-brief.sh extension (deployed as ~/.config/cmux/morning-brief.d/task-copies.sh).
# Keeps the local text copy behind `brief task`: transcripts expire, the user's words in them should not.
# Only tasks whose sources changed are written again. It sends nothing and changes no other record.
set -uo pipefail
PATH="$HOME/.local/bin:/opt/homebrew/bin:/usr/bin:/bin:${PATH:-}"
exec "${TASK_COPIES_BRIEF:-brief}" task --save
