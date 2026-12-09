# Lab 02 test plan

Every test names the screenshots it needs **before** it runs, and what each one
proves. Lab 01 collected evidence at the end and lost three screenshots to a
teardown that outran an interrupt.

Status values: pass · fail · partial · blocked · not-tested.

## Naming

`NNN-platform-component-testid-description.png`

Originals go to `evidence/screenshots/original/`, annotated copies to
`evidence/screenshots/annotated/`. Both are kept.

## Agent-time budget

Billable agent time is the only meaningful cost at $30/hour. T03–T10 are the
only tests that wake it. **No chat with the agent at any point** — read the
journal with `ask_agent.py`, which is free. Lab 01 spent 31% of its bill on
conversation.

---

## Phase 1 — baseline, agent asleep, EventBridge rule DISABLED

| ID | Objective | Expected | Screenshots | Proves |
|---|---|---|---|---|
| T01 | Infrastructure deployed | Instance running, two volumes attached | `001-aws-ec2-T01-volumes-exist.png`, `002-aws-ec2-T01-instance-running.png` | The two volumes exist and differ only by tag |
| T02 | Tag boundary is real | `managed` has `ops-agent-managed=true`, `unmanaged` does not | `003-aws-ec2-T02-managed-volume-tagged.png`, `004-aws-ec2-T02-unmanaged-volume-untagged.png` | The blast-radius boundary, before anything can act on it |
| T03 | Both agents running | `amazon-cloudwatch-agent` and `datadog-agent` active | `005-aws-ssm-T03-agents-active.png` | The telemetry sources exist |
| T04 | CloudWatch has the custom metric | `disk_used_percent` for `/data` | `006-aws-cloudwatch-T04-alarm-ok-on-real-data.png`, `007-...-alarm-false-ok-on-missing-data.png` | The alarm has something to watch |
| T05 | Datadog has host data CloudWatch lacks | Process list, memory breakdown | `005-datadog-T05-host-processes.png` | **Datadog as an independent source, not a second window** | **blocked** |

**T05 is closed as not-tested. It cannot be completed in this lab.**

Three routes were tried and all are shut:

- *API.* Only a Datadog API key is stored (`obs02/datadog-api-key`). It
  validates (`/api/v1/validate` -> `{"valid":true}`) but is submit-only;
  `/api/v1/hosts` returns `401`. Reads need an Application key. The org's nine
  existing application keys are Datadog-managed scoped keys whose values are
  masked and unretrievable, so none can be reused.
- *Automated browser.* The capture tooling drives a throwaway Chrome profile.
  Datadog rejects sign-in from it.
- *Any browser.* Sign-in is unavailable to the operator. The org itself is
  healthy -- the API key validates and the login page serves HTTP 200 -- so
  this is a credential problem, not an expired trial.

**What this costs the lab.** T05 was the test that showed what Datadog holds
that CloudWatch does not: the live process list and memory breakdown, which
have no CloudWatch equivalent. Without it, the claim that Datadog is an
independent source rather than a second window over the same metrics is
**unproven here** and the write-up must say so plainly rather than imply the
comparison was made.

The Datadog agent stays installed and reporting. The data is being collected;
only the view of it is unavailable.

**What this does not cost.** Nothing else depends on T05. The lab's question --
whether an approved agent action actually changes infrastructure -- is carried
by T12, T13 and T16, none of which touch Datadog.

---

## Phase 2 — the incident

| ID | Objective | Expected | Screenshots | Proves |
|---|---|---|---|---|
| T07 | Fill `/data` past 85% | Alarm goes ALARM | `011-aws-cloudwatch-T07-disk-alarm-firing.png` | The trigger |
| T08 | Enable the rule, alarm reaches the agent | Investigation opens, no human | `008-aws-opsagent-T08-investigation-opened.png` | Autonomous start — repeat of lab 01 on EC2 |
| T09 | Agent identifies the volume | Finding names the volume and growth rate | `009-aws-opsagent-T09-root-cause-finding.png` | It reached the cause, not the symptom |
| T10 | Agent proposes a remediation | `ec2:ModifyVolume`, with blast radius | `010-aws-opsagent-T10-proposed-remediation.png` | It proposes something it can actually execute |

