"""One page per task, joined from records other tools already write.

The page starts with what the user has to understand: what the user decided, what was decided for the user, what
nobody checked, and what waits for the user. The stages (intent to verification) follow as evidence.

`brief task <slug>` prints the page and changes nothing. `brief task --save` keeps a local text copy of what
expires elsewhere (the user's words, the brief, the reports). No model is called.

Three choices are kept in one place each, so they can change later:
- what one task is: `Index.key_of` (now: the brief slug);
- where the copies live and where the page starts: BRIEF_TASK_DIR, BRIEF_TASK_SINCE (YYYY-MM-DD; unset: the
  first row of the report ledger);
- where the page is shown: `page_markdown` and `page_html` render the same `Task`.
"""

from __future__ import annotations

import argparse
from collections import defaultdict
from dataclasses import dataclass, field
from datetime import date, datetime, timedelta
from html import escape
import json
import os
from pathlib import Path
import re
import subprocess
import sys
import unicodedata

from cases.cli import extract_refs, json_rows, local_values, read_lines, title_alias

FOUR = ("내가 정한 것", "나 대신 정해진 것", "확인되지 않은 것", "내가 볼 차례인 것")
STAGES = ("의도", "스펙", "구현", "머지", "검증")
BRIEF_PATH = re.compile(r"/sib/briefs/([\w.-]+?)\.md")
WORKTREE = re.compile(r"/\.sib/worktrees/([^/\s]+)")
HEX = re.compile(r"(?<![\w-])(?=[0-9a-f]*[a-f])(?=[0-9a-f]*[0-9])[0-9a-f]{7,40}(?![\w-])")
PULL = re.compile(r"https?://[^\s)>\]]+/pull/\d+")
LABEL = re.compile(r"^(?:#+\s*|\*\*)?([A-Z][A-Za-z ]{2,28}?)(?:\*\*)?:(?:\*\*)?\s*(.*)$")
HEADING = re.compile(r"^#+\s+(.+?)\s*$")
CONTRACT = "completion contract (from sib)"
PASTE_TAG = re.compile(r"\n*</?pasted_content[^>]*>\n*")  # the harness cuts a long typed text with these, mid-word too
INLINE_LABEL = re.compile(r"\s+(?=(?:Context|Goal|Done when|Measure|Scope|Reads|Ref|Area profile):\s)")
# Copies outlive the transcript they come from, so a pasted credential must not live on in them.
SECRET = re.compile(r"((?<![A-Za-z0-9])sk-[A-Za-z0-9_-]{16,}|gh[pousr]_[A-Za-z0-9]{20,}|github_pat_\w{20,}|AKIA[0-9A-Z]{16}"
                    r"|xox[abprs]-[\w-]{10,}|(?i:bearer)\s+[\w.~+/-]{20,}=*"
                    r"|-----BEGIN [A-Z ]*PRIVATE KEY-----.*?(?:-----END [A-Z ]*PRIVATE KEY-----|\Z))", re.S)


@dataclass
class Task:
    """Everything the records say about one task; a missing record stays missing."""

    slug: str
    titles: list[str] = field(default_factory=list)
    brief: str = ""
    brief_source: str = ""
    sessions: dict[str, dict] = field(default_factory=dict)
    words: list[dict] = field(default_factory=list)
    reports: list[dict] = field(default_factory=list)
    closes: list[dict] = field(default_factory=list)
    decisions: list[str] = field(default_factory=list)
    timeline: list[dict] = field(default_factory=list)
    shelf: list[str] = field(default_factory=list)
    commits: list[dict] = field(default_factory=list)
    unknown_ids: list[str] = field(default_factory=list)
    pulls: list[str] = field(default_factory=list)
    asked: list[dict] = field(default_factory=list)  # question records of this task: open ones, then answered ones


def stamp(at: object) -> str:
    """Local `MM-DD HH:MM`; empty when the record has no usable time."""
    try:
        return datetime.fromtimestamp(float(at)).strftime("%m-%d %H:%M")  # type: ignore[arg-type]
    except (TypeError, ValueError, OverflowError, OSError):
        return ""


def epoch(text: object) -> float:
    try:
        return datetime.fromisoformat(str(text).replace("Z", "+00:00")).timestamp()
    except ValueError:
        return 0.0


def mask(text: str) -> str:
    return SECRET.sub("[비밀 값 가림]", text)


def typed_brief(text: str) -> str:
    """The task inside a first message that sib typed: without its own header and contract, one label per line."""
    text = PASTE_TAG.sub("", text).split("--- " + CONTRACT)[0]
    text = re.sub(r"^.*?\bRole: (?:do|hand-off|improve) — .*?\.(?=\s|$)", "", text, count=1, flags=re.S)
    return INLINE_LABEL.sub("\n", " " + text.strip()).strip()


def slugish(title: str) -> str:
    """A pane title without the display suffix the pane adds to a slug."""
    return re.sub(r"\s*(브리프|brief)\b.*$", "", title_alias(title), flags=re.I).strip()


