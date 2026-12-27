"""Local, single-writer telemetry. Never persist mission text or agent output."""
import json
import os
import re
import tempfile
import time
from pathlib import Path

LIMIT = 300
AGENTS = {
    "Qwen": ("planning", "programming", "generating"),
    "Louis": ("audit", "global_audit", "louis_audit", "counter_audit"),
    "Benoit": ("repair", "benoit_correction"),
    "Bubblewrap": ("testing", "global_testing"),
    "Livreur": ("task_delivery", "delivery", "consolidated_delivery",
                "report_sending", "report_sent", "report_pending"),
}
OWNER = {phase: agent for agent, phases in AGENTS.items() for phase in phases}
ACTIVE = (set(OWNER) - {"report_sent", "report_pending"}) | {
    "project_preflight", "workspace", "task_execution", "integration",
    "executing", "plan_finished",
}


def _save(path, value):
    fd, name = tempfile.mkstemp(dir=path.parent, suffix=".tmp")
    try:
        with os.fdopen(fd, "w", encoding="utf-8") as handle:
            json.dump(value, handle, separators=(",", ":"), allow_nan=False)
        os.replace(name, path)
    finally:
        Path(name).unlink(missing_ok=True)


def _append(path, event):
    try:
        items = json.loads(path.read_text(encoding="utf-8"))["events"]
        if not isinstance(items, list):
            items = []
    except (OSError, ValueError, TypeError, KeyError):
        items = []
    if items and isinstance(items[-1], dict):
        last = items[-1]
        if last.get("active") and last.get("ended_at") is None:
            if last.get("pid") == event["pid"] and last.get("session") == SESSION:
                last["ended_at"] = max(last["updated_at"], event["updated_at"])
            else:
                last["interrupted"] = True  # Never invent a stop time after a crash.
        elif (event["phase"] in ("retry_wait", "recovery_required", "manual_pause")
              and last.get("mission_id") == event["mission_id"]
              and last.get("phase") == event["phase"]):
            return
    items.append(event)
    _save(path, {"events": items[-LIMIT:]})


SESSION = str(time.time_ns())
_running = None


def close_on_failure():
    if _running:
        activity(_running["mission_id"], "technical_failure", _running["mission_type"])


def activity(mission_id, phase, mission_type, **details):
    global _running
    try:
        if not re.fullmatch(r"(TEST|MISSION)-[0-9]{1,32}", mission_id):
            return False
        if not re.fullmatch(r"[a-z0-9_]{1,64}", phase):
            return False
        root = Path(os.environ["LOCALAPPDATA"]) / "Lapinou" / "bridge-test"
        root.mkdir(parents=True, exist_ok=True)
        now = time.time()
        active = phase in ACTIVE
        event = dict(mission_id=mission_id, phase=phase, updated_at=now,
                     ended_at=None if active else now, pid=os.getpid(),
                     session=SESSION, agent=OWNER.get(phase, "Lapinou"), active=active)
        for key in ("attempt", "completed", "total"):
            if type(details.get(key)) is int and 0 <= details[key] <= 999999:
                event[key] = details[key]
        if details.get("planning_issue") in ("timeout", "truncated", "model", "connection",
                                             "format", "size", "size_tasks", "size_instruction", "size_reason", "setup", "chain", "dependency",
                                             "interrupted", "budget"):
            event["planning_issue"] = details["planning_issue"]
        if re.fullmatch(r"[a-zA-Z0-9_-]{1,40}", str(details.get("task", ""))):
            event["task"] = str(details["task"])
        if re.fullmatch(r"[a-z0-9_]{1,64}", mission_type):
            event["mission_type"] = mission_type
        else:
            event["mission_type"] = "unknown"
        _running = event if active else None
        try:
            _save(root / "activity.json", event)
        finally:
            _append(root / "agent-history.json", event)
        return True
    except Exception:
        # A locked file, missing profile or damaged history must never stop work.
        return False
