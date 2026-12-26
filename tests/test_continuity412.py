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
from bridge.project_orchestrator import execute_plan, diagnostic
from bridge.project_programmer import make_programmer, select_existing
from bridge.project_planner import validate_plan
from bridge.project_audit_cache import cached_review, InvalidAuditResponse, REVIEW_SCHEMA
from bridge import project_adapters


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

    def test_new_file_in_tiny_project(self):
        checkout = self.root / "checkout"
        checkout.mkdir()
        (checkout / "README.md").write_text("Python arithmetic exercise")
        def respond(prompt):
            self.assertTrue(prompt.startswith("Implement"))
            context = json.loads(prompt.split("\n", 1)[1])
            self.assertEqual(list(context["sources"]), ["README.md"])
            return json.dumps({"edits": [{"path": "addition.py",
                                          "content": "def add(a,b): return a+b\n"}]})
        with patch("bridge.project_programmer.git", side_effect=["README.md\0", ""]):
            make_programmer(respond)(checkout, "Create addition.py")
        self.assertTrue((checkout / "addition.py").is_file())

    def test_requested_new_file_does_not_authorize_read(self):
        inventory = {"old.py": 1}
        selected = select_existing(self.root, inventory, {"addition.py"}, set(),
                                   "Create addition.py", lambda _: '{"files":["addition.py","old.py"]}')
        self.assertEqual(selected, {"old.py"})
        self.assertEqual(inventory, {"old.py": 1})
        self.assertFalse((self.root / "addition.py").exists())

    def test_protected_and_unlisted_sources(self):
        (self.root / "private.py").write_text("not in inventory")
        for path in ["private.py", "../outside.py", ".git/config", "secret.py", "image.exe"]:
            with self.subTest(path=path):
                with self.assertRaises(PermissionError) as error:
                    select_existing(self.root, {}, {path}, set(), "test",
                                    lambda _: json.dumps({"files": [path]}))
                self.assertNotIn(path, diagnostic(error.exception))
        self.assertIn("Invalid selected source", diagnostic(PermissionError("Invalid selected source")))

    def test_selection_repair(self):
        responses = iter(['{"files":["unknown.py"]}', '{"files":["old.py"]}'])
        selected = select_existing(self.root, {"old.py": 1}, set(), set(),
                                   "edit", lambda _: next(responses))
        self.assertEqual(selected, {"old.py"})

    def test_protected_edit_still_refused(self):
        checkout = self.root / "checkout"
        checkout.mkdir()
        with patch("bridge.project_programmer.git", side_effect=["", ""]):
            with self.assertRaises(PermissionError):
                make_programmer(lambda _: '{"edits":[{"path":"secret.py","content":"x"}]}')(
                    checkout, "create secret.py")
        self.assertFalse((checkout / "secret.py").exists())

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

    def test_schema_for_audits_only(self):
        with patch.object(project_adapters, "request", return_value={
                "done": True, "response": '{"passed":true,"reason":"ok"}'}) as send:
            project_adapters.generate_review("a")
            self.assertEqual(send.call_args.args[1]["format"], REVIEW_SCHEMA)
            project_adapters.generate("b")
            self.assertEqual(send.call_args.args[1]["format"], "json")

    def test_repair_format_then_reuse(self):
        root = self.root / "checkout"
        good = '{"passed":true,"reason":"verified"}'
        answers = iter(['{"passed":true}', good])
        self.assertEqual(cached_review(root, "format", lambda _: next(answers)), good)
        self.assertEqual(cached_review(root, "format", self.fail), good)

    def test_invalid_synthesis_does_not_pass(self):
        root = self.root / "checkout"
        for raw in ['{"passed":true,"reason":null}', '{"passed":"true","reason":"x"}',
                    '{"passed":false,"passed":true,"reason":"x"}', '{}', '[]', '...',
                    '{"passed":true,"reason":"  "}', '{"passed":1,"reason":"x"}']:
            with self.subTest(raw=raw):
                answers = iter([raw, raw])
                with self.assertRaises(InvalidAuditResponse):
                    cached_review(root, "check", lambda _: next(answers))
                self.assertEqual(list(answers), [])
        self.assertFalse(list((self.root / "audit").glob("*.json")))

    def test_no_retry_after_rejection(self):
        for raw in ['{"passed":false,"reason":"defect"}', '{"passed":false}']:
            answers = iter([raw])
            result = cached_review(self.root / "checkout", "declined", lambda _: next(answers))
            self.assertIs(json.loads(result)["passed"], False)
        self.assertFalse(list((self.root / "audit").glob("*.json")))

    def test_damaged_cache(self):
        root = self.root / "checkout"
        cached_review(root, "review", lambda _: '{"passed":true,"reason":"ok"}')
        next((self.root / "audit").glob("*.json")).write_text("bad")
        negative = '{"passed":false,"reason":"invalid"}'
        self.assertEqual(cached_review(root, "review", lambda _: negative), negative)

    @patch.object(ollama_probe, "publish_progress")
    @patch("http.client.HTTPConnection")
    def test_progress(self, urlopen, progress):
        response = urlopen.return_value.getresponse.return_value.__enter__.return_value
        response.status = 200
        response.readline.side_effect = io.BytesIO(b'{"response":"a"}\n{"response":"b","done":true}\n').readline
        with patch.object(ollama_probe.time, "monotonic", side_effect=[1000, 1000, 1305, 1305]):
            result = ollama_probe.request("/api/generate", dict(stream=True, prompt="x"*45000))
        self.assertEqual(result["response"], "ab")
        self.assertEqual([x.args[0] for x in urlopen.return_value.sock.settimeout.call_args_list], [1230, 180])
        self.assertEqual(progress.call_args.args[-1], "stream_finished")

    @patch.object(ollama_probe, "publish_progress")
    @patch("http.client.HTTPConnection")
    def test_truncated_stream(self, urlopen, progress):
        response = urlopen.return_value.getresponse.return_value.__enter__.return_value
        response.status = 200
        response.readline.side_effect = io.BytesIO(b'{"response":"incomplete"}\n').readline
        with self.assertRaises(RuntimeError):
            ollama_probe.request("/api/generate", dict(stream=True))


if __name__ == "__main__":
    unittest.main(verbosity=2)
