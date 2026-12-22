"""Independent correction verification V1."""

import ast
import hashlib
import uuid
import workspace
import runner
import acceptance
import static_audit

def verify(correction):

    if correction.get("status") != "candidate_passed":
        raise ValueError("Candidate not ready")

    original_id = correction["original_mission"]
    candidate_id = correction["candidate_mission"]

    if original_id != acceptance.SPECIFICATION["mission_id"]:
        raise ValueError("Missing specification")

    original = workspace.SANDBOX / original_id
    candidate = workspace.SANDBOX / candidate_id

    expected_hash = (
        "067236d117b46a6fff1795b2613575dc4"
        "ca1d2678f2bedad0b215bb04f19648b"
    )

    for folder in (original, candidate):
        actual = hashlib.sha256(
            (folder / "main.py").read_bytes()
        ).hexdigest()

        if actual != expected_hash:
            raise RuntimeError("Program integrity failure")

    def methods(folder):
        tree = ast.parse(
            (folder / "test_main.py").read_text(
                encoding="utf-8-sig"
            )
        )

        return {
            node.name: node
            for node in ast.walk(tree)
            if isinstance(node, ast.FunctionDef)
            and node.name.startswith("test_")
        }

    before = methods(original)
    after = methods(candidate)

    if len(after) != 5 or set(before) != set(after):
        raise RuntimeError("Test preservation failure")

    expected = {
        "test_dimensions_zero":
            "self.assertEqual(perimetre_rectangle(0, 3), 6)",
        "test_dimensions_decimales":
            "self.assertEqual(perimetre_rectangle(2.5, 3.5), 12.0)"
    }

    for name, node in after.items():

        if name in expected:
            reference = ast.parse(expected[name]).body

            actual = ast.dump(
                ast.Module(body=node.body, type_ignores=[])
            )

            required = ast.dump(
                ast.Module(body=reference, type_ignores=[])
            )

            if actual != required:
                raise RuntimeError(
                    "Incorrect assertion: " + name
                )

        elif ast.dump(node) != ast.dump(before[name]):
            raise RuntimeError(
                "Unexpected test change: " + name
            )

    audit = static_audit.audit(candidate_id)

    if audit["status"] != "passed":
        raise RuntimeError("Security audit failed")

    corrected_tests = runner.run_tests(candidate_id)

    control_id = "TEST-" + str(uuid.uuid4().int)

    workspace.write_file(
        control_id,
        "main.py",
        (candidate / "main.py").read_text(encoding="utf-8-sig")
    )

    workspace.write_file(
        control_id,
        "test_main.py",
        acceptance.build_tests()
    )

    if static_audit.audit(control_id)["status"] != "passed":
        raise RuntimeError("Independent audit failed")

    independent = runner.run_tests(control_id)

    passed = (
        corrected_tests["success"]
        and independent["success"]
        and "Ran 5 tests" in corrected_tests["stderr"]
        and "Ran 10 tests" in independent["stderr"]
    )

    return {
        "agent": "Louis le Furet",
        "version": "1.0",
        "original_mission": original_id,
        "candidate_mission": candidate_id,
        "control_mission": control_id,
        "program_preserved": True,
        "test_structure_verified": True,
        "corrected_tests": corrected_tests,
        "independent_tests": independent,
        "status": "validated" if passed else "rejected"
    }
