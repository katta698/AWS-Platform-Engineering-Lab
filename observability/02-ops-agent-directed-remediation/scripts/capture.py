#!/usr/bin/env python3
"""Capture lab evidence from the already-open browser, with redaction.

    python scripts/capture.py <NNN> <platform> <component> <testid> <description> <url>

Reuses lab 01's snap.py for the masking rules -- account IDs, ARNs, GUIDs,
32-hex strings, base64 runs and public IPs -- plus the overlay that covers the
console account menu, which lives in a closed shadow root no script can reach.

Filenames follow NNN-platform-component-testid-description.png, and originals
land in evidence/screenshots/original/. Annotated copies go beside them in
annotated/ and both are kept.

Attaches to the running browser over CDP rather than launching its own, so the
existing AWS, Datadog, Teams and Omni sessions are reused.
"""
from __future__ import annotations

import os
import pathlib
import sys

LAB01 = pathlib.Path(__file__).resolve().parents[2] / "01-ops-agent-autonomous-investigations" / "scripts"
sys.path.insert(0, str(LAB01))

from playwright.sync_api import sync_playwright  # noqa: E402
import snap as snaplib  # noqa: E402

ENDPOINT = "http://127.0.0.1:9222"
OUT = pathlib.Path(__file__).resolve().parent.parent / "evidence" / "screenshots" / "original"


def capture(idx, platform, component, testid, description, url, settle=6000):
    OUT.mkdir(parents=True, exist_ok=True)
    name = f"{int(idx):03d}-{platform}-{component}-{testid}-{description}.png"
    path = OUT / name
    with sync_playwright() as p:
        b = p.chromium.connect_over_cdp(ENDPOINT, timeout=20000)
        ctx = b.contexts[0]
        # Always taking pages[0] silently captured the wrong tab: four
        # investigation screenshots came back as the AWS Console home page,
        # because the console tab sorts first while the Ops Agent web app sits
        # in another. Let the caller name the tab it means.
        want = os.environ.get("CAPTURE_PAGE_MATCH", "")
        pg = next((q for q in ctx.pages if want and want in q.url), ctx.pages[0])
        pg.bring_to_front()

        # The window was 1054px wide, which collapses the console, and the AWS
        # assistant panel was open over the content. Every capture came back as
        # the assistant rather than the page.
        try:
            cdp = ctx.new_cdp_session(pg)
            # Resizing the real window over CDP does not work on an attached
            # browser, so emulate a desktop viewport for the capture instead
            # and clear it afterwards. At the window's real 1084px the console
            # collapses to its narrow layout.
            # Height is 1600, not 1050. The console renders its content in an
            # iframe, and full_page does not expand an iframe's scroll area --
            # so a short viewport silently cuts off the bottom of the panel.
            # The first unmanaged-volume capture ended exactly at the tag table
            # header and showed an empty table, which reads as "no tags" when
            # the real point is which tags are present.
            cdp.send("Emulation.setDeviceMetricsOverride",
                     {"width": 1680, "height": 1600, "deviceScaleFactor": 1,
                      "mobile": False})
            pg.wait_for_timeout(600)
        except Exception:
            cdp = None

        if url:
            pg.goto(url, wait_until="domcontentloaded")
        pg.wait_for_timeout(settle)

        # Dismiss the AWS assistant panel, which otherwise occupies the left
        # third of every console capture.
        #
        # The first version matched 'button[aria-label*="Collapse" i]' and
        # stopped at the first hit, which on the Volumes page is the "Fault
        # tolerance" section chevron -- so it collapsed a random panel and
        # never closed the assistant. Match the assistant's own control.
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
        # pages, and nobody noticed until review. Refuse rather than save one.
        if "signin.aws" in pg.url or "/signin" in pg.url or "Sign In" == pg.title().strip():
            b.close()
            raise SystemExit(f"REFUSED: SIGNED-OUT page, not captured ({name})")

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
                    masked += fr.evaluate(snaplib._REDACT_JS, snaplib.PATTERNS) or 0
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
        b.close()
    kb = path.stat().st_size // 1024
    print(f"  {name}  ({kb} KB, {masked} identifiers masked)")
    return path


if __name__ == "__main__":
    if len(sys.argv) < 7:
        raise SystemExit(__doc__)
    capture(*sys.argv[1:7])
