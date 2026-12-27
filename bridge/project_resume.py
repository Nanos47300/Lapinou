"""One-shot local recovery of paused decomposed missions."""
import hashlib
import tempfile
import json
import os
import time
from contextlib import contextmanager
from . import project_checkpoint as cp, project_node, project_runner
from .project_registry import get
from .project_decomposition import MAX_PLANNING_ATTEMPTS
from .project_workspace import git, workspace
from .project_integration import validate_commit
from .ollama_probe import MODEL, request


@contextmanager
def exclusive(mid):
    # Same first byte as the independent Windows launcher. OS releases on crash.
    cp.ROOT.mkdir(parents=True, exist_ok=True)
    with (cp.ROOT.parent / (mid + ".lock")).open("a+b") as handle:
        handle.seek(0)
        try:
            if os.name == "nt":
                import msvcrt
                msvcrt.locking(handle.fileno(), msvcrt.LK_NBLCK, 1)
            else:
                import fcntl
                fcntl.flock(handle, fcntl.LOCK_EX | fcntl.LOCK_NB)
        except OSError:
            yield False
            return
        token = project_node.ENABLED.set(False)
        try:
            yield True
        finally:
            project_node.ENABLED.reset(token)


def replan_legacy(mission, state):
    """Only retire an untouched, failed local plan under the existing resume lock."""
    if not state.get("cmr_local") or "finalization_report" not in state:
        return state
    from .project_orchestrator import task_identifier
    from .project_integration import current_commit
    from .project_planner import summarize
    def require(ok):
        if not ok:
            raise PermissionError("Requires manual review")

    mid = mission["id"]
    require(mission["project"] == "cmr47" and state["mission_id"] == mid
            and state["stage"] == "recovery_required" and state["technical_failures"] == 5
            and state["dispatch_mode"] == "decomposed" and "task_epoch" not in state
            and not state.get("global_validation") and not state.get("delivery_proof"))
    plan = state["task_plan"]
    base = validate_commit(state["integration_origin"])
    failed = [key for key, task in plan.items() if task["status"] == "failed"]
    require(len(failed) == 1)
    key = failed[0]
    child_id = task_identifier(mid, key)
    require(state["task_bases"] == {child_id: base})
    for name, task in plan.items():
        require("result" not in task and "last_result" not in task)
        if name == key:
            require(task["attempts"] == 3 and len(task["errors"]) == 3 and all(
                e.startswith("TimeoutError ") and "ollama_probe.py:" in e
                for e in task["errors"]))
        else:
            require(task["status"] == "blocked" and task["attempts"] == 0)
    proof = dict(base=base, commit=base, local_only=True)
    for field in ("consolidated_report", "integration_report", "finalization_report"):
        report = state[field]
        require(report["mission_id"] == mid and report["status"] == "failed"
                and report["tasks"] == plan and report["summary"] == summarize(plan)
                and report["total_attempts"] == 3)
        if field != "consolidated_report":
            require(report["integration"] == proof)
    require(state["finalization_report"]["publication_blocked"] is True)
    project = get(mission["project"])
    require(project_node.approved(project) and current_commit(project.root, mid) == base)
    child = cp.ROOT / (child_id + ".json")
    if child.exists():
        data = json.loads(child.read_text(encoding="utf-8-sig"))
        require(data["mission_id"] == child_id and not any(k in data for k in
                ("delivery_proof", "final_report", "programming_completed")))
    # consume() archives the complete original bytes before persisting this copy.
    fresh = state.copy()
    for field in ("task_plan", "task_bases", "finalization_report", "integration_report",
                  "consolidated_report", "cmr_local"):
        del fresh[field]
    fresh["task_epoch"] = os.urandom(16).hex()
    return fresh


