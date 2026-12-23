#!/usr/bin/env bash
# @hook event: UserPromptSubmit
# @hook timeout: 5
# Local, read-only. Never run prompt text as shell input.
# Warns, never blocks (user's choice, 12-14): when a typed prompt reaches an idle Claude session whose large
# context has an expired prompt cache, the turn re-writes that context. Most such prompts need the context,
# so a block only added a step; warm compact (`brief warm-compact`) keeps the re-write small instead.
# Desk sends are held earlier by `brief send`/`brief done`. Scheduled in-session prompts pass silently.
exec python3 -I -c '
import datetime, json, os, sys, time

def guard():
    event = json.load(sys.stdin)
    text = event["prompt"].strip()
    # Desk has already checked its own sends, including explicit one-shot overrides.
    if not text or text.startswith(("desk-message: ", "done-request: ")):
        return
    if text.split()[-1] == "!resume" and text != "!resume":
        return
    path = event["transcript_path"]
    if not os.path.isfile(path):
        return
    with open(path, "rb") as f:
        f.seek(max(0, os.fstat(f.fileno()).st_size - 3_000_000))
        lines = f.read().splitlines()
    first = True
    for line in reversed(lines):
        try:
            row = json.loads(line)
            if first and row.get("type") not in ("queue-operation", "attachment"):
                first = False
                if row.get("subtype") == "scheduled_task_fire":
                    return  # a run the user scheduled in this session: it has no one to answer a warning
            if row.get("subtype") == "compact_boundary":
                return
            if row.get("type") != "assistant" or row.get("isApiErrorMessage") or row.get("isSidechain"):
                continue
            msg = row["message"]
            if msg.get("model") == "<synthetic>":
                continue
            u = msg["usage"]
            size = sum(int(u.get(k) or 0) for k in (
                "input_tokens", "cache_creation_input_tokens", "cache_read_input_tokens", "output_tokens"))
            if size <= 0:
                continue
            stamp = datetime.datetime.fromisoformat(row["timestamp"].replace("Z", "+00:00")).timestamp()
            buckets = u.get("cache_creation") or {}
            ttl = 300 if buckets.get("ephemeral_5m_input_tokens") and not buckets.get("ephemeral_1h_input_tokens") else 3600
            age = int(time.time() - stamp)
            if size >= 50000 and age >= ttl:
                msg = (f"캐시 만료 추정 · 이전 문맥 약 {size:,}토큰 · 마지막 응답 {age//60}분 전 · 예상 캐시 수명 {ttl//60}분. "
                       "이 턴은 문맥 전체를 다시 씁니다. 이 세션의 맥락이 필요 없는 새 작업이면 새 세션에서 시작하세요.")
                print(json.dumps({"systemMessage": msg}, ensure_ascii=False))
            return
        except (ValueError, TypeError, AttributeError, KeyError, OverflowError, OSError):
            continue

try:
    guard()
except (ValueError, TypeError, AttributeError, KeyError, OSError):
    pass
'
