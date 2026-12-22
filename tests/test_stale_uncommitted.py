"""stale-uncommitted: uv run --offline --with pytest pytest -q tests/test_stale_uncommitted.py."""

import datetime
import json
import os
from pathlib import Path
import shutil
import subprocess
import sys
import time

import pytest

ROOT = Path(__file__).resolve().parents[1]
TOOL = ROOT / "bin/stale-uncommitted"
NOW = time.time()
DAY = 86400


def git(repo: Path, *args: str) -> None:
    subprocess.run(["git", "-C", str(repo), "-c", "user.name=t", "-c", "user.email=t@t", *args],
                   check=True, capture_output=True)


def iso(at: float) -> str:
    return datetime.datetime.fromtimestamp(at, datetime.timezone.utc).isoformat()


class Machine:
    """A home with one repository the sib records name, and transcripts written as the agents write them."""

    def __init__(self, tmp: Path) -> None:
        self.home = tmp / "home"
        self.repo = self.home / "work/repo"
        self.repo.mkdir(parents=True)
        git(self.repo, "init", "-q", "-b", "main")
        for name in ("tracked.py", "gone.py"):
            (self.repo / name).write_text("old\n")
        git(self.repo, "add", ".")
        old = iso(NOW - 30 * DAY)
        subprocess.run(["git", "-C", str(self.repo), "-c", "user.name=t", "-c", "user.email=t@t", "commit", "-qm", "x"],
                       check=True, env={**os.environ, "GIT_AUTHOR_DATE": old, "GIT_COMMITTER_DATE": old})
        self.sib = self.home / ".local/share/sib"
        self.record(str(self.repo))
        self.sessions = tmp / "sessions.json"
        self.sessions.write_text("[]")
        self.brief = tmp / "brief"
        self.brief.write_text(f'#!/bin/sh\n[ "$1" = sessions ] && cat "{self.sessions}"\n')
        self.brief.chmod(0o755)

    def record(self, workdir: str, at: float = NOW) -> None:
        self.sib.mkdir(parents=True, exist_ok=True)
        with open(self.sib / "killed.jsonl", "a") as f:
            f.write(json.dumps({"at": at, "workdir": workdir}) + "\n")

    def write(self, name: str, days: float, repo: Path | None = None) -> Path:
        path = (repo or self.repo) / name
        path.parent.mkdir(parents=True, exist_ok=True)
        path.write_text("new\n")
        os.utime(path, (NOW - days * DAY,) * 2)
        return path

    def claude(self, sid: str, path: Path, days: float) -> None:
        f = self.home / f".claude/projects/p/{sid}.jsonl"
        f.parent.mkdir(parents=True, exist_ok=True)
        with open(f, "a") as fh:
            fh.write(json.dumps({"sessionId": sid, "timestamp": iso(NOW - days * DAY), "message": {"content": [
                {"type": "tool_use", "name": "Write", "id": "1", "input": {"file_path": str(path)}}]}}) + "\n")

    def codex(self, sid: str, path: Path, days: float, home: str = ".codex") -> Path:
        f = self.home / home / f"sessions/2026/01/01/rollout-{sid}.jsonl"
        f.parent.mkdir(parents=True, exist_ok=True)
        f.write_text(json.dumps({"timestamp": iso(NOW - days * DAY), "payload": {"thread_id": sid, "item": {
            "type": "FileChange", "status": "completed", "changes": {str(path): {"type": "add"}}}}}) + "\n")
        return f

    def run(self, *args: str) -> subprocess.CompletedProcess:
        env = {k: v for k, v in os.environ.items() if not k.startswith(("XDG_", "SIB_", "GIT_"))}
        return subprocess.run([sys.executable, str(TOOL), *args], capture_output=True, text=True,
                              env={**env, "HOME": str(self.home), "STALE_UNCOMMITTED_BRIEF": str(self.brief)})

    def paths(self, *args: str) -> dict:
        p = self.run("--json", *args)
        assert p.returncode in (0, 1), p.stderr
        return {r["rel"]: r for r in json.loads(p.stdout)["paths"]}


@pytest.fixture
def machine(tmp_path: Path) -> Machine:
    return Machine(tmp_path)


def test_only_paths_older_than_the_limit_are_reported(machine: Machine) -> None:
    machine.write("tracked.py", 3)
    machine.write("new/old.txt", 8)
    machine.write("fresh.txt", 1)
    assert set(machine.paths()) == {"tracked.py", "new/old.txt"}
    assert set(machine.paths("--days", "5")) == {"new/old.txt"}
    assert machine.run("--days", "9").returncode == 0 and machine.run().returncode == 1


