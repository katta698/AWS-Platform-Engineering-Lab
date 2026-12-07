"""Validate a dead-letter queue before re-driving it.

Triggered by EventBridge on Ops Agent "Investigation Completed" and
"Mitigation Completed". The event carries only a summary_record_id, not the
findings, so the summary is read back with ListJournalRecords.

Refuses to re-drive unless every precondition holds. DRY_RUN defaults to true.
"""

import json
import logging
import os

import boto3

log = logging.getLogger()
log.setLevel(logging.INFO)

DRY_RUN = os.environ.get("DRY_RUN", "true").lower() == "true"
MANAGED_TAG_KEY = os.environ.get("MANAGED_TAG_KEY", "ops-agent-managed")
AGENT_SPACE_ID = os.environ.get("AGENT_SPACE_ID", "")

# A queue with messages in flight is still being worked; leave it alone.
MAX_IN_FLIGHT = 0
# Above this, re-driving risks a thundering herd against the source service.
MAX_MESSAGES = 1000

sqs = boto3.client("sqs")


def _summary(detail):
    """Fetch the investigation summary the event points at."""
    record_id = detail.get("summary_record_id")
    if not record_id:
        return None
    try:
        client = boto3.client("aidevops")
        resp = client.list_journal_records(
            agentSpaceId=detail.get("agent_space_id", AGENT_SPACE_ID),
            recordIds=[record_id],
        )
        return resp.get("records", [None])[0]
    except Exception as exc:  # noqa: BLE001 - never fail the handler on this
        log.warning("could not read journal record %s: %s", record_id, exc)
        return None


def _checks(queue_url):
    """Return (ok, reasons). Every check must pass before a re-drive."""
    reasons = []

    attrs = sqs.get_queue_attributes(
        QueueUrl=queue_url, AttributeNames=["All"]
    )["Attributes"]

    if not queue_url.endswith("-dlq"):
        reasons.append("queue name does not end in -dlq")

    depth = int(attrs.get("ApproximateNumberOfMessages", 0))
    if depth == 0:
        reasons.append("queue is empty, nothing to re-drive")
    if depth > MAX_MESSAGES:
        reasons.append(f"{depth} messages exceeds the {MAX_MESSAGES} cap")

    in_flight = int(attrs.get("ApproximateNumberOfMessagesNotVisible", 0))
    if in_flight > MAX_IN_FLIGHT:
        reasons.append(f"{in_flight} messages in flight, consumer still active")

    # Without RedriveAllowPolicy the source queue is unknown, so a move task
    # has nowhere safe to send messages back to.
    if "RedriveAllowPolicy" not in attrs:
        reasons.append("no RedriveAllowPolicy, source queue unknown")

    tags = sqs.list_queue_tags(QueueUrl=queue_url).get("Tags", {})
    if tags.get(MANAGED_TAG_KEY) != "true":
        reasons.append(f"missing {MANAGED_TAG_KEY}=true tag")

    return (not reasons), reasons


def handler(event, _context):
    detail = event.get("detail", {})
    log.info("event %s for space %s", event.get("detail-type"), AGENT_SPACE_ID)

    summary = _summary(detail)
    if summary:
        log.info("summary record: %s", json.dumps(summary, default=str)[:800])

    # Queue ARNs the investigation referenced. Confirm this matches the shape
    # your investigations actually emit before setting DRY_RUN=false.
    queue_arns = [
        r for r in detail.get("resource_arns", [])
        if ":sqs:" in r and r.endswith("-dlq")
    ]
    if not queue_arns:
        return {"status": "no_dlq_in_event"}

    results = []
    for arn in queue_arns:
        parts = arn.split(":")
        region, account, name = parts[3], parts[4], parts[5]
        url = f"https://sqs.{region}.amazonaws.com/{account}/{name}"

        ok, reasons = _checks(url)
        if not ok:
            log.info("refusing %s: %s", name, "; ".join(reasons))
            results.append({"queue": name, "redriven": False, "reasons": reasons})
            continue

        if DRY_RUN:
            log.info("DRY_RUN: would re-drive %s", name)
            results.append({"queue": name, "redriven": False, "reasons": ["dry run"]})
            continue

        task = sqs.start_message_move_task(SourceArn=arn)
        log.info("re-drive started for %s: %s", name, task.get("TaskHandle"))
        results.append({"queue": name, "redriven": True, "task": task.get("TaskHandle")})

    return {"status": "ok", "results": results}
