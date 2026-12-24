"""Orchestrate authorized project missions with injected agent adapters."""
import re
from .project_checkpoint import Checkpoint
from .project_registry import get
from .project_workspace import workspace, git

def execute(mission, *, programmer, auditor, repairer, runner, delivery,
            progress=None, registry_path=None, max_repairs=2):
    if not isinstance(mission, dict) or mission.get("type") != "project_development_v1":
        raise ValueError("Unsupported project mission")
    mission_id = mission.get("id")
    instruction = mission.get("instruction")
    if not isinstance(mission_id, str) or not re.fullmatch(r"[A-Za-z0-9_-]{1,80}", mission_id):
        raise ValueError("Invalid mission identifier")
    if not isinstance(instruction, str) or not instruction.strip() or len(instruction) > 16000:
        raise ValueError("Invalid instruction")
    if type(max_repairs) is not int or not 0 <= max_repairs <= 5:
        raise ValueError("Invalid repair budget")
    project = get(mission.get("project"), registry_path)
    checkpoint = Checkpoint(mission)

    if "final_report" in checkpoint.data:
        return checkpoint.data["final_report"]

    def finish(result):
        checkpoint.data["final_report"] = result
        checkpoint.save()
        return result

    def report(stage, **details):
        checkpoint.update(stage, **details)
        if progress is not None:
            progress({"mission_id": mission_id, "stage": stage, **details})
    report("workspace")
    with workspace(project, mission_id) as root:
        base = git(root, "rev-parse", "HEAD")
        if checkpoint.data.get("base", base) != base:
            raise RuntimeError("Mission base changed")

        checkpoint.data["base"] = base
        checkpoint.save()

        if not checkpoint.data.get("programming_completed"):
            report("programming")
            programmer(root, instruction)
            checkpoint.data["programming_completed"] = True
            checkpoint.complete_step("programming")

        start_attempt = checkpoint.data.get("repair_attempt", 0)

        for attempt in range(start_attempt, max_repairs + 1):
            report("audit", attempt=attempt)
            audit = auditor(root, instruction)
            if not isinstance(audit, dict):
                raise RuntimeError("Invalid audit result")
            tests = {"passed": False, "reason": "Audit not passed"}
            if audit.get("passed") is True:
                report("testing", attempt=attempt)
                tests = runner(root, project)
                if not isinstance(tests, dict):
                    raise RuntimeError("Invalid test result")
            if tests.get("infrastructure_error") is True:
                report("project_blocked", reason="Test infrastructure failure")
                return {"status": "blocked", "id": mission_id,
                        "reason": "Test infrastructure failure", "tests": tests}
            if audit.get("passed") is True and tests.get("passed") is True:
                if git(root, "rev-parse", "HEAD") != base:
                    raise RuntimeError("Unexpected change to workspace HEAD")
                if not git(root, "status", "--porcelain"):
                    report("no_changes")
                    return finish({"status": "no_changes", "id": mission_id})
                report("delivery")
                result = delivery(root, project, mission_id, base)
                report("completed")
                return finish({"status": "delivered_for_review", "id": mission_id,
                        "delivery": result, "attempt": attempt})
            if attempt < max_repairs:
                report("repair", attempt=attempt + 1)
                repairer(root, instruction, audit, tests)
                checkpoint.data["repair_attempt"] = attempt + 1
                checkpoint.complete_step("repair")
        report("rejected")
        return finish({"status": "rejected", "id": mission_id,
                "audit": audit, "tests": tests})
