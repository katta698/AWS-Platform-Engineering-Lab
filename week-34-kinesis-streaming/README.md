# Week 34 — The Pipeline That Fails Every Record and Stays Green

**What you build:** a streaming pipeline (Kinesis, Firehose, Lambda, S3) whose
transform you can switch to fail every record. Then you look at what the
pipeline reports while it is failing, and build the alarm that catches it.

| | |
|---|---|
| **Cost** | Not read from the bill yet. Estimate: $0.015 an hour for the stream at list price, plus cents |
| **Provisioning** | Terraform ≥ 1.10 via HCP Terraform, sandbox account |
| **Region** | us-east-1 |

> **Status:** built, measured and destroyed 2027-01-02. The billed cost is still
> to be read.

**Measured** across eight batches of 2,000 records, three of them sent while
the transform was failing:

| What Firehose reported | Value | What it means |
|---|---|---|
| `DataReadFromKinesisStream.Records` | 16,000 | Everything sent was read |
| `DeliveryToS3.Records` | **16,000** | Includes the 6,000 records that failed |
| `SucceedProcessing.Records` | **10,000** | What the transform really processed |
| `DeliveryToS3.Success` | 1.0 throughout | Counts S3 writes, including failure files |
| `ExecuteProcessing.Success` | 1.0 throughout | Counts invocations, not records |
| `FailedValidation.Records` | 0 | Did not count these failures |
| Firehose error log | 0 entries | Enabled, and empty |

The 6,000 records were not lost. Firehose wrote them to `processing-failed/` in
the same bucket. No metric or log entry pointed there.

Evidence: [`results/what-reported-the-failure.json`](results/what-reported-the-failure.json)

---

## 1. Prerequisites

- An AWS account you can leave a Kinesis shard running in. Kinesis Data Streams
  has no free tier.
- Terraform ≥ 1.10 and an HCP Terraform workspace. Change `organization` and
  the workspace name in `main.tf` to your own.
- AWS CLI v2, and Python 3 with `boto3` for the producer.
- Lake Formation not blocking new tables in the account.

**Check:** this prints `ALL`. If it prints `None`, see Troubleshooting first.

```bash
aws lakeformation get-data-lake-settings \
  --query 'DataLakeSettings.CreateTableDefaultPermissions[0].Permissions[0]' --output text
```

## 2. Source files

| File | What it is |
|---|---|
| `terraform/environments/dev/main.tf` | Stream, delivery stream, transform, bucket, alarm, table, workgroup |
| `src/transform/handler.py` | The transform. `TRANSFORM_MODE` switches it between `ok` and `fail` |
| `scripts/build_package.sh` | Copies the transform where a remote HCP run can see it |
| `scripts/produce.py` | Sends an exact number of records of an exact size |
| `results/` | Every measurement as recorded |
| `docs/FIGURE_PLAN.md` | The figures and what each one shows |

## 3. Deploy

```bash
bash scripts/build_package.sh
cd terraform/environments/dev
terraform init
terraform plan -out=week34.tfplan
terraform apply week34.tfplan
```

Run the build script first. A remote HCP run uploads only the root module
directory, so it cannot reach `src/` above it.

Two settings in the delivery stream decide where records go:

```hcl
prefix              = "delivered/"
error_output_prefix = "processing-failed/"
```

Both are in the same bucket. The Athena table points at `delivered/` only.

**Check:** figure `03-stream-provisioned.png` shows one provisioned shard.
Figure `04-firehose-source-dest.png` shows the stream as source, S3 as
destination and the transform enabled.

## 4. Run it

### 4a. Send a healthy batch

From the week's folder:

```bash
python scripts/produce.py --records 2000 --size 800
```

Wait about two minutes for Firehose to write its buffer.

**Check:** figure `06-delivered-objects.png` shows objects under `delivered/`.

### 4b. Count the rows

Open Athena, choose the `week34` workgroup, and run:

```sql
SELECT count(*) AS rows_visible, max(emitted_at) AS newest_event
FROM week34_events.events
```

**Check:** figure `07-athena-rows-before.png`. Write both values down.

### 4c. Break the transform

In the Lambda console open `week34-transform`, then **Configuration**,
**Environment variables**, **Edit**. Set `TRANSFORM_MODE` to `fail` and save.

The function still runs without an error. It returns `ProcessingFailed` for
each record instead of `Ok`.

**Check:** figure `08-transform-mode-fail.png`.

### 4d. Send the same batch again

Run the producer again, wait about three minutes, and repeat the query from 4b.

**Check:** figure `12-athena-rows-after.png` shows the same count and the same
newest event.

### 4e. Put it back

Set `TRANSFORM_MODE` to `ok` and save.

## 5. Validation

**The pipeline looks healthy.** Figure `09-metrics-green.png` shows both
Success metrics at 1.0 during the first failing batch. Figure
`10-stream-active.png` shows the delivery stream as Active while the transform
was still set to fail.

**The records are in the failure folder.** Figure `11-processing-failed.png`.
AWS documents this: *"If a data transformation fails, the unsuccessfully
processed records are delivered to your S3 bucket in the `processing-failed`
folder."* AWS describes each entry's `rawData` field as *"The base64-encoded
record data."*

**The analyst sees nothing wrong.** The same query, before and after the last
failing batch:

| | Before | After |
|---|---|---|
| Rows visible | 10,000 | 10,000 |
| Newest event | 06:20:50 UTC | 06:20:50 UTC |
| Files in `delivered/` | 11 | 11 |
| Files in `processing-failed/` | 6 | 10 |

