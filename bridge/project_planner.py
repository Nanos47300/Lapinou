"""Persistent mission planning and dependency scheduling."""

import re


MAX_TASKS = 24
MAX_ATTEMPTS = 3


def validate_plan(plan):
    if not isinstance(plan, list) or not 1 <= len(plan) <= MAX_TASKS:
        raise ValueError("Invalid task count")

    tasks = {}

    for task in plan:
        identifier = task["id"]
        instruction = task["instruction"]
        dependencies = task.get("depends_on", [])

        if not isinstance(identifier, str) or not re.fullmatch(
            r"[A-Za-z0-9_-]{1,40}", identifier
        ):
            raise ValueError("Invalid task identifier")

        if identifier in tasks:
            raise ValueError("Duplicate task identifier")

        if not isinstance(instruction, str) or not instruction.strip():
            raise ValueError("Invalid task instruction")

        if len(instruction) > 16000:
            raise ValueError("Task instruction too long")

        if not isinstance(dependencies, list):
            raise ValueError("Invalid dependencies")

        if not all(isinstance(d, str) for d in dependencies):
            raise ValueError("Invalid dependency identifier")

        tasks[identifier] = {
            "id": identifier,
            "instruction": instruction,
            "depends_on": list(dict.fromkeys(dependencies)),
            "status": "pending",
            "attempts": 0
        }

    for task in tasks.values():
        for dependency in task["depends_on"]:
            if dependency not in tasks:
                raise ValueError("Unknown dependency")

    visiting = set()
    visited = set()

    def visit(identifier):
        if identifier in visiting:
            raise ValueError("Circular dependency")

        if identifier in visited:
            return

        visiting.add(identifier)

        for dependency in tasks[identifier]["depends_on"]:
            visit(dependency)

        visiting.remove(identifier)
        visited.add(identifier)

    for identifier in tasks:
        visit(identifier)

    return tasks


def ready_tasks(tasks):
    return [
        identifier
        for identifier, task in tasks.items()
        if task["status"] in {"pending", "retry"}
        and task["attempts"] < MAX_ATTEMPTS
        and all(
            tasks[d]["status"] == "completed"
            for d in task["depends_on"]
        )
    ]


def propagate_blocked(tasks):
    changed = True

    while changed:
        changed = False

        for task in tasks.values():
            if task["status"] not in {"pending", "retry"}:
                continue

            if any(
                tasks[d]["status"] in {"failed", "blocked"}
                for d in task["depends_on"]
            ):
                task["status"] = "blocked"
                changed = True

    return tasks


def summarize(tasks):
    result = {
        status: 0
        for status in (
            "pending", "running", "retry",
            "completed", "failed", "blocked"
        )
    }

    for task in tasks.values():
        result[task["status"]] += 1

    result["total"] = len(tasks)

    return result
