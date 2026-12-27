"""Private exchange worker with gated project mission routing."""
import json
import re
from pathlib import Path
import exchange
from mission_protocol import valid_id, authorized
from ollama_probe import request, MODEL

from agent_activity import activity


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

def process_project(mission, pending, target):
    import os
    import spool
    mission_id = mission["id"]
    mission_type = mission["type"]
    current = {}
    try:
        from bridge import project_recovery
        from bridge import project_node, project_runner, project_resume
        from bridge.project_checkpoint import Checkpoint, PauseRequested, check_pause, pause_requested
        checkpoint = Checkpoint(mission)
        state = checkpoint.data
        if pause_requested(mission_id) and not state.get("manual_pause"):
            checkpoint.update("recovery_required", manual_pause=True,
                              technical_failures=state.get("technical_failures", 0))
        if state.get("manual_pause") or project_recovery.requires_intervention(state):
            # A crash during the final request can leave the reserve on disk
            # without a corresponding failure event. Keep this pause resumable.
            if (not state.get("manual_pause") and project_recovery.planning_exhausted(state)
                    and state.get("stage") != "recovery_required"):
                project_recovery.failure(mission, "PlanningError")
                state = Checkpoint(mission).data
            marker = project_resume.cp.ROOT.parent / (mission_id + ".resume")
            if marker.is_file():
                activity(mission_id, "project_preflight", mission_type)
            if not project_resume.consume(mission, pending, target):
                phase = "manual_pause" if state.get("manual_pause") else "recovery_required"
                activity(mission_id, phase, mission_type, planning_issue=state.get("planning_issue"))
                return
        check_pause(mission_id)
        if not project_recovery.ready(mission):
            state = Checkpoint(mission).data
            phase = (
                "recovery_required"
                if project_recovery.requires_intervention(state)
                else "retry_wait"
            )
            activity(mission_id, phase, mission_type, planning_issue=state.get("planning_issue"))
            return

        activity(mission_id, "project_preflight", mission_type)
        from bridge.project_registry import get
        project = get(mission.get("project"))
        if project.id == "cmr47":
            if (not project_node.approved(project)
                    or project_runner.profile(project) != project_node.PROFILE):
                raise PermissionError("Local CMR47 test approval required")
            project_node.ENABLED.set(True)
        if os.environ.get("LAPINOU_PROJECT_EXECUTION") != "1":
            raise PermissionError("Project execution not locally enabled")
        from bridge.project_adapters import build_adapters, generate_plan
        from bridge.project_engine import execute
        from bridge.project_decomposed_engine import execute_decomposed
        from bridge.project_finalization import finalize_mission

        adapters = build_adapters()
        checkpoint = Checkpoint(mission)

        def progress(event):
            stage = event["stage"]
            if stage == "planning":
                activity(mission_id, stage, mission_type, attempt=event["attempt"])
                return
            if stage == "task_execution":
                summary = event["summary"]
                current.update(task=event["task"], attempt=event["attempt"],
                               completed=summary["completed"], total=summary["total"])
            elif stage == "plan_finished":
                current.clear()
                summary = event["summary"]
                current.update(completed=summary["completed"], total=summary["total"])
            if "task" in current and stage in {"delivery", "completed", "no_changes", "rejected"}:
                stage = "task_" + stage
            activity(mission_id, stage, mission_type, **current)

        mode = checkpoint.data.get("dispatch_mode")

        if mode is None:
            legacy = (
                "base" in checkpoint.data
                or "programming_completed" in checkpoint.data
                or "execution_mode" in checkpoint.data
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
            if project_node.ENABLED.get():
                raise PermissionError("Node profile requires local integration")
            report = execute(
                mission,
                **adapters,
                progress=progress
            )

        elif mode == "decomposed":
            execute_decomposed(
                mission,
                generate=generate_plan,
                adapters=adapters,
                progress=progress
            )

            check_pause(mission_id)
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
            mission_type, **current
        )
    except PauseRequested:
        checkpoint = Checkpoint(mission)
        checkpoint.update("recovery_required", manual_pause=True,
                          technical_failures=checkpoint.data.get("technical_failures", 0))
        activity(mission_id, "manual_pause", mission_type, **current)
        return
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
        from bridge.project_decomposition import PlanningError
        if isinstance(exc, PlanningError):
            current.update(planning_issue=str(exc))
        activity(mission_id, "project_blocked", mission_type, **current)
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
                mission_type, **current
            )
        except Exception as recovery_error:
            print("RECOVERY ERROR:", type(recovery_error).__name__)

        return

    report["mission_id"] = mission_id
    spool.enqueue(mission_id, report)
    project_recovery.recovered(mission)
    return


def run():
    for path in exchange.receive():
        mission_id = path.stem

        if not valid_id(mission_id):
            continue

        target = exchange.ROOT / "outbox" / path.name
        rearmed = False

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
            import spool

            pending = spool.ROOT / (mission_id + ".json")
            if pending.exists():
                continue
            import sys
            parent = str(Path(__file__).resolve().parent.parent)
            if parent not in sys.path:
                sys.path.insert(0, parent)
            from bridge.project_resume import exclusive
            with exclusive(mission_id) as acquired:
                if acquired and not pending.exists() and (rearmed or not target.exists()):
                    process_project(mission, pending, target)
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

        activity(mission_id, "generating", mission_type)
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

        activity(mission_id, "report_sending", mission_type)
        exchange.send_report(mission_id, report)
        activity(mission_id, "report_sent", mission_type)
        print("REPORT SENT:", mission_id)

if __name__ == "__main__":
    run()
