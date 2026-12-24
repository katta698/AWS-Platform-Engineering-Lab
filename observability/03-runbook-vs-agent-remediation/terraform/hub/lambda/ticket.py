"""Branch A's ticket and notification leg.

Invoked by EventBridge on two kinds of event:

  CloudWatch Alarm State Change -> open a Jira issue, post to Teams, and start
                                   the approval runbook in the spoke
  SSM Automation step status    -> comment on the issue and move it to Done

The agent gets ticketing and chat as agent-space capability providers. A
runbook gets neither, so everything here is the cost of giving the cheap path
the same chain -- which is what H6 measures.

Credentials come from Secrets Manager by ARN. The Jira issue key is carried in
the Automation execution's tag rather than a database, so there is no state to
keep between the two invocations.
"""
from __future__ import annotations

import base64
import json
import os
import urllib.error
import urllib.parse
import urllib.request

import boto3

JIRA_SITE = os.environ["JIRA_SITE"]              # kattajayant.atlassian.net
JIRA_PROJECT = os.environ["JIRA_PROJECT"]        # OPS
JIRA_SECRET_ARN = os.environ["JIRA_SECRET_ARN"]
TEAMS_SECRET_ARN = os.environ.get("TEAMS_SECRET_ARN", "")
SPOKE_ROLE_ARN = os.environ["SPOKE_ROLE_ARN"]
RUNBOOK = os.environ["RUNBOOK_NAME"]
AUTOMATION_ROLE_ARN = os.environ["AUTOMATION_ROLE_ARN"]
MANAGED_VOLUME = os.environ["MANAGED_VOLUME_ID"]
INSTANCE_ID = os.environ["INSTANCE_ID"]
ALARM_NAME = os.environ["ALARM_NAME"]
GROW_BY_GIB = os.environ.get("GROW_BY_GIB", "4")
MOUNT_POINT = os.environ.get("MOUNT_POINT", "/data")

secrets = boto3.client("secretsmanager")
sts = boto3.client("sts")

_cache: dict[str, dict] = {}


def _secret(arn):
    if arn not in _cache:
        _cache[arn] = json.loads(
            secrets.get_secret_value(SecretId=arn)["SecretString"])
    return _cache[arn]


def _jira(method, path, body=None):
    cred = _secret(JIRA_SECRET_ARN)
    auth = base64.b64encode(
        f"{cred['email']}:{cred['token']}".encode()).decode()
    req = urllib.request.Request(
        f"https://{JIRA_SITE}/rest/api/3{path}",
        method=method,
        data=json.dumps(body).encode() if body is not None else None,
        headers={"Authorization": f"Basic {auth}",
                 "Content-Type": "application/json",
                 "Accept": "application/json"})
    try:
        with urllib.request.urlopen(req, timeout=20) as r:
            raw = r.read()
            return json.loads(raw) if raw else {}
    except urllib.error.HTTPError as e:
        # Jira returns the reason in the body; the status alone says nothing
        # useful about which field it rejected.
        print(f"jira {method} {path} -> {e.code}: {e.read()[:400]}")
        raise


def _adf(text):
    """Jira's v3 API takes Atlassian Document Format, not a plain string."""
    return {"type": "doc", "version": 1, "content": [
        {"type": "paragraph", "content": [{"type": "text", "text": text}]}]}


def _teams(title, lines):
    """Post to the channel through a Power Automate Workflows trigger.

    Not a MessageCard: Office 365 connectors, and the Incoming Webhook with
    them, were retired in May 2026. The replacement takes {"text": ...} and
    answers 202, not 200.
    """
    if not TEAMS_SECRET_ARN:
        print("no Teams webhook configured, skipping notification")
        return
    url = _secret(TEAMS_SECRET_ARN)["url"]
    # Plain text. The Workflows trigger does not render markdown the way the
    # retired connector cards did, so asterisks appear literally in the
    # channel. The POST answers 202 either way, which is why this is only
    # visible in a screenshot of the channel and not in any status code.
    body = {"text": "%s\n%s" % (title, "\n".join(lines))}
    req = urllib.request.Request(
        url, method="POST", data=json.dumps(body).encode(),
        headers={"Content-Type": "application/json"})
    try:
        with urllib.request.urlopen(req, timeout=20) as r:
            print(f"teams -> {r.status}")
    except Exception as e:                                        # noqa: BLE001
        # A notification that fails must not fail the remediation it is
        # describing. The ticket and the runbook are the record; Teams is a
        # convenience.
        print(f"teams notification failed, continuing: {e}")


def _spoke(service):
    c = sts.assume_role(RoleArn=SPOKE_ROLE_ARN,
                        RoleSessionName="obs03-ticket")["Credentials"]
    return boto3.client(
        service,
        aws_access_key_id=c["AccessKeyId"],
        aws_secret_access_key=c["SecretAccessKey"],
        aws_session_token=c["SessionToken"])


