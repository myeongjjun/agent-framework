"""Synthetic traces exercise evidence joins, omissions, dates, and read-only output."""

from datetime import date, datetime
import json
from pathlib import Path
import subprocess
import sys

import pytest

from cases.cli import (
    Record, card, collect, group, load_aliases, local_values, main, period,
    review_note,
)


DAY = date(2030, 1, 2)


def record(kind: str, text: str = "", refs: list[str] | None = None,
           line: int = 1, **data: object) -> Record:
    return Record(kind, DAY, text, kind, line, refs or [], dict(data))


def write(path: Path, value: str) -> None:
    path.parent.mkdir(parents=True, exist_ok=True)
    path.write_text(value)


@pytest.fixture
def trace(tmp_path: Path) -> Path:
    cache = tmp_path / ".cache/cmux"
    desk = tmp_path / "notes"
    write(tmp_path / ".config/cmux/local.env", f'BRIEF_DESK_DIR="{desk}"\n')
    write(desk / "Desk/300102.md", "# Desk\n## 진행 중\n- 10:00 ignored\n"
          "## 타임라인 (최신이 위)\n- 12:00 `widget-fix` 끝 [slug:widget-fix]\n"
          "- 11:00 노트 → `widget-fix` 배치 [slug:widget-fix]\n")
    write(tmp_path / ".config/cmux/orch-areas.md", "## A. Tools\n### Decision log\n"
          "- 01-02 10:30 | answer | by:lead | small option | ref:Widget fix\n"
          "- 01-02 10:35 | answer | by:user | large option | ref:Widget fix\n"
          "### Lessons\n- 01-02 ignored\n")
    write(tmp_path / ".config/cmux/orch-roster.md", "## Log\n"
          "- 01-02 | checker | use | ref:widget-fix | ok\n")
    at = datetime(2030, 1, 2, 12).timestamp()
    row = {"at": at, "session": "s1", "panel": "p1", "title": "Widget fix",
           "slug": "widget-fix", "agent": "codex", "seq": 4,
           "text": "done-report: ready\nartifacts: abcdef0"}
    write(cache / "brief-ledger.jsonl", json.dumps(row) + '\n{"incomplete":\n')
    write(cache / "brief-closed.jsonl", json.dumps({**row, "closed": True, "verified": "checked"}))
    write(cache / "brief-audit.json", json.dumps({"p1:" + str(at): {
        "at": at, "panel": "p1", "verdict": "ok"}}))
    return tmp_path


def test_five_sources_join_and_incomplete_append_warns(trace: Path) -> None:
    records, warnings = collect(trace, local_values(trace), DAY, DAY)
    cases = group(records, {})
    assert len(cases) == 1
    assert cases[0].id == "widget-fix"
    assert {r.kind for r in cases[0].records} == {
        "timeline", "decision", "ledger", "closed", "audit", "scout"}
    assert len(warnings) == 1 and "brief-ledger.jsonl:2" in warnings[0]
    assert not any("ignored" in r.text for r in records)
    assert "갈린 선택" not in " ".join(cases[0].signals)


def test_adjacent_different_choices_do_not_prove_disagreement() -> None:
    cases = group([record("decision", "by:lead choose A", ["widget"]),
                   record("decision", "by:user choose B", ["widget"], 2)], {})
    assert len(cases) == 1
    assert "갈린 선택" not in " ".join(cases[0].signals)


def test_local_aliases_join_titles_without_fuzzy_matching() -> None:
    rows = [record("ledger", title="Widget fix | repo", session="a"),
            record("scout", "ok", ["widget-fix"]),
            record("timeline", "- 10:00 `widget-fix-extra` 배치", line=3)]
    cases = group(rows, {"widget-fix": ["Widget fix"]})
    assert len(cases) == 2
    assert len(next(c for c in cases if c.id == "widget-fix").records) == 2


def test_ambiguous_title_and_todo_number_stay_unlinked() -> None:
    cases = group([record("ledger", title="Widget", session="a"),
                   record("ledger", title="Widget", session="b", line=2),
                   record("decision", "decision", ["Widget"], 3),
                   record("timeline", "- 12:00 3번 닫음", line=4)], {})
    assert len(cases) == 4
    assert sum(c.id.startswith("unlinked:") for c in cases) == 2


def test_reused_panel_audit_matches_exact_closure() -> None:
    cases = group([record("ledger", session="a", panel="p", title="Widget"),
                   record("ledger", session="b", panel="p", title="Widget", line=2),
                   record("closed", session="a", panel="p", at=10, title="Widget"),
                   record("closed", session="b", panel="p", at=20, title="Widget", line=2),
                   record("audit", panel="p", at=10, verdict="ok")], {})
    assert len(cases) == 2
    assert any(r.kind == "audit" for r in next(c for c in cases if c.id == "session:a").records)
    assert not any(r.kind == "audit" for r in next(c for c in cases if c.id == "session:b").records)


def test_missing_sources_are_visible(tmp_path: Path) -> None:
    records, warnings = collect(tmp_path, {}, DAY, DAY)
    assert not records
    assert len(warnings) == 6


def test_bad_audit_row_does_not_hide_valid_rows(trace: Path) -> None:
    path = trace / ".cache/cmux/brief-audit.json"
    data = json.loads(path.read_text())
    data["broken"] = []
    path.write_text(json.dumps(data))
    records, warnings = collect(trace, local_values(trace), DAY, DAY)
    assert any(r.kind == "audit" for r in records)
    assert any("broken" in w for w in warnings)


