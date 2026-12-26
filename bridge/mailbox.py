"""Windows public-test mailbox. No generated code is executed."""
import json
import logging
from logging.handlers import RotatingFileHandler
import msvcrt
import os
import re
import subprocess
import sys
import time
from pathlib import Path
from ollama_probe import request, MODEL
import private_worker
import agent_activity
import delivery

ROOT = Path(os.environ["LOCALAPPDATA"]) / "Lapinou" / "Messagerie" / "Public"
BRANCH = "developpement-autonome-v4.12"
REF = "refs/remotes/origin/" + BRANCH
STATE = Path(os.environ["LOCALAPPDATA"]) / "Lapinou" / "bridge-test"
STATE.mkdir(parents=True, exist_ok=True)
URL = "https://github.com/Nanos47300/Lapinou.git"

def git(*args):
    return subprocess.check_output(["git", "-C", str(ROOT), *args],
        encoding="utf-8", stderr=subprocess.STDOUT, timeout=90,
        creationflags=subprocess.CREATE_NO_WINDOW, stdin=subprocess.DEVNULL,
        env={**os.environ, "GIT_TERMINAL_PROMPT": "0", "GCM_INTERACTIVE": "Never"}).strip()

def write_status(phase, delay=0, error=None):
    """Local heartbeat without mission content or credentials."""
    target = STATE / "status.json"
    temp = target.with_suffix(".tmp")
    temp.write_text(json.dumps({"phase": phase, "pid": os.getpid(),
        "updated_at": time.time(), "retry_seconds": delay,
        "error": error}), encoding="utf-8")
    temp.replace(target)

def poll():
    if git("branch", "--show-current") != BRANCH or git("remote", "get-url", "origin") != URL:
        raise RuntimeError("Unexpected branch or remote")
    git("fetch", "origin", "refs/heads/" + BRANCH + ":" + REF)
    # Never merge remote executable code automatically. Require manual update.
    if git("rev-list", "--count", REF + "..HEAD") != "0":
        raise RuntimeError("Local commits pending: inspect and push manually")
    for path in git("ls-tree", "-r", "--name-only", REF, "--", "bridge/inbox").splitlines():
        if not re.fullmatch(r"bridge/inbox/TEST-[0-9]+\.json", path):
            continue
        name = Path(path).stem
        report = "bridge/outbox/" + name + ".json"
        if git("ls-tree", "-r", "--name-only", REF, "--", report):
            continue
        raw = git("show", REF + ":" + path)
        if len(raw) > 4000:
            continue
        mission = json.loads(raw)
        instruction = mission.get("instruction")
        if mission.get("id") != name or mission.get("public_test") is not True or not isinstance(instruction, str) or not instruction.strip():
            continue
        # Public input is untrusted; no local files, tools or secrets are provided.
        cache = STATE / (name + ".json")
        if cache.exists():
            saved = json.loads(cache.read_text(encoding="utf-8"))
            if saved["input"] != raw:
                raise RuntimeError("Mission changed after processing")
        else:
            write_status("generating")
            private_worker.activity(name, "generating", "public_test")
            result = request("/api/generate", {"model": MODEL, "stream": False,
                "prompt": "Proposition de code fictif uniquement, en francais. " + instruction,
                "options": {"num_ctx": 4096, "num_predict": 512, "temperature": 0.1}})
            if not result.get("done") or not result.get("response", "").strip():
                raise RuntimeError("Incomplete response")
            saved = {"input": raw, "report": {"mission_id": name, "model": MODEL,
                "status": "proposal_only", "response": result["response"]}}
            temp = cache.with_suffix(".tmp")
            temp.write_text(json.dumps(saved, ensure_ascii=False), encoding="utf-8")
            temp.replace(cache)
            private_worker.activity(name, "proposal_ready", "public_test")
        # Keep reports local until manually reviewed; public repo is not a trusted channel.
            logging.info("Report ready for review: %s", cache)
            if sys.stdout is not None:
                print("Report ready for review:", cache, flush=True)

def main():
    lock = (STATE / "instance.lock").open("a+b")
    lock.seek(0)
    try:
        msvcrt.locking(lock.fileno(), msvcrt.LK_NBLCK, 1)
    except OSError:
        if sys.stdout is not None:
            print("Already running")
        lock.close()
        return
    logging.basicConfig(level=logging.INFO, handlers=[RotatingFileHandler(
        STATE / "bridge.log", maxBytes=500000, backupCount=2, encoding="utf-8")],
        format="%(asctime)s %(levelname)s %(message)s")
    logging.info("Mailbox started")
    delay = 30
    last_error = None
    try:
        while True:
            try:
                write_status("polling")
                try:
                    poll()
                except Exception as exc:
                    # Public test failures must not prevent private mission processing.
                    agent_activity.close_on_failure()
                    logging.warning("Public mailbox failed: %s", type(exc).__name__)
                write_status("report_delivery")
                delivery.deliver_pending()

                write_status("private_exchange")
                private_worker.run()
                if last_error is not None:
                    logging.info("Mailbox recovered")
                last_error = None
                delay = 30
                write_status("waiting", delay)
            except Exception as exc:
                agent_activity.close_on_failure()
                error = type(exc).__name__
                if isinstance(exc, RuntimeError) and str(exc) in {"Unexpected branch or remote", "Local commits pending: inspect and push manually", "Exchange directory missing", "Unexpected remote", "Unexpected branch", "Exchange working tree not clean", "Unexpected pending commit", "Divergent exchange history", "SECURITY: Repository not private", "Incomplete response", "Mission changed after processing", "Report already exists"}:
                    error += ": " + str(exc)
                if error != last_error:
                    logging.warning("Retry: %s", error)
                last_error = error
                delay = min(delay * 2, 300)
                write_status("retrying", delay, error)
            time.sleep(delay)
    except KeyboardInterrupt:
        pass
    finally:
        try:
            write_status("stopped")
        finally:
            lock.close()

if __name__ == "__main__":
    main()
