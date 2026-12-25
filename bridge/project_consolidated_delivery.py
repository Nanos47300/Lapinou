"""Publish a validated integration to a dedicated review branch."""

from .project_workspace import git
from .project_integration import (
    validate_commit,
    current_commit
)


def deliver_consolidated(
    project, mission_id, base, commit, validation
):
    root = project.root

    base = validate_commit(base)
    commit = validate_commit(commit)

    if current_commit(root, mission_id) != commit:
        raise RuntimeError("Integration reference changed")

    if git(root, "remote", "get-url", "origin") != project.remote:
        raise PermissionError("Unexpected remote")

    if git(root, "remote", "get-url", "--push", "origin") != project.remote:
        raise PermissionError("Unexpected push remote")

    if git(root, "merge-base", base, commit) != base:
        raise RuntimeError("Invalid integration ancestry")

    if validation.get("commit") != commit:
        raise RuntimeError("Validation commit mismatch")

    if validation.get("audit_passed") is not True:
        raise RuntimeError("Final audit not passed")

    if validation.get("tests_passed") is not True:
        raise RuntimeError("Final tests not passed")

    if validation.get("tree") != git(
        root, "rev-parse", commit + "^{tree}"
    ):
        raise RuntimeError("Validation tree mismatch")

    if base == commit:
        return {
            "status": "no_changes",
            "base": base,
            "commit": commit
        }

    branch = "lapinou-review/" + mission_id
    ref = "refs/heads/" + branch

    existing = git(
        root, "ls-remote", "--heads", "origin", ref
    )

    recovered = bool(existing)

    if existing:

        if existing.split() != [commit, ref]:
            raise RuntimeError("Review branch conflict")

    else:

        git(
            root,
            "-c", "core.hooksPath=" + str(root / ".git-disabled-hooks"),
            "push",
            "--force-with-lease=" + ref + ":",
            "origin",
            commit + ":" + ref
        )

    confirmed = git(
        root, "ls-remote", "--heads", "origin", ref
    )

    if confirmed.split() != [commit, ref]:
        raise RuntimeError("Remote delivery not confirmed")

    commits = git(
        root, "rev-list", "--count", base + ".." + commit
    )

    return {
        "status": "delivered_for_review",
        "branch": branch,
        "base": base,
        "commit": commit,
        "commits": int(commits),
        "review_required": True,
        "recovered": recovered
    }
