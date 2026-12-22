#!/usr/bin/env bash
# Run the test suite: every test of tests/*.bats and tests/test_*.py (or the
# files given). The bats tests are split by name into small shards that up to
# $JOBS bats processes run at once: the suite is bound by process starts, not
# CPU, so one serial `bats tests/` waits on each start in turn. The pytest
# files run meanwhile in one `uv run --with pytest` process.
#
#   tests/run.sh [file.bats|test_x.py ...]   JOBS=N (default: CPU count, at most 6), SHARD=N tests per shard (default 3)
#   tests/run.sh --changed [BASE]    only the test files that name what changed since BASE
#   tests/run.sh --changed --list    print that selection and stop
#
# pytest is skipped, with a line that says so, when uv is missing or under CI
# (CI=true): the CI workflow runs bats only.
#
# --changed takes the files git reports changed against BASE (default: the
# merge-base with origin/main, else HEAD), untracked files included, and
# picks every .bats and test_*.py file that names one of them by its repo
# path or names a code file that runs it by its bare name (one step: a
# caller's callers are not followed), plus a changed test file itself. A change to tests/run.sh selects the
# whole suite. A changed file no test names is listed and selects nothing:
# run the full suite before a push, as CI does.
#
# On macOS the run holds off idle sleep, and it is held while the Mac is in
# DarkWake (up for background work with the fan off: a full run there ends in a
# Thermal Emergency Sleep). A held run starts no new shard, says so in one line
# on stderr and goes on by itself at the next full wake. Shards that already
# run, and pytest once started, finish. A caller that stops a held run gets a
# line that says no test failed.
#
# Exits 1 when a test fails or when the shards did not run every @test once.
set -euo pipefail
cd "$(dirname "$0")/.."

# At most 6 by default. Endpoint security software spends CPU time, and so heat,
# on process starts; of the values measured, 6 was the highest that lowered its
# load. More jobs save a little wall time.
jobs="${JOBS:-}"
if [[ -z "${jobs}" ]]; then
  jobs="$(getconf _NPROCESSORS_ONLN 2>/dev/null || echo 4)"
  ((jobs <= 6)) || jobs=6
fi
shard="${SHARD:-3}"
if [[ "${1:-}" == --changed ]]; then
  shift
  list=0 base=""
  for a in "$@"; do
    if [[ "$a" == --list ]]; then list=1; else base="$a"; fi
  done
  [[ -n "${base}" ]] || base="$(git merge-base HEAD origin/main 2>/dev/null || echo HEAD)"
  changed="$({ git diff --name-only "${base}" --; git ls-files --others --exclude-standard; } | sort -u)"
  sel="$(CHANGED="${changed}" python3 -I - <<'PY'
import glob, os, re, subprocess, sys
tests = sorted(glob.glob('tests/*.bats') + glob.glob('tests/test_*.py'))
read = lambda f: open(f, encoding='utf-8', errors='replace').read()
text = {f: read(f) for f in tests}
# Code that may run another file by its bare name (cmux/brief runs brief-lead);
# docs only mention names, so they are left out.
code = {}
for f in subprocess.run(['git', 'ls-files', 'bin', 'cmux', 'hooks', 'skills', 'scripts', 'agents', 'configs'],
                        capture_output=True, text=True).stdout.split():
    if os.path.isfile(f) and os.path.getsize(f) < 2_000_000 and not f.endswith(('.md', '.svg', '.png', '.lock', '.html', '.json')):
        code[f] = read(f)
def users(p):
    """p and the code files that name it by its bare name (one step, not further)."""
    word = re.compile(r'(?<![\w.-])' + re.escape(os.path.basename(p)) + r'(?![\w-])')
    return {p} | {f for f, t in code.items() if f != p and word.search(t)}
pick, unnamed = set(), []
for p in filter(None, os.environ['CHANGED'].split('\n')):
    if p == 'tests/run.sh':
        pick.update(tests); continue
    hit = {f for f in tests if f == p}
    if not hit:
        # A helper is named from inside tests/ as helpers/<name>.
        names = {p[len('tests/'):]} if p.startswith('tests/') else users(p)
        hit = {f for f in tests if any(n in text[f] for n in names)}
    if p.endswith('.bats'):
        hit.add('tests/bats-checks-fail.bats')  # it lints every .bats file
    pick |= hit
    if not hit:
        unnamed.append(p)
