"""Lapinou isolated Python runner V1."""
import re
import subprocess
from pathlib import Path
import workspace

def run_tests(mission_id):

    if not re.fullmatch(r"TEST-[0-9]+", mission_id):
        raise ValueError("Invalid mission ID")

    folder = workspace.SANDBOX / mission_id

    if folder.resolve() != workspace.SANDBOX.resolve() / mission_id:
        raise ValueError("Invalid workspace")

    for name in ("main.py", "test_main.py"):
        target = folder / name
        if not target.is_file() or target.is_symlink():
            raise ValueError("Invalid source file")
        if target.stat().st_size > 100000:
            raise ValueError("Source file too large")

    drive = folder.drive

    if not re.fullmatch(r"[A-Za-z]:", drive):
        raise ValueError("Unsupported Windows drive")

    relative = folder.relative_to(folder.anchor).as_posix()
    linux_path = "/mnt/" + drive[0].lower() + "/" + relative

    command = [
        "wsl", "-d", "Ubuntu", "--",
        "/usr/bin/timeout", "-k", "2s", "30s",
        "/usr/bin/bwrap",
        "--unshare-all",
        "--die-with-parent",
        "--new-session",
        "--cap-drop", "ALL",
        "--ro-bind", "/usr", "/usr",
        "--ro-bind", "/lib", "/lib",
        "--ro-bind", "/lib64", "/lib64",
        "--proc", "/proc",
        "--dev", "/dev",
        "--tmpfs", "/tmp",
        "--dir", "/work",
        "--ro-bind", linux_path + "/main.py", "/work/main.py",
        "--ro-bind", linux_path + "/test_main.py", "/work/test_main.py",
        "--clearenv",
        "--setenv", "PATH", "/usr/bin",
        "--setenv", "HOME", "/tmp",
        "--setenv", "PYTHONDONTWRITEBYTECODE", "1",
        "--chdir", "/work",
        "/usr/bin/prlimit",
        "--as=536870912:536870912",
        "--cpu=15:15",
        "--nofile=64:64",
        "--fsize=1048576:1048576",
        "--core=0:0",
        "--",
        "/usr/bin/python3", "-B",
        "-m", "unittest", "-v", "test_main"
    ]

    result = subprocess.run(
        command,
        capture_output=True,
        text=True,
        encoding="utf-8",
        errors="replace",
        timeout=45,
        creationflags=subprocess.CREATE_NO_WINDOW
    )

    return {
        "mission_id": mission_id,
        "success": result.returncode == 0,
        "exit_code": result.returncode,
        "stdout": result.stdout,
        "stderr": result.stderr
    }
