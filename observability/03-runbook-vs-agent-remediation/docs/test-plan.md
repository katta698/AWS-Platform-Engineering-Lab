# Lab 03 test plan

Every test names its evidence before it runs. Status values: pass · fail · partial · blocked · not-tested.

Screenshots: `NNN-platform-component-testid-description.png`, originals in
`evidence/screenshots/original/`.

## Cost discipline

Branch A is nearly free and runs first and completely. Branch B wakes the agent
at $30/hour and runs once, with its EventBridge rule disabled either side of
the test.

**No cost is quoted from a running meter.** Lab 02 reported $1.05, then $1.69,
and settled at $5.91 on the same work.

## ServiceNow is blocked at the start of this lab

The Personal Developer Instance used in lab 01 has been reclaimed — PDIs are
reclaimed after ten days idle, and there is no instance left to wake. New
instances cannot be provisioned either: ServiceNow has had PDI infrastructure
under maintenance since November 2026, with instances still stuck on 19 December,
and there is no support channel for PDI.

T06, T10, T15, T22 and T29 therefore start as **blocked**, with the reason
recorded rather than worked around. They are run, unchanged, when provisioning
returns.

The lab proceeds without them. Twenty-five of the thirty tests do not touch
ServiceNow, and the attribution question survives: T19 asks whether CloudTrail
names the approver, which is where attribution is *proved*. The ticket is only
where it is displayed.

---

## Phase 0 — prove the permissions before spending anything

| ID | Objective | Expected | Evidence |
|---|---|---|---|
| T01 | Simulate every action the runbook needs | `ec2:CreateSnapshot`, `ec2:ModifyVolume`, `ssm:SendCommand`, `ec2:DescribeVolumesModifications` evaluated against the real `AutomationAssumeRole` and real ARNs | `evidence/cli/T01-simulate-before-running.txt` |
| T02 | Confirm the SCP still blocks the resize | `ec2:ModifyVolume` returns `explicitDeny` on the tagged volume | same file |

**T01 is the test lab 02 should have run.** It costs nothing and would have
found all three of that lab's denials in seconds.

T02 is expected to **fail the remediation**, deliberately. The SCP
`CostGuardrail-DenyExpensive` was restored at the end of lab 02 and denies
`ec2:ModifyVolume` unconditionally. The decision on whether to exempt the tagged
volume is taken once, in the open, with the denial already recorded — not
quietly in order to make a later test pass.

---

## Phase 1 — baseline

| ID | Objective | Expected | Evidence |
|---|---|---|---|
| T03 | Workload redeployed | Instance running, two volumes, one tagged | `001-aws-ec2-T03-volumes-and-tags.png` |
| T04 | Alarm healthy on real data | OK, dimensions without `device` | `002-aws-cloudwatch-T04-alarm-ok.png` |
| T05 | Runbook exists and is AWS-owned | `AWS-ExtendEbsVolume`, owner Amazon | `003-aws-ssm-T05-runbook-definition.png` |
| T06 | ServiceNow integration user exists and is not `admin` **(blocked: no PDI)** | A named account, scoped to incident write | `004-servicenow-T06-integration-user.png` |
| T07 | Teams channel receives a test card | Card renders in the on-call channel | `005-teams-T07-test-card.png` |
| T08 | Omni dashboard shows the alarm and the volume | Both panels populated from live data | `006-aws-omni-T08-dashboard-baseline.png` |

T06 exists because of lab 01, where the agent's work note was stamped `admin`
and so could not be told apart from a human edit. Without a named integration
user, T15 and T22 compare two writes that look identical, and H6 is unanswerable
from the ticket side.

---

## Phase 2 — branch A, the deterministic path

