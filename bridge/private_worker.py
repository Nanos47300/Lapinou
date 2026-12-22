"""Private exchange pilot: proposal only."""
import json
import re
from pathlib import Path
import exchange
from ollama_probe import request, MODEL

def run():
    for path in exchange.receive():
        mission_id = path.stem

        if not re.fullmatch(r"TEST-[0-9]+", mission_id):
            continue

        target = exchange.ROOT / "outbox" / path.name

        if target.exists():
            print("Already processed:", mission_id)
            continue

        if path.is_symlink() or path.stat().st_size > 4000:
            continue

        mission = json.loads(
            path.read_text(encoding="utf-8-sig")
        )

        instruction = mission.get("instruction")

        if mission.get("id") != mission_id:
            continue

        if mission.get("public_test") is not True:
            continue

        if not isinstance(instruction, str):
            continue

        if not instruction.strip():
            continue

        mission_type = mission.get("type", "proposal")

        if mission_type == "cmr47_inventory_v1":
            import project_inventory
            project_inventory.execute(mission)
            continue

        if mission_type == "programming_test_v2":

            import mission_engine_v2

            mission_engine_v2.execute(mission)
            continue

        if mission_type == "repair_test":

            if mission_id != "TEST-010":
                continue

            if instruction != "Verify repaired TEST-009":
                continue

            import workspace
            import counter_audit
            import repair_engine
            import spool

            pending = spool.ROOT / (mission_id + ".json")

            if pending.exists():
                continue

            previous = (
                workspace.ROOT / "corrections"
                / "TEST-009" / "attempt-003.json"
            )

            correction = json.loads(
                previous.read_text(encoding="utf-8")
            )

            verification = counter_audit.verify(correction)

            report = {
                "mission_id": mission_id,
                "original_mission": "TEST-009",
                "repair_engine_available": True,
                "mode": "existing_correction_verification",
                "status": verification["status"],
                "verification": verification
            }

            spool.enqueue(mission_id, report)
            continue

        if mission_type == "programming_test":

            if mission_id == "TEST-009":
                expected = (
                    "Cree une fonction perimetre_rectangle "
                    "qui refuse les dimensions negatives "
                    "avec ValueError et cinq tests unittest."
                )

                if instruction != expected:
                    continue

                import mission_engine

                mission_engine.execute(mission)
                continue


            if mission_id != "TEST-008":
                continue

            if instruction != "Diagnostic pipeline":
                continue

            import mission_engine
            import spool

            report = {
                "mission_id": mission_id,
                "status": "pipeline_connected",
                "test_only": True,
                "automatic_execution": False
            }

            spool.enqueue(mission_id, report)
            continue

        if mission_type != "proposal":
            print("UNKNOWN MISSION TYPE:", mission_id)
            continue

        print("Processing:", mission_id)

        result = request("/api/generate", {
            "model": MODEL,
            "stream": False,
            "prompt": (
                "Proposition de code fictif uniquement. "
                "Ne demande aucun secret. "
                "Reponds en francais. " + instruction
            ),
            "options": {
                "num_ctx": 4096,
                "num_predict": 512,
                "temperature": 0.1
            }
        })

        response = result.get("response", "")

        if not result.get("done") or not response.strip():
            raise RuntimeError("Incomplete response")

        report = {
            "mission_id": mission_id,
            "model": MODEL,
            "status": "proposal_only",
            "response": response
        }

        exchange.send_report(mission_id, report)
        print("REPORT SENT:", mission_id)

if __name__ == "__main__":
    run()
