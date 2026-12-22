"""Lapinou persistent report spool V1."""
import json
import re
import os
import tempfile
from pathlib import Path

ROOT = Path.home() / "Lapinou-Workspace" / "pending_reports"

def enqueue(mission_id, report):

    if not re.fullmatch(r"TEST-[0-9]+", mission_id):
        raise ValueError("Invalid mission ID")

    if report.get("mission_id") != mission_id:
        raise ValueError("Mission mismatch")

    ROOT.mkdir(parents=True, exist_ok=True)

    target = ROOT / (mission_id + ".json")

    payload = json.dumps(
        report, ensure_ascii=False,
        indent=2, sort_keys=True
    )

    if target.exists():
        if target.read_text(encoding="utf-8") == payload:
            return target
        raise RuntimeError("Conflicting report")

    fd, temporary = tempfile.mkstemp(
        dir=ROOT, suffix=".tmp"
    )

    try:
        with os.fdopen(fd, "w", encoding="utf-8") as handle:
            handle.write(payload)
            handle.flush()
            os.fsync(handle.fileno())

        os.link(temporary, target)

    finally:
        Path(temporary).unlink(missing_ok=True)

    return target

def pending():
    if not ROOT.exists():
        return []
    return sorted(ROOT.glob("TEST-*.json"))

def load(path):
    if path.parent != ROOT or path.is_symlink():
        raise ValueError("Invalid report path")

    if not re.fullmatch(r"TEST-[0-9]+[.]json", path.name):
        raise ValueError("Invalid report name")

    report = json.loads(path.read_text(encoding="utf-8"))

    if report.get("mission_id") != path.stem:
        raise ValueError("Mission mismatch")

    return report
