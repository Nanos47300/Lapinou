"""Local integration references for decomposed missions."""

import re
import subprocess

from .project_workspace import git


def validate_commit(commit):
    if not isinstance(commit, str) or not re.fullmatch(
        r"[a-f0-9]{40}|[a-f0-9]{64}", commit
    ):
        raise ValueError("Invalid commit identifier")

    return commit


def integration_ref(mission_id):
    if not isinstance(mission_id, str) or not re.fullmatch(
        r"[A-Za-z0-9_-]{1,80}", mission_id
    ):
        raise ValueError("Invalid mission identifier")

    return "refs/lapinou/integration/" + mission_id


def read_ref(root, ref):
    result = subprocess.run(
        ["git", "-C", str(root), "show-ref", "--verify", "--hash", ref],
        capture_output=True,
        text=True,
        timeout=120,
        creationflags=getattr(subprocess, "CREATE_NO_WINDOW", 0)
    )

    if result.returncode == 0:
        return validate_commit(result.stdout.strip())

    if result.returncode == 128 or result.returncode == 1:
        return None

    raise RuntimeError("Unable to read integration reference")


def initialize(root, mission_id, base):
    base = validate_commit(base)
    ref = integration_ref(mission_id)

    if git(root, "cat-file", "-t", base) != "commit":
        raise RuntimeError("Integration base is not a commit")

    current = read_ref(root, ref)

    if current is None:
        git(root, "update-ref", ref, base, "0" * len(base))
        current = base

    if git(root, "merge-base", base, current) != base:
        raise RuntimeError("Unexpected integration ancestry")

    return current


def current_commit(root, mission_id):
    current = read_ref(root, integration_ref(mission_id))

    if current is None:
        raise RuntimeError("Integration reference missing")

    return current


def integrate(root, mission_id, expected, commit, proof):
    expected = validate_commit(expected)
    commit = validate_commit(commit)

    if not isinstance(proof, dict):
        raise ValueError("Missing validation proof")

    if proof.get("base") != expected:
        raise RuntimeError("Invalid proof base")

    if proof.get("audit_passed") is not True:
        raise RuntimeError("Audit not validated")

    if proof.get("tests_passed") is not True:
        raise RuntimeError("Tests not validated")

    if proof.get("tree") != git(
        root, "rev-parse", commit + "^{tree}"
    ):
        raise RuntimeError("Invalid proof tree")

    parents = git(
        root, "rev-list", "--parents", "-n", "1", commit
    ).split()

    if parents != [commit, expected]:
        raise RuntimeError("Unexpected task commit ancestry")

    ref = integration_ref(mission_id)
    current = current_commit(root, mission_id)

    if current == commit:
        print("LAPINOU: task already integrated")
        return commit

    if current != expected:
        raise RuntimeError("Concurrent integration modification")

    git(root, "update-ref", ref, commit, expected)

    if current_commit(root, mission_id) != commit:
        raise RuntimeError("Integration verification failed")

    print("LAPINOU: validated task integrated:", commit)

    return commit
