"""Collect trace evidence without calling agents, moving cursors, or writing files."""

from __future__ import annotations

import argparse
from dataclasses import asdict, dataclass, field
from datetime import date, datetime, timedelta
import json
import hashlib
import os
from pathlib import Path
import re
import shlex
import sys
from typing import Any


@dataclass
class Record:
    """One dated source observation, with its original location and identity."""

    kind: str
    day: date
    text: str
    source: str
    line: int
    refs: list[str] = field(default_factory=list)
    data: dict[str, Any] = field(default_factory=dict)


@dataclass
class Case:
    """Evidence sharing an explicit identity; signals require human review."""

    id: str
    title: str
    records: list[Record] = field(default_factory=list)
    signals: list[str] = field(default_factory=list)


def local_values(home: Path) -> dict[str, str]:
    """Read literal local settings; never source shell code."""
    path = home / ".config/cmux/local.env"
    values = {}
    if path.exists():
        for line in path.read_text().splitlines():
            key, sep, value = line.partition("=")
            if sep and key.startswith("BRIEF_"):
                values[key] = value.strip().strip('\"\'')
    values.update({k: v for k, v in os.environ.items() if k.startswith("BRIEF_")})
    return values


def period(day: str | None, week: str | None) -> tuple[date, date]:
    """Resolve a local calendar day or ISO week, including year boundaries."""
    if day:
        start = date.fromisoformat(day)
        return start, start
    if week:
        if not re.fullmatch(r"\d{4}-W\d{2}", week):
            raise ValueError("주 형식은 YYYY-Www 입니다")
        year, number = week.split("-W")
        start = date.fromisocalendar(int(year), int(number), 1)
    else:
        today = date.today()
        start = today - timedelta(days=today.weekday())
    return start, start + timedelta(days=6)


def read_lines(path: Path, warnings: list[str]) -> list[str]:
    """Report unavailable sources without hiding the remaining evidence."""
    try:
        return path.read_text(encoding="utf-8").splitlines()
    except (OSError, UnicodeError) as exc:
        warnings.append(f"읽지 못함: {path}: {exc}")
        return []


def json_rows(path: Path, warnings: list[str]) -> list[tuple[int, dict]]:
    """Keep valid JSONL rows even when a concurrent append is incomplete."""
    result = []
    for number, line in enumerate(read_lines(path, warnings), 1):
        if not line.strip():
            continue
        try:
            row = json.loads(line)
            if not isinstance(row, dict):
                raise ValueError("객체가 아님")
            result.append((number, row))
        except ValueError as exc:
            warnings.append(f"건너뜀: {path}:{number}: {exc}")
    return result


def dated(month_day: str, start: date, end: date) -> date | None:
    """Resolve yearless log dates only inside the requested period."""
    for year in range(start.year, end.year + 1):
        try:
            found = date.fromisoformat(f"{year}-{month_day}")
        except ValueError:
            continue
        if start <= found <= end:
            return found
    return None


def title_alias(text: str) -> str:
    """Remove the display-only repository suffix used in closed records."""
    return text.split(" | ", 1)[0].strip().strip("`")


def extract_refs(text: str) -> list[str]:
    """Extract explicit ref fields and slug tags, not temporary TODO numbers."""
    refs = re.findall(r"\[slug:([^\]\s]+)\]", text)
    refs += [part.strip().strip("`") for match in
             re.findall(r"(?:^|\|)\s*ref:\s*([^|\n]+)", text)
             for part in match.split(" / ")]
    return [ref for ref in refs if ref not in ("", "-", "brief closed")]