Evidence: [`results/athena-before-after.json`](results/athena-before-after.json)

**The alarm fires.** Figure `13-alarm-firing.png`. S3 reports each new object to
EventBridge, a rule matches the `processing-failed/` prefix, and a CloudWatch
alarm watches the rule's `MatchedEvents`.

| Batch sent | Alarm |
|---|---|
| 06:16 and 06:20 UTC, healthy, each processed across two minutes | Stayed OK |
| 06:25 UTC, failing | Fired 78 seconds after the send |
| 11:28 UTC, failing | Fired 68 seconds after the send |

Each time it returned to OK by itself 7 to 8 minutes later.

Evidence: [`results/alarm-prefix-test.json`](results/alarm-prefix-test.json) and
[`results/alarm-last-failing-batch.json`](results/alarm-last-failing-batch.json)

### The alarm that did not work

The first version subtracted `SucceedProcessing.Records` from
`DataReadFromKinesisStream.Records`. It caught the failure. It also fired on
two out of two healthy batches sent late in a minute: 402 records were read in
one minute and processed in the next, so for that minute they looked missing.

Evidence: [`results/alarm-healthy-boundary-test.json`](results/alarm-healthy-boundary-test.json)

The history strip in figure 13 shows firings from both versions.

### What this does not show

- The alarm counts files, not records. It says something failed, not how much.
- AWS delivers these metrics *"on a best-effort basis"*, so a datapoint can be
  late or missing.
- Only one kind of failure was tested: every record marked `ProcessingFailed`.
  Timeouts, throttling and crashes were not tested.
- Recovering the records from `rawData`, or re-reading them from the stream,
  was not tested.

## 6. Cleanup

From the repo root:

```bash
python scripts/check_figures_before_destroy.py week-34-kinesis-streaming
cd week-34-kinesis-streaming/terraform/environments/dev
terraform plan -destroy -out=destroy34.tfplan
terraform apply destroy34.tfplan
```

Both buckets have `force_destroy` set, so they are deleted with their contents.

**Check:** none of these list anything named `week34`.

```bash
aws kinesis list-streams --query StreamNames
aws firehose list-delivery-streams --query DeliveryStreamNames
aws glue get-databases --query 'DatabaseList[].Name'
```

Run 2027-01-02: 22 resources destroyed. A check of ten services afterwards found
nothing named `week34`. Figure `15-destroyed.png` shows the empty stream list.

Evidence: [`results/teardown.json`](results/teardown.json)

## Cost

Not read from the bill yet. These are list prices, checked 2027-01-02:

| Line | List price | This lab |
|---|---|---|
| Kinesis shard | $0.015 an hour | $0.36 a day while it runs, used or idle |
| Firehose ingestion | $0.029 per GB, each record rounded up to 5 KB | 16,000 records should bill as about 0.08 GB |

**The rounding matters at scale.** These records are 800 bytes and should bill
as 5,120, which is 6.4 times their size. That is arithmetic from AWS's
published rule. It has not been confirmed against the bill.

## What is different in production

- **Send the alarm somewhere.** This one changes state and notifies nobody. Add
  an SNS topic as the alarm action.
- **Measure the size of the failure separately.** Comparing records read with
  records processed over a longer window, such as an hour, would say how much
  failed. That was not tested here.
- **Plan the replay before you need it.** The stream keeps records for 24 hours
  by default. Decide who re-reads them, and how duplicates are handled.
- **Batch small records before sending them.** That reduces the 5 KB rounding.
- **Keep the failure files long enough.** This lab expires everything in the
  bucket after seven days, failures included.

## Troubleshooting

**Athena fails with `Insufficient Lake Formation permission(s)`.** The account
has no default permissions for new tables, so IAM access alone is not enough.
Restoring the `IAM_ALLOWED_PRINCIPALS` defaults fixes new databases and tables
only; existing ones each need the same grant. The defaults apply to the whole
account, so check that nobody relies on them being empty.

**The plan fails on the Lambda package.** Run `scripts/build_package.sh`.

**Nothing appears in `delivered/`.** Firehose waits for 1 MB or 60 seconds.
Give it two minutes, then check `TRANSFORM_MODE`.

**Failure files sit under `processing-failed/processing-failed/`.** Expected.
The configured prefix is followed by a folder of the same name.

## References

- [Handle failure in data transformation](https://docs.aws.amazon.com/firehose/latest/dev/data-transformation-failure-handling.html)
  — where failed records go, and the `rawData` field
- [Monitor Firehose with CloudWatch metrics](https://docs.aws.amazon.com/firehose/latest/dev/monitoring-with-cloudwatch-metrics.html)
  — what each Success metric counts
- [Firehose transformation status](https://docs.aws.amazon.com/firehose/latest/dev/data-transformation-status-model.html)
  — `Ok`, `Dropped` and `ProcessingFailed`
- [Using EventBridge with Amazon S3](https://docs.aws.amazon.com/AmazonS3/latest/userguide/EventBridge.html)
  — the events the alarm is built on
- [Monitoring EventBridge](https://docs.aws.amazon.com/eventbridge/latest/userguide/eb-monitoring.html)
  — `MatchedEvents`, and best-effort delivery
- [Kinesis Data Streams pricing](https://aws.amazon.com/kinesis/data-streams/pricing/)
  — the shard hour, and no free tier
- [Amazon Data Firehose pricing](https://aws.amazon.com/firehose/pricing/)
  — the 5 KB rounding
