"""Check promotion command evidence with cached or uv-provided pytest.

Run: uv run --with pytest pytest -q tests/test_shared_tree_check.py
"""

from pathlib import Path
import runpy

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
