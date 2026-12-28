"""Fault injection for the 4.12.2 desktop bridge. No live model or user files."""
import hashlib
import os
from contextlib import nullcontext
import json
import sys
import tempfile
import unittest
from pathlib import Path
from unittest.mock import patch

sys.path.insert(0, str(Path(__file__).resolve().parents[1]))
from bridge import ollama_probe, project_checkpoint as cp, project_node as node
from bridge import project_resume as resume, project_runner, project_programmer
from bridge.project_decomposition import create_plan, check_work
from bridge.project_registry import Project


class Candidate(unittest.TestCase):
    def setUp(self):
        temp = tempfile.TemporaryDirectory()
        self.addCleanup(temp.cleanup)
        self.root = Path(temp.name).resolve()
        self.enterContext(patch.object(cp, "ROOT", self.root / "checkpoints"))
        self.mid = "TEST-41220"
        self.mission = dict(id=self.mid, project="demo", instruction="demo")
        self.c = cp.Checkpoint(self.mission)
        self.c.update("recovery_required", technical_failures=5, error_type="TimeoutError")
        self.marker = self.root / (self.mid + ".resume")
        self.target = self.root / "outbox"
        self.pending = self.root / "pending"
        self.token = hashlib.sha256(self.c.path.read_bytes()).hexdigest()

    def consume(self):
        return resume.consume(self.mission, self.pending, self.target)

    def test_setup_loop_corrected(self):
        plans = iter([[dict(id="a", instruction="Create an isolated Git repository")],
                      [dict(id="a", instruction="Edit parser"), dict(id="b", instruction="Edit GUI")]])
        result = create_plan("update", lambda _: json.dumps(dict(tasks=next(plans))))
        self.assertEqual(len(result), 2)

    def test_serial_needs_reasons(self):
        chain = [dict(id=str(n), instruction="edit", depends_on=[str(n-1)] if n else [])
                 for n in range(24)]
        with self.assertRaises(ValueError):
            check_work(chain)
        for t in chain:
            t["dependency_reason"] = "Imports the preceding interface"
        check_work(chain)
        self.assertEqual(chain[1]["depends_on"], ["0"])

    @patch.object(ollama_probe, "publish_progress")
    @patch("http.client.HTTPConnection")
    def test_initial_timeout(self, connection, progress):
        connection.return_value.getresponse.side_effect = TimeoutError
        with self.assertRaises(TimeoutError):
            ollama_probe.request("/api/generate", dict(stream=True))
        self.assertEqual(progress.call_args.args[-1], "first_timeout")
        connection.return_value.close.assert_called_once()

    @patch.object(ollama_probe, "publish_progress")
    @patch("http.client.HTTPConnection")
    def test_stalled_stream(self, connection, progress):
        response = connection.return_value.getresponse.return_value.__enter__.return_value
        response.status = 200
        response.readline.side_effect = [b'{"response":"hi"}\n', TimeoutError()]
        with self.assertRaises(TimeoutError):
            ollama_probe.request("/api/generate", dict(stream=True))
        self.assertEqual(progress.call_args.args[-1], "stream_stalled")

    def test_exclusive(self):
        with resume.exclusive(self.mid) as first, resume.exclusive(self.mid) as second:
            self.assertTrue(first)
            self.assertFalse(second)
        with resume.exclusive(self.mid) as again:
            self.assertTrue(again)

    @patch.object(resume, "preflight", return_value="b" * 40)
    def test_request_consumed_once(self, preflight):
        self.assertFalse(self.consume())
        self.marker.write_text(self.token)
        self.assertTrue(self.consume())
        self.assertFalse(self.consume())
        self.assertEqual(preflight.call_count, 1)
        state = cp.Checkpoint(self.mission).data
        self.assertEqual(state["technical_failures"], 0)
        self.assertEqual(state["manual_recovery"][0]["previous_failures"], 5)
        backup, = (self.root / "sauvegardes" / self.mid).glob("*.json")
        self.assertEqual(hashlib.sha256(backup.read_bytes()).hexdigest(), self.token)

    @patch.object(resume, "preflight", side_effect=PermissionError)
    def test_no_loss_on_failed_or_stale_request(self, preflight):
        for token in ("bad", self.token):
            self.marker.write_text(token)
            self.assertFalse(self.consume())
            self.assertFalse(self.marker.exists())
            self.assertEqual(cp.Checkpoint(self.mission).data, self.c.data)
        self.assertEqual(preflight.call_count, 1)

    @patch.object(resume, "preflight")
    def test_report_blocks_request(self, preflight):
        self.target.touch()
        self.marker.write_text(self.token)
        self.assertFalse(self.consume())
        preflight.assert_not_called()

    def test_project_scope(self):
        name = "backend/activation/permissions-v2-test.mjs"
        with self.assertRaises(PermissionError):
            project_programmer.allowed(self.root, name)
        with resume.exclusive(self.mid):
            node.ENABLED.set(True)
            self.assertEqual(project_programmer.allowed(self.root, name), self.root / name)
            for path in ["other.mjs", "a.py", "../outside.mjs", ".git/config"]:
                with self.assertRaises(PermissionError):
                    project_programmer.allowed(self.root, path)
        self.assertFalse(node.ENABLED.get())

    def test_node_gate(self):
        p = Project("cmr47", self.root, "https://github.com/example/demo.git", node.BRANCH)
        with self.assertRaises(PermissionError):
            project_runner.run(self.root, p)
        self.assertIn("--unshare-all", project_runner.PREFIX)
        self.assertIn("--clearenv", project_runner.PREFIX)
        self.assertIn("--ro-bind", project_runner.PREFIX)
        with self.assertRaises(PermissionError):
            node.stage(self.root, self.root / "staging")

    def test_register_then_resume(self):
        from bridge import project_registry as registry
        root = self.root
        (root / ".git").mkdir()
        config = root / "projects.json"
        self.enterContext(patch.object(registry, "CONFIG", config))
        self.enterContext(patch.dict(os.environ, LAPINOU_PROJECT_EXECUTION="1",
                                     LAPINOU_DECOMPOSED_EXECUTION="1"))
        self.marker.write_text(self.token)
        self.assertFalse(self.consume())
        self.assertEqual(cp.Checkpoint(self.mission).data, self.c.data)
        remote = "https://github.com/example/demo.git"
        config.write_text(json.dumps(dict(demo=dict(enabled=True, root=str(root),
                                                    branch="dev", remote=remote))))
        self.enterContext(patch.object(resume, "request", return_value={
            "models": [{"name": ollama_probe.MODEL}]}))
        self.enterContext(patch.object(project_runner, "profile", return_value=[["/usr/bin/python3"]]))
        self.enterContext(patch.object(project_runner, "run", return_value={"passed": True}))
        self.enterContext(patch.object(resume, "workspace", return_value=nullcontext(root)))
        self.enterContext(patch.object(resume, "git", side_effect=[
            remote, "", "", "a"*40, "a"*40, "a"*40, ""]))
        self.marker.write_text(self.token)
        self.assertTrue(self.consume())
        self.assertEqual(cp.Checkpoint(self.mission).data["integration_origin"], "a" * 40)

    def test_unrelated_task_survives_model_error(self):
        from bridge.project_orchestrator import execute_plan
        plan = [dict(id="one", instruction="first"), dict(id="two", instruction="second")]
        def execute(task):
            if "first" in task["instruction"]:
                raise ollama_probe.ModelResponseError()
            return dict(status="no_changes")
        report = execute_plan(self.c, dict(self.mission, type="project_development_v1"),
                              lambda _: json.dumps(dict(tasks=plan)), execute)
        self.assertEqual(report["status"], "partial")
        self.assertEqual(report["summary"]["completed"], 1)

    def test_inspection_is_folded_into_implementation(self):
        plan = [
            dict(id="A", instruction="Read and inspect existing permissions",
                 depends_on=[]),
            dict(id="B", instruction="Implement atomic creation and security checks",
                 depends_on=["A"]),
            dict(id="C", instruction="Add regression tests for invalid assignments",
                 depends_on=["B"]),
        ]
        result = create_plan("Implement atomic creation",
                             lambda _: json.dumps(dict(tasks=plan)))
        self.assertEqual(len(result), 1)
        self.assertIn("Read and inspect", result[0]["instruction"])
        self.assertIn("Implement atomic", result[0]["instruction"])
        self.assertIn("Add regression tests", result[0]["instruction"])

    def test_independent_inspection_triggers_replanning(self):
        invalid = [
            dict(id="A", instruction="Inspect current module", depends_on=[]),
            dict(id="B", instruction="Implement permission checks", depends_on=[]),
        ]
        valid = [dict(id="A", instruction="Implement permission checks and inspect code",
                      depends_on=[])]
        prompts = []
        plans = iter([invalid, valid])
        def generate(prompt):
            prompts.append(prompt)
            return json.dumps(dict(tasks=next(plans)))
        result = create_plan("Implement secure permissions", generate)
        self.assertEqual(len(prompts), 2)
        self.assertIn("standalone inspection task", prompts[1])
        self.assertEqual(result[0]["instruction"], valid[0]["instruction"])

    def test_ollama_timeout_preserves_running_task_and_dependencies(self):
        from bridge.project_orchestrator import execute_plan
        mission = dict(self.mission, type="project_development_v1")
        plan = [
            dict(id="A", instruction="Implement service", depends_on=[]),
            dict(id="B", instruction="Add regression tests", depends_on=["A"]),
        ]
        def generation(_):
            return json.dumps(dict(tasks=plan))
        def timeout(_):
            raise TimeoutError("local model stalled")
        with self.assertRaises(TimeoutError):
            execute_plan(self.c, mission, generation, timeout)
        state = self.c.data["task_plan"]
        self.assertEqual(state["A"]["status"], "running")
        self.assertEqual(state["A"]["attempts"], 1)
        self.assertEqual(state["B"]["status"], "pending")
        completed = []
        def execute(task):
            completed.append(task["id"])
            return dict(status="no_changes")
        report = execute_plan(self.c, mission, generation, execute)
        self.assertEqual(report["status"], "completed")
        self.assertEqual(report["summary"]["completed"], 2)
        self.assertEqual(self.c.data["task_plan"]["A"]["attempts"], 1)
        self.assertEqual(len(completed), 2)

    def test_tap(self):
        report = "# tests 68\n# pass 68\n# fail 0\n# cancelled 0\n# skipped 0\n# todo 0\n"
        self.assertTrue(node.test_result(0, report, 68)[0])
        for invalid in ("", report * 2, report.replace("todo 0", "todo 1")):
            self.assertFalse(node.test_result(0, invalid, 68)[0])
        self.assertFalse(node.test_result(1, report, 68)[0])


if __name__ == "__main__":
    unittest.main(verbosity=2)
