# Week 30 — What Actually Protects a Snapshot

**What you build:** one encrypted `gp3` volume with a known payload on it, a
snapshot of that volume, and then every control AWS offers for keeping a
snapshot alive — a lifecycle policy, a Recycle Bin retention rule, a
governance lock and a compliance lock — configured in the console and tested
by pressing Delete.

| | |
|---|---|
| **Cost** | **$0.38 measured** (instance $0.20, public IPv4 $0.10, EBS and snapshots $0.04, Config $0.03, tax $0.02) |
| **Provisioning** | Terraform ≥ 1.10, HCP workspace `week-30-dev`, sandbox account |
| **Region** | us-east-1 |

> **Status:** built and measured 2026-12-01, destroyed and verified 2026-12-01.

Delete a photo on a phone and it waits thirty days in a folder you did not
have to set up. Delete an EBS snapshot and, unless a Recycle Bin retention
rule already existed in that Region, it is gone. AWS is explicit: a resource
that matches no retention rule "is permanently deleted; it is not moved to
the Recycle Bin".

**Measured.** Same console, same button, same typed confirmation, four
different outcomes:

| Delete pressed with… | What happened |
|---|---|
| nothing in place | **permanently gone**, no Recycle Bin entry, no undo offered |
| a retention rule in the Region | held in the bin, exit time one day later, **still billing** |
| a governance lock | **refused** — "The snapshot is locked" |
| a compliance lock past cooling-off | refused to everyone, including the account owner |

And the restore proved itself the only way a restore can: the 512 MiB payload
hashed to `5f3193a3…89983` on the original volume and on the restored one.

Terraform builds the volume, the instance and the roles. Every step after that
is a console step, and each one names the figure of the screen you will be
looking at.

---

## 1. Prerequisites

- An AWS account with permission to create EC2, EBS and IAM resources.
- Terraform ≥ 1.10 and an HCP Terraform workspace with AWS dynamic
  credentials (`TFC_AWS_PROVIDER_AUTH`, `TFC_AWS_RUN_ROLE_ARN`), with the run
  role pointing at the **sandbox** account.
- A default VPC, and Session Manager reachable from its subnets.
- IAM permissions for `ec2:LockSnapshot`, `ec2:UnlockSnapshot` and `rbin:*`.
  The unlock permission is the whole difference between governance mode and
  compliance mode in practice.

**Check:** `aws rbin list-rules --resource-type EBS_SNAPSHOT --region
us-east-1` returns an empty list. If it does not, a rule already exists and
step 7 will not show what it is meant to show — the unprotected delete has to
happen before any rule exists.

## 2. Source files

| File | What it is |
|---|---|
| `terraform/environments/dev/main.tf` | The volume, the writer instance, the two roles and the lifecycle policy |
| `docs/FIGURE_PLAN.md` | Every figure, what it shows, and why the order cannot change |
| `docs/blog/terminal/18-lock-expiry.sh` | The one command line in the lab, and the only one |
| `results/*.json` | What each test actually measured, recorded as it happened |

## 3. Deploy

```bash
cd terraform/environments/dev
terraform init
terraform apply
```

Eleven resources: the volume, the instance that writes to it, an egress-only
security group, two IAM roles, and the lifecycle policy.

The lifecycle policy is declared here rather than clicked: it has a role, a
schedule and a retention count, which belong in the same place as the volume
it targets. Figure `06` shows the console wizard carrying the same settings.

**Check:** figures `01-hcp-runs.png` and `02-hcp-variables.png`. The volume
reports `in-use` in the console (`03-volume-ready.png`), attached at
`/dev/sdf`.

![The HCP run: eleven resources into the sandbox account](docs/blog/screenshots/01-hcp-runs.png)

![Workspace variables: dynamic credentials, no stored keys](docs/blog/screenshots/02-hcp-variables.png)

![The gp3 volume in use, attached to the instance](docs/blog/screenshots/03-volume-ready.png)

