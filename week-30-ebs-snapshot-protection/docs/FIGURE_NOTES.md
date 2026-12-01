# Week 30 figure notes

One entry per figure: what the screen is, why the step exists, and what it is
worth knowing. `scripts/make_figure_pdf.py` renders this file and the figures
into a single reference document.

---

## 01 — The HCP run
- **What:** workspace `week-30-dev`, a plan and an apply of eleven resources into the sandbox account.
- **Why:** the stack is only the thing being protected — a volume, an instance to write to it, and two roles. No protection control is in here.
- **Worth knowing:** the run assumes a role in the sandbox over OIDC, so there is no AWS key anywhere in HCP.

## 02 — The workspace variables
- **What:** `TFC_AWS_PROVIDER_AUTH` true, and the sandbox role ARN marked sensitive.
- **Why:** proof that the credentials are dynamic rather than stored.
- **Worth knowing:** the role ARN points at the sandbox, not the management account. Service control policies cannot restrict the management account, so a lab there has no ceiling.

## 03 — The volume ready
- **What:** the `gp3` volume `in-use`, attached to the instance.
- **Why:** the starting state everything else is measured against.
- **Worth knowing:** it is encrypted, and a snapshot inherits that without anyone choosing it.

## 04 — Creating the snapshot
- **What:** Actions → Create snapshot, the form before confirming.
- **Why:** this is the moment a reader repeats, so every field has to be visible.
- **Worth knowing:** the only required field is a description. Nothing on this form asks about retention, protection, or what happens if someone deletes it.

## 05 — The snapshot completed
- **What:** the snapshot at 100% with its size.
- **Why:** confirms there is something real to protect before any delete is attempted.
- **Worth knowing:** the size shown is the volume size, not the storage billed. Snapshots are incremental.

## 06 — The lifecycle policy wizard
- **What:** Data Lifecycle Manager, the schedule and retention count being set.
- **Why:** this is how snapshots get taken when nobody is watching.
- **Worth knowing:** the policy selects volumes **by tag**. An untagged volume is simply not backed up, and nothing anywhere warns you.

## 07 — The policy enabled
- **What:** the policy `ENABLED`, with its execution role.
- **Why:** a policy that exists and a policy that runs are different things.
- **Worth knowing:** it needs a role it can assume. The console offers to make a default one; this lab declares it in Terraform so teardown removes it.

## 08 — Delete with nothing in place
- **What:** the delete confirmation dialog, with no retention rule in the Region.
- **Why:** **the figure the week exists for.** Almost everyone believes a deleted snapshot is recoverable.
- **Worth knowing:** the dialog asks you to type the word *delete*. It does not mention the Recycle Bin, a retention period, or any way back — because there is none. The snapshot was permanently gone a second later.

## 09 — Creating a retention rule
- **What:** Recycle Bin → Create retention rule, EBS snapshots, 1 day.
- **Why:** the safety net being switched on, after the fact, which is the only order a reader can learn from.
- **Worth knowing:** the rule is Region-scoped, and the retention period is chosen once for everything it will ever catch.

## 10 — The rule active
- **What:** the rule in the list, and what it applies to.
- **Why:** confirms the rule is live before the second delete.
- **Worth knowing:** AWS says the *first* rule for a resource type in a Region is eventually consistent and may not start retaining immediately.

## 11 — The same delete, caught
- **What:** the snapshot sitting in the Recycle Bin with its exit time.
- **Why:** identical console action to figure 08. The only difference is that a rule existed first.
- **Worth knowing:** it bills at the normal snapshot rate until the exit time, and there is no action anywhere that takes it out early.

## 12 — Recovering it
- **What:** the recovery, and the snapshot back in the list.
- **Why:** closes the loop — the bin is useful, not just expensive.
- **Worth knowing:** the confirm button is labelled **Recover resources**, not Recover.

## 13 — Locking it, governance mode
- **What:** Manage snapshot lock, governance mode, duration in days.
- **Why:** the stronger control, and the one that is safe to test.
- **Worth knowing:** governance mode can be undone by anyone holding `ec2:UnlockSnapshot`. It stops accidents, not decisions.

## 14 — The delete refused
- **What:** the console declining to delete a locked snapshot.
- **Why:** proof the control actually refuses something.
- **Worth knowing:** the Delete button is still offered. The lock stops the action, not the attempt — so the console will not warn anyone before they try.

## 15 — Compliance mode
- **What:** the compliance form, cooling-off period and acknowledgement.
- **Why:** shows the irreversible option without taking it.
- **Worth knowing:** past the cooling-off period there is no unlock. AWS documents exactly one way out: close the AWS account. Configured and photographed, deliberately not committed to.

## 16 — Restoring a volume
- **What:** Create volume from snapshot.
- **Why:** a backup you have never restored is a belief, not a backup.
- **Worth knowing:** the restored volume must be in the same Availability Zone as the instance that will mount it.

## 17 — The restored data
- **What:** the restored volume attached, holding the same payload.
- **Why:** the restore proof.
- **Worth knowing:** the 512 MiB payload hashes to the same SHA-256 on both. A volume that mounts is not evidence; a matching checksum is.

## 18 — A lock shorter than a day
- **What:** a terminal, because the console has no surface for this at all.
- **Why:** the console offers whole days and says "Min: 1 Day". The API takes a timestamp, which looks like a way around it.
- **Worth knowing:** refused — "The ExpirationDate must be one day or more after the current date and time". The one-day minimum is the service. A lock set to try it out outlives the lab that set it.

## 19 — Torn down
- **What:** snapshots, volumes and the Recycle Bin, all empty, read in the console.
- **Why:** a teardown is verified by asking, not by reading the destroy output.
- **Worth knowing:** the order matters. The retention rule had to be deleted *before* the snapshots, or they would have landed in the bin and billed for another day with no way to empty it.

## 20 — The cost
- **What:** Cost Explorer filtered to the sandbox account.
- **Why:** read from the bill, never a rate card.
- **Worth knowing:** two costs here are not line items — snapshots in the Recycle Bin billing at the normal rate for the full retention period, and a locked snapshot whose storage is committed for the lock duration.
