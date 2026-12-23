# Week 33 — A Column Filter That Does Nothing

**What you build:** a Lake Formation data lake where an analyst may see only
their own region's people and never salaries — then one extra permission that
turns both restrictions off without changing the filter, the grant, or
anything you would see while auditing.

| | |
|---|---|
| **Cost** | **$0.0007** (Athena $0.0004, S3 $0.0003; Lake Formation and Glue both $0.00) |
| **Provisioning** | Terraform ≥ 1.10 via HCP Terraform, sandbox account |
| **Region** | us-east-1 |

> **Status:** built, measured and destroyed 2026-12-22.

**Measured.** Same principal, same query, one permission apart:

| | Columns returned | Rows returned |
|---|---|---|
| With the filter | id, full_name, region, email | **2** (emea) |
| After granting `INSERT` | **+ salary** | **6** (all regions) |

The filter was still there afterwards. So was the grant. Nothing in the
configuration showed that it had stopped applying.

---

## 1. Prerequisites

- An account where Lake Formation is unused, or where you accept becoming a
  data lake administrator.
- Terraform ≥ 1.10 and an HCP Terraform workspace.
- Athena engine v3 — cell-level security needs it outside a short region list.

**Check:** `aws lakeformation get-data-lake-settings` returns an empty
`DataLakeAdmins` list before you start, and the Lake Formation console shows
its "Welcome" dialog.

## 2. Source files

| File | What it is |
|---|---|
| `terraform/environments/dev/main.tf` | Lake, catalogue, filter, restricted role, Athena workgroup |
| `results/filter-bypass.json` | Every measurement as recorded |
| `docs/FIGURE_PLAN.md` | The figures, and the one retired with a reason |

## 3. Deploy

```bash
cd terraform/environments/dev
terraform init
terraform plan -out=week33.tfplan
terraform apply week33.tfplan
```

Fifteen resources. Two lines decide whether any of it means anything:

```hcl
resource "aws_lakeformation_data_lake_settings" "this" {
  admins = [...]
  create_database_default_permissions { permissions = [] ; principal = "IAM_ALLOWED_PRINCIPALS" }
  create_table_default_permissions    { permissions = [] ; principal = "IAM_ALLOWED_PRINCIPALS" }
}
```

**Lake Formation enforces nothing by default.** It grants `Super` to the
pseudo-group `IAMAllowedPrincipals` on every Data Catalog resource, so IAM
alone still decides access. Clearing those two default-permission lists is
what switches real enforcement on. Skip it and every filter below is
decoration that tests green.

**Check:** figure `03-lf-admin-settings.png` — administrators listed, and the
compatibility alert about `IAMAllowedPrincipals` visible.

## 4. Register the location

Until the bucket is registered, Lake Formation has no say over the data
underneath the table — only over its metadata.

**Check:** figure `04-s3-location-registered.png` shows **Permission mode:
Lake Formation**, not "IAM only".

## 5. The filter

Exclude one column, restrict the rows. Together that is cell-level security.

```hcl
column_wildcard { excluded_column_names = ["salary"] }
row_filter      { filter_expression     = "region='emea'" }
```

**Check:** figure `06-data-filter.png`. The console states both halves:
"Exclude columns" with `salary` listed, and "Row filter expression:
`region='emea'`".

## 6. Query as the restricted principal

```bash
aws sts assume-role --role-arn <analyst-role> --role-session-name hr
aws athena start-query-execution --work-group week33 \
  --query-string "SELECT * FROM week33_people.employees;"
```

**Check:** figure `08-query-restricted-ok.png` — four columns, two rows. Note
that `SELECT *` does not merely blank the salary column; the column is not
returned at all.

## 7. Break it with a permission about writing

```bash
aws lakeformation grant-permissions \
  --principal DataLakePrincipalIdentifier=<analyst-role> \
  --resource '{"Table":{"DatabaseName":"week33_people","Name":"employees"}}' \
  --permissions INSERT
```

Run the **identical** query again.

**Check:** figure `10-filter-no-effect.png` — six rows, and a salary column.

AWS documents this: *"For a principal with the `ALTER`, `DROP`, `DELETE`, or
`INSERT` permission on a table, if you grant the `SELECT` permission with
column filtering, it has no effect."* And separately: *"For a principal with
the `INSERT`, `DELETE`, or `ALL` permission on a table, row filtering has no
effect."*

