"""Automatic mission decomposition."""

import json
import re
from copy import deepcopy

from .project_planner import validate_plan
from .ollama_probe import ModelResponseError


MAX_PLANNING_ATTEMPTS = 3
PLAN_SCHEMA = {
    "type": "object", "required": ["tasks"], "additionalProperties": False,
    "properties": {"tasks": {
        "type": "array", "minItems": 1, "maxItems": 12,
        "items": {"type": "object", "additionalProperties": False,
                  "required": ["id", "instruction", "depends_on"],
                  "properties": {
                      "id": {"type": "string", "pattern": "^[A-Za-z0-9_-]{1,40}$"},
                      "instruction": {"type": "string", "minLength": 1, "maxLength": 2000},
                      "depends_on": {"type": "array", "items": {"type": "string"}},
                      "dependency_reason": {"type": "string", "maxLength": 500},
                  }},
    }},
}


FALLBACK_SCHEMA = deepcopy(PLAN_SCHEMA)
FALLBACK_SCHEMA["properties"]["tasks"]["maxItems"] = 4


class PlanningError(RuntimeError):
    """Fixed diagnostic codes. Never expose raw model output in errors."""


def _unique_pairs(pairs):
    result = {}
    for key, value in pairs:
        if key in result:
            raise ValueError("Duplicate key")
        result[key] = value
    return result


# A short artifact name can be meaningful. A sentence that only restates the
# order is not evidence that the successor needs an output of its predecessor.
_ORDER_WORDS = frozenset("""
a an the this that it is was are be must should need needs needed requires
required because before after then next first second previous preceding prior
step steps task tasks work done finish finished complete completed completion
depends dependency on of to for from by as in and or with can cannot
order sequence sequential logical necessary prerequisite dependencies
only just same all always also simply following follows follow dependent
ensure start begin do execute executed execution proceed continue
finishing run running planned requirement
mandatory essential
wait waits waiting above below earlier later
la le les un une des du de et est sont il elle ce cette ces pour par en
avant apres après puis doit doivent faire faut terminer fini fin précédent
précédente precedent precedente étape etape tâche tache ordre suite
dépend depend dépendance necessaire nécessaire car
seule seulement simple obligatoire simplement réaliser exécuter executer
achever achevée achevee commencer suivant suivante suivantes suite
fait faite effectuée effectuee terminée terminee travail dépendances
""".split())


def _explains_dependency(reason):
    if not isinstance(reason, str):
        return False
    words = re.findall(r"[^\W\d_][\w.-]*", reason)
    return any(word.casefold().strip(".-") not in _ORDER_WORDS
               and (len(word.strip(".-")) >= 3 or (len(word) >= 2 and word.isupper()))
               for word in words)


def check_work(plan, *, fallback=False):
    tasks = validate_plan(plan)
    setup = r"^(?:git (?:clone|checkout|init|fetch|switch)\b|(?:create|prepare|initialize|set up|clone|checkout|check out|cr[eé]er|cloner|initialiser|pr[eé]parer)\b.{0,60}\b(?:repo(?:sitory)?|worktree|branch|branche|d[eé]p[oô]t)\b)"
    if any(re.match(setup, task["instruction"].strip(), re.I) for task in plan):
        raise ValueError("Remove Git setup tasks. The checkout already exists.")
    # Inspection is mandatory, but cannot be a standalone deliverable in
    # a code-development plan. Otherwise Louis audits an empty diff and
    # blocks implementation tasks that depend on the inspection.
    inspection = re.compile(
        r"^(?:read|inspect|review|analyse|analyze|examine|audit|"
        r"lire|inspecter|examiner|analyser|auditer)\b", re.I
    )
    implementation = re.compile(
        r"\b(?:implement|code|create|add|edit|fix|correct|modify|update|"
        r"integrate|document|test|develop|build|repair|"
        r"implémenter|coder|créer|ajouter|modifier|corriger|"
        r"intégrer|documenter|tester|développer|réparer)\b", re.I
    )
    if len(plan) > 1 and any(
        inspection.search(task["instruction"].strip())
        and not implementation.search(task["instruction"])
        for task in plan
    ):
        raise ValueError(
            "Read-only preliminary tasks must be part of implementation tasks."
        )

    requires_reasons = fallback
    if len(plan) >= 5:
        depth = {}
        def level(key):
            if key not in depth:
                depth[key] = 1 + max((level(d) for d in tasks[key]["depends_on"]), default=0)
            return depth[key]
        requires_reasons = fallback or max(map(level, tasks)) == len(tasks)
    if requires_reasons and any(
        not _explains_dependency(t.get("dependency_reason")) for t in plan if t.get("depends_on")
    ):
        raise ValueError("Serial plan: split independent changes or explain each dependency.")


