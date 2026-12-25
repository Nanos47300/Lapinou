import hashlib
import json
import os
import tempfile
from pathlib import Path


REVIEW_SCHEMA = {
    "type": "object",
    "properties": {
        "passed": {"type": "boolean"},
        "reason": {"type": "string", "minLength": 1},
    },
    "required": ["passed", "reason"],
    "additionalProperties": False,
}


class InvalidAuditResponse(ValueError):
    """No usable decision. Let the worker schedule bounded recovery."""


def _unique_pairs(pairs):
    result = {}
    for key, value in pairs:
        if key in result:
            raise InvalidAuditResponse("Duplicate audit field")
        result[key] = value
    return result


def _decode(response):
    if not isinstance(response, str):
        raise InvalidAuditResponse("non-text response")
    try:
        result = json.loads(response, object_pairs_hook=_unique_pairs)
    except json.JSONDecodeError as exc:
        raise InvalidAuditResponse("invalid JSON") from exc
    if not isinstance(result, dict):
        raise InvalidAuditResponse("expected an object")
    if type(result.get("passed")) is not bool:
        raise InvalidAuditResponse("missing or non-boolean passed")
    if not isinstance(result.get("reason"), str) or not result["reason"].strip():
        if result["passed"] is False:
            # An explicit rejection stands even when its explanation is missing.
            return {"passed": False, "reason": "Audit rejected without a usable reason"}
        raise InvalidAuditResponse("missing or invalid reason")
    return result


def review_response(prompt, model):
    for attempt in range(2):
        query = prompt
        if attempt:
            prefix = (
                "The previous output did not match the audit schema. "
                "Review the same evidence. Output a single JSON object with "
                "a boolean passed and a non-empty string reason. "
                "Reject unresolved concerns. No markdown.\n"
            )
            if len(prefix) + len(prompt) <= 100000:
                query = prefix + prompt
        raw = model(query)
        try:
            result = _decode(raw)
        except InvalidAuditResponse as exc:
            print("LOUIS: audit format error", attempt + 1, "/ 2:", exc, flush=True)
            if attempt:
                raise
            continue
        if result["passed"] is False:
            return json.dumps(result, ensure_ascii=False, separators=(",", ":"))
        return raw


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

            result = _decode(response)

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

    response = review_response(prompt, model)
    result = _decode(response)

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
