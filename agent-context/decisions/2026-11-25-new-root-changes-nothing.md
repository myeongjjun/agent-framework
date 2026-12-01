# ADR-011: A new-root task changes nothing; applied work never goes to the shelf

- **Date**: 2026-11-25
- **Status**: Accepted
- **Deciders**: user (confirmed the narrowed criterion and a 60-minute quiet time, 2026-11-25), recorded by Claude
- **Supersedes**: none. **Amends**: ADR-010 (idea shelf) — the new-root definition and the close gate.

## Context

On the day ADR-010 shipped, the desk closed a live session as new-root.
The desk had placed it as research ("investigate and propose, do not push").
In its pane the user then approved applying the proposal. The session committed
and pushed several changes, then asked the user a follow-up question. The desk
judged the task "direction talk" from the original brief. It told the session to
write a card and to move the unanswered question into the card. The session
reported `kind: root`, and the desk closed the pane about ten minutes after the
user's last input.

Three gaps in ADR-010 allowed this:

1. The definition was by topic ("design or direction talk", "a task whose main
   result is open questions"), "when unsure, shelve" leaned toward the shelf,
   and the desk could judge a running session new-root on its own (`--root`).
2. A question waiting for the user, once copied into the card, no longer showed
   as a pending question, and the gate only checked that a card existed.
3. Neither the gate nor the definition looked at whether the work was applied
   or whether the user had just been using the pane.

## Decision

- **Definition**: a new-root task changes nothing; its result is proposals and
  open questions only. A task whose session committed, pushed or applied edits,
  or that the user told to apply, is ordinary work, even when it was placed
  with `Kind: root`. When unsure, the session reports `kind: work` and writes
  no card.
- **Who decides**: only the session's own report (`kind: root` or `parked`).
  The desk does not tell a running session that its task is new-root; the
  `--root` flag of `brief done` is removed.
- **Pending questions**: a question the user has not answered stays in the
  report's `running` line. It is never moved into a card to make a task closable.
- **Tool gates** (`brief done --verified` on a root or parked report, in order):
  - G1: the session's transcript holds a `git commit` or `git push` → refuse
    (applied work). `brief shelve` refuses such a session as well.
  - G2: the report's `running` line is anything other than none → refuse.
  - G3: the user typed into that pane within the last 60 minutes → refuse
    (not for `parked`: the user put it off in that pane).
  - The ADR-010 card check (card with a restart brief) stays.
- The done-request text and `cmux/session-report.md` carry the same criterion.

## Alternatives Considered

| Alternative | Pros | Cons |
|-------------|------|------|
| Keep the definition, add only the tool gates | Smaller change | The desk and sessions still lean toward the shelf; the tool catches it late |
| Block every close (work too) while `running` names a pending question | One rule for all sessions | Changes ADR-004 for all work; most past `ready` reports list a pending decision the desk takes over |
| Quiet time of 30 minutes | Design talks close sooner | User chose 60 minutes |

## Consequences

### Positive
- A session the user just used, or whose work was applied, cannot be shelved and closed.
- The decision rests on facts the tool reads (transcript commands, report lines, input time), not on the desk's reading of the topic.

### Negative
- A design talk that committed a note (for example a proposal file) counts as applied work and gets no card.
- A root session closes at least 60 minutes after the user's last input; the desk retries on patrol.
- A `git commit` or `git push` written inside a quoted string in a command still counts as applied.

### Neutral
- Closed records and cards written before this change are unchanged; old root marks without a state are read as `ready` with nothing running.

## References

- [ADR-010](./2026-11-25-idea-shelf-new-root-tasks.md)
- `cmux/brief` (`applied`, `report_running`, `shelf_gate`, `shelve`), `cmux/session-report.md`, `agents/orch.md` (completion review step 6)
- `tests/brief-shelf.bats` (replay of the case above)
