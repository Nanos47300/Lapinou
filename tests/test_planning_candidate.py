import json
import unittest
from bridge.project_decomposition import ensure_plan, PlanningError


class MemoryCheckpoint:
    def __init__(self, data=None):
        self.data = data or {}
        self.saved = json.dumps(self.data)

    def save(self):
        self.saved = json.dumps(self.data)


class PlanningCandidate(unittest.TestCase):

    def candidate(self):
        return [
            dict(id=str(i), instruction=f"Implement module {i}",
                 depends_on=[str(i-1)] if i else [])
            for i in range(5)
        ]

    def reject(self, checkpoint):
        candidate = self.candidate()

        with self.assertRaisesRegex(PlanningError, "chain"):
            ensure_plan(
                checkpoint, "Test mission",
                lambda _: json.dumps({"tasks": candidate})
            )

        return candidate

    def test_candidate_saved(self):
        checkpoint = MemoryCheckpoint()
        candidate = self.reject(checkpoint)

        self.assertEqual(
            json.loads(checkpoint.saved)["planning_candidate"],
            candidate
        )

    def test_candidate_recovered_after_restart(self):
        checkpoint = MemoryCheckpoint()
        self.reject(checkpoint)

        restored = MemoryCheckpoint(json.loads(checkpoint.saved))
        prompts = []

        def generate(prompt):
            prompts.append(prompt)
            return json.dumps({"tasks": self.candidate()})

        with self.assertRaisesRegex(PlanningError, "chain"):
            ensure_plan(restored, "Test mission", generate)

        self.assertIn("Rejected candidate:", prompts[0])
        self.assertIn("Implement module 4", prompts[0])
        self.assertEqual(restored.data["planning_attempts"], 2)

    def test_candidate_removed_after_success(self):
        checkpoint = MemoryCheckpoint()
        self.reject(checkpoint)

        plan = self.candidate()

        for task in plan[1:]:
            task["dependency_reason"] = "Validation API"

        scheduler = ensure_plan(
            checkpoint, "Test mission",
            lambda _: json.dumps({"tasks": plan})
        )

        self.assertNotIn("planning_candidate", checkpoint.data)
        self.assertEqual(len(scheduler.tasks), 5)
        self.assertEqual(scheduler.tasks["4"]["depends_on"], ["3"])


if __name__ == "__main__":
    unittest.main()
