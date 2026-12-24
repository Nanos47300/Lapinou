
import re
from .project_workspace import git
from .project_programmer import allowed


def recover_delivery(root, project, mission_id, base):
    if not re.fullmatch(r"[A-Za-z0-9_-]{1,80}", mission_id):
        raise ValueError("Invalid mission identifier")

    if git(root, "remote", "get-url", "origin") != project.remote:
        raise PermissionError("Unexpected remote")

    if git(root, "remote", "get-url", "--push", "origin") != project.remote:
        raise PermissionError("Unexpected push remote")

    commit = git(root, "rev-parse", "HEAD")

    if commit == base:
        return None

    if git(root, "rev-list", "--parents", "-n", "1", commit).split() != [commit, base]:
        raise RuntimeError("Unexpected commit ancestry")

    if git(root, "log", "-1", "--format=%s") != "Lapinou mission " + mission_id:
        raise RuntimeError("Unexpected commit identity")

    if git(root, "status", "--porcelain"):
        raise RuntimeError("Unexpected workspace modifications")

    names = git(root, "diff", "--name-only", "--no-renames", "-z", base, commit).split("\x00")
    names = sorted(set(filter(None, names)))

    if not 1 <= len(names) <= 12:
        raise RuntimeError("Invalid recovery scope")

    for name in names:
        path = allowed(root, name)
        if not path.is_file() or path.is_symlink():
            raise PermissionError("Invalid recovered source")

    branch = "lapinou-review/" + mission_id
    ref = "refs/heads/" + branch

    remote = git(root, "ls-remote", "--heads", "origin", ref)

    if remote:
        if remote.split() != [commit, ref]:
            raise RuntimeError("Remote review branch conflict")
    else:
        git(root, "-c", "core.hooksPath=" + str(root / ".git-disabled-hooks"),
            "push", "--force-with-lease=" + ref + ":",
            "origin", commit + ":" + ref)

    confirmed = git(root, "ls-remote", "--heads", "origin", ref)

    if confirmed.split() != [commit, ref]:
        raise RuntimeError("Remote delivery not confirmed")

    return {
        "branch": branch,
        "commit": commit,
        "base": base,
        "files": names,
        "review_required": True,
        "recovered": True
    }
