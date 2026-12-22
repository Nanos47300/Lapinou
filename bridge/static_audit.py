"""Lapinou preliminary static audit V1."""
import ast
import re
from pathlib import Path
import workspace

ALLOWED_IMPORTS = {
    "unittest", "main", "math", "decimal",
    "fractions", "statistics"
}

FORBIDDEN_CALLS = {
    "eval", "exec", "compile", "open",
    "__import__", "getattr", "setattr",
    "delattr", "globals", "locals",
    "breakpoint", "input"
}

def audit(mission_id):

    if not re.fullmatch(r"TEST-[0-9]+", mission_id):
        raise ValueError("Invalid mission ID")

    folder = workspace.SANDBOX / mission_id

    if folder.resolve() != workspace.SANDBOX.resolve() / mission_id:
        raise ValueError("Invalid workspace")

    findings = []

    for filename in ("main.py", "test_main.py"):

        target = folder / filename

        if not target.is_file() or target.is_symlink():
            raise ValueError("Invalid source file")

        if target.stat().st_size > 100000:
            raise ValueError("Source file too large")

        tree = ast.parse(
            target.read_text(encoding="utf-8-sig"),
            filename=filename
        )

        for node in ast.walk(tree):

            modules = []

            if isinstance(node, ast.Import):
                modules = [item.name for item in node.names]

            elif isinstance(node, ast.ImportFrom):
                modules = [node.module or ""]

                if node.level:
                    findings.append({
                        "file": filename,
                        "line": node.lineno,
                        "reason": "Relative import"
                    })

            for module in modules:
                if module not in ALLOWED_IMPORTS:
                    findings.append({
                        "file": filename,
                        "line": node.lineno,
                        "reason": "Unexpected import: " + module
                    })

            if isinstance(node, ast.Call):
                if isinstance(node.func, ast.Name):
                    if node.func.id in FORBIDDEN_CALLS:
                        findings.append({
                            "file": filename,
                            "line": node.lineno,
                            "reason": "Forbidden call: " + node.func.id
                        })

            if isinstance(node, ast.Attribute):
                if node.attr.startswith("__"):
                    findings.append({
                        "file": filename,
                        "line": node.lineno,
                        "reason": "Special attribute access"
                    })

    return {
        "mission_id": mission_id,
        "audit_version": "1.0",
        "status": "passed" if not findings else "rejected",
        "findings": findings
    }
