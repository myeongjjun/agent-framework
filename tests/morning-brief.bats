#!/usr/bin/env bats
# The desk starts through the one control path (docs/agent-control-one-path.md
# §5 step 4): morning-brief.sh calls `sib spawn --agent orch`, never cmux
# new-workspace --command. sib, cmux and brief are stubs; HOME is a temp dir.

setup() {
  REPO_ROOT="$(cd "$BATS_TEST_DIRNAME/.." && pwd)"
  export HOME="$BATS_TEST_TMPDIR/home"
  mkdir -p "$HOME/.config/cmux/brief-mod" "$HOME/.local/bin" "$BATS_TEST_TMPDIR/bin"
  printf 'desk brief\nsecond line\n' >"$HOME/.config/cmux/morning-brief.md"
  export LOG="$BATS_TEST_TMPDIR/calls"
  : >"$LOG"
  # sib stub: records argv one per line; the prompt is the last arg
  cat >"$HOME/.local/bin/sib" <<STUB
#!/bin/bash
{ echo "sib-env ws=\${CMUX_WORKSPACE_ID:-} surface=\${CMUX_SURFACE_ID:-}"; printf 'sib-arg %s\n' "\$@"; } >>"$LOG"
STUB
  printf '#!/bin/bash\necho "brief $*" >>"%s"; echo "[]"\n' "$LOG" >"$HOME/.local/bin/brief"
  # cmux stub: no desk is open; every other call is only logged
  cat >"$BATS_TEST_TMPDIR/bin/cmux" <<STUB
#!/bin/bash
echo "cmux \$*" >>"$LOG"
[ "\$1" = rpc ] && echo '{"workspaces":[]}'
exit 0
STUB
  chmod +x "$HOME/.local/bin/sib" "$HOME/.local/bin/brief" "$BATS_TEST_TMPDIR/bin/cmux"
  # morning-brief.sh sets its own PATH: put the stub dir where that PATH looks first
  sed "s#^PATH=.*#PATH=$BATS_TEST_TMPDIR/bin:/usr/bin:/bin#" "$REPO_ROOT/cmux/morning-brief.sh" >"$BATS_TEST_TMPDIR/mb.sh"
  export MORNING_BRIEF_WAIT=1 MORNING_BRIEF_CWD="$BATS_TEST_TMPDIR/desk"
}

@test "the desk starts through sib spawn --agent orch, not cmux new-workspace" {
  CMUX_WORKSPACE_ID=workspace:9 CMUX_SURFACE_ID=surface:9 run bash "$BATS_TEST_TMPDIR/mb.sh" --force
  [ "$status" -eq 0 ]
  grep -qx "sib-arg spawn" "$LOG"
  grep -qx "sib-arg --agent" "$LOG" && grep -qx "sib-arg orch" "$LOG"
  grep -qx "sib-arg --plugin-dir" "$LOG" && grep -qx "sib-arg $HOME/.config/cmux/brief-mod" "$LOG"
  grep -qx "sib-arg --new-workspace" "$LOG"
  grep -qx "sib-arg --allow-dialog" "$LOG"       # without a desk nobody could be told
  grep -qx "sib-arg ☀ Desk $(date -v-5H +%m-%d 2>/dev/null || date -d '-5 hours' +%m-%d)" "$LOG"
  grep -qx "sib-arg $BATS_TEST_TMPDIR/desk" "$LOG"
  grep -qx "sib-arg --no-report" "$LOG"
  grep -qx "sib-arg desk brief" "$LOG"           # the prompt file goes in as the first message
  grep -qE "^sib-arg desk-[0-9]{2}-[0-9]{2}-[0-9]{6}$" "$LOG"
  grep -qx "sib-env ws= surface=" "$LOG"         # the desk is nobody's child pane
  ! grep -q "cmux new-workspace" "$LOG"
}

@test "BRIEF_DESK_REMOTE in local.env starts the desk with Remote Control under that name" {
  printf 'BRIEF_DESK_REMOTE="my desk"\n' >"$HOME/.config/cmux/local.env"
  run bash "$BATS_TEST_TMPDIR/mb.sh" --force
  [ "$status" -eq 0 ]
  grep -qx "sib-arg --remote-control" "$LOG" && grep -qx "sib-arg my desk" "$LOG"
}

@test "a handover desk gets the same Remote Control name" {
  printf 'BRIEF_DESK_REMOTE=desk\n' >"$HOME/.config/cmux/local.env"
  cp "$REPO_ROOT/cmux/handover-brief.md" "$BATS_TEST_TMPDIR/handover-brief.md"
  run bash "$BATS_TEST_TMPDIR/mb.sh" --handover
  [ "$status" -eq 0 ]
  grep -qx "sib-arg --remote-control" "$LOG" && grep -qx "sib-arg desk" "$LOG"
}

@test "without BRIEF_DESK_REMOTE the desk starts no Remote Control" {
  run bash "$BATS_TEST_TMPDIR/mb.sh" --force
  [ "$status" -eq 0 ]
  ! grep -qx "sib-arg --remote-control" "$LOG"
}

@test "the desk starts once a day: a second run the same day starts nothing" {
  run bash "$BATS_TEST_TMPDIR/mb.sh"
  [ "$status" -eq 0 ]
  [ "$(grep -cx 'sib-arg spawn' "$LOG")" -eq 1 ]
  run bash "$BATS_TEST_TMPDIR/mb.sh"
  [ "$status" -eq 0 ]
  [ "$(grep -cx 'sib-arg spawn' "$LOG")" -eq 1 ]
}

