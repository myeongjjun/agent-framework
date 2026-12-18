# Constraint: Per-User launchd Jobs Run Under Their Own Name

- **Category**: architecture
- **Severity**: High
- **Status**: Active
- **Scope**: every persona and layer that installs a per-user launchd job (LaunchAgent)
- **Created**: 2026-12-02
- **Last Verified**: 2026-12-18

## Description

macOS lists a legacy LaunchAgent in System Settings > General > Login Items &
Extensions by the file name of the job's executable (`Program`, or the first
item of `ProgramArguments`). A job that starts `/bin/bash script.sh` is shown
as an anonymous "bash", and all such jobs look the same. `bin/launchd-job
install` gives each job its own launcher file named after the job and points
the job at it, so the list shows that name. `bin/launchd-name-lint` is the one
check of which executable names are generic: the verify step, the install
tool, the morning note and the `guard-launchd-name.sh` hook all use it.

- **R1** An installer MUST register a per-user launchd job only with `launchd-job install`.
- **R4** An installer MUST NOT write a plist into `~/Library/LaunchAgents` or call `launchctl bootstrap` itself.
- **R2** A registered job MUST NOT use an interpreter, such as bash or python, as its executable file.
- **R3** `scripts/verify.sh` MUST run `launchd-name-lint` on macOS and exit non-zero when it reports a job.
- **R5** `launchd-name-lint` MUST skip a job whose Label matches a glob in its ignore file.
- **R6** The `guard-launchd-name.sh` hook MUST block `launchctl bootstrap` or `load` of a flagged plist.
- **R7** `launchd-job install` MUST use the `launchd-name-lint` check for a launcher name.
- **R8** When a job needs a privacy permission, it MUST run from a named app bundle that spawns it.

A privacy permission dialog (microphone, camera, screen recording) is a second
place a job's name shows. A job marks the need with a `# tcc: <permission>`
line in its executable script. `launchd-name-lint` flags such a job unless its
executable is inside `*.app/Contents/MacOS/`, and `--notes` lists each job whose
dialog would show a runner.

## Scope

- **Applies to**: installer scripts in every layer that create a per-user launchd job, and the jobs in `~/Library/LaunchAgents`
- **Excludes**: jobs that other software writes and rewrites itself. The user records each such Label glob in the launchd-name-lint ignore file (`~/.config/launchd-name-lint/ignore`), and `launchd-name-lint` skips it. A vendor job not listed there is still reported.

## Rationale

Jobs that each installer wrote by hand started an interpreter, so the Login
Items list showed several identical "bash" items from an unidentified
developer, and the user could not tell which job was which or whether one
was unknown software. The cause was the registration path, not one plist:
every installer built its own plist. One registration tool and one check
keep new jobs from bringing the anonymous items back. A session that loaded
a plist by hand without running the check brought two "node" items back, so
the check also runs as a hook before the plist is loaded.

A permission dialog names the process that launchd started, and the grant
goes to that process's code. A named wrapper that `exec`s a runner becomes
that runner, so a microphone dialog showed "uv", and the grant would cover
every job that uv starts. A launcher inside a named app bundle stays the
parent, so the dialog shows the app's name and the grant covers that app only.

## Verification

```bash
launchd-name-lint            # exit 1 lists each job that runs under a generic name
scripts/verify.sh            # exit 4 when that check fails
grep -rn "launchctl bootstrap\|Library/LaunchAgents" <repo>   # R1: only launchd-job, docs and --no-load callers
```

## Trace

| ID | Check |
|---|---|
| R1 | manual: review installers that create a launchd job |
| R2 | `tests/launchd-job.bats` |
| R3 | manual: `scripts/verify.sh` section 3 |
| R4 | manual: `grep` installers for direct plist writes or `launchctl bootstrap` calls |
| R5 | `tests/launchd-name-lint.bats` |
| R6 | `tests/guard-launchd-name.bats` |
| R7 | `tests/launchd-job.bats` |
| R8 | `tests/launchd-name-lint.bats`, `tests/guard-launchd-name.bats` |

## Exceptions

- **Never** for jobs that a persona's own installer creates.

## Examples

### Allowed

```bash
render_template > "$tmp" && launchd-job install "$tmp"
```

### Not Allowed

```bash
cat > ~/Library/LaunchAgents/com.example.widget.plist <<EOF  # ProgramArguments: /bin/bash run.sh
launchctl bootstrap "gui/$(id -u)" ~/Library/LaunchAgents/com.example.widget.plist
```
