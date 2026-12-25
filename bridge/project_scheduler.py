"""Persistent sequential task scheduler."""

from .project_planner import (
    validate_plan,
    ready_tasks,
    propagate_blocked,
    summarize,
    MAX_ATTEMPTS
)


class Scheduler:

    def __init__(self, checkpoint, plan=None):
        self.checkpoint = checkpoint

        if "task_plan" not in checkpoint.data:
            if plan is None:
                raise ValueError("Missing mission plan")

            checkpoint.data["task_plan"] = validate_plan(plan)
            checkpoint.save()

        self.tasks = checkpoint.data["task_plan"]

    def save(self):
        self.checkpoint.save()

    def next_task(self):
        running = [
            task for task in self.tasks.values()
            if task["status"] == "running"
        ]

        if len(running) > 1:
            raise RuntimeError("Multiple active tasks")

        if running:
            return dict(running[0])

        propagate_blocked(self.tasks)
        self.save()

        ready = ready_tasks(self.tasks)

        if not ready:
            return None

        task = self.tasks[ready[0]]

        task["status"] = "running"
        task["attempts"] += 1

        self.save()

        return dict(task)

    def complete(self, identifier, result):
        task = self.tasks[identifier]

        if task["status"] != "running":
            raise RuntimeError("Task is not running")

        task["status"] = "completed"
        task["result"] = result

        self.save()

    def fail(self, identifier, reason, retryable=True):
        task = self.tasks[identifier]

        if task["status"] != "running":
            raise RuntimeError("Task is not running")

        task.setdefault("errors", []).append(
            str(reason)[:2000]
        )

        if retryable and task["attempts"] < MAX_ATTEMPTS:
            task["status"] = "retry"
        else:
            task["status"] = "failed"

        propagate_blocked(self.tasks)
        self.save()

    def summary(self):
        return summarize(self.tasks)

    def finished(self):
        result = self.summary()

        return not any(
            result[state]
            for state in ("pending", "running", "retry")
        )
