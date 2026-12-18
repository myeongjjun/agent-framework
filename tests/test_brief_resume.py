"""Resume regressions: uv run --offline --with pytest pytest -q tests/test_brief_resume.py."""

import importlib.machinery
import json
from pathlib import Path
import subprocess
import types

import pytest


@pytest.fixture
def brief(tmp_path: Path, monkeypatch: pytest.MonkeyPatch) -> types.ModuleType:
    """Load brief with isolated state and deterministic cmux replies."""
    path = Path(__file__).resolve().parents[1] / "cmux/brief"
    loader = importlib.machinery.SourceFileLoader("brief_resume", str(path))
    mod = types.ModuleType(loader.name)
    mod.__file__ = str(path)
    loader.exec_module(mod)
    for name in ("PATROL", "REPORTS", "LEDGER", "CLOSED", "NOTES", "DECISIONS", "DECISION_ARCHIVE", "PLAN", "DESK_DIR"):
        monkeypatch.setattr(mod, name, str(tmp_path / name))
    monkeypatch.setenv("CMUX_PANEL_ID", "old-panel")
    monkeypatch.setenv("CODEX_THREAD_ID", "thread-a")
    monkeypatch.setattr(mod, "HOME", str(tmp_path))
    return mod


def item(agents: list[dict] | None = None) -> dict:
    """A physically live pane with a retained ended registration."""
    return {"label": "Resumed task", "cwd": "/tmp", "lifecycle": "running",
            "agents": agents if agents is not None else [
                {"kind": "codex", "state": "ended", "session_id": "thread-a",
                 "last_activity_at": "2030-01-01T00:00:00Z"}],
            "projections": [{"panel_id": "live-panel", "workspace_id": "workspace-a"}]}


def arrange(brief: types.ModuleType, monkeypatch: pytest.MonkeyPatch,
            tmp_path: Path, event: str = "task_started", live: bool = True) -> dict:
    """Supply a transcript, registry snapshot and an actual process tree."""
    current = {"items": [item()]}
    monkeypatch.setattr(brief, "cmux_current", lambda: current)
    log = tmp_path / "rollout.jsonl"
    log.write_text(json.dumps({"type": "event_msg", "timestamp": "2030-01-01T00:01:00Z",
                               "payload": {"type": event}}) + "\n")
    monkeypatch.setattr(brief, "transcript", lambda _: str(log))
    surface = {"id": "live-panel", "processes": [
        {"name": "codex", "pid": 42, "children": []}] if live else []}
    top = {"windows": [{"workspaces": [{"panes": [{"surfaces": [surface]}]}]}]}
    monkeypatch.setattr(brief, "cmux", lambda *args: subprocess.CompletedProcess(
        args, 0, json.dumps(top) if args[:2] == ("rpc", "system.top") else "{}", ""))
    return current


@pytest.mark.parametrize(("event", "expected"), [
    ("task_started", "working"), ("task_complete", "idle"), ("turn_aborted", "idle")])
def test_live_resumed_codex_overrides_ended(
    brief: types.ModuleType, monkeypatch: pytest.MonkeyPatch, tmp_path: Path,
    event: str, expected: str,
) -> None:
    arrange(brief, monkeypatch, tmp_path, event)
    assert brief.sessions()[0]["state"] == expected


def test_dead_codex_is_not_revived_by_old_transcript(
    brief: types.ModuleType, monkeypatch: pytest.MonkeyPatch, tmp_path: Path,
) -> None:
    arrange(brief, monkeypatch, tmp_path, live=False)
    assert brief.sessions()[0]["state"] == "ended"


def test_current_agent_wins_over_retained_ended_agent(
    brief: types.ModuleType, monkeypatch: pytest.MonkeyPatch,
) -> None:
    old = item()["agents"][0]
    active = {**old, "session_id": "thread-b", "state": "working"}
    monkeypatch.setattr(brief, "cmux_current", lambda: {"items": [item([old, active])]})
    assert brief.sessions()[0]["session"] == "thread-b"
    assert brief.helper_agents(brief.sessions(), ps_out="", current={"items": [item([old, active])]}) == []


def test_report_resolves_thread_even_when_old_panel_is_live(
    brief: types.ModuleType, monkeypatch: pytest.MonkeyPatch,
) -> None:
    ss = [{"panel": "old-panel", "session": "unrelated", "agent": "codex"},
          {"panel": "live-panel", "session": "thread-a", "agent": "codex"}]
    monkeypatch.setattr(brief, "sessions", lambda: ss)
    assert brief.me_session() == ("live-panel", ss[1])


