"""Private exchange worker with gated project mission routing."""
import json
import re
from pathlib import Path
import exchange
from mission_protocol import valid_id, authorized
from ollama_probe import request, MODEL

def activity(mission_id, phase, mission_type, **details):
    # Telemetry must never interrupt a project mission.
    try:
        _write_activity(mission_id, phase, mission_type, **details)
    except OSError:
        return False
    return True


def _write_activity(mission_id, phase, mission_type, **details):
    import os
    import time
    import tempfile
    root = Path(os.environ["LOCALAPPDATA"]) / "Lapinou" / "bridge-test"
    root.mkdir(parents=True, exist_ok=True)
    data = {"mission_id": mission_id, "phase": phase,
            "mission_type": mission_type, "updated_at": time.time(),
            "pid": os.getpid()}
    for key in ("task", "attempt", "completed", "total"):
        if key in details:
            data[key] = details[key]
    agents = {
        "project_preflight": "Lapinou",
        "workspace": "Lapinou",
        "programming": "Qwen",
        "audit": "Louis",
        "testing": "Bubblewrap",
        "repair": "Benoit",
        "delivery": "Lapinou",
        "planning": "Qwen",
        "task_execution": "Lapinou",
        "plan_finished": "Lapinou",
        "global_audit": "Louis",
        "global_testing": "Bubblewrap",
        "consolidated_delivery": "Lapinou",
        "integration": "Lapinou",
        "retry_wait": "Lapinou",
        "recovery_required": "Lapinou",
        "completed": "Lapinou"
    }

    data["agent"] = agents.get(phase, "Lapinou")
    data["active"] = phase in {
        "project_preflight", "workspace", "programming",
        "audit", "testing", "repair", "delivery",
        "planning", "task_execution", "plan_finished",
        "global_audit", "global_testing",
        "consolidated_delivery", "integration", "task_delivery"
    }

    fd, name = tempfile.mkstemp(dir=root, suffix=".tmp")
    try:
        with os.fdopen(fd, "w", encoding="utf-8") as handle:
            json.dump(data, handle)
        os.replace(name, root / "activity.json")
    finally:
        if os.path.exists(name):
            os.unlink(name)

def tracked_execute(engine, mission):
    mission_id = mission["id"]
    mission_type = mission["type"]
    activity(mission_id, "executing", mission_type)
    try:
        if mission_type == "programming_test_v2":
            engine.execute(mission, progress=lambda phase: activity(mission_id, phase, mission_type))
        else:
            engine.execute(mission)
    except Exception:
        activity(mission_id, "technical_failure", mission_type)
        raise
    else:
        activity(mission_id, "execution_returned", mission_type)

