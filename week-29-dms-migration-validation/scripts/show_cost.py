#!/usr/bin/env python3
# -*- coding: utf-8 -*-
"""Print the recorded cost readings, so a figure shows the number settling.

    python scripts/show_cost.py

A cost read once is an estimate. This prints every reading taken and whether
the lab's own lines moved between them. Services are summed ACROSS days: RDS
appears on both usage days, and a flat merge silently drops one of them.
"""
import io
import json
import os
import sys
from collections import defaultdict

sys.stdout.reconfigure(encoding="utf-8", errors="replace")

HERE = os.path.dirname(os.path.abspath(__file__))
LAB = ("AWS Database Migration Service", "Amazon Relational Database Service")
SHORT = {"AWS Database Migration Service": "DMS",
         "Amazon Relational Database Service": "RDS"}


def lab_lines(reading):
    out = defaultdict(float)
    for day in reading["by_day"].values():
        for svc, amt in day.items():
            if svc in LAB:
                out[svc] += amt
    return dict(out)


d = json.load(io.open(os.path.join(os.path.dirname(HERE), "results",
                                   "cost_readings.json"), encoding="utf-8"))

print("%-22s %10s %10s %10s" % ("read at (UTC)", "DMS", "RDS", "total"))
print("-" * 56)
rows = []
for r in d:
    lab = lab_lines(r)
    rows.append(lab)
    print("%-22s %10s %10s %10s" % (
        r["read_at_utc"],
        "$%.4f" % lab.get("AWS Database Migration Service", 0),
        "$%.4f" % lab.get("Amazon Relational Database Service", 0),
        "$%.4f" % sum(lab.values())))

print()
same = all(r == rows[0] for r in rows)
print("lab lines unchanged across all readings: %s" % ("yes" if same else "NO"))
print("published figure: $%.4f" % sum(rows[-1].values()))
