"""Unit checks for local title discovery and conservative matching."""

from pathlib import Path
import json
import runpy
import subprocess

import pytest


CHECK = runpy.run_path(str(Path(__file__).resolve().parents[1] / "bin/l1-leak-check"))


@pytest.mark.parametrize(
    ("title", "line", "expected"),
    [
        ("📈 가상 현황", 'title.startsWith("📈 가상 현황")', True),
        ("📈 가상 현황", 'workspace "📈 <title>"', False),
        ("📈 가상 현황", 'fixture "📈 다른 현황"', False),
        ("sample-board", "sample-board-extra", False),
        ("sample-board", "show SAMPLE-BOARD", True),
        ("review", "review every change", False),
        ("review", 'title: "review"', True),
        ("review", "title=review", True),
        ("review", "title=reviewer", False),
        ("가상 작업", "가상 작업자", False),
        ("[a+b]", 'select "[a+b]"', True),
    ],
)
def test_title_matching(title: str, line: str, expected: bool) -> None:
    """Names match literally without turning their words into a denylist."""
    assert bool(CHECK["title_re"](title).search(line)) is expected


def test_all_windows_and_panes(monkeypatch: pytest.MonkeyPatch) -> None:
    """An unfocused window contributes names, but descriptions never do."""
    calls = []

    def run(args: list[str], **kwargs: object) -> subprocess.CompletedProcess:
        calls.append(args)
        assert 0 < kwargs["timeout"] <= 2
        if args[1] == "list-windows":
            output = "* 0: first selected_workspace=one\n1: second\n"
        else:
            params = json.loads(args[3])
            if args[2] == "workspace.list":
                window = params["window_id"]
                output = json.dumps({"workspaces": [{
                    "id": window, "title": f"{window} workspace",
                    "description": "not a title",
                }]})
            else:
                output = json.dumps({"surfaces": [{
                    "title": f'{params["workspace_id"]} pane',
                }]})
        return subprocess.CompletedProcess(args, 0, output, "")

    monkeypatch.setattr(subprocess, "run", run)
    assert CHECK["cmux_titles"]() == [
        ("first workspace", "workspace"), ("first pane", "pane"),
        ("second workspace", "workspace"), ("second pane", "pane"),
    ]
    assert len(calls) == 5


@pytest.mark.parametrize("output", ["not json", "[]", '{"workspaces":[null]}'])
def test_invalid_desktop_data(
    monkeypatch: pytest.MonkeyPatch, capsys: pytest.CaptureFixture, output: str
) -> None:
    """Malformed responses warn without printing arbitrary desktop payloads."""
    def run(args: list[str], **kwargs: object) -> subprocess.CompletedProcess:
        value = "0: window" if args[1] == "list-windows" else output
        return subprocess.CompletedProcess(args, 0, value, "")

    monkeypatch.setattr(subprocess, "run", run)
    assert CHECK["cmux_titles"]() == []
    assert "cmux titles unavailable" in capsys.readouterr().err


def test_desktop_timeout(
    monkeypatch: pytest.MonkeyPatch, capsys: pytest.CaptureFixture
) -> None:
    """An unavailable desktop cannot stall a push check indefinitely."""
    def run(args: list[str], **kwargs: object) -> subprocess.CompletedProcess:
        raise subprocess.TimeoutExpired(args, kwargs["timeout"])

    monkeypatch.setattr(subprocess, "run", run)
    assert CHECK["cmux_titles"]() == []
    assert "TimeoutExpired" in capsys.readouterr().err
