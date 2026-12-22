#!/usr/bin/env bats
# seed-diff: one line per section or slot where a local desk profile no longer
# has the shape of its seed. Values are the user's: never compared, never written.

setup() {
  DIFF="$BATS_TEST_DIRNAME/../bin/seed-diff"
  REPO="$BATS_TEST_TMPDIR/repo"
  SEEDS="$REPO/seeds"
  LOCAL="$BATS_TEST_TMPDIR/local"
  mkdir -p "$SEEDS" "$LOCAL"
  git -C "$REPO" init -q
}

commit_seeds() {
  git -C "$REPO" add -A
  git -C "$REPO" -c user.name=t -c user.email=t@t commit -qm "$1"
}

check() { run "$DIFF" --seeds "$SEEDS" --local "$LOCAL"; }

@test "same shape with other values, notes and comments: silent, exit 0" {
  printf '# p\n\n## Reply\n- Language (notes): <!-- fill in -->\n\n## Table\n| who | level |\n|---|---|\n| widget | |\n' > "$SEEDS/p.md"
  printf '# mine\n\n## Reply\n- Language (other words): Korean\n- Own slot: kept\n\n## Table\n| who | level |\n|---|---|\n| widget | 3 |\n| gadget | 4 |\n\n## Own section\n' > "$LOCAL/p.md"
  check
  [ "$status" -eq 0 ]
  [ -z "$output" ]
}

@test "a section, slot, row and column the seed gained are one line each, and the local file is untouched" {
  printf '## A\n- one: 1\n- two: 2\n\n## T\n| who | level |\n|---|---|\n| widget | 1 |\n| gadget | 1 |\n\n## Report fields\n- Roots:\n' > "$SEEDS/p.md"
  printf '## A\n- one: 9\n\n## T\n| who |\n|---|\n| widget |\n' > "$LOCAL/p.md"
  cp "$LOCAL/p.md" "$BATS_TEST_TMPDIR/before"
  check
  [ "$status" -eq 1 ]
  [ "${#lines[@]}" -eq 4 ]
  [ "${lines[0]}" = 'p.md: missing slot `two` in `## A`' ]
  [ "${lines[1]}" = 'p.md: missing column `level` in `## T`' ]
  [ "${lines[2]}" = 'p.md: missing row `gadget` in `## T`' ]
  [ "${lines[3]}" = 'p.md: missing section `## Report fields`' ]
  cmp "$LOCAL/p.md" "$BATS_TEST_TMPDIR/before"
}

@test "a slot the seed dropped is named; a slot only the user ever had and a retired row are not" {
  printf '## Vote\n- pass: 2\n- reject: 2\n\n## T\n| who |\n|---|\n| old |\n' > "$SEEDS/p.md"
  commit_seeds one
  cp "$SEEDS/p.md" "$LOCAL/p.md"
  printf '\n## Vote\n- mine: 1\n' >> "$LOCAL/p.md"
  printf '## Vote\n- pass: 2\n\n## T\n| who |\n|---|\n' > "$SEEDS/p.md"
  commit_seeds two
  check
  [ "$status" -eq 1 ]
  [ "$output" = 'p.md: dropped slot `reject` in `## Vote`' ]
}

@test "the fields of one entry share a line, and slots inside comments do not count" {
  printf '## Calls\n<!-- example:\n  - ghost: x\n-->\n- Checker\n  - when: a\n  - text: b\n' > "$SEEDS/p.md"
  printf '## Calls\n- Checker (old one-line form):\n' > "$LOCAL/p.md"
  check
  [ "$status" -eq 1 ]
  [ "$output" = 'p.md: missing field `when`, `text` in `## Calls > Checker`' ]
}

@test "a template heading is compared with every local section in its place" {
  printf '## <area name>\n\n### Scope\n- Covers:\n\n### Lessons\n' > "$SEEDS/p.md"
  printf '## widgets\n\n### Scope\n- Covers: w\n\n### Lessons\n\n## gadgets\n\n### Scope\n' > "$LOCAL/p.md"
  check
  [ "$status" -eq 1 ]
  [ "${#lines[@]}" -eq 2 ]
  [ "${lines[0]}" = 'p.md: missing slot `Covers` in `## gadgets > ### Scope`' ]
  [ "${lines[1]}" = 'p.md: missing section `### Lessons` in `## gadgets`' ]
}

@test "a seed with no local copy is named; a missing seeds folder is exit 2" {
  echo '## A' > "$SEEDS/p.md"
  check
  [ "$status" -eq 1 ]
  [[ "$output" == 'p.md: no local copy'* ]] || false
  run "$DIFF" --seeds "$BATS_TEST_TMPDIR/none" --local "$LOCAL"
  [ "$status" -eq 2 ]
}

@test "every real seed has the shape of itself" {
  run "$DIFF" --local "$BATS_TEST_DIRNAME/../cmux/seeds"
  [ "$status" -eq 0 ]
  [ -z "$output" ]
}
