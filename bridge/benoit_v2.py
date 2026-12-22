"""Generic controlled correction V2."""

import json
import uuid

import workspace
import specifications
import louis_v2
import static_audit
import runner

from ollama_probe import request, MODEL

def correct(diagnostic):

    mission_id = diagnostic["mission_id"]
    spec = specifications.load(mission_id)

    if specifications.digest(spec) != diagnostic["specification_sha256"]:
        raise RuntimeError("Specification integrity failure")

    original = workspace.SANDBOX / mission_id
    before = louis_v2.hashes(original)

    if before != diagnostic["original_hashes"]:
        raise RuntimeError("Original integrity failure")

    source = (original / "main.py").read_text(
        encoding="utf-8-sig"
    )

    tests = (original / "test_main.py").read_text(
        encoding="utf-8-sig"
    )

    verdict = diagnostic["verdict"]

    if verdict == "generated_tests_require_review":

        tests = specifications.build_tests(spec)
        mode = "trusted_test_reconstruction"

    elif verdict in (
        "implementation_requires_review",
        "implementation_and_tests_require_review"
    ):

        prompt = (
            "Correct the Python implementation. "
            "Return JSON with main_content as a string. "
            "Do not use files, network or system commands. "
            "Respect the specification exactly.\n"
            "SPECIFICATION:\n" + json.dumps(spec) +
            "\nPROGRAM:\n" + source +
            "\nINDEPENDENT RESULTS:\n" +
            diagnostic["independent_results"]["stderr"][:8000]
        )

        response = request("/api/generate", {
            "model": MODEL,
            "stream": False,
            "format": {
                "type": "object",
                "properties": {
                    "main_content": {"type": "string"}
                },
                "required": ["main_content"],
                "additionalProperties": False
            },
            "prompt": prompt,
            "options": {
                "num_ctx": 4096,
                "num_predict": 2048,
                "temperature": 0.1
            }
        })

        if not response.get("done"):
            raise RuntimeError("Incomplete correction")

        if response.get("done_reason") == "length":
            raise RuntimeError("Truncated correction")

        source = json.loads(
            response["response"]
        )["main_content"]

        if not isinstance(source, str):
            raise ValueError("Invalid corrected source")

        if verdict == "implementation_and_tests_require_review":
            tests = specifications.build_tests(spec)

        mode = "model_implementation_correction"

    else:
        raise ValueError("Unsupported diagnostic")

    compile(source, "main.py", "exec")
    compile(tests, "test_main.py", "exec")

    candidate = "TEST-" + str(uuid.uuid4().int)

    workspace.write_file(candidate, "main.py", source)
    workspace.write_file(candidate, "test_main.py", tests)

    audit = static_audit.audit(candidate)

    report = {
        "agent": "Benoit",
        "version": "2.0",
        "original_mission": mission_id,
        "candidate_mission": candidate,
        "mode": mode,
        "specification_sha256": specifications.digest(spec),
        "original_hashes": before,
        "candidate_hashes": louis_v2.hashes(
            workspace.SANDBOX / candidate
        ),
        "audit": audit,
        "status": "audit_rejected"
    }

    if verdict == "generated_tests_require_review":

        if report["candidate_hashes"]["main.py"] != before["main.py"]:
            raise RuntimeError("Unexpected program modification")

    if audit["status"] == "passed":

        result = runner.run_tests(candidate)

        report["tests"] = result

        report["status"] = (
            "candidate_passed"
            if louis_v2.classify(result) == "passed"
            else "candidate_failed"
        )

    if louis_v2.hashes(original) != before:
        raise RuntimeError("Original files modified")

    return report
