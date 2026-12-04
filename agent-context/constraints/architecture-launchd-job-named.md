# Constraint: Per-User launchd Jobs Run Under Their Own Name

- **Category**: architecture
- **Severity**: High
- **Status**: Active
- **Scope**: every persona and layer that installs a per-user launchd job (LaunchAgent)
- **Created**: 2026-12-02
- **Last Verified**: 2026-12-04

## Description

macOS lists a legacy LaunchAgent in System Settings > General > Login Items &
Extensions by the file name of the job's executable (`Program`, or the first
item of `ProgramArguments`). A job that starts `/bin/bash script.sh` is shown
as an anonymous "bash", and all such jobs look the same. `bin/launchd-job
install` gives each job its own launcher file named after the job and points
the job at it, so the list shows that name.

- **R1** An installer MUST register a per-user launchd job only with `launchd-job install`.
- **R4** An installer MUST NOT write a plist into `~/Library/LaunchAgents` or call `launchctl bootstrap` itself.
- **R2** A registered job MUST NOT use an interpreter, such as bash or python, as its executable file.
- **R3** `scripts/verify.sh` MUST run `launchd-job check` on macOS and exit non-zero when the check reports a job.
- **R5** `launchd-job check` MUST skip a job whose Label matches a glob in the launchd-name-lint ignore file.

## Scope

- **Applies to**: installer scripts in every layer that create a per-user launchd job, and the jobs in `~/Library/LaunchAgents`
- **Excludes**: jobs that other software writes and rewrites itself. The user records each such Label glob in the launchd-name-lint ignore file (`~/.config/launchd-name-lint/ignore`), and `launchd-job check` skips it. A vendor job not listed there is still reported.

## Rationale

Jobs that each installer wrote by hand started an interpreter, so the Login
Items list showed several identical "bash" items from an unidentified
developer, and the user could not tell which job was which or whether one
was unknown software. The cause was the registration path, not one plist:
every installer built its own plist. One registration tool and one check
keep new jobs from bringing the anonymous items back.

## Verification

```bash
launchd-job check            # exit 1 lists each job that runs as an interpreter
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
| R5 | `tests/launchd-job.bats` |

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
