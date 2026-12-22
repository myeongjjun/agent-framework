#!/usr/bin/env bats
# guard-launchd-name.sh: `launchctl bootstrap|load` of a plist that launchd-name-lint
# flags is blocked before it runs; named jobs, ignore-listed jobs and every other
# command pass. Fake plists and hook input only: nothing is loaded.

setup() {
  HOOK="${BATS_TEST_DIRNAME}/../hooks/general/guard-launchd-name.sh"
  export HOME="$BATS_TEST_TMPDIR/home"
  unset XDG_CONFIG_HOME LAUNCHD_NAME_LINT_IGNORE LAUNCHD_NAME_GUARD
  # The hook finds the lint on PATH, as the deployed copy does.
  mkdir -p "$HOME/.local/bin" "$HOME/Library/LaunchAgents" "$HOME/src"
  ln -s "${BATS_TEST_DIRNAME}/../bin/launchd-name-lint" "$HOME/.local/bin/launchd-name-lint"
  export PATH="$HOME/.local/bin:$PATH"
  LA="$HOME/Library/LaunchAgents"
  job "$LA/com.example.web.plist" com.example.web /opt/homebrew/bin/node /srv/web/server.js
  job "$LA/com.example.ok.plist" com.example.ok "$HOME/.local/libexec/nightly-report"
  job "$LA/ai.vendor.gateway.plist" ai.vendor.gateway /bin/sh /x/wrapper.sh
  job "$HOME/src/com.example.copied.plist" com.example.copied /usr/bin/python3 x.py
  mkdir -p "$HOME/.config/launchd-name-lint"
  echo 'ai.vendor.*' > "$HOME/.config/launchd-name-lint/ignore"
}

job() {  # job <path> <label> <arg0> [args...]
  local path="$1" label="$2"; shift 2
  {
    printf '<?xml version="1.0" encoding="UTF-8"?>\n<plist version="1.0"><dict>\n'
    printf '<key>Label</key><string>%s</string>\n<key>ProgramArguments</key><array>\n' "$label"
    for a in "$@"; do printf '<string>%s</string>\n' "$a"; done
    printf '</array></dict></plist>\n'
  } > "$path"
}

run_hook() {  # run_hook <command> [tool_name]
  jq -n --arg t "${2:-Bash}" --arg c "$1" --arg d "$HOME" \
    '{tool_name:$t, cwd:$d, tool_input:{command:$c}}' | bash "$HOOK"
}

@test "architecture-launchd-job-named.R6 launchctl bootstrap of a node job is blocked, and the message gives the named-wrapper fix" {
  run run_hook 'launchctl bootstrap gui/$(id -u) ~/Library/LaunchAgents/com.example.web.plist'
  [ "$status" -eq 2 ]
  [[ "$output" == *"BLOCKED"* ]] || false
  [[ "$output" == *'com.example.web runs /opt/homebrew/bin/node, so Login Items shows it as "node"'* ]] || false
  [[ "$output" == *"launchd-job install <plist>"* ]] || false
  [[ "$output" == *"exec /opt/homebrew/bin/node"* ]] || false
  [[ "$output" == *"launchd-name-lint/ignore"* ]] || false
}

@test "architecture-launchd-job-named.R6 load forms are blocked: load -w, a path, \$HOME, a variable, a relative path, a directory, shell strings, Codex argv" {
  for c in \
    'launchctl load -w ~/Library/LaunchAgents/com.example.web.plist' \
    '/bin/launchctl bootstrap gui/501 "$HOME/Library/LaunchAgents/com.example.web.plist"' \
    'P=~/Library/LaunchAgents/com.example.web.plist; launchctl bootout gui/501/com.example.web; launchctl bootstrap gui/501 "$P"' \
    'cd ~/Library/LaunchAgents && launchctl bootstrap gui/$UID com.example.web.plist' \
    'launchctl bootstrap gui/501 ~/Library/LaunchAgents' \
    'bash -c "launchctl bootstrap gui/501 ~/Library/LaunchAgents/com.example.web.plist"' \
    $'plutil -lint x.plist\nlaunchctl bootstrap gui/501 ~/Library/LaunchAgents/com.example.web.plist 2>&1 | tail -1' \
    'cp src/com.example.copied.plist ~/Library/LaunchAgents/ && launchctl bootstrap gui/501 ~/Library/LaunchAgents/com.example.copied.plist'; do
    run run_hook "$c"
    [ "$status" -eq 2 ] || { echo "not blocked: $c"; return 1; }
  done
  run bash -c "jq -n --arg d '$HOME' '{tool_name:\"exec_command\", cwd:\$d, tool_input:{command:[\"bash\",\"-lc\",\"launchctl bootstrap gui/501 $LA/com.example.web.plist\"]}}' | bash '$HOOK'"
  [ "$status" -eq 2 ]
}