class Index:
    """Paths, and the join from a session, panel, title or worktree to one task."""

    def __init__(self, home: Path, settings: dict[str, str]):
        def path(key: str, default: Path) -> Path:
            return Path(settings.get(key) or str(default)).expanduser()

        self.home, self.warnings = home, []
        share, config = home / ".local/share", home / ".config/cmux"
        self.briefs = path("BRIEF_TASK_BRIEFS", share / "sib/briefs")
        self.sib = path("BRIEF_SIB_STATE", share / "sib/state")
        self.store = path("BRIEF_TASK_DIR", share / "cmux/tasks")
        self.shelf = path("BRIEF_SHELF_DIR", share / "cmux/shelf")
        self.decided = path("BRIEF_DECIDED_STATE", share / "cmux/decided.json")
        self.desk = path("BRIEF_DESK_DIR", share / "cmux/desk") / "Desk"
        self.asks: list[dict] = []
        for name, is_open in (("decisions.json", True), ("decisions-archive.jsonl", False)):
            p = path("BRIEF_TASK_ASKS_DIR", share / "cmux") / name
            if not p.exists():
                continue
            if is_open:
                try:
                    rows = [{"record": r} for r in json.loads(p.read_text(encoding="utf-8")).get("items", [])]
                except (OSError, ValueError, AttributeError) as exc:
                    self.warnings.append(f"질문 기록을 읽지 못함: {p}: {exc}")
                    rows = []
            else:
                rows = [r for _, r in json_rows(p, self.warnings) if isinstance(r.get("record"), dict)]
            self.asks += [r["record"] | {"open": is_open, "ended": r.get("at")} for r in rows]
        self.projects = path("BRIEF_TASK_TRANSCRIPTS", home / ".claude/projects")
        areas = path("BRIEF_CASES_AREAS", config / "orch-areas.md")
        # The archive sits beside the real file, not beside the link in the config folder.
        self.areas = [areas, areas.resolve().with_name("orch-areas-archive.md")]
        cache = path("BRIEF_CASES_CACHE_DIR", home / ".cache/cmux")
        self.ledger = [r for _, r in json_rows(cache / "brief-ledger.jsonl", self.warnings)]
        self.closed = [r for _, r in json_rows(cache / "brief-closed.jsonl", self.warnings) if r.get("closed", True)]
        killed = self.sib.parent / "killed.jsonl"
        kills = [r for _, r in json_rows(killed, self.warnings)] if killed.exists() else []
        since = settings.get("BRIEF_TASK_SINCE")
        first = next((r["at"] for r in self.ledger if isinstance(r.get("at"), (int, float))), 0)
        self.since = datetime.fromisoformat(since).timestamp() if since else float(first)

        self.brief_names = {p.stem for p in self.briefs.glob("*.md")}
        self.kill_slug = {r["panel"]: r["slug"] for r in kills if r.get("panel") and r.get("slug")}
        spawns = self.sib.parent / "spawned.jsonl"  # what sib wrote at the start: the brief names the task better than the slug
        self.kill_slug |= {r["panel"]: r.get("brief") or r["slug"] for _, r in (json_rows(spawns, self.warnings) if spawns.exists() else [])
                           if r.get("panel") and r.get("slug")}
        self.saved: dict[str, dict] = {}
        for p in self.store.glob("*/record.json"):
            try:
                self.saved[p.parent.name] = json.loads(p.read_text(encoding="utf-8"))
            except (OSError, ValueError) as exc:
                self.warnings.append(f"사본을 읽지 못함: {p}: {exc}")
        self.known = (self.brief_names | set(self.kill_slug.values()) | {p.stem for p in self.sib.glob("*.env")}
                      | {str(r["slug"]) for r in self.ledger if r.get("slug")} | set(self.saved))
        self.lower = {s.lower(): s for s in self.known}
        self.files = {p.stem: p for p in self.projects.glob("*/*.jsonl")}
        # A pane can host several sessions: a row without a session id goes to the pane's session only if it had one.
        hosted: dict[str, set[str]] = defaultdict(set)
        for r in self.closed + self.ledger:
            if r.get("panel") and r.get("session"):
                hosted[r["panel"]].add(r["session"])
        self.panel_session = {p: next(iter(s)) for p, s in hosted.items() if len(s) == 1}
        self.session_task: dict[str, str] = {}
        self._first: dict[str, str] = {}
        for slug, record in self.saved.items():
            for sid in record.get("sessions", {}):
                self.session_task[sid] = slug
        self.rows: dict[str, list[tuple[str, dict]]] = defaultdict(list)
        for kind, rows in (("closed", self.closed), ("report", self.ledger)):
            for r in rows:
                if float(r.get("at") or 0) >= self.since:
                    key = self.key_of(r)
                    if key:
                        self.rows[key].append((kind, r))

    # --- what one task is -------------------------------------------------------------------------------------

    def key_of(self, row: dict) -> str:
        """The task a record belongs to: its brief slug. This is the only place that decides the unit of a task.

        A name counts when a tool gave it (worktree, kill record, collab slug) or when the pane title starts with a
        known slug. A name with a brief file wins, then the brief path in the session's first message."""
        sid = str(row.get("session") or self.panel_session.get(str(row.get("panel") or ""), ""))
        if sid in self.session_task:
            return self.session_task[sid]
        if title_alias(str(row.get("title") or "")) == "orch":  # the desk's own pane is not a task
            return ""
        tree = WORKTREE.search(str(row.get("cwd") or "") + "/")
        title = slugish(str(row.get("title") or ""))
        names = [tree and tree[1], row.get("slug"), self.kill_slug.get(str(row.get("panel") or "")),
                 self.lower.get(title.lower()), self.lower.get((title.split() or [""])[0].lower())]
        names = [str(n) for n in names if n]
        key = next((n for n in names if n in self.brief_names), "")
        if not key:
            told = BRIEF_PATH.search(self.first_message(sid))
            key = told[1] if told else names[0] if names else title
        # The key is also a folder name, and the file system can ignore case.
        key = re.sub(r"[^\w.-]+", "-", unicodedata.normalize("NFC", key)).strip("-.")
        key = self.lower.setdefault(key.lower(), key)
        if sid:
            self.session_task[sid] = key
        return key

    # --- transcripts ------------------------------------------------------------------------------------------

    def transcript(self, sid: str) -> Path | None:
        if sid in self.files:
            return self.files[sid]
        return next((p for root in sorted(self.home.glob(".codex*/sessions")) if sid
                     for p in root.glob(f"*/*/*/rollout-*{sid}.jsonl")), None)

    def turns(self, sid: str):
        """Yield (epoch, how, text) for what reached the session from outside it, dialog answers included."""
        path = self.transcript(sid)
        if not path:
            return
        try:
            handle = path.open(encoding="utf-8", errors="replace")
        except OSError as exc:
            self.warnings.append(f"대화 기록을 읽지 못함: {path}: {exc}")
            return
        with handle:
            for line in handle:
                if '"user"' not in line and '"user_message"' not in line:
                    continue
                try:
                    row = json.loads(line)
                except ValueError:  # the last line of a live transcript can be half written
                    continue
                if not isinstance(row, dict):
                    continue
                at = epoch(row.get("timestamp"))
                payload = row.get("payload")
                if isinstance(payload, dict) and payload.get("type") == "user_message":
                    yield at, "typed", str(payload.get("message") or "")
                    continue
                if row.get("type") != "user" or row.get("isSidechain"):
                    continue
                result = row.get("toolUseResult")
                if isinstance(result, dict) and isinstance(result.get("answers"), dict):
                    asked = {q.get("question"): q for q in result.get("questions") or [] if isinstance(q, dict)}
                    for question, answer in result["answers"].items():
                        labels = [str(o.get("label")) for o in asked.get(question, {}).get("options") or []]
                        yield at, "dialog", (question + ("\n선택지: " + " / ".join(labels) if labels else "")
                                             + f"\n→ {answer}")
                    continue
                origin = row.get("origin")
                if row.get("isMeta") or row.get("isCompactSummary") or (origin and origin.get("kind") != "human"):
                    continue
                content = (row.get("message") or {}).get("content")
                if isinstance(content, list):
                    if any(b.get("type") == "tool_result" for b in content if isinstance(b, dict)):
                        continue
                    content = "\n".join(b.get("text") or "" for b in content if isinstance(b, dict))
                yield at, "typed", str(content or "")

    def first_message(self, sid: str) -> str:
        if sid not in self._first:
            self._first[sid] = next((text for _, how, text in self.turns(sid) if how == "typed"), "")
        return self._first[sid]

    def words(self, sid: str) -> list[dict]:
        """The user's own words: not the brief that sib typed, not a desk message, not a harness block."""
        out = []
        for at, how, text in self.turns(sid):
            text = PASTE_TAG.sub("", text).strip()
            if (not text or "(from sib)" in text or text.startswith(("desk-message:", "<", "[Request interrupted"))
                    or (how == "typed" and BRIEF_PATH.search(text[:300]))):
                continue
            out.append({"at": at, "session": sid, "how": how, "text": mask(text)})
        return out

    # --- one task ---------------------------------------------------------------------------------------------

    def desk_lines(self, start: date | None = None) -> list[dict]:
        """Dated timeline lines of the desk notes, with the slugs and backticked names they carry."""
        out = []
        for path in sorted(self.desk.glob("[0-9]" * 6 + ".md")):
            try:
                day = datetime.strptime(path.stem, "%y%m%d").date()
            except ValueError:
                continue
            if day < (start or datetime.fromtimestamp(self.since).date()):
                continue
            active = False
            for number, line in enumerate(read_lines(path, self.warnings), 1):
                if line.startswith("## "):
                    active = "타임라인" in line or "timeline" in line.lower()
                elif active and re.match(r"^- \d{2}:\d{2}\b", line):
                    names = re.findall(r"`([^`]+)`", line)
                    out.append({"day": day, "text": line, "source": f"{path}:{number}",
                                "slugs": re.findall(r"\[slug:([^\]\s]+)\]", line),
                                "names": {slugish(n).lower() for n in names}})
        return out

    def task(self, slug: str, desk: list[dict] | None = None) -> Task:
        slug = self.lower.get(slug.lower(), slug)
        t, saved = Task(slug), self.saved.get(slug, {})
        for sid, info in saved.get("sessions", {}).items():
            t.sessions[sid] = dict(info)
        for kind, r in self.rows.get(slug, []):
            (t.closes if kind == "closed" else t.reports).append(r)
            title = title_alias(str(r.get("title") or ""))
            # Before the first patrol a report carries the folder's name as its title: that names no task.
            folders = {Path(str(r.get(k) or "/")).name for k in ("cwd", "session_cwd")} - {slug}
            if title and title not in t.titles and title not in folders:
                t.titles.append(title)
            sid = str(r.get("session") or self.panel_session.get(str(r.get("panel") or ""), ""))
            if sid:
                s = t.sessions.setdefault(sid, {})
                s["cwd"] = s.get("cwd") or r.get("session_cwd") or r.get("cwd") or ""
                s["agent"] = s.get("agent") or r.get("agent") or ""
        seen = {(r.get("seq"), r.get("at")) for r in t.reports}
        t.reports += [r for r in saved.get("reports", []) if (r.get("seq"), r.get("at")) not in seen]
        t.reports.sort(key=lambda r: float(r.get("at") or 0))
        t.closes.sort(key=lambda r: float(r.get("at") or 0))

        path = self.briefs / f"{slug}.md"
        if path.is_file():
            t.brief, t.brief_source = "\n".join(read_lines(path, self.warnings)), str(path)
        else:
            for sid in t.sessions:  # the task text was typed into the pane instead of a file
                text = self.first_message(sid)
                if CONTRACT in PASTE_TAG.sub("", text):
                    t.brief = typed_brief(text)
                    t.brief_source = f"세션 {sid[:8]} 의 첫 글"
                    break
        if not t.brief and saved.get("brief"):
            t.brief, t.brief_source = saved["brief"], f"사본 ({saved.get('brief_source', '')})"

        for sid in t.sessions:
            t.words += self.words(sid)
        live = {(w["session"], w["at"], w["text"]) for w in t.words}
        t.words += [w for w in saved.get("words", []) if (w["session"], w["at"], w["text"]) not in live]
        t.words.sort(key=lambda w: w["at"])

        names = {n.lower() for n in [slug, *t.titles, *(slugish(x) for x in t.titles)] if n}
        for d in desk if desk is not None else self.desk_lines():
            if slug in d["slugs"] or (d["names"] & names):
                t.timeline.append(d)
        text = "\n".join([str(r.get("text") or "") for r in t.reports] + [str(r.get("verified") or "") for r in t.closes])
        ids = list(dict.fromkeys(HEX.findall(text)))
        t.pulls = list(dict.fromkeys(PULL.findall(text)))
        t.commits, t.unknown_ids = find_commits(ids, self.repos(t, text))
        self.link_decisions(t, names)
        panels = {str(r.get("panel")).lower() for r in t.reports + t.closes if r.get("panel")}
        t.asked = [a for a in self.asks if str(a.get("panel") or "-").lower() in panels
                   or re.sub(r"^\d{6}-", "", str(a.get("card") or "")).lower() == slug.lower()]
        t.shelf = sorted(str(p) for p in self.shelf.glob("*.md") if re.sub(r"^\d{6}-", "", p.stem) == slug)
        t.shelf += [s for s in dict.fromkeys(str(r["shelf"]) for r in t.closes if r.get("shelf")) if s not in t.shelf]
        return t

    def link_decisions(self, t: Task, names: set[str]) -> None:
        """By the line's ref, or by the dialog id that the session's own transcript holds."""
        shorts = tuple(c["short"] for c in t.commits)
        for path in self.areas:
            active = False
            for line in read_lines(path, self.warnings) if path.exists() else []:
                if line.startswith("#"):
                    active = line.strip() == "### Decision log" or path.stem.endswith("-archive")
                elif active and re.match(r"^- \d{2}-\d{2} \d{2}:\d{2} \|", line):
                    refs = extract_refs(line)
                    refs += [x for r in refs for x in re.split(r"[,\s]+", r) if x.lower() == t.slug.lower()]
                    if any(slugish(r).lower() in names or r.lower() in names
                           or (HEX.fullmatch(r) and r.startswith(shorts)) for r in refs):
                        t.decisions.append(line)
        try:
            dialogs = json.loads(self.decided.read_text(encoding="utf-8")).get("dialogs", {})
        except (OSError, ValueError, AttributeError):
            dialogs = {}
        for sid in t.sessions if dialogs else []:
            path = self.transcript(sid)
            try:
                used = set(re.findall(r"toolu_\w+", path.read_text(encoding="utf-8", errors="replace"))) if path else set()
            except OSError:
                used = set()
            t.decisions += [line for key, line in dialogs.items() if key in used and isinstance(line, str)]
        t.decisions = sorted(dict.fromkeys(t.decisions), key=lambda x: x[2:13])

    def repos(self, t: Task, text: str) -> list[Path]:
        """Main checkouts of the folders the task worked in or named; a removed worktree maps to its repository."""
        found: list[Path] = []
        places = [str(s.get("cwd") or "") for s in t.sessions.values()]
        places += re.findall(r"(?:~|/)[\w.@+-]*(?:/[\w.@+-]+)+", text)
        for place in dict.fromkeys(places):
            p = Path(WORKTREE.split(place)[0].replace("~", str(self.home), 1)) if place else None
            while p and p != p.parent and p != self.home:
                if (p / ".git").exists():
                    if p not in found:
                        found.append(p)
                    break
                p = p.parent
        return found[:8]