def compact_serial_plan(plan):
    """Merge a fully serial plan without inventing dependencies."""
    try:
        check_work(plan)
    except ValueError as exc:
        if not str(exc).startswith(
            ("Serial plan:", "Read-only preliminary tasks")
        ):
            raise

    tasks = validate_plan(plan)
    ordered = []
    remaining = set(tasks)

    while remaining:
        ready = [
            key for key in remaining
            if all(d in ordered for d in tasks[key]["depends_on"])
        ]

        if len(ready) != 1:
            raise ValueError("Not a fully serial plan")

        key = ready[0]
        ordered.append(key)
        remaining.remove(key)

    instruction = (
        "Complete these related steps in order, preserving all "
        "original mission requirements and restrictions. "
        "Automatic audit, repair, testing and delivery remain mandatory. "
        + "\n".join(
            f"{i + 1}. {tasks[key]['instruction']}"
            for i, key in enumerate(ordered)
        )
    )

    if len(instruction) > 2000:
        raise ValueError("Compact task too large")

    result = [{
        "id": "COMPACT",
        "instruction": instruction,
        "depends_on": []
    }]

    check_work(result, fallback=True)
    return result


def _plan_once(instruction, generate, context, previous, *, fallback=False, recovery=None):
    if not isinstance(instruction, str) or not instruction.strip():
        raise ValueError("Invalid mission instruction")
    limit = 4 if fallback else 12
    guidance = ""
    if previous == "inspection":
        guidance = (
            "The previous plan contained a standalone inspection task. "
            "Merge that inspection into an implementation task, including "
            "the relevant code change and regression tests. "
        )
    if previous == "chain":
        guidance = (
            "The last plan was a serial chain with missing or vague dependency reasons. "
            "Remove only artificial ordering. For every dependent task name the output "
            "it consumes in dependency_reason, e.g. 'Imports User from A'. "
            "Never use 'do the previous task first'. "
        )
    if previous in ("size", "size_tasks", "size_instruction", "size_reason"):
        guidance += (
            f"Respect the limit of {limit} tasks. "
            "Instructions: maximum 2000 characters. "
            "Dependency reasons: maximum 500 characters. "
            "Group related changes without losing requirements. "
        )
    if previous == "chain" and recovery and recovery.get("candidate"):
        guidance += (
            "Repair the rejected candidate below. "
            "Preserve implementation requirements and real dependencies. "
            "Merge artificial sequential steps into coherent packages. "
            "Do not invent dependency reasons or remove necessary work. "
            "Rejected candidate: "
            + json.dumps(recovery["candidate"], ensure_ascii=False)
            + " "
        )
    if fallback:
        guidance += (
            "FINAL RECOVERY: maximum four tasks. "
            "Use the rejected candidate only as a requirements checklist. "
            "Never reproduce its task structure. "
            "Group tightly coupled changes and their tests into 1 to 4 coherent tasks. "
            "Keep every requirement and restriction. Use [] for independent tasks. "
            "Keep real dependencies and explain them, including in short chains. "
            "Do not split into preliminary setup, implementation, and test-only steps. "
        )
    prompt = (
        "You are a software implementation planner, not a project manager. "
        "Return only JSON with key tasks. "
        "Prefer 2 to 4 coherent implementation packages. Reading and inspection belong inside implementation packages. Combine regression testing and documentation with related implementation. "
        "A package includes reading relevant documentation, inspecting code, "
        "implementing changes and adding associated tests. "
        "Never turn these internal steps into separate tasks. "
        "The runtime automatically handles audit, repair, isolated testing and delivery. "
        "Every dependency must identify a concrete output consumed by the next task. "
        "Example JSON: "
        '{"tasks":[{"id":"A","instruction":"Implement input validation and its tests",'
        '"depends_on":[]},{"id":"B","instruction":"Integrate validation into the service and test it",'
        '"depends_on":["A"],"dependency_reason":"Validation API implemented by A"}]}. '

        f"Create 1 to {limit} short tasks. Each has id, instruction and depends_on (list of IDs). "
        "Use simple IDs like A, B. Keep instructions within 2000 characters and dependency reasons within 500 characters. "
        "Preserve all requirements and restrictions. The full mission accompanies every task. "
        "Every task must deliver a concrete implementation, correction or integration. "
        "Inspect existing code within each implementation task. "
        "Do not create standalone inventory, analysis or architecture tasks. "
        "Group each source change with its tests. Keep independent work independent. "
        "Do not schedule Git, setup, audit, testing alone or delivery. These are automatic. "
        "For a necessary chain explain each dependency in dependency_reason. "
        "No commands or file writes. Include documentation where required. "
        "If a previous plan was rejected, fix the indicated problem. "
        + guidance + json.dumps({"mission": instruction, "context": context or {},
                      "previous_error": previous}, ensure_ascii=False)
    )
    try:
        structured = getattr(generate, "with_plan_schema", None)
        if callable(structured):
            raw = structured(prompt, fallback=fallback)
        else:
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
        if not isinstance(plan, list):
            raise PlanningError("format")
        if not 1 <= len(plan) <= limit:
            raise PlanningError("size_tasks")
        for task in plan:
            if not isinstance(task, dict) or set(task) - {"id", "instruction", "depends_on", "dependency_reason"}:
                raise PlanningError("format")
            if not isinstance(task.get("instruction"), str):
                raise PlanningError("format")
            if not isinstance(task.get("dependency_reason", ""), str):
                raise PlanningError("format")
            if len(task["instruction"]) > 2000:
                raise PlanningError("size_instruction")
            if len(task.get("dependency_reason", "")) > 500:
                raise PlanningError("size_reason")
        try:
            check_work(plan, fallback=fallback)
        except ValueError as exc:
            if str(exc).startswith(("Serial plan:", "Read-only preliminary tasks")):
                if recovery is not None:
                    recovery["candidate"] = plan

                # Safely fold a purely serial inspection chain into a
                # single implementation package, without losing any step.
                if fallback or str(exc).startswith("Read-only preliminary tasks"):
                    try:
                        compacted = compact_serial_plan(plan)
                    except ValueError:
                        pass
                    else:
                        print("LAPINOU: deterministic planning recovery")
                        return compacted
            raise
    except (ValueError, KeyError, TypeError) as exc:
        reason = {"Remove Git setup tasks. The checkout already exists.": "setup",
                  "Serial plan: split independent changes or explain each dependency.": "chain",
                  "Read-only preliminary tasks must be part of implementation tasks.": "inspection",
                  "Circular dependency": "dependency", "Unknown dependency": "dependency"}.get(str(exc), "format")
        raise PlanningError(reason) from None
    return plan


