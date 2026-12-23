"""Evidence capture helper for the attached browser and for CLI output.

Import from other scripts, or run directly:

    python scripts/snap.py <name> [--tab-url cloudwatch] [--note "..."]
    python scripts/snap.py --redact-text poc_evidence/terraform-apply-evidence.txt

Screenshots are numbered in capture order and land in
poc_evidence/screenshots/. Identifiers are masked in the DOM immediately
before the shot and restored afterwards, so nothing publishable ever carries a
real account ID.
"""

import argparse
import datetime
import json
import pathlib
import re

from playwright.sync_api import sync_playwright

ROOT = pathlib.Path(__file__).resolve().parent.parent
SHOTS = ROOT / "poc_evidence" / "screenshots"
LOG = ROOT / "poc_evidence" / "commands.jsonl"
ENDPOINT = "http://localhost:9222"

# Masked in both screenshots and text evidence.
PATTERNS = [
    # EC2 public DNS embeds the public IP with dashes, so masking the dotted
    # form alone still leaks it: ec2-100-28-130-131.compute-1.amazonaws.com
    (r"ec2-\d{1,3}-\d{1,3}-\d{1,3}-\d{1,3}", "ec2-***-***-***-***"),
    # CloudTrail renders the operator's own public IP in sourceIPAddress and in
    # the Details panel; private ranges are left alone.
    (r"\b(?!10\.|192\.168\.|172\.(?:1[6-9]|2\d|3[01])\.)(?:\d{1,3}\.){3}\d{1,3}\b", "***.***.**.**"),
    (r"\b\d{12}\b", "************"),                                   # AWS account id
    (r"\barn:aws:iam::\d{12}:", "arn:aws:iam::************:"),          # inside ARNs
    (r"\b[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}\b",
     "********-****-****-****-************"),                           # Azure/GUIDs
    (r"\bdev\d{6}\b", "devXXXXXX"),                                     # ServiceNow PDI
    # Atlassian site name. It is the tenant identifier and appears in the URL
    # bar and the breadcrumb of every Jira capture, so masking the API token
    # alone is not enough. Matched before the token pattern because the token
    # prefix is also a word character run.
    (r"\b[a-z0-9][a-z0-9-]{1,61}\.atlassian\.net\b", "********.atlassian.net"),
    (r"\bATATT[A-Za-z0-9_\-=]{20,}", "*" * 24),                         # Jira API token
    # 32-hex secrets: Datadog API keys and the AWS integration External ID,
    # which together with the role ARN is half an assume-role credential.
    (r"\b[0-9a-f]{32}\b", "*" * 32),
    (r"[A-Za-z0-9+/]{38,}={0,2}", "*" * 40),      # base64 signing secrets / API keys
    # AWS unique identifiers. A CloudTrail event page prints the temporary
    # access key id twice (Details panel and userIdentity.accessKeyId) and the
    # role's principalId in both userIdentity and sessionIssuer. An access key
    # id is not a secret on its own, but publishing one is still careless, and
    # the AROA prefix identifies the role uniquely across the account.
    #   ASIA temporary STS key   AKIA long-lived user key
    #   AROA role               AIDA user      ANPA/AIPA policy, instance profile
    (r"\b(ASIA|AKIA|AROA|AIDA|ANPA|AIPA|AGPA)[A-Z0-9]{12,24}\b", "*" * 16),
]

# Injected before the screenshot; walks text nodes only so layout is untouched.
_REDACT_JS = """
(patterns) => {
  window.__snapOriginals = [];
  // The AWS console renders its account menu inside shadow roots, so a
  // TreeWalker over document.body alone misses the account id entirely.
  const nodes = [];
  const collect = (root) => {
    const w = document.createTreeWalker(root, NodeFilter.SHOW_TEXT);
    while (w.nextNode()) nodes.push(w.currentNode);
    root.querySelectorAll('*').forEach(e => { if (e.shadowRoot) collect(e.shadowRoot); });
  };
  collect(document.body);
  for (const n of nodes) {
    let v = n.nodeValue;
    if (!v || !v.trim()) continue;
    let out = v;
    for (const [re, rep] of patterns) out = out.replace(new RegExp(re, 'g'), rep);
    if (out !== v) { window.__snapOriginals.push([n, v]); n.nodeValue = out; }
  }
  // Inputs hold their value outside text nodes.
  document.querySelectorAll('input,textarea').forEach(e => {
    let v = e.value; if (!v) return;
    let out = v;
    for (const [re, rep] of patterns) out = out.replace(new RegExp(re, 'g'), rep);
    if (out !== v) { window.__snapOriginals.push([e, v, true]); e.value = out; }
  });
  return window.__snapOriginals.length;
}
"""

