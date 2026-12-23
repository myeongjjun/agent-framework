---
name: dispatch
version: 0.12.0
description: >
  Spawn a scoped sibling agent session via `sib` (cmux pane; the caller's
  working tree, or its own git worktree on branch sib/<slug> when another
  live sib already works in that tree), placing it in the workspace
  of its task (one workspace per task, not per folder or per session). The skill derives slug +
  worker + mode and executes immediately — interactive by default (only
  an explicit fire-and-forget signal overrides), never prompting.
  dispatch = single-agent branch sharing; for dual-agent isolated work,
  use /collab.
trigger_phrases:
  - "/dispatch"
  - "dispatch"
  - "작업 분기"
  - "사이드퀘스트 넘겨"
  - "새 슬롯으로 보내"
output_dir: "~/.local/share/sib"
---

# Dispatch — sib-based Sibling Session Launch

## ACP Integration

> This skill follows the ACP rules in AGENTS.md.

When new constraints or architecture decisions are discovered during
dispatch, record them via `/acp-constraint` or `/acp-decision` (do not
edit `agent-context/` directly).

## Purpose

`/dispatch` spawns a sibling cmux pane that runs Claude (or Codex). The
sibling picks up a bounded, free-form task and the base session keeps
running. The sibling starts in the caller's working directory, and it is
placed in **the workspace of its task**. One git working tree holds one
live sibling: when another live sib already works in that tree, sib gives
the new sibling its own worktree (see "Integration model"). A workspace holds one task; its panes may start in different
folders. Work that continues the caller's task joins the caller's
workspace, even in another folder; an unrelated task gets its own
workspace, even in the same folder.

**Invocation model**: agent-invoked only. There is no user-runnable CLI
form — when the user types `/dispatch X` in chat, the active agent
executes this skill. Treat elided-subject Korean (e.g., `/dispatch 해서
별도로 진행`) as a request to invoke the skill now, not a delegation to
a non-existent user-side path.

**Backend**: `bin/sib` (L1, deployed to `~/.local/bin/sib`). `/dispatch`
uses sib's default. The sibling shares the caller's tree while no other
live sib works there. Otherwise sib cuts an own worktree, so two sessions
never share one branch. `--worktree` (two agents, one task) stays a
/collab concern.

Use this skill when:

- The current session needs to keep running while a sibling agent picks up a
  bounded scoped task
- The work is single-agent — one sibling continues from the same
  working tree, or from its own worktree when another sib already works
  there

Do not use this skill for:

- Full session handoff — session continuity is auto-handled by
  agentmemory's `SessionStart` / `Stop` hooks. There is no replacement
  command to call.
- Same-task dual-agent cross review (use `/collab` — that pattern owns
  the worktree-isolation requirement)
- Long-running unrelated work on the base slot (use the base slot directly)

## Non-negotiable Requirements

- `/dispatch` MUST run inside a cmux pane (`$CMUX_WORKSPACE_ID` set). `sib spawn`
  refuses without it.
- The slug MUST be lowercase kebab-case (`[a-z0-9-]+`). sib enforces this.
- The base slot is not a target — `/dispatch` always creates a NEW
  cmux pane via `sib spawn`, never injects into the base.
- A sibling MUST join the workspace of its own task, not of its folder
  (Step 3b).
- A sibling MUST NOT join the workspace of an unrelated task.
- Do not open one workspace per session: a sibling of the caller's task
  joins the caller's workspace.
- **Never place a sibling in the desk's workspace.** The desk's workspace
  is the one a `claude --agent orch` process runs in. When the caller is
  the desk, the "split the caller" row of Step 3c does not apply. sib
  enforces this rule: a default spawn from the desk opens a new workspace,
  and `--workspace <desk's>` is refused.
- Do not pass `--worktree` to sib — that's reserved for /collab.
- Do not pass `--shared` unless the user asks for one shared tree. Without
  it, sib isolates a sibling whose tree another live sib already uses.
- Never pass `--no-report`. sib appends the completion contract by
  default: the sibling stays inside its task, hands findings outside it
  to the desk with `brief note`, and when finished sends a
  `done-report:` to the desk (orch) and stays open; the desk
  cross-checks it and closes the pane.
- Every task ends with a `Done when: <observable end point>` line
  (Step 4). It is where the sibling stops; without it a session keeps
  absorbing follow-up work.
- A task that changes a rule, tool or agent also carries a `Measure:` line:
  what is counted, the value before, better or worse, the re-measure day,
  and what to revert.
- Never tell the user a workspace "does not exist" until the reference
  has gone through stableId resolution (Step 3a.0). A
  `cmux://workspace/<UUID>` link carries a stableId that every cmux CLI
  command and `sib --workspace` reject with `not_found`, even for an
  open workspace.
