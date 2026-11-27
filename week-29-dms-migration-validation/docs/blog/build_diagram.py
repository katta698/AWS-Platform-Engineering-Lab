#!/usr/bin/env python3
# -*- coding: utf-8 -*-
"""Build the week 29 architecture diagram and paste it into the post.

    python docs/blog/build_diagram.py <post.html>

Icons come from scripts/assets/aws-icons, which holds the official AWS
Architecture Service Icons. Each is a 64x64 viewBox, so it is placed with a
translate and a scale rather than a width.
"""
import io
import os
import sys

HERE = os.path.dirname(os.path.abspath(__file__))
ICONS = os.path.abspath(os.path.join(HERE, "..", "..", "..",
                                     "scripts", "assets", "aws-icons"))


def icon(name, x, y, scale=0.6):
    s = io.open(os.path.join(ICONS, name + ".svg"), encoding="utf-8").read()
    body = s[s.index("<g id="):s.rindex("</svg>")].strip()
    return ('<g transform="translate(%d,%d) scale(%s)">%s</g>'
            % (x, y, scale, body))


def label(x, y, text, size=11.5, fill="#232F3E", weight="normal"):
    return ('<text x="%d" y="%d" text-anchor="middle" '
            'font-family="Arial,sans-serif" font-size="%s" font-weight="%s" '
            'fill="%s">%s</text>' % (x, y, size, weight, fill, text))


def step(cx, cy, n):
    return ('<circle cx="%d" cy="%d" r="11" fill="#232F3E"/>'
            '<text x="%d" y="%d" text-anchor="middle" '
            'font-family="Arial,sans-serif" font-size="11.5" '
            'font-weight="700" fill="#FFFFFF">%s</text>'
            % (cx, cy, cx, cy + 4, n))


ALT = ("A Lambda function writes rows into an Amazon RDS for MySQL source "
       "database inside a VPC. AWS DMS runs a full load plus change data "
       "capture task from that source to an Amazon RDS for PostgreSQL "
       "target, with validation enabled. The full load carried 4,020 rows "
       "and 2,000 more, written while the load was running, arrived by "
       "change data capture, giving 6,020 rows in both databases and zero "
       "validation failures. Without a change-data-type rule on the "
       "BIGINT UNSIGNED column the same task reported the full load 100 "
       "percent complete while the target held zero rows and the table was "
       "in the Table error state.")

parts = []
parts.append('<svg viewBox="0 0 960 470" xmlns="http://www.w3.org/2000/svg" '
             'role="img" aria-label="%s" '
             'style="width:100%%;height:auto;background:#fff;'
             'border:1px solid #e6e8eb;border-radius:8px">' % ALT)
parts.append('<rect width="960" height="470" fill="#ffffff"/>')
parts.append('<defs><marker id="w29ah" viewBox="0 0 10 10" refX="9" refY="5" '
             'markerWidth="7" markerHeight="7" orient="auto">'
             '<path d="M0 0 L10 5 L0 10 z" fill="#5A6B7B"/></marker></defs>')

# AWS cloud frame
parts.append('<rect x="14" y="14" width="932" height="440" rx="2" fill="none" '
             'stroke="#232F3E" stroke-width="2"/>')
parts.append('<rect x="14" y="14" width="34" height="30" fill="#232F3E"/>')
parts.append('<text x="21" y="34" font-family="Arial,sans-serif" '
             'font-size="11" font-weight="700" fill="#FFFFFF">aws</text>')
parts.append('<text x="58" y="34" font-family="Arial,sans-serif" '
             'font-size="13" fill="#232F3E">Sandbox account &middot; '
             'us-east-1</text>')

# VPC frame
parts.append('<rect x="44" y="56" width="872" height="258" rx="2" fill="none" '
             'stroke="#8C4FFF" stroke-width="1.5"/>')
parts.append('<text x="56" y="76" font-family="Arial,sans-serif" '
             'font-size="12" font-weight="600" fill="#8C4FFF">VPC — no '
             'public endpoint on either database</text>')

# Nodes: writer, source, dms, target
parts.append(icon("lambda", 86, 140))
parts.append(label(110, 204, "writer"))
parts.append(label(110, 219, "seeds + churns", 10.5, "#687078"))

