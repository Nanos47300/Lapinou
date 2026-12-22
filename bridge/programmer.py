"""Lapinou structured code generation V1."""
import json
import workspace
from ollama_probe import request, MODEL

def generate(mission_id, instruction):

    prompt = (
        "Tu es un programmeur Python. "
        "Retourne uniquement un objet JSON valide. "
        "Structure obligatoire : "
        '{"files":[{"name":"main.py","content":"code Python"},'
        '{"name":"test_main.py","content":"tests unittest"}]}. '
        "Maximum deux fichiers. "
        "Aucun Markdown. Aucun commentaire hors JSON. "
        "Aucun acces reseau ou fichier personnel. "
        "Mission : " + instruction
    )

    result = request("/api/generate", {
        "model": MODEL,
        "stream": False,
        "format": "json",
        "prompt": prompt,
        "options": {
            "num_ctx": 4096,
            "num_predict": 2048,
            "temperature": 0.1
        }
    })

    if not result.get("done"):
        raise RuntimeError("Incomplete generation")

    if result.get("done_reason") == "length":
        raise RuntimeError("Truncated generation")

    data = json.loads(result["response"])
    files = data.get("files")

    if not isinstance(files, list) or len(files) != 2:
        raise ValueError("Invalid file count")

    names = [item["name"] for item in files]

    if set(names) != {"main.py", "test_main.py"}:
        raise ValueError("Unexpected filenames")

    for item in files:
        compile(item["content"], item["name"], "exec")

    written = []

    for item in files:
        target = workspace.write_file(
            mission_id,
            item["name"],
            item["content"]
        )
        written.append(str(target))

    return written
