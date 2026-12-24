"""Local, operator-controlled project allowlist for Lapinou V4.12."""
import json
import os
import re
from pathlib import Path
from dataclasses import dataclass

CONFIG = Path(os.environ.get("LOCALAPPDATA", str(Path.home()))) / "Lapinou" / "projects.json"

@dataclass(frozen=True)
class Project:
    id: str
    root: Path
    remote: str
    branch: str

def load(path=None):
    path = CONFIG if path is None else Path(path)
    if not path.exists():
        return {}
    data = json.loads(path.read_text(encoding="utf-8-sig"))
    if not isinstance(data, dict):
        raise ValueError("Invalid project registry")
    projects = {}
    for key, entry in data.items():
        if not re.fullmatch(r"[a-z0-9_-]{1,64}", key) or not isinstance(entry, dict):
            raise ValueError("Invalid project entry")
        if entry.get("enabled") is not True:
            continue
        root = Path(entry["root"])
        if not root.is_absolute():
            raise ValueError("Project root must be absolute")
        root = root.resolve(strict=True)
        if not root.is_dir() or not (root / ".git").exists():
            raise ValueError("Project must be a Git checkout")
        remote = entry["remote"]
        branch = entry["branch"]
        if not isinstance(remote, str) or not re.fullmatch(r"https://github[.]com/[A-Za-z0-9_.-]+/[A-Za-z0-9_.-]+[.]git", remote):
            raise ValueError("Invalid project remote")
        if not isinstance(branch, str) or not re.fullmatch(r"[A-Za-z0-9][A-Za-z0-9/_.-]{0,127}", branch) or ".." in branch or branch.endswith(".") or any(p.startswith(".") or p.endswith(".lock") or not p for p in branch.split("/")) or branch.lower() in {"main", "master", "production", "release"}:
            raise ValueError("Invalid development branch")
        projects[key] = Project(key, root, remote, branch)
    return projects

def get(project_id, path=None):
    if not isinstance(project_id, str):
        raise ValueError("Invalid project identifier")
    projects = load(path)
    if project_id not in projects:
        raise PermissionError("Project not authorized locally")
    return projects[project_id]
