"""Final validation of the complete mission integration."""

import hashlib

from .project_workspace import workspace, git
from .project_integration import current_commit, validate_commit


def validate_final(
    project, mission, base, commit, auditor, runner, progress=None
):
    base = validate_commit(base)
    commit = validate_commit(commit)

    root = project.root

    if current_commit(root, mission["id"]) != commit:
        raise RuntimeError("Integration reference changed")

    if git(root, "merge-base", base, commit) != base:
        raise RuntimeError("Invalid integration ancestry")

    tree = git(root, "rev-parse", commit + "^{tree}")

    if base == commit:
        return {
            "status": "no_changes",
            "commit": commit,
            "tree": tree
        }

    digest = hashlib.sha256(
        (mission["id"] + ":" + commit).encode("utf-8")
    ).hexdigest()

    verification_id = "FINAL-" + digest[:32]

    with workspace(
        project, verification_id, base
    ) as checkout:

        if git(checkout, "rev-parse", "HEAD") != base:
            raise RuntimeError("Unexpected verification base")

        # Restore the complete integrated tree into the index
        # and working directory without changing HEAD.
        git(checkout, "read-tree", "--reset", "-u", commit)

        if git(checkout, "write-tree") != tree:
            raise RuntimeError("Verification tree mismatch")

        if git(checkout, "diff", "--name-only"):
            raise RuntimeError("Unexpected unstaged changes")

        if git(
            checkout, "ls-files",
            "--others", "--exclude-standard"
        ):
            raise RuntimeError("Unexpected untracked files")

        audit = auditor(checkout, mission["instruction"])

        if not isinstance(audit, dict):
            raise RuntimeError("Invalid final audit result")

        tests = {
            "passed": False,
            "reason": "Final audit not passed"
        }

        if audit.get("passed") is True:
            if progress:
                progress("global_testing")
            tests = runner(checkout, project)

        if not isinstance(tests, dict):
            raise RuntimeError("Invalid final test result")

        if git(checkout, "rev-parse", "HEAD") != base:
            raise RuntimeError("Verification HEAD changed")

        if git(checkout, "write-tree") != tree:
            raise RuntimeError("Validated index changed")

        if git(checkout, "diff", "--name-only"):
            raise RuntimeError("Validated sources changed")

        if git(
            checkout, "ls-files",
            "--others", "--exclude-standard"
        ):
            raise RuntimeError("Unexpected generated files")

        if current_commit(root, mission["id"]) != commit:
            raise RuntimeError("Integration changed during validation")

        passed = (
            audit.get("passed") is True
            and tests.get("passed") is True
            and tests.get("infrastructure_error") is not True
        )

        return {
            "status": "validated" if passed else "rejected",
            "base": base,
            "commit": commit,
            "tree": tree,
            "audit_passed": audit.get("passed") is True,
            "tests_passed": (
                tests.get("passed") is True
                and tests.get("infrastructure_error") is not True
            ),
            "audit": audit,
            "tests": tests
        }
