#!/usr/bin/env bats
# acp-init — the files the skill writes from skills/acp-init/templates.md
# pass req-lint as they are, and an upgrade keeps the repo's own section.

setup() {
  ROOT="${BATS_TEST_DIRNAME}/.."
  LINT="${ROOT}/bin/req-lint"
  T="$(mktemp -d)"
}

teardown() {
  rm -rf "$T"
}

# render <dir>: write each template's four-backtick fenced body to its file,
# the way an Init-mode run does.
render() {
  python3 -I - "${ROOT}/skills/acp-init/templates.md" "$1" <<'PY'
import pathlib, re, sys
src, out = pathlib.Path(sys.argv[1]).read_text(), pathlib.Path(sys.argv[2])
target = {
    "AGENTS.md Template": "AGENTS.md",
    "decisions/README.md Template": "agent-context/decisions/README.md",
    "decisions/INDEX.md Template": "agent-context/decisions/INDEX.md",
    "constraints/README.md Template": "agent-context/constraints/README.md",
    "constraints/INDEX.md Template": "agent-context/constraints/INDEX.md",
}
found, heading, body = 0, None, None
for line in src.splitlines(keepends=True):
    if body is not None:
        if line.rstrip("\n") == "````":
            if heading in target:
                f = out / target[heading]
                f.parent.mkdir(parents=True, exist_ok=True)
                f.write_text("".join(body))
                found += 1
            body = None
        else:
            body.append(line)
    elif line.startswith("````markdown"):
        body = []
    elif line.startswith("## "):
        heading = line[3:].strip()
sys.exit(0 if found == len(target) else 3)
PY
}

files() {
  (cd "$1" && printf '%s\n' AGENTS.md agent-context/*/*.md)
}

@test "every template renders" {
  run render "$T"
  [ "$status" -eq 0 ]
  [ "$(files "$T" | wc -l | tr -d ' ')" -eq 5 ]
}

@test "rendered skeleton passes req-lint --md, --lang and --trace with no edit" {
  render "$T"
  cd "$T"
  run python3 -I "$LINT" --md $(files "$T")
  echo "$output"; [ "$status" -eq 0 ]
  run python3 -I "$LINT" --lang $(files "$T")
  echo "$output"; [ "$status" -eq 0 ]
  run python3 -I "$LINT" --trace .
  echo "$output"; [ "$status" -eq 0 ]
}

@test "AGENTS.md template has no Hangul outside the gloss example, tables included" {
  render "$T"
  run python3 -I -c '
import re, sys
t = open(sys.argv[1], encoding="utf-8").read().replace("**정체됨 (stale)**", "")
sys.exit(1 if re.search("[가-힣]", t) else 0)' "$T/AGENTS.md"
  [ "$status" -eq 0 ]
}

@test "AGENTS.md template carries the writing rule and ends at the marker" {
  render "$T"
  grep -q '^### Writing Rule$' "$T/AGENTS.md"
  grep -q 'RFC 2119' "$T/AGENTS.md"
  grep -q 'ASD-STE100' "$T/AGENTS.md"
  grep -q 'req-lint --lang' "$T/AGENTS.md"
  [ "$(grep -c 'ACP:TEMPLATE_END' "$T/AGENTS.md")" -eq 1 ]
  [ "$(tail -n 1 "$T/AGENTS.md")" = "<!-- ACP:TEMPLATE_END -->" ]
}

@test "upgrade keeps the custom section after the marker byte for byte" {
  render "$T/new"
  mkdir -p "$T/old"
  cat > "$T/old/AGENTS.md" <<'EOF'
# AGENTS.md

## ⚠️ Critical Rule

**agent-context/ 파일 직접 수정 금지.**

<!-- ACP:TEMPLATE_END -->

## Project Info

**Name**: demo

## Language

- Keep product terms with a gloss, for example **받기 (accept delivery)**.
EOF
  # Upgrade mode: latest template up to the marker + the old text after it.
  python3 -I - "$T/old/AGENTS.md" "$T/new/AGENTS.md" "$T/up.md" <<'PY'
import sys
m = "<!-- ACP:TEMPLATE_END -->"
old, new = (open(p, encoding="utf-8").read() for p in sys.argv[1:3])
custom = old.split(m, 1)[1]
open(sys.argv[3], "w", encoding="utf-8").write(new.split(m, 1)[0] + m + custom)
PY
  [ "$(sed -n '/ACP:TEMPLATE_END/,$p' "$T/up.md")" = "$(sed -n '/ACP:TEMPLATE_END/,$p' "$T/old/AGENTS.md")" ]
  run grep -q '직접 수정 금지' "$T/up.md"
  [ "$status" -ne 0 ]
  run python3 -I "$LINT" --lang "$T/up.md"
  echo "$output"; [ "$status" -eq 0 ]
}
