# Week 31 figure plan

Written before deploying. `scripts/check_figures_before_destroy.py` reads this
file and refuses teardown while a declared slot is missing.

Console-first, per `docs/CONSOLE_FIRST_FIGURES.md`. Terraform builds the
volume and the instance; the clone, the snapshot and the restore are done by
hand in the console and photographed. The command line appears only for the
throughput measurements, which have no console surface at all.

## The question

A clone and a snapshot restore both claim to be instant. They are, in the
sense that the volume reaches `available` and attaches straight away. The lab
asks the two questions that separate them:

1. **When is the data actually usable at full speed?** A clone initializes in
   the background and is capped at baseline performance while it does. A
   restored volume lazy-loads its blocks from S3 on first touch. Neither is
   slow in the same way, and neither is as fast as the source.
2. **Can it land anywhere else?** The Copy volume form has no Availability
   Zone field. The Create-volume-from-snapshot form requires one.

## The control, and why the lab needs one

The instance is a plausible bottleneck: if its EBS bandwidth is lower than
what either volume can deliver, both read at the same speed and the lab
proves nothing it set out to prove. So the **source volume is measured first**
under the identical command. If the source is much faster than the clone and
the restore, the instance is not the limit and the comparison stands. If it is
not, the figure says so and the instance size changes.

| # | File | Section | What it shows | Source | Post? |
|---|------|---------|---------------|--------|-------|
| 01 | `01-hcp-runs.png` | Implementation | The HCP run against the sandbox | HCP | ✅ |
| 02 | `02-hcp-variables.png` | Implementation | Workspace variables, sandbox role ARN masked | HCP | |
| 03 | `03-source-volume.png` | Implementation | The 30 GiB gp3 source volume, in-use | **Console** | |
| 04 | `04-payload-written.png` | Implementation | The payload written and hashed on the source | **Real terminal** | |
| 05 | `05-copy-volume-form.png` | Validation | **The week.** Actions &rarr; Copy volume, the whole form, with no Availability Zone field anywhere on it | **Console** | ✅ |
| 06 | `06-clone-initializing.png` | Validation | The clone `available` immediately, and `initializing` in the volume status | **Console** | ✅ |
| 07 | `07-create-from-snapshot-form.png` | Validation | Create volume from snapshot &mdash; the same job, and this form **requires** an Availability Zone | **Console** | ✅ |
| 08 | `08-both-volumes-attached.png` | Validation | Clone and restored volume both attached to the instance | **Console** | |
| 09 | `09-throughput-source.png` | Validation | The control: reading the payload off the **source** volume | **Real terminal** | |
| 10 | `10-throughput-clone-vs-restore.png` | Validation | The same read against the clone and against the restored volume, side by side | **Real terminal** | ✅ |
| 11 | `11-checksums-match.png` | Validation | All three volumes hold identical data &mdash; the comparison is of speed, not content | **Real terminal** | |
| 12 | `12-initialization-complete.png` | Validation | `describe-volume-status` reporting initialization finished, and the read repeated | **Real terminal** | |
| 13 | `13-destroyed.png` | Cleanup | Volumes and snapshots gone, read in the console | **Console** | ✅ |
| 14 | `14-cost.png` | Security and Cost | Cost Explorer filtered to the sandbox | **Console** | |

## Why slot 05 carries the week

Everyone reads "clone" and thinks "copy". A copy can be put somewhere else; a
clone cannot. The Copy volume form is the proof, and it proves it by
**omission** &mdash; there is no Availability Zone field, no error message, no
warning. Slot 07 is the same job done with a snapshot, where the Availability
Zone is a required choice. Two forms, side by side, and the decision rule
falls out of them.

This is a figure about something that is **not** on the screen, which is
harder to photograph than a refusal. Both forms are captured whole, uncropped,
so a reader can look for the field themselves rather than take my word for it.

## What is deliberately not in this lab

Cross-account clones through RAM, and cross-Region snapshot copy. Both were in
the original plan and both are now noted against Weeks 42 and 43, where they
belong with the other recovery material. This week is two tests, not six.

## Console deep links

    https://us-east-1.console.aws.amazon.com/ec2/home?region=us-east-1#Volumes:
    https://us-east-1.console.aws.amazon.com/ec2/home?region=us-east-1#Snapshots:

Every console figure needs a session in the **sandbox**, not the management
account, so capture them through a role switch.
