# Lab 02 — Does an approved action actually change infrastructure?

**Status: plan only. Nothing deployed. Awaiting approval to apply.**

| Decision | Settled |
|---|---|
| Spoke account | `ent-wkld-dev-sandbox` (same as lab 01) |
| Agent space | **New.** Lab 01's was destroyed by the `--yes` teardown, so it cannot be reused. Scoped narrowly to this workload, which also makes investigations shorter and cheaper. |
| Remediation model | **Under human approval.** Unattended execution is out of scope here -- see "Why not unattended" below. |

## The question

Lab 01 proved an agent can investigate across accounts and reach a correct root
cause. It proved nothing about remediation: the elevated IAM role was deployed,
tag-gated and never once used. The only action ever executed was a ServiceNow
write.

So the open question, and the one a reviewer asks first:

> When a human approves a directed action against AWS infrastructure, does it
> execute, does the workload recover, and does CloudTrail name the approver in
> the **target** account?

## Why this shape

Lab 01's incident was entirely serverless — a Lambda failing into a dead-letter
queue and a throttled DynamoDB table. The estate this is meant to inform is
hundreds of accounts and thousands of EC2 instances, and the elevated role is
written for exactly that: `ec2:ModifyVolume`, `autoscaling:SetDesiredCapacity`,
`rds:ModifyDBInstance`. None of those were exercised.

An EBS volume filling up is the right fault. It is an EC2 problem, it has a
real remediation (`ec2:ModifyVolume`), that remediation is in the role's policy
already, and recovery is objectively measurable.

It also tests the uncomfortable case deliberately: **growing a volume cannot be
undone by shrinking it.** Lab 01's article claims tag-gating is not the same as
reversibility. This is where that claim gets tested rather than asserted.

## Hypotheses

| # | Hypothesis | How it fails |
|---|---|---|
| H1 | A disk-usage alarm triggers an investigation with no human | No investigation record appears |
| H2 | The agent identifies the filling volume as the cause | It blames the application, or stops at the symptom |
| H3 | It proposes `ec2:ModifyVolume` rather than something it cannot do | It proposes a shell command, or nothing |
| H4 | The approved action **executes** against the volume | Approval succeeds, nothing changes |
| H5 | CloudTrail in the **spoke** names the approver via source identity | The trail shows only the assumed role |
| H6 | The workload recovers, and the agent can confirm it | Volume grows, filesystem does not, alarm stays red |

H4 and H5 are the point. H1–H3 repeat lab 01 on different services and are
cheap to carry along.

## Scope

**In:** `ent-wkld-dev-sandbox`, one t3.micro, one gp3 volume, a disk-usage alarm
via the CloudWatch agent, a new narrowly-scoped agent space in the hub, and the
elevated role from lab 01's StackSet.

**Out:** multi-account fan-out, Auto Scaling, RDS, SSM documents, Datadog,
Teams, Omni, ServiceNow. All of those are either proven or irrelevant to the
question. Adding them costs agent minutes and answers nothing new.

**Explicitly not claimed:** anything about enterprise scale. One instance.

### Why not unattended remediation

Removing the human is a different lab with a different risk posture: a wrong
diagnosis becomes a wrong change with nothing in between. Whether the agent even
supports it is unknown -- the space exposes `elevated_actions_enabled`, which
gates whether elevated actions are possible at all, and nothing we deployed in
lab 01 removed the approval step. Every write produced a card.

The evidence needed to argue for it is produced by this lab: T07 (does an
approved action execute), T08 (does attribution survive) and above all T11
(does the tag boundary actually deny an untagged resource). If T11 fails, the
blast-radius control is decorative and unattended execution should not be
discussed at all.

Unattended is therefore a candidate lab 03, gated on T11 passing.

## Services

EC2 · EBS · CloudWatch (agent, metrics, alarms) · EventBridge · Lambda (the
existing alarm bridge) · AWS Ops Agent · IAM and STS · CloudTrail

## Architecture

Unchanged from lab 01 — hub holds the agent space and the bridge Lambda, spoke
holds the workload and the two cross-account roles. The only new parts are in
the spoke: an EC2 instance with the CloudWatch agent reporting
`disk_used_percent`, a gp3 volume, and an alarm on that metric.

The elevated role already permits `ec2:ModifyVolume` where
`aws:ResourceTag/ops-agent-managed = true`. The volume will carry that tag.
Nothing in IAM needs to change, which is itself worth confirming.

## Prerequisites

- Hub (`katta.jayant`) and the `ent-wkld-dev-sandbox` spoke, `us-east-1`
- A new agent space from lab 01's `terraform/environments/dev/hub`, with
  `enable_elevated_actions = true` and scope limited to the sandbox
- The lab 01 StackSet roles redeployed into the sandbox (read-only + elevated)
- CloudWatch agent on the instance, which is why the instance profile needs
  `CloudWatchAgentServerPolicy`
- Budget alert set **before** the first apply

## Security considerations

- The volume is tagged `ops-agent-managed=true`. Nothing else in the account is.
  That tag is the blast-radius boundary and it should be verified before the
  agent is woken, not after.
- `sqs:PurgeQueue` and the other mutations stay in the role but are unreachable:
  no queues, no ASGs, no RDS in this lab.
- The EventBridge rule stays **DISABLED** until the moment of the test.
- Webhook key in Secrets Manager this time, not a Lambda environment variable.

## Estimated cost

