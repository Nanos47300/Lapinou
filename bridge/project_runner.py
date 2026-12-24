"""Run operator-approved test commands; never accept commands from missions."""
import json
import os
import subprocess
import tempfile
from pathlib import Path
from .project_registry import CONFIG

RUNNER_CONFIG = CONFIG.with_name("project-tests.json")

def run(root, project, config_path=None):
    config_path = RUNNER_CONFIG if config_path is None else Path(config_path)
    if not config_path.is_file():
        return {"passed": False, "reason": "Local test configuration missing"}
    config = json.loads(config_path.read_text(encoding="utf-8-sig"))
    commands = config.get(project.id, [])
    if not isinstance(commands, list) or not 1 <= len(commands) <= 10:
        return {"passed": False, "reason": "No valid local test commands"}
    validated = []
    for command in commands:
        if not isinstance(command, list) or not command or not all(isinstance(a, str) and a and "\x00" not in a for a in command):
            raise ValueError("Invalid local command")
        executable = Path(command[0])
        if not executable.is_absolute() or not executable.is_file():
            raise ValueError("Test executable must be an absolute local file")
        if executable.suffix.lower() in {".bat", ".cmd", ".ps1"}:
            raise ValueError("Use an explicitly configured interpreter")
        validated.append(command)
    # Reduce inherited secrets. This is not an OS security sandbox.
    keys = {"PATH", "SYSTEMROOT", "WINDIR", "COMSPEC", "PATHEXT", "LANG", "LC_ALL"}
    env = {k: v for k, v in os.environ.items() if k.upper() in keys}
    results = []
    with tempfile.TemporaryDirectory(prefix="lapinou-test-") as temp:
        env.update({"TEMP": temp, "TMP": temp, "TMPDIR": temp,
                    "HOME": temp, "USERPROFILE": temp,
                    "GIT_TERMINAL_PROMPT": "0", "CI": "true"})
        for index, command in enumerate(validated):
            with tempfile.TemporaryFile() as output:
                try:
                    result = subprocess.run(command, cwd=str(root), env=env,
                                            stdin=subprocess.DEVNULL, stdout=output,
                                            stderr=subprocess.STDOUT, shell=False,
                                            timeout=300, check=False)
                    output.seek(max(0, output.tell() - 16000))
                    item = {"step": index + 1, "exit_code": result.returncode,
                            "output": output.read(16000).decode("utf-8", errors="replace")}
                    results.append(item)
                    if result.returncode != 0:
                        return {"passed": False, "steps": results}
                except (subprocess.TimeoutExpired, OSError) as exc:
                    return {"passed": False, "steps": results,
                            "reason": type(exc).__name__}
    return {"passed": True, "steps": results}
