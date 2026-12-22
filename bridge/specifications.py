"""Trusted mission specifications V2."""

import json
import re
import hashlib
from pathlib import Path
import workspace

def validate(spec):

    if not isinstance(spec, dict):
        raise ValueError("Invalid specification")

    if spec.get("version") != 2:
        raise ValueError("Unsupported version")

    mission_id = spec.get("mission_id", "")

    if not re.fullmatch(r"TEST-[0-9]+", mission_id):
        raise ValueError("Invalid mission ID")

    function = spec.get("function", "")

    if not re.fullmatch(r"[a-zA-Z][a-zA-Z0-9_]*", function):
        raise ValueError("Invalid function")

    requirements = spec.get("requirements")

    if not isinstance(requirements, list) or not requirements:
        raise ValueError("Missing requirements")

    if any(not isinstance(x, str) for x in requirements):
        raise ValueError("Invalid requirement")

    cases = spec.get("cases")

    if not isinstance(cases, list) or not 1 <= len(cases) <= 100:
        raise ValueError("Invalid test cases")

    def scalar(value):
        return type(value) in (str, int, float, bool, type(None))

    for case in cases:

        if not isinstance(case, dict):
            raise ValueError("Invalid case")

        args = case.get("args")

        if not isinstance(args, list) or len(args) > 20:
            raise ValueError("Invalid arguments")

        if not all(scalar(x) for x in args):
            raise ValueError("Unsupported argument")

        expected = "expected" in case
        exception = "exception" in case

        if expected == exception:
            raise ValueError("Ambiguous test case")

        if expected and not scalar(case["expected"]):
            raise ValueError("Unsupported expected value")

        if exception and case["exception"] not in (
            "ValueError", "TypeError", "ZeroDivisionError"
        ):
            raise ValueError("Unsupported exception")

    json.dumps(spec, allow_nan=False)

    return spec

def digest(spec):

    validate(spec)

    payload = json.dumps(
        spec,
        sort_keys=True,
        ensure_ascii=True,
        allow_nan=False,
        separators=(",", ":")
    )

    return hashlib.sha256(payload.encode("utf-8")).hexdigest()

def load(mission_id):

    if not re.fullmatch(r"TEST-[0-9]+", mission_id):
        raise ValueError("Invalid mission ID")

    root = workspace.ROOT / "specifications"
    path = root / (mission_id + ".json")

    if root.is_symlink() or path.is_symlink():
        raise ValueError("Unexpected path")

    if path.resolve() != root.absolute() / path.name:
        raise ValueError("Unexpected specification location")

    if path.stat().st_size > 65536:
        raise ValueError("Specification too large")

    spec = validate(
        json.loads(path.read_text(encoding="utf-8-sig"))
    )

    if spec["mission_id"] != mission_id:
        raise ValueError("Mission mismatch")

    return spec

def build_tests(spec):

    validate(spec)

    function = spec["function"]

    lines = [
        "import unittest",
        "from main import " + function,
        "",
        "class IndependentAcceptance(unittest.TestCase):"
    ]

    for index, case in enumerate(spec["cases"]):

        args = ", ".join(repr(x) for x in case["args"])
        call = function + "(" + args + ")"

        lines.append(
            f"    def test_case_{index:03d}(self):"
        )

        if "exception" in case:

            lines.append(
                "        with self.assertRaises("
                + case["exception"] + "):"
            )

            lines.append("            " + call)

        else:

            lines.append(
                "        self.assertEqual("
                + call + ", "
                + repr(case["expected"]) + ")"
            )

        lines.append("")

    source = "\n".join(lines)

    compile(source, "test_main.py", "exec")

    return source
