#!/usr/bin/env python3
"""Render a post's inline architecture SVG to a PNG for LinkedIn.

    python scripts/render_diagram_png.py <post.html> <out.png>

Renders at 2x on a white background, because LinkedIn downscales and the
dark-theme CSS that normally colours the diagram is not present here.
"""
import io
import os
import re
import sys

from playwright.sync_api import sync_playwright

PROFILE = os.path.join(os.path.dirname(os.path.dirname(os.path.abspath(__file__))),
                       "playwright_profile")


def extract_svg(path):
    html = io.open(path, encoding="utf-8").read()
    m = re.search(r"<svg\b.*?</svg>", html, re.S)
    if not m:
        raise SystemExit("ERROR: no inline <svg> in %s" % path)
    return m.group(0)


def main():
    if len(sys.argv) != 3:
        raise SystemExit(__doc__)
    post, out = sys.argv[1], sys.argv[2]
    svg = extract_svg(post)
    page_html = (
        "<!doctype html><meta charset=utf-8>"
        "<style>html,body{margin:0;padding:24px;background:#fff}"
        "svg{display:block;width:1200px;height:auto}</style>" + svg)
    with sync_playwright() as p:
        b = p.chromium.launch()
        pg = b.new_page(device_scale_factor=2)
        pg.set_content(page_html, wait_until="load")
        el = pg.query_selector("svg")
        box = el.bounding_box()
        if not box or box["width"] < 200 or box["height"] < 100:
            raise SystemExit("ERROR: the SVG rendered to nothing usable: %r" % box)
        pg.set_viewport_size({"width": int(box["width"]) + 48,
                              "height": int(box["height"]) + 48})
        pg.screenshot(path=out, full_page=True)
        b.close()
    print("wrote %s (%d bytes)" % (out, os.path.getsize(out)))


if __name__ == "__main__":
    main()
