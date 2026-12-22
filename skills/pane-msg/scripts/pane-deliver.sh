#!/usr/bin/env bash
# pane-deliver.sh — verified message delivery to an already-open cmux pane.
#
# Implements the verified submit pattern from docs/cmux-cli-reference.md §9:
#   send text → confirm it landed in the input box (wrap-immune match, codex
#   queue cleared) → send-key enter → confirm a work signal appeared (one
#   retry) → report.
#
# Safety gates (before any injection):
#   - refuses a pane showing an approval prompt (the user's to answer —
#     injecting there could alter or fire an approval)
#   - refuses a busy pane ('esc to interrupt') unless --queue is passed,
#     which the calling skill may only pass after the user chose that target
#
# Usage:
#   pane-deliver.sh --surface <ref> --workspace <ref> [--queue] [--dry-run] -- <message...>
#   pane-deliver.sh --slug <slug>                     [--queue] [--dry-run] -- <message...>
#   --ours <prefix> (repeatable): text the caller itself types starts with this.
#
# cmux refuses to type into an agent prompt that already holds text ("holds
# text someone is typing"). If that text starts with an --ours prefix, it is
# an earlier send of the caller that was never submitted (11-23: old desk
# requests sat in five panes for days and blocked every later request), so it
# is cleared (Esc Esc) and the send is retried once. Other text is the user's:
# it is left alone and the delivery is refused (exit 7).
#
# Newlines in the message are flattened to spaces: cmux send treats \n as
# Enter, which would submit a half-typed message.
#
# A message longer than PANE_DELIVER_INLINE_MAX characters (default 160) is
# not typed: the full text goes to a file under
# ${XDG_DATA_HOME:-~/.local/share}/pane-msg/ and the pane gets one line —
# the message head (so markers like "done-request:" stay visible) plus the
# file path. A long typed message outgrows a narrow or short pane's input
# box, its head scrolls away, and the landed check can never pass (seen
# in panes about 12 columns wide). On a failed landed check the typed text is
# cleared from a Claude input box (Esc Esc), so nothing is left half-sent.
#
# Exit codes:
#   0 delivered (submit confirmed, or queued under --queue)
#   1 cmux send failed, nothing submitted
#   2 usage error                    3 refused: approval prompt, open dialog or Codex start screen
#   4 refused: pane busy (no --queue) 5 submitted but unconfirmed — inspect pane
#   6 target pane gone               7 refused: input box holds text that is not ours
#   8 refused: pane under PANE_DELIVER_MIN_COLS (4) columns — arrival cannot be seen
# Stdout names the typed line (TYPED: <line>) and, when the pointer form was
# used, the file (FILE: <path>).
set -euo pipefail
# SIB_EXTRA_PATH: test seam (a cmux stub dir), same as bin/sib.
export PATH="${SIB_EXTRA_PATH:+${SIB_EXTRA_PATH}:}/opt/homebrew/bin:/usr/local/bin:/usr/bin:/bin:$PATH"
export CMUX_QUIET=1

STATE_DIR="${XDG_DATA_HOME:-$HOME/.local/share}/sib/state"

usage() { sed -n '2,48p' "$0" >&2; exit 2; }
die() { echo "pane-deliver: $1" >&2; exit "${2:-2}"; }

surface="" workspace="" slug="" queue=0 dry_run=0 msg="" ours=()
while (($#)); do case "$1" in
  --surface)   shift; surface="${1:?}" ;;
  --workspace) shift; workspace="${1:?}" ;;
  --slug)      shift; slug="${1:?}" ;;
  --queue)     queue=1 ;;
  --dry-run)   dry_run=1 ;;
  --ours)      shift; ours+=("${1:?}") ;;
  --)          shift; msg="$*"; break ;;
  *)           usage ;;
esac; shift || true; done

if [[ -n "${slug}" ]]; then
  [[ -n "${surface}" ]] && die "--slug and --surface are mutually exclusive"
  f="${STATE_DIR}/${slug}.env"
  [[ -f "$f" ]] || die "no sib state for slug '${slug}'" 6
  surface="$(sed -n 's/^surface=//p' "$f")"
  workspace="$(sed -n 's/^workspace=//p' "$f")"
