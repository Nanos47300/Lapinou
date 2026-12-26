"""Local-only Ollama connectivity and code generation smoke test."""
import json
import os
import time
import tempfile
from pathlib import Path
import http.client
from contextvars import ContextVar

ATTEMPT = ContextVar('task_attempt', default=1)

BASE = "http://127.0.0.1:11434"
MODEL = "qwen2.5-coder:7b"

class ModelResponseError(RuntimeError):
    """Model output failure, separate from workspace and proof integrity errors."""


def publish_progress(fragments, characters, started, phase):
    name = None
    try:
        root = Path(os.environ["LOCALAPPDATA"]) / "Lapinou" / "bridge-test"
        root.mkdir(parents=True, exist_ok=True)

        data = {
            "pid": os.getpid(),
            "model": MODEL,
            "phase": phase,
            "fragments": fragments,
            "characters": characters,
            "started_at": started,
            "updated_at": time.time()
        }

        fd, name = tempfile.mkstemp(dir=root, suffix=".tmp")

        with os.fdopen(fd, "w", encoding="utf-8") as handle:
            json.dump(data, handle)

        os.replace(name, root / "ollama-progress.json")

    except (OSError, KeyError):
        pass
    finally:
        if name:
            try:
                Path(name).unlink(missing_ok=True)
            except OSError:
                pass


def request(path, payload=None):
    data = None if payload is None else json.dumps(payload).encode("utf-8")
    streaming = bool(payload and payload.get("stream") is True)
    size = len((payload or {}).get("prompt", ""))
    first = min(1500, 480 + size // 60 + 120 * (ATTEMPT.get() - 1))
    started = time.time()
    fragments = characters = 0
    if streaming:
        publish_progress(0, 0, started, "waiting_first")
    # Direct loopback, without proxies or redirects. CPU prompt evaluation
    # precedes the headers on some Ollama versions and the first line on others.
    conn = http.client.HTTPConnection("127.0.0.1", 11434, timeout=15)
    try:
        conn.request("GET" if data is None else "POST", path, data,
                     {"Content-Type": "application/json"})
        sock = conn.sock
        sock.settimeout(first if data is not None else 15)
        with conn.getresponse() as response:
            if response.status != 200:
                raise OSError("Local Ollama unavailable")
            if not streaming:
                return json.load(response)
            parts = []
            last_update = 0
            for line in iter(lambda: response.readline(1000001), b""):
                if len(line) > 1000000:
                    raise ValueError("Oversized Ollama record")
                if not line.strip():
                    continue
                try:
                    event = json.loads(line)
                    if not isinstance(event, dict):
                        raise ValueError()
                except ValueError as exc:
                    raise ModelResponseError("Invalid stream data") from exc
                if event.get("error"):
                    raise ModelResponseError("Ollama stream error")
                fragment = event.get("response", "")
                if not isinstance(fragment, str) or characters + len(fragment) > 250000:
                    raise ValueError("Invalid or oversized Ollama stream")
                parts.append(fragment)

                if fragment:
                    if not fragments:
                        sock.settimeout(180)
                    fragments += 1
                    characters += len(fragment)

                    if time.monotonic() - last_update >= 2:
                        publish_progress(
                            fragments, characters, started, "generating"
                        )
                        last_update = time.monotonic()

                if event.get("done"):
                    publish_progress(
                        fragments, characters, started, "stream_finished"
                    )
                    return {**event, "response": "".join(parts)}
            raise ModelResponseError("Incomplete Ollama stream")
    except TimeoutError:
        if streaming:
            publish_progress(fragments, characters, started,
                             "stream_stalled" if fragments else "first_timeout")
        raise
    finally:
        conn.close()

def main():
    models = {m["name"] for m in request("/api/tags")["models"]}
    if MODEL not in models:
        raise SystemExit("Missing model: " + MODEL)
    result = request("/api/generate", {
        "model": MODEL, "prompt": "Write a Python function adding two numbers.",
        "stream": False, "options": {"temperature": 0.1, "num_ctx": 4096, "num_predict": 256}
    })
    if not result.get("done") or not result.get("response", "").strip():
        raise SystemExit("Incomplete or empty response")
    print(json.dumps({"model": MODEL, "response": result["response"]}, ensure_ascii=True))

if __name__ == "__main__":
    main()
