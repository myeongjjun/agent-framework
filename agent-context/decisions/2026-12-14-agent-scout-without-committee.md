# ADR-013: agent-scout proposes with one seat; the agent committee is removed

- **Date**: 2026-12-14
- **Status**: Accepted
- **Deciders**: user (decided in the session pane, 2026-12-14), recorded by Claude
- **Supersedes**: none. **Amends**: ADR-009 (the pane root stays in the sib allowlist; the old `/tmp` root migration is removed).

## Context

`agent-scout` found and judged agents through a committee: several proposer members on
different models, a quorum with a vote round, a blind judge, an approval line of evaluate
seats, a member review, and a status board. A restructure cut evaluation to one round, but
kept the committee.

The user judged the cost against the result. Committee review used many tokens over many
rounds and still approved a draft that refused the user's ordered edit on its first use. The
user's goal is a process that adds the fewest agents needed, with efficient token use. Without
a committee, a rule that forbids a single proposer has no purpose.

## Decision

1. **Removed:** the meeting (`convene`/`quorum`), the vote round, the judge's grading and
   holds, `review`, `reject`, `handoff`, `board`, `measure <member>|judge`, and the form and
   safety evaluate seats. The member definitions, the committee config section, the roster
   `## Committee` section and the office view's meeting rooms, archive and committee
   department are also removed.
2. **Proposal:** one propose seat runs `agent-scout propose` every 7 days and names at most 3
   candidates, each with evidence and the lightest form that does the job. The desk lists them
   under `결정 필요`. The user picks; nothing votes.
3. **Gate for a new agent:** the replay seat plays the draft on scenes the desk wrote from the
   user's own words (`agent-scout evaluate`). A pass and the user's yes after `report`
   (`install --user-approved`) are both required.
4. **Kept:** `scan`, `new`, `check`, `report`, `scene`, `install`, `trial`, `log`, `reform`,
   `measure <role>|desk|lead` (its `--judge` grader stays, set in `## Judge`), `roster`.
5. **Config:** `~/.config/cmux/agent-scout.md` (seed `cmux/seeds/agent-scout.md`) replaces the
   committee config: `## Seats` (propose, replay), scan window, schedule, judge, panes, layers,
   kinds.
6. **Rules withdrawn:** no single proposer, a standing committee, and the approval line of
   evaluate seats.

## Alternatives Considered

| Alternative | Pros | Cons |
|-------------|------|------|
| Keep the restructured committee | Cross-model check on proposals | The token cost and the approval of a draft that failed on first use remain |
| Remove the meeting only, keep three evaluate seats | Form and safety review stay | Reviews read a draft, not the user's words; they added rules, not passes |
| Remove the replay seat too; gate on the user's OK only | Fewest tokens | The user loses a cheap test against their own words before deciding |

## Consequences

### Positive
- One model call per week for proposals and one per evaluation, instead of several rounds.
- The test standard is the user's own words, not a draft review.
- Fewer definitions, config sections and code paths (`bin/agent-scout` lost about a third).

### Negative
- No cross-model check on proposals. The user filters them; a proposer that keeps proposing
  useless candidates is replaced by one config line.
- Records from the committee (`quorum-*`, old-shape `eval-*`) stay on disk as history; only
  `report` still reads an old evaluation.

## Measure

Count the files that name the committee outside history (`git grep -il committee` in the L1
and L2 repos, ADRs and changelogs excluded). Lower is better. Revert: the commits of this change.
