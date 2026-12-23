"""The timeline page (`brief timeline`): one row per open session, what it did today, and what waits for the user.

Pure functions plus an incremental transcript reader. `cmux/brief` gathers the live state and serves the page.
"""
from __future__ import annotations

import hashlib
import json
import os
import re
from datetime import date, datetime, timedelta

WORK_GAP = 900  # a longer silence is not work
USER_GAP = 60  # typing within a minute of the last line is not a wait
AGENT_GAP = 300
FROM_AGENT = re.compile(r"\A\s*(desk-message|Kind: \w+ Reply language|Reply language)|pane-msg/|\(from sib\)")

# What the user must see first. Facts in the question's own words, not a model's judgment: the page shows the
# label and the matched word, so a wrong hit is visible. Order matters, the first match wins. re.A keeps \b between
# an English word and the Korean particle after it.
NOW, TODAY, LATER = 0, 1, 2
_PROD = re.compile(r"(?<![\w-])(prod|production)(?![\w])|운영 (환경|서버|반영|배포)", re.I | re.A)
_CHANGE = re.compile(r"\b(sync|deploy|rollback|restart|apply|delete|migrate)\w*|배포|적용|재시작|롤백|삭제|반영", re.I | re.A)
RULES = [
    (NOW, "되돌릴 수 없음", re.compile(r"되돌릴 수 없|복구 불가|영구 삭제|irreversible|force[- ]push", re.I | re.A)),
    (NOW, "오늘 깨짐", re.compile(r"장애|서비스 중단|outage|incident", re.I | re.A)),
    (NOW, "보안", re.compile(r"보안|취약점|유출|vulnerabilit|credential|leaked", re.I | re.A)),
    (TODAY, "동료가 기다림", re.compile(r"request(ed)? changes|변경 요청|리뷰 요청|request review", re.I | re.A)),
    (TODAY, "내 이름으로 나감", re.compile(
        r"approve|승인|게시|코멘트|댓글|답글|\bcomment|\bpost\b|\bpush\b|open (a )?PR|PR 을? ?(올|열)", re.I | re.A)),
    (TODAY, "전에 정한 것을 바꿈", re.compile(r"전에 정한|번복|supersede", re.I | re.A)),
]


# Why a question without an open session sends the user to the desk, by whether it left a shelf card.
NO_SESSION = {True: "물은 세션은 닫히고 카드로 남음. 데스크에 답하면 이어감", False: "맡은 세션이 없음. 데스크가 직접 묻는 것"}


# An answer that leaves the machine or changes a shared system: the desk shows it once more before it acts. The list is
# wide on purpose, a needless second look costs one click.
_OUT = re.compile(
    r"\bprod|운영|push|푸시|merge|머지|\bPR\b|게시|\bpost|publish|배포|deploy|\bsync|재시작|restart|approve|승인|comment|코멘트|댓글|답글|"
    r"\breply|보내|보낼|발송|메일|\bmail|티켓|ticket|jira|위키|wiki|confluence|이슈|\bissue|삭제|지움|지우|delete|drop|제거|비밀번호|password|토큰 교체|"
    r"키 ?교체|교체|rotate|권한|sudo|ALTER|mutation|연장 신청", re.I | re.A)


def outward(q: dict) -> bool:
    """The question or one of its options touches something outside this machine, or an area the user keeps for
    themselves (`ask_first`: words of the local profile's Ask-first areas)."""
    text = " ".join([q["question"], q.get("recommendation") or "", q.get("about") or "", *(q.get("options") or [])])
    return bool(_OUT.search(text)) or any(w.lower() in text.lower() for w in q.get("ask_first") or [])


def ask_view(q: dict) -> dict:
    """What the page unfolds for one question: all of it, and what it is about."""
    return {"id": q.get("id") or "", "q": q["question"], "options": q.get("options") or [], "rec": q.get("recommendation") or "",
            "due": q.get("due") or "", "about": q.get("about") or "", "out": outward(q)}


def must_see(data: dict) -> list[dict]:
    """The rows the user must see first: a standing agent's own row, then the waiting ones."""
    return [r for r in data["agents"] + data["wait"] if r.get("level", LATER) < LATER]


def urgency(text: str) -> tuple[int, str]:
    """(level, reason) of one question."""
    prod, change = _PROD.search(text), _CHANGE.search(text)
    if prod and change:
        return NOW, f"prod 를 바꿈 ({prod.group(0)} … {change.group(0)})"
    for level, label, pattern in RULES:
        if m := pattern.search(text):
            return level, f"{label} ({m.group(0)})"
    return LATER, ""