- Never report "Dispatch 실행 완료" unless `sib spawn` exited 0 with its
  `✓` line. Exit 5 (`✗ … prompt not sent / not submitted / unconfirmed`)
  means the sibling is up but did not start the task — recover per
  Step 6.

## Workflow

### Step 1 — Parse input

- Accept free-form input: `/dispatch <description>`
- Optional explicit overrides: `--slug <slug>`, `--worker claude|codex`,
  `--workspace <id|ref>` (target an open workspace directly),
  `--task <name>` (the task the sibling belongs to),
  `--workdir <path>` (force the working directory), `--root` (new-root
  task, Step 4 Kind). Mode is advisory
  only (interactive by default; `keep_alive: false` / "ff" selects
  fire-and-forget) — it is not a sib flag, just how the pane is used.
- Any of these explicit targets — `--workspace`, `--workdir`, or a
  workspace/repo named in the description — is a **go-signal**: resolve
  it and spawn without asking (see Step 3 confirmation policy).
- A `cmux://workspace/<UUID>` link anywhere in the input is a placement
  target, equivalent to `--workspace <UUID>` (normalize it in Step 3a.0).
- Extract description text (everything after the trigger, minus flags)

### Step 2 — Verify environment

```bash
[[ -n "$CMUX_WORKSPACE_ID" ]] || { echo "/dispatch must run inside a cmux pane"; exit 1; }
command -v sib >/dev/null || { echo "sib not found on PATH (expected ~/.local/bin/sib)"; exit 1; }
```

If either check fails, surface the error and stop.

### Step 3 — Resolve the target workdir + workspace

A sibling MUST start in the directory where the work lives, not where the
caller is.

**3a.0 — Normalize an explicit workspace reference** (`--workspace <x>`
or a `cmux://workspace/<UUID>` link). cmux has two UUIDs per workspace:
the runtime `workspaceId` (what `cmux workspace list --json` prints as
`id`, and what every CLI command and `sib --workspace` accept) and a
persistent `stableId` (what a copied `cmux://workspace/…` link holds).
If `<x>` is a `workspace:N` ref, or a UUID that appears as an `id` in
`cmux workspace list --json`, use it as is. Otherwise translate it
through cmux's session file:

```bash
python3 -I - "$uuid" <<'EOF'
import json, os, sys
u = sys.argv[1].upper()
p = os.path.expanduser('~/Library/Application Support/cmux/session-com.cmuxterm.app.json')
for w in json.load(open(p)).get('windows', []):
    for ws in w.get('tabManager', {}).get('workspaces', []):
        if ws.get('stableId', '').upper() == u:
            print(ws['workspaceId'], ws.get('currentDirectory', ''))
EOF
```

A hit gives the runtime id (and the workspace cwd). The file is saved
periodically, so a workspace created moments ago can be missing — only
then ask the user for the workspace title or the `$CMUX_WORKSPACE_ID`
printed in one of its panes. See also `docs/cmux-cli-reference.md`.

**3a — Determine the workdir.** In priority order:

1. Explicit `--workspace <id|ref>` from the user → that workspace is the
   target; its cwd is the workdir unless 2 or 3 names another (skip 3b).
   **Explicit.**
2. Explicit `--workdir <path>` from the user. **Explicit.**
3. A path/repo the request clearly names (e.g. "agent-framework에서",
   "~/foo 에서", "cmux repo에서"), or the repo of a PR it names.
   **Explicit.** Resolve a repo with `sib where <owner/repo | URL>`,
   never by guessing a path: several clones can exist. It prints the
   clone that wins. Exit 1 means no local clone (it prints the
   `git clone` command: ask the user before you clone) or a bare name
   that fits several repos (give `owner/repo`).
4. Fallback: the caller's cwd (`cmux sidebar-state | grep '^cwd='`).
   **Inferred.**

**3b — Decide the task.** The workdir only says where the sibling starts;
the task says which workspace it joins.

- **The caller's task** — the request continues, checks, reviews, tests,
  pushes or splits off part of what the caller is doing now. This is the
  default for `/dispatch` from a working session.
- **Another open task** — the request names one (a task name, a ticket
  key such as a Jira `Ref:`, a PR, or a slug from `sib list`). Its name
  is the `--task` value; for a ticket, use the ticket key.
- **A new task** — anything else, for example an unrelated bug found in
  the same repo. Name it with the slug (Step 4) or the ticket key.

**3c — Decide placement:**

