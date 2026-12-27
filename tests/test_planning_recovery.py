"""Simulate worker polls and restarts with a temporary repository and local responses."""
import hashlib
import json
import os
from pathlib import Path
import sys
import tempfile
import unittest
from unittest.mock import patch

ROOT = Path(__file__).resolve().parents[1]
sys.path[:0] = [str(ROOT), str(ROOT / "bridge")]
import private_worker as worker
from bridge import project_adapters as adapters, project_checkpoint as cp
from bridge import project_decomposed_engine as engine, project_recovery as recovery
from bridge import project_resume as resume, project_registry as registry
from bridge import project_decomposition as planner

class PlanningRecovery(unittest.TestCase):
    def setUp(self):
        temp = tempfile.TemporaryDirectory()
        self.addCleanup(temp.cleanup)
        self.root = Path(temp.name).resolve()
        self.enterContext(patch.object(cp, "ROOT", self.root / "checkpoints"))
        self.enterContext(patch.dict(os.environ, LOCALAPPDATA=str(self.root),
                                     LAPINOU_PROJECT_EXECUTION="1", LAPINOU_DECOMPOSED_EXECUTION="1"))
        self.project = registry.Project("demo", self.root, "https://github.com/demo/mock.git", "dev")
        self.enterContext(patch.object(registry, "get", return_value=self.project))
        self.enterContext(patch.object(engine, "get", return_value=self.project))
        self.enterContext(patch.object(engine, "git", return_value=self.project.remote))
        self.enterContext(patch.object(engine, "initialize"))
        self.send = self.enterContext(patch.object(adapters, "request"))
        self.m = dict(id="TEST-41230", type="project_development_v1", project="demo",
                      instruction="Synthetic mission with confidential details")
        self.pending = self.root / "pending"
        self.target = self.root / "outbox"
        state = cp.Checkpoint(self.m)
        state.data.update(integration_origin="a" * 40, dispatch_mode="decomposed")
        state.save()

    def poll(self):
        with resume.exclusive(self.m["id"]) as acquired:
            self.assertTrue(acquired)
            worker.process_project(self.m, self.pending, self.target)
        return cp.Checkpoint(self.m).data

    def retry(self):
        state = cp.Checkpoint(self.m)
        state.data["retry_after"] = 0
        state.save()
        return self.poll()

    def events(self):
        path = self.root / "Lapinou" / "bridge-test" / "agent-history.json"
        return json.loads(path.read_text(encoding="utf-8"))["events"]

    def serial(self, count=5, reason=None):
        tasks = [dict(id=str(n), instruction=f"Edit module {n}",
                      depends_on=[str(n-1)] if n else []) for n in range(count)]
        if reason is not None:
            for task in tasks[1:]:
                task["dependency_reason"] = reason
        return tasks

    def reply(self, tasks):
        return {"done": True, "response": json.dumps({"tasks": tasks})}

    def test_short_artifact_and_vague_reasons(self):
        for count in (5, 6):
            for reason in ("API", "Type User", "Schéma", "Import de A"):
                plan = self.serial(count, reason)
                planner.check_work(plan)
                self.assertEqual(plan[-1]["depends_on"], [str(count-2)])
            for reason in (None, "  ", "The previous task must be completed first",
                           "Il faut terminer la tâche précédente", "!!!"):
                with self.assertRaisesRegex(ValueError, "Serial plan"):
                    planner.check_work(self.serial(count, reason))
        independent = self.serial()
        independent[2]["depends_on"] = []
        planner.check_work(independent)

    def test_standalone_fallback_preserves_dependencies(self):
        prompts = []
        def generate(prompt):
            prompts.append(prompt)
            tasks = self.serial(2, "API") if len(prompts) == 4 else self.serial()
            return self.reply(tasks)["response"]
        plan = planner.create_plan(self.m["instruction"], generate)
        self.assertEqual(len(prompts), 4)
        self.assertIn("artificial ordering", prompts[1])
        self.assertIn("FINAL RECOVERY", prompts[3])
        self.assertIn(self.m["instruction"], prompts[3])
        self.assertEqual(plan[1]["depends_on"], ["0"])

    def test_fallback_does_not_bypass_validation(self):
        for bad, code in [(self.serial(9, "API"), "size_tasks"), 
                          (self.serial(2, "API"), "dependency"),
                          (self.serial(3, "API"), "dependency"),
                          (self.serial(1), "dependency"), (self.serial(1), "setup")]:
            if code == "dependency":
                bad[0]["depends_on"] = [{1: "0", 2: "unknown", 3: "2"}[len(bad)]]
            if code == "setup":
                bad[0]["instruction"] = "git clone private"
            with self.assertRaisesRegex(planner.PlanningError, code):
                planner._plan_once("mission", lambda _: self.reply(bad)["response"],
                                   {}, "chain", fallback=True)

    def exhaust_chain(self):
        self.send.return_value = self.reply(self.serial())
        for attempt in range(1, 4):
            state = self.retry()
            self.assertEqual(state["planning_attempts"], attempt)
            self.assertEqual(state["planning_issue"], "chain")
            self.assertEqual(state["stage"], "retry_wait")
            self.assertFalse(state["planning_exhausted"])
            self.assertEqual(self.poll(), state)
        self.assertEqual(self.send.call_count, 3)

    def test_worker_recovers_serial_plan_once(self):
        self.exhaust_chain()
        self.send.return_value = self.reply(self.serial(2, "Type User"))
        with patch.object(engine, "execute", return_value={"status": "no_changes"}) as run, \
             patch.object(engine, "current_commit", return_value="a" * 40), \
             patch("spool.enqueue"):
            state = self.retry()
            self.assertTrue(state["planning_fallback_used"])
            self.assertNotIn("planning_issue", state)
            self.assertEqual(state["task_plan"]["1"]["depends_on"], ["0"])
            self.assertEqual(state["task_plan"]["1"]["status"], "completed")
            self.assertEqual(run.call_count, 2)
            self.poll()
            self.assertEqual(run.call_count, 2)
        self.assertEqual(self.send.call_count, 4)
        self.assertIn("FINAL RECOVERY", self.send.call_args.args[1]["prompt"])
        self.assertEqual([e["attempt"] for e in self.events() if e["phase"] == "planning"],
                         [1, 2, 3, 4])

    def test_failed_fallback_remains_bounded(self):
        self.exhaust_chain()
        bad = self.serial(2, "do the previous task first")
        bad[1]["instruction"] = "X" * 2000
        self.send.return_value = self.reply(bad)
        state = self.retry()
        self.assertEqual(state["stage"], "recovery_required")
        self.assertTrue(state["planning_exhausted"])
        self.assertEqual(state["planning_issue"], "chain")
        self.assertNotIn("task_plan", state)
        self.assertEqual(self.poll(), state)
        self.assertEqual(self.send.call_count, 4)
        self.assertNotIn("confidential", json.dumps(self.events()))

    def test_worker_compacts_serial_plan_once(self):
        self.exhaust_chain()
        original = self.serial(4)
        self.send.return_value = self.reply(original)

        with patch.object(engine, "execute", return_value={"status": "no_changes"}) as run, \
             patch.object(engine, "current_commit", return_value="a" * 40), \
             patch("spool.enqueue"):

            state = self.retry()

            self.assertTrue(state["planning_fallback_used"])
            self.assertNotIn("planning_issue", state)
            self.assertEqual(len(state["task_plan"]), 1)

            task = state["task_plan"]["COMPACT"]
            self.assertEqual(task["status"], "completed")
            self.assertEqual(task["depends_on"], [])

            for item in original:
                self.assertIn(item["instruction"], task["instruction"])

            self.assertEqual(run.call_count, 1)
            self.poll()
            self.assertEqual(run.call_count, 1)

        self.assertEqual(self.send.call_count, 4)
        payload = self.send.call_args.args[1]
        self.assertEqual(payload["format"], planner.FALLBACK_SCHEMA)
        self.assertEqual(payload["options"]["num_predict"], 4096)

    def test_interrupted_fallback_never_replayed(self):
        self.exhaust_chain()
        self.send.side_effect = KeyboardInterrupt
        with self.assertRaises(KeyboardInterrupt):
            self.retry()
        state = self.poll()
        self.assertEqual(state["planning_issue"], "interrupted")
        self.assertTrue(state["planning_fallback_used"])
        self.assertEqual(state["stage"], "recovery_required")
        self.assertEqual(self.poll(), state)
        self.assertEqual(self.send.call_count, 4)

    def test_legacy_chain_waits_for_checked_approval_and_archives_original(self):
        checkpoint = cp.Checkpoint(self.m)
        checkpoint.update("recovery_required", planning_attempts=3, planning_issue="chain",
                          planning_exhausted=True, technical_failures=3, error_type="PlanningError")
        before = checkpoint.path.read_bytes()
        self.assertEqual(self.poll(), checkpoint.data)
        self.send.assert_not_called()
        marker = self.root / (self.m["id"] + ".resume")
        marker.write_text(hashlib.sha256(before).hexdigest())
        with patch.object(resume, "preflight", return_value="a" * 40) as verify, \
             patch.object(engine, "execute", return_value={"status": "no_changes"}), \
             patch.object(engine, "current_commit", return_value="a" * 40), \
             patch("spool.enqueue"):
            self.send.return_value = self.reply(self.serial(2, "API"))
            state = self.poll()
            verify.assert_called_once()
            self.assertEqual(state["planning_attempts"], 3)
            self.assertTrue(state["planning_fallback_used"])
            self.assertEqual(state["integration_origin"], "a" * 40)
            self.assertEqual(state["task_plan"]["0"]["status"], "completed")
            self.assertEqual(state["history"][0], checkpoint.data["history"][0])
            self.assertEqual(self.send.call_count, 1)
            self.assertIn("FINAL RECOVERY", self.send.call_args.args[1]["prompt"])
        backup, = (self.root / "sauvegardes" / self.m["id"]).glob("*.json")
        self.assertEqual(backup.read_bytes(), before)
        self.assertFalse(marker.exists())

    def test_saved_plan_has_priority_over_chain_recovery(self):
        checkpoint = cp.Checkpoint(self.m)
        tasks = planner.validate_plan(self.serial(2))
        tasks["0"].update(status="completed", attempts=1, result={"status": "no_changes"})
        checkpoint.data.update(task_plan=tasks, planning_attempts=3, planning_issue="chain")
        checkpoint.save()
        scheduler = planner.ensure_plan(cp.Checkpoint(self.m), self.m["instruction"], self.send)
        self.assertEqual(scheduler.tasks["0"], tasks["0"])
        self.assertEqual(scheduler.next_task()["id"], "1")
        self.send.assert_not_called()

    def test_bad_plan_capped_across_polls_and_restart(self):
        self.send.return_value = {"done": True, "response": '{"tasks":[]}'}
        for attempt in range(1, 4):
            state = self.retry()
            self.assertEqual(state["planning_attempts"], attempt)
            self.assertEqual(state["planning_issue"], "size_tasks")
            self.assertEqual(self.send.call_count, attempt)
            self.assertEqual(self.poll(), state)
        self.assertEqual(state["stage"], "recovery_required")
        self.assertTrue(state["planning_exhausted"])
        self.assertFalse(recovery.ready(self.m))
        self.assertNotIn("task_plan", state)
        self.assertEqual(self.send.call_count, 3)
        self.assertEqual([e["attempt"] for e in self.events() if e["phase"] == "planning"], [1, 2, 3])
        self.assertEqual(self.events()[-1]["planning_issue"], "size_tasks")
        self.assertNotIn("confidential", json.dumps(self.events()))
        self.assertFalse(self.pending.exists())
        self.assertFalse(self.target.exists())

    def test_truncated_then_corrected_and_reused(self):
        self.send.side_effect = [
            {"done": True, "done_reason": "length", "response": "private text"},
            {"done": True, "response": '{"tasks":[{"id":"a","instruction":"Edit file","depends_on":[]}]}'},
        ]
        self.assertEqual(self.poll()["planning_issue"], "truncated")
        payload = self.send.call_args.args[1]
        self.assertEqual(payload["format"], planner.PLAN_SCHEMA)
        self.assertEqual(payload["options"]["num_predict"], 4096)
        self.assertNotIn("private text", json.dumps(self.events()))
        # No real model, execution or remote delivery in this test.
        with patch.object(engine, "execute", return_value={"status": "no_changes"}), \
             patch.object(engine, "current_commit", return_value="a" * 40), \
             patch("spool.enqueue"):
            state = self.retry()
            self.assertEqual(state["task_plan"]["a"]["status"], "completed")
            self.assertNotIn("planning_issue", state)
            self.assertIn('"previous_error": "truncated"', self.send.call_args.args[1]["prompt"])
            self.poll()
        self.assertEqual(self.send.call_count, 2)
        self.assertEqual(len([e for e in self.events() if e["phase"] == "planning"]), 2)

    def test_new_cycle_after_four_legacy_incidents(self):
        state = cp.Checkpoint(self.m)
        state.update("retry_wait", technical_failures=4, error_type="RuntimeError", retry_after=0)
        self.send.side_effect = TimeoutError("private message")
        result = self.poll()
        self.assertEqual(result["planning_issue"], "timeout")
        self.assertEqual(result["stage"], "recovery_required")
        self.assertEqual(result["technical_failures"], 5)
        self.assertEqual(self.poll(), result)
        self.assertEqual(self.send.call_count, 1)
        self.assertNotIn("private message", json.dumps(result))

    def test_manual_pause_preserves_progress_and_does_not_consume_attempts(self):
        hold = cp.pause_path(self.m["id"])
        hold.touch()
        state = self.poll()
        self.assertTrue(state["manual_pause"])
        self.assertEqual(state["technical_failures"], 0)
        self.assertEqual(self.poll(), state)
        self.assertEqual(self.events()[-1]["phase"], "manual_pause")
        self.send.assert_not_called()
        marker = self.root / (self.m["id"] + ".resume")
        marker.write_text(hashlib.sha256(cp.Checkpoint(self.m).path.read_bytes()).hexdigest())
        with patch.object(resume, "preflight", side_effect=PermissionError):
            self.assertFalse(resume.consume(self.m, self.pending, self.target))
        self.assertTrue(hold.exists())
        self.assertEqual(self.poll(), state)
        marker.write_text(hashlib.sha256(cp.Checkpoint(self.m).path.read_bytes()).hexdigest())
        with patch.object(resume, "preflight", return_value="a" * 40):
            self.assertTrue(resume.consume(self.m, self.pending, self.target))
        self.assertFalse(hold.exists())
        self.assertFalse(cp.Checkpoint(self.m).data["manual_pause"])

    def test_pause_between_tasks_leaves_the_other_task_pending(self):
        self.send.return_value = {"done": True, "response": json.dumps({"tasks": [
            {"id": "a", "instruction": "first"}, {"id": "b", "instruction": "second"}]})}
        def task(*args, **kwargs):
            cp.pause_path(self.m["id"]).touch()
            return {"status": "no_changes"}
        with patch.object(engine, "execute", side_effect=task) as execute, \
             patch.object(engine, "current_commit", return_value="a" * 40):
            state = self.poll()
            self.assertEqual(state["task_plan"]["a"]["status"], "completed")
            self.assertEqual(state["task_plan"]["b"]["status"], "pending")
            self.assertEqual(state["technical_failures"], 0)
            self.assertEqual(self.poll(), state)
            self.assertEqual(execute.call_count, 1)
        self.assertEqual(self.send.call_count, 1)
        self.assertFalse(self.pending.exists())

    def test_pause_does_not_block_an_independent_mission(self):
        cp.pause_path(self.m["id"]).touch()
        self.assertTrue(self.poll()["manual_pause"])
        self.m = dict(self.m, id="TEST-41231")
        self.send.return_value = {"done": True, "response": '{"tasks":[]}'}
        state = cp.Checkpoint(self.m)
        state.data.update(integration_origin="a" * 40, dispatch_mode="decomposed")
        state.save()
        self.assertEqual(self.poll()["planning_attempts"], 1)
        self.assertEqual(self.send.call_count, 1)

    def test_git_failure_never_shown_as_qwen(self):
        with patch.object(engine, "initialize", side_effect=RuntimeError("private path")):
            state = self.poll()
        self.assertNotIn("planning_attempts", state)
        self.send.assert_not_called()
        self.assertNotIn("planning", [e["phase"] for e in self.events()])

    def test_interrupted_final_attempt_is_resumable_only_after_preflight(self):
        self.send.side_effect = [TimeoutError(), TimeoutError(), KeyboardInterrupt()]
        self.retry()
        self.retry()
        with self.assertRaises(KeyboardInterrupt):
            self.retry()
        state = self.poll()
        self.assertEqual(state["stage"], "recovery_required")
        self.assertEqual(state["planning_issue"], "interrupted")
        self.assertEqual(self.send.call_count, 3)
        marker = self.root / (self.m["id"] + ".resume")
        checkpoint = cp.Checkpoint(self.m)
        before = checkpoint.path.read_bytes()
        marker.write_text(hashlib.sha256(before).hexdigest())
        with patch.object(resume, "preflight", return_value="a" * 40):
            self.assertTrue(resume.consume(self.m, self.pending, self.target))
        restored = cp.Checkpoint(self.m).data
        self.assertNotIn("planning_attempts", restored)
        self.assertFalse(restored["planning_exhausted"])
        backup, = (self.root / "sauvegardes" / self.m["id"]).glob("*.json")
        self.assertEqual(backup.read_bytes(), before)
        self.assertFalse(marker.exists())

    def test_stale_plan_violations_do_not_leak_content(self):
        for response, code in [('{"tasks":[],"tasks":[]}', "format"),
                               ('{"tasks":[{"id":"a","instruction":"git clone secret"}]}', "setup"),
                               ('{"tasks":[{"id":"a","instruction":"code","depends_on":["x"]}]}', "dependency")]:
            with self.assertRaisesRegex(planner.PlanningError, code):
                planner._plan_once("example", lambda _: response, None, None)


if __name__ == "__main__":
    unittest.main(verbosity=2)