def on_alarm(detail):
    name = detail["alarmName"]
    reason = detail.get("state", {}).get("reason", "")

    issue = _jira("POST", "/issue", {"fields": {
        "project": {"key": JIRA_PROJECT},
        "issuetype": {"name": "Task"},
        "summary": f"{name}: /data above threshold",
        "description": _adf(
            f"CloudWatch alarm {name} entered ALARM.\n\n{reason}\n\n"
            f"Volume {MANAGED_VOLUME} on {INSTANCE_ID}. "
            f"Routed to runbook {RUNBOOK}, which pauses for approval."),
    }})
    key = issue["key"]
    print(f"opened {key}")

    # SizeGib is an absolute target, not an increment, so it is read from the
    # volume rather than configured. A constant fixes the first incident and
    # makes every later one a no-op that still reports Success: a 12 GiB
    # volume asked to become 12 GiB changes nothing, the step succeeds, and
    # the ticket closes with the alarm still firing.
    ec2 = _spoke("ec2")
    current = ec2.describe_volumes(
        VolumeIds=[MANAGED_VOLUME])["Volumes"][0]["Size"]
    target = current + int(GROW_BY_GIB)
    print(f"{MANAGED_VOLUME} is {current} GiB, growing to {target}")

    ssm = _spoke("ssm")
    try:
        ex = ssm.start_automation_execution(
            DocumentName=RUNBOOK,
            Parameters={
                "VolumeId": [MANAGED_VOLUME],
                "SizeGib": [str(target)],
                "MountPoint": [MOUNT_POINT],
                "InstanceId": [INSTANCE_ID],
                "AutomationAssumeRole": [AUTOMATION_ROLE_ARN],
            },
            Tags=[{"Key": "jira-issue", "Value": key},
                  {"Key": "lab", "Value": "obs-03"}],
        )
    except Exception as e:                                        # noqa: BLE001
        _jira("POST", f"/issue/{key}/comment", {"body": _adf(
            f"Could not start {RUNBOOK}: {e}. No remediation is running.")})
        _teams(f"Runbook did not start: {name}",
               [f"{key} is open but nothing is remediating", str(e)])
        raise
    eid = ex["AutomationExecutionId"]
    print(f"started {eid}")

    _teams(f"Disk alarm: {name}", [
        f"{key} opened in Jira",
        f"Volume `{MANAGED_VOLUME}` on `{INSTANCE_ID}`",
        f"Runbook `{RUNBOOK}` is waiting for approval",
        reason,
        f"Approve: https://console.aws.amazon.com/systems-manager/automation/"
        f"execution/{eid}",
    ])
    return {"issue": key, "execution": eid}


def on_automation(detail):
    eid = detail.get("automation-execution-id") or detail.get("ExecutionId")
    status = detail.get("status") or detail.get("Status")
    ssm = _spoke("ssm")
    # list_tags_for_resource, not describe_automation_executions: the metadata
    # that describe returns has no Tags key at all, so the tag set at
    # StartAutomationExecution is invisible there and the ticket silently
    # stays open.
    tags = {t["Key"]: t["Value"] for t in ssm.list_tags_for_resource(
        ResourceType="Automation", ResourceId=eid).get("TagList", [])}
    key = tags.get("jira-issue")
    if not key:
        # The wrapper calls AWS-ExtendEbsVolume through executeAutomation, and
        # that inner execution finishes with its own event and no tag. Only the
        # wrapper carries the ticket.
        print(f"execution {eid} carries no jira-issue tag, nothing to close")
        return {}

    _jira("POST", f"/issue/{key}/comment",
          {"body": _adf(f"Runbook {RUNBOOK} finished: {status}. "
                        f"Execution {eid}.")})

    # Deliberately does not close. This handler knows whether the run
    # finished, which is not the same question as whether the disk is still
    # full. on_recovery closes, on the alarm's own OK event.
    _teams(f"Runbook {status}", [
        f"{key} updated", f"Execution `{eid}`", f"Status {status}"])
    return {"issue": key, "status": status}


def on_recovery(detail):
    """Close the open ticket when the alarm itself says the fault is gone.

    Closing on the runbook's exit code was wrong twice over. It closed a
    no-op resize that fixed nothing, and once a guard was added it closed
    nothing at all: the runbook finishes in about 40 seconds and the alarm
    needs a fresh 60-second datapoint, so the guard always saw ALARM.

    The alarm is the only thing that knows whether the disk is still full,
    and it says so in its own event. No polling, no sleep, no race.
    """
    name = detail["alarmName"]
    jql = (f'project = {JIRA_PROJECT} AND statusCategory != Done '
           f'AND summary ~ "{name}" ORDER BY created DESC')
    found = _jira("GET", "/search/jql?maxResults=20&fields=summary&jql="
                  + urllib.parse.quote(jql)).get("issues", [])
    if not found:
        print(f"{name} recovered, no open issue to close")
        return {"closed": []}

    closed = []
    for issue in found:
        key = issue["key"]
        _jira("POST", f"/issue/{key}/comment", {"body": _adf(
            f"{name} returned to OK. The fault is cleared.")})
        ts = _jira("GET", f"/issue/{key}/transitions")["transitions"]
        done = next((t for t in ts if t["name"].lower() == "done"), None)
        if done:
            _jira("POST", f"/issue/{key}/transitions",
                  {"transition": {"id": done["id"]}})
            closed.append(key)
            print(f"{key} -> Done ({name} recovered)")
    if closed:
        _teams(f"Resolved: {name}",
               [f"{', '.join(closed)} closed", "The alarm returned to OK."])
    return {"closed": closed}


def lambda_handler(event, context):
    print(json.dumps(event)[:1500])
    detail = event.get("detail", {})
    dt = event.get("detail-type", "")

    if dt == "CloudWatch Alarm State Change":
        v = detail.get("state", {}).get("value")
        if v == "ALARM":
            return on_alarm(detail)
        if v == "OK":
            return on_recovery(detail)
        print(f"state {v}, ignoring")
        return {"skipped": v}

    if dt.startswith("EC2 Automation"):
        return on_automation(detail)

    print(f"unhandled detail-type {dt!r}")
    return {"skipped": dt}
