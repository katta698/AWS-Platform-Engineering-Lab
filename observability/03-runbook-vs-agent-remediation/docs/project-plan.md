# Lab 03 — When is an agent worth $30/hour, and when is it a runbook?

**Status: plan only. Nothing deployed. Awaiting approval to apply.**

| Decision | Settled |
|---|---|
| Fault | The same disk fill as lab 02, so the two paths are compared on identical input |
| Spoke account | `ent-wkld-dev-sandbox`, as before |
| Agent space | Reuse `obs02-remediation-space`. It survived lab 02's teardown, costs nothing at rest, and reusing it keeps the comparison honest |
| Remediation A | `AWS-ExtendEbsVolume`, an AWS-owned SSM Automation runbook, with an approval step |
| Remediation B | Ops Agent, exactly as lab 02 ran it |

## The question

Lab 01 asserted it, lab 02 paid for it, and neither measured it:

> For a fault whose remediation is already known, what does the deterministic path cost and how long does it take, compared with the agent — and does it keep the same blast-radius guarantees?

## Why this is worth running

Lab 02 cost **$13.16** to grow a volume and extend a filesystem. AWS ships a runbook that does all of it:

    AWS-ExtendEbsVolume
      VolumeId, SizeGib, MountPoint, keepSnapShot, InstanceId, AutomationAssumeRole

`keepSnapShot` is lab 02's stage 1. `SizeGib` is stage 2. `MountPoint` is stage 3. One step, at **$0.002 per step**.

If that holds, the agent cost roughly 6,500x the runbook to reach the same end state, and took three permission failures to get there. That is not an argument against the agent — it is an argument about *routing*. The interesting output of this lab is the routing rule, not the runbook.

## Architecture

One junction, two branches.

    CloudWatch alarm (spoke)  ─┐
                               ├─→ central bus ─→ rule: known fault?
    Datadog monitor           ─┘                   │
                                        ┌──────────┴──────────┐
                                    yes │                  no │
                                        ▼                     ▼
                              SSM Automation          bridge Lambda
                              AWS-ExtendEbsVolume     → Ops Agent
                              + approve step
                              $0.002/step             $30/agent-hour

Everything left of the junction is lab 02's plumbing, already built and proven: the spoke forwards alarm state changes to the hub bus, because CloudWatch only emits them locally.

The new parts are the rule that decides, and the Automation branch.

## Hypotheses

| # | Hypothesis | How it fails |
|---|---|---|
| H1 | `AWS-ExtendEbsVolume` performs all three steps lab 02 needed | It resizes but does not extend the filesystem, or cannot snapshot |
| H2 | The runbook path costs under $0.01 | Step charges or `aws:executeScript` seconds push it higher |
| H3 | It is materially faster than the agent | Automation waits on the same EBS optimisation window, so wall-clock is similar |
| H4 | The approval step names the approver in CloudTrail | The trail shows the automation role, not the human |
| H5 | The tag gate holds identically | `AutomationAssumeRole` is easier to over-scope than the agent's role |

**H4 is the one I expect to be awkward.** Lab 02 proved the agent carries `sourceIdentity` into the target account. Whether an SSM Automation `approve` step does the same is unknown, and if it does not, the deterministic path is cheaper but less auditable — which is a real trade, not a footnote.

## Scope

**In:** the existing spoke workload shape (one instance, one tagged volume, one untagged), the existing hub bus and bridge, one EventBridge rule per branch, one Automation runbook, one approval topic.

**Out:** Datadog as a detector. The Datadog console could not be signed into during lab 02 and that has not changed, so the Datadog→EventBridge leg is **designed and documented but not built**. Claiming it works untested would repeat the mistake lab 01 made with Datadog.

**Explicitly not claimed:** anything about scale, or about faults other than this one.

## Services

EC2 · EBS · CloudWatch (agent, alarms) · EventBridge · Systems Manager (Automation, Session Manager) · SNS · IAM and STS · CloudTrail · AWS Ops Agent (branch B only)

## Estimated cost

| Item | Rate | Expected | Cost |
|---|---|---|---|
| SSM Automation | $0.002 / step | 1 runbook, a few runs | < $0.05 |
| Ops Agent (branch B) | $30.00 / hour | one investigation, ~15 min | ~$7.50 |
| EC2 t3.small | $0.0208 / hour | ~4 hours | $0.08 |
| EBS gp3 | $0.08 / GB-month | 28 GiB for 4 hours | $0.01 |
| SNS | first 1,000 notifications free | a handful | $0.00 |
| **Total** | | | **~$7.70** |

**Budget: $12.** Branch B is almost the entire bill, which is the finding in miniature.

### Cost rules carried from lab 02

1. **Never quote a cost from a running meter.** `GetAccountUsage` lagged three times in lab 02 — $1.05, then $1.69, settling at $5.91. Wait for COMPLETED, then take two readings minutes apart and use the second.
2. **Run branch A first, completely.** It is nearly free. Only then enable branch B.
3. **Simulate every permission before approving anything.** Lab 02 spent its entire overrun on three denials that `iam:SimulatePrincipalPolicy` would have found for nothing.
4. **The EventBridge rule for branch B stays DISABLED** except during its one test.

## Security considerations

- `AutomationAssumeRole` is the new blast-radius boundary and must be gated on `aws:ResourceTag/ops-agent-managed` exactly as the agent's elevated role is. It is easier to over-scope because it is not reviewed as carefully as an agent role.
- The SCP `CostGuardrail-DenyExpensive` denies `ec2:ModifyVolume` unconditionally. **It will block the runbook as well as the agent.** That is correct behaviour and it is also the first thing to confirm, because it means the SCP exemption question returns.
- No new secrets. The existing webhook secret stays in Secrets Manager.

## Success and failure criteria

**Success:** branch A remediates the fault end to end for under a cent, and the routing rule sends an unmatched fault to branch B.

**Partial:** the runbook works but attribution is weaker than the agent's (H4 fails). Publishable, and arguably the most useful outcome.

**Failure:** `AWS-ExtendEbsVolume` cannot do what lab 02's agent did without additional steps. Also publishable — it would mean the agent's improvisation had real value.

## Reader takeaways

1. What a deterministic remediation actually costs against an agent, measured on the same fault
2. Whether the audit trail is as good
3. How to write the routing rule that decides between them
4. That AWS already ships 490 Automation runbooks, and most teams write their own anyway
