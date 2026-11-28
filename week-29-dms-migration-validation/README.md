# Week 29 — The Migration That Said It Was Done

**What you build:** a MySQL source and a PostgreSQL target in the sandbox
account, an AWS DMS task that migrates between them with validation switched
on, and a writer that keeps changing the source while the load runs — then you
measure whether the target agrees.

| | |
|---|---|
| **Cost** | **$0.1525 measured** (DMS $0.0744, RDS $0.0781) |
| **Provisioning** | Terraform ≥ 1.10, HCP workspace `week-29-dev`, sandbox account |
| **Region** | us-east-1 |

> **Status:** built, measured and destroyed 2026-11-26.

A migration tool reports rows moved. It does not report whether those rows
still mean the same thing. This lab seeds values that are legal MySQL with no
PostgreSQL equivalent, writes more rows during the load, and then asks the
target what it actually holds.

**Measured, both halves.** Without a type rule on the `BIGINT UNSIGNED`
column, the task reported full load progress **100%** with **0 rows loaded**,
table state `Table error`, validation state `Pending validation`, and **0 rows
in the target**. With the rule, **6,020** source rows produced **6,020** target
rows — 4,020 by the full load, 2,000 by CDC — validation state `Validated`,
**0** mismatches.

The reason is in neither place you would look first. The DMS log says only
*"Command failed to load data … Please check target database logs"*. The
target's own PostgreSQL log says
*`value "18446744073709551615" is out of range for type bigint`*.

---

## 1. Prerequisites

- An AWS account with permission to create RDS and DMS resources.
- Terraform ≥ 1.10 and an HCP Terraform workspace with AWS dynamic
  credentials (`TFC_AWS_PROVIDER_AUTH`, `TFC_AWS_RUN_ROLE_ARN`), with the run
  role pointing at the **sandbox** account.
- A default VPC with subnets in at least two AZs.
- Python 3.11 with `boto3` for the measurement scripts.

**Check:** `aws dms describe-orderable-replication-instances --region
us-east-1 --query "OrderableReplicationInstances[?ReplicationInstanceClass=='dms.t3.micro']"`
returns a row. A class that appears in the price list is not necessarily
orderable — `dms.t3.micro` is priced in some regions where this call returns
nothing.

## 2. Source files

| File | What it is |
|---|---|
| `terraform/environments/dev/main.tf` | Both databases, the DMS instance, endpoints, task and the two service roles |
| `src/writer/handler.py` | Seeds the awkward rows, churns during the load, reads the target |
| `scripts/build_package.sh` | Builds the Lambda zip with Linux `pymysql` and `pg8000` wheels |
| `scripts/run_migration.py` | The measurement: seed, start, write during the load, then validate |
| `scripts/show_migration.py` | Prints a recorded result without re-running anything |
| `scripts/reproduce_mapping_failure.py` | Runs the same load without the type rule, and restores it afterwards |
| `scripts/cleanup.sh` | Destroys the stack and verifies against the API |

## 3. Build the package

```bash
bash scripts/build_package.sh
```

`pg8000` rather than `psycopg2`: it is pure Python, so there is no platform
wheel to match against the Lambda runtime.

**Check:** `terraform/environments/dev/writer.zip` exists and contains
`handler.py`, `pymysql/` and `pg8000/`.

## 4. Deploy

```bash
cd terraform/environments/dev
terraform init
terraform apply
```

Twenty-eight resources. Two things in here are not obvious:

- **The two DMS service roles must be named exactly** `dms-vpc-role` and
  `dms-cloudwatch-logs-role`. The console creates them silently the first time
  you use DMS in an account; Terraform does not, and DMS accepts no
  substitute. Both are declared here with an `aws:SourceAccount` condition.
- **The endpoints do not take the same SSL settings.** The MySQL source
  rejects `ssl_mode = "require"` outright and wants `verify-ca` with the RDS
  CA bundle imported as an `aws_dms_certificate`. The PostgreSQL target
  accepts `require` on its own.

**Check:** both endpoints report a successful connection test
(figure `03-endpoints-connected.png`), and
`aws dms describe-replication-tasks --query 'ReplicationTasks[].Status'`
reports `ready`.

## 5. Run the migration

```bash
python scripts/run_migration.py
```

It seeds the source, starts the task, writes 2,000 rows **while the load is
running**, waits for validation to settle, and records the result to
`results/migration.json`.

Two guards worth knowing about, because both exist to stop a wrong number
being published:

- It refuses to print a verdict while any table is still pending validation.
  A count read mid-validation is not a result.
