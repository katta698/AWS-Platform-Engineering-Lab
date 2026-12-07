"""Inject realistic, reversible faults into the PoC workload.

    python scripts/inject_fault.py            # everything
    python scripts/inject_fault.py --only dlq,throttle
    python scripts/inject_fault.py --restore  # put the Owner tag back

Resource identifiers come from `terraform output -json` in
terraform/poc-workload, so nothing is hardcoded. Every fault is recorded in
poc_evidence/commands.jsonl for the evidence report.
"""

import argparse
import concurrent.futures
import datetime
import json
import pathlib
import subprocess
import sys
import time

import boto3
from botocore.exceptions import ClientError

ROOT = pathlib.Path(__file__).resolve().parent.parent
TF_DIR = ROOT / "terraform" / "poc-workload"
EVIDENCE = ROOT / "poc_evidence"
LOG = EVIDENCE / "commands.jsonl"

SESSION = None
FAULTS = ("latency", "dlq", "throttle", "tagging")


def record(step, command, result):
    """Append to the command log the evidence report renders."""
    EVIDENCE.mkdir(parents=True, exist_ok=True)
    with LOG.open("a", encoding="utf-8") as fh:
        fh.write(json.dumps({
            "ts": datetime.datetime.now().isoformat(timespec="seconds"),
            "step": step,
            "command": command,
            "result": result,
        }) + "\n")
    print(f"  {step}: {result}")


def session_for(outputs):
    """The workload lives in a spoke account; assume into it like Terraform does.

    The account id is taken from the DLQ ARN so no extra output is required.
    """
    account = outputs["dlq_arn"].split(":")[4]
    current = boto3.client("sts").get_caller_identity()["Account"]
    if account == current:
        return boto3.Session()
    creds = boto3.client("sts").assume_role(
        RoleArn=f"arn:aws:iam::{account}:role/OrganizationAccountAccessRole",
        RoleSessionName="inject-fault",
    )["Credentials"]
    print(f"assumed into {account}")
    return boto3.Session(
        aws_access_key_id=creds["AccessKeyId"],
        aws_secret_access_key=creds["SecretAccessKey"],
        aws_session_token=creds["SessionToken"],
    )


def tf_outputs():
    out = subprocess.run(
        ["terraform", f"-chdir={TF_DIR}", "output", "-json"],
        capture_output=True, text=True,
    )
    if out.returncode != 0:
        sys.exit(f"terraform output failed - is poc-workload applied?\n{out.stderr[:400]}")
    return {k: v["value"] for k, v in json.loads(out.stdout).items()}


# --------------------------------------------------------------- the faults

def fault_latency(o):
    """Heavy unpartitioned scan: drives Lambda duration and memory up."""
    lam = SESSION.client("lambda", region_name=o["region"])
    payload = {"scan_depth": 12}

    def one(_):
        return lam.invoke(
            FunctionName=o["scanner_function"],
            InvocationType="RequestResponse",
            Payload=json.dumps(payload).encode(),
        )["StatusCode"]

    # Concurrent so there are cold starts and a visible duration distribution.
    with concurrent.futures.ThreadPoolExecutor(max_workers=5) as pool:
        codes = list(pool.map(one, range(10)))

    record("latency", f"lambda invoke {o['scanner_function']} x10 scan_depth=12",
           f"{codes.count(200)}/10 returned 200")


def fault_dlq(o):
    """Poison pills: fail twice each, then land in the DLQ."""
    sqs = SESSION.client("sqs", region_name=o["region"])
    for i in range(5):
        sqs.send_message(
            QueueUrl=o["queue_url"],
            MessageBody=json.dumps({"poison": True, "reason": f"malformed-{i}"}),
        )
    record("dlq", f"sqs send-message {o['queue_url']} x5 (poison)",
           "sent; maxReceiveCount=2 so expect DLQ depth 5 within ~2 min")


def fault_throttle(o):
    """Exhaust burst capacity, then keep writing, so throttling is unavoidable.

    A new idle table banks up to 300 seconds of unused WCU, so a trickle of
    small writes never throttles. Items are sized to ~8 WCU each and written
    concurrently to drain the burst first.
    """
    table = SESSION.resource("dynamodb", region_name=o["region"]).Table(o["table_name"])
    blob = "x" * 7800          # just under 8 KB -> 8 WCU per write
    written = throttled = 0
    lock = __import__("threading").Lock()
    deadline = time.time() + 90

    def writer(n):
        nonlocal written, throttled
        while time.time() < deadline:
            try:
                table.put_item(Item={"pk": "HOT#0", "sk": f"{time.time_ns()}-{n}", "v": blob})
                with lock:
                    written += 1
            except ClientError as exc:
                if exc.response["Error"]["Code"] == "ProvisionedThroughputExceededException":
                    with lock:
                        throttled += 1
                else:
                    raise

    with concurrent.futures.ThreadPoolExecutor(max_workers=8) as pool:
        list(pool.map(writer, range(8)))

    record("throttle",
           f"dynamodb put-item {o['table_name']} pk=HOT#0, 8 threads x 8KB for 90s",
           f"{written} writes, {throttled} throttled")


def fault_tagging(o):
    """Remove the Owner tag so the tagging-compliance skill has a target."""
    ec2 = SESSION.client("ec2", region_name=o["region"])
    current = ec2.describe_tags(
        Filters=[{"Name": "resource-id", "Values": [o["instance_id"]]}]
    )["Tags"]
    owner = next((t["Value"] for t in current if t["Key"] == "Owner"), None)

    if owner is None:
        record("tagging", f"ec2 describe-tags {o['instance_id']}", "Owner already absent")
        return

    # Stash it so --restore can put it back exactly.
    (EVIDENCE / "owner_tag.json").write_text(
        json.dumps({"instance_id": o["instance_id"], "owner": owner})
    )
    ec2.delete_tags(Resources=[o["instance_id"]], Tags=[{"Key": "Owner", "Value": owner}])
    record("tagging", f"ec2 delete-tags {o['instance_id']} Key=Owner",
           f"removed Owner={owner}; saved for --restore")


def restore(o):
    saved = EVIDENCE / "owner_tag.json"
    if not saved.exists():
        print("nothing to restore")
        return
    data = json.loads(saved.read_text())
    SESSION.client("ec2", region_name=o["region"]).create_tags(
        Resources=[data["instance_id"]],
        Tags=[{"Key": "Owner", "Value": data["owner"]}],
    )
    record("restore", f"ec2 create-tags {data['instance_id']} Owner={data['owner']}", "restored")
    saved.unlink()


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--only", help=f"comma-separated subset of {','.join(FAULTS)}")
    ap.add_argument("--restore", action="store_true", help="undo the tagging fault")
    args = ap.parse_args()

    o = tf_outputs()
    global SESSION
    SESSION = session_for(o)
    print(f"targeting {o['scanner_function']} in {o['region']}\n")

    if args.restore:
        restore(o)
        return 0

    wanted = args.only.split(",") if args.only else list(FAULTS)
    for name in wanted:
        if name not in FAULTS:
            sys.exit(f"unknown fault {name!r}; choose from {','.join(FAULTS)}")
        print(f"[{name}]")
        globals()[f"fault_{name}"](o)

    print(f"\nfaults injected. CloudWatch alarm '{o['alarm_name']}' should fire within ~2 minutes.")
    print("Give Ops Agent 5-10 minutes to investigate, then run verify_and_capture.py.")
    print("Remember: python scripts/inject_fault.py --restore")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
