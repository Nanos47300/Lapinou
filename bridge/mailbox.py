"""Poll the dedicated Git branch. Only generate proposals, never execute them."""
import json
import re
import subprocess
import sys
import time
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
REF = "refs/remotes/origin/passerelle-ollama-v1"
BRANCH = "passerelle-ollama-v1"

def git(*args):
    return subprocess.check_output(["git", "-C", str(ROOT), *args], text=True, encoding="utf-8").strip()

def poll():
    git("fetch", "origin", BRANCH)
    for path in git("ls-tree", "-r", "--name-only", REF, "--", "bridge/inbox").splitlines():
        if not re.fullmatch(r"bridge/inbox/TEST-[0-9]+\.json", path):
            continue
        name = Path(path).stem
        report = "bridge/outbox/" + name + ".json"
        if report in git("ls-tree", "-r", "--name-only", REF, "--", report).splitlines():
            continue
        if git("branch", "--show-current") != BRANCH:
            raise RuntimeError("Wrong branch")
        git("merge", "--ff-only", REF)
        mission = json.loads(git("show", REF + ":" + path))
        if mission.get("id") != name or mission.get("public_test") is not True:
            continue
        target = ROOT / report
        target.parent.mkdir(parents=True, exist_ok=True)
        if not target.exists():
            subprocess.run([sys.executable, str(ROOT / "bridge/mission.py"), str(ROOT / path), "--report", str(target)], check=True)
        git("add", "--", report)
        git("commit", "--only", "-m", "Report " + name, "--", report)
        git("push", "origin", "HEAD:refs/heads/" + BRANCH)
        print("Published", name, flush=True)

if __name__ == "__main__":
    print("Public test mailbox started. Ctrl+C to stop.", flush=True)
    while True:
        try:
            poll()
        except Exception as exc:
            print("Stopped:", exc, flush=True)
            sys.exit(1)
        time.sleep(30)
