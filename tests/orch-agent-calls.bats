#!/usr/bin/env bats
# The desk definition holds one generic rule for the text the desk adds to a session's work, and
# does not interpret that text (architecture-l1-environment-neutral.R4): each entry of the local
# profile's `Agent calls` gives a condition, a place (placement, brief head, completion
# review), the literal text and, optionally, a scoring rule. The profile seed shows the entry format
# with the two built-in roles. The same pair carries the required done-report fields
# (`Report fields`).

ROOT="$BATS_TEST_DIRNAME/.."
ORCH="$ROOT/agents/orch.md"
SEED="$ROOT/cmux/seeds/orch-local.md"

section() {  # $1 file, $2 heading text → that `## ` section's body
  awk -v h="## $2" '$0==h{on=1; next} /^## /{on=0} on' "$1"
}

nocomment() {  # stdin without its HTML comments, one-line or many
  python3 -c 'import re,sys; sys.stdout.write(re.sub(r"<!--.*?-->", "", sys.stdin.read(), flags=re.S))'
}

flat() { tr '\n' ' ' | tr -s ' '; }   # one line, so a sentence can be matched across a wrap

@test "orch definition: an entry is a condition, a place, a literal text and an optional score" {
  run section "$ORCH" "Agent calls"
  [ -n "$output" ]
  for part in '\*\*when\*\*' '\*\*place\*\*' '\*\*text\*\*' '\*\*score\*\* — optional'; do
    grep -q -- "^- $part" <<<"$output"
  done
  [ "$(grep -c '^- \*\*' <<<"$output")" = 4 ]             # these four parts and no other
  one=$(flat <<<"$output")
  [[ "$one" == *"the kind of work the brief asks for"* ]] || false
  [[ "$one" == *"cwd under one of the listed roots"* ]] || false
  [[ "$one" == *"what the session's commits touch"* ]] || false
  [[ "$one" == *'`placement`, `brief head` or `completion review`'* ]] || false
  [[ "$one" == *"the literal text for that place"* ]] || false
}

@test "orch definition: the text is not interpreted — no agent, command or result part" {
  run section "$ORCH" "Agent calls"
  one=$(flat <<<"$output")
  [[ "$one" == *"What a text asks for (an agent to call, a command to run) is the profile's content"* ]] || false
  [[ "$one" == *"does not interpret it"* ]] || false
  ! grep -q '\*\*agent\*\*\|\*\*command\*\*\|\*\*result\*\*' <<<"$output" || false
  ! grep -q '^ *- agent:\|^ *- command:\|^ *- result:' "$SEED"
}

@test "orch definition: one rule — apply the text at its place as written, log, add nothing otherwise" {
  run section "$ORCH" "Agent calls"
  one=$(flat <<<"$output")
  [[ "$one" == *"When an entry's condition holds, you MUST apply its text at its place, as written."* ]] || false
  [[ "$one" == *"\`brief head\`: the text is one of the brief's opening lines."* ]] || false
  [[ "$one" == *'`completion review`: send the text to the session before you close it.'* ]] || false
  [[ "$one" == *"you MUST log each applied entry by its scoring rule"* ]] || false
  [[ "$one" == *"When no entry's condition holds, you MUST NOT add any text."* ]] || false
  [[ "$one" == *"An entry with an empty text is off"* ]] || false
  [[ "$one" == *'When an entry that is on lacks `when` or `place`, you MUST NOT guess that part.'* ]] || false
}

@test "orch definition: placement — the desk runs the command and puts its output lines into the brief" {
  run section "$ORCH" "Agent calls"
  one=$(flat <<<"$output")
  [[ "$one" == *'`placement`: just before you place the work, run the text as a command yourself.'* ]] || false
  [[ "$one" == *'fill in `<cwd>` (where the work goes) and `<brief-file>` (a file that holds the brief)'* ]] || false
  [[ "$one" == *'Put the output lines into the brief as printed, like the `Done when:` line.'* ]] || false
  [[ "$one" == *"Tell the session to copy them into its done-report."* ]] || false
}

