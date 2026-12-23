# Constraint: The Timeline App Follows Its Design Standard

- **Category**: code-style
- **Severity**: High
- **Status**: Active
- **Scope**: `agent-framework` repo only (NOT inherited by persona repos)
- **Created**: 2026-12-23
- **Last Verified**: 2026-12-23

## Description

The timeline app has one design standard, `cmux/timeline-app/DESIGN.md`, and
one check, `cmux/timeline-app/screen-check`. The check draws the page before
and after a change on the same made-up day and measures part of the standard.

- **R1** When a session is about to change the timeline app, it MUST first read `cmux/timeline-app/DESIGN.md`.
- **R2** When a change adds a fault that `screen-check` measures, the test suite MUST fail.
- **R3** When a session changed how the page looks, its done-report MUST name the `compare.html` it looked at.
- **R4** A session MUST NOT break or drop a design rule, or list a new known fault, without the user's word.
- **R5** When the user picks a new look, the same change MUST add the rule behind it to `DESIGN.md`.

## Scope

- **Applies to**: `cmux/office/timeline.html`, `cmux/timeline-app/`, `cmux/cases/src/cases/timeline.py`, `cmux/cases/src/cases/daily.py`, and the code in `cmux/brief` that serves them
- **Excludes**: a change that cannot alter the page, such as usage counting, from R3

## Rationale

Many sessions change this app, several on one day. Without a written standard
each one chose order, colours and words anew, and faults the user had to point
out came back in another place. The user wants whoever maintains the app to
handle its look the same way each time, and the look to keep getting better. A
standard that grows with each choice, and a check that keeps old faults out,
hold that across sessions and across agents.

## Verification

```bash
cmux/timeline-app/screen-check             # before and after pictures; exit 1 on a new fault
tests/run.sh tests/test_timeline_screens.py
```

## Trace

| ID | Check |
|---|---|
| R1 | manual: review the session's first reads |
| R2 | `tests/test_timeline_screens.py` |
| R3 | manual: read the done-report |
| R4 | manual: review diffs of `DESIGN.md` and `screen-known.txt` |
| R5 | manual: review the diff against the user's choice |

## Exceptions

- **Temporarily**: a fix for a page that does not load at all goes first; the check follows in the next change.

## Examples

### Allowed

A session moves a column, runs `screen-check`, looks at `compare.html`, removes
the fault it fixed from `screen-known.txt`, and names the pictures in its report.

### Not Allowed

A session adds a new colour for one state and lists the failing check as a known fault.