## 4. Write something worth protecting

Connect to the instance with Session Manager, then:

```bash
lsblk                      # /dev/sdf arrives as an NVMe device on Nitro
sudo mkfs -t xfs /dev/nvme1n1
sudo mkdir -p /data && sudo mount /dev/nvme1n1 /data
sudo dd if=/dev/urandom of=/data/payload bs=1M count=512
sudo sha256sum /data/payload
```

Keep that checksum. It is the only thing that will prove the restore in step
13, and `results/source_data.json` records the one this lab used.

**Check:** `sha256sum` returns a hash, and `df -h /data` shows the volume
mounted.

## 5. Take a snapshot

**EC2 → Volumes → select the volume → Actions → Create snapshot.**

**Check:** figures `04-create-snapshot.png` (the form before confirming) and
`05-snapshot-completed.png` (100%, with its size). Note that the snapshot
inherits the volume's encryption without being asked.

![Create snapshot: the whole form, before confirming](docs/blog/screenshots/04-create-snapshot.png)

![The snapshot completed, with its size](docs/blog/screenshots/05-snapshot-completed.png)

## 6. The lifecycle policy, in the console

**EC2 → Lifecycle Manager → Create lifecycle policy.** Walk the wizard as far
as the review page to see every setting: the target tag, the schedule, the
retention count and the execution role.

The policy that runs here is the Terraform one from step 3. What the wizard
shows is the setting that matters: **the policy selects volumes by tag**, so
an untagged volume is not backed up and nothing anywhere tells you so.

**Check:** figures `06-dlm-policy-create.png` and
`07-dlm-policy-enabled.png`. The policy reports `ENABLED` with its execution
role.

![The lifecycle policy wizard: target tag, schedule, retention](docs/blog/screenshots/06-dlm-policy-create.png)

![The policy enabled, with its execution role](docs/blog/screenshots/07-dlm-policy-enabled.png)

## 7. Delete a snapshot with nothing in place

> **This step must come before step 8.** With a retention rule already in
> place this delete is caught, and the unprotected case cannot be reproduced.

**EC2 → Snapshots → select a snapshot → Actions → Delete snapshot.** Type
`delete` to confirm.

Read the dialog before you confirm. It does not mention the Recycle Bin, a
retention period, or any way back.

**Check:** figure `08-delete-no-rule.png`. The snapshot is absent from the
snapshots list and absent from the Recycle Bin — `aws ec2
list-snapshots-in-recycle-bin --region us-east-1` returns nothing. Recorded in
`results/test_delete_no_rule.json`.

![Delete with no retention rule: type delete to confirm, and no way back](docs/blog/screenshots/08-delete-no-rule.png)

## 8. Create a Recycle Bin retention rule

**Recycle Bin → Retention rules → Create retention rule.** Resource type EBS
snapshots, retention period 1 day, applying to all snapshots in the Region.

Two things to notice on the form: the rule is **Region-scoped**, and the
retention period is chosen once for everything it will ever catch.

**Check:** figure `09-rbin-rule-create.png`, and the rule listed as
available under Retention rules.

![Creating the retention rule: note the minimum and maximum period](docs/blog/screenshots/09-rbin-rule-create.png)

> AWS notes that the *first* retention rule for a resource type in a Region
> is eventually consistent and may not start retaining immediately.
> Subsequent rules take effect almost at once. If step 9 does not catch the
> delete, wait and repeat it rather than concluding the rule is wrong.

## 9. Delete again, with the rule in place

The identical action from step 7, on an identical snapshot.

**Check:** figure `11-rbin-holds-snapshot.png`. The snapshot is listed in the
Recycle Bin with a retention period and an exit time one day out. It is
billing at the normal snapshot rate the whole time, and there is no action
anywhere that takes it out early. Recorded in
`results/test_delete_with_rule.json`.

![The same delete, caught: the snapshot in the Recycle Bin with its exit time](docs/blog/screenshots/11-rbin-holds-snapshot.png)

