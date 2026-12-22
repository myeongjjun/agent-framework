"""Decision reconciliation: uv run --offline --with pytest pytest -q tests/test_brief_decisions.py."""

import importlib.machinery
import json
from pathlib import Path
import types

import pytest


@pytest.fixture
def brief(tmp_path: Path, monkeypatch: pytest.MonkeyPatch) -> types.ModuleType:
    """Import the CLI with isolated records and no live cmux access."""
    path = Path(__file__).resolve().parents[1] / "cmux/brief"
    loader = importlib.machinery.SourceFileLoader("brief_decisions", str(path))
    mod = types.ModuleType(loader.name)
    mod.__file__ = str(path)
    loader.exec_module(mod)
    monkeypatch.setattr(mod, "DECISIONS", str(tmp_path / "decisions.json"))
    monkeypatch.setattr(mod, "DECISION_ARCHIVE", str(tmp_path / "decisions-archive.jsonl"))
    monkeypatch.setattr(mod, "DECISION_STALE_DAYS", 100000)  # older tests use 2000-01-01 as "due"; its own test sets 3
    monkeypatch.setattr(mod, "PLAN", str(tmp_path / "plan.json"))
    monkeypatch.setattr(mod, "RAISED", str(tmp_path / "raised.json"))
    monkeypatch.setattr(mod, "DESK_DIR", str(tmp_path))
    for name in ("PATROL", "REPORTS", "LEDGER", "CLOSED", "NOTES", "ASKED", "BOARD_LOG", "AUDIT"):
        monkeypatch.setattr(mod, name, str(tmp_path / name))
    monkeypatch.setattr(mod, "RECONCILE_MIN", 600)
    monkeypatch.setattr(mod, "cmux_current", lambda: {"items": []})
    monkeypatch.setenv("CMUX_PANEL_ID", "pane-a")
    return mod


def test_quiet_finished_pane_resurfaces_periodically(
    brief: types.ModuleType, monkeypatch: pytest.MonkeyPatch,
) -> None:
    """Reconciliation does not need a new turn and removes resolved findings."""
    session = {"panel": "pane-a", "title": "Finished"}
    monkeypatch.setattr(brief, "held_open", lambda _, **kw: [(session, [(0, 7200)])])
    st = {"pending": {}, "reconciled": 900}
    data = {"items": []}
    brief.reconcile_decisions(st, data, [], 1000, False)
    assert st["pending"] == {}
    brief.reconcile_decisions(st, data, [], 1600, False)
    assert list(st["pending"].values())[0]["what"] == "held_open"
    st["pending"] = {}
    brief.reconcile_decisions(st, data, [], 2200, False)
    assert st["pending"] == {}
    brief.reconcile_decisions(st, data, [], 2201, True)
    assert st["pending"] == {}
    brief.reconcile_decisions(st, data, [], 90000, True)
    assert list(st["pending"].values())[0]["panel"] == "pane-a"
    monkeypatch.setattr(brief, "held_open", lambda _, **kw: [])
    brief.reconcile_decisions(st, data, [], 2201, True)
    assert st["pending"] == {}


def test_recorded_question_is_not_answered_by_input(
    brief: types.ModuleType, tmp_path: Path, monkeypatch: pytest.MonkeyPatch,
) -> None:
    doc = tmp_path / "Desk" / "270101.md"
    doc.parent.mkdir()
    doc.write_text("## 결정 필요\n- Choice — Task(1번) <!-- brief-decision:abc panel:pane-a -->\n")
    Path(brief.PLAN).write_text(json.dumps({"items": [{"panel": "pane-a"}]}))
    monkeypatch.setattr(brief, "turns", lambda _: {"input": 2**40})
    assert brief.answered([{"panel": "pane-a"}]) == [{"i": 0, "n": 1}]


@pytest.mark.parametrize("raw", [None, [], {"question": "Q?", "options": "A", "recommendation": "A"},
    {"question": "Q?", "options": ["A"], "recommendation": "A", "due": "2027-02-30"},
    {"question": "Q?\nAnother", "options": ["A"], "recommendation": "A"}])
def test_bad_record_input(brief: types.ModuleType, raw: object) -> None:
    with pytest.raises((TypeError, ValueError)):
        brief.decision_input(raw, "pane-a")


def test_full_scan_finds_stale_record_metadata_without_todo(
    brief: types.ModuleType, tmp_path: Path, monkeypatch: pytest.MonkeyPatch,
) -> None:
    doc = tmp_path / "Desk" / "270101.md"
    doc.parent.mkdir()
    doc.write_text("## 결정 필요\n- Old <!-- brief-decision:abc panel:pane-a -->\n")
    monkeypatch.setattr(brief, "held_open", lambda _, **kw: [])
    data = {"items": [{"projections": [{"panel_id": "PANE-A"}]}]}
    st = {"pending": {}}
    brief.reconcile_decisions(st, data, [], 1000, True)
    issue = list(st["pending"].values())[0]
    assert issue["what"] == "decision_stale"
    assert issue["reason"] == "stale_row"
    assert issue["panel"] == "pane-a"