if unnamed:
    print('no test names: ' + ' '.join(unnamed), file=sys.stderr)
print('\n'.join(sorted(f for f in pick if os.path.exists(f))))
PY
)"
  if [[ -z "${sel}" ]]; then
    echo "no test file names the changed files (base ${base})"
    exit 0
  fi
  if ((list)); then
    printf '%s\n' "${sel}"
    exit 0
  fi
  echo "changed since ${base}: $(wc -l <<<"${sel}" | tr -d ' ') test file(s)"
  # shellcheck disable=SC2046  # test paths hold no spaces
  set -- $(printf '%s\n' "${sel}")
fi
files=() pyfiles=()
for f in "$@"; do
  if [[ "${f}" == *.py ]]; then pyfiles+=("${f}"); else files+=("${f}"); fi
done
(($#)) || { files=(tests/*.bats); pyfiles=(tests/test_*.py); }
work="$(mktemp -d)"
watcher=
# shellcheck disable=SC2329  # run by the trap
cleanup() {
  [[ ! -e "${work}/held" ]] || echo "tests/run.sh: stopped while held for DarkWake; no test failed, run it again when the Mac is awake" >&2
  [[ -z "${watcher}" ]] || kill "${watcher}" 2>/dev/null || true
  rm -rf "${work}"
}
trap cleanup EXIT

# True only when pmset says so: elsewhere (Linux, CI) a run is never held.
dark() {
  local s
  s="$(pmset -g systemstate 2>/dev/null)" || return 1
  [[ "${s}" == *"Capabilities are:"* && "${s}" != *Graphics* ]]
}
# Return at once in a full wake; in DarkWake wait for the next one. Shards wait
# while ${work}/held exists, so they need no pmset call of their own.
nap() { sleep "${HOLD_POLL:-3}" > /dev/null 2>&1; }
wait_awake() {
  dark || return 0
  local t=${SECONDS}
  : > "${work}/held"
  echo "tests/run.sh: held, not hung: the Mac is in DarkWake (fan off, risk of overheating); goes on at the next full wake" >&2
  while dark && kill -0 $$ 2>/dev/null; do nap; done
  kill -0 $$ 2>/dev/null || return 0  # the run was killed: watch_wake cleans up
  echo "$((SECONDS - t))" >> "${work}/held-seconds"
  rm -f "${work}/held"
  echo "tests/run.sh: awake again after $((SECONDS - t))s, goes on" >&2
}
# Beside the run: no idle sleep while it works, no power assertion while it is held.
watch_wake() {
  local caf=
  trap '[[ -z "${caf}" ]] || kill "${caf}" 2>/dev/null; exit 0' TERM
  while kill -0 $$ 2>/dev/null; do
    if [[ -n "${caf}" ]] && dark; then kill "${caf}" 2>/dev/null || true; caf=; fi
    wait_awake
    if [[ -z "${caf}" ]] && command -v caffeinate > /dev/null; then
      caffeinate -i -w $$ > /dev/null 2>&1 & caf=$!
    fi
    nap
  done
  rm -rf "${work}"  # the run was killed: waiting shards then stop
}

start=$SECONDS
if command -v pmset > /dev/null; then
  wait_awake
  watch_wake 3>&- &
  watcher=$!
fi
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
  while [[ -e "${1%/*}/held" ]]; do sleep 1; done
  [[ -e "$1" ]] || exit 255  # the run was stopped: xargs starts no more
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
held=""
[[ ! -s "${work}/held-seconds" ]] || held=", $(awk '{ n += $1 } END { print n }' "${work}/held-seconds")s of it held for DarkWake"
echo "${pass} passed, ${fail} failed, $((pass + fail))/${expected} run, $((SECONDS - start))s with ${jobs} jobs${held}"
if ((fail || pass + fail != expected)); then
  ((pass + fail == expected)) || grep -h -B1 -A3 -E '^(ERROR|#)' "${work}"/*.tap | awk 'NR <= 40'
  exit 1
fi
exit "$((pyrc ? 1 : 0))"
