#!/usr/bin/env python3
"""Run a query in Redshift Query Editor v2 and photograph the result.

    python scripts/screenshots/qev2_shot.py <workgroup> <database> <out.png> <sql-file>

Why this exists (2026-12-17): Query Editor v2 is a SPA that capture.py cannot
drive -- it needs a connection dialog, a Monaco editor and a Run button. The
first two QEv2 figures were taken with a throwaway Playwright script, which
skipped capture.py's redaction and put the account ID and the signed-in role
into two committed screenshots.

So the redaction is not optional here: this reuses capture.py's own redactors
and refuses to save if the account ID cannot be resolved, exactly as
capture.py does.
"""
from __future__ import annotations

import pathlib
import sys

HERE = pathlib.Path(__file__).resolve().parent
sys.path.insert(0, str(HERE))

import capture                                            # noqa: E402
from aws_console_url import get_signin_url                # noqa: E402
from playwright.sync_api import sync_playwright           # noqa: E402

URL = "https://us-east-1.console.aws.amazon.com/sqlworkbench/home?region=us-east-1#/client"


def redact(page) -> None:
    """capture.py's redactors, in capture.py's order. Fails loud, as it does."""
    account_id = capture.get_aws_account_id()
    if not account_id:
        raise SystemExit("ERROR: could not resolve the AWS account ID - refusing to save.")
    for other in capture.get_org_account_ids(account_id):
        capture.redact_account_id(page, other)
    capture.redact_account_id(page, account_id)
    capture.redact_identity_badge(page)


def main() -> int:
    workgroup, database, out, sql_file = sys.argv[1:5]
    sql = pathlib.Path(sql_file).read_text(encoding="utf-8").strip()
    profile = capture.PROFILE_DIR

    with sync_playwright() as p:
        ctx = p.chromium.launch_persistent_context(
            user_data_dir=str(profile), headless=True,
            viewport={"width": 1500, "height": 1000})
        page = ctx.pages[0] if ctx.pages else ctx.new_page()
        page.goto(get_signin_url(URL), wait_until="load", timeout=60000)
        page.wait_for_timeout(20000)

        close = page.get_by_role("button", name="Close")
        if close.count():
            try:
                close.first.click()
                page.wait_for_timeout(1200)
            except Exception:                              # noqa: BLE001
                pass

        page.get_by_text("Serverless: %s" % workgroup).first.click()
        page.wait_for_timeout(10000)
        connect = page.get_by_role("button", name="Create connection")
        if connect.count():
            db = page.locator("input[value='dev']")
            if db.count():
                db.first.fill(database)
            connect.click()
            page.wait_for_timeout(20000)

        page.locator(".view-lines").first.click()
        page.wait_for_timeout(1200)
        page.keyboard.press("Control+a")
        page.keyboard.press("Delete")
        page.keyboard.insert_text(sql)
        page.wait_for_timeout(2000)
        page.keyboard.press("Control+Home")
        page.wait_for_timeout(800)
        page.get_by_role("button", name="Run").first.click()
        page.wait_for_timeout(32000)

        redact(page)
        page.wait_for_timeout(1200)
        page.screenshot(path=out)
        print("Saved (redacted): %s" % out)
        ctx.close()
    return 0


if __name__ == "__main__":
    sys.exit(main())
