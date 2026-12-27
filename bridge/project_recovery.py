
import time
import hashlib
from pathlib import Path
from .project_checkpoint import Checkpoint
from .project_decomposition import MAX_PLANNING_ATTEMPTS, fallback_available

MAX_FAILURES = 5
DELAYS = (30, 60, 120, 300, 600)


def engine_revision():
    root = Path(__file__).resolve().parent
    digest = hashlib.sha256()

    for path in sorted(root.glob("*.py")):
        digest.update(path.name.encode("utf-8"))
        digest.update(path.read_bytes())

    return digest.hexdigest()


def planning_exhausted(state):
    return ("task_plan" not in state and
            state.get("planning_attempts", 0) >= MAX_PLANNING_ATTEMPTS
            and not fallback_available(state))


def requires_intervention(state):
    return state.get("technical_failures", 0) >= MAX_FAILURES or planning_exhausted(state)


def ready(mission):
    checkpoint = Checkpoint(mission)
    state = checkpoint.data

    if "final_report" in state:
        return True

    if planning_exhausted(state):
        return False

    if state.get("technical_failures", 0) >= MAX_FAILURES:
        revision = engine_revision()
        previous = state.get("failed_engine_revision")

        if not previous:
            state["failed_engine_revision"] = revision
            checkpoint.save()
            return False

        if previous == revision:
            return False

        cycles = state.setdefault("automatic_recovery_cycles", [])

        if len(cycles) >= 3:
            return False

        cycles.append({
            "timestamp": time.time(),
            "previous_failures": state["technical_failures"],
            "previous_error": state.get("error_type"),
            "previous_revision": previous,
            "new_revision": revision
        })

        state["technical_failures"] = 0
        state["retry_after"] = 0
        state["failed_engine_revision"] = revision

        checkpoint.update(
            "retry_wait",
            reason="Automatic recovery after engine upgrade"
        )

    return (
        state.get("technical_failures", 0) < MAX_FAILURES
        and time.time() >= state.get("retry_after", 0)
    )


def failure(mission, error_type, failure_frames=None):
    checkpoint = Checkpoint(mission)

    count = checkpoint.data.get("technical_failures", 0) + 1
    exhausted = count >= MAX_FAILURES or planning_exhausted(checkpoint.data)

    delay = DELAYS[min(count - 1, len(DELAYS) - 1)]

    if exhausted:
        checkpoint.data["failed_engine_revision"] = engine_revision()

    checkpoint.data["technical_failures"] = count
    checkpoint.data["retry_after"] = time.time() + delay

    checkpoint.update(
        "recovery_required" if exhausted else "retry_wait",
        error_type=error_type,
        failure_frames=failure_frames or [],
        technical_failures=count,
        planning_exhausted=planning_exhausted(checkpoint.data),
        retry_seconds=delay
    )

    return {
        "exhausted": exhausted,
        "attempt": count,
        "retry_seconds": delay
    }


def recovered(mission):
    checkpoint = Checkpoint(mission)
    checkpoint.data["technical_failures"] = 0
    checkpoint.data["retry_after"] = 0
    checkpoint.save()
