"""One day of work in numbers: how long sessions worked, how long they waited for the user, and how many worked at once.

Pure functions. `cmux/brief` gathers the transcripts and close records, keeps one file per day, and shows the trend.
Work is the time between two lines of a transcript that lie at most 15 minutes apart: the model's turn and the tools it
runs. A longer silence is not counted, so one command that runs for more than 15 minutes is missing from the work.
"""
from __future__ import annotations

import statistics
from datetime import date, datetime, timedelta

KINDS = ("work", "user", "agent", "open")
HOW = "일한 시간은 대화 기록의 줄 사이가 15분 이하인 구간의 합(모델 턴과 도구 실행 포함). 15분 넘게 조용한 명령은 빠짐"
MIN = 60


def day_of(t: float) -> str:
    """A day runs from 05:00 to 05:00, as in `brief desk-usage`: work after midnight belongs to the evening before."""
    return (datetime.fromtimestamp(t) - timedelta(hours=5)).strftime("%Y-%m-%d")


def bounds(day: str) -> tuple[float, float]:
    d = datetime.strptime(day, "%Y-%m-%d") + timedelta(hours=5)
    return d.timestamp(), (d + timedelta(days=1)).timestamp()


def without_closed(seg: list[list], ev: list[tuple[float, str]], closes: list[float]) -> list[list]:
    """Cut out the time from each close to the session's next line: a closed session waits for nobody."""
    for c in closes:
        back = next((t for t, _ in ev if t > c + MIN), float("inf"))  # lines within a minute belong to the close
        seg = [[a2, b2, k] for a, b, k in seg for a2, b2 in ((a, min(b, c)), (max(a, back), b)) if b2 > a2]
    return sorted(seg)


def asked(seg: list[list], spans: list[tuple[float, float]]) -> list[list]:
    """While a question of the session was open, its waiting is for the user, also when the answer came through the desk."""
    for x, y in spans:
        out = []
        for a, b, k in seg:
            if k in ("work", "user") or b <= x or a >= y:
                out.append([a, b, k])
                continue
            out += [[p, q, w] for p, q, w in ((a, max(a, x), k), (max(a, x), min(b, y), "user"), (min(b, y), b, k)) if q > p]
        seg = out
    return seg


def clip(seg: list[list], a: float, b: float) -> list[list]:
    return [[max(x, a), min(y, b), k] for x, y, k in seg if min(y, b) > max(x, a)]


def total(seg: list[list], kind: str) -> float:
    return sum(b - a for a, b, k in seg if k == kind)