def _text(content: object) -> str:
    if isinstance(content, str):
        return content
    return " ".join(x.get("text") or "" for x in content if isinstance(x, dict)) if isinstance(content, list) else ""


def event(line: bytes) -> tuple[float, str] | None:
    """One transcript line as (time, kind). Kinds: a agent, ask selection dialog, tr tool result, hum the user, msg another agent."""
    try:
        o = json.loads(line)
        at = datetime.fromisoformat(o["timestamp"].replace("Z", "+00:00")).timestamp()
    except (ValueError, KeyError, TypeError, AttributeError):
        return None
    kind = o.get("type")
    if kind in ("response_item", "event_msg"):  # Codex
        p = o.get("payload") or {}
        if p.get("type") == "user_message":
            return at, "msg" if FROM_AGENT.search(str(p.get("message"))[:400]) else "hum"
        return at, "a"
    if o.get("isSidechain") or o.get("isMeta") or kind not in ("user", "assistant"):
        return None
    content = (o.get("message") or {}).get("content")
    parts = [x for x in content if isinstance(x, dict)] if isinstance(content, list) else []
    if kind == "assistant":
        return at, "ask" if any(x.get("name") == "AskUserQuestion" for x in parts) else "a"
    if any(x.get("type") == "tool_result" for x in parts):
        return at, "tr"
    if (o.get("origin") or {}).get("kind") == "human" and not FROM_AGENT.search(_text(content)[:400]):
        return at, "hum"
    return at, "msg"


class Reader:
    """Today's events per transcript. The first read walks back from the end of the file; later reads take new lines only."""

    def __init__(self) -> None:
        self.files: dict[str, dict] = {}

    def events(self, path: str, since: float) -> list[tuple[float, str]]:
        try:
            size = os.path.getsize(path)
        except OSError:
            return []
        st = self.files.get(path)
        if st is None or st["since"] != since or size < st["at"]:
            back = 1 << 20
            while True:
                st = {"since": since, "at": max(0, size - back), "ev": []}
                self._read(path, st, partial=st["at"] > 0)
                if back >= size or (st["ev"] and st["ev"][0][0] < since):
                    break
                back *= 4
            old = [e for e in st["ev"] if e[0] < since]
            st["ev"] = old[-1:] + [e for e in st["ev"] if e[0] >= since]  # one older event: what the day began with
            self.files[path] = st
        elif size > st["at"]:
            self._read(path, st)
        return st["ev"]

    @staticmethod
    def _read(path: str, st: dict, partial: bool = False) -> None:
        with open(path, "rb") as f:
            f.seek(st["at"])
            data = f.read()
        end = data.rfind(b"\n") + 1  # a line still being written waits for the next read
        st["at"] += end
        lines = data[:end].split(b"\n")
        st["ev"] += [e for e in map(event, lines[1:] if partial else lines) if e]
        st["ev"].sort(key=lambda e: e[0])


def all_events(path: str) -> list[tuple[float, str]]:
    """Every event of a transcript, for days that are over."""
    try:
        with open(path, "rb") as f:
            return sorted((e for e in map(event, f) if e), key=lambda e: e[0])
    except OSError:
        return []


def segments(ev: list[tuple[float, str]], start: float, end: float, last: str) -> list[list]:
    """[[from, to, kind]] with kind work, user, agent or open; `last` names the stretch after the last event."""
    out: list[list] = []

    def add(a: float, b: float, kind: str) -> None:
        a, b = max(a, start), min(b, end)
        if b <= a:
            return
        if out and out[-1][2] == kind and a - out[-1][1] < 1:
            out[-1][1] = b
        else:
            out.append([a, b, kind])
    for (a, ka), (b, kb) in zip(ev, ev[1:]):
        gap = b - a
        add(a, b, "user" if ka == "ask" or (kb == "hum" and gap > USER_GAP)
            else "agent" if kb == "msg" and gap > AGENT_GAP else "work" if gap <= WORK_GAP else "open")
    if ev:
        add(ev[-1][0], end, last)
    return [[round(a), round(b), k] for a, b, k in out]


def signal_id(q: dict) -> str:
    """What makes a must-see row "the same row": its decision record, else the pane and the words of its question."""
    return q.get("id") or hashlib.sha256(f"{q.get('panel')}\0{q['question']}".encode()).hexdigest()[:12]


