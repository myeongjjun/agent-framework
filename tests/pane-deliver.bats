#!/usr/bin/env bats
# Regression tests for skills/pane-msg/scripts/pane-deliver.sh (used by
# `brief done` and `sib send`). cmux is stubbed (tests/helpers/cmux-stub).

setup() {
  REPO_ROOT="$(cd "$BATS_TEST_DIRNAME/.." && pwd)"
  DELIVER="$REPO_ROOT/skills/pane-msg/scripts/pane-deliver.sh"
  STUBDIR="$BATS_TEST_TMPDIR/stub"
  mkdir -p "$STUBDIR"
  cp "$BATS_TEST_DIRNAME/helpers/cmux-stub" "$STUBDIR/cmux"
  chmod +x "$STUBDIR/cmux"
  cp "$BATS_TEST_DIRNAME/helpers/sleep-stub" "$STUBDIR/sleep"
  export SIB_EXTRA_PATH="$STUBDIR"
  export CMUX_STUB_LOG="$BATS_TEST_TMPDIR/cmux.log"
  : > "$CMUX_STUB_LOG"
  IDLE=$'❯ \n──────────────────────'
  MSG="done-request: a long head the agent folded away ... and the tail end of it"
  # Polls: a stubbed screen changes only on sends and keys, so more polls
  # only repeat the same read (production keeps 70 / 60 / 14).
  export PANE_DELIVER_POLLS=3 PANE_DELIVER_SUBMIT_POLLS=2
  export XDG_DATA_HOME="$BATS_TEST_TMPDIR/data"  # the delivery log must not reach the real one
}

deliver() { run "$DELIVER" --surface surface:5 --workspace workspace:1 -- "$MSG"; }

@test "a folded paste (new placeholder + tail) is submitted (2026-11-18 incident)" {
  export CMUX_STUB_SCREEN="$IDLE" CMUX_STUB_SCREEN_AFTER_SENDS=1 \
    CMUX_STUB_SCREEN2=$'❯ [Pasted text #3]... and the tail end of it\n──────────────────────' \
    CMUX_STUB_SCREEN_AFTER_ENTERS=1 CMUX_STUB_SCREEN3=$'✻ Cooking…\n──────────────────────\n❯ '
  deliver
  [ "$status" -eq 0 ]
  [[ "$output" == *DELIVERED* ]]
}

@test "the whole message folded into one placeholder is submitted" {
  export CMUX_STUB_SCREEN="$IDLE" CMUX_STUB_SCREEN_AFTER_SENDS=1 \
    CMUX_STUB_SCREEN2=$'❯ [Pasted text #3 +2 lines]\n──────────────────────' \
    CMUX_STUB_SCREEN_AFTER_ENTERS=1 CMUX_STUB_SCREEN3=$'✻ Cooking…\n──────────────────────\n❯ '
  deliver
  [ "$status" -eq 0 ]
}

@test "a placeholder already in the box before the send is not proof" {
  export CMUX_STUB_SCREEN=$'❯ [Pasted text #3]... and the tail end of it\n──────────────────────'
  deliver
  [ "$status" -eq 5 ]
  [[ "$output" == *"did not fully appear"* ]] || false
  ! grep -q "send-key .* enter" "$CMUX_STUB_LOG"
}

@test "an emptied input box confirms a turn that ended before the check" {
  export CMUX_STUB_SCREEN="$IDLE" CMUX_STUB_SCREEN_AFTER_SENDS=1 \
    CMUX_STUB_SCREEN2="❯ $MSG"$'\n──────────────────────' \
    CMUX_STUB_SCREEN_AFTER_ENTERS=1 CMUX_STUB_SCREEN3=$'⏺ OK\n✻ Cooked for 1s · done\n──────────────────────\n❯ \n──────────────────────'
  deliver
  [ "$status" -eq 0 ]
  [ "$(grep -c "send-key .* enter" "$CMUX_STUB_LOG")" -eq 1 ]
}

@test "a submitted line is logged as a relay, so brief never reads it as the user's words" {
  MSG='relay: the user said "#1 approve" \ keep it'
  export CMUX_STUB_SCREEN="$IDLE" CMUX_STUB_SCREEN_AFTER_SENDS=1 CMUX_STUB_SCREEN2=@echo \
    CMUX_STUB_SCREEN_AFTER_ENTERS=1 CMUX_STUB_SCREEN3=$'✻ Cooking…\n──────────────────────\n❯ '
  deliver
  [ "$status" -eq 0 ]
  run python3 -c 'import json,sys; r=json.loads(open(sys.argv[1]).read()); print(r["surface"], r["text"])' \
    "$XDG_DATA_HOME/pane-msg/delivered.jsonl"
  [ "$output" = "surface:5 $MSG" ]
}

