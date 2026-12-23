"""The timeline page against its design standard: cmux/timeline-app/screen-check on a made-up day.

Covers cmux/office/timeline.html, cmux/cases/src/cases/timeline.py and cmux/cases/src/cases/daily.py, drawn by
cmux/timeline-app/shot.swift with cmux/timeline-app/screen-known.txt. Needs macOS with swiftc; elsewhere it is skipped.
"""
from __future__ import annotations

import shutil
import subprocess
import sys
from pathlib import Path

import pytest

REPO = Path(__file__).resolve().parents[1]
CHECK = REPO / "cmux/timeline-app/screen-check"
PAGE = "cmux/office/timeline.html"
pytestmark = pytest.mark.skipif(sys.platform != "darwin" or not shutil.which("swiftc"), reason="needs macOS with swiftc")


def check(out: Path, *more: str) -> subprocess.CompletedProcess[str]:
    return subprocess.run([sys.executable, str(CHECK), "--no-before", "--out", str(out), *more], capture_output=True, text=True, timeout=300)


def tree_with(tmp_path: Path, page: str) -> Path:
    tree = tmp_path / "tree"
    shutil.copytree(REPO / "cmux/cases/src", tree / "cmux/cases/src")
    (tree / "cmux/office").mkdir()
    (tree / PAGE).write_text(page, encoding="utf-8")
    return tree


def test_the_page_has_the_known_faults_and_no_other(tmp_path: Path) -> None:
    r = check(tmp_path)
    assert r.returncode == 0, f"see cmux/timeline-app/DESIGN.md\n{r.stdout}{r.stderr}"
    assert {f"after-{n}.png" for n in ("light", "dark", "narrow", "trend", "open", "empty", "many")} <= {p.name for p in tmp_path.iterdir()}


def test_a_break_of_the_standard_is_named(tmp_path: Path) -> None:
    """code-style-timeline-app-design.R2"""
    page = (REPO / PAGE).read_text(encoding="utf-8")
    assert "</main>" in page
    bad = ('<p id="pale" style="opacity:.3">pale</p><p id="tiny" style="font-size:9px">tiny</p><p id="wide" style="width:3000px">wide</p>'
           '<style>#pale{border-color:#123456}</style><script>setTimeout(()=>nothing.here)</script>')
    r = check(tmp_path / "out", "--tree", str(tree_with(tmp_path, page.replace("</main>", bad + "</main>", 1))))
    assert r.returncode == 1, r.stdout + r.stderr
    new = [x for x in r.stdout.splitlines() if x.startswith("NEW")]
    for fault in ("contrast #pale", "small-text #tiny", "wider-than-window", "colour-without-name #123456", "script-error"):
        assert any(fault in x for x in new), f"{fault} not in {new}"


def test_a_page_that_draws_nothing_is_not_a_pass(tmp_path: Path) -> None:
    r = check(tmp_path / "out", "--tree", str(tree_with(tmp_path, "<!DOCTYPE html><main></main>")))
    assert r.returncode == 1 and "nothing-drawn" in r.stdout and "question-missing" in r.stdout, r.stdout + r.stderr
