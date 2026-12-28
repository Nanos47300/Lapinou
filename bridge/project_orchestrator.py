"""Persistent execution of decomposed missions."""

import hashlib
from .ollama_probe import ATTEMPT
import subprocess
import traceback
from pathlib import Path

from .project_decomposition import ensure_plan
from .project_checkpoint import check_pause
from .project_audit_cache import InvalidAuditResponse
from .ollama_probe import ModelResponseError


MAX_TOTAL_ATTEMPTS = 48


def diagnostic(exc):
    # No raw command lines, user filenames or model content in exported reports.
    code = (getattr(exc, "winerror", None) or getattr(exc, "errno", None)
            or getattr(exc, "returncode", "-"))
    label = type(exc).__name__ + " (" + str(code) + ")"
    if isinstance(exc, PermissionError) and str(exc) in {
        "Invalid selected source", "Protected path", "Unsupported source type",
        "Protected file", "Source outside inventory", "Invalid recovery source",
        "Invalid source path", "Symbolic links are not allowed", "Path outside workspace",
    }:
        label += " " + str(exc)
    for frame in reversed(traceback.extract_tb(exc.__traceback__)):
        if Path(frame.filename).parent == Path(__file__).parent:
            return f"{label} at {Path(frame.filename).name}:{frame.lineno} ({frame.name})"
    return label


def task_identifier(mission_id, task_id):
    value = f"{mission_id}:{task_id}"
    digest = hashlib.sha256(value.encode("utf-8")).hexdigest()
    return "TASK-" + digest[:32]


def execute_plan(
    checkpoint,
    mission,
    generate,
    execute_task,
    progress=None,
    context=None
):
    def planning(prompt, *, fallback=False):
        check_pause(mission["id"])
        if progress is not None:
            state = checkpoint.data
            progress("planning", attempt=state["planning_attempts"] + int(
                state.get("planning_fallback_used", False)))
        structured = getattr(generate, "with_plan_schema", None)
        if callable(structured):
            return structured(prompt, fallback=fallback)
        return generate(prompt)

    planning.with_plan_schema = planning

    scheduler = ensure_plan(
        checkpoint,
        mission["instruction"],
        planning,
        context
    )

    def report(phase, **details):
        if progress is not None:
            progress(phase, **details)

    while not scheduler.finished():
        check_pause(mission["id"])

        running = any(
            task["status"] == "running"
            for task in scheduler.tasks.values()
        )

        attempts = sum(
            task["attempts"]
            for task in scheduler.tasks.values()
        )

        if attempts >= MAX_TOTAL_ATTEMPTS and not running:

            for task in scheduler.tasks.values():
                if task["status"] in {"pending", "retry"}:
                    task["status"] = "blocked"
                    task["blocked_reason"] = "Global budget exhausted"

            scheduler.save()
            break

        task = scheduler.next_task()

        if task is None:
            raise RuntimeError("Scheduler cannot make progress")

        identifier = task["id"]

        epoch = checkpoint.data.get("task_epoch")
        scope = mission["id"] if not epoch else mission["id"] + ":" + epoch
        child = {
            "id": task_identifier(scope, identifier),
            "type": mission["type"],
            "project": mission["project"],
            "instruction": (
                "Original mission and mandatory restrictions:\n"
                + mission["instruction"]
                + "\n\nCurrent task:\n"
                + task["instruction"]
                + "\n\nExecute only the current task. "
                + "Preserve unrelated work and all restrictions."
            )
        }

        report(
            "task_execution",
            task=identifier,
            attempt=task["attempts"],
            summary=scheduler.summary()
        )

        token = ATTEMPT.set(task["attempts"])
        try:
            result = execute_task(child)

            if not isinstance(result, dict):
                raise ValueError("Invalid task result")

        except (InvalidAuditResponse, ModelResponseError) as exc:
            scheduler.fail(identifier, diagnostic(exc), retryable=False)
            continue

        except TimeoutError:
            # A local model timeout is an infrastructure incident, not proof
            # that this task failed. Keep its persisted "running" state and
            # let the mission-level recovery apply bounded retry/backoff.
            # On the next poll the scheduler resumes the same task.
            raise

        except (OSError, subprocess.SubprocessError) as exc:

            scheduler.fail(
                identifier,
                diagnostic(exc),
                retryable=not isinstance(exc, PermissionError)
            )

            continue

        finally:
            ATTEMPT.reset(token)

        status = result.get("status")

        if status in {"completed", "no_changes"}:

            scheduler.complete(identifier, result)

        else:

            scheduler.tasks[identifier]["last_result"] = result

            scheduler.fail(
                identifier,
                "Task result: " + str(status),
                retryable=False
            )

    summary = scheduler.summary()

    if summary["completed"] == summary["total"]:
        status = "completed"

    elif summary["completed"]:
        status = "partial"

    else:
        status = "failed"

    result = {
        "status": status,
        "mission_id": mission["id"],
        "summary": summary,
        "total_attempts": sum(
            task["attempts"]
            for task in scheduler.tasks.values()
        ),
        "tasks": scheduler.tasks
    }

    checkpoint.data["consolidated_report"] = result
    checkpoint.save()

    report("plan_finished", summary=summary)

    return result
