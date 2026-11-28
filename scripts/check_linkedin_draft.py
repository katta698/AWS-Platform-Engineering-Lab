#!/usr/bin/env python3
# -*- coding: utf-8 -*-
"""Check a week's LinkedIn draft against the shape the series uses.

    python scripts/check_linkedin_draft.py week-29-dms-migration-validation
    python scripts/check_linkedin_draft.py --all
    python scripts/check_linkedin_draft.py --self-test

The drafts are gitignored, so nothing else looks at them. Every rule here
exists because a draft reached Jay without it.
"""
from __future__ import annotations

import argparse
import io
import os
import re
import sys

sys.stdout.reconfigure(encoding="utf-8", errors="replace")

HERE = os.path.dirname(os.path.abspath(__file__))
ROOT = os.path.dirname(HERE)

HEADING = re.compile(r"^Week (\d+) of my 52-week AWS Platform Engineering Lab$")
# Sentence case, in this order. Weeks 26 to 28 all use exactly these.
SECTIONS = ["The challenge", "How I dealt with it", "Tools to be aware of",
            "How to implement it", "What it found", "Security", "Cost"]
MAX_CHARS = 3000
LINK_BLOG = "jayanthkatta.com/blog/"
LINK_REPO = "github.com/katta698/AWS-Platform-Engineering-Lab"

# Drafts written before the title line was asked for (2026-11-28).
TITLE_PENDING = {"week-26-dynamodb-tenant-isolation",
                 "week-27-elasticache-valkey",
                 "week-28-rds-multi-region-failover"}

# The labelled-section shape settled at week 26. Earlier drafts are reported
# but not failed: a gate that is red on arrival is one people learn to skip.
SHAPE_FROM_WEEK = 26


def problems_in(text, week=""):
    out = []
    lines = text.split("\n")

    if not lines or not HEADING.match(lines[0].strip()):
        out.append("first line is not \"Week N of my 52-week AWS Platform "
                   "Engineering Lab\"")
    # The lab's own title, on the line under the heading. Asked for by Jay
    # 2026-11-28: the week number alone does not say what the lab was.
    elif week not in TITLE_PENDING:
        title = lines[1].strip() if len(lines) > 1 else ""
        if not title or HEADING.match(title) or title in SECTIONS:
            out.append("no lab title on the line under the heading")

    seen = [s for s in SECTIONS if re.search(r"^%s$" % re.escape(s),
                                             text, re.M)]
    for s in SECTIONS:
        if s not in seen:
            out.append("missing section %r" % s)
    if seen != [s for s in SECTIONS if s in seen]:
        out.append("sections are out of order")
    order = [text.index("\n%s\n" % s) for s in seen if "\n%s\n" % s in text]
    if order != sorted(order):
        out.append("sections are out of order")

    if len(text) > MAX_CHARS:
        out.append("%d characters, over the %d LinkedIn allows"
                   % (len(text), MAX_CHARS))

    if LINK_BLOG not in text:
        out.append("no link to the blog post")
    if LINK_REPO not in text:
        out.append("no link to the lab guide")

    bad = [c for c in set(text) if ord(c) > 127]
    if bad:
        out.append("non-ASCII character(s) %r; LinkedIn mangles them"
                   % sorted(bad))

    # One unbroken line per paragraph. A hard-wrapped draft makes Jay delete
    # every line break by hand before posting.
    for i, ln in enumerate(lines):
        nxt = lines[i + 1] if i + 1 < len(lines) else ""
        if 0 < len(ln) < 80 and nxt.strip() and ln.rstrip()[-1:] not in ".:!?":
            if ln.strip() not in SECTIONS and not HEADING.match(ln.strip()):
                out.append("line %d looks hard wrapped: %r" % (i + 1, ln[:46]))
                break

    if "[FILL" in text or "TODO" in text:
        out.append("still carries a FILL marker; it is not ready to send")
    return out


def week_number(week):
    m = re.match(r"week-(\d+)", week)
    return int(m.group(1)) if m else 0


def check(week):
    p = os.path.join(ROOT, week, "docs", "linkedin", "post.txt")
    if not os.path.exists(p):
        print("  [ -- ] %s: no draft" % week)
        return 0
    if week_number(week) < SHAPE_FROM_WEEK:
        print("  [ -- ] %s: predates the labelled-section shape" % week)
        return 0
    probs = problems_in(io.open(p, encoding="utf-8").read(), week)
    if probs:
        for x in probs:
            print("  [FAIL] %s: %s" % (week, x))
    else:
        print("  [ ok ] %s" % week)
    return len(probs)


def self_test():
    body = ("\n".join("%s\n\nbody text here.\n" % s for s in SECTIONS)
            + "\nFull write-up: https://jayanthkatta.com/blog/x "
            + "Lab guide: https://github.com/katta698/AWS-Platform-Engineering-Lab/tree/main/x\n")
    good = "Week 29 of my 52-week AWS Platform Engineering Lab\nA Title\n\n" + body
    cases = [
        ("a conforming draft", good, 0),
        # One clear problem, not two: with no heading there is no "line under
        # the heading" to judge, and a cascade buries the real fault.
        ("no heading", body, 1),
        ("no title under the heading",
         "Week 29 of my 52-week AWS Platform Engineering Lab\n\n" + body, 1),
        ("a missing section", good.replace("\nCost\n", "\n"), 1),
        ("over the character limit", good + "x" * 3000, 1),
        ("a FILL marker left in", good.replace("body text here.",
                                               "[FILL ON 29 NOV]", 1), 1),
        ("no blog link", good.replace("https://jayanthkatta.com/blog/x", ""), 1),
        ("an em dash", good.replace("A Title", "A — Title"), 1),
    ]
    bad = 0
    for label, text, want in cases:
        got = len(problems_in(text))
        ok = got == want
        bad += not ok
        print("  [%s] %-34s -> %d, want %d"
              % ("ok" if ok else "FAIL", label, got, want))
    print("\nself-test %s." % ("passed" if not bad else "FAILED"))
    return 1 if bad else 0


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("week", nargs="?")
    ap.add_argument("--all", action="store_true")
    ap.add_argument("--self-test", action="store_true")
    a = ap.parse_args()
    if a.self_test:
        return self_test()
    weeks = ([d for d in sorted(os.listdir(ROOT)) if d.startswith("week-")]
             if a.all else [a.week])
    if not weeks or weeks == [None]:
        return ap.error("name a week, or pass --all")
    n = sum(check(w) for w in weeks)
    print()
    print("%d problem(s)." % n if n else "Every draft follows the shape.")
    return 1 if n else 0


if __name__ == "__main__":
    raise SystemExit(main())
