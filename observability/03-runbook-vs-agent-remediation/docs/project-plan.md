# Lab 03 — Runbook or agent? The routing decision, end to end

**Status: plan only. Nothing deployed. Awaiting approval to apply.**

| Decision | Settled |
|---|---|
| Fault | The same disk fill as lab 02, so both paths are compared on identical input |
| Spoke account | `ent-wkld-dev-sandbox`, as before |
| Agent space | Reuse `obs02-remediation-space`. It survived lab 02's teardown, costs nothing at rest, and reusing it keeps the comparison honest |
| Remediation A | `AWS-ExtendEbsVolume`, an AWS-owned SSM Automation runbook, with an approval step |
| Remediation B | Ops Agent, exactly as lab 02 ran it |
| Ticketing | Jira Cloud Free, on both branches. ServiceNow was the plan; its PDI is gone |
| Notification | Microsoft Teams, on both branches |
| Dashboard | CloudWatch Omni |
| Detection | CloudWatch alarm only. Datadog is designed, not built |

## The question

Lab 01 asserted it, lab 02 paid for it, and neither measured it:

> For a fault whose remediation is already known, what does the deterministic
> path cost and how long does it take compared with the agent — and does it
> leave behind as good a ticket, notification and audit trail?

The second half is new, and it is the half that decides whether any of this is
usable in a real operations team.

## Why this is worth running

Lab 02 cost **$13.16** to grow a volume and extend a filesystem. AWS ships a
runbook that does all of it:

    AWS-ExtendEbsVolume
      VolumeId, SizeGib, MountPoint, keepSnapShot, InstanceId, AutomationAssumeRole

`keepSnapShot` is lab 02's stage 1. `SizeGib` is stage 2. `MountPoint` is stage 3.
One runbook, at **$0.002 per step**.

If that holds, the agent cost roughly 6,500x the runbook to reach the same end
state, and took three permission failures on the way. That is not an argument
against the agent. It is an argument about *routing*, and the routing rule is
this lab's real output.

## The asymmetry this lab exists to measure

Lab 01 gave the agent ServiceNow and Teams as **agent space capability
providers**. The agent called them itself, each call gated by a single-use,
argument-pinned approval attributed to a named human. That is how the RCA
reached the incident as a work note.

An SSM Automation runbook has no agent, so it cannot use those providers. The
ticket and the notification have to be driven directly — EventBridge to a Lambda
to the Jira REST API, SNS to a Teams webhook — and whoever writes that Lambda
chooses what identity appears on the ticket.

So the cheap path may be cheap partly because it skips the machinery that made
the expensive path auditable. Proving or disproving that is the point.

Jira sharpens the question rather than dodging it. Jira is not one of the
agent's native capability providers -- those are CloudWatch, Datadog, Dynatrace,
New Relic, Splunk, Grafana, GitHub, GitLab, Azure DevOps, ServiceNow, PagerDuty,
Slack and Teams. The agent reaches Jira only through a remote MCP server, which
is the path every tool AWS does not natively support has to take, and nobody has
written up whether that path survives an approval gate.

Lab 01 found one half of this already: the work note it wrote was stamped
`admin`, because no dedicated integration user existed, so on the ticket side
the agent was indistinguishable from a human. Branch A reaches the same wall
from the other direction.

## Architecture

One junction, two branches, one chain through both.

    DETECT    CloudWatch alarm (spoke) ─→ forwarded to the hub bus
                                             │
    TICKET    Jira issue opens in OPS ◄────────┤
                                             │
    NOTIFY    Teams card: fault, plan, link to approve ◄──┤
                                             │
    DECIDE                    rule: is this fault known?
                             ┌───────────────┴───────────────┐
                       yes   │                               │   no
                             ▼                               ▼
             SSM Automation AWS-ExtendEbsVolume      bridge Lambda → Ops Agent
             + approve step                          investigates, acts, writes Jira
             $0.002 / step                           $30.00 / agent-hour
                             │                               │
    ACT      volume grows, filesystem extends ◄───────────────┤
                             │                               │
    CLOSE    Jira comment + transition to Done ◄─────────────┤
             Teams confirmation                               │
                             │                               │
    VIEW     CloudWatch Omni: alarm, action, outcome ◄────────┘

Everything from the alarm to the hub bus is lab 02's plumbing, already built and
proven — the spoke has to forward alarm state changes because CloudWatch only
emits them onto the local bus.

The new parts are the routing rule, the Automation branch, and the ticket and
notification legs that branch A needs and the agent gets for free.

## Hypotheses

| # | Hypothesis | How it fails |
|---|---|---|
| H1 | `AWS-ExtendEbsVolume` performs all three steps lab 02 needed | It resizes but does not extend the filesystem, or cannot snapshot |
| H2 | The runbook path costs under $0.01 | Step charges or `aws:executeScript` seconds push it higher |
| H3 | It is materially faster than the agent | Automation waits on the same EBS optimisation window, so wall-clock is similar |
| H4 | The Automation approval step names the approver in CloudTrail | The trail shows `AutomationAssumeRole`, not the human |
| H5 | The tag gate holds identically on both branches | `AutomationAssumeRole` is easier to over-scope than the agent's role |
| H6 | Branch A can open and close a Jira issue under a named identity | The Lambda writes as the token owner and the issue cannot say who approved |
| H7 | A Teams card can gate branch A the way it gated the agent | Teams can only be written *to*; the approval has to come back through the SSM console or API instead |
| H8 | The agent can write Jira through Atlassian's remote MCP server | OAuth 2.1 needs an interactive sign-in an agent space cannot complete unattended |

