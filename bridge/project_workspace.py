"""Isolated Git workspaces for locally authorized projects."""
import subprocess
import tempfile
from pathlib import Path
from contextlib import contextmanager
import re

def git(root, *args):
    result = subprocess.run(
        ["git", "-C", str(root), *args], shell=False,
        capture_output=True, text=True, timeout=120, check=True
    )
    return result.stdout.strip()

@contextmanager
def workspace(project, mission_id):
    if not re.fullmatch(r"[A-Za-z0-9_-]{1,80}", mission_id):
        raise ValueError("Invalid mission identifier")
    root = project.root.resolve(strict=True)
    if git(root, "remote", "get-url", "origin") != project.remote:
        raise PermissionError("Unexpected Git remote")
    if git(root, "status", "--porcelain"):
        raise RuntimeError("Project checkout is not clean")
    git(root, "fetch", "origin", project.branch)
    base = git(root, "rev-parse", "--verify", "FETCH_HEAD")
    with tempfile.TemporaryDirectory(prefix="lapinou-") as temp:
        target = Path(temp) / "checkout"
        git(root, "worktree", "add", "--detach", str(target), base)
        try:
            yield target
        finally:
            git(root, "worktree", "remove", "--force", str(target))

def source_path(root, relative):
    root = Path(root).resolve(strict=True)
    relative = Path(relative)
    if relative.is_absolute() or relative.drive or any(
        part.lower() == ".git" or part == ".." for part in relative.parts
    ):
        raise PermissionError("Invalid source path")
    candidate = root / relative
    for part in [candidate, *candidate.parents]:
        if part == root:
            break
        if part.is_symlink():
            raise PermissionError("Symbolic links are not allowed")
    resolved = candidate.resolve()
    if resolved == root or not resolved.is_relative_to(root):
        raise PermissionError("Path outside workspace")
    return resolved
