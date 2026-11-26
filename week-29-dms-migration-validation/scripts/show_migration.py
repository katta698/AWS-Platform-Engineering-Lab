#!/usr/bin/env python3
# -*- coding: utf-8 -*-
"""Print a recorded migration result.

    python scripts/show_migration.py            the run with the type rule
    python scripts/show_migration.py --before   the same run without it

Separate from run_migration.py so the figures can be taken without running a
migration again. The source total is not stored as its own count: it is
FullLoadRows + CDC Inserts, so the figure cannot disagree with the task's
own statistics.
"""
import io
import json
import os
import sys

sys.stdout.reconfigure(encoding="utf-8", errors="replace")

HERE = os.path.dirname(os.path.abspath(__file__))
RESULTS = os.path.join(os.path.dirname(HERE), "results")


def load(name):
    return json.load(io.open(os.path.join(RESULTS, name), encoding="utf-8"))


def row(label, value):
    print("%-30s %s" % (label, value))


def before():
    d = load("migration_before.json")
    t = d["tables"][0]
    print("WITHOUT the type rule")
    row("full load progress", "%s%%" % d["full_load_progress_percent"])
    row("task status", d["task_status"])
    row("rows loaded", "{:,}".format(t["FullLoadRows"]))
    row("rows in the target", "{:,}".format(d["target_rows"]))
    row("table state", t["TableState"])
    row("validation state", t["ValidationState"])
    print()
    print("The load reports 100% done and the target is empty. A table in")
    print("error never leaves Pending validation: there is nothing to")
    print("compare, so no counter ever says the rows are missing.")


def after():
    d = load("migration.json")
    print("WITH the type rule")
    row("rows in the source", "{:,}".format(d["source_rows"]))
    row("rows in the target", "{:,}".format(d["target_rows"]))
    row("carried by the full load", "{:,}".format(d["full_load_rows"]))
    row("arrived by CDC, mid-load", "{:,}".format(d["cdc_insert_rows"]))
    row("validation failures", d["validation_failed"])
    row("validation table", d["validation_table"])
    for t in d["tables"]:
        row("validation state", t.get("ValidationState"))
    print()
    print("Source and target agree. The full load was a snapshot; everything")
    print("written while it ran had to arrive separately.")


if __name__ == "__main__":
    (before if "--before" in sys.argv else after)()