def collect(home: Path, settings: dict[str, str], start: date,
            end: date) -> tuple[list[Record], list[str]]:
    """Read timeline, decisions, ledger, closed/audit cache, and scout roster."""
    warnings: list[str] = []
    records: list[Record] = []
    desk = Path(settings.get("BRIEF_DESK_DIR", str(home / ".local/share/cmux/desk"))).expanduser()
    cache = Path(settings.get("BRIEF_CASES_CACHE_DIR", str(home / ".cache/cmux"))).expanduser()
    config = home / ".config/cmux"
    state = Path(settings.get("BRIEF_SIB_STATE", str(home / ".local/share/sib/state"))).expanduser()
    slugs = {path.stem for path in state.glob("*.env")}
    current = start
    while current <= end:
        path = desk / "Desk" / (current.strftime("%y%m%d") + ".md")
        if path.exists():
            active = False
            for number, line in enumerate(read_lines(path, warnings), 1):
                if line.startswith("## "):
                    active = "타임라인" in line or "timeline" in line.lower()
                if active and re.match(r"^- \d{2}:\d{2}\b", line):
                    refs = extract_refs(line)
                    refs += [name for name in re.findall(r"`([^`]+)`", line) if name in slugs]
                    records.append(Record("timeline", current, line, str(path), number, refs))
        current += timedelta(days=1)
    if not (desk / "Desk").is_dir():
        warnings.append(f"타임라인 폴더 없음: {desk / 'Desk'}")
    for kind, path, heading in (
        ("decision", Path(settings.get("BRIEF_CASES_AREAS", str(config / "orch-areas.md"))).expanduser(), "### Decision log"),
        ("scout", Path(settings.get("BRIEF_CASES_ROSTER", str(config / "orch-roster.md"))).expanduser(), "## Log"),
    ):
        active = False
        for number, line in enumerate(read_lines(path, warnings), 1):
            if line.startswith("#"):
                active = line.strip() == heading
            match = re.match(r"^- (\d{2}-\d{2})(?:\s|\|)", line)
            found = dated(match[1], start, end) if match and active else None
            if found:
                records.append(Record(kind, found, line, str(path), number, extract_refs(line)))
    for kind, name in (("ledger", "brief-ledger.jsonl"), ("closed", "brief-closed.jsonl")):
        path = cache / name
        for number, row in json_rows(path, warnings):
            try:
                found = datetime.fromtimestamp(float(row["at"])).date()
            except (KeyError, ValueError, TypeError, OverflowError, OSError):
                warnings.append(f"시각 오류: {path}:{number}")
                continue
            if start <= found <= end:
                text = row.get("text") if kind == "ledger" else row.get("verified")
                records.append(Record(kind, found, str(text or json.dumps(row, ensure_ascii=False)),
                                      str(path), number, [], row))
    # Reading the cache avoids audit()'s writes and live git/transcript probes.
    path = cache / "brief-audit.json"
    lines = read_lines(path, warnings)
    if lines:
        try:
            rows = json.loads("\n".join(lines))
            if not isinstance(rows, dict):
                raise ValueError("객체가 아님")
            for key, row in rows.items():
                try:
                    if not isinstance(row, dict):
                        raise ValueError("검사 항목이 객체가 아님")
                    found = datetime.fromtimestamp(float(row["at"])).date()
                    if start <= found <= end:
                        records.append(Record("audit", found, json.dumps(row, ensure_ascii=False),
                                              str(path) + "#" + key, 1, [], row))
                except (KeyError, TypeError, ValueError, OverflowError, OSError) as exc:
                    warnings.append(f"검사 항목 오류: {path}#{key}: {exc}")
        except ValueError as exc:
            warnings.append(f"검사 캐시 오류: {path}: {exc}")
    return records, warnings


def load_aliases(path: Path | None) -> dict[str, list[str]]:
    """Load locally verified slug-to-title mappings; reject malformed config."""
    if path is None:
        return {}
    data = json.loads(path.read_text())
    if not isinstance(data, dict) or any(
        not isinstance(key, str) or not isinstance(value, list)
        or any(not isinstance(item, str) for item in value)
        for key, value in data.items()
    ):
        raise ValueError("별칭 파일은 {slug: [title, ref, ...]} 객체여야 합니다")
    return data


