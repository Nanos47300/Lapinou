"""Automatic mission decomposition."""

import json

from .project_planner import validate_plan, MAX_TASKS


MAX_PLANNING_ATTEMPTS = 3


def create_plan(instruction, generate, context=None):

    if not isinstance(instruction, str) or not instruction.strip():
        raise ValueError("Invalid mission instruction")

    errors = []

    for attempt in range(MAX_PLANNING_ATTEMPTS):

        prompt = (
            "You are a software project planner. "
            "Decompose the mission into small executable tasks. "
            "Preserve every original requirement and restriction. "
            "Identify dependencies accurately. "
            "Independent tasks must remain independent. "
            "Avoid overlapping source modifications. "
            "Do not execute commands or modify files. "
            "Include verification and documentation where relevant. "
            "Return only JSON with key tasks. "
            "Each task contains id, instruction and depends_on. "
            f"Maximum {MAX_TASKS} tasks.\n"
            + json.dumps({
                "mission": instruction,
                "context": context or {},
                "previous_errors": errors
            }, ensure_ascii=False)
        )

        try:
            raw = generate(prompt)

            if not isinstance(raw, str) or len(raw) > 250000:
                raise ValueError("Invalid planning response")

            response = json.loads(raw)
            plan = response["tasks"]

            validate_plan(plan)

            print("LAPINOU: mission decomposed:", len(plan))

            return plan

        except (ValueError, KeyError, TypeError) as exc:

            errors.append(str(exc)[:1000])

            print(
                "LAPINOU: planning correction:",
                attempt + 1,
                type(exc).__name__
            )

    raise RuntimeError(
        "Planning budget exhausted: " + "; ".join(errors)
    )


def ensure_plan(checkpoint, instruction, generate, context=None):

    from .project_scheduler import Scheduler

    if "task_plan" in checkpoint.data:

        print("LAPINOU: saved mission plan recovered")

        return Scheduler(checkpoint)

    plan = create_plan(
        instruction,
        generate,
        context
    )

    return Scheduler(checkpoint, plan)
