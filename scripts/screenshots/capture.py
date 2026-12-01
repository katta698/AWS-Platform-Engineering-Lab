"""
capture.py — shared screenshot automation for every week's blog post.

Uses a PERSISTENT browser profile (playwright_profile/, gitignored, repo
root) so login sessions for AWS Console / HCP Terraform / ServiceNow survive
across runs and across weeks — log in once per service, not once per
screenshot.

Usage:
    python capture.py <url> <output_path> [--wait-selector CSS] [--wait-ms N] [--headed] [--login-wait-seconds N]

Examples:
    # Public URL, no login needed
    python capture.py "http://alb-dns/demo-nginx/" week-09-.../docs/blog/screenshots/10-live-service-url.png

    # First-time login to an authenticated service: opens a REAL browser
    # window on this machine and waits a fixed window (default 90s) for you
    # to log in by hand, then captures and saves the session automatically.
    # No terminal keypress needed - this does NOT block on input(), since a
    # script invoked by Claude has no way to react to you finishing a login
    # in real time. Just log in before the timer runs out.
    python capture.py "https://app.terraform.io/app/katta/workspaces/week-09-dev" out.png --headed --login-wait-seconds 90

    # Subsequent runs reuse the saved session automatically (headless is fine)
    python capture.py "https://app.terraform.io/app/katta/workspaces/week-09-dev/runs" out.png
"""
import argparse
import sys
import os
sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import json
import os
import subprocess
from pathlib import Path

from playwright.sync_api import sync_playwright

REPO_ROOT = Path(__file__).resolve().parents[2]  # .../AWS-Platform-Engineering-Lab
PROFILE_DIR = REPO_ROOT / "playwright_profile"


def get_aws_account_id() -> str | None:
    # Timeout raised from 10s to 30s, with one retry, after a real silent leak on
    # Week 14 (2026-08-15): the call takes ~5s idle but ran past 10s while
    # Playwright was launching Chromium concurrently. It returned None, redaction
    # was skipped, and an HCP page with a role ARN saved with the account ID
    # visible. The call is cheap and runs once per capture -- there is no reason
    # for the timeout to be tight enough to lose a race with a browser launch.
    # 2026-09-18: raised again, 30s -> 90s, and a third attempt. Week 19 lost
    # four capture attempts to this. A bare STS call on this machine takes
    # 11-22s idle and goes past 30s while Chromium is launching -- the same
    # race described above, just slower hardware. The failure is also
    # thoroughly misleading: it prints "Fix: aws sso login" when the
    # credentials are perfectly valid and merely slow, which sent me looking
    # at the wrong thing twice.
    #
    # The cost of a generous timeout is seconds on a path that runs once per
    # capture. The cost of a tight one is either a lost capture or, before the
    # Week 14 fix, a silently unredacted account ID.
    for attempt in (1, 2, 3):
        try:
            result = subprocess.run(
                ["aws", "sts", "get-caller-identity", "--query", "Account", "--output", "text"],
                capture_output=True, text=True, timeout=90,
            )
            account_id = result.stdout.strip()
            if account_id:
                return account_id
            if attempt == 1:
                print(f"WARNING: STS returned no account id (rc={result.returncode}), retrying...")
        except Exception as exc:
            if attempt == 1:
                print(f"WARNING: STS call failed ({type(exc).__name__}), retrying...")
    return None


def get_org_account_ids(caller_account_id: str | None) -> list[str]:
    """
    Every OTHER account ID in the organization.

    Added on Week 15, the first build with an organization trail. Until then the
    caller's own account ID was the only one that could appear on screen, so
    redacting that single value was sufficient. An org trail changes that: the S3
    console lists one folder PER MEMBER ACCOUNT under AWSLogs/<org-id>/, and
    Athena results carry an `account` column. Those are real account IDs of real
    accounts, and the standing rule against publishing an account ID does not
    only cover the one you happen to be logged into.

    Caught on a real capture (03-s3-org-prefix, 2026-08-20): the member account
    ID rendered in plain text while the caller's was correctly redacted.

    Returns an empty list, with a warning, when the account is not in an
    organization or lacks organizations:ListAccounts. That is not a silent
    fail-open: a standalone account has no sibling IDs to leak, and the caller's
    own ID is still redacted and asserted separately.
    """
    try:
        result = subprocess.run(
            ["aws", "organizations", "list-accounts", "--query", "Accounts[].Id", "--output", "text"],
            capture_output=True, text=True, timeout=30,
        )
        if result.returncode != 0:
            print("NOTE: could not list organization accounts (not an org, or no permission);")
            print("      only the caller's own account ID will be redacted.")
            return []
        ids = [a for a in result.stdout.split() if a and a != caller_account_id]
        if ids:
            print(f"Found {len(ids)} other organization account ID(s) to redact")
        return ids
    except Exception as exc:
        print(f"NOTE: organization lookup failed ({type(exc).__name__}); caller account only.")
        return []


def shut_down(context, page, cdp_port):
    """
    Tear down what we own, and nothing else.

    When attached over CDP the browser belongs to the user -- closing the context
    would take their HCP session and every other tab with it. Only the tab this
    script opened gets closed.
    """
    try:
        if cdp_port:
            page.close()
        else:
            context.close()
    except Exception:
        pass


def hcp_identity_strings():
    """Personal identifiers HCP Terraform paints into its pages.

    HCP shows the acting username in run details ("<user> triggered a run from
    API"), in the avatar menu and in commit attribution. The AWS badge redactor
    cannot see it -- that one keys off "(<account-id>)", which HCP never
    renders.

    Resolved from the API token at run time so the name is never written into
    this committed file. Returns [[needle, replacement], ...].
    """
    import json as _json
    import urllib.request as _ur
    cred = os.path.expandvars(r"%APPDATA%\terraform.d\credentials.tfrc.json")
    if not os.path.exists(cred):
        return []
    try:
        with open(cred, encoding="utf-8-sig") as fh:
            tok = _json.load(fh)["credentials"]["app.terraform.io"]["token"]
    except Exception:
        return []
    try:
        req = _ur.Request("https://app.terraform.io/api/v2/account/details",
                          headers={"Authorization": "Bearer " + tok})
        attrs = _json.loads(_ur.urlopen(req, timeout=20).read())["data"]["attributes"]
    except Exception:
        return []
    out = []
    for key in ("display-name", "username", "email"):
        val = (attrs.get(key) or "").strip()
        if not val or len(val) < 3:
            continue
        out.append([val, "<user>"])
        if "@" in val:
            out.append([val.split("@", 1)[0], "<user>"])
    # Longest first, so "a@b.com" is replaced before its local part "a".
    return sorted(out, key=lambda kv: -len(kv[0]))


