"""Local-only Ollama connectivity and code generation smoke test."""
import json
import urllib.request

BASE = "http://127.0.0.1:11434"
MODEL = "qwen2.5-coder:7b"

def request(path, payload=None):
    data = None if payload is None else json.dumps(payload).encode("utf-8")
    req = urllib.request.Request(BASE + path, data=data,
                                 headers={"Content-Type": "application/json"})
    with urllib.request.urlopen(req, timeout=300) as response:
        if payload is not None and payload.get("stream") is True:
            parts = []
            for line in response:
                if not line.strip():
                    continue
                event = json.loads(line)
                if event.get("error"):
                    raise RuntimeError("Ollama stream error")
                parts.append(event.get("response", ""))
                if event.get("done"):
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
