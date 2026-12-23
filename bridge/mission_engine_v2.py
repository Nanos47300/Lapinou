"""Private programming mission engine V2."""

import json
import re

import workspace
import specifications
import programmer
import repair_engine_v2
import spool


def execute(mission, progress=None):

    mission_id = mission.get("id")

    if not isinstance(mission_id, str):
        raise ValueError("Invalid mission identifier")

    if not re.fullmatch(r"TEST-[0-9]+", mission_id):
        raise ValueError("Invalid mission identifier")

    if mission.get("type") != "programming_test_v2":
        raise ValueError("Invalid mission type")

    if mission.get("public_test") is not True:
        raise ValueError("Only test missions allowed")

    instruction = mission.get("instruction")

    if not isinstance(instruction, str):
        raise ValueError("Invalid instruction")

    if not instruction.strip() or len(instruction) > 4000:
        raise ValueError("Invalid instruction length")

    spec = specifications.validate(
        mission.get("specification")
    )

    if spec["mission_id"] != mission_id:
        raise ValueError("Specification mission mismatch")

    digest = specifications.digest(spec)

    pending = spool.ROOT / (mission_id + ".json")

    if pending.exists():

        report = spool.load(pending)

        if report.get("specification_sha256") != digest:
            raise RuntimeError("Pending mission mismatch")

        return report

    root = workspace.ROOT / "specifications"
    root.mkdir(parents=True, exist_ok=True)

    path = root / (mission_id + ".json")

    if root.is_symlink() or path.is_symlink():
        raise RuntimeError("Unexpected specification location")

    if path.exists():
        raise RuntimeError("Existing mission requires review")

    if (workspace.SANDBOX / mission_id).exists():
        raise RuntimeError("Existing workspace requires review")

    with path.open("x", encoding="utf-8") as file:
        json.dump(spec, file, ensure_ascii=True)

    report = {
        "mission_id": mission_id,
        "engine_version": "2.0",
        "specification_sha256": digest,
        "status": "technical_failure"
    }

    try:

        if progress is not None:
            progress("generating")
        programmer.generate(
            mission_id,
            instruction + "\nSpecification:\n" +
            json.dumps(spec, ensure_ascii=True)
        )

        result = repair_engine_v2.execute(mission_id, progress=progress)

        report["status"] = result["status"]
        report["attempt_count"] = len(result["attempts"])
        report["candidate_mission"] = result.get(
            "candidate_mission"
        )
        report["reason"] = result.get("reason")

        if result["status"] in (
            "validated_without_repair",
            "validated_after_repair"
        ):

            candidate = (
                workspace.SANDBOX /
                result["candidate_mission"]
            )

            report["files"] = {
                name: (candidate / name).read_text(
                    encoding="utf-8-sig"
                )
                for name in ("main.py", "test_main.py")
            }

    except Exception as error:

        report["status"] = "technical_failure"
        report["error_type"] = type(error).__name__

    spool.enqueue(mission_id, report)

    return report