Rates pulled from the Price List API on 2026-12-07, not estimated:

| Item | Published rate | Expected use | Cost |
|---|---|---|---|
| Ops Agent — investigation | $30.00 / hour | ~6 min | $3.00 |
| Ops Agent — on-demand (chat) | $30.00 / hour | **0 min, by rule** | $0.00 |
| EC2 t3.micro | $0.0104 / hour | 3 hours | $0.03 |
| EBS gp3 | $0.08 / GB-month | 20 GB for 3 hours | $0.01 |
| CloudWatch alarm + metrics | — | 1 alarm, custom metric | ~$0.10 |
| **Total** | | | **~$3.15** |

Verify with:

```bash
aws pricing get-products --region us-east-1 --service-code DevOpsAgent
```

Note the service code is `DevOpsAgent` in the Price List API but
`AWSDevOpsAgent` in Cost Explorer. They differ.

**Budget: $10.** If the bill lands materially above $3.15, the estimate was
wrong and the write-up says so, with the `USAGE_TYPE` breakdown rather than a
guess.

### Cost rules, learned the hard way in lab 01

Lab 01 cost $24.14 for 48 minutes of agent time, and **31% of that was chat**.
The meter does not distinguish talking from working.

1. **No chat with the agent.** Read the journal with `ask_agent.py` instead. It
   is free.
2. **Narrow the agent space scope.** Lab 01's wide-scope run took 11m 5s
   ($5.54); the narrow one took 4m 46s ($2.38). Same workload.
3. **Rule disabled except during the test.** A flapping alarm at $30/hour is a
   bill, not a nuisance.
4. **Build and break with the agent off.** Terraform, fault injection and alarm
   tuning are free.
5. **Tag everything `lab=obs-02`** so Cost Explorer isolates it from the
   ~$0.67/day baseline without arithmetic.

## Duration

About three hours wall-clock, of which roughly six minutes is billable agent
time.

## Test scenarios

| ID | Objective | Expected | Evidence |
|---|---|---|---|
| T01 | Baseline healthy | Alarm OK, disk < 40% | metrics, alarm state |
| T02 | Fill the volume to >85% | Alarm goes ALARM | alarm, disk metric |
| T03 | Alarm reaches the agent | Investigation opens, no human | journal, webhook response |
| T04 | Agent identifies the volume | Finding names the volume and the growth | findings |
| T05 | Agent proposes a remediation | `ec2:ModifyVolume`, with blast radius | mitigation plan |
| T06 | **Approve the action** | Approval card, single-use, argument-pinned | approval card |
| T07 | **The action executes** | Volume size changes in the spoke | `describe-volumes` before/after |
| T08 | **CloudTrail names the approver** | `sourceIdentity` on `ModifyVolume` in the **spoke** | CloudTrail event JSON |
| T09 | Filesystem actually grows | `growpart` + `resize2fs` needed, or not | shell output |
| T10 | Recovery confirmed | Alarm returns to OK | alarm state |
| T11 | Negative: untagged volume | Action **denied** | AccessDenied in CloudTrail |

T11 is the one that proves the tag boundary is real rather than decorative.

## Success and failure criteria

**Success:** T07 and T08 both pass — the action executes and the trail names the
human.

**Partial:** executes but attribution is lost, or attribution holds but the
filesystem does not grow without a second step. Both are publishable findings.

**Failure:** the agent cannot propose an executable action, or approval does not
lead to execution. Also publishable, and arguably more useful.

**T11 must pass.** If an untagged volume can be modified, the blast-radius
control does not work and the lab stops there.

## Evidence

Before teardown, per the pre-cleanup gate:

- Screenshots at: baseline, alarm firing, investigation opening, findings,
  approval card, CloudTrail event, volume before/after, alarm recovered
- Named `NNN-platform-component-testid-description.png` from the start
- `describe-volumes` JSON before and after
- The CloudTrail `ModifyVolume` event, raw
- Investigation journal via `ask_agent.py`
- Cost by `USAGE_TYPE`, pulled at least 48 hours after teardown
- A claim-to-evidence matrix built as we go, not retrofitted

Every screenshot gets written down with what it proves **before** it is taken.

## Cleanup

`terraform destroy`, then by hand: the CloudWatch agent's custom metrics and log
group, the alarm, the EventBridge rule, any snapshot the resize created. Confirm
in Cost Explorer two days later, once figures have settled.

**No `--yes` on teardown.** Lab 01 lost an agent space and five investigations
to that.

## Reader takeaways

1. Whether an approved agent action actually changes infrastructure
2. Whether audit attribution survives into the target account
3. Whether a tag-based blast-radius control holds under a negative test
4. That growing a volume is not reversible, so "tag-gated" is not "safe"
5. What a remediation costs, measured rather than estimated

## Open questions before approval

All settled. Remaining risks rather than questions:

1. **The agent may not propose `ec2:ModifyVolume` at all.** It might suggest
   cleaning files instead, which it cannot execute. That is a finding, not a
   failure, and T05 records it either way.
2. **Growing the volume may not grow the filesystem.** `growpart` and
   `resize2fs` are usually needed. If so, the remediation is incomplete without
   a second step the agent cannot take — which is itself the most useful
   thing this lab could discover.
3. **The alarm needs the CloudWatch agent**, so `disk_used_percent` is a custom
   metric with its own small cost and a few minutes of setup before anything
   can fire.