def console_identity_strings():
    """Personal identifiers that the console paints into its header badge.

    Returns [[needle, replacement], ...] for redact_strings(). Derived from the
    caller's STS identity: for an Identity Center assumed role the ARN is
    arn:aws:sts::<acct>:assumed-role/AWSReservedSSO_<Perms>_<id>/<user>, and the
    trailing <user> is what the badge shows.
    """
    try:
        arn = subprocess.run(
            ["aws", "sts", "get-caller-identity", "--query", "Arn", "--output", "text"],
            capture_output=True, text=True, timeout=30,
        ).stdout.strip()
    except Exception:
        return []
    if not arn or "/" not in arn:
        return []
    user = arn.rsplit("/", 1)[-1].strip()
    # A bare role session name like "botocore-session-123" is not a person.
    if not user or user.lower().startswith("botocore") or len(user) < 3:
        return []
    out = [[user, "<user>"]]
    # The badge also shows the local part before any "@", and some pages show
    # the full address. Cover both without ever writing either to disk.
    if "@" in user:
        out.append([user.split("@", 1)[0], "<user>"])
    return out


def settle(page, label=""):
    """
    Wait for the page to stop navigating before touching the DOM.

    A redaction pass is a page.evaluate(), and evaluate() throws
    "Execution context was destroyed" if a navigation lands while it runs. That
    is not a hypothetical: an expired HCP session redirects to /login a moment
    after load, which crashed the whole capture on 2026-08-21 -- before the
    headed login window was ever shown, so it looked to the user like the
    browser never opened.

    Any page that redirects after load can do this: SSO bounces, consent
    interstitials, SPA route changes. Settling first is cheap; crashing loses
    the run.
    """
    try:
        page.wait_for_load_state("networkidle", timeout=15000)
    except Exception:
        pass  # networkidle never settles on pages with long-poll connections
    page.wait_for_timeout(700)


def redact_safely(fn, page, arg, label):
    """
    Run a redaction pass, tolerating one navigation race.

    Retried rather than ignored: skipping a failed redaction pass is how an
    unredacted page reaches disk, which is the exact failure this module exists
    to prevent. If it fails twice the caller's assert_not_present() still stands
    as the last line of defence.
    """
    for attempt in (1, 2):
        try:
            fn(page, arg)
            return
        except Exception as exc:
            if "Execution context was destroyed" in str(exc) or "navigating" in str(exc):
                if attempt == 1:
                    print(f"NOTE: page navigated during {label}; settling and retrying")
                    settle(page)
                    continue
            raise


def assert_not_an_error_page(page, allow_error_page: bool) -> None:
    """
    Refuse to save a not-found or error page.

    Sibling of assert_not_a_login_page, and the same underlying mistake: the
    redaction assertions answer "did anything leak", never "is this the page I
    asked for". A 404 leaks nothing and contains nothing.

    Caught on 2026-08-25 smoke-testing the Week 16 console path: a guessed URL
    returned the AWS "The page you tried was not found" page and capture.py saved
    it without complaint. A wrong-but-plausible console URL is easy to produce --
    AWS console paths are undocumented and change between services.

    Narrow on purpose: matches the specific not-found copy AWS and HCP render,
    not the word "error" anywhere on the page, since plenty of legitimate console
    pages show error counts, error rates or failed-item tables.
    """
    if allow_error_page:
        return

    hit = page.evaluate("""
        () => {
            const body = (document.body && document.body.innerText || '').slice(0, 3000);
            const needles = [
                'The page you tried was not found',
                'Page not found',
                '404 Not Found',
                'This page isn\u2019t available',
                'We can\u2019t find that page',
            ];
            for (const n of needles) {
                if (body.includes(n)) return n;
            }
            return null;
        }
    """)

    if hit:
        raise SystemExit(
            "REFUSING TO SAVE: this looks like a not-found page (matched %r).\n"
            "The URL is probably wrong -- AWS console paths are undocumented and\n"
            "differ between services. Open the page by hand and copy the real URL.\n"
            "If an error page IS the intended subject, pass --allow-error-page." % hit
        )



# Phrases that only ever appear when a session is gone. These are not headings
# and no heading rule would find them -- AWS's expired-session page renders
# "Amazon Web Services Sign In" as its heading and explains itself in body text.
SESSION_GONE = (
    "there was a problem with your session",
    "your session has expired",
    "to start a new session",
    "session is no longer valid",
    "please sign in again",
)

SIGNIN_WORDS = ("sign in", "log in", "login", "signin", "welcome back")


def login_page_reason(headings, body_text, has_password):
    """Pure decision: is this a sign-in / expired-session page? Reason, or None.

    Pulled out of the browser so it can be tested without one. See --self-test.

    Why it is written this way (2026-09-24): the previous version tested
    headings with /^(sign in|log in|...)/ -- anchored at the START. AWS titles
    its expired-session page "Amazon Web Services Sign In", where the phrase is
    at the END, so a sign-in screen passed every check and was saved as a
    screenshot of an EventBridge bus. That is the Week 15 failure exactly, a
    second time, through a hole in the rule written to prevent it.

    So: match a heading whose text ENDS with a sign-in phrase, which catches
    "Amazon Web Services Sign In" while still leaving IAM's "Sign-in
    credentials" alone -- that ends with "credentials". And read the body for
    the expired-session sentences, which are unambiguous on their own.
    """
    if has_password:
        return "a visible password field"

    low_body = (body_text or "").lower()
    for phrase in SESSION_GONE:
        if phrase in low_body:
            return 'the text "%s"' % phrase

    for h in headings or []:
        t = " ".join((h or "").split()).lower().rstrip(".!")
        t = t.replace("sign-in", "sign in").replace("log-in", "log in")
        if not t:
            continue
        for w in SIGNIN_WORDS:
            if t == w or t.endswith(" " + w) or t.startswith(w + " to "):
                return 'a heading reading "%s"' % " ".join((h or "").split())[:60]
    return None



