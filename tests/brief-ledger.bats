#!/usr/bin/env bats
# brief ledger: every `brief report` is kept in full in an append-only ledger that the desk never
# empties, and each subscriber reads it behind its own cursor. The desk's report file and patrol
# are a separate flow and stay as they were (tests/brief-report.bats).
# The ledger is written first, before anything calls cmux (ADR-007: the record comes first), so a
# session's title and id come from what the last patrol saw.

BRIEF="$BATS_TEST_DIRNAME/../cmux/brief"
A=AAAA-PANEL
DESK=DESK-PANEL

setup() {
  export HOME="$BATS_TEST_TMPDIR/home"
  mkdir -p "$HOME/bin" "$HOME/.cache/cmux" "$HOME/work"
  export BRIEF_CMUX="$HOME/bin/cmux" BRIEF_DESK_PANEL="$DESK" BRIEF_PATROL_MIN=0 CMUX_PANEL_ID="$A"
  export XDG_DATA_HOME="$HOME/xdg"
  export STUB="$HOME/stub"; mkdir -p "$STUB"
  LEDGER="$HOME/.cache/cmux/brief-ledger.jsonl"
  cat > "$STUB/current.json" <<EOF
{"items":[{"label":"Task A","cwd":"~/work","agents":[{"kind":"claude","state":"idle","session_id":"sid-a","last_activity_at":"2026-11-19T02:10:00Z"}],"projections":[{"panel_id":"$A","workspace_id":"W1"}]}]}
EOF
  echo '{"messages":[]}' > "$STUB/inbox.json"
  cat > "$BRIEF_CMUX" <<'EOF'
#!/usr/bin/env bash
printf 'cmux' >> "$STUB/calls"; printf ' [%s]' "$@" >> "$STUB/calls"; echo >> "$STUB/calls"
case "$1 $2" in
  "current --json") [ -n "${STUB_NO_CMUX:-}" ] && exit 0; cat "$STUB/current.json" ;;
  "agent inbox") cat "$STUB/inbox.json" ;;
  "agent message")
    [ -n "${STUB_SEND_FAIL:-}" ] && { echo "Error: not_found" >&2; exit 1; }
    echo '{"id":"m1","state":"queued"}' ;;
  "list-workspaces --json") echo '{"workspaces":[]}' ;;
  *) : ;;
esac
EOF
  chmod +x "$BRIEF_CMUX"
  cd "$HOME/work"
}

field() {  # $1 record number (1-based), $2 key → that record's value. Records end at "\n" only.
  python3 -c 'import json,sys; v=json.loads(open(sys.argv[1], encoding="utf-8").read().split("\n")[int(sys.argv[2])-1]).get(sys.argv[3]); print(v if not isinstance(v,(list,dict)) else json.dumps(v))' "$LEDGER" "$1" "$2"
}

cursor() {  # $1 subscriber, $2 key → that value of its cursor file
  python3 -c 'import json,sys; print(json.load(open(sys.argv[1]))[sys.argv[2]])' "$HOME/.cache/cmux/brief-ledger-cursors/$1.json" "$2"
}

seqs() {  # the seq of each JSON line on stdin, space-separated
  python3 -c 'import json,sys; print(" ".join(str(json.loads(l)["seq"]) for l in sys.stdin if l.strip()))'
}

