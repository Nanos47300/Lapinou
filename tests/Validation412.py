"""Independent V4.12 rehearsal. No live mailbox, project, branch, or push."""
import argparse
import json
import os
import sys
import tempfile
import time
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
sys.path[:0] = [str(ROOT), str(ROOT / "bridge")]
import private_worker as worker
import spool
from bridge import project_checkpoint as cp, project_workspace as ws
from bridge import project_registry as reg, project_adapters as adapters
from bridge import project_runner as runner
from bridge import project_decomposed_engine as engine
from bridge import project_finalization as final, project_recovery as recovery
from bridge.project_integration import current_commit
from bridge.ollama_probe import MODEL, request


def require(ok, message):
    if not ok:
        raise RuntimeError(message)


def forbidden(*args, **kwargs):
    raise AssertionError("Unexpected external delivery")


def rehearsal(temp, real):
    repo = temp / "r"
    repo.mkdir()
    git = lambda *args: ws.git(repo, *args)
    os.environ.update(LOCALAPPDATA=str(temp), GIT_ALLOW_PROTOCOL="file",
                      LAPINOU_PROJECT_EXECUTION="1", LAPINOU_DECOMPOSED_EXECUTION="1")
    git("init", "-q", "-b", "dev")
    git("config", "user.name", "Lapinou local test")
    git("config", "user.email", "test@example.invalid")
    git("config", "commit.gpgsign", "false")
    remote = "https://github.com/example/offline.git"
    git("remote", "add", "origin", remote)
    (repo / "README.md").write_text("Python arithmetic exercise\n")
    git("add", "README.md")
    git("commit", "-qm", "base")
    base = git("rev-parse", "HEAD")
    reg.CONFIG = temp / "projects.json"
    reg.CONFIG.write_text(json.dumps({"test": dict(enabled=True, root=str(repo),
                                                    remote=remote, branch="dev")}))
    cp.ROOT = temp / "cp"
    ws.WORKSPACE_ROOT = temp / "w"
    worker.exchange.ROOT = temp / "mail"
    spool.ROOT = temp / "spool"
    final.deliver_consolidated = forbidden
    phases = []
    calls = []
    original = worker.activity
    original_build = adapters.build_adapters
    original_git = ws.git

    def local_source(root, *args):
        if args == ("fetch", "origin", "dev"):
            return ""
        if args == ("rev-parse", "FETCH_HEAD"):
            return base
        return original_git(root, *args)

    engine.git = local_source

    def activity(mid, phase, kind, **info):
        original(mid, phase, kind, **info)
        print(mid, phase, info, flush=True)
        phases.append(phase)
        if phase == "task_execution" and info["completed"] == 1 and not calls:
            calls.append("interrupted")
            raise InterruptedRehearsal()

    worker.activity = activity

    def mission(number):
        m = dict(id="TEST-" + str(number), public_test=True, type="project_development_v1",
                 project="test", instruction=(
                     "Exactly two ordered tasks. First create only addition.py defining add(a,b) "
                     "returning a+b. Then create only double.py importing add from addition and "
                     "defining twice(x) returning add(x,x). Only these two files. No tests or docs. "
                     "An external runner tests each step. Each task implements only its own file."))
        path = temp / (m["id"] + ".json")
        path.write_text(json.dumps(m))
        worker.exchange.receive = lambda: [path]
        return m

    def print_failure(m):
        state = cp.Checkpoint(m).data
        print("DIAGNOSTIC", state.get("error_type"), state.get("failure_frames", []))
        for key, task in state.get("task_plan", {}).items():
            result = task.get("last_result", {})
            print("TASK", key, task["status"], "attempts", task["attempts"],
                  "errors", task.get("errors", []), "result", result.get("status"),
                  "audit", result.get("audit", {}).get("passed"),
                  "tests", result.get("tests", {}).get("passed"), flush=True)

    def run_until_report(m):
        # The real mailbox polls again after a delay. Keep this isolated
        # workspace alive for exactly the same recovery window.
        pending = spool.ROOT / (m["id"] + ".json")
        for _ in range(recovery.MAX_FAILURES + 1):
            worker.run()
            if pending.is_file():
                return
            state = cp.Checkpoint(m).data
            if (state.get("stage") != "retry_wait"
                    or state.get("technical_failures", 0) >= recovery.MAX_FAILURES):
                break
            wait = max(0, state["retry_after"] - time.time())
            if wait > max(recovery.DELAYS) + 1:
                break
            print("RETRY", state.get("error_type"), "failure", state["technical_failures"],
                  "wait seconds", round(wait, 1), flush=True)
            time.sleep(wait + 0.05)
        print_failure(m)
        raise RuntimeError("No report within the worker recovery budget")

    def status(m):
        p = spool.ROOT / (m["id"] + ".json")
        if not p.exists():
            print_failure(m)
            raise RuntimeError("No report after resume")
        return spool.load(p)

    if real:
        models = {m["name"] for m in request("/api/tags")["models"]}
        require(MODEL in models, "Missing " + MODEL)
        config = temp / "tests.json"
        def isolated(root, project):
            code = "from addition import add; assert add(2, 3)==5 and add(0,-2)==-2"
            if (root / "double.py").exists() or root.parent.name.startswith("FINAL-"):
                code += "; from double import twice; assert twice(7)==14 and twice(-2)==-4"
            config.write_text(json.dumps({"test": [["/usr/bin/python3", "-c", code]]}))
            if sys.platform == "linux":
                # Ubuntu test driver only. Use the candidate's isolation policy
                # directly, without the Windows wsl.exe / wslpath transport.
                import subprocess
                command, = json.loads(config.read_text())["test"]
                assert command == ["/usr/bin/python3", "-c", code]
                check = subprocess.run(
                    ["/usr/bin/timeout", "--kill-after=5s", "300s", *runner.PREFIX,
                     "--ro-bind", str(root), "/work", "--ro-bind", "/dev/null", "/work/.git",
                     "--chdir", "/work", *command],
                    stdin=subprocess.DEVNULL, capture_output=True, timeout=320)
                result = dict(passed=check.returncode == 0,
                              steps=[dict(exit_code=check.returncode)])
            else:
                result = runner.run(root, project, config)
            print("BUBBLEWRAP passed", result["passed"], "exit codes",
                  [s["exit_code"] for s in result.get("steps", [])], flush=True)
            return result
        def local_adapters():
            return dict(original_build(), runner=isolated, delivery=forbidden)
        adapters.build_adapters = local_adapters
    else:
        # Exercise the actual retry state transition without a 30 s CI delay.
        recovery.DELAYS = (1,) * recovery.MAX_FAILURES
        audit_calls = {"batch": 0, "synthesis": 0}

        def mock_model(prompt, *, output_format="json"):
            if "Louis:" in prompt:
                require(output_format == adapters.REVIEW_SCHEMA, "Audit schema missing")
                if "Louis: audit this batch" in prompt:
                    audit_calls["batch"] += 1
                if "Louis: review the combined" in prompt:
                    audit_calls["synthesis"] += 1
                    if audit_calls["synthesis"] <= 2:
                        return '{"passed":true,"reason":null}'
                return '{"passed":true,"reason":"fixture"}'
            if prompt.startswith("You are a software project planner"):
                return json.dumps({"tasks": [dict(id="A", instruction="first"),
                                             dict(id="B", instruction="second", depends_on=["A"])]})
            if prompt.startswith("Select existing"):
                raise AssertionError("Unexpected selection on a small project")
            if prompt.startswith("Implement"):
                second = "Current task:\\nsecond" in prompt
                name = "double.py" if second else "addition.py"
                code = ("from addition import add\ndef twice(x): return add(x,x)\n"
                        if second else "def add(a,b): return a+b\n")
                return json.dumps({"edits": [dict(path=name, content=code)]})
            raise AssertionError("Unknown prompt")
        adapters.generate = mock_model
        def simulated(root, project):
            require((root / "addition.py").is_file(), "Missing first file")
            if root.parent.name.startswith("FINAL-"):
                require((root / "double.py").is_file(), "Missing second file")
            return dict(passed=True)
        adapters.build_adapters = lambda: dict(original_build(), runner=simulated, delivery=forbidden)

    m = mission(41201)
    try:
        run_until_report(m)
    except InterruptedRehearsal:
        pass
    else:
        print_failure(m)
        raise RuntimeError("First validated task did not reach the interruption checkpoint")
    first = current_commit(repo, m["id"])
    require(first != base and git("rev-parse", first + "^") == base, "Invalid first commit")
    os.environ["LAPINOU_DECOMPOSED_EXECUTION"] = "0"
    run_until_report(m)
    report = status(m)
    spool.enqueue(m["id"], report)
    try:
        spool.enqueue(m["id"], dict(report, status="conflict"))
    except RuntimeError:
        require(status(m) == report, "Pending report overwritten")
    else:
        raise AssertionError("Conflicting report accepted")
    if report["status"] != "validated_local":
        print_failure(m)
        validation = report.get("validation", {})
        print("FINAL", report["status"], "audit", validation.get("audit_passed"),
              "tests", validation.get("tests_passed"), flush=True)
    require(report["status"] == "validated_local" and report["publication_blocked"], report["status"])
    require(report["summary"]["completed"] == 2 and phases.count("programming") == 2,
            "Unexpected repeated work")
    last = current_commit(repo, m["id"])
    require(git("rev-parse", last + "^") == first, "Invalid ancestry")
    require(git("diff", "--name-only", base, last).splitlines() == ["addition.py", "double.py"],
            "Unexpected files")
    require(git("rev-parse", "HEAD") == base and not git("status", "--porcelain"), "Source changed")
    require("global_testing" in phases and "integration" in phases, "Missing telemetry")
    history = temp / "Lapinou" / "bridge-test" / "agent-history.json"
    events = json.loads(history.read_text(encoding="utf-8"))["events"]
    require(events[-1]["phase"] == "validated_local" and
            events[-1]["completed"] == events[-1]["total"] == 2, "Lost final count")
    require(all(e.get("ended_at") is not None for e in events), "Unclosed stage")
    require(any(e["agent"] == "Livreur" and e["phase"] == "task_delivery"
                for e in events), "Missing local delivery")
    require(any(e["agent"] == "Louis" and e["phase"] == "global_audit"
                and "task" not in e and e["completed"] == 2 for e in events), "Missing audit")
    print("PASS timeline, local delivery and global progress")
    print("PASS 2 tasks, saved plan, resume, local validation, checkout unchanged")
    if not real:
        require(audit_calls == {"batch": 1, "synthesis": 3}, "Unexpected audit calls")
        require(phases.count("retry_wait") == 1 and phases.count("global_testing") == 1,
                "Invalid recovery after malformed synthesis")
        require(cp.Checkpoint(m).data.get("technical_failures") == 0, "Failure count not reset")
        print("PASS malformed synthesis, scheduled retry, cached batch, no repeated task")
        denied = final.finalize_mission(m, runner=forbidden, auditor=lambda *a: dict(passed=False))
        require(denied["status"] == "validation_failed", "Negative audit accepted")
        blocked = final.finalize_mission(m, runner=lambda *a: dict(passed=False, infrastructure_error=True))
        require(blocked["status"] == "blocked", "Infrastructure failure misclassified")
        print("PASS negative audit and unavailable runner")
        m = mission(41202)
        c = cp.Checkpoint(m)
        c.data.update(base=base, final_report={"status": "no_changes"})
        c.save()
        os.environ["LAPINOU_DECOMPOSED_EXECUTION"] = "1"
        worker.run()
        require(cp.Checkpoint(m).data["dispatch_mode"] == "classic"
                and status(m)["status"] == "no_changes", "Classic route changed")
        print("PASS legacy checkpoint")
    worker.activity = original
    adapters.build_adapters = original_build
    return {"first": first, "last": last, "status": report["status"]}


class InterruptedRehearsal(BaseException):
    pass


if __name__ == "__main__":
    parser = argparse.ArgumentParser()
    parser.add_argument("--real", action="store_true")
    parser.add_argument("--hours", type=float, default=0)
    args = parser.parse_args()
    require(sys.version_info[:2] == (3, 12), "Use Python 3.12")
    require(not args.hours or (args.real and 0 < args.hours <= 168), "Invalid duration")
    print("REAL Ollama + Bubblewrap" if args.real else "SIMULATED agents + real Git", flush=True)
    started = time.monotonic()
    count = 0
    while True:
        with tempfile.TemporaryDirectory(dir=ROOT.parent, prefix="L") as name:
            try:
                result = rehearsal(Path(name).resolve(), args.real)
            except Exception as exc:
                print("STOP", type(exc).__name__, "completed cycles", count,
                      "elapsed seconds", int(time.monotonic() - started), flush=True)
                raise
        count += 1
        elapsed = time.monotonic() - started
        print(json.dumps(dict(real=args.real, completed=count, seconds=elapsed, **result)), flush=True)
        if elapsed >= args.hours * 3600:
            break
