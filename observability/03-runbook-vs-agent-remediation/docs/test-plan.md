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

## Teams is not built either

Lab 01 integrated Teams as an agent space capability provider: the agent calls
Teams itself through that association. A Lambda has no agent and cannot borrow
it, so branch A needs its own outbound URL.

That URL cannot be created here. Office 365 connectors in Teams, including
Incoming Webhooks, were retired in May 2026; the replacement is the Workflows
app, which is Power Automate and needs a work or school tenant. The only
Microsoft identity available is a personal account, which has no tenant --
the same constraint lab 01 recorded.

T07, T11 and T16 are therefore **not-built**. Nothing else depends on them:
the approval link the card would have carried is the SSM console URL, which is
reachable directly.

This is not a gap in the lab, it is the lab's subject. The agent is given
ticketing and chat. The runbook has to be given them one integration at a
time, and each one is a place where attribution can be lost.

## Jira, not ServiceNow

The Personal Developer Instance used in lab 01 has been reclaimed — PDIs go
after ten days idle, and there is nothing left to wake. New ones cannot be
provisioned either: ServiceNow has had PDI infrastructure under maintenance
since November 2026, with instances still stuck on 19 December, and there is no
support channel for PDI.

Jira Cloud Free takes its place on both branches. Branch A writes through the
REST API from a Lambda. Branch B cannot: Jira is not one of the agent's native
capability providers, so the agent reaches it through Atlassian's remote MCP
server — which is the more useful thing to document anyway, because it is how
any tool AWS does not natively support gets in at all.

T22 therefore carries a risk the ServiceNow version did not. Lab 01's three dead
ends included an MCP path, and the Atlassian server signs in with OAuth 2.1,
which an agent space may not be able to complete unattended. If it cannot, T22
is recorded as failed and the branch B ticket is cited from lab 01 instead, with
the cross-system caveat stated rather than hidden.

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
| T06 | Jira project and credential reachable from AWS | `OPS` exists, the token in Secrets Manager authenticates | `004-jira-T06-project-and-credential.png` |
| T07 | Teams channel receives a test card | **not-built** | - |
| T08 | Omni dashboard shows the alarm and the volume | Both panels populated from live data | `006-aws-omni-T08-dashboard-baseline.png` |

Lab 01's work note was stamped `admin` and so could not be told apart from a
human edit. The two Jira writes must be distinguishable for H6 to mean anything:
branch A's comes from the API token, branch B's from the agent through MCP, and
T15 and T22 compare what each leaves behind.

---

## Phase 2 — branch A, the deterministic path

| ID | Objective | Expected | Evidence |
|---|---|---|---|
| T09 | Fill `/data` past 85% | Alarm goes ALARM | `007-aws-cloudwatch-T09-alarm-firing.png` |
| T10 | A Jira issue opens from the alarm | Issue created in `OPS`, alarm detail in the description | `008-jira-T10-issue-opened.png` |
| T11 | Teams is notified with the proposed action | **not-built** | - |
| T12 | Rule routes to Automation, not the agent | Automation execution starts; no investigation opens | `010-aws-ssm-T12-automation-triggered.png` |
| T13 | Approval gate holds | Execution waits at the `approve` step | `011-aws-ssm-T13-waiting-for-approval.png` |
| T14 | **The runbook remediates** | Volume grows, filesystem extends, alarm returns to OK | `012-aws-ssm-T14-execution-succeeded.png` |
| T15 | The issue is closed with a comment | Transition to Done and a comment naming what ran | `013-jira-T15-closed-with-comment.png` |
| T14b | A constant `SizeGib` works exactly once | Second incident: Success, ticket closed, volume unchanged, alarm still firing | `evidence/cli/T14b-a-remediation-that-works-exactly-once.txt` |
| T14c | **Both defects fixed, re-run end to end** | Third incident: `SizeGib` computed as 16 from a 12 GiB volume, `ModifyVolume` 12 to 16, the Success does *not* close the ticket, the alarm's own OK does | `evidence/cli/T14c-the-third-incident-after-both-fixes.txt` |
| T14d | One OK event closes only its own issue | **fails** — `on_recovery` matches by alarm name, and one OK resolved seven issues (OPS-6 to OPS-12) in four seconds | `evidence/cli/T14c-the-third-incident-after-both-fixes.txt` |
| T16 | Teams receives the outcome | **not-built** | - |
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
| T22 | The agent writes to Jira through the Atlassian MCP server | Approval card, then a comment the agent authored | `020-jira-T22-agent-comment.png` |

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
| T29 | Jira issues left closed, API token revoked, secret deleted |
| T30 | Cost verified 48h later, two readings |

## Pre-cleanup gate

**No `--yes` on teardown.** Confirm every screenshot and CLI capture is written
and redacted before anything is destroyed, and confirm the SCP is back in the
state Phase 0 found it in — reverted first, verified second, as in lab 02.

Account IDs, tenant GUIDs, the ServiceNow instance name and the Teams webhook
URL are masked in every published artefact.