def group(records: list[Record], aliases: dict[str, list[str]]) -> list[Case]:
    """Join explicit identities; ambiguous names stay separate for inspection."""
    cases: dict[str, Case] = {}
    names: dict[str, set[str]] = {}
    identities: dict[str, str] = {}
    closures: dict[tuple[str, str], str] = {}

    def register(name: str, key: str) -> None:
        if name:
            names.setdefault(title_alias(name), set()).add(key)

    for slug, titles in aliases.items():
        cases[slug] = Case(slug, titles[0] if titles else slug)
        for name in [slug, *titles]:
            register(name, slug)

    # Reports and closures bind a session or panel to its title. CWD is never an identity.
    for rec in records:
        if rec.kind not in ("ledger", "closed"):
            continue
        row = rec.data
        title = title_alias(str(row.get("title") or ""))
        ids = [f"{k}:{row[k]}" for k in ("session", "panel") if row.get(k)]
        slug = row.get("slug")
        local = names.get(title, set()) & aliases.keys()
        # A reused pane must not collapse two distinct conversation sessions.
        stable_ids = ids[:1] if row.get("session") else ids
        key = (str(slug) if slug else next(iter(local)) if len(local) == 1 else
               next((identities[i] for i in stable_ids if i in identities), None))
        if not key:
            key = ids[0] if ids else f"{rec.kind}:{rec.line}"
        case = cases.setdefault(key, Case(key, title or key))
        case.records.append(rec)
        register(title, key)
        register(str(slug or ""), key)
        for identity in ids:
            identities[identity] = key
        if rec.kind == "closed":
            closures[(str(row.get("panel")), str(row.get("at")))] = key

    # References can name cases that have not reported yet.
    for rec in records:
        for ref in rec.refs:
            name = title_alias(ref)
            if name not in names:
                cases.setdefault(name, Case(name, name))
                register(name, name)
    for rec in records:
        if rec.kind in ("ledger", "closed"):
            continue
        keys: set[str] = set()
        if rec.kind == "audit":
            closure = (str(rec.data.get("panel")), str(rec.data.get("at")))
            if closure in closures:
                keys.add(closures[closure])
        for ref in rec.refs:
            options = names.get(title_alias(ref), set())
            if len(options) == 1:
                keys.update(options)
        if rec.kind == "timeline":
            # Backticks delimit names, so a short slug cannot match a longer one.
            for name in re.findall(r"`([^`]+)`", rec.text):
                options = names.get(title_alias(name), set())
                if len(options) == 1:
                    keys.update(options)
        if not keys:
            location = hashlib.sha256(rec.source.encode()).hexdigest()[:12]
            key = f"unlinked:{rec.kind}:{rec.day}:{rec.line}:{location}"
            cases[key] = Case(key, (rec.text.splitlines() or [key])[0][:100])
            keys.add(key)
        for key in keys:
            cases[key].records.append(rec)

    result = [case for case in cases.values() if case.records]
    for case in result:
        case.records.sort(key=lambda r: (r.day, r.source, r.line))
        # Signals nominate cards; they are not verified judgments or metrics.
        text = "\n".join(r.text for r in case.records if r.kind in ("timeline", "decision"))
        if re.search(r"어긋남|바로잡|reversed_by:", text):
            case.signals.append("사용자 교정·뒤집힘 후보")
        if re.search(r"권고와 (?:다르|다름)|권했으나|권고.*갈린|lead_difference:yes", text):
            case.signals.append("영역 담당과 갈린 선택 후보")
        if any(r.kind == "timeline" and "노트" in r.text and "배치" in r.text for r in case.records):
            case.signals.append("자동 연쇄 후보 — 사람 개입 여부 확인 필요")
        if not case.signals:
            case.signals.append("평범한 사례 후보 — 결과 확인 필요")
    return sorted(result, key=lambda c: (c.id.startswith("unlinked:"),
                  c.signals == ["평범한 사례 후보 — 결과 확인 필요"], c.id))


def excerpt(record: Record, limit: int = 260) -> str:
    """Keep excerpts short; the full evidence remains in the deepest section."""
    text = " ".join(record.text.split())
    return text[:limit] + ("…" if len(text) > limit else "")


