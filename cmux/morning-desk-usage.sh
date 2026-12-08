#!/usr/bin/env bash
# L1 morning-brief.sh extension (deployed as ~/.config/cmux/morning-brief.d/desk-usage.sh).
# Keeps a daily record of the desk's own token use and hands the desk one line about yesterday,
# so a desk cost change is measured over days, not judged from one day.
#  1. Backfills `brief desk-usage --day D --json` for the last DESK_USAGE_DAYS days that are
#     missing from days.jsonl (today is never recorded: it is not over).
#  2. Sends one `brief note` per day about yesterday: cost against the median of the earlier
#     recorded days, the 3-day trend, the largest part (the next thing to improve) and flags.
# It opens no pane and changes no desk definition.
set -uo pipefail
PATH="$HOME/.local/bin:/opt/homebrew/bin:/usr/bin:/bin:${PATH:-}"
BRIEF="${DESK_USAGE_BRIEF:-brief}"
DATA="${DESK_USAGE_DATA:-${XDG_DATA_HOME:-$HOME/.local/share}/cmux/desk-usage}"
DAYS="${DESK_USAGE_DAYS:-14}"
mkdir -p "$DATA"
REC="$DATA/days.jsonl"
touch "$REC"

# The desk day starts at 05:00, like `brief desk-usage`.
day_of() { python3 -c 'import sys,time; print(time.strftime("%Y-%m-%d", time.localtime(time.time() - 5*3600 - int(sys.argv[1])*86400)))' "$1"; }
today="$(day_of 0)"

for ((i = DAYS; i >= 1; i--)); do
  d="$(day_of "$i")"
  grep -q "\"day\": *\"$d\"" "$REC" && continue
  row="$("$BRIEF" desk-usage --day "$d" --json 2>/dev/null)" || continue
  python3 -c 'import json,sys; json.loads(sys.argv[1])' "$row" 2>/dev/null || continue
  printf '%s\n' "$row" >> "$REC"
done

yday="$(day_of 1)"
[ "$(cat "$DATA/noted" 2>/dev/null)" = "$yday" ] && exit 0

line="$(python3 - "$REC" "$yday" "$today" <<'EOF'
import json, sys, statistics
rec, yday, today = sys.argv[1:4]
rows = {}
for l in open(rec):
    try:
        r = json.loads(l)
    except ValueError:
        continue
    rows[r["day"]] = r
days = sorted(d for d, r in rows.items() if r.get("calls") and d < today)
y = rows.get(yday)
if not y or not y.get("calls"):
    sys.exit(0)
before = [rows[d] for d in days if d < yday][-7:]
k = y.get("kinds", {})
part = lambda n: k.get(n, {}).get("cost", 0.0)
out = [f"desk-usage {yday}: ${y['cost']:.2f}, {y['calls']} calls"]
if before:
    med = statistics.median(r["cost"] for r in before)
    if med:
        out.append(f"median of {len(before)} earlier days ${med:.2f} ({(y['cost'] / med - 1) * 100:+.0f}%)")
last3 = [rows[d]["cost"] for d in days if d <= yday][-3:]
if len(last3) == 3:
    out.append("last 3 days " + " → ".join(f"${c:.2f}" for c in last3))
per_call = y["cost"] / y["calls"]
out.append(f"${per_call:.3f}/call, write {y.get('write', 0) / 1e3:.0f}K, max ctx {y.get('max_ctx', 0) / 1e3:.0f}K")
parts = ", ".join(f"{n} ${v.get('cost', 0):.2f}/{v.get('calls', 0)}" for n, v in
                  sorted(k.items(), key=lambda kv: -kv[1].get("cost", 0)))
out.append(f"parts (cost/calls): {parts}")
if k:
    top = max(k, key=lambda n: k[n].get("cost", 0))
    out.append(f"largest part: {top} ({part(top) / y['cost'] * 100:.0f}%)")
flags = []
if y.get("cold_rewrites") and not y.get("handovers"):
    flags.append(f"{y['cold_rewrites']} cold rewrite(s) and no handover")
mb = [r.get("kinds", {}).get("morning", {}).get("cost") for r in before]
mb = [c for c in mb if c]
if mb and part("morning") > statistics.median(mb) * 1.1:
    flags.append(f"morning ${part('morning'):.2f} above its median ${statistics.median(mb):.2f}")
if before and y["cost"] > statistics.median(r["cost"] for r in before) * 1.2:
    flags.append("total 20%+ above median")
out.append("flags: " + ("; ".join(flags) if flags else "none"))
print(" · ".join(out) + f" · record: {rec}")
EOF
)"
[ -n "$line" ] || exit 0
if "$BRIEF" note "$line" >/dev/null 2>&1; then
  printf '%s\n' "$yday" > "$DATA/noted"
fi
exit 0
