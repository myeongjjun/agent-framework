"""Synthetic records exercise the join, the four top questions, the copy, and read-only output."""

from datetime import date, datetime
import json
from pathlib import Path
import subprocess

import pytest

from cases import task as task_module
from cases.task import Index, brief_parts, four, main, mask, page_html, page_markdown, review_parts, save, typed_brief

DAY = datetime(2030, 1, 2, 10, 0)
AT = DAY.timestamp()


def write(path: Path, value: str) -> Path:
    path.parent.mkdir(parents=True, exist_ok=True)
    path.write_text(value)
    return path


def jsonl(path: Path, *rows: dict) -> Path:
    return write(path, "".join(json.dumps(r, ensure_ascii=False) + "\n" for r in rows))


def said(text: str, at: str = "2030-01-02T01:00:00Z", **more: object) -> dict:
    return {"type": "user", "timestamp": at, "origin": {"kind": "human"}, "message": {"content": text}} | more


@pytest.fixture
def home(tmp_path: Path, monkeypatch: pytest.MonkeyPatch) -> Path:
    """One closed task `widget-fix` with every record, and `loose-pane` that was only parked."""
    for name in list(__import__("os").environ):
        if name.startswith("BRIEF_"):
            monkeypatch.delenv(name)
    monkeypatch.setenv("HOME", str(tmp_path))
    # A fixed date gives a fixed commit id: an id of digits only is read as a number, and would fail now and then.
    for name in ("GIT_AUTHOR_DATE", "GIT_COMMITTER_DATE"):
        monkeypatch.setenv(name, "2030-01-02T00:00:00Z")
    repo = tmp_path / "repo"
    repo.mkdir()
    git = ["git", "-C", str(repo), "-c", "user.name=t", "-c", "user.email=t@example.com"]
    subprocess.run([*git[:3], "init", "-q", "-b", "main"], check=True)
    subprocess.run([*git, "commit", "-q", "--allow-empty", "-m", "fix: widget"], check=True)
    sha = subprocess.run([*git, "rev-parse", "--short=7", "HEAD"], capture_output=True, text=True, check=True).stdout.strip()
    share, cache, config = tmp_path / ".local/share", tmp_path / ".cache/cmux", tmp_path / ".config/cmux"
    write(share / "sib/briefs/widget-fix.md", "Context: the widget breaks.\nGoal: fix it.\n\n"
          "Done when: tests pass.\nMeasure: failures (before 3). Re-measure 01-09. Revert: the commit of the fix.\n")
    ledger = {"seq": 1, "at": AT, "panel": "P1", "title": "widget-fix 브리프", "cwd": str(repo), "session": "s1", "agent": "claude",
              "state": "ready", "text": f"done-report: ready\ndid: fixed the widget in {sha}, mail deadbee1\n"
              "uncommitted: none; tests 5 passed\nremaining: none"}
    jsonl(cache / "brief-ledger.jsonl", ledger)
    jsonl(cache / "brief-closed.jsonl",
          {"at": AT + 60, "closed": True, "panel": "P1", "title": "widget-fix 브리프", "cwd": str(repo), "session": "s1",
           "agent": "claude", "verified": f"ready report; {sha} on main (desk git); no drift (session's claim)",
           "check": {"uncommitted": 0}},
          {"at": AT + 90, "closed": True, "panel": "P2", "title": "Loose pane", "cwd": str(repo), "session": "s2", "agent": "claude",
           "verified": "auto-park: 보고 ready, shelf card x", "check": {"question": "올릴까요?"}},
          {"at": AT + 95, "closed": True, "panel": "P9", "title": "orch", "cwd": "/", "session": "desk", "agent": "claude"})
    projects = tmp_path / ".claude/projects/x"
    jsonl(projects / "s1.jsonl", said("Reply language (from sib): Role: do — it does it. read ~/.local/share/sib/briefs/widget-fix.md"),
          said("desk-message: read this"), said("색은 파란색으로 해줘"),
          said("", toolUseResult={"questions": [{"question": "크기는?", "options": [{"label": "작게"}, {"label": "크게"}]}],
                                  "answers": {"크기는?": "작게"}}),
          said("harness text", isMeta=True), said("other agent", origin={"kind": "peer"}))
    jsonl(projects / "s2.jsonl", said("Role: do — this session does the task itself. Goal: tidy up. Done when: it is tidy. "
                                      "--- comp\n\n<pasted_content id=\"a\">\nletion contract (from sib) --- Scope"))
    jsonl(projects / "desk.jsonl", said("위젯 고쳐줘"))
    write(config / "orch-areas.md", "## A\n### Decision log\n"
          "- 01-02 09:00 | answer | by:user | 파란색(a7) | ref:widget-fix\n"
          "- 01-02 09:10 | rules | by:lead | 이름은 그대로 | ref:other, widget-fix\n"
          "- 01-02 09:20 | place | by:desk | 배치 | ref:widget-fix\n"
          "- 01-02 09:30 | answer | by:user | 남의 일 | ref:push 하지 말기 / repo\n")
    record = {"question": "색은?", "options": ["파랑", "빨강"], "recommendation": "파랑", "panel": "p1", "card": ""}
    jsonl(share / "cmux/decisions-archive.jsonl", {"at": AT, "what": "decision_cleared", "record": record | {"id": "a7"}})
    write(share / "cmux/decisions.json", json.dumps({"items": [record | {"id": "a8", "question": "push 할까요?", "due": "2030-01-03"}]}))
    write(share / "cmux/desk/Desk/300102.md", "# d\n## 타임라인\n"
          '- 09:00 사용자가 "위젯 고쳐줘"라고 함 [slug:widget-fix]\n- 09:05 사용자가 "날씨 어때?"라고 물음\n')
    return tmp_path


