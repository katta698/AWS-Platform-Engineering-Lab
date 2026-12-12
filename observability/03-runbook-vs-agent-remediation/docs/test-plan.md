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
`ec2:ModifyVolume` with `Resource: "*"`. Confirming that it blocks the runbook
exactly as it blocked the agent is the point — the guardrail is not
agent-specific, and that is worth demonstrating rather than asserting.

---

## Phase 1 — baseline

| ID | Objective | Expected | Screenshots |
|---|---|---|---|
| T03 | Workload redeployed | Instance running, two volumes, one tagged | `001-aws-ec2-T03-volumes-and-tags.png` |
| T04 | Alarm healthy on real data | OK, dimensions without `device` | `002-aws-cloudwatch-T04-alarm-ok.png` |
| T05 | Runbook exists and is AWS-owned | `AWS-ExtendEbsVolume`, owner Amazon, one step | `003-aws-ssm-T05-runbook-definition.png` |

---

## Phase 2 — branch A, the deterministic path

| ID | Objective | Expected | Screenshots |
|---|---|---|---|
| T06 | Fill `/data` past 85% | Alarm goes ALARM | `004-aws-cloudwatch-T06-alarm-firing.png` |
| T07 | Rule routes to Automation, not the agent | Automation execution starts; no investigation opens | `005-aws-ssm-T07-automation-triggered.png` |
| T08 | Approval gate holds | Execution waits at the `approve` step | `006-aws-ssm-T08-waiting-for-approval.png` |
| T09 | **The runbook remediates** | Volume grows, filesystem extends, alarm returns to OK | `007-aws-ssm-T09-execution-succeeded.png` |
| T10 | **CloudTrail names the approver** | `StartAutomationExecution` and the approval recorded; identity examined | `008-aws-cloudtrail-T10-approver-identity.png` |
| T11 | Untagged volume refused | Automation against the untagged volume denied | `009-aws-cloudtrail-T11-untagged-denied.png` |

**T10 is the comparison that matters.** Lab 02 proved the agent carries
`sourceIdentity` into the target account on both allowed and denied calls. If
the Automation path does not, then the cheaper route is also the less
auditable one, and that trade belongs in the write-up rather than buried.

**T11 must pass.** If `AutomationAssumeRole` is over-scoped, the deterministic
path has a wider blast radius than the agent for a fraction of the cost, which
is the worst of both.

---

## Phase 3 — branch B, the agent, for comparison only

| ID | Objective | Expected | Screenshots |
|---|---|---|---|
| T12 | A fault with no matching rule reaches the agent | Investigation opens; no Automation runs | `010-aws-opsagent-T12-escalated.png` |
| T13 | Agent reaches a cause the runbook could not encode | A finding that is diagnosis, not a lookup | `011-aws-opsagent-T13-finding.png` |

T13 is the honest case **for** the agent. A runbook can only fix what was
predicted; lab 02's agent correlated CloudTrail against the metric and
concluded the disk had stopped growing, which changed the right remedy. If T13
produces nothing of that kind, the agent's value in this shape is weaker than
lab 02 implied.

---

## Phase 4 — the measurement

| ID | Objective | Evidence |
|---|---|---|
| T14 | Cost, both branches, settled | `evidence/cli/T14-cost-comparison.txt` |
| T15 | Latency, alarm to recovery, both branches | same file |
| T16 | Attribution quality, both branches | same file |

Latency is wall-clock from the alarm's `StateUpdatedTimestamp` to the alarm
returning to OK. Both branches wait on the same EBS optimisation window, so
**H3 may well fail** and the runbook may be no faster — only cheaper.

---

## Phase 5 — not built, and said so

| ID | Objective | Status |
|---|---|---|
| T17 | Datadog monitor into EventBridge | **not-tested** |

The Datadog console could not be signed into during lab 02 and nothing has
changed. The `@awseventbridge-<bus>` leg is documented in the write-up as a
design, explicitly marked as not built. Lab 01 claimed a Datadog correlation
that never happened; this will not repeat it.

---

## Phase 6 — cleanup

| ID | Objective |
|---|---|
| T18 | Teardown, with the SCP left exactly as found |
| T19 | Cost verified 48h later, two readings |

---

## Pre-cleanup gate

- [ ] Every test has a status, including not-tested with a reason
- [ ] Every listed screenshot exists and is readable
- [ ] `describe-volumes` before and after
- [ ] Raw CloudTrail for T10 and T11
- [ ] Automation execution history exported
- [ ] No credentials, account IDs or key identifiers visible in any screenshot
- [ ] SCP confirmed back to its original unconditional form

**No `--yes` on teardown.**