@test "ledger: a report is kept whole — text past 100 characters, cwd, title, panel, time, seq" {
  long="done-report: ready
did: $(printf 'x%.0s' $(seq 1 150))
remaining: none"
  [ ${#long} -gt 100 ]
  before=$(date +%s)
  python3 "$BRIEF" patrol                       # a patrol has seen this session: its title and id are on record
  run python3 "$BRIEF" report "$long"
  [ "$status" -eq 0 ]
  [ "$(wc -l < "$LEDGER" | tr -d ' ')" = 1 ]
  [ "$(field 1 text)" = "$long" ]
  [ "$(field 1 seq)" = 1 ]
  [ "$(field 1 cwd)" = "$(pwd -P)" ]            # the folder the report was sent from
  [ "$(field 1 session_cwd)" = "~/work" ]       # the session's folder, as the last patrol saw it
  [ "$(field 1 title)" = "Task A" ]
  [ "$(field 1 panel)" = "$A" ]
  [ "$(field 1 to)" = desk ]
  [ "$(field 1 state)" = ready ]
  [ "$(field 1 kind)" = work ]
  [ "$(field 1 session)" = sid-a ]
  [ "$(field 1 at)" -ge "$before" ]
}

@test "ledger: the desk drains its own report file; the ledger keeps every report" {
  unset BRIEF_DESK_PANEL
  python3 "$BRIEF" report "done-report: not-ready"
  export BRIEF_DESK_PANEL="$DESK"
  python3 "$BRIEF" report "done-report: ready"
  CMUX_PANEL_ID="$DESK" run python3 "$BRIEF" patrol --read
  [ "$status" -eq 0 ]
  [[ "$output" == *'"ev":"report"'* ]] || false
  [ ! -s "$HOME/.cache/cmux/brief-reports.jsonl" ]
  [ "$(wc -l < "$LEDGER" | tr -d ' ')" = 2 ]
  [ "$(field 1 text)" = "done-report: not-ready" ]
  [ "$(field 2 text)" = "done-report: ready" ]
}

@test "ledger: default read prints the entries after the cursor and advances it" {
  python3 "$BRIEF" report "one"
  python3 "$BRIEF" report "two"
  run python3 "$BRIEF" ledger --subscriber tracker-sync
  [ "$status" -eq 0 ]
  [ "$(seqs <<<"$output")" = "1 2" ]
  [[ "$output" == *'"text":"one"'*'"text":"two"'* ]] || false
  run python3 "$BRIEF" ledger --subscriber tracker-sync
  [ "$status" -eq 0 ]
  [ -z "$output" ]
  python3 "$BRIEF" report "three"
  run python3 "$BRIEF" ledger --subscriber tracker-sync --ack
  [ "$(seqs <<<"$output")" = "3" ]
  [ "$(wc -l < "$LEDGER" | tr -d ' ')" = 3 ]   # reading never removes a line
}

@test "ledger: --peek does not advance the cursor" {
  python3 "$BRIEF" report "one"
  run python3 "$BRIEF" ledger --subscriber s1 --peek
  [ "$(seqs <<<"$output")" = "1" ]
  run python3 "$BRIEF" ledger --subscriber s1 --peek
  [ "$(seqs <<<"$output")" = "1" ]
  [ ! -e "$HOME/.cache/cmux/brief-ledger-cursors/s1.json" ]
  run python3 "$BRIEF" ledger --subscriber s1
  [ "$(seqs <<<"$output")" = "1" ]
  run python3 "$BRIEF" ledger --subscriber s1 --peek
  [ -z "$output" ]
}

@test "ledger: each subscriber has its own cursor, and a new one starts at the first entry" {
  python3 "$BRIEF" report "one"
  python3 "$BRIEF" ledger --subscriber s1 >/dev/null
  python3 "$BRIEF" report "two"
  run python3 "$BRIEF" ledger --subscriber s2
  [ "$(seqs <<<"$output")" = "1 2" ]
  run python3 "$BRIEF" ledger --subscriber s1
  [ "$(seqs <<<"$output")" = "2" ]
}

@test "ledger: --upto acks only what was processed; a report that came in between is not skipped" {
  python3 "$BRIEF" report "one"
  python3 "$BRIEF" report "two"
  run python3 "$BRIEF" ledger --subscriber s1 --peek
  [ "$(seqs <<<"$output")" = "1 2" ]
  python3 "$BRIEF" report "three"            # arrives while the subscriber works on 1 and 2
  run python3 "$BRIEF" ledger --subscriber s1 --ack --upto 2
  [ "$(seqs <<<"$output")" = "1 2" ]
  run python3 "$BRIEF" ledger --subscriber s1
  [ "$(seqs <<<"$output")" = "3" ]
}

@test "ledger: subscriber names are plain [a-z0-9-], 64 characters at most; anything else is refused and moves nothing" {
  python3 "$BRIEF" report "one"
  long65=$(printf 'a%.0s' $(seq 1 65))
  for bad in "Tracker" "a_b" "a/b" "../x" "a b" "" "-s1" "--peek" "$long65"; do
    run python3 "$BRIEF" ledger --subscriber "$bad"
    [ "$status" -ne 0 ]
    [[ "$output" == *"[a-z0-9-]"* ]] || false
  done
  run python3 "$BRIEF" ledger
  [ "$status" -ne 0 ]
  run python3 "$BRIEF" ledger --subscriber s1 --peek --ack
  [ "$status" -ne 0 ]
  run python3 "$BRIEF" ledger --subscriber s1 --bogus
  [ "$status" -ne 0 ]
  [ -z "$(ls "$HOME/.cache/cmux/brief-ledger-cursors" 2>/dev/null | grep -v '\.lock$')" ]
  run python3 "$BRIEF" ledger --subscriber "${long65%a}" --peek     # 64 characters: the longest name
  [ "$status" -eq 0 ]
  [ "$(seqs <<<"$output")" = "1" ]
  python3 "$BRIEF" --help | grep -q '64자까지'                       # the limit is in the help
}

@test "ledger: concurrent reports each get their own line and seq" {
  for i in 1 2 3 4 5 6 7 8; do
    python3 "$BRIEF" report "done-report: ready
did: job $i" >/dev/null 2>&1 &
  done
  wait
  run python3 - "$LEDGER" <<'PY'
import json, sys
rows = [json.loads(l) for l in open(sys.argv[1])]          # every line is whole JSON
assert sorted(r["seq"] for r in rows) == list(range(1, 9)), [r["seq"] for r in rows]
assert [r["seq"] for r in rows] == sorted(r["seq"] for r in rows)   # file order is seq order
assert sorted(r["text"] for r in rows) == sorted(f"done-report: ready\ndid: job {i}" for i in range(1, 9))
PY
  [ "$status" -eq 0 ]
}

@test "ledger: concurrent readers of one subscriber never both take the same entry" {
  for i in 1 2 3 4 5 6; do python3 "$BRIEF" report "r$i" >/dev/null; done
  for i in 1 2 3 4; do python3 "$BRIEF" ledger --subscriber s1 > "$STUB/read.$i" & done
  wait
  [ "$(cat "$STUB"/read.* | seqs)" = "1 2 3 4 5 6" ]
}

@test "ledger: a line cut off mid-write does not swallow the next report" {
  python3 "$BRIEF" report "one"
  printf '{"seq": 2, "text": "cut' >> "$LEDGER"
  python3 "$BRIEF" report "two"
  run python3 "$BRIEF" ledger --subscriber s1
  [[ "$output" == *'"text":"one"'*'"text":"two"'* ]] || false
  [ "$(seqs <<<"$output")" = "1 2" ]
}

@test "ledger: a ledger that was started over is read from its first entry again, also within the same second" {
  python3 "$BRIEF" report "old one"
  python3 "$BRIEF" report "old two"
  python3 "$BRIEF" ledger --subscriber s1 >/dev/null
  rm "$LEDGER"                                  # no wait: the new entries may carry the same seq and second
  python3 "$BRIEF" report "new one"
  python3 "$BRIEF" report "new two"
  run python3 "$BRIEF" ledger --subscriber s1
  [ "$status" -eq 0 ]
  [[ "$output" == *'"text":"new one"'*'"text":"new two"'* ]] || false
  run python3 "$BRIEF" ledger --subscriber s1
  [ -z "$output" ]
}

@test "ledger: started over in place — same file, same seq and time at the cursor — is still detected" {
  python3 "$BRIEF" report "old one"
  python3 "$BRIEF" report "old two"
  python3 "$BRIEF" ledger --subscriber s1 >/dev/null
  # rewrite the same file (same inode) with other records: the one at seq 2 keeps its seq and its second,
  # and the file is longer than the cursor position
  python3 - "$LEDGER" <<'PY'
import json, sys
rows = [json.loads(l) for l in open(sys.argv[1]).read().split("\n") if l]
with open(sys.argv[1], "r+") as f:
    f.seek(0); f.truncate()
    for seq, text in ((1, "a much longer first record than before " * 4), (2, "new two"), (3, "new three")):
        f.write(json.dumps({**rows[min(seq, 2) - 1], "seq": seq, "text": text}) + "\n")
PY
  run python3 "$BRIEF" ledger --subscriber s1
  [ "$status" -eq 0 ]
  [ "$(seqs <<<"$output")" = "1 2 3" ]
}

@test "ledger: a ledger cut shorter than the cursor is read from its first entry again" {
  python3 "$BRIEF" report "one"; python3 "$BRIEF" report "two"; python3 "$BRIEF" report "three"
  python3 "$BRIEF" ledger --subscriber s1 >/dev/null
  head -n 1 "$LEDGER" > "$LEDGER.keep" && cat "$LEDGER.keep" > "$LEDGER"     # same file, now one record
  run python3 "$BRIEF" ledger --subscriber s1
  [ "$(seqs <<<"$output")" = "1" ]
}

@test "ledger: no desk open, or the send refused — the report is in the ledger all the same" {
  unset BRIEF_DESK_PANEL
  python3 "$BRIEF" report "no desk"
  export BRIEF_DESK_PANEL="$DESK"
  STUB_SEND_FAIL=1 python3 "$BRIEF" report "refused"
  run python3 "$BRIEF" ledger --subscriber s1
  [[ "$output" == *'"text":"no desk"'*'"text":"refused"'* ]] || false
}

@test "ledger: cmux gives no session list — the report cannot be sent (exit 4) but is in the ledger" {
  STUB_NO_CMUX=1 BRIEF_CMUX_TIMEOUT=1 run python3 "$BRIEF" report "done-report: ready
did: x"
  [ "$status" -eq 4 ]
  [ "$(field 1 text)" = "done-report: ready
did: x" ]
  [ "$(field 1 panel)" = "$A" ]
  [ "$(field 1 cwd)" = "$(pwd -P)" ]
  [[ "$output" == *"원문은 원장에 남았습니다"* ]] || false     # the session is told where the report is
}

@test "ledger: the cmux executable is missing — no traceback, exit 4, and the report is in the ledger" {
  BRIEF_CMUX="$HOME/bin/no-such-cmux" run python3 "$BRIEF" report "done-report: ready"
  [ "$status" -eq 4 ]
  [[ "$output" != *"Traceback"* ]] || false
  [[ "$output" == *"원문은 원장에 남았습니다"* ]] || false
  [ "$(field 1 text)" = "done-report: ready" ]
  [ "$(field 1 cwd)" = "$(pwd -P)" ]
}

@test "ledger: another command that cannot reach cmux still says nothing changed" {
  STUB_NO_CMUX=1 BRIEF_CMUX_TIMEOUT=1 run python3 "$BRIEF" sessions
  [ "$status" -eq 4 ]
  [[ "$output" == *"바뀐 것 없음"* ]] || false
  [ ! -e "$LEDGER" ]
}

@test "ledger: a report from stdin is kept exactly, leading and trailing whitespace too" {
  printf '  done-report: ready\n\tdid: x  \n\n' > "$STUB/in"
  python3 "$BRIEF" report - < "$STUB/in"
  python3 - "$LEDGER" "$STUB/in" <<'PY'
import json, sys
row = json.loads(open(sys.argv[1], encoding="utf-8").read().split("\n")[0])
assert row["text"] == open(sys.argv[2], encoding="utf-8").read(), repr(row["text"])
assert row["state"] == "ready"
PY
  grep -qF '"text": "done-report: ready\n\tdid: x"' "$HOME/.cache/cmux/brief-reports.jsonl"   # the desk's copy is trimmed, as before
}

@test "ledger: a record ends at a newline only — U+2028, U+2029 and U+0085 in a report do not split it" {
  python3 "$BRIEF" report "one"
  python3 "$BRIEF" report "$(printf 'two a\xe2\x80\xa8b\xe2\x80\xa9c\xc2\x85d')"
  python3 "$BRIEF" report "three"
  python3 "$BRIEF" report "four"
  python3 "$BRIEF" ledger --subscriber s1 > "$STUB/out"
  python3 - "$LEDGER" "$STUB/out" <<'PY'
import json, sys
for path in sys.argv[1:]:
    data = open(path, encoding="utf-8").read()
    rows = [json.loads(l) for l in data.split("\n") if l]
    assert [r["seq"] for r in rows] == [1, 2, 3, 4], (path, [r["seq"] for r in rows])     # not 1, 2, 2, 3
    assert rows[1]["text"] == "two a\u2028b\u2029c\x85d", repr(rows[1]["text"])
    assert len(data.splitlines()) == 4, path          # a reader that splits on any line separator sees 4 lines too
PY
}

@test "ledger: a record written with a raw U+2028 is still one record for the next seq and for a reader" {
  printf '{"seq": 1, "at": 5, "text": "a\xe2\x80\xa8b"}\n' > "$LEDGER"
  python3 "$BRIEF" report "next"
  [ "$(field 2 seq)" = 2 ]
  run python3 "$BRIEF" ledger --subscriber s1
  [ "$(seqs <<<"$output")" = "1 2" ]
}

@test "ledger: a failed output keeps the entry for the next read" {
  python3 "$BRIEF" report "retry me"
  run python3 - "$BRIEF" <<'PY'
import os, subprocess, sys
r, w = os.pipe(); os.close(r)                 # nobody will ever read: the write fails
cmd = [sys.executable, sys.argv[1], "ledger", "--subscriber", "reader"]
with os.fdopen(w, "wb") as broken:
    p = subprocess.run(cmd, stdout=broken, stderr=subprocess.PIPE, text=True)
assert p.returncode == 1, p.returncode
assert "커서는 옮기지 않았습니다" in p.stderr and "Traceback" not in p.stderr, p.stderr
again = subprocess.run(cmd, capture_output=True, text=True)
assert '"text":"retry me"' in again.stdout, again.stdout
PY
  [ "$status" -eq 0 ]
  [ "$(cursor reader seq)" = 1 ]
}

@test "ledger: a reader stuck on its output does not hold up a report; the cursor is a byte position" {
  python3 -c 'print("done-report: ready\n" + "x" * 300000)' | python3 "$BRIEF" report -
  run python3 - "$BRIEF" <<'PY'
import subprocess, sys, time
brief = sys.argv[1]
slow = subprocess.Popen([sys.executable, brief, "ledger", "--subscriber", "slow"], stdout=subprocess.PIPE)
time.sleep(2)
assert slow.poll() is None, "the reader should be blocked: nobody reads its 300 kB of output"
subprocess.run([sys.executable, brief, "report", "sent while the reader is stuck"], check=True, timeout=30,
               stdout=subprocess.DEVNULL)
out = slow.stdout.read(); assert slow.wait() == 0
assert out.count(b"\n") == 1, out.count(b"\n")          # it printed the snapshot it took: the first record
PY
  [ "$status" -eq 0 ]
  [ "$(cursor slow seq)" = 1 ]
  [ "$(cursor slow pos)" = "$(head -n 1 "$LEDGER" | wc -c | tr -d ' ')" ]
  run python3 "$BRIEF" ledger --subscriber slow
  [ "$(seqs <<<"$output")" = "2" ]
  [ "$(cursor slow pos)" = "$(wc -c < "$LEDGER" | tr -d ' ')" ]
}

@test "ledger: the record is written before cmux is asked anything" {
  cat > "$BRIEF_CMUX" <<'EOF'
#!/usr/bin/env bash
# every cmux call first notes whether the ledger already holds a record
[ -s "$HOME/.cache/cmux/brief-ledger.jsonl" ] && echo yes >> "$STUB/ledger-first" || echo no >> "$STUB/ledger-first"
case "$1 $2" in
  "current --json") cat "$STUB/current.json" ;;
  "agent inbox") cat "$STUB/inbox.json" ;;
  "agent message") echo '{"id":"m1","state":"queued"}' ;;
  *) : ;;
