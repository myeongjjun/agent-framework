#!/usr/bin/env bash
# L1 morning-brief.sh extension (deployed as ~/.config/cmux/morning-brief.d/task-copies.sh).
# Keeps the local text copy behind `brief task`: transcripts expire, the user's words in them should not.
# Only tasks whose sources changed are written again. It sends nothing and changes no other record.
# The day records of the timeline (`brief timeline --days`) are filled here too: every day that is over and has none.
set -uo pipefail
PATH="$HOME/.local/bin:/opt/homebrew/bin:/usr/bin:/bin:${PATH:-}"
"${TASK_COPIES_BRIEF:-brief}" timeline --save || true
exec "${TASK_COPIES_BRIEF:-brief}" task --save