def create_plan(instruction, generate, context=None):
    """Standalone planner. The worker uses one call per durable attempt."""
    previous = None
    recovery = {}
    for _ in range(MAX_PLANNING_ATTEMPTS):
        try:
            return _plan_once(instruction, generate, context, previous, recovery=recovery)
        except PlanningError as exc:
            previous = str(exc)
    if previous in {"chain", "inspection"}:
        return _plan_once(instruction, generate, context, previous, fallback=True, recovery=recovery)
    raise PlanningError(previous)


def fallback_available(state):
    """Only a serial-plan rejection can unlock the single extra reservation."""
    return ("task_plan" not in state
            and type(state.get("planning_attempts")) is int
            and state["planning_attempts"] == MAX_PLANNING_ATTEMPTS
            and state.get("planning_issue") in {"chain", "inspection"}
            and not state.get("planning_fallback_used")
            and not state.get("planning_exhausted")
            and state.get("stage") != "recovery_required"
            and not state.get("manual_pause"))


def ensure_plan(checkpoint, instruction, generate, context=None):
    from .project_scheduler import Scheduler
    state = checkpoint.data
    if "task_plan" in state:
        return Scheduler(checkpoint)
    attempt = state.get("planning_attempts", 0)
    fallback = fallback_available(state)
    if (type(attempt) is not int or not 0 <= attempt <= MAX_PLANNING_ATTEMPTS
            or (attempt == MAX_PLANNING_ATTEMPTS and not fallback)
            or state.get("planning_fallback_used")):
        raise PlanningError("budget")
    previous = state.get("planning_issue")
    recovery = {}
    if previous in {"chain", "inspection"} and state.get("planning_candidate"):
        recovery["candidate"] = state["planning_candidate"]
    # Reserve the attempt before calling Qwen so even a process crash is bounded.
    if fallback:
        state["planning_fallback_used"] = True
    else:
        state["planning_attempts"] = attempt + 1
    state["planning_issue"] = "interrupted"
    checkpoint.save()
    try:
        plan = _plan_once(instruction, generate, context, previous, fallback=fallback, recovery=recovery)
    except PlanningError as exc:
        state["planning_issue"] = str(exc)
        if str(exc) == "chain" and recovery.get("candidate"):
            state["planning_candidate"] = recovery["candidate"]
        else:
            state.pop("planning_candidate", None)
        checkpoint.save()
        raise
    state.pop("planning_issue", None)
    state.pop("planning_candidate", None)
    return Scheduler(checkpoint, plan)
