"""Automatic mission decomposition."""

import json
import re

from .project_planner import validate_plan
from .ollama_probe import ModelResponseError


MAX_PLANNING_ATTEMPTS = 3
PLAN_SCHEMA = {
    "type": "object", "required": ["tasks"], "additionalProperties": False,
    "properties": {"tasks": {
        "type": "array", "minItems": 1, "maxItems": 6,
        "items": {"type": "object", "additionalProperties": False,
                  "required": ["id", "instruction", "depends_on"],
                  "properties": {
                      "id": {"type": "string", "pattern": "^[A-Za-z0-9_-]{1,40}$"},
                      "instruction": {"type": "string", "minLength": 1, "maxLength": 400},
                      "depends_on": {"type": "array", "items": {"type": "string"}},
                      "dependency_reason": {"type": "string", "maxLength": 180},
                  }},
    }},
}


class PlanningError(RuntimeError):
    """Fixed diagnostic codes only. Never persist raw model output."""


def _unique_pairs(pairs):
    result = {}
    for key, value in pairs:
        if key in result:
            raise ValueError("Duplicate key")
        result[key] = value
    return result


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


def _plan_once(instruction, generate, context, previous):
    if not isinstance(instruction, str) or not instruction.strip():
        raise ValueError("Invalid mission instruction")
    prompt = (
        "You are a software project planner. Return only JSON with key tasks. "
        "Create 1 to 6 short tasks. Each has id, instruction and depends_on (list of IDs). "
        "Use simple IDs like A, B. Keep instructions under 400 characters. "
        "Preserve all requirements and restrictions. The full mission accompanies every task. "
        "Group each source change with its tests. Keep independent work independent. "
        "Do not schedule Git, setup, audit, testing alone or delivery. These are automatic. "
        "For a necessary chain explain each dependency in dependency_reason. "
        "No commands or file writes. Include documentation where required. "
        "If a previous plan was rejected, fix the indicated problem. "
        + json.dumps({"mission": instruction, "context": context or {},
                      "previous_error": previous}, ensure_ascii=False)
    )
    try:
        raw = generate(prompt)
    except TimeoutError:
        raise PlanningError("timeout") from None
    except ModelResponseError as exc:
        reason = "truncated" if str(exc) == "Model output budget exhausted" else "model"
        raise PlanningError(reason) from None
    except OSError:
        raise PlanningError("connection") from None
    if not isinstance(raw, str) or len(raw) > 250000:
        raise PlanningError("format")
    try:
        response = json.loads(raw, object_pairs_hook=_unique_pairs)
        if not isinstance(response, dict) or set(response) != {"tasks"}:
            raise PlanningError("format")
        plan = response["tasks"]
        if not isinstance(plan, list) or not 1 <= len(plan) <= 6:
            raise PlanningError("size")
        for task in plan:
            if not isinstance(task, dict) or set(task) - {"id", "instruction", "depends_on", "dependency_reason"}:
                raise PlanningError("format")
            if len(task.get("instruction", "")) > 400 or len(task.get("dependency_reason", "")) > 180:
                raise PlanningError("size")
        check_work(plan)
    except (ValueError, KeyError, TypeError) as exc:
        reason = {"Remove Git setup tasks. The checkout already exists.": "setup",
                  "Serial plan: split independent changes or explain each dependency.": "chain",
                  "Circular dependency": "dependency", "Unknown dependency": "dependency"}.get(str(exc), "format")
        raise PlanningError(reason) from None
    return plan


def create_plan(instruction, generate, context=None):
    """Standalone planner. The worker uses one call per durable attempt."""
    previous = None
    for _ in range(MAX_PLANNING_ATTEMPTS):
        try:
            return _plan_once(instruction, generate, context, previous)
        except PlanningError as exc:
            previous = str(exc)
    raise PlanningError(previous)


def ensure_plan(checkpoint, instruction, generate, context=None):
    from .project_scheduler import Scheduler
    state = checkpoint.data
    if "task_plan" in state:
        return Scheduler(checkpoint)
    attempt = state.get("planning_attempts", 0)
    if type(attempt) is not int or not 0 <= attempt < MAX_PLANNING_ATTEMPTS:
        raise PlanningError("budget")
    previous = state.get("planning_issue")
    # Reserve the attempt before calling Qwen so even a process crash is bounded.
    state["planning_attempts"] = attempt + 1
    state["planning_issue"] = "interrupted"
    checkpoint.save()
    try:
        plan = _plan_once(instruction, generate, context, previous)
    except PlanningError as exc:
        state["planning_issue"] = str(exc)
        checkpoint.save()
        raise
    state.pop("planning_issue", None)
    return Scheduler(checkpoint, plan)