def preflight(mission, state):
    if (state["stage"] != "recovery_required"
            or state.get("dispatch_mode") not in (None, "decomposed")
            or any(k in state for k in ("base", "execution_mode", "programming_completed",
                                         "final_report", "finalization_report"))
            or any(t["status"] in ("failed", "blocked")
                   for t in state.get("task_plan", {}).values())):
        raise PermissionError("Requires manual review")
    project = get(mission["project"])
    if (os.getenv("LAPINOU_PROJECT_EXECUTION") != "1"
            or os.getenv("LAPINOU_DECOMPOSED_EXECUTION") != "1"
            or git(project.root, "remote", "get-url", "origin") != project.remote
            or git(project.root, "status", "--porcelain", "--untracked-files=no")):
        raise PermissionError("Project not ready")
    if not any(m.get("name") == MODEL and not m.get("remote_host") and not m.get("remote_model")
               for m in request("/api/tags")["models"]):
        raise RuntimeError("Model unavailable")
    profile = project_runner.profile(project)
    if not profile or (project.id == "cmr47" and profile != project_node.PROFILE):
        raise PermissionError("Test profile missing")
    git(project.root, "fetch", "--no-tags", "origin", project.branch)
    head = validate_commit(git(project.root, "rev-parse", "FETCH_HEAD"))
    base = validate_commit(state.get("integration_origin", head))
    if git(project.root, "merge-base", head, base) != base:
        raise PermissionError("Unexpected branch ancestry")
    # Test the actual pinned base, even when the user's checkout is on main.
    with workspace(project, "CHECK-" + state["digest"][:20] + "-" + base[:12], base) as tree:
        if git(tree, "rev-parse", "HEAD") != base or git(tree, "status", "--porcelain"):
            raise PermissionError("Preflight checkout changed")
        result = project_runner.run(tree, project)
        if result.get("passed") is not True:
            raise RuntimeError("Baseline failed")
    if get(mission["project"]) != project or project_runner.profile(project) != profile:
        raise PermissionError("Project configuration changed")
    return base


def consume(mission, pending, target):
    mid = mission["id"]
    marker = cp.ROOT.parent / (mid + ".resume")
    if not marker.is_file() or marker.is_symlink():
        return False
    result = cp.ROOT.parent / (mid + ".result")
    try:
        # Only one consumer, holding exclusive(). An interrupted check never
        # leaves an authorization to retry later.
        age = time.time() - marker.stat().st_mtime
        token = marker.read_text(encoding="ascii").strip()
        marker.unlink()
        if not -2 <= age <= 300:
            raise PermissionError("Stale resume request")
        checkpoint = cp.Checkpoint(mission)
        before = checkpoint.path.read_bytes()
        if (hashlib.sha256(before).hexdigest() != token or pending.exists() or target.exists()):
            raise PermissionError("Stale resume request")
        hold = cp.pause_path(mid)
        manual = checkpoint.data.get("manual_pause") is True
        if hold.is_symlink() or (hold.exists() and not manual):
            raise PermissionError("Requires manual review")
        checkpoint.data = replan_legacy(mission, checkpoint.data)
        base = preflight(mission, checkpoint.data)
        if checkpoint.path.read_bytes() != before or pending.exists() or target.exists():
            raise PermissionError("Concurrent change")
        folder = cp.ROOT.parent / "sauvegardes" / mid
        folder.mkdir(parents=True, exist_ok=True)
        with tempfile.NamedTemporaryFile(dir=folder, delete=False) as fp:
            fp.write(before)
            fp.flush()
            os.fsync(fp.fileno())
        os.replace(fp.name, folder / ("resume-" + str(time.time_ns()) + ".json"))
        state = checkpoint.data
        state.setdefault("manual_recovery", []).append({
            "at": time.time(), "previous_failures": state["technical_failures"],
            "previous_error": state.get("error_type"), "snapshot": token})
        # A V4.12.4 chain pause already spent all ordinary requests. Keep
        # that budget and use only the new fallback after explicit approval.
        legacy_chain = (state.get("planning_attempts") == MAX_PLANNING_ATTEMPTS
                        and state.get("planning_issue") == "chain"
                        and state.get("planning_exhausted") is True
                        and not state.get("planning_fallback_used"))
        if "task_plan" not in state and not legacy_chain:
            state.pop("planning_attempts", None)
            state.pop("planning_issue", None)
            state.pop("planning_fallback_used", None)
            state.pop("planning_candidate", None)
        checkpoint.update("retry_wait", dispatch_mode="decomposed", integration_origin=base,
                          technical_failures=0, retry_after=0, retry_seconds=0,
                          planning_exhausted=False, manual_pause=False)
        if manual:
            hold.unlink(missing_ok=True)
    except Exception as exc:
        # No command line, repository path or model output in UI diagnostics.
        reasons = {
            "Project not authorized locally": "projet non inscrit ou desactive",
            "Requires manual review": "etat incomplet ou resultat existant, revue necessaire",
            "Project not ready": "autorisation, depot ou modifications locales a verifier",
            "Test profile missing": "profil de tests absent",
            "Stale resume request": "demande expiree ou etat modifie",
            "Baseline failed": "tests initiaux en echec",
            "Model unavailable": "modele Qwen absent",
            "Archive locale invalide.": "Node absent sous Ubuntu et archive locale indisponible",
        }
        reason = reasons.get(str(exc), type(exc).__name__)
        result.write_text("Reprise refusee - " + reason, encoding="ascii")
        return False
    result.write_text("Controles valides. Reprise locale autorisee.", encoding="ascii")
    return True
