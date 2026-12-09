#!/usr/bin/env python3
# -*- coding: utf-8 -*-
"""Which Windows instances can move from a Dedicated Host to shared tenancy.

    python windows_tenancy_inventory.py                 # current region
    python windows_tenancy_inventory.py --all-regions
    python windows_tenancy_inventory.py --csv out.csv

READ ONLY. It calls Describe* and nothing else, so it is safe to run against
production with read permissions.

The decision is NOT the Windows version. It is the instance's usage operation,
which is set when the instance is created and does NOT change when the OS is
upgraded in place:

    RunInstances:0800   BYOL            -> convert the licence, then move
    RunInstances:0002   licence included -> move only

A host only stops costing money when it is empty AND released, so the per-host
verdict matters more than the per-instance one: a host with even one BYOL
instance left on it keeps billing at the full hourly rate.
"""
from __future__ import annotations

import argparse
import csv
import sys
from collections import defaultdict

import boto3

BYOL = "RunInstances:0800"
LICENSE_INCLUDED = "RunInstances:0002"

# Windows + SQL Server combinations. SQL makes the conversion path complicated
# or unsupported, so these are reported separately rather than counted as ready.
SQL_OPERATIONS = {
    "RunInstances:0006": "SQL Server Standard, licence included",
    "RunInstances:0102": "SQL Server Enterprise, licence included",
    "RunInstances:0202": "SQL Server Web, licence included",
}


def verdict(op):
    if op in SQL_OPERATIONS:
        return "REVIEW", "has %s; conversion paths differ" % SQL_OPERATIONS[op]
    if op == BYOL:
        return "CONVERT+MOVE", "BYOL; licence must be converted before it can go shared"
    if op == LICENSE_INCLUDED:
        return "MOVE ONLY", "already licence included"
    return "UNKNOWN", "usage operation %s not recognised" % op


def collect(region):
    ec2 = boto3.client("ec2", region_name=region)
    rows = []
    for page in ec2.get_paginator("describe_instances").paginate(
            Filters=[{"Name": "instance-state-name",
                      "Values": ["running", "stopped", "stopping", "pending"]}]):
        for res in page["Reservations"]:
            for i in res["Instances"]:
                plat = i.get("PlatformDetails", "")
                if "Windows" not in plat:
                    continue
                op = i.get("UsageOperation", "")
                v, why = verdict(op)
                rows.append({
                    "region": region,
                    "instance_id": i["InstanceId"],
                    "name": next((t["Value"] for t in i.get("Tags", [])
                                  if t["Key"] == "Name"), ""),
                    "state": i["State"]["Name"],
                    "platform_details": plat,
                    "usage_operation": op,
                    "tenancy": i["Placement"].get("Tenancy", ""),
                    "host_id": i["Placement"].get("HostId", ""),
                    "verdict": v,
                    "why": why,
                })
    return rows


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--all-regions", action="store_true")
    ap.add_argument("--csv", metavar="FILE")
    a = ap.parse_args()

    regions = [boto3.session.Session().region_name or "us-east-1"]
    if a.all_regions:
        regions = [r["RegionName"] for r in
                   boto3.client("ec2", region_name=regions[0])
                   .describe_regions()["Regions"]]

    rows = []
    for r in regions:
        try:
            rows += collect(r)
        except Exception as e:
            print("  %-16s could not read: %s" % (r, type(e).__name__), file=sys.stderr)

    if not rows:
        print("No Windows instances found.")
        return 0

    counts = defaultdict(int)
    for r in rows:
        counts[r["verdict"]] += 1

    print("\nWindows instances: %d\n" % len(rows))
    for k in ("MOVE ONLY", "CONVERT+MOVE", "REVIEW", "UNKNOWN"):
        if counts[k]:
            print("   %-13s %4d" % (k, counts[k]))

    on_host = [r for r in rows if r["tenancy"] == "host"]
    print("\n   %-13s %4d  (the migration list)"
          % ("on a host", len(on_host)))

    # Per-host verdict. This is the number that turns into money: a host is
    # only worth emptying if EVERY instance on it can leave.
    by_host = defaultdict(list)
    for r in on_host:
        by_host[r["host_id"] or "(no host id)"].append(r)

    if by_host:
        print("\nPer host, %d host(s) carrying Windows instances:\n" % len(by_host))
        print("   %-22s %5s  %s" % ("HOST", "INSTS", "VERDICT"))
        clear = blocked = 0
        for host, insts in sorted(by_host.items()):
            vs = {i["verdict"] for i in insts}
            if vs <= {"MOVE ONLY", "CONVERT+MOVE"}:
                hv = "can be emptied and released"
                clear += 1
            else:
                hv = "blocked: %s" % ", ".join(sorted(vs - {"MOVE ONLY", "CONVERT+MOVE"}))
                blocked += 1
            print("   %-22s %5d  %s" % (host, len(insts), hv))
        print("\n   %d host(s) can be fully emptied, %d need review first."
              % (clear, blocked))
        print("   A host keeps billing until it is empty AND released.")

    print("\nPer instance:\n")
    print("   %-20s %-12s %-10s %-21s %s"
          % ("INSTANCE", "TENANCY", "STATE", "USAGE OPERATION", "VERDICT"))
    for r in sorted(rows, key=lambda x: (x["verdict"], x["instance_id"])):
        print("   %-20s %-12s %-10s %-21s %s"
              % (r["instance_id"], r["tenancy"], r["state"],
                 r["usage_operation"], r["verdict"]))

    if a.csv:
        with open(a.csv, "w", newline="", encoding="utf-8") as fh:
            w = csv.DictWriter(fh, fieldnames=list(rows[0].keys()))
            w.writeheader()
            w.writerows(rows)
        print("\nWrote %s" % a.csv)

    print("\nNote: the usage operation is set when the instance is created and does")
    print("not change when the OS is upgraded in place. A 2016 box upgraded to 2025")
    print("is still BYOL as far as AWS billing is concerned.")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
