"""Automatic mission decomposition."""

import json
import re

from .project_planner import validate_plan, MAX_TASKS


MAX_PLANNING_ATTEMPTS = 3


def check_work(plan):
    tasks = validate_plan(plan)
    setup = r"^(?:git (?:clone|checkout|init|fetch|switch)\b|(?:create|prepare|initialize|set up|clone|checkout|check out|cr[eé]er|cloner|initialiser|pr[eé]parer)\b.{0,60}\b(?:repo(?:sitory)?|worktree|branch|branche|d[eé]p[oô]t)\b)"
    if any(re.match(setup, task["instruction"].strip(), re.I) for task in plan):
        raise ValueError("Remove Git setup tasks. The checkout already exists.")
    if len(plan) >= 5:
        depth = {}
        def level(key):
            if key not in depth:
                depth[key] = 1 + max((level(d) for d in tasks[key]["depends_on"]), default=0)
            return depth[key]
        if max(map(level, tasks)) == len(tasks) and any(
            not isinstance(t.get("dependency_reason"), str)
            or len(t["dependency_reason"].strip()) < 12 for t in plan if t.get("depends_on")
        ):
            raise ValueError("Serial plan: split independent changes or explain each dependency.")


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
            "The isolated checkout, branch, audit, testing and integration are automatic. "
            "Never schedule Git operations or environment setup. Prefer 2-6 focused source changes. "
            "Group each change with its tests. Avoid overlapping source modifications. "
            "Do not chain unrelated features. For unavoidable serial dependencies add "
            "dependency_reason explaining the prerequisite output. "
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

            check_work(plan)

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
