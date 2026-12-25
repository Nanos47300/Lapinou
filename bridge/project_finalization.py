"""Finalization of decomposed development missions."""

from .project_checkpoint import Checkpoint
from .project_registry import get
from .project_integration import current_commit
from .project_final_validation import validate_final
from .project_global_audit import audit_global
from .project_consolidated_delivery import deliver_consolidated


def finalize_mission(
    mission,
    *,
    runner,
    progress=None,
    registry_path=None,
    allow_delivery=False,
    auditor=audit_global
):
    checkpoint = Checkpoint(mission)
    project = get(mission["project"], registry_path)

    result = checkpoint.data.get("integration_report")

    if not isinstance(result, dict):
        raise RuntimeError("Missing integration report")

    integration = result["integration"]
    base = integration["base"]
    commit = integration["commit"]

    if current_commit(project.root, mission["id"]) != commit:
        raise RuntimeError("Integration reference changed")

    def report(stage):
        if progress is not None:
            progress({
                "mission_id": mission["id"],
                "stage": stage
            })

    def finish(status, **details):
        final = dict(result)
        final["status"] = status
        final.update(details)

        checkpoint.data["finalization_report"] = final
        checkpoint.save()

        return final

    if result["status"] != "completed":
        return finish(
            result["status"],
            publication_blocked=True,
            reason="Incomplete mission",
            local_work_preserved=True
        )

    if base == commit:
        return finish("no_changes")

    report("global_audit")

    validation = validate_final(
        project,
        mission,
        base,
        commit,
        auditor,
        runner,
        progress=report
    )

    checkpoint.data["global_validation"] = validation
    checkpoint.save()

    if validation["tests"].get("infrastructure_error") is True:
        return finish("blocked", error_type="TestInfrastructureError",
                      publication_blocked=True, local_work_preserved=True)

    if validation["status"] != "validated":
        return finish(
            "validation_failed",
            validation=validation,
            publication_blocked=True,
            local_work_preserved=True
        )

    if allow_delivery is not True:
        return finish(
            "validated_local",
            validation=validation,
            publication_blocked=True
        )

    report("consolidated_delivery")

    delivery = deliver_consolidated(
        project,
        mission["id"],
        base,
        commit,
        validation
    )

    return finish(
        delivery["status"],
        validation=validation,
        delivery=delivery
    )
