"""Read a local mission and produce a proposal, never execute generated code."""
import argparse
import json
from pathlib import Path
from ollama_probe import request, MODEL

def main():
    parser = argparse.ArgumentParser()
    parser.add_argument("mission", type=Path)
    parser.add_argument("--report", type=Path, required=True)
    args = parser.parse_args()
    mission = json.loads(args.mission.read_text(encoding="utf-8-sig"))
    instruction = mission["instruction"]
    if not isinstance(instruction, str) or not instruction.strip() or len(instruction) > 12000:
        raise ValueError("Invalid instruction")
    result = request("/api/generate", {
        "model": MODEL, "stream": False,
        "prompt": "Respond in French. Produce a code proposal only.\n" + instruction,
        "options": {"temperature": 0.1, "num_ctx": 8192, "num_predict": 2048}
    })
    if not result.get("done") or not result.get("response", "").strip():
        raise RuntimeError("Incomplete response")
    report = {"mission_id": mission["id"], "model": MODEL,
              "status": "proposal_only", "response": result["response"]}
    with args.report.open("x", encoding="utf-8") as output:
        json.dump(report, output, ensure_ascii=False, indent=2)
    print("Report created:", args.report)

if __name__ == "__main__":
    main()
