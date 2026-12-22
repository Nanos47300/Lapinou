"""Lapinou private exchange transport."""
import os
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
    return True

if __name__ == "__main__":
    check()
    print("EXCHANGE CONNECTION OK")