def test_legacy_import_keeps_questions_and_does_not_resurrect_resolution(
    brief: types.ModuleType, tmp_path: Path, monkeypatch: pytest.MonkeyPatch,
) -> None:
    """Old prose survives activation, renumbering and resolution before document refresh."""
    doc = tmp_path / "Desk" / "270101.md"
    doc.parent.mkdir()
    doc.write_text("## 결정 필요\n- Legacy — Task(1번, detail) · 선택: A / B\n"
                   "- Ownerless — no session\n- Due — no session · 기한: 2000-01-01\n")
    Path(brief.PLAN).write_text(json.dumps({"items": [{"panel": "pane-a"}]}))
    brief.ask_cmd(["New?", "--option", "yes", "--recommendation", "yes"])
    assert brief.import_decision_doc() == 3
    data = {"items": [{"label": "Task", "projections": [{"panel_id": "pane-a"}]}]}
    view = brief.decision_view(data)
    # A no-session row that is due comes first.
    assert [r["question"] for r in view["decisions"]] == ["Due", "New?", "Legacy"]
    assert view["backlog"] == 1
    legacy = view["decisions"][2]
    Path(brief.PLAN).write_text(json.dumps({"items": [{"panel": "pane-other"}, {"panel": "pane-a"}]}))
    view = brief.decision_view(data)
    assert view["decisions"][2]["id"] == legacy["id"]
    assert "(2번, detail)" in view["decisions"][2]["text"]
    assert not any(r["reason"] == "closed_row" for r in view["issues"])
    brief.ask_cmd(["--clear", legacy["id"]])
    view = brief.decision_view(data)
    assert "Legacy" not in [r["question"] for r in view["decisions"]]
    assert any(r["reason"] == "stale_row" for r in view["issues"])
    doc.write_text(doc.read_text().replace("Legacy", "Legacy revised"))
    assert brief.import_decision_doc() == 0
    assert "Legacy revised" not in [r["question"] for r in brief.decision_view(data)["decisions"]]


def test_store_rolls_back_failed_batch(brief: types.ModuleType) -> None:
    brief.ask_cmd(["Keep?", "--option", "yes", "--recommendation", "yes"])
    before = Path(brief.DECISIONS).read_bytes()
    with pytest.raises(SystemExit):
        brief.ask_cmd(["--json", '[{"question":"Good?","options":["yes"],"recommendation":"yes"},null]'])
    assert Path(brief.DECISIONS).read_bytes() == before


def test_date_boundary_and_malformed_marker(brief: types.ModuleType) -> None:
    assert brief.decision_expiry("9999-12-31") == ""
    assert brief.decision_binding("Q <!-- brief-decision:invalid panel:gone -->", []) == ("", "", False)


def add(brief: types.ModuleType, question: str, *args: str) -> dict:
    """Create a record with the normal CLI validation path."""
    brief.ask_cmd([question, "--option", "A", "--recommendation", "A", *args])
    return brief.load_decisions()["items"][-1]


def document(brief: types.ModuleType, text: str) -> Path:
    """Write an isolated legacy desk document."""
    path = Path(brief.DESK_DIR) / "Desk" / "270101.md"
    path.parent.mkdir(exist_ok=True)
    path.write_text("## 결정 필요\n" + text)
    return path


def test_unrelated_input_dims_multiple_records_without_resolving(
    brief: types.ModuleType, monkeypatch: pytest.MonkeyPatch,
) -> None:
    first, second = add(brief, "First?"), add(brief, "Second?")
    data = {"items": [{"projections": [{"panel_id": "pane-a"}]}]}
    monkeypatch.setattr(brief, "sessions", lambda _: [{"panel": "pane-a"}])
    monkeypatch.setattr(brief, "turns", lambda _: {"input": second["raised"] + 10})
    before = Path(brief.DECISIONS).read_bytes()
    rows = brief.decision_view(data)["decisions"]
    assert len(rows) == 2 and all(r["answered_at"] for r in rows)
    assert Path(brief.DECISIONS).read_bytes() == before
    brief.ask_cmd(["--clear", first["id"]])
    assert [r["id"] for r in brief.decision_view(data)["decisions"]] == [second["id"]]


