#!/usr/bin/env python3
# -*- coding: utf-8 -*-
"""Run the same migration without the widening rule, and record what happens.

    python scripts/reproduce_mapping_failure.py

The point of the week is that a task can report 100% complete while the target
holds nothing. That claim needs the failing run on record, not just the fixed
one, so this drops the transformation rule, reloads, and writes
results/migration_before.json.

It restores the task's mappings before exiting, including on failure: leaving
the task without the rule would leave the stack disagreeing with Terraform.
"""
from __future__ import annotations

import datetime as dt
import io
import json
import os
import subprocess
import sys
import time

import boto3

sys.stdout.reconfigure(encoding="utf-8", errors="replace")

REGION = "us-east-1"
LOAD_WAIT_S = 600
RESET_GRACE_S = 90   # a reload keeps the last run's counters this long


def tf_output(name):
    out = subprocess.run(["terraform", "output", "-raw", name],
                         cwd=os.path.join("terraform", "environments", "dev"),
                         capture_output=True, text=True)
    if out.returncode:
        sys.exit("terraform output %s failed:\n%s" % (name, out.stderr.strip()))
    return out.stdout.strip()


def task(dms, arn):
    r = dms.describe_replication_tasks(
        Filters=[{"Name": "replication-task-arn", "Values": [arn]}])
    return r["ReplicationTasks"][0]


def wait_status(dms, arn, want, limit=600):
    end = time.time() + limit
    last = None
    while time.time() < end:
        s = task(dms, arn)["Status"]
        if s != last:
            print("  task: %s" % s)
            last = s
        if s in want:
            return s
        time.sleep(10)
    sys.exit("task stuck at %r" % last)


def set_mappings(dms, arn, mappings):
    if task(dms, arn)["Status"] not in ("stopped", "ready", "failed"):
        try:
            dms.stop_replication_task(ReplicationTaskArn=arn)
        except dms.exceptions.InvalidResourceStateFault:
            pass  # already stopping, or never started
    wait_status(dms, arn, ("stopped", "ready", "failed"))
    dms.modify_replication_task(ReplicationTaskArn=arn,
                                TableMappings=json.dumps(mappings))
    wait_status(dms, arn, ("stopped", "ready", "failed"))


def reload_and_watch(dms, arn):
    dms.start_replication_task(ReplicationTaskArn=arn,
                               StartReplicationTaskType="reload-target")
    started = time.time()
    end = started + LOAD_WAIT_S
    # The previous run's counters survive the reload for a few seconds, so
    # nothing is believed until they have been seen to reset.
    armed = False
    while time.time() < end:
        t = task(dms, arn)
        stats = t.get("ReplicationTaskStats", {})
        tables = dms.describe_table_statistics(
            ReplicationTaskArn=arn).get("TableStatistics", [])
        state = [x.get("TableState") for x in tables]
        print("  progress %s%%  tables %s"
              % (stats.get("FullLoadProgressPercent"), state))
        if not armed:
            armed = not tables or time.time() - started > RESET_GRACE_S
            time.sleep(10)
            continue
        if any(s == "Table error" for s in state):
            return stats, tables
        if (stats.get("FullLoadProgressPercent") == 100
                and all(s in ("Table completed", "Table is being reloaded")
                        for s in state) and state):
            return stats, tables
        time.sleep(20)
    return task(dms, arn).get("ReplicationTaskStats", {}), tables


def main() -> int:
    arn = tf_output("replication_task_arn")
    fn = tf_output("writer_function")
    dms = boto3.client("dms", region_name=REGION)
    lam = boto3.client("lambda", region_name=REGION)

    good = json.loads(task(dms, arn)["TableMappings"])
    without = {"rules": [r for r in good["rules"]
                         if r["rule-type"] != "transformation"]}
    if len(without["rules"]) == len(good["rules"]):
        sys.exit("no transformation rule to remove; nothing to reproduce.")

    try:
        print("removing the widening rule (%d rules -> %d)"
              % (len(good["rules"]), len(without["rules"])))
        set_mappings(dms, arn, without)

        print("\nreloading the target with the unwidened mapping")
        stats, tables = reload_and_watch(dms, arn)

        target = json.loads(lam.invoke(
            FunctionName=fn,
            Payload=json.dumps({"action": "failures"}).encode()
        )["Payload"].read())

        rows = {
            "full_load_progress_percent": stats.get("FullLoadProgressPercent"),
            "task_status": task(dms, arn)["Status"],
            "target_rows": target.get("rows_in_target"),
            "tables": [{k: t.get(k) for k in
                        ("TableName", "TableState", "FullLoadRows",
                         "ValidationState", "ValidationFailedRecords")}
                       for t in tables],
            "measured_at": dt.datetime.now(dt.timezone.utc).isoformat(),
        }
        os.makedirs("results", exist_ok=True)
        io.open("results/migration_before.json", "w",
                encoding="utf-8").write(json.dumps(rows, indent=2))
        print("\nwrote results/migration_before.json")
        print(json.dumps(rows, indent=2))
    finally:
        print("\nrestoring the widening rule")
        set_mappings(dms, arn, good)
        print("restored. Run run_migration.py or reload-target to return the "
              "target to the validated state.")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
