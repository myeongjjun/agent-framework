"""Model failure regressions; all CLI responses are local fixtures."""

import importlib.machinery
import json
from pathlib import Path
import subprocess
import types

import pytest


@pytest.fixture
def lead(tmp_path: Path, monkeypatch: pytest.MonkeyPatch) -> types.ModuleType:
    """Load the lead with isolated profiles and call records."""
    path = Path(__file__).resolve().parents[1] / "cmux/brief-lead"
    loader = importlib.machinery.SourceFileLoader("brief_lead_test", str(path))
    mod = types.ModuleType(loader.name)
    loader.exec_module(mod)
    areas = tmp_path / "areas.md"
    areas.write_text(
        "## A. Tools\n\n### Permissions\n| answer | decide |\n"
        "\n### Decision log\n\n### Lessons\n"
    )
    monkeypatch.setattr(mod, "AREAS", str(areas))
    monkeypatch.setattr(mod, "LOCAL", str(tmp_path / "local.md"))
    monkeypatch.setattr(mod, "CALLS", str(tmp_path / "calls.jsonl"))
    monkeypatch.setattr(mod, "USAGE_FILE", str(tmp_path / "token-usage.jsonl"))
    for key in ("BRIEF_LEAD_CMD", "BRIEF_LEAD_MODEL", "BRIEF_LEAD_TIMEOUT", "CODEX_SANDBOX"):
        monkeypatch.delenv(key, raising=False)
    return mod


def response(monkeypatch: pytest.MonkeyPatch, lead: types.ModuleType,
             stdout: str, stderr: str = "", code: int = 1) -> None:
    """Replace the process boundary without invoking a model or network."""
    monkeypatch.setattr(lead.subprocess, "run", lambda *a, **kw:
                        subprocess.CompletedProcess(a[0], code, stdout, stderr))


@pytest.mark.parametrize("code", [0, 1])
def test_auth_error_after_metadata_is_reported_without_decision(
    lead: types.ModuleType, monkeypatch: pytest.MonkeyPatch,
    capsys: pytest.CaptureFixture[str], code: int,
) -> None:
    monkeypatch.setenv("CODEX_SANDBOX", "seatbelt")
    raw = json.dumps({"usage": {"padding": "x" * 1200}, "is_error": True,
                      "result": "Not logged in · Please run /login"})
    response(monkeypatch, lead, raw, "unrelated warning", code)
    before = Path(lead.AREAS).read_text()
    assert lead.main(["brief-lead", "A", "문서 순서를 바꿀까요?", "--json"]) == 1
    out = capsys.readouterr()
    assert out.out == ""
    assert "Not logged in · Please run /login" in out.err
    assert "Codex 샌드박스" in out.err
    assert "model=opus" in out.err
    assert f"CLI exit {code}" in out.err
    assert "종료 코드 1" in out.err
    assert "기존 권한표" in out.err
    assert "padding" not in out.err
    assert Path(lead.AREAS).read_text() == before
    rows = [json.loads(l) for l in Path(lead.CALLS).read_text().splitlines()]
    assert [r["verdict"] for r in rows] == ["error"]
    assert "Not logged in" in rows[0]["error"] and "limit" not in rows[0]
    assert "padding" not in Path(lead.CALLS).read_text()


@pytest.mark.parametrize(("stdout", "stderr", "expected"), [
    ("", "Permission denied", "Permission denied"),
    ("", "", "오류 출력 없음"),
    ("", '{"error":{"message":"Connection refused"}}', "Connection refused"),
    ('{"errors":["Rate limit exceeded","Try later"]}', "", "Rate limit exceeded; Try later"),
    ('{"result":"Model unavailable"}', "", "Model unavailable"),
    ('{"errors":[{"message":"Authentication failed"}]}', "", "Authentication failed"),
    ("plain CLI failure", "", "plain CLI failure"),
])
def test_failure_formats(lead: types.ModuleType, monkeypatch: pytest.MonkeyPatch,
                         stdout: str, stderr: str, expected: str) -> None:
    response(monkeypatch, lead, stdout, stderr, 7)
    with pytest.raises(RuntimeError) as error:
        lead.run_model("question")
    assert expected in str(error.value)
    assert "CLI exit 7" in str(error.value)
    assert "Codex 샌드박스" not in str(error.value)


@pytest.mark.parametrize(("error", "expected"), [
    (FileNotFoundError("missing"), "실행 파일을 PATH에서 찾지 못했습니다"),
    (subprocess.TimeoutExpired("claude", 2), "제한 시간(2초)"),
])
def test_launch_failures(lead: types.ModuleType, monkeypatch: pytest.MonkeyPatch,
                         capsys: pytest.CaptureFixture[str], error: Exception,
                         expected: str) -> None:
    def fail(*args: object, **kwargs: object) -> None:
        raise error
    monkeypatch.setattr(lead.subprocess, "run", fail)
    assert lead.main(["brief-lead", "A", "문서 순서 변경"]) == 1
    assert expected in capsys.readouterr().err


def test_success_preserves_model_and_environment(
    lead: types.ModuleType, monkeypatch: pytest.MonkeyPatch,
) -> None:
    monkeypatch.setenv("BRIEF_LEAD_MODEL", "example-model")
    monkeypatch.setenv("CMUX_PANEL_ID", "example-panel")
    reply = {"verdict": "decide", "decision": "유지", "reason": "기존 결정"}
    inherited = dict(lead.os.environ)

    def run(argv: list[str], **kwargs: object) -> subprocess.CompletedProcess:
        assert argv[argv.index("--model") + 1] == "example-model"
        assert argv[argv.index("--tools") + 1] == ""
        assert "--no-session-persistence" in argv
        assert kwargs["env"] == {k: v for k, v in inherited.items() if not k.startswith("CMUX_")}
        return subprocess.CompletedProcess(argv, 0, json.dumps({"structured_output": reply}), "")

    monkeypatch.setattr(lead.subprocess, "run", run)
    assert lead.run_model("question") == reply


def test_malformed_success_still_fails(lead: types.ModuleType,
                                      monkeypatch: pytest.MonkeyPatch) -> None:
    response(monkeypatch, lead, "not JSON", code=0)
    with pytest.raises(RuntimeError, match="JSON"):
        lead.run_model("question")


def test_limit_reply_raises_limit_hit(lead: types.ModuleType,
                                      monkeypatch: pytest.MonkeyPatch) -> None:
    response(monkeypatch, lead, json.dumps({"is_error": True, "result": "API Error: 429 Too Many Requests",
                                            "usage": {"input_tokens": 3, "output_tokens": 0}}), code=1)
    with pytest.raises(lead.LimitHit):
        lead.run_model("question")
    assert lead.LAST["usage"] == {"input_tokens": 3, "output_tokens": 0}
