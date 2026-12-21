#!/usr/bin/env bats
# launchd-job — jobs are registered under their own name, never an interpreter's.

setup() {
  TOOL="${BATS_TEST_DIRNAME}/../bin/launchd-job"
  T="$(mktemp -d)"
  export LAUNCHD_JOB_AGENTS="$T/agents" LAUNCHD_JOB_LAUNCHERS="$T/launchers"
  mkdir -p "$T/agents" "$T/src"
  cat > "$T/src/job.plist" <<'EOF'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
  <key>Label</key><string>com.example.widget.nightly</string>
  <key>ProgramArguments</key><array><string>/bin/bash</string><string>/opt/widget/run it.sh</string><string>nightly</string></array>
  <key>StartCalendarInterval</key><dict><key>Hour</key><integer>3</integer></dict>
</dict></plist>
EOF
}

teardown() {
  rm -rf "$T"
}

exe_of() {  # exe_of <plist>
  python3 -I -c 'import plistlib,sys; print(plistlib.load(open(sys.argv[1],"rb"))["ProgramArguments"])' "$1"
}

@test "install writes a launcher named after the label and points the job at it" {
  run python3 -I "$TOOL" install "$T/src/job.plist" --no-load
  [ "$status" -eq 0 ]
  [[ "$output" == "installed com.example.widget.nightly as example.widget.nightly (not loaded)" ]] || false
  launcher="$T/launchers/example.widget.nightly"
  [ -x "$launcher" ]
  grep -qF "exec /bin/bash '/opt/widget/run it.sh' nightly \"\$@\"" "$launcher"
  run exe_of "$T/agents/com.example.widget.nightly.plist"
  [[ "$output" == "['$launcher']" ]] || false
  grep -q StartCalendarInterval "$T/agents/com.example.widget.nightly.plist"
}

@test "the launcher runs the original argv" {
  printf '#!/bin/sh\necho "ran $*"\n' > "$T/src/run.sh"; chmod +x "$T/src/run.sh"
  sed "s|/opt/widget/run it.sh|$T/src/run.sh|" "$T/src/job.plist" > "$T/src/job2.plist"
  python3 -I "$TOOL" install "$T/src/job2.plist" --no-load
  run "$T/launchers/example.widget.nightly"
  [ "$output" = "ran nightly" ]
}

@test "--name sets the shown name; a second install with no change says unchanged" {
  python3 -I "$TOOL" install "$T/src/job.plist" --name widget-nightly --no-load
  [ -x "$T/launchers/widget-nightly" ]
  run python3 -I "$TOOL" install "$T/src/job.plist" --name widget-nightly --no-load
  [[ "$output" == unchanged* ]]
}

@test "install refuses an interpreter as the name" {
  run python3 -I "$TOOL" install "$T/src/job.plist" --name bash --no-load
  [ "$status" -eq 2 ]
  [ ! -e "$T/agents/com.example.widget.nightly.plist" ]
}

@test "--dry-run writes nothing" {
  run python3 -I "$TOOL" install "$T/src/job.plist" --dry-run
  [ "$status" -eq 0 ]
  [ -z "$(ls "$T/agents")" ]
  [ ! -d "$T/launchers" ]
}

@test "architecture-launchd-job-named.R2 launchd-name-lint flags a raw interpreter job and passes one installed by the tool" {
  LINT="${BATS_TEST_DIRNAME}/../bin/launchd-name-lint"
  cp "$T/src/job.plist" "$T/agents/com.example.raw.plist"
  LAUNCHD_NAME_LINT_IGNORE="$T/none" run python3 -I "$LINT" "$T/agents"
  [ "$status" -eq 1 ]
  [[ "$output" == *'com.example.widget.nightly shows as "bash"'* ]] || false
  rm "$T/agents/com.example.raw.plist"
  python3 -I "$TOOL" install "$T/src/job.plist" --no-load
  LAUNCHD_NAME_LINT_IGNORE="$T/none" run python3 -I "$LINT" "$T/agents"
  [ "$status" -eq 0 ]
}

@test "architecture-launchd-job-named.R7 install refuses a versioned interpreter name, using launchd-name-lint's check" {
  run python3 -I "$TOOL" install "$T/src/job.plist" --name node22 --no-load
  [ "$status" -eq 2 ]
  [[ "$output" == *"not a generic command name"* ]] || false
}

@test "uninstall removes the plist and the launcher" {
  python3 -I "$TOOL" install "$T/src/job.plist" --no-load
  PATH="$T/stub:$PATH"; mkdir -p "$T/stub"; printf '#!/bin/sh\nexit 0\n' > "$T/stub/launchctl"; chmod +x "$T/stub/launchctl"
  run python3 -I "$TOOL" uninstall com.example.widget.nightly
  [ "$status" -eq 0 ]
  [ ! -e "$T/agents/com.example.widget.nightly.plist" ]
  [ ! -e "$T/launchers/example.widget.nightly" ]
}

fake_launchctl() {  # fake_launchctl <print-exit>: log every call to $T/calls
  mkdir -p "$T/stub"
  printf '#!/bin/sh\necho "$*" >> "%s/calls"\n[ "$1" = print ] && exit %s\nexit 0\n' "$T" "$1" > "$T/stub/launchctl"
  chmod +x "$T/stub/launchctl"
  PATH="$T/stub:$PATH"
}

stamp() {  # stamp <file>...: size, mtime in ns and sha of each file
  python3 -I -c 'import hashlib,os,sys
for p in sys.argv[1:]: print(p, os.stat(p).st_mtime_ns, hashlib.sha256(open(p,"rb").read()).hexdigest())' "$@"
}

@test "a second install with the same input rewrites nothing and does not reload; a changed input does" {
  fake_launchctl 0
  plist="$T/agents/com.example.widget.nightly.plist" launcher="$T/launchers/example.widget.nightly"
  python3 -I "$TOOL" install "$T/src/job.plist"
  grep -q '^bootstrap ' "$T/calls"
  touch -t 202001010000 "$plist" "$launcher"
  before="$(stamp "$plist" "$launcher")"
  : > "$T/calls"
  run python3 -I "$TOOL" install "$T/src/job.plist"
  [ "$status" -eq 0 ]
  [[ "$output" == "unchanged com.example.widget.nightly as example.widget.nightly" ]] || false
  [ "$(stamp "$plist" "$launcher")" = "$before" ]
  [ -z "$(grep -E '^(bootout|bootstrap) ' "$T/calls")" ]
  run python3 -I "$TOOL" install "$T/src/job.plist" --no-load
  [[ "$output" == unchanged* ]] || false
  [ "$(stamp "$plist" "$launcher")" = "$before" ]

  sed 's|<integer>3</integer>|<integer>4</integer>|' "$T/src/job.plist" > "$T/src/job4.plist"
  : > "$T/calls"
  run python3 -I "$TOOL" install "$T/src/job4.plist"
  [[ "$output" == updated* ]] || false
  [ "$(stamp "$plist" "$launcher")" != "$before" ]
  grep -q '<integer>4</integer>' "$plist"
  grep -q '^bootout ' "$T/calls"
  grep -q '^bootstrap ' "$T/calls"
}

@test "an unchanged job that is not loaded is bootstrapped without a bootout" {
  python3 -I "$TOOL" install "$T/src/job.plist" --no-load
  fake_launchctl 113
  run python3 -I "$TOOL" install "$T/src/job.plist"
  [[ "$output" == unchanged* ]] || false
  grep -q '^bootstrap ' "$T/calls"
  [ -z "$(grep '^bootout ' "$T/calls")" ]
}