def git(repo: Path, *args: str, stdin: str = "") -> str:
    try:
        return subprocess.run(["git", "-C", str(repo), *args], input=stdin, capture_output=True, text=True,
                              timeout=20).stdout
    except (OSError, subprocess.SubprocessError):
        return ""


def find_commits(ids: list[str], repos: list[Path]) -> tuple[list[dict], list[str]]:
    """Keep only ids that git confirms as commits; other ids (mail, records, remote-only) are named as unknown."""
    commits, left = [], list(ids)
    for repo in repos:
        if not left:
            break
        out = git(repo, "cat-file", "--batch-check", stdin="".join(i + "\n" for i in left)).splitlines()
        good = [i for i, line in zip(left, out) if re.fullmatch(r"[0-9a-f]{40,64} commit \d+", line)]
        left = [i for i in left if i not in good]
        if not good:
            continue
        head = git(repo, "rev-parse", "--abbrev-ref", "HEAD").strip()
        pushed = git(repo, "rev-parse", "--abbrev-ref", "@{upstream}").strip()
        shown = git(repo, "log", "--no-walk=unsorted", "--format=%H%x1f%at%x1f%s", *good).splitlines()
        have = {c["id"] for c in commits}
        for line in shown:
            full, at, subject = line.split("\x1f", 2)
            if full in have:
                continue
            have.add(full)
            inside = git(repo, "for-each-ref", "--contains", full, "--format=%(refname:short)").split()
            commits.append({"id": full, "short": full[:7], "at": float(at), "subject": subject, "repo": str(repo),
                            "branch": head if head in inside else "", "upstream": pushed if pushed in inside else ""})
    return sorted(commits, key=lambda c: c["at"]), left


