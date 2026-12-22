"""Lapinou automatic repair orchestration V1."""

import json
import uuid
import re
from datetime import datetime, timezone

import workspace
import louis
import benoit
import counter_audit

MAX_ATTEMPTS = 3

def save(folder, filename, report):

    folder.mkdir(parents=True, exist_ok=True)

    target = folder / filename

    with target.open("x", encoding="utf-8") as handle:
        json.dump(report, handle, indent=2)

    return target

def _execute(mission_id):

    if not re.fullmatch(r"TEST-[0-9]+", mission_id):
        raise ValueError("Invalid mission ID")

    run_id = uuid.uuid4().hex

    folder = (
        workspace.ROOT / "corrections"
        / mission_id / ("repair-" + run_id)
    )

    folder.mkdir(parents=True, exist_ok=False)

    report = {
        "mission_id": mission_id,
        "run_id": run_id,
        "engine_version": "1.0",
        "timestamp": datetime.now(timezone.utc).isoformat(),
        "max_attempts": MAX_ATTEMPTS,
        "attempts": [],
        "status": "diagnosing",
        "diagnostic": None,
        "final_audit": None
    }

    try:
        diagnostic = louis.diagnose(mission_id)

        report["diagnostic"] = diagnostic

        save(folder, "diagnostic.json", diagnostic)

        if diagnostic["verdict"] == "both_passed":
            report["status"] = "no_repair_required"

        elif diagnostic["verdict"] != "generated_tests_require_review":
            report["status"] = "manual_review_required"

        else:

            report["status"] = "attempts_exhausted"

            for number in range(1, MAX_ATTEMPTS + 1):

                attempt = {
                    "number": number,
                    "correction": None,
                    "counter_audit": None,
                    "status": "started"
                }

                save(
                    folder,
                    f"attempt-{number:03d}-started.json",
                    attempt
                )

                try:
                    correction = benoit.correct(diagnostic)

                    attempt["correction"] = correction
                    attempt["status"] = correction["status"]

                    if correction["status"] == "candidate_passed":

                        verification = counter_audit.verify(
                            correction
                        )

                        attempt["counter_audit"] = verification

                        if verification["status"] == "validated":

                            attempt["status"] = "validated"

                            report["final_audit"] = verification
                            report["status"] = "validated"

                        else:
                            attempt["status"] = "counter_audit_rejected"

                except Exception as error:

                    attempt["status"] = "error"
                    attempt["error"] = type(error).__name__

                report["attempts"].append(attempt)

                save(
                    folder,
                    f"attempt-{number:03d}.json",
                    attempt
                )

                if report["status"] == "validated":
                    break

    except Exception as error:

        report["status"] = "engine_failed"
        report["error"] = type(error).__name__

    save(folder, "final-report.json", report)

    return report


def execute(mission_id):

    if not re.fullmatch(r"TEST-[0-9]+", mission_id):
        raise ValueError("Invalid mission ID")

    root = workspace.ROOT / "repair_registry"
    root.mkdir(parents=True, exist_ok=True)

    marker = root / (mission_id + ".started")
    completed = root / (mission_id + ".json")

    if completed.exists():

        report = json.loads(
            completed.read_text(encoding="utf-8")
        )

        if report.get("mission_id") != mission_id:
            raise RuntimeError("Registry integrity failure")

        return report

    try:
        with marker.open("x", encoding="utf-8") as handle:
            handle.write(
                datetime.now(timezone.utc).isoformat()
            )

    except FileExistsError:
        raise RuntimeError(
            "Repair already started: manual review required"
        )

    report = _execute(mission_id)

    save(root, completed.name, report)

    return report
