"""Shared mission identification and authorization protocol."""

import re
import os

PATTERN = r"(?:TEST|MISSION)-[0-9]{1,32}"


def valid_id(value):
    return isinstance(value, str) and bool(
        re.fullmatch(PATTERN, value)
    )


def valid_filename(value):
    return isinstance(value, str) and bool(
        re.fullmatch(PATTERN + r"[.]json", value)
    )


def authorized(mission, mission_id):
    if not isinstance(mission, dict):
        return False

    if not valid_id(mission_id):
        return False

    if mission.get("id") != mission_id:
        return False

    instruction = mission.get("instruction")

    if not isinstance(instruction, str):
        return False

    if not instruction.strip():
        return False

    if len(instruction) > 16000:
        return False

    if mission_id.startswith("TEST-"):
        return mission.get("public_test") is True

    return (
        mission.get("public_test") is False
        and mission.get("type") == "project_development_v1"
        and os.environ.get("LAPINOU_REAL_MISSIONS") == "1"
        and os.environ.get("LAPINOU_PROJECT_EXECUTION") == "1"
    )