_RESTORE_JS = """
() => {
  (window.__snapOriginals || []).forEach(([n, v, isInput]) => {
    if (isInput) n.value = v; else n.nodeValue = v;
  });
  window.__snapOriginals = [];
}
"""


def redact_text(s: str) -> str:
    for pat, rep in PATTERNS:
        s = re.sub(pat, rep, s)
    return s


def _next_index():
    SHOTS.mkdir(parents=True, exist_ok=True)
    used = [int(f.name.split("-", 1)[0]) for f in SHOTS.glob("*.png")
            if f.name.split("-", 1)[0].isdigit()]
    return max(used, default=0) + 1


def record(step, command, result):
    LOG.parent.mkdir(parents=True, exist_ok=True)
    with LOG.open("a", encoding="utf-8") as fh:
        fh.write(json.dumps({
            "ts": datetime.datetime.now().isoformat(timespec="seconds"),
            "step": step,
            "command": redact_text(str(command)),
            "result": redact_text(str(result)),
        }) + "\n")


# The AWS console renders the account menu in a closed shadow root that no
# script can reach, so the account id survives text masking. Cover it instead.
_COVER_JS = """
() => {
  const d = document.createElement('div');
  d.id = '__snapCover';
  d.style.cssText = 'position:fixed;top:0;right:0;width:430px;height:58px;'
    + 'background:#232f3e;z-index:2147483647;';
  document.body.appendChild(d);
}
"""

_UNCOVER_JS = "() => { const e=document.getElementById('__snapCover'); if(e) e.remove(); }"


def snap(page, name, note="", redact=True):
    """Screenshot a page with identifiers masked. Masking is reverted after."""
    path = SHOTS / f"{_next_index():02d}-{name}.png"
    masked = 0
    cover = redact and "console.aws.amazon.com" in page.url
    if cover:
        try:
            page.evaluate(_COVER_JS)
        except Exception:
            cover = False
    if redact:
        # Applied twice: single-page apps re-render after the first pass and
        # restore the very identifiers we just masked.
        for _ in range(2):
            for fr in page.frames:
                try:
                    masked += fr.evaluate(_REDACT_JS, PATTERNS) or 0
                except Exception:
                    pass
            page.wait_for_timeout(300)
    try:
        page.screenshot(path=str(path), full_page=True)
    finally:
        if cover:
            try:
                page.evaluate(_UNCOVER_JS)
            except Exception:
                pass
        if redact:
            for fr in page.frames:
                try:
                    fr.evaluate(_RESTORE_JS)
                except Exception:
                    pass
    record(name, f"screenshot {page.url[:120]}", note or path.name)
    print(f"captured {path.name}" + (f" ({masked} identifiers masked)" if masked else ""))
    return path


def snap_attached(name, tab_url="", note=""):
    with sync_playwright() as p:
        b = p.chromium.connect_over_cdp(ENDPOINT, timeout=20000)
        ctx = b.contexts[0]
        pages = ctx.pages
        page = next((t for t in pages if tab_url in t.url), pages[0]) if tab_url else pages[0]
        page.bring_to_front()
        page.wait_for_timeout(1200)
        path = snap(page, name, note)
        b.close()
    return path


if __name__ == "__main__":
    ap = argparse.ArgumentParser()
    ap.add_argument("name", nargs="?")
    ap.add_argument("--tab-url", default="")
    ap.add_argument("--note", default="")
    ap.add_argument("--redact-text", help="rewrite a text file in place, masking identifiers")
    args = ap.parse_args()

    if args.redact_text:
        f = pathlib.Path(args.redact_text)
        f.write_text(redact_text(f.read_text(encoding="utf-8")), encoding="utf-8")
        print(f"redacted {f}")
    else:
        snap_attached(args.name, args.tab_url, args.note)