@test "a failed sib spawn is logged and does not stop the persona extensions" {
  printf '#!/bin/bash\necho boom >&2; exit 4\n' >"$HOME/.local/bin/sib"
  mkdir -p "$HOME/.config/cmux/morning-brief.d"
  printf 'echo "ext ran $TODAY" >>"%s"\n' "$LOG" >"$HOME/.config/cmux/morning-brief.d/a.sh"
  run bash "$BATS_TEST_TMPDIR/mb.sh" --force
  [ "$status" -eq 0 ]
  grep -q "ext ran" "$LOG"
  grep -q "sib spawn desk-.* failed (exit 4)" "$HOME/.cache/cmux/morning-brief.log"
}

@test "the desk spawn leaves the caller's process group, so the automation's group kill misses it" {
  # cmux ends an automation by signalling its whole process group
  cat >"$HOME/.local/bin/sib" <<STUB
#!/bin/bash
echo "sib-pgid \$(ps -o pgid= \$\$ | tr -d ' ')" >>"$LOG"
STUB
  run bash "$BATS_TEST_TMPDIR/mb.sh" --force
  [ "$status" -eq 0 ]
  mine=$(ps -o pgid= $$ | tr -d ' ')
  sib=$(sed -n 's/^sib-pgid //p' "$LOG")
  [ -n "$sib" ] && [ "$sib" != "$mine" ]
}

@test "a desk spawn killed by a signal says so in the log" {
  printf '#!/bin/bash\nkill -TERM $PPID\n' >"$HOME/.local/bin/sib"
  run bash "$BATS_TEST_TMPDIR/mb.sh" --force
  [ "$status" -eq 0 ]
  grep -q "sib spawn desk-.* killed by SIGTERM" "$HOME/.cache/cmux/morning-brief.log"
}

@test "the extensions leave the caller's process group, so the automation's 30s limit does not cut the later ones" {
  mkdir -p "$HOME/.config/cmux/morning-brief.d"
  printf 'echo "ext-pgid $(ps -o pgid= $$ | tr -d " ")" >>"%s"\n' "$LOG" >"$HOME/.config/cmux/morning-brief.d/a.sh"
  printf 'echo "ext b ran" >>"%s"\n' "$LOG" >"$HOME/.config/cmux/morning-brief.d/b.sh"
  run bash "$BATS_TEST_TMPDIR/mb.sh" --force
  [ "$status" -eq 0 ]
  mine=$(ps -o pgid= $$ | tr -d ' ')
  ext=$(sed -n 's/^ext-pgid //p' "$LOG")
  [ -n "$ext" ] && [ "$ext" != "$mine" ]
  grep -q "ext b ran" "$LOG"
  grep -q "\[morning-brief\] a.sh ok" "$HOME/.cache/cmux/morning-brief.log"
}

@test "an extension that fails or runs past its limit is logged and the next one still runs" {
  mkdir -p "$HOME/.config/cmux/morning-brief.d"
  printf 'exit 3\n' >"$HOME/.config/cmux/morning-brief.d/a.sh"
  printf 'sleep 30\n' >"$HOME/.config/cmux/morning-brief.d/b.sh"
  printf 'echo "ext c ran" >>"%s"\n' "$LOG" >"$HOME/.config/cmux/morning-brief.d/c.sh"
  MORNING_BRIEF_EXT_TIMEOUT=1 run bash "$BATS_TEST_TMPDIR/mb.sh" --force
  [ "$status" -eq 0 ]
  grep -q "a.sh failed (exit 3" "$HOME/.cache/cmux/morning-brief.log"
  grep -q "b.sh timed out after 1s" "$HOME/.cache/cmux/morning-brief.log"
  grep -q "ext c ran" "$LOG"
}

@test "--handover: closes the old desk, spawns with the handover prompt found next to the real script, keeps the day stamp" {
  cp "$REPO_ROOT/cmux/handover-brief.md" "$BATS_TEST_TMPDIR/handover-brief.md"
  ln -s "$BATS_TEST_TMPDIR/mb.sh" "$HOME/.config/cmux/linked-mb.sh"   # deployed copies are symlinks
  mkdir -p "$HOME/.cache/cmux" "$HOME/.config/cmux/morning-brief.d"
  echo "1999-01-01" >"$HOME/.cache/cmux/morning-brief.date"
  printf 'echo "ext ran" >>"%s"\n' "$LOG" >"$HOME/.config/cmux/morning-brief.d/a.sh"
  MORNING_BRIEF_HANDOVER=idle run bash "$HOME/.config/cmux/linked-mb.sh" --handover
  [ "$status" -eq 0 ]
  grep -q "1999-01-01" "$HOME/.cache/cmux/morning-brief.date"   # not a new day: the stamp stays
  grep -q "^sib-arg \[desk-handover\]" "$LOG"
  grep -qx "sib-arg --agent" "$LOG" && grep -qx "sib-arg orch" "$LOG"
  grep -q "cmux rpc workspace.list" "$LOG"                        # the old desk is looked up to close it
  ! grep -q "ext ran" "$LOG" || false                             # persona morning extensions run once a day
  grep -q "handover: idle" "$HOME/.cache/cmux/morning-brief.log"
}
