"""Regression checks for unavailable committee process state."""

from pathlib import Path
import runpy
import subprocess

import pytest


@pytest.fixture
def scout(monkeypatch: pytest.MonkeyPatch, tmp_path: Path) -> dict:
    """Load the CLI with isolated records and no real committee calls."""
    monkeypatch.setenv("AGENT_SCOUT_HR", str(tmp_path))
    monkeypatch.setenv("AGENT_SCOUT_CONFIG", str(tmp_path / "config.md"))
    monkeypatch.setenv("AGENT_SCOUT_ROSTER", str(tmp_path / "roster.md"))
    monkeypatch.delenv("AGENT_SCOUT_PS", raising=False)
    module = runpy.run_path(
        str(Path(__file__).resolve().parents[1] / "bin/agent-scout")
    )
    namespace = module["board_text"].__globals__
    monkeypatch.setitem(namespace, "load_config", lambda: ([], {}, {}))
    return namespace


def test_board_does_not_report_no_meeting_when_ps_fails(
    scout: dict, monkeypatch: pytest.MonkeyPatch, tmp_path: Path
) -> None:
    """A waiting member's records must not become proof of no live meeting."""
    pending = tmp_path / "run/2037-11-23-volume-evaluate-4242"
    pending.mkdir(parents=True)
    (pending / "task.md").write_text("Waiting for the member's answer.\n")
    monkeypatch.setattr(
        scout["subprocess"], "run",
        lambda *args, **kwargs: subprocess.CompletedProcess(
            args[0], 1, "", "ps: operation not permitted\n"
        ),
    )
    text = scout["board_text"]()
    assert "진행 중인 회의 없음" not in text
    assert "진행 중인 회의 확인 불가" in text
    assert "ps: operation not permitted" in text
    assert not (pending / "answer.json").exists()


@pytest.mark.parametrize(
    "error",
    [PermissionError("process access denied"),
     subprocess.TimeoutExpired("ps", 10)],
)
def test_board_marks_process_lookup_errors_unknown(
    scout: dict, monkeypatch: pytest.MonkeyPatch, error: Exception
) -> None:
    """Launch errors and timeouts are unknown, never an empty meeting list."""
    def fail(*args: object, **kwargs: object) -> None:
        raise error

    monkeypatch.setattr(scout["subprocess"], "run", fail)
    text = scout["board_text"]()
    assert "진행 중인 회의 확인 불가" in text
    assert "진행 중인 회의 없음" not in text


def test_board_reports_no_meeting_after_successful_empty_lookup(
    scout: dict, monkeypatch: pytest.MonkeyPatch
) -> None:
    """A successful empty process table remains a known idle state."""
    monkeypatch.setattr(
        scout["subprocess"], "run",
        lambda *args, **kwargs: subprocess.CompletedProcess(args[0], 0, "", ""),
    )
    text = scout["board_text"]()
    assert "진행 중인 회의 없음" in text
    assert "진행 중인 회의 확인 불가" not in text


def test_board_recovers_when_process_lookup_becomes_available(
    scout: dict, monkeypatch: pytest.MonkeyPatch, tmp_path: Path
) -> None:
    """Watch refreshes distinguish unknown, running, and ended meetings."""
    table = tmp_path / "processes"
    monkeypatch.setenv("AGENT_SCOUT_PS", str(table))
    monkeypatch.setitem(scout, "open_panes", lambda: set())
    assert "진행 중인 회의 확인 불가" in scout["board_text"]()
    table.write_text(
        "4242 Mon Nov 23 10:00:00 2037 python3 /tools/agent-scout "
        "evaluate survey-helper --days 3\n"
    )
    text = scout["board_text"]()
    assert "진행 중: 평가 회의" in text
    assert "심사 대상: survey-helper" in text
    assert "진행 중인 회의 확인 불가" not in text
    table.write_text("")
    text = scout["board_text"]()
    assert "진행 중인 회의 없음" in text
    assert "진행 중: 평가 회의" not in text