def self_test_login_guard():
    """Prove the sign-in guard rejects the pages it exists to reject.

    The first case is the real one it missed on 2026-09-24.
    """
    AWS_EXPIRED_BODY = ("Amazon Web Services Sign In\n"
                        "There was a problem with your session. To start a new "
                        "session, access the link provided by your administrator: "
                        "AWSPlatformEngineeringLab To logout, click here")
    cases = [
        ("AWS expired-session page (the one that got through)",
         login_page_reason(["Amazon Web Services Sign In"], AWS_EXPIRED_BODY, False) is not None),
        ("plain 'Sign in' heading",
         login_page_reason(["Sign in"], "", False) is not None),
        ("'Sign in to HCP Terraform'",
         login_page_reason(["Sign in to HCP Terraform"], "", False) is not None),
        ("a visible password field alone",
         login_page_reason([], "", True) is not None),
        ("'Your session has expired' in body only",
         login_page_reason(["Dashboard"], "Your session has expired.", False) is not None),
        ("hyphenated 'Sign-In' heading",
         login_page_reason(["Amazon Web Services Sign-In"], "", False) is not None),
        # False positives matter as much: a rule that cries wolf gets bypassed.
        ("IAM 'Sign-in credentials' is NOT a login page",
         login_page_reason(["Sign-in credentials"], "Console sign-in link", False) is None),
        ("EventBridge bus page is NOT a login page",
         login_page_reason(["week20-bus", "Rules"], "Event bus detail", False) is None),
        ("'Single sign-on (SSO)' heading is NOT a login page",
         login_page_reason(["Single sign-on (SSO)"], "", False) is None),
    ]
    bad = [n for n, ok in cases if not ok]
    for n, ok in cases:
        print("  [%s] %s" % ("PASS" if ok else "DEAD", n))
    if bad:
        print("\n%d guard case(s) DO NOT WORK." % len(bad))
        return 1
    print("\nAll %d sign-in guard cases pass." % len(cases))
    return 0



def self_test_quiet():
    """Run the guard cases with no output; return the number that failed."""
    import io, contextlib
    buf = io.StringIO()
    with contextlib.redirect_stdout(buf):
        return self_test_login_guard()



def dismiss_cookie_consent(page):
    """Clear the cookie banner before anything is clicked.

    The banner is a modal overlay: every control behind it is present in the
    DOM and reports fine to a locator, but a click on it is intercepted. The
    click loop then exhausts its candidates and reports "could not click",
    which reads as a wrong label and sends you looking at selectors. Best
    effort; never fails a capture.
    """
    for root in [page] + list(page.frames):
        for label in ("Accept all", "Accept", "Decline"):
            try:
                b = root.get_by_role("button", name=label, exact=True).first
                if b.is_visible(timeout=800):
                    b.click(timeout=2500)
                    page.wait_for_timeout(700)
                    return label
            except Exception:
                continue
    return None


def dismiss_console_announcements(page):
    """Close the console's own pop-ups before the shot.

    AWS floats product announcements ("Visual update to the AWS Management
    Console") over the top-left of the page, which is exactly where the
    breadcrumb and resource name sit. Best effort: never fails a capture.
    """
    closed = page.evaluate("""
        () => {
            const wanted = /visual update|new console|take a tour|what's new/i;
            let n = 0;
            for (const box of document.querySelectorAll(
                    '[role=dialog],[role=alertdialog],[data-analytics*=announce]')) {
                if (!wanted.test(box.innerText || '')) continue;
                const shut = box.querySelector(
                    'button[aria-label*="lose" i],button[aria-label*="ismiss" i],button');
                if (shut) { shut.click(); n++; }
            }
            return n;
        }
    """)
    if closed:
        print(f"Dismissed {closed} console announcement(s) before capturing")
        page.wait_for_timeout(600)


def authenticated_url(url):
    """For an AWS console URL, a federated login URL that lands on it.

    Why this is automatic (2026-09-24): the console session used to be a thing a
    human maintained by signing in, so when it lapsed the capture failed and I
    asked Jay to sign in -- twice in one evening, with the tool that makes that
    unnecessary sitting in this same directory since 11 July. He was right to be
    annoyed. The CLI already holds temporary credentials; AWS exchanges those for
    a console session over a documented endpoint. So every console capture mints
    its own session and lands on the target in one navigation.

    Returns the URL unchanged for non-console targets, and on any failure -- if
    credentials really are gone, the sign-in guard downstream still refuses to
    save, which is the honest outcome.
    """
    if "console.aws.amazon.com" not in url:
        return url
    try:
        from aws_console_url import get_signin_url
        return get_signin_url(url)
    except Exception as exc:                                    # noqa: BLE001
        print("could not mint a console session (%s); continuing unauthenticated"
              % str(exc)[:80])
        return url


def assert_not_a_login_page(page, allow_login_page: bool) -> None:
    """
    Refuse to save a screenshot of a sign-in screen.

    The redaction assertions answer "did anything leak", not "did we capture the
    page we asked for". A login page passes every one of them trivially, because
    it contains no account ID and no secrets -- it just contains nothing useful.

    Caught the hard way on Week 15 (2026-08-20): an expired HCP session sent both
    `01-hcp-runs` and `01b-hcp-workspace-variables` to the same sign-in screen.
    Both saved cleanly, both were reported as captured, and both went into a blog
    post as two identical pictures of a login form.

    Deliberately narrow. It looks for a sign-in HEADING or a password field, not
    for the word "login" anywhere on the page -- an IAM console page legitimately
    says "sign-in" all over itself, and a check that cries wolf gets bypassed.
    """
    if allow_login_page:
        return

    facts = page.evaluate("""
        () => {
            const pw = document.querySelector('input[type="password"]');
            const heads = [];
            for (const el of document.querySelectorAll('h1,h2,h3,[role="heading"],title')) {
                const t = (el.textContent || '').trim();
                if (t) heads.push(t.slice(0, 120));
            }
            return {
                hasPassword: !!(pw && pw.offsetParent !== null),
                headings: heads.slice(0, 40),
                bodyText: (document.body ? document.body.innerText : '').slice(0, 4000)
            };
        }
    """)
    hit = login_page_reason(facts.get("headings"), facts.get("bodyText"),
                            facts.get("hasPassword"))

    if hit:
        raise SystemExit(
            "REFUSING TO SAVE: this looks like a sign-in page (%s).\n"
            "The session for this service has expired. Re-run with --headed and\n"
            "--login-wait-seconds to sign in by hand; the profile is persistent, so\n"
            "later captures reuse the session.\n"
            "If the sign-in screen IS the intended subject, pass --allow-login-page."
            % hit
        )


