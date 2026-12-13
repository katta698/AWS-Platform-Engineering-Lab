# Week 31 — Clone or Restore

**What you build:** one encrypted `gp3` volume with a 20 GiB payload of known
checksum, then the same copy made two ways — an EBS Volume Clone and a volume
restored from a snapshot — and a timed cold read of all three.

| | |
|---|---|
| **Cost** | **$0.18** (plus $0.054 of AWS Config recording that is not this lab's) |
| **Provisioning** | Terraform ≥ 1.10, **local state** (see below), sandbox account |
| **Region** | us-east-1 |

> **Status:** built, measured and destroyed 2026-12-11.

Copy a file and you can put it anywhere. AWS has a button labelled **Copy
volume**, and the copy it makes cannot leave the Availability Zone it was made
in. The option is not offered — there is no error to hit.

**Measured.** The same 20 GiB payload, the same instance, the same command:

| Volume | First read | Time |
|---|---|---|
| Source (the control) | 132 MB/s | 2 min 43 s |
| Clone, while initializing | 132 MB/s | 2 min 43 s |
| Clone, after initialization | 132 MB/s | 2 min 43 s |
| **Restored from snapshot** | **11.6 MB/s** | **30 min 55 s** |
| Restored, second read | 132 MB/s | 2 min 43 s |

All three hold byte-identical data (`1cafe623…56e85`). The restore is not
slow — it is **front-loaded**, and the cost lands on whoever reads each block
first.

> ### This week did not use HCP Terraform
>
> HashiCorp **suspended HCP Terraform on 2026-12-09** after finding
> unauthorized access ([HCSEC-2026-64][hcsec]) and it was still down. This lab
> deployed from a **local state file**, with credentials from a short-lived
> assumed role rather than OIDC inside a remote run. `main.tf` keeps the
> `cloud {}` block commented with the reason; restore it once HCP returns.
> There are no HCP figures for this week as a result.

[hcsec]: https://discuss.hashicorp.com/t/hcsec-2026-64-security-update-regarding-hashicorp-ci-systems-updated-december-9-2026/78844

---

## 1. Prerequisites

- An AWS account with permission to create EC2, EBS and IAM resources.
- Terraform ≥ 1.10.
- A default VPC with a route to the internet, and Session Manager reachable.
- **Encryption on by default, or an encrypted source volume.** An encrypted
  source always produces an encrypted copy; you cannot make an unencrypted one
  from it.

**Check:** `aws ec2 copy-volumes --source-volume-id vol-000000000000 --dry-run`
returns `InvalidVolumeID.Malformed` rather than an authorization error. A
malformed-ID error means the API is reachable and permitted; an
`UnauthorizedOperation` means it is not.

## 2. Source files

| File | What it is |
|---|---|
| `terraform/environments/dev/main.tf` | The source volume, the reader instance and its role |
| `scripts/measure.sh` | One cold read of one volume, page cache dropped |
| `scripts/cleanup.sh` | Deletes the hand-made volumes and only **this week's** snapshots |
| `results/*.json` | Every reading as it was recorded |
| `docs/FIGURE_PLAN.md` | The figures, and an addendum on what actually happened |

## 3. Deploy

```bash
cd terraform/environments/dev
terraform init
terraform apply
```

Eight resources. Two choices in here are deliberate and both were wrong the
first time:

- **`t3.large`, not `t3.micro`.** A `t3.micro`'s EBS bandwidth sits below what
  a `gp3` volume delivers, so every volume would read at the instance's
  ceiling and the lab would report "no difference" — because the instrument
  could not see one.
- **The instance keeps its public IPv4 address.** Week 30 found that address
  cost more than all its storage, so this started with it removed. That breaks
  Session Manager: a default VPC routes through an internet gateway, which
  does nothing for an instance with no public address. The alternative is
  three interface endpoints (`ssm`, `ssmmessages`, `ec2messages`) at roughly
  **$0.03/hour against $0.005** for the address.

**Check:** the instance appears in `aws ssm describe-instance-information`
within a minute of reaching `running`. If it never appears, it has no route
out.

## 4. Write something worth copying

Through Session Manager:

```bash
lsblk                                   # the 30 GiB device, e.g. /dev/nvme1n1
sudo mkfs -t xfs -f /dev/nvme1n1
sudo mkdir -p /data && sudo mount /dev/nvme1n1 /data
sudo dd if=/dev/urandom of=/data/payload bs=1M count=20480
sync
sudo sha256sum /data/payload
```

Random data on purpose: it does not compress, so nothing downstream can cheat.

**Check:** the checksum matches `results/source_data.json`.

## 5. Take the snapshot first

It is the long pole — roughly 20 minutes for 20 GiB — so start it before the
clone and let it run while you do step 6.

**EC2 → Volumes → select → Actions → Create snapshot.**

## 6. Clone the volume, and read the form before you submit

**EC2 → Volumes → select → Actions → Copy volume.**

Read it properly. Volume type, Size, IOPS and Throughput are editable.
**Availability Zone is plain text.** The subtitle states the rule: *"Instantly
create a point-in-time copy of an existing Amazon EBS volume within the same
Availability Zone."*

**Check:** figure `05-copy-volume-form.png`, and the clone appears
`available` within about a minute.

![The Copy volume form: every field editable except the zone](docs/blog/screenshots/05-copy-volume-form.png)

> The figure is cropped below the KMS key field, so it does not show the
> submit button or whether anything follows it. It shows the zone and the
> editable fields, which is what the claim rests on.

## 7. Notice what the console will not tell you

Open the clone's detail page. It reports **Volume state: Available** and
**Status check: Okay**. Now ask the API:

```bash
aws ec2 describe-volume-status --volume-ids <clone-id> \
  --query 'VolumeStatuses[].VolumeStatus.Details[?Name==`initialization-state`]'
```

It says `initializing`. The console never surfaces this.

**Check:** figure `06-clone-initializing.png`.

![The console says Available and Okay while the API says initializing](docs/blog/screenshots/06-clone-initializing.png)

## 8. Restore from the snapshot, and watch the default

**EC2 → Snapshots → select → Actions → Create volume from snapshot.**

Here the **Availability Zone is a dropdown** — and it defaults to
`us-east-1a`, not the zone the snapshot came from. Set it to your instance's
zone or you will create a volume you cannot attach.

Leave **Volume initialization rate** empty. That field is the paid fix for the
problem step 9 is about to measure, and this lab is measuring the problem.

**Check:** figure `07-create-from-snapshot-form.png`.

![The restore form: the zone is a choice, and the default is the wrong one](docs/blog/screenshots/07-create-from-snapshot-form.png)

## 9. Attach all three and measure, control first

```bash
bash scripts/measure.sh /dev/nvme1n1 source     # the control
bash scripts/measure.sh /dev/nvme2n1 clone
bash scripts/measure.sh /dev/nvme3n1 restore
```

**Run the source first and mean it.** If the source reads at the same speed as
the restore, the instance is the bottleneck and the comparison is worthless.
The source is the only reading that can tell you which you have.

**Check:** `results/throughput.json`. The restore should be several times
slower than the other two; if all three agree, stop and fix the instance.

## 10. Read the restore a second time

Same command, same volume. It now matches the others exactly — the blocks have
been fetched and stay fetched.

> `initialization-state` still reported `initializing` during that fast second
> read. Neither the console nor the API answers "is this volume fast yet".
> Only reading it does.

## 11. Prove the comparison was fair

Mount all three and hash the payload on each. Identical hashes mean the lab
compared speed and nothing else.

**Check:** `results/checksums.json`.

## 12. Cleanup

```bash
eval "$(python ../../scripts/sandbox_env.py)"
bash scripts/cleanup.sh
terraform -chdir=terraform/environments/dev destroy
```

The clone and the restored volume are **untagged** — AWS does not copy tags to
either — which is how the script finds them. Snapshots are deleted **by tag,
not by owner**: another project shares this account, and "every snapshot I own"
would have taken its snapshots too.

**Check:** figure `13-destroyed.png`, and
`aws ec2 describe-volumes --query 'length(Volumes)'` returns 0.

> **Run `scripts/check_figures_before_destroy.py` before this step.** It
> refuses teardown while a declared figure is missing. It was not run this
> week, and four capturable figures were lost to the destroy.

## Cost

**$0.18**, read from Cost Explorer on 13 December for usage on 11 December.
The sandbox carries other work, so these are the lines that day added over
the day before:

| Usage type | Cost | Quantity |
|---|---|---|
| `BoxUsage:t3.large` | **$0.1431** | 1.72 hours |
| `EBS:VolumeClone` | $0.0161 | 20.07 GiB |
| `EBS:VolumeUsage.gp3` | $0.0141 | 0.177 GB-month |
| `USE1-PublicIPv4:InUseAddress` | $0.0075 | 1.50 hours |
| `EBS:SnapshotUsage` | $0.0040 | 0.081 GB-month incremental |
| **Total** | **$0.1848** | |
| `ConfigurationItemRecorded` | $0.0540 | 19 items — **not this lab's** |

- **The clone cost more than the volume it created** — $0.0161 against
  $0.0141. `EBS:VolumeClone` is its own line, billed on the source's written
  blocks at the moment of the copy.
- **The instrument cost 8x the subject.** The `t3.large` doing the reading was
  $0.1431; every storage line together was $0.0417.
- **AWS Config cost more than all the storage.** `projectebs-recorder`, from
  separate work in this account, records and bills every lab that runs here.
- **Read the bill twice.** The first reading, 12 December, was $0.3164 for the
  day and carried **no snapshot line at all**; `EBS:SnapshotUsage` only
  appeared in the 13 December reading. A single reading would have published a
  number that was $0.0155 short and a claim that snapshots cost nothing.

Two costs are easy to miss:

- **A clone is charged on the written blocks of the source at the moment you
  take it**, separately from the volume it creates. The resulting volume then
  bills as a normal volume.
- **The first read of a restored volume is slow, not free.** If you want it
  fast you pay for Volume initialization rate, at 100 to 300 MiB/s.

## Which option to reach for

Five ways to get a usable copy. Two of them do not work on clones at all —
AWS: *"Amazon EBS Provisioned Rate for Volume Initialization and fast
snapshot restore are not supported for volume copies."*

| Option | Works with | Changes zone | First read | Cost |
|---|---|---|---|---|
| **Clone** (Copy volume) | volumes | **No** | Full speed *(measured)* | One-off, per GiB of written blocks |
| **Plain snapshot restore** | snapshots | Yes | **Slow** — 11.6 MB/s *(measured)* | Free |
| **Provisioned initialization rate** | snapshots only | Yes | 100–300 MiB/s, predictable | One-off, per GiB of snapshot data |
| **Fast Snapshot Restore** | snapshots only | Yes | Full speed immediately | **$0.75/hr per snapshot per zone** |
| **Manual initialization** | both | n/a | Full speed once fully read | Free, but someone waits |

- **FSR is a standing charge, not a per-restore one.** AWS's own worked
  example is **$540 for one snapshot in one zone for a month**, billed per
  minute it is *enabled* whether or not you restore anything. Max 5 snapshots
  per Region. Right for a few known recovery sources; wrong as a default.
- **Provisioned rate is the middle option** — one-off, sized on the snapshot's
  data, and AWS quotes within 10% of the requested rate 99% of the time.
- **Manual initialization is what step 10 of this lab did by accident.** AWS
  documents `dd if=/dev/xvdf of=/dev/null bs=1M` (or `fio`, which threads and
  is faster) as the way to initialize a volume by hand. That is the same
  command used here to *measure* the problem, which is why the second read
  came back at full speed.

## What is different in production

- **Clones cannot cross a zone, a Region or — without RAM — an account.** If a
  copy has to move, it is a snapshot. There is no workaround.
- **Quiesce before cloning.** A clone is *crash-consistent*: it holds what was
  written at that instant, not what the application was holding. For a
  database, freeze I/O first (`fsfreeze`, VSS) and resume once the call
  returns.
- **One copy per source volume at a time, five in progress per Region.** That
  shapes any attempt to clone a fleet.
- **Tags do not travel.** Every backup policy, cost allocation rule and
  cleanup job that selects by tag silently skips a fresh clone.
- **Budget the first read of a restore.** In an incident, 11× slower is the
  difference between a recovery that looks finished and one that is.

## Troubleshooting

**The instance never registers with Systems Manager.** It has no route out.
In a default VPC that means no public IPv4 address; an internet gateway does
nothing without one.

**The clone and the source read at exactly the same speed.** Check what the
volumes are provisioned at. If both sit at `gp3` baseline 125 MiB/s, that
number is the provisioning, not a property of either volume — and the clone's
documented initialization penalty cannot show, because the penalty *is* the
baseline.

**The restored volume will not attach.** It is probably in `us-east-1a`. The
restore form defaults there regardless of where the snapshot came from.

## References

- [Copy an Amazon EBS volume](https://docs.aws.amazon.com/ebs/latest/userguide/ebs-copying-volume.html)
  — the Availability Zone constraint, initialization behaviour, the quotas, and that tags are not copied
- [Monitor volume initialization](https://docs.aws.amazon.com/ebs/latest/userguide/ebs-initialize-monitor.html)
  — `describe-volume-status`, the only place initialization state appears
- [Initialize Amazon EBS volumes](https://docs.aws.amazon.com/AWSEC2/latest/UserGuide/ebs-initialize.html)
  — why a restored volume is slow on first touch
- [HCSEC-2026-64](https://discuss.hashicorp.com/t/hcsec-2026-64-security-update-regarding-hashicorp-ci-systems-updated-december-9-2026/78844)
  — why this week has no HCP figures
- [Terraform — `aws_ebs_volume`](https://registry.terraform.io/providers/hashicorp/aws/latest/docs/resources/ebs_volume)
