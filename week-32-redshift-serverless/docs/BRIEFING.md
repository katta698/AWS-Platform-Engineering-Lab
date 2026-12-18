# Week 32 briefing — Self-service analytics without copies

**Status:** awaiting sign-off. Nothing deployed.
**Account:** `ent-wkld-dev-sandbox` · **Region:** us-east-1 · **Backend:** HCP Terraform

## 1. The business problem

A ticketing company sells events through a marketplace. Finance and the
analytics team want to know which events and sellers actually make money.

Today every question is a ticket for the platform team: run a query, export a
CSV, email it. The data ends up on laptops, the answers are a day late, and
nobody can audit who saw what.

**The ask:** let analysts answer their own questions, over three years of
sales, without copying data out and without a bill anyone can run away with.

## 2. Why Redshift

A normal database handles one order at a time. These questions scan every
sale ever made. Redshift is built for that shape of question, and Serverless
means nothing runs — and nothing bills — between questions.

## 3. The insights the lab actually produces

Real answers from the data, not "hello world":

| Question | What it shows |
|---|---|
| Top 10 events by revenue | Where the money concentrates |
| Revenue in the top 0.1% of events | Whether a handful of events carry the business |
| Top buyers by volume | Who the repeat customers are |
| Sales by month | Seasonality, and when to staff up |

## 4. Workflow

1. Terraform (HCP) creates the namespace, workgroup, spend cap and IAM role.
2. Load 3 tables from AWS's public sales dataset in S3 — no data leaves AWS.
3. Analysts query in Query Editor v2 in the browser. No client, no copies.
4. Answer the four questions above.
5. Measure: does billing really stop when idle?
6. Prove the spend cap stops a runaway query.
7. Tear down, read the bill twice.

## 5. How we guarantee it costs nothing

Five layers, not one. Layer 1 is the budget; the rest exist because a single
control that fails silently is how surprise bills happen.

| Layer | What it does |
|---|---|
| $300 free trial, 90 days | Confirmed available in this account 2026-12-17 |
| Base capacity 8 RPU, set deliberately | $3/hr instead of the $48/hr the console offers |
| Max RPU-hours usage limit, action = deactivate | Hard stop. Set at creation, not after |
| AWS Budget at $1 with an alert | Independent of Redshift's own control |
| Same-day teardown, verified in console | Nothing survives the week |

**Honest limit:** this bounds and verifies the spend; it is not a promise of a
literal $0.00 line. The bill gets read twice and published either way.

## 6. Security

- **No data copies.** Analysts query in the browser; nothing lands on a laptop.
- **No public endpoint.** Workgroup is not publicly accessible.
- **Encrypted** with KMS; the namespace's key is stated, not assumed.
- **An IAM role scoped to one S3 prefix**, not a wildcard, for the load.
- **Federated sign-in** to Query Editor v2 — no database passwords.
- **CloudTrail + Redshift audit logging** on, so "who queried what" is answerable.

## 7. Deployment

Terraform through HCP Terraform, as every week except 31.

HCP was suspended 2026-12-09 (HCSEC-2026-64) and **fully restored 2026-12-15**.
Status page still shows the incident open for monitoring. On restoration
HashiCorp **disabled auto-apply on every workspace**, so it must be re-enabled
by hand before the first run. The OIDC trust role should be reviewed before
that first run, not after.

Resources: namespace, workgroup, usage limit, IAM role, S3 read policy, budget.

## 8. Screenshots — the ones that carry the post

Minimal captions. Each shows one thing a reader needs.

| # | Shot | Why it matters |
|---|---|---|
| 01 | HCP run succeeded | Deployed as code, not by hand |
| 02 | HCP variables | Where the config lives |
| 03 | Free trial offer in the console | The budget is real |
| 04 | The form as it opens: **no capacity number at all** | The real trap |
| 04b | **"The default value is 128 RPUs"** once you pick Base capacity | $48/hr, stated by AWS |
| 05 | Base capacity set to 8 | The fix |
| 06 | Max RPU-hours limit form | The ceiling, being set |
| 07 | Usage limit in place | Proof it saved |
| 08 | Query Editor v2 with data loaded | The analyst's actual view |
| 09 | **Top events by revenue** | The business answer |
| 10 | **Revenue concentration** | The insight worth the week |
| 11 | RPU capacity graph, flat while idle | Idle really is free |
| 12 | Cap stopping a runaway query | The control working |
| 13 | Cost read from the bill | What it actually cost |
| 14 | Console after teardown | Nothing left running |

## 9. Business value, in one line

An analyst answers a revenue question in a browser in seconds, over data that
never leaves AWS, on a warehouse that cannot bill more than its cap and costs
nothing while nobody is asking.

## 9a. Corrected against the console, 2026-12-17

The briefing predicted the create-workgroup form would default to 128 RPU. It
does not, and the truth is a better finding.

The form opens on **Price-performance target** -- an AI-scaling slider set to
Balanced -- with **no capacity number anywhere on the screen**. Below it,
**Max capacity** is labelled *optional* and left empty. Only when you select
**Base capacity** does a number appear, and the console states it plainly:
*"The default value is 128 RPUs."*

So the trap is not a high number shown to you. It is that the default path
shows you no number at all, and the limit that would bound it is optional and
blank. Both screens are captured as 04 and 04b, before anything was changed.

## 10. Known risk

The Cost Explorer console graph returned Access denied on 2026-12-17 while the
same data read fine through the API. Week 31 lost its cost figure to this.
Find a console view that works BEFORE teardown.
