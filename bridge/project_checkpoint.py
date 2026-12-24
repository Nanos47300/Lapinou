
import json
import hashlib
import os
import tempfile
import time
import re
from pathlib import Path

ROOT = Path.home() / "Lapinou-Workspace" / "checkpoints"

AGENTS = {
    "workspace": "Lapinou",
    "programming": "Qwen",
    "audit": "Louis",
    "testing": "Bubblewrap",
    "repair": "Benoit",
    "delivery": "Lapinou",
    "completed": "Lapinou",
    "project_blocked": "Lapinou",
    "rejected": "Lapinou",
    "no_changes": "Lapinou"
}


class Checkpoint:
    def __init__(self, mission):
        mission_id = mission["id"]

        if not re.fullmatch(r"[A-Za-z0-9_-]{1,80}", mission_id):
            raise ValueError("Invalid mission identifier")

        ROOT.mkdir(parents=True, exist_ok=True)

        self.path = ROOT / (mission_id + ".json")

        digest = hashlib.sha256(
            json.dumps(
                mission, sort_keys=True,
                ensure_ascii=False
            ).encode("utf-8")
        ).hexdigest()

        if self.path.exists():
            self.data = json.loads(
                self.path.read_text(encoding="utf-8")
            )

            if self.data["digest"] != digest:
                raise RuntimeError("Mission integrity failure")
        else:
            self.data = {
                "mission_id": mission_id,
                "digest": digest,
                "created_at": time.time(),
                "stage": "received",
                "agent": "Lapinou",
                "attempt": 0,
                "history": []
            }
            self.save()

    def save(self):
        fd, temporary = tempfile.mkstemp(
            dir=ROOT, suffix=".tmp"
        )

        try:
            with os.fdopen(fd, "w", encoding="utf-8") as handle:
                json.dump(
                    self.data, handle,
                    ensure_ascii=False, indent=2
                )
                handle.flush()
                os.fsync(handle.fileno())

            os.replace(temporary, self.path)

        finally:
            Path(temporary).unlink(missing_ok=True)

    def update(self, stage, **details):
        event = {
            "stage": stage,
            "agent": AGENTS.get(stage, "Lapinou"),
            "timestamp": time.time(),
            **details
        }

        self.data.update(event)
        self.data["history"].append(event)
        self.save()

    def complete_step(self, stage, result=None):
        self.data["last_completed"] = stage
        self.data["last_result"] = result
        self.save()

    def snapshot(self):
        return json.loads(json.dumps(self.data))