@test "orch definition: a placement command that fails never blocks the placement" {
  run section "$ORCH" "Agent calls"
  one=$(flat <<<"$output")
  [[ "$one" == *"A command that fails MUST NOT block the placement."* ]] || false
  [[ "$one" == *"a non-zero exit, no end within 30 seconds, or no output"* ]] || false
  [[ "$one" == *"add nothing, place the work, and record the failure in the timeline"* ]] || false
}

@test "orch definition: the scoring rule is optional — no rule, no log — and the log command is written once" {
  run section "$ORCH" "Agent calls"
  one=$(flat <<<"$output")
  [[ "$one" == *"When an entry has no scoring rule, you MUST NOT log it."* ]] || false
  [[ "$one" == *"That entry is scored elsewhere."* ]] || false
  [[ "$one" == *"the name to log under"* ]] || false
  [ "$(grep -c 'agent-scout log <name> ok|miss|corrected --ref <slug>' "$ORCH")" = 1 ]
  grep -q 'agent-scout log <name> ok|miss|corrected --ref <slug>' <<<"$output"
}

@test "orch definition: Placing work and the completion review point at the rule and name no checker" {
  section "$ORCH" "Placing work" | grep -q 'Apply each `placement` and `brief head` entry whose condition holds for this brief (Agent calls)'
  section "$ORCH" "During the day" | grep -q 'Agent calls: apply each `completion review` entry whose condition holds'
  ! section "$ORCH" "Placing work" | grep -qi 'checker' || false
  ! section "$ORCH" "During the day" | grep -qi 'checker'
}

@test "orch definition: an old one-line profile entry keeps its place and trigger, without a question" {
  run section "$ORCH" "Agent calls"
  one=$(flat <<<"$output")
  [[ "$one" == *"Older profiles also list an entry as one line: a role and an agent's name."* ]] || false
  [[ "$one" == *"without asking"* ]] || false
  [[ "$one" == *'a scope checker — when: research, investigation or design-judgement work. Place: `brief head`.'* ]] || false
  [[ "$one" == *"Text: call that agent before the first search or edit."* ]] || false
  # the drift checker is triggered by the session's commits, not by its cwd
  [[ "$one" == *"a layer drift checker — when: the session's commits make layer drift possible (completion review), whatever its cwd."* ]] || false
  [[ "$one" == *'Place: `completion review`. Text: call that agent before the close and report the result.'* ]] || false
  [[ "$one" == *"Score both under the agent's name: \`corrected\` when the user corrected the result, else \`ok\` when the agent card's \`done_when\` passed, else \`miss\`."* ]] || false
}

@test "orch definition: the layer-drift description and fallback stay in the completion review" {
  run section "$ORCH" "During the day"
  one=$(flat <<<"$output")
  [[ "$one" == *"lower layers (L2 persona, L3 domain pack) may hold same-named hooks, skills, scripts or agents"* ]] || false
  [[ "$one" == *"layer drift is possible"* ]] || false
  [[ "$one" == *'If no entry that is on covers layer drift, add one line to `결정 필요`: propose a drift-check agent through `/agent-scout`, with this session as evidence.'* ]] || false
}

