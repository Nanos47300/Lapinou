"""Lapinou persistent report spool V1."""
import json
from mission_protocol import valid_id, valid_filename
import re
import os
import tempfile
from pathlib import Path

ROOT = Path.home() / "Lapinou-Workspace" / "pending_reports"

def enqueue(mission_id, report):

    if not valid_id(mission_id):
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

        try:
            if os.name == "nt":
                # Atomic, same directory, never overwrite a pending report.
                os.rename(temporary, target)
            else:
                os.link(temporary, target)
        except FileExistsError:
            if target.read_text(encoding="utf-8") != payload:
                raise RuntimeError("Conflicting report")

    finally:
        Path(temporary).unlink(missing_ok=True)

    return target

def pending():
    if not ROOT.exists():
        return []
    return sorted(p for p in ROOT.glob("*.json") if valid_filename(p.name))

def load(path):
    if path.parent != ROOT or path.is_symlink():
        raise ValueError("Invalid report path")

    if not valid_filename(path.name):
        raise ValueError("Invalid report name")

    report = json.loads(path.read_text(encoding="utf-8"))

    if report.get("mission_id") != path.stem:
        raise ValueError("Mission mismatch")

    return report
