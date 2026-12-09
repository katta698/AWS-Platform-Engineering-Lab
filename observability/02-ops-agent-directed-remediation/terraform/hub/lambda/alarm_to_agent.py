"""Wake Ops Agent when a CloudWatch alarm in the spoke enters ALARM.

CloudWatch cannot call a webhook itself, and there is no native EventBridge
target for an agent space, so something has to translate. This is that step.

Differences from lab 01's version, both deliberate:

  * HMAC, not a bearer token. The agent space webhook is `hmac` type, so each
    request carries an HMAC-SHA256 of "<timestamp>:<body>" base64-encoded, in
    x-amzn-event-signature, with the timestamp in x-amzn-event-timestamp. The
    signed bytes and the sent bytes must be identical, so the body is
    serialised once and reused.
  * The secret is read from Secrets Manager, not an environment variable.
    Lab 01 kept it in an env var and it ended up in a screenshot.

The payload must carry eventType, incidentId, action and priority. Without
them the webhook answers 200 and creates nothing, which is easy to miss.
"""

import base64
import datetime
import hashlib
import hmac
import json
import os
import urllib.request

import boto3

SECRET_ID = os.environ["WEBHOOK_SECRET_ID"]
URL = os.environ["WEBHOOK_URL"]
ONLY_ALARM = os.environ.get("ONLY_ALARM", "true").lower() == "true"

ACTION = {"ALARM": "created", "OK": "resolved", "INSUFFICIENT_DATA": "updated"}
PRIORITY = {"ALARM": "HIGH", "OK": "LOW", "INSUFFICIENT_DATA": "MEDIUM"}

_secret = None


def _get_secret():
    # Cached across invocations; the container outlives a single alarm.
    global _secret
    if _secret is None:
        _secret = boto3.client("secretsmanager").get_secret_value(
            SecretId=SECRET_ID)["SecretString"].strip()
    return _secret


def handler(event, _context):
    detail = event.get("detail", {})
    state = detail.get("state", {}).get("value", "ALARM")
    alarm = detail.get("alarmName", "unknown")
    account = event.get("account", "")
    region = event.get("region", "us-east-1")

    if ONLY_ALARM and state != "ALARM":
        return {"skipped": f"{alarm} -> {state}"}

    reason = detail.get("state", {}).get("reason", "")
    payload = {
        "eventType": "incident",
        # Stable per alarm, so repeat firings link rather than duplicate.
        "incidentId": f"{account}-{alarm}",
        "action": ACTION.get(state, "updated"),
        "priority": PRIORITY.get(state, "MEDIUM"),
        "title": f"{alarm} is {state}",
        "description": reason,
        "timestamp": datetime.datetime.now(datetime.timezone.utc)
                     .isoformat().replace("+00:00", "Z"),
        "service": "AWS/EC2",
        "data": {"alarmName": alarm, "accountId": account,
                 "region": region, "state": state},
    }

    body = json.dumps(payload)
    ts = datetime.datetime.now(datetime.timezone.utc).isoformat().replace("+00:00", "Z")
    sig = base64.b64encode(
        hmac.new(_get_secret().encode(), f"{ts}:{body}".encode("utf-8"),
                 hashlib.sha256).digest()).decode()

    req = urllib.request.Request(
        URL, data=body.encode("utf-8"), method="POST",
        headers={"Content-Type": "application/json",
                 "x-amzn-event-timestamp": ts,
                 "x-amzn-event-signature": sig})
    with urllib.request.urlopen(req, timeout=20) as r:
        # 200 does not mean an investigation started; the body says which.
        return {"status": r.status, "body": r.read(400).decode(errors="replace"),
                "incidentId": payload["incidentId"]}