def levels(rows: list[list[list]], start: float, end: float) -> dict[str, list[int]]:
    """Per kind, how many sessions were in it in each minute (sampled at the middle of the minute)."""
    n = max(0, int((end - start) // MIN))
    out = {k: [0] * n for k in KINDS}
    for seg in rows:
        for a, b, k in seg:
            for i in range(max(0, round((a - start) / MIN)), min(n, round((b - start) / MIN))):
                out[k][i] += 1
    return out


def record(day: str, end: float, sessions: list[dict], standing: list[dict], hums: list[float], decisions: list[dict],
           closed: int, lost: int) -> dict:
    """The record of one day.

    sessions: {title, seg, first}: seg as timeline.segments gives it, first the time of the session's first line ever.
    standing: {role, seg, calls}, kept apart from the sums. hums: the times of the user's own input that day.
    decisions: {raised, answered} of the questions put to the user; answered 0 while it is open.
    """
    start, _ = bounds(day)
    a, b = (min(hums), end if end < bounds(day)[1] else max(hums)) if hums else (start, start)  # the user's hours
    rows = [clip(s["seg"], start, end) for s in sessions]
    here = [clip(r, a, b) for r in rows]
    span = max(0.0, b - a)
    sums = {k: round(sum(total(r, k) for r in here)) for k in KINDS}
    every, busy = sum(sums.values()), sum(sums[k] for k in ("work", "user", "agent"))
    lv = levels(here, a, b)
    n = len(lv["work"])
    hours = {}
    for i in range(n):
        hours.setdefault(datetime.fromtimestamp(a + i * MIN).hour, []).append(i)
    waits = [y - x for r in here for x, y, k in r if k == "user"]
    took = [d["answered"] - d["raised"] for d in decisions if start <= (d["answered"] or 0) < end]
    return {
        "day": day, "from": round(a), "to": round(b), "sum": sums, "share": {k: round(v / every, 3) if every else 0 for k, v in sums.items()},
        "wait_share": round(sums["user"] / busy, 3) if busy else 0,
        "off_hours_work": round(sum(total(r, "work") for r in rows) - sums["work"]),
        "parallel": {"mean": round(sums["work"] / span, 2) if span else 0, "max": max(lv["work"], default=0),
                     "idle": sum(v == 0 for v in lv["work"]) * MIN},
        "hours": {h: {k: [round(statistics.mean(lv[k][i] for i in ix), 1), max(lv[k][i] for i in ix)] for k in KINDS} for h, ix in hours.items()},
        "open_max": max((sum(lv[k][i] for k in KINDS) for i in range(n)), default=0),
        "blocked": {"sessions": sum(any(k == "user" for *_, k in r) for r in here), "times": len(waits), "median": round(statistics.median(waits)) if waits else 0,
                    "longest": round(max(waits, default=0)), "max_at_once": max(lv["user"], default=0)},
        "sessions": sum(bool(r) for r in rows), "started": sum(start <= s["first"] < end for s in sessions), "closed": closed,
        "decisions": {"asked": sum(start <= d["raised"] < end for d in decisions), "answered": len(took),
                      "median": round(statistics.median(took)) if took else None, "longest": round(max(took)) if took else None},
        "standing": [{"role": s["role"], "on": round(sum(y - x for x, y, _ in clip(s["seg"], start, end))), "work": round(total(clip(s["seg"], start, end), "work")),
                      "calls": s["calls"]} for s in standing],
        "lost": lost,
        "rows": sorted(({"title": s["title"], "seg": [[round(x), round(y), k] for x, y, k in r], "work": round(total(r, "work")), "user": round(total(h, "user"))}
                        for s, r, h in zip(sessions, rows, here) if r), key=lambda r: r["seg"][0][0]),
    }


def trust(rec: dict, first_close: str, first_answer: str) -> str:
    """How far a past day can be believed, in the user's words; empty when it was recorded while it happened."""
    if not rec.get("backfilled"):
        return ""
    why = []
    if rec["day"] < first_close:
        why.append("닫힌 세션의 기록이 드물던 때라 빠진 세션이 많음")
    if rec["lost"]:
        why.append(f"대화 기록이 없는 세션 {rec['lost']}개는 빠짐")
    if rec["day"] < first_answer:
        why.append("결정의 답 시간은 기록이 없음")
    return "나중에 셈" + (": " + ", ".join(why) if why else "")


def dur(s: float) -> str:
    m = round(s / 60)
    return f"{m // 60}시간 {m % 60}분" if m >= 60 else f"{m}분"


def headline(rec: dict, word: str = "오늘") -> str:
    return (f"{word} 일한 시간 {dur(rec['sum']['work'])}, 사용자를 기다린 시간 {dur(rec['sum']['user'])}"
            f"(일하거나 기다린 시간의 {rec['wait_share'] * 100:.0f}%), 평균 동시 작업 {rec['parallel']['mean']:.1f}")


METRICS = (  # key, the day's value, higher is better, how far off counts as a change
    ("wait_share", lambda r: r["wait_share"], False, lambda now, usual: abs(now - usual) > .03),
    ("parallel", lambda r: r["parallel"]["mean"], True, lambda now, usual: abs(now - usual) > .2),
    ("answer", lambda r: r["blocked"]["median"], False, lambda now, usual: abs(now - usual) > 300 and max(now, usual) > 1.5 * min(now, usual)),
)


def compare(rec: dict, before: list[dict]) -> dict | None:
    """Per metric the usual value and the verdict (good, bad, same) against it.

    Usual is the median of up to 7 earlier days on which the user was there for 3 hours or more. A day that does not
    know when a decision was answered (`answers`) counts waiting through the desk as waiting for the desk, so its share
    of waiting reads low: with fewer than 3 days that know, the usual share is rough and a rise is no verdict."""
    past = [r for r in before if r["day"] < rec["day"] and r["to"] - r["from"] >= 3 * 3600]
    if len(past) < 3:
        return None
    out = {}
    for key, value, up, differs in METRICS:
        known = [r for r in past if r.get("answers")] if key == "wait_share" else past
        rough = len(known) < 3
        days = (past if rough else known)[-7:]
        now, usual = value(rec), statistics.median(map(value, days))
        verdict = "same" if not differs(now, usual) else "good" if (now > usual) == up else "bad"
        out[key] = {"usual": round(usual, 3), "days": len(days), "verdict": "unsure" if rough and verdict == "bad" else verdict}
    return out


def versus(rec: dict, usual: dict | None) -> str:
    """The comparison as one line of text."""
    if not usual:
        return ""
    word = {"good": "좋아짐", "bad": "나빠짐", "same": "비슷함", "unsure": "비교 어려움"}
    text = {"wait_share": ("사용자를 기다린 비율", lambda v: f"{v * 100:.0f}%"), "parallel": ("평균 동시 작업", lambda v: f"{v:.1f}"), "answer": ("답까지", dur)}
    return "평소와 견주면: " + ", ".join(f"{text[k][0]} {text[k][1](value(rec))} (평소 {text[k][1](usual[k]['usual'])}, {word[usual[k]['verdict']]})"
                                     for k, value, *_ in METRICS)


def table(recs: list[dict]) -> str:
    """The trend as text, one line per day with work in it, the newest last."""
    out = ["날짜   일함     나를 기다림     데스크 기다림  열려만   평균 동시(최대)  일 0개인 시간  답까지 중앙값(최장)"]
    for r in recs:
        if not r["sessions"] or r["to"] <= r["from"]:
            continue
        s, b = r["sum"], r["blocked"]
        out.append(f"{r['day'][5:]}  {s['work'] / 3600:5.1f}h  {s['user'] / 3600:5.1f}h ({r['wait_share'] * 100:3.0f}%)  {s['agent'] / 3600:7.1f}h"
                   f"  {s['open'] / 3600:7.1f}h  {r['parallel']['mean']:6.2f} ({r['parallel']['max']})  {r['parallel']['idle'] / 3600:9.1f}h"
                   f"  {dur(b['median'])} ({dur(b['longest'])})" + (f"  * {r['trust']}" if r.get("trust") else ""))
    return "\n".join(out)
