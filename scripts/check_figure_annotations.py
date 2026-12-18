#!/usr/bin/env python3
# -*- coding: utf-8 -*-
"""Refuse a numbered callout that the reader cannot resolve.

    python scripts/check_figure_annotations.py week-32-redshift-serverless
    python scripts/check_figure_annotations.py --all
    python scripts/check_figure_annotations.py --self-test

Why this exists (2026-12-17)
----------------------------
`annotate.py` draws a numbered badge for every entry in a marks file. The
marks files also carry a `legend` array -- one line saying what each number
means. `annotate.py` never reads it. Nothing else did either.

So a figure could ship with three orange badges and no statement anywhere of
what 1, 2 and 3 point at, and every check in both repos would pass. A badge a
reader cannot resolve is worse than no badge: it asserts that something is
important and then withholds what.

THE RULE
    Every mark has a legend line, every legend line has a mark, and the
    caption that carries the figure in the post names every number.

The caption half runs only when the post is found; the blog lives in a
separate repo and a lab checkout may not have it. Legend parity always runs.
"""
from __future__ import annotations

import argparse
import glob
import json
import os
import re
import sys

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
# The blog repo, when it sits beside this one.
BLOG = os.path.normpath(os.path.join(ROOT, "..", "..", "katta698-aws"))

# Published before this check existed. Week 30's captions carry each badge's
# meaning in prose rather than by number, which mostly reads fine -- but
# 20-cost.png badges lines 1-3 and its caption discusses "the fourth line
# down", which does not. Fix the captions, then delete the entry.
GRANDFATHERED = {"week-30-ebs-snapshot-protection"}


def _marks_files(week: str) -> list[str]:
    return sorted(glob.glob(os.path.join(
        ROOT, week, "docs", "blog", "screenshots", "*.marks.json")))


def _caption_for(post: str, figure: str) -> str | None:
    """The <figcaption> of the <figure> whose <img> is this file, or None."""
    for block in re.findall(r"<figure\b.*?</figure>", post, re.S):
        if figure in block:
            m = re.search(r"<figcaption\b[^>]*>(.*?)</figcaption>", block, re.S)
            return re.sub(r"<[^>]+>", " ", m.group(1)) if m else ""
    return None


def check_marks(path: str, post: str | None,
                strict_caption: bool = True) -> list[str]:
    name = os.path.basename(path)
    figure = name[: -len(".marks.json")] + ".png"
    try:
        data = json.load(open(path, encoding="utf-8"))
    except json.JSONDecodeError as e:
        return ["%s: not valid JSON (%s)" % (name, e)]

    problems = []
    marks = data.get("marks") or []
    legend = data.get("legend") or []

    numbers = [m.get("n") for m in marks]
    if not numbers:
        return ["%s: no marks" % name]
    if sorted(numbers) != list(range(1, len(numbers) + 1)):
        problems.append("%s: marks are %s, expected 1..%d in order"
                        % (name, numbers, len(numbers)))
    if len(legend) != len(marks):
        problems.append(
            "%s: %d mark(s) but %d legend line(s) -- every badge needs one "
            "line saying what it points at" % (name, len(marks), len(legend)))
    for i, line in enumerate(legend, 1):
        if not str(line).strip():
            problems.append("%s: legend line %d is empty" % (name, i))
    # Style, not correctness: a figure carrying four ideas is usually two
    # figures. Said once, never fatal.
    if len(marks) > 3:
        print("  [warn] %s: %d badges; a figure usually carries one idea"
              % (name, len(marks)))

    if post is not None:
        caption = _caption_for(post, figure)
        if caption is None:
            problems.append("%s: annotated, but no <figure> in the post uses "
                            "%s" % (name, figure))
        else:
            missing = [n for n in sorted(numbers)
                       if not re.search(r"\b%d\b" % n, caption)]
            if missing:
                problems.append(
                    "%s: caption never explains badge %s -- a number the "
                    "reader cannot resolve"
                    % (name, ", ".join(str(n) for n in missing)))
    return problems


def _post_for(week: str) -> str | None:
    slug = re.sub(r"^week-0?(\d+)-", r"week-\1-", week)
    for cand in (os.path.join(BLOG, "posts", week + ".html"),
                 os.path.join(BLOG, "posts", slug + ".html")):
        if os.path.exists(cand):
            return open(cand, encoding="utf-8").read()
    return None


def run(weeks: list[str]) -> int:
    problems, checked = [], 0
    for week in weeks:
        post = _post_for(week)
        strict = week not in GRANDFATHERED
        for path in _marks_files(week):
            checked += 1
            problems += check_marks(path, post, strict)
    print("%d annotated figure(s) checked" % checked)
    for p in problems:
        print("  [FAIL] %s" % p)
    if not problems:
        print("every badge has a legend line and a caption that names it.")
    return 1 if problems else 0


def self_test() -> int:
    import tempfile
    cases = [
        ({"marks": [{"n": 1}], "legend": ["what it points at"]},
         "<figure><img src='x/a.png'><figcaption>step 1 here</figcaption></figure>",
         0, "a legend line and a caption naming 1"),
        ({"marks": [{"n": 1}, {"n": 2}], "legend": ["only one"]},
         "<figure><img src='x/a.png'><figcaption>1 and 2</figcaption></figure>",
         1, "two marks, one legend line"),
        ({"marks": [{"n": 1}], "legend": ["fine"]},
         "<figure><img src='x/a.png'><figcaption>no numbers here</figcaption></figure>",
         1, "caption never names badge 1"),
        ({"marks": [{"n": 1}], "legend": ["fine"]},
         "<p>the post does not carry this figure</p>",
         1, "figure not used by any <figure> block"),
        ({"marks": [{"n": 1}, {"n": 3}], "legend": ["a", "b"]},
         "<figure><img src='x/a.png'><figcaption>1 and 3</figcaption></figure>",
         1, "numbers skip 2"),
        ({"marks": [{"n": i} for i in range(1, 5)], "legend": list("abcd")},
         "<figure><img src='x/a.png'><figcaption>1 2 3 4</figcaption></figure>",
         0, "four badges warns but does not fail"),
    ]
    failures = 0
    for data, post, want, why in cases:
        with tempfile.TemporaryDirectory() as d:
            p = os.path.join(d, "a.marks.json")
            json.dump(data, open(p, "w", encoding="utf-8"))
            got = 1 if check_marks(p, post) else 0
        ok = got == want
        failures += not ok
        print("  %s %s" % ("ok  " if ok else "FAIL", why))
    print("self-test: %d case(s), %d failure(s)" % (len(cases), failures))
    return 1 if failures else 0


def main() -> int:
    ap = argparse.ArgumentParser()
    ap.add_argument("week", nargs="?")
    ap.add_argument("--all", action="store_true")
    ap.add_argument("--self-test", action="store_true")
    a = ap.parse_args()
    if a.self_test:
        return self_test()
    if a.all:
        weeks = sorted(os.path.basename(p) for p in
                       glob.glob(os.path.join(ROOT, "week-*"))
                       if os.path.isdir(p))
    elif a.week:
        weeks = [a.week]
    else:
        ap.error("name a week, or pass --all")
    return run(weeks)


if __name__ == "__main__":
    sys.exit(main())