| Situation | Placement | sib invocation |
|---|---|---|
| Explicit `--workspace <ws>` | that workspace | `sib spawn <slug> --workspace <ws> [--workdir <workdir>]` |
| The caller's task (caller is not the desk) | split the caller's workspace | `sib spawn <slug> --workdir <workdir>` |
| Another open task, or a new task | the task's workspace; sib opens one titled `<task>` when none is open | `sib spawn <slug> --task <task> --workdir <workdir>` |

sib records the task in the sibling's state file (`task=`): a sibling
without `--task` takes the task of the workspace it joins, and a later
`--task <task>` finds that workspace. Do not look a workspace up by its
cwd: a workspace cwd is the folder of its first pane, not its task.

**Confirmation policy — do not ask.** Placement follows from the task,
so `/dispatch` never asks where to put the sibling. When the request
does not say whether it is the caller's task, take the caller's task if
the request came out of the caller's current work, else a new task, and
say which in the Step 4 status line.

### Step 4 — Derive slug + worker + mode

**Worker inference** (deterministic, not asked) — `claude` by default.
Pick `codex` only when the description **explicitly mentions codex**
(`codex로`, `codex를 시켜`, `use codex`, `gpt-5`, `openai로`). Do not
infer codex from task-shape keywords.

**Slug derivation** — first 3–5 descriptive nouns from the description,
lowercased, kebab-joined, trimmed to ~24 chars. Avoid reserved names
(`base`, `main`, `master`, `head`, `origin`, `ghost-*`).

**Mode derivation** — `interactive` is the default. Never ask; only an
explicit fire-and-forget signal overrides it:

| Signal in user input | Mode |
|---|---|
| `keep_alive: false` / "fire-and-forget" / "ff" / "FF" | fire-and-forget |
| Anything else (incl. no mode signal, `keep_alive: true`, "interactive") | **interactive** (default) |

Note on the sib model: closing the cmux pane ends the agent. There is no
detached `keep_alive` daemon. So:

- **interactive** (default) = the user can keep talking to the sibling
  while it works; when the task is done it reports and the desk closes it
- **fire-and-forget** = the user does not plan to look at the pane; the
  report + desk review is the only follow-up

Both modes use the same sib invocation (completion contract included); the
difference is post-task intent, recorded in the message to the user.
A pane outlives its task only while the desk review finds something
left (`not-ready`).

**End point** — append one line to the description: `Done when:
<observable end point>` — an artifact that exists, a test that passes, a
report that was sent, a PR that is open. Derive it from the request;
never ask. If the request names several outcomes, name all of them in
that one line; anything beyond it is a new task for the desk.

**End check** — when one offline command can show the end point (a test
file, a lint, `git merge-base --is-ancestor`), pass it as
`sib spawn --check "<command>"`. `brief report` runs it when the sibling
reports ready and adds the result to the report. It has no network, writes
only to temp folders and stops after 60 seconds. Omit the flag when no such
command fits; never invent a weak one.

**Kind derivation** — `work` by default. Pick `root` only on an explicit
new-root signal: the `--root` flag, `Kind: root` / `kind: root` in the
input, or the words "new-root" or "새 뿌리". New-root work is design or
direction talk, or a first look at a new idea (idea shelf ADR). Do not
infer `root` from task-shape keywords. `root` passes `sib spawn --root`:
sib puts `Kind: root` on the brief's first line and adds the shelf card
rule (`brief shelve`) to the completion contract. Do not type `Kind: root`
into the description by hand.

Mode is **always derived, never prompted** — proceed immediately with a
one-line status update before the request:

```
Proceeding interactive (default).
- Slug: {slug}
- Worker: {claude|codex}
- Kind: {work | root}
- Task: {task} ({호출한 세션의 작업 | 열린 작업 | 새 작업})
- Placement: {현재 워크스페이스 split | 작업 워크스페이스 workspace:N | 작업 워크스페이스 신규}
```

### Step 5 — Execute via sib

