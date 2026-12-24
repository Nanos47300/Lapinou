"""Deliver validated changes to a dedicated review branch, never production."""
import re
from .project_workspace import git
from .project_programmer import allowed

def deliver(root, project, mission_id, base):
    if not re.fullmatch(r"[A-Za-z0-9_-]{1,80}", mission_id):
        raise ValueError("Invalid mission identifier")
    if git(root, "rev-parse", "HEAD") != base:
        raise RuntimeError("Unexpected base commit")
    if git(root, "remote", "get-url", "origin") != project.remote:
        raise PermissionError("Unexpected remote")
    if git(root, "remote", "get-url", "--push", "origin") != project.remote:
        raise PermissionError("Unexpected push remote")
    if git(root, "diff", "--cached", "--name-only"):
        raise RuntimeError("Unexpected staged changes")
    changed = git(root, "diff", "--name-only", "--no-renames", "-z", "HEAD").split("\x00")
    added = git(root, "ls-files", "--others", "--exclude-standard", "-z").split("\x00")
    names = sorted(set(filter(None, changed + added)))
    if not 1 <= len(names) <= 12:
        raise ValueError("Invalid delivery scope")
    for name in names:
        path = allowed(root, name)
        if not path.is_file() or path.is_symlink():
            raise PermissionError("Deletion or nonregular file not authorized")
    branch = "lapinou-review/" + mission_id
    git(root, "add", "--", *names)
    git(root, "-c", "core.hooksPath=" + str(root / ".git-disabled-hooks"),
        "-c", "commit.gpgsign=false", "commit", "-m", "Lapinou mission " + mission_id)
    commit = git(root, "rev-parse", "HEAD")
    git(root, "-c", "core.hooksPath=" + str(root / ".git-disabled-hooks"),
        "push", "--force-with-lease=refs/heads/" + branch + ":",
        "origin", commit + ":refs/heads/" + branch)
    return {"branch": branch, "commit": commit, "base": base,
            "files": names, "review_required": True}