def test_deleted_path_ages_by_its_folder(machine: Machine) -> None:
    (machine.repo / "gone.py").unlink()
    assert machine.paths() == {}
    os.utime(machine.repo, (NOW - 4 * DAY,) * 2)
    assert set(machine.paths()) == {"gone.py"}


def test_the_last_writer_before_the_file_time_is_named(machine: Machine) -> None:
    path = machine.write("tracked.py", 3)
    machine.claude("before-commit", path, 40)
    machine.claude("first", path, 5)
    machine.claude("last", path, 3)
    machine.claude("failed-later", path, 1)  # the file did not change then
    unknown = machine.write("by-shell.csv", 3)
    rows = machine.paths()
    assert rows["tracked.py"]["writer"]["session"] == "last"
    assert rows[unknown.name]["writer"] is None
    line = machine.run().stdout
    assert "claude last (not open, last edit " in line and "unknown writer: by-shell.csv" in line


def test_every_codex_home_is_read(machine: Machine) -> None:
    machine.codex("cx-main", machine.write("a.txt", 3), 3)
    machine.codex("cx-second", machine.write("b.txt", 3), 3, home=".codex-second")
    rows = machine.paths()
    assert (rows["a.txt"]["writer"]["agent"], rows["a.txt"]["writer"]["session"]) == ("codex", "cx-main")
    assert (rows["b.txt"]["writer"]["agent"], rows["b.txt"]["writer"]["session"]) == ("codex-second", "cx-second")


@pytest.mark.skipif(not shutil.which("zstd"), reason="zstd is not installed")
def test_a_compressed_codex_rollout_is_read(machine: Machine) -> None:
    f = machine.codex("cx-packed", machine.write("a.txt", 3), 3)
    subprocess.run(["zstd", "-q", "--rm", str(f)], check=True)
    assert machine.paths()["a.txt"]["writer"]["session"] == "cx-packed"


def test_open_writer_is_marked_with_its_pane(machine: Machine) -> None:
    machine.claude("live", machine.write("a.txt", 3), 3)
    machine.write("b.txt", 3)
    machine.sessions.write_text(json.dumps([{"session": "live", "panel": "PANE-1"}]))
    line = machine.run().stdout
    assert "2 path(s)" in line and "1 without an open session" in line and "open in pane PANE-1" in line
    machine.sessions.write_text("not json")
    assert "open or not: unknown" in machine.run().stdout


def test_ignore_list_covers_files_globs_and_folders(machine: Machine) -> None:
    for name in ("keep/a.txt", "x.log", "real.txt"):
        machine.write(name, 3)
    conf = machine.home / ".config/stale-uncommitted/ignore"
    conf.parent.mkdir(parents=True)
    conf.write_text("# mine\n~/work/repo/keep\n~/work/repo/*.log\n")
    assert set(machine.paths()) == {"real.txt"}


def test_repositories_come_from_the_records(machine: Machine, tmp_path: Path) -> None:
    other = machine.home / "work/other"
    other.mkdir()
    git(other, "init", "-q")
    machine.write("x.txt", 3, other)
    assert machine.paths() == {}
    machine.record(str(other), at=NOW - 200 * DAY)  # too long ago
    assert machine.paths() == {}
    machine.record(str(other / ".sib/worktrees/removed-worktree"))
    assert set(machine.paths()) == {"x.txt"}


def test_a_worktree_counts_for_its_main_checkout_and_is_not_a_path(machine: Machine) -> None:
    tree = machine.repo / "trees/w"
    git(machine.repo, "worktree", "add", "-q", str(tree), "-b", "w")
    machine.write("in-worktree.txt", 3, tree)
    machine.write("in-main.txt", 3)
    (machine.sib / "killed.jsonl").unlink()
    machine.record(str(tree))
    assert set(machine.paths()) == {"in-main.txt"}


def test_the_check_changes_nothing(machine: Machine) -> None:
    machine.write("tracked.py", 3)
    index = machine.repo / ".git/index"
    before = (index.read_bytes(), index.stat().st_mtime_ns)
    machine.run()
    assert (index.read_bytes(), index.stat().st_mtime_ns) == before
    assert not (machine.home / ".config").exists()


def test_a_folder_without_git_is_a_usage_error(machine: Machine) -> None:
    assert machine.run("--repo", str(machine.home)).returncode == 2
