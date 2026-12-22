"""Louis le Furet: independent diagnostic V1."""

import hashlib
import uuid
import workspace
import runner
import static_audit
import acceptance

def diagnose(mission_id):

    if mission_id != acceptance.SPECIFICATION["mission_id"]:
        raise ValueError("No independent specification")

    original = workspace.SANDBOX / mission_id
    source = original / "main.py"
    tests = original / "test_main.py"

    audit = static_audit.audit(mission_id)

    if audit["status"] != "passed":
        return {
            "mission_id": mission_id,
            "status": "security_rejected",
            "audit": audit
        }

    hashes = {
        "main.py": hashlib.sha256(source.read_bytes()).hexdigest(),
        "test_main.py": hashlib.sha256(tests.read_bytes()).hexdigest()
    }

    generated = runner.run_tests(mission_id)

    control_id = "TEST-" + str(uuid.uuid4().int)

    workspace.write_file(
        control_id,
        "main.py",
        source.read_text(encoding="utf-8-sig")
    )

    workspace.write_file(
        control_id,
        "test_main.py",
        acceptance.build_tests()
    )

    control_audit = static_audit.audit(control_id)

    if control_audit["status"] != "passed":
        raise RuntimeError("Independent audit rejected")

    independent = runner.run_tests(control_id)

    if generated["success"] and independent["success"]:
        verdict = "both_passed"

    elif not generated["success"] and independent["success"]:
        verdict = "generated_tests_require_review"

    elif generated["success"] and not independent["success"]:
        verdict = "implementation_requires_review"

    else:
        verdict = "implementation_and_tests_require_review"

    for filename, expected in hashes.items():
        actual = hashlib.sha256(
            (original / filename).read_bytes()
        ).hexdigest()

        if actual != expected:
            raise RuntimeError("Original files modified")

    return {
        "agent": "Louis le Furet",
        "version": "1.0",
        "mission_id": mission_id,
        "control_id": control_id,
        "verdict": verdict,
        "generated_tests_passed": generated["success"],
        "independent_tests_passed": independent["success"],
        "generated_results": generated["stderr"],
        "independent_results": independent["stderr"],
        "original_hashes": hashes,
        "original_preserved": True
    }
