#!/usr/bin/env bats
# Regression tests for `sib spawn` placement flags:
#   --workdir / --cwd, --workspace, --new-workspace, and their interaction
#   with --worktree and the persisted state file.
#
# cmux is stubbed (tests/helpers/cmux-stub) and injected via SIB_EXTRA_PATH so
# no live cmux is touched. State + worktrees go to a throwaway XDG_DATA_HOME.

setup() {
  REPO_ROOT="$(cd "$BATS_TEST_DIRNAME/.." && pwd)"
  SIB="$REPO_ROOT/bin/sib"

  # Sandbox cmux + git behind a stub dir on the front of PATH.
  STUBDIR="$BATS_TEST_TMPDIR/stub"
  mkdir -p "$STUBDIR"
  cp "$BATS_TEST_DIRNAME/helpers/cmux-stub" "$STUBDIR/cmux"
  chmod +x "$STUBDIR/cmux"
  cp "$BATS_TEST_DIRNAME/helpers/sleep-stub" "$STUBDIR/sleep"
  # The process table sib reads to find the desk: empty unless a test sets it,
  # so no test sees a real desk running on the machine.
  cp "$BATS_TEST_DIRNAME/helpers/ps-stub" "$STUBDIR/ps"
  export SIB_EXTRA_PATH="$STUBDIR"

  export CMUX_STUB_LOG="$BATS_TEST_TMPDIR/cmux.log"
  : > "$CMUX_STUB_LOG"

  # Isolated state home + a fake cmux pane context.
  export XDG_DATA_HOME="$BATS_TEST_TMPDIR/xdg"
  export CMUX_WORKSPACE_ID="workspace:1"
  STATE="$XDG_DATA_HOME/sib/state"

  # A real working dir for --workdir targeting.
  WORKDIR="$BATS_TEST_TMPDIR/target"
  mkdir -p "$WORKDIR"
  # Run outside any git repo: a spawn from the clone itself would find the
  # test's other sibs in one working tree and add worktrees to the clone.
  cd "$BATS_TEST_TMPDIR"
  # Codex first-turn watch: one look, no wait (tests that need it raise it).
  export SIB_CODEX_TURN_CHECK=0
  # Polls: a stubbed screen changes only on sends and keys, so more polls
  # only repeat the same read (production keeps 70 / 60 / 14).
  export SIB_BOOT_POLLS=3 PANE_DELIVER_POLLS=3 PANE_DELIVER_SUBMIT_POLLS=2
  # No reply language unless a test writes a profile (never the machine's own).
  export SIB_LOCAL_PROFILE="$BATS_TEST_TMPDIR/orch-local.md"
  # No model picker unless a test installs one (never the machine's own).
  export SIB_MODEL_PICKER_FILE="$BATS_TEST_TMPDIR/model-picker"
  # No agent definitions and no model-access cache from the machine.
  export SIB_AGENT_DIR="$BATS_TEST_TMPDIR/agents" XDG_CACHE_HOME="$BATS_TEST_TMPDIR/cache"
  # No Codex config or model cache from the machine.
  export CODEX_HOME="$BATS_TEST_TMPDIR/codex-home"
  # A Claude config that trusts the test's folder: sib refuses a start where
  # the agent would stop at its trust dialog.
  export CLAUDE_CONFIG_DIR="$BATS_TEST_TMPDIR/claude-config"
  mkdir -p "$CLAUDE_CONFIG_DIR"
  printf '{"projects":{"%s":{"hasTrustDialogAccepted":true}}}\n' "$(pwd -P)" > "$CLAUDE_CONFIG_DIR/.claude.json"
  # Never the machine's own clone roots.
  export SIB_CLONE_ROOTS_FILE="$BATS_TEST_TMPDIR/clone-roots"
}

# An agent definition that pins model $2, and a `claude -p` stub that logs
# its argv and prints $CLAUDE_OUT (the --output-format json result).
pin_agent_model() {
  mkdir -p "$SIB_AGENT_DIR"
  printf -- '---\nname: %s\ndescription: "x"\nmodel: "%s"\n---\nbody\n' "$1" "$2" > "$SIB_AGENT_DIR/$1.md"
  cat > "$STUBDIR/claude" <<'SH'
#!/usr/bin/env bash
echo "$*" >> "$BATS_TEST_TMPDIR/claude.log"
printf '%s\n' "${CLAUDE_OUT:-}"
SH
  chmod +x "$STUBDIR/claude"
  export BATS_TEST_TMPDIR
}
REFUSED='{"type":"result","is_error":true,"api_error_status":403,"api_error_type":"permission_error","result":"API Error: 403"}'
ANSWERED='{"type":"result","is_error":false,"result":"ok"}'

# A local profile that sets the user's reply language.
lang_profile() {
  printf '# orch local profile\n\n## Language\n- Reply language: %s\n\n## Starting sessions\n- Reply language: Elsewhere\n' "$1" > "$SIB_LOCAL_PROFILE"
}

# A picker that logs its argv and prints $PICK_OUT (printf-escaped).
install_picker() {
  cat > "$BATS_TEST_TMPDIR/picker" <<'SH'
#!/usr/bin/env bash
echo "$*" >> "$BATS_TEST_TMPDIR/picker.log"
printf "${PICK_OUT:-}"
exit "${PICK_RC:-0}"
SH
  chmod +x "$BATS_TEST_TMPDIR/picker"
  echo "$BATS_TEST_TMPDIR/picker" > "$SIB_MODEL_PICKER_FILE"
  export BATS_TEST_TMPDIR
}

# --- --workdir / --cwd ------------------------------------------------------

@test "codex spawn submits a long paste whose first character wraps above its placeholder" {
  local prompt n
  prompt="Reply: $(printf '가나다 sample text %.0s' $(seq 1 200))end."
  n="$(printf '%s' "$prompt" | python3 -c 'import sys; print(len(sys.stdin.read()))')"
  export CMUX_STUB_SCREEN=$'› \n\n  ? for shortcuts' CMUX_STUB_SCREEN_AFTER_SENDS=2 \
    CMUX_STUB_SCREEN2=$'› R\n  [Pasted Content '"$((n - 1))"$' chars]\n\n  ? for shortcuts' \
    CMUX_STUB_SCREEN_AFTER_ENTERS=2 CMUX_STUB_SCREEN3=$'• Working (esc to interrupt)\n\n› '
  run env LC_ALL=C "$SIB" spawn wrapped-codex --codex --no-report --workdir "$WORKDIR" -- "$prompt"
  [ "$status" -eq 0 ]
  [[ "$output" == *'[booted]'* ]] || false
  [ "$(grep -c 'send-key .* enter' "$CMUX_STUB_LOG")" -eq 2 ]
}

@test "--workdir starts the sibling in the given path and records it" {
  run "$SIB" spawn wd-test --workdir "$WORKDIR"
  [ "$status" -eq 0 ]

  # the launch 'cd' targets WORKDIR
  grep -q "cmux send .* cd .*$WORKDIR && exec claude" "$CMUX_STUB_LOG"

  # state records workdir + worktree(=start dir) consistently
  grep -qx "workdir=$WORKDIR" "$STATE/wd-test.env"
  grep -qx "worktree=$WORKDIR" "$STATE/wd-test.env"
  grep -qx "worktree_managed=0" "$STATE/wd-test.env"
}

@test "each spawn leaves one line that outlives the state file: brief, panel, and who spawned it" {
  mkdir -p "$STATE"
  printf 'slug=caller-task\nsurface=surface:7\nworkspace=workspace:1\n' > "$STATE/caller-task.env"
  cat > "$STUBDIR/cmux-real" < "$STUBDIR/cmux"
  { echo '#!/usr/bin/env bash'
    echo '[[ "$1" == identify ]] && { echo "{\"caller\":{\"surface_ref\":\"surface:7\",\"workspace_ref\":\"workspace:1\"}}"; exit 0; }'
    echo "exec bash '$STUBDIR/cmux-real' \"\$@\""; } > "$STUBDIR/cmux"
  CMUX_STUB_SURFACE=surface:92 CMUX_STUB_PROMPT_ECHO="read ~/.local/share/sib/briefs/widget-fix.md" CMUX_PANEL_ID=CALLER-PANEL run "$SIB" spawn line-test --workdir "$WORKDIR" --new-workspace --no-report -- "read ~/.local/share/sib/briefs/widget-fix.md"
  [ "$status" -eq 0 ]
  run jq -r '[.slug, .brief, .by, .by_slug, .by_desk, .workdir, (.at > 0), (.panel != "")] | map(tostring) | join("|")' "$XDG_DATA_HOME/sib/spawned.jsonl"
  [ "$output" = "line-test|widget-fix|CALLER-PANEL|caller-task|false|$WORKDIR|true|true" ]
}

@test "a spawn line that cannot be written never fails the spawn" {
  mkdir -p "$XDG_DATA_HOME/sib/spawned.jsonl"
  run "$SIB" spawn no-line --workdir "$WORKDIR"
  [ "$status" -eq 0 ]
  [ -f "$STATE/no-line.env" ]
}

@test "--cwd is an accepted alias for --workdir" {
  run "$SIB" spawn cwd-alias --cwd "$WORKDIR"
  [ "$status" -eq 0 ]
  grep -qx "workdir=$WORKDIR" "$STATE/cwd-alias.env"
}

@test "--workdir on a nonexistent path fails before creating state" {
  run "$SIB" spawn bad-wd --workdir "$BATS_TEST_TMPDIR/nope"
  [ "$status" -ne 0 ]
  [[ "$output" == *"start dir does not exist"* ]] || false
  [ ! -f "$STATE/bad-wd.env" ]
}

@test "--workdir combined with --worktree is rejected" {
  run "$SIB" spawn wd-wt --workdir "$WORKDIR" --worktree
  [ "$status" -ne 0 ]
  [[ "$output" == *"do not combine with --workdir"* ]]
}

# --- the desk's workspace is never split -------------------------------------
# The desk is a `claude --agent orch` process; its workspace is the
# CMUX_WORKSPACE_ID it started with (an id), while callers often hold a ref.

