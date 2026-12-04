"""Check ownership evidence with cached or uv-provided pytest.

Run: uv run --with pytest pytest -q tests/test_shared_tree_check.py
"""

from pathlib import Path
import json
import os
import runpy
import subprocess

import pytest


CHECK = runpy.run_path(
    str(Path(__file__).resolve().parents[1] / "bin/shared-tree-check")
)


@pytest.mark.parametrize(
    ("command", "expected"),
    [
        ("agent-promote.sh worker --yes", True),
        ("bin/agent-promote.sh worker --yes", True),
        ("bash /tools/agent-promote.sh worker --yes", True),
        ("agent-promote.sh worker --message '--help'", True),
        ("agent-promote.sh worker --message='--dry-run'", True),
        ("agent-promote.sh worker --message 'docs; refresh\nREADME.md' | cat", True),
        ("agent-promote.sh worker --dry-run", False),
        ("agent-promote.sh worker --help", False),
        ("agent-promote.sh -h", False),
        ("echo 'agent-promote.sh worker --yes'", False),
        ("printf '%s' 'run; agent-promote.sh worker --yes'", False),
        ("cat <<'EOF'\nagent-promote.sh worker --yes\nEOF", False),
        ("echo agent-promote.sh worker --yes", False),
        ("other-agent-promote.sh worker --yes", False),
        ("agent-promote.sh worker --message 'unclosed", False),
    ],
)
def test_promotion_command_boundaries(
    tmp_path: Path, command: str, expected: bool
) -> None:
    """Only a real, non-dry promotion contributes edit evidence."""
    (tmp_path / ".git").mkdir()
    assert CHECK["promotes_in"](command, str(tmp_path), str(tmp_path)) is expected


def test_promotion_resolves_the_working_tree(tmp_path: Path) -> None:
    """Use the command's cwd, including cd, and exclude nested worktrees."""
    root = tmp_path / "repo"
    nested = root / "worktree"
    nested.mkdir(parents=True)
    (root / ".git").mkdir()
    (nested / ".git").write_text("gitdir: elsewhere\n")
    promote = CHECK["promotes_in"]
    assert promote(f"cd {root}; agent-promote.sh worker", str(tmp_path), str(root))
    assert not promote(
        f"cd {nested}; agent-promote.sh worker", str(root), str(root)
    )
    assert not promote(
        "agent-promote.sh worker", str(tmp_path / "gone"), str(root)
    )
    assert not promote("agent-promote.sh worker", None, str(root))


ADD = "@@ -1,2 +1,4 @@\n heading\n+temporary one\n+temporary two\n \n"
UNDO = "@@ -1,4 +1,2 @@\n heading\n-temporary one\n-temporary two\n \n"
OTHER = "@@ -6 +6 @@\n-before\n+after\n"


@pytest.fixture
def ownership_repo(
    tmp_path: Path, monkeypatch: pytest.MonkeyPatch
) -> tuple[Path, Path]:
    """Stage the current session's edit after another session's clean restore."""
    root = tmp_path / "repo"
    root.mkdir()
    monkeypatch.chdir(root)
    for name in ("SHARED_TREE_OK", "SHARED_TREE_UNTIL"):
        monkeypatch.delenv(name, raising=False)
    monkeypatch.setenv("SHARED_TREE_SELF", "current")
    monkeypatch.setenv("SHARED_TREE_TRANSCRIPTS", str(tmp_path / "claude"))
    logs = tmp_path / "codex"
    logs.mkdir()
    monkeypatch.setenv("SHARED_TREE_CODEX_TRANSCRIPTS", str(logs))
    monkeypatch.setenv("GIT_CONFIG_GLOBAL", os.devnull)
    monkeypatch.setenv("GIT_CONFIG_NOSYSTEM", "1")
    monkeypatch.setenv("GIT_AUTHOR_DATE", "@1700000000 +0000")
    monkeypatch.setenv("GIT_COMMITTER_DATE", "@1700000000 +0000")

    def git(*args: str) -> None:
        subprocess.run(
            ["git", "-c", "core.hooksPath=/dev/null", "-c", "user.name=Test",
             "-c", "user.email=test@example.com", *args],
            check=True, capture_output=True,
        )

    git("init", "-q")
    target = root / "README.md"
    target.write_text("heading\n\n")
    git("add", "README.md")
    git("commit", "-qm", "base")
    target.write_text("heading\ntemporary one\ntemporary two\n\n")
    git("restore", "README.md")
    target.write_text("heading\n\ncurrent session\n")
    git("add", "README.md")
    return target, logs


