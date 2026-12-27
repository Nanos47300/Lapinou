import unittest
from bridge.project_decomposition import compact_serial_plan


class CompactPlanningTests(unittest.TestCase):

    def chain(self):
        return [
            {
                "id": "A",
                "instruction": "Inspect existing permissions",
                "depends_on": []
            },
            {
                "id": "B",
                "instruction": "Implement atomic creation",
                "depends_on": ["A"]
            },
            {
                "id": "C",
                "instruction": "Add security tests",
                "depends_on": ["B"]
            }
        ]

    def test_compaction(self):
        original = self.chain()
        result = compact_serial_plan(original)
        self.assertEqual(len(result), 1)
        self.assertEqual(result[0]["depends_on"], [])
        text = result[0]["instruction"]

        positions = [
            text.index(t["instruction"]) for t in original
        ]
        self.assertEqual(positions, sorted(positions))

    def test_independent_tasks(self):
        plan = self.chain()
        plan[2]["depends_on"] = []
        with self.assertRaises(ValueError):
            compact_serial_plan(plan)

    def test_cycle(self):
        plan = self.chain()
        plan[0]["depends_on"] = ["C"]
        with self.assertRaises(ValueError):
            compact_serial_plan(plan)

    def test_unknown_dependency(self):
        plan = self.chain()
        plan[1]["depends_on"] = ["UNKNOWN"]
        with self.assertRaises(ValueError):
            compact_serial_plan(plan)

    def test_oversized_task(self):
        plan = self.chain()
        plan[1]["instruction"] = "X" * 2000
        with self.assertRaises(ValueError):
            compact_serial_plan(plan)

    def test_git_setup(self):
        plan = self.chain()
        plan[0]["instruction"] = "Git clone repository"
        with self.assertRaises(ValueError):
            compact_serial_plan(plan)


if __name__ == "__main__":
    unittest.main()
