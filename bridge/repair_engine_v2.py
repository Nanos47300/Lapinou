"""Controlled generic repair orchestration V2."""

import specifications
import louis_v2
import benoit_v2
import counter_audit_v2
import attempt_budget

MAX_ATTEMPTS = 3

REPAIRABLE = {
    "generated_tests_require_review",
    "implementation_requires_review",
    "implementation_and_tests_require_review"
}


def execute(mission_id, progress=None):

    def emit(phase):
        if progress is not None:
            progress(phase)


    report = {
        "engine": "Lapinou",
        "version": "2.0",
        "mission_id": mission_id,
        "max_attempts": MAX_ATTEMPTS,
        "attempts": [],
        "status": "blocked"
    }

    try:
        spec = specifications.load(mission_id)
        digest = specifications.digest(spec)

        report["specification_sha256"] = digest

        emit("louis_audit")
        diagnostic = louis_v2.diagnose(mission_id)
        report["diagnostic"] = diagnostic

        verdict = diagnostic["verdict"]

        if diagnostic["specification_sha256"] != digest:
            raise RuntimeError("Specification integrity failure")

        if verdict == "both_passed":

            import workspace
            import uuid

            candidate_id = "TEST-" + str(uuid.uuid4().int)

            original = workspace.SANDBOX / mission_id

            for name in ("main.py", "test_main.py"):
                workspace.write_file(
                    candidate_id,
                    name,
                    (original / name).read_text(
                        encoding="utf-8-sig"
                    )
                )

            correction = {
                "original_mission": mission_id,
                "candidate_mission": candidate_id,
                "specification_sha256": digest,
                "original_hashes": diagnostic["original_hashes"],
                "candidate_hashes": counter_audit_v2.hashes(
                    workspace.SANDBOX / candidate_id
                )
            }

            emit("counter_audit")
            verification = counter_audit_v2.verify(correction)
            report["counter_audit"] = verification

            if verification["status"] == "validated":
                report["status"] = "validated_without_repair"
                report["candidate_mission"] = candidate_id

            return report

        if verdict not in REPAIRABLE:
            report["reason"] = verdict
            return report

        for _ in range(MAX_ATTEMPTS):

            number = attempt_budget.reserve(
                mission_id, digest
            )

            if number is None:
                report["reason"] = "persistent_budget_exhausted"
                return report

            attempt = {"number": number}
            report["attempts"].append(attempt)

            if specifications.digest(
                specifications.load(mission_id)
            ) != digest:
                raise RuntimeError("Specification changed")

            emit("benoit_correction")
            correction = benoit_v2.correct(diagnostic)
            attempt["correction"] = correction

            if correction["status"] == "audit_rejected":
                report["reason"] = "security_rejected"
                return report

            if correction["status"] != "candidate_passed":
                attempt["status"] = "correction_failed"
                continue

            emit("counter_audit")
            verification = counter_audit_v2.verify(correction)
            attempt["counter_audit"] = verification

            if verification["status"] == "validated":
                attempt["status"] = "validated"
                report["status"] = "validated_after_repair"
                report["candidate_mission"] = (
                    correction["candidate_mission"]
                )
                return report

            attempt["status"] = "counter_audit_rejected"

        report["reason"] = "maximum_attempts_reached"

    except Exception as error:

        report["status"] = "technical_failure"
        report["error_type"] = type(error).__name__

    return report