@pytest.mark.parametrize(
    ("events", "blocked"),
    [
        ([("other", ADD, {}), ("other", UNDO, {})], False),
        ([("other", ADD, {}), ("other", UNDO, {}),
          ("other", ADD, {}), ("other", UNDO, {})], False),
        ([("other", ADD, {})], True),
        ([("other", ADD, {}), ("other", UNDO, {}), ("other", OTHER, {})], True),
        ([("other", OTHER, {}), ("other", ADD, {}), ("other", UNDO, {})], True),
        ([("other", ADD, {}), ("other", UNDO, {"status": "failed"})], True),
        ([("other", ADD, {}), ("other", UNDO, {"status": "declined"})], True),
        ([("other", ADD, {}), ("current", UNDO, {})], True),
        ([("other", ADD, {}), ("third", UNDO, {})], True),
        ([("other", ADD, {}), ("other", UNDO, {"move_path": "moved.md"})], True),
        ([("other", ADD, {}), ("other", "", {}), ("other", UNDO, {})], True),
        ([("other", ADD, {}), ("other", UNDO.replace("one", "different"), {})], True),
        ([("other", ADD, {}), ("other", UNDO.replace("-1,4", "-9,4"), {})], True),
        ([("other", ADD, {}), ("other", UNDO, {"status": "in_progress"})], True),
        ([("other", ADD, {"timestamp": "2023-11-14T22:13:19Z"}),
          ("other", UNDO, {})], True),
        ([("other", ADD, {}), ("other", UNDO, {}), ("third", OTHER, {})], True),
    ],
)
def test_codex_reverted_ownership(
    ownership_repo: tuple[Path, Path],
    events: list[tuple[str, str, dict[str, str]]],
    blocked: bool,
    capsys: pytest.CaptureFixture[str],
) -> None:
    """Only completed, exact inverses within one ownership window cancel."""
    target, logs = ownership_repo
    records = []
    for number, (sid, diff, options) in enumerate(events):
        records.append(json.dumps({
            "timestamp": options.get("timestamp", f"2023-11-14T22:14:{number:02}Z"),
            "payload": {
                "type": "item_completed", "thread_id": sid,
                "item": {
                    "type": "FileChange", "id": f"edit-{number}",
                    "status": options.get("status", "completed"),
                    "changes": {str(target): {
                        "type": "update", "unified_diff": diff,
                        "move_path": options.get("move_path"),
                    }},
                },
            },
        }))
    (logs / "rollout.jsonl").write_text("\n".join(records) + "\n")
    assert CHECK["main"]() == int(blocked)
    if events[-1][0] == "third" and events[-1][1] == OTHER:
        error = capsys.readouterr().err
        assert "session third" in error
        assert "session other" not in error


@pytest.mark.parametrize(
    "diff",
    [None, {}, "", "not a diff", ADD.replace("+1,4", "+1,9"),
     ADD + "\\ No newline at end of file\n"],
)
def test_unreadable_diffs_cannot_cancel(diff: object) -> None:
    assert CHECK["diff_sides"](diff) is None


def test_replacement_hunks_have_inverse_sides() -> None:
    """Normalize replacement line ordering and optional one-line counts."""
    forward = "@@ -2 +2 @@\n-old\n+new\n@@ -9,0 +10,1 @@\n+added\n"
    reverse = "@@ -2,1 +2,1 @@\n-new\n+old\n@@ -10 +9,0 @@\n-added\n"
    assert CHECK["diff_sides"](forward) == CHECK["diff_sides"](reverse)[::-1]