esac
EOF
  run python3 "$BRIEF" report "done-report: ready"
  [ "$status" -eq 0 ]
  [ -s "$STUB/ledger-first" ]
  ! grep -q no "$STUB/ledger-first"
}

@test "ledger: no patrol has seen the session yet — the title is the folder name, and nothing is guessed" {
  run python3 "$BRIEF" report "done-report: ready"
  [ "$status" -eq 0 ]
  [ "$(field 1 title)" = work ]
  [ "$(field 1 panel)" = "$A" ]
  [ "$(field 1 session)" = None ]
  [ "$(field 1 slug)" = None ]                  # a sib slug is known for a collab worker only
}

@test "ledger: a collab worker's report is recorded as sent to its caller, with the worker's slug" {
  WT="$HOME/wt"; mkdir -p "$XDG_DATA_HOME/sib/state" "$WT"
  git -C "$WT" init -q
  printf '%s\n' slug=w-claude agent=claude surface=surface:90 "worktree=$WT" worktree_managed=1 \
    spawner_surface=surface:5 > "$XDG_DATA_HOME/sib/state/w-claude.env"
  cd "$WT"
  run python3 "$BRIEF" report "done-report: ready"
  [ "$status" -eq 0 ]
  [ ! -s "$HOME/.cache/cmux/brief-reports.jsonl" ]
  [ "$(field 1 to)" = caller ]
  [ "$(field 1 caller)" = surface:5 ]
  [ "$(field 1 slug)" = w-claude ]
}