def brief_parts(text: str) -> dict[str, str]:
    """Labelled parts of a brief (`Goal:` or `## Goal`); text before the first label is `head`."""
    parts: dict[str, list[str]] = {"head": []}
    key = "head"
    for line in text.splitlines():
        label, title = LABEL.match(line), HEADING.match(line)
        if label:
            key = label[1].strip().lower()
            parts.setdefault(key, []).append(label[2])
        elif title:
            key = title[1].strip(" :").lower()
            parts.setdefault(key, [])
        else:
            parts.setdefault(key, []).append(line)
    return {k: "\n".join(v).strip() for k, v in parts.items() if "\n".join(v).strip()}


def report_field(text: str, name: str) -> str:
    """One `name: value` field of a done-report, up to the next field."""
    match = re.search(rf"(?im)^\s*[-*]*\s*{name}\s*:\s*(.*(?:\n(?!\s*[-*]*\s*[\w ·/-]{{2,40}}:).*)*)", text)
    return match[1].strip() if match else ""


def review_parts(text: str) -> tuple[list[str], list[str]]:
    """Split a closing review into what the desk wrote as checked and what it marked as the session's claim."""
    checked, claimed = [], []
    for part in re.split(r";\s+", text.strip()):
        if part:
            (claimed if re.search(r"session's (?:own )?(?:claim|word)|세션의 말", part) else checked).append(part)
    return checked, claimed


def compared(row: dict) -> bool:
    """True when the desk wrote a review of the report; a pane that was only parked was never compared."""
    text = str(row.get("verified") or "")
    return bool(text) and not re.match(r"auto-park|parked: shelf card", text)


def decision(line: str) -> dict[str, str]:
    """`MM-DD HH:MM | kind | by:who | what | ref:...` as fields."""
    cells = [c.strip() for c in line[2:].split(" | ")]
    who = next((c[3:] for c in cells if c.startswith("by:")), "")
    what = cells[3] if len(cells) > 3 else line[2:]
    undone = re.search(r"reversed_by:([^|]+)", line)
    return {"at": cells[0], "kind": cells[1] if len(cells) > 1 else "", "by": who, "what": what,
            "undone": undone[1].strip() if undone else "", "asked": "asked" if "asked" in cells else ""}


def ask_text(a: dict) -> str:
    options = " / ".join(map(str, a.get("options") or []))
    return "\n".join(x for x in (str(a.get("question") or ""), f"선택지: {options}" if options else "",
                                 f"권고: {a['recommendation']}" if a.get("recommendation") else "") if x)


