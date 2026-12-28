"""Firehose transform for week 34.

Returns one result per input record: Ok, Dropped or ProcessingFailed. Firehose
writes anything not Ok into the delivery stream's error_output_prefix using a
successful S3 put, and publishes no metric counting those records.

TRANSFORM_MODE=ok marks every record Ok; fail marks every record
ProcessingFailed. The mode is read per invocation so the same deployed function
serves both measurements.

Records must be newline-terminated or every buffered batch lands in S3 as one
unparseable JSON line.
"""

import base64
import json
import os


def handler(event, context):
    mode = os.environ.get("TRANSFORM_MODE", "ok")
    out = []

    for record in event["records"]:
        if mode == "fail":
            # No exception is raised and nothing is logged as an error: this is
            # a successful invocation returning a per-record verdict, which is
            # why the invocation-level metrics stay green.
            out.append({"recordId": record["recordId"], "result": "ProcessingFailed"})
            continue

        raw = base64.b64decode(record["data"]).decode("utf-8")
        payload = json.loads(raw)
        payload["transformed"] = True

        out.append(
            {
                "recordId": record["recordId"],
                "result": "Ok",
                "data": base64.b64encode(
                    (json.dumps(payload) + "\n").encode("utf-8")
                ).decode("utf-8"),
            }
        )

    print(json.dumps({"mode": mode, "records_in": len(event["records"]), "records_out": len(out)}))
    return {"records": out}
