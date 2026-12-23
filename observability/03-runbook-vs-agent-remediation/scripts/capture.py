#!/usr/bin/env python3
"""Capture lab 03 evidence from the already-open browser, with redaction.

    python scripts/capture.py <NNN> <platform> <component> <testid> <description> <url>

Reuses lab 01's snap.py masking rules -- account IDs, ARNs, GUIDs, 32-hex
strings, base64 runs, public IPs, the Atlassian site name and Jira API tokens --
plus the overlay covering the AWS console account menu, which lives in a closed
shadow root no script can reach.

Attaches to the running browser over CDP so the existing AWS, Jira and Teams
sessions are reused. Set CAPTURE_PAGE_MATCH to pick a tab by URL substring;
otherwise a new tab is opened for the URL, which is what Jira needs since the
console tab sorts first.
"""
from __future__ import annotations

import os
import pathlib
import re
import sys

LAB01 = pathlib.Path(__file__).resolve().parents[2] / "01-ops-agent-autonomous-investigations" / "scripts"
sys.path.insert(0, str(LAB01))

from playwright.sync_api import sync_playwright  # noqa: E402
import snap as snaplib  # noqa: E402

ENDPOINT = "http://127.0.0.1:9222"

# Literal strings to mask on top of snap.py's patterns, comma separated, e.g.
#   CAPTURE_EXTRA_REDACT=kattajayant,someotherorg
# The Atlassian org name appears bare in the admin console, not only inside a
# .atlassian.net hostname, and it is an arbitrary word no regex can recognise.
# It is passed in at run time rather than committed, because a redaction list
# that names the thing it hides leaks it to every reader of the repo.
EXTRA = [w.strip() for w in os.environ.get("CAPTURE_EXTRA_REDACT", "").split(",")
         if w.strip()]
OUT = pathlib.Path(__file__).resolve().parent.parent / "evidence" / "screenshots" / "original"

# The AWS console renders content in an iframe that full_page does not expand,
# so a short viewport silently crops it -- lab 02 lost the bottom of a tag table
# at 1050. Jira has no iframe and pads the rest of the viewport with white, so
# it reads better short. CAPTURE_HEIGHT overrides per capture.
VIEWPORT_H = int(os.environ.get("CAPTURE_HEIGHT", "1600"))


def capture(idx, platform, component, testid, description, url, settle=7000):
    OUT.mkdir(parents=True, exist_ok=True)
    name = f"{int(idx):03d}-{platform}-{component}-{testid}-{description}.png"
    path = OUT / name
    with sync_playwright() as p:
        b = p.chromium.connect_over_cdp(ENDPOINT, timeout=20000)
        ctx = b.contexts[0]
        want = os.environ.get("CAPTURE_PAGE_MATCH", "")
        pg = next((q for q in ctx.pages if want and want in q.url), None)
        opened = pg is None
        if opened:
            pg = ctx.new_page()
        pg.bring_to_front()

        cdp = None
        try:
            cdp = ctx.new_cdp_session(pg)
            cdp.send("Emulation.setDeviceMetricsOverride",
                     {"width": 1680, "height": VIEWPORT_H,
                      "deviceScaleFactor": 1, "mobile": False})
            pg.wait_for_timeout(600)
        except Exception:
            pass

        if url:
            pg.goto(url, wait_until="domcontentloaded")
        pg.wait_for_timeout(settle)

        for label in ("Only necessary", "Reject all"):
            try:
                btn = pg.get_by_role("button", name=label)
                if btn.count() and btn.first.is_visible():
                    btn.first.click()
                    pg.wait_for_timeout(1200)
                    break
            except Exception:
                pass

        for sel in ('button[aria-label="Close AWS assistant"]',
                    'button[data-testid="close"][aria-label*="assistant" i]',
                    'button[aria-label*="Close" i][aria-label*="assistant" i]'):
            try:
                el = pg.query_selector(sel)
                if el and el.is_visible():
                    el.click()
                    pg.wait_for_timeout(1500)
                    break
            except Exception:
                pass

        # Lab 01 shipped three screenshots that were really logged-out login
        # pages and nobody noticed until review. Refuse rather than save one.
        low, title = pg.url.lower(), pg.title().strip()
        if ("signin.aws" in low or "/signin?" in low or "id.atlassian.com/login" in low
                or title in ("Sign In", "Log in to continue")):
            b.close()
            raise SystemExit(f"REFUSED: SIGNED-OUT page, not captured ({name})\n"
                             f"  url:   {pg.url[:160]}\n  title: {title[:120]}")

        # A blank capture is as useless as a logged-out one and harder to spot:
        # admin.atlassian.com redirects to an org-scoped URL and rendered white
        # for the whole settle window, producing a 13KB screenshot of nothing.
        # Text length is the cheapest signal that the SPA actually painted.
        try:
            chars = len(pg.inner_text("body").strip())
        except Exception:
            chars = 0
        if chars < 200:
            b.close()
            raise SystemExit(f"REFUSED: page rendered {chars} chars, not captured "
                             f"({name})\n  url: {pg.url[:160]}")

        cover = "console.aws.amazon.com" in pg.url
        if cover:
            try:
                pg.evaluate(snaplib._COVER_JS)
            except Exception:
                cover = False
        masked = 0
        for _ in range(2):  # SPAs re-render and restore what the first pass masked
            for fr in pg.frames:
                try:
                    pats = snaplib.PATTERNS + [
                        (r"%s" % re.escape(w), "*" * len(w)) for w in EXTRA]
                    masked += fr.evaluate(snaplib._REDACT_JS, pats) or 0
                except Exception:
                    pass
            pg.wait_for_timeout(300)
        try:
            pg.screenshot(path=str(path), full_page=True)
        finally:
            try:
                if cdp:
                    cdp.send("Emulation.clearDeviceMetricsOverride")
            except Exception:
                pass
            if cover:
                try:
                    pg.evaluate(snaplib._UNCOVER_JS)
                except Exception:
                    pass
            for fr in pg.frames:
                try:
                    fr.evaluate(snaplib._RESTORE_JS)
                except Exception:
                    pass
            if opened:
                pg.close()
        b.close()
    kb = path.stat().st_size // 1024
    print(f"  {name}  ({kb} KB, {masked} identifiers masked)")
    return path


if __name__ == "__main__":
    if len(sys.argv) < 7:
        raise SystemExit(__doc__)
    capture(*sys.argv[1:7])