def assert_not_present(page, needle: str, label: str) -> None:
    """
    Positive check that a secret is genuinely absent from the rendered page.

    The redactors are best-effort DOM rewrites. This asserts the outcome instead
    of trusting that they ran -- it is the automated form of the standing rule
    that every console screenshot must be read back before being committed,
    which exists because blind redaction has under-covered a leak more than once.

    Descends into same-origin iframes for the same reason the redactor does:
    AWS renders resource-detail panels in them and a top-document check never
    sees that content.
    """
    found = page.evaluate(
        """
        (needle) => {
            const hit = (doc) => {
                try {
                    if (doc.body && doc.body.innerText && doc.body.innerText.includes(needle)) return true;
                } catch (e) { /* cross-origin */ }

                // innerText DOES NOT INCLUDE FORM FIELD VALUES.
                //
                // A value rendered inside <input value="..."> is plainly visible
                // on screen and completely absent from innerText, so a check
                // that only reads innerText looks in exactly the right places
                // and still sees nothing. That is worse than not checking,
                // because it reports clean.
                //
                // Caught on 2026-08-26: a ServiceNow OAuth Client ID sat in a
                // read-only input, the redactor found nothing to rewrite, this
                // assertion passed, and the identifier went into a screenshot in
                // plain text. Every admin console renders configuration this
                // way, so this is the common case, not an edge one.
                try {
                    for (const el of Array.from(doc.querySelectorAll('input, textarea, select, option'))) {
                        if (el.value && String(el.value).includes(needle)) return true;
                        const av = el.getAttribute && el.getAttribute('value');
                        if (av && av.includes(needle)) return true;
                    }
                    for (const el of Array.from(doc.querySelectorAll('[title],[aria-label],[data-value],[placeholder]'))) {
                        for (const a of ['title', 'aria-label', 'data-value', 'placeholder']) {
                            const v = el.getAttribute(a);
                            if (v && v.includes(needle)) return true;
                        }
                    }
                } catch (e) { /* defensive */ }

                for (const f of Array.from(doc.querySelectorAll('iframe'))) {
                    try { if (f.contentDocument && hit(f.contentDocument)) return true; }
                    catch (e) { /* cross-origin */ }
                }
                return false;
            };
            return hit(document);
        }
        """,
        needle,
    )
    if found:
        raise SystemExit(
            f"ERROR: {label} is STILL VISIBLE in the rendered page after redaction — "
            "refusing to save. The redactor did not reach it (shadow DOM, canvas, "
            "or an image). Capture this one manually and redact with PIL, then "
            "read the image back to confirm."
        )


def redact_identity_badge(page, account_marker="<account-id>") -> None:
    """Blank the signed-in name in the console header badge.

    The badge renders "<display name> (<account id>)". The display name is the
    Identity Center display name, which is NOT the role-session name in the STS
    ARN -- on this account the ARN yields the GitHub handle while the badge
    shows the local part of a personal email address. No API the capture path
    calls returns it, so matching it by VALUE is impossible without writing a
    personal identifier into this committed file.

    Match it by SHAPE instead: once the account ID has been redacted, the badge
    is the only text reading "... (<account-id>)". Rewrite that text node and
    the name goes with it, whatever it happens to be.
    """
    page.evaluate(
        """
        (marker) => {
            const needle = '(' + marker + ')';
            const scrub = (doc) => {
                const body = doc.body || doc.documentElement;
                if (!body) return;
                const walker = doc.createTreeWalker(body, NodeFilter.SHOW_TEXT);
                const hits = [];
                let node;
                while (node = walker.nextNode()) {
                    if (node.textContent && node.textContent.includes(needle)) hits.push(node);
                }
                hits.forEach(n => { n.textContent = '<user> ' + needle; });
                body.querySelectorAll('[title],[aria-label]').forEach(el => {
                    ['title', 'aria-label'].forEach(a => {
                        const v = el.getAttribute(a);
                        if (v && v.includes(needle)) el.setAttribute(a, '<user> ' + needle);
                    });
                });
            };
            scrub(document);
            document.querySelectorAll('iframe').forEach(f => {
                try { if (f.contentDocument) scrub(f.contentDocument); } catch (e) {}
            });
        }
        """,
        account_marker,
    )


def redact_strings(page, replacements: list) -> None:
    # Generic redactor for arbitrary secrets that capture.py can't resolve
    # itself (e.g. the subscriber email shown in an SNS subscriptions list).
    # Pass values via the REDACT_EXTRA env var (comma-separated) so nothing
    # sensitive is ever hardcoded into this committed script. Same
    # MutationObserver approach as the account-id redactor so late/re-rendered
    # nodes and value/title/aria-label attributes are all covered.
    if not replacements:
        return
    page.evaluate(
        """
        (pairs) => {
            const redactDoc = (doc) => {
                const body = doc.body || doc.documentElement;
                if (!body) return;
                pairs.forEach(([find, repl]) => {
                    if (!find) return;
                    const walker = doc.createTreeWalker(body, NodeFilter.SHOW_TEXT);
                    const hits = [];
                    let node;
                    while (node = walker.nextNode()) {
                        if (node.textContent.includes(find)) hits.push(node);
                    }
                    hits.forEach(n => n.textContent = n.textContent.split(find).join(repl));
                    body.querySelectorAll('[value],[title],[aria-label]').forEach(el => {
                        ['value', 'title', 'aria-label'].forEach(a => {
                            const v = el.getAttribute(a);
                            if (v && v.includes(find)) el.setAttribute(a, v.split(find).join(repl));
                        });
                        if (el.value && el.value.includes && el.value.includes(find)) {
                            el.value = el.value.split(find).join(repl);
                        }
                    });
                });
            };
            const runAll = () => {
                redactDoc(document);
                document.querySelectorAll('iframe').forEach(f => {
                    try {
                        const d = f.contentDocument;
                        if (d) {
                            redactDoc(d);
                            if (!f.__extraObs) {
                                f.__extraObs = true;
                                new MutationObserver(() => redactDoc(d)).observe(
                                    d.body || d.documentElement,
                                    {subtree: true, childList: true, characterData: true}
                                );
                            }
                        }
                    } catch (e) {}
                });
            };
            runAll();
            if (!window.__extraRedactorInstalled) {
                window.__extraRedactorInstalled = true;
                new MutationObserver(runAll).observe(
                    document.documentElement, {subtree: true, childList: true, characterData: true}
                );
            }
        }
        """,
        replacements,
    )


