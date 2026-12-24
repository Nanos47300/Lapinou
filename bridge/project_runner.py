"""Run locally approved Linux tests inside WSL Bubblewrap, never on the host."""
import json
import os
import subprocess
import tempfile
from pathlib import Path
from .project_registry import CONFIG

RUNNER_CONFIG = CONFIG.with_name("project-tests.json")
PREFIX = ["/usr/bin/bwrap", "--unshare-all", "--die-with-parent",
          "--new-session", "--cap-drop", "ALL",
          "--ro-bind", "/usr", "/usr", "--ro-bind", "/lib", "/lib",
          "--ro-bind", "/lib64", "/lib64", "--proc", "/proc",
          "--dev", "/dev", "--tmpfs", "/tmp", "--dir", "/home",
          "--clearenv", "--setenv", "PATH", "/usr/bin:/bin",
          "--setenv", "HOME", "/tmp", "--setenv", "PYTHONDONTWRITEBYTECODE", "1",
          "--setenv", "CI", "true"]

def run(root, project, config_path=None):
    config_path = RUNNER_CONFIG if config_path is None else Path(config_path)
    if not config_path.is_file():
        return {"passed": False, "reason": "Local test configuration missing"}
    commands = json.loads(config_path.read_text(encoding="utf-8-sig")).get(project.id, [])
    if not isinstance(commands, list) or not 1 <= len(commands) <= 10:
        return {"passed": False, "reason": "No valid local test commands"}
    for command in commands:
        if not isinstance(command, list) or not command or not all(isinstance(a, str) and a and "\x00" not in a for a in command):
            raise ValueError("Invalid local command")
        if command[0] not in {"/usr/bin/python3"}:
            raise ValueError("Only approved Linux Python tests are currently supported")
    wsl = str(Path(os.environ["SystemRoot"]) / "System32" / "wsl.exe")
    base = [wsl, "-d", "Ubuntu", "--exec"]
    linux_root = subprocess.check_output(base + ["/usr/bin/wslpath", "-a", str(root)], timeout=15, text=True).strip()
    if not linux_root.startswith("/mnt/") or "\n" in linux_root:
        raise ValueError("Unexpected WSL workspace path")
    # Hide Git metadata; bind source read-only so tests cannot change delivered code.
    hide_git = ["--tmpfs", "/work/.git"] if (Path(root) / ".git").is_dir() else ["--ro-bind", "/dev/null", "/work/.git"]
    sandbox = base + ["/usr/bin/timeout", "--kill-after=5s", "300s"] + PREFIX + [
        "--ro-bind", linux_root, "/work"] + hide_git + ["--chdir", "/work"]
    results = []
    for index, command in enumerate(commands):
        with tempfile.TemporaryFile() as output:
            try:
                result = subprocess.run(sandbox + command, stdin=subprocess.DEVNULL,
                                        stdout=output, stderr=subprocess.STDOUT,
                                        timeout=320, check=False)
                output.seek(max(0, output.tell() - 16000))
                results.append({"step": index + 1, "exit_code": result.returncode,
                                "output": output.read(16000).decode("utf-8", errors="replace")})
                if result.returncode != 0:
                    return {"passed": False, "steps": results, "infrastructure_error": result.returncode in (124, 125, 126, 127, 137) or results[-1]["output"].startswith("bwrap:")}
            except (subprocess.TimeoutExpired, OSError) as exc:
                return {"passed": False, "steps": results, "reason": type(exc).__name__}
    return {"passed": True, "steps": results}
