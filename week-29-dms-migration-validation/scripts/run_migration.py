#!/usr/bin/env python3
# -*- coding: utf-8 -*-
"""Migrate, write during the load, then ask whether the rows still match.

    python scripts/run_migration.py [--churn 2000] [--json results/migration.json]

The task reports rows moved. Validation reports whether they mean the same
thing. This records both, and refuses to print a verdict while validation is
still pending -- a count read mid-validation is not a result.
"""
from __future__ import annotations

import argparse
import datetime as dt
import io
import json
import os
import subprocess
import sys
import time

import boto3
from botocore.config import Config

sys.stdout.reconfigure(encoding="utf-8", errors="replace")

REGION = "us-east-1"
LOAD_SETTLE_S = 60      # after full load, before reading validation
VALIDATION_WAIT_S = 900  # validation runs after the load, and is not instant
RESET_GRACE_S = 90       # a reload keeps the last run's counters this long


def tf_output(name):
    out = subprocess.run(["terraform", "output", "-raw", name],
                         cwd="terraform/environments/dev",
                         capture_output=True, text=True)
    if out.returncode:
        sys.exit("terraform output %s failed:\n%s" % (name, out.stderr.strip()))
    return out.stdout.strip()


def table_stats(dms, task_arn):
    r = dms.describe_table_statistics(ReplicationTaskArn=task_arn)
    return r.get("TableStatistics", [])


def task_state(dms, task_arn):
    r = dms.describe_replication_tasks(
        Filters=[{"Name": "replication-task-arn", "Values": [task_arn]}])
    t = r["ReplicationTasks"][0]
    return t["Status"], t.get("ReplicationTaskStats", {})