def redact_account_id(page, account_id: str) -> None:
    # AWS Console shows the account ID in the top-right account badge on
    # every page, AND in per-resource fields (e.g. EC2 SG "Owner"), ARNs,
    # and copy-button attributes. Blog posts are public - same rule as
    # READMEs never including the account ID. Found exposed on 3 real
    # screenshots, 2026-07-12 (03-ecs-cluster, 07-step-functions-execution,
    # 08-ecs-service-running) before this redaction existed; the "Owner"
    # field slipped through a one-shot text-walk on 2026-07-21 because it
    # loads async AFTER the redaction pass. Fix: run the replacement AND
    # install a MutationObserver so any late-rendered/re-rendered node is
    # caught too, plus cover common attributes (value/title/aria-label).
    # DOM replacement (not pixel-coordinate cropping) so this works
    # regardless of which console page or layout is being captured.
    page.evaluate(f"""
        () => {{
            const ACCT = '{account_id}';
            const redactDoc = (doc) => {{
                const body = doc.body || doc.documentElement;
                if (!body) return;
                const walker = doc.createTreeWalker(body, NodeFilter.SHOW_TEXT);
                const hits = [];
                let node;
                while (node = walker.nextNode()) {{
                    if (node.textContent.includes(ACCT)) hits.push(node);
                }}
                hits.forEach(n => n.textContent = n.textContent.split(ACCT).join('<account-id>'));
                body.querySelectorAll('[value],[title],[aria-label]').forEach(el => {{
                    ['value', 'title', 'aria-label'].forEach(a => {{
                        const v = el.getAttribute(a);
                        if (v && v.includes(ACCT)) el.setAttribute(a, v.split(ACCT).join('<account-id>'));
                    }});
                    if (el.value && el.value.includes && el.value.includes(ACCT)) {{
                        el.value = el.value.split(ACCT).join('<account-id>');
                    }}
                }});
            }};
            // AWS console renders many resource-detail panels inside same-origin
            // iframes; the top-document-only walk missed the EC2 SG "Owner"
            // field (2026-07-21). Descend into every reachable iframe too.
            const runAll = () => {{
                redactDoc(document);
                document.querySelectorAll('iframe').forEach(f => {{
                    try {{
                        const d = f.contentDocument;
                        if (d) {{
                            redactDoc(d);
                            if (!f.__acctObs) {{
                                f.__acctObs = true;
                                new MutationObserver(() => redactDoc(d)).observe(
                                    d.body || d.documentElement,
                                    {{subtree: true, childList: true, characterData: true}}
                                );
                            }}
                        }}
                    }} catch (e) {{}}
                }});
            }};
            runAll();
            if (!window.__acctRedactorInstalled) {{
                window.__acctRedactorInstalled = true;
                new MutationObserver(runAll).observe(
                    document.documentElement, {{subtree: true, childList: true, characterData: true}}
                );
            }}
        }}
    """)


# Hosts that authenticate through Google. Google refuses to sign in inside an
# automation-launched browser ("this browser or app may not be secure"), so the
# default Playwright Chromium can NEVER reach these pages once its session
# lapses -- it can only ever arrive at the login form.
#
# This guard exists because that failure is indistinguishable from "you were
# logged out". On 2026-10-23 a capture was run without --cdp, hit the HCP login
# page, and the conclusion drawn was that HCP had expired the session and the
# user needed to sign in again -- when the real cause was launching the wrong
# browser. The person was asked to go and log in for nothing.
#
# Worse, it has shipped bad figures before: two Week 15 figures went out as
# pictures of the HCP login form, because nothing checked that the captured
# page was the page requested. The sign-in detector catches that now; this
# catches it one step earlier, before a browser is even started.
GOOGLE_SSO_HOSTS = ("app.terraform.io",)



def _refresh_hcp_session(path):
    """Best-effort: pull a fresh cookie from a running signed-in Chrome.

    HCP rotates _atlas_session_data as the live session is used, so a saved
    snapshot goes stale within the hour. Refreshing costs one CDP call.
    """
    if not path:
        return
    try:
        import sys as _sys, pathlib as _pl
        _sys.path.insert(0, str(_pl.Path(__file__).parent))
        from hcp_session import refresh_if_possible
        refresh_if_possible(path)
    except Exception:
        pass


def require_cdp_for_google_sso(url: str, cdp_port: int | None, load_session: str | None = None) -> None:
    """Refuse to launch a browser that provably cannot sign in.

    A replayed session is the exception: it does not sign in at all, it
    arrives already authenticated. Measured 2026-10-23 - see --load-session.
    """
    from urllib.parse import urlparse

    host = (urlparse(url).hostname or "").lower()
    if not any(host == h or host.endswith("." + h) for h in GOOGLE_SSO_HOSTS):
        return
    if cdp_port:
        return
    if load_session:
        # Nothing signs in here. The cookie was exported from a browser a
        # human signed in once, and replaying it arrives already
        # authenticated - no Google SSO is attempted. Measured 2026-10-23.
        return

    raise SystemExit(
        f"\n{host} signs in through Google, and Google refuses to authenticate\n"
        "inside an automation-launched browser. This run would reach the login\n"
        "page and nothing else -- it is not that you are logged out.\n"
        "\n"
        "Use the Chrome you started yourself:\n"
        "\n"
        "    1. double-click scripts/screenshots/start-capture-chrome.bat\n"
        "       (first time only: sign in to HCP in that window, then leave it open)\n"
        "    2. re-run this command with  --cdp 9222\n"
        "\n"
        "That login persists for weeks -- see scripts/screenshots/START_CHROME.md.\n"
        "If you genuinely want to capture the login form, pass --allow-login-page\n"
        "together with --cdp.\n")


