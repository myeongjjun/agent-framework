#!/usr/bin/env bats
# tests/setup_suite.bash refuses a serial bats run over more than 3 test files.

setup() {
  T="$(mktemp -d)"
  cp "$BATS_TEST_DIRNAME/setup_suite.bash" "$T/"
  for i in 1 2 3 4; do printf '@test "t%s" {\n  true\n}\n' "$i" > "$T/f$i.bats"; done
}

teardown() { rm -rf "$T"; }

@test "bats on the whole directory stops at once and names tests/run.sh" {
  run bats "$T/"
  [ "$status" -ne 0 ]
  [[ "$output" == *"serial run of 4 test files refused: use tests/run.sh"* ]] || false
  [[ "$output" != *"ok 1 t1"* ]]
}

@test "bats on 3 named files still runs" {
  run bats "$T/f1.bats" "$T/f2.bats" "$T/f3.bats"
  [ "$status" -eq 0 ]
  [[ "$output" == *"ok 3 t3"* ]]
}
