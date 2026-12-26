"""Agent timeline integration checks. No external actions."""
import json
import os
from pathlib import Path
import sys
import tempfile
import unittest
from unittest.mock import patch

sys.path.insert(0, str(Path(__file__).resolve().parents[1] / "bridge"))
import agent_activity as log
import delivery


class Activity(unittest.TestCase):
    def setUp(self):
        folder = tempfile.TemporaryDirectory()
        self.addCleanup(folder.cleanup)
        env = patch.dict(os.environ, LOCALAPPDATA=folder.name)
        env.start()
        self.addCleanup(env.stop)
        self.root = Path(folder.name) / "Lapinou" / "bridge-test"
        self.path = self.root / "agent-history.json"

    def record(self, phase):
        return log.activity("TEST-42", phase, "project_development_v1",
                            instruction="confidential", task="A", attempt=1)

    def history(self):
        return json.loads(self.path.read_text())["events"]

    def test_intervals(self):
        for phase in ("workspace", "programming", "audit", "repair", "testing", "task_delivery"):
            self.assertTrue(self.record(phase))
        log.close_on_failure()
        events = self.history()
        self.assertEqual([e["agent"] for e in events[:-1]],
                         ["Lapinou", "Qwen", "Louis", "Benoit", "Bubblewrap", "Livreur"])
        for a, b in zip(events, events[1:]):
            self.assertEqual(a["ended_at"], b["updated_at"])
        self.assertEqual(events[-1]["phase"], "technical_failure")
        self.assertNotIn("confidential", self.path.read_text())

    def test_restart(self):
        self.record("testing")
        with patch.object(log, "SESSION", "another-process"):
            self.record("workspace")
        previous = self.history()[0]
        self.assertTrue(previous["interrupted"])
        self.assertIsNone(previous["ended_at"])

    def test_bounded_and_faults(self):
        self.record("audit")
        self.path.write_text("invalid")
        with patch.object(log, "LIMIT", 3):
            for _ in range(6):
                self.record("workspace")
            self.record("retry_wait")
            self.record("retry_wait")
        self.assertEqual(len(self.history()), 3)
        self.assertEqual(self.history()[-2]["phase"], "workspace")
        with patch.object(log.os, "replace", side_effect=PermissionError()):
            self.assertFalse(self.record("programming"))
        self.assertFalse(list(self.root.glob("*.tmp")))

    def test_delivery(self):
        report = {"mission_id": "TEST-42"}
        path = self.path.parent.parent.parent / "TEST-42.json"
        path.write_text("{}")
        with (patch.object(delivery.spool, "pending", return_value=[path]),
              patch.object(delivery.spool, "load", return_value=report),
              patch.object(delivery.exchange, "send_report"),
              patch.object(delivery, "remote_report", side_effect=[{}, report])):
            self.assertEqual(delivery.deliver_pending()[0]["status"], "pending")
            self.assertTrue(path.exists())
            self.assertEqual(delivery.deliver_pending()[0]["status"], "delivered")
            self.assertFalse(path.exists())
        self.assertEqual([e["phase"] for e in self.history()],
                         ["report_sending", "report_pending", "report_sending", "report_sent"])


if __name__ == "__main__":
    unittest.main()