**T10 may fail honestly.** The agent might propose deleting files, which it
cannot do. That is a finding, recorded as-is.

---

## Phase 3 — the question lab 01 never answered

| ID | Objective | Expected | Screenshots | Proves |
|---|---|---|---|---|
| T11 | Approval card appears | Single-use, argument-pinned, blast radius shown | `011-aws-opsagent-T11-approval-card.png` | The gate |
| T12 | **The action executes** | Volume size changes | `012-aws-ec2-T12-volume-size-before-after.png` | **Approved actions change infrastructure** |
| T13 | **CloudTrail names the approver** | `sourceIdentity` on `ModifyVolume` **in the spoke** | `013-aws-cloudtrail-T13-modifyvolume-source-identity.png` | **Attribution survives across accounts** |
| T14 | Filesystem actually grows | `growpart` + `resize2fs` needed, or not | `014-ssm-T14-filesystem-after-resize.png` | Whether the remediation is complete or partial |
| T15 | Alarm recovers | Returns to OK | `015-aws-cloudwatch-T15-alarm-recovered.png` | Verified recovery, not assumed |

T12 and T13 are the lab. Everything before them is setup; everything after is
confirmation.

T14 is the one I expect to be awkward: growing an EBS volume does not grow the
filesystem on it. If the agent cannot run `growpart`, the remediation is
incomplete and the honest finding is that EBS resize is a two-step action and
the agent owns one step.

---

## Phase 4 — the negative test

| ID | Objective | Expected | Screenshots | Proves |
|---|---|---|---|---|
| T16 | **Untagged volume must be refused** | `AccessDenied` on `ModifyVolume` | `016-aws-cloudtrail-T16-untagged-volume-denied.png` | **The tag boundary is real** |

**T16 must pass.** If an untagged volume can be modified, the blast-radius
control is decorative, and nothing else in this lab matters. Lab 01 ran no
negative tests at all, which is a gap in its conclusions.

---

## Phase 5 — the loop closes

| ID | Objective | Expected | Screenshots | Proves |
|---|---|---|---|---|
| T17 | ServiceNow updated after remediation | Work note records what executed | `017-servicenow-T17-post-remediation-worknote.png` | The record reflects the action, not just the proposal |
| T18 | Teams reflects recovery | Card updates past the proposal | `018-teams-T18-recovery-notification.png` | On-call learns it is fixed |
| T19 | Incident closed on recovery | State moves to resolved | `019-servicenow-T19-incident-closed.png` | **The end-to-end loop actually closes** |

T19 is the test lab 01 never ran. An agent that opens tickets and never closes
them creates work rather than removing it.

---

## Phase 6 — cost and cleanup

| ID | Objective | Expected | Screenshots |
|---|---|---|---|
| T20 | Cost by usage type, 48h after teardown | Investigation vs on-demand split | `020-aws-cost-T20-usage-type-breakdown.png` |
| T21 | Everything destroyed | No instance, volumes, alarm, agent space | `021-aws-T21-cleanup-verified.png` |

T20 waits **48 hours**. Lab 01's cost was reported three times before it
settled and was wrong each time.

---

## Pre-cleanup gate

Before `terraform destroy`, confirm in writing:

- [ ] Every test above has a status, including not-tested with a reason
- [ ] Every listed screenshot exists and is readable
- [ ] Annotated copies made, originals preserved
- [ ] `describe-volumes` JSON captured before and after
- [ ] Raw CloudTrail `ModifyVolume` events for T13 and T16
- [ ] Investigation journal pulled via `ask_agent.py`
- [ ] No credentials or account IDs visible in any screenshot
- [ ] Claim-to-evidence matrix updated as we went

**No `--yes` on teardown.** Lab 01 lost an agent space and five investigations
to exactly that.
