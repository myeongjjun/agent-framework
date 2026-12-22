#!/usr/bin/env bats
# morning-stale-uncommitted.sh: one `brief note` per repository line, once a day, every day until clean.

MORNING="$BATS_TEST_DIRNAME/../cmux/morning-stale-uncommitted.sh"

setup() {
  export HOME="$BATS_TEST_TMPDIR/home"
  mkdir -p "$HOME"
  export STALE_UNCOMMITTED_DATA="$BATS_TEST_TMPDIR/data" NOTES="$BATS_TEST_TMPDIR/notes"
  export STALE_UNCOMMITTED_BIN="$BATS_TEST_TMPDIR/tool" STALE_UNCOMMITTED_BRIEF="$BATS_TEST_TMPDIR/brief"
  printf '#!/bin/sh\n[ "$1" = note ] && echo "$2" >> "$NOTES"\n' > "$STALE_UNCOMMITTED_BRIEF"
  chmod +x "$STALE_UNCOMMITTED_BRIEF"
  tool 'echo "repo A: 2"; echo "repo B: 1"; exit 1'
}

tool() { printf '#!/bin/sh\n%s\n' "$1" > "$STALE_UNCOMMITTED_BIN"; chmod +x "$STALE_UNCOMMITTED_BIN"; }

@test "stale-uncommitted morning: one note per repository, once a day, again the next day" {
  TODAY=2027-01-01 bash "$MORNING"
  TODAY=2027-01-01 bash "$MORNING"
  [ "$(cat "$NOTES")" = "$(printf 'repo A: 2\nrepo B: 1')" ]
  TODAY=2027-01-02 bash "$MORNING"
  [ "$(wc -l < "$NOTES")" -eq 4 ]
}

@test "stale-uncommitted morning: nothing stale sends nothing; a crash fails and is tried again" {
  tool 'exit 0'
  TODAY=2027-01-01 bash "$MORNING"
  [ ! -e "$NOTES" ]
  tool 'exit 1'
  TODAY=2027-01-02 run bash "$MORNING"
  [ "$status" -ne 0 ]
  tool 'echo "repo A: 2"; exit 1'
  TODAY=2027-01-02 bash "$MORNING"
  [ "$(cat "$NOTES")" = "repo A: 2" ]
}
