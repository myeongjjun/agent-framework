#!/usr/bin/env bash
# Run the test suite: every test of tests/*.bats and tests/test_*.py (or the
# files given). The bats tests are split by name into small shards that up to
# $JOBS bats processes run at once: the suite is bound by process starts, not
# CPU, so one serial `bats tests/` waits on each start in turn. The pytest
# files run meanwhile in one `uv run --with pytest` process.
#
#   tests/run.sh [file.bats|test_x.py ...]   JOBS=N (default: CPU count), SHARD=N tests per shard (default 3)
#
# pytest is skipped, with a line that says so, when uv is missing or under CI
# (CI=true): the CI workflow runs bats only.
#
# Exits 1 when a test fails or when the shards did not run every @test once.
set -euo pipefail
cd "$(dirname "$0")/.."

jobs="${JOBS:-$(getconf _NPROCESSORS_ONLN 2>/dev/null || echo 4)}"
shard="${SHARD:-3}"
files=() pyfiles=()
for f in "$@"; do
  if [[ "${f}" == *.py ]]; then pyfiles+=("${f}"); else files+=("${f}"); fi
done
(($#)) || { files=(tests/*.bats); pyfiles=(tests/test_*.py); }
work="$(mktemp -d)"
trap 'rm -rf "${work}"' EXIT

start=$SECONDS
py=skip pypid=
if ((${#pyfiles[@]})); then
  if [[ -n "${CI:-}" ]]; then
    py="pytest: skipped under CI"
  elif ! command -v uv > /dev/null; then
    py="pytest: skipped, uv not found"
  else
    py=run
    uv run --quiet --with pytest pytest -q -p no:cacheprovider "${pyfiles[@]}" > "${work}/pytest.out" 2>&1 &
    pypid=$!
  fi
fi

# pytest's result: its output when it failed, its summary line, and the exit code.
pytest_done() {
  [[ -n "${pypid}" ]] || { [[ "${py}" == skip ]] || echo "${py}"; return 0; }
  local rc=0
  wait "${pypid}" || rc=$?
  ((rc == 0)) || cat "${work}/pytest.out"
  echo "pytest: $(awk 'NF { last = $0 } END { print last }' "${work}/pytest.out")"
  return "${rc}"
}

if ((${#files[@]} == 0)); then
  pytest_done
  exit
fi

# One <n>.args file per shard: the .bats path, then an anchored regex of its
# test names for `bats --filter`. Largest files first: they hold the slow tests.
python3 -I - "${work}" "${shard}" "${files[@]}" <<'PY'
import os, re, sys
work, size, files = sys.argv[1], int(sys.argv[2]), sys.argv[3:]
ere = lambda s: re.sub(r'([.\[\]()*+?{}|^$\\])', r'\\\1', s)
n = total = 0
for f in sorted(files, key=os.path.getsize, reverse=True):
    # Raw names: bats --filter matches the source text, \" included.
    names = [m.group(1) for m in
             re.finditer(r'^@test "((?:[^"\\]|\\.)*)" \{\s*$', open(f, encoding='utf-8').read(), re.M)]
    total += len(names)
    for i in range(0, len(names), size):
        with open(f'{work}/{n:04d}.args', 'w', encoding='utf-8') as o:
            o.write(f + '\n^(' + '|'.join(map(ere, names[i:i + size])) + ')$\n')
        n += 1
open(f'{work}/expected', 'w').write(str(total))
PY

# shellcheck disable=SC2016  # expanded by the inner bash
printf '%s\0' "${work}"/*.args | xargs -0 -n 1 -P "${jobs}" bash -c '
  { IFS= read -r file; IFS= read -r re; } < "$1"
  bats --timing --filter "${re}" "${file}" > "${1%.args}.tap" 2>&1 || true' _

# Byte locale for the summary: bats prints paths cut from test names, a cut
# can split a multibyte character, and awk/sed/grep in a UTF-8 locale then
# stop on the invalid byte (macOS awk: "towc: multibyte conversion failure").
export LC_ALL=C
cat "${work}"/*.tap > "${work}/all"
pass=$(grep -c '^ok ' "${work}/all" || true)
fail=$(grep -c '^not ok ' "${work}/all" || true)
expected=$(<"${work}/expected")
# A failing test's block: its 'not ok' line and the indented lines after it.
awk '/^not ok /{p=1; print; next} /^(ok |1\.\.)/{p=0} p' "${work}/all"
echo "slowest:"
# awk, not head: head stops reading early, sort then dies of SIGPIPE, and pipefail ends the run (141).
sed -nE 's/^(not )?ok [0-9]+ (.*) in ([0-9]+)ms$/\3 \2/p' "${work}/all" | sort -rn | awk 'NR <= 8 { print "  " $0 }'
pyrc=0
pytest_done || pyrc=$?
echo "${pass} passed, ${fail} failed, $((pass + fail))/${expected} run, $((SECONDS - start))s with ${jobs} jobs"
if ((fail || pass + fail != expected)); then
  ((pass + fail == expected)) || grep -h -B1 -A3 -E '^(ERROR|#)' "${work}"/*.tap | awk 'NR <= 40'
  exit 1
fi
exit "$((pyrc ? 1 : 0))"
