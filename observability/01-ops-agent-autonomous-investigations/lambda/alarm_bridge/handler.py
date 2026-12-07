"""Wake Ops Agent when a CloudWatch alarm enters ALARM.

EventBridge delivers CloudWatch Alarm State Change events here; this reshapes
them into the agent's incident schema and POSTs to the agent space webhook.
Without this bridge an alarm cannot reach the agent on its own - CloudWatch
will not call the webhook itself.

The payload must carry eventType, incidentId, action and priority or the agent
accepts the event but creates no investigation from it. `action` is one of
created, updated, closed, resolved.

Env:
    WEBHOOK_URL   agent space webhook (apikey type)
    WEBHOOK_KEY   its API key, sent as a bearer token
    ONLY_ALARM    "true" to ignore OK and INSUFFICIENT_DATA transitions
"""

import datetime
import json
import os
import urllib.request

URL = os.environ["WEBHOOK_URL"]
KEY = os.environ["WEBHOOK_KEY"]
ONLY_ALARM = os.environ.get("ONLY_ALARM", "true").lower() == "true"

ACTION = {"ALARM": "created", "OK": "resolved", "INSUFFICIENT_DATA": "updated"}


def handler(event, _context):
    detail = event.get("detail", {})
    state = detail.get("state", {}).get("value", "ALARM")
    alarm = detail.get("alarmName", "unknown")
    account = event.get("account", "")
    region = event.get("region", "us-east-1")

    if ONLY_ALARM and state != "ALARM":
        return {"skipped": f"{alarm} -> {state}"}

    payload = {
        "eventType": "incident",
        "incidentId": f"cw-alarm-{alarm}",
        "action": ACTION.get(state, "updated"),
        "priority": "HIGH",
        "title": f"{alarm} is in {state}",
        "description": (
            f"CloudWatch alarm {alarm} entered {state} in account {account} "
            f"({region}). Reason: "
            f"{detail.get('state', {}).get('reason', 'not supplied')}"
        ),
        "source": "cloudwatch-alarm",
        "status": "open" if state == "ALARM" else "closed",
    }

    body = json.dumps(payload).encode()
    ts = datetime.datetime.utcnow().strftime("%Y-%m-%dT%H:%M:%S.000Z")
    req = urllib.request.Request(URL, data=body, method="POST", headers={
        "Content-Type": "application/json",
        "x-amzn-event-timestamp": ts,
        "Authorization": f"Bearer {KEY}",
    })
    with urllib.request.urlopen(req, timeout=20) as resp:
        out = resp.read().decode()[:300]
        print(f"{alarm} {state} -> HTTP {resp.status} {out}")
        return {"status": resp.status, "alarm": alarm, "response": out}
