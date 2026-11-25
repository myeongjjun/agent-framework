# ADR-009: New-root tasks leave a card on the idea shelf when they close

- **Date**: 2026-11-25
- **Status**: Accepted
- **Deciders**: user (chose option B of the idea-shelf proposal, 2026-11-25), recorded by Claude
- **Supersedes**: none. **Amends**: ADR-004 (the desk closes finished sessions) with a close gate.
- **Amended by**: ADR-010 (a new-root task changes nothing; applied work never goes to the shelf).

## Context

The desk closes a session as soon as its completion review passes (ADR-004).
For a design or direction talk, the useful result is the open questions and
the options, not a commit. After the close, only `brief closed` keeps a resume
command, in a cache path, without a kind, a summary or the open questions.
The conversation itself can be resumed only while the agent keeps its
transcript (Claude Code: `cleanupPeriodDays`, default 30 days). So a direction
the user wants to come back to later is easy to lose.

The record must belong to the desk tool (L1), not to a lower-layer research
store, and the desk must bring cards back on its own, so a card is seen even
when the user forgets it.

## Decision

- A **new-root task** opens a new direction: design or direction talk, a first
  look at a new concept or tool, an idea raised on the spot, or a task whose
  main result is open questions. Fixing, implementing a set direction, cleanup
  and automatic panes are not new-root.
- **Card**: one markdown file per task at
  `~/.local/share/cmux/shelf/<YYMMDD>-<slug>.md` (`BRIEF_SHELF_DIR` overrides).
  Fields: title, state (`open|parked|adopted|dropped`), date, area, the user's
  first request, findings so far, open questions, next step, artifacts, resume
  command with the transcript retention date, and a 3-5 line restart brief that
  starts a new session from the card alone. A first-line HTML comment holds the
  tool's fields (session, agent, cwd, panel, offer count).
- **Writer**: the session, which knows the content. `brief shelve` writes or
  rewrites the session's card and fills cwd, session, resume command, first
  request and retention date. The report gets a line `kind: root`. When the
  user puts the task off, the session shelves it `--state parked` and reports
  `done-report: parked` instead of `not-ready` (`cmux/session-report.md`).
- **Close gate**: `brief done --verified` refuses to close a session that
  reported `kind: root` or `parked` (or that the desk marks with `--root`)
  unless its card exists with a restart brief. `--now` stays the user's escape.
  Closed records carry `kind: root` and the card path; `brief closed` marks them 🌱.
  `brief audit` treats `parked` like `ready`.
- **Reading**: `brief shelf` lists open and parked cards (numbers by shelving
  order, stable with `--all`); `brief shelf open <N>` resumes the transcript in
  a new workspace, or starts a new session from the restart brief with
  `sib spawn` when the transcript is gone; `brief shelf set <N> <state>`.
- **Resurfacing**: the desk offers one card when idle. `brief shelf pick
  [words]` enforces the limits: one offer a day, the same card once a week,
  order = retention date within 7 days, then words shared with today's work,
  then oldest; three unanswered offers park the card. The offer goes in a
  `## 선반` line of the desk document, never under `결정 필요`, so the core
  metric (decisions handed to the user) does not count it. The morning report
  carries `brief shelf --summary`; Monday adds the list. New placements check
  the shelf and pass a matching card's path in the brief.

## Alternatives Considered

| Alternative | Pros | Cons |
|-------------|------|------|
| A. Kind field on the closed record only | Smallest change | Cache path, no questions or summary, no restart after transcript expiry |
| B. Shelf card per task (chosen) | Solves forgetting directly; human-readable; works after transcript expiry | Changes the tool, the report rule and the desk |
| C. B plus a line in a daily note | Shows where the user already looks | Daily notes are a lower-layer routine; belongs in the local profile, not L1 |
| D. Keep new-root panes open in a hold group | No new data | Panes pile up; conflicts with closing idle sessions; lost on restart |

## Consequences

### Positive
- A direction survives its session: the card holds the questions and a restart brief.
- The desk brings ideas back without the user searching.
- Duplicate research is avoided when new work matches a card.

### Negative
- One more step before a new-root report; a missed `kind: root` relies on the desk's judgment (`--root`).
- Card state can drift if the user edits the file by hand; the tool reads the markdown lines, so hand edits of state are honored.

### Neutral
- Retention of transcripts is unchanged; extending `cleanupPeriodDays` is a settings change left to the user.

## Implementation Notes

- `cmux/brief`: `shelve`, `shelf`, `shelf open|set|pick`, `shelf --summary`; `ROOTS` cache marks panes that reported root/parked; `DONE_REPORT` accepts `parked` (audit rule v5).
- `cmux/brief-mod`: the desk pane parser reads `## 선반` and draws it in the Desk pane, not in the decision count.
- `agents/orch.md`: placing (`Kind: root`, card path), completion review step 6, cleanup candidates, morning step 7, The shelf.
- Tests: `tests/brief-shelf.bats`, `cmux/brief-mod/hooks/register.test.ts`.

## References

- [ADR-004](./2026-11-13-session-cleanup-self-report.md)
- [ADR-007](./2026-11-20-brief-report-desk-address.md)