def capture(url: str, output_path: Path, wait_selector: str | None, wait_ms: int | None,
            headed: bool, login_wait_seconds: int, height: int,
            click_texts: list | None = None, click_wait_ms: int = 5000,
            allow_unresolved_account: bool = False, cdp_port: int | None = None, scroll_to: str | None = None,
            load_session: str | None = None):
    output_path = Path(output_path)
    output_path.parent.mkdir(parents=True, exist_ok=True)

    _refresh_hcp_session(load_session)
    require_cdp_for_google_sso(url, cdp_port, load_session)

    with sync_playwright() as p:
        # Persistent context = cookies/localStorage survive between runs,
        # stored locally in PROFILE_DIR (gitignored - never commit this).
        # Viewport height is configurable per capture (--height), not
        # full_page=True: full_page grabs the whole scrollable DOM, which on
        # SPA pages often includes a long tail of empty space below a
        # stuck-loading widget (confirmed on a real AWS Console capture,
        # 2026-07-12). But a fixed short viewport can equally crop out real,
        # relevant content further down a genuinely content-full page
        # (confirmed on a real HCP run-list capture, same day - lost 2 of 4
        # real runs at height=900). Pick --height per page based on what's
        # actually needed, not a single default that fits neither case well.
        browser = None
        if cdp_port:
            # Attach to a Chrome the user started themselves. Nothing here is
            # automation-flagged, so identity providers that refuse automated
            # browsers (Google, and therefore HCP) behave normally.
            try:
                browser = p.chromium.connect_over_cdp(f"http://127.0.0.1:{cdp_port}")
            except Exception as exc:
                raise SystemExit(
                    f"Could not attach to Chrome on port {cdp_port}: {exc}\n"
                    "Start it first (see scripts/screenshots/START_CHROME.md), and leave it running."
                )
            context = browser.contexts[0] if browser.contexts else browser.new_context()
            page = context.new_page()
            # An attached Chrome owns its own window size; force the capture
            # viewport so images stay consistent with every other week.
            try:
                page.set_viewport_size({"width": 1400, "height": height})
            except Exception:
                pass
        else:
            context = p.chromium.launch_persistent_context(
                str(PROFILE_DIR),
                headless=not headed,
                viewport={"width": 1400, "height": height},
            )
            # HCP Terraform needs no --cdp and no manual sign-in.
            #
            # It was believed for weeks that HCP auth is a memory-only session
            # cookie, so captures had to attach to a browser a human had signed
            # in by hand. Measured 2026-10-23 in the Azure lab: app.terraform.io
            # sets exactly ONE cookie, _atlas_session_data, and it is
            # PERSISTENT. Replaying it into a clean headless context loads the
            # workspace page fully authenticated.
            #
            # Export it once with scripts/screenshots/save_hcp_session.py, then
            # pass --load-session. The file is a credential: it lives outside
            # every repo and must never be committed.
            if load_session:
                import json as _json
                _sess = Path(load_session)
                if not _sess.is_file():
                    raise SystemExit(
                        "--load-session file not found: %s. "
                        "Run scripts/screenshots/save_hcp_session.py first." % _sess)
                _cookies = _json.loads(_sess.read_text(encoding="utf-8")).get("cookies", [])
                if not _cookies:
                    raise SystemExit(f"--load-session file has no cookies: {_sess}")
                context.add_cookies(_cookies)
                print(f"Replayed {len(_cookies)} cookies from {_sess}")
            page = context.new_page()
        # "networkidle" doesn't work for SPA-heavy pages (AWS Console, HCP UI)
        # that poll continuously in the background and never go idle -
        # confirmed via a real 30s timeout testing against the ECS console.
        # "load" + an explicit wait is the reliable choice for these.
        # A failed navigation must not leak the page.
        #
        # When attached over CDP the browser is long-lived and shared across
        # every capture in a session. Each timed-out navigation used to leave
        # its page open, and after a handful the whole CDP session stops
        # responding: Playwright connects the websocket, then times out on the
        # handshake. That presents as "Chrome is not running" and is nothing of
        # the kind -- the browser is fine, its target list is jammed.
        #
        # Hit twice on 2026-08-26 capturing ServiceNow, whose frame-based pages
        # never fire `load` and so time out by design. Each occurrence needed a
        # full browser restart to clear.
        try:
            page.goto(authenticated_url(url), wait_until="load", timeout=30000)
        except Exception:
            if cdp_port:
                try:
                    page.close()
                except Exception:
                    pass
            raise

        # Resolve the account id up front (for AWS pages) and install the
        # redactor EARLY - its MutationObserver then runs through the whole
        # wait window, catching async-loaded fields (e.g. the EC2 SG "Owner")
        # that render after the initial pass.
        is_aws = "console.aws.amazon.com" in url or "signin.aws.amazon.com" in url
        # Resolve the account id for EVERY page, not just AWS console pages.
        #
        # This used to be `if is_aws else None`, which scoped account-ID redaction
        # to AWS Console URLs only. That assumption is wrong: the account ID shows
        # up in plenty of non-AWS surfaces. Found live on Week 14 (2026-08-15) —
        # an HCP Terraform workspace variables page renders
        # TFC_AWS_RUN_ROLE_ARN as arn:aws:iam::<account>:role/... in plain text,
        # and the capture saved it unredacted because app.terraform.io is not an
        # AWS domain. The same exposure exists on any page that displays a role
        # ARN: HCP, ServiceNow, GitHub Actions logs, a CI dashboard.
        #
        # Resolving it always and redacting whenever it resolves costs one cached
        # STS call and removes the whole class of bug. The fail-loud below stays
        # scoped to AWS pages: a non-AWS capture should not be blocked just
        # because an SSO session happens to be expired.
        account_id = get_aws_account_id()
        org_account_ids = get_org_account_ids(account_id)
        # Fail LOUD, don't save, if we can't resolve the account id on an AWS
        # console page — a transient CLI hiccup returning None used to skip
        # redaction with only a WARNING and silently leak the account id into a
        # committed screenshot (caught on 05-eventbridge 2026-07-21). Refusing
        # to save is the safe default; re-run once creds are healthy.
        # Refuse on ANY page, not just AWS console pages.
        #
        # This guard used to be `if is_aws and not account_id`. That is what let
        # the Week 14 leak through: an HCP page is not an AWS domain, so an
        # unresolved account id skipped both the redaction and this check, and
        # the capture saved happily with the ARN in plain text. Any page can
        # display a role ARN, so "we could not resolve the thing we redact" is a
        # stop condition everywhere.
        #
        # The escape hatch is deliberate but explicit: --allow-unresolved-account
        # for capturing a genuinely AWS-free page while SSO happens to be dead.
        if not account_id and not allow_unresolved_account:
            shut_down(context, page, cdp_port)
            raise SystemExit(
                "ERROR: could not resolve the AWS account ID — refusing to capture, "
                "because any page may render a role ARN and redaction cannot run "
                "without it.\n"
                "  Fix:  aws sso login    (then retry)\n"
                "  Or:   pass --allow-unresolved-account if this page provably "
                "contains no AWS identifiers."
            )
        # Extra secrets to redact (e.g. subscriber email) supplied out-of-band
        # via REDACT_EXTRA=comma,separated so nothing sensitive is committed.
        extras = [
            [s.strip(), "<redacted>"]
            for s in os.environ.get("REDACT_EXTRA", "").split(",")
            if s.strip()
        ]
        # The signed-in console identity renders in the top-right badge of
        # EVERY console page: "<user> (<account>)" over "<Role>/<idp-user>".
        # The account ID was redacted from the day this tool was written; the
        # USERNAME never was, because nobody looked at that corner of the
        # frame. It is the local part of a personal email address and it is in
        # every console screenshot of every published week.
        #
        # Resolved from STS at run time rather than hardcoded, so this keeps
        # working if the identity changes and the name is never written into
        # the repo.
        extras = console_identity_strings() + extras
        if "app.terraform.io" in (url or ""):
            extras = hcp_identity_strings() + extras
        # Member account IDs go through the same path as REDACT_EXTRA so they
        # inherit its assert_not_present() check for free.
        extras = [[a, "<member-account-id>"] for a in org_account_ids] + extras
        # The page may still be redirecting (an expired SSO session bounces to a
        # login page); touching the DOM mid-navigation kills the run.
        settle(page, "initial load")
        if account_id:
            redact_safely(redact_account_id, page, account_id, "initial redaction")
        if extras:
            redact_safely(redact_strings, page, extras, "initial extra redaction")

        if headed:
            print(f"Browser window open on this machine - log in within {login_wait_seconds}s...")
            page.wait_for_timeout(login_wait_seconds * 1000)

        if wait_selector:
            page.wait_for_selector(wait_selector, timeout=15000)
        if wait_ms:
            page.wait_for_timeout(wait_ms)

        # Some consoles render their tabs as client-side routes with no
        # addressable URL (AWS WAF's web ACL detail tabs use hash routing and
        # rewrite in place), so the only way to reach a tab is to click it.
        # Added 2026-08-05 for Week 13 after guessing tab slugs silently landed
        # on the default tab and produced convincingly-wrong screenshots.
        # click_text may be given more than once. Some consoles bury a page
        # several hops deep with no addressable URL for any of them: VPC
        # Lattice needs sidebar -> service -> the auth policy tab, three
        # clicks, none of which has a hash you can navigate to directly.
        # Added 2026-10-15 for Week 23 rather than substituting a typeset card
        # for a console view that was genuinely reachable, just not in one hop.
        if click_texts:
            dismiss_cookie_consent(page)
        for click_text in (click_texts or []):
            # Try the tab role FIRST, then a link, then raw text. Plain text
            # matching is last because console side-nav items frequently reuse
            # a tab's label (CloudFront has both a "Security" nav section and a
            # "Security" tab) - matching the nav item collapses the sidebar and
            # leaves you on the default tab, producing a convincingly-wrong
            # screenshot with no error at all. Learned the hard way, Week 13.
            clicked = False
            # Search the page AND every frame in it. Several AWS consoles
            # render their whole content pane inside an iframe named
            # "mercury-frame" -- the VPC console's Lattice pages do -- and a
            # page-level locator finds NOTHING there, however long you wait.
            # Found on 2026-10-15 for Week 23: the services grid was plainly
            # visible in a screenshot while every locator reported zero
            # matches, because the rows live in the iframe and the search
            # never descended into it. Scoping to the main page only is
            # indistinguishable from "the page has not loaded yet", which is
            # why it reads as a timing problem and survives being retried.
            roots = [page] + list(page.frames)
            # Exact first, then relaxed. A console link's ACCESSIBLE name
            # often carries more than its visible text -- a resource id, an
            # "opens in a new tab" suffix -- so an exact match on what you
            # can read on screen misses it. The relaxed passes come last so
            # a precise match still wins and the Week 13 wrong-tab trap
            # stays shut.
            #
            # PRECISION outranks which root we are looking in. Sweeping one
            # root through all six strategies before trying the next root
            # reopens that trap from the other side: clicking "Access" on a
            # Lattice service matched the top-level sidebar's "AWS Verified
            # Access" by relaxed text and captured the Verified Access splash
            # page, while the exact tab named "Access" sat unexamined in the
            # iframe. Try the strictest strategy everywhere first.
            # "button:Save" clicks the BUTTON named Save, never the heading or
            # breadcrumb that happens to carry the same words. A console wizard
            # usually repeats its action name three times -- breadcrumb, page
            # title, submit button -- and the relaxed text strategies below
            # match the first of those, which submits nothing and captures a
            # form that looks filled in but was never sent.
            # "menu:Snapshot settings" picks the Actions MENU ITEM, never the
            # page tab of the same name. The EC2 snapshot detail page carries
            # both, and the tab strategy runs first, so an unqualified click
            # switches tabs and the submenu never opens.
            # "lastbutton:Delete" clicks the LAST button of that name. A
            # confirmation dialog repeats the action word of the button that
            # opened it, and .first is the one behind the modal, which the
            # modal then blocks -- reported as "could not click".
            # "type:delete" fills the confirmation box. Photographing what a
            # modal does requires completing it, and AWS gates destructive
            # dialogs behind a typed word; without this the button stays
            # disabled and the capture reports a click it could not make.
            if click_text.startswith("type:"):
                value = click_text[len("type:"):]
                typed = False
                for root in roots:
                    try:
                        box = root.locator(
                            "input[type=text]:visible, input:not([type]):visible").last
                        box.fill(value, timeout=4000)
                        typed = True
                        break
                    except Exception:
                        continue
                if not typed:
                    shut_down(context, page, cdp_port)
                    raise SystemExit(
                        f"ERROR: could not type {value!r} into any visible box")
                page.wait_for_timeout(click_wait_ms)
                continue

            if click_text.startswith("lastbutton:"):
                click_text = click_text[len("lastbutton:"):]
                strategies = (
                    lambda r: r.get_by_role("button", name=click_text,
                                            exact=True).last,
                    lambda r: r.locator("button", has_text=click_text).last,
                )
            elif click_text.startswith("menu:"):
                click_text = click_text[len("menu:"):]
                strategies = (
                    lambda r: r.get_by_role("menuitem", name=click_text, exact=True),
                    lambda r: r.get_by_role("menuitem", name=click_text, exact=False),
                    lambda r: r.locator("[role=menuitem]", has_text=click_text),
                )
            elif click_text.startswith("button:"):
                click_text = click_text[len("button:"):]
                strategies = (
                    lambda r: r.get_by_role("button", name=click_text, exact=True),
                    lambda r: r.locator("button", has_text=click_text),
                )
            else:
                strategies = (
                    lambda r: r.get_by_role("tab", name=click_text, exact=True),
                    lambda r: r.get_by_role("link", name=click_text, exact=True),
                    lambda r: r.get_by_text(click_text, exact=True),
                    lambda r: r.get_by_role("link", name=click_text, exact=False),
                    lambda r: r.locator("a", has_text=click_text),
                    lambda r: r.get_by_text(click_text, exact=False),
                )
            candidates = []
            for make in strategies:
                for root in roots:
                    try:
                        candidates.append(make(root))
                    except Exception:
                        continue
            for locator in candidates:
                try:
                    locator.first.click(timeout=5000)
                    clicked = True
                    break
                except Exception:
                    continue
            if not clicked:
                shut_down(context, page, cdp_port)
                raise SystemExit(
                    f"ERROR: could not click '{click_text}' — refusing to save a "
                    "screenshot of the wrong tab. Check the exact visible label."
                )
            page.wait_for_timeout(click_wait_ms)
            settle(page, "after click")

        settle(page, "pre-capture")
        if account_id:
            redact_safely(redact_account_id, page, account_id, "final redaction")
            print("Redacted account ID from page text before capture")
        if extras:
            redact_safely(redact_strings, page, extras, "final extra redaction")
            print(f"Redacted {len(extras)} extra string(s) from REDACT_EXTRA")
        if account_id:
            redact_safely(redact_identity_badge, page, "<account-id>",
                          "identity badge redaction")
            print("Redacted the signed-in name from the console header badge")

        # Verify the redaction actually worked rather than assuming it did.
        # Running the redactor and checking the result are different things --
        # this is the check that would have caught the Week 14 HCP leak at the
        # moment it happened instead of on a manual read-back afterwards.
        if account_id:
            assert_not_present(page, account_id, "the AWS account ID")
        for needle, _ in extras:
            assert_not_present(page, needle, f"the REDACT_EXTRA value '{needle[:4]}...'")
        print("Verified: no unredacted secrets in the rendered page")

        if scroll_to:
            # Scroll rather than crop. A crop out of a very tall viewport loses
            # the console chrome -- nav rail, breadcrumb, account badge -- which
            # is exactly what makes a console screenshot recognisable as one
            # rather than as something I could have typeset myself.
            found = page.evaluate("""
                (needle) => {
                    const walk = document.evaluate(
                        "//*[not(self::script) and not(self::style)][contains(text(), " +
                        JSON.stringify(needle) + ")]",
                        document, null, XPathResult.FIRST_ORDERED_NODE_TYPE, null);
                    const el = walk.singleNodeValue;
                    if (!el) return false;
                    el.scrollIntoView({block: 'start', inline: 'nearest'});
                    window.scrollBy(0, -90);
                    return true;
                }
            """, scroll_to)
            if not found:
                raise SystemExit(
                    "REFUSING TO SAVE: --scroll-to %r matched nothing on the page.\n"
                    "Capturing anyway would silently produce the top of the page "
                    "instead of the section asked for." % scroll_to)
            settle(page, "after scroll")

        dismiss_console_announcements(page)

        # Separate question from the leak checks above: is this the page we asked
        # for at all? A sign-in screen passes every redaction assertion.
        assert_not_a_login_page(page, args.allow_login_page)
        assert_not_an_error_page(page, args.allow_error_page)

        # full_page=False (viewport-only, 1400x900) is the deliberate choice
        # here, not full_page=True - SPA pages (AWS Console especially) often
        # reserve DOM height for widgets that never finish loading (e.g. a
        # stuck "Loading" Container Insights chart), producing a long tail of
        # pure empty space in a full-page capture. Confirmed on a real
        # screenshot 2026-07-12: ~500px of blank space below the actual
        # footer. Viewport-only crops that out automatically.
        page.screenshot(path=str(output_path), full_page=False)
        shut_down(context, page, cdp_port)

    print(f"Saved: {output_path}")


