"""Benoit: controlled test correction V1."""

import json
import uuid
import hashlib
import ast
import workspace
import acceptance
import static_audit
import runner

from ollama_probe import request, MODEL

def correct(diagnostic):

    if diagnostic.get("verdict") != "generated_tests_require_review":
        raise ValueError("Unsupported correction")

    mission_id = diagnostic["mission_id"]

    if mission_id != acceptance.SPECIFICATION["mission_id"]:
        raise ValueError("Missing acceptance specification")

    original = workspace.SANDBOX / mission_id

    for filename, expected in diagnostic["original_hashes"].items():
        actual = hashlib.sha256(
            (original / filename).read_bytes()
        ).hexdigest()

        if actual != expected:
            raise RuntimeError("Original integrity mismatch")

    source = (original / "main.py").read_text(encoding="utf-8-sig")
    tests = (original / "test_main.py").read_text(encoding="utf-8-sig")

    prompt = (
        "Tu es Benoit, correcteur de tests Python. "
        "Le programme principal a reussi dix tests independants. "
        "Ne modifie jamais main.py. "
        "Corrige uniquement les cinq tests unittest existants. "
        "Conserve leurs cinq noms et leurs objectifs. "
        "Ne supprime aucun test ni assertion. "
        "Zero est autorise. Les dimensions negatives sont interdites. "
        "Le perimetre vaut deux fois la somme des dimensions. "
        "Retourne uniquement un JSON avec une cle test_content. "
        "\nPROGRAMME:\n" + source +
        "\nTESTS:\n" + tests +
        "\nDIAGNOSTIC:\n" + diagnostic["generated_results"] +
        "\nREFERENTIEL OBLIGATOIRE:\n" +
        json.dumps(acceptance.SPECIFICATION) +
        "\nCORRECTIONS OBLIGATOIRES:\n" +
        "Dans test_dimensions_zero, remplace le bloc assertRaises "
        "par self.assertEqual(perimetre_rectangle(0, 3), 6). "
        "Dans test_dimensions_decimales, remplace 15.0 par 12.0. "
        "Conserve les trois autres tests sans modification."

    )

    response = request("/api/generate", {
        "model": MODEL,
        "stream": False,
        "format": {
            "type": "object",
            "properties": {
                "test_content": {
                    "type": "string"
                }
            },
            "required": ["test_content"],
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

    data = json.loads(response["response"])
    corrected = data["test_content"]

    if not isinstance(corrected, str):
        raise ValueError(
            "Invalid correction type: " + type(corrected).__name__
        )

    compile(corrected, "test_main.py", "exec")

    def test_methods(content):
        tree = ast.parse(content)
        methods = [
            node for node in ast.walk(tree)
            if isinstance(node, ast.FunctionDef)
            and node.name.startswith("test_")
        ]

        names = [node.name for node in methods]

        if len(names) != len(set(names)):
            raise ValueError("Duplicate test names")

        return {
            node.name: ast.dump(node, include_attributes=False)
            for node in methods
        }

    before = test_methods(tests)
    after = test_methods(corrected)

    if len(before) != 5 or set(before) != set(after):
        raise ValueError("Test preservation failed")

    required_changes = {
        "test_dimensions_zero",
        "test_dimensions_decimales"
    }

    for name in before:
        changed = before[name] != after[name]

        if name in required_changes and not changed:
            raise ValueError("Required correction missing: " + name)

        if name not in required_changes and changed:
            raise ValueError("Unexpected test modification: " + name)

    candidate = "TEST-" + str(uuid.uuid4().int)

    workspace.write_file(candidate, "main.py", source)
    workspace.write_file(candidate, "test_main.py", corrected)

    audit = static_audit.audit(candidate)

    result = {
        "agent": "Benoit",
        "version": "1.2",
        "original_mission": mission_id,
        "candidate_mission": candidate,
        "audit": audit,
        "tests": None,
        "status": "audit_rejected"
    }

    if audit["status"] == "passed":
        result["tests"] = runner.run_tests(candidate)

        result["status"] = (
            "candidate_passed"
            if result["tests"]["success"]
            else "candidate_failed"
        )

    return result
