#!/bin/bash
# question-turn-guard.sh — a user turn that asks a question gets an answer,
# not a change.
# @hook event: UserPromptSubmit
# @hook timeout: 5
#
# Why: mid-session, sessions read a question ("…냐고", "…거임?", "물어본거임")
# as an order and edited files. It came back in several sessions and in every
# time slice of a weekly proposal. A scope check that runs once before the
# first search does not see turns that come later.
#
# What: when the turn reads as a question, hand the model one line: answer
# first, and do not edit on the strength of this turn unless it plainly asks
# for the change. Never blocks the turn; silent on every other turn.
#
# Checks (on the prompt, trailing spaces and . ~ ! … removed):
#   - ends in ? or ？
#   - ends in a Korean question ending: 냐고 냐 거야 거임 건가 건지 나요 까요 을까 할까 될까
#   - says outright that it is a question: 물어본거 물어보는거 묻는거 (always flagged)
# Silent when the turn also gives an order (해줘 해봐 진행해 하자 해라 고쳐): a mixed
# turn ("다시 진행해 … 왜 저렇게 해?") is an order first.
# Not checked: other question-shaped orders ("…할 수 있어?"); the line leaves
# those to the model ("unless it plainly asks for that change").
# Skipped: slash commands, prompts over 300 characters (briefs), subagents.
#
# Off: QUESTION_TURN_HOOK=off. Never fails the turn: every error exits 0 silently.

[[ "${QUESTION_TURN_HOOK:-on}" == "off" ]] && exit 0
command -v python3 >/dev/null 2>&1 || exit 0

exec python3 -c '
import json, re, sys
try: ev = json.load(sys.stdin)
except Exception: sys.exit(0)
if not isinstance(ev, dict) or ev.get("agent_id"): sys.exit(0)
p = (ev.get("prompt") or "").strip()
if not p or p.startswith("/") or len(p) > 300: sys.exit(0)
tail = re.sub(r"[\s.~!…]+$", "", p)
ENDINGS = r"(\?|？|냐고|냐|거야|거임|건가|건지|나요|까요|을까|할까|될까)$"
ORDER = r"해줘|해봐|진행해|하자|해라|고쳐"
if not re.search(r"물어본거|물어보는거|묻는거", p):
    if re.search(ORDER, p) or not re.search(ENDINGS, tail): sys.exit(0)
msg = ("The user turn reads as a question. Answer it first. Do not edit, commit or run a write "
       "because of this turn unless it plainly asks for that change; when unsure, answer and ask.")
print(json.dumps({"hookSpecificOutput": {"hookEventName": "UserPromptSubmit", "additionalContext": msg}}))
' 2>/dev/null || exit 0
