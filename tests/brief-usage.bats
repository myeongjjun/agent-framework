#!/usr/bin/env bats
# brief render fills the Sessions card with this machine's own usage (USAGE), from local files only.

BRIEF="$BATS_TEST_DIRNAME/../cmux/brief"

setup() {
  export HOME="$BATS_TEST_TMPDIR/home" CMUX_PANEL_ID=
  mkdir -p "$HOME/bin" "$HOME/.cache/cmux" "$HOME/.claude/projects/-x"
  export BRIEF_CMUX="$HOME/bin/cmux" BRIEF_DESK_PANEL=DESK BRIEF_SIB_STATE="$HOME/none"
  printf '#!/bin/sh\necho "{\\"items\\":[]}"\n' > "$BRIEF_CMUX"; chmod +x "$BRIEF_CMUX"
  LIMITS="$HOME/.cache/cmux/claude-limits.json" PANEL="$HOME/.config/cmux/sidebars/sessions.js"
}

limits() {  # $1 five_hour used %: 2 of 5 hours gone; seven_day: 1 of 7 days gone
  python3 -c 'import json,sys,time; n=int(time.time()); print(json.dumps({"at": n, "rate_limits": {"five_hour": {"used_percentage": float(sys.argv[1]), "resets_at": n+3*3600}, "seven_day": {"used_percentage": 8, "resets_at": n+6*86400}}}))' "$1" > "$LIMITS"
}
msg() { printf '{"type":"assistant","timestamp":"%s","message":{"id":"%s","usage":{"input_tokens":%s}}}\n' "$(date -u +%Y-%m-%dT%H:%M:%SZ)" "$1" "$2" >> "$HOME/.claude/projects/-x/s.jsonl"; }
mtime() { python3 -c 'import os,sys; print(int(os.path.getmtime(sys.argv[1])))' "$1"; }  # stat's flags differ on BSD and GNU
usage() { grep '^const USAGE = ' "$PANEL" | sed -E 's/^const USAGE = (.*);$/\1/' | python3 -c "import json,sys; d=json.load(sys.stdin); print($1)"; }

@test "render writes fresh limits and today's tokens into the panel" {
  limits 20; msg m1 100
  run python3 "$BRIEF" render; [ "$status" -eq 0 ]
  [ "$(usage '[(m["label"], m["used"], m["pace"], m["sev"]) for m in d["meters"]]')" = "[('Claude 5h', 20, 40, 'none'), ('Claude 7d', 8, 14, 'none')]" ]
  [ "$(usage 'd["today"]["claude"], d["notes"]')" = "100 []" ]
  # the next render counts only the new line, and the same message once
  msg m1 100; msg m2 50
  run python3 "$BRIEF" render; [ "$status" -eq 0 ]
  [ "$(usage 'd["today"]["claude"]')" = "150" ]
}

@test "a limit that runs out before its reset is marked orange" {
  limits 80
  run python3 "$BRIEF" render; [ "$status" -eq 0 ]
  [ "$(usage 'd["meters"][0]["sev"], d["meters"][0]["eta"][-2:]')" = "orange 소진" ]
}

@test "without limits the panel says so instead of staying blank" {
  run python3 "$BRIEF" render; [ "$status" -eq 0 ]
  [[ "$(usage 'd["notes"][0]')" == "Claude 한도 값 없음"* ]] || false
}

@test "the five-minute tick redraws a panel older than the limits" {
  limits 20; python3 "$BRIEF" render
  python3 -c 'import os,sys,time; t=time.time()-600; os.utime(sys.argv[1],(t,t))' "$PANEL"
  limits 33
  run python3 "$BRIEF" warm-compact; [ "$status" -eq 0 ]
  [ "$(usage 'd["meters"][0]["used"]')" = "33" ]
}

codex_fixture() {  # rollout says $1 % of the 7-day window; the fake app-server says $2 %
  reset=$(( $(date +%s) + 3*86400 )); C="$HOME/.codex/sessions/$(date +%Y/%m/%d)"; mkdir -p "$C"
  touch "$HOME/.codex/auth.json"
  printf '{"timestamp":"%s","type":"event_msg","payload":{"type":"token_count","info":{"total_token_usage":{"total_tokens":10}},"rate_limits":{"plan_type":"prolite","primary":{"used_percent":%s,"window_minutes":10080,"resets_at":%s}}}}\n' \
    "$(date -u +%Y-%m-%dT%H:%M:%SZ)" "$1" "$reset" > "$C/rollout-x.jsonl"
  export BRIEF_CODEX="$HOME/bin/codex"
  cat > "$BRIEF_CODEX" <<SH
#!/bin/sh
[ "\$CODEX_HOME" = "$HOME/.codex" ] || exit 1
while read -r l; do case "\$l" in *rateLimits/read*) echo '{"id":2,"result":{"rateLimits":{"planType":"prolite","primary":{"usedPercent":$2,"windowDurationMins":10080,"resetsAt":$reset},"secondary":null}}}';; esac; done
SH
  chmod +x "$BRIEF_CODEX"
}

@test "Codex 7d follows the app-server value, which counts use that leaves no rollout" {
  codex_fixture 33 47
  run python3 "$BRIEF" codex-limits; [ "$status" -eq 0 ]
  [ "$(python3 -c 'import json,sys; print(json.load(open(sys.argv[1]))["codex"]["limits"]["primary"]["used"])' "$HOME/.cache/cmux/codex-server-limits.json")" = "47" ]
  [ "$(usage '[(m["label"], m["used"]) for m in d["meters"] if m["label"].startswith("Codex")]')" = "[('Codex 7d', 47)]" ]
}

@test "a later rollout reading above the cached server value wins in the same window" {
  codex_fixture 60 47
  python3 "$BRIEF" codex-limits
  run python3 "$BRIEF" render; [ "$status" -eq 0 ]
  [ "$(usage '[(m["label"], m["used"]) for m in d["meters"] if m["label"].startswith("Codex")]')" = "[('Codex 7d', 60)]" ]
}

@test "without a Codex login the panel asks no server and keeps the rollout value" {
  codex_fixture 33 47; rm "$HOME/.codex/auth.json"
  run python3 "$BRIEF" render; [ "$status" -eq 0 ]
  [ ! -e "$HOME/.cache/cmux/codex-server-limits.json.tried" ]
  [ "$(usage '[(m["label"], m["used"]) for m in d["meters"] if m["label"].startswith("Codex")]')" = "[('Codex 7d', 33)]" ]
}

@test "render starts the server read in the background at most once per five minutes" {
  codex_fixture 33 47
  run python3 "$BRIEF" render; [ "$status" -eq 0 ]
  for _ in $(seq 50); do [ -e "$HOME/.cache/cmux/codex-server-limits.json" ] && break; sleep 0.1; done
  [ -e "$HOME/.cache/cmux/codex-server-limits.json.tried" ]
  for _ in $(seq 50); do [ "$(usage '[m["used"] for m in d["meters"] if m["label"].startswith("Codex")]')" = "[47]" ] && break; sleep 0.1; done
  [ "$(usage '[m["used"] for m in d["meters"] if m["label"].startswith("Codex")]')" = "[47]" ]   # the background read redrew the panel
  touch -t 202001010000 "$HOME/.cache/cmux/codex-server-limits.json"; t=$(mtime "$HOME/.cache/cmux/codex-server-limits.json")
  run python3 "$BRIEF" render; [ "$status" -eq 0 ]; sleep 0.5
  [ "$(mtime "$HOME/.cache/cmux/codex-server-limits.json")" = "$t" ]   # no second read within five minutes
}