@test "a named job and an ignore-listed job load as before" {
  run run_hook 'launchctl bootout gui/501/com.example.ok; launchctl bootstrap gui/501 ~/Library/LaunchAgents/com.example.ok.plist'
  [ "$status" -eq 0 ]
  [ -z "$output" ]
  run run_hook 'launchctl bootstrap gui/501 ~/Library/LaunchAgents/ai.vendor.gateway.plist'
  [ "$status" -eq 0 ]
}

@test "other commands pass: other launchctl verbs, quoted text, launchd-job, lint, unknown paths, other tools" {
  for c in \
    'launchctl bootout gui/501/com.example.web' \
    'launchctl kickstart -k gui/501/com.example.web' \
    'launchctl print gui/501/com.example.web | head' \
    'launchctl list | grep example' \
    'git commit -m "launchctl bootstrap gui/501 ~/Library/LaunchAgents/com.example.web.plist"' \
    'grep -rn "launchctl load" ~/src' \
    'launchd-job install ~/Library/LaunchAgents/com.example.web.plist --name web-server' \
    'launchd-name-lint ~/Library/LaunchAgents/com.example.web.plist' \
    'launchctl bootstrap gui/501 "$tmp"' \
    'launchctl bootstrap gui/501 ~/Library/LaunchAgents/com.example.missing.plist' \
    'ls ~/Library/LaunchAgents'; do
    run run_hook "$c"
    [ "$status" -eq 0 ] || { echo "blocked: $c"; echo "$output"; return 1; }
  done
  run run_hook 'launchctl bootstrap gui/501 ~/Library/LaunchAgents/com.example.web.plist' Edit
  [ "$status" -eq 0 ]
}

@test "LAUNCHD_NAME_GUARD=off turns the guard off; a missing lint or bad input never blocks" {
  LAUNCHD_NAME_GUARD=off run run_hook 'launchctl bootstrap gui/501 ~/Library/LaunchAgents/com.example.web.plist'
  [ "$status" -eq 0 ]
  run bash -c "echo 'not json' | bash '$HOOK'"
  [ "$status" -eq 0 ]
  rm "$HOME/.local/bin/launchd-name-lint"
  PATH="/usr/bin:/bin" run run_hook 'launchctl bootstrap gui/501 ~/Library/LaunchAgents/com.example.web.plist'
  [ "$status" -eq 0 ]
}

@test "architecture-launchd-job-named.R8 loading a '# tcc:' script job outside an app bundle is blocked with the app fix" {
  printf '#!/bin/sh\n# tcc: camera\nexec /opt/homebrew/bin/uv run cam.py\n' > "$HOME/.local/bin/cam-relay"
  job "$LA/com.example.cam.plist" com.example.cam "$HOME/.local/bin/cam-relay"
  run run_hook 'launchctl bootstrap gui/501 ~/Library/LaunchAgents/com.example.cam.plist'
  [ "$status" -eq 2 ]
  [[ "$output" == *'needs "camera"'* ]] || false
  [[ "$output" == *'permission dialog shows "uv"'* ]] || false
  [[ "$output" == *"must not exec"* ]] || false
  [[ "$output" != *"so Login Items shows it as"* ]] || false
}
