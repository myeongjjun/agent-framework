#!/usr/bin/env bats
# launchd-name-lint: a LaunchAgent whose executable is a generic command (sh, uv,
# python3, ...) shows up under that name in System Settings > Login Items.
# The morning extension hands such jobs to the desk once per distinct list.

LINT="$BATS_TEST_DIRNAME/../bin/launchd-name-lint"
MORNING="$BATS_TEST_DIRNAME/../cmux/morning-launchd-names.sh"

setup() {
  export HOME="$BATS_TEST_TMPDIR/home"
  unset XDG_CONFIG_HOME XDG_DATA_HOME LAUNCHD_NAME_LINT_IGNORE
  LA="$HOME/Library/LaunchAgents"
  mkdir -p "$LA"
}

# job <label> <arg0> [args...] — a LaunchAgent with ProgramArguments.
job() {
  local label="$1"; shift
  {
    printf '<?xml version="1.0" encoding="UTF-8"?>\n<plist version="1.0"><dict>\n'
    printf '<key>Label</key><string>%s</string>\n<key>ProgramArguments</key><array>\n' "$label"
    for a in "$@"; do printf '<string>%s</string>\n' "$(sed 's/&/\&amp;/g; s/</\&lt;/g' <<< "$a")"; done
    printf '</array></dict></plist>\n'
  } > "$LA/$label.plist"
}

@test "generic executables are found: shell, uv, python3, versioned python, node, env" {
  job com.example.dash /bin/sh -c 'cd /x && ./serve'
  job com.example.receiver /opt/homebrew/bin/uv run --project /x serve
  job com.example.status /usr/bin/python3 -I -c 'print(1)'
  job com.example.py312 /opt/homebrew/bin/python3.12 x.py
  job com.example.web /opt/homebrew/bin/node server.js
  job com.example.envy /usr/bin/env python3 x.py
  job com.example.node22 /opt/homebrew/opt/node@22/bin/node22 server.js
  run "$LINT"
  [ "$status" -eq 1 ]
  for l in dash receiver status py312 web envy node22; do
    [[ "$output" == *"com.example.$l shows as"* ]] || false
  done
  [[ "$output" == *'com.example.receiver shows as "uv"'* ]] || false
  [[ "$output" == *'com.example.py312 shows as "python3.12"'* ]] || false
}

@test "a named wrapper or a named script passes" {
  mkdir -p "$HOME/bin"
  printf '#!/bin/sh\nexec uv run serve\n' > "$HOME/bin/report-receiver"
  job com.example.receiver "$HOME/bin/report-receiver"
  job com.example.status "$HOME/.local/bin/status-server" /srv 8080
  run "$LINT"
  [ "$status" -eq 0 ]
  [ "$output" = "launchd-name-lint: ok" ]
}

@test "Program wins over ProgramArguments[0], as launchd runs it" {
  cat > "$LA/com.example.prog.plist" <<'EOF'
<?xml version="1.0" encoding="UTF-8"?>
<plist version="1.0"><dict><key>Label</key><string>com.example.prog</string>
<key>Program</key><string>/bin/bash</string>
<key>ProgramArguments</key><array><string>nightly-backup</string><string>-x</string></array>
</dict></plist>
EOF
  run "$LINT"
  [ "$status" -eq 1 ]
  [[ "$output" == *'com.example.prog shows as "bash"'* ]] || false
}

@test "architecture-launchd-job-named.R5 ignored labels, backups and empty placeholder plists stay quiet" {
  job ai.vendor.gateway /bin/sh /x/wrapper.sh
  job com.example.ok /usr/local/bin/nightly-report
  cp "$LA/ai.vendor.gateway.plist" "$LA/ai.vendor.gateway.plist.reconcile.bak"
  printf '<?xml version="1.0"?>\n<plist version="1.0"><dict/></plist>\n' > "$LA/com.vendor.placeholder.plist"
  mkdir -p "$HOME/.config/launchd-name-lint"
  printf '# vendor jobs\nai.vendor.*   # rewrites its own plist\n' > "$HOME/.config/launchd-name-lint/ignore"
  run "$LINT"
  [ "$status" -eq 0 ]

  rm "$HOME/.config/launchd-name-lint/ignore"
  run "$LINT"
  [ "$status" -eq 1 ]
  [[ "$output" == *"ai.vendor.gateway"* ]] || false
  [[ "$output" != *".bak"* ]] || false
}

@test "a plist expat rejects but launchd accepts (-- in a comment) is still read" {
  command -v plutil >/dev/null || skip "plutil (macOS) not available"
  cat > "$LA/com.example.mic.plist" <<'EOF'
<?xml version="1.0" encoding="UTF-8"?>
<!-- run as: tool --bg --port=8443 -->
<plist version="1.0"><dict><key>Label</key><string>com.example.mic</string>
<key>ProgramArguments</key><array><string>/opt/homebrew/bin/uv</string><string>run</string></array>
</dict></plist>
EOF
  run "$LINT"
  [ "$status" -eq 1 ]
  [[ "$output" == *'com.example.mic shows as "uv"'* ]] || false
}

@test "explicit paths, JSON output, unreadable file exits 2" {
  job com.example.one /bin/zsh -c true
  run "$LINT" --json "$LA/com.example.one.plist"
  [ "$status" -eq 1 ]
  [ "$(jq -r '.findings[0].shown_as' <<< "$output")" = zsh ]
  [ "$(jq -r '.findings[0].label' <<< "$output")" = com.example.one ]

  printf 'not a plist' > "$BATS_TEST_TMPDIR/broken.plist"
  run "$LINT" "$BATS_TEST_TMPDIR/broken.plist"
  [ "$status" -eq 2 ]
  [[ "$output" == *"cannot read plist"* ]] || false
}

