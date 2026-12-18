# ADR-012: The desk hands over during the day, and patrol does not wake it for its own changes

- **Date**: 2026-12-07
- **Status**: Accepted
- **Deciders**: user (chose the recommended option set after a measured research report, 2026-12-07), recorded by Claude
- **Supersedes**: none. **Amends**: ADR-003 (the desk is one conversation per day).

## Context

The desk (`orch`) re-reads its whole conversation on every model call.
A measured day of desk transcripts showed where the tokens went:

- Cache reads were almost all of the token count; each call re-read the
  full context, and the context only grew during the day.
- Cache writes were the larger part of the cost. Two kinds dominated: the
  morning brief growing the context with inputs needed only once
  (profiles, the previous document, the daily routine), and the first call
  after an idle hour, when the cold prompt cache was written again in full.
- Patrol woke the desk for changes it had caused itself: sessions it had
  just started, sessions it had closed after review, its own record
  changes. One patrol in five had no other row.
- A report read through the ledger during patrol arrived again as a message.

## Decision

1. **Quiet patrol rows.** `brief patrol` marks rows the desk caused as
   quiet: `new` for a session the desk started (sib spawner), `closed` with
   `verified`, record changes made from the desk pane (`by_desk`),
   `decision_closed`, `backlog_expired`, and the close of a previous desk
   pane. A queue of quiet rows alone does not wake the desk; the rows are
   kept and arrive with the next read. Notes and reports always wake
   (ADR-007 unchanged).
2. **Desk handover.** The desk is no longer one conversation per day.
   - `brief handover [--reason R] [-]` schedules a handover; stdin becomes
     the handover note. Morning step 9 schedules one with the morning
     report as the note.
   - On a patrol wake the tool hands over instead of messaging when a
     scheduled handover has settled (`BRIEF_HANDOVER_SETTLE_MIN`, default 3)
     or the desk has been idle past `BRIEF_HANDOVER_IDLE_MIN` (default 50,
     below the one-hour cache lifetime; 0 turns it off).
   - Amended 2026-12-18: `brief warm-compact` also checks the idle desk on its
     5-minute launchd clock. Patrol wakes the desk only when it has rows, so
     a quiet desk was never handed over. When the desk context is at least
     `BRIEF_HANDOVER_IDLE_TOKENS` (default 120000) and its last answer is
     `BRIEF_HANDOVER_IDLE_MIN` old, the tool hands over once per answer.
     The token floor keeps a fresh desk from a handover every hour.
     warm-compact never compacts the desk. A handover held until the cache
     cools logs one "missed" line.
   - It never hands over while the desk works or has unsent input.
   - The handover runs `morning-brief.sh --handover`: close the old desk
     pane, start a new desk through `sib spawn --agent orch` with
     `cmux/handover-brief.md`. No day stamp, no morning extensions.
   - The new desk follows "Handover start": `brief patrol --read`,
     `brief handover --show` (note + top of the desk document), then patrol.
   - State lives in the desk document; the note holds only what the
     document and `brief decisions` do not.
3. **Fewer calls per patrol.** The desk does not re-run `brief sessions`
   after a read when the rows carry the facts, and does not read the
   ledger on patrol.
4. **Measurement.** `brief desk-usage [--day D | --days N] [--json]` reports
   per-day desk calls, cache read/write, output, a list-price estimate,
   trigger kinds, maximum context, cold rewrites and handovers, so each
   change can be compared with a baseline.

## Alternatives Considered

| Alternative | Pros | Cons |
|-------------|------|------|
| Cheaper model for the desk | Large cost cut, one-line change | Same tokens; desk judgment quality at risk; the user keeps top models for judgment roles |
| Small-context patrol worker | Patrol triage on a small context | Two writers of the desk document; a second control loop beside the desk; most patrol tokens were real desk work anyway |
| Morning digest command | Smaller morning context | Overlaps with handover; deferred until handover is measured |
| Trim the desk's base context (skills, MCP listings) | Smaller every call | Needs launcher options still unverified; deferred |
| Keep one desk per day | No pane change during the day | Context and cold-cache cost keep growing with the day |

## Consequences

### Positive
- Calls after the morning run on a small context instead of the grown one.
- An idle desk restarts small instead of rewriting a cold full context.
- Self-caused changes no longer cost a desk turn.
- Before/after effects are measured with one command.

### Negative
- The desk pane changes during the day.
- Nuance said only in the old conversation is lost unless the desk wrote it
  into the desk document or the note.

### Neutral
- The one control path holds: the new desk starts through sib, as in the
  morning, and the old desk pane is closed the way the morning launcher
  already closes the previous desk.
- Unread messages the old desk sent are retired on the new desk's first
  read, as at the daily switch.

## References

- [ADR-003](./2026-11-13-cmux-session-desk-l1.md) — desk in L1 (amended)
- [ADR-007](./2026-11-20-brief-report-desk-address.md) — reports reach the desk at send time
- `cmux/brief` (`quiet_event`, `handover_due`, `start_handover`, `handover_cmd`, `desk_usage`,
  `desk_idle_handover` in `warm_compact`),
  `cmux/morning-brief.sh --handover`, `cmux/handover-brief.md`, `agents/orch.md` (Patrol, Morning step 9, Handover)
- Tests: `tests/brief-patrol-quiet.bats`, `tests/morning-brief.bats`, `tests/brief-warm-compact.bats`
