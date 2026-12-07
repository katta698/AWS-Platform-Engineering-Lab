"""PoC workload: scans unpartitioned S3 objects and writes to DynamoDB.

Stands in for an embedded-DuckDB analytics function. The scan is deliberately
flat and in-memory so a large `scan_depth` drives duration and memory up,
giving the right-sizing skill a real signal to read.

Raises on a poison-pill message so SQS retries exhaust and the message lands
in the DLQ.
"""

import json
import os
import time

import boto3

BUCKET = os.environ["BUCKET"]
TABLE = os.environ["TABLE"]

s3 = boto3.client("s3")
ddb = boto3.resource("dynamodb")


def _scan(depth):
    """Read `depth` objects fully into memory and aggregate them."""
    keys = [
        o["Key"]
        for o in s3.list_objects_v2(Bucket=BUCKET, Prefix="events/").get("Contents", [])
    ]
    rows = []
    for key in keys[:depth]:
        body = s3.get_object(Bucket=BUCKET, Key=key)["Body"].read()
        rows.extend(json.loads(body))
    total = sum(r["value"] for r in rows)
    return {"objects": len(keys[:depth]), "rows": len(rows), "total": total}


def _handle_message(body):
    payload = json.loads(body)

    # Poison pill: the injector sends this to force the DLQ path.
    if payload.get("poison"):
        raise ValueError(f"unprocessable message: {payload.get('reason', 'poison pill')}")

    if payload.get("hot_partition"):
        table = ddb.Table(TABLE)
        # Every write on one partition key - this is what throttles.
        for i in range(payload.get("writes", 25)):
            table.put_item(Item={"pk": "HOT#0", "sk": f"{time.time_ns()}#{i}", "v": "x" * 256})
        return {"wrote": payload.get("writes", 25)}

    return _scan(payload.get("scan_depth", 1))


def handler(event, _context):
    # SQS batch
    if "Records" in event:
        return [_handle_message(r["body"]) for r in event["Records"]]

    # Direct invoke
    return _handle_message(json.dumps(event))
