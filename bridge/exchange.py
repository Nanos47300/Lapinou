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
        previous = json.loads(
            target.read_text(encoding="utf-8-sig")
        )

        if previous == report:
            return False

        checkpoint = (
            Path.home() / "Lapinou-Workspace"
            / "checkpoints" / (mission_id + ".json")
        )

        if not checkpoint.is_file():
            raise RuntimeError("Report already exists")

        state = json.loads(
            checkpoint.read_text(encoding="utf-8")
        )

        expected = dict(state.get("final_report") or {})
        expected["mission_id"] = mission_id

        authorized_replacement = (
            previous.get("mission_id") == mission_id
            and previous.get("status") == "rejected"
            and report.get("mission_id") == mission_id
            and report.get("status") in {
                "delivered_for_review", "no_changes"
            }
            and state.get("mission_id") == mission_id
            and state.get("stage") in {
                "completed", "no_changes"
            }
            and bool(state.get("previous_reports"))
            and expected == report
        )

        if not authorized_replacement:
            raise RuntimeError("Report already exists")

        import hashlib
        archive = (
            Path.home() / "Lapinou-Workspace"
            / "report-archives"
        )
        archive.mkdir(parents=True, exist_ok=True)

        original = target.read_bytes()
        digest = hashlib.sha256(original).hexdigest()

        backup = archive / (mission_id + "-" + digest + ".json")

        if not backup.exists():
            backup.write_bytes(original)

        if backup.read_bytes() != original:
            raise RuntimeError("Report archive mismatch")

        print("PREVIOUS REPORT ARCHIVED:", mission_id)

    target.write_text(payload, encoding="utf-8")

    git("add", "outbox/" + mission_id + ".json")
    git("commit", "-m", "Report " + mission_id)

    check_private()
    git("push", "origin", "main")

    return True