def run():
    for path in exchange.receive():
        mission_id = path.stem

        if not valid_id(mission_id):
            continue

        target = exchange.ROOT / "outbox" / path.name

        if target.exists():
            checkpoint_path = (
                Path.home() / "Lapinou-Workspace"
                / "checkpoints" / (mission_id + ".json")
            )

            rearmed = False

            if checkpoint_path.is_file():
                try:
                    state = json.loads(
                        checkpoint_path.read_text(encoding="utf-8")
                    )
                    previous = json.loads(
                        target.read_text(encoding="utf-8-sig")
                    )
                    rearmed = (
                        state.get("programming_completed") is True
                        and "final_report" not in state
                        and bool(state.get("previous_reports"))
                        and previous.get("status") == "rejected"
                    )
                except (ValueError, OSError):
                    rearmed = False

            if not rearmed:
                print("Already processed:", mission_id)
                continue

        if path.is_symlink() or path.stat().st_size > 4000:
            continue

        try:
            mission = json.loads(
                path.read_text(encoding="utf-8-sig")
            )
        except (ValueError, OSError):
            print("INVALID MISSION FILE:", mission_id)
            continue

        if not isinstance(mission, dict):
            continue

        instruction = mission.get("instruction")

        if mission.get("id") != mission_id:
            continue

        if not authorized(mission, mission_id):
            continue

        if not isinstance(instruction, str):
            continue

        if not instruction.strip():
            continue

        mission_type = mission.get("type", "proposal")

        if mission_type == "project_development_v1":
            import os
            import sys
            import spool

            pending = spool.ROOT / (mission_id + ".json")
            if pending.exists():
                continue
            activity(mission_id, "project_preflight", mission_type)
            try:
                # The worker is launched as a script; package imports need its parent.
                parent = str(Path(__file__).resolve().parent.parent)
                if parent not in sys.path:
                    sys.path.insert(0, parent)
                from bridge import project_recovery
                if not project_recovery.ready(mission):
                    from bridge.project_checkpoint import Checkpoint
                    state = Checkpoint(mission).data
                    phase = (
                        "recovery_required"
                        if state.get("technical_failures", 0) >= project_recovery.MAX_FAILURES
                        else "retry_wait"
                    )
                    activity(mission_id, phase, mission_type)
                    continue

                from bridge.project_registry import get
                get(mission.get("project"))
                if os.environ.get("LAPINOU_PROJECT_EXECUTION") != "1":
                    raise PermissionError("Project execution not locally enabled")
                # Fail closed until the real agent adapters and execution isolation
                # have been installed and validated.
                from bridge.project_adapters import build_adapters, generate
                from bridge.project_engine import execute
                from bridge.project_checkpoint import Checkpoint
                from bridge.project_decomposed_engine import execute_decomposed
                from bridge.project_finalization import finalize_mission

                adapters = build_adapters()
                checkpoint = Checkpoint(mission)

                current = {}

                def progress(event):
                    stage = event["stage"]
                    if stage == "task_execution":
                        summary = event["summary"]
                        current.update(task=event["task"], attempt=event["attempt"],
                                       completed=summary["completed"], total=summary["total"])
                    elif stage == "plan_finished":
                        current.clear()
                    if current and stage in {"delivery", "completed", "no_changes", "rejected"}:
                        stage = "task_" + stage
                    activity(mission_id, stage, mission_type, **current)

                mode = checkpoint.data.get("dispatch_mode")

                if mode is None:
                    legacy = (
                        "base" in checkpoint.data
                        or "programming_completed" in checkpoint.data
                        or "execution_mode" in checkpoint.data
                        or "technical_failures" in checkpoint.data
                        or "final_report" in checkpoint.data
                    )

                    if "integration_origin" in checkpoint.data:
                        mode = "decomposed"
                    elif legacy:
                        mode = "classic"
                    elif os.environ.get(
                        "LAPINOU_DECOMPOSED_EXECUTION"
                    ) == "1":
                        mode = "decomposed"
                    else:
                        mode = "classic"

                    checkpoint.data["dispatch_mode"] = mode
                    checkpoint.save()

                if mode == "classic":
                    report = execute(
                        mission,
                        **adapters,
                        progress=progress
                    )

                elif mode == "decomposed":
                    activity(
                        mission_id,
                        "planning",
                        mission_type
                    )

                    execute_decomposed(
                        mission,
                        generate=generate,
                        adapters=adapters,
                        progress=progress
                    )

                    report = finalize_mission(
                        mission,
                        runner=adapters["runner"],
                        progress=progress,
                        allow_delivery=False
                    )

                else:
                    raise RuntimeError("Unknown dispatch mode")

                activity(
                    mission_id,
                    report["status"] if mode == "decomposed" else "execution_returned",
                    mission_type
                )
            except Exception as exc:
                report = {"status": "blocked", "error_type": type(exc).__name__}
                import subprocess
                import traceback
                if isinstance(exc, subprocess.CalledProcessError):
                    report["returncode"] = exc.returncode
                # Record code locations only: never export command arguments or secrets.
                report["failure_frames"] = [
                    {"file": Path(frame.filename).name, "line": frame.lineno,
                     "function": frame.name}
                    for frame in traceback.extract_tb(exc.__traceback__)[-8:]
                ]
                activity(mission_id, "project_blocked", mission_type)
            if report.get("status") == "blocked":
                try:
                    recovery = project_recovery.failure(
                        mission,
                        report.get("error_type", "InfrastructureError"),
                        report.get("failure_frames", [])
                    )
                    activity(
                        mission_id,
                        "recovery_required" if recovery["exhausted"]
                        else "retry_wait",
                        mission_type
                    )
                except Exception as recovery_error:
                    print("RECOVERY ERROR:", type(recovery_error).__name__)

                continue

            report["mission_id"] = mission_id
            spool.enqueue(mission_id, report)
            project_recovery.recovered(mission)
            continue

        if mission_type == "cmr47_inventory_v1":
            import project_inventory
            tracked_execute(project_inventory, mission)
            continue

        if mission_type == "programming_test_v2":

            import mission_engine_v2

            tracked_execute(mission_engine_v2, mission)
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
