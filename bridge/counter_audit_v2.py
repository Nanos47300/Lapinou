"""Independent generic counter-audit V2."""

import hashlib
import re
import uuid

import workspace
import specifications
import static_audit
import runner


def hashes(folder):
    result = {}

    for name in ("main.py", "test_main.py"):
        path = folder / name

        if path.is_symlink() or not path.is_file():
            raise ValueError("Invalid source file")

        result[name] = hashlib.sha256(
            path.read_bytes()
        ).hexdigest()

    return result


def passed(result, expected_count=None):

    if result.get("output_truncated"):
        return False

    if result.get("success") is not True:
        return False

    if result.get("exit_code") != 0:
        return False

    output = result.get("stderr", "")

    counts = re.findall(
        r"^Ran (\d+) tests? in ",
        output,
        re.MULTILINE
    )

    if len(counts) != 1:
        return False

    count = int(counts[0])

    if count < 1:
        return False

    if expected_count is not None:
        if count != expected_count:
            return False

    return output.rstrip().endswith("\nOK")


def verify(correction):

    original_id = correction["original_mission"]
    candidate_id = correction["candidate_mission"]

    for mission_id in (original_id, candidate_id):
        if not re.fullmatch(r"TEST-[0-9]+", mission_id):
            raise ValueError("Invalid mission identifier")

    if original_id == candidate_id:
        raise ValueError("Candidate must be isolated")

    spec = specifications.load(original_id)
    digest = specifications.digest(spec)

    if digest != correction["specification_sha256"]:
        raise RuntimeError("Specification integrity failure")

    original = workspace.SANDBOX / original_id
    candidate = workspace.SANDBOX / candidate_id

    if original.is_symlink() or candidate.is_symlink():
        raise RuntimeError("Invalid workspace")

    before = hashes(original)
    proposed = hashes(candidate)

    if before != correction["original_hashes"]:
        raise RuntimeError("Original integrity failure")

    if proposed != correction["candidate_hashes"]:
        raise RuntimeError("Candidate integrity failure")

    report = {
        "agent": "Independent counter-audit",
        "version": "2.0",
        "original_mission": original_id,
        "candidate_mission": candidate_id,
        "specification_sha256": digest,
        "candidate_hashes": proposed,
        "status": "rejected"
    }

    audit = static_audit.audit(candidate_id)
    report["security_audit"] = audit

    if audit["status"] != "passed":
        return report

    control_id = "TEST-" + str(uuid.uuid4().int)

    workspace.write_file(
        control_id,
        "main.py",
        (candidate / "main.py").read_text(
            encoding="utf-8-sig"
        )
    )

    workspace.write_file(
        control_id,
        "test_main.py",
        specifications.build_tests(spec)
    )

    control = workspace.SANDBOX / control_id
    control_before = hashes(control)

    if static_audit.audit(control_id)["status"] != "passed":
        return report

    generated = runner.run_tests(candidate_id)
    independent = runner.run_tests(control_id)

    if hashes(original) != before:
        raise RuntimeError("Original modified")

    if hashes(candidate) != proposed:
        raise RuntimeError("Candidate modified")

    if hashes(control) != control_before:
        raise RuntimeError("Control modified")

    if specifications.digest(
        specifications.load(original_id)
    ) != digest:
        raise RuntimeError("Specification modified")

    report.update({
        "control_mission": control_id,
        "original_preserved": True,
        "candidate_preserved": True,
        "expected_independent_tests": len(spec["cases"]),
        "generated_tests": generated,
        "independent_tests": independent
    })

    if passed(generated) and passed(
        independent, len(spec["cases"])
    ):
        report["status"] = "validated"

    return report