def roster_date(text: str, today: date) -> date | None:
    """The roster's `MM-DD`; it writes no year, so the one that puts the day within half a year of today."""
    if not re.fullmatch(r"\d\d-\d\d", text):
        return None
    try:
        day = date(today.year, int(text[:2]), int(text[3:]))
    except ValueError:
        return None
    off = (day - today).days
    return day.replace(year=today.year + (off < -183) - (off > 183)) if abs(off) > 183 else day


GONE = ("은퇴", "퇴출", "해체")  # how the status of a role that owes no verdict begins


def verdict_lines(roster: str) -> list[list[str]]:
    """The cells of each `- MM-DD | name | verdict | ...` line in `## Log`."""
    out, section = [], ""
    for line in roster.splitlines():
        if line.startswith("## "):
            section = line[3:].strip()
        f = [x.strip() for x in line[2:].split("|")]
        if section == "Log" and line.startswith("- ") and len(f) > 2 and f[2] == "verdict":
            out.append(f)
    return out


def verdict_log(roster: str, today: date) -> dict[str, list[date]]:
    """name -> the days on which the user judged it."""
    out: dict[str, list[date]] = {}
    for f in verdict_lines(roster):
        if day := roster_date(f[0], today):
            out.setdefault(f[1], []).append(day)
    return out


def extended_roles(roster: str) -> set[str]:
    """The roles whose probation a verdict extended (`수습 연장`): they are judged again before the contract starts."""
    return {f[1] for f in verdict_lines(roster) if any(x.startswith("수습 연장") for x in f[3:])}


def verdict_plan(cells: list[str], extended: bool = False) -> str:
    """The verdict days of one roster line, as verdict_due reads them: its `판정 ...` cell, or the `연장 시 MM-DD` day
    of an extended probation, then its `계약 판정 MM-DD부터 N일마다` cell when it has one."""
    cell = lambda head: next((x for x in cells if x.startswith(head + " ")), "")
    first, more = cell("판정"), cell("연장 시")
    return " | ".join(x for x in ("판정" + more[len("연장 시"):] if extended and more else first, cell("계약 판정")) if x)


def verdict_due(field: str, judged: list[date], today: date) -> tuple[date | None, bool]:
    """(day, open): the roster's `판정 MM-DD` or the round of `판정 MM-DD부터 N일마다` that counts now;
    after the verdict on a single day, the round of `계약 판정 MM-DD부터 N일마다`. verdict_plan gives the field.

    A round that came and has no verdict stays open until the next round comes; the next date never hides it. This is the
    one rule for `brief evals` and the timeline. A judged round gives the next one, or None when there is none."""
    m = re.match(r"판정 (\d\d-\d\d)(?:부터 (\d+)일마다)?", field)
    day = roster_date(m[1], today) if m else None
    if not day:
        return None, False
    every = timedelta(days=int(m[2] or 0))
    while every and day + every <= today:
        day += every
    if day <= today and any(v >= day for v in judged):
        if not every and (contract := re.search(r"계약 (판정 \d\d-\d\d부터 \d+일마다)", field)):
            return verdict_due(contract[1], judged, today)
        return (day + every if every else None), False
    return day, day <= today


def verdict_text(field: str, judged: list[date], today: date) -> str:
    day, late = verdict_due(field, judged, today)
    if not day:
        return ""
    return day.strftime("%m-%d") + f"부터 밀림 ({(today - day).days}일째)" if day < today else "오늘" if late else day.strftime("%m-%d")


def standing_roles(roster: str, definition, today: date | None = None) -> list[dict]:
    """The roles that always stand: the roster's `## Standing` lines, and each role in `## Roles` whose definition names
    the .jsonl record it keeps (it lives in its own pane; `agent-scout measure` uses the same rule).
    definition(path) gives the text of an agent definition, or an empty string."""
    out, section, judged, extended = [], "", verdict_log(roster, today or date.today()), extended_roles(roster)
    for line in roster.splitlines():
        if line.startswith("## "):
            section = line[3:].strip()
        if not line.startswith("- ") or section not in ("Standing", "Roles"):
            continue
        f = [x.strip() for x in line[2:].split("|")]
        named = {k: next((x[len(k) + 1:].strip() for x in f if x.startswith(k + ":")), "") for k in ("상태", "원본")}
        if named["상태"].startswith(GONE):
            continue
        if section == "Roles":
            done = re.search(r"^\|\s*done_when\s*\|(.*)$", definition(named["원본"]), re.M)
            if not done or not re.search(r"(?:~|/)[\w./~-]*\.jsonl\b", done[1]):
                continue
        out.append({"role": f[0], "kind": "lead" if f[0].startswith("lead:") else "desk" if f[0] == "desk" else "pane",
                    "status": named["상태"], "verdict": verdict_plan(f, f[0] in extended), "judged": judged.get(f[0], [])})
    return out