parts.append(icon("rds", 300, 140))
parts.append(label(324, 204, "MySQL source"))
parts.append(label(324, 219, "db.t4g.micro", 10.5, "#687078"))

parts.append(icon("dms", 520, 140))
parts.append(label(544, 204, "DMS replication"))
parts.append(label(544, 219, "dms.t3.micro", 10.5, "#687078"))

parts.append(icon("rds", 740, 140))
parts.append(label(764, 204, "PostgreSQL target"))
parts.append(label(764, 219, "db.t4g.micro", 10.5, "#687078"))

# Arrows
parts.append('<path d="M146 166 L292 166" fill="none" stroke="#5A6B7B" '
             'stroke-width="1.6" marker-end="url(#w29ah)"/>')
parts.append(step(219, 154, "1"))
parts.append('<path d="M364 166 L512 166" fill="none" stroke="#5A6B7B" '
             'stroke-width="1.6" marker-end="url(#w29ah)"/>')
parts.append(step(438, 154, "2"))
parts.append('<path d="M584 166 L732 166" fill="none" stroke="#5A6B7B" '
             'stroke-width="1.6" marker-end="url(#w29ah)"/>')
parts.append(step(658, 154, "4"))

# CDC path, drawn under the load path
# The dashed run stops short of the label: an arrow drawn through its own
# caption reads as a strikethrough at full size.
parts.append('<path d="M324 240 L324 268 L404 268" fill="none" '
             'stroke="#5A6B7B" stroke-width="1.6" stroke-dasharray="5 4" '
             'marker-end="url(#w29ah)"/>')
parts.append(step(364, 256, "3"))
parts.append('<text x="420" y="272" text-anchor="start" '
             'font-family="Arial,sans-serif" font-size="11" '
             'font-weight="600" fill="#232F3E">written during the load — '
             '2,000 rows, carried by CDC</text>')

# Result band
parts.append('<rect x="44" y="322" width="432" height="112" rx="3" '
             'fill="#F2F3F3" stroke="#687078" stroke-width="1.4"/>')
parts.append('<text x="64" y="348" font-family="Arial,sans-serif" '
             'font-size="10.5" font-weight="700" fill="#687078">'
             'WITHOUT THE TYPE RULE:</text>')
parts.append('<text x="64" y="372" font-family="Arial,sans-serif" '
             'font-size="12.5" font-weight="600" fill="#232F3E">'
             'full load 100% complete</text>')
parts.append('<text x="64" y="394" font-family="Arial,sans-serif" '
             'font-size="13" font-weight="700" fill="#D13212">'
             '0 rows in the target — Table error</text>')
parts.append('<text x="64" y="416" font-family="Arial,sans-serif" '
             'font-size="11" fill="#687078">'
             'validation never ran, so 0 failures</text>')

parts.append('<rect x="500" y="322" width="416" height="112" rx="3" '
             'fill="#F2F3F3" stroke="#687078" stroke-width="1.4"/>')
parts.append('<text x="520" y="348" font-family="Arial,sans-serif" '
             'font-size="10.5" font-weight="700" fill="#687078">'
             'WITH IT:</text>')
parts.append('<text x="520" y="372" font-family="Arial,sans-serif" '
             'font-size="12.5" font-weight="600" fill="#232F3E">'
             '4,020 full load + 2,000 by CDC</text>')
parts.append('<text x="520" y="394" font-family="Arial,sans-serif" '
             'font-size="13" font-weight="700" fill="#1A7F37">'
             '6,020 rows, 0 validation failures</text>')
parts.append('<text x="520" y="416" font-family="Arial,sans-serif" '
             'font-size="11" fill="#687078">'
             'validation state: Validated</text>')

parts.append('</svg>')
svg = "\n        ".join(parts)

post = sys.argv[1]
s = io.open(post, encoding="utf-8").read()
if "{{DIAGRAM}}" in s:
    s = s.replace("{{DIAGRAM}}", svg)
    how = "placed"
else:
    # Re-running on a post that already carries a diagram replaces it, so a
    # geometry fix does not need the placeholder putting back by hand.
    start = s.index('<svg viewBox="0 0 960 ')
    s = s[:start] + svg + s[s.index("</svg>", start) + 6:]
    how = "replaced"
io.open(post, "w", encoding="utf-8").write(s)
print("diagram %s in %s (%d chars)" % (how, post, len(svg)))
