import json
import unittest
from bridge.project_decomposition import _plan_once, PlanningError


class PlanningLimits(unittest.TestCase):

    def tasks(self, n):
        return [
            dict(id=str(i), instruction="Implement module " + str(i),
                 depends_on=[])
            for i in range(n)
        ]

    def check(self, plan, expected=None, fallback=False):
        def run():
            return _plan_once(
                "Test planning",
                lambda _: json.dumps({"tasks": plan}),
                {}, None, fallback=fallback
            )
        if expected is None:
            run()
        else:
            with self.assertRaises(PlanningError) as error:
                run()
            self.assertEqual(str(error.exception), expected)

    def test_task_limits(self):
        self.check(self.tasks(12))
        self.check(self.tasks(13), "size_tasks")
        self.check([], "size_tasks")
        self.check(self.tasks(4), fallback=True)
        self.check(self.tasks(5), "size_tasks", True)

    def test_instruction_limits(self):
        p = self.tasks(1)
        p[0]["instruction"] = "x" * 2000
        self.check(p)
        p[0]["instruction"] += "x"
        self.check(p, "size_instruction")

    def test_reason_limits(self):
        p = self.tasks(2)
        p[1]["depends_on"] = ["0"]
        p[1]["dependency_reason"] = "API " + "x" * 496
        self.check(p)
        p[1]["dependency_reason"] += "x"
        self.check(p, "size_reason")

    def test_fallback_dependencies(self):
        p = self.tasks(4)
        p[1]["depends_on"] = ["0"]
        self.check(p, "chain", True)

    def test_cycle(self):
        p = self.tasks(2)
        p[0]["depends_on"] = ["1"]
        p[1]["depends_on"] = ["0"]
        self.check(p, "dependency")
