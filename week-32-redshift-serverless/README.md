# Week 32 — Self-Service Analytics Without Copies

**What you build:** a Redshift Serverless warehouse an analyst queries in a
browser, reading 172,455 sales rows that never leave S3, behind a daily spend
ceiling that was deliberately breached to prove it works.

| | |
|---|---|
| **Cost** | **$0** — drawn from the $300 / 90-day Redshift Serverless trial. Metered usage was 1.47 RPU-hours, about $0.55 |
| **Provisioning** | Terraform ≥ 1.10 via HCP Terraform, sandbox account |
| **Region** | us-east-1 |

> **Status:** built, measured and destroyed 2026-12-17.

**Measured.**

| Question | Answer |
|---|---|
| Is idle really free? | **Yes.** 54 of 60 five-minute buckets at exactly 0 RPUs |
| Does the bill match the work? | **No.** 5,280 RPU-seconds charged against 413 used — **12.8×** |
| Does the spend cap stop anything? | **Yes.** `ERROR: Query reached usage limit`, in 0 seconds |
| Does status reflect reality? | **No.** The workgroup still reported `AVAILABLE` |

---

## 1. Prerequisites

- An account that has never used Redshift Serverless, for the **$300 credit**.
- A VPC with **three subnets in three Availability Zones** and three free IP
  addresses. Redshift Serverless refuses to create a workgroup without them.
- Terraform ≥ 1.10 and an HCP Terraform workspace.

**Check:** the Redshift console shows a **Try Redshift Serverless free trial**
button. If it is missing, the credit is spent and this lab costs real money.

## 2. Source files

| File | What it is |
|---|---|
| `terraform/environments/dev/main.tf` | Namespace, workgroup, usage limit, IAM role, security group, budget |
| `terraform/environments/dev/variables.tf` | Capacity validation that refuses more than 16 base RPUs |
| `sql/*.sql` | The queries, exactly as run |
| `results/*.json` | Every measurement as recorded |
| `docs/FIGURE_PLAN.md` | The figures, and the two retired with reasons |

## 3. Deploy

```bash
cd terraform/environments/dev
terraform init
terraform plan -out=week32.tfplan
terraform apply week32.tfplan
```

Seven resources. The plan is saved and applied as an artefact rather than
approved blind.

Two choices are deliberate:

- **8 RPUs, not the console default of 128.** At $0.375 per RPU-hour the
  default is $48/hour while querying; 8 is $3. `variables.tf` refuses anything
  above 16 with an error, so the default cannot creep back through a tfvars
  edit.
- **`manage_admin_password = true`.** The admin credential is generated into
  Secrets Manager and never enters Terraform state.

**Check:** `get-workgroup` reports `baseCapacity: 8` and
`publiclyAccessible: false`.

## 4. Set the ceiling before anyone is let in

The usage limit is created by Terraform, not added afterwards:

```hcl
resource "aws_redshiftserverless_usage_limit" "daily_rpu_hours" {
  usage_type    = "serverless-compute"
  amount        = 2            # RPU-hours per day
  period        = "daily"
  breach_action = "deactivate" # the console calls this "Turn off user queries"
}
```

**No SCP can do this job.** Redshift Serverless defines no IAM condition key
for RPUs or base capacity — only tags and resource identifiers. A policy
denying "capacity above 8" saves without error and never fires. See
`governance/README.md`.

**Check:** figure `06-usage-limit.png`.

## 5. Load the data

Three tables from the AWS public sample dataset, copied with
`IAM_ROLE default`. The role can read one prefix of one bucket and nothing
else, and its `ListBucket` is conditioned on that same prefix.

**Check:** 172,455 sales rows, 8,797 events, 49,989 users.

## 6. Answer the business question

**Redshift → Query editor v2 → the workgroup → database `sales`.**

Connect as **Federated user**. The editor mints a temporary password, so no
database credential is typed or stored. Change the database from the default
`dev` to `sales`.

