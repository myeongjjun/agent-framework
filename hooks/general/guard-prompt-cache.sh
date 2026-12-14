#!/usr/bin/env bash
# UserPromptSubmit. Local, read-only. Never run prompt text as shell input.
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
    for line in reversed(lines):
        try:
            row = json.loads(line)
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
                reason = (f"캐시 만료 추정으로 전송 보류 · 이전 문맥 약 {size:,}토큰 · 마지막 응답 {age//60}분 전 "
                          f"· 예상 캐시 수명 {ttl//60}분. 기존 대화를 계속하려면 원문 끝에 공백과 !resume 을 붙여 "
                          "다시 보내세요. 예) 이어서 작업해줘 !resume\n새 작업은 새 세션에서 시작하세요.")
                print(json.dumps({"decision":"block", "reason":reason}, ensure_ascii=False))
            return
        except (ValueError, TypeError, AttributeError, KeyError, OverflowError, OSError):
            continue

try:
    guard()
except (ValueError, TypeError, AttributeError, KeyError, OSError):
    pass
'