@pytest.mark.parametrize("damaged", ["broken", "{}", '{"version":1,"items":[{}],"events":[]}'])
def test_damaged_store_is_never_replaced(brief: types.ModuleType, damaged: str) -> None:
    Path(brief.DECISIONS).write_text(damaged)
    for operation in (brief.decision_view, lambda: add(brief, "Q?"),
                      lambda: brief.reconcile_decisions({"pending": {}}, {"items": []}, [], 1000, True)):
        with pytest.raises(SystemExit, match="결정 기록"):
            operation()
        assert Path(brief.DECISIONS).read_text() == damaged


@pytest.mark.parametrize("date", ["20270101", "2027-1-01", "2027-W01-1", "2027-02-30"])
def test_noncanonical_dates_fail_before_mutation(brief: types.ModuleType, date: str) -> None:
    with pytest.raises(SystemExit):
        add(brief, "Q?", "--due", date)
    assert not Path(brief.DECISIONS).exists()


@pytest.mark.parametrize("label", ["Task(1번)", "Task(1번, detail)", "Task(1번 extra)"])
def test_three_legacy_binding_forms(brief: types.ModuleType, label: str) -> None:
    assert brief.decision_binding(label, [{"panel": "PANE-A"}]) == ("", "pane-a", True)


@pytest.mark.parametrize("text", ["Task(99번, detail)", "Task(1번), Missing(99번)",
                                "Task(99번) [ask a99]", "Task <!-- brief-decision:a99 panel:pane-a -->"])
def test_unresolved_p4_document_forms_fail_check(
    brief: types.ModuleType, text: str, monkeypatch: pytest.MonkeyPatch,
) -> None:
    document(brief, "- " + text + "\n")
    Path(brief.PLAN).write_text(json.dumps({"items": [{"panel": "pane-a"}]}))
    monkeypatch.setattr(brief, "cmux_current", lambda: {"items": [{"projections": [{"panel_id": "pane-a"}]}]})
    with pytest.raises(SystemExit) as result:
        brief.decisions_cmd(["--check"])
    assert result.value.code == 1


def test_short_ids_never_reuse_after_clear_and_delivery(brief: types.ModuleType) -> None:
    assert add(brief, "One?")["id"] == "a1"
    brief.ask_cmd(["--clear", "a1"])
    with brief.decision_store() as state:
        state["events"] = []
    assert add(brief, "Two?")["id"] == "a2"


def test_stale_copied_record_does_not_make_input_urgent(brief: types.ModuleType) -> None:
    add(brief, "One?")
    document(brief, "- One? <!-- brief-decision:a1 panel:pane-a -->\n")
    brief.ask_cmd(["--clear", "a1"])
    assert brief.decision_panels() == set()


def test_due_activation_survives_default_expiry(brief: types.ModuleType) -> None:
    brief.ask_cmd(["Later?", "--option", "A", "--recommendation", "A"], backlog=True)
    record = brief.load_decisions()["items"][-1]
    with brief.decision_store() as state:
        state["items"][0].update(expires="2000-01-01", due="2000-01-02")
    with brief.decision_store() as state:
        brief.expire_decisions(state)
    row = brief.decision_view()["decisions"][0]
    assert row["id"] == record["id"] and row["expires"] == ""
    dated = add(brief, "Dated?", "--no-session", "--due", "2999-01-01")
    assert dated["expires"] == ""


def test_pure_reads_and_legacy_backlog_classification(
    brief: types.ModuleType, monkeypatch: pytest.MonkeyPatch,
) -> None:
    path = document(brief, "- Undated — no session\n- Dated — no session · 기한: 2000-01-01\n")
    view = brief.decision_view()
    assert view["backlog"] == 1 and len(view["decisions"]) == 1
    assert len(brief.desk_asks(path)) == len(view["decisions"])
    brief.decisions_cmd(["--json"])
    brief.backlog_cmd(["list"])
    brief.board()
    assert not Path(brief.DECISIONS).exists()
    assert not Path(brief.DECISIONS + ".lock").exists()
    add(brief, "Expires?", "--no-session")
    with brief.decision_store() as state:
        state["items"][0]["expires"] = "2000-01-01"
    before = Path(brief.DECISIONS).read_bytes()
    brief.decisions_cmd(["--json"])
    brief.backlog_cmd(["list"])
    brief.desk_asks(path)
    board = brief.board()
    assert Path(brief.DECISIONS).read_bytes() == before
    count = len(brief.decision_view()["decisions"])
    assert next(r for r in board if r["k"] == "결정 대기")["text"].startswith(f"{count}건")
    monkeypatch.setattr(brief, "cmux_current", lambda: (_ for _ in ()).throw(brief.CmuxUnavailable("offline")))
    assert any(r["k"] == "cmux" and r["warn"] for r in brief.board())
    assert Path(brief.DECISIONS).read_bytes() == before