- It does not believe the task's counters until they have been seen to reset.
  A reload leaves the **previous** run's statistics in place for a few
  seconds, `FullLoadProgressPercent` at 100 among them.

**Check:** the script prints `validation state Validated` and writes
`results/migration.json`. If it prints `TABLE ERROR`, the load failed and
validation never ran — go and read the *target database's* log, not the DMS
log.

## 6. Reproduce the failure

```bash
python scripts/reproduce_mapping_failure.py
```

Drops the transformation rule, reloads, records `results/migration_before.json`,
then puts the rule back. This is what produces the left column of the
comparison: a task reporting 100% complete over an empty table.

**Check:** `results/migration_before.json` shows
`"full_load_progress_percent": 100` beside `"target_rows": 0` and
`"TableState": "Table error"`.

After it restores the rule, return the target to a good state with
`python scripts/run_migration.py` — the task must be stopped first, since the
script refuses to start a running task.

## 7. Cleanup

```bash
bash scripts/cleanup.sh
```

Set `LAB_ACCOUNT_ID` to the sandbox account so the verification refuses to run
against the wrong one.

Lambda leaves its VPC network interfaces behind for a few minutes after the
function is deleted, and they hold the security group open, so the destroy
sits on that last resource for a while. Nothing is charged for either.

**Check:** `Teardown verified.` Anything else, including
`TEARDOWN NOT VERIFIED`, means the check could not establish the answer —
which is not the same as the resources being gone.

---

## Cost

**Measured: $0.1525** for 26 and 27 Nov UTC, the days the lab ran.
<!-- COST_MEASURED_ON: 2026-11-28 COST_STABLE_OVER: 11h -->
Read 2026-11-28 at 03:50 UTC and again at 14:48 UTC, with the DMS and RDS
lines identical in both.

| Line | Cost |
|---|---|
| AWS DMS, one `dms.t3.micro` | $0.0744 |
| Amazon RDS, two `db.t4g.micro` and storage | $0.0781 |

The stack ran about two and a half hours, so the whole experiment cost less
than a bus fare. Validation is not a line item: it runs on the replication
instance you are already paying for, and its cost shows up as load on the
two databases rather than as a charge of its own.

**Read it by account, and know what else is in the account.** The sandbox is
meant to hold only lab work, so filtering Cost Explorer by `LINKED_ACCOUNT`
should give the week's spend without deciding which service lines belong to
it. A pre-existing `projectebs-config` bucket from August also sits there and
contributed $0.0001 of S3 requests, which is nothing today and is still an
assumption that has stopped being true.

## What is different in production

- **Validation costs query load on both databases.** It reads every row from
  each side. On a production-sized source that is a real impact, which is
  why AWS lets you split it into a validation-only task on its own
  replication instance.
- **A table without a primary key is never validated.** It reports
  `No primary key` rather than failing, so a schema with heap tables has
  silent gaps in its coverage.
- **DMS stops validating after 10,000 failures.** Past that, the failure
  table is a sample, not an inventory.
- **`dms.t3.micro` is a lab size.** The replication instance has to hold
  cached changes for the whole duration of the full load; size it against
  your change rate, not your table count.
- **One type rule is not a schema review.** This lab fixed the one column it
  deliberately broke. A real migration needs the type mapping checked
  column by column before the first load, which is what a premigration
  assessment is for.

## Troubleshooting

**`Start Type : START_REPLICATION, valid only for tasks running for the first
time`.** The start type describes whether the task has ever run, not what you
want it to do. Use `start-replication` when the status is `ready`, and
`reload-target` when it has run before and the whole table needs loading
again.

**The task reports 100% and the target is empty.** The table is in
`Table error`: the load failed, so validation never ran and the failure count
stays at zero permanently. Read the table state before the failure count.

**`relation "awsdms_control.awsdms_validation_failures_v1" does not exist`.**
The control table is created during validation, and its schema is a task
setting rather than a fixed name. Read it from `information_schema` instead
of assuming `awsdms_control`; an absent table means no failures have been
recorded, which is a result and not an error.

**`SSL mode 'require' is not supported`** on the MySQL endpoint. Use
`verify-ca` with the RDS CA bundle. The same setting works unaided on the
PostgreSQL endpoint.

## References

- [AWS DMS data validation](https://docs.aws.amazon.com/dms/latest/userguide/CHAP_Validating.html)
- [StartReplicationTask](https://docs.aws.amazon.com/dms/latest/APIReference/API_StartReplicationTask.html)
- [Transformation rules and actions](https://docs.aws.amazon.com/dms/latest/userguide/CHAP_Tasks.CustomizingTasks.TableMapping.SelectionTransformation.Transformations.html)