if __name__ == "__main__":
    parser = argparse.ArgumentParser()
    parser.add_argument("url", nargs="?")
    parser.add_argument("output_path", nargs="?")
    parser.add_argument("--wait-selector", default=None, help="CSS selector to wait for before capturing")
    parser.add_argument("--wait-ms", type=int, default=1000, help="Extra wait time in ms before capturing")
    parser.add_argument("--headed", action="store_true", help="Show the browser window (needed for first-time login)")
    parser.add_argument("--login-wait-seconds", type=int, default=90, help="Fixed wait window for manual login in --headed mode")
    parser.add_argument("--height", type=int, default=900, help="Viewport height in px - increase for pages with real content below the fold")
    parser.add_argument("--click-text", action="append", default=None, dest="click_text", help="Exact visible text to click before capturing (for SPA tabs with no addressable URL). Repeat to click through several hops in order. Fails loudly rather than capturing the wrong tab.")
    parser.add_argument("--click-wait-ms", type=int, default=5000, help="Wait after the click before capturing")
    parser.add_argument("--scroll-to", default=None, metavar="TEXT",
                        help="scroll the element containing this exact visible text "
                             "into view before capturing, so a section below the fold "
                             "is captured as a real viewport screenshot rather than "
                             "cropped out of a tall one")
    parser.add_argument("--allow-error-page", action="store_true",
                        help="Permit saving a not-found/error page (only when that IS the subject)")
    parser.add_argument("--cdp", type=int, default=None, metavar="PORT",
                        help="Attach to a real Chrome already running with "
                             "--remote-debugging-port=PORT instead of launching Chromium. "
                             "Needed for sites behind Google sign-in.")
    parser.add_argument("--load-session", default=None, metavar="FILE",
                        help="Replay cookies exported by save_hcp_session.py, so HCP captures "
                             "need no --cdp and no manual sign-in")
    parser.add_argument("--allow-login-page", action="store_true",
                        help="Permit saving a page that looks like a sign-in screen "
                             "(only when the sign-in screen is genuinely the subject)")
    parser.add_argument("--allow-unresolved-account", action="store_true",
                        help="Capture even if the AWS account ID cannot be resolved. Only for pages that provably contain no AWS identifiers -- normally you want `aws sso login` instead.")
    parser.add_argument("--self-test", action="store_true",
                        help="prove the sign-in guard rejects known-bad pages, then exit")
    args = parser.parse_args()

    if args.self_test:
        sys.exit(self_test_login_guard())

    if not args.url or not args.output_path:
        parser.error("url and output_path are required (omit them only with --self-test)")

    # Every capture validates its own sign-in guard first, silently, and refuses
    # to run if it is dead. On 2026-09-24 that guard had a hole -- it anchored on
    # headings STARTING with "sign in", and AWS's expired-session page is headed
    # "Amazon Web Services Sign In" -- so a sign-in screen passed every check and
    # was saved as a screenshot of an EventBridge bus. The guard existed because
    # of the same failure on Week 15. A rule nobody has watched fail is not a rule.
    if self_test_quiet():
        sys.exit("ABORTING: the sign-in guard does not work. Run --self-test.")

    capture(args.url, args.output_path, args.wait_selector, args.wait_ms, args.headed, args.login_wait_seconds,
            args.height, args.click_text, args.click_wait_ms, args.allow_unresolved_account, cdp_port=args.cdp,
            scroll_to=args.scroll_to, load_session=args.load_session)