def test_stale_full_keys_change_resolve_return_and_daily_dedup(
    brief: types.ModuleType, monkeypatch: pytest.MonkeyPatch,
) -> None:
    prefix = "Same prefix " * 20
    path = document(brief, f"- {prefix}A (9번)\n- {prefix}B (9번)\n")
    monkeypatch.setattr(brief, "held_open", lambda _, **kw: [])
    st = {"pending": {}}
    scan = lambda now: brief.reconcile_decisions(st, {"items": []}, [], now, True)
    scan(1000)
    assert len(st["pending"]) == 2
    st["pending"] = {}
    scan(1001)
    assert not st["pending"]
    original = path.read_text()
    path.write_text("## 결정 필요\n없음\n")
    scan(1002)
    path.write_text(original)
    scan(1003)
    assert len(st["pending"]) == 2
    st["pending"] = {}
    scan(90000)
    assert len(st["pending"]) == 2


def patrol_fixture(brief: types.ModuleType, monkeypatch: pytest.MonkeyPatch) -> None:
    """Isolate unrelated transcript and live-UI reads from patrol delivery tests."""
    monkeypatch.setattr(brief, "board", lambda: None)
    monkeypatch.setattr(brief, "desk_panel", lambda: None)
    monkeypatch.setattr(brief, "messages", lambda: [])
    monkeypatch.setattr(brief, "recaps", lambda _: {})
    monkeypatch.setattr(brief, "facts", lambda *args: {})


def test_expiry_survives_delete_delivery_interruption(
    brief: types.ModuleType, monkeypatch: pytest.MonkeyPatch, capsys: pytest.CaptureFixture,
) -> None:
    add(brief, "Expires?", "--no-session")
    with brief.decision_store() as state:
        state["items"][0]["expires"] = "2000-01-01"
        state["events"] = []
    patrol_fixture(brief, monkeypatch)
    monkeypatch.setattr(brief, "held_open", lambda _, **kw: [])
    # Reconciliation commits deletion before delivery. Simulate a killed patrol here.
    brief.reconcile_decisions({"pending": {}}, {"items": []}, [], 1000, True)
    assert brief.load_decisions()["items"] == []
    assert brief.load_decisions()["events"][0]["line"].startswith("보관 만료: a1")
    capsys.readouterr()
    brief._patrol(True)
    out = capsys.readouterr().out
    assert '"ev":"backlog_expired"' in out and '"line":"보관 만료:' in out
    brief._patrol(True)
    assert "backlog_expired" not in capsys.readouterr().out


def test_audit_failure_still_delivers_pending_report(
    brief: types.ModuleType, monkeypatch: pytest.MonkeyPatch, capsys: pytest.CaptureFixture,
) -> None:
    patrol_fixture(brief, monkeypatch)
    monkeypatch.setattr(brief, "sessions", lambda _: [{"panel": "pane-a", "title": "Task", "state": "idle",
        "last_activity": "", "cwd": "/tmp", "agent": "claude", "session": "test"}])
    monkeypatch.setattr(brief, "turns", lambda _: {"input": 0})
    monkeypatch.setattr(brief, "session_until", lambda *args: (_ for _ in ()).throw(OSError("audit unavailable")))
    Path(brief.REPORTS).write_text(json.dumps({"panel": "pane-a", "title": "Task", "text": "done-report: ready"}) + "\n")
    brief._patrol(True)
    out = capsys.readouterr().out
    assert '"ev":"report"' in out and '"ev":"reconcile_error"' in out
    assert "audit unavailable" in out
    brief._patrol(True)
    assert "reconcile_error" not in capsys.readouterr().out


def test_quiet_held_pane_is_found_without_a_turn_event(
    brief: types.ModuleType, monkeypatch: pytest.MonkeyPatch,
) -> None:
    monkeypatch.setattr(brief, "desk_panel", lambda: None)
    monkeypatch.setattr(brief.time, "time", lambda: 10000)
    monkeypatch.setattr(brief, "session_until", lambda *args: {"held": [(100, 10000)]})
    ss = [{"panel": "quiet", "state": "idle", "title": "Finished"}]
    st = {"pending": {}, "snap": {"quiet": ss[0]}}
    brief.reconcile_decisions(st, {"items": []}, ss, 10000, False)
    assert [e["what"] for e in st["pending"].values()] == ["held_open"]
    st["pending"] = {}
    monkeypatch.setattr(brief, "session_until", lambda *args: {"held": [(100, 10600)]})
    brief.reconcile_decisions(st, {"items": []}, ss, 10600, False)
    assert st["pending"] == {}


