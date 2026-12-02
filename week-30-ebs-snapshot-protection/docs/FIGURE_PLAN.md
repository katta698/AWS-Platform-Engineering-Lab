# Week 30 figure plan

Written before deploying. `scripts/check_figures_before_destroy.py` reads this
file and refuses teardown while a declared slot is missing.

**Every operation is performed in the AWS console, not the CLI** (Jay,
2026-11-30). Terraform builds the volume, the instance and the roles because
a reader can run that unchanged; everything after that — creating the
snapshot, the lifecycle policy, the retention rule, the locks, the deletions,
the restore, the teardown check and the cost — is done by hand in the console
and photographed. A reader who has never written a script can still follow
every setting, which is the point.

The CLI appears exactly twice, and only where the console has no surface at
all: attempting a lock shorter than a day, and showing a cooling-off window
by the second. Each of those figures says in its caption why the console
could not answer. Teardown and cost are console figures, not terminal ones —
an earlier draft had them as terminals for no better reason than that
terminals are easier to capture.

That makes this a long plan, and the post carries all of it. A console-first
lab is only as useful as the screens it shows, so every figure below appears
in the published post as well as in the lab guide.

| # | File | Section | What it shows | Source | Post? |
|---|------|---------|---------------|--------|-------|
| 01 | `01-hcp-runs.png` | Implementation | The HCP run against the **sandbox**, plan then apply | HCP | ✅ |
| 02 | `02-hcp-variables.png` | Implementation | Workspace variables, sandbox role ARN masked | HCP | |
| 03 | `03-volume-ready.png` | Implementation | The gp3 volume in-use, attached to the instance | **Console** | |
| 04 | `04-create-snapshot.png` | Implementation | Actions &rarr; Create snapshot, the dialog before confirming | **Console** | ✅ |
| 05 | `05-snapshot-completed.png` | Implementation | The snapshot at 100%, with its size | **Console** | |
| 06 | `06-dlm-policy-create.png` | Implementation | Data Lifecycle Manager, the schedule and retention being set | **Console** | ✅ |
| 07 | `07-dlm-policy-enabled.png` | Implementation | The policy ENABLED, with its execution role | **Console** | |
| 08 | `08-delete-no-rule.png` | Validation | **The week.** A snapshot deleted while no retention rule exists, and the confirmation that offers no undo | **Console** | ✅ |
| 09 | `09-rbin-rule-create.png` | Validation | Recycle Bin, a retention rule being created | **Console** | |
| 11 | `11-rbin-holds-snapshot.png` | Validation | The same delete with a rule: the snapshot sitting in the Recycle Bin, still billing | **Console** | ✅ |
| 12 | `12-rbin-recover.png` | Validation | Recovering it, and the snapshot back in the list | **Console** | |
| 13 | `13-lock-governance.png` | Validation | Manage snapshot lock, governance mode | **Console** | |
| 14 | `14-delete-refused.png` | Validation | The console refusing to delete a locked snapshot | **Console** | ✅ |
| 15 | `15-lock-compliance.png` | Validation | Compliance mode and the cooling-off period | **Console** | |
| 16 | `16-restore-volume.png` | Validation | Create volume from snapshot, the restore | **Console** | |
| 17 | `17-restored-data.png` | Validation | The restored volume attached, holding the same data | **Console** | |
| 18 | `18-lock-expiry-cli.png` | Validation | The one thing the console cannot do: a sub-day lock attempted through the API, and what AWS answers | **Real terminal** | |
| 19 | `19-destroyed.png` | Cleanup | Snapshots, volumes and the Recycle Bin all empty, read in the console | **Console** | ✅ |
| 20 | `20-cost.png` | Security and Cost | Cost Explorer filtered to the sandbox | **Console** | |

## Why slot 08 carries the week

Almost everyone believes a deleted snapshot is recoverable. It is not, unless
a Recycle Bin retention rule already existed in that Region when the delete
happened. There is no grace period and no undo. Slot 08 is the console's own
confirmation dialog at the moment that is true, and slot 11 is the same
action once the rule exists.

The order matters and is the order a reader must follow: the unprotected
delete has to be photographed BEFORE the retention rule is created, because
the rule would catch it. An earlier draft numbered the rule first, which
would have made the sequence impossible to reproduce.

## The compliance lock, and what teardown may not be able to remove

`LockDuration` has a minimum of one day. `ExpirationDate` takes a full
timestamp, so the lab first attempts a lock expiring inside the lab window.
If AWS accepts it, teardown is clean. If AWS enforces the one-day minimum,
that is the published answer, slot 18 shows the refusal, and slot 19 reports
a snapshot teardown could not delete, with the time its lock expires. A teardown figure that admits what it
could not remove is worth more than one that quietly omits it.

Compliance mode is locked with a cooling-off period so the lab stays
reversible; the irreversible form is described, not performed, and the lab
guide says why.

## Console deep links

    https://us-east-1.console.aws.amazon.com/ec2/home?region=us-east-1#Volumes:
    https://us-east-1.console.aws.amazon.com/ec2/home?region=us-east-1#Snapshots:
    https://us-east-1.console.aws.amazon.com/ec2/home?region=us-east-1#LifecycleManager:
    https://us-east-1.console.aws.amazon.com/rbin/home?region=us-east-1#/rules

The console runs as the management account by default. Every console figure
here needs a session in the **sandbox**, so capture them through a role
switch, not the default session.

## Slot 10, withdrawn

The capture taken for it is the Recycle Bin landing page, not the rules
list: with the rule created the console still answered on the splash, and
that was not noticed until the figure was read beside its caption. The
environment was gone by then, so the slot is withdrawn rather than
recaptured. Figure 09 shows the rule being created and figure 11 shows it
catching a delete, which is what the slot was for.