def test_ledger_uses_thread_mapping_before_contacting_cmux(
    brief: types.ModuleType, monkeypatch: pytest.MonkeyPatch,
) -> None:
    Path(brief.PATROL).write_text(json.dumps({"snap": {
        "live-panel": {"session": "thread-a", "agent": "codex", "title": "Resumed task"}}}))
    monkeypatch.setattr(brief, "cmux", lambda *args: pytest.fail("ledger must save first"))
    monkeypatch.setattr(brief, "report_missing", lambda *_: [])
    brief.ledger_report("done-report: ready")
    record = json.loads(Path(brief.LEDGER).read_text())
    assert record["panel"] == "live-panel"
    assert record["session"] == "thread-a"


def test_registry_gap_does_not_close_a_live_pane(
    brief: types.ModuleType, monkeypatch: pytest.MonkeyPatch, tmp_path: Path,
) -> None:
    current = arrange(brief, monkeypatch, tmp_path)
    monkeypatch.setattr(brief, "board", lambda: None)
    monkeypatch.setattr(brief, "desk_panel", lambda: None)
    monkeypatch.setattr(brief, "messages", lambda: [])
    monkeypatch.setattr(brief, "log_event", lambda *a, **kw: None)
    monkeypatch.setattr(brief, "close_check", lambda _: {"verdict": "unreported"})
    monkeypatch.setattr(brief, "log_closed", lambda *a, **kw: {"check": kw["check"]})
    brief._patrol(False)
    for agents in ([], item()["agents"], []):
        current["items"][0]["agents"] = agents
        brief._patrol(False)
        state = json.loads(Path(brief.PATROL).read_text())
        assert not any(e["what"] == "closed" for e in state["pending"].values())
        assert brief.sessions()[0]["panel"] == "live-panel"
    current["items"] = []
    brief._patrol(False)
    state = json.loads(Path(brief.PATROL).read_text())
    assert [e["what"] for e in state["pending"].values()] == ["closed"]


@pytest.mark.parametrize("output", ["", "not json", "[]", "{}"])
def test_missing_process_evidence_preserves_ended(
    brief: types.ModuleType, monkeypatch: pytest.MonkeyPatch, tmp_path: Path, output: str,
) -> None:
    arrange(brief, monkeypatch, tmp_path)
    monkeypatch.setattr(brief, "cmux", lambda *args: subprocess.CompletedProcess(args, 0, output, ""))
    assert brief.sessions()[0]["state"] == "ended"


def test_live_codex_with_incomplete_transcript_is_unknown(
    brief: types.ModuleType, monkeypatch: pytest.MonkeyPatch, tmp_path: Path,
) -> None:
    arrange(brief, monkeypatch, tmp_path)
    (tmp_path / "rollout.jsonl").write_text('{"type":')
    assert brief.sessions()[0]["state"] == "unknown"


def test_current_approval_state_is_preserved(
    brief: types.ModuleType, monkeypatch: pytest.MonkeyPatch, tmp_path: Path,
) -> None:
    current = arrange(brief, monkeypatch, tmp_path)
    current["items"][0]["agents"][0]["state"] = "needsInput"
    assert brief.sessions()[0]["state"] == "needsInput"


def test_report_message_queue_and_ledger_agree_on_live_panel(
    brief: types.ModuleType, monkeypatch: pytest.MonkeyPatch,
) -> None:
    session = {"panel": "live-panel", "session": "thread-a", "agent": "codex",
               "title": "Resumed task", "cwd": "/tmp"}
    Path(brief.PATROL).write_text(json.dumps({"snap": {"live-panel": session}}))
    monkeypatch.setattr(brief, "sessions", lambda: [session])
    monkeypatch.setattr(brief, "desk_panel", lambda: "desk-panel")
    monkeypatch.setattr(brief, "log_event", lambda *a, **kw: None)
    monkeypatch.setattr(brief, "mark_root", lambda *a: None)
    monkeypatch.setattr(brief, "report_missing", lambda *a: [])
    sent = []

    def cmux(*args: str) -> subprocess.CompletedProcess:
        sent.append(args)
        return subprocess.CompletedProcess(args, 0, '{"id":"message-a"}', "")

    monkeypatch.setattr(brief, "cmux", cmux)
    brief.ledger_report("done-report: ready")
    brief.report("done-report: ready")
    assert "(panel live-panel)" in sent[0][-1]
    assert "old-panel" not in sent[0][-1]
    for path in (brief.LEDGER, brief.REPORTS):
        assert json.loads(Path(path).read_text())["panel"] == "live-panel"
