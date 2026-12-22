"""Lapinou programming mission engine V1."""
import json
import re
import pipeline
import workspace
import spool

def execute(mission):

    mission_id = mission.get("id")

    if not isinstance(mission_id, str):
        raise ValueError("Invalid mission ID")

    if not re.fullmatch(r"TEST-[0-9]+", mission_id):
        raise ValueError("Invalid mission ID")

    if mission.get("public_test") is not True:
        raise ValueError("Only test missions allowed")

    if mission.get("type") != "programming_test":
        raise ValueError("Invalid mission type")

    instruction = mission.get("instruction")

    if not isinstance(instruction, str):
        raise ValueError("Invalid instruction")

    if not instruction.strip() or len(instruction) > 4000:
        raise ValueError("Invalid instruction length")

    pending = spool.ROOT / (mission_id + ".json")

    if pending.exists():
        return spool.load(pending)

    history = workspace.ROOT / "reports" / mission_id

    if history.exists():

        reports = sorted(history.glob("*.json"))

        if len(reports) != 1:
            raise RuntimeError("Ambiguous mission history")

        report = json.loads(
            reports[0].read_text(encoding="utf-8-sig")
        )

        if report.get("mission_id") != mission_id:
            raise RuntimeError("Mission history mismatch")

        spool.enqueue(mission_id, report)

        return report

    if (workspace.SANDBOX / mission_id).exists():
        raise RuntimeError("Interrupted mission requires review")

    report = pipeline.execute(mission_id, instruction)

    spool.enqueue(mission_id, report)

    return report
