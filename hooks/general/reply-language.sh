#!/bin/bash
# reply-language.sh — keep the text a session shows the user in the user's
# reply language, while briefs, tool output and agent messages stay English.
# @hook event: PostToolBatch
# @hook timeout: 5
#
# Why: a session writes a progress note right after a tool result. With only
# a first-prompt line (sib) or a system-level instruction, those notes slide
# into the language of the English brief and tool output, and more so the
# longer a turn runs without a user prompt. The final answer mostly holds.
#
# What: after each tool batch, read the newest text the session showed the
# user in this turn. When it is in another language, hand the model one
# short line naming the reply language. Silent when the note is already in
# the reply language, so a compliant session pays nothing.
#
# Language: `- Reply language: <lang>` under `## Language` in the local
# profile (~/.config/cmux/orch-local.md; REPLY_LANGUAGE_PROFILE overrides),
# the same line sib reads. No profile or no value: no-op.
# Script check: Korean, Japanese, Chinese. Another language: the line is
# handed over after every batch instead (no check is possible).
#
# Modes (env REPLY_LANGUAGE_HOOK): corrective (default) | always | off.
# Never fails the tool call: every error path exits 0 silently.

[[ "${REPLY_LANGUAGE_HOOK:-corrective}" == "off" ]] && exit 0
profile="${REPLY_LANGUAGE_PROFILE:-$HOME/.config/cmux/orch-local.md}"
[[ -f "${profile}" ]] || exit 0
command -v python3 >/dev/null 2>&1 || exit 0

exec python3 -c '
import json, re, sys, os
profile, mode = sys.argv[1], sys.argv[2]
lang, sect = "", False
for ln in open(profile, encoding="utf-8"):
    if ln.startswith("## "): sect = ln.strip() == "## Language"; continue
    m = sect and re.match(r"- Reply language:\s*(.*?)[\s.]*$", ln)
    if m: lang = m.group(1); break
if not lang: sys.exit(0)
try: ev = json.load(sys.stdin)
except Exception: sys.exit(0)
if ev.get("agent_id"): sys.exit(0)  # subagent: its text goes to the parent, not the user

SCRIPTS = {"korean": r"[가-힣]", "japanese": r"[぀-ヿ]", "chinese": r"[一-鿿]"}
script = SCRIPTS.get(lang.lower())

def off_language(text):
    t = re.sub(r"```.*?```|`[^`]*`|https?://\S+|\S*/\S+", " ", text, flags=re.S)
    own, latin = len(re.findall(script, t)), len(re.findall(r"[A-Za-z]", t))
    return own + latin >= 20 and own / (own + latin) < 0.15

def newest_note(path):
    # Newest main-thread assistant text after the last real user prompt.
    try:
        with open(path, "rb") as f:
            f.seek(0, 2); f.seek(max(0, f.tell() - 2_000_000)); lines = f.read().splitlines()
    except OSError: return None
    for raw in reversed(lines):
        try: d = json.loads(raw)
        except Exception: continue
        if d.get("isSidechain"): continue
        c = (d.get("message") or {}).get("content")
        if d.get("type") == "user" and not d.get("isMeta"):
            if isinstance(c, str) or not any(b.get("type") == "tool_result" for b in c or []): return None
        if d.get("type") == "assistant" and isinstance(c, list):
            texts = [b.get("text", "") for b in c if b.get("type") == "text"]
            if texts: return texts[-1]
    return None

if mode != "always" and script:
    note = newest_note(ev.get("transcript_path", ""))
    if not note or not off_language(note): sys.exit(0)
    # One line per off-language note: later batches of the same turn stay silent.
    import hashlib, tempfile
    mark = os.path.join(tempfile.gettempdir(), "reply-language-" + re.sub(r"\W", "", ev.get("session_id", "x")))
    key = hashlib.sha1(note.encode()).hexdigest()
    try:
        if open(mark).read() == key: sys.exit(0)
    except OSError: pass
    try: open(mark, "w").write(key)
    except OSError: pass
    msg = f"Your last message to the user was not in {lang}. "
else:
    msg = ""
msg += (f"Write every message the user sees (progress notes, answers, questions) in {lang}. "
        "Thinking, tool input, code, commit messages and text for other agents keep their language.")
print(json.dumps({"hookSpecificOutput": {"hookEventName": ev.get("hook_event_name", "PostToolBatch"), "additionalContext": msg}}))
' "${profile}" "${REPLY_LANGUAGE_HOOK:-corrective}" 2>/dev/null || exit 0
