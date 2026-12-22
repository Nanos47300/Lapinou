"""Generic independent diagnostic V2."""

import hashlib
import uuid

import workspace
import specifications
import static_audit
import runner

def hashes(folder):
    return {
        name: hashlib.sha256(
            (folder / name).read_bytes()
        ).hexdigest()
        for name in ("main.py", "test_main.py")
    }

def classify(result):

    if result.get("output_truncated"):
        return "technical_failure"

    output = result.get("stderr", "")

    if result.get("success") and output.rstrip().endswith("OK"):
        return "passed"

    if result.get("exit_code") == 1 and "FAILED (" in output:
        return "failed"

    return "technical_failure"

def diagnose(mission_id):

    spec = specifications.load(mission_id)

    original = workspace.SANDBOX / mission_id
    before = hashes(original)

    report = {
        "agent": "Louis le Furet",
        "version": "2.0",
        "mission_id": mission_id,
        "specification_sha256": specifications.digest(spec),
        "original_hashes": before,
        "verdict": "security_rejected"
    }

    audit = static_audit.audit(mission_id)
    report["audit"] = audit

    if audit["status"] != "passed":
        return report

    generated = runner.run_tests(mission_id)

    control_id = "TEST-" + str(uuid.uuid4().int)

    workspace.write_file(
        control_id,
        "main.py",
        (original / "main.py").read_text(
            encoding="utf-8-sig"
        )
    )

    workspace.write_file(
        control_id,
        "test_main.py",
        specifications.build_tests(spec)
    )

    if static_audit.audit(control_id)["status"] != "passed":
        raise RuntimeError("Independent audit rejected")

    independent = runner.run_tests(control_id)

    a = classify(generated)
    b = classify(independent)

    verdicts = {
        ("passed", "passed"): "both_passed",
        ("failed", "passed"): "generated_tests_require_review",
        ("passed", "failed"): "implementation_requires_review",
        ("failed", "failed"): "implementation_and_tests_require_review"
    }

    report["verdict"] = verdicts.get(
        (a, b), "manual_review_required"
    )

    if hashes(original) != before:
        raise RuntimeError("Original files modified")

    report.update({
        "control_id": control_id,
        "generated_results": generated,
        "independent_results": independent,
        "original_preserved": True
    })

    return report