desk_running() {  # $1: the desk workspace's cwd
  export PS_STUB_PROCS="4242 1 /Users/u/.local/bin/claude --session-id s1 --agent orch --plugin-dir /p"
  export PS_STUB_ENV="4242 claude --agent orch TERM=xterm CMUX_WORKSPACE_ID=DESK-UUID-1 CMUX_PANEL_ID=P1"
  export CMUX_STUB_WORKSPACES_JSON="{\"workspaces\":[
    {\"id\":\"DESK-UUID-1\",\"ref\":\"workspace:1\",\"current_directory\":\"$1\",\"title\":\"desk\"},
    {\"id\":\"WORK-UUID-2\",\"ref\":\"workspace:5\",\"current_directory\":\"$BATS_TEST_TMPDIR/elsewhere\",\"title\":\"w\"}]}"
}
no_split_of_desk() {
  ! grep -E "cmux (new-pane|new-split) .*--workspace (workspace:1|DESK-UUID-1)( |$)" "$CMUX_STUB_LOG" || false
}

@test "desk: a default spawn from the desk opens a new workspace even when one is rooted at the workdir" {
  mkdir -p "$BATS_TEST_TMPDIR/elsewhere"
  desk_running /desk/cwd
  run "$SIB" spawn from-desk --workdir "$BATS_TEST_TMPDIR/elsewhere"
  [ "$status" -eq 0 ]
  [[ "$output" == *"opening a new workspace for task from-desk"* ]] || false
  grep -q "cmux new-workspace --name sib-from-desk --cwd $BATS_TEST_TMPDIR/elsewhere" "$CMUX_STUB_LOG"
  ! grep -q "new-split .*--workspace workspace:5" "$CMUX_STUB_LOG" || false
  no_split_of_desk
  grep -qx "workspace_managed=1" "$STATE/from-desk.env"
  grep -qx "task=from-desk" "$STATE/from-desk.env"
  [ "$(jq -r .by_desk "$XDG_DATA_HOME/sib/spawned.jsonl")" = true ]
}

# --- a workspace holds a task, not a folder ----------------------------------
# A sibling state file recorded in workspace $2 with task $3 (its pane alive).
task_state() {  # $1 slug, $2 workspace ref, $3 task
  mkdir -p "$STATE"
  printf 'slug=%s\nagent=claude\nsurface=surface:%s\nworkspace=%s\nworkdir=/x\ntask=%s\n' \
    "$1" "$RANDOM" "$2" "$3" > "$STATE/$1.env"
}

@test "task: --task joins the workspace of a live sibling of that task, whatever its folder" {
  mkdir -p "$BATS_TEST_TMPDIR/other-repo"
  desk_running /desk/cwd
  task_state first-half workspace:5 heimdallr-v057
  run "$SIB" spawn second-half --task heimdallr-v057 --workdir "$BATS_TEST_TMPDIR/other-repo"
  [ "$status" -eq 0 ]
  [[ "$output" == *"task heimdallr-v057 — placing the sibling in its workspace workspace:5"* ]] || false
  grep -q "cmux new-split right --workspace workspace:5" "$CMUX_STUB_LOG"
  ! grep -q "cmux new-workspace" "$CMUX_STUB_LOG" || false
  grep -qx "task=heimdallr-v057" "$STATE/second-half.env"
  grep -qx "workdir=$BATS_TEST_TMPDIR/other-repo" "$STATE/second-half.env"
}

@test "task: --task with no open workspace opens a new one titled after the task" {
  desk_running /desk/cwd
  run "$SIB" spawn fresh --task new-topic --workdir "$WORKDIR"
  [ "$status" -eq 0 ]
  [[ "$output" == *"task new-topic — opening a new workspace"* ]] || false
  grep -q "cmux new-workspace --name new-topic --cwd $WORKDIR" "$CMUX_STUB_LOG"
  grep -qx "task=new-topic" "$STATE/fresh.env"
}

@test "task: --task finds a workspace titled after the task when no sibling records it" {
  export CMUX_STUB_WORKSPACES_JSON='{"workspaces":[{"id":"T-UUID","ref":"workspace:8","current_directory":"/y","title":"sib-old-topic"}]}'
  run "$SIB" spawn later --task old-topic --workdir "$WORKDIR"
  [ "$status" -eq 0 ]
  grep -q "cmux new-split right --workspace workspace:8" "$CMUX_STUB_LOG"
}

@test "task: --task skips a sibling whose pane is gone" {
  desk_running /desk/cwd
  task_state gone-one workspace:5 dead-topic
  sed -i.bak 's/^surface=.*/surface=surface:777/' "$STATE/gone-one.env"
  touch "$CMUX_STUB_LOG.closed-surface:777"
  run "$SIB" spawn revived --task dead-topic --workdir "$WORKDIR"
  [ "$status" -eq 0 ]
  grep -q "cmux new-workspace --name dead-topic" "$CMUX_STUB_LOG"
}

@test "task: --task never joins the desk's workspace" {
  desk_running /desk/cwd
  task_state in-desk workspace:1 desk-topic
  run "$SIB" spawn not-there --task desk-topic --workdir "$WORKDIR"
  [ "$status" -eq 0 ]
  grep -q "cmux new-workspace --name desk-topic" "$CMUX_STUB_LOG"
  no_split_of_desk
}

@test "task: a default spawn from a session joins the caller's workspace and takes its task" {
  mkdir -p "$BATS_TEST_TMPDIR/other-repo"
  export CMUX_WORKSPACE_ID="workspace:5"
  task_state caller-task workspace:5 demo-topic
  run "$SIB" spawn follow-up --workdir "$BATS_TEST_TMPDIR/other-repo"
  [ "$status" -eq 0 ]
  ! grep -q "cmux new-workspace" "$CMUX_STUB_LOG" || false
  grep -qx "workspace=workspace:5" "$STATE/follow-up.env"
  grep -qx "task=demo-topic" "$STATE/follow-up.env"
}

@test "task: the caller's workspace id matches a state recorded by ref" {
  export CMUX_WORKSPACE_ID="AAAA-UUID"
  export CMUX_STUB_WORKSPACES_JSON='{"workspaces":[{"id":"AAAA-UUID","ref":"workspace:5","current_directory":"/y","title":"t"}]}'
  task_state by-ref workspace:5 ref-topic
  run "$SIB" spawn by-id
  [ "$status" -eq 0 ]
  grep -qx "task=ref-topic" "$STATE/by-id.env"
}

@test "task: a bad --task name is refused before anything is created" {
  run "$SIB" spawn bad-task --task "a b"
  [ "$status" -ne 0 ]
  [[ "$output" == *"--task must be a plain name"* ]] || false
  ! grep -qE "cmux (new-pane|new-split|new-workspace)" "$CMUX_STUB_LOG" || false
}

@test "desk: a default spawn from the desk opens a new workspace when none is rooted at the workdir" {
  desk_running /desk/cwd
  run "$SIB" spawn from-desk-new --workdir "$WORKDIR"
  [ "$status" -eq 0 ]
  [[ "$output" == *"opening a new workspace"* ]] || false
  grep -q "cmux new-workspace .*--cwd $WORKDIR" "$CMUX_STUB_LOG"
  no_split_of_desk
  grep -qx "workspace_managed=1" "$STATE/from-desk-new.env"
}

@test "desk: the desk's own workspace never counts as rooted at the workdir" {
  desk_running "$WORKDIR"
  run "$SIB" spawn desk-cwd --workdir "$WORKDIR"
  [ "$status" -eq 0 ]
  grep -q "cmux new-workspace " "$CMUX_STUB_LOG"
  no_split_of_desk
}

@test "desk: an explicit --workspace naming the desk's workspace (ref) is refused, nothing created" {
  desk_running /desk/cwd
  export CMUX_WORKSPACE_ID="workspace:5"
  run "$SIB" spawn into-desk --workdir "$WORKDIR" --workspace workspace:1
  [ "$status" -ne 0 ]
  [[ "$output" == *"refusing to split the desk's workspace"* ]] || false
  ! grep -qE "cmux (new-pane|new-split|new-workspace|send)" "$CMUX_STUB_LOG" || false
  [ ! -f "$STATE/into-desk.env" ]
}

@test "desk: an explicit --workspace naming the desk's workspace (id, any case) is refused" {
  desk_running /desk/cwd
  export CMUX_WORKSPACE_ID="workspace:5"
  run "$SIB" spawn into-desk-id --workspace desk-uuid-1
  [ "$status" -ne 0 ]
  [[ "$output" == *"refusing to split the desk's workspace"* ]] || false
  no_split_of_desk
}

@test "desk: sib run inside the desk (an ancestor is the desk) never splits the caller's workspace" {
  export PS_STUB_CALLER_DESK=1   # the desk's own env cannot be read
  run "$SIB" spawn desk-caller --workdir "$WORKDIR"
  [ "$status" -eq 0 ]
  grep -q "cmux new-workspace " "$CMUX_STUB_LOG"
  no_split_of_desk
}

@test "desk: --new-workspace from the desk is unchanged" {
  desk_running /desk/cwd
  run "$SIB" spawn desk-nw --workdir "$WORKDIR" --new-workspace
  [ "$status" -eq 0 ]
  grep -q "cmux new-workspace " "$CMUX_STUB_LOG"
  no_split_of_desk
}

@test "desk: another workspace is split as before while a desk runs elsewhere" {
  desk_running /desk/cwd
  export CMUX_WORKSPACE_ID="workspace:5"
  run "$SIB" spawn beside-work
  [ "$status" -eq 0 ]
  grep -q "cmux new-pane .* --workspace workspace:5" "$CMUX_STUB_LOG"
}

@test "desk: found by its process, not its title — a sib command line with --agent orch is no desk" {
  export PS_STUB_PROCS="4243 1 bash /x/bin/sib spawn d --agent orch --new-workspace"
  export PS_STUB_ENV="4243 bash CMUX_WORKSPACE_ID=workspace:1"
  run "$SIB" spawn not-a-desk
  [ "$status" -eq 0 ]
  grep -q "cmux new-pane .* --workspace workspace:1" "$CMUX_STUB_LOG"
}

# --- default placement (legacy) ---------------------------------------------

@test "default placement splits the caller's workspace via new-pane" {
  run "$SIB" spawn def-test
  [ "$status" -eq 0 ]
  grep -q "cmux new-pane .* --workspace workspace:1" "$CMUX_STUB_LOG"
  grep -qx "workspace=workspace:1" "$STATE/def-test.env"
  grep -qx "workspace_managed=0" "$STATE/def-test.env"
}

# --- --workspace ------------------------------------------------------------

@test "--workspace splits the named workspace, not the caller's" {
  export CMUX_STUB_WS_CWD="$WORKDIR"
  run "$SIB" spawn ws-test --workspace workspace:5
  [ "$status" -eq 0 ]
  grep -q "cmux new-split right --workspace workspace:5" "$CMUX_STUB_LOG"
  # must NOT split the caller's workspace
  ! grep -q "cmux new-pane" "$CMUX_STUB_LOG" || false
  grep -qx "workspace=workspace:5" "$STATE/ws-test.env"
}

@test "--workspace without --workdir adopts the target workspace's cwd" {
  # Regression: pane went to W but the agent started in the caller's PWD.
  # sib must read W's cwd (sidebar-state) and start the agent there.
  export CMUX_STUB_WS_CWD="$WORKDIR"
  run "$SIB" spawn ws-cwd --workspace workspace:5
  [ "$status" -eq 0 ]
  grep -q "cmux sidebar-state --workspace workspace:5" "$CMUX_STUB_LOG"
  grep -q "cmux send .* cd .*$WORKDIR && exec claude" "$CMUX_STUB_LOG"
  grep -qx "workdir=$WORKDIR" "$STATE/ws-cwd.env"
}

@test "--workspace with explicit --workdir keeps the explicit dir" {
  # explicit --workdir must win over the target workspace's cwd
  OTHER="$BATS_TEST_TMPDIR/explicit"; mkdir -p "$OTHER"
  export CMUX_STUB_WS_CWD="$WORKDIR"
  run "$SIB" spawn ws-explicit --workspace workspace:5 --workdir "$OTHER"
  [ "$status" -eq 0 ]
  grep -qx "workdir=$OTHER" "$STATE/ws-explicit.env"
}

# --- --new-workspace --------------------------------------------------------

@test "--new-workspace creates a dedicated workspace rooted at workdir" {
  CMUX_STUB_WS="workspace:42" CMUX_STUB_SURFACE="surface:92" \
    run "$SIB" spawn nw-test --workdir "$WORKDIR" --new-workspace
  [ "$status" -eq 0 ]
  grep -q "cmux new-workspace .* --cwd $WORKDIR" "$CMUX_STUB_LOG"
  grep -q "cmux list-pane-surfaces --workspace workspace:42" "$CMUX_STUB_LOG"
  grep -qx "workspace=workspace:42" "$STATE/nw-test.env"
  grep -qx "workspace_managed=1" "$STATE/nw-test.env"
}

@test "--workspace and --new-workspace are mutually exclusive" {
  run "$SIB" spawn xclusive --workspace workspace:5 --new-workspace
  [ "$status" -ne 0 ]
  [[ "$output" == *"mutually exclusive"* ]]
}

# --- kill cleanup -----------------------------------------------------------

@test "kill of a --new-workspace sibling closes the workspace, not a surface" {
  CMUX_STUB_WS="workspace:42" run "$SIB" spawn nw-kill --workdir "$WORKDIR" --new-workspace
  [ "$status" -eq 0 ]

  : > "$CMUX_STUB_LOG"   # only look at kill-time calls
  run "$SIB" kill nw-kill
  [ "$status" -eq 0 ]
  grep -q "cmux close-workspace --workspace workspace:42" "$CMUX_STUB_LOG"
  ! grep -q "cmux close-surface" "$CMUX_STUB_LOG" || false
  [ ! -f "$STATE/nw-kill.env" ]
}

@test "kill of a default sibling closes its surface" {
  run "$SIB" spawn def-kill
  [ "$status" -eq 0 ]

  : > "$CMUX_STUB_LOG"
  run "$SIB" kill def-kill
  [ "$status" -eq 0 ]
  grep -q "cmux close-surface" "$CMUX_STUB_LOG"
  ! grep -q "cmux close-workspace" "$CMUX_STUB_LOG"
}

@test "kill records the caller's close (slug, pane id, start dir) for brief audit" {
  run "$SIB" spawn rec-kill --workdir "$WORKDIR"
  [ "$status" -eq 0 ]
  surf="$(sed -n 's/^surface=//p' "$STATE/rec-kill.env")"
  CMUX_STUB_SURFACE="$surf" CMUX_STUB_PANEL_ID="PANE-UUID-1" CMUX_PANEL_ID="CALLER-1" run "$SIB" kill rec-kill
  [ "$status" -eq 0 ]
  run jq -r '[.slug, .panel, .workdir, .by] | join(" ")' "$XDG_DATA_HOME/sib/killed.jsonl"
  [ "$output" = "rec-kill PANE-UUID-1 $WORKDIR CALLER-1" ]
}

@test "kill that fails records no close" {
  run "$SIB" spawn norec-kill
  CMUX_STUB_CLOSE_FAIL=1 run "$SIB" kill norec-kill
  [ "$status" -ne 0 ]
  [ ! -s "$XDG_DATA_HOME/sib/killed.jsonl" ]
}

@test "kill of a state file lacking workspace_managed defaults to surface close" {
  # simulate a pre-upgrade state file (no workspace_managed line)
  mkdir -p "$STATE"
  cat > "$STATE/legacy.env" <<EOF
slug=legacy
agent=claude
surface=surface:11
workspace=workspace:1
worktree=$WORKDIR
worktree_managed=0
EOF
  run "$SIB" kill legacy
  [ "$status" -eq 0 ]
  grep -q "cmux close-surface --surface surface:11" "$CMUX_STUB_LOG"
}

@test "kill that cannot close the pane fails and keeps the state file" {
  run "$SIB" spawn stuck-kill
  [ "$status" -eq 0 ]
  CMUX_STUB_CLOSE_FAIL=1 run "$SIB" kill stuck-kill
  [ "$status" -ne 0 ]
  [[ "$output" == *"still open"* ]] || false
  [[ "$output" != *"killed"* ]] || false
  [ -f "$STATE/stuck-kill.env" ]
  # the forced retry was attempted
  grep -qE "cmux close-surface .*--force( |$)" "$CMUX_STUB_LOG"
}

@test "kill force-closes a live sibling with a bare --force (pane and workspace)" {
  run "$SIB" spawn live-pane
  [ "$status" -eq 0 ]
  CMUX_STUB_CLOSE_LIVE=1 run "$SIB" kill live-pane
  [ "$status" -eq 0 ]
  [[ "$output" == *"killed live-pane"* ]] || false
  CMUX_STUB_WS="workspace:42" run "$SIB" spawn live-ws --workdir "$WORKDIR" --new-workspace
  [ "$status" -eq 0 ]
  CMUX_STUB_CLOSE_LIVE=1 run "$SIB" kill live-ws
  [ "$status" -eq 0 ]
  [[ "$output" == *"killed live-ws"* ]] || false
  ! grep -q -- "--force true" "$CMUX_STUB_LOG"
}

# --- prompt submission (cmux-cli-reference §9) ------------------------------

@test "prompt is sent as text BEFORE its submit enter (not after)" {
  # Put text in the box, then submit. If enter preceded the text send, the
  # agent would submit an empty line and drop the task. (Note: the launch
  # 'cd && exec' line has its own earlier enter — we check the PROMPT send is
  # followed by an enter, i.e. there is an enter AFTER the prompt send line.)
  export CMUX_STUB_PROMPT_ECHO="do the thing"
  run "$SIB" spawn submit-order --workdir "$WORKDIR" --no-report -- "do the thing"
  [ "$status" -eq 0 ]
  send_line=$(grep -n "cmux send .*do the thing" "$CMUX_STUB_LOG" | head -1 | cut -d: -f1)
  last_enter=$(grep -n "cmux send-key .* enter" "$CMUX_STUB_LOG" | tail -1 | cut -d: -f1)
  [ -n "$send_line" ] && [ -n "$last_enter" ]
  # the submit enter comes after the prompt text was placed
  [ "$last_enter" -gt "$send_line" ]
}

@test "submission waits out a codex queue notice before enter" {
  # Simulate a pane stuck on 'tab to queue message': sib must NOT have given up
  # without ever sending enter. (Loop is bounded, so it still proceeds.)
  # (static stub screen: the trailing work signal lets the submit confirm.)
  export CMUX_STUB_SCREEN="›
do the thing
tab to queue message" CMUX_STUB_SCREEN_AFTER_ENTERS=2 CMUX_STUB_SCREEN3="• Working (1s • esc to interrupt)"
  run "$SIB" spawn queued --codex --workdir "$WORKDIR" --no-report -- "do the thing"
  [ "$status" -eq 0 ]
  # prompt text was placed in the box
  grep -q "cmux send .*do the thing" "$CMUX_STUB_LOG"
  # and an enter was eventually sent (after the bounded queue wait)
  grep -q "cmux send-key .* enter" "$CMUX_STUB_LOG"
}

@test "a codex first turn that fails on the model is reported, not claimed booted" {
  # The error replaces the work signal, so the submit check alone would call it unconfirmed.
  export SIB_CODEX_TURN_CHECK=3 CMUX_STUB_SCREEN="›
do the thing" CMUX_STUB_SCREEN_AFTER_ENTERS=2
  export CMUX_STUB_SCREEN3='■ {"detail":"The '"'"'gpt-5.5'"'"' model is not supported when using Codex with a ChatGPT account."}
›'
  run "$SIB" spawn cx-model --codex --workdir "$WORKDIR" --no-report -- "do the thing"
  [ "$status" -eq 7 ]
  [[ "$output" == *"Codex rejected the model"* ]] || false
  [[ "$output" == *"model is not supported"* ]] || false
  [[ "$output" != *"[booted]"* ]] || false
  [ -f "$STATE/cx-model.env" ]                               # the pane stays recorded for sib kill
}

@test "a codex first turn that works is not held up past the watch" {
  export SIB_CODEX_TURN_CHECK=1 CMUX_STUB_SCREEN="›
do the thing" CMUX_STUB_SCREEN_AFTER_ENTERS=2 CMUX_STUB_SCREEN3="• Working (1s • esc to interrupt)"
  run "$SIB" spawn cx-ok --codex --workdir "$WORKDIR" --no-report -- "do the thing"
  [ "$status" -eq 0 ]
  [[ "$output" == *"[booted]"* ]]
}

@test "no prompt → only the launch enter, no prompt-submit enter" {
  run "$SIB" spawn no-prompt --workdir "$WORKDIR"
  [ "$status" -eq 0 ]
  # the launch 'cd && exec' line gets exactly one enter; with no prompt there
  # must be no second (submit) enter.
  enters=$(grep -c "cmux send-key .* enter" "$CMUX_STUB_LOG")
  [ "$enters" -eq 1 ]
}

# --- boot detection + truncation (2026-10-29 incident) ----------------------

@test "a shell prompt using the same glyph does not count as booted" {
  # starship's default prompt ends in '❯'. Typing the task into the shell
  # before claude takes the pty truncates it at MAX_CANON (1024 bytes).
  export CMUX_STUB_SCREEN="host  repo  main ❯ cd /x && exec claude"
  run "$SIB" spawn shell-glyph --workdir "$WORKDIR" --no-report -- "do the thing"
  [ "$status" -eq 5 ]
  [[ "$output" == *"input box never appeared"* ]] || false
  # the prompt was never typed
  ! grep -q "cmux send .*do the thing" "$CMUX_STUB_LOG"
}

@test "a prompt whose tail never shows up is not submitted" {
  export CMUX_STUB_SCREEN="❯ do the thing and then
──────────────────────"
  run "$SIB" spawn truncated --workdir "$WORKDIR" --no-report -- "do the thing and then a long tail that got cut off"
  [ "$status" -eq 5 ]
  [[ "$output" == *"did not fully appear"* ]] || false
  # only the launch enter — no submit enter for a partial prompt
  enters=$(grep -c "cmux send-key .* enter" "$CMUX_STUB_LOG")
  [ "$enters" -eq 1 ]
}

@test "newlines in the prompt are flattened (cmux send treats \\n as enter)" {
  export CMUX_STUB_PROMPT_ECHO="line one line two"
  run "$SIB" spawn multiline --workdir "$WORKDIR" --no-report -- "line one
line two"
  [ "$status" -eq 0 ]
  grep -q "cmux send .*line one line two" "$CMUX_STUB_LOG"
}

# --- slug validation + dead-state pruning ------------------------------------

@test "a slug starting with '-' is rejected before any state is written" {
  run "$SIB" spawn -x
  [ "$status" -ne 0 ]
  [[ "$output" == *"lowercase-kebab"* ]] || false
  [ ! -f "$STATE/-x.env" ]
}

@test "spawn reuses a slug whose old pane is gone (no worktree)" {
  run "$SIB" spawn reuse-me
  [ "$status" -eq 0 ]
  touch "${CMUX_STUB_LOG}.closed-surface:90"   # the old pane was closed outside sib
  CMUX_STUB_SURFACE="surface:93" run "$SIB" spawn reuse-me
  [ "$status" -eq 0 ]
  grep -qx "surface=surface:93" "$STATE/reuse-me.env"
}

@test "spawn still refuses a slug whose pane is alive" {
  run "$SIB" spawn live-one
  [ "$status" -eq 0 ]
  run "$SIB" spawn live-one
  [ "$status" -ne 0 ]
  [[ "$output" == *"already exists"* ]]
}

@test "list prunes dead non-worktree state but keeps worktree-managed state" {
  mkdir -p "$STATE"
  printf 'slug=gone\nagent=claude\nsurface=surface:70\nworkspace=workspace:1\nworktree=/x\nworktree_managed=0\n' > "$STATE/gone.env"
  printf 'slug=wt\nagent=codex\nsurface=surface:71\nworkspace=workspace:1\nworktree=/y\nworktree_managed=1\n' > "$STATE/wt.env"
  printf 'slug=up\nagent=claude\nsurface=surface:72\nworkspace=workspace:1\nworktree=/z\nworktree_managed=0\n' > "$STATE/up.env"
  touch "${CMUX_STUB_LOG}.closed-surface:70" "${CMUX_STUB_LOG}.closed-surface:71"
  touch -t 202001010000 "$STATE"/*.env   # older than list's one-minute grace
  run "$SIB" list
  [ "$status" -eq 0 ]
  [ ! -f "$STATE/gone.env" ]
  [ -f "$STATE/wt.env" ]
  [ -f "$STATE/up.env" ]
  [[ "$output" == *"wt "*"(dead)"* ]]
}

# --- completion contract (default on) ---------------------------------------

# A screen that shows the head and tail of "do the thing" + contract, so the
# landed check passes without waiting out its 30s cap.
CONTRACT_SCREEN=$'❯\n──────────\ndothething---comple … trealityandclosesit.\nworking (esc to interrupt)'

@test "the completion contract is appended by default" {
  CMUX_STUB_SCREEN="$CONTRACT_SCREEN" run "$SIB" spawn rep-on -- "do the thing"
  [ "$status" -eq 0 ]
  grep -q "cmux send .*do the thing.*completion contract.*Done when.*brief note.*done-report" "$CMUX_STUB_LOG"
  grep -Fq 'Trial stage 2 or higher in `~/.config/cmux/orch-areas.md`' "$CMUX_STUB_LOG"
  grep -Fq 'run `brief lead <area> "<question>"` before asking the user' "$CMUX_STUB_LOG"
  grep -Fq "Show the lead's view with the question." "$CMUX_STUB_LOG"
  grep -Fq 'Only a `decide` permission authorizes a lead decision.' "$CMUX_STUB_LOG"
}

@test "--report is still accepted (no-op, default)" {
  CMUX_STUB_SCREEN="$CONTRACT_SCREEN" run "$SIB" spawn rep-old --report -- "do the thing"
  [ "$status" -eq 0 ]
  grep -q "completion contract" "$CMUX_STUB_LOG"
}

@test "--no-report sends the prompt unchanged" {
  run "$SIB" spawn rep-off --no-report -- "the task prompt"
  [ "$status" -eq 0 ]
  ! grep -q "completion contract" "$CMUX_STUB_LOG"
}

@test "a --worktree sibling (collab worker) gets no contract" {
  git -C "$WORKDIR" init -q && git -C "$WORKDIR" -c user.email=t@t -c user.name=t commit -q --allow-empty -m init
  cd "$WORKDIR"
  run "$SIB" spawn rep-wt --worktree -- "the task prompt"
  [ "$status" -eq 0 ]
  ! grep -q "completion contract" "$CMUX_STUB_LOG"
}

# --- --root: new-root marker (idea shelf ADR, spec §7 #6) --------------------

ROOT_SCREEN=$'❯\n──────────\nKind:rootdothething … report`done-report:parked`.\nworking (esc to interrupt)'

@test "--root puts Kind: root on the brief's first line" {
  CMUX_STUB_PROMPT_ECHO="Kind: root do the thing" run "$SIB" spawn root-first --root --no-report -- "do the thing"
  [ "$status" -eq 0 ]
  # newlines are flattened, so the first line arrives as the prompt's head
  grep -q "cmux send .* Kind: root do the thing$" "$CMUX_STUB_LOG"
  ! grep -q "cmux send .*do the thing.*Kind: root" "$CMUX_STUB_LOG"
}

@test "--root adds the shelf card rule to the completion contract" {
  CMUX_STUB_SCREEN="$ROOT_SCREEN" run "$SIB" spawn root-contract --root -- "do the thing"
  [ "$status" -eq 0 ]
  grep -q "cmux send .*Kind: root do the thing.*completion contract.*brief shelve.*kind: root.*--state parked.*done-report: parked" "$CMUX_STUB_LOG"
}

@test "--root does not mark a brief that already starts with Kind: root" {
  CMUX_STUB_PROMPT_ECHO="Kind: root. resume the card" run "$SIB" spawn root-once --root --no-report -- "Kind: root. resume the card"
  [ "$status" -eq 0 ]
  grep -q "cmux send .*Kind: root. resume the card" "$CMUX_STUB_LOG"
  ! grep -q "Kind: root Kind: root" "$CMUX_STUB_LOG"
}

@test "without --root the brief carries no Kind marker" {
  CMUX_STUB_SCREEN="$CONTRACT_SCREEN" run "$SIB" spawn root-off -- "do the thing"
  [ "$status" -eq 0 ]
  ! grep -q "Kind: root" "$CMUX_STUB_LOG"
}

@test "--root without a prompt fails before creating state" {
  run "$SIB" spawn root-empty --root
  [ "$status" -ne 0 ]
  [[ "$output" == *"--root needs a prompt"* ]] || false
  [ ! -f "$STATE/root-empty.env" ]
}

# --- folded paste + fast turn (2026-11-18 incident) --------------------------
# A long prompt arrives in chunks; claude folds a big chunk into
# "[Pasted text #N]", so the head is never drawn. Stage the screens: boot box
# (before the prompt send), folded input (after it), finished turn (after the
# submit enter).
BOOT_SCREEN=$'❯ \n──────────────────────'

@test "a folded paste (new placeholder + tail) counts as landed" {
  export CMUX_STUB_SCREEN="$BOOT_SCREEN" CMUX_STUB_SCREEN_AFTER_SENDS=2 \
    CMUX_STUB_SCREEN2=$'❯ [Pasted text #1]way and the tail end of it\n──────────────────────' \
    CMUX_STUB_SCREEN_AFTER_ENTERS=2 CMUX_STUB_SCREEN3=$'✻ Cooking…\n──────────────────────\n❯ '
  run "$SIB" spawn folded --workdir "$WORKDIR" --no-report -- "a long head that the agent folded away and the tail end of it"
  [ "$status" -eq 0 ]
  [ "$(grep -c "cmux send-key .* enter" "$CMUX_STUB_LOG")" -eq 2 ]
}

@test "a placeholder already on screen before the send proves nothing" {
  export CMUX_STUB_SCREEN=$'❯ [Pasted text #1]way and the tail end of it\n──────────────────────'
  run "$SIB" spawn stale-paste --workdir "$WORKDIR" --no-report -- "a long head that the agent folded away and the tail end of it"
  [ "$status" -eq 5 ]
  [[ "$output" == *"did not fully appear"* ]]
}

@test "an emptied input box confirms a turn that ended before the check" {
  export CMUX_STUB_SCREEN="$BOOT_SCREEN" CMUX_STUB_SCREEN_AFTER_SENDS=2 \
    CMUX_STUB_SCREEN2=$'❯ quick one\n──────────────────────' \
    CMUX_STUB_SCREEN_AFTER_ENTERS=2 CMUX_STUB_SCREEN3=$'⏺ OK\n✻ Cooked for 1s · done\n──────────────────────\n❯ \n──────────────────────'
  run "$SIB" spawn quick --workdir "$WORKDIR" --no-report -- "quick one"
  [ "$status" -eq 0 ]
  # confirmed on the first check: no retry enter
  [ "$(grep -c "cmux send-key .* enter" "$CMUX_STUB_LOG")" -eq 2 ]
}

@test "codex sibling boots with the auto-reviewer, not per-command y/n prompts" {
  run "$SIB" spawn rev --codex --workdir "$WORKDIR" --no-report
  [ "$status" -eq 0 ]
  grep -q "exec codex --approve-for-me" "$CMUX_STUB_LOG"
}

@test "--model picks the model the same way for claude and codex" {
  run "$SIB" spawn m-claude --model sonnet --workdir "$WORKDIR" --no-report
  [ "$status" -eq 0 ]
  grep -q "exec claude --model sonnet" "$CMUX_STUB_LOG"
  run "$SIB" spawn m-codex --codex --model gpt-x --workdir "$WORKDIR" --no-report
  [ "$status" -eq 0 ]
  grep -q "exec codex --approve-for-me -c check_for_update_on_startup=false -m gpt-x" "$CMUX_STUB_LOG"
  run "$SIB" spawn m-bad --model 'x;rm' --workdir "$WORKDIR" --no-report
  [ "$status" -ne 0 ]
}

@test "--effort sets the reasoning effort for claude and codex; without it the command is unchanged" {
  run "$SIB" spawn e-codex --codex --effort xhigh --workdir "$WORKDIR" --no-report
  [ "$status" -eq 0 ]
  grep -q "exec codex --approve-for-me -c check_for_update_on_startup=false -c model_reasoning_effort=xhigh" "$CMUX_STUB_LOG"
  run "$SIB" spawn e-claude --effort high --workdir "$WORKDIR" --no-report
  [ "$status" -eq 0 ]
  grep -q "exec claude --effort high" "$CMUX_STUB_LOG"
  : > "$CMUX_STUB_LOG"
  run "$SIB" spawn e-none --codex --workdir "$WORKDIR" --no-report
  [ "$status" -eq 0 ]
  grep -q "exec codex --approve-for-me" "$CMUX_STUB_LOG"
  ! grep -q "effort" "$CMUX_STUB_LOG" || false
  run "$SIB" spawn e-bad --effort 'x;rm' --workdir "$WORKDIR" --no-report
  [ "$status" -ne 0 ]
  # a typo, or a level only the other agent has
  run "$SIB" spawn e-typo --effort hihg --workdir "$WORKDIR" --no-report
  [ "$status" -ne 0 ]
  [[ "$output" == *"low medium high xhigh max"* ]] || false
  run "$SIB" spawn e-ultra --effort ultra --workdir "$WORKDIR" --no-report
  [ "$status" -ne 0 ]
  run "$SIB" spawn e-typo-cx --codex --effort hihg --workdir "$WORKDIR" --no-report
  [ "$status" -ne 0 ]
  run "$SIB" spawn e-ultra-cx --codex --effort ultra --workdir "$WORKDIR" --no-report
  [ "$status" -eq 0 ]
}

# A Codex home whose cache lists two models; config.toml picks the smaller one.
codex_cache() {
  mkdir -p "$CODEX_HOME"
  printf 'model = "gpt-small"\n[projects."/x"]\nmodel = "gpt-big"\n' > "$CODEX_HOME/config.toml"
  cat > "$CODEX_HOME/models_cache.json" <<'JSON'
{"models":[
 {"slug":"gpt-small","supported_reasoning_levels":[{"effort":"low"},{"effort":"high"}]},
 {"slug":"gpt-big","supported_reasoning_levels":[{"effort":"low"},{"effort":"high"},{"effort":"persistent"}]}]}
JSON
}

@test "codex --effort: a level the model lacks is refused before a pane opens, a supported one passes" {
  codex_cache
  run "$SIB" spawn l-bad --codex --model gpt-small --effort persistent --workdir "$WORKDIR" --no-report
  echo "exit code: $status"; echo "$output"
  [ "$status" -ne 0 ]
  [[ "$output" == *"gpt-small must be one of: low high (got: persistent)"* ]] || false
  ! grep -qE "new-split|new-workspace|exec codex" "$CMUX_STUB_LOG" || false
  [ ! -e "$STATE/l-bad.env" ]
  run "$SIB" spawn l-ok --codex --model gpt-big --effort persistent --workdir "$WORKDIR" --no-report
  [ "$status" -eq 0 ]
  grep -q "model_reasoning_effort=persistent -m gpt-big" "$CMUX_STUB_LOG"
}

@test "codex --effort without --model is checked against the config's model, or the picker's" {
  codex_cache
  run "$SIB" spawn c-bad --codex --effort persistent --workdir "$WORKDIR" --no-report
  [ "$status" -ne 0 ]
  [[ "$output" == *"gpt-small must be one of: low high"* ]] || false
  run "$SIB" spawn c-ok --codex --effort high --workdir "$WORKDIR" --no-report
  [ "$status" -eq 0 ]
  install_picker
  PICK_OUT='gpt-big\n' run "$SIB" spawn p-ok --codex --effort persistent --workdir "$WORKDIR" --no-report
  [ "$status" -eq 0 ]
  : > "$CMUX_STUB_LOG"
  PICK_OUT='gpt-small\n' run "$SIB" spawn p-bad --codex --effort persistent --workdir "$WORKDIR" --no-report
  [ "$status" -ne 0 ]
  ! grep -qE "new-split|new-workspace|exec codex" "$CMUX_STUB_LOG" || false
}

@test "codex --effort: a model the cache lacks is checked against the levels of all cached models" {
  codex_cache
  # ultra is in the fixed list, but no cached model lists it
  run "$SIB" spawn u-bad --codex --model gpt-new --effort ultra --workdir "$WORKDIR" --no-report
  echo "exit code: $status"; echo "$output"
  [ "$status" -ne 0 ]
  [[ "$output" == *"gpt-new (not in models_cache.json; levels of all cached models) must be one of: low high persistent (got: ultra)"* ]] || false
  ! grep -qE "new-split|new-workspace|exec codex" "$CMUX_STUB_LOG" || false
  # one cached model lists it
  run "$SIB" spawn u-ok --codex --model gpt-new --effort persistent --workdir "$WORKDIR" --no-report
  [ "$status" -eq 0 ]
  # the config's model is the one the cache lacks
  echo 'model = "gpt-new"' > "$CODEX_HOME/config.toml"
  run "$SIB" spawn u-conf --codex --effort ultra --workdir "$WORKDIR" --no-report
  [ "$status" -ne 0 ]
}

@test "codex --effort keeps the fixed list when no cache or no model name is known" {
  codex_cache
  # a profile in the config may pick another model
  printf 'profile = "p"\nmodel = "gpt-small"\n' > "$CODEX_HOME/config.toml"
  run "$SIB" spawn f-prof --codex --effort persistent --workdir "$WORKDIR" --no-report
  [ "$status" -eq 0 ]
  # an unreadable cache, then none
  echo '{' > "$CODEX_HOME/models_cache.json"
  run "$SIB" spawn f-broken --codex --model gpt-small --effort persistent --workdir "$WORKDIR" --no-report
  [ "$status" -eq 0 ]
  rm "$CODEX_HOME/models_cache.json"
  run "$SIB" spawn f-none --codex --model gpt-small --effort persistent --workdir "$WORKDIR" --no-report
  [ "$status" -eq 0 ]
  run "$SIB" spawn f-typo --codex --model gpt-small --effort hihg --workdir "$WORKDIR" --no-report
  [ "$status" -ne 0 ]
  [[ "$output" == *"none minimal low"* ]] || false
}

# The pane shows the brief's head and its tail, the folders line.
READ_ECHO='read the brief file and do the task … Put them in your done-report as one line `folders: writes <dir>; reads <dir> ...`.'
# A sandboxed HOME (the real ~/.claude.json is never read): ~/trusted is a
# trusted project, ~/listed/* is on the trust allowlist, ~/new is neither.
read_setup() {
  export HOME="$BATS_TEST_TMPDIR/home"
  export XDG_CONFIG_HOME="$HOME/.config"
  unset CLAUDE_CONFIG_DIR CODEX_HOME SIB_TRUST_FILE
  mkdir -p "$HOME/trusted/ref one" "$HOME/trusted/ref2" "$HOME/trusted-not" "$HOME/listed/a" "$HOME/new" "$XDG_CONFIG_HOME/sib"
  HOME_P="$(cd "$HOME" && pwd -P)"
  # The start dir is trusted too: only the --read folders differ in trust.
  jq -n --arg d "$HOME_P/trusted" --arg w "$(cd "$WORKDIR" && pwd -P)" \
    '{projects:{($d):{hasTrustDialogAccepted:true},($w):{hasTrustDialogAccepted:true}}}' > "$HOME/.claude.json"
  printf '~/listed/*\n' > "$XDG_CONFIG_HOME/sib/trusted-dirs"
}

@test "--read adds each trusted dir to claude with --add-dir and names the folders in the brief" {
  read_setup
  CMUX_STUB_PROMPT_ECHO="$READ_ECHO" run "$SIB" spawn rd --no-report --read "$HOME/trusted/ref one" --read "~/trusted/ref2" --workdir "$WORKDIR" -- "read the brief file and do the task"
  [ "$status" -eq 0 ] || { echo "$output"; false; }
  grep -qF "exec claude --add-dir $HOME_P/trusted/ref\\ one --add-dir $HOME_P/trusted/ref2" "$CMUX_STUB_LOG"
  grep -qF "Folders (from sib): write in $WORKDIR (your cwd); read only $HOME_P/trusted/ref one $HOME_P/trusted/ref2." "$CMUX_STUB_LOG"
}

@test "--read pre-trusts an allowlisted dir; an untrusted one is left out with a note, not a trust dialog" {
  read_setup
  run "$SIB" spawn rd-trust --no-report --read "$HOME/listed/a" --read "$HOME/new" --read "$HOME/trusted-not" --workdir "$WORKDIR"
  [ "$status" -eq 0 ] || { echo "$output"; false; }
  jq -e --arg d "$HOME_P/listed/a" '.projects[$d].hasTrustDialogAccepted == true' "$HOME/.claude.json" >/dev/null
  grep -qF "exec claude --add-dir $HOME_P/listed/a" "$CMUX_STUB_LOG"
  ! grep -qF -- "--add-dir $HOME_P/new" "$CMUX_STUB_LOG" || false
  [[ "$output" == *"--read $HOME_P/new: Claude does not trust it yet"* ]] || false
  # a trusted ~/trusted does not cover its name-sibling ~/trusted-not
  ! grep -qF -- "--add-dir $HOME_P/trusted-not" "$CMUX_STUB_LOG" || false
  ! jq -e --arg d "$HOME_P/new" '.projects[$d]' "$HOME/.claude.json" >/dev/null || false
}

@test "--read: a missing dir is refused before any pane opens" {
  read_setup
  run "$SIB" spawn rd-missing --read "$HOME/nope" --workdir "$WORKDIR" --no-report
  [ "$status" -ne 0 ]
  [[ "$output" == *"--read dir does not exist"* ]] || false
  ! grep -qE "cmux (new-pane|new-split|new-workspace)" "$CMUX_STUB_LOG" || false
}

@test "--read on codex passes no flag (its sandbox reads the disk) but still names the folders" {
  read_setup
  export CMUX_STUB_SCREEN="›
${READ_ECHO}" CMUX_STUB_SCREEN_AFTER_ENTERS=2 CMUX_STUB_SCREEN3="• Working (1s • esc to interrupt)"
  run "$SIB" spawn rd-codex --codex --no-report --read "$HOME/new" --workdir "$WORKDIR" -- "read the brief file and do the task"
  [ "$status" -eq 0 ] || { echo "$output"; false; }
  ! grep -q -- "--add-dir" "$CMUX_STUB_LOG" || false
  grep -qF "read only $HOME_P/new." "$CMUX_STUB_LOG"
}

# --- model picker seam ------------------------------------------------------

@test "no picker file: claude starts with no --model" {
  run "$SIB" spawn np --workdir "$WORKDIR" --no-report
  [ "$status" -eq 0 ]
  grep -q "exec claude$" "$CMUX_STUB_LOG"
}

@test "a picker's model is used when --model is absent, with its reason" {
  install_picker
  PICK_OUT='fable\npace ok\n' run "$SIB" spawn pk --workdir "$WORKDIR" --kind design --no-report
  [ "$status" -eq 0 ]
  grep -q "exec claude --model fable" "$CMUX_STUB_LOG"
  [[ "$output" == *"model: fable — pace ok"* ]] || false
  grep -qx -- "--agent claude --workdir $WORKDIR --kind design" "$BATS_TEST_TMPDIR/picker.log"
  grep -qx "model=fable" "$STATE/pk.env"
  grep -qx "kind=design" "$STATE/pk.env"
}

@test "an explicit --model wins and the picker is not asked" {
  install_picker
  PICK_OUT='fable\n' run "$SIB" spawn pe --model opus --workdir "$WORKDIR" --no-report
  [ "$status" -eq 0 ]
  grep -q "exec claude --model opus" "$CMUX_STUB_LOG"
  [ ! -f "$BATS_TEST_TMPDIR/picker.log" ]
}

@test "an empty, failing or bad picker answer keeps the default model" {
  install_picker
  PICK_OUT='' run "$SIB" spawn pa --workdir "$WORKDIR" --no-report
  [ "$status" -eq 0 ]
  PICK_OUT='fable\n' PICK_RC=3 run "$SIB" spawn pb --workdir "$WORKDIR" --no-report
  [ "$status" -eq 0 ]
  [[ "$output" == *"model picker failed"* ]] || false
  PICK_OUT='x;rm -rf\n' run "$SIB" spawn pc --workdir "$WORKDIR" --no-report
  [ "$status" -eq 0 ]
  [[ "$output" == *"bad name"* ]] || false
  ! grep -q "exec claude --model" "$CMUX_STUB_LOG"
}

@test "the picker is asked for codex too, with --agent codex" {
  install_picker
  PICK_OUT='' run "$SIB" spawn pd --codex --workdir "$WORKDIR" --no-report
  [ "$status" -eq 0 ]
  grep -qx -- "--agent codex --workdir $WORKDIR" "$BATS_TEST_TMPDIR/picker.log"
}

@test "--kind must be lowercase-kebab" {
  run "$SIB" spawn pk-bad --kind 'Bad Kind' --workdir "$WORKDIR" --no-report
  [ "$status" -ne 0 ]
  [ ! -f "$STATE/pk-bad.env" ]
}

@test "codex --yolo still bypasses sandbox and approvals" {
  run "$SIB" spawn rev-yolo --codex --yolo --workdir "$WORKDIR" --no-report
  [ "$status" -eq 0 ]
  grep -q "exec codex --dangerously-bypass-approvals-and-sandbox" "$CMUX_STUB_LOG"
}

# --- folder-trust pre-acceptance (allowlist) --------------------------------
# HOME is sandboxed so the real ~/.claude.json is never read or written.

trust_setup() {
  export HOME="$BATS_TEST_TMPDIR/home"
  export XDG_CONFIG_HOME="$HOME/.config"
  unset CLAUDE_CONFIG_DIR CODEX_HOME SIB_TRUST_FILE
  mkdir -p "$HOME/work/proj/deep" "$HOME/other" "$XDG_CONFIG_HOME/sib"
  echo '{"projects":{}}' > "$HOME/.claude.json"
  printf '# comment\n~/work/*\n' > "$XDG_CONFIG_HOME/sib/trusted-dirs"
}
trusted() { jq -e --arg d "$1" '.projects[$d].hasTrustDialogAccepted == true' "$HOME/.claude.json" >/dev/null; }

@test "an allowlisted workdir is pre-trusted before claude launches" {
  trust_setup
  run "$SIB" spawn tr-ok --workdir "$HOME/work/proj"
  [ "$status" -eq 0 ]
  trusted "$(cd "$HOME/work/proj" && pwd -P)"
  [[ "$output" == *"pre-trusted"* ]]
}

@test "pre-trust works when HOME is reached through a symlink" {
  # macOS default TMPDIR is /var/... → /private/var/...; this reproduces it anywhere.
  trust_setup
  ln -s "$HOME" "$BATS_TEST_TMPDIR/home-link"
  export HOME="$BATS_TEST_TMPDIR/home-link" XDG_CONFIG_HOME="$BATS_TEST_TMPDIR/home-link/.config"
  run "$SIB" spawn tr-link --workdir "$HOME/work/proj"
  [ "$status" -eq 0 ]
  trusted "$(cd "$HOME/work/proj" && pwd -P)"
  [[ "$output" == *"pre-trusted"* ]]
}

@test "a workdir outside the allowlist is left untrusted and refused before a pane opens" {
  trust_setup
  run "$SIB" spawn tr-no --new-workspace --workdir "$HOME/other" -- "do the thing"
  [ "$status" -eq 8 ]
  [[ "$output" == *"Claude does not trust "*"/other yet"* ]] || false
  [[ "$output" == *"only the user may answer it"*"nothing was opened"* ]] || false
  [[ "$output" != *booted* ]] || false
  ! grep -qE "new-workspace|new-pane|new-split|cmux send" "$CMUX_STUB_LOG" || false
  [ ! -e "$STATE/tr-no.env" ]
  ! trusted "$(cd "$HOME/other" && pwd -P)"
}

@test "'*' in the allowlist does not cross a path segment" {
  trust_setup
  run "$SIB" spawn tr-deep --workdir "$HOME/work/proj/deep"
  [ "$status" -eq 8 ]
  ! trusted "$(cd "$HOME/work/proj/deep" && pwd -P)"
}

@test "existing project settings survive pre-trust" {
  trust_setup
  d="$(cd "$HOME/work/proj" && pwd -P)"
  jq --arg d "$d" '.projects[$d] = {allowedTools: ["x"]} | .keep = 1' "$HOME/.claude.json" > "$HOME/c" && mv "$HOME/c" "$HOME/.claude.json"
  run "$SIB" spawn tr-keep --workdir "$HOME/work/proj"
  [ "$status" -eq 0 ]
  trusted "$d"
  jq -e --arg d "$d" '.projects[$d].allowedTools == ["x"] and .keep == 1' "$HOME/.claude.json"
}

@test "codex siblings never touch claude's trust state" {
  trust_setup
  run "$SIB" spawn tr-codex --codex --workdir "$HOME/work/proj"
  ! trusted "$(cd "$HOME/work/proj" && pwd -P)"
}

@test "an allowlisted workdir is pre-trusted for codex in its config.toml, once" {
  trust_setup
  mkdir -p "$HOME/.codex"; printf 'model = "m"\n' > "$HOME/.codex/config.toml"
  unset CODEX_HOME
  d="$(cd "$HOME/work/proj" && pwd -P)"
  run "$SIB" spawn tr-cx --codex --workdir "$HOME/work/proj"
  [ "$status" -eq 0 ]
  [[ "$output" == *"pre-trusted"* ]] || false
  grep -qxF "[projects.\"$d\"]" "$HOME/.codex/config.toml"
  grep -qx 'model = "m"' "$HOME/.codex/config.toml"
  python3 -c 'import sys,tomllib; c=tomllib.load(open(sys.argv[1],"rb")); assert c["projects"][sys.argv[2]]["trust_level"]=="trusted"' "$HOME/.codex/config.toml" "$d"
  run "$SIB" spawn tr-cx2 --codex --workdir "$HOME/work/proj"
  [ "$(grep -cF "[projects.\"$d\"]" "$HOME/.codex/config.toml")" -eq 1 ]
}

@test "codex: a dir outside the allowlist, or one the user marked untrusted, is not changed" {
  trust_setup
  mkdir -p "$HOME/.codex"
  d="$(cd "$HOME/work/proj" && pwd -P)"
  printf '[projects."%s"]\ntrust_level = "untrusted"\n' "$d" > "$HOME/.codex/config.toml"
  cp "$HOME/.codex/config.toml" "$HOME/before.toml"
  run "$SIB" spawn tr-cx3 --codex --workdir "$HOME/work/proj"
  run "$SIB" spawn tr-cx4 --codex --workdir "$HOME/other"
  cmp "$HOME/.codex/config.toml" "$HOME/before.toml"
}

@test "a codex pane stuck at its trust screen is reported, not claimed ready" {
  trust_setup
  export CMUX_STUB_SCREEN="  Trust this folder? Codex can read, edit, and run files here
› 1. Trust and continue
  2. Open restricted"
  run "$SIB" spawn tr-cx-stuck --codex --workdir "$HOME/other" -- "do the thing"
  [ "$status" -eq 6 ]
  [[ "$output" == *"Codex's trust-folder dialog"* ]] || false
  ! grep -q "cmux send .*do the thing" "$CMUX_STUB_LOG"
}

@test "sib trusted answers from the allowlist and writes nothing" {
  trust_setup
  cp "$HOME/.claude.json" "$HOME/before.json"
  run "$SIB" trusted "$HOME/work/new-room"            # need not exist yet
  [ "$status" -eq 0 ]
  run "$SIB" trusted "$HOME/other"
  [ "$status" -eq 1 ]
  run "$SIB" trusted /private/tmp/agent-scout/x        # outside HOME: never
  [ "$status" -eq 1 ]
  cmp "$HOME/.claude.json" "$HOME/before.json"
}

@test "a pane stuck at the trust dialog is reported, not claimed ready" {
  trust_setup
  export CMUX_STUB_SCREEN="Do you trust the files in this folder?
❯ 1. Yes, I trust this folder"
  run "$SIB" spawn tr-stuck --allow-dialog --workdir "$HOME/other" -- "do the thing"
  [ "$status" -eq 6 ]
  [[ "$output" == *"trust-folder dialog"* ]] || false
  ! grep -q "cmux send .*do the thing" "$CMUX_STUB_LOG"
}

# Claude Code 2.1.356, as drawn: no "trust this folder", and a marker line that can pass for the input box.
@test "a pane stuck at the trust dialog of an --add-dir folder is reported and gets no key" {
  trust_setup
  export CMUX_STUB_SCREEN="────────────────────────────────
Adding a new directory:

/x/added

This session hasn't worked here before. Is this a directory you created or one you trust?

❯ No, start without it
  Yes, add it

enter to confirm · esc to exit"
  run "$SIB" spawn tr-added --allow-dialog --workdir "$HOME/other" -- "do the thing"
  [ "$status" -eq 6 ]
  [[ "$output" == *"Claude's added-folder trust dialog"* ]] || false
  ! grep -q "cmux send .*do the thing" "$CMUX_STUB_LOG" || false
  [ "$(grep -c "send-key" "$CMUX_STUB_LOG")" -eq 1 ]      # the launch command's own Enter
}

# --- state with spaces / help ------------------------------------------------

@test "a workdir with spaces survives sib list and kill" {
  mkdir -p "$BATS_TEST_TMPDIR/with space"
  run "$SIB" spawn sp --workdir "$BATS_TEST_TMPDIR/with space"
  [ "$status" -eq 0 ]
  run "$SIB" list
  [ "$status" -eq 0 ]
  [[ "$output" == *"with space (up)"* ]] || false
  run "$SIB" kill sp
  [ "$status" -eq 0 ]
  [ ! -f "$STATE/sp.env" ]
}

@test "sib spawn --help prints usage and spawns nothing" {
  run "$SIB" spawn --help
  [ "$status" -eq 0 ]
  [[ "$output" == *"sib spawn <slug>"* ]] || false
  [ ! -s "$CMUX_STUB_LOG" ]
  [ -z "$(ls "$STATE")" ]
}

# --- folded input box + placeholder + split failure ----------------------------
# Desk spawns exited 5 although the whole prompt sat in the box:
# claude scrolled the tall box ('─── ↑ 2 more ───' on its top rule) so the
# head was off screen. Screens below are shaped on the captured ones.

@test "a folded input box ('↑ N more') with the tail visible is submitted" {
  export CMUX_STUB_SCREEN="$BOOT_SCREEN" CMUX_STUB_SCREEN_AFTER_SENDS=2 \
    CMUX_STUB_SCREEN2=$'─── ↑ 2 more ──────────────\n  folded away and the tail\n  end of it\n──────────────────────\n  ⏵⏵ auto mode on' \
    CMUX_STUB_SCREEN_AFTER_ENTERS=2 CMUX_STUB_SCREEN3=$'✢ Orbiting… (6s)\n──────────────────────\n❯ '
  run "$SIB" spawn fold-box --workdir "$WORKDIR" --no-report -- "a long head that the agent folded away and the tail end of it"
  [ "$status" -eq 0 ]
  [ "$(grep -c "cmux send-key .* enter" "$CMUX_STUB_LOG")" -eq 2 ]
}

@test "a folded input box whose tail is missing is still not submitted" {
  export CMUX_STUB_SCREEN="$BOOT_SCREEN" CMUX_STUB_SCREEN_AFTER_SENDS=2 \
    CMUX_STUB_SCREEN2=$'─── ↑ 2 more ──────────────\n  folded away and the ta\n──────────────────────'
  run "$SIB" spawn fold-cut --workdir "$WORKDIR" --no-report -- "a long head that the agent folded away and the tail end of it"
  [ "$status" -eq 5 ]
  [[ "$output" == *"tail missing"*"box folded"* ]] || false
  [ "$(grep -c "cmux send-key .* enter" "$CMUX_STUB_LOG")" -eq 1 ]
}

@test "a head typed out and a tail folded into '[Pasted text #1]' is submitted" {
  # Captured live: the first chunk is drawn, the rest folds at the box end.
  export CMUX_STUB_SCREEN="$BOOT_SCREEN" CMUX_STUB_SCREEN_AFTER_SENDS=2 \
    CMUX_STUB_SCREEN2=$'❯ a long head that the agent folded\n  aw[Pasted text #1]\n──────────────────────\n  paste again to expand' \
    CMUX_STUB_SCREEN_AFTER_ENTERS=2 CMUX_STUB_SCREEN3=$'✻ Cooking…\n──────────────────────\n❯ '
  run "$SIB" spawn fold-paste --workdir "$WORKDIR" --no-report -- "a long head that the agent folded away and the tail end of it"
  [ "$status" -eq 0 ]
  [ "$(grep -c "cmux send-key .* enter" "$CMUX_STUB_LOG")" -eq 2 ]
}

@test "a prompt that never lands says what was seen" {
  export CMUX_STUB_SCREEN="$BOOT_SCREEN"
  run "$SIB" spawn never-landed --workdir "$WORKDIR" --no-report -- "a prompt that the agent never drew"
  [ "$status" -eq 5 ]
  [[ "$output" == *"head missing, tail missing"* ]]
}

@test "a workspace that cannot split again fails with the reason" {
  export CMUX_STUB_SPLIT_FAIL="Error: not enough space to split"
  run "$SIB" spawn no-room --workspace workspace:5 --workdir "$WORKDIR"
  [ "$status" -eq 1 ]
  [[ "$output" == *"not enough space to split"* ]] || false
  [[ "$output" == *"cannot add a pane to workspace workspace:5"* ]] || false
  [ ! -f "$STATE/no-room.env" ]
  run "$SIB" spawn no-room-def --workdir "$WORKDIR"
  [ "$status" -eq 1 ]
  [[ "$output" == *"cannot add a pane to workspace workspace:1"* ]]
}

# --- one deliverer (docs/agent-control-one-path.md §5 step 3) -----------------
# The first prompt goes through pane-deliver.sh, the same deliverer as
# `sib send` and `brief send`.

@test "the first prompt goes through pane-deliver, inline (no file pointer)" {
  export XDG_DATA_HOME="$BATS_TEST_TMPDIR/xdg" CMUX_STUB_SCREEN="$BOOT_SCREEN" CMUX_STUB_SCREEN_AFTER_SENDS=2 \
    CMUX_STUB_SCREEN2=@echo CMUX_STUB_SCREEN_AFTER_ENTERS=2 CMUX_STUB_SCREEN3=$'✻ Cooking…\n──────────────────────\n❯ '
  long="$(printf 'a long task sentence %.0s' $(seq 1 30))and its end"
  run "$SIB" spawn inline-long --workdir "$WORKDIR" --no-report -- "$long"
  [ "$status" -eq 0 ]
  [ "$(cat "$CMUX_STUB_LOG.last")" = "$long" ]
  ! ls "$XDG_DATA_HOME/pane-msg"/*.md >/dev/null 2>&1 || false  # no pointer file (the relay log may exist)
}

@test "a prompt whose last chunk follows '[Pasted text #1]' is submitted (was exit 5)" {
  export CMUX_STUB_SCREEN="$BOOT_SCREEN" CMUX_STUB_SCREEN_AFTER_SENDS=2 \
    CMUX_STUB_SCREEN2=$'❯ a long head that the agent folded\n  i[Pasted text #1].\n──────────────────────\n  ⚡Opus 5.5' \
    CMUX_STUB_SCREEN_AFTER_ENTERS=2 CMUX_STUB_SCREEN3=$'✻ Cooking…\n──────────────────────\n❯ '
  run "$SIB" spawn paste-dot --workdir "$WORKDIR" --no-report -- "a long head that the agent folded away and closes it."
  [ "$status" -eq 0 ]
  [ "$(grep -c "cmux send-key .* enter" "$CMUX_STUB_LOG")" -eq 2 ]
}

@test "a prompt in a 4-column pane (head wrapped away, no fold marker) is submitted" {
  export CMUX_STUB_SCREEN="$BOOT_SCREEN" CMUX_STUB_SCREEN_AFTER_SENDS=2 \
    CMUX_STUB_SCREEN2=$'  ay\n  an\n  d \n  th\n  e \n  ta\n  il\n  en\n  d \n  of\n  it\n────' \
    CMUX_STUB_SCREEN_AFTER_ENTERS=2 CMUX_STUB_SCREEN3=$'  ✻\n────\n❯\xc2\xa0\n────'
  run "$SIB" spawn narrow --workdir "$WORKDIR" --no-report -- "a long head that the agent folded away and the tail end of it"
  [ "$status" -eq 0 ]
  [ "$(grep -c "cmux send-key .* enter" "$CMUX_STUB_LOG")" -eq 2 ]
}

@test "sib send has no second path: it fails without pane-deliver instead of a plain send" {
  sib_copy="$BATS_TEST_TMPDIR/bin/sib"; mkdir -p "$(dirname "$sib_copy")"; cp "$SIB" "$sib_copy"
  export HOME="$BATS_TEST_TMPDIR/home"; mkdir -p "$HOME" "$STATE"
  printf 'slug=x\nagent=claude\nsurface=surface:5\nworkspace=workspace:1\nworktree=/x\n' > "$STATE/x.env"
  run "$sib_copy" send x "hello"
  [ "$status" -ne 0 ]
  [[ "$output" == *"pane-deliver.sh not found"* ]] || false
  ! grep -q "^cmux send " "$CMUX_STUB_LOG"
}

# --- no silent exit ("sib spawn failed (exit 1, no output)") ------------------
# Under `set -euo pipefail` a `x="$(cmux ... 2>/dev/null | grep ... | head -1)"`
# that finds nothing ended the spawn with exit 1 and nothing on stderr, and a
# --new-workspace spawn left its empty workspace behind. Every failure now
# says why, and a spawn that fails before its agent is launched closes the
# workspace or pane it created.

@test "a new workspace whose surface lookup fails says why and is closed (no silent exit 1)" {
  export CMUX_STUB_FAIL_LIST_PANE_SURFACES="not_found: Pane or workspace not found" CMUX_STUB_WS="workspace:42"
  run "$SIB" spawn nw-nosurf --workdir "$WORKDIR" --new-workspace --no-report -- "task"
  [ "$status" -ne 0 ]
  [[ "$output" == *"sib:"* ]] || false
  [[ "$output" == *"not_found: Pane or workspace not found"* ]] || false
  grep -q "cmux close-workspace --workspace workspace:42" "$CMUX_STUB_LOG"
  [ ! -f "$STATE/nw-nosurf.env" ]
}

@test "a surface lookup that fails once is retried, not fatal" {
  export CMUX_STUB_FAIL_LIST_PANE_SURFACES="not_found: Pane or workspace not found" CMUX_STUB_FAIL_LIST_PANE_SURFACES_TIMES=2
  run "$SIB" spawn nw-retry --workdir "$WORKDIR" --new-workspace --no-report -- "task"
  [ "$status" -eq 0 ]
  ! grep -q "close-workspace" "$CMUX_STUB_LOG" || false
  [ -f "$STATE/nw-retry.env" ]
}

@test "a new-workspace answer without a workspace ref says why" {
  export CMUX_STUB_OUT_NEW_WORKSPACE="OK"
  run "$SIB" spawn nw-noref --workdir "$WORKDIR" --new-workspace
  [ "$status" -ne 0 ]
  [[ "$output" == *"sib: failed to create workspace"* ]]
}

@test "a split answer without a surface ref says why" {
  export CMUX_STUB_OUT_NEW_SPLIT="OK" CMUX_STUB_OUT_NEW_PANE="OK"
  run "$SIB" spawn sp-noref --workspace workspace:5 --workdir "$WORKDIR"
  [ "$status" -ne 0 ]
  [[ "$output" == *"cannot add a pane to workspace workspace:5"* ]] || false
  run "$SIB" spawn np-noref --workdir "$WORKDIR"
  [ "$status" -ne 0 ]
  [[ "$output" == *"cannot add a pane to workspace workspace:1"* ]]
}

@test "--workspace whose cwd cannot be read falls back to the caller's dir" {
  export CMUX_STUB_FAIL_SIDEBAR_STATE="broken pipe"
  cd "$WORKDIR"
  run "$SIB" spawn ws-nocwd --workspace workspace:5
  [ "$status" -eq 0 ]
  grep -qx "workdir=$WORKDIR" "$STATE/ws-nocwd.env"
}

@test "a launch that cmux refuses says why and closes the new pane" {
  export CMUX_STUB_FAIL_SEND="surface not ready" CMUX_STUB_SURFACE="surface:91"
  run "$SIB" spawn launch-fail --workspace workspace:5 --workdir "$WORKDIR"
  [ "$status" -ne 0 ]
  [[ "$output" == *"surface not ready"* ]] || false
  [[ "$output" == *"sib:"* ]] || false
  grep -q "cmux close-surface --surface surface:91" "$CMUX_STUB_LOG"
  [ ! -f "$STATE/launch-fail.env" ]
}

@test "a launch that cmux refuses in a new workspace closes that workspace" {
  export CMUX_STUB_FAIL_SEND="surface not ready" CMUX_STUB_WS="workspace:42"
  run "$SIB" spawn launch-fail-nw --workdir "$WORKDIR" --new-workspace
  [ "$status" -ne 0 ]
  [[ "$output" == *"surface not ready"* ]] || false
  grep -q "cmux close-workspace --workspace workspace:42" "$CMUX_STUB_LOG"
}

@test "a spawn run detached (stdin closed, backgrounded) still starts" {
  ( "$SIB" spawn detached --workdir "$WORKDIR" --new-workspace --no-report -- "task" </dev/null >"$BATS_TEST_TMPDIR/d.out" 2>&1; echo "rc=$?" >>"$BATS_TEST_TMPDIR/d.out" ) &
  wait
  grep -q "rc=0" "$BATS_TEST_TMPDIR/d.out"
  [ -f "$STATE/detached.env" ]
}

@test "sib list does not prune a state file a spawn wrote moments ago" {
  mkdir -p "$STATE"
  printf 'slug=fresh\nagent=claude\nsurface=surface:5\nworkspace=workspace:1\nworktree=/x\n' > "$STATE/fresh.env"
  touch "$CMUX_STUB_LOG.closed-surface:5"   # read-screen says the pane is gone
  run "$SIB" list
  [ "$status" -eq 0 ]
  [ -f "$STATE/fresh.env" ]
}

# --- Codex start screens (11-24: update screen ate agent-scout prompts) --------

# Screens as Codex 0.170 / 0.172 draws them (update screen as captured).
CODEX_UPDATE_SCREEN='  Update available · 0.170.0 → 0.172.0
  Release notes: https://github.com/openai/codex/releases/latest
› 1. Update now (runs `brew upgrade --cask codex`)
  2. Skip
  3. Skip until next version
  enter continue · esc skip'
CODEX_HOOKS_SCREEN='  Hooks need review
  2 hooks need review before they can run.
  Hooks can run outside the sandbox after you trust them.
› 1. Review hooks
  2. Trust all and continue
  3. Continue without trusting (hooks won'"'"'t run)'

# Every keystroke sib sent after the launch line ('cd … && exec codex' + its enter).
keys_after_launch() { grep -E "^cmux (send|send-key) " "$CMUX_STUB_LOG" | grep -v "exec codex" | sed 1d; }

@test "spawn --codex at the update screen sends no key, names the screen, keeps the pane" {
  export CMUX_STUB_SCREEN="$CODEX_UPDATE_SCREEN"
  run "$SIB" spawn upd --codex --workdir "$WORKDIR" -- "do the thing"
  [ "$status" -eq 6 ]
  [[ "$output" == *"Codex's update screen"* ]] || false
  [[ "$output" == *"no key was sent"* ]] || false
  [ -z "$(keys_after_launch)" ]
  ! grep -q "cmux close-" "$CMUX_STUB_LOG" || false
  [ -f "$STATE/upd.env" ]
}

@test "spawn --codex starts Codex without its update check (the update screen can follow the input box)" {
  run "$SIB" spawn noupd --codex --workdir "$WORKDIR" --no-report
  [ "$status" -eq 0 ]
  grep -q "exec codex --approve-for-me -c check_for_update_on_startup=false" "$CMUX_STUB_LOG"
  run "$SIB" spawn noupd-yolo --codex --yolo --workdir "$WORKDIR" --no-report
  grep -q "exec codex --dangerously-bypass-approvals-and-sandbox -c check_for_update_on_startup=false" "$CMUX_STUB_LOG"
}

# A Codex update screen drawn after the input box, the cursor on option 3.
CODEX_UPDATE_SCREEN_1202='  Update available · 0.172.0 → 0.173.0
  Release notes: https://github.com/openai/codex/releases/latest
  1. Update now (runs `brew upgrade --cask codex`)
  2. Skip
› 3. Skip until next version
  enter continue · esc skip'

@test "an update screen drawn after the input box is named (exit 6), not reported as a missing prompt (exit 5)" {
  export CMUX_STUB_SCREEN="› "
  export CMUX_STUB_SCREEN_AFTER_SENDS=2 CMUX_STUB_SCREEN2="$CODEX_UPDATE_SCREEN_1202"
  run "$SIB" spawn late --codex --workdir "$WORKDIR" -- "do the thing"
  [ "$status" -eq 6 ]
  [[ "$output" == *"Codex's update screen"*"drawn after the input box"* ]] || false
  [ -f "$STATE/late.env" ]
}

@test "an update screen (cursor on option 3) is a start screen at boot" {
  export CMUX_STUB_SCREEN="$CODEX_UPDATE_SCREEN_1202"
  run "$SIB" spawn upd2 --codex --workdir "$WORKDIR" -- "do the thing"
  [ "$status" -eq 6 ]
  [[ "$output" == *"Codex's update screen"* ]] || false
  [ -z "$(keys_after_launch)" ]
}

@test "spawn --codex at the hooks-review screen sends no key and names the screen" {
  export CMUX_STUB_SCREEN="$CODEX_HOOKS_SCREEN"
  run "$SIB" spawn hooks --codex --workdir "$WORKDIR" -- "do the thing"
  [ "$status" -eq 6 ]
  [[ "$output" == *"Codex's hooks-review screen"* ]] || false
  [ -z "$(keys_after_launch)" ]
  [ -f "$STATE/hooks.env" ]
}

@test "an empty spawn --codex at the update screen is not reported as booted" {
  export CMUX_STUB_SCREEN="$CODEX_UPDATE_SCREEN"
  run "$SIB" spawn upd-empty --codex --workdir "$WORKDIR"
  [ "$status" -eq 6 ]
  [[ "$output" != *"[booted]"* ]] || false
  [[ "$output" == *"update screen"* ]] || false
  [ -z "$(keys_after_launch)" ]
}

@test "sib send to a codex pane at a start screen sends no key and prints why" {
  for scr in "$CODEX_UPDATE_SCREEN" "$CODEX_HOOKS_SCREEN"; do
    mkdir -p "$STATE"
    printf 'slug=cx\nagent=codex\nsurface=surface:77\nworkspace=workspace:1\nworktree=%s\n' "$WORKDIR" > "$STATE/cx.env"
    : > "$CMUX_STUB_LOG"
    CMUX_STUB_SCREEN="$scr" run "$SIB" send cx "hello there"
    [ "$status" -eq 3 ]
    [[ "$output" == *"REFUSED"*"Codex's"*"screen"*"no key was sent"* ]] || false
    ! grep -qE "^cmux (send|send-key) " "$CMUX_STUB_LOG" || false
  done
}

@test "a codex option list (› 2. Skip) is not taken for the input box" {
  # A numbered '› N. …' line is an option list; a plain '›' line is the input box.
  export CMUX_STUB_SCREEN="› 2. Skip"
  run "$SIB" spawn optlist --codex --workdir "$WORKDIR" -- "do the thing"
  [ "$status" -eq 5 ]
  [[ "$output" == *"input box never appeared"* ]]
}

# --- pane width: no split leaves a pane too narrow to read ---------------------
# 11-25: a pane-width check found 8 panes of 16-20 columns, pressed by spawns that
# halved the focused pane again and again. Layouts use cmux's real shape:
# 7 pt cells, 16 pt rows, a 1433 x 1050 window, and the surface-less pane cmux
# lists in every workspace.

# pane <ref> <surface> <x> <width_pt> [focused] [height_pt] [y]
pane() {
  printf '{"ref":"%s","selected_surface_ref":"%s","surface_count":1,"focused":%s,"cell_width_points":7,"cell_height_points":16,"columns":999,"pixel_frame":{"x":%s,"y":%s,"width":%s,"height":%s}}' \
    "$1" "$2" "${5:-false}" "$3" "${7:-0}" "$4" "${6:-1050}"
}
ghost='{"ref":"pane:9","selected_surface_ref":null,"surface_count":0,"pixel_frame":null}'
layout() { local IFS=,; echo "{\"container_frame\":{\"width\":1433,\"height\":1050},\"panes\":[$*,${ghost}]}"; }

@test "a squeezed workspace: the wide pane is split, not the focused narrow one" {
  # Recorded shape: 20 | 18 | 164 cols, the 20-col pane focused.
  export CMUX_STUB_PANES_JSON="$(layout "$(pane pane:1 surface:11 0 143 true)" \
    "$(pane pane:2 surface:12 143 129)" "$(pane pane:3 surface:13 272 1148)")"
  run "$SIB" spawn wide-pick
  [ "$status" -eq 0 ]
  grep -q "cmux new-split right --workspace workspace:1 --surface surface:13 --focus false" "$CMUX_STUB_LOG"
  ! grep -q "cmux new-pane" "$CMUX_STUB_LOG"
}

@test "no pane wide enough to halve: a tall pane is split down" {
  # 70 | 70 | 64 cols: halving any gives < 40 columns.
  export CMUX_STUB_PANES_JSON="$(layout "$(pane pane:1 surface:11 0 490 true)" \
    "$(pane pane:2 surface:12 490 490)" "$(pane pane:3 surface:13 980 450)")"
  run "$SIB" spawn tall-pick
  [ "$status" -eq 0 ]
  grep -q "cmux new-split down --workspace workspace:1 --surface surface:11 --focus false" "$CMUX_STUB_LOG"
}

@test "no room to split at all: the sibling gets a new workspace" {
  # five panes, none wide enough to halve nor tall enough to split down.
  export CMUX_STUB_PANES_JSON="$(layout "$(pane pane:1 surface:11 0 126 true 525)" \
    "$(pane pane:2 surface:12 126 140 false 525)" "$(pane pane:3 surface:13 266 112 false 525)" \
    "$(pane pane:4 surface:14 378 500 false 300)" "$(pane pane:5 surface:15 378 500 false 300 300)")"
  CMUX_STUB_WS="workspace:42" CMUX_STUB_SURFACE="surface:92" run "$SIB" spawn no-room
  [ "$status" -eq 0 ]
  [[ "$output" == *"no pane wide or tall enough to split"* ]] || false
  ! grep -q "cmux new-split\|cmux new-pane" "$CMUX_STUB_LOG" || false
  grep -q "cmux new-workspace --name sib-no-room" "$CMUX_STUB_LOG"
  grep -qx "workspace=workspace:42" "$STATE/no-room.env"
  grep -qx "workspace_managed=1" "$STATE/no-room.env"
}

@test "--workspace W with no room opens a new workspace in W's directory" {
  export CMUX_STUB_WS_CWD="$WORKDIR"
  export CMUX_STUB_PANES_JSON="$(layout "$(pane pane:1 surface:11 0 140 false 525)" "$(pane pane:2 surface:12 140 140 false 525)")"
  CMUX_STUB_WS="workspace:42" run "$SIB" spawn ws-no-room --workspace workspace:5
  [ "$status" -eq 0 ]
  grep -q "cmux --json list-panes --workspace workspace:5" "$CMUX_STUB_LOG"
  grep -q "cmux new-workspace .* --cwd $WORKDIR" "$CMUX_STUB_LOG"
  grep -qx "workspace=workspace:42" "$STATE/ws-no-room.env"
}

@test "SIB_MIN_COLS sets the width a split must leave" {
  # one 100-col pane: halves of 50 pass at 40, fail at 60 (and too short to split down).
  export CMUX_STUB_PANES_JSON="$(layout "$(pane pane:1 surface:11 0 700 true 500)")"
  run "$SIB" spawn min-40
  grep -q "cmux new-split right .* --surface surface:11" "$CMUX_STUB_LOG"
  : > "$CMUX_STUB_LOG"
  SIB_MIN_COLS=60 CMUX_STUB_WS="workspace:42" run "$SIB" spawn min-60
  [ "$status" -eq 0 ]
  grep -q "cmux new-workspace" "$CMUX_STUB_LOG"
}

@test "a workspace never shown (no geometry) with one pane is split right" {
  export CMUX_STUB_WS_CWD="$WORKDIR"
  export CMUX_STUB_PANES_JSON='{"container_frame":{"width":0,"height":0},"panes":[{"ref":"pane:1","selected_surface_ref":"surface:11","surface_count":1,"pixel_frame":{"x":0,"y":0,"width":0,"height":0}},'"${ghost}"']}'
  run "$SIB" spawn unseen-one --workspace workspace:5
  [ "$status" -eq 0 ]
  grep -q "cmux new-split right --workspace workspace:5 --surface surface:11" "$CMUX_STUB_LOG"
}

# cmux lists global dock panes (dock_scope set, no geometry) in every workspace.
dock='{"ref":"pane:7","selected_surface_ref":"surface:77","surface_count":1,"dock_scope":"global","pixel_frame":null},{"ref":"pane:8","selected_surface_ref":"surface:78","surface_count":1,"dock_scope":"global"}'

@test "dock panes do not count: a never-shown lone pane is still split right" {
  export CMUX_STUB_WS_CWD="$WORKDIR"
  export CMUX_STUB_PANES_JSON='{"container_frame":{"width":0,"height":0},"panes":[{"ref":"pane:1","selected_surface_ref":"surface:11","surface_count":1,"dock_scope":null,"pixel_frame":{"x":0,"y":0,"width":0,"height":0}},'"${dock},${ghost}"']}'
  run "$SIB" spawn dock-lone --workspace workspace:5
  [ "$status" -eq 0 ]
  grep -q "cmux new-split right --workspace workspace:5 --surface surface:11" "$CMUX_STUB_LOG"
  ! grep -q "cmux new-workspace" "$CMUX_STUB_LOG" || false
}

@test "dock panes are never chosen as the pane to split" {
  export CMUX_STUB_PANES_JSON="$(layout "$(pane pane:1 surface:11 0 700 true)" "${dock}")"
  run "$SIB" spawn dock-wide
  [ "$status" -eq 0 ]
  grep -q "cmux new-split right --workspace workspace:1 --surface surface:11" "$CMUX_STUB_LOG"
  ! grep -q "surface:7[78]" "$CMUX_STUB_LOG" || false
}

# --- one control path: agent definitions and non-pane callers (one-path step 4) ---

@test "--agent runs claude with that agent definition" {
  run "$SIB" spawn agent-def --agent orch --workdir "$WORKDIR" --no-report
  [ "$status" -eq 0 ]
  grep -q "exec claude --agent orch" "$CMUX_STUB_LOG"
}

@test "--agent is refused for codex (no agent definitions) before any pane opens" {
  run "$SIB" spawn agent-codex --codex --agent orch --workdir "$WORKDIR" --no-report
  [ "$status" -ne 0 ]
  [[ "$output" == *"claude-only"* ]] || false
  ! grep -q "new-pane\|new-split\|new-workspace" "$CMUX_STUB_LOG"
}

@test "--plugin-dir loads that dir; a missing dir is refused" {
  mkdir -p "$BATS_TEST_TMPDIR/my mod"
  run "$SIB" spawn plug --agent orch --plugin-dir "$BATS_TEST_TMPDIR/my mod" --workdir "$WORKDIR" --no-report
  [ "$status" -eq 0 ]
  grep -qF "exec claude --agent orch --plugin-dir $BATS_TEST_TMPDIR/my\\ mod" "$CMUX_STUB_LOG"
  run "$SIB" spawn plug-missing --plugin-dir "$BATS_TEST_TMPDIR/nope" --workdir "$WORKDIR" --no-report
  [ "$status" -ne 0 ]
}

@test "agent model: a pinned model the account refuses starts on the default model" {
  pin_agent_model orch fable
  CLAUDE_OUT="$REFUSED" run "$SIB" spawn desk-nf --agent orch --workdir "$WORKDIR" --no-report
  [ "$status" -eq 0 ]
  grep -q -- "-p --model fable " "$BATS_TEST_TMPDIR/claude.log"
  grep -q "exec claude --agent orch --model default" "$CMUX_STUB_LOG"
  [[ "$output" == *"model: default — fable (pinned by agent orch) is not available to this account (HTTP 403)"* ]] || false
  grep -qx "model=default" "$STATE/desk-nf.env"
  # The refusal is cached: the next launch does not ask again.
  CLAUDE_OUT="$ANSWERED" run "$SIB" spawn desk-nf2 --agent orch --workdir "$WORKDIR" --no-report
  [ "$(grep -c -- '-p --model fable' "$BATS_TEST_TMPDIR/claude.log")" -eq 1 ]
  grep -q "exec claude --agent orch --model default" "$CMUX_STUB_LOG"
}

@test "agent model: a pinned model the account answers keeps the definition's model" {
  pin_agent_model orch fable
  CLAUDE_OUT="$ANSWERED" run "$SIB" spawn desk-f --agent orch --workdir "$WORKDIR" --no-report
  [ "$status" -eq 0 ]
  grep -q "exec claude --agent orch$" "$CMUX_STUB_LOG"
  ! grep -q -- "--model" "$CMUX_STUB_LOG" || false
}

@test "agent model: an unclear answer, an explicit --model or SIB_MODEL_PROBE=0 keeps it" {
  pin_agent_model orch fable
  CLAUDE_OUT='{"type":"result","is_error":true,"api_error_status":429}' run "$SIB" spawn desk-u --agent orch --workdir "$WORKDIR" --no-report
  [ "$status" -eq 0 ]
  ! grep -q -- "--model" "$CMUX_STUB_LOG" || false
  [ ! -f "$XDG_CACHE_HOME/sib/model-access/fable" ]
  rm -f "$BATS_TEST_TMPDIR/claude.log"
  CLAUDE_OUT="$REFUSED" run "$SIB" spawn desk-m --agent orch --model opus --workdir "$WORKDIR" --no-report
  grep -q "exec claude --agent orch --model opus" "$CMUX_STUB_LOG"
  CLAUDE_OUT="$REFUSED" SIB_MODEL_PROBE=0 run "$SIB" spawn desk-0 --agent orch --workdir "$WORKDIR" --no-report
  [ ! -f "$BATS_TEST_TMPDIR/claude.log" ]
}

@test "--remote-control starts claude with Remote Control under that name; codex refuses it" {
  run "$SIB" spawn rc --agent orch --remote-control "my desk" --workdir "$WORKDIR" --no-report
  [ "$status" -eq 0 ]
  grep -qF "exec claude --agent orch --remote-control my\\ desk" "$CMUX_STUB_LOG"
  run "$SIB" spawn rc-codex --codex --remote-control desk --workdir "$WORKDIR" --no-report
  [ "$status" -ne 0 ]
  [[ "$output" == *"claude-only"* ]]
}

@test "without --remote-control a spawn starts no Remote Control" {
  run "$SIB" spawn plain --workdir "$WORKDIR" --no-report
  [ "$status" -eq 0 ]
  ! grep -q -- "--remote-control" "$CMUX_STUB_LOG"
}

@test "--name titles a new workspace and needs --new-workspace" {
  CMUX_STUB_WS="workspace:42" run "$SIB" spawn named --name "☀ Desk 11-25" --new-workspace --workdir "$WORKDIR" --no-report
  [ "$status" -eq 0 ]
  grep -q "cmux new-workspace --name ☀ Desk 11-25 --cwd $WORKDIR" "$CMUX_STUB_LOG"
  run "$SIB" spawn named-split --name x --workdir "$WORKDIR" --no-report
  [ "$status" -ne 0 ]
  [[ "$output" == *"--new-workspace"* ]]
}

@test "--new-workspace works from a non-pane caller; a split still needs a pane" {
  unset CMUX_WORKSPACE_ID
  CMUX_STUB_WS="workspace:42" run "$SIB" spawn no-pane --new-workspace --workdir "$WORKDIR" --no-report
  [ "$status" -eq 0 ]
  grep -qx "workspace=workspace:42" "$STATE/no-pane.env"
  run "$SIB" spawn no-pane-split --workdir "$WORKDIR" --no-report
  [ "$status" -ne 0 ]
  [[ "$output" == *"CMUX_WORKSPACE_ID unset"* ]]
}

# --- /collab: the caller's follow-up to its own busy worker -----------------

collab_worker_state() {  # $1 spawner surface recorded at spawn
  mkdir -p "$STATE"
  printf '%s\n' slug=cw agent=claude surface=surface:90 workspace=workspace:1 \
    "worktree=$WORKDIR" "workdir=$WORKDIR" worktree_managed=1 workspace_managed=0 \
    "spawner_surface=$1" spawner_workspace=workspace:1 > "$STATE/cw.env"
}

@test "send: the spawner's follow-up to its busy worktree worker is queued, not refused" {
  collab_worker_state surface:5
  export CMUX_STUB_OUT_IDENTIFY='{"caller":{"surface_ref":"surface:5"}}'
  export CMUX_STUB_SCREEN_AFTER_SENDS=1 CMUX_STUB_SCREEN2=@echo
  run "$SIB" send cw "next round"
  [ "$status" -eq 0 ]
  [[ "$output" != *REFUSED*busy* ]] || false
  [[ "$output" == *QUEUED* ]] || false
}

@test "send: anyone else's message to a busy worktree worker is still refused" {
  collab_worker_state surface:5
  export CMUX_STUB_OUT_IDENTIFY='{"caller":{"surface_ref":"surface:7"}}'
  run "$SIB" send cw "hello"
  [ "$status" -eq 4 ]
  [[ "$output" == *REFUSED*busy* ]] || false
}

# --- reply language (local profile → every spawned session's first message) --

LANG_LINE='Reply language (from sib): write every message to the user in Testish'
# The pane shows the brief's head and tail (the landed check is wrap-immune).
LANG_SCREEN=$'❯\n──────────\nReplylanguage(fromsib):writeeverymessagetotheuserinTestish … trealityandclosesit.\nworking (esc to interrupt)'
LANG_ECHO="${LANG_LINE} … keeps its own language. the task prompt"

@test "reply language: a claude spawn's first message opens with the profile's language" {
  lang_profile "Testish."
  CMUX_STUB_SCREEN="$LANG_SCREEN" run "$SIB" spawn lang-claude -- "do the thing"
  [ "$status" -eq 0 ] || { echo "$output"; false; }
  # flattened: the language line comes first, the brief and the contract follow
  grep -Fq "${LANG_LINE} — questions, selection dialogs" "$CMUX_STUB_LOG"
  grep -q "cmux send .*Reply language (from sib):.*Testish.* do the thing.*completion contract" "$CMUX_STUB_LOG"
  # only the line under ## Language counts; no trailing period kept
  ! grep -q "Elsewhere\|Testish\." "$CMUX_STUB_LOG" || false
}

@test "reply language: a codex spawn carries the same line" {
  lang_profile "Testish"
  export CMUX_STUB_SCREEN="›
${LANG_LINE} … keeps its own language. do the thing" CMUX_STUB_SCREEN_AFTER_ENTERS=2 CMUX_STUB_SCREEN3="• Working (1s • esc to interrupt)"
  run "$SIB" spawn lang-codex --codex --workdir "$WORKDIR" --no-report -- "do the thing"
  [ "$status" -eq 0 ] || { echo "$output"; false; }
  grep -q "exec codex" "$CMUX_STUB_LOG"
  grep -q "cmux send .*Reply language (from sib):.*Testish.* do the thing$" "$CMUX_STUB_LOG"
}

@test "reply language: --no-report and --worktree (collab worker) briefs carry it too" {
  lang_profile "Testish"
  CMUX_STUB_PROMPT_ECHO="$LANG_ECHO" run "$SIB" spawn lang-norep --no-report -- "the task prompt"
  [ "$status" -eq 0 ] || { echo "$output"; false; }
  grep -q "cmux send .*Reply language (from sib):.*Testish.* the task prompt" "$CMUX_STUB_LOG"
  : > "$CMUX_STUB_LOG"
  git -C "$WORKDIR" init -q && git -C "$WORKDIR" -c user.email=t@t -c user.name=t commit -q --allow-empty -m init
  cd "$WORKDIR"
  CMUX_STUB_PROMPT_ECHO="$LANG_ECHO" run "$SIB" spawn lang-wt --worktree -- "the task prompt"
  [ "$status" -eq 0 ] || { echo "$output"; false; }
  grep -q "cmux send .*Reply language (from sib):.*Testish.* the task prompt" "$CMUX_STUB_LOG"
}

@test "reply language: Kind: root stays the first line, the language line follows it" {
  lang_profile "Testish"
  CMUX_STUB_PROMPT_ECHO="Kind: root ${LANG_LINE} … keeps its own language. do the thing" run "$SIB" spawn lang-root --root --no-report -- "do the thing"
  [ "$status" -eq 0 ] || { echo "$output"; false; }
  grep -q "cmux send .* Kind: root Reply language (from sib):.*Testish.* do the thing$" "$CMUX_STUB_LOG"
}

@test "reply language: no profile, or an empty value, adds nothing" {
  CMUX_STUB_PROMPT_ECHO="the task prompt" run "$SIB" spawn lang-none --no-report -- "the task prompt"
  [ "$status" -eq 0 ] || { echo "$output"; false; }
  ! grep -q "Reply language" "$CMUX_STUB_LOG" || false
  printf '## Language\n- Reply language:\n' > "$SIB_LOCAL_PROFILE"
  CMUX_STUB_PROMPT_ECHO="the task prompt" run "$SIB" spawn lang-empty --no-report -- "the task prompt"
  [ "$status" -eq 0 ] || { echo "$output"; false; }
  ! grep -q "Reply language" "$CMUX_STUB_LOG" || false
}

@test "reply language: a spawn with no brief sends nothing" {
  lang_profile "Testish"
  run "$SIB" spawn lang-noprompt --workdir "$WORKDIR"
  [ "$status" -eq 0 ] || { echo "$output"; false; }
  ! grep -q "Reply language" "$CMUX_STUB_LOG" || false
}

# --- --role: the session's role on the brief (weekly proposal: sessions did the
# work themselves when the brief wanted a hand-off or a process fix) ---------

@test "--role hand-off puts the role line on the brief" {
  CMUX_STUB_PROMPT_ECHO="Role: hand-off — this session passes the task to its owner (the session, lead or tool named here) and does not do it itself. move the work to its owner" run "$SIB" spawn role-hand --role hand-off --no-report -- "move the work to its owner"
  [ "$status" -eq 0 ]
  grep -q "cmux send .*Role: hand-off — .*does not do it itself.* move the work to its owner" "$CMUX_STUB_LOG"
}

@test "--role improve sits under Kind: root" {
  CMUX_STUB_PROMPT_ECHO="Kind: root Role: improve — this session improves the tool or process that does this kind of work; it does not do the instance itself. fix the process" run "$SIB" spawn role-root --root --role improve --no-report -- "fix the process"
  [ "$status" -eq 0 ]
  grep -q "cmux send .*Kind: root Role: improve — .* fix the process" "$CMUX_STUB_LOG"
}

@test "a brief that already has a Role: line gets no second one and no warning" {
  CMUX_STUB_PROMPT_ECHO="Role: do do the thing" run "$SIB" spawn role-once --role do --no-report -- "Role: do
do the thing"
  [ "$status" -eq 0 ]
  [ "$(grep -o 'Role: do' "$CMUX_STUB_LOG" | wc -l | tr -d ' ')" -eq 1 ]
  [[ "$output" != *"no Role: line"* ]] || false
}

@test "a brief without a role is warned about, never refused" {
  CMUX_STUB_SCREEN="$CONTRACT_SCREEN" run "$SIB" spawn role-none -- "do the thing"
  [ "$status" -eq 0 ]
  [[ "$output" == *"no Role: line"* ]] || false
  grep -q "cmux send .*do the thing" "$CMUX_STUB_LOG"
}

@test "--role refuses an unknown role" {
  run "$SIB" spawn role-bad --role boss --no-report -- "x"
  [ "$status" -ne 0 ]
  [[ "$output" == *"--role must be do, hand-off or improve"* ]] || false
}

# --- one working tree, one live sibling (12-18) -----------------------------

# $WORKDIR as a repo whose default branch is main, with another session's
# feature branch checked out, and a live sib 'other' recorded in it.
shared_tree_setup() {
  local g=(git -C "$WORKDIR" -c user.email=t@t -c user.name=t)
  "${g[@]}" init -q -b main
  "${g[@]}" commit -q --allow-empty -m init
  "${g[@]}" checkout -q -b other-feature
  "${g[@]}" commit -q --allow-empty -m "other session's commit"
  TOP="$(git -C "$WORKDIR" rev-parse --show-toplevel)"
  # The pane screen for a spawn of "do the thing": head of the contract,
  # tail of the Working tree line (its last 24 characters, spaces dropped).
  local tail=" nor on a pushed remote branch."; tail="${tail: -24}"; tail="${tail// /}"
  OWN_SCREEN=$'❯\n──────────\ndothething---comple … '"$tail"$'\nworking (esc to interrupt)'
  mkdir -p "$STATE"
  printf 'slug=other\nagent=claude\nsurface=surface:80\nworkspace=workspace:1\nworktree=%s\nworktree_managed=0\n' "$WORKDIR" > "$STATE/other.env"
}

@test "a sib spawned into a working tree a live sib uses gets its own worktree from the default branch" {
  shared_tree_setup
  cd "$WORKDIR"
  CMUX_STUB_SCREEN="$OWN_SCREEN" run "$SIB" spawn second -- "do the thing"
  [ "$status" -eq 0 ] || { echo "$output"; false; }
  wt="$TOP/.sib/worktrees/second"
  [ "$(git -C "$wt" rev-parse --abbrev-ref HEAD)" = sib/second ]
  # cut from main, not from the other session's branch
  [ "$(git -C "$wt" rev-parse HEAD)" = "$(git -C "$WORKDIR" rev-parse main)" ]
  # the shared tree keeps its branch and shows no new files
  [ "$(git -C "$WORKDIR" rev-parse --abbrev-ref HEAD)" = other-feature ]
  [ -z "$(git -C "$WORKDIR" status --porcelain)" ]
  grep -qx "workdir=$wt" "$STATE/second.env"
  grep -qx "worktree_managed=2" "$STATE/second.env"
  grep -qx "base=main" "$STATE/second.env"
  grep -q "cmux send .*completion contract.*Working tree (from sib): sib session 'other' already works in $TOP.*branch sib/second, cut from main" "$CMUX_STUB_LOG"
  # 12-18: the sibling merges its own work before it reports ready
  grep -q "Before you report ready, merge your own work into main yourself.*cd $TOP && agent-promote.sh second --target main --yes.*report not-ready" "$CMUX_STUB_LOG"
  # the merge squashes; a task that wants one commit per item is told how to keep them
  grep -q -- "squashes your commits into one.*separate commits.*add .--no-ff. to keep them" "$CMUX_STUB_LOG"
  # a repo that takes changes through pull requests delivers by the push instead
  grep -q "push your work to a PR branch instead of the local merge.*neither on main nor on a pushed remote branch" "$CMUX_STUB_LOG"
  [[ "$output" == *"own worktree: other shares $TOP"* ]]
}

@test "--shared keeps the shared working tree" {
  shared_tree_setup
  cd "$WORKDIR"
  run "$SIB" spawn second --shared --no-report -- "the task prompt"
  [ "$status" -eq 0 ] || { echo "$output"; false; }
  [ ! -e "$TOP/.sib" ]
  grep -qx "worktree_managed=0" "$STATE/second.env"
  ! grep -q "Working tree (from sib)" "$CMUX_STUB_LOG"
}

@test "a dead sib in the working tree does not move the new one" {
  shared_tree_setup
  touch "${CMUX_STUB_LOG}.closed-surface:80"
  cd "$WORKDIR"
  run "$SIB" spawn second --no-report -- "the task prompt"
  [ "$status" -eq 0 ] || { echo "$output"; false; }
  [ ! -e "$TOP/.sib" ]
  grep -qx "worktree_managed=0" "$STATE/second.env"
}

@test "sib kill of an own-worktree sibling removes a clean worktree and keeps its branch" {
  shared_tree_setup
  cd "$WORKDIR"
  CMUX_STUB_SCREEN="$OWN_SCREEN" run "$SIB" spawn second -- "do the thing"
  [ "$status" -eq 0 ] || { echo "$output"; false; }
  run "$SIB" kill second
  [ "$status" -eq 0 ] || { echo "$output"; false; }
  [ ! -e "$TOP/.sib/worktrees/second" ]
  git -C "$WORKDIR" show-ref --verify --quiet refs/heads/sib/second
}

@test "sib kill keeps a dirty own worktree" {
  shared_tree_setup
  cd "$WORKDIR"
  CMUX_STUB_SCREEN="$OWN_SCREEN" run "$SIB" spawn second -- "do the thing"
  [ "$status" -eq 0 ] || { echo "$output"; false; }
  echo wip > "$TOP/.sib/worktrees/second/wip.txt"
  run "$SIB" kill second
  [ "$status" -eq 0 ] || { echo "$output"; false; }
  [ -f "$TOP/.sib/worktrees/second/wip.txt" ]
  [[ "$output" == *"kept worktree"* ]]
}

# 12-18: a pane closed by `brief done` or by hand left the own worktree and
# its state behind; only `sib kill` removed them. `sib prune` (run by brief
# when a pane closes) removes a clean one and keeps a dirty one.
@test "sib prune removes the clean own worktree of a closed pane, keeps its branch and drops its state" {
  shared_tree_setup
  cd "$WORKDIR"
  CMUX_STUB_SCREEN="$OWN_SCREEN" run "$SIB" spawn second -- "do the thing"
  [ "$status" -eq 0 ] || { echo "$output"; false; }
  surf="$(sed -n 's/^surface=//p' "$STATE/second.env")"
  touch "${CMUX_STUB_LOG}.closed-${surf}"
  touch -t 202001010000 "$STATE/second.env"   # past the one-minute spawn grace
  run "$SIB" prune
  [ "$status" -eq 0 ] || { echo "$output"; false; }
  [[ "$output" == *"pruned second"* ]] || false
  [ ! -e "$TOP/.sib/worktrees/second" ]
  [ ! -f "$STATE/second.env" ]
  git -C "$WORKDIR" show-ref --verify --quiet refs/heads/sib/second
}

@test "sib prune keeps a dirty own worktree of a closed pane, and its state, and names it" {
  shared_tree_setup
  cd "$WORKDIR"
  CMUX_STUB_SCREEN="$OWN_SCREEN" run "$SIB" spawn second -- "do the thing"
  [ "$status" -eq 0 ] || { echo "$output"; false; }
  surf="$(sed -n 's/^surface=//p' "$STATE/second.env")"
  echo wip > "$TOP/.sib/worktrees/second/wip.txt"
  touch "${CMUX_STUB_LOG}.closed-${surf}"
  touch -t 202001010000 "$STATE/second.env"
  run "$SIB" prune
  [ "$status" -eq 0 ] || { echo "$output"; false; }
  [[ "$output" == *"kept second $TOP/.sib/worktrees/second"* ]] || false
  [ -f "$TOP/.sib/worktrees/second/wip.txt" ]
  [ -f "$STATE/second.env" ]
}

@test "sib prune leaves the own worktree of a live pane alone" {
  shared_tree_setup
  cd "$WORKDIR"
  CMUX_STUB_SCREEN="$OWN_SCREEN" run "$SIB" spawn second -- "do the thing"
  [ "$status" -eq 0 ] || { echo "$output"; false; }
  touch -t 202001010000 "$STATE/second.env"
  run "$SIB" prune
  [ "$status" -eq 0 ] || { echo "$output"; false; }
  [ -d "$TOP/.sib/worktrees/second" ]
  [ -f "$STATE/second.env" ]
}

# --- a failed first prompt names its cause --------------------------------------
# 12-16 and 12-17: "unexpected failure (exit 1) at line 338: why=..." and an idle
# pane without its brief. The deliverer's error had no tag, grep found no line,
# and pipefail ended sib before it showed the error.

# The launch line goes through; every later send fails with $1 (may be empty).
fail_prompt_send() {
  mv "$STUBDIR/cmux" "$STUBDIR/cmux-base"
  printf '%s' "$1" > "$STUBDIR/send-error"
  cat > "$STUBDIR/cmux" <<'SH'
#!/usr/bin/env bash
here="$(dirname "$0")"
if [[ "$1" == send && "${!#}" != *"exec claude"* ]]; then cat "$here/send-error" >&2; exit 1; fi
exec "$here/cmux-base" "$@"
SH
  chmod +x "$STUBDIR/cmux"
}

@test "a prompt that cmux does not take is reported with cmux's own error" {
  fail_prompt_send "Error: Socket closed before reply"
  run "$SIB" spawn dropped --workdir "$WORKDIR" --no-report --role do -- "task"
  [ "$status" -eq 5 ]
  [[ "$output" == *"prompt not sent (pane-deliver exit 1)"*"Socket closed before reply"* ]] || false
  [[ "$output" == *"retry: sib send dropped"* ]] || false
  [[ "$output" != *"unexpected failure"* ]] || false
}

@test "an untagged or empty deliverer error does not end sib without a reason" {
  copy="$BATS_TEST_TMPDIR/copy"; mkdir -p "$copy/bin" "$copy/skills/pane-msg/scripts"
  cp "$SIB" "$copy/bin/sib"
  d="$copy/skills/pane-msg/scripts/pane-deliver.sh"
  printf '#!/bin/sh\necho "some raw error" >&2\nexit 1\n' > "$d"; chmod +x "$d"
  run "$copy/bin/sib" spawn untagged --workdir "$WORKDIR" --no-report --role do -- "task"
  [ "$status" -eq 5 ]
  [[ "$output" == *"prompt not sent (pane-deliver exit 1): some raw error"* ]] || false
  printf '#!/bin/sh\nexit 1\n' > "$d"
  run "$copy/bin/sib" spawn silent --workdir "$WORKDIR" --no-report --role do -- "task"
  [ "$status" -eq 5 ]
  [[ "$output" == *"prompt not sent (pane-deliver exit 1): no output"* ]] || false
}

# --- an unexpected failure names the failing command ---------------------------
# bash 3.2 gives the line of the enclosing `case` as LINENO, so a line number
# in the message sends the reader to the wrong place.

@test "an unexpected failure prints the failing command and no line number" {
  repo="$BATS_TEST_TMPDIR/repo"
  git init -q "$repo"
  git -C "$repo" -c user.name=t -c user.email=t@example.com commit -q --allow-empty -m init
  cd "$repo"
  run "$SIB" spawn bad-base --worktree --base no-such-ref --no-report --role do -- "task"
  [ "$status" -ne 0 ]
  [[ "$output" == *"sib: spawn: unexpected failure (exit "*"): git worktree add -b "* ]] || false
  [[ "$output" != *"at line"* ]] || false
}

# --- the start check: would the agent stop at its trust dialog? ----------------
# Rules read off Claude Code 2.1.357 and Codex 0.179.0 running in each case.

claude_trusts() { printf '{"projects":{"%s":{"hasTrustDialogAccepted":true}}}\n' "$1" > "$HOME/.claude.json"; }
new_repo() {  # $1 dir, $2 origin url
  git init -q "$1"
  git -C "$1" -c user.name=t -c user.email=t@example.com commit -q --allow-empty -m init
  [ -z "${2:-}" ] || git -C "$1" remote add origin "$2"
}

@test "check claude: a trusted parent covers a folder; trust of the home folder covers nothing below it" {
  trust_setup
  home="$(cd "$HOME" && pwd -P)"
  claude_trusts "$home/other"; mkdir -p "$HOME/other/deep"
  run "$SIB" check "$HOME/other/deep"
  [ "$status" -eq 0 ]
  claude_trusts "$home"
  run "$SIB" check "$HOME/other"
  [ "$status" -eq 8 ]
  echo '{"projects":{}}' > "$HOME/.claude.json"
  run "$SIB" check "$HOME"
  [ "$status" -eq 8 ]
  [[ "$output" == *"never saves trust for the home folder"* ]] || false
  run "$SIB" check "$HOME/gone"
  [ "$status" -eq 8 ]
  [[ "$output" == *"no such folder"* ]]
}

@test "check: a linked worktree outside a trusted repository starts without a dialog, for both agents" {
  trust_setup
  new_repo "$HOME/repo"; git -C "$HOME/repo" worktree add -q --detach "$HOME/other/wt"
  repo="$(cd "$HOME/repo" && pwd -P)"
  claude_trusts "$repo"
  mkdir -p "$HOME/.codex"; printf '[projects."%s"]\ntrust_level = "trusted"\n' "$repo" > "$HOME/.codex/config.toml"
  run "$SIB" check "$HOME/other/wt"
  [ "$status" -eq 0 ]
  run "$SIB" check --codex "$HOME/other/wt"
  [ "$status" -eq 0 ]
}

@test "check codex: asks in an untrusted repository and where marked untrusted; not in a plain folder" {
  trust_setup
  mkdir -p "$HOME/.codex"; echo 'model = "m"' > "$HOME/.codex/config.toml"
  new_repo "$HOME/other/repo"
  other="$(cd "$HOME/other" && pwd -P)"
  run "$SIB" check --codex "$HOME/other"
  [ "$status" -eq 0 ]
  run "$SIB" check --codex "$HOME/other/repo"
  [ "$status" -eq 8 ]
  # a trusted parent folder does not cover a repository below it
  printf '[projects."%s"]\ntrust_level = "trusted"\n' "$other" > "$HOME/.codex/config.toml"
  run "$SIB" check --codex "$HOME/other/repo"
  [ "$status" -eq 8 ]
  printf '[projects."%s"] # x\ntrust_level = "untrusted" # no\n' "$other" > "$HOME/.codex/config.toml"
  run "$SIB" check --codex "$HOME/other"
  [ "$status" -eq 8 ]
  [[ "$output" == *"marked untrusted"* ]]
}

@test "check: a config that cannot be read is not a reason to refuse, and nothing is written" {
  trust_setup
  rm "$HOME/.claude.json"
  run "$SIB" check "$HOME/other"
  [ "$status" -eq 0 ]
  [ ! -e "$HOME/.claude.json" ]
  echo 'not json' > "$HOME/.claude.json"
  run "$SIB" check "$HOME/other"
  [ "$status" -eq 0 ]
  [ "$(cat "$HOME/.claude.json")" = "not json" ]
}

@test "a refused --worktree spawn leaves no worktree and no branch" {
  trust_setup
  new_repo "$HOME/other/repo"; cd "$HOME/other/repo"
  run "$SIB" spawn wt-no --worktree --role do -- "task"
  [ "$status" -eq 8 ]
  [ "$(git worktree list | wc -l | tr -d ' ')" = 1 ]
  ! git show-ref --verify --quiet refs/heads/sib/wt-no
}

@test "the start check covers a project MCP approval and the restricted Codex screen on screen" {
  export CMUX_STUB_SCREEN=$'New MCP server found in this project: x\n\n❯ Continue without using this MCP server\n\nenter to confirm · esc to reject'
  run "$SIB" spawn mcp-stuck --workdir "$WORKDIR" -- "do the thing"
  [ "$status" -eq 6 ]
  [[ "$output" == *"MCP approval dialog"* ]] || false
  ! grep -q "cmux send .*do the thing" "$CMUX_STUB_LOG" || false
  export CMUX_STUB_SCREEN=$'Opening will not change saved trust.\n\n› 1. Open restricted\n  2. Back'
  run "$SIB" blocked surface:5@workspace:6
  [ "$output" = $'surface:5@workspace:6\ttrust dialog' ]
}

@test "blocked: names a pane at a trust dialog, stays silent for an input box or a mere mention" {
  export CMUX_STUB_SCREEN=$' Do you trust this folder?\n\n ❯ No, exit\n   Yes, I trust this folder'
  run "$SIB" blocked surface:5@workspace:6 surface:7@workspace:8
  [ "$status" -eq 0 ]
  [ "$output" = $'surface:5@workspace:6\ttrust dialog\nsurface:7@workspace:8\ttrust dialog' ]
  export CMUX_STUB_SCREEN=$'Yes, I trust this folder is what it says'
  run "$SIB" blocked surface:5@workspace:6
  [ -z "$output" ]
  unset CMUX_STUB_SCREEN
  run "$SIB" blocked surface:5@workspace:6
  [ "$status" -eq 0 ]
  [ -z "$output" ]
}

# --- where: which local clone holds a repository -------------------------------

clones() {
  R="$BATS_TEST_TMPDIR/r"; mkdir -p "$R/old" "$R/work/deploy" "$R/other"
  new_repo "$R/old/proxy" git@git.example.com:Acme/proxy.git
  new_repo "$R/work/proxy" ssh://git@git.example.com:2222/acme/proxy.git
  new_repo "$R/work/deploy/apps" https://git.example.com/ops/apps
  new_repo "$R/other/proxy" https://git.example.com/someone/proxy.git
  git -C "$R/work/proxy" worktree add -q --detach "$R/work/a-proxy-wt"
  printf '# my clones\n%s\n%s acme ops\n%s\n' "$R/old" "$R/work" "$R/other" > "$SIB_CLONE_ROOTS_FILE"
}

@test "where: the root that lists the owner wins, whatever form names the repository" {
  clones
  for ref in acme/proxy Acme/Proxy#139 https://git.example.com/acme/proxy/pull/139 git@git.example.com:acme/proxy.git; do
    [ "$("$SIB" where "$ref" 2>/dev/null)" = "$R/work/proxy" ]
  done
  run "$SIB" where acme/proxy
  [[ "$output" == *"also a clone, not used: $R/old/proxy"* ]] || false
  [[ "$output" != *a-proxy-wt* ]] || false            # a linked worktree is not a clone
  [ "$("$SIB" where apps)" = "$R/work/deploy/apps" ]
  [ "$("$SIB" where --all acme/proxy 2>/dev/null)" = "$R/work/proxy"$'\n'"$R/old/proxy" ]
  printf '%s\n%s\n' "$R/old" "$R/work" > "$SIB_CLONE_ROOTS_FILE"   # no owners: the file's order
  [ "$("$SIB" where acme/proxy 2>/dev/null)" = "$R/old/proxy" ]
}

@test "where: a clone whose origin is the repository beats a fork that names it upstream" {
  clones
  new_repo "$R/work/aaa" git@git.example.com:me/proxy.git
  git -C "$R/work/aaa" remote add upstream git@git.example.com:acme/proxy.git
  [ "$("$SIB" where --all acme/proxy 2>/dev/null | head -1)" = "$R/work/proxy" ]
  [ "$("$SIB" where --all acme/proxy 2>/dev/null | tail -1)" = "$R/work/aaa" ]
}

@test "where: a bare name of several repositories is refused; a missing one gets its clone command" {
  clones
  run "$SIB" where proxy
  [ "$status" -eq 1 ]
  [[ "$output" == *"names several repositories"*"acme/proxy"*"someone/proxy"* ]] || false
  run "$SIB" where ops/missing
  [ "$status" -eq 1 ]
  [[ "$output" == *"git clone https://git.example.com/ops/missing.git $R/work/missing"* ]] || false
  [ ! -e "$R/work/missing" ]
  rm "$SIB_CLONE_ROOTS_FILE"
  run "$SIB" where acme/proxy
  [ "$status" -eq 1 ]
  [[ "$output" == *"$SIB_CLONE_ROOTS_FILE"* ]]
}

@test "--repo starts in the winning clone; a missing clone opens nothing" {
  clones
  run "$SIB" spawn by-repo --repo acme/proxy#139
  [ "$status" -eq 0 ]
  grep -qx "workdir=$R/work/proxy" "$STATE/by-repo.env"
  : > "$CMUX_STUB_LOG"
  run "$SIB" spawn by-repo2 --repo ops/missing
  [ "$status" -eq 1 ]
  ! grep -qE "new-pane|new-split|cmux send" "$CMUX_STUB_LOG" || false
  run "$SIB" spawn by-repo3 --repo acme/proxy --workdir "$WORKDIR"
  [ "$status" -eq 1 ]
}

@test "--check goes into the brief and the state file, and needs one line and a prompt" {
  CMUX_STUB_SCREEN="${CONTRACT_SCREEN/---comple/Check(fromsib):}" run "$SIB" spawn chk --new-workspace --workdir "$WORKDIR" --check 'grep -q "a=b" f && echo ok' -- "do the thing"
  [ "$status" -eq 0 ] || { echo "$output"; false; }
  grep -qxF 'check=grep -q "a=b" f && echo ok' "$STATE/chk.env"
  grep -qF 'Check (from sib): `grep -q "a=b" f && echo ok`' "$CMUX_STUB_LOG"
  run "$SIB" spawn chk2 --new-workspace --workdir "$WORKDIR" --check $'a\nb' -- "do it"
  [ "$status" -ne 0 ]
  run "$SIB" spawn chk3 --new-workspace --workdir "$WORKDIR" --check true
  [ "$status" -ne 0 ]
  [ ! -e "$STATE/chk2.env" ] && [ ! -e "$STATE/chk3.env" ]
}