def agent_rows(now: float, start: float, roles: list[dict], panes: dict[str, dict], calls: list[dict], evs: dict,
               asked: dict[str, int]) -> list[dict]:
    """One row per standing role. The key is the role, not a pane: a pane role that should stand and does not is a row too.

    panes: role -> its open session (as in build's nodes). calls: the area leads' call records.
    """
    out, today = [], datetime.fromtimestamp(now).date()
    for r in roles:
        row = {"role": r["role"], "status": r["status"], "verdict": verdict_text(r["verdict"], r.get("judged") or [], today), "panel": "", "asks": 0,
               "at": 0, "text": "", "seg": [], "title": r["role"], "ids": [], "asks": [], "more": 0}
        if r["kind"] == "lead":
            mine = [c for c in calls if str(c.get("area") or "").startswith(r["role"][5:] + ".")]
            here = [c for c in mine if c["at"] >= day_start(now)]
            row.update(alive="call", seg=[[round(c["at"] - (c.get("secs") or 0)), round(c["at"]), "work"] for c in here if c["at"] >= start])
            if mine:
                up = sum(c.get("verdict") == "escalate" for c in here)
                row.update(at=mine[-1]["at"], text=f"오늘 {len(here)}번 부름, {up}번은 나에게 넘김 · 마지막: {mine[-1].get('question') or ''}")
        elif x := panes.get(r["role"]):
            ev = evs.get(x.get("path")) or []
            working, n = x["state"] == "working", asked.get(x["panel"].lower(), 0)
            last = "work" if working else "user" if n or x.get("question") else "agent" if x.get("who") == "desk" else "open"
            row.update(alive="work" if working else "on", panel=x["panel"], at=ev[-1][0] if ev else 0, text=x.get("recap") or "", seg=segments(ev, start, now, last))
        else:
            row["alive"] = "off"
        out.append(row)
    return out


def short(title: str) -> str:
    return re.sub(r"\s*(브리프( 작업)?|작업)$", "", title or "").strip() or "이름 없음"


def day_start(now: float) -> float:
    return datetime.fromtimestamp(now).replace(hour=0, minute=0, second=0, microsecond=0).timestamp()


