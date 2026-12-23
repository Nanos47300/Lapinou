"""Isolated Git workspace for CMR47 development missions."""
import re
import subprocess
from pathlib import Path

REPO = Path.home() / "StudioProjects" / "Cmr47"
BASE = "origin/refonte-permissions-v2"

def git(root, *args):
    return subprocess.run(
        ["git", "-C", str(root), *args], check=True,
        capture_output=True, text=True, encoding="utf-8",
        errors="replace", timeout=120
    ).stdout.strip()

def prepare(mission_id):
    if not re.fullmatch(r"TEST-[0-9]+", mission_id):
        raise ValueError("Invalid mission identifier")
    if not (REPO / ".git").exists():
        raise RuntimeError("CMR47 repository missing")
    remote = git(REPO, "remote", "get-url", "origin")
    if remote not in (
        "https://github.com/Nanos47300/Cmr47.git",
        "https://github.com/Nanos47300/Cmr47",
        "git@github.com:Nanos47300/Cmr47.git",
    ):
        raise RuntimeError("Unexpected repository origin")
    git(REPO, "fetch", "origin", "refonte-permissions-v2")
    base = git(REPO, "rev-parse", BASE)
    root = Path.home() / "Lapinou-Missions" / mission_id
    if root.exists():
        raise RuntimeError("Mission workspace already exists")
    root.parent.mkdir(parents=True, exist_ok=True)
    git(REPO, "worktree", "add", "-b",
        "lapinou/" + mission_id, str(root), base)
    return root, base