## 10. Recover it

**Recycle Bin → select the resource → Recover.** The confirmation button is
labelled **Recover resources**.

**Check:** figure `12-rbin-recover.png`. The snapshot is back in the EC2
snapshots list, `completed`, and usable exactly as before.

![Recovered, and back in the snapshots list](docs/blog/screenshots/12-rbin-recover.png)

## 11. Lock it, and try to delete it

**EC2 → Snapshots → select → Actions → Snapshot settings → Manage snapshot
lock.** Governance mode, lock duration in days.

Then attempt the delete from step 7 again.

**Check:** figures `13-lock-governance.png` and `14-delete-refused.png`. The
console still offers the Delete button, and the attempt comes back with "The
snapshot is locked". The lock stops the action, not the attempt.

![Manage snapshot lock, governance mode](docs/blog/screenshots/13-lock-governance.png)

![The console refusing to delete a locked snapshot](docs/blog/screenshots/14-delete-refused.png)

## 12. Look at compliance mode, and stop there

Open the same form and choose compliance mode. The form asks for a cooling-off
period of 1 to 72 hours, and if you leave it empty it asks you to tick an
acknowledgement instead.

**Do not complete this one in a lab account.** After the cooling-off period
expires there is no unlock, and AWS documents exactly one way out: "The only
way to delete a snapshot that is locked in compliance mode before its lock
expires is to close the associated AWS account."

**Check:** figure `15-lock-compliance.png`, the form with the cooling-off
period and the acknowledgement visible. Configured, photographed, not
committed to.

![Compliance mode: the cooling-off period and the acknowledgement](docs/blog/screenshots/15-lock-compliance.png)

## 13. Restore a volume, and prove the data

**EC2 → Snapshots → select → Actions → Create volume from snapshot.** Same
Availability Zone as the instance. Attach it at `/dev/sdg`, mount it, and hash
the payload again.

**Check:** figures `16-restore-volume.png` and `17-restored-data.png`. The
hash matches the one from step 4 — `5f3193a3…89983` in this lab's run,
recorded in `results/test_restore.json`. A volume that mounts is not evidence.
A volume whose payload hashes the same is.

![Create volume from snapshot](docs/blog/screenshots/16-restore-volume.png)

![The restored volume attached, and the matching checksum](docs/blog/screenshots/17-restored-data.png)

## 14. The one thing the console cannot do

The lock form offers whole days and states "Min: 1 Day". The API takes a
timestamp, which looks like a way around it:

```bash
bash docs/blog/terminal/18-lock-expiry.sh
```

**Check:** figure `18-lock-expiry-cli.png`.

![A lock shorter than a day, refused by the API](docs/blog/screenshots/18-lock-expiry-cli.png)

```
An error occurred (InvalidRequest) when calling the LockSnapshot operation:
The ExpirationDate must be one day or more after the current date and time.
```

The one-day minimum is the service, not a console simplification. A lock set
to try it out outlives the lab that set it.

## 15. Cleanup, in this order

The order is not cosmetic. Delete the snapshots while the retention rule is
still active and they land in the bin, bill for another full day, and cannot
be emptied out.

1. **Recycle Bin → Retention rules → delete the rule.**
2. **Unlock the governance-locked snapshot** (Actions → Snapshot settings →
   Manage snapshot lock → Unlock), or wait for its lock to expire. A
   compliance-locked snapshot cannot be unlocked at all.
3. **Delete every snapshot**, now that nothing catches them.
4. **Detach and delete the restored volume** — it was created by hand, so
   Terraform does not know about it.
5. `terraform destroy` for the eleven resources from step 3.

**Check:** figure `19-destroyed.png` — snapshots, volumes and the Recycle Bin
all empty, read in the console rather than taken from the destroy output.

![Snapshots, volumes and retention rules: all empty](docs/blog/screenshots/19-destroyed.png)

