
import time
from .project_checkpoint import Checkpoint

MAX_FAILURES = 5
DELAYS = (30, 60, 120, 300, 600)


def ready(mission):
    checkpoint = Checkpoint(mission)
    return (
        checkpoint.data.get("technical_failures", 0) < MAX_FAILURES
        and time.time() >= checkpoint.data.get("retry_after", 0)
    )


def failure(mission, error_type, failure_frames=None):
    checkpoint = Checkpoint(mission)

    count = checkpoint.data.get("technical_failures", 0) + 1
    exhausted = count >= MAX_FAILURES

    delay = DELAYS[min(count - 1, len(DELAYS) - 1)]

    checkpoint.data["technical_failures"] = count
    checkpoint.data["retry_after"] = time.time() + delay

    checkpoint.update(
        "recovery_required" if exhausted else "retry_wait",
        error_type=error_type,
        failure_frames=failure_frames or [],
        technical_failures=count,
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
