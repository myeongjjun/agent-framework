"""Regression checks for agent-scout seat call state (call.json beside task.md)."""

import json
from collections.abc import Callable
from pathlib import Path
import runpy
import subprocess

import pytest


@pytest.fixture
def scout(monkeypatch: pytest.MonkeyPatch, tmp_path: Path) -> dict:
    """Load the CLI with isolated records and no real seat calls."""
    monkeypatch.setenv("AGENT_SCOUT_HR", str(tmp_path / "hr"))
    monkeypatch.setenv("AGENT_SCOUT_CONFIG", str(tmp_path / "config.md"))
    monkeypatch.setenv("AGENT_SCOUT_ROSTER", str(tmp_path / "roster.md"))
    module = runpy.run_path(
        str(Path(__file__).resolve().parents[1] / "bin/agent-scout")
    )
    return module["run_pane"].__globals__


@pytest.fixture
def invoke(
    scout: dict, monkeypatch: pytest.MonkeyPatch, tmp_path: Path,
) -> Callable[[], list]:
    """Run one isolated seat with a fake sib and no real panes."""
    monkeypatch.setenv("CMUX_WORKSPACE_ID", "workspace:1")
    monkeypatch.setenv("AGENT_SCOUT_POLL_SCALE", "0")
    scout["PANES"]["rule"] = {"root": str(tmp_path / "panes")}
    scout["PANES"]["workspace"] = "workspace:2"
    return lambda: scout["run_pane"](
        "replay", "claude", None, "inherit", "evaluate", "Play the draft.",
        "replays", {},
    )


def state(work: Path) -> dict:
    return json.loads((work / "call.json").read_text())


def test_spawn_failure_is_recorded_and_a_late_answer_does_not_change_it(
    scout: dict, monkeypatch: pytest.MonkeyPatch, invoke: Callable[[], list],
    tmp_path: Path,
) -> None:
    """A failed delivery can leave a pane that writes an unaccepted answer."""
    monkeypatch.setattr(
        scout["subprocess"], "run",
        lambda *args, **kwargs: subprocess.CompletedProcess(
            args[0], 1, "", "delivery failed",
        ),
    )
    with pytest.raises(RuntimeError, match="sib spawn failed"):
        invoke()
    work = next((tmp_path / "panes").iterdir())
    (work / "answer.json").write_text(json.dumps({"replays": [{"scene": "S1"}]}))
    s = state(work)
    assert s["state"] == "failed" and "delivery failed" in s["error"]
    assert not (tmp_path / "hr" / "run").exists()


def test_an_accepted_answer_is_archived_and_the_work_folder_removed(
    scout: dict, monkeypatch: pytest.MonkeyPatch, invoke: Callable[[], list],
    tmp_path: Path,
) -> None:
    """An answer written during spawn is kept only after parsing succeeds."""
    root = tmp_path / "panes"

    def spawn(*args, **kwargs):
        work = next(root.iterdir())
        assert state(work)["state"] == "starting"
        (work / "answer.json").write_text(json.dumps({"replays": [{"scene": "S1"}]}))
        return subprocess.CompletedProcess(args[0], 0, "", "")

    monkeypatch.setattr(scout["subprocess"], "run", spawn)
    assert invoke() == [{"scene": "S1"}]
    assert not list(root.iterdir())
    (kept,) = (tmp_path / "hr" / "run").iterdir()
    assert state(kept)["state"] == "answered"
    assert (kept / "answer.json").exists() and (kept / "task.md").exists()


@pytest.mark.parametrize(
    "error", [OSError("spawn unavailable"), subprocess.TimeoutExpired("sib", 180)],
)
def test_spawn_exceptions_leave_a_failed_call(
    scout: dict, monkeypatch: pytest.MonkeyPatch, invoke: Callable[[], list],
    tmp_path: Path, error: Exception,
) -> None:
    """Exceptions leave a failed call rather than an indefinitely running one."""

    def fail(*args, **kwargs):
        raise error

    monkeypatch.setattr(scout["subprocess"], "run", fail)
    with pytest.raises(type(error)):
        invoke()
    assert state(next((tmp_path / "panes").iterdir()))["state"] == "failed"


def test_no_answer_before_the_timeout_is_a_failed_call(
    scout: dict, monkeypatch: pytest.MonkeyPatch, invoke: Callable[[], list],
    tmp_path: Path,
) -> None:
    """A pane that never answers is a failure, and its folder stays for the desk."""
    monkeypatch.setenv("AGENT_SCOUT_TIMEOUT", "0")
    calls = []
    monkeypatch.setattr(
        scout["subprocess"], "run",
        lambda *args, **kwargs: calls.append(args[0]) or subprocess.CompletedProcess(args[0], 0, "", ""),
    )
    with pytest.raises(RuntimeError, match="left open for the desk"):
        invoke()
    assert any(c[1] == "hand" and "timeout" in c[-1] for c in calls)  # the desk gets a patrol row, not only the file
    s = state(next((tmp_path / "panes").iterdir()))
    assert s["state"] == "failed" and "timeout" in s["error"]