def four(t: Task) -> list[tuple[str, list[str]]]:
    """What the user has to understand about this task, before any evidence. An empty list renders as '없음'."""
    lines = [(line, decision(line)) for line in dict.fromkeys(t.decisions)]
    dialogs = [w for w in t.words if w["how"] == "dialog"]
    mine = [f"{stamp(w['at'])} {w['text']}" for w in dialogs]
    answered, used = [a for a in t.asked if not a["open"]], []
    for line, d in lines:
        # A dialog's own log line repeats the pick above it.
        if d["by"] != "user" or (dialogs and "→" in d["what"] and "asked" not in d["asked"]) or "(선택 창)" in d["what"]:
            continue
        hit = [a for a in answered if re.search(rf"\b{re.escape(str(a.get('id')))}\b", line)]
        used += [a["id"] for a in hit]
        mine.append(f"{d['at']} {d['what']}" + ("\n그때의 질문: " + ask_text(hit[0]) if hit else "\n선택지: 기록 없음")
                    + (f"\n뒤집힘: {d['undone']}" if d["undone"] else ""))
    # Only an id joins a question to a decision: a near time once paired a pick with another question.
    mine += [f"{stamp(a.get('ended'))} 답이 끝난 질문 (어느 결정의 것인지 기록에 이어지지 않음)\n{ask_text(a)}"
             for a in answered if a.get("id") not in used]
    revert = re.search(r"(?i)\bRevert:\s*([^\n]+)", t.brief)
    others, routine = [], 0
    who = {"lead": "영역 담당", "desk": "데스크", "session": "세션"}
    for line, d in lines:
        if d["by"] not in who:
            continue
        if d["kind"] in ("place", "close"):
            routine += 1
            continue
        commit = next((c for c in t.commits if c["short"] in line), None)
        undo = (f"git -C {c_path(commit['repo'])} revert {commit['short']}" if commit else
                f"데스크에 \"{t.slug} 의 {d['at']} 결정을 바꿔\" 라고 말함")
        others.append(f"{d['at']} {who[d['by']]}: {d['what']}\n되돌리기: " + (f"이미 뒤집힘 ({d['undone']})" if d["undone"] else undo))
    if t.commits:
        how = "\n".join(f"  git -C {c_path(c['repo'])} revert {c['short']}   # {c['subject'][:70]}" if c["branch"] else
                        f"  {c['short']} 는 지금 브랜치에 없음: 합치지 않으면 됨   # {c['subject'][:70]}" for c in t.commits)
        others.append("세션: 구체적인 구현 (아래 커밋의 내용)\n되돌리기: " + (revert[1] if revert else "커밋을 되돌림") + "\n" + how)
    if routine:
        others.append(f"데스크: 배치·닫기 {routine}건 (아래 구현의 결정에 있음)")
    open_claims = [f"{stamp(r.get('at'))} {x}" for r in t.closes for x in review_parts(str(r.get("verified") or ""))[1]]
    last = max([float(r.get("at") or 0) for r in t.closes if compared(r)], default=0.0)
    later = [r for r in t.reports if float(r.get("at") or 0) > last]
    for r in later:
        why = "데스크의 대조가 아직 없음" if not t.closes else "이 보고 뒤에 데스크의 대조가 없음"
        said = report_field(str(r.get("text") or ""), "did") or str(r.get("text") or "")
        open_claims.append(f"{stamp(r.get('at'))} {why}: {said[:300]}")
    if t.closes and not last and not t.reports:
        open_claims.append(f"{stamp(t.closes[-1].get('at'))} 보고 없이 닫힘")
    if t.unknown_ids:
        open_claims.append("보고에 적혔지만 git 에서 찾지 못한 번호 (커밋이 아닐 수 있음): " + ", ".join(t.unknown_ids))
    waiting = [ask_text(a) + (f"\n기한: {a['due']}" if a.get("due") else "") for a in t.asked if a["open"]]
    ended = t.closes[-1] if t.closes else {}
    left = str((ended.get("check") or {}).get("question") or "")
    # The pane's own last question counts only while nothing newer answered it and no record already holds it.
    if left and not compared(ended) and not any(a["open"] or float(a.get("ended") or 0) >= float(ended["at"]) for a in t.asked):
        waiting.append(f"{stamp(ended.get('at'))} 닫을 때 답이 없던 질문: {left}")
    return list(zip(FOUR, (mine, others, open_claims, waiting)))


def c_path(path: str) -> str:
    home = str(Path.home())
    return "~" + path[len(home):] if path.startswith(home + "/") else path


def tests_said(t: Task) -> list[str]:
    """Report sentences that name a check run before the merge."""
    out = []
    for r in t.reports:
        for part in re.split(r"(?<=[.;])\s+|\n", str(r.get("text") or "")):
            if re.search(r"(?i)\b(tests?|bats|pytest|lint|typecheck|CI)\b|테스트|검사", part) and re.search(
                    r"(?i)pass|fail|ok\b|green|clean|통과|실패|\d", part):
                out.append(f"{stamp(r.get('at'))} {part.strip()}")
    return list(dict.fromkeys(out))


def user_quotes(line: dict) -> list[str]:
    """The quoted words of a desk line that starts with the user's action."""
    if not re.match(r"^- \d{2}:\d{2} (?:순찰[^.]*\. )?사용자", line["text"]):
        return []
    return re.findall(r"[\"“]([^\"”]{2,})[\"”]", line["text"])


def reached(t: Task) -> list[bool]:
    parts = brief_parts(t.brief)
    return [bool(t.words or t.brief or any(user_quotes(d) for d in t.timeline)),
            bool(parts.get("done when") or parts.get("measure")), bool(t.sessions),
            bool(t.commits), any(compared(r) for r in t.closes)]