def card(case: Case) -> str:
    """Render seven fixed fields and three evidence depths as Obsidian callouts."""
    records = case.records
    timeline = [r for r in records if r.kind == "timeline"]
    decisions = [r for r in records if r.kind == "decision"]
    reports = [r for r in records if r.kind == "ledger"]
    results = [r for r in records if r.kind in ("closed", "audit")]
    people = [r for r in decisions if "by:user" in r.text]
    roles = []
    if timeline:
        roles.append("데스크")
    if any("by:lead" in r.text for r in decisions):
        roles.append("영역 담당")
    roles += list(dict.fromkeys(str(r.data["agent"]) for r in records if r.data.get("agent")))
    if any(r.kind == "scout" for r in records):
        roles.append("점검 에이전트(원문 참조)")
    first = min(timeline, key=lambda r: (r.day, -r.line)) if timeline else records[0]
    changed = next((line for r in reports for line in r.text.splitlines()
                    if re.match(r"\s*[-*]*\s*artifacts:", line, re.I)), "미확인")
    outcome = "; ".join(f"검사 캐시: {r.data.get('verdict', '?')}" if r.kind == "audit"
                        else "데스크 검토 기록: " + excerpt(r, 160) for r in results) or "미확인"
    lines = [f"## {case.title}", f"<!-- case-id: {case.id} -->", "",
             "- 판정: 미판정", "- 바꿀 것: 없음", "- 영역 담당과 갈린 선택: 미확인", "",
             "> [!summary] 간단히", f"> **장면**: {excerpt(first)}",
             "> **방아쇠**: " + (excerpt(first) if timeline else "미확인 — 타임라인 연결 없음"),
             "> **등장 에이전트**: " + (", ".join(roles) or "미확인") + " (실행 순서는 원문 확인)",
             "> **흐름**: 방아쇠 → 판단 → 실행 → 결과 (아래 원문으로 단계별 확인)",
             "> **판단**: " + (excerpt(decisions[0]) if decisions else "미확인 — 결정 기록 연결 없음"),
             "> **바꾼 것**: " + changed + " (세션의 말; 이 수집기는 산출물을 재검증하지 않음)",
             "> **결과**: " + outcome,
             "> **내 손이 들어간 곳**: " + (" / ".join(excerpt(r, 180) for r in people) or "미확인"),
             "> **짐작과 다른 점**: 사용자 기록란", "",
             "> [!note]- 자세히", "> **선정 단서**: " + "; ".join(case.signals),
             "> | 이럴 때 | 이렇게 판단함 |", "> |---|---|"]
    lines += ["> | 결정 기록 | " + excerpt(r).replace("|", "\\|") + " |" for r in decisions]
    if not decisions:
        lines.append("> | 미확인 | 연결된 결정 기록 없음 |")
    reversals = [r for r in records if re.search(r"어긋남|바로잡|reversed_by:", r.text)]
    lines.append("> **결과가 뒤집힌 지점**: " + (" / ".join(excerpt(r) for r in reversals) or "기록에서 확인 못 함"))
    lines += ["", "> [!quote]- 아주 자세히", "> **원 기록** (기록의 주장과 직접 확인을 구분해 읽기)"]
    for rec in records:
        seq = f" · seq:{rec.data['seq']}" if "seq" in rec.data else ""
        lines.append(f"> - {rec.kind}: {rec.source}:{rec.line}{seq}")
        lines += [">   " + line for line in rec.text.splitlines()]
    lines += ["> **다루지 않은 것**: 원 기록의 사실 재검증, 누락된 기록, 번호·시간만으로 연결한 추측.", ""]
    return "\n".join(lines)


def markdown(cases: list[Case], start: date, end: date,
             warnings: list[str], settings: dict[str, str]) -> str:
    """Print a weekly template; saving and choosing cards belongs to the desk."""
    year, week, _ = start.isocalendar()
    lines = [f"# 에이전트 사례 리뷰 {year}-W{week:02d}", "",
             f"기간: {start} ~ {end} · 리뷰: {settings.get('BRIEF_CASES_REVIEW', '미정')}",
             "판정 수: 0 (좋음 0 · 바꿀 것 0 · 모르겠음 0) · 영역 담당과 갈린 선택 수: 0 (미확인 제외)", "",
             "후보 초안입니다. 데스크가 약 5건을 고르고 원 기록을 읽어 고정 칸을 정리합니다.",
             "판정은 좋음 / 바꿀 것 / 모르겠음 중 하나입니다. 바꿀 것은 다음 줄에 구체적으로 적습니다.",
             "갈린 선택은 예 / 아니오 / 미확인으로 표시합니다. 미확인을 0건으로 판단하지 않습니다.",
             "집계: `brief cases --review-note <이 노트 경로>` (읽기 전용; 바꿀 것의 brief note 명령도 출력).", ""]
    if warnings:
        lines += ["> [!warning] 읽지 못했거나 건너뛴 기록", *("> " + w for w in warnings), ""]
    lines += [card(case) for case in cases]
    if not cases:
        lines.append("이 기간의 후보가 없습니다.")
    return "\n".join(lines)


