"""Read-only CMR47 project reconnaissance. No checkout or execution."""
import os
import re
import subprocess
from pathlib import Path
import spool

ROOT = Path.home() / "StudioProjects" / "Cmr47"
BRANCH = "refonte-permissions-v2"
CANON = "docs/permissions-v2-canon-et-reprise.md"
REMOTE = "https://github.com/Nanos47300/Cmr47.git"

def git(*args):
    return subprocess.check_output(
        ["git", "-C", str(ROOT), *args],
        encoding="utf-8", stderr=subprocess.DEVNULL,
        stdin=subprocess.DEVNULL, timeout=60,
        creationflags=getattr(subprocess, "CREATE_NO_WINDOW", 0),
        env={**os.environ, "GIT_TERMINAL_PROMPT": "0", "GCM_INTERACTIVE": "Never"}
    ).strip()

def execute(mission):
    mid = mission.get("id")
    if not isinstance(mid, str) or not re.fullmatch(r"TEST-[0-9]+", mid):
        raise ValueError("Invalid mission identifier")
    if mission.get("type") != "cmr47_inventory_v1" or mission.get("instruction") != "Inventory CMR47 permissions V2":
        raise ValueError("Unsupported mission")
    pending = spool.ROOT / (mid + ".json")
    if pending.exists():
        return spool.load(pending)
    report = {"mission_id": mid, "mode": "read_only", "status": "technical_failure"}
    try:
        if git("remote", "get-url", "origin").lower() != REMOTE.lower():
            raise RuntimeError("Unexpected remote")
        ref = "refs/remotes/origin/" + BRANCH
        commit = git("rev-parse", "--verify", ref + "^{commit}")
        canon = git("show", commit + ":" + CANON)
        report.update(status="inventory_complete", revision=commit,
                      canon_present=bool(canon.strip()),
                      working_tree_clean=not bool(git("status", "--porcelain")),
                      current_branch=git("branch", "--show-current"),
                      permissions_files=[p for p in git("ls-tree", "-r", "--name-only", commit).splitlines()
                                         if "permissions_v2" in p or "permissions-v2" in p][:100])
    except Exception as exc:
        report["error_type"] = type(exc).__name__
    spool.enqueue(mid, report)
    return report
