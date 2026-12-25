"""Connect decomposed missions to isolated local development."""

from .project_checkpoint import Checkpoint
from .project_engine import execute
from .project_integration import (
    initialize,
    current_commit,
    integrate
)
from .project_orchestrator import execute_plan
from .project_registry import get
from .project_workspace import git


def execute_decomposed(
    mission,
    *,
    generate,
    adapters,
    progress=None,
    registry_path=None
):
    project = get(mission["project"], registry_path)
    root = project.root
    checkpoint = Checkpoint(mission)

    if git(root, "remote", "get-url", "origin") != project.remote:
        raise PermissionError("Unexpected project remote")

    if "integration_origin" not in checkpoint.data:

        if checkpoint.data.get("base") is not None:
            raise RuntimeError(
                "Existing classic mission cannot be converted"
            )

        git(root, "fetch", "origin", project.branch)

        base = git(root, "rev-parse", "FETCH_HEAD")

        checkpoint.data["integration_origin"] = base
        checkpoint.save()

    base = checkpoint.data["integration_origin"]

    initialize(root, mission["id"], base)

    def report(stage, **details):
        if progress is not None:
            progress({
                "mission_id": mission["id"],
                "stage": stage,
                **details
            })

    def execute_child(child):

        child_id = child["id"]

        bases = checkpoint.data.setdefault(
            "task_bases", {}
        )

        if child_id not in bases:
            bases[child_id] = current_commit(
                root, mission["id"]
            )
            checkpoint.save()

        inherited = bases[child_id]

        def child_progress(event):
            report(
                event["stage"],
                task_id=child_id
            )

        result = execute(
            child,
            **adapters,
            registry_path=registry_path,
            integration_base=inherited,
            local_only=True,
            progress=child_progress
        )

        status = result.get("status")

        if status == "blocked":
            raise OSError("Child infrastructure failure")

        if status == "completed":

            proof = Checkpoint(child).data.get(
                "delivery_proof"
            )

            delivery = result.get("delivery", {})

            if delivery.get("local_only") is not True:
                raise RuntimeError("Unexpected delivery mode")

            report("integration", task_id=child_id)
            commit = integrate(
                root,
                mission["id"],
                inherited,
                delivery["commit"],
                proof
            )

            result = dict(result)
            result["integrated_commit"] = commit

        elif status == "no_changes":

            if current_commit(root, mission["id"]) != inherited:
                raise RuntimeError("Unexpected integration state")

        elif status == "delivered_for_review":
            raise RuntimeError("Unexpected remote delivery")

        return result

    result = execute_plan(
        checkpoint,
        mission,
        generate,
        execute_child,
        progress=report,
        context={
            "project": project.id,
            "branch": project.branch,
            "integration_origin": base
        }
    )

    result = dict(result)

    result["integration"] = {
        "base": base,
        "commit": current_commit(root, mission["id"]),
        "local_only": True
    }

    checkpoint.data["integration_report"] = result
    checkpoint.save()

    return result