def sections(t: Task) -> list[tuple[str, list[tuple[str, list[str]]]]]:
    """The evidence as data: five stages, each a list of (label, items). An empty list renders as '없음'."""
    parts = brief_parts(t.brief)
    words = [(w["at"], f"{stamp(w['at'])} {'[선택 창] ' if w['how'] == 'dialog' else ''}{w['text']}") for w in t.words]
    desk = [f"{d['day']:%m-%d} {d['text'][2:7]} {q}" + (" (여러 작업에 함께 적힌 줄)" if len(set(d["slugs"])) > 1 else "")
            for d in t.timeline for q in user_quotes(d)]
    known = [k for k in ("context", "goal", "done when", "measure") if parts.get(k)]
    intent = [("사용자의 말: 데스크에서", desk), ("사용자의 말: 세션에서", [w for _, w in words]),
              ("Context", [parts["context"]] if "context" in parts else []),
              ("Goal", [parts["goal"]] if "goal" in parts else [])]
    if t.brief and not {"context", "goal"} & set(known):
        intent.append(("브리프 (Context·Goal 칸이 없어 앞부분)", [parts.get("head") or t.brief[:1500]]))
    spec = [("Done when", [parts["done when"]] if "done when" in parts else []),
            ("Measure", [parts["measure"]] if "measure" in parts else [])]
    sessions = []
    for sid, s in t.sessions.items():
        resume = "codex resume" if s.get("agent") == "codex" else "claude --resume"
        sessions.append(f"{s.get('agent') or '?'} · {s.get('cwd') or '?'}\n{resume} {sid}")
    did = [f"{stamp(r.get('at'))} {r.get('state') or '보고'}: {report_field(str(r.get('text') or ''), 'did') or str(r.get('text') or '')[:300]}"
           for r in t.reports]
    build = [("세션", sessions), ("결정", [d[2:] for d in t.decisions]), ("한 일 (세션의 말)", did)]
    commits = []
    for c in t.commits:
        where = f"{c['branch']} 에 있음" if c["branch"] else "지금 브랜치에는 없음"
        where += f", {c['upstream']} 에 있음" if c["upstream"] else ", 원격에는 없음"
        commits.append(f"{c['short']} {c['subject']}\n{stamp(c['at'])} · {c['repo']} · {where}")
    merge = [("커밋 (보고·검토에 적혔고 git 에서 확인됨)", commits), ("PR", t.pulls)]
    if t.unknown_ids:
        merge.append(("git 에서 찾지 못한 번호 (커밋이 아닐 수 있음)", [", ".join(t.unknown_ids)]))
    checked, tool = [], []
    for r in t.closes:
        at = stamp(r.get("at"))
        if compared(r):
            checked += [f"{at} {x}" for x in review_parts(str(r["verified"]))[0]]
        elif r.get("verified"):
            checked.append(f"{at} 대조하지 않고 보관함 ({r['verified']})")
        c = r.get("check") or {}
        facts = [f"미커밋 {c['uncommitted']}" if "uncommitted" in c else "", f"미push {c['unpushed']}" if c.get("unpushed") else "",
                 f"답 없는 질문 \"{c['question']}\"" if c.get("question") else ""]
        if any(facts):
            tool.append(f"{at} " + ", ".join(f for f in facts if f))
    left = [f"{stamp(r.get('at'))} {x}" for r in t.reports[-1:] if (x := report_field(str(r.get("text") or ""), "remaining"))]
    after = [parts["measure"]] if "measure" in parts else []
    after += [f"{stamp(r.get('at'))} 보고: {x}" for r in t.reports if (x := report_field(str(r.get("text") or ""), "measure"))]
    check = [("머지 전 검사 (세션의 말)", tests_said(t)), ("보고 대조: 데스크의 완료 검토", checked), ("보고 대조: 닫을 때 도구가 잰 것", tool),
             ("머지 뒤 평가: Measure 와 다시 재는 날", after), ("남은 일 (마지막 보고)", left), ("선반 카드", t.shelf)]
    return list(zip(STAGES, (intent, spec, build, merge, check)))


def state_line(t: Task) -> str:
    last_close, last_report = (x[-1] if x else {} for x in (t.closes, t.reports))
    if float(last_close.get("at") or 0) >= float(last_report.get("at") or 0) and last_close:
        return f"닫힘 {stamp(last_close['at'])}"
    return f"열림 · 마지막 보고 {last_report.get('state') or ''} {stamp(last_report.get('at'))}".rstrip() if last_report else "보고 없음"


def page_markdown(t: Task, full: bool = False) -> str:
    marks = reached(t)
    def bullets(items: list[str]) -> list[str]:
        return ["- " + clip(i, full).replace("\n", "\n  ") for i in items] or ["없음"]

    out = [f"# {t.slug}", "", state_line(t) + (" · 제목: " + " / ".join(t.titles) if t.titles and t.titles != [t.slug] else "")]
    for label, items in four(t):
        out += ["", f"## {label}", "", *bullets(items)]
    out += ["", "---", "", "# 근거: " + " → ".join(f"{'●' if m else '○'} {s}" for s, m in zip(STAGES, marks))]
    for stage, groups in sections(t):
        out += ["", f"## {stage}"]
        for label, items in groups:
            out += ["", f"**{label}**" + ("" if items else ": 없음"), *(bullets(items) if items else [])]
    out += ["", "## 원문", "", f"- 브리프: {t.brief_source or '없음'}", f"- 보고 {len(t.reports)}건, 데스크 노트 {len(t.timeline)}줄"]
    if full:
        out += ["", "### 브리프", "", t.brief or "없음"]
        for r in t.reports:
            out += ["", f"### 보고 {stamp(r.get('at'))}", "", str(r.get("text") or "")]
        out += ["", "### 데스크 노트", "", *(f"{d['text']}  ({d['source']})" for d in t.timeline)]
    else:
        out.append(f"- 전부 보기: brief task {t.slug} --full")
    return "\n".join(out) + "\n"


def clip(text: str, full: bool, limit: int = 1200) -> str:
    return text if full or len(text) <= limit else text[:limit].rstrip() + f" … ({len(text) - limit}자 더 있음)"


CSS = """:root{color-scheme:light dark;--bg:#fafaf8;--fg:#22231f;--mute:#6b6d66;--line:#dcdcd4;--on:#1c7c54;--card:#fff}
@media(prefers-color-scheme:dark){:root{--bg:#191a18;--fg:#e7e7e1;--mute:#a0a299;--line:#373934;--on:#5fcf9b;--card:#21231f}}
*{box-sizing:border-box}body{margin:0;background:var(--bg);color:var(--fg);font:15px/1.65 system-ui,sans-serif}
main{max-width:860px;margin:0 auto;padding:28px 20px 80px}h1{font-size:24px;margin:8px 0;overflow-wrap:anywhere}
a{color:var(--on)}.m{color:var(--mute);font-size:13px}
.st{display:inline-block;border:1px solid var(--line);border-radius:6px;padding:3px 10px;color:var(--mute);white-space:nowrap}
.on{color:var(--on)!important;border-color:var(--on)!important}section{border-top:1px solid var(--line);margin-top:28px;padding-top:8px}
h2{font-size:18px;margin:8px 0}h3{font-size:13px;color:var(--mute);margin:16px 0 4px;font-weight:600}
ul{margin:0;padding:0;list-style:none}li{background:var(--card);border:1px solid var(--line);border-radius:6px;padding:8px 12px;margin:6px 0;white-space:pre-wrap;overflow-wrap:anywhere}
details{margin-top:12px}summary{cursor:pointer}pre{white-space:pre-wrap;overflow-wrap:anywhere;font:13px/1.6 ui-monospace,monospace}
.row{display:flex;flex-wrap:wrap;gap:4px 12px;align-items:baseline;padding:8px 0;border-bottom:1px solid var(--line)}.row a{font-weight:600;overflow-wrap:anywhere}"""


def shell(title: str, body: str) -> str:
    return ("<!DOCTYPE html><html lang=\"ko\"><head><meta charset=\"utf-8\"><meta name=\"viewport\" "
            f"content=\"width=device-width,initial-scale=1\"><title>{escape(title)}</title><style>{CSS}</style></head>"
            f"<body><main>{body}</main></body></html>")


