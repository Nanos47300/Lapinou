"""Lapinou private exchange transport."""
import os
from mission_protocol import valid_id, valid_filename
import subprocess
from pathlib import Path

ROOT = Path.home() / "Lapinou-Exchange"
URL = "https://github.com/Nanos47300/Lapinou-Exchange.git"
BRANCH = "main"

def git(*args):
    return subprocess.check_output(
        ["git", "-C", str(ROOT), *args],
        encoding="utf-8",
        stderr=subprocess.STDOUT,
        stdin=subprocess.DEVNULL,
        creationflags=subprocess.CREATE_NO_WINDOW,
        timeout=90,
        env={
            **os.environ,
            "GIT_TERMINAL_PROMPT": "0",
            "GCM_INTERACTIVE": "Never"
        }
    ).strip()

def check():
    if not ROOT.is_dir():
        raise RuntimeError("Exchange directory missing")

    if git("remote", "get-url", "origin") != URL:
        raise RuntimeError("Unexpected remote")

    if git("branch", "--show-current") != BRANCH:
        raise RuntimeError("Unexpected branch")

    if git("status", "--porcelain"):
        raise RuntimeError("Exchange working tree not clean")

    git("fetch", "origin", BRANCH)

    ahead = int(git("rev-list", "--count", "origin/main..HEAD"))
    behind = int(git("rev-list", "--count", "HEAD..origin/main"))

    if ahead:
        check_private()

        commits = git("rev-list", "origin/main..HEAD").splitlines()

        for commit in commits:
            files = git(
                "diff-tree", "--no-commit-id",
                "--name-only", "-r", commit
            ).splitlines()

            import re

            if not files or any(
                not (f.startswith("outbox/") and valid_filename(f[7:]))
                for f in files
            ):
                raise RuntimeError("Unexpected pending commit")

        if behind:
            raise RuntimeError("Divergent exchange history")

        git("push", "origin", BRANCH)

    return True

if __name__ == "__main__":
    check()
    print("EXCHANGE CONNECTION OK")

def check_private():
    import json

    result = subprocess.check_output(
        ["gh", "repo", "view",
         "Nanos47300/Lapinou-Exchange",
         "--json", "visibility"],
        encoding="utf-8",
        stderr=subprocess.STDOUT,
        stdin=subprocess.DEVNULL,
        creationflags=subprocess.CREATE_NO_WINDOW,
        timeout=30,
        env={**os.environ, "GH_PROMPT_DISABLED": "1"}
    )

    if json.loads(result).get("visibility") != "PRIVATE":
        raise RuntimeError("SECURITY: Repository not private")

    return True


def receive():
    check_private()
    check()
    git("merge", "--ff-only", "origin/main")

    inbox = ROOT / "inbox"

    if not inbox.exists():
        return []

    return sorted(p for p in inbox.glob("*.json") if valid_filename(p.name))


def send_report(mission_id, report):
    import json
    import re

    if not valid_id(mission_id):
        raise ValueError("Invalid mission ID")

    check_private()
    check()
    git("merge", "--ff-only", "origin/main")

    outbox = ROOT / "outbox"
    outbox.mkdir(exist_ok=True)

    target = outbox / (mission_id + ".json")

    payload = json.dumps(
        report, ensure_ascii=False, indent=2
    )

    if target.exists():
        if target.read_text(encoding="utf-8") == payload:
            return False
        raise RuntimeError("Report already exists")

    target.write_text(payload, encoding="utf-8")

    git("add", "outbox/" + mission_id + ".json")
    git("commit", "-m", "Report " + mission_id)

    check_private()
    git("push", "origin", "main")

    return True
