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
no wrapper. Then `ProgramArguments[0]` is the script itself.

## Check

- When you write or change a plist, you MUST run `launchd-name-lint <plist>` on it.
- When `launchd-name-lint` reports a finding, you MUST fix it before `launchctl bootstrap`.

The `guard-launchd-name.sh` hook runs the same check before a shell command
runs `launchctl bootstrap` or `launchctl load`, and blocks a flagged plist.
It sees only paths in the command itself, so the rule above still holds.

`launchd-name-lint` with no argument checks all of `~/Library/LaunchAgents`.
A job that other software writes and rewrites itself is not ours to rename:
add its label glob to `~/.config/launchd-name-lint/ignore` instead.
