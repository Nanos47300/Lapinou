"""Orchestrate authorized project missions with injected agent adapters."""
import re
from pathlib import Path
from .project_checkpoint import Checkpoint
from .project_delivery_recovery import recover_delivery
from .project_registry import get
from .project_workspace import workspace, git
from .project_programmer import transaction_path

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
        head = git(root, "rev-parse", "HEAD")
        base = checkpoint.data.get("base", head)

        if head != base:
            proof = checkpoint.data.get("delivery_proof", {})

            if (
                proof.get("base") != base
                or proof.get("audit_passed") is not True
                or proof.get("tests_passed") is not True
                or proof.get("tree") != git(root, "rev-parse", "HEAD^{tree}")
            ):
                raise RuntimeError("Missing or invalid delivery proof")

            report("delivery")
            result = recover_delivery(root, project, mission_id, base)

            if result is None:
                raise RuntimeError("Missing recovery commit")

            report("completed")
            return finish({
                "status": "delivered_for_review",
                "id": mission_id,
                "delivery": result,
                "recovered": True
            })
        if checkpoint.data.get("base", base) != base:
            raise RuntimeError("Mission base changed")

        checkpoint.data["base"] = base
        checkpoint.save()

        if not checkpoint.data.get("programming_completed"):
            report("programming")
            programmer(root, instruction)
            checkpoint.data["programming_completed"] = True
            checkpoint.complete_step("programming")

        transaction_path(root).unlink(missing_ok=True)

        def complete_repair():
            pending = checkpoint.data.get("pending_repair")

            if pending is None:
                return

            report("repair", attempt=pending["attempt"])

            repairer(
                root,
                instruction,
                pending["audit"],
                pending["tests"]
            )

            checkpoint.data["repair_attempt"] = pending["attempt"]
            checkpoint.data.pop("pending_repair", None)
            checkpoint.complete_step("repair")

            transaction_path(root, "repair").unlink(missing_ok=True)

        if checkpoint.data.get("pending_repair") is not None:
            complete_repair()
        else:
            transaction_path(root, "repair").unlink(missing_ok=True)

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
                import os
                import tempfile
                import subprocess
                from .project_programmer import allowed

                changed = git(root, "diff", "--name-only",
                              "--no-renames", "-z", "HEAD").split("\x00")
                added = git(root, "ls-files", "--others",
                            "--exclude-standard", "-z").split("\x00")
                names = sorted(set(filter(None, changed + added)))

                if not 1 <= len(names) <= 12:
                    raise RuntimeError("Invalid delivery scope")

                for name in names:
                    path = allowed(root, name)
                    if not path.is_file() or path.is_symlink():
                        raise PermissionError("Invalid delivery source")

                with tempfile.TemporaryDirectory() as temp:
                    env = dict(os.environ)
                    env["GIT_INDEX_FILE"] = str(
                        Path(temp) / "index"
                    )

                    def index_git(*args):
                        return subprocess.check_output(
                            ["git", "-C", str(root), *args],
                            env=env, text=True, timeout=120,
                            creationflags=getattr(
                                subprocess, "CREATE_NO_WINDOW", 0
                            )
                        ).strip()

                    index_git("read-tree", base)
                    index_git("add", "--", *names)
                    tree = index_git("write-tree")

                checkpoint.data["delivery_proof"] = {
                    "base": base,
                    "tree": tree,
                    "audit_passed": True,
                    "tests_passed": True
                }
                checkpoint.save()

                report("delivery")
                result = delivery(root, project, mission_id, base)
                report("completed")
                return finish({"status": "delivered_for_review", "id": mission_id,
                        "delivery": result, "attempt": attempt})
            if attempt < max_repairs:
                checkpoint.data["pending_repair"] = {
                    "attempt": attempt + 1,
                    "audit": audit,
                    "tests": tests
                }
                checkpoint.save()

                complete_repair()
        report("rejected")
        return finish({"status": "rejected", "id": mission_id,
                "audit": audit, "tests": tests})