def build(now: float, nodes: list[dict], questions: list[dict], closed: list[dict], events, desk: str = "",
          roles: list[dict] = (), panes: dict[str, dict] | None = None, calls: list[dict] = ()) -> dict:
    """The page's data.

    nodes: open sessions {panel, title, agent, state, who, question, recap, path}; who is user, desk or none.
    questions: open decision records {panel, question, created, due, answered_at}.
    closed: sessions closed today {title, at, path}. events(path, since) gives a transcript's events.
    """
    since = day_start(now)
    evs = {x["path"]: events(x["path"], since) for x in nodes + closed + list((panes or {}).values()) if x.get("path")}
    first = min((e[0] for ev in evs.values() for e in ev if e[0] >= since), default=now)
    start = min(since + 8 * 3600, first // 3600 * 3600, now - 3600)
    asked: dict[str, list[dict]] = {}
    sent = [q for q in questions if q.get("picked")]  # answered in the app: the desk passes it on
    told = {(q.get("panel") or "").lower() for q in sent}
    for q in questions:
        if q.get("picked"):
            continue
        asked.setdefault((q.get("panel") or "").lower(), []).append(q)

    agents = agent_rows(now, start, roles, panes or {}, calls, evs, {p: len(q) for p, q in asked.items() if p})

    def top(qs: list[dict]) -> tuple[int, str, dict]:
        ranked = [(*urgency(q["question"]), q) for q in qs]
        return min(ranked, key=lambda r: (r[0], r[2]["created"]))

    own = {r["panel"].lower(): r for r in agents if r["panel"]}  # a standing agent shows once, in its own row
    wait, work, rest = [], [], []
    for x in nodes:
        ev = evs.get(x.get("path")) or []
        working = x["state"] == "working"
        qs = asked.pop(x["panel"].lower(), [])
        if not qs and x.get("question") and not working and x["panel"].lower() not in told:
            qs = [{"question": x["question"], "panel": x["panel"], "created": ev[-1][0] if ev else now}]
        level, why, q = top(qs) if qs else (LATER, "", None)
        waits = bool(q) and not (working and level == LATER)
        kind = "work" if working else "user" if waits else "agent" if x.get("who") == "desk" else "open"
        seg = segments(ev, start, now, kind)
        row = {"panel": x["panel"], "title": short(x["title"]), "agent": x.get("agent"), "seg": seg,
               "worked": round(sum(b - a for a, b, k in seg if k == "work") / 60),
               "text": q["question"] if q else x.get("recap") or "", "more": max(0, len(qs) - 1),
               "asks": [ask_view(r) for r in sorted(qs, key=lambda r: (r is not q, r["created"]))],
               "ids": [signal_id(r) for r in qs if urgency(r["question"])[0] < LATER and not r.get("answered_at")]}
        waiting = {"level": level, "why": why, "since": q["created"], "due": q.get("due") or "",
                   "answered": q.get("answered_at") or ""} if waits else {}
        if x["panel"].lower() in own:
            own[x["panel"].lower()].update({k: row[k] for k in ("title", "asks", "ids", "more")}, **waiting)
        elif waits:
            wait.append({**row, **waiting})
        elif working:
            work.append(row)
        else:
            rest.append({**row, "who": x.get("who") or "none", "since": ev[-1][0] if ev else 0})
    loose = []
    for q in (q for qs in asked.values() for q in qs):  # no open session holds these: the desk does
        level, why = urgency(q["question"])
        row = {"panel": desk, "title": q["question"], "text": NO_SESSION[bool(q.get("card"))], "level": level, "why": why, "more": 0,
               "asks": [ask_view(q)], "ids": [signal_id(q)] if level < LATER else [],
               "since": q["created"], "due": q.get("due") or "", "answered": "", "loose": True, "seg": []}
        (wait if level < LATER else loose).append(row)
    order = lambda r: (r["level"], r["since"])
    done = []
    for x in closed:
        ev = evs.get(x.get("path")) or []
        seg = segments(ev, start, x["at"], "open")
        done.append({"title": short(x["title"]), "from": seg[0][0] if seg else round(x["at"]), "to": round(x["at"]), "seg": seg,
                     "worked": round(sum(b - a for a, b, k in seg if k == "work") / 60)})
    return {"now": now, "start": start, "desk": desk, "agents": agents, "wait": sorted(wait, key=order), "work": work,
            "rest": sorted(rest, key=lambda r: (r["who"] != "desk", -r["since"])),
            "loose": sorted(loose, key=order),
            "sent": [{"id": q["id"], "title": q["question"], "answer": q["picked"]["answer"], "at": q["picked"]["at"],
                      "out": bool(q["picked"].get("confirm"))} for q in sent], "done": sorted(done, key=lambda r: r["from"])}


def raises(rows: list[dict]) -> dict[str, list[int]]:
    """Per day: [times the window came up by itself, how many of those led to a jump from, or an answer to, one of their rows in an hour]."""
    days: dict[str, list[int]] = {}
    for r in rows:
        if r["what"] == "raise":
            hit = any(g["what"] in ("go", "pick") and 0 <= g["at"] - r["at"] <= 3600 and set(g.get("ids") or []) & set(r["ids"]) for g in rows)
            n = days.setdefault(datetime.fromtimestamp(r["at"]).strftime("%Y-%m-%d"), [0, 0])
            n[0] += 1
            n[1] += hit
    return days


def usage(path: str) -> str:
    """Opens, returns and jumps per day. An open by an agent's command is counted apart."""
    days: dict[str, dict[str, int]] = {}
    try:
        lines = open(path, encoding="utf-8").read().splitlines()
    except OSError:
        lines = []
    rows = []
    for line in lines:
        try:
            r = json.loads(line)
            day = datetime.fromtimestamp(r["at"]).strftime("%Y-%m-%d")
            key = "agent" if r["what"] == "open" and r.get("by") == "agent" else r["what"]
        except (ValueError, KeyError, TypeError):
            continue
        rows.append(r)
        days.setdefault(day, {}).setdefault(key, 0)
        days[day][key] += 1
    up = raises(rows)
    return "\n".join(f"{d}  열기 {c.get('open', 0)} · 에이전트가 열어 줌 {c.get('agent', 0)} · 다시 봄 {c.get('look', 0)}"
                     f" · pane 으로 감 {c.get('go', 0)} · 데스크에 물음 {c.get('here', 0)} · 앱에서 답함 {c.get('pick', 0)} · 저절로 뜸 {up.get(d, [0, 0])[0]}, 그중 눌러 감 {up.get(d, [0, 0])[1]}" for d, c in sorted(days.items())) or "기록 없음"
