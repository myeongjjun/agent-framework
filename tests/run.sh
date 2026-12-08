#!/usr/bin/env bash
# Run the bats suite in parallel: every test of tests/*.bats (or the files
# given), split by name into small shards that up to $JOBS bats processes run
# at once. The suite is bound by process starts, not CPU, so one serial
# `bats tests/` waits on each start in turn.
#
#   tests/run.sh [file.bats ...]     JOBS=N (default: CPU count), SHARD=N tests per shard (default 3)
#
# Exits 1 when a test fails or when the shards did not run every @test once.
set -euo pipefail
cd "$(dirname "$0")/.."

jobs="${JOBS:-$(getconf _NPROCESSORS_ONLN 2>/dev/null || echo 4)}"
shard="${SHARD:-3}"
files=("$@")
((${#files[@]})) || files=(tests/*.bats)
work="$(mktemp -d)"
trap 'rm -rf "${work}"' EXIT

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

start=$SECONDS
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
echo "${pass} passed, ${fail} failed, $((pass + fail))/${expected} run, $((SECONDS - start))s with ${jobs} jobs"
if ((fail || pass + fail != expected)); then
  ((pass + fail == expected)) || grep -h -B1 -A3 -E '^(ERROR|#)' "${work}"/*.tap | awk 'NR <= 40'
  exit 1
fi
