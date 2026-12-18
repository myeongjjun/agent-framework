# cmux session completion report (L1)

This rule reaches every Claude Code and Codex session, however it was
started: by `sib spawn`, by the user in a cmux pane, or with no task at all.

## When it applies

- It applies only inside cmux, when the environment has `CMUX_PANEL_ID` set.
  Check with `echo "${CMUX_PANEL_ID:-none}"` before you report; if it is
  `none`, ignore this rule.
- The desk itself (the `orch` agent) follows its own definition, not this rule.
- It does not apply to a nested session: a non-interactive run (`claude -p`,
  `codex exec`) or an agent that a tool or another agent started in the pane.
  Such a session inherits `CMUX_PANEL_ID` but does not own the pane; it gives
  its result to its caller in its final answer. `brief report` from such a
  session does not reach the desk: brief records it as `nested` and says so.
- A `/collab` worker (git branch `sib/<slug>` in its own worktree) sends
  `brief report` too; brief sends it to the session that spawned it, not to the desk.

## What to do

- The session MUST report when its task is done or the user asks to finish.
- The session MUST emit its open questions with `brief ask`.
- When the user answers, the session MUST clear the answered record with `brief ask --clear <id>`.
- "Finish" includes plain phrases such as "끝내자", "마무리해", "여기까지",
  "닫아도 돼", "done", "wrap up". A session with no task reports what it did.
- Report and stay open:
  1. Run `git status --short` and `git log -3 --oneline` in every directory
     you edited (skip this when you edited nothing).
  2. Send `brief report "done-report: ready|not-ready ..."` with one line each:
     did / artifacts (absolute paths, commits, links) / uncommitted · unpushed /
     running (background jobs, pending questions) / remaining (what is left of
     this task, or none).
  3. Use `not-ready` when anything the user asked for is left undone.
- When the session works in its own sib worktree, it MUST merge `sib/<slug>` with `agent-promote.sh` before a `ready` report.
  The brief from sib gives the command (local only, no push). When the merge
  fails, the session reports `not-ready` with the reason and the branch name;
  `brief report` refuses `ready` while the branch holds work the base lacks.
- When the repo takes changes through pull requests, the session MAY push a PR branch instead of the local merge.
  `brief report` accepts `ready` when a remote branch other than the base
  and other than `sib/*` holds the work. A local-only repo keeps the merge.
- When the user asks to finish in the pane, the session MUST report again, also when it already reported.
  The report is the same report; the desk decides whether the pane closes.
- `brief report` finds the desk at send time and keeps the report even when no
  desk is open. Only if the command is missing or errors, print the same report
  in this pane instead.
- A session MUST NOT close its own pane: the desk checks the report against
  reality and closes it.
- When you talk to the user, you MUST use the reply language in
  `~/.config/cmux/orch-local.md` (`## Language`), whatever the task text uses.
- When the user answers a judgment question in text, the session MUST record
  the decision with `brief decided`.
- Findings outside the task are not fixed and not listed as remaining: register
  each with `brief note "<one line: what and where>"`.

## The message to the user when you finish

This shape applies to the last message the user reads in the pane, not to the `brief report` text.

- The first sentence MUST say what changed or which decision the user faces.
- The first sentence MUST NOT start with background or with what the session did first.
- The next lines MUST show the result with its evidence: paths, commits, numbers or links.
- The message MUST end with at most one question.
- The question MUST put the recommended option first.
- The session MUST put further detail after the question, under its own heading.

## New-root tasks: the shelf

A new-root task opens a new direction and changes nothing: its result is
proposals and open questions only (design or direction talk, a first look at a
new concept or tool, an idea the user raised on the spot).

- When the session committed, pushed or applied edits, the task is ordinary work, not new-root.
- When the user told the session to apply its proposal, the task is ordinary work, not new-root.
- This holds even when the brief said `Kind: root` or the desk called the task new-root.
- When unsure whether a task is new-root, the session MUST report `kind: work` and write no card.
- When the task is a new-root task, the report MUST include a line `kind: root`.
- Before a `kind: root` report, the session MUST write its card with `brief shelve`.
- The card MUST hold the open questions (`--ask`) and a 3-5 line restart brief (`--brief`).
- The restart brief MUST let a new session start from the card alone.
- When the user puts the task off midway, the session MUST shelve it with `--state parked`.
- Then the session MUST report `done-report: parked` instead of `not-ready`.
- When the user has not answered a question from the session, the question MUST stay in `running`.
- The session MUST NOT move an unanswered question into the card to make the task closable.
- `brief shelve` again rewrites the same card; it fills cwd, resume command and first request.
