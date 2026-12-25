"""Local-only Ollama connectivity and code generation smoke test."""
import json
import os
import time
import tempfile
from pathlib import Path
import urllib.request

BASE = "http://127.0.0.1:11434"
MODEL = "qwen2.5-coder:7b"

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
    req = urllib.request.Request(BASE + path, data=data,
                                 headers={"Content-Type": "application/json"})
    # Per-read inactivity limit. A slow stream that makes progress can continue.
    timeout = 300 if payload is None else min(900, 300 + len(payload.get("prompt", "")) // 150)
    with urllib.request.urlopen(req, timeout=timeout) as response:
        if payload is not None and payload.get("stream") is True:
            parts = []
            started = time.time()
            last_update = 0
            fragments = 0
            characters = 0

            publish_progress(0, 0, started, "stream_started")

            for line in response:
                if not line.strip():
                    continue
                event = json.loads(line)
                if event.get("error"):
                    raise RuntimeError("Ollama stream error")
                fragment = event.get("response", "")
                if not isinstance(fragment, str) or characters + len(fragment) > 250000:
                    raise ValueError("Invalid or oversized Ollama stream")
                parts.append(fragment)

                if fragment:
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
            raise RuntimeError("Incomplete Ollama stream")
        return json.load(response)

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
