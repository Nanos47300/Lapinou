"""Lapinou isolated Python runner V1.2."""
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
        "/usr/bin/systemd-run",
        "--user", "--scope", "--quiet",
        "-p", "MemoryMax=512M",
        "-p", "MemorySwapMax=0",
        "-p", "TasksMax=16",
        "-p", "CPUQuota=100%",
        "/usr/bin/timeout", "-k", "2s", "30s",
        "/usr/bin/bwrap",
        "--unshare-all",
        "--unshare-user",
        "--disable-userns",
        "--assert-userns-disabled",
        "--die-with-parent",
        "--new-session",
        "--cap-drop", "ALL",
        "--ro-bind", "/usr", "/usr",
        "--ro-bind", "/lib", "/lib",
        "--ro-bind", "/lib64", "/lib64",
        "--proc", "/proc",
        "--dev", "/dev",
        "--size", "16777216",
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

    import threading

    limit = 65536
    buffers = {"stdout": bytearray(), "stderr": bytearray()}
    state = {"remaining": limit, "truncated": False}
    lock = threading.Lock()

    process = subprocess.Popen(
        command,
        stdout=subprocess.PIPE,
        stderr=subprocess.PIPE,
        stdin=subprocess.DEVNULL,
        creationflags=subprocess.CREATE_NO_WINDOW
    )

    def drain(stream, name):
        try:
            while True:
                chunk = stream.read(4096)
                if not chunk:
                    break

                with lock:
                    count = min(len(chunk), state["remaining"])
                    buffers[name].extend(chunk[:count])
                    state["remaining"] -= count

                    if count < len(chunk):
                        state["truncated"] = True
        finally:
            stream.close()

    threads = [
        threading.Thread(
            target=drain,
            args=(process.stdout, "stdout"),
            daemon=True
        ),
        threading.Thread(
            target=drain,
            args=(process.stderr, "stderr"),
            daemon=True
        )
    ]

    for thread in threads:
        thread.start()

    timed_out = False

    try:
        process.wait(timeout=45)
    except subprocess.TimeoutExpired:
        timed_out = True
        process.kill()
        process.wait(timeout=5)

    for thread in threads:
        thread.join(timeout=3)

    if any(thread.is_alive() for thread in threads):
        raise RuntimeError("Output stream did not close")

    result = subprocess.CompletedProcess(
        command,
        124 if timed_out else process.returncode,
        buffers["stdout"].decode("utf-8", errors="replace"),
        buffers["stderr"].decode("utf-8", errors="replace")
    )

    return {
        "mission_id": mission_id,
        "success": result.returncode == 0,
        "exit_code": result.returncode,
        "stdout": result.stdout,
        "stderr": result.stderr,
        "output_truncated": state["truncated"],
        "output_bytes": limit - state["remaining"]
    }
