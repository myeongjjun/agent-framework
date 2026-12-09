#!/usr/bin/env bats
# tests/run.sh --changed: picks the .bats files that name a changed file.
# Each test builds a small repo with a copy of run.sh and stand-in test files.

setup() {
  R="$(mktemp -d)"
  mkdir -p "$R/tests/helpers" "$R/bin"
  cp "$BATS_TEST_DIRNAME/run.sh" "$R/tests/run.sh"
  printf '@test "a" {\n  "$BATS_TEST_DIRNAME/../bin/alpha"\n}\n' > "$R/tests/a.bats"
  printf '@test "b" {\n  PATH="$BATS_TEST_DIRNAME/helpers/stub:$PATH" ../bin/beta\n}\n' > "$R/tests/b.bats"
  printf '@test "lint" {\n  true\n}\n' > "$R/tests/bats-checks-fail.bats"
  printf '#!/bin/sh\n' > "$R/bin/alpha"; printf '#!/bin/sh\n' > "$R/bin/beta"
  chmod +x "$R/bin/alpha" "$R/bin/beta"
  printf 'stub\n' > "$R/tests/helpers/stub"
  printf 'docs\n' > "$R/README.md"
  git -C "$R" init -q
  git -C "$R" add -A
  git -C "$R" -c user.name=t -c user.email=t@t commit -q -m init
}

teardown() { rm -rf "$R"; }

sel() { (cd "$R" && tests/run.sh --changed "$@" --list); }

@test "an edited script selects only the test file that names its path" {
  echo '# edit' >> "$R/bin/alpha"
  run sel
  [ "$status" -eq 0 ]
  [ "$output" = "tests/a.bats" ]
}

@test "a test of a script that runs the edited one by bare name is selected, docs are not" {
  printf '#!/bin/sh\nexec "$(dirname "$0")/alpha"\n' > "$R/bin/gamma"
  printf '@test "c" {\n  ../bin/gamma\n}\n' > "$R/tests/c.bats"
  printf 'see alpha\n' > "$R/bin/notes.md"
  printf '@test "d" {\n  cat ../bin/notes.md\n}\n' > "$R/tests/d.bats"
  git -C "$R" add -A
  git -C "$R" -c user.name=t -c user.email=t@t commit -q -m gamma
  echo '# edit' >> "$R/bin/alpha"
  run sel
  [ "$output" = "$(printf 'tests/a.bats\ntests/c.bats')" ]
}

@test "an edited helper selects the files that name helpers/<name>" {
  echo more >> "$R/tests/helpers/stub"
  run sel
  [ "$output" = "tests/b.bats" ]
}

@test "an edited .bats file selects itself and the suite lint" {
  echo '# edit' >> "$R/tests/a.bats"
  run sel
  [ "$output" = "$(printf 'tests/a.bats\ntests/bats-checks-fail.bats')" ]
}

@test "an edited run.sh selects the whole suite" {
  echo '# edit' >> "$R/tests/run.sh"
  run sel
  [ "$output" = "$(printf 'tests/a.bats\ntests/b.bats\ntests/bats-checks-fail.bats')" ]
}

@test "an untracked file counts as changed" {
  printf '@test "new" {\n  true\n}\n' > "$R/tests/new.bats"
  run sel
  [[ "$output" == *tests/new.bats* ]]
}

@test "a commit since BASE counts as changed" {
  echo '# edit' >> "$R/bin/beta"
  git -C "$R" -c user.name=t -c user.email=t@t commit -q -am beta
  run sel HEAD~1
  [ "$output" = "tests/b.bats" ]
}

@test "a pytest file that names a changed script is selected too" {
  printf 'P = "bin/beta"\n' > "$R/tests/test_beta.py"
  git -C "$R" add -A
  git -C "$R" -c user.name=t -c user.email=t@t commit -q -m py
  echo '# edit' >> "$R/bin/beta"
  run sel
  [ "$output" = "$(printf 'tests/b.bats\ntests/test_beta.py')" ]
}

@test "a changed file no test names is listed and runs nothing" {
  echo more >> "$R/README.md"
  run sel
  [ "$status" -eq 0 ]
  [[ "$output" == *"no test names: README.md"* ]] || false
  [[ "$output" == *"no test file names the changed files"* ]]
}

@test "without --list it runs only the selected files" {
  echo '# edit' >> "$R/bin/alpha"
  run bash -c "cd '$R' && CI=true tests/run.sh --changed"
  [ "$status" -eq 0 ]
  [[ "$output" == *"1 test file(s)"* ]] || false
  [[ "$output" == *"1 passed, 0 failed, 1/1 run"* ]]
}
