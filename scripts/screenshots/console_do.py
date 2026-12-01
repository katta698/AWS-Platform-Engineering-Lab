#!/usr/bin/env python3
# -*- coding: utf-8 -*-
"""Perform an action in the AWS console. Takes no screenshots.

    python scripts/screenshots/console_do.py <console-url> \
        --click "Select a volume" --wait 6000 \
        --click "vol-0123" \
        --button "Create snapshot" --wait 15000

capture.py photographs the console; this one operates it. They are kept apart
on purpose: capture.py owns redaction and the leak assertions, and nothing
here should be able to weaken those by growing new ways to drive a page.

Why a second script exists at all: capture.py's click loop could not reach the
submit button on the EC2 create-snapshot form, while the same locator works
from a plain page object. Rather than keep widening a tool whose real job is
refusing to save a bad screenshot, the actions live here and capture.py
photographs whatever state they leave behind.

Every action is attempted against the page and each of its frames, because
the EC2 console renders its forms in an unnamed child frame.
"""
from __future__ import annotations

import argparse
import asyncio
import os
import sys

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
from aws_console_url import get_signin_url          # noqa: E402

from playwright.async_api import async_playwright    # noqa: E402

sys.stdout.reconfigure(encoding="utf-8", errors="replace")


async def _roots(page):
    return [page] + list(page.frames)


async def _consent(page):
    """The cookie banner is modal: every click behind it is intercepted."""
    for root in await _roots(page):
        for label in ("Accept all", "Accept", "Decline"):
            try:
                b = root.get_by_role("button", name=label, exact=True).first
                await b.click(timeout=2000)
                await page.wait_for_timeout(700)
                return label
            except Exception:
                continue
    return None


async def _do(page, kind, label, timeout=4000):
    for root in await _roots(page):
        try:
            if kind == "button":
                loc = root.get_by_role("button", name=label, exact=True).first
                await loc.click(timeout=timeout)
            elif kind == "menu":
                # A menu item, never a page tab of the same name. The EC2
                # snapshot page carries a "Snapshot settings" TAB and a
                # "Snapshot settings" submenu; plain text matching takes the
                # tab, so the submenu never opens and the item under it is
                # reported missing.
                loc = root.get_by_role("menuitem", name=label, exact=False).first
                await loc.click(timeout=timeout)
            elif kind == "fill":
                # "placeholder=value": consoles label their inputs with
                # placeholder text far more consistently than with a <label>.
                ph, _, val = label.partition("=")
                loc = root.get_by_placeholder(ph, exact=False).first
                await loc.click(timeout=timeout)
                await loc.fill(val, timeout=timeout)
            else:
                loc = root.get_by_text(label, exact=False).first
                await loc.click(timeout=timeout)
            return True
        except Exception:
            continue
    return False


async def run(url, steps, settle, headed):
    async with async_playwright() as p:
        b = await p.chromium.launch(headless=not headed)
        page = await b.new_page(viewport={"width": 1400, "height": 1000})
        await page.goto(get_signin_url(url), wait_until="load")
        await page.wait_for_timeout(settle)
        await _consent(page)
        await page.wait_for_timeout(4000)

        for kind, value in steps:
            if kind == "wait":
                await page.wait_for_timeout(int(value))
                continue
            ok = await _do(page, kind, value)
            print("  %-7s %-40s %s" % (kind, value[:40], "ok" if ok else "NOT FOUND"))
            if not ok:
                await b.close()
                # Loud, because the alternative is a console left half-way
                # through a form with nothing saying so.
                raise SystemExit("ERROR: could not %s %r" % (kind, value))
            await page.wait_for_timeout(1200)
        await b.close()
    return 0


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("url")
    ap.add_argument("--click", action="append", default=[], metavar="TEXT",
                    help="click by visible text; repeatable, in order")
    ap.add_argument("--button", action="append", default=[], metavar="NAME",
                    help="click a BUTTON by exact name")
    ap.add_argument("--menu", action="append", default=[], metavar="NAME",
                    help="click a MENU ITEM by name, not a tab of the same name")
    ap.add_argument("--fill", action="append", default=[], metavar="PLACEHOLDER=VALUE",
                    help="type into the input whose placeholder matches")
    ap.add_argument("--wait", action="append", default=[], metavar="MS")
    ap.add_argument("--settle", type=int, default=14000,
                    help="ms to wait after the page loads")
    ap.add_argument("--headed", action="store_true")
    a, _ = ap.parse_known_args()

    # Rebuild the original order from argv so --click/--button/--wait
    # interleave the way they were typed.
    steps, argv = [], sys.argv[1:]
    for i, tok in enumerate(argv):
        if tok in ("--click", "--button", "--wait", "--fill",
                   "--menu") and i + 1 < len(argv):
            steps.append((tok[2:], argv[i + 1]))
    return asyncio.run(run(a.url, steps, a.settle, a.headed))


if __name__ == "__main__":
    raise SystemExit(main())