def review_note(path: Path) -> str:
    """Count explicit user marks and print safely quoted, unexecuted note commands."""
    counts = {"좋음": 0, "바꿀 것": 0, "모르겠음": 0}
    different = unknown = 0
    commands = []
    seen: set[str] = set()
    for section in re.split(r"(?m)^## ", path.read_text())[1:]:
        key = re.search(r"<!-- case-id: (.+?) -->", section)
        if not key:
            continue
        if key[1] in seen:
            raise ValueError(f"중복 사례: {key[1]}")
        seen.add(key[1])
        def value(label: str) -> str:
            match = re.search(rf"(?m)^- {label}:\s*([^\n]*)$", section)
            return match[1].strip() if match else ""
        judgment = value("판정")
        if judgment not in (*counts, "미판정"):
            raise ValueError(f"알 수 없는 판정: {judgment}")
        if judgment in counts:
            counts[judgment] += 1
        difference = value("영역 담당과 갈린 선택")
        if difference not in ("예", "아니오", "미확인"):
            raise ValueError(f"알 수 없는 갈림 표시: {difference}")
        different += difference == "예"
        unknown += difference == "미확인"
        if judgment == "바꿀 것":
            change = value("바꿀 것")
            if change and change != "없음":
                commands.append("brief note " + shlex.quote(f"{key[1]}: {change}"))
            else:
                commands.append(f"변경 내용 필요: {key[1]}")
    return (f"판정 수: {sum(counts.values())} (좋음 {counts['좋음']} · 바꿀 것 {counts['바꿀 것']} · 모르겠음 {counts['모르겠음']})"
            f" · 영역 담당과 갈린 선택 수: {different} (미확인 {unknown})\n"
            + "\n".join(commands))


def main(argv: list[str] | None = None) -> int:
    """CLI entry point; stdout is the only output destination."""
    parser = argparse.ArgumentParser(description=__doc__)
    dates = parser.add_mutually_exclusive_group()
    dates.add_argument("--day", metavar="YYYY-MM-DD")
    dates.add_argument("--week", nargs="?", const="", metavar="YYYY-Www")
    parser.add_argument("--format", choices=("markdown", "json"), default="markdown")
    parser.add_argument("--select", action="append", default=[], metavar="CASE_ID")
    parser.add_argument("--limit", type=int, default=0, help="0: 모든 후보")
    parser.add_argument("--aliases", type=Path, help="로컬에서 검증한 slug와 제목의 대응 JSON")
    parser.add_argument("--review-note", type=Path, help="기존 노트의 판정 집계; 쓰거나 보내지 않음")
    args = parser.parse_args(argv)
    try:
        if args.review_note:
            print(review_note(args.review_note))
            return 0
        if args.limit < 0:
            raise ValueError("--limit 은 0 이상이어야 합니다")
        start, end = period(args.day, args.week)
        home = Path.home()
        settings = local_values(home)
        alias_path = args.aliases
        if not alias_path and settings.get("BRIEF_CASES_ALIASES"):
            alias_path = Path(settings["BRIEF_CASES_ALIASES"]).expanduser()
        records, warnings = collect(home, settings, start, end)
        cases = group(records, load_aliases(alias_path))
        if args.select:
            missing = set(args.select) - {case.id for case in cases}
            if missing:
                raise ValueError("없는 사례: " + ", ".join(sorted(missing)))
            cases = [case for case in cases if case.id in args.select]
        if args.limit:
            cases = cases[:args.limit]
        for warning in warnings:
            print(warning, file=sys.stderr)
        if args.format == "json":
            print(json.dumps({"start": str(start), "end": str(end), "warnings": warnings,
                              "cases": [asdict(case) for case in cases]}, ensure_ascii=False,
                             indent=2, default=str))
        else:
            print(markdown(cases, start, end, warnings, settings))
        return 0
    except (OSError, ValueError) as exc:
        parser.error(str(exc))
    return 2


if __name__ == "__main__":
    raise SystemExit(main())