@test "orch-local seed: the two migrated entries, in the new format, off until a text is filled in" {
  run section "$SEED" "Agent calls"
  entries=$(nocomment <<<"$output")
  [ "$(grep -c '^- ' <<<"$entries")" = 2 ]
  for part in when place text score; do
    [ "$(grep -c "^  - $part:" <<<"$entries")" = 2 ]
  done
  [ "$(grep -c '^  - text: *$' <<<"$entries")" = 2 ]        # no text outside a comment: both entries are off
  [ "$(grep -c '^  - score: *$' <<<"$entries")" = 2 ]
  grep -A4 '^- Scope checker$' <<<"$entries" | grep -q '^  - when: kind research, investigation or design judgement$'
  grep -A4 '^- Scope checker$' <<<"$entries" | grep -q '^  - place: brief head$'
  # the drift checker is triggered by commits, and names its layers; it is not a cwd condition
  grep -A4 '^- Layer drift checker$' <<<"$entries" | grep -q "^  - when: the session's commits touch a hook, skill, script or agent file, and another layer has a file of the same name; layers: "
  ! grep -A4 '^- Layer drift checker$' <<<"$entries" | grep -q 'when: cwd under' || false
  grep -A4 '^- Layer drift checker$' <<<"$entries" | grep -q '^  - place: completion review$'
  # the text and score to turn on wait in a comment on their own line
  grep -q '^  - text: <!-- Before your first search or edit, call the agent `<name>` with this brief. -->$' <<<"$output"
  grep -q '^  - text: <!-- Before this session is closed, call the agent `<name>` on your commits and report its result. -->$' <<<"$output"
}

@test "orch-local seed: a score states its order — corrected, otherwise ok, else miss" {
  run section "$SEED" "Agent calls"
  [ "$(grep -c "^  - score: <!-- <name>: corrected if the user corrected the .* after the call, otherwise ok if the agent card's done_when passed, else miss -->$" <<<"$output")" = 2 ]
  grep -q -- '- score: <name>: corrected if <...>, otherwise ok if <...>, else miss  *(optional)' <<<"$output"
  grep -q 'No score = the desk logs nothing for the entry' <<<"$output"
  grep -q 'agent-scout log <name> ok|miss|corrected --ref <slug>' <<<"$output"
}

@test "orch-local seed: the format names the three places, and a placement example with generic names" {
  run section "$SEED" "Agent calls"
  grep -q -- '- place: placement | brief head | completion review' <<<"$output"
  grep -q -- '- text: <the literal text for that place>' <<<"$output"
  grep -q 'place `placement`: text is a command. The desk runs it just before it places the work' <<<"$output"
  grep -q 'A command that fails (non-zero exit, no end within 30 seconds, no output) adds nothing and never' <<<"$output"
  grep -q 'An entry with an empty `text:` is off' <<<"$output"
  ex=$(sed -n '/Example of a `placement` entry/,/-->/p' <<<"$output")
  grep -q -- '- when: cwd under `~/work/widgetdb`, `~/work/notes`' <<<"$ex"
  grep -q -- '- place: placement' <<<"$ex"
  grep -q -- '- text: `widget-ref <cwd> <brief-file>`' <<<"$ex"
  ! grep -q -- '- score:' <<<"$ex" || false
  grep -q 'the one line `Ref: <id>`' <<<"$ex"
}

@test "orch-local seed: every place it uses is one the definition knows" {
  run bash -c 'python3 -c "import re,sys; sys.stdout.write(re.sub(r\"<!--.*?-->\", \"\", open(sys.argv[1]).read(), flags=re.S))" "$1" | sed -n "s/^  - place: //p" | sort -u' _ "$SEED"
  [ "$output" = $'brief head\ncompletion review' ]
  grep -q '`placement`, `brief head` or `completion review`' "$ORCH"
}

@test "orch definition: brief head — opening lines, one per entry in profile order, under a Kind: root line" {
  run section "$ORCH" "Agent calls"
  one=$(flat <<<"$output")
  # several entries may hold for one brief, and a new-root brief already has its first line
  [[ "$one" == *"Write one line per entry, in the profile's order, at the top of the brief."* ]] || false
  [[ "$one" == *'A `Kind: root` line stays first: `sib spawn --root` adds it above them.'* ]] || false
  # the marker rule this must not break is still there
  section "$ORCH" "Placing work" | grep -q 'which makes the brief.s first line `Kind: root`. Do not type the marker by hand'
  # the older name of the place still works
  [[ "$one" == *'Older profiles: an entry that says `brief first line` means `brief head`.'* ]] || false
  section "$SEED" "Agent calls" | flat | grep -q 'one line per entry, in the order of this file, after a `Kind: root` line when the brief has one'
  section "$SEED" "Agent calls" | flat | grep -q '`brief first line` is the older name of this place and still works'
}

@test "orch definition: completion review asks the session for a missing required field" {
  grep -q 'the fields a done-report carries (`Report fields`)' "$ORCH"
  run section "$ORCH" "During the day"
  one=$(flat <<<"$output")
  [[ "$one" == *"Report fields: the local profile's \`Report fields\` MAY name tracked roots and required fields."* ]] || false
  [[ "$one" == *"When a done-report from a tracked root lacks a required field, you MUST ask the session for it."* ]] || false
  [[ "$one" == *"the report's ledger record lists the fields under \`missing\`"* ]] || false
  [[ "$one" == *"Nothing declared means nothing to check."* ]] || false
}

@test "orch-local seed: Report fields declares nothing, in the two lines brief reads" {
  run section "$SEED" "Report fields"
  decl=$(nocomment <<<"$output")
  [ "$(grep -c . <<<"$decl")" = 2 ]
  grep -q '^- Tracked roots:$' <<<"$decl"
  grep -q '^- Required fields:$' <<<"$decl"
}

@test "orch-local seed: installed as is, it makes brief report check nothing" {
  export HOME="$BATS_TEST_TMPDIR/home"
  mkdir -p "$HOME/bin" "$HOME/.cache/cmux" "$HOME/.config/cmux" "$HOME/work/widgetdb"
  cp "$SEED" "$HOME/.config/cmux/orch-local.md"
  export BRIEF_CMUX="$HOME/bin/cmux" BRIEF_DESK_PANEL=DESK-PANEL BRIEF_PATROL_MIN=0 CMUX_PANEL_ID=AAAA-PANEL
  export XDG_DATA_HOME="$HOME/xdg"
  cat > "$BRIEF_CMUX" <<'EOF'
#!/usr/bin/env bash
case "$1 $2" in
  "current --json") echo '{"items":[{"label":"Task A","cwd":"~/work/widgetdb","agents":[{"kind":"claude","state":"idle","session_id":"sid-a","last_activity_at":"2026-11-19T02:10:00Z"}],"projections":[{"panel_id":"AAAA-PANEL","workspace_id":"W1"}]}]}' ;;
  "agent inbox") echo '{"messages":[]}' ;;
  "agent message") echo '{"id":"m1","state":"queued"}' ;;
  *) : ;;
