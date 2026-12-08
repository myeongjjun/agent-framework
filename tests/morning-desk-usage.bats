#!/usr/bin/env bats
# morning-desk-usage.sh: records each finished day's `brief desk-usage` once and
# hands the desk one line about yesterday, once per day.

MORNING="$BATS_TEST_DIRNAME/../cmux/morning-desk-usage.sh"

setup() {
  export HOME="$BATS_TEST_TMPDIR/home"
  mkdir -p "$HOME"
  unset XDG_DATA_HOME
  export DESK_USAGE_DATA="$BATS_TEST_TMPDIR/data" DESK_USAGE_DAYS=4
  export FAKE_LOG="$BATS_TEST_TMPDIR/calls" NOTES="$BATS_TEST_TMPDIR/notes"
  export DESK_USAGE_BRIEF="$BATS_TEST_TMPDIR/brief"
  # Fake brief: day N days ago costs 10*N dollars; the morning part grows with N too.
  cat > "$DESK_USAGE_BRIEF" <<'SH'
#!/bin/sh
echo "$*" >> "$FAKE_LOG"
case "$1" in
  note) shift; echo "$*" >> "$NOTES" ;;
  desk-usage) python3 - "$3" <<'PY'
import json, sys, time
d = sys.argv[1]
n = int((time.time() - 5 * 3600 - time.mktime(time.strptime(d, "%Y-%m-%d"))) // 86400)
print(json.dumps({"day": d, "calls": 10 * n, "cost": 10.0 * n, "write": 1000, "max_ctx": 2000,
                  "cold_rewrites": 1, "handovers": 0,
                  "kinds": {"morning": {"cost": 1.0 * n, "calls": 2}, "message": {"cost": 9.0 * n, "calls": 8}}}))
PY
  ;;
esac
SH
  chmod +x "$DESK_USAGE_BRIEF"
}

@test "backfills finished days once and notes yesterday once" {
  run bash "$MORNING"
  [ "$status" -eq 0 ]
  [ "$(wc -l < "$DESK_USAGE_DATA/days.jsonl")" -eq 4 ]
  [ "$(wc -l < "$NOTES")" -eq 1 ]
  grep -q 'median of 3 earlier days \$30.00 (-67%)' "$NOTES"
  grep -q 'last 3 days \$30.00 → \$20.00 → \$10.00' "$NOTES"
  grep -q 'largest part: message (90%)' "$NOTES"
  grep -q '1 cold rewrite(s) and no handover' "$NOTES"

  run bash "$MORNING"
  [ "$status" -eq 0 ]
  [ "$(wc -l < "$DESK_USAGE_DATA/days.jsonl")" -eq 4 ]
  [ "$(wc -l < "$NOTES")" -eq 1 ]
  [ "$(grep -c '^desk-usage' "$FAKE_LOG")" -eq 4 ]
}

@test "a failed note is retried next morning" {
  printf '#!/bin/sh\n[ "$1" = note ] && exit 1\nexit 0\n' > "$DESK_USAGE_BRIEF"
  run bash "$MORNING"
  [ "$status" -eq 0 ]
  [ ! -s "$DESK_USAGE_DATA/noted" ]
}
