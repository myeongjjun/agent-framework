#!/usr/bin/env bats
# brief report: the machine-local profile may declare tracked roots and the fields a done-report from
# there carries (`## Report fields` in orch-local.md). A done-report sent from under a tracked root
# that lacks a field gets one warning line on stderr and is still sent. Nothing declared, nothing
# checked. A field counts at the start of a line or segment, with a value.
# Fake roots, field names and values only (architecture-l1-environment-neutral.R5).

BRIEF="$BATS_TEST_DIRNAME/../cmux/brief"
A=AAAA-PANEL
DESK=DESK-PANEL

setup() {
  export HOME="$BATS_TEST_TMPDIR/home"
  mkdir -p "$HOME/bin" "$HOME/.cache/cmux" "$HOME/.config/cmux" "$HOME/work/widgetdb/sub" "$HOME/work/widgetdb-old" "$HOME/else"
  export BRIEF_CMUX="$HOME/bin/cmux" BRIEF_DESK_PANEL="$DESK" BRIEF_PATROL_MIN=0 CMUX_PANEL_ID="$A"
  export XDG_DATA_HOME="$HOME/xdg"
  export STUB="$HOME/stub"; mkdir -p "$STUB"
  PROFILE="$HOME/.config/cmux/orch-local.md"
  ERR="$STUB/err"
  session_cwd "~/else"
  echo '{"messages":[]}' > "$STUB/inbox.json"
  cat > "$BRIEF_CMUX" <<'EOF'
#!/usr/bin/env bash
printf 'cmux' >> "$STUB/calls"; printf ' [%s]' "$@" >> "$STUB/calls"; echo >> "$STUB/calls"
case "$1 $2" in
  "current --json") cat "$STUB/current.json" ;;
  "agent inbox") cat "$STUB/inbox.json" ;;
  "agent message") echo '{"id":"m1","state":"queued"}' ;;
  "list-workspaces --json") echo '{"workspaces":[]}' ;;
  *) : ;;
esac
EOF
  chmod +x "$BRIEF_CMUX"
  cd "$HOME/else"
}

session_cwd() {  # the cwd cmux reports for this session
  cat > "$STUB/current.json" <<EOF
{"items":[{"label":"Task A","cwd":"$1","agents":[{"kind":"claude","state":"idle","session_id":"sid-a","last_activity_at":"2026-11-19T02:10:00Z"}],"projections":[{"panel_id":"$A","workspace_id":"W1"}]}]}
EOF
}

declare_fields() {  # the profile: other sections around the declaration
  cat > "$PROFILE" <<'EOF'
# orch local profile

## Approvals
- Approval rule:

## Report fields
<!-- Example:  - Tracked roots: `~/else`
               - Required fields: `owner:` -->
- Tracked roots: `~/work/widgetdb`, `~/work/notes`
- Required fields: `ref:`, `record:`

## Agent calls
- Tracked roots: `~/else`
EOF
}

report() {  # run `brief report "$1"`, stdout in $output, stderr in $ERR
  run bash -c 'python3 "$1" report "$2" 2>"$3"' _ "$BRIEF" "$1" "$ERR"
}

quiet() { report "$1"; [ "$status" -eq 0 ]; [ ! -s "$ERR" ]; }          # sent, no warning
warns() {  # $1 report text, $2 the fields the one warning line names
  report "$1"
  [ "$status" -eq 0 ]
  [ "$(wc -l < "$ERR" | tr -d ' ')" = 1 ]
  grep -qF "필수 항목이 없습니다: $2 —" "$ERR"
}

sent() { grep -qF "[agent] [message] [$DESK]" "$STUB/calls"; }

@test "report fields: nothing declared → no check, also under any folder" {
  cd "$HOME/work/widgetdb"
  quiet "done-report: ready"
  cat > "$PROFILE" <<'EOF'
## Report fields
- Tracked roots:
- Required fields:
EOF
  quiet "done-report: ready"
}

@test "report fields: a done-report under a tracked root without a field → one stderr line, still sent, exit 0" {
  declare_fields; cd "$HOME/work/widgetdb/sub"
  warns "done-report: ready
did: tuned the index
ref: note 12" "record:"
  [[ "$output" == *"데스크에 보냄"* ]] || false
  sent
  grep -q '"msg": "m1"' "$HOME/.cache/cmux/brief-reports.jsonl"
}

@test "report fields: every field missing → both named in the one line; the ledger entry lists them" {
  declare_fields; cd "$HOME/work/widgetdb"
  warns "done-report: ready | did: x" "ref:, record:"
  grep -qF '"missing":["ref:","record:"]' "$HOME/.cache/cmux/brief-ledger.jsonl"
}