## Cost

**$0.38 measured**, read from Cost Explorer on 2026-12-02 once both usage
days had stopped moving.

![Cost Explorer, 1-2 December, grouped by service](docs/blog/screenshots/20-cost.png)

| Line | Cost |
|---|---|
| `t3.micro` instance | $0.20 |
| Public IPv4 address on it | $0.10 |
| **Every EBS volume and snapshot in the lab** | **$0.04** |
| AWS Config | $0.03 |
| Tax | $0.02 |

The subject of the lab cost four cents. The public IPv4 address attached to
the instance cost two and a half times more, and appears on none of the
screens above.

The Config line came from a configuration recorder left in this account by an
unrelated project, scoped to `AWS::EC2::Instance` and `AWS::EC2::Volume`. It
billed nothing for the seven days before this lab ran, because the account
held none of either. Check your own account for one before you attribute a
week's cost.

Two further costs are easy to miss, and neither is a line item:

- **Snapshots in the Recycle Bin bill at the normal snapshot rate** for the
  whole retention period, and nothing takes them out early. A thirty-day rule
  across a busy account is a standing charge nobody decided to accept.
- **A locked snapshot cannot be deleted**, so its storage is committed for the
  lock duration. The minimum is one day; the maximum is a hundred years.

## What is different in production

- **The retention period is a budget decision.** One day is a lab number. Pick
  it from what a real recovery takes plus how long it takes someone to notice,
  then multiply it by everything that gets deleted in a month.
- **Rules are per Region.** A rule in us-east-1 protects nothing in eu-west-1.
  Create them wherever snapshots are created, not wherever you work.
- **Exclusion tags exist, and matter.** A retention rule catches snapshots
  that Data Lifecycle Manager or AWS Backup delete on schedule, so routine
  expiry quietly fills the bin and keeps billing. Tag those and exclude them.
- **Governance mode first, always.** Test the lock configuration in governance
  mode — that is what AWS suggests it for — and only then consider compliance.
- **A compliance lock needs an owner.** The escape hatch is closing the
  account. That is an organizational decision, not an engineering one.

## Troubleshooting

**The delete was caught by the bin when it should not have been.** A retention
rule already existed in the Region. Rules are account-wide per Region, not per
volume or per tag unless you scope them.

**A snapshot in the Recycle Bin will not go away.** It cannot be removed
manually. Either restore it and delete it again after the rule is gone, or
wait for the retention period to expire.

**`terraform destroy` leaves a volume behind.** The restored volume was
created in the console, so it is not in state. Detach and delete it by hand.

**The lifecycle policy never created a snapshot.** It runs on its schedule —
03:00 UTC here — and a lab that lives for hours will not see it fire. What the
policy demonstrates is tag selection and the retention count, not the
schedule.

## References

- [Recycle Bin considerations](https://docs.aws.amazon.com/AWSEC2/latest/UserGuide/recycle-bin-factors.html)
  — a rule must exist before the delete, and nothing comes out of the bin early
- [Recycle Bin, and its pricing](https://docs.aws.amazon.com/AWSEC2/latest/UserGuide/recycle-bin.html)
  — resources in the bin are billed at the normal rate
- [Snapshot lock concepts](https://docs.aws.amazon.com/ebs/latest/userguide/snapshot-lock-concepts.html)
  — governance and compliance mode, the cooling-off period, the duration limits
- [EBS snapshot lock](https://docs.aws.amazon.com/ebs/latest/userguide/ebs-snapshot-lock.html)
  — a locked snapshot cannot be deleted by any user, whatever their permissions
- [Amazon Data Lifecycle Manager](https://docs.aws.amazon.com/ebs/latest/userguide/snapshot-lifecycle.html)
  — policy types, tag targeting and retention
- [Terraform — `aws_dlm_lifecycle_policy`](https://registry.terraform.io/providers/hashicorp/aws/latest/docs/resources/dlm_lifecycle_policy)