def test_failed_patrol_save_keeps_closed_record_event_for_retry(
    brief: types.ModuleType, monkeypatch: pytest.MonkeyPatch, capsys: pytest.CaptureFixture,
) -> None:
    add(brief, "Closing?")
    patrol_fixture(brief, monkeypatch)
    monkeypatch.setattr(brief, "held_open", lambda _, **kw: [])
    replace = brief.os.replace

    def interrupted(src: str, dst: str) -> None:
        if dst == brief.PATROL:
            raise OSError("patrol write interrupted")
        replace(src, dst)

    monkeypatch.setattr(brief.os, "replace", interrupted)
    with pytest.raises(OSError, match="interrupted"):
        brief._patrol(True)
    assert brief.load_decisions()["items"] == []
    assert any(e["what"] == "decision_closed" for e in brief.load_decisions()["events"])
    capsys.readouterr()
    monkeypatch.setattr(brief.os, "replace", replace)
    brief._patrol(True)
    assert '"ev":"decision_closed"' in capsys.readouterr().out
    assert brief.load_decisions()["events"] == []


def test_stable_key_updates_display_without_changing_identity(brief, monkeypatch):
    args = ["--key", "run:row:7", "--option", "yes", "--option", "no", "--recommendation", "yes"]
    brief.ask_cmd(["Original task?", *args])
    first = brief.load_decisions()["items"][0].copy()
    brief.ask_cmd(["Revised task and link?", *args])
    items = brief.load_decisions()["items"]
    assert len(items) == 1
    assert items[0]["id"] == first["id"] and items[0]["created"] == first["created"]
    assert items[0]["question"] == "Revised task and link?"
    monkeypatch.setenv("CMUX_PANEL_ID", "pane-b")
    brief.ask_cmd(["Other pane?", *args])
    items = brief.load_decisions()["items"]
    assert len(items) == 2 and items[0]["question"] == "Revised task and link?"
    assert items[0]["id"] != items[1]["id"]


def test_keyed_and_unkeyed_questions_do_not_alias(brief):
    args = ["--option", "yes", "--recommendation", "yes"]
    brief.ask_cmd(["Same text?", *args])
    brief.ask_cmd(["Same text?", *args])
    assert len(brief.load_decisions()["items"]) == 1
    brief.ask_cmd(["Same text?", "--key", "row:1", *args])
    brief.ask_cmd(["Same text?", "--key", "row:2", *args])
    items = brief.load_decisions()["items"]
    assert len(items) == 3 and len({item["id"] for item in items}) == 3
    brief.ask_cmd(["Same text?", *args])
    assert len(brief.load_decisions()["items"]) == 3


@pytest.mark.parametrize("extra", [["--key", "bad key"], ["--key", ""],
    ["--key", "row:1", "--no-session"], ["--key", "row:1", "--panel", "pane-b"],
    ["--key", "row:1", "--clear", "a1"]])
def test_bad_stable_key_modes_leave_store_untouched(brief, extra):
    before = brief.load_decisions()
    args = ["Question?", "--option", "yes", "--recommendation", "yes", *extra]
    with pytest.raises(SystemExit):
        brief.ask_cmd(args)
    assert brief.load_decisions() == before


@pytest.mark.parametrize("key", ["", "bad key", None, [], "x" * 201])
def test_corrupt_stable_key_fails_without_replacing_store(brief, key):
    brief.ask_cmd(["Question?", "--option", "yes", "--recommendation", "yes", "--key", "row:1"])
    path = Path(brief.DECISIONS)
    state = json.loads(path.read_text())
    state["items"][0]["key"] = key
    path.write_text(json.dumps(state))
    before = path.read_bytes()
    with pytest.raises(SystemExit, match="invalid stable decision key"):
        brief.load_decisions()
    assert path.read_bytes() == before


def test_duplicate_stable_key_is_ambiguous(brief):
    brief.ask_cmd(["Question?", "--option", "yes", "--recommendation", "yes", "--key", "row:1"])
    path = Path(brief.DECISIONS)
    state = json.loads(path.read_text())
    state["items"].append({**state["items"][0], "id": "a999"})
    path.write_text(json.dumps(state))
    with pytest.raises(SystemExit, match="invalid stable decision key"):
        brief.load_decisions()