@test "report fields: a field at the start of a line or segment counts — every separator, bullet, bold, any case" {
  declare_fields; cd "$HOME/work/widgetdb"
  quiet "done-report: ready
did: x
ref: note 12
record: card 3"
  quiet "done-report: ready | did: x | ref: note 12 | record: card 3"
  quiet "done-report: ready / did: x / ref: note 12 / record: none (lookup only)"
  quiet "done-report: ready · ref: note 12 · record: card 3"
  quiet "done-report: ready
- ref: note 12
* record: card 3"
  quiet "done-report: ready
- **ref:** note 12
- **Record**: card 3"
  quiet "done-report: ready
REF: note 12
  record : card 3"
  ! grep -q '"missing"' "$HOME/.cache/cmux/brief-ledger.jsonl"
}

@test "report fields: a field needs a value — an empty one is missing" {
  declare_fields; cd "$HOME/work/widgetdb"
  warns "done-report: ready
ref:
record:   " "ref:, record:"
  warns "done-report: ready | ref: note 12 | record: **" "record:"
}

@test "report fields: a sentence that mentions the label does not carry the field" {
  declare_fields; cd "$HOME/work/widgetdb"
  warns "done-report: ready
did: will add ref: and record: later" "ref:, record:"
  warns "done-report: ready | href: x | pre-record: y | the record: z" "ref:, record:"
}

@test "report fields: a done-report with a bold or bulleted header is checked like any other" {
  declare_fields; cd "$HOME/work/widgetdb"
  warns "**done-report:** ready
did: x" "ref:, record:"
  warns "- Done-report: not-ready" "ref:, record:"
  warns "**done-report: parked**" "ref:, record:"
}

@test "report fields: a folder outside the tracked roots is not checked, nor a sibling with the same prefix" {
  declare_fields
  quiet "done-report: ready"
  cd "$HOME/work/widgetdb-old"
  quiet "done-report: ready"
}

@test "report fields: the folder is the one the report is sent from, not the session's" {
  declare_fields; session_cwd "~/work/widgetdb"
  quiet "done-report: ready"                      # sent from ~/else: not tracked, whatever the session's folder
  session_cwd "~/else"; cd "$HOME/work/widgetdb"
  warns "done-report: ready" "ref:, record:"      # sent from a tracked root
}

@test "report fields: a report that is not a done-report (an answer to the desk) is not checked" {
  declare_fields; cd "$HOME/work/widgetdb"
  quiet "answer: option 1"
  sent
}

@test "report fields: an example inside a comment and a line in another section are not the declaration" {
  declare_fields          # the comment names ~/else and owner:, and Agent calls repeats a Tracked roots line
  quiet "done-report: ready"
  cd "$HOME/work/widgetdb"
  quiet "done-report: ready | ref: a | record: b"          # owner: is not required
}

@test "report fields: labels with and without backticks on one line are all kept" {
  cat > "$PROFILE" <<'EOF'
## Report fields
- Tracked roots: `~/work/notes`, ~/work/widgetdb
- Required fields: `ref:`, record, owner:
EOF
  cd "$HOME/work/widgetdb"
  warns "done-report: ready | ref: a" "record:, owner:"
  quiet "done-report: ready | ref: a | record: b | owner: c"
}

@test "report fields: a collab worker reports to its caller, so the desk's fields are not asked of it" {
  declare_fields
  WT="$HOME/work/widgetdb/wt"; mkdir -p "$XDG_DATA_HOME/sib/state" "$WT"
  git -C "$WT" init -q
  printf '%s\n' slug=w-claude agent=claude surface=surface:90 "worktree=$WT" worktree_managed=1 \
    spawner_surface=surface:5 > "$XDG_DATA_HOME/sib/state/w-claude.env"
  cd "$WT"
  quiet "done-report: ready"
}

@test "report fields: a field name may hold an underscore or a hyphen" {
  cat > "$PROFILE" <<'EOF'
## Report fields
- Tracked roots: `~/work/widgetdb`
- Required fields: `artifact_id:`, `build-id:`
EOF
  cd "$HOME/work/widgetdb"
  quiet "done-report: ready | artifact_id: a 1 | build-id: b 2"
  quiet "done-report: ready
- **artifact_id:** a 1
- __Build-ID__: b 2"
  warns "done-report: ready | build-id: b 2" "artifact_id:"
  warns "done-report: ready | artifact: a 1 | id: b 2" "artifact_id:, build-id:"      # a part of the name is not the name
}

@test "report fields: a report with CRLF line ends — an empty value stays empty, a given one counts" {
  declare_fields; cd "$HOME/work/widgetdb"
  warns "$(printf 'done-report: ready\r\nref:\r\nrecord: card 3\r\n')" "ref:"
  warns "$(printf 'done-report: ready\r\nref: \t\r\nrecord:\r')" "ref:, record:"
  quiet "$(printf 'done-report: ready\r\nref: note 12\r\nrecord: card 3\r\n')"
}
