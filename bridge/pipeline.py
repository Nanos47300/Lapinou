"""Lapinou programming pipeline V1."""
import json
import hashlib
import time
import re
from datetime import datetime, timezone

import workspace
import programmer
import runner
import static_audit

def execute(mission_id, instruction):

    if not re.fullmatch(r"TEST-[0-9]+", mission_id):
        raise ValueError("Invalid mission ID")

    if not isinstance(instruction, str):
        raise ValueError("Invalid instruction")

    if not instruction.strip() or len(instruction) > 4000:
        raise ValueError("Invalid instruction length")

    start = time.monotonic()

    report = {
        "mission_id": mission_id,
        "pipeline_version": "1.1",
        "timestamp": datetime.now(timezone.utc).isoformat(),
        "status": "started",
        "files": [],
        "sha256": {},
        "tests": None,
        "error": None
    }

    try:
        report["status"] = "programming"

        programmer.generate(mission_id, instruction)

        folder = workspace.SANDBOX / mission_id

        for name in ("main.py", "test_main.py"):
            target = folder / name
            report["files"].append(name)
            report["sha256"][name] = hashlib.sha256(
                target.read_bytes()
            ).hexdigest()

        report["status"] = "auditing"
        report["audit"] = static_audit.audit(mission_id)

        if report["audit"]["status"] != "passed":
            raise RuntimeError("Static audit rejected source")

        report["status"] = "testing"

        result = runner.run_tests(mission_id)

        report["tests"] = {
            "success": result["success"],
            "exit_code": result["exit_code"],
            "stdout": result["stdout"][:8000],
            "stderr": result["stderr"][:8000]
        }

        report["status"] = (
            "tests_passed" if result["success"]
            else "tests_failed"
        )

    except Exception as error:
        report["status"] = "failed"
        report["error"] = type(error).__name__

    report["duration_seconds"] = round(
        time.monotonic() - start, 3
    )

    folder = workspace.ROOT / "reports" / mission_id
    folder.mkdir(parents=True, exist_ok=True)

    target = folder / (
        datetime.now(timezone.utc).strftime("%Y%m%d-%H%M%S-%f")
        + ".json"
    )

    with target.open("x", encoding="utf-8") as handle:
        json.dump(report, handle, indent=2)

    return report