```bash
WORKER_FLAG=""
[[ "$worker" == "codex" ]] && WORKER_FLAG="--codex"

# yolo flag — pass through if the user explicitly asked for autonomous
# mode (e.g., a long batch task with no user supervision)
YOLO_FLAG=""
[[ "$yolo" == "true" ]] && YOLO_FLAG="--yolo"

# Kind flag from Step 4 — sib marks the brief's first line `Kind: root`.
ROOT_FLAG=""
[[ "$kind" == "root" ]] && ROOT_FLAG="--root"

# Read folders: each `Reads: <dir> [<dir> ...]` line of the description
# (the desk writes one in the brief's head) becomes `--read <dir>`, so the
# session reads those folders without a permission prompt. Its cwd stays the
# one write folder. Paths are space-separated; a leading ~ is fine (sib expands it).
READ_FLAGS=()
while read -r d; do
  [[ -n "$d" ]] && READ_FLAGS+=(--read "$d")
done < <(printf '%s\n' "$description" | sed -n 's/^Reads:[[:space:]]*//p' | tr -s ' \t' '\n')

# End check from Step 4: CHECK_FLAG=(--check "$command"), or empty when no
# offline command can show the end point.
CHECK_FLAG=()

# Placement flags from Step 3c (exactly one of the three). An array so
# paths with spaces survive:
#   PLACEMENT=(--workdir "$WORKDIR")                     # the caller's task: split the caller
#   PLACEMENT=(--workspace "$TARGET_WS")                 # an explicit workspace
#   PLACEMENT=(--task "$TASK" --workdir "$WORKDIR")      # another or a new task

# Brief delivery — sib types the first message into the agent's input
# box flattened to one line (newlines become spaces). A multi-line
# description, or one over ~1000 bytes, goes into a brief file instead
# (structure preserved, audit trail kept) and the sibling gets a
# one-line pointer. sib itself does not do this.
first_msg="$description"
if [[ "$description" == *$'\n'* ]] || (( $(printf '%s' "$description" | wc -c) > 1000 )); then
  brief_dir="${XDG_DATA_HOME:-$HOME/.local/share}/sib/briefs"
  mkdir -p "$brief_dir"
  brief="$brief_dir/$slug.md"
  printf '%s\n' "$description" > "$brief"
  first_msg="$brief 를 읽고 그 작업을 진행해줘."
fi

# The completion contract is sib's default; never pass --no-report here.
sib spawn "$slug" $WORKER_FLAG $YOLO_FLAG $ROOT_FLAG ${CHECK_FLAG[@]+"${CHECK_FLAG[@]}"} "${PLACEMENT[@]}" "${READ_FLAGS[@]}" -- "$first_msg"
rc=$?
```

`sib spawn` then:

1. Resolves the start dir (workdir → caller PWD; worktree wins if set).
   When another live sib works in that git tree, the start dir becomes
   `<repo>/.sib/worktrees/<slug>` on a new branch `sib/<slug>`, cut from
   the repo's default branch (`--base` overrides)
2. Places the pane per the placement flag (split caller / split named
   workspace / the task's workspace, opened and titled `<task>` when none
   is open)
3. `cd`s into the start dir and `exec`s the agent in the pane (claude: one
   `--add-dir` per `--read` folder)
4. Persists state to `~/.local/share/sib/state/<slug>.env` (slug, agent,
   surface, workspace, worktree, workdir, worktree_managed,
   worktree_root, workspace_managed, task)