@test "text still in the box after enter is not a submit" {
  export CMUX_STUB_SCREEN="$IDLE" CMUX_STUB_SCREEN_AFTER_SENDS=1 \
    CMUX_STUB_SCREEN2="❯ $MSG"$'\n──────────────────────'
  deliver
  [ "$status" -eq 5 ]
  [[ "$output" == *"no work signal"* ]]
}

@test "a long message goes to a file; the pane gets one line with its head and path" {
  export XDG_DATA_HOME="$BATS_TEST_TMPDIR/data"
  MSG="done-request: $(printf 'padding words to make it long %.0s' $(seq 1 20))the very end"
  export CMUX_STUB_SCREEN="$IDLE" CMUX_STUB_SCREEN_AFTER_SENDS=1 CMUX_STUB_SCREEN2=@echo \
    CMUX_STUB_SCREEN_AFTER_ENTERS=1 CMUX_STUB_SCREEN3=$'✻ Cooking…\n──────────────────────\n❯ '
  deliver
  [ "$status" -eq 0 ]
  f="$(sed -n 's/^FILE: //p' <<<"$output")"
  [ "$(cat "$f")" = "$MSG" ]
  typed="$(cat "$CMUX_STUB_LOG.last")"
  [[ "$typed" == "done-request: padding"*"read $f and act on it" ]] || false
  (( ${#typed} < ${#MSG} ))
}

@test "a box scrolled past its head ('↑ N more') counts as landed when the tail is there" {
  export CMUX_STUB_SCREEN="$IDLE" CMUX_STUB_SCREEN_AFTER_SENDS=1 \
    CMUX_STUB_SCREEN2=$' ↑ 7 more ─\n  away ...\n  and the\n  tail end\n  of it\n────────' \
    CMUX_STUB_SCREEN_AFTER_ENTERS=1 CMUX_STUB_SCREEN3=$'⏺ OK\n────────\n❯ \n────────'
  deliver
  [ "$status" -eq 0 ]
}

@test "a message that never fully lands is cleared from the box, not left half-sent" {
  export CMUX_STUB_SCREEN="$IDLE" CMUX_STUB_SCREEN_AFTER_SENDS=1 \
    CMUX_STUB_SCREEN2=$'❯ done-request: a long head the agent\n──────────────────────' \
    CMUX_STUB_SCREEN_AFTER_ESCAPES=2 CMUX_STUB_SCREEN4="$IDLE"
  deliver
  [ "$status" -eq 5 ]
  [[ "$output" == *"typed text cleared"* ]] || false
  [ "$(grep -c "send-key .* escape" "$CMUX_STUB_LOG")" -eq 2 ]
  ! grep -q "send-key .* enter" "$CMUX_STUB_LOG"
}

@test "a spinner wrapped by a narrow pane still counts as busy" {
  export CMUX_STUB_SCREEN=$'· Hullaba\nllooing… \n────────────\n❯ \n────────────'
  deliver
  [ "$status" -eq 4 ]
  ! grep -q "^cmux send " "$CMUX_STUB_LOG"
}

@test "an idle narrow pane's cut notice ('· Restart to upd…') is not a spinner" {
  # 12-14: warm-compact was refused twice on an idle pane; this line, all spaces
  # removed, read as '·Restarttoupd…'.
  export CMUX_STUB_SCREEN=$'  done.\n   ✔ Update installed · Restart to upd…\n─────────────────\n❯ \n─────────────────'
  run "$DELIVER" --dry-run --surface surface:5 --workspace workspace:1 -- "$MSG"
  [ "$status" -eq 0 ]
  [[ "$output" == *"busy=0"* ]] || false
}

@test "a spinner wrapped over several lines of a very narrow pane still counts as busy" {
  export CMUX_STUB_SCREEN=$'✶\n  Orch\n  estr\n  atin\n  g…\n────\n❯ \n────'
  deliver
  [ "$status" -eq 4 ]
  [[ "$output" == *"work signal visible: '✶'"* ]] || false
}

@test "an unsent earlier message of ours in the box is cleared and the send retried (box holds text)" {
  export CMUX_STUB_SEND_HOLDS=1 \
    CMUX_STUB_SCREEN=$'❯ done-request: an old request from a desk\n  that has since closed\n──────────────────────' \
    CMUX_STUB_SCREEN_AFTER_ESCAPES=2 CMUX_STUB_SCREEN4=@echo \
    CMUX_STUB_SCREEN_AFTER_ENTERS=1 CMUX_STUB_SCREEN3=$'✻ Cooking…\n──────────────────────\n❯ '
  run "$DELIVER" --surface surface:5 --workspace workspace:1 --ours done-request: --ours desk-message: -- "$MSG"
  [ "$status" -eq 0 ]
  [[ "$output" == *CLEARED* && "$output" == *DELIVERED* ]] || false
  [ "$(grep -c "send-key .* escape" "$CMUX_STUB_LOG")" -eq 2 ]
  [ "$(cat "$CMUX_STUB_LOG.last")" = "$MSG" ]
}

@test "text in the box that is not ours is left alone and the send refused (exit 7)" {
  export CMUX_STUB_SEND_HOLDS=1 CMUX_STUB_SCREEN=$'❯ my own half-typed thought\n──────────────────────'
  run "$DELIVER" --surface surface:5 --workspace workspace:1 --ours done-request: -- "$MSG"
  [ "$status" -eq 7 ]
  [[ "$output" == *"not ours: myownhalf-typedthought"* ]] || false
  ! grep -q "send-key" "$CMUX_STUB_LOG"
}

@test "a refused send leaves no pointer file behind (no orphan file)" {
  export XDG_DATA_HOME="$BATS_TEST_TMPDIR/data"
  MSG="done-request: $(printf 'padding words to make it long %.0s' $(seq 1 20))the very end"
  export CMUX_STUB_SEND_HOLDS=1 CMUX_STUB_SCREEN=$'❯ my own half-typed thought\n──────────────────────'
  run "$DELIVER" --surface surface:5 --workspace workspace:1 --ours done-request: -- "$MSG"
  [ "$status" -eq 7 ]
  [ -z "$(ls -A "$XDG_DATA_HOME/pane-msg")" ]
}

@test "a long message that never lands leaves no pointer file behind" {
  export XDG_DATA_HOME="$BATS_TEST_TMPDIR/data"
  MSG="done-request: $(printf 'padding words to make it long %.0s' $(seq 1 20))the very end"
  export CMUX_STUB_SCREEN="$IDLE"
  deliver
  [ "$status" -eq 5 ]
  [ -z "$(ls -A "$XDG_DATA_HOME/pane-msg")" ]
}

@test "a narrow pane's '…' is not quoted as someone's text; the refusal says the box is unreadable" {
  export CMUX_STUB_SEND_HOLDS=1 CMUX_STUB_SCREEN=$'❯ …\n─────'
  run "$DELIVER" --surface surface:5 --workspace workspace:1 --ours done-request: -- "$MSG"
  [ "$status" -eq 7 ]
  [[ "$output" == *"too narrow to read"* ]] || false
  [[ "$output" != *"not ours"* ]] || false
  ! grep -q "send-key" "$CMUX_STUB_LOG"
}

# --- one deliverer: two recorded screens ----------------------------------------
# sib spawn exited 5 on '…i[Pasted text #1].': the last chunk ('.') was typed
# after the folded one, so the tail was neither drawn nor right before the rule.
@test "a placeholder followed by the message's last chunk is submitted ('[Pasted text #1].')" {
  MSG="do the task. --- completion contract (from sib) --- the desk checks the report against reality and closes it."
  export PANE_DELIVER_INLINE_MAX=100000 CMUX_STUB_SCREEN="$IDLE" CMUX_STUB_SCREEN_AFTER_SENDS=1 \
    CMUX_STUB_SCREEN2=$'❯ do the task. --- completion contract (from sib) --- the desk\n  i[Pasted text #1].\n──────────────────────\n  ⚡Opus 5.5' \
    CMUX_STUB_SCREEN_AFTER_ENTERS=1 CMUX_STUB_SCREEN3=$'✻ Cooking…\n──────────────────────\n❯ '
  deliver
  [ "$status" -eq 0 ]
  [[ "$output" == *DELIVERED* ]]
}

@test "a placeholder followed by text that is not the message's end is not proof" {
  export CMUX_STUB_SCREEN="$IDLE" CMUX_STUB_SCREEN_AFTER_SENDS=1 \
    CMUX_STUB_SCREEN2=$'❯ [Pasted text #1] something else\n──────────────────────'
  deliver
  [ "$status" -eq 5 ]
  ! grep -q "send-key .* enter" "$CMUX_STUB_LOG"
}

# A live screen: a pane 4 columns wide wraps the box at 2 characters a
# line; the head scrolls away and no '↑ N more' marker fits on the rule.
NARROW=$'  ma\n  in\n  d \n  of\n  it\n────\n❯ \n────'
narrow_box() { printf '%s' "$1" | tr -d ' ' | fold -w 2 | sed 's/^/  /'; }

@test "a 4-column pane whose head scrolled away (no fold marker) is submitted" {
  export CMUX_STUB_SCREEN="$NARROW" CMUX_STUB_SCREEN_AFTER_SENDS=1 \
    CMUX_STUB_SCREEN2="$(narrow_box "${MSG: -40}")"$'\n────' \
    CMUX_STUB_SCREEN_AFTER_ENTERS=1 CMUX_STUB_SCREEN3=$'  ✻\n  Co\n  ok\n────\n❯ \n────'
  deliver
  [ "$status" -eq 0 ]
  [[ "$output" == *DELIVERED* ]]
}

# Leftover case: a 2-column pane draws its empty box as '❯…'; no character
# of the message can ever show, so typing only leaves a draft behind.
@test "a 2-column pane is refused before anything is typed" {
  export CMUX_STUB_SCREEN=$'❯…\n──'
  deliver
  [ "$status" -eq 8 ]
  [[ "$output" == *"2 columns wide"*"widen the pane"* ]] || false
  ! grep -qE "cmux (send|send-key) " "$CMUX_STUB_LOG" || false
  [ -z "$(ls -A "$XDG_DATA_HOME/pane-msg" 2>/dev/null)" ]
}

@test "a 2-column pane is refused under --queue too" {
  export CMUX_STUB_SCREEN=$'✻\n❯…\n──'
  run "$DELIVER" --surface surface:5 --workspace workspace:1 --queue -- "$MSG"
  [ "$status" -eq 8 ]
  ! grep -qE "cmux (send|send-key) " "$CMUX_STUB_LOG"
}

@test "a tail that was already on screen before the send is not proof" {
  export CMUX_STUB_SCREEN="$(narrow_box "${MSG: -40}")"$'\n────'
  deliver
  [ "$status" -eq 5 ]
  [[ "$output" == *"tail seen (already on screen before the send)"*"pane 4 columns wide"* ]] || false
  ! grep -q "send-key .* enter" "$CMUX_STUB_LOG"
}

@test "text in but a codex queue notice that never clears still submits" {
  export CMUX_STUB_SCREEN=$'›' CMUX_STUB_SCREEN_AFTER_SENDS=1 \
    CMUX_STUB_SCREEN2="› $MSG"$'\ntab to queue message' \
    CMUX_STUB_SCREEN_AFTER_ENTERS=1 CMUX_STUB_SCREEN3=$'• Working (1s • esc to interrupt)'
  deliver
  [ "$status" -eq 0 ]
  [[ "$output" == *DELIVERED* ]]
}

# --- approval screens vs. an answer that quotes one ---------------------------
# An idle pane whose last answer told the user to press "Yes, I trust this
# folder" in another pane was refused twice as an approval screen. A dialog
# replaces the input box, so the answer above a drawn box is not a dialog.
RULE='──────────────────────────────────────────────'

@test "an idle pane whose last answer quotes a trust dialog is not an approval screen" {
  export CMUX_STUB_SCREEN="스텁 시험 pane 은 지금 폴더의 신뢰 확인 창에서 멈춰 있습니다. 이 확인은 사용자가 할 일입니다.

  - 그 pane에서 \"Yes, I trust this folder\"를 한 번 눌러 주세요.
  - 이어서 서버 사용 여부를 묻는 창이 나오면 허용해 주세요. (Allow once / Enter to confirm)

  누른 뒤 알려 주시면 승인 메시지를 보내 시험을 진행하겠습니다.

✻ Cogitated for 8m 18s · done 9:04 PM
$RULE
❯ 
$RULE
  ⏵⏵ auto mode on · ← 5 agents"
  run "$DELIVER" --surface surface:5 --workspace workspace:1 --dry-run -- "$MSG"
  [ "$status" -eq 0 ]
  [[ "$output" == *DRY-RUN* ]]
}

@test "the trust dialog of an added folder is refused (lower-case 'enter to confirm')" {
  export CMUX_STUB_SCREEN="Adding a new directory:

❯ No, start without it
  Yes, add it

enter to confirm · esc to exit"
  deliver
  [ "$status" -eq 3 ]
  ! grep -qE "cmux send" "$CMUX_STUB_LOG" || false
}

@test "a real folder-trust dialog is still refused (exit 3)" {
  export CMUX_STUB_SCREEN="$RULE
 Accessing workspace:

 /private/tmp/example

 Quick safety check: Is this a project you created or one you trust?

 ❯ 1. Yes, I trust this folder
   2. No, exit

 Enter to confirm · Esc to cancel"
  deliver
  [ "$status" -eq 3 ]
  [[ "$output" == *"approval prompt"* ]] || false
  ! grep -q "^cmux send" "$CMUX_STUB_LOG"
}

@test "a permission dialog below earlier prompts in the history is still refused (exit 3)" {
  export CMUX_STUB_SCREEN="❯ run the cleanup now

⏺ Bash(rm -rf build)
$RULE
 Bash command

   rm -rf build

 Do you want to proceed?
 ❯ 1. Yes
   2. Yes, and don't ask again for rm commands in this project
   3. No, and tell Claude what to do differently (esc)"
  deliver
  [ "$status" -eq 3 ]
  ! grep -q "^cmux send" "$CMUX_STUB_LOG"
}

@test "a codex command approval (no ruled input box) is still refused (exit 3)" {
  export CMUX_STUB_SCREEN="• I will remove the build folder.

  Would you like to run the following command?

  \$ rm -rf build

› 1. Yes, proceed (y)
  2. No, and tell Codex what to do differently (esc)

  Press enter to confirm or esc to cancel"
  deliver
  [ "$status" -eq 3 ]
  ! grep -q "^cmux send" "$CMUX_STUB_LOG"
}

# --- codex paste placeholder ------------------------------------------------
# codex folds a long send into '[Pasted Content N chars]' and draws no rule
# under its box: 'sib spawn --codex' exited 5 ('new paste placeholder') on a
# paste that was whole, and one Enter submitted it. N is the proof instead.
CODEX_IDLE=$'› \n\n  ? for shortcuts                                100% context left'
CODEX_WORKING=$'• Working (1s • esc to interrupt)\n\n› \n\n  ? for shortcuts'
codex_box() { printf '› %s\n\n  ? for shortcuts                                100%% context left' "$1"; }

@test "codex: the whole message folded into one placeholder is submitted" {
  export CMUX_STUB_SCREEN="$CODEX_IDLE" CMUX_STUB_SCREEN_AFTER_SENDS=1 \
    CMUX_STUB_SCREEN2="$(codex_box "[Pasted Content ${#MSG} chars]")" \
    CMUX_STUB_SCREEN_AFTER_ENTERS=1 CMUX_STUB_SCREEN3="$CODEX_WORKING"
  deliver
  [ "$status" -eq 0 ]
  [[ "$output" == *DELIVERED* ]] || false
  [ "$(grep -c "send-key .* enter" "$CMUX_STUB_LOG")" -eq 1 ]
}

@test "codex: a placeholder holding less than the message is not submitted (exit 5)" {
  export CMUX_STUB_SCREEN="$CODEX_IDLE" CMUX_STUB_SCREEN_AFTER_SENDS=1 \
    CMUX_STUB_SCREEN2="$(codex_box "[Pasted Content $(( ${#MSG} - 20 )) chars]")"
  deliver
  [ "$status" -eq 5 ]
  [[ "$output" == *"placeholder holding $(( ${#MSG} - 20 )) of ${#MSG} characters"* ]] || false
  ! grep -q "send-key .* enter" "$CMUX_STUB_LOG"
}

@test "codex: a placeholder followed by the message's last chunk is submitted" {
  export CMUX_STUB_SCREEN="$CODEX_IDLE" CMUX_STUB_SCREEN_AFTER_SENDS=1 \
    CMUX_STUB_SCREEN2="$(codex_box "[Pasted Content $(( ${#MSG} - 6 )) chars]end of it")" \
    CMUX_STUB_SCREEN_AFTER_ENTERS=1 CMUX_STUB_SCREEN3="$CODEX_WORKING"
  deliver
  [ "$status" -eq 0 ]
  [[ "$output" == *DELIVERED* ]] || false
}

@test "codex: a placeholder followed by text that is not the message's end is not proof" {
  export CMUX_STUB_SCREEN="$CODEX_IDLE" CMUX_STUB_SCREEN_AFTER_SENDS=1 \
    CMUX_STUB_SCREEN2="$(codex_box "[Pasted Content ${#MSG} chars] something else")"
  deliver
  [ "$status" -eq 5 ]
  ! grep -q "send-key .* enter" "$CMUX_STUB_LOG"
}

@test "codex: a placeholder already in the box before the send is not proof" {
  export CMUX_STUB_SCREEN="$(codex_box "[Pasted Content ${#MSG} chars]")"
  deliver
  [ "$status" -eq 5 ]
  ! grep -q "send-key .* enter" "$CMUX_STUB_LOG"
}

@test "codex: a non-ASCII message is counted in characters, not bytes" {
  MSG="작업 지시: 이 메시지는 코덱스가 붙여넣기 하나로 접은 긴 한국어 요청이고 끝까지 들어왔다"
  local n; n="$(printf '%s' "$MSG" | python3 -c 'import sys; print(len(sys.stdin.buffer.read().decode()))')"
  export PANE_DELIVER_INLINE_MAX=100000 CMUX_STUB_SCREEN="$CODEX_IDLE" CMUX_STUB_SCREEN_AFTER_SENDS=1 \
    CMUX_STUB_SCREEN2="$(codex_box "[Pasted Content ${n} chars]")" \
    CMUX_STUB_SCREEN_AFTER_ENTERS=1 CMUX_STUB_SCREEN3="$CODEX_WORKING"
  LC_ALL=C deliver
  [ "$status" -eq 0 ]
  [[ "$output" == *DELIVERED* ]] || false
}

@test "codex: a visible first character before a wrapped paste completes the count" {
  MSG="Reply: $(printf '가나다 sample text %.0s' $(seq 1 200))end."
  local n; n="$(printf '%s' "$MSG" | python3 -c 'import sys; print(len(sys.stdin.read()))')"
  export PANE_DELIVER_INLINE_MAX=100000 CMUX_STUB_SCREEN="$CODEX_IDLE" CMUX_STUB_SCREEN_AFTER_SENDS=1 \
    CMUX_STUB_SCREEN2="$(codex_box $'R\n  [Pasted Content '"$((n - 1)) chars]")" \
    CMUX_STUB_SCREEN_AFTER_ENTERS=1 CMUX_STUB_SCREEN3="$CODEX_WORKING"
  LC_ALL=C deliver
  [ "$status" -eq 0 ]
  [ "$(grep -c 'send-key .* enter' "$CMUX_STUB_LOG")" -eq 1 ]
}

@test "codex: a wrapped placeholder label and final character are submitted" {
  export CMUX_STUB_SCREEN="$CODEX_IDLE" CMUX_STUB_SCREEN_AFTER_SENDS=1 \
    CMUX_STUB_SCREEN2="$(codex_box $'[Pasted Content\n  '"$(( ${#MSG} - 1 ))"$' chars]\n  t')" \
    CMUX_STUB_SCREEN_AFTER_ENTERS=1 CMUX_STUB_SCREEN3="$CODEX_WORKING"
  deliver
  [ "$status" -eq 0 ]
  [ "$(grep -c 'send-key .* enter' "$CMUX_STUB_LOG")" -eq 1 ]
}

@test "codex: one genuinely missing character is still refused" {
  export CMUX_STUB_SCREEN="$CODEX_IDLE" CMUX_STUB_SCREEN_AFTER_SENDS=1 \
    CMUX_STUB_SCREEN2="$(codex_box "[Pasted Content $(( ${#MSG} - 1 )) chars]")"
  deliver
  [ "$status" -eq 5 ]
  ! grep -q 'send-key .* enter' "$CMUX_STUB_LOG"
}

@test "codex: a visible prefix does not grant an extra missing character" {
  export CMUX_STUB_SCREEN="$CODEX_IDLE" CMUX_STUB_SCREEN_AFTER_SENDS=1 \
    CMUX_STUB_SCREEN2="$(codex_box "d[Pasted Content $(( ${#MSG} - 2 )) chars]")"
  deliver
  [ "$status" -eq 5 ]
  ! grep -q 'send-key .* enter' "$CMUX_STUB_LOG"
}

@test "codex: spaces in the visible prefix count toward a complete paste" {
  local pre="done-request: "
  export CMUX_STUB_SCREEN="$CODEX_IDLE" CMUX_STUB_SCREEN_AFTER_SENDS=1 \
    CMUX_STUB_SCREEN2="$(codex_box "${pre}[Pasted Content $(( ${#MSG} - ${#pre} )) chars]")" \
    CMUX_STUB_SCREEN_AFTER_ENTERS=1 CMUX_STUB_SCREEN3="$CODEX_WORKING"
  deliver
  [ "$status" -eq 0 ]
}

@test "codex: a wrapped prefix that differs from the message is not proof" {
  export CMUX_STUB_SCREEN="$CODEX_IDLE" CMUX_STUB_SCREEN_AFTER_SENDS=1 \
    CMUX_STUB_SCREEN2="$(codex_box $'X\n  [Pasted Content '"$(( ${#MSG} - 1 )) chars]")"
  deliver
  [ "$status" -eq 5 ]
  ! grep -q 'send-key .* enter' "$CMUX_STUB_LOG"
}

@test "codex: a placeholder label can wrap between Pasted and Content" {
  export CMUX_STUB_SCREEN="$CODEX_IDLE" CMUX_STUB_SCREEN_AFTER_SENDS=1 \
    CMUX_STUB_SCREEN2="$(codex_box $'[Pasted\n  Content '"${#MSG} chars]")" \
    CMUX_STUB_SCREEN_AFTER_ENTERS=1 CMUX_STUB_SCREEN3="$CODEX_WORKING"
  deliver
  [ "$status" -eq 0 ]
}

# cmux 0.65 drops about half of the sends whose request is over 4096 bytes:
# "Socket closed before reply", with nothing typed (measured 2026-12-17).
@test "a send cmux drops is sent again while the input box is empty" {
  export CMUX_STUB_FAIL_SEND="Socket closed before reply" CMUX_STUB_FAIL_SEND_TIMES=3 \
    CMUX_STUB_OUT_RPC='{"state":"empty"}' CMUX_STUB_SCREEN="$IDLE" CMUX_STUB_SCREEN_AFTER_SENDS=1 \
    CMUX_STUB_SCREEN2=@echo CMUX_STUB_SCREEN_AFTER_ENTERS=1 CMUX_STUB_SCREEN3=$'✻ Cooking…\n──────────────────────\n❯ '
  deliver
  [ "$status" -eq 0 ]
  [ "$(grep -c "^cmux send " "$CMUX_STUB_LOG")" -eq 4 ]
}

@test "a dropped send is not repeated when the input box is not known to be empty" {
  export CMUX_STUB_FAIL_SEND="Socket closed before reply" CMUX_STUB_OUT_RPC='{"state":"draft"}' CMUX_STUB_SCREEN="$IDLE"
  deliver
  [ "$status" -eq 1 ]
  [[ "$output" == *"REFUSED: cmux send to surface:5 failed"*"Socket closed before reply"* ]] || false
  [ "$(grep -c "^cmux send " "$CMUX_STUB_LOG")" -eq 1 ]
  ! grep -q "send-key" "$CMUX_STUB_LOG"
}

@test "a send that cmux keeps dropping gives up with the reason" {
  export CMUX_STUB_FAIL_SEND="Socket closed before reply" CMUX_STUB_OUT_RPC='{"state":"empty"}' CMUX_STUB_SCREEN="$IDLE"
  deliver
  [ "$status" -eq 1 ]
  [[ "$output" == *"REFUSED: cmux send to surface:5 failed"*"Socket closed before reply"*"10 tries"* ]] || false
  ! grep -q "send-key" "$CMUX_STUB_LOG"
}

@test "a send refused for an open dialog is tagged REFUSED (exit 3) and not repeated" {
  export CMUX_STUB_FAIL_SEND="send: surface:5 is waiting on a question or dialog, so nothing was sent." CMUX_STUB_SCREEN="$IDLE"
  deliver
  [ "$status" -eq 3 ]
  [[ "$output" == *"REFUSED: cmux send to surface:5 failed"*"waiting on a question or dialog"* ]] || false
  [ "$(grep -c "^cmux send " "$CMUX_STUB_LOG")" -eq 1 ]
}