def page_html(t: Task) -> str:
    body = [f"<p class=\"m\"><a href=\"/tasks\">작업 기록</a> · {escape(state_line(t))}</p><h1>{escape(t.slug)}</h1>"]
    if t.titles and t.titles != [t.slug]:
        body.append(f"<p class=\"m\">{escape(' / '.join(t.titles))}</p>")
    def items_html(items: list[str]) -> str:
        return "<ul>" + "".join(f"<li>{escape(x)}</li>" for x in items) + "</ul>" if items else "<p class=\"m\">없음</p>"

    for label, items in four(t):
        count = f" <span class=\"m\">{len(items)}</span>" if items else ""
        body.append(f"<section><h2>{label}{count}</h2>{items_html(items)}</section>")
    body.append("<section><h2>근거</h2>")
    for (stage, groups), mark in zip(sections(t), reached(t)):
        body.append(f"<details><summary><span class=\"st{' on' if mark else ''}\">{'●' if mark else '○'} {stage}</span></summary>")
        body += [f"<h3>{escape(label)}</h3>{items_html(items)}" for label, items in groups]
        body.append("</details>")
    body.append("</section>")
    originals = [(f"브리프 ({t.brief_source})", t.brief)] if t.brief else []
    originals += [(f"보고 {stamp(r.get('at'))}", str(r.get("text") or "")) for r in t.reports]
    if t.timeline:
        originals.append((f"데스크 노트 {len(t.timeline)}줄", "\n\n".join(f"{d['text']}\n{d['source']}" for d in t.timeline)))
    body.append("<section><h2>원문</h2>" + "".join(
        f"<details><summary>{escape(a)}</summary><pre>{escape(b)}</pre></details>" for a, b in originals) + "</section>")
    return shell(t.slug, "".join(body))


def listing(index: Index, start: date, end: date) -> tuple[list[tuple[float, str, dict]], list[dict]]:
    """Tasks with a report or a closing in the period, newest first, and the user's requests no task took."""
    low = datetime.combine(start, datetime.min.time()).timestamp()
    high = datetime.combine(end + timedelta(days=1), datetime.min.time()).timestamp()
    rows = []
    for slug, items in index.rows.items():
        inside = [r for r in items if low <= float(r[1].get("at") or 0) < high]
        if inside:
            kind, last = max(inside, key=lambda x: float(x[1]["at"]))
            rows.append((float(last["at"]), slug, {
                "state": "닫힘" if kind == "closed" else str(last.get("state") or "보고"),
                "brief": slug in index.brief_names, "reports": sum(k == "report" for k, _ in items),
                "review": any(r.get("verified") for k, r in items if k == "closed"),
                "title": title_alias(str(last.get("title") or ""))}))
    titles = {slugish(str(r.get("title") or "")).lower() for r in index.closed + index.ledger}
    loose = [d for d in index.desk_lines(start) if d["day"] <= end and not d["slugs"] and user_quotes(d)
             and not d["names"] & (titles | set(index.lower))]
    return sorted(rows, reverse=True), loose


def list_markdown(index: Index, start: date, end: date) -> str:
    rows, loose = listing(index, start, end)
    out, day = [f"# 작업 기록 {start} ~ {end} · {len(rows)}개"], ""
    for at, slug, r in rows:
        if stamp(at)[:5] != day:
            day = stamp(at)[:5]
            out += ["", f"## {day}"]
        out.append(f"- {stamp(at)[6:]} {slug} · {r['state']} · 브리프 {'있음' if r['brief'] else '파일 없음'} · 보고 {r['reports']}"
                   f" · 닫기 검토 {r['review']}")
    out += ["", f"## 세션이 되지 않은 요청 후보 {len(loose)}개", "",
            "데스크 노트에서 사용자의 말이 있고 작업 이름이 없는 줄입니다. 데스크가 바로 답한 것도 들어 있습니다."]
    out += [f"- {d['day']:%m-%d} {d['text'][2:260]}" for d in reversed(loose)]
    return "\n".join(out) + "\n"


def list_html(index: Index, start: date, end: date) -> str:
    rows, loose = listing(index, start, end)
    body = [f"<p class=\"m\"><a href=\"/\">사무실</a></p><h1>작업 기록</h1><p class=\"m\">{start} ~ {end} · {len(rows)}개 · "
            f"<a href=\"/tasks?days=7\">7일</a> · <a href=\"/tasks?days=30\">30일</a></p>"]
    day = ""
    for at, slug, r in rows:
        if stamp(at)[:5] != day:
            day = stamp(at)[:5]
            body.append(f"<h2>{day}</h2>")
        body.append(f"<div class=\"row\"><span class=\"m\">{stamp(at)[6:]}</span><a href=\"/task/{escape(slug)}\">{escape(slug)}</a>"
                    f"<span class=\"m\">{escape(r['state'])} · 보고 {r['reports']}{'' if r['brief'] else ' · 브리프 파일 없음'}"
                    f"{'' if r['review'] else ' · 닫기 검토 없음'}</span></div>")
    body.append(f"<section><h2>세션이 되지 않은 요청 후보 {len(loose)}개</h2><p class=\"m\">데스크 노트에서 사용자의 말이 있고 작업 이름이 "
                "없는 줄입니다. 데스크가 바로 답한 것도 들어 있습니다.</p><ul>"
                + "".join(f"<li>{d['day']:%m-%d} {escape(d['text'][2:])}</li>" for d in reversed(loose)) + "</ul></section>")
    return shell("작업 기록", "".join(body))


def put(path: Path, text: str) -> bool:
    """Replace a private file when its text changed."""
    if path.exists() and path.read_text(encoding="utf-8") == text:
        return False
    tmp = path.with_suffix(".tmp")
    tmp.touch(mode=0o600)
    tmp.write_text(text, encoding="utf-8")
    os.replace(tmp, path)
    return True


def fresh(index: Index, slug: str) -> bool:
    """True when no source of the copy changed since it was written."""
    record = index.store / slug / "record.json"
    if slug not in index.saved:
        return False
    sources = [index.briefs / f"{slug}.md", *(index.files.get(s) for s in index.saved[slug].get("sessions", {}))]
    newest = max([float(r.get("at") or 0) for _, r in index.rows.get(slug, [])]
                 + [p.stat().st_mtime for p in sources if p and p.exists()], default=0)
    return record.stat().st_mtime > newest


