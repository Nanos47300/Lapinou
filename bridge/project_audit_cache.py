import hashlib
import json
import os
import tempfile
from pathlib import Path


def cached_review(root, prompt, model):

    cache = root.parent / "audit"
    cache.mkdir(parents=True, exist_ok=True)

    digest = hashlib.sha256(
        prompt.encode("utf-8")
    ).hexdigest()

    # Keep the full digest with the record and shorten the Windows path.
    target = cache / (digest[:32] + ".json")

    if target.is_file():

        try:
            saved = json.loads(
                target.read_text(encoding="utf-8")
            )

            response = saved["response"]

            checksum = hashlib.sha256(
                response.encode("utf-8")
            ).hexdigest()

            result = json.loads(response)

            if (
                saved["prompt_hash"] == digest
                and saved["response_hash"] == checksum
                and isinstance(result, dict)
                and result.get("passed") is True
                and isinstance(result.get("reason"), str)
            ):
                print("LOUIS: validated audit recovered")
                return response

        except (ValueError, KeyError, TypeError, AttributeError):
            pass

    response = model(prompt)

    if not isinstance(response, str):
        raise ValueError("Invalid audit response")

    result = json.loads(response)

    if (
        not isinstance(result, dict)
        or type(result.get("passed")) is not bool
        or not isinstance(result.get("reason"), str)
    ):
        raise ValueError("Invalid audit structure")

    if result["passed"] is not True:
        return response

    record = {
        "prompt_hash": digest,
        "response_hash": hashlib.sha256(
            response.encode("utf-8")
        ).hexdigest(),
        "response": response
    }

    fd, temporary = tempfile.mkstemp(
        prefix="audit-",
        suffix=".tmp",
        dir=cache
    )

    try:
        with os.fdopen(fd, "w", encoding="utf-8") as handle:
            json.dump(record, handle)
            handle.flush()
            os.fsync(handle.fileno())

        os.replace(temporary, target)

    finally:
        Path(temporary).unlink(missing_ok=True)

    print("LOUIS: validated audit saved")

    return response
