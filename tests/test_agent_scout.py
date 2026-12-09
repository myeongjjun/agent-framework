"""Regression checks for committee process and call state."""

import datetime as dt
import json
import os
from collections.abc import Callable
from pathlib import Path
import runpy
import subprocess

import pytest

PaneCall = tuple[Path, Callable[[], list], Callable[[], str]]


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


@pytest.fixture
def pane_call(
    scout: dict, monkeypatch: pytest.MonkeyPatch, tmp_path: Path,
) -> PaneCall:
    """Run one isolated member with a fake sib and no real panes."""
    root = tmp_path / "panes"
    monkeypatch.setenv("CMUX_WORKSPACE_ID", "workspace:1")
    monkeypatch.setenv("AGENT_SCOUT_POLL_SCALE", "0")
    scout["PANES"]["rule"] = {"root": str(root)}
    scout["PANES"]["workspace"] = "workspace:2"

    def invoke() -> list:
        return scout["run_pane"](
            "volume", "claude", None, "inherit", "evaluate", "Review draft.",
            "reviews", {},
        )

    def board() -> str:
        meeting = {
            "pid": os.getpid(), "kind": "evaluate", "roles": ["survey-helper"],
            "started": dt.datetime.now(),
        }
        member = {
            "name": "volume", "runner": "claude", "model": "inherit",
            "status": "on", "rounds": ["evaluate"],
        }
        return "\n".join(scout["board_meeting"](
            meeting, [member], {"root": str(root)}, set(),
            dt.datetime.now().timestamp(),
        ))

    return root, invoke, board


def test_board_ignores_late_answer_after_spawn_failure(
    scout: dict, monkeypatch: pytest.MonkeyPatch, pane_call: PaneCall,
) -> None:
    """A failed delivery can leave a pane that writes an unaccepted answer."""
    root, invoke, board = pane_call
    monkeypatch.setattr(
        scout["subprocess"], "run",
        lambda *args, **kwargs: subprocess.CompletedProcess(
            args[0], 1, "", "delivery failed",
        ),
    )
    with pytest.raises(RuntimeError, match="sib spawn failed"):
        invoke()
    work = next(root.iterdir())
    (work / "answer.json").write_text(json.dumps({
        "reviews": [{"role": "survey-helper", "form": "agent"}],
    }))
    text = board()
    assert "survey-helper 형태 agent" not in text
    assert "위원 0/1 답함" in text
    assert "실패" in text
    assert "delivery failed" in text


def test_board_counts_only_accepted_answer(
    scout: dict, monkeypatch: pytest.MonkeyPatch, pane_call: PaneCall,
) -> None:
    """An answer written during spawn is counted only after parsing succeeds."""
    root, invoke, board = pane_call

    def spawn(*args, **kwargs):
        work = next(root.iterdir())
        (work / "answer.json").write_text(json.dumps({
            "reviews": [{"role": "survey-helper", "form": "agent"}],
        }))
        assert "위원 0/1 답함" in board()
        return subprocess.CompletedProcess(args[0], 0, "", "")

    monkeypatch.setattr(scout["subprocess"], "run", spawn)
    assert invoke() == [{"role": "survey-helper", "form": "agent"}]
    assert not list(root.iterdir())
    text = board()
    assert "위원 1/1 답함" in text
    assert "survey-helper 형태 agent" in text


@pytest.mark.parametrize(
    "error", [OSError("spawn unavailable"), subprocess.TimeoutExpired("sib", 180)],
)
def test_board_records_spawn_exceptions(
    scout: dict, monkeypatch: pytest.MonkeyPatch, pane_call: PaneCall,
    error: Exception,
) -> None:
    """Exceptions leave a failed call rather than an indefinitely working one."""
    _, invoke, board = pane_call

    def fail(*args, **kwargs):
        raise error

    monkeypatch.setattr(scout["subprocess"], "run", fail)
    with pytest.raises(type(error)):
        invoke()
    assert "실패" in board()
    assert "위원 0/1 답함" in board()


@pytest.mark.parametrize("state", [None, "{invalid json"])
def test_board_does_not_count_unconfirmed_work_folder_answer(
    scout: dict, pane_call: PaneCall, state: str | None,
) -> None:
    """Legacy or unreadable call state cannot confirm a live folder's answer."""
    root, _, board = pane_call
    work = root / f"2037-11-23-volume-evaluate-{os.getpid()}"
    work.mkdir(parents=True)
    (work / "task.md").write_text("Review draft.")
    (work / "answer.json").write_text(json.dumps({
        "reviews": [{"role": "survey-helper", "form": "agent"}],
    }))
    if state is not None:
        (work / "call.json").write_text(state)
    text = board()
    assert "위원 0/1 답함" in text
    assert "survey-helper 형태 agent" not in text
    assert "확인 필요" in text


def test_board_ignores_late_answer_after_call_timeout(
    scout: dict, monkeypatch: pytest.MonkeyPatch, pane_call: PaneCall,
) -> None:
    """A successful spawn does not make a post-timeout answer accepted."""
    root, invoke, board = pane_call
    monkeypatch.setenv("AGENT_SCOUT_TIMEOUT", "0")
    monkeypatch.setattr(
        scout["subprocess"], "run",
        lambda *args, **kwargs: subprocess.CompletedProcess(args[0], 0, "", ""),
    )
    with pytest.raises(RuntimeError, match="before the timeout"):
        invoke()
    (next(root.iterdir()) / "answer.json").write_text(json.dumps({
        "reviews": [{"role": "survey-helper", "form": "agent"}],
    }))
    text = board()
    assert "위원 0/1 답함" in text
    assert "실패" in text
    assert "survey-helper 형태 agent" not in text


def test_board_does_not_associate_another_meetings_call(
    scout: dict, pane_call: PaneCall, tmp_path: Path,
) -> None:
    """An accepted call with the same display number belongs to its full PID."""
    _, _, board = pane_call
    work = tmp_path / "run" / (
        f"2037-11-23-volume-evaluate-{os.getpid() + 10000}"
    )
    work.mkdir(parents=True)
    (work / "task.md").write_text("Review draft.")
    (work / "answer.json").write_text(json.dumps({
        "reviews": [{"role": "survey-helper", "form": "agent"}],
    }))
    text = board()
    assert "위원 0/1 답함" in text
    assert "아직 안 불림" in text
    assert "survey-helper 형태 agent" not in text
