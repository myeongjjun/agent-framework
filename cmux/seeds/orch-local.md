# orch local profile

<!-- 씨앗. 설치 때 ~/.local/share/cmux/orch/orch-local.md 로 한 번 복사되고, 그 파일을 이 기기 환경에 맞게 채운다.
     실제 파일은 로컬 전용이다(공유되지 않는다). orch 정의는 환경 중립이고, 환경에 따라 달라지는 것은 전부 여기에 둔다. -->

## Language
- Reply language:

## Starting sessions
- How to start a new session in a directory:
- Fallback when `brief send` says `전달 못 함`:

## Routines
- Morning routine:
- Other records to keep:

## Lookups and trackers
- Read-only lookups allowed for planning:
- External trackers (status changes follow the approval rule):
- Outward-facing actions here (never done by the desk):

## Approvals
- Approval rule: <!-- empty = the definition's default; `outright` = ask only when security, the design or the direction changes outright -->
- Ask-first areas (these override Do it, then report): <!-- one line per area: what counts as the area, and the user's words -->

## Agent calls
<!-- Text the desk adds to a session's work when a condition holds. The desk definition does not interpret it:
     what a text asks for (an agent to call, a command to run) is yours to write here.
     One entry:
       - <role>
         - when: kind <research | investigation | design | ...>
                 or: cwd under `<root>`, `<root>`
                 or: the session's commits touch <...>
                 [; <one clause that narrows it>]
         - place: placement | brief head | completion review
         - text: <the literal text for that place>
         - score: <name>: corrected if <...>, otherwise ok if <...>, else miss          (optional)
     place `placement`: text is a command. The desk runs it just before it places the work and puts the output
           lines into the brief, like the `Done when:` line; the session copies them into its done-report.
           The desk fills in `<cwd>` (where the work goes) and `<brief-file>` (a file that holds the brief).
           A command that fails (non-zero exit, no end within 30 seconds, no output) adds nothing and never
           blocks the placement.
     place `brief head`: text is one of the brief's opening lines, as written: one line per entry, in the order
           of this file, after a `Kind: root` line when the brief has one. (`brief first line` is the older name
           of this place and still works.)
     place `completion review`: the desk sends text to the session, as written, before it closes the session.
     score: the desk logs the entry at the completion review: `agent-scout log <name> ok|miss|corrected --ref <slug>`.
           No score = the desk logs nothing for the entry: it is scored elsewhere.
     An entry with an empty `text:` is off. Add an entry for each further use.
     Example of a `placement` entry, scored elsewhere:
       - Work reference
         - when: cwd under `~/work/widgetdb`, `~/work/notes`
         - place: placement
         - text: `widget-ref <cwd> <brief-file>`
     Its output could be the one line `Ref: <id>`, which the session carries into its done-report.
     The two entries below are off. To turn one on, take its text and score out of the comment and replace `<name>`. -->
- Scope checker
  - when: kind research, investigation or design judgement
  - place: brief head
  - text: <!-- Before your first search or edit, call the agent `<name>` with this brief. -->
  - score: <!-- <name>: corrected if the user corrected the scope after the call, otherwise ok if the agent card's done_when passed, else miss -->
- Layer drift checker
  - when: the session's commits touch a hook, skill, script or agent file, and another layer has a file of the same name; layers: <this framework's clone>, <each lower-layer repo it compares>
  - place: completion review
  - text: <!-- Before this session is closed, call the agent `<name>` on your commits and report its result. -->
  - score: <!-- <name>: corrected if the user corrected the result after the call, otherwise ok if the agent card's done_when passed, else miss -->

## Report fields
<!-- Fields a done-report carries when its session works under a tracked root. `brief report` reads this section.
     A done-report sent from a cwd under a tracked root without a required field gets one warning line
     (the report is still sent), and the desk asks the session for the field at the completion review.
     Both lines empty = no check. Example:
       - Tracked roots: `~/work/widgetdb`, `~/work/notes`
       - Required fields: `ref:`, `record:`
     `l1-leak-check` reads every backticked `~/...` git repo in this file as a lower-layer repo, and then
     keeps that folder's name out of L1. Write a root without backticks to leave it out of that list. -->
- Tracked roots:
- Required fields:
