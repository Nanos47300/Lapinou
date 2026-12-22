"""Independent acceptance specification for TEST-009."""

SPECIFICATION = {
    "mission_id": "TEST-009",
    "function": "perimetre_rectangle",
    "requirements": [
        "Return twice the sum of length and width.",
        "Reject negative dimensions with ValueError.",
        "Accept zero dimensions.",
        "Accept decimal dimensions."
    ],
    "expected_cases": [
        {"args": [5, 3], "expected": 16},
        {"args": [4, 4], "expected": 16},
        {"args": [0, 3], "expected": 6},
        {"args": [3, 0], "expected": 6},
        {"args": [0, 0], "expected": 0},
        {"args": [2.5, 3.5], "expected": 12.0},
        {"args": [0.5, 0.5], "expected": 2.0}
    ],
    "invalid_cases": [
        {"args": [-5, 3], "exception": "ValueError"},
        {"args": [5, -3], "exception": "ValueError"},
        {"args": [-5, -3], "exception": "ValueError"}
    ]
}

def build_tests():
    lines = [
        "import unittest",
        "from main import perimetre_rectangle",
        "",
        "class IndependentAcceptance(unittest.TestCase):"
    ]

    for index, case in enumerate(SPECIFICATION["expected_cases"]):
        a, b = case["args"]
        expected = case["expected"]

        lines.extend([
            f"    def test_valid_{index:02d}(self):",
            f"        self.assertAlmostEqual(perimetre_rectangle({a!r}, {b!r}), {expected!r})",
            ""
        ])

    for index, case in enumerate(SPECIFICATION["invalid_cases"]):
        a, b = case["args"]

        lines.extend([
            f"    def test_invalid_{index:02d}(self):",
            "        with self.assertRaises(ValueError):",
            f"            perimetre_rectangle({a!r}, {b!r})",
            ""
        ])

    return "\n".join(lines)