> Revoking `INSERT` restores the filter immediately. The bypass is evaluated
> per query, so nothing persists for an audit to find later.

## 8. The guard that fires, and the one that does not

AWS also documents a refusal: *"A principal with the `SELECT` permission on a
subset of columns in a table can't be granted the `ALTER`, `DROP`, `DELETE`,
or `INSERT` permission on that table."*

Both directions were tried:

| Attempt | Result |
|---|---|
| Grant `INSERT` to a principal holding SELECT on a **data cells filter** | **Accepted silently** |
| Grant SELECT with **simple column filtering** to a principal holding `INSERT` | **Refused** — `InvalidInputException: Permissions modification is invalid.` |

The guard exists. It protects the older, simpler mechanism. It does not
protect data cells filters, which are the only way to get row and cell
security.

## 9. Cleanup

```bash
python ../../scripts/check_figures_before_destroy.py week-33-lake-formation
terraform -chdir=terraform/environments/dev plan -destroy -out=destroy33.tfplan
terraform -chdir=terraform/environments/dev apply destroy33.tfplan
```

**`terraform destroy` will not finish on its own.** Two failures, both real:

1. `InvalidInputException: Cell Filter not found` revoking the SELECT grant —
   the grant had already gone while the filter still existed. Remove the stale
   resource from state and continue.
2. `Must manually delete service-linked role to deregister last S3 location.`
   Lake Formation will not release its last registered location while
   `AWSServiceRoleForLakeFormationDataAccess` exists, and Terraform does not
   delete it:

```bash
aws iam delete-service-linked-role --role-name AWSServiceRoleForLakeFormationDataAccess
```

Then re-run the destroy.

**Check:** figure `13-destroyed.png` — `Databases (0)` and the "Welcome to
Lake Formation" dialog back on screen. Zero registered locations, zero
administrators.

## Cost

**$0.0007**, read from Cost Explorer twice on 2026-12-23 for usage on
2026-12-22.

| Line | Cost | What it was |
|---|---|---|
| `DataScannedInTB` | $0.0004 | Athena, every query in the lab |
| S3 requests and storage | $0.0003 | Six rows of CSV, and Athena's output |
| AWS Lake Formation | **$0.00** | Permissions are free |
| AWS Glue | **$0.00** | 160 catalogue requests, inside the free million |

The largest line on the account that day was $0.0100 of Cost Explorer API
calls — reading the bill cost fourteen times more than running the lab.

Lake Formation charges nothing for permissions. Glue's Data Catalog is free
for the first million objects and million requests. Athena is $5/TB with a
10 MB minimum per query, and DDL and failed queries are free. No crawler was
used: the schema was known, and a crawler bills a DPU-minute to rediscover
what you already wrote.

## What is different in production

- **Audit the pairing, not the filter.** A filter alone proves nothing. The
  question is whether any principal holding it also holds `INSERT`, `ALTER`,
  `DELETE` or `ALL` on the same table.
- **Grant writes to a different principal.** The cleanest fix is that nobody
  who reads filtered data also writes to that table.
- **There is no combined view.** `list-permissions` on the table and on the
  filter return different rows. Build the join yourself, or nobody has it.
- **Lake Formation is account-level.** Appointing administrators and
  registering locations changes the account, not just your stack.

## Troubleshooting

**Grants fail with `Insufficient Glue permissions to access table`.** You are
not a data lake administrator. Only administrators can grant.

**The filter seems to do nothing from the start.** Check that
`IAMAllowedPrincipals` default permissions were cleared. If they were not,
IAM is still deciding access and Lake Formation is advisory.

**The console shows "Welcome to Lake Formation" unexpectedly.** There are no
administrators. That is also what a correct teardown looks like.

## References

- [Data filtering and cell-level security](https://docs.aws.amazon.com/lake-formation/latest/dg/data-filtering.html)
  — what a data filter is, and that filters apply only to `SELECT`
- [Data filtering limitations](https://docs.aws.amazon.com/lake-formation/latest/dg/data-filtering-notes.html)
  — the two sentences this lab measured
- [AWS Lake Formation pricing](https://aws.amazon.com/lake-formation/pricing/)
  — no charge for permissions; you pay the integrated services
- [Amazon Athena pricing](https://aws.amazon.com/athena/pricing/)
  — $5/TB, 10 MB minimum per query, DDL and failed queries free