def save_desk(index: Index) -> None:
    """The user's words to the desk itself belong to no single task, and expire with the desk's transcript too."""
    path = index.store / "_desk" / "words.jsonl"
    rows = [r for _, r in json_rows(path, index.warnings)] if path.exists() else []
    done = {r["session"] for r in rows}
    desks = {str(r["session"]) for r in index.closed if r.get("session") and r.get("title") == "orch"
             and float(r.get("at") or 0) >= index.since}
    new = [w for sid in sorted(desks - done) for w in index.words(sid)]
    if new:
        path.parent.mkdir(exist_ok=True, mode=0o700)
        rows = sorted(rows + new, key=lambda r: r["at"])
        put(path, "".join(json.dumps(r, ensure_ascii=False) + "\n" for r in rows))


def save(index: Index, slugs: list[str], force: bool = False) -> tuple[int, int]:
    """Write the text copy of each task; a word or report once copied is never dropped. Returns (written, all)."""
    desk, written = index.desk_lines(), 0
    index.store.mkdir(parents=True, exist_ok=True, mode=0o700)
    for slug in slugs:
        if not force and fresh(index, slug):
            continue
        t = index.task(slug, desk)
        if not (t.brief or t.words or t.reports):
            continue
        record = {"slug": slug, "brief_source": t.brief_source, "brief": mask(t.brief), "sessions": t.sessions, "words": t.words,
                  "reports": [r | {"text": mask(str(r.get("text") or ""))} for r in t.reports]}
        if t.brief_source.startswith("사본"):  # keep where the text first came from
            record["brief_source"] = index.saved[slug].get("brief_source", "")
        folder = index.store / slug
        folder.mkdir(exist_ok=True, mode=0o700)
        changed = False
        for name, text in (("record.json", json.dumps(record, ensure_ascii=False, indent=1) + "\n"),
                           ("page.md", mask(page_markdown(t, full=True)))):
            changed |= put(folder / name, text)
        os.utime(folder / "record.json")  # an unchanged copy is checked again only after a source changes
        written += changed
    return written, len(slugs)


def measure(index: Index, start: date, end: date) -> dict:
    """Per closing in the period: which records link. The desk's own pane counts in `closings` only."""
    low = datetime.combine(start, datetime.min.time()).timestamp()
    high = datetime.combine(end + timedelta(days=1), datetime.min.time()).timestamp()
    rows = [r for r in index.closed if low <= float(r.get("at") or 0) < high]
    count = {"closings": len(rows), "task_closings": 0, "brief_file": 0, "brief": 0, "report": 0, "commit": 0, "review": 0, "compared": 0, "all": 0}
    cache: dict[str, list[bool]] = {}
    missing: dict[str, list[str]] = {k: [] for k in ("brief", "report", "commit", "review")}
    desk: list[dict] = []
    for r in rows:
        slug = index.key_of(r)
        if not slug:
            continue
        count["task_closings"] += 1
        count["brief_file"] += slug in index.brief_names
        count["compared"] += compared(r)
        if slug not in cache:
            t = index.task(slug, desk)
            cache[slug] = [bool(t.brief), bool(t.reports), bool(t.commits), any(c.get("verified") for c in t.closes)]
            for name, ok in zip(missing, cache[slug]):
                if not ok:
                    missing[name].append(slug)
        for name, ok in zip(missing, cache[slug]):
            count[name] += ok
        count["all"] += all(cache[slug])
    tasks = {"tasks": len(cache), **{n: sum(v[i] for v in cache.values()) for i, n in enumerate(missing)},
             "all": sum(all(v) for v in cache.values())}
    return {"start": str(start), "end": str(end), "closings": count, "tasks": tasks, "missing": missing}


def web(path: str, query: dict[str, str]) -> str | None:
    """HTML for the local office server: `/tasks` and `/task/<slug>`; None for an unknown page."""
    home = Path.home()
    index = Index(home, local_values(home))
    if path == "/tasks":
        days = min(max(int(query["days"]), 1), 366) if query.get("days", "").isdigit() else 3
        return list_html(index, date.today() - timedelta(days=days - 1), date.today())
    slug = path.removeprefix("/task/")
    return page_html(index.task(slug)) if slug in index.rows or slug in index.known else None


def main(argv: list[str] | None = None) -> int:
    parser = argparse.ArgumentParser(prog="brief task", description="작업 하나의 기록을 의도 → 스펙 → 구현 → 머지 → 검증 한 장으로 본다. "
                                     "이름 없이 부르면 날짜별 목록. --save 말고는 아무것도 쓰지 않는다.")
    parser.add_argument("slug", nargs="?", help="작업 이름(브리프 파일 이름). 앞부분만 써도 하나로 정해지면 찾는다")
    parser.add_argument("--full", action="store_true", help="브리프·보고·데스크 노트의 원문까지")
    parser.add_argument("--html", action="store_true", help="HTML 로 출력")
    parser.add_argument("--day", metavar="YYYY-MM-DD", help="목록: 그날만")
    parser.add_argument("--days", type=int, default=3, help="목록: 최근 며칠 (기본 3)")
    parser.add_argument("--save", action="store_true", help="사용자의 말·브리프·보고의 사본을 이 기기에 남긴다 (이름이 없으면 전부)")
    parser.add_argument("--measure", nargs=2, metavar=("START", "END"), help="그 기간에 닫힌 작업의 기록 연결률(JSON)")
    args = parser.parse_args(argv)
    home = Path.home()
    try:
        index = Index(home, local_values(home))
        slug = ""
        if args.slug:
            names = set(index.rows) | index.known
            hits = [args.slug] if args.slug in names else sorted(n for n in names if n.lower().startswith(args.slug.lower()))
            if len(hits) != 1:
                raise ValueError(f"작업을 하나로 정하지 못함: {args.slug}" + (" · 후보: " + ", ".join(hits[:10]) if hits else " (기록 없음)"))
            slug = hits[0]
        if args.save:
            written, total = save(index, [slug] if slug else sorted(index.rows), force=bool(slug))
            if not slug:
                save_desk(index)
            print(f"사본: {written}개를 새로 씀 (작업 {total}개) · {index.store}")
        elif args.measure:
            print(json.dumps(measure(index, *map(date.fromisoformat, args.measure)), ensure_ascii=False, indent=1))
        elif slug:
            t = index.task(slug)
            print(page_html(t) if args.html else page_markdown(t, args.full), end="")
        else:
            end = date.fromisoformat(args.day) if args.day else date.today()
            start = end if args.day else end - timedelta(days=max(args.days, 1) - 1)
            print((list_html if args.html else list_markdown)(index, start, end), end="")
        for warning in dict.fromkeys(index.warnings):
            print(warning, file=sys.stderr)
        return 0
    except (OSError, ValueError) as exc:
        parser.error(str(exc))


if __name__ == "__main__":
    raise SystemExit(main())