def index(home: Path) -> Index:
    return Index(home, task_module.local_values(home))


def tree(home: Path) -> dict[str, str]:
    return {str(p): p.read_text(errors="replace") for p in home.rglob("*") if p.is_file() and ".git" not in p.parts}


def test_four_questions_come_first_and_come_from_records(home: Path) -> None:
    mine, others, claims, waiting = [items for _, items in four(index(home).task("widget-fix"))]
    assert "선택지: 작게 / 크게\n→ 작게" in mine[0]
    assert "파란색(a7)" in mine[1] and "선택지: 파랑 / 빨강" in mine[1]
    assert not any("남의 일" in m for m in mine)  # the folder's name in a ref names no task
    assert "영역 담당: 이름은 그대로" in others[0] and "되돌리기:" in others[0]
    assert "revert" in others[1] and "the commit of the fix" in others[1]
    assert "배치·닫기 1건" in others[2]
    assert "session's claim" in claims[0] and "deadbee1" in claims[1]
    assert waiting == ["push 할까요?\n선택지: 파랑 / 빨강\n권고: 파랑\n기한: 2030-01-03"]


def test_page_puts_evidence_below_and_writes_none_for_a_missing_record(home: Path) -> None:
    page = page_markdown(index(home).task("widget-fix"))
    order = [page.index(x) for x in ("## 내가 정한 것", "## 나 대신 정해진 것", "## 확인되지 않은 것", "## 내가 볼 차례인 것",
                                     "# 근거", "## 의도", "## 검증", "머지 전 검사", "보고 대조", "머지 뒤 평가")]
    assert order == sorted(order)
    assert "● 의도 → ● 스펙 → ● 구현 → ● 머지 → ● 검증" in page
    assert "**PR**: 없음" in page and "main 에 있음, 원격에는 없음" in page
    assert "색은 파란색으로 해줘" in page and "harness text" not in page and "other agent" not in page


def test_a_parked_pane_is_not_a_checked_one(home: Path) -> None:
    t = index(home).task("Loose-pane")
    assert t.brief.startswith("Goal: tidy up.") and brief_parts(t.brief)["done when"] == "it is tidy."
    assert [len(items) for _, items in four(t)][3] == 1 and "올릴까요?" in four(t)[3][1][0]
    assert "대조하지 않고 보관함" in page_markdown(t)
    assert "○ 검증" in page_markdown(t)


def test_reading_writes_nothing_and_html_escapes(home: Path, capsys: pytest.CaptureFixture[str]) -> None:
    before = tree(home)
    assert main(["widget"]) == 0 and main([]) == 0 and main(["--measure", "2030-01-02", "2030-01-02"]) == 0
    assert tree(home) == before
    t = index(home).task("widget-fix")
    t.titles = ["<script>x</script>"]
    assert "<script>" not in page_html(t)
    capsys.readouterr()


def test_list_names_requests_without_a_task(home: Path, capsys: pytest.CaptureFixture[str]) -> None:
    main(["--day", "2030-01-02"])
    out = capsys.readouterr().out
    assert "widget-fix" in out and "orch" not in out
    assert "날씨 어때?" in out and "위젯 고쳐줘" not in out


def test_copy_outlives_its_sources_and_is_private(home: Path) -> None:
    index_ = index(home)
    assert save(index_, sorted(index_.rows))[0] == 2
    task_module.save_desk(index_)
    store = home / ".local/share/cmux/tasks"
    assert (store / "widget-fix/record.json").stat().st_mode & 0o77 == 0 and store.stat().st_mode & 0o77 == 0
    assert "위젯 고쳐줘" in (store / "_desk/words.jsonl").read_text()
    assert save(index(home), ["widget-fix"])[0] == 0  # nothing changed, nothing written
    for p in (home / ".claude/projects/x/s1.jsonl", home / ".local/share/sib/briefs/widget-fix.md"):
        p.unlink()
    write(home / ".cache/cmux/brief-ledger.jsonl", "")
    again = index(home)
    save(again, ["widget-fix"], force=True)
    t = index(home).task("widget-fix")
    assert [w["text"] for w in t.words][0] == "색은 파란색으로 해줘" and t.reports and "fix it." in t.brief


def test_measure_counts_each_closing(home: Path) -> None:
    found = task_module.measure(index(home), date(2030, 1, 2), date(2030, 1, 2))
    assert found["closings"] == {"closings": 3, "task_closings": 2, "brief_file": 1, "brief": 2, "report": 1, "commit": 1,
                                 "review": 2, "compared": 1, "all": 1}
    assert found["missing"]["commit"] == ["Loose-pane"]


def test_small_parsers() -> None:
    assert mask("key sk-ant-" + "x1" * 12 + "!") == "key [비밀 값 가림]!"
    assert mask("task-attribution-guard-hooks") == "task-attribution-guard-hooks"
    assert review_parts("a ok; b (session's claim)") == (["a ok"], ["b (session's claim)"])
    assert typed_brief("Role: do — does it itself. Fix it. Goal: x Done when: y --- completion contract (from sib) ---") == (
        "Fix it.\nGoal: x\nDone when: y")


def test_web_serves_only_known_tasks(home: Path) -> None:
    assert "작업 기록" in (task_module.web("/tasks", {"days": "x"}) or "")
    assert "내가 정한 것" in (task_module.web("/task/widget-fix", {}) or "")
    assert task_module.web("/task/../../etc", {}) is None


def test_a_spawn_line_names_the_task_of_a_pane(home: Path) -> None:
    jsonl(home / ".local/share/sib/spawned.jsonl", {"at": AT, "slug": "sib-x", "brief": "tidy-pane", "panel": "P2"})
    rows = Index(home, {}).rows
    assert "tidy-pane" in rows and "Loose-pane" not in rows
