#!/usr/bin/env bats
# tests/run.sh: the default JOBS and the hold while the Mac is in DarkWake.
# Each test runs a copy of run.sh on one stand-in test file, with pmset and
# caffeinate replaced; $R/dark exists while the stand-in Mac is in DarkWake.

setup() {
  R="$(mktemp -d)"
  mkdir -p "$R/tests" "$R/bin"
  cp "$BATS_TEST_DIRNAME/run.sh" "$R/tests/run.sh"
  printf '@test "a" {\n  touch "%s/ran"\n}\n' "$R" > "$R/tests/a.bats"
  cat > "$R/bin/pmset" <<SH
#!/bin/sh
[ -e "$R/dark" ] && { echo "Current System Capabilities are: CPU Network "; exit; }
echo "Current System Capabilities are: CPU Graphics Audio Network "
SH
  printf '#!/bin/sh\necho "$@" >> "%s/caffeinate.log"\n' "$R" > "$R/bin/caffeinate"
  chmod +x "$R/bin/pmset" "$R/bin/caffeinate"
  export PATH="$R/bin:$PATH" HOLD_POLL=0.1 CI=true
  unset JOBS
}

teardown() { rm -rf "$R"; }

# Wait up to 20s for a line in the run's output.
seen() { local i; for i in $(seq 200); do grep -q "$1" "$R/out" && return 0; sleep 0.1; done; cat "$R/out"; return 1; }

@test "an awake run is not held and holds off idle sleep" {
  # The stand-in test ends only once caffeinate started: a real run is long enough.
  printf '@test "a" {\n  for i in $(seq 100); do [ -s "%s/caffeinate.log" ] && return 0; sleep 0.1; done\n  false\n}\n' "$R" > "$R/tests/a.bats"
  run "$R/tests/run.sh" tests/a.bats
  [ "$status" -eq 0 ]
  [[ "$output" == *"1 passed, 0 failed, 1/1 run"* ]] || false
  [[ "$output" != *held* ]] || false
  grep -q -- '-i -w' "$R/caffeinate.log"
}

@test "a run started in DarkWake says why it waits, runs nothing, and goes on when awake" {
  touch "$R/dark"
  "$R/tests/run.sh" tests/a.bats > "$R/out" 2>&1 3>&- &
  seen 'held, not hung: the Mac is in DarkWake'
  sleep 0.5
  [ ! -e "$R/ran" ]
  [ ! -e "$R/caffeinate.log" ]
  rm "$R/dark"
  wait $!
  [ -e "$R/ran" ]
  [ "$(grep -c 'held, not hung' "$R/out")" -eq 1 ]
  grep -q '1 passed, 0 failed, 1/1 run.*held for DarkWake' "$R/out"
}

@test "a run carried into DarkWake starts no new shard until the next full wake" {
  printf '@test "first" {\n  touch "%s/dark"\n  sleep 1\n}\n@test "second" {\n  touch "%s/ran"\n}\n' "$R" "$R" > "$R/tests/a.bats"
  JOBS=1 SHARD=1 "$R/tests/run.sh" tests/a.bats > "$R/out" 2>&1 3>&- &
  seen 'held, not hung'
  sleep 2
  [ ! -e "$R/ran" ]
  rm "$R/dark"
  wait $!
  grep -q '2 passed, 0 failed, 2/2 run' "$R/out"
}

@test "a held run that its caller stops says that no test failed" {
  touch "$R/dark"
  "$R/tests/run.sh" tests/a.bats > "$R/out" 2>&1 3>&- &
  local pid=$!
  seen 'held, not hung'
  kill "$pid"
  wait "$pid" || [ $? -eq 143 ]
  grep -q 'stopped while held for DarkWake; no test failed' "$R/out"
  [ ! -e "$R/ran" ]
}

@test "the default is the CPU count, at most 6, and JOBS wins" {
  printf '#!/bin/sh\necho "$CPUS"\n' > "$R/bin/getconf"
  chmod +x "$R/bin/getconf"
  CPUS=18 run "$R/tests/run.sh" tests/a.bats
  [[ "$output" == *"with 6 jobs"* ]] || false
  CPUS=2 run "$R/tests/run.sh" tests/a.bats
  [[ "$output" == *"with 2 jobs"* ]] || false
  CPUS=18 JOBS=12 run "$R/tests/run.sh" tests/a.bats
  [[ "$output" == *"with 12 jobs"* ]]
}

@test "without pmset (Linux, CI) a run is not held" {
  printf '#!/bin/sh\nexit 1\n' > "$R/bin/pmset"
  run "$R/tests/run.sh" tests/a.bats
  [ "$status" -eq 0 ]
  [[ "$output" != *held* ]]
}
