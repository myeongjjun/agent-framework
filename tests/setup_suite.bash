# Loaded by bats before any test of a run in this directory (bats >= 1.5).
# It stops a run that holds more than a few test files: the whole suite run
# serially (`bats tests/`) takes minutes, tests/run.sh takes about two.
# tests/run.sh hands bats one file per process, so it never trips this.
setup_suite() {
  # install.sh registers a launchd job; a test HOME must never load one into the real launchd.
  export LAUNCHD_JOB_NO_LOAD=1
  local list="${BATS_RUN_TMPDIR:-}/test_list_file.txt" n
  [[ -f "${list}" ]] || return 0
  n="$(cut -f1 "${list}" | sort -u | wc -l | tr -d ' ')"
  if ((n > 3)); then
    echo "serial run of ${n} test files refused: use tests/run.sh (parallel), or bats on at most 3 files" >&3
    return 1
  fi
}