fi
[[ -n "${surface}" && -n "${workspace}" ]] || usage
[[ -n "${msg}" ]] || die "empty message (put it after --)"

# Refuse to message the caller's own pane — a self-injection loops the
# session. surface refs are a global namespace, so the surface alone
# identifies self (workspace field format varies: ref vs UUID in sib state).
if ident="$(cmux identify --json 2>/dev/null)"; then
  self_surface="$(jq -r '.caller.surface_ref // empty' <<<"${ident}" 2>/dev/null || true)"
  [[ -n "${self_surface}" && "${surface}" == "${self_surface}" ]] \
    && die "target is the caller's own pane — refusing self-delivery" 2
fi

read_screen() { cmux read-screen --surface "${surface}" --workspace "${workspace}" --lines "${1:-40}" 2>/dev/null; }

read_screen 1 >/dev/null || die "pane ${surface} in ${workspace} is not readable (gone?)" 6

# Trailing-blank-stripped last 25 lines (Claude pads below prompts with blank
# lines; a naive tail sees only blanks).
screen_tail() {
  read_screen 40 \
    | awk '/[^[:space:]]/ { last = NR } { buf[NR] = $0 } END { for (i = 1; i <= last; i++) print buf[i] }' \
    | tail -n 25
}

# Busy = classic 'esc to interrupt' OR an agent spinner status line
# ('· Orchestrating… (12m …)') — newer Claude Code builds show only the
# spinner while working, with the ❯ input marker still drawn.
# A narrow pane wraps the spinner line ('· Hullaba' / 'llooing…') and cuts
# the 'esc to interrupt' hint, so a line that starts with a spinner glyph is
# also matched joined with the lines below it (a finished line, '✻ Sautéed
# for 3s', has no '…'). Only a line that starts with the glyph: 12-14 an idle
# pane's cut notice, '✔ Update installed · Restart to upd…', read as a
# spinner once all spaces were removed, and warm-compact never compacted.
# BUSY_LINE names what matched, for the refusal message.
# Builtins only: the submit check polls this up to 15 times.
busy_signal() {
  local line joined i j lines=() spin='^[[:space:]]*(·|✢|✳|✶|✻|✽|\*|\+|•)[[:space:]]+[A-Z][a-z]+(…|\.\.\.)' \
        head='^[[:space:]]*(·|✢|✳|✶|✻|✽)' wrapped='^[[:space:]]*(·|✢|✳|✶|✻|✽)[[:space:]]*[A-Z][a-z]+…'
  BUSY_LINE=""
  ( shopt -s nocasematch; [[ "$1" == *'esc to interrupt'* ]] ) && { BUSY_LINE="esc to interrupt"; return 0; }
  while IFS= read -r line; do lines+=("${line}"); done <<<"$1"
  for (( i = 0; i < ${#lines[@]}; i++ )); do
    line="${lines[i]}"
    [[ "${line}" =~ ${spin} ]] && { BUSY_LINE="${line}"; return 0; }
    [[ "${line}" =~ ${head} ]] || continue
    joined="${line%"${line##*[![:space:]]}"}"
    for (( j = i + 1; j < ${#lines[@]} && j <= i + 16; j++ )); do
      line="${lines[j]#"${lines[j]%%[![:space:]]*}"}"
      joined+="${line%"${line##*[![:space:]]}"}"
    done
    [[ "${joined}" =~ ${wrapped} ]] && { BUSY_LINE="${lines[i]}"; return 0; }
  done
  return 1
}

tail_text="$(screen_tail)"

# Codex start screens that are not its input box. Their option list uses the
# input box's '›', and any key picks an option: Enter on the update screen
# runs `brew upgrade` and ends the pane (11-24: three agent panes never
# got their task); on the hooks-review screen it may trust hooks. Never type
# into them — the user answers them.
start_screen=""
if [[ "${tail_text}" == *"Update available"* ]] \
   && [[ "${tail_text}" == *"Update now"* || "${tail_text}" == *"Skip until next version"* ]]; then
  start_screen="update screen (Update available: Update now / Skip)"
elif [[ "${tail_text}" == *"Hooks need review"* || "${tail_text}" == *"Trust all and continue"* ]]; then
  start_screen="hooks-review screen (Hooks need review: Trust all / Continue without trusting)"
fi
if [[ -n "${start_screen}" ]]; then
  echo "REFUSED: ${surface} is at Codex's ${start_screen} — no key was sent; the user answers it in the pane." >&2
  exit 3
fi

# An approval dialog replaces Claude's input box. When the box is drawn (a
# rule line, then a '❯' line that is not a numbered option), the lines above
# it are the conversation, not a dialog: look only from the box down.
# 11-25: an idle pane whose last answer quoted "Yes, I trust this folder" was
# refused twice as an approval screen.
prompt_area() {
  awk '{ buf[NR] = $0 }
       prev_rule && /^[[:space:]]*(❯|›)([[:space:]]|$)/ && !/^[[:space:]]*(❯|›)[[:space:]]*[0-9]+\./ { cut = NR - 1 }
       { prev_rule = /^[[:space:]]*(─|━)(─|━)(─|━)/ }
       END { for (i = (cut ? cut : 1); i <= NR; i++) print buf[i] }' <<<"$1"
}
area="$(prompt_area "${tail_text}")"

if [[ "${area}" == *"Press enter to confirm"* \
   || "${area}" == *"Do you want to proceed?"* \
   || "${area}" == *"Would you like to run the following command?"* \
   || "${area}" == *"Allow once"* || "${area}" == *"Allow always"* \
   || "${area}" == *"[y/N]"* || "${area}" == *"[Y/n]"* \
     || "${area}" == *[Ee]"nter to confirm"* || "${area}" == *"trust this folder"* ]] \
   || grep -qE '^[[:space:]]*[›❯] 1\. Yes' <<<"${area}"; then
  echo "REFUSED: approval prompt on ${surface} — resolve it before messaging." >&2
  exit 3
fi

# Sample the busy check 3× over ~1s: the spinner line is redrawn every
# frame, and a single read-screen can catch a repaint frame where it is
# momentarily absent (observed live).
busy=0
for _ in 1 2 3; do
  busy_signal "$(screen_tail)" && { busy=1; break; }
  sleep 0.4
done
if (( busy )) && (( ! queue )); then
  echo "REFUSED: ${surface} is busy (work signal visible: '${BUSY_LINE:0:60}'). Re-run with --queue only if the user explicitly chose this target." >&2
  exit 4
fi

# A pane too narrow to draw one character of the message per line cannot show
# the text arriving (11-24: a 2-column pane draws its box as '❯…'). Typing
# would only leave an unconfirmable draft, so refuse before anything is typed.
min_cols="${PANE_DELIVER_MIN_COLS:-4}"
rule="$(read_screen 40 | grep -E '^[[:space:]]*(─)+[[:space:]]*$' | tail -1 | tr -d ' ' | sed 's/─/x/g' || true)"
if [[ -n "${rule}" ]] && (( ${#rule} < min_cols )); then
  echo "REFUSED: ${surface} is ${#rule} columns wide, too narrow to see the text arrive (needs ${min_cols}) — widen the pane, then send again." >&2
  exit 8
fi

msg_flat="$(printf '%s' "${msg}" | tr '\n\t' '  ')"

# Long message → file + one-line pointer (see header).
inline_max="${PANE_DELIVER_INLINE_MAX:-160}"
msg_file=""
if (( ${#msg_flat} > inline_max )); then
  msg_dir="${XDG_DATA_HOME:-$HOME/.local/share}/pane-msg"
  sid="${surface##*:}"; (( ${#sid} > 8 )) && sid="${sid: -8}"
  msg_file="${msg_dir}/$(date +%m%d-%H%M%S)-${sid}.md"
  [[ -e "${msg_file}" ]] && msg_file="${msg_file%.md}-$$.md"
  head="${msg_flat:0:40}"
  [[ "${head}" == *" "* && ${#msg_flat} -gt 40 ]] && head="${head% *}"
  shown="${msg_file}"
  [[ "${shown}" == "${HOME}"/* ]] && shown="~${shown#"${HOME}"}"
  if (( ! dry_run )); then
    mkdir -p "${msg_dir}"
    printf '%s\n' "${msg}" > "${msg_file}"
    # Until enter is sent, a refusal or failure must not leave the file
    # behind: nothing in any pane points to it (11-24: an orphan file after
    # a refused send).
    trap '[[ -n "${msg_file}" ]] && rm -f "${msg_file}"' EXIT
  fi
  msg_flat="${head} … read ${shown} and act on it"
fi

if (( dry_run )); then
  echo "DRY-RUN: would deliver to ${surface} in ${workspace} (busy=${busy}, queue=${queue})"
  echo "DRY-RUN message: ${msg_flat}"
  [[ -n "${msg_file}" ]] && echo "DRY-RUN file: ${msg_file}"
  exit 0
fi

# Paste placeholders on screen. A long send arrives in chunks and the agent
# folds a big chunk into one ("[Pasted text #1]" claude, "[Pasted Content
# 1234 chars]" codex), so the message head is never drawn (2026-11-18
# incident: every long done-request and spawn prompt failed the landed check).
# A placeholder that was not there before the send proves the head reached
# the agent's TUI — a pty still in a shell never draws one.
paste_ids() { tr -d ' \n' | grep -oE '\[Paste(dtext#[0-9]+|dContent[0-9]+chars)' | sort -u || true; }
# Claude's input box drawn empty (marker + U+00A0/space only, or the
# 'Try "…"' placeholder a fresh session shows): the text left it.
input_empty() { LC_ALL=C grep -qE $'^\xe2\x9d\xaf(\xc2\xa0| )*(Try ".*)?$'; }
# Claude scrolls an input box taller than its viewport and draws
# '↑ N more' on the top rule; the head is then off screen.
box_scrolled() { grep -qE '↑[0-9]+more'; }
scr_before="$(read_screen 200 || true)"
pastes_before="$(paste_ids <<<"${scr_before}" || true)"
scr_before_ns="$(printf '%s' "${scr_before}" | tr -d ' \n')"

# 1) Put the text in the input box (no enter yet). TYPED names the exact
# line, so a caller can look for it in the session's transcript.
echo "TYPED: ${msg_flat}"
# The draft in Claude's box: from the last '❯' line to the box's bottom rule.
draft() {
  read_screen 40 | awk '/^[[:space:]]*❯/ { d = ""; on = 1 } on && /^[[:space:]]*─/ { on = 0 } on { d = d $0 } END { print d }' \
    | sed 's/^[[:space:]]*❯//' | tr -d ' \n' | sed $'s/\xc2\xa0//g'
}
ours_draft() {
  local d p; d="$(draft)"; [[ -n "$d" ]] || return 1
  for p in "${ours[@]+"${ours[@]}"}"; do [[ "$d" == "$(tr -d ' ' <<<"$p")"* ]] && return 0; done
  return 1
}
# cmux's own view of the input box; "empty" only when it says so.
box_state() {
  cmux rpc surface.input_state "{\"surface_id\":\"${surface}\",\"workspace_id\":\"${workspace}\"}" 2>/dev/null \
    | jq -r '.state // empty' 2>/dev/null || true
}
# cmux 0.65 drops about half of the sends whose request is over 4096 bytes
# ("Socket closed before reply"; --paste too) and types nothing: 27 of 27
# drops left the box empty (12-17). So send again, but only while cmux says
# the box is empty: otherwise the text may be in it, or the user is typing.
try_send() {
  local out n max=10
  for (( n = 1; n <= max; n++ )); do
    out="$(cmux send --surface "${surface}" --workspace "${workspace}" "${msg_flat}" 2>&1 >/dev/null)" && return 0
    [[ "${out}" == *"Socket closed before reply"* ]] || { echo "${out}"; return 1; }
    sleep 0.5
    [[ "$(box_state)" == empty ]] || { echo "${out} (not sent again: the input box is not known to be empty)"; return 1; }
  done
  echo "${out} (${max} tries)"; return 1
}
if ! err="$(try_send)"; then
  if [[ "${err}" != *"holds text"* ]]; then
    # Tagged, so that a caller (sib spawn, brief send) can show the reason.
    echo "REFUSED: cmux send to ${surface} failed, nothing was submitted: ${err:-no error text}" >&2
    [[ "${err}" == *"question or dialog"* ]] && exit 3
    exit 1
  fi
  if ! ours_draft; then
    # A box too narrow to draw its text shows only '…': whose text it is
    # cannot be read, so say that instead of quoting '…' as someone's text.
    if [[ "$(draft)" =~ ^(…)*$ ]]; then
      echo "REFUSED: ${surface}'s input box holds text, but the pane is too narrow to read it (only '…' drawn) — whose text it is is unknown; widen the pane or look at it." >&2
      exit 7
    fi
    echo "REFUSED: ${surface}'s input box holds text that is not ours: $(draft | cut -c1-60)" >&2
    exit 7
  fi
  cmux send-key --surface "${surface}" --workspace "${workspace}" escape >/dev/null
  sleep 0.3
  cmux send-key --surface "${surface}" --workspace "${workspace}" escape >/dev/null
  sleep 0.5
  echo "CLEARED: an earlier unsent message of ours in ${surface}'s input box"
  if ! err="$(try_send)"; then
    echo "REFUSED: ${surface}'s input box still holds text after clearing ours: ${err}" >&2
    exit 7
  fi
fi

# 2) Confirm the text landed. Strip spaces+newlines from BOTH the screen and
# the needle so a narrow pane's soft-wrap cannot break the match (§9 trap 4).
# The text landed when any of these holds:
#   - the tail is newly on screen (more copies than before the send). Text
#     arrives in order and a cut send loses the tail, not the head (§9 trap
#     5), so a new tail means the whole text is in. This also covers a box
#     whose head scrolled away: Claude's '↑ N more' fold, or a narrow pane
#     (11-23: 4 columns wide, 2 characters a line, no fold marker drawn).
#   - head and tail are both visible.
#   - a new paste placeholder ("[Pasted text #1]" claude, "[Pasted Content
#     1234 chars]" codex) and what follows it up to the box's bottom rule is
#     the message's end, or empty (11-23: '…i[Pasted text #1].' — the last
#     chunk '.' was typed after the folded one, and spawns exited 5).
#   - codex (no rule under its box): see codex_paste_in.
# codex also queues input while MCP servers load: wait until its 'tab to
# queue message' notice is gone, but submit anyway when the text is in and
# only the notice stays up (the submit check decides then).
head_needle="$(printf '%s' "${msg_flat:0:24}" | tr -d ' ')"
tail_needle="$(printf '%s' "${msg_flat: -24}" | tr -d ' ')"
(( ${#msg_flat} < 24 )) && tail_needle="${head_needle}"
msg_ns="$(printf '%s' "${msg_flat}" | tr -d ' ')"
# Non-overlapping copies of $1 in $2 (grep -oF | wc -l, without the forks:
# the land loop below runs it up to 60 times).
count() { local rest="$2" n=0; while [[ -n "$1" && "${rest}" == *"$1"* ]]; do rest="${rest#*"$1"}"; n=$((n + 1)); done; echo "${n}"; }
tails_before="$(count "${tail_needle}" "${scr_before_ns}")"
# What follows the last paste placeholder up to the box's bottom rule; fails
# when no rule follows it.
after_paste() {
  local s="${1//─/$'\x01'}" rest
  [[ "${s}" == *"[Paste"* ]] || return 1
  rest="${s##*\[Paste}"
  [[ "${rest}" =~ ^(dtext#[0-9]+|dContent[0-9]+chars)[^]]*\] ]] || return 1
  rest="${rest#*]}"
  [[ "${rest}" == *$'\x01'* ]] || return 1
  printf '%s' "${rest%%$'\x01'*}"
}
# The message's length as codex counts it (characters, not bytes): count the
# UTF-8 lead bytes, so the locale does not matter.
msg_chars="$(printf '%s' "${msg_flat}" | LC_ALL=C tr -d '\200-\277' | wc -c | tr -d ' ')"
# Characters the new codex placeholders ($1, paste_ids lines) hold.
paste_chars() { local id n=0; while IFS= read -r id; do [[ "${id}" =~ dContent([0-9]+)chars ]] && n=$((n + BASH_REMATCH[1])); done <<<"$1"; echo "${n}"; }
# codex draws no rule under its box, so after_paste never ends there (else
# 'sib spawn --codex' exits 5 on '› [Pasted Content N chars]' although the paste
# is whole and one Enter submits it). Its placeholder names how many characters
# it holds instead. The paste is in when the text after the last placeholder
# in its input is the message's end (a cut send loses the tail), or, with
# nothing after it, when the placeholders and the message head typed before
# them hold every character of the message. Codex can leave the first key
# outside a paste burst, so an N-1 placeholder is complete only with that key.
# Read the whole input block: the prefix, label and suffix can wrap separately.
codex_paste_in() {
  local line pre post pre_chars need
  line="$(awk '
    /^[[:space:]]*(›|❯)/ { text = $0; on = 1; next }
    on && /^[[:space:]]*$/ { on = 0 }
    on { sub(/^  /, ""); text = text $0 }
    END { printf "%s", text }
  ' <<<"$1")"
  # A soft wrap can consume the space between the label's words.
  # No backslash in the replacement: bash 3.2 (macOS /bin/bash) keeps it there.
  line="${line//\[PastedContent/[Pasted Content}"
  [[ "${line}" == *'[Pasted Content'* && "${line}" == *'chars]'* ]] || return 1
  post="${line##*chars]}"; post="${post//[[:space:]]/}"
  if [[ -n "${post}" ]]; then [[ "${msg_ns}" == *"${post}" ]]; return; fi
  pre="${line%%\[Pasted Content*}"
  # Remove only the prompt decoration; spaces in the visible prefix count.
  pre="$(sed -E 's/^[[:space:]]*(›|❯) ?//' <<<"${pre}")"
  [[ "${msg_flat}" == "${pre}"* ]] || return 1
  pre_chars="$(printf '%s' "${pre}" | LC_ALL=C tr -d '\200-\277' | wc -c | tr -d ' ')"
  need=$((msg_chars - pre_chars))
  (( $(paste_chars "$2") >= need ))
}
landed=0 text_in=0 head_ok=0 tail_ok=0 tail_new=0 new_paste="" queue_up=0
# PANE_DELIVER_POLLS / _SUBMIT_POLLS: tests lower them (a stubbed screen
# changes only on sends and keys, never between two reads).
for i in $(seq 1 "${PANE_DELIVER_POLLS:-60}"); do
  # Builtins only in this loop (each fork costs as much as the poll itself);
  # the same tests as tr -d / grep -qF / comm.
  scr="$(read_screen 200 || true)"
  scr_ns="${scr//[$' \n']/}"
  new_paste=""
  [[ "${scr_ns}" == *"[Paste"* ]] \
    && new_paste="$(comm -13 <(printf '%s\n' "${pastes_before}") <(paste_ids <<<"${scr}") | grep . || true)"
  head_ok=0 tail_ok=0 tail_new=0 text_in=0 queue_up=0
  [[ "${scr_ns}" == *"${head_needle}"* ]] && head_ok=1
  [[ "${scr_ns}" == *"${tail_needle}"* ]] && tail_ok=1
  (( tail_ok )) && (( $(count "${tail_needle}" "${scr_ns}") > tails_before )) && tail_new=1
  (( tail_new || (head_ok && tail_ok) )) && text_in=1
  if [[ -n "${new_paste}" ]] && rest="$(after_paste "${scr_ns}")" \
     && [[ "${msg_ns: -${#rest}}" == "${rest}" || -z "${rest}" ]]; then
    text_in=1
  elif [[ "${new_paste}" == *dContent* ]] && codex_paste_in "${scr}" "${new_paste}"; then
    text_in=1
  fi
  [[ "${scr}" == *'tab to queue message'* ]] && queue_up=1
  if (( text_in && ! queue_up )); then landed=1; break; fi
  if (( i <= 10 )); then sleep 0.1; else sleep 0.5; fi
done
(( text_in && queue_up )) && landed=1
if (( ! landed )); then
  # Say what was seen, so the next failure is diagnosable from the output.
  seen="head $( ((head_ok)) && echo seen || echo missing), tail $( ((tail_ok)) && echo seen || echo missing)"
  (( tail_ok && ! tail_new )) && seen="${seen} (already on screen before the send)"
  box_scrolled <<<"${scr_ns}" && seen="${seen}, box folded (↑ N more)"
  if [[ "${new_paste}" == *dContent* ]]; then
    seen="${seen}, new paste placeholder holding $(paste_chars "${new_paste}") of ${msg_chars} characters"
  elif [[ -n "${new_paste}" ]]; then
    seen="${seen}, new paste placeholder"
  fi
  rule="$(grep -E '^[[:space:]]*(─)+[[:space:]]*$' <<<"${scr}" | tail -1 | tr -d ' ' | sed 's/─/x/g' || true)"
  [[ -n "${rule}" ]] && (( ${#rule} < 10 )) && seen="${seen}, pane ${#rule} columns wide"
  # Clear what was typed so it cannot be submitted later by accident. Only a
  # Claude box that is not already empty: Esc Esc on an empty box opens the
  # rewind menu instead. Esc Esc clears the whole input (ctrl+u only clears
  # one visual line in a wrapped box).
  left="text left in the box"
  scr="$(read_screen 20 || true)"
  if { grep -q '❯' <<<"${scr}" || box_scrolled <<<"$(tr -d ' \n' <<<"${scr}")"; } \
     && ! input_empty <<<"${scr}"; then
    cmux send-key --surface "${surface}" --workspace "${workspace}" escape >/dev/null
    sleep 0.3
    cmux send-key --surface "${surface}" --workspace "${workspace}" escape >/dev/null
    sleep 0.5
    input_empty <<<"$(read_screen 20 || true)" && left="typed text cleared"
  fi
  echo "UNCONFIRMED: text did not fully appear in ${surface}'s input box within ~30s (${seen}) — not submitted (${left}). Inspect the pane." >&2
  exit 5
fi
[[ -n "${msg_file}" ]] && echo "FILE: ${msg_file}"

# 3) Submit. From here the pointer line may be in the session: keep the file.
trap - EXIT
cmux send-key --surface "${surface}" --workspace "${workspace}" enter >/dev/null

# Record the line we typed: in the pane's transcript it looks like user input,
# but it is a relay. brief reads this log so a relay never counts as the user's
# last words (12-08: a relayed note showed as the user's input).
sent_log="${XDG_DATA_HOME:-$HOME/.local/share}/pane-msg/delivered.jsonl"
sent_text="${msg_flat//\\/\\\\}"; sent_text="${sent_text//\"/\\\"}"
{ mkdir -p "${sent_log%/*}" && printf '{"at":%s,"surface":"%s","text":"%s"}\n' \
  "$(date +%s)" "${surface}" "${sent_text}" >> "${sent_log}"; } 2>/dev/null || true

if (( busy )); then
  # Target was already mid-task; the message lands in the agent's input queue.
  # A work-signal check proves nothing here (the signal was already on).
  echo "QUEUED: message queued on busy ${surface} in ${workspace}."
  exit 0
fi

# 4) Confirm submission via a work signal; one retry (autocomplete or a
# late-clearing queue can eat the first enter), then keep polling up to
# ~8s — prompt-submit hooks (e.g. agentmemory) can delay the work signal
# by several seconds after a successful submit (observed live).
# An emptied input box also proves the submit: a short turn can finish before
# the first check, leaving no work signal to see.
submitted() { local s; s="$(read_screen 20)"; busy_signal "$s" || input_empty <<<"$s"; }
sleep 1
if ! submitted; then
  cmux send-key --surface "${surface}" --workspace "${workspace}" enter >/dev/null
fi
for _ in $(seq 1 "${PANE_DELIVER_SUBMIT_POLLS:-14}"); do
  if submitted; then
    echo "DELIVERED: submitted to ${surface} in ${workspace} (work signal confirmed)."
    exit 0
  fi
  sleep 0.5
done

echo "UNCONFIRMED: text landed and enter was sent (x2) but no work signal on ${surface} within ~8s. Inspect the pane before retrying." >&2
exit 5
