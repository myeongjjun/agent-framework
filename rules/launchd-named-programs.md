# LaunchAgents run a named executable (L1)

This rule applies to every session that creates or changes a launchd job:
a plist in `~/Library/LaunchAgents/`, or an install script that writes one.

## Why

System Settings → General → Login Items lists each LaunchAgent by the file
name of the executable it runs: `Program`, else `ProgramArguments[0]`. A job
registered as `sh -c ...`, `uv run ...` or `python3 x.py` shows up as "sh",
"uv" or "python3", and the user cannot tell what it is.

## What to do

- The executable MUST have a name that says what the job does.
- That executable MUST NOT be a shell, interpreter or runner such as `sh`, `uv`, `python3` or `node`.
- When the job needs an interpreter, the plist MUST point at a small named wrapper file.
- The wrapper SHOULD use the label's last part as its name, unless that part is itself generic.
- When the repo has an install script, the install script MUST create the wrapper too.

The wrapper is a `#!/bin/sh` file that `exec`s the real command, with a
comment that says why it exists:

```sh
#!/bin/sh
# launchd entry for com.example.notes-archive (monthly): moves old notes into the archive.
# A named file so that System Settings > Login Items shows "notes-archive" instead of "python3".
exec /opt/homebrew/bin/python3 /path/to/notes-archive.py "$@"
```

A script that has its own shebang line and a meaningful file name needs
no wrapper for Login Items. Then `ProgramArguments[0]` is the script itself.
Permission dialogs are different: see the next section.

## Jobs that need a privacy permission

A privacy permission dialog (microphone, camera, screen recording, files)
names the process that launchd started, and the grant goes to that
process's code. A wrapper that `exec`s a runner turns into that runner: the
dialog shows "uv", and every job that the runner starts shares the grant.
A script with its own shebang shows its interpreter, such as "python3".

- When a job needs a privacy permission, the plist MUST point at an executable inside a named app bundle.
- The app's launcher MUST start the real command as a child process and wait for it.
- The launcher MUST NOT `exec` the real command.
- The launcher MUST pass SIGTERM to the child, so that launchd can stop the job.
- The app's Info.plist MUST hold a usage description for each permission the job uses.
- When a wrapper or script needs a privacy permission, it MUST hold a `# tcc: <permission>` line.

The app is small: `Contents/Info.plist` (`CFBundleIdentifier`,
`CFBundleName`, `CFBundleExecutable`, `LSUIElement`, and a usage description
such as `NSMicrophoneUsageDescription`), and `Contents/MacOS/<job-name>`, a
compiled launcher that calls `posix_spawn` and `waitpid`. Sign it ad hoc with
`codesign --sign - --identifier <bundle id>`. The dialog then shows the app's
name, and the grant covers only that app. A rebuild changes the signature, so
macOS can ask again: rebuild the launcher only when it changes. The script it
starts can change freely.

## Check

- When you write or change a plist, you MUST run `launchd-name-lint <plist>` on it.
- When `launchd-name-lint` reports a finding, you MUST fix it before `launchctl bootstrap`.

`launchd-name-lint` also reports a job whose executable has a `# tcc:` line
and is not inside an app bundle. `launchd-name-lint --notes` lists, without
failing, each job whose permission dialog would show a runner.

The `guard-launchd-name.sh` hook runs the same check before a shell command
runs `launchctl bootstrap` or `launchctl load`, and blocks a flagged plist.
It sees only paths in the command itself, so the rule above still holds.

`launchd-name-lint` with no argument checks all of `~/Library/LaunchAgents`.
A job that other software writes and rewrites itself is not ours to rename:
add its label glob to `~/.config/launchd-name-lint/ignore` instead.