def main() -> int:
    ap = argparse.ArgumentParser()
    ap.add_argument("--churn", type=int, default=2000)
    ap.add_argument("--json", dest="json_path", default="results/migration.json")
    a = ap.parse_args()

    task_arn = tf_output("replication_task_arn")
    fn = tf_output("writer_function")

    dms = boto3.client("dms", region_name=REGION)
    lam = boto3.client("lambda", region_name=REGION, config=Config(
        read_timeout=360, connect_timeout=20, retries={"max_attempts": 0}))

    def invoke(payload):
        r = lam.invoke(FunctionName=fn, Payload=json.dumps(payload).encode())
        body = json.loads(r["Payload"].read() or b"{}")
        if "FunctionError" in r:
            sys.exit("the writer failed:\n%s" % json.dumps(body, indent=2))
        return body

    print("seeding the source with values that sit on the edges of the mapping")
    seeded = invoke({"action": "seed"})
    print("  %s rows in the source" % seeded["rows_in_source"])

    status, _ = task_state(dms, task_arn)
    if status not in ("ready", "stopped", "failed"):
        return fail("task is %r, not ready to start. One run per deploy; "
                    "re-deploy before measuring again." % status)

    # start-replication is "valid only for tasks running for the first time".
    # A task that has already run needs reload-target to redo the full load,
    # or resume-processing to carry on from where it stopped. Re-running a
    # migration after fixing a mapping is the reload case.
    first_run = status == "ready"
    start_type = "start-replication" if first_run else "reload-target"
    print("\nstarting the migration (%s)" % start_type)
    dms.start_replication_task(
        ReplicationTaskArn=task_arn,
        StartReplicationTaskType=start_type)
    started = time.time()

    # Write DURING the load. These rows are the cutover question: a full load
    # is a snapshot, and anything written after it begins has to arrive by CDC.
    print("writing %s rows while the load runs" % "{:,}".format(a.churn))
    time.sleep(20)
    churned = invoke({"action": "churn", "rows": a.churn})
    print("  %s rows in the source now" % churned["rows_in_source"])

    print("\nwaiting for the full load to finish...")
    deadline = started + VALIDATION_WAIT_S
    last = None
    # A reload leaves the PREVIOUS run's counters in place for a few seconds,
    # FullLoadProgressPercent at 100 among them. Reading them that early
    # reports the last run's result as this one's, so the completion check is
    # not armed until the counters reset or RESET_GRACE_S has passed.
    armed = False
    while time.time() < deadline:
        status, stats = task_state(dms, task_arn)
        if status != last:
            print("  task: %s" % status)
            last = status
        if not armed:
            armed = (not table_stats(dms, task_arn)
                     or time.time() - started > RESET_GRACE_S)
            if armed:
                print("  reading this run's progress")
        elif stats.get("FullLoadProgressPercent") == 100:
            break
        if status in ("failed", "stopped"):
            return fail("task ended as %r before completing the load." % status)
        time.sleep(15)

    print("  full load reports complete. Settling %ds before reading "
          "validation." % LOAD_SETTLE_S)
    time.sleep(LOAD_SETTLE_S)

    # Validation runs after the load and is not instant. Reading the counters
    # while any table is still "Pending records" measures nothing.
    print("\nwaiting for validation to settle...")
    tables = []
    while time.time() < deadline:
        tables = table_stats(dms, task_arn)
        pending = [t for t in tables
                   if t.get("ValidationState") in ("Pending records",
                                                   "Pending validation",
                                                   "Preparing table")]
        if tables and not pending:
            break
        print("  %d table(s), %d still pending" % (len(tables), len(pending)))
        time.sleep(30)

    if not tables:
        return fail("no table statistics at all. Nothing was migrated.")

    # A table in error never leaves "Pending validation", because validation
    # has nothing to compare. Say that, rather than blaming a slow validator:
    # the two look identical in the counters and have opposite causes.
    errored = [t for t in tables if t.get("TableState") == "Table error"]
    if errored:
        print("\nTABLE ERROR -- the load failed, so validation never ran:")
        for t in errored:
            print("  %s: %s rows loaded, state %r"
                  % (t.get("TableName"), t.get("FullLoadRows"),
                     t.get("TableState")))
        print("\nThe task still reported full load progress 100%. Read the "
              "TARGET database's own log for the reason -- DMS reports that "
              "the load failed, the target reports why.")
        failures = invoke({"action": "failures"})
        print("  target holds %s rows" % failures.get("rows_in_target"))
        return fail("%d table(s) in error. Nothing to validate."
                    % len(errored))
    still_pending = [t for t in tables
                     if t.get("ValidationState", "").startswith("Pending")]
    if still_pending:
        return fail("validation still pending on %d table(s) after %ds. A "
                    "count read now is not a result."
                    % (len(still_pending), VALIDATION_WAIT_S))

    print("\n%-14s %10s %10s %10s  %s"
          % ("table", "loaded", "failed", "suspended", "validation state"))
    print("-" * 72)
    for t in tables:
        print("%-14s %10s %10s %10s  %s" % (
            t.get("TableName"), t.get("FullLoadRows"),
            t.get("ValidationFailedRecords"),
            t.get("ValidationSuspendedRecords"),
            t.get("ValidationState")))

    print("\nreading the target's own record of what did not match")
    failures = invoke({"action": "failures"})
    print("  target holds %s rows; %s validation failure(s) recorded"
          % (failures.get("rows_in_target"), failures.get("count")))
    for f in failures.get("failures", [])[:5]:
        print("    %s %s  %s" % (f["type"], f["key"], f["details"][:90]))

    loaded = sum(t.get("FullLoadRows", 0) for t in tables)
    failed = sum(t.get("ValidationFailedRecords", 0) for t in tables)
    print()
    if failed:
        print("The task reported %s rows migrated. Validation says %s of them "
              "do not match." % ("{:,}".format(loaded), "{:,}".format(failed)))
    else:
        print("The task reported %s rows migrated and validation found no "
              "mismatches. Complete and correct agreed this time -- which is "
              "only knowable because validation was switched on."
              % "{:,}".format(loaded))

    rows = {
        "source_rows": churned["rows_in_source"],
        "target_rows": failures.get("rows_in_target"),
        "full_load_rows": loaded,
        "cdc_insert_rows": sum(t.get("Inserts", 0) for t in tables),
        "validation_table": failures.get("validation_table"),
        "validation_failed": failed,
        "validation_failures": failures.get("failures", []),
        "tables": [{k: t.get(k) for k in
                    ("TableName", "FullLoadRows", "ValidationState",
                     "ValidationFailedRecords", "ValidationSuspendedRecords",
                     "Inserts", "Updates", "Deletes")} for t in tables],
        "measured_at": dt.datetime.now(dt.timezone.utc).isoformat(),
    }
    os.makedirs(os.path.dirname(a.json_path) or ".", exist_ok=True)
    io.open(a.json_path, "w", encoding="utf-8").write(json.dumps(rows, indent=2))
    print("wrote %s" % a.json_path)
    return 0


def fail(msg):
    print("\nMEASUREMENT REJECTED: %s" % msg)
    return 1


if __name__ == "__main__":
    raise SystemExit(main())