@pytest.mark.parametrize("size", [0, 1, 3, 4, 37, 64])
def test_pane_summary_keeps_individual_records(
    brief: types.ModuleType, monkeypatch: pytest.MonkeyPatch,
    capsys: pytest.CaptureFixture, size: int,
) -> None:
    """Only large pane groups collapse; JSON identities remain available to callers."""
    monkeypatch.setattr(brief, "cmux_current", lambda: {"items": [
        {"label": "Batch", "projections": [{"panel_id": "pane-a"}]},
        {"label": "Other", "projections": [{"panel_id": "pane-b"}]},
    ]})
    for n in range(size):
        add(brief, f"Proposal {n}?", "--key", f"batch:row:{n}")
    add(brief, "Other?", "--panel", "pane-b")
    before = Path(brief.DECISIONS).read_bytes()
    capsys.readouterr()
    brief.decisions_cmd([])
    section = capsys.readouterr().out
    rows = [line for line in section.splitlines() if line.startswith("- ")]
    assert len(rows) == (1 if size > 3 else size) + 1
    if size > 3:
        assert f"외 {size - 1}건" in rows[0]
        assert "brief decisions --panel pane-a" in rows[0]
    document(brief, section.removeprefix("## 결정 필요\n"))
    with pytest.raises(SystemExit) as checked:
        brief.decisions_cmd(["--check"])
    assert checked.value.code == 0
    assert Path(brief.DECISIONS).read_bytes() == before
    assert brief.import_decision_doc() == 0
    # Import changes its one-shot flag only; rendered summary rows add no records.
    assert len(brief.load_decisions()["items"]) == size + 1
    capsys.readouterr()
    brief.decisions_cmd(["--json"])
    view = json.loads(capsys.readouterr().out)
    assert len(view["decisions"]) == size + 1
    assert len(view["rows"]) == len(rows)
    assert [r.get("key") for r in view["decisions"][:size]] == [f"batch:row:{n}" for n in range(size)]
    for flags, expected in [(["--all"], size + 1), (["--panel", "PANE-A"], size), (["--panel", "unknown"], 0)]:
        brief.decisions_cmd(flags)
        lines = capsys.readouterr().out.splitlines()
        assert len([line for line in lines if line.startswith("- ")]) == expected
        brief.decisions_cmd(["--json", *flags])
        expanded = json.loads(capsys.readouterr().out)
        assert len(expanded["rows"]) == len(expanded["decisions"]) == expected
        assert all(r.get("count", 1) == 1 for r in expanded["rows"])
    if size:
        # A keyed consumer can still resolve one hidden record to its original ID.
        target = next(r for r in view["decisions"] if r.get("key") == f"batch:row:{size - 1}")
        brief.ask_cmd(["--clear", target["id"]])
        assert len(brief.load_decisions()["items"]) == size
    assert all("count" not in r for r in brief.load_decisions()["items"])


@pytest.mark.parametrize("args", [
    ["--panel", ""], ["--panel", "bad panel"], ["--panel", "pane-a", "--all"],
    ["--panel", "pane-a", "--check"], ["--all", "--import-doc"],
])
def test_summary_invalid_modes_do_not_write(brief: types.ModuleType, args: list[str]) -> None:
    before = brief.load_decisions()
    with pytest.raises(SystemExit) as error:
        brief.decisions_cmd(args)
    assert error.value.code == 2
    assert brief.load_decisions() == before


def test_summary_import_clear_and_hidden_record_validation(
    brief: types.ModuleType, monkeypatch: pytest.MonkeyPatch,
) -> None:
    """Import keeps every legacy question; clearing a summary ID resolves only one."""
    monkeypatch.setattr(brief, "cmux_current", lambda: {"items": [
        {"label": "Batch", "projections": [{"panel_id": "pane-a"}]},
    ]})
    Path(brief.PLAN).write_text(json.dumps({"items": [{"panel": "pane-a"}]}))
    doc = document(brief, "\n".join(f"- Question {n}? — Batch(1번)" for n in range(4)))
    assert len(brief.decision_view()["rows"]) == 4
    assert brief.import_decision_doc() == 4
    view = brief.decision_view()
    assert len(view["rows"]) == 1
    doc.write_text("## 결정 필요\n" + view["rows"][0]["text"])
    assert brief.import_decision_doc() == 0
    assert brief.decision_view()["issues"] == []
    brief.ask_cmd(["--clear", view["rows"][0]["id"]])
    view = brief.decision_view()
    assert len(view["rows"]) == 3
    assert all(r.get("count", 1) == 1 for r in view["rows"])
    assert [r["reason"] for r in view["issues"]] == ["stale_row"]
    doc.write_text("## 결정 필요\n" + "\n".join(r["text"] for r in view["rows"]))
    add(brief, "New question?")
    view = brief.decision_view()
    assert len(view["rows"]) == 1
    hidden_id = view["decisions"][-1]["id"]
    brief.ask_cmd(["--clear", hidden_id])
    assert len(brief.decision_view()["decisions"]) == 3
    monkeypatch.setattr(brief, "cmux_current", lambda: {"items": []})
    closed = [r for r in brief.decision_view()["issues"] if r["reason"] == "closed_record"]
    assert len(closed) == 3