def test_unmatched_audit_records_are_not_lost() -> None:
    rows = [record("audit", panel="a", at=10), record("audit", panel="b", at=20)]
    rows[0].source = "cache#a:10"
    rows[1].source = "cache#b:20"
    assert len(group(rows, {})) == 2


def test_known_slug_without_new_tag_is_collected(trace: Path) -> None:
    write(trace / ".local/share/sib/state/older-fix.env", "slug=older-fix\n")
    path = trace / "notes/Desk/300102.md"
    path.write_text(path.read_text() + "- 10:00 `older-fix` 배치\n")
    rows, _ = collect(trace, local_values(trace), DAY, DAY)
    assert any(c.id == "older-fix" for c in group(rows, {}))


@pytest.mark.parametrize("week", ["2020-W53", "2025-W01"])
def test_iso_year_boundary(week: str) -> None:
    start, end = period(None, week)
    assert (end - start).days == 6
    assert start.isocalendar().year == int(week[:4])
    assert start.isocalendar().week == int(week[-2:])


@pytest.mark.parametrize("week", ["2021-W53", "2030-W00", "2030-01", "2030-W99"])
def test_invalid_weeks(week: str) -> None:
    with pytest.raises(ValueError):
        period(None, week)


def test_yearless_dates_across_new_year(tmp_path: Path) -> None:
    write(tmp_path / ".config/cmux/orch-areas.md", "### Decision log\n"
          "- 12-30 | answer | by:user | before | ref:a\n"
          "- 01-02 | answer | by:user | after | ref:a\n"
          "- 12-20 | answer | by:user | excluded | ref:a\n")
    start, end = period(None, "2025-W01")
    rows, _ = collect(tmp_path, {}, start, end)
    assert [r.day for r in rows] == [date(2024, 12, 30), date(2025, 1, 2)]


def test_three_depths_seven_fields_and_provenance(trace: Path) -> None:
    rows, _ = collect(trace, local_values(trace), DAY, DAY)
    output = card(group(rows, {})[0])
    for field in ("장면", "방아쇠", "등장 에이전트", "판단", "바꾼 것", "결과", "내 손이 들어간 곳"):
        assert f"**{field}**" in output
    for depth in ("[!summary] 간단히", "[!note]- 자세히", "[!quote]- 아주 자세히"):
        assert depth in output
    assert "seq:4" in output and "세션의 말" in output
    assert "미판정" in output and "미확인" in output


def test_judgments_counts_and_change_command(tmp_path: Path) -> None:
    path = tmp_path / "review.md"
    path.write_text("# Review\n## One\n<!-- case-id: widget -->\n- 판정: 바꿀 것\n"
                    "- 바꿀 것: show user's input $(do-not-run)\n- 영역 담당과 갈린 선택: 예\n"
                    "## Two\n<!-- case-id: other -->\n- 판정: 모르겠음\n"
                    "- 영역 담당과 갈린 선택: 미확인\n")
    output = review_note(path)
    assert "판정 수: 2" in output
    assert "갈린 선택 수: 1 (미확인 1)" in output
    assert "brief note " in output and "$(do-not-run)" in output
    import shlex
    assert shlex.split(output.splitlines()[1]) == ["brief", "note", "widget: show user's input $(do-not-run)"]


@pytest.mark.parametrize("judgment", ["typo", ""])
def test_bad_judgment_is_not_silently_counted(tmp_path: Path, judgment: str) -> None:
    path = tmp_path / "review.md"
    path.write_text(f"## One\n<!-- case-id: widget -->\n- 판정: {judgment}\n")
    with pytest.raises(ValueError):
        review_note(path)


def test_duplicate_cards_cannot_double_count(tmp_path: Path) -> None:
    path = tmp_path / "review.md"
    path.write_text(("## One\n<!-- case-id: widget -->\n- 판정: 좋음\n"
                     "- 영역 담당과 갈린 선택: 아니오\n") * 2)
    with pytest.raises(ValueError, match="중복"):
        review_note(path)


def test_invalid_alias_configuration(tmp_path: Path) -> None:
    path = tmp_path / "aliases.json"
    path.write_text('{"widget": "wrong"}')
    with pytest.raises(ValueError):
        load_aliases(path)


def test_cli_is_read_only_including_cursors_and_cache(trace: Path, monkeypatch: pytest.MonkeyPatch,
                                                   capsys: pytest.CaptureFixture[str]) -> None:
    monkeypatch.setenv("HOME", str(trace))
    monkeypatch.delenv("BRIEF_DESK_DIR", raising=False)
    write(trace / ".cache/cmux/brief-ledger-cursors/reader.json", '{"seq": 1}')
    before = {str(p): (p.read_bytes(), p.stat().st_mtime_ns) for p in trace.rglob("*") if p.is_file()}
    assert main(["--day", "2030-01-02", "--format", "json"]) == 0
    output = json.loads(capsys.readouterr().out)
    assert len(output["cases"]) == 1
    after = {str(p): (p.read_bytes(), p.stat().st_mtime_ns) for p in trace.rglob("*") if p.is_file()}
    assert before == after


def test_brief_dispatch_help_is_available_without_cmux() -> None:
    brief = Path(__file__).resolve().parents[2] / "brief"
    result = subprocess.run([sys.executable, str(brief), "cases", "--help"], capture_output=True, text=True)
    assert result.returncode == 0
    assert "--review-note" in result.stdout


def test_bad_selection_errors(trace: Path, monkeypatch: pytest.MonkeyPatch) -> None:
    monkeypatch.setenv("HOME", str(trace))
    with pytest.raises(SystemExit) as error:
        main(["--day", "2030-01-02", "--select", "not-present"])
    assert error.value.code == 2