def test_codex_cutoff_keeps_edit_before_undo(
    ownership_repo: tuple[Path, Path], monkeypatch: pytest.MonkeyPatch
) -> None:
    """A future restore cannot erase evidence at an earlier check cutoff."""
    target, logs = ownership_repo
    for name, timestamp, diff in [
        ("z-first", "2023-11-14T22:14:00Z", ADD),
        ("a-last", "2023-11-14T22:14:01Z", UNDO),
    ]:
        (logs / f"{name}.jsonl").write_text(json.dumps({
            "timestamp": timestamp,
            "payload": {"thread_id": "other", "item": {
                "type": "FileChange", "status": "completed",
                "changes": {str(target): {"type": "update", "unified_diff": diff}},
            }},
        }) + "\n")
    monkeypatch.setenv("SHARED_TREE_UNTIL", "1700000040")
    assert CHECK["main"]() == 1
    monkeypatch.delenv("SHARED_TREE_UNTIL")
    assert CHECK["main"]() == 0
    # Canceling Codex evidence must not erase a separate edit by the same session.
    claude = Path(os.environ["SHARED_TREE_TRANSCRIPTS"])
    claude.mkdir()
    (claude / "other.jsonl").write_text(json.dumps({
        "timestamp": "2023-11-14T22:14:02Z", "sessionId": "other",
        "message": {"content": [{
            "type": "tool_use", "name": "Edit", "input": {"file_path": str(target)},
        }]},
    }) + "\n")
    assert CHECK["main"]() == 1


@pytest.mark.parametrize(
    ("command", "blocked"),
    [
        ('T="Review README.md in this worktree"; '
         'sib spawn reviewer --worktree -- "$T" | tail -3', False),
        ('T="Review README.md in this worktree"; '
         'sib spawn first --worktree -- "$T"; '
         'sib spawn second --codex --worktree -- "${T}"', False),
        ('sib spawn reviewer --worktree -- "Review README.md"', False),
        ('T="Review README.md"; brief note "$T"', False),
        ('T="Review README.md"; sib spawn reviewer -- "$T"; '
         "sed -i 's/heading/changed/' README.md", True),
        ('T="README.md"; sib spawn reviewer -- "$T"; echo changed >> "$T"', True),
        ('T="open(\'README.md\', \'a\').write(\'changed\')"; '
         'sib spawn reviewer -- "$T"; python3 -c "$T"', True),
        ('T="open(\'README.md\', \'a\').write(\'changed\')"; '
         'sib spawn reviewer -- "$T"; python3 -c "${T:-pass}"', True),
        ('T="$(sed -i \'s/heading/changed/\' README.md)"; '
         'sib spawn reviewer -- "$T"', True),
        ('T="`sed -i \'s/heading/changed/\' README.md`"; '
         'sib spawn reviewer -- "$T"', True),
        ('T="open(\'README.md\', \'a\').write(\'changed\')"; '
         'printf "%s" "$T" | python3', True),
        ('T="README.md" python3 writer.py; sib spawn reviewer -- "$T"', True),
        ('T="README.md"; T="new value"; sib spawn reviewer -- "$T"', True),
        ('T="README.md"; python3 writer.py', True),
        ('T="README.md; sib spawn reviewer -- "$T"', True),
    ],
)
def test_bash_observation_of_codex_patch(
    ownership_repo: tuple[Path, Path], command: str, blocked: bool,
    capsys: pytest.CaptureFixture[str],
) -> None:
    """A dispatch message cannot claim a concurrent patch; real edits still count."""
    target, logs = ownership_repo
    (logs / "current.jsonl").write_text(json.dumps({
        "timestamp": "2023-11-14T22:14:01Z",
        "payload": {"thread_id": "current", "item": {
            "type": "FileChange", "status": "completed",
            "changes": {str(target): {"type": "update", "unified_diff": ADD}},
        }},
    }) + "\n")
    claude = Path(os.environ["SHARED_TREE_TRANSCRIPTS"])
    claude.mkdir()
    records = [
        {"timestamp": "2023-11-14T22:14:00Z", "message": {"content": [{
            "type": "tool_use", "id": "dispatch", "name": "Bash",
            "input": {"command": command},
        }]}},
        {"timestamp": "2023-11-14T22:14:02Z", "message": {"content": [{
            "type": "tool_result", "tool_use_id": "dispatch", "content": "ok",
        }]}, "toolUseResult": {"bashEditDiff": {"files": [{
            "filePath": str(target), "hunks": [],
        }]}}},
    ]
    (claude / "observer.jsonl").write_text("\n".join(
        json.dumps(dict(record, sessionId="observer", cwd=str(target.parent)))
        for record in records
    ) + "\n")
    assert CHECK["main"]() == int(blocked)
    error = capsys.readouterr().err
    assert ("session observer" in error) is blocked
    assert "session current" not in error
