#!/usr/bin/env python3
# -*- coding: utf-8 -*-
"""On-demand prices from the AWS Price List API, with reservations refused.

    python scripts/price.py AmazonRDS instanceType=db.t4g.micro \\
        databaseEngine=PostgreSQL deploymentOption=Single-AZ regionCode=us-east-1
    python scripts/price.py --self-test

The Price List API returns OnDemand *and* Reserved terms for the same product.
Reserved rows carry 1-year and 3-year upfront fees priced per "Quantity", so
code that walks every term and takes the first number reports the commitment
total as if it were the hourly rate. For db.r6g.large that is $2,142.00 against
a true $0.2250/hour: 9,520x.

So this reads OnDemand only, and refuses any row whose unit is not a
consumption unit even inside OnDemand.
"""
from __future__ import annotations

import argparse
import json
import subprocess
import sys

sys.stdout.reconfigure(encoding="utf-8", errors="replace")

# Units that mean "per unit of use". A price per Quantity is a fee for buying
# a thing, not a rate for running one.
CONSUMPTION_UNITS = {
    "hrs", "hours", "hour", "gb-mo", "gb-month", "gb", "requests",
    "iops-mo", "acu-hr", "ecpu", "op", "ops", "lambda-gb-second", "second",
    "vcpu-hours", "units",
}


def rows_from(price_list, want_term="OnDemand"):
    """(unit, price, description) for every on-demand dimension."""
    out = []
    for raw in price_list:
        o = json.loads(raw) if isinstance(raw, str) else raw
        terms = o.get("terms", {})
        if want_term not in terms:
            continue
        for term in terms[want_term].values():
            for dim in term.get("priceDimensions", {}).values():
                usd = float(dim["pricePerUnit"].get("USD", 0))
                out.append((dim["unit"], usd, dim.get("description", "")))
    return out


def reject_non_consumption(rows):
    """Refuse anything priced per Quantity, even under OnDemand."""
    bad = [r for r in rows if r[0].strip().lower() not in CONSUMPTION_UNITS]
    return bad


def self_test() -> int:
    # The real shape of the trap, taken from the live API for db.r6g.large.
    product = {"terms": {
        "OnDemand": {"x": {"priceDimensions": {"a": {
            "unit": "Hrs", "pricePerUnit": {"USD": "0.2250000000"},
            "description": "$0.225 per RDS db.r6g.large Single-AZ instance hour"}}}},
        "Reserved": {"y": {"priceDimensions": {"b": {
            "unit": "Quantity", "pricePerUnit": {"USD": "2142.0000000000"},
            "description": "Upfront Fee"}}}},
    }}
    cases = []

    od = rows_from([product])
    cases.append(("reads only the OnDemand row", len(od) == 1 and od[0][1] == 0.225))
    cases.append(("never returns the 3yr upfront fee",
                  all(r[1] != 2142.0 for r in od)))
    cases.append(("a naive all-terms read WOULD have hit it",
                  any(r[1] == 2142.0
                      for r in rows_from([product], want_term="Reserved"))))
    cases.append(("no non-consumption unit survives", not reject_non_consumption(od)))

    quantity_row = [("Quantity", 2142.0, "Upfront Fee")]
    cases.append(("a Quantity row is refused if one appears",
                  len(reject_non_consumption(quantity_row)) == 1))

    bad = 0
    for label, ok in cases:
        bad += not ok
        print("  [%s] %s" % (" ok " if ok else "FAIL", label))
    if bad:
        print("\nSELF-TEST FAILED")
        return 1
    print("\nself-test passed.")
    return 0


def main() -> int:
    ap = argparse.ArgumentParser()
    ap.add_argument("service", nargs="?", help="e.g. AmazonRDS, AmazonEC2")
    ap.add_argument("filters", nargs="*", help="Field=Value pairs")
    ap.add_argument("--self-test", action="store_true")
    a = ap.parse_args()
    if a.self_test or not a.service:
        return self_test()

    cmd = ["aws", "pricing", "get-products", "--service-code", a.service,
           "--region", "us-east-1", "--max-results", "20", "--output", "json"]
    if a.filters:
        cmd.append("--filters")
        for f in a.filters:
            field, _, value = f.partition("=")
            cmd.append("Type=TERM_MATCH,Field=%s,Value=%s" % (field, value))

    out = subprocess.run(cmd, capture_output=True, text=True)
    if out.returncode:
        return fail(out.stderr.strip()[:300])

    rows = rows_from(json.loads(out.stdout).get("PriceList", []))
    rows = [r for r in rows if r[1] > 0]
    if not rows:
        return fail("no priced on-demand rows matched those filters.")

    bad = reject_non_consumption(rows)
    if bad:
        return fail("an on-demand row is priced per %r, which is a purchase "
                    "fee rather than a rate: %s" % (bad[0][0], bad[0][2][:70]))

    for unit, usd, desc in sorted(set(rows)):
        print("  %12.6f per %-10s %s" % (usd, unit, desc[:60]))
    return 0


def fail(msg):
    print("  REFUSED: %s" % msg)
    return 1


if __name__ == "__main__":
    raise SystemExit(main())
