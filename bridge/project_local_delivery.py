"""Local delivery of validated subtasks without remote publication."""

import re

from .project_workspace import git
from .project_programmer import allowed


def deliver_local(root, project, mission_id, base):

    if not re.fullmatch(r"[A-Za-z0-9_-]{1,80}", mission_id):
        raise ValueError("Invalid task identifier")

    if git(root, "rev-parse", "HEAD") != base:
        raise RuntimeError("Unexpected task base")

    if git(root, "remote", "get-url", "origin") != project.remote:
        raise PermissionError("Unexpected remote")

    if git(root, "diff", "--cached", "--name-only"):
        raise RuntimeError("Unexpected staged changes")

    changed = git(
        root, "diff", "--name-only",
        "--no-renames", "-z", "HEAD"
    ).split("\x00")

    added = git(
        root, "ls-files", "--others",
        "--exclude-standard", "-z"
    ).split("\x00")

    names = sorted(set(filter(None, changed + added)))

    if not 1 <= len(names) <= 12:
        raise ValueError("Invalid local delivery scope")

    for name in names:
        path = allowed(root, name)

        if not path.is_file() or path.is_symlink():
            raise PermissionError("Invalid delivery source")

    git(root, "add", "--", *names)

    git(
        root,
        "-c", "core.hooksPath=" + str(root / ".git-disabled-hooks"),
        "-c", "commit.gpgsign=false",
        "commit", "-m", "Lapinou mission " + mission_id
    )

    return recover_local(root, project, mission_id, base)


def recover_local(root, project, mission_id, base):

    if not re.fullmatch(r"[A-Za-z0-9_-]{1,80}", mission_id):
        raise ValueError("Invalid task identifier")

    if git(root, "remote", "get-url", "origin") != project.remote:
        raise PermissionError("Unexpected remote")

    commit = git(root, "rev-parse", "HEAD")

    if commit == base:
        return None

    parents = git(
        root, "rev-list", "--parents", "-n", "1", commit
    ).split()

    if parents != [commit, base]:
        raise RuntimeError("Unexpected local commit ancestry")

    if git(root, "log", "-1", "--format=%s") != (
        "Lapinou mission " + mission_id
    ):
        raise RuntimeError("Unexpected commit identity")

    if git(root, "status", "--porcelain"):
        raise RuntimeError("Unexpected workspace modifications")

    names = sorted(set(filter(None, git(
        root, "diff", "--name-only",
        "--no-renames", "-z", base, commit
    ).split("\x00"))))

    if not 1 <= len(names) <= 12:
        raise RuntimeError("Invalid recovery scope")

    for name in names:
        path = allowed(root, name)

        if not path.is_file() or path.is_symlink():
            raise PermissionError("Invalid recovered source")

    return {
        "commit": commit,
        "base": base,
        "tree": git(root, "rev-parse", commit + "^{tree}"),
        "files": names,
        "local_only": True,
        "review_required": True
    }
