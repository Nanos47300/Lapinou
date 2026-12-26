"""Lapinou reliable report delivery V1."""
import json
import base64
import os
import subprocess

import spool
import exchange
from agent_activity import activity

def remote_report(mission_id):

    exchange.check_private()

    endpoint = (
        "repos/Nanos47300/Lapinou-Exchange/"
        "contents/outbox/" + mission_id + ".json"
        "?ref=main"
    )

    result = subprocess.run(
        ["gh", "api", endpoint],
        capture_output=True,
        text=True,
        encoding="utf-8",
        timeout=30,
        creationflags=subprocess.CREATE_NO_WINDOW,
        env={**os.environ, "GH_PROMPT_DISABLED": "1"}
    )

    if result.returncode != 0:
        raise RuntimeError("Remote verification unavailable")

    data = json.loads(result.stdout)

    return json.loads(
        base64.b64decode(data["content"]).decode("utf-8-sig")
    )

def deliver_pending():

    results = []

    for path in spool.pending():

        activity(path.stem, "report_sending", "report")
        try:
            report = spool.load(path)
            mission_id = report["mission_id"]

            exchange.send_report(mission_id, report)

            received = remote_report(mission_id)

            if received != report:
                raise RuntimeError("Remote report mismatch")

            path.unlink()
            activity(mission_id, "report_sent", "report")

            results.append({
                "mission_id": mission_id,
                "status": "delivered"
            })

        except Exception as error:

            activity(path.stem, "report_pending", "report")
            results.append({
                "mission_id": path.stem,
                "status": "pending",
                "error": type(error).__name__
            })

    return results
