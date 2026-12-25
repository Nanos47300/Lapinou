"""Fault injection tests. No production state, GitHub or local model required."""
from pathlib import Path
import io
import json
import sys
import tempfile
import unittest
from unittest.mock import patch

sys.path.insert(0, str(Path(__file__).resolve().parents[1]))
from bridge import ollama_probe, project_checkpoint, project_recovery
from bridge.project_orchestrator import execute_plan
from bridge.project_planner import validate_plan
from bridge.project_audit_cache import cached_review


class Continuity(unittest.TestCase):
    def setUp(self):
        directory = tempfile.TemporaryDirectory()
        self.addCleanup(directory.cleanup)
        self.root = Path(directory.name)
        mock = patch.object(project_checkpoint, "ROOT", self.root)
        mock.start()
        self.addCleanup(mock.stop)
        self.m = dict(id="TEST-41210", project="fixture",
                      type="project_development_v1", instruction="test")
        self.plan = [dict(id="A", instruction="bad"),
                     dict(id="B", instruction="dependent", depends_on=["A"]),
                     dict(id="C", instruction="independent")]

    def run_plan(self, failure):
        def execute(task):
            if "\nbad\n" in task["instruction"]:
                raise failure
            self.assertIn("\nindependent\n", task["instruction"])
            return dict(status="completed")
        result = execute_plan(project_checkpoint.Checkpoint(self.m), self.m,
                              lambda _: json.dumps(dict(tasks=self.plan)), execute)
        self.assertEqual(result["status"], "partial")
        self.assertEqual(result["tasks"]["B"]["status"], "blocked")
        self.assertEqual(result["tasks"]["C"]["status"], "completed")
        restored = execute_plan(project_checkpoint.Checkpoint(self.m), self.m,
                                self.fail, self.fail)
        self.assertEqual(result, restored)
        return result["tasks"]["A"]

    def test_timeout(self):
        self.assertEqual(self.run_plan(TimeoutError())["attempts"], 3)

    def test_access_denied(self):
        outcome = self.run_plan(PermissionError("private content"))
        self.assertEqual(outcome["attempts"], 1)
        self.assertNotIn("private content", str(outcome["errors"]))

    def test_cycle(self):
        self.plan[0]["depends_on"] = ["B"]
        with self.assertRaises(ValueError):
            validate_plan(self.plan)

    def test_changed_mission(self):
        project_checkpoint.Checkpoint(self.m)
        with self.assertRaises(RuntimeError):
            project_checkpoint.Checkpoint(dict(self.m, instruction="different"))

    def test_budget(self):
        with patch.object(project_recovery, "engine_revision", return_value="v1"):
            for i in range(5):
                outcome = project_recovery.failure(self.m, "TimeoutError")
                self.assertEqual(outcome["exhausted"], i == 4)
                self.assertFalse(project_recovery.ready(self.m))
        with patch.object(project_recovery, "engine_revision", return_value="v2"):
            self.assertTrue(project_recovery.ready(self.m))

    def test_damaged_cache(self):
        root = self.root / "checkout"
        cached_review(root, "review", lambda _: '{"passed":true,"reason":"ok"}')
        next((self.root / "audit").glob("*.json")).write_text("bad")
        negative = '{"passed":false,"reason":"invalid"}'
        self.assertEqual(cached_review(root, "review", lambda _: negative), negative)

    @patch.object(ollama_probe, "publish_progress")
    @patch("urllib.request.urlopen")
    def test_progress(self, urlopen, progress):
        urlopen.return_value = io.BytesIO(b'{"response":"a"}\n{"response":"b","done":true}\n')
        with patch.object(ollama_probe.time, "monotonic", side_effect=[1000, 1000, 1305, 1305]):
            result = ollama_probe.request("/api/generate", dict(stream=True, prompt="x"*45000))
        self.assertEqual(result["response"], "ab")
        self.assertEqual(urlopen.call_args.kwargs["timeout"], 600)
        self.assertEqual(progress.call_args.args[-1], "stream_finished")

    @patch.object(ollama_probe, "publish_progress")
    @patch("urllib.request.urlopen")
    def test_truncated_stream(self, urlopen, progress):
        urlopen.return_value = io.BytesIO(b'{"response":"incomplete"}\n')
        with self.assertRaises(RuntimeError):
            ollama_probe.request("/api/generate", dict(stream=True))


if __name__ == "__main__":
    unittest.main(verbosity=2)