esac
EOF
  chmod +x "$BRIEF_CMUX"
  cd "$HOME/work/widgetdb"       # the comment's example root: an example is not a declaration
  run bash -c 'python3 "$1" report "done-report: ready" 2>"$2"' _ "$ROOT/cmux/brief" "$HOME/err"
  [ "$status" -eq 0 ]
  [ ! -s "$HOME/err" ]
}

@test "orch definition: the ledger is read under the desk's own subscriber name" {
  section "$ORCH" "Tools" | grep -q '`brief ledger --subscriber desk`'
  section "$ORCH" "Tools" | grep -q "You MUST NOT read the ledger under another subscriber's name"
}

@test "README: Desk reports names the ledger, its command and limit, and the profile sections" {
  run section "$ROOT/README.md" "Desk reports"
  one=$(flat <<<"$output")
  [[ "$one" == *'`~/.cache/cmux/brief-ledger.jsonl`'* ]] || false
  [[ "$one" == *'`brief ledger --subscriber <name> [--peek|--ack] [--upto <seq>]`'* ]] || false
  [[ "$one" == *"at most 64 characters"* ]] || false
  [[ "$one" == *'`## Report fields`'* ]] || false
  [[ "$one" == *'`- Tracked roots:`'*'`- Required fields:`'* ]] || false
  [[ "$one" == *'`Agent calls`'* ]] || false
}