5. Waits up to ~30 s for the agent's own input box (marker at line
   start, plus claude's input-box rule line — a shell prompt's `❯` does
   not count), types the task — with the completion contract appended
   (sib's default) — confirms its head AND tail are visible, submits, and
   confirms a work signal
6. Exits 0 with `✓ … [booted]` only when all of that held. Otherwise
   exits 5 with `✗ … prompt <not sent | not submitted | unconfirmed>` —
   the pane and state file stay up

### Step 6 — Verify, then report to the user

Branch on `rc`:

- **`rc == 0`** (`✓` line) — the task was submitted. Report below.
- **`rc == 5`** (`✗` line) — the sibling exists but did not start. Do not
  report success. Recover:
  1. `cmux read-screen --surface <surface> --workspace <ws> --lines 60`
     to see the input box.
  2. If text is sitting in the input box, clear it:
     `cmux send-key --surface <surface> --workspace <ws> ctrl+c`.
  3. `sib kill "$slug"` and run Step 5 once more. A respawn re-appends
     the completion contract; `sib send` would deliver the task without
     it, leaving a session that never reports or closes.
  4. If that also fails, tell the user the sibling is up but idle, with
     the surface ref and what the screen shows.
- **`rc == 6`** (`✗` line) — the pane is open and waits at a dialog that
  only the user may answer (trust, MCP approval, login). Tell the user
  which one and where (`brief go <slug>`). Send no key. After the
  answer, `sib kill "$slug"` and run Step 5 again: `sib send` would
  deliver the task without the completion contract.
- **`rc == 8`** — nothing was opened: the agent would stop at its trust
  dialog in that folder. Give the user the command sib printed, or use
  the trusted clone it names. `--allow-dialog` only when the user is at
  the pane to answer.
- **other non-zero** — spawn itself failed; print sib's error verbatim
  (common cases below).

On success, surface sib's `✓` line verbatim plus a short note:

```markdown
## Dispatch 실행 완료

- Slug: {slug}
- Worker: {claude|codex}
- Mode: {interactive | fire-and-forget}
- Kind: {work | root}
- Workdir: {workdir}
- Placement: {workspace:N 재사용 | 전용 워크스페이스 신규 | 현재 split}
- Surface: {surface from sib output}
- Brief: {brief path, if the description went through a file}

Talk to the sibling by focusing its cmux pane, or:
  sib send {slug} "..."

When done: the sibling sends a done-report to the desk, which checks it
and closes the pane. Manual teardown if needed:
  sib kill {slug}    # closes the pane; for a dedicated workspace, closes it
```

On failure, sib's error message is printed verbatim. Common cases:

- `sib '<slug>' already exists` — a sibling with that slug is still
  open (a slug whose pane is gone is reused automatically); pick another
- `failed to create pane` / `failed to split workspace` — cmux state
  issue, inspect with `cmux list-workspaces`
- `start dir does not exist` — workdir typo; re-resolve Step 3
- `branch sib/<slug> exists` / `worktree exists` — an earlier own
  worktree of that slug is still there; pick another slug, or merge and
  delete the old branch first

## Integration model

sib picks one of two models at spawn time.

**Shared tree** — no other live sib works in the target git tree (or the
caller passed `--shared`). The sibling works on the tree's current
branch. There is **no promote step**: its commits land on that branch,
like a second engineer at the same checkout.

- The base session sees the sibling's commits as soon as they land.
- If the sibling and the base touch the same files at once, expect the
  usual git lock and file conflicts. Split the work by topic first.

**Own worktree** — another live sib already works in that tree (12-18: two
sessions in one tree shared a branch, and one session's commit leaked into
the other's PR). sib then:

- creates `<repo>/.sib/worktrees/<slug>` on branch `sib/<slug>`, cut from
  the repo's default branch, never from the shared tree's HEAD;
- tells the sibling in its brief to commit there and to name the branch
  in its done-report;
- records `worktree_managed=2` and `base=<branch>` in the state file.

The work comes back by merge, and the sibling owns it (12-18: three
siblings reported ready with their commits only on `sib/<slug>`, and the
desk had to ask each one to merge):

- the brief tells the sibling to run `cd <repo> && agent-promote.sh <slug>
  --target <base> --yes` (local, no push) before it reports ready; this
  squashes to one commit, and `--no-ff` keeps separate commits when the
  task asks for them;
- when the merge refuses (uncommitted edits in the repo touch the same
  files, another branch is checked out, conflicts), the
  sibling reports not-ready with the reason and the branch;
- `brief report` refuses `done-report: ready` while `sib/<slug>` holds work
  the base branch (`base=` in the state file) does not have;
- in a repo that takes changes through pull requests, the push is the
  delivery (12-18: a session pushed its PR branch, and the local merge
  refused because the repo tree had another branch checked out): a remote
  branch that holds the work, other than the base and other than `sib/*`,
  lets the ready report through without a local merge. A repo with no
  remote, or one that gets no such push, keeps the merge rule.

When the pane closes, the worktree is handled the same way however it
closed (`sib kill`, `brief done`, or by hand; `brief` runs `sib prune`
when it sees the pane close):

| Worktree at close | What happens |
|---|---|
| Clean (nothing uncommitted or untracked) | The worktree is removed and the state file dropped. Branch `sib/<slug>` stays for the merge. |
| Dirty | The worktree and the state file stay. `sib prune` prints `kept <slug> <path>`; `sib kill <slug>` retries after the work is committed. |

If the work must be reviewed as a separate branch by two agents (PR,
cross-review), spawn through `/collab` instead. That pattern owns
`--worktree` and has the cross-review and merge workflow.

## Relationship to other skills

- **agentmemory hooks**: session continuity is auto-handled. dispatch
  does not need to coordinate.
- **`/collab`**: same-task dual-agent flow with independent workers.
  Owns worktree isolation (`sib spawn --worktree`) because two agents
  on one task need independent branches.
- **`sib list`**: see all live siblings spawned via `/dispatch` or direct
  `sib spawn`.
- **`sib kill <slug>`**: explicit teardown when a sibling is done. For a
  `--new-workspace` sibling, this closes the whole dedicated workspace.
  A clean own worktree goes with it; its branch stays.
- **`sib prune`**: drop the state of panes that are gone, and remove
  their clean own worktrees. `brief` runs it when a pane closes.

## Notes

- The sib backend is owned by L1 (`agent-framework/bin/sib`, symlinked to
  `~/.local/bin/sib`). Bug reports / feature requests for sib go to that
  repo.
