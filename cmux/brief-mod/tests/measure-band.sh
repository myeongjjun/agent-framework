#!/bin/sh
# Measure the desk band on this machine's open records: how many show their whole question and
# every option at the desk pane's width. The records stay out of the repo: they go into a
# throwaway test file that is removed when the run ends.
#   tests/measure-band.sh [columns] [record ids to print, comma-separated]
# columns: the band's width (the desk pane's transcript column less 5); default 102.
set -eu
here=$(cd "$(dirname "$0")/.." && pwd)
cols=${1:-102}
show=${2:-}
tmp="$here/tests/measure.local.test.ts"
trap 'rm -f "$tmp"' EXIT INT TERM
{
  printf "import { test } from 'claude-code/testing'\nimport { measureBand } from './view'\n"
  printf 'const STATE = '
  "$HOME/.local/bin/brief" decisions --json
  printf "\ntest('measure band', async (\$, on) => { console.log((await measureBand(\$, on, STATE, %s, '%s'.split(','))).join('\\\\n')) })\n" "$cols" "$show"
} > "$tmp"
claude plugin test "$here" 2>&1 | grep -E '^(whole|CUT|── a|│|band shows|\(fail\))|^$' | cat -s
