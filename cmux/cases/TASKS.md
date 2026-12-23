# Task pages

`brief task <slug>` prints one page about one task. It joins records that other tools
already write, changes nothing, and calls no model.

```sh
brief task                       # tasks of the last 3 days, and requests no task took
brief task widget-fix            # one page; a unique prefix of the name is enough
brief task widget-fix --full     # with the original brief, reports and desk notes
brief task --save                # refresh the local text copies (the morning run does this)
brief task --measure 2030-01-01 2030-01-07   # link rates of the tasks closed in a period
uv run --offline --no-project --with pytest pytest cmux/cases/tests
```

The office window (`brief tree --popup`) opens the same pages under 작업 기록.

## What the page shows

First, what the user has to understand:

| Part | Comes from |
|---|---|
| 내가 정한 것 | dialog picks with their options, and `by:user` decision lines |
| 나 대신 정해진 것 | `by:lead`, `by:desk` and `by:session` lines and the commits, each with a way to undo it |
| 확인되지 않은 것 | what the closing review marks as the session's claim, and reports no review followed |
| 내가 볼 차례인 것 | open question records of the task, and a question left when its pane was parked |

Then the evidence: 의도 → 스펙 → 구현 → 머지 → 검증. Verification has three parts:
checks before the merge, the desk's review of the report, and the evaluation after the
merge (`Measure`). A part without a record says 없음.

A question joins a decision only when the decision names the question's id. A commit
is shown only when git finds the id in a repository the task worked in or named; the
page does not prove that the task wrote it. A parked pane counts as not compared.

## What one task is

One task is one brief slug. `Index.key_of` in `src/cases/task.py` is the only place that
decides this. It takes the worktree, kill record or collab slug, or a pane title that
starts with a known slug, and else the brief path in the session's first message.

`sib spawn` appends one line per session to `spawned.jsonl` in the sib data folder. The line
outlives the pane: time, slug, brief, agent, model, panel, folder, and who spawned it (`by` panel,
`by_slug`, `by_desk`). A session started before this version has no such line.

## Local copies

Transcripts expire. `--save` keeps the user's words, the brief and the reports in
`record.json`, and the page in `page.md`, one private folder per task. Words to the desk
itself go to `_desk/words.jsonl`. A copied word is never dropped, a known credential form
is masked, and nothing removes a copy: delete a folder by hand when it should go.
Copies hold local work details, so they stay outside every shared repository.

| Setting (`~/.config/cmux/local.env`) | Meaning and default |
|---|---|
| `BRIEF_TASK_DIR` | copies; default `~/.local/share/cmux/tasks` |
| `BRIEF_TASK_SINCE` | first day (`YYYY-MM-DD`); default: the first row of the report ledger |
| `BRIEF_TASK_BRIEFS`, `BRIEF_TASK_TRANSCRIPTS`, `BRIEF_TASK_ASKS_DIR` | source folders, for tests or a moved home |

The desk folder, ledger cache, decision log and sib state use the settings in
[README.md](README.md).
