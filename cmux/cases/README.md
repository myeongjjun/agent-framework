# Weekly agent cases

`brief cases` reads existing local traces and prints candidate cards. The desk
selects about five, checks the source excerpts, and saves a weekly note under
`Desk/cases/YYYY-Www.md` relative to `BRIEF_DESK_DIR`. The command never saves a
note, sends a message, advances a ledger cursor, reruns an audit, or calls a model.

## Run and test

Runtime uses Python 3.11+ and the standard library. The installed `brief` symlink
loads this package directly from its source tree; no package installation is
needed for that command. Development dependencies use uv:

```sh
uv sync --project cmux/cases
uv run --project cmux/cases pytest cmux/cases/tests
python3 cmux/brief cases --week
brief cases --day 2030-01-02 --format json
brief cases --week 2030-W01 --select widget-fix
brief cases --review-note /path/to/Desk/cases/2030-W01.md
```

For an existing cached pytest environment, use
`uv run --offline --no-project --with pytest pytest cmux/cases/tests`.
`--week` without a value means the current ISO week. Dates use local calendar
days, not the desk audit's 05:00 operational-day boundary. Output is Markdown by
default; JSON includes source locations, original evidence, IDs and warnings.
`--select` is repeatable; `--limit` truncates candidates, but does not curate them.
No candidates is a valid empty result. Missing or damaged source records produce
warnings; invalid arguments or alias files exit with code 2.

## Local configuration

Settings come from `~/.config/cmux/local.env`, with environment variables taking
precedence. These are literal values, never shell code. Machine paths and the
chosen weekday/time stay outside this repository.

| Setting | Meaning and default |
|---|---|
| `BRIEF_DESK_DIR` | Parent of `Desk/`; default `~/.local/share/cmux/desk` |
| `BRIEF_CASES_REVIEW` | Human-readable weekday/time; unset means undecided |
| `BRIEF_CASES_ALIASES` | Optional local JSON mapping verified slugs to titles/refs |
| `BRIEF_CASES_CACHE_DIR` | Existing ledger/closed/audit cache; default `~/.cache/cmux` |
| `BRIEF_CASES_AREAS` | Decision logs; default `~/.config/cmux/orch-areas.md` |
| `BRIEF_CASES_ROSTER` | Scout `## Log`; default `~/.config/cmux/orch-roster.md` |
| `BRIEF_SIB_STATE` | Existing slug filenames; default `~/.local/share/sib/state` |

Example alias file, after checking the original evidence:

```json
{"widget-fix": ["Widget fix", "Widget repair"]}
```

Use aliases only for verified names of the same work. Remove stale mappings
when a title or slug is reused for unrelated work. The collector does not infer
aliases from nearby timestamps, shared directories, commit mentions, or temporary
TODO numbers. Ambiguous titles stay unlinked. Explicit references in a line about
several cases may attach that evidence to each; this does not merge the cases.
The audit cache is joined by the exact panel and closure timestamp, not just its
title. A missing cache is unknown, never a passing audit.

## Weekly selection and review

The desk checks the configured review time on its first patrol after that time;
this feature does not install a timer. If the desk is stopped, preparation waits
for its next patrol. Preserve an existing weekly note and its judgments.

Choose about five cases using these four criteria:

1. The user corrected an action, or a later result reversed a decision.
2. The user's choice differed from the area lead's recommendation.
3. At least two steps followed without human intervention, such as note to
   placement to checked completion. A keyword signal alone does not prove this.
4. Include one ordinary completed case as a baseline when evidence supports it.

Signals are nominations, not conclusions. A desk reads the evidence and rewrites
the draft's seven fixed fields into short factual sentences: scene, trigger,
agents, judgment, changes, result, and user intervention. Keep the three levels:
brief summary and flow; folded decisions/reasons/reversals; folded original source
locations, ledger sequence, commits and audit evidence. Distinguish a worker's
claim, a desk's recorded verification, and an independent cached audit. Unknown
causes, chronology or intervention remain explicitly unknown.

Each card has editable marks:

```text
- 판정: 미판정
- 바꿀 것: 없음
- 영역 담당과 갈린 선택: 미확인
```

The user changes the judgment to `좋음`, `바꿀 것`, or `모르겠음` and writes the
specific requested change. The desk sends each requested change with `brief note`.
`--review-note` only prints safely quoted commands; it never sends them. Before
sending a command again, check whether that requested change already reached the
desk. An unsure judgment remains unsure; expand the evidence when helpful.

Mark lead disagreement `예`, `아니오`, or `미확인` only after checking the linked
recommendation and choice. Adjacent lead/user lines do not establish disagreement.
The two metrics are the judgment count (with three verdict subtotals), and the
confirmed disagreement count. The read-only summary also shows how many cards
remain unknown. Copy the summary to the note header after review; the tool does
not overwrite the note. Predictions and quizzes are outside this first version.

Original logs can contain sensitive local work details. Keep generated notes and
alias files in local storage, outside the shared repository.