| ID | Objective | Expected | Evidence |
|---|---|---|---|
| T09 | Fill `/data` past 85% | Alarm goes ALARM | `007-aws-cloudwatch-T09-alarm-firing.png` |
| T10 | A ServiceNow incident opens from the alarm **(blocked: no PDI)** | Incident created, priority set, alarm detail in the description | `008-servicenow-T10-incident-opened.png` |
| T11 | Teams is notified with the proposed action | Card names the fault, the runbook and the approval link | `009-teams-T11-proposed-action.png` |
| T12 | Rule routes to Automation, not the agent | Automation execution starts; no investigation opens | `010-aws-ssm-T12-automation-triggered.png` |
| T13 | Approval gate holds | Execution waits at the `approve` step | `011-aws-ssm-T13-waiting-for-approval.png` |
| T14 | **The runbook remediates** | Volume grows, filesystem extends, alarm returns to OK | `012-aws-ssm-T14-execution-succeeded.png` |
| T15 | The incident is closed with a work note **(blocked: no PDI)** | State change and work note written by the integration user | `013-servicenow-T15-closed-with-note.png` |
| T16 | Teams receives the outcome | Confirmation card, with the end state | `014-teams-T16-outcome.png` |
| T17 | Omni shows the whole episode | Alarm, action and recovery on one timeline | `015-aws-omni-T17-episode.png` |
| T18 | Untagged volume refused | Automation against the untagged volume denied | `016-aws-cloudtrail-T18-untagged-denied.png` |
| T19 | **CloudTrail names the approver** | `StartAutomationExecution` and the approval recorded; the identity on each examined | `017-aws-cloudtrail-T19-approver-identity.png` |

**T19 is the comparison that matters.** Lab 02 proved the agent carries
`sourceIdentity` into the spoke's CloudTrail on both allowed and denied calls.
Whether an SSM Automation approval does the same is unknown, and if it does not,
the cheap path is cheaper and less accountable.

**T18 must pass.** If `AutomationAssumeRole` is over-scoped, the deterministic
path has a wider blast radius than the agent it is being compared against, and
the comparison is void.

**T15 and T19 together answer H6.** A closed ticket proves the chain completes;
the identity on the work note and on the CloudTrail entry proves whether anyone
can tell who authorised it six months later.

---

## Phase 3 — branch B, the agent, for comparison only

| ID | Objective | Expected | Evidence |
|---|---|---|---|
| T20 | A fault with no matching rule reaches the agent | Investigation opens; no Automation runs | `018-aws-opsagent-T20-escalated.png` |
| T21 | Agent reaches a cause the runbook could not encode | A finding that is diagnosis, not a lookup | `019-aws-opsagent-T21-finding.png` |
| T22 | The agent's ServiceNow write is approval-gated and attributed **(blocked: no PDI)** | Approval card, then a work note under the named identity | `020-servicenow-T22-agent-note.png` |

T22 repeats lab 01's result on purpose. It is the control for T15: the same
ticket, written two ways, so the attribution difference is measured rather than
argued.

---

## Phase 4 — the measurement

| ID | Objective | Evidence |
|---|---|---|
| T23 | Cost, both branches, settled | `evidence/cli/T23-cost-comparison.txt` |
| T24 | Latency, alarm to recovery, both branches | same file |
| T25 | Attribution quality, both branches | same file |
| T26 | Chain completeness, both branches | same file |

**H3 may well fail** and the runbook may be no faster — only cheaper. EBS
resizes wait on the same optimisation window whoever asked for it.

T26 records, for each branch, which of the seven links in the chain fired
without help: detect, ticket, notify, decide, act, close, view.

---

## Phase 5 — not built, and said so

| ID | Objective | Status |
|---|---|---|
| T27 | Datadog monitor into EventBridge | **not-tested** |

The Datadog trial ended around 2026-12-16 and the console could not be signed
into during lab 02. The integration is designed and documented. Lab 01 claimed a
Datadog capability that was registered and never queried; repeating that is
worse than an empty row.

No Grafana test exists. A workspace charges one editor licence whether or not
anyone signs in, and it would keep charging after teardown.

---

## Phase 6 — cleanup

| ID | Objective |
|---|---|
| T28 | Teardown, with the SCP left exactly as found |
| T29 | ServiceNow incident left closed, integration user credential rotated **(blocked: no PDI)** |
| T30 | Cost verified 48h later, two readings |

## Pre-cleanup gate

**No `--yes` on teardown.** Confirm every screenshot and CLI capture is written
and redacted before anything is destroyed, and confirm the SCP is back in the
state Phase 0 found it in — reverted first, verified second, as in lab 02.

Account IDs, tenant GUIDs, the ServiceNow instance name and the Teams webhook
URL are masked in every published artefact.