**H4 and H6 are expected to be awkward**, and they fail in the same direction.
Lab 02 proved the agent carries `sourceIdentity` into the spoke's CloudTrail on
both allowed and denied calls. If neither the Automation approval nor the Jira
write can name the human, the deterministic path is cheaper, faster
and *less accountable* — a real trade, and the most useful thing this lab could
report.

**H7 is already half-answered.** Lab 01 found bidirectional Teams chat needs an
IAM role built on `AIDevOpsChannelAccessPolicy`, and that managed policy does
not exist — role creation fails with `NoSuchEntity`. The Teams leg is therefore
notify-only unless the approval is routed another way. Branch A's approval comes
from the SSM console or the Automation API, with the Teams card carrying the
link rather than the button.

## Scope

**In:** lab 02's spoke workload shape (one instance, one tagged volume, one
untagged), the existing hub bus and bridge, one EventBridge rule per branch, one
Automation runbook, one approval topic, a Jira project and API token, the
Atlassian remote MCP server registered on the agent space, a Teams channel
webhook, one Omni dashboard.

**Out, and why:**

| Excluded | Reason |
|---|---|
| Datadog as a detector | The trial ended around 2026-12-16 and the console could not be signed into during lab 02. Designed and documented, **not built** |
| Amazon Managed Grafana | $9 per editor per workspace per month, with a minimum of one editor charged even when nobody signs in. A recurring cost that outlives the lab, for a view Omni already gives at no cost |
| Bidirectional Teams chat | `AIDevOpsChannelAccessPolicy` does not exist (lab 01) |

**Explicitly not claimed:** anything about scale, or about faults other than
this one.

## Services

EC2 · EBS · CloudWatch (agent, alarms, Omni) · EventBridge · Systems Manager
(Automation, Session Manager) · SNS · Lambda · Secrets Manager · IAM and STS ·
CloudTrail · AWS Ops Agent (branch B only) · Jira Cloud · Microsoft Teams

## Estimated cost

| Item | Rate | Expected | Cost |
|---|---|---|---|
| Ops Agent (branch B) | $30.00 / hour | one investigation, ~15 min | ~$7.50 |
| EC2 t3.small | $0.0208 / hour | ~4 hours | $0.08 |
| SSM Automation | $0.002 / step | one runbook, a few runs | < $0.05 |
| EBS gp3 | $0.08 / GB-month | 28 GiB for 4 hours | $0.01 |
| Secrets Manager | $0.40 / secret-month | Jira API token, Teams webhook | $0.80 |
| Lambda · SNS · EventBridge · CloudTrail | free tier | a handful of invocations | $0.00 |
| CloudWatch Omni | dashboards and alerts included; query up to 5x ingestion free | one dashboard | $0.00 |
| Jira Cloud | Free plan, 10 users | one project, a few issues | $0.00 |
| Microsoft Teams | existing tenant | a few cards | $0.00 |
| **Total** | | | **~$8.45** |

**Budget: $12.** Branch B is 89% of it. Every integration the end-to-end chain
needs — ticket, notification, dashboard — is free or nearly so; the agent is the
entire bill. The finding is visible in the cost table before a single test runs.

### Cost rules carried from lab 02

1. **Never quote a cost from a running meter.** `GetAccountUsage` lagged three
   times in lab 02 — $1.05, then $1.69, settling at $5.91. Wait for COMPLETED,
   then take two readings minutes apart and use the second.
2. **Run branch A first, completely.** It is nearly free. Only then enable
   branch B.
3. **Simulate every permission before approving anything.** Lab 02 spent its
   entire overrun on three denials that `iam:SimulatePrincipalPolicy` would have
   found for nothing.
4. **The EventBridge rule for branch B stays DISABLED** except during its one
   test.
5. **No Grafana workspace.** One editor licence is charged whether or not anyone
   signs in, and it keeps charging after teardown.

## Security considerations

- `AutomationAssumeRole` is the new blast-radius boundary and must be gated on
  `aws:ResourceTag/ops-agent-managed` exactly as the agent's elevated role is.
  It is easier to over-scope because it is not reviewed as carefully as an agent
  role.
- The SCP `CostGuardrail-DenyExpensive` denies `ec2:ModifyVolume`
  unconditionally. **It will block the runbook as well as the agent.** That is
  correct behaviour and the first thing to confirm, because it means the SCP
  exemption question returns.
- The Jira API token and the Teams webhook URL both go in Secrets Manager and
  are read by ARN. Lab 01 put a webhook secret in a Lambda environment variable
  and it reached a screenshot.
- The Atlassian site name is the tenant identifier and appears in the URL bar of
  every Jira capture. It is masked at capture time from a run-time list, not a
  committed pattern: a redaction list that names what it hides leaks it.
- A Jira API token carries the full permissions of whoever created it, and the
  Free plan has no scoped integration user. That is itself part of H6 -- branch
  A cannot write as anything narrower than its owner.

## Success and failure criteria

**Success:** branch A remediates the fault end to end for under a cent, opens
and closes a Jira issue, notifies Teams, and the routing rule sends an
unmatched fault to branch B.

**Partial:** the runbook works but attribution is weaker than the agent's (H4 or
H6 fails). Publishable, and arguably the most useful outcome — it prices
accountability.

**Failure:** `AWS-ExtendEbsVolume` cannot do what lab 02's agent did without
additional steps. Also publishable — it would mean the agent's improvisation had
real value.

## Reader takeaways

1. What a deterministic remediation actually costs against an agent, measured on
   the same fault
2. Whether the ticket and the audit trail are as good, and what it costs to make
   them so
3. How a tool AWS does not natively support reaches an agent at all, and whether
   that path holds under an approval gate
4. How to write the routing rule that decides between them
5. That AWS already ships 490 Automation runbooks, and most teams write their
   own anyway
6. That the integrations an operations team lives in — a tracker, a chat
   channel, a dashboard — are the cheap part of the bill
