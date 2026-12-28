#!/usr/bin/env python3
"""Send a known number of records of a known size to the week 34 stream.

    python scripts/produce.py --records 2000 --size 800

Exact byte counts are the point: Firehose bills each record rounded up to a
5 KB boundary, so the lab needs the real total to compare against the bill.
Writes results/produced-<timestamp>.json as the record of what was sent.
"""

import argparse
import json
import math
import os
import time
import uuid

import boto3

FIREHOSE_ROUNDING_BYTES = 5 * 1024
BATCH = 500  # PutRecords maximum


def build_record(size):
    """A JSON event of exactly `size` bytes.

    Every field but payload is fixed width (uuid4 is always 36 characters, the
    timestamp always 20), so the envelope length is constant and padding is a
    single subtraction.
    """
    skeleton = {
        "event_id": str(uuid.uuid4()),
        "event_type": "page_view",
        "emitted_at": time.strftime("%Y-%m-%dT%H:%M:%SZ", time.gmtime()),
        "payload": "",
    }
    overhead = len(json.dumps(skeleton).encode("utf-8"))
    if overhead > size:
        raise SystemExit("ERROR: --size %d is below the %d-byte envelope." % (size, overhead))
    skeleton["payload"] = "x" * (size - overhead)
    body = json.dumps(skeleton).encode("utf-8")
    assert len(body) == size, "envelope is not fixed width: got %d, want %d" % (len(body), size)
    return body


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--stream", default="week34-events")
    ap.add_argument("--records", type=int, default=2000)
    ap.add_argument("--size", type=int, default=800, help="bytes per record")
    ap.add_argument("--region", default="us-east-1")
    args = ap.parse_args()

    client = boto3.client("kinesis", region_name=args.region)

    sent = 0
    failed = 0
    total_bytes = 0
    started = time.time()

    while sent + failed < args.records:
        n = min(BATCH, args.records - sent - failed)
        entries = []
        for _ in range(n):
            body = build_record(args.size)
            total_bytes += len(body)
            entries.append({"Data": body, "PartitionKey": str(uuid.uuid4())})

        resp = client.put_records(StreamName=args.stream, Records=entries)
        bad = resp.get("FailedRecordCount", 0)
        failed += bad
        sent += n - bad
        if bad:
            print("  %d records rejected in this batch" % bad)

    elapsed = time.time() - started
    billed = args.records * FIREHOSE_ROUNDING_BYTES
    result = {
        "stream": args.stream,
        "records_sent": sent,
        "records_failed": failed,
        "bytes_per_record": args.size,
        "actual_bytes": total_bytes,
        "actual_mb": round(total_bytes / 1024 / 1024, 4),
        "firehose_billed_bytes_if_rounded": billed,
        "firehose_billed_mb_if_rounded": round(billed / 1024 / 1024, 4),
        "rounding_multiple": round(billed / total_bytes, 2) if total_bytes else None,
        "seconds": round(elapsed, 1),
        "sent_at_utc": time.strftime("%Y-%m-%dT%H:%M:%SZ", time.gmtime()),
    }

    here = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
    out = os.path.join(here, "results", "produced-%s.json" % time.strftime("%Y%m%dT%H%M%SZ", time.gmtime()))
    os.makedirs(os.path.dirname(out), exist_ok=True)
    with open(out, "w", encoding="utf-8") as fh:
        json.dump(result, fh, indent=2)

    print(json.dumps(result, indent=2))
    print("wrote %s" % out)


if __name__ == "__main__":
    main()
