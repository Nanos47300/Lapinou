"""Isolated Git workspaces for locally authorized projects."""
import subprocess
import tempfile
from pathlib import Path
from contextlib import contextmanager
import re

def git(root, *args):
    result = subprocess.run(
        ["git", "-C", str(root), *args], shell=False,
        capture_output=True, text=True, timeout=120, check=True,
        creationflags=getattr(subprocess, "CREATE_NO_WINDOW", 0)
    )
    return result.stdout.strip()

WORKSPACE_ROOT = Path.home() / "Lapinou-Workspace" / "projects"


@contextmanager
def workspace(project, mission_id):
    if not re.fullmatch(r"[A-Za-z0-9_-]{1,80}", mission_id):
        raise ValueError("Invalid mission identifier")

    root = project.root.resolve(strict=True)

    if git(root, "remote", "get-url", "origin") != project.remote:
        raise PermissionError("Unexpected Git remote")

    if not re.fullmatch(r"[a-z0-9_-]{1,64}", project.id):
        raise ValueError("Invalid project identifier")

    directory = WORKSPACE_ROOT / project.id / mission_id
    directory.mkdir(parents=True, exist_ok=True)

    target = directory / "checkout"
    base_file = directory / "base.txt"

    if directory.resolve() != directory.absolute():
        raise PermissionError("Unexpected workspace redirection")

    if target.exists():
        if target.is_symlink() or not base_file.is_file():
            raise RuntimeError("Incomplete workspace metadata")

        if Path(git(target, "rev-parse", "--show-toplevel")).resolve() != target.resolve():
            raise RuntimeError("Unexpected workspace root")

        if git(target, "remote", "get-url", "origin") != project.remote:
            raise PermissionError("Unexpected workspace remote")

        base = base_file.read_text(encoding="utf-8").strip()

        if not re.fullmatch(r"[a-f0-9]{40,64}", base):
            raise RuntimeError("Invalid saved base")

        if git(target, "rev-parse", "HEAD") != base:
            if git(target, "rev-parse", "HEAD^") != base:
                raise RuntimeError("Unexpected workspace ancestry")

        yield target
        return

    if base_file.exists():
        raise RuntimeError("Incomplete workspace requires recovery")

    if git(root, "status", "--porcelain", "--untracked-files=no"):
        raise RuntimeError("Tracked project files are modified")

    git(root, "fetch", "origin", project.branch)
    base = git(root, "rev-parse", "--verify", "FETCH_HEAD")

    base_file.write_text(base, encoding="utf-8")

    git(root, "worktree", "add", "--detach", str(target), base)

    yield target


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