@test "ledger: --help and an empty report add nothing" {
  run python3 "$BRIEF" report --help
  [ "$status" -eq 0 ]
  run python3 "$BRIEF" ledger --help
  [ "$status" -eq 0 ]
  [[ "$output" == *"brief ledger --subscriber"* ]] || false
  run python3 "$BRIEF" report "  "
  [ "$status" -ne 0 ]
  [ ! -e "$LEDGER" ]
}

@test "ledger: a ledger that cannot be written does not stop the report" {
  mkdir "$LEDGER"                       # a folder where the file belongs: every write fails
  run python3 "$BRIEF" report "done-report: ready"
  [ "$status" -eq 0 ]
  [[ "$output" == *"데스크에 보냄"* ]] || false
  [[ "$output" == *"원장에 못 적음"* ]] || false
  grep -q '"msg": "m1"' "$HOME/.cache/cmux/brief-reports.jsonl"
}

@test "ledger: a whole last record that only lacks its final newline keeps its seq — the next report gets the next one" {
  python3 "$BRIEF" report "one"
  printf '{"seq":2,"at":5,"text":"two, whole but without its newline"}' >> "$LEDGER"
  python3 "$BRIEF" report "three"
  python3 "$BRIEF" report "four"
  run python3 "$BRIEF" ledger --subscriber s1
  [ "$status" -eq 0 ]
  [ "$(seqs <<<"$output")" = "1 2 3 4" ]                    # not 1 2 2 3
  [[ "$output" == *'"text":"two, whole but without its newline"'*'"text":"three"'* ]] || false
}

@test "ledger: rewritten in place with a first record of the same length — the new record is not hidden" {
  python3 "$BRIEF" report "aaaa"
  python3 "$BRIEF" ledger --subscriber s1 >/dev/null
  size=$(wc -c < "$LEDGER" | tr -d ' ')
  # same file (same inode), same seq, same second, same byte length, other text
  python3 - "$LEDGER" <<'PY'
import sys
data = open(sys.argv[1], "rb").read()
new = data.replace(b'"text":"aaaa"', b'"text":"bbbb"')
assert new != data and len(new) == len(data)
with open(sys.argv[1], "r+b") as f:
    f.seek(0); f.truncate(); f.write(new)
PY
  [ "$(wc -c < "$LEDGER" | tr -d ' ')" = "$size" ]
  run python3 "$BRIEF" ledger --subscriber s1
  [ "$status" -eq 0 ]
  [[ "$output" == *'"text":"bbbb"'* ]] || false
  run python3 "$BRIEF" ledger --subscriber s1               # and it is taken once
  [ -z "$output" ]
}
