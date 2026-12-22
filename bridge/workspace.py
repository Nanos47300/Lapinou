"""Lapinou controlled workspace V1."""
import re
from pathlib import Path

ROOT = Path.home() / "Lapinou-Workspace"
SANDBOX = ROOT / "sandbox"

ALLOWED_EXTENSIONS = {
    ".py", ".json", ".txt", ".md"
}

MAX_FILE_SIZE = 100000

def write_file(mission_id, filename, content):

    if not re.fullmatch(r"TEST-[0-9]+", mission_id):
        raise ValueError("Invalid mission ID")

    if not re.fullmatch(r"[a-zA-Z0-9_-]+[.][a-zA-Z0-9]+", filename):
        raise ValueError("Invalid filename")

    if Path(filename).suffix.lower() not in ALLOWED_EXTENSIONS:
        raise ValueError("Forbidden extension")

    if not isinstance(content, str):
        raise ValueError("Invalid content")

    if len(content.encode("utf-8")) > MAX_FILE_SIZE:
        raise ValueError("File too large")

    base = SANDBOX.resolve()

    if base != SANDBOX.absolute():
        raise ValueError("Unexpected sandbox location")

    folder = SANDBOX / mission_id
    folder.mkdir(parents=True, exist_ok=True)

    if folder.resolve() != base / mission_id:
        raise ValueError("Unexpected mission location")

    target = folder / filename

    if target.resolve() != base / mission_id / filename:
        raise ValueError("Path outside workspace")

    with target.open("x", encoding="utf-8") as handle:
        handle.write(content)

    return target