def test_summary_urgency_and_independent_ownerless_records(
    brief: types.ModuleType, monkeypatch: pytest.MonkeyPatch,
) -> None:
    """Due no-session rows lead; in a pane, unanswered wins, then earliest due, stable ties."""
    monkeypatch.setattr(brief, "cmux_current", lambda: {"items": [
        {"label": "Batch", "projections": [{"panel_id": "pane-a"}]},
    ]})
    for question, due in [("First?", ""), ("Later?", "2999-01-01"),
                          ("Urgent?", "2000-01-01"), ("Tied?", "2000-01-01")]:
        add(brief, question, *(["--due", due] if due else []))
    for n in range(4):
        add(brief, f"Ownerless {n}?", "--no-session", "--due", "2000-01-01")
    before = Path(brief.DECISIONS).read_bytes()
    view = brief.decision_view()
    assert len(view["rows"]) == 5
    # Due no-session rows come first, newest first; then the collapsed pane row.
    assert [r["question"] for r in view["rows"][:4]] == [f"Ownerless {n}?" for n in (3, 2, 1, 0)]
    assert view["rows"][4]["question"] == "Urgent?"
    assert view["rows"][4]["count"] == 4
    assert brief.decision_binding(view["rows"][4]["text"], []) == ("a3", "pane-a", True)
    records = [r for r in view["decisions"] if r["panel"]]
    records[2]["answered_at"] = "12:00"
    assert brief.decision_rows(records)[0]["question"] == "Tied?"
    for record in records:
        record["due"] = ""
        record["answered_at"] = ""
    assert brief.decision_rows(records)[0]["question"] == "First?"
    assert Path(brief.DECISIONS).read_bytes() == before


def test_clear_without_ids_clears_nothing(brief: types.ModuleType, capsys) -> None:
    """A bare --clear (e.g. an empty "$id") once removed every open record of the pane."""
    for q in ("One?", "Two?", "Three?", "Four?"):
        add(brief, q)
    for argv in (["--clear"], ["--clear", ""]):
        with pytest.raises(SystemExit):
            brief.ask_cmd(argv)
        assert len(brief.load_decisions()["items"]) == 4
    assert "--clear --panel" in capsys.readouterr().err
    brief.ask_cmd(["--clear", "--panel", "pane-a"])
    assert brief.load_decisions()["items"] == []


def test_list_shows_own_open_ids_by_key(brief: types.ModuleType, capsys, monkeypatch) -> None:
    """A session finds its record ids (by key too) without touching another pane's."""
    args = ["--option", "yes", "--recommendation", "yes"]
    brief.ask_cmd(["Keyed?", "--key", "row:1", *args])
    brief.ask_cmd(["Plain?", *args])
    monkeypatch.setenv("CMUX_PANEL_ID", "pane-b")
    brief.ask_cmd(["Other?", *args])
    monkeypatch.setenv("CMUX_PANEL_ID", "pane-a")
    capsys.readouterr()
    brief.ask_cmd(["--list"])
    rows = [line.split("\t") for line in capsys.readouterr().out.splitlines()]
    assert rows == [["a1", "row:1", "Keyed?"], ["a2", "", "Plain?"]]
    brief.ask_cmd(["--list", "--key", "row:1"])
    assert capsys.readouterr().out == "a1\trow:1\tKeyed?\n"
    brief.ask_cmd(["--list", "--key", "row:9"])
    assert capsys.readouterr().out == ""
    with pytest.raises(SystemExit):
        brief.ask_cmd(["--list", "--clear", "a1"])
    assert len(brief.load_decisions()["items"]) == 3


def test_order_is_desk_work_and_expires_after_its_day(brief: types.ModuleType, capsys) -> None:
    brief.ask_cmd(["Arrival: run it", "--no-session", "--order", "tool read x1",
                   "--option", "실행", "--recommendation", "실행"])
    view = brief.decision_view()
    assert view["decisions"] == [] and [r["question"] for r in view["orders"]] == ["Arrival: run it"]
    record = brief.load_decisions()["items"][0]
    assert record["expires"] == record["due"] and record["expiry_kind"] == "order"
    with brief.decision_store() as state:
        state["items"][0].update(due="2000-01-01", expires="2000-01-01")
    with brief.decision_store() as state:
        brief.expire_decisions(state)
    assert brief.load_decisions()["items"] == []
    archived = [json.loads(x) for x in Path(brief.DECISION_ARCHIVE).read_text().splitlines()]
    assert archived[-1]["what"] == "backlog_expired" and archived[-1]["record"]["order"] == "tool read x1"
    capsys.readouterr()