@test "no LaunchAgents folder is a clean run" {
  rm -rf "$LA"
  run "$LINT" --quiet
  [ "$status" -eq 0 ]
  [ -z "$output" ]
}

@test "morning: a new list is noted to the desk once; unchanged stays quiet; clean resets" {
  stub="$BATS_TEST_TMPDIR/brief"
  printf '#!/bin/sh\nprintf "%%s\\n" "$*" >> "%s/notes"\n' "$BATS_TEST_TMPDIR" > "$stub"
  chmod +x "$stub"
  export LAUNCHD_NAMES_LINT="$LINT" LAUNCHD_NAMES_BRIEF="$stub"
  job com.example.dash /bin/sh -c serve

  run bash "$MORNING"
  [ "$status" -eq 0 ]
  [ "$(wc -l < "$BATS_TEST_TMPDIR/notes")" -eq 1 ]
  grep -q 'com.example.dash → "sh"' "$BATS_TEST_TMPDIR/notes"
  grep -q 'launchd-named-programs.md' "$BATS_TEST_TMPDIR/notes"

  bash "$MORNING"
  [ "$(wc -l < "$BATS_TEST_TMPDIR/notes")" -eq 1 ]

  job com.example.web /opt/homebrew/bin/node s.js
  bash "$MORNING"
  [ "$(wc -l < "$BATS_TEST_TMPDIR/notes")" -eq 2 ]
  tail -1 "$BATS_TEST_TMPDIR/notes" | grep -q 'com.example.web → "node"'

  # Fixed: the record clears, so a later regression is noted again.
  rm "$LA"/*.plist
  bash "$MORNING"
  job com.example.dash /bin/sh -c serve
  bash "$MORNING"
  [ "$(wc -l < "$BATS_TEST_TMPDIR/notes")" -eq 3 ]
}

@test "morning: a failing brief note is retried next run" {
  export LAUNCHD_NAMES_LINT="$LINT" LAUNCHD_NAMES_BRIEF=/usr/bin/false
  job com.example.dash /bin/sh -c serve
  run bash "$MORNING"
  [ "$status" -eq 0 ]
  [ ! -s "$HOME/.local/share/cmux/launchd-names/notified" ]
}

@test "architecture-launchd-job-named.R8 a '# tcc:' script outside an app bundle is a finding; inside one it passes" {
  mkdir -p "$HOME/bin" "$HOME/Applications/Mic Relay.app/Contents/MacOS"
  printf '#!/bin/sh\n# tcc: microphone\nexec /opt/homebrew/bin/uv run relay.py\n' > "$HOME/bin/mic-relay"
  job com.example.mic-relay "$HOME/bin/mic-relay"
  run "$LINT"
  [ "$status" -eq 1 ]
  [[ "$output" == *'com.example.mic-relay needs "microphone" and its permission dialog shows "uv"'* ]] || false
  run "$LINT" --json
  [ "$(jq -r '.findings[0].kind' <<< "$output")" = tcc ]
  [ "$(jq -r '.findings[0].tcc' <<< "$output")" = microphone ]

  # The plist points at the app's launcher; the marked script is its child, not the job's executable.
  printf '#!/bin/sh\n# tcc: microphone\nexec "$HOME/bin/mic-relay"\n' > "$HOME/Applications/Mic Relay.app/Contents/MacOS/mic-relay"
  job com.example.mic-relay "$HOME/Applications/Mic Relay.app/Contents/MacOS/mic-relay"
  run "$LINT"
  [ "$status" -eq 0 ]
}

@test "--notes names the runner a permission dialog would show, without failing" {
  mkdir -p "$HOME/bin"
  printf '#!/bin/sh\n# exec python3 is only a comment here\nexec /opt/homebrew/bin/uv run serve "$@"\n' > "$HOME/bin/report-receiver"
  printf '#!/usr/bin/env -S python3 -I\nprint(1)\n' > "$HOME/bin/status-server"
  printf '#!/bin/sh\nexec env FOO=1 ./.venv/bin/python -m api\n' > "$HOME/bin/board"
  printf '#!/bin/sh\nexec open https://example.invalid\n' > "$HOME/bin/board-open"
  printf '#!/bin/sh\nexec "$HOME/bin/real-tool" "$@"\n' > "$HOME/bin/named-tool"
  for n in report-receiver status-server board board-open named-tool; do job "com.example.$n" "$HOME/bin/$n"; done
  run "$LINT" --notes
  [ "$status" -eq 0 ]
  [[ "$output" == *'com.example.report-receiver: a permission dialog would show "uv"'* ]] || false
  [[ "$output" == *'com.example.status-server: a permission dialog would show "python3"'* ]] || false
  [[ "$output" == *'com.example.board: a permission dialog would show "python"'* ]] || false
  [[ "$output" != *"com.example.board-open"* ]] || false
  [[ "$output" != *"com.example.named-tool"* ]] || false
  [[ "$output" == *"launchd-name-lint: ok"* ]] || false

  run "$LINT"
  [ "$output" = "launchd-name-lint: ok" ]
  run "$LINT" --json --notes
  [ "$(jq -r '.notes | length' <<< "$output")" = 3 ]
  run "$LINT" --json
  [ "$(jq -r 'has("notes")' <<< "$output")" = false ]
}