Run `sql/top-events.sql`, then `sql/revenue-concentration.sql`.

**Check:** figures `09-top-events-revenue.png` and
`10-revenue-concentration.png`. The top decile of events carries 21.5% of
revenue and the bottom still carries 1.8% — a long tail, not a hit business.

> The same query ran in 25,991 ms and then 8 ms. The second came from the
> result cache. Time a repeated query and you are timing the cache, not the
> warehouse.

## 7. Measure whether idle is free

Query `sys_serverless_usage` for `charged_seconds` and `compute_seconds` per
interval. Run it as the **namespace admin**, not the Data API's temporary
user, which is not a superuser: pass `--secret-arn` with the namespace's
`adminPasswordSecretArn`.

**Check:** `results/idle-billing.json`. Gaps of 44, 47 and 70 minutes produce
**no billed interval at all** — not a zero row, no row. Every billed minute
charges 480 RPU-seconds, which is 8 RPUs for a full minute, however little
work was done.

## 8. Prove the ceiling stops something

Run queries in separate minutes until the daily 2 RPU-hour limit is crossed.
Do this **last**: a deactivated workgroup cannot answer anything else.

**Check:** figure `12-limit-stops-it.png` — `ERROR: Query reached usage limit`.

Three things worth knowing about that refusal:

- `get-workgroup` still reports **`AVAILABLE`**.
- `select 1` still succeeds; the block applies to queries that use compute.
- `sys_serverless_usage` becomes unreadable — the table that tells you how
  much you have spent disappears exactly when you want it.

## 9. Cleanup

Run `scripts/check_figures_before_destroy.py` first, then plan and apply the
destroy as a saved artefact.

Delete the workgroup first, then the namespace. A namespace left behind holds
managed storage and bills for it.

**Check:** namespaces, workgroups, recovery points and usage limits all return
zero. Recovery points linger for a few minutes after the namespace goes, so
re-check rather than assuming.

## Cost

**$0 in cash.** Metered usage was 1.47 RPU-hours, about $0.55, taken from the
$300 trial credit. Storage was 74 MB for an afternoon.

- A workgroup at the console default of 128 RPUs would have charged **16×** as
  much for the same queries.
- The express path, with Max capacity left empty, scales to **512 RPUs** —
  $192 an hour while a query runs.

## What is different in production

- **Do not use `deactivate`.** It stops everyone and removes the usage table
  you need to diagnose it. Use `emit-metric` and alarm on it.
- **Enhanced VPC routing is off here.** Turn it on with an S3 gateway endpoint
  so the load never traverses the internet.
- **Serverless rewards bursts and punishes trickles.** Ten small queries
  arriving minutes apart cost ten full minutes of the whole warehouse.
- **Tag the workgroup for cost allocation.** Usage is attributable per
  workgroup only if you can group by it.

## Troubleshooting

**`permission denied for relation sys_serverless_usage`.** The Data API's
temporary user is not a superuser. Connect with `--secret-arn`.

**Console screenshots show the wrong account.** The capture tooling mints its
own console session from whatever credentials the CLI holds. Export the
sandbox credentials before capturing.

**The workgroup will not create.** Check the VPC has three subnets in three
Availability Zones.

## References

- [Compute capacity for Amazon Redshift Serverless](https://docs.aws.amazon.com/redshift/latest/mgmt/serverless-capacity.html)
  — the 128 RPU default, the 4–512 range, and that usage limits are always enforced
- [Express configuration capacity and billing](https://docs.aws.amazon.com/redshift/latest/mgmt/serverless-express-capacity-billing.html)
  — the fixed 64 RPUs, the scale to 512, and nothing billed while idle
- [Amazon Redshift pricing](https://aws.amazon.com/redshift/pricing/)
  — $0.375 per RPU-hour and the 60-second minimum
- [Condition keys for Amazon Redshift Serverless](https://docs.aws.amazon.com/service-authorization/latest/reference/list_amazonredshiftserverless.html)
  — why no SCP can cap capacity