def test_stale_session_less_record_moves_to_backlog_with_expiry(
    brief: types.ModuleType, monkeypatch: pytest.MonkeyPatch,
) -> None:
    import datetime
    monkeypatch.setattr(brief, "DECISION_STALE_DAYS", 3)
    old = (datetime.date.today() - datetime.timedelta(days=brief.DECISION_STALE_DAYS + 1)).isoformat()
    edge = (datetime.date.today() - datetime.timedelta(days=brief.DECISION_STALE_DAYS)).isoformat()
    add(brief, "Old card question?", "--no-session", "--due", old)
    add(brief, "Recent card question?", "--no-session", "--due", edge)
    view = brief.decision_view()
    assert [r["question"] for r in view["decisions"]] == ["Recent card question?"]
    assert [r["question"] for r in view["deferred"]] == ["Old card question?"]
    with brief.decision_store() as state:
        brief.expire_decisions(state)
    stale = next(r for r in brief.load_decisions()["items"] if r["question"] == "Old card question?")
    assert stale["expiry_kind"] == "stale" and stale["expires"] > stale["due"]
    brief.backlog_cmd(["promote", stale["id"]])  # promotion brings it back for today
    assert "Old card question?" in [r["question"] for r in brief.decision_view()["decisions"]]


def test_answered_then_ready_report_resolves_pane_record(
    brief: types.ModuleType, monkeypatch: pytest.MonkeyPatch,
) -> None:
    first, second = add(brief, "Answered?"), add(brief, "Other pane?", "--panel", "pane-b")
    raised = first["raised"]
    monkeypatch.setattr(brief, "held_open", lambda _, **kw: [])
    monkeypatch.setattr(brief, "turns", lambda x: {"input": raised + 10 if x["panel"] == "pane-a" else 0})
    reports = {"pane-a": {"state": "not-ready", "at": raised + 20}}
    monkeypatch.setattr(brief, "last_report", lambda p: reports.get(p))
    data = {"items": [{"projections": [{"panel_id": "pane-a"}, {"panel_id": "pane-b"}]}]}
    ss = [{"panel": "pane-a"}, {"panel": "pane-b"}]
    brief.reconcile_decisions({"pending": {}}, data, ss, 1000, False)
    assert len(brief.load_decisions()["items"]) == 2  # not-ready: work may still wait on the answer
    reports["pane-a"] = {"state": "ready", "at": raised + 20}
    st = {"pending": {}}
    brief.reconcile_decisions(st, data, ss, 1000, False)
    assert [r["id"] for r in brief.load_decisions()["items"]] == [second["id"]]
    event = next(e for e in st["pending"].values() if e.get("id") == first["id"] and e["what"] == "decision_resolved")
    assert "ready" in event["because"]
    assert "decision_resolved" in brief.QUIET_ALWAYS


def test_reopened_or_dropped_card_takes_its_records_with_it(brief: types.ModuleType) -> None:
    add(brief, "Card question?", "--no-session")
    add(brief, "Other?", "--no-session")
    with brief.decision_store() as state:
        state["items"][0]["card"] = "261218-some-card"
    assert brief.card_decisions_done("261218-some-card", "카드 dropped") == 1
    assert [r["question"] for r in brief.load_decisions()["items"]] == ["Other?"]
    archived = json.loads(Path(brief.DECISION_ARCHIVE).read_text().splitlines()[-1])
    assert archived["what"] == "decision_resolved" and archived["because"] == "카드 dropped"
    assert archived["record"]["card"] == "261218-some-card"


def test_clear_keeps_the_removed_record_in_the_archive(brief: types.ModuleType) -> None:
    record = add(brief, "Clear me?")
    brief.ask_cmd(["--clear", record["id"]])
    archived = json.loads(Path(brief.DECISION_ARCHIVE).read_text().splitlines()[-1])
    assert archived["what"] == "decision_cleared" and archived["record"]["question"] == "Clear me?"


def test_undated_no_session_question_is_due_today(brief: types.ModuleType, capsys: pytest.CaptureFixture) -> None:
    today = brief.datetime.date.today().isoformat()
    record = add(brief, "Whose files?", "--no-session")
    assert (record["due"], record["expires"], record["expiry_kind"]) == (today, "", "")
    batch = [{"question": q, "options": ["a"], "recommendation": "a", **due}
             for q, due in (("Batch?", {}), ("Batch later?", {"due": "2999-01-01"}))]
    brief.ask_cmd(["--no-session", "--json", json.dumps(batch)])
    view = brief.decision_view()
    assert {r["question"] for r in view["decisions"]} == {"Whose files?", "Batch?"}
    assert [(r["question"], r["due"]) for r in view["deferred"]] == [("Batch later?", "2999-01-01")]
    # Asked again without a date, the date given earlier stays.
    assert add(brief, "Batch later?", "--no-session")["due"] == "2999-01-01"


def test_due_default_leaves_session_questions_and_backlog_alone(brief: types.ModuleType) -> None:
    assert add(brief, "In a pane?")["due"] == ""
    brief.ask_cmd(["Some day?", "--option", "a", "--recommendation", "a"], backlog=True)
    later = next(r for r in brief.load_decisions()["items"] if r["question"] == "Some day?")
    assert later["due"] == "" and later["expiry_kind"] == "default"